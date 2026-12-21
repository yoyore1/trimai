import Foundation
import Testing
@testable import TrimCore

/// Writes a transcript the way a recogniser would. Each entry is a line and the silence after it.
struct Take {
    var words: [HeardWord] = []
    var cursor = 0

    init(startsAt: Int = 500) { cursor = startsAt }

    @discardableResult
    mutating func say(_ line: String, then silence: Int = 100, word: Int = 220, gap: Int = 60,
                      confidence: Double? = 0.9) -> MediaRange {
        let start = cursor
        for text in line.split(separator: " ") {
            let range = MediaRange(start: .milliseconds(Int64(cursor)), end: .milliseconds(Int64(cursor + word)))
            words.append(HeardWord(text: String(text), range: range, confidence: confidence))
            cursor += word + gap
        }
        let end = cursor - gap
        cursor = end + silence
        return MediaRange(start: .milliseconds(Int64(start)), end: .milliseconds(Int64(end)))
    }

    var duration: MediaTime { .milliseconds(Int64(cursor)) }

    func evidence(id: AssetID = "clip", motion: [MotionSample] = [], loudness: LoudnessTrack? = nil,
                  marks: [MediaTime] = []) -> ClipEvidence {
        ClipEvidence(asset: SourceAsset(id: id, fileName: "\(id).mov", duration: duration, hasAudio: true),
                     words: words, loudness: loudness, motion: motion, marks: marks)
    }
}

func still(_ range: MediaRange) -> MotionSample { MotionSample(range: range, amount: 0.001) }
func busy(_ range: MediaRange) -> MotionSample { MotionSample(range: range, amount: 0.2) }
func gap(_ after: MediaRange, _ before: MediaRange) -> MediaRange { MediaRange(start: after.end, end: before.start) }

extension FirstCut {
    func project() throws -> ProjectDocument { try ProjectDocument(title: "Test", material: material, firstCut: state) }
    var timeline: Timeline { state.timeline(in: material) }
    /// What is heard, in order.
    var heard: String { timeline.keptWords(in: material).map(\.word.text).joined(separator: " ") }
    func segment(saying text: String) -> SourceSegment? { material.segments.first { $0.transcript == text } }
}

@Suite("First cut from real speech") struct FirstCutTests {
    /// The coffee shoot as a transcript, with nothing marked up by hand.
    @Test func coffeeScriptIsUnderstoodWithoutTheManifest() throws {
        var take = Take()
        take.say("I stopped buying wait.", then: 3000)
        let a = take.say("I stopped buying seven-dollar lattes.", then: 500)
        take.say("Use code BEAN15.", then: 700)
        take.say("One more time.", then: 700)
        take.say("You make this at home?", then: 500)
        let brand = take.say("This is Sweet Coffee.", then: 3400)
        let ending = take.say("Ice. Milk. Done.", then: 600)
        let cut = try FirstCutBuilder.build([take.evidence(motion: [still(MediaRange(start: .seconds(2), end: .seconds(4))),
                                                                    busy(gap(brand, ending))])])

        let opening = try #require(cut.material.opening)
        #expect(opening.takes.map { cut.material.segment($0)?.transcript }
            == ["I stopped buying seven-dollar lattes.", "You make this at home?"])
        #expect(opening.needsReview)
        #expect(cut.heard == "I stopped buying seven-dollar lattes. Use code BEAN15. This is Sweet Coffee. Ice. Milk. Done.")
        let falseStart = try #require(cut.segment(saying: "I stopped buying wait."))
        let cue = try #require(cut.segment(saying: "One more time."))
        #expect(cut.state.edits[falseStart.id]?.reason == .falseStart)
        #expect(cut.state.edits[cue.id]?.reason == .restart)

        let pour = try #require(cut.material.segments.first { $0.kind == .action })
        #expect(pour.range.start >= brand.end && pour.range.end <= ending.start)
        #expect(cut.timeline.clip(for: pour.id) != nil)
        #expect(cut.timeline.clips[0].source.start <= a.start)

