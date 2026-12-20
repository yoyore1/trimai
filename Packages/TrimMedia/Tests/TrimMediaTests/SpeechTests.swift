#if os(macOS)
import AVFoundation
import Speech
import Testing
@testable import TrimCore
@testable import TrimMedia

// Apple's newer recognisers need Xcode 26 to build against. See Listener.swift.
#if compiler(>=6.2)
/// Only Apple's newer recognisers. The old one asks for permission, which a test runner can't answer.
private struct NewestOnly: Listening {
    func words(in recording: URL, locale: Locale) async throws -> [HeardWord] {
        if #available(macOS 26, *), let words = try await NewerListener().words(in: recording, locale: locale) { return words }
        throw ListeningError.languageUnavailable
    }
}
#endif

/// The recogniser every supported iPhone has, and the one a build from an older Xcode uses.
/// It needs a person to say yes once. A test runner has nobody to ask and would wait for ever, so it only runs
/// where that has already been allowed.
private struct OlderOnly: Listening {
    func words(in recording: URL, locale: Locale) async throws -> [HeardWord] {
        guard SFSpeechRecognizer.authorizationStatus() == .authorized else { throw ListeningError.notAllowed }
        return try await OlderListener().words(in: recording, locale: locale)
    }
}

/// A computer voice reads a take with a false start, a restart and long pauses, and the phone's own speech recognition
/// listens to it. It proves the path from sound to first cut. It says nothing about how well real voices are heard.
@Suite("Listening to spoken words", .serialized, .timeLimit(.minutes(6))) struct SpeechTests {
    private static let take = """
        I stopped buying. [[slnc 600]] Wait. [[slnc 2200]] I stopped buying seven dollar lattes. [[slnc 500]] \
        This is Sweet Coffee. [[slnc 2600]] Use code bean fifteen. [[slnc 1800]] Ice, milk, done.
        """

    /// The spoken take, read aloud into a file.
    private static func spoken(named name: String) async throws -> URL {
        let sound = TestClip.folder.appendingPathComponent(name)
        if !FileManager.default.fileExists(atPath: sound.path) {
            let say = Process()
            say.executableURL = URL(fileURLWithPath: "/usr/bin/say")
            say.arguments = ["-o", sound.path, "--data-format=LEI16@22050", take]
            try say.run()
            // A Mac whose sound system is stuck never finishes this.
            let end = Date().addingTimeInterval(90)
            while say.isRunning, Date() < end { try await Task.sleep(for: .milliseconds(50)) }
            if say.isRunning { say.terminate() }
            try #require(!say.isRunning && say.terminationStatus == 0, "This Mac couldn't read the test sentence aloud")
        }
        return sound
    }

    /// Listens, cuts, and says what happened. Nil when this Mac can't run that recogniser.
    private func cut(_ sound: URL, with listener: any Listening, called name: String) async throws -> (kept: String, from: MediaTime, to: MediaTime)? {
        let duration = try #require(MediaTime(try await AVURLAsset(url: sound).load(.duration)))
        do {
            _ = try await listener.words(in: sound, locale: Locale(identifier: "en_US"))
        } catch {
            print("SPEECH: \(name) isn't available on this Mac (\(error)), so nothing was checked")
            return nil
        }
        let asset = SourceAsset(id: "take", fileName: sound.lastPathComponent, duration: duration, hasAudio: true)
        let project = try await FootageAnalyst(listener: listener).project(for: ProcessingJob(title: "Spoken", clips: [JobClip(asset: asset)]),
                                                                          originals: { _ in sound }, locale: Locale(identifier: "en_US"))
        // Every word with its times, which is what the cut stands on.
        for line in TestNotes.text.split(separator: "\n") { print("SPEECH: \(name) \(line)") }
        for moment in project.state.report(in: project.material) {
            print("SPEECH: \(name) \(String(format: "%5.2f to %5.2f", moment.segment.range.start.seconds, moment.segment.range.end.seconds)) \(moment.status) “\(moment.segment.transcript)”")
        }
        let kept = project.timeline.keptWords(in: project.material).map { SpokenText.tokens($0.word.text).joined() }.joined(separator: " ")
        print("SPEECH: \(name) \(String(format: "%.1f s became %.1f s", duration.seconds, project.timeline.duration.seconds)), kept “\(kept)”")
        #expect(project.timeline.clippedWords(in: project.material).isEmpty)
        return (kept, duration, project.timeline.duration)
    }

    #if compiler(>=6.2)
    @Test func aSpokenTakeBecomesAFirstCut() async throws {
        let sound = try await Self.spoken(named: "take.wav")
        guard let result = try await cut(sound, with: NewestOnly(), called: "newer") else { return }
        // It's often heard as "weight". Either way it's muttering between two tries at the same line.
        #expect(!result.kept.contains("wait") && !result.kept.contains("weight"))
        #expect(result.kept.contains("lattes"))
        #expect(result.kept.contains("sweet coffee"))
        #expect(result.to < result.from - .seconds(4))
    }
    #endif

    /// What a build from an older Xcode uses. On a Mac where nobody has allowed speech recognition, it says so and stops.
    @Test func theOlderRecogniserIsMeasuredToo() async throws {
        let sound = try await Self.spoken(named: "take-older.wav")
        guard let result = try await cut(sound, with: OlderOnly(), called: "older") else { return }
        #expect(result.kept.contains("lattes"))
        #expect(result.to < result.from - .seconds(4))
    }
}
#endif
