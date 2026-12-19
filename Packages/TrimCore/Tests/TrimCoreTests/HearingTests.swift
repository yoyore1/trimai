import Foundation
import Testing
@testable import TrimCore

/// Loudness the way a phone measures it: a level every 20 milliseconds, with a room that is never perfectly still.
private func sound(_ parts: [(seconds: Double, level: Float)]) -> LoudnessTrack {
    var levels: [Float] = []
    for part in parts {
        for _ in 0..<Int((part.seconds * 50).rounded()) {
            let wobble = Float((levels.count * 7) % 5) - 2
            levels.append(part.level <= -95 ? part.level : part.level + wobble)
        }
    }
    return LoudnessTrack(step: .milliseconds(20), decibels: levels)
}

private let room: Float = -60
private let voice: Float = -20

private func piece(_ text: String, _ start: Double, _ length: Double = 0.2) -> HeardUpdate.Piece {
    HeardUpdate.Piece(text: text, start: start, length: length, confidence: 0.9)
}

/// What the recogniser sends while it is still listening: the words so far, with times that mean nothing.
private func guess(_ line: String) -> HeardUpdate {
    HeardUpdate(pieces: line.split(separator: " ").map { HeardUpdate.Piece(text: String($0), start: 0, length: 0) }, isSettled: false)
}

/// An answer it has made up its mind about, said at an ordinary pace from `start`.
private func settled(_ line: String, from start: Double) -> HeardUpdate {
    let pieces = line.split(separator: " ").enumerated().map { piece(String($1), start + Double($0) * 0.3) }
    return HeardUpdate(pieces: pieces, isSettled: true)
}

private func collect(_ updates: [HeardUpdate], length: Double, talking: [ClosedRange<Double>] = []) -> HeardCollector.Result {
    var collector = HeardCollector()
    for update in updates { collector.add(update) }
    return collector.words(length: length, talking: talking)
}

private func text(_ words: [HeardWord]) -> String { words.map(\.text).joined(separator: " ") }

