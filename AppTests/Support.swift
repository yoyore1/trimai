import Foundation
import Testing
import TrimCore
import TrimMedia
@testable import TrimAI

/// Answers with fixed words, so a test doesn't depend on speech recognition being installed.
struct ScriptedListener: Listening {
    var lines: [(text: String, start: Int64, end: Int64)] = []
    var error: ListeningError?
    /// Stands in for work that iOS cut short.
    var neverAnswers = false

    func words(in recording: URL, locale: Locale) async throws -> [HeardWord] {
        if neverAnswers { try await Task.sleep(for: .seconds(600)) }
        if let error { throw error }
        return lines.flatMap { line in
            let words = line.text.split(separator: " ")
            let step = (line.end - line.start) / Int64(words.count)
            return words.enumerated().map { index, word in
                let start = line.start + Int64(index) * step
                return HeardWord(text: String(word), range: MediaRange(start: .milliseconds(start), end: .milliseconds(start + step - 20)), confidence: 0.9)
            }
        }
    }
}

/// A library of its own, so tests never touch each other or the app that runs them.
@MainActor final class TestLibrary {
    let storage = Storage(name: "Tests/\(UUID().uuidString)")
    private let defaults = UserDefaults(suiteName: UUID().uuidString)!

    /// Opening it again is what happens after the app is closed. Without a product there is nothing to sell, so plans don't get in the way.
    func open(listener: ScriptedListener = ScriptedListener(), productID: String? = "com.example.nothing") async -> AppModel {
        let app = AppModel(storage: storage, preferences: Preferences(defaults: defaults), plans: PlanStore(storage: storage, productID: productID),
                           analyst: FootageAnalyst(listener: listener))
        await app.start()
        return app
    }

    var originals: [String] { (try? FileManager.default.contentsOfDirectory(atPath: storage.originals.path)) ?? [] }

    deinit { try? FileManager.default.removeItem(at: storage.root) }
}

/// Waits for work that finishes by itself.
@MainActor func eventually(_ what: Comment, within seconds: Double = 30, _ isTrue: () -> Bool) async throws {
    let end = Date().addingTimeInterval(seconds)
    while !isTrue() {
        try #require(Date() < end, what)
        try await Task.sleep(for: .milliseconds(50))
    }
}
