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

    /// As Apple's newer recogniser did on the owner's iPhone: no gaps at all, so every pause was inside a word.
    enum Stretch: CaseIterable { case toTheNext, fromTheLast, half }
    @Test(arguments: Stretch.allCases, [0.0, 0.08]) func wordsThatLeaveNoGapsHideNothing(_ stretch: Stretch, tail: Double) throws {
        let said: [(String, Double, Double)] = [("Plant", 2.6, 2.9), ("the", 2.9, 3.0), ("seeds", 3.0, 3.5), ("today.", 5.6, 6.1),
                                                ("Water", 7.6, 7.9), ("them", 7.9, 8.2), ("weekly.", 10.4, 11.0)]
        let words = said.indices.map { index -> HeardWord in
            let (text, start, end) = said[index]
            let (last, next) = (index > 0 ? said[index - 1].2 : 0, index + 1 < said.count ? said[index + 1].1 : 13)
            let (from, to) = switch stretch {
            case .toTheNext: (start, next)
            case .fromTheLast: (last, end)
            case .half: ((last + start) / 2, (end + next) / 2)
            }
            return HeardWord(text: text, range: MediaRange(start: MediaTime(rounding: from), end: MediaTime(rounding: to)), confidence: 0.9)
        }
        // Most of this is silence, and a word's sound can carry on a little past its time.
        let levels = (0..<650).map { index -> Float in
            let time = Double(index) * 0.02 + 0.01
            return said.contains { $0.1 < time && time < $0.2 + tail } ? -20 : (index % 3 == 0 ? -47 : -50)
        }
        let asset = SourceAsset(id: "clip", fileName: "clip.mov", duration: .seconds(13), hasAudio: true)
        let moving = [MotionSample(range: MediaRange(start: .zero, end: .seconds(2)), amount: 0.2)]
        let cut = try FirstCutBuilder.build([ClipEvidence(asset: asset, words: words, loudness: LoudnessTrack(step: .milliseconds(20), decibels: levels),
                                                          motion: moving)])
        #expect(cut.heard == "Plant the seeds today. Water them weekly.")
        let start = try #require(cut.timeline.clips.first?.source.start.seconds)
        #expect(start > 2.1 && start < 2.4)
        // Up to 3.4 seconds can be heard. Three pauses, the start and the end may add a little each.
        #expect(cut.timeline.duration.seconds < 5.2)
        for word in said { #expect(cut.timeline.timelineTime(forSource: MediaTime(rounding: (word.1 + word.2) / 2), in: "clip") != nil) }
    }
}
