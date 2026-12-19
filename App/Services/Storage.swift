import Foundation
import TrimCore

/// Where everything lives. Originals and recordings can't be replaced. Everything in Caches can.
struct Storage: Sendable {
    let root: URL

    init(name: String = "TrimAI") {
        root = URL.applicationSupportDirectory.appending(path: name, directoryHint: .isDirectory)
        for folder in [projects, originals, recordings, exports] {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
    }

    var projects: URL { root.appending(path: "Projects", directoryHint: .isDirectory) }
    /// Untouched copies of imported and recorded clips.
    var originals: URL { root.appending(path: "Originals", directoryHint: .isDirectory) }
    /// Takes that haven't been used in a project yet.
    var recordings: URL { root.appending(path: "Recordings", directoryHint: .isDirectory) }
    var exports: URL { root.appending(path: "Exports", directoryHint: .isDirectory) }
    var queue: URL { root.appending(path: "queue.json") }
    var ledger: URL { root.appending(path: "minutes.json") }
    var intro: URL { root.appending(path: "intro.json") }

    func original(_ asset: SourceAsset) -> URL {
        if asset.origin == .sample { return Sample.clip ?? originals.appending(path: asset.fileName) }
        return originals.appending(path: asset.fileName)
    }

    func export(_ record: ExportRecord, of project: ProjectID) -> URL { exportFolder(project).appending(path: record.fileName) }
    func exportFolder(_ project: ProjectID) -> URL { exports.appending(path: project.rawValue, directoryHint: .isDirectory) }

    static func size(of folder: URL) -> Int64 {
        let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.fileSizeKey])
        return (files?.allObjects as? [URL] ?? []).reduce(0) { total, file in
            total + Int64((try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
    }
}

/// The practice project. Its words and takes are written by hand, and the app always says so.
enum Sample {
    static var clip: URL? { Bundle.main.url(forResource: "raw0", withExtension: "mp4") }
    static var isAvailable: Bool { clip != nil && manifest != nil }
    private static var manifest: URL? { Bundle.main.url(forResource: "manifest", withExtension: "json") }

    static func project() -> ProjectDocument? {
        guard let manifest, let data = try? Data(contentsOf: manifest) else { return nil }
        return try? SampleManifest.project(from: data)
    }
}
