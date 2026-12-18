import Foundation

public enum ProjectStoreError: Error, Equatable, Sendable {
    case notFound(ProjectID)
    /// Written by a newer app. It is left alone rather than opened and damaged.
    case newerSchema(Int)
    case damaged(ProjectID)
}

/// One small value in one file, such as the job queue. Each save replaces the file in a single step.
public struct StoredValue<Value: Codable & Sendable>: Sendable {
    private let url: URL

    public init(url: URL) { self.url = url }

    /// Nil when nothing was saved. A damaged file is set aside for recovery, never silently overwritten.
    public func load() -> Value? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        if let value = try? JSONDecoder().decode(Value.self, from: data) { return value }
        let spare = url.appendingPathExtension("damaged")
        try? FileManager.default.removeItem(at: spare)
        try? FileManager.default.moveItem(at: url, to: spare)
        return nil
    }

    public func save(_ value: Value) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(value).write(to: url, options: .atomic)
    }
}

/// One JSON file per project. Each save replaces the file in a single step, so a crash leaves the old one whole.
public struct FileProjectStore: Sendable {
    private let directory: URL
    private var trash: URL { directory.appendingPathComponent("Deleted", isDirectory: true) }

    public init(directory: URL) throws {
        self.directory = directory
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    public func save(_ project: ProjectDocument) throws {
        try project.validate()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(project).write(to: url(project.id), options: .atomic)
    }

    public func load(_ id: ProjectID) throws -> ProjectDocument {
        let url = url(id)
        guard FileManager.default.fileExists(atPath: url.path) else { throw ProjectStoreError.notFound(id) }
        let data = try Data(contentsOf: url)
        struct Header: Decodable { let schemaVersion: Int }
        guard let header = try? JSONDecoder().decode(Header.self, from: data) else { throw ProjectStoreError.damaged(id) }
        guard header.schemaVersion <= ProjectDocument.currentSchema else {
            throw ProjectStoreError.newerSchema(header.schemaVersion)
        }
        guard let project = try? JSONDecoder().decode(ProjectDocument.self, from: data), project.id == id,
              (try? project.validate()) != nil else { throw ProjectStoreError.damaged(id) }
        return project
    }

    public func projectIDs() throws -> [ProjectID] { try ids(in: directory) }

    /// When the project was last saved.
    public func modificationDate(_ id: ProjectID) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url(id).path))?[.modificationDate] as? Date
    }

    // MARK: Deleting, with a way back

    /// Moves a project out of the library. Nothing is erased until `deleteForever`.
    public func moveToTrash(_ id: ProjectID) throws {
        try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
        let target = trash.appendingPathComponent(url(id).lastPathComponent)
        try? FileManager.default.removeItem(at: target)
        try FileManager.default.moveItem(at: url(id), to: target)
    }

    public func restoreFromTrash(_ id: ProjectID) throws {
        try FileManager.default.moveItem(at: trash.appendingPathComponent(url(id).lastPathComponent), to: url(id))
    }

    public func trashedIDs() throws -> [ProjectID] {
        FileManager.default.fileExists(atPath: trash.path) ? try ids(in: trash) : []
    }

    public func loadTrashed(_ id: ProjectID) throws -> ProjectDocument { try FileProjectStore(directory: trash).load(id) }

    public func deleteForever(_ id: ProjectID) throws {
        try FileManager.default.removeItem(at: trash.appendingPathComponent(url(id).lastPathComponent))
    }

    private func ids(in folder: URL) throws -> [ProjectID] {
        try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }
            .compactMap { $0.deletingPathExtension().lastPathComponent.removingPercentEncoding }
            .map { ProjectID($0) }
            .sorted()
    }

    private func url(_ id: ProjectID) -> URL {
        // Percent-encoding keeps an odd ID from pointing outside the folder.
        let safe = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_")
        let name = id.rawValue.addingPercentEncoding(withAllowedCharacters: safe) ?? "invalid"
        return directory.appendingPathComponent(name + ".json", isDirectory: false)
    }
}
