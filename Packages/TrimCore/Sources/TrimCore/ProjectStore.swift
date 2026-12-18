import Foundation

public enum ProjectStoreError: Error, Equatable, Sendable {
    case notFound(ProjectID)
    /// Written by a newer app. It is left alone rather than opened and damaged.
    case newerSchema(Int)
    case damaged(ProjectID)
}

public protocol ProjectStore: Sendable {
    func save(_ project: ProjectDocument) throws
    func load(_ id: ProjectID) throws -> ProjectDocument
    func projectIDs() throws -> [ProjectID]
}

/// One JSON file per project. Each save replaces the file in a single step, so a crash leaves the old one whole.
public struct FileProjectStore: ProjectStore {
    private let directory: URL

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

    public func projectIDs() throws -> [ProjectID] {
        try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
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
