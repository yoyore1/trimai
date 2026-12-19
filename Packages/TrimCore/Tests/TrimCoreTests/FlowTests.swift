import Foundation
import Testing
@testable import TrimCore

/// How much quiet is really heard between two lines, whatever the word times claim.
@Suite("Pauses that flow") struct FlowTests {
    private typealias Said = (text: String, start: Double, end: Double)

    /// `late` is how much of the pause after a line its last word claims. `extra` adds other sounds.
    private func build(_ said: [Said], lasts: Double, late: Double = 0, pace: Pace = .natural, room: Float = -60, leftOut: Set<Int> = [],
                       extra: (Double) -> Float? = { _ in nil }) throws -> FirstCut {
        let words = said.indices.flatMap { line -> [HeardWord] in
            let (text, start, end) = said[line]
            let parts = text.split(separator: " "), length = (end - start) / Double(parts.count)
            return parts.enumerated().map { index, part in
                let from = start + Double(index) * length, isLast = index == parts.count - 1
                return HeardWord(text: String(part), range: MediaRange(start: MediaTime(rounding: from),
                                 end: MediaTime(rounding: from + length + (isLast ? late : 0))), confidence: 0.9)
            }
        }
        let levels = (0..<Int(lasts * 50)).map { index -> Float in
            let time = Double(index) * 0.02 + 0.01
            if said.contains(where: { $0.start < time && time < $0.end }) { return -18 }
            return extra(time) ?? (room + Float(index % 3))
        }
        var style = EditStyle()
        style.pace = pace
        let asset = SourceAsset(id: "clip", fileName: "clip.mov", duration: MediaTime(rounding: lasts), hasAudio: true)
        return try FirstCutBuilder.build([ClipEvidence(asset: asset, words: words, loudness: LoudnessTrack(step: .milliseconds(20), decibels: levels))],
                                         style: style, choice: LineChoice(leftOut: leftOut))
    }

    /// How long the finished cut is quiet between two moments of the original.
    private func quiet(_ cut: FirstCut, after end: Double, before start: Double) throws -> Double {
        func place(_ time: Double) throws -> Double {
            try #require(cut.timeline.timelineTime(forSource: MediaTime(rounding: time), in: "clip")).seconds
        }
        return try place(start) - place(end - 0.001) - 0.001
    }

    private static let target: [Pace: (middle: Double, end: Double)] = [.relaxed: (0.3, 0.5), .natural: (0.22, 0.35), .tight: (0.14, 0.22)]

    @Test(arguments: Pace.allCases, [0.0, 0.1, 0.3, 0.8]) func everyPauseComesOutTheSame(_ pace: Pace, late: Double) throws {
        let said: [Said] = [("I drink this", 0.5, 1.4), ("every single morning.", 2.6, 3.8), ("It tastes great", 5.4, 6.2), ("with some ice", 7.2, 8.1)]
        let cut = try build(said, lasts: 9, late: late, pace: pace)
        let target = try #require(Self.target[pace])
        for (index, wanted) in [(0, target.middle), (1, target.end), (2, target.middle)] {
            #expect(abs(try quiet(cut, after: said[index].end, before: said[index + 1].start) - wanted) < 0.03)
        }
        #expect(cut.timeline.clippedWords(in: cut.material).isEmpty)
    }

    /// A pause beside a line that went is measured to the line that is heard next.
    @Test(arguments: Pace.allCases) func aPauseBesideACutLineIsNoDifferent(_ pace: Pace) throws {
        let said: [Said] = [("I drink this every morning.", 0.5, 2.0), ("Hang on a minute", 3.0, 3.8), ("It tastes great.", 5.0, 5.9)]
        let cut = try build(said, lasts: 7, pace: pace, leftOut: [1])
        #expect(cut.heard == "I drink this every morning. It tastes great.")
        #expect(abs(try quiet(cut, after: 2.0, before: 5.0) - Self.target[pace]!.end) < 0.03)
    }