        // The same review as the sample: the second hook drops the code, and it can come back.
        var project = try cut.project()
        try project.apply([.setBrief(BriefReader.brief(from: "Say \"Use code BEAN15\""))], summary: "Brief")
        #expect(project.briefResults.count == 1 && !project.briefResults[0].needsAttention)
        try project.apply([.chooseTake(group: "opening", take: opening.takes[1])], summary: "Second hook")
        guard case .missing(let recovery?) = project.briefResults[0].status else {
            Issue.record("The line should be recoverable"); return
        }
        try project.apply([.restoreRange(recovery.segmentID)], summary: "Restore")
        #expect(!project.briefResults[0].needsAttention)
        #expect(project.timeline.keptWords(in: project.material).map(\.word.text).joined(separator: " ")
            .hasPrefix("You make this at home?"))
    }

    @Test func cleanTakeLosesNothing() throws {
        var take = Take(startsAt: 60)
        take.say("Here is how I clean my espresso machine.", then: 180)
        take.say("First you take out the basket.", then: 200)
        take.say("Then you rinse it with hot water.", then: 60)
        let cut = try FirstCutBuilder.build([take.evidence()])
        #expect(cut.timeline.duration == take.duration)
        #expect(cut.timeline.joins.isEmpty)
        #expect(try cut.project().reviewItems.isEmpty)
    }

    @Test func pausesShrinkToThePaceAndComeBack() throws {
        var take = Take(startsAt: 0)
        let first = take.say("I love this cup", then: 1200)
        let second = take.say("because it stays warm", then: 0)
        let cut = try FirstCutBuilder.build([take.evidence()])
        func silenceLeft(_ state: EditState) throws -> MediaTime {
            let words = state.timeline(in: cut.material).keptWords(in: cut.material)
            let last = try #require(words.last { first.contains($0.word.range) })
            let next = try #require(words.first { second.contains($0.word.range) })
            return next.range.start - last.range.end
        }
        var state = cut.state
        #expect(try silenceLeft(state) == .milliseconds(220))
        state.pace = .tight
        // Without any sound to go by, the words keep the room they need.
        #expect(try silenceLeft(state) == .milliseconds(140 + 80))
        state.pace = .relaxed
        #expect(try silenceLeft(state) == .milliseconds(300))

        let pause = try #require(cut.material.segments.first { $0.kind == .silence })
        var kept = try cut.state.applying([.restoreRange(pause.id)], origin: .creator, material: cut.material)
        #expect(try silenceLeft(kept) == .milliseconds(1200))
        kept.pace = .tight
        #expect(try silenceLeft(kept) == .milliseconds(1200))
    }

    @Test func wordEdgesAreNeverCut() throws {
        var take = Take()
        for line in ["So this is the first part", "wait", "So this is the first part of the story", "and it goes on",
                     "for quite a while", "until it ends."] { take.say(line, then: 340, gap: 10) }
        let lastWord = try #require(take.words.last)
        for pace in Pace.allCases {
            var style = EditStyle()
            style.pace = pace
            let cut = try FirstCutBuilder.build([take.evidence()], style: style)
            #expect(cut.timeline.clippedWords(in: cut.material).isEmpty)
            #expect(cut.timeline.clips.contains { $0.source.end > lastWord.range.end })
        }
    }

    @Test func aSoftEndingKeepsItsTail() throws {
        var take = Take(startsAt: 200)
        let line = take.say("Listen to this", then: 2000)
        take.say("Nice.", then: 200)
        // The voice fades over 250 ms after the recogniser says the word ended.
        let levels = (0..<Int(take.duration.seconds * 50)).map { index -> Float in
            let time = MediaTime.milliseconds(Int64(index * 20))
            let isVoice = take.words.contains { $0.range.contains(time) }
            let isFading = time >= line.end && time < line.end + .milliseconds(250)
            return isVoice ? -18 : isFading ? -30 : -62
        }
        let loudness = LoudnessTrack(step: .milliseconds(20), decibels: levels)
        let cut = try FirstCutBuilder.build([take.evidence(loudness: loudness)])
        let phrase = try #require(cut.segment(saying: "Listen to this"))
        #expect(phrase.range.end >= line.end + .milliseconds(240))
    }

    @Test(arguments: [
        ["It works.", "It really works."],
        ["This is so good.", "This is so good."],
        ["I use it in the morning.", "I use it in the evening."],
        ["It costs twenty dollars a month.", "It costs thirty dollars a month."],
        ["You should buy this cup today.", "You should not buy this cup today."],
        ["Ice.", "Milk.", "Done."],
        ["I love it.", "I love it because it works."],
    ])
    func rhythmAndDifferentFactsAreNotRetakes(lines: [String]) throws {
        var take = Take()
        for line in lines { take.say(line, then: 500) }
        let cut = try FirstCutBuilder.build([take.evidence()])
        #expect(cut.material.takeGroups.isEmpty)
        #expect(cut.heard == lines.joined(separator: " "))
    }

    @Test func repeatedLineBecomesTakesAndAllStayAvailable() throws {
        var take = Take()
        take.say("Today I want to show you my favourite cup.", then: 400)
        take.say("It keeps coffee warm for six hours.", then: 1500)
        take.say("It keeps um coffee warm for six hours.", then: 1500)
        take.say("And it fits in my car.", then: 400)
        let cut = try FirstCutBuilder.build([take.evidence()])
        let group = try #require(cut.material.takeGroups.first)
        #expect(group.takes.count == 2 && group.id != TakeGroup.opening)
        // The later try has an "um" in it, so later isn't automatically better.
        #expect(cut.heard.contains("It keeps coffee warm for six hours.") && !cut.heard.contains("um"))
        let other = try cut.state.applying([.chooseTake(group: group.id, take: group.takes[1])], origin: .creator,
                                           material: cut.material)
        #expect(other.timeline(in: cut.material).keptWords(in: cut.material).contains { $0.word.text == "um" })
    }

    @Test func aRunOfRepeatedLinesStaysWithOnePerformance() throws {
        var take = Take()
        take.say("My skin was so dry last winter.", then: 400, confidence: 0.95)
        take.say("Then I found this little bottle.", then: 900, confidence: 0.5)
        take.say("Let me start over.", then: 900)
        take.say("My skin was so dry last winter.", then: 400, confidence: 0.8)
        take.say("Then I found this little bottle.", then: 500, confidence: 0.95)
        let cut = try FirstCutBuilder.build([take.evidence()])
        #expect(cut.material.takeGroups.count == 2)
        let chosen = cut.material.takeGroups.map { group in group.takes.firstIndex { $0 == cut.state.chosenTakes[group.id] } }
        #expect(chosen == [1, 1])
        #expect(cut.heard == "My skin was so dry last winter. Then I found this little bottle.")
    }

    @Test func aScriptHelpsChooseTheTake() throws {
        var take = Take()
        take.say("This serum makes my skin glow every morning.", then: 1200)
        take.say("This serum makes my skin glow every single morning.", then: 400)
        let script = "This serum makes my skin glow every morning."
        #expect(try FirstCutBuilder.build([take.evidence()], script: script).heard == script)
    }

    @Test func quietMomentsNeedAReasonToGo() throws {
        var take = Take()
        let before = take.say("Watch what happens now", then: 2000)
        let after = take.say("See that", then: 200)
        let quiet = gap(before, after)
        func keepsQuiet(_ motion: [MotionSample]) throws -> Bool {
            try FirstCutBuilder.build([take.evidence(motion: motion)]).material.segments.contains { $0.kind == .action }
        }
        #expect(try keepsQuiet([busy(quiet), still(before)]))
        #expect(try !keepsQuiet([still(quiet), still(before)]))

        // With nothing to go on, a long quiet stretch stays and gets flagged instead of vanishing.
        var long = Take()
        long.say("Watch what happens now", then: 4000)
        long.say("See that", then: 200)
        let items = try FirstCutBuilder.build([long.evidence()]).project().openReviewItems
        #expect(items.contains { if case .quietMoment = $0.kind { true } else { false } })
    }

    @Test func pouringSoundCountsAsAReason() throws {
        var take = Take()
        let before = take.say("Watch this", then: 2500)
        let after = take.say("Perfect", then: 300)
        let quiet = gap(before, after)
        let levels = (0..<Int(take.duration.seconds * 50)).map { index -> Float in
            let time = MediaTime.milliseconds(Int64(index * 20))
            if take.words.contains(where: { $0.range.contains(time) }) { return -18 }
            return quiet.contains(time) && index % 3 != 0 ? -34 : -64
        }
        let loudness = LoudnessTrack(step: .milliseconds(20), decibels: levels)
        let cut = try FirstCutBuilder.build([take.evidence(motion: [still(quiet)], loudness: loudness)])
        #expect(cut.material.segments.contains { $0.kind == .action })
    }

    @Test func keepMarksAreProtectedFromTheStart() throws {
        var take = Take()
        let before = take.say("Look at the texture", then: 2200)
        take.say("So smooth", then: 200)
        let mark = before.end + .milliseconds(1800)
        let motion = [still(MediaRange(start: before.end, end: mark))]
        let cut = try FirstCutBuilder.build([take.evidence(motion: motion, marks: [mark])])
        let kept = try #require(cut.material.segments.first { $0.kind == .action })
        #expect(cut.state.isProtected(kept.id))
        #expect(throws: EditError.protected(kept.id)) {
            try cut.state.applying([.removeRange(kept.id)], origin: .automatic, material: cut.material)
        }
    }

    @Test func silentAndWordlessClipsAreNeverEmptied() throws {
        let silent = SourceAsset(id: "silent", fileName: "silent.mov", duration: .seconds(9), hasAudio: false)
        let cut = try FirstCutBuilder.build([ClipEvidence(asset: silent, words: [])])
        // Only the shake of starting and stopping the recording goes.
        #expect(cut.timeline.duration == .milliseconds(8200))
        #expect(try cut.project().openReviewItems.isEmpty)

        var mumbles = Take()
        mumbles.say("um", then: 400)
        mumbles.say("uh", then: 400)
        #expect(try FirstCutBuilder.build([mumbles.evidence()]).timeline.duration > .zero)
    }

    @Test func withoutATranscriptOnlyLongSilencesGo() throws {
        let asset = SourceAsset(id: "clip", fileName: "clip.mov", duration: .seconds(12), hasAudio: true)
        // Talking from 1 to 4 and 7 to 11 seconds, with a half-second breath at 2.
        let levels = (0..<600).map { index -> Float in
            let second = Double(index) / 50
            let isTalking = (1..<4).contains(second) && !(2..<2.5).contains(second) || (7..<11).contains(second)
            return isTalking ? -20 : -60
        }
        let step = MediaTime.milliseconds(20)
        let cut = try FirstCutBuilder.build([ClipEvidence(asset: asset, words: nil,
                                                          loudness: LoudnessTrack(step: step, decibels: levels))])
        #expect(cut.material.takeGroups.isEmpty)
        #expect(cut.timeline.duration < .seconds(9) && cut.timeline.duration > .seconds(7))
        #expect(cut.timeline.timelineTime(forSource: .milliseconds(2200), in: "clip") != nil)

        // In a noisy room loudness proves nothing, so nothing is cut.
        let cafe = (0..<600).map { Float(-30 + ($0 % 5)) }
        let noisy = try FirstCutBuilder.build([ClipEvidence(asset: asset, words: nil,
                                                            loudness: LoudnessTrack(step: step, decibels: cafe))])
        #expect(noisy.timeline.duration == .seconds(12))
    }

    @Test func twoClipsJoinInOrderAndShareTakes() throws {
        var first = Take()
        first.say("This little bottle changed my whole routine.", then: 300)
        var second = Take()
        second.say("This little bottle changed my whole routine.", then: 300)
        second.say("I use it every night.", then: 300)
        let cut = try FirstCutBuilder.build([first.evidence(id: "one"), second.evidence(id: "two")])
        #expect(cut.material.takeGroups.count == 1)
        #expect(cut.heard == "This little bottle changed my whole routine. I use it every night.")
    }

    /// Some recognisers hand back a full stop as a word of its own, timed with the next line.
    @Test func looseFullStopsJoinTheWordBefore() throws {
        var take = Take()
        take.say("I put it on every morning", then: 900)
        take.say(". My skin loves it", then: 700)
        take.say(".")
        let cut = try FirstCutBuilder.build([take.evidence()])
        #expect(cut.heard == "I put it on every morning. My skin loves it.")
        #expect(cut.material.segments.allSatisfy { !$0.transcript.hasPrefix(".") })
    }

    /// "Wait" often comes back as "weight". Between two tries at a line it goes, and it can be brought back.
    @Test(arguments: ["wait", "weight.", "what", "oh my god", "no no"]) func mutteringBetweenTriesGoes(_ mutter: String) throws {
        var take = Take()
        take.say("This is the only coffee", then: 700)
        take.say(mutter, then: 600)
        take.say("This is the only coffee I make at home.", then: 800)
        take.say("It takes two minutes.")
        var project = try FirstCutBuilder.build([take.evidence()]).project()
        #expect(project.heard == "This is the only coffee I make at home. It takes two minutes.")
        let said = try #require(project.material.segments.first { $0.transcript == mutter })
        #expect(project.state.edits[said.id]?.reason == .restart)
        try project.apply([.restoreRange(said.id)], summary: "Restored a moment")
        #expect(project.heard.contains(mutter))
    }

    /// The same words are part of the video when nothing was started again.
    @Test func theSameWordsStayInAnOrdinarySentence() throws {
        for line in ["What is the weight of this bag.", "Wait until you taste this one.", "No no and no I never buy it."] {
            var take = Take()
            take.say("I wanted to know something.", then: 800)
            take.say(line, then: 800)
            take.say("So I looked it up.")
            let cut = try FirstCutBuilder.build([take.evidence()])
            #expect(cut.heard == "I wanted to know something. \(line) So I looked it up.")
        }
    }

    /// A take said with a pause in it is several moments, but it's shown, swapped and moved as one line.
    @Test func aTakeInPiecesStaysTogether() throws {
        var take = Take()
        take.say("Let me show you something.", then: 900)
        take.say("This one lives", then: 600)
        take.say("next to my sink.", then: 2500)
        take.say("one more time", then: 1200)
        take.say("This one lives next", then: 600)
        take.say("to my sink.", then: 900)
        take.say("And I use it every day.")
        var project = try FirstCutBuilder.build([take.evidence()]).project()
        let whole = "Let me show you something. This one lives next to my sink. And I use it every day."
        #expect(project.heard == whole)
        let group = try #require(project.material.takeGroups.first)
        #expect(group.takes.map(project.material.transcript(ofTake:)) == Array(repeating: "This one lives next to my sink.", count: 2))

        let chosen = try #require(project.state.chosenTakes[group.id]), other = try #require(group.takes.first { $0 != chosen })
        let spare = try #require(project.material.line(ofTake: other).last)
        #expect(spare.id != other && project.material.take(including: spare.id) == other)
        #expect(project.state.report(in: project.material).first { $0.id == spare.id }?.status == .otherTake)
        // Every word is in the cut already, so there's nothing to ask.
        #expect(!project.reviewItems.contains { $0.kind == .droppedLine(spare.id) })

        try project.apply([.chooseTake(group: group.id, take: other)], summary: "Switched takes")
        #expect(project.heard == whole)
        try project.apply([.move(other, after: nil)], summary: "Moved a moment")
        #expect(project.heard == "This one lives next to my sink. Let me show you something. And I use it every day.")
        let last = try #require(project.material.segments.last { $0.transcript.hasPrefix("And I use") })
        try project.apply([.move(last.id, after: other)], summary: "Moved a moment")
        #expect(project.heard == "This one lives next to my sink. And I use it every day. Let me show you something.")
    }

    @Test func messyTimingsAreTidied() throws {
        func word(_ text: String, _ start: Int64, _ end: Int64) -> HeardWord {
            HeardWord(text: text, range: MediaRange(start: .milliseconds(start), end: .milliseconds(end)))
        }
        let words = [word("this", 900, 900), word("Try", 500, 1000), word("", 1200, 1300), word("now", 950, 1400),
                     word("late", 9000, 9100)]
        let asset = SourceAsset(id: "clip", fileName: "clip.mov", duration: .seconds(3), hasAudio: true)
        #expect(try FirstCutBuilder.build([ClipEvidence(asset: asset, words: words)]).heard == "Try this now")
    }

    @Test func selectionLimitsWhatIsUsed() throws {
        var take = Take(startsAt: 0)
        take.say("Skip this part please.", then: 1000)
        let wanted = take.say("Only use this part.", then: 1000)
        take.say("And not this.", then: 100)
        let asset = SourceAsset(id: "clip", fileName: "clip.mov", duration: take.duration, hasAudio: true)
        let selection = MediaRange(start: wanted.start - .milliseconds(300), end: wanted.end + .milliseconds(300))
        let cut = try FirstCutBuilder.build([ClipEvidence(asset: asset, selection: selection, words: take.words)])
        #expect(cut.heard == "Only use this part.")
        #expect(cut.material.segments.allSatisfy { selection.contains($0.range) })
    }
}
