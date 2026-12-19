import Foundation
import Testing
@testable import TrimCore

/// Word times that take in the silence beside a word, checked against what can be heard.
@Suite("Pauses hidden inside words") struct PauseTests {
    /// Two lines with a pause of 1.1 seconds. The word before it claims `late` of the pause, and the word after it `early`.
    private func shoot(late: Double = 0, early: Double = 0, lastWord: Float = -18, room: Float = -60,
                       extra: (Double) -> Float? = { _ in nil }) throws -> (cut: FirstCut, quiet: Double) {
        func word(_ text: String, _ start: Double, _ end: Double) -> HeardWord {
            HeardWord(text: text, range: MediaRange(start: MediaTime(rounding: start), end: MediaTime(rounding: end)), confidence: 0.9)
        }
        let said: [(String, Double, Double)] = [("This", 0.5, 0.8), ("works", 0.84, 1.2), ("beautifully", 1.24, 2.0),
                                                ("every", 3.1, 3.4), ("morning", 3.44, 4.0)]
        let words = said.enumerated().map { index, item in
            word(item.0, item.1 - (index == 3 ? early : 0), item.2 + (index == 2 ? late : 0))
        }
        let levels = (0..<225).map { index -> Float in
            let time = Double(index) * 0.02 + 0.01
            if let level = extra(time) { return level }
            guard let index = said.firstIndex(where: { $0.1 < time && time < $0.2 }) else { return room }
            return index == 2 ? lastWord : -18
        }
        let asset = SourceAsset(id: "clip", fileName: "clip.mov", duration: .milliseconds(4500), hasAudio: true)
        let cut = try FirstCutBuilder.build([ClipEvidence(asset: asset, words: words, loudness: LoudnessTrack(step: .milliseconds(20), decibels: levels))])
        // How much of the pause between 2.0 and 3.1 seconds is still in the cut.
        let quiet = cut.timeline.clips.reduce(0) { $0 + max(0, min($1.source.end.seconds, 3.1) - max($1.source.start.seconds, 2.0)) }
        return (cut, quiet)
    }

    /// As on the owner's iPhone: the word before the pause ran on for more than half a second.
    @Test(arguments: [0.0, 0.2, 0.56, 0.9, 1.1]) func aLateEndingDoesNotHideThePause(_ late: Double) throws {
        let (cut, quiet) = try shoot(late: late)
        #expect(quiet < 0.5)
        #expect(cut.heard == "This works beautifully every morning")
    }

    @Test func anEarlyStartDoesNotHideThePause() throws {
        #expect(try shoot(late: 0.4, early: 0.5).quiet < 0.55)
    }

    @Test func aClickInThePauseIsNotPartOfTheWord() throws {
        #expect(try shoot(late: 0.9) { (2.4..<2.44).contains($0) ? -40 : nil }.quiet < 0.5)
    }

    /// Nothing that can be heard is ever lost, and nor is the softest end of a word.
    @Test func everySoundStaysIn() throws {
        let (cut, _) = try shoot(late: 0.9) { (2.0..<2.3).contains($0) ? -38 : nil }
        #expect(cut.timeline.timelineTime(forSource: .milliseconds(2300), in: "clip") != nil)
    }

    @Test func aWordTooSoftToHearKeepsItsTimes() throws {
        let (cut, _) = try shoot(late: 0.4, lastWord: -58)
        #expect(cut.timeline.timelineTime(forSource: .milliseconds(2350), in: "clip") != nil)
    }

    /// In a loud room silence can't be told from talking, so the times stand.
    @Test func aLoudRoomProvesNothing() throws {
        #expect(try shoot(late: 0.56, room: -24).quiet > 0.6)
    }
}