    /// Cutting costs a jump in the picture, so a pause that is nearly right stays as it was filmed.
    @Test func aPauseThatIsNearlyRightIsNotCut() throws {
        let cut = try build([("I drink this", 0.5, 1.4), ("every single morning.", 1.7, 2.9)], lasts: 4)
        #expect(cut.timeline.joins.isEmpty)
    }

    @Test(arguments: Pace.allCases) func aBreathStaysWhole(_ pace: Pace) throws {
        // In quietly from 2.32 to 2.54, and the line starts at 2.6.
        let cut = try build([("I drink this", 0.5, 1.4), ("every single morning.", 2.6, 3.8)], lasts: 5, pace: pace) { (2.32..<2.54).contains($0) ? -50 : nil }
        for time in [2.33, 2.44, 2.53] { #expect(cut.timeline.timelineTime(forSource: MediaTime(rounding: time), in: "clip") != nil) }
        // It is part of the pause, not added to it.
        #expect(try quiet(cut, after: 1.4, before: 2.6) < max(0.42, Self.target[pace]!.middle + 0.03))
    }

    /// The breath goes with the line it was for.
    @Test func aBreathBeforeACutLineGoesToo() throws {
        let said: [Said] = [("I drink this every morning.", 0.5, 2.0), ("Hang on a minute", 3.0, 3.8), ("It tastes great.", 5.0, 5.9)]
        let cut = try build(said, lasts: 7, leftOut: [1]) { (2.7..<2.94).contains($0) ? -50 : nil }
        #expect(cut.timeline.timelineTime(forSource: .milliseconds(2800), in: "clip") == nil)
    }

    /// A fan or a street is not one long breath.
    @Test func steadyNoiseIsNotABreath() throws {
        let cut = try build([("I drink this", 0.5, 1.4), ("every single morning.", 2.6, 3.8)], lasts: 5, room: -44)
        #expect(abs(try quiet(cut, after: 1.4, before: 2.6) - 0.22) < 0.03)
    }

    /// A last "t" can come a moment after the rest of its word.
    @Test func theEndOfAWordIsNotLost() throws {
        let cut = try build([("I drink this", 0.5, 1.4), ("every single morning.", 2.6, 3.8)], lasts: 5, pace: .tight) { (1.46..<1.5).contains($0) ? -30 : nil }
        #expect(cut.timeline.timelineTime(forSource: .milliseconds(1490), in: "clip") != nil)
    }

    /// When the voice can't be told from the room, the words keep all the room they had.
    @Test func aLoudRoomLosesNothing() throws {
        let cut = try build([("I drink this", 0.5, 1.4), ("every single morning.", 2.6, 3.8)], lasts: 5, pace: .tight, room: -24)
        for time in [1.53, 2.53] { #expect(cut.timeline.timelineTime(forSource: MediaTime(rounding: time), in: "clip") != nil) }
    }

    /// A project from before pauses were measured opens to exactly the cut it had.
    @Test func anOlderProjectKeepsItsPauses() throws {
        let cut = try build([("I drink this", 0.5, 1.4), ("every single morning.", 2.6, 3.8)], lasts: 5)
        let json = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(cut.material)) as? [String: Any])
        var older = json
        older["segments"] = try #require(json["segments"] as? [[String: Any]]).map { $0.filter { $0.key != "quiet" } }
        let material = try JSONDecoder().decode(SourceMaterial.self, from: JSONSerialization.data(withJSONObject: older))
        let pause = try #require(material.segments.first { $0.kind == .silence && $0.range.start > .seconds(1) && $0.range.end < .seconds(3) })
        for (pace, kept) in [(Pace.relaxed, 400), (.natural, 160)] {
            var state = cut.state
            state.pace = pace
            #expect(state.timeline(in: material).clip(for: pause.id)?.source.duration == .milliseconds(Int64(kept)))
        }
        var state = cut.state
        state.pace = .tight
        #expect(state.timeline(in: material).clip(for: pause.id) == nil)
        // A new one remembers what was measured.
        #expect(try JSONDecoder().decode(SourceMaterial.self, from: JSONEncoder().encode(cut.material)) == cut.material)
    }
}
