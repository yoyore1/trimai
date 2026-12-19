import Foundation
import Testing
@testable import TrimCore

/// How a video begins: someone saying hello twice, and the quiet before the first line.
@Suite("The start of a video") struct StartTests {
    private func firstCut(_ take: Take, motion: [MotionSample] = [], loudness: LoudnessTrack? = nil, marks: [MediaTime] = []) throws -> FirstCut {
        try FirstCutBuilder.build([take.evidence(motion: motion, loudness: loudness, marks: marks)])
    }
    /// The quiet the owner asked for before the first word.
    private let third = MediaTime.milliseconds(333)
    private func start(_ cut: FirstCut) -> MediaTime? { cut.timeline.clips.first?.source.start }
    private func openings(_ cut: FirstCut) -> TakeGroup? { cut.material.takeGroup(TakeGroup.opening) }

    // MARK: Starting over

    /// The first real video: the same line again, after stopping halfway through a word that was heard as another one.
    @Test func aLineThatStopsMidWordIsTheSameLine() throws {
        var take = Take()
        take.say("Hi everyone, how are you?", then: 250)
        take.say("This week we are going to be testing this blam", then: 3800)
        let second = take.say("Hi everyone, how are you?", then: 250)
        take.say("This week we are going to be testing this blanket. It is so soft.", then: 600)
        let cut = try firstCut(take)
        #expect(cut.heard == "Hi everyone, how are you? This week we are going to be testing this blanket. It is so soft.")
        #expect(start(cut) == second.start - third)
    }

    @Test func aWordBrokenOffInTheMiddleOfAVideoIsTheSameLineToo() throws {
        var take = Take()
        take.say("I found this last summer.", then: 500)
        take.say("You can take it on every single adven", then: 1500)
        take.say("You can take it on every single adventure.", then: 500)
        #expect(try firstCut(take).heard == "I found this last summer. You can take it on every single adventure.")
    }

    /// A line stopped and said again after a short pause. The recogniser heard the first try as a question.
    @Test(arguments: ["?", ".", ""], [200, 400, 600, 900]) func aShortPauseBeforeTheNextTryIsEnough(_ mark: String, pause: Int) throws {
        for inside in [0, 450, 900] {
            var take = Take()
            take.say("I love this blanket.", then: 500)
            take.say("So what the blanket does\(mark)", then: pause)
            take.say("So what the blanket does,", then: inside)
            take.say("it keeps you warm all night.", then: 500)
            let cut = try firstCut(take)
            #expect(cut.heard == "I love this blanket. So what the blanket does, it keeps you warm all night.")
        }
    }

    @Test(arguments: ["I love this one. I love this one so much.", "This is the best. This is the best blanket ever.",
                      "Would you like a blanket? Would you want a pillow?", "It is warm when you wake up. It is soft when you wake up."])
    func saidAgainForEffectStays(_ lines: String) throws {
        var take = Take()
        let parts = lines.components(separatedBy: CharacterSet(charactersIn: ".?")).filter { !$0.isEmpty }
        let mark = lines.contains("?") ? "?" : "."
        take.say("Here is the blanket.", then: 500)
        take.say(parts[0] + mark, then: 400)
        take.say(parts[1].trimmingCharacters(in: .whitespaces) + mark, then: 500)
        #expect(try firstCut(take).heard == "Here is the blanket. " + lines)
    }

    @Test(arguments: [("I would give this one to my cousin", "I would give this one to my brother."),
                      ("I would wear this one in the rain", "I would wear this one in the snow."),
                      ("This one costs you about 20", "This one costs you about 200.")])
    func anotherWordIsAnotherLine(_ first: String, _ second: String) throws {
        var take = Take()
        take.say("I found this last summer.", then: 500)
        take.say(first, then: 1500)
        take.say(second, then: 500)
        #expect(try firstCut(take).heard == "I found this last summer. \(first) \(second)")
    }

    @Test func helloAgainMeansStartingOver() throws {
        var take = Take()
        take.say("Hey guys, so I was walking", then: 400)
        take.say("and then I", then: 3000)
        let second = take.say("Hey guys, welcome to my kitchen.", then: 400)
        take.say("We are making soup.", then: 600)
        let cut = try firstCut(take)
        #expect(cut.heard == "Hey guys, welcome to my kitchen. We are making soup.")
        #expect(start(cut) == second.start - third)

        // Nothing is lost: the first try is another opening, and the creator is asked to look.
        let opening = try #require(openings(cut))
        #expect(opening.takes.count == 2)
        #expect(opening.needsReview)
        var state = cut.state
        state.chosenTakes[opening.id] = opening.takes[0]
        let other = state.timeline(in: cut.material).keptWords(in: cut.material).map(\.word.text).joined(separator: " ")
        #expect(other == "Hey guys, so I was walking and then I We are making soup.")
    }

