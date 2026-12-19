// Needs Apple's newer recognisers, so it needs Xcode 26. See Listener.swift.
#if os(macOS) && compiler(>=6.2)
import AVFoundation
import Testing
@testable import TrimCore
@testable import TrimMedia

/// Only Apple's newer recognisers. The old one asks for permission, which a test runner can't answer.
private struct NewestOnly: Listening {
    func words(in recording: URL, locale: Locale) async throws -> [HeardWord] {
        if #available(macOS 26, *), let words = try await NewerListener().words(in: recording, locale: locale) { return words }
        throw ListeningError.languageUnavailable
    }
}

/// A computer voice reads a take with a false start, a restart and long pauses, and the phone's own speech recognition
/// listens to it. It proves the path from sound to first cut. It says nothing about how well real voices are heard.
@Suite("Listening to spoken words", .serialized, .timeLimit(.minutes(6))) struct SpeechTests {
    private static let take = """
        I stopped buying. [[slnc 600]] Wait. [[slnc 2200]] I stopped buying seven dollar lattes. [[slnc 500]] \
        This is Sweet Coffee. [[slnc 2600]] Use code bean fifteen. [[slnc 1800]] Ice, milk, done.
        """

    @Test func aSpokenTakeBecomesAFirstCut() async throws {
        let sound = TestClip.folder.appendingPathComponent("take.wav")
        let say = Process()
        say.executableURL = URL(fileURLWithPath: "/usr/bin/say")
        say.arguments = ["-o", sound.path, "--data-format=LEI16@22050", Self.take]
        try say.run()
        say.waitUntilExit()
        try #require(say.terminationStatus == 0)

        let words: [HeardWord]
        do {
            words = try await NewestOnly().words(in: sound, locale: Locale(identifier: "en_US"))
        } catch {
            print("SPEECH: not available on this Mac (\(error)), so nothing was checked")
            return
        }
        print("SPEECH: heard \(words.map { "\($0.text)@\(String(format: "%.2f", $0.range.start.seconds))" }.joined(separator: " "))")
        let heard = words.map(\.text).joined(separator: " ").lowercased()
        #expect(heard.contains("sweet coffee"))
        #expect(heard.contains("lattes"))

        let duration = try #require(MediaTime(try await AVURLAsset(url: sound).load(.duration)))
        let asset = SourceAsset(id: "take", fileName: "take.wav", duration: duration, hasAudio: true)
        let project = try await FootageAnalyst(listener: NewestOnly()).project(for: ProcessingJob(title: "Spoken", clips: [JobClip(asset: asset)]),
                                                         originals: { _ in sound }, locale: Locale(identifier: "en_US"))
        for moment in project.state.report(in: project.material) {
            print("SPEECH: \(String(format: "%5.2f to %5.2f", moment.segment.range.start.seconds, moment.segment.range.end.seconds)) \(moment.status) “\(moment.segment.transcript)”")
        }
        print("SPEECH: \(String(format: "%.1f s became %.1f s", duration.seconds, project.timeline.duration.seconds))")
        #expect(project.timeline.duration < duration - .seconds(4))
        let kept = project.timeline.keptWords(in: project.material).map { SpokenText.tokens($0.word.text).joined() }.joined(separator: " ")
        // It's often heard as "weight". Either way it's muttering between two tries at the same line.
        #expect(!kept.contains("wait") && !kept.contains("weight"))
        #expect(project.material.segments.allSatisfy { !$0.transcript.hasPrefix(".") })
        #expect(kept.contains("lattes"))
        #expect(project.timeline.clippedWords(in: project.material).isEmpty)
    }
}
#endif