@Suite("Finding where someone talks") struct SpeechSpanTests {
    @Test func talkingIsSplitAtPausesAndKeepsABreathOnEachSide() throws {
        let track = sound([(1, room), (2, voice), (0.3, room), (1.2, voice), (1.2, room), (1.3, voice), (2, room)])
        let spans = try #require(SpeechSpans.find(in: track))
        // The short pause is part of a sentence. The long one ends a stretch.
        #expect(spans == [MediaRange(start: .milliseconds(800), end: .milliseconds(4700)),
                          MediaRange(start: .milliseconds(5500), end: .milliseconds(7200))])
    }

    @Test func aClickIsNotTalking() throws {
        let track = sound([(1, room), (2, voice), (1.5, room), (0.04, voice), (1.5, room)])
        let spans = try #require(SpeechSpans.find(in: track))
        #expect(spans.count == 1)
        #expect(spans[0].end <= .milliseconds(3300))
    }

    @Test func stretchesNeverOverlap() throws {
        let track = sound([(0.1, room), (1, voice), (0.5, room), (1, voice), (0.5, room), (1, voice), (0.1, room)])
        let spans = try #require(SpeechSpans.find(in: track))
        #expect(spans.count == 3)
        for (a, b) in zip(spans, spans.dropFirst()) { #expect(a.end <= b.start) }
        #expect(spans[0].start == .zero)
    }

    @Test func aLoudRoomIsLeftWhole() {
        let track = sound([(2, -32), (3, -24), (2, -32)])
        #expect(SpeechSpans.find(in: track) == nil)
        let pieces = SpeechSpans.pieces(of: .seconds(7), loudness: track)
        #expect(pieces == [MediaRange(start: .zero, end: .seconds(7))])
    }

    @Test func someoneWhoNeverPausesIsDividedWhereTheyAreQuietest() throws {
        // Seventy seconds without a real pause, with a softer moment at 24 s and another at 50 s.
        let track = sound([(1, room), (23, voice), (0.3, -45), (25.7, voice), (0.3, -45), (19.7, voice), (1, room)])
        let spans = try #require(SpeechSpans.find(in: track))
        #expect(spans.count == 3)
        #expect(spans.allSatisfy { $0.duration <= .seconds(30) })
        #expect(abs(spans[0].end.seconds - 24.15) < 0.2)
        #expect(abs(spans[1].end.seconds - 50.15) < 0.2)
        for (a, b) in zip(spans, spans.dropFirst()) { #expect(a.end == b.start) }
    }

    /// A screen recording is silent before it plays. That must not make the room look quieter than it is.
    @Test func digitalSilenceDoesNotHideThePauses() throws {
        let track = sound([(2, -100), (0.5, -52), (2, voice), (1, -52), (2, voice), (0.5, -52), (2, -100)])
        let spans = try #require(SpeechSpans.find(in: track))
        #expect(spans.count == 2)
    }

    @Test func soundInsideAStretchIsMeasuredFromItsStart() {
        let track = sound([(1, room), (1, voice), (0.3, room), (1, voice), (1, room)])
        let talking = track.talking(in: MediaRange(start: .milliseconds(800), end: .milliseconds(3500)))
        #expect(talking.count == 2)
        #expect(abs(talking[0].lowerBound - 0.2) < 0.03 && abs(talking[0].upperBound - 1.2) < 0.03)
        #expect(abs(talking[1].lowerBound - 1.5) < 0.03 && abs(talking[1].upperBound - 2.5) < 0.03)
    }
}

@Suite("Reading the older recogniser's answers") struct HeardCollectorTests {
    /// The mistake that chopped up the first real video: every guess was taken for speech, all at time zero.
    @Test func guessesNeverBecomeWords() {
        let result = collect([guess("I"), guess("I stopped"), guess("I stopped buying"), guess("I stopped buying lattes"),
                              settled("I stopped buying lattes.", from: 0.4)], length: 2.2)
        #expect(text(result.words) == "I stopped buying lattes.")
        #expect(result.words.map(\.range.start) == [.milliseconds(400), .milliseconds(700), .milliseconds(1000), .milliseconds(1300)])
        #expect(result.estimated == 0)
        #expect(result.words.hasBelievableTiming)
    }

    /// After a pause it forgets the first line without ever settling it, then settles only what came after.
    @Test func aForgottenLineIsKeptWhereItsSoundIs() {
        let talking = [0.3...1.5, 2.6...4.0]
        let result = collect([guess("I"), guess("I stopped"), guess("I stopped buying wait"),
                              guess("this"), guess("this is"), guess("this is sweet coffee"),
                              settled("This is Sweet Coffee.", from: 2.7)], length: 4.3, talking: talking)
        #expect(text(result.words) == "I stopped buying wait This is Sweet Coffee.")
        #expect(result.estimated == 4)
        // The forgotten words sit in the first sound, in order, and nowhere near the second.
        let early = result.words.prefix(4)
        #expect(early.allSatisfy { $0.range.start >= .milliseconds(300) && $0.range.end <= .milliseconds(1500) })
        #expect(zip(early, early.dropFirst()).allSatisfy { $0.range.end <= $1.range.start })
        #expect(result.words[4].range.start == .milliseconds(2700))
        #expect(result.words.hasBelievableTiming)
    }

    @Test func eachSettledStretchIsKeptOnce() {
        let first = settled("I stopped buying.", from: 0.3)
        let second = settled("This is Sweet Coffee.", from: 2.7)
        let result = collect([guess("I stopped"), first, guess("this is"), second, second], length: 4.3)
        #expect(text(result.words) == "I stopped buying. This is Sweet Coffee.")
        #expect(result.estimated == 0)
    }

    /// The last answer of all often says the last stretch again, with its capitals and full stop added and its times nudged.
    @Test func aStretchSettledAgainIsKeptOnce() {
        let again = HeardUpdate(pieces: [piece("This", 2.72), piece("is", 3.01), piece("Sweet", 3.3), piece("Coffee.", 3.62)], isSettled: true)
        let result = collect([guess("I stopped"), settled("I stopped buying.", from: 0.3), guess("this is"),
                              settled("this is sweet coffee", from: 2.7), again], length: 4.3)
        #expect(text(result.words) == "I stopped buying. This is Sweet Coffee.")
        #expect(result.estimated == 0 && result.dropped == 0)
        #expect(result.words[3].range.start == .milliseconds(2720))
    }

    /// A line said twice is what this app is for, so a second take is never mistaken for the first one settled again.
    @Test func aRetakeInTheSameWordsIsKept() {
        let talking = [0.3...1.2, 2.4...3.3]
        // Counted from the start of the sound, and then from the start of each line.
        for second in [2.4, 0.25] {
            let result = collect([guess("I stopped"), settled("I stopped buying", from: 0.3), guess("I"), guess("I stopped"),
                                  settled("I stopped buying", from: second)], length: 3.6, talking: talking)
            #expect(text(result.words) == "I stopped buying I stopped buying")
            #expect(result.words.count == 6 && result.words[3].range.start >= .milliseconds(2400))
        }
    }

    @Test func aWordWithoutALengthLastsUntilTheNext() {
        let update = HeardUpdate(pieces: [piece("ice", 0.5, 0), piece("milk", 0.8, 0), piece("done", 1.4, 0)], isSettled: true)
        let words = collect([update], length: 2).words
        #expect(words.map(\.range.end) == [.milliseconds(800), .milliseconds(1150), .milliseconds(1750)])
        #expect(words.hasBelievableTiming)
    }

    /// Other versions keep everything and settle the whole transcript again at the end, sometimes with a word corrected.
    @Test func aWholeTranscriptReplacesItsParts() {
        let first = settled("I stopped buying weight", from: 0.3)
        let whole = HeardUpdate(pieces: settled("I stopped buying wait", from: 0.3).pieces + settled("this is sweet coffee", from: 2.7).pieces,
                                isSettled: true)
        let result = collect([first, guess("this is"), whole], length: 4.3)
        #expect(text(result.words) == "I stopped buying wait this is sweet coffee")
        #expect(result.estimated == 0)
    }

    /// The same line said twice is two lines, not one transcript settled twice.
    @Test func aRepeatedLineIsNotMistakenForTheWholeTranscript() {
        let result = collect([settled("I stopped buying", from: 0.3), settled("I stopped buying seven dollar lattes", from: 2.4)], length: 4.6)
        #expect(text(result.words) == "I stopped buying I stopped buying seven dollar lattes")
        #expect(result.words[3].range.start == .milliseconds(2400))
    }

    /// Some versions count each stretch from its own start. Those times can't be used, so the sound decides.
    @Test func timesThatStartAgainAreNotPutOnTopOfEarlierWords() {
        let talking = [0.3...1.4, 2.5...3.9]
        let result = collect([settled("I stopped buying.", from: 0.3), settled("This is Sweet Coffee.", from: 0.1)], length: 4.2, talking: talking)
        #expect(text(result.words) == "I stopped buying. This is Sweet Coffee.")
        #expect(result.estimated == 4)
        #expect(result.words[3].range.start >= .milliseconds(2500))
        #expect(zip(result.words, result.words.dropFirst()).allSatisfy { $0.range.start <= $1.range.start })
    }

    @Test func wordsWithNoSoundToBelongToAreLeftOut() {
        // Six words can't have been said in the fifth of a second that is left.
        let result = collect([guess("one two three four five six"), guess("go"), settled("Go.", from: 0.25)], length: 0.6, talking: [0.2...0.5])
        #expect(text(result.words) == "Go.")
        #expect(result.dropped == 6)
    }

    @Test func anAnswerThatNeverSettlesIsStillHeard() {
        let result = collect([guess("ice"), guess("ice milk"), guess("ice milk done")], length: 2, talking: [0.4...1.6])
        #expect(text(result.words) == "ice milk done")
        #expect(result.estimated == 3)
        #expect(result.words.first!.range.start >= .milliseconds(400) && result.words.last!.range.end <= .milliseconds(1600))
    }

    @Test func stackedTimesAreNotRealTimes() {
        #expect(!HeardCollector.hasRealTimes([piece("a", 0, 0), piece("b", 0, 0), piece("c", 0, 0)], within: 3))
        #expect(!HeardCollector.hasRealTimes([piece("a", 1.0), piece("b", 0.4)], within: 3))
        #expect(!HeardCollector.hasRealTimes([piece("a", 9)], within: 3))
        #expect(HeardCollector.hasRealTimes([piece("a", 0.2), piece("b", 0.5), piece("c", 0.8)], within: 3))
        #expect(HeardCollector.hasRealTimes([piece("no", 0, 0.3)], within: 3))
    }

    @Test func nothingHeardIsNothing() {
        #expect(collect([], length: 3).words.isEmpty)
        #expect(collect([HeardUpdate(pieces: [], isSettled: true)], length: 3).words.isEmpty)
    }
}

@Suite("Refusing times that can't be true") struct BelievableTimingTests {
    /// What the first real video produced: the same words many times over, stacked at the start of the clip.
    private func scrambled() -> [HeardWord] {
        var words: [HeardWord] = []
        let line = "so today I want to show you how I make my coffee at home".split(separator: " ").map(String.init)
        for count in 1...line.count {
            words += line.prefix(count).map { HeardWord(text: $0, range: MediaRange(start: .zero, end: .milliseconds(20))) }
        }
        return words
    }

    @Test func ordinarySpeechIsBelieved() {
        var take = Take()
        take.say("So today I want to show you how I make my coffee at home.", then: 600)
        take.say("It takes about a minute and it costs almost nothing.")
        #expect(take.words.hasBelievableTiming)
        #expect([HeardWord]().hasBelievableTiming)
    }

    @Test func wordsStackedOnOneInstantAreNot() {
        #expect(!scrambled().hasBelievableTiming)
    }

    /// With times like that the clip is cut on its silences alone, and the app says the words couldn't be read.
    @Test func aScrambledTranscriptNeverChopsUpTheClip() throws {
        let track = sound([(1.5, room), (4, voice), (2, room), (5, voice), (1.5, room)])
        let asset = SourceAsset(id: "clip", fileName: "clip.mov", duration: .seconds(14), hasAudio: true)
        let cut = try FirstCutBuilder.build([ClipEvidence(asset: asset, words: scrambled(), loudness: track)])
        #expect(cut.material.segments.allSatisfy { $0.words.isEmpty })
        // A pause can be shortened to a breath. Anything with sound in it stays in long pieces.
        let quiet = Set(cut.material.segments.filter { $0.kind == .silence }.map(\.id))
        let clips = cut.timeline.clips.filter { !quiet.contains($0.segmentID) }
        #expect(clips.allSatisfy { $0.source.duration >= .seconds(1) })
        // Both stretches of talking are still there, whole.
        #expect(clips.contains { $0.source.start <= .milliseconds(1500) && $0.source.end >= .milliseconds(5500) })
        #expect(clips.contains { $0.source.start <= .milliseconds(7500) && $0.source.end >= .milliseconds(12500) })
    }
}

@Suite("Notes from a test build") struct TestNotesTests {
    @Test func notesAreKeptInOrderAndReadBackAfterARestart() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("notes-\(UUID().uuidString).txt")
        defer { try? FileManager.default.removeItem(at: file) }
        try "from before".write(to: file, atomically: true, encoding: .utf8)
        TestNotes.keep(in: file)
        TestNotes.add("first")
        TestNotes.add("second")
        #expect(TestNotes.text.hasSuffix("from before\nfirst\nsecond"))
        let saved = try String(contentsOf: file, encoding: .utf8)
        #expect(saved.hasSuffix("first\nsecond"))
        TestNotes.clear()
        #expect(TestNotes.text.isEmpty)
    }
}