    @Test func theLastOfThreeHellosWins() throws {
        var take = Take()
        take.say("Hi everyone, today is", then: 1200)
        take.say("Hello everyone, I wanted to", then: 1200)
        take.say("Hey everyone, this is my garden.", then: 400)
        take.say("It took two years.", then: 600)
        let cut = try firstCut(take)
        #expect(cut.heard == "Hey everyone, this is my garden. It took two years.")
        #expect(openings(cut)?.takes.count == 3)
    }

    @Test func oneHelloIsLeftAlone() throws {
        var take = Take()
        take.say("Hey guys, welcome to my kitchen.", then: 900)
        take.say("We are making soup.", then: 900)
        take.say("Hey Siri, set a timer.", then: 900)
        take.say("Hey, that smells good.", then: 600)
        let cut = try firstCut(take)
        #expect(cut.heard == take.words.map(\.text).joined(separator: " "))
        #expect(openings(cut) == nil)
    }

    @Test func helloInTheSameBreathIsLeftAlone() throws {
        var take = Take()
        take.say("Hey guys, my sister says hi.", then: 350)
        take.say("Hi everyone, that was her.", then: 600)
        #expect(try firstCut(take).heard == take.words.map(\.text).joined(separator: " "))
    }

    /// Thirty words before the second hello could be the video itself.
    @Test func aLongFirstPartIsNeverDropped() throws {
        var take = Take()
        take.say("Hey guys, welcome to my kitchen.", then: 400)
        take.say("First we chop three onions and a carrot.", then: 400)
        take.say("Then everything goes in the big pot with some salt.", then: 400)
        take.say("Leave that alone for an hour.", then: 1500)
        take.say("Hey guys, quick update from the garden.", then: 600)
        #expect(try firstCut(take).heard == take.words.map(\.text).joined(separator: " "))
    }

    // MARK: The quiet before the first line

    @Test func aMovingStartIsTrimmedToAThirdOfASecond() throws {
        var take = Take(startsAt: 4300)
        let line = take.say("This is my garden.", then: 600)
        let cut = try firstCut(take, motion: [busy(MediaRange(start: .zero, end: line.start))])
        #expect(start(cut) == line.start - third)
        #expect(cut.state.edits.values.contains { $0.choice == .removed && $0.reason == .deadAir })
    }

    @Test func aShortStartStaysWhole() throws {
        var take = Take(startsAt: 300)
        take.say("This is my garden.", then: 600)
        #expect(start(try firstCut(take)) == .zero)
    }

    @Test func aMarkedStartStays() throws {
        var take = Take(startsAt: 4300)
        let line = take.say("This is my garden.", then: 600)
        #expect(start(try firstCut(take, motion: [busy(MediaRange(start: .zero, end: line.start))], marks: [.seconds(2)])) == .zero)
    }

    /// Something sizzling in a pan isn't a quiet start.
    @Test func aStartWithSoundStays() throws {
        var take = Take(startsAt: 4000)
        take.say("This is my kitchen.", then: 3000)
        let steps = Int(take.duration.seconds / 0.02)
        let loudness = LoudnessTrack(step: .milliseconds(20), decibels: (0..<steps).map { index in
            let time = Double(index) * 0.02
            return time < 3 ? -25 : time >= 4 && time < 5.1 ? -15 : -60
        })
        #expect(start(try firstCut(take, loudness: loudness)) == .zero)
    }

    @Test func aStartWithoutWordsIsTrimmedToo() throws {
        let loudness = LoudnessTrack(step: .milliseconds(20), decibels: (0..<400).map { $0 < 200 ? -60 : -15 })
        let asset = SourceAsset(id: "clip", fileName: "clip.mov", duration: .seconds(8), hasAudio: true)
        let cut = try FirstCutBuilder.build([ClipEvidence(asset: asset, words: nil, loudness: loudness)])
        #expect(start(cut) == .seconds(4) - third)
    }

    /// A quiet moment between two lines still needs a reason to go.
    @Test func aMovingPauseLaterOnStays() throws {
        var take = Take(startsAt: 3000)
        let first = take.say("This is my garden.", then: 4000)
        let second = take.say("It took two years.", then: 600)
        let cut = try firstCut(take, motion: [busy(gap(first, second))])
        let pause = try #require(cut.material.segments.first { $0.kind == .action && $0.range.start >= first.end })
        #expect(cut.timeline.segmentIDs.contains(pause.id))
    }
}
