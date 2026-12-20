import Foundation
import Testing
@testable import TrimCore

private func ms(_ a: Int64, _ b: Int64) -> MediaRange { MediaRange(start: .milliseconds(a), end: .milliseconds(b)) }

private func say(_ text: String, _ segment: String, from: Int64) -> [Word] {
    text.split(separator: " ").enumerated().map { index, word in
        let start = from + Int64(index) * 300
        return Word(id: WordID("\(segment)-\(index)"), text: String(word), range: ms(start, start + 240))
    }
}

/// Three sentences in one moment, a pause, then one more.
private func chat(_ first: String = "I tried this serum. My cousin got married. It works in days.") throws -> ProjectDocument {
    let words = say(first, "a", from: 100)
    let end = Int64(first.split(separator: " ").count) * 300 + 200
    let material = try SourceMaterial(assets: [SourceAsset(id: "c", fileName: "c.mov", duration: .seconds(20), hasAudio: true)], segments: [
        SourceSegment(id: "a", assetID: "c", range: ms(0, end), kind: .speech, title: "a", words: words),
        SourceSegment(id: "p", assetID: "c", range: ms(end, end + 1200), kind: .silence, title: "Pause"),
        SourceSegment(id: "b", assetID: "c", range: ms(end + 1200, end + 3200), kind: .speech, title: "b", words: say("Link is down below.", "b", from: end + 1300)),
    ])
    return try ProjectDocument(title: "Chat", material: material, firstCut: EditState(order: [.segment("a"), .segment("p"), .segment("b")]))
}

private func film(_ text: String, _ id: AssetID = "new") -> (SourceAsset, [SourceSegment]) {
    let words = say(text, "\(id)", from: 100)
    let end = Int64(words.count) * 300 + 200
    return (SourceAsset(id: id, fileName: "\(id).mov", duration: .milliseconds(end), hasAudio: true, origin: .pickup),
            [SourceSegment(id: SegmentID("\(id)-1"), assetID: id, range: ms(0, end), kind: .speech, title: text, words: words)])
}

extension ProjectDocument {
    /// What is played from the original recording, to the exact instant.
    fileprivate var filmed: [MediaRange] { timeline.clips.filter { $0.assetID == "c" }.map(\.source) }
    fileprivate var said: String { timeline.keptWords(in: material).map(\.word.text).joined(separator: " ") }
}

@Suite("Film another hook") struct HookTests {
    @Test func itWaitsBesideTheFirstUntilItsPicked() throws {
        var project = try chat()
        let before = project.timeline
        let (asset, segments) = film("Stop buying serums.")
        let id = try project.addHook(asset, segments: segments)
        #expect(project.timeline == before && project.hook?.number == 1 && project.hook?.count == 2)
        #expect(project.state.hookChoices(in: project.material) == [.first, .filmed(id)])
        // Only the first sentence was marked, because nothing says the hook is longer.
        #expect(project.state.hooks?.replaced.map(\.range) == [ms(0, 1270)])

        try project.apply(project.state.using(.filmed(id), in: project.material), summary: "Hook 2")
        #expect(project.said == "Stop buying serums. My cousin got married. It works in days. Link is down below.")
        #expect(project.hook?.number == 2 && project.exportFileName.contains("Hook2"))
        // Every line after the hook is the same footage, to the instant.
        #expect(project.filmed == before.clips.map(\.source).flatMap { $0.removing([ms(0, 1270)]) })
        let copy = try JSONDecoder().decode(ProjectDocument.self, from: JSONEncoder().encode(project))
        try copy.validate()
        #expect(copy == project)

        try project.apply(project.state.using(.first, in: project.material), summary: "Hook 1")
        #expect(project.timeline == before)
        for _ in 0..<3 { try project.undo() }
        #expect(project.timeline == before && project.hook == nil && project.state.hooks == nil)
    }

    @Test func moreOrFewerLinesCanGo() throws {
        var project = try chat()
        let candidates = project.state.hookCandidates(in: project.material)
        // The last sentence isn't offered. A hook has to lead into something.
        #expect(candidates.map(\.text) == ["I tried this serum.", "My cousin got married.", "It works in days."])
        let (asset, segments) = film("Stop buying serums.")
        let id = try project.addHook(asset, segments: segments)
        try project.apply([.setHookLines(candidates.prefix(2).map(\.line)), .chooseHook(id)], summary: "Hook 2")
        #expect(project.said == "Stop buying serums. It works in days. Link is down below.")
        try project.apply([.setHookLines([])], summary: "Keep everything")
        #expect(project.said == "Stop buying serums. I tried this serum. My cousin got married. It works in days. Link is down below.")
        #expect(throws: EditError.self) { try project.apply([.setHookLines([HookLine(asset: "c", range: ms(0, 450))])], summary: "Half a word") }
        #expect(throws: EditError.unknownHook) { try project.apply([.chooseHook("gone")], summary: "x") }
        // Picking it again later keeps the choice of lines that was made before.
        try project.apply([.setHookLines(candidates.prefix(2).map(\.line)), .chooseHook(nil)], summary: "Back")
        #expect(project.state.hookCandidates(in: project.material) == candidates)
        try project.apply([.chooseHook(id)], summary: "Again")
        #expect(project.said == "Stop buying serums. It works in days. Link is down below.")
    }

    @Test func aWordOrTwoIsNotAWholeHook() throws {
        let project = try chat("Stop scrolling. You need to see this. It works in days.")
        #expect(project.state.suggestedHook(in: project.material).count == 2)
    }

    @Test func otherEditsStayAndAReplacedLineCanComeBack() throws {
        var project = try chat()
        let married = try #require(project.state.sentences(in: project.material).first { $0.text.hasPrefix("My cousin") })
        try project.apply(project.state.cutting(married, in: project.material), summary: "Cut")
        try project.apply([.zoom("b", Zoom(percent: 125)), .setSpeed(125)], summary: "More")
        let (asset, segments) = film("Stop buying serums. Really.")
        let id = try project.addHook(asset, segments: segments)
        try project.apply([.chooseHook(id)], summary: "Hook 2")
        #expect(project.said == "Stop buying serums. Really. It works in days. Link is down below.")
        #expect(project.state.edits["b"]?.zoom?.percent == 125)

        let replaced = try #require(project.state.sentences(in: project.material).first { $0.text == "I tried this serum." })
        #expect(replaced.isReplaced && !replaced.isInCut && !replaced.isOtherTake)
        try project.apply(project.state.restoring(replaced, in: project.material), summary: "Back")
        #expect(project.said == "Stop buying serums. Really. I tried this serum. It works in days. Link is down below.")
        // A sentence of the hook that isn't playing swaps the hook, like any other take.
        try project.apply([.chooseHook(nil)], summary: "Hook 1")
        let other = try #require(project.state.sentences(in: project.material).first { $0.text == "Stop buying serums." })
        #expect(other.isOtherTake && project.state.restoring(other, in: project.material) == [.chooseHook(id)])
        // The new hook can be edited like anything else.
        try project.apply([.chooseHook(id)], summary: "Hook 2")
        let really = try #require(project.state.sentences(in: project.material).first { $0.text == "Really." })
        try project.apply(project.state.cutting(really, in: project.material), summary: "Cut")
        #expect(project.said.hasPrefix("Stop buying serums. I tried"))
        let at = try #require(project.material.segment("new-1")?.splitPoint(near: .milliseconds(700)))
        try project.apply([.split("new-1", at: at)], summary: "Split")
        #expect(project.state.chosenHook?.segments.count == 2)
        try project.apply([.chooseHook(nil)], summary: "Hook 1")
        #expect(project.said.hasPrefix("I tried"))
    }

    /// The sample was filmed with two hooks. A third one hides whichever of them plays.
    @Test func itWorksBesideTakesThatWereFilmedTogether() throws {
        var project = try coffee()
        let takes = try #require(project.material.opening?.takes)
        let start = project.timeline
        let takeWords = project.material.transcript(ofTake: takes[0])
        let after = String(project.heard.dropFirst(takeWords.count))
        let (asset, segments) = film("Your coffee is lying to you.")
        let id = try project.addHook(asset, segments: segments)
        #expect(project.hook?.number == 1 && project.hook?.count == takes.count + 1)
        for take in takes {
            try project.apply(project.state.using(.take(take), in: project.material), summary: "Take")
            #expect(project.heard.hasPrefix(project.material.transcript(ofTake: take)))
            try project.apply(project.state.using(.filmed(id), in: project.material), summary: "New")
            #expect(project.heard.hasPrefix("Your coffee is lying to you.") && !project.heard.contains(project.material.transcript(ofTake: take)))
        }
        try project.apply(project.state.using(.take(takes[0]), in: project.material), summary: "First")
        #expect(project.timeline == start && project.heard == takeWords + after)
        // Pip can do it too.
        guard case .suggestion(let answer) = PipInterpreter(project: project).reply(to: "use hook 3") else { Issue.record("No answer"); return }
        #expect(answer.proposal.operations == [.chooseHook(id)])
    }

    /// Quiet at both ends, a first try that breaks off, a long pause, and a hand that reaches for the phone.
    @Test func aNewHookIsCutLikeAWholeVideo() throws {
        var take = Take(startsAt: 3000)
        take.say("Stop buying", then: 900)
        take.say("Stop buying serums until you hear this.", then: 2500)
        let last = take.say("Most of them are just water.", then: 4000)
        let after = MediaRange(start: last.end, end: take.duration)
        let evidence = take.evidence(id: "new", motion: [busy(after)])
        let segments = try FirstCutBuilder.build([evidence]).hook
        var project = try chat()
        let id = try project.addHook(evidence.asset, segments: segments)
        #expect(project.material.words(of: .filmed(id), in: project.state) == "Stop buying serums until you hear this. Most of them are just water.")
        try project.apply([.chooseHook(id)], summary: "Hook 2")
        #expect(project.said == "Stop buying serums until you hear this. Most of them are just water. My cousin got married. It works in days. Link is down below.")
        let hook = project.timeline.clips.filter { $0.assetID == "new" }
        // A third of a second before the first word, and nothing after the last one.
        let first = try #require(project.timeline.keptWords(in: project.material).first?.range.start)
        #expect(first.seconds > 0.2 && first.seconds < 0.4)
        #expect(hook.allSatisfy { $0.source.end <= last.end + .milliseconds(400) })
        let spoken = hook.reduce(0) { $0 + $1.duration.seconds }
        #expect(spoken < 5, "\(spoken) seconds")
        // What was left out is still there to bring back, also after the hook was undone and added again.
        let left = try #require(segments.first { $0.leftOut != nil && $0.transcript == "Stop buying" })
        try project.apply(project.state.bringingBack(left.id, in: project.material), summary: "Back")
        #expect(project.said.hasPrefix("Stop buying Stop buying"))
        while project.state.hooks != nil { try project.undo() }
        #expect(project.lines(of: "new") == segments)
        try project.validate()
        #expect(try JSONDecoder().decode(ProjectDocument.self, from: JSONEncoder().encode(project)) == project)
    }

    @Test func aPickupAndAnotherVersionStillWork() throws {
        var project = try chat()
        let (asset, segments) = film("Stop buying serums.")
        let id = try project.addHook(asset, segments: segments)
        try project.apply([.chooseHook(id)], summary: "Hook 2")
        let (more, lines) = film("Use code TEN.", "pick")
        try project.addPickup(more, segments: lines, after: "a")
        #expect(project.said == "Stop buying serums. My cousin got married. It works in days. Use code TEN. Link is down below.")
        let first = project.currentVersionID
        try project.makeVersion()
        try project.apply([.chooseHook(nil)], summary: "Hook 1")
        try project.open(first)
        #expect(project.said.hasPrefix("Stop buying"))
        try project.validate()
    }
}

@Suite("Dragging parts on the strip") struct RearrangeTests {
    private func blocks() -> [MovableBlock] { [("a", 0, 4000), ("b", 4000, 5000), ("c", 5000, 10_000)].map { MovableBlock(id: $0.0, range: ms($0.1, $0.2)) } }

    /// Without the first one, the second is one second long and the third five.
    @Test(arguments: [(100, "abc"), (2000, "abc"), (2400, "abc"), (2600, "bac"), (5400, "bac"), (5600, "bca"), (9900, "bca")] as [(Int64, String)])
    func theOthersMakeRoom(middle: Int64, expected: String) {
        #expect(Rearrangement(blocks(), holding: "a", middle: .milliseconds(middle)).order.map(\.id.rawValue).joined() == expected)
    }

    @Test func droppingMovesExactlyThat() throws {
        var project = try coffee()
        let blocks = project.timeline.blocks(in: project.material)
        #expect(blocks.first?.range.start == .zero && blocks.last?.range.end == project.timeline.duration)
        #expect(zip(blocks, blocks.dropFirst()).allSatisfy { $0.range.end == $1.range.start })
        for held in blocks {
            let still = Rearrangement(blocks, holding: held.id, middle: held.range.start.halfway(to: held.range.end))
            #expect(still.operation(in: blocks) == nil)
            for place in stride(from: 0.0, through: project.timeline.duration.seconds, by: 1.3) {
                let next = Rearrangement(blocks, holding: held.id, middle: MediaTime(rounding: place))
                #expect(next.shifts.count == blocks.count)
                guard let operation = next.operation(in: blocks) else { continue }
                var copy = project
                try copy.apply([operation], summary: "Moved")
                #expect(copy.timeline.blocks(in: copy.material).map(\.id) == next.order.map(\.id))
                #expect(copy.timeline.duration == project.timeline.duration)
            }
        }
        try project.validate()
    }

    @Test func bringingBackPicksTheRightEdit() throws {
        let project = try coffee()
        #expect(project.state.bringingBack("B", in: project.material) == [.chooseTake(group: "opening", take: "B")])
        #expect(project.state.bringingBack("code", in: project.material) == [.restoreRange("code")])
    }
}

@Suite("Shape, light, overlays and sounds") struct LookTests {
    @Test func anUntouchedProjectIsWrittenAsBefore() throws {
        let text = String(decoding: try JSONEncoder().encode(chat()), as: UTF8.self)
        for new in ["framing", "light", "sounds", "hooks", "language", "spot", "onTop"] { #expect(!text.contains("\"\(new)\"")) }
    }

    @Test func uprightFootageKeepsItsWholePictureOnlyInAWideVideo() {
        let (upright, wide, feed) = (9.0 / 16, 16.0 / 9, 4.0 / 5)
        #expect(Framing().showsWhole(upright, in: wide))
        #expect(!Framing().showsWhole(upright, in: feed) && !Framing().showsWhole(upright, in: 1))
        // A wide video made vertical has always been cropped to the person in it.
        #expect(!Framing().showsWhole(wide, in: upright))
        #expect(Framing(showsWhole: true).showsWhole(wide, in: upright) && !Framing(showsWhole: false).showsWhole(upright, in: wide))
    }

    @Test func aNewShapeStartsInTheMiddle() throws {
        var project = try chat()
        try project.apply([.setShape(.portrait), .setFraming(Framing(x: 50, y: 10))], summary: "4:5")
        #expect(project.state.framing?.y == 10)
        try project.apply([.setShape(.portrait)], summary: "Same")
        #expect(project.state.framing?.y == 10)
        try project.apply([.setShape(.square)], summary: "1:1")
        #expect(project.state.framing == nil)
        #expect(throws: EditError.self) { try project.apply([.setFraming(Framing(x: 120))], summary: "x") }
    }

    @Test func lightIsForTheVideoOrOnePart() throws {
        var project = try chat()
        try project.apply([.setLight(Light(brightness: 30)), .light("b", Light(brightness: 10))], summary: "Light")
        #expect(project.state.light?.brightness == 30 && project.state.edits["b"]?.light?.brightness == 10)
        try project.apply([.light("b", .asFilmed)], summary: "As filmed")
        #expect(project.state.edits["b"]?.light == .asFilmed)
        try project.apply([.light("b", Light(brightness: 30))], summary: "Same as the rest")
        #expect(project.state.edits["b"]?.light == nil)
        try project.apply([.setLight(.asFilmed)], summary: "Off")
        #expect(project.state.light == nil)
        #expect(throws: EditError.self) { try project.apply([.setLight(Light(warmth: 101))], summary: "x") }
        // A suggestion can't change the light by itself.
        #expect(throws: EditError.self) { try project.state.applying([.setLight(Light(brightness: 10))], origin: .proposal, material: project.material) }
    }

    @Test func autoAdjustHelpsDarkPicturesAndLeavesGoodOnesAlone() {
        let good = LightReading(middle: 0.45, low: 0.08, high: 0.85, red: 0.5, blue: 0.4)
        #expect(good.suggestion == .asFilmed && !good.isTooDark)
        let dark = LightReading(middle: 0.12, low: 0.02, high: 0.4, red: 0.2, blue: 0.16)
        #expect(dark.isTooDark && dark.suggestion.brightness > 40)
        let studio = LightReading(middle: 0.12, low: 0.02, high: 0.8, red: 0.3, blue: 0.25)
        #expect(!studio.isTooDark && studio.suggestion.brightness < dark.suggestion.brightness)
        let pale = LightReading(middle: 0.8, low: 0.5, high: 0.97, red: 0.8, blue: 0.8)
        #expect(pale.suggestion.brightness < 0 && pale.suggestion.contrast > 0)
        let lamp = LightReading(middle: 0.45, low: 0.05, high: 0.85, red: 0.7, blue: 0.25)
        #expect(lamp.suggestion.warmth < 0)
        for middle in stride(from: 0.0, through: 1, by: 0.1) {
            let light = LightReading(middle: middle, low: 0, high: 1, red: middle, blue: 1 - middle).suggestion
            #expect(Light.limits.contains(light.brightness) && Light.limits.contains(light.contrast) && Light.limits.contains(light.warmth))
        }
    }

    private func song(_ seconds: Int64, at: SourcePoint? = nil, kind: AddedSound.Kind = .file) -> AddedSound {
        AddedSound(title: "Song", kind: kind, file: Insert.File(name: "s.m4a", duration: .seconds(60)), at: at, length: .seconds(seconds))
    }

    @Test func aHookThatWasUndoneCanComeBack() throws {
        var project = try chat()
        let (asset, segments) = film("Stop buying serums.")
        try project.addHook(asset, segments: segments)
        let with = project.state
        #expect(throws: EditError.self) { try project.addHook(asset, segments: segments) }
        try project.undo()
        #expect(!project.isUsing("new") && project.state.hooks == nil && project.lines(of: "new") == segments)
        try project.apply([.cutRange("a", ms(0, 1270))], summary: "Something else")
        try project.undo()
        try project.addHook(asset, segments: project.lines(of: "new"))
        #expect(project.state == with && project.isUsing("new") && project.material.assets.count == 2)
        try project.validate()
    }

    /// "Hello guys" became "Hey guys", and the line after it was said again in the new hook.
    @Test(arguments: [
        ("Hello guys. What's new here, it's your host. Today I try this serum.", "Hey guys. What's new here, it's your host."),
        ("Hello guys, what's new here? It's your host. Today I try this serum.", "Hey guys, what's new here? It's your host."),
        ("Hello guys, how are you? What's new here, it's your host. Today I try this serum.", "Hey guys whats new here everyone its your host."),
        ("Hello guys, what's new here? It's your host and today I try this serum.", "Hey guys, what's new here? It's your host."),
    ]) func aLineTheNewHookSaysItselfPlaysOnce(old: String, new: String) throws {
        var project = try chat(old)
        let before = project.timeline
        let (asset, segments) = film(new)
        let id = try project.addHook(asset, segments: segments)
        try project.apply(project.state.using(.filmed(id), in: project.material), summary: "Hook 2")
        let rest = old.contains("host and") ? "and today I try this serum." : "Today I try this serum."
        #expect(project.said == "\(new) \(rest) Link is down below.")
        let copy = try JSONDecoder().decode(ProjectDocument.self, from: JSONEncoder().encode(project))
        try copy.validate()
        #expect(copy == project)
        try project.apply(project.state.using(.first, in: project.material), summary: "Hook 1")
        #expect(project.timeline == before)
    }

    @Test func eachHookReplacesItsOwnLines() throws {
        var project = try chat("I tried this serum today. My cousin got married. It works in days.")
        let (plain, one) = film("Stop buying serums.", "one"), (long, two) = film("Stop buying serums. My cousin got married.", "two")
        let first = try project.addHook(plain, segments: one), second = try project.addHook(long, segments: two)
        try project.apply([.chooseHook(second)], summary: "Longer")
        #expect(project.said == "Stop buying serums. My cousin got married. It works in days. Link is down below.")
        try project.apply([.chooseHook(first)], summary: "Shorter")
        #expect(project.said == "Stop buying serums. My cousin got married. It works in days. Link is down below.")
        // The creator has the last word, for the hook it's about.
        try project.apply([.chooseHook(second), .setHookLines([], for: second)], summary: "Keep all")
        #expect(project.said.hasPrefix("Stop buying serums. My cousin got married. I tried"))
        try project.apply([.chooseHook(first)], summary: "Shorter")
        #expect(project.said == "Stop buying serums. My cousin got married. It works in days. Link is down below.")
        // The same words much later stay, and so does a line that's only a little alike.
        var other = try chat()
        let (asset, segments) = film("It works in days. My cousin moved to France.")
        try other.apply([.chooseHook(try other.addHook(asset, segments: segments))], summary: "x")
        #expect(other.said.hasSuffix("France. My cousin got married. It works in days. Link is down below."))
    }

    @Test func copiesStandBesideWhatTheyCameFrom() throws {
        var project = try chat()
        let at = SourcePoint(asset: "c", time: .milliseconds(100))
        let text = TextOverlay(text: "Hi", look: .accent, at: at, scale: 150)
        let copy = text.duplicate(from: Spot(x: 500, y: 200))
        #expect(copy.id != text.id && copy.spot == Spot(x: 500, y: 300) && copy.scale == 150 && copy.look == .accent && copy.at == at)
        #expect(text.duplicate(from: Spot(x: 500, y: 950)).spot!.y < 950)
        let photo = Insert(file: Insert.File(name: "p.img", duration: nil), at: at, length: .seconds(1), onTop: OnTop())
        #expect(photo.duplicate().onTop != photo.onTop && photo.duplicate().id != photo.id)
        try project.apply([.setText(text), .setText(copy), .setInsert(photo), .setInsert(photo.duplicate()), .setAddedSound(song(1))], summary: "Copies")
        let sound = project.state.placedSounds(in: project.material)[0]
        let next = sound.duplicate(in: project.state, of: project.material)
        try project.apply([.setAddedSound(next)], summary: "Copy")
        let placed = project.state.placedSounds(in: project.material)
        #expect(placed.count == 2 && abs((placed[1].range.start - sound.range.end).seconds) < 0.01)
        // Nothing fits after one that lasts to the end.
        try project.apply([.removeAddedSound(next.id), .setAddedSound(AddedSound(id: sound.item.id, title: "Song", kind: .file, file: sound.item.file, length: .seconds(60)))], summary: "Long")
        #expect(project.state.placedSounds(in: project.material)[0].duplicate(in: project.state, of: project.material).at == nil)
        try project.validate()
    }

    @Test func newLightControlsLeaveOldProjectsAlone() throws {
        let old = #"{"brightness":30,"contrast":-5,"warmth":0}"#
        let light = try JSONDecoder().decode(Light.self, from: Data(old.utf8))
        #expect(light == Light(brightness: 30, contrast: -5))
        let coder = JSONEncoder()
        coder.outputFormatting = .sortedKeys
        #expect(String(decoding: try coder.encode(light), as: UTF8.self) == old)
        let all = Light(highlights: -40, shadows: 60, saturation: 20)
        #expect(try JSONDecoder().decode(Light.self, from: coder.encode(all)) == all)
        var project = try chat()
        #expect(throws: EditError.self) { try project.apply([.setLight(Light(shadows: 140))], summary: "x") }
        // Whatever the sliders say, brighter stays brighter, and black and white stay put.
        for (shadows, highlights) in [(100, 100), (100, -100), (-100, 100), (-100, -100), (60, 0), (0, -60)] {
            let curve = Light(highlights: highlights, shadows: shadows).curve
            let tones = stride(from: 0.0, through: 1, by: 0.05).map { curve.0 * $0 + curve.1 * $0 * $0 + curve.2 * $0 * $0 * $0 }
            #expect(zip(tones, tones.dropFirst()).allSatisfy { $0 < $1 } && tones[0] == 0 && abs(tones.last! - 1) < 0.001)
        }
    }

    @Test func wordsKeepTheirPlaceAndSize() throws {
        var project = try chat()
        // Nothing new is written until it's used, so older projects keep their fingerprints.
        let plain = String(decoding: try JSONEncoder().encode(project.state), as: UTF8.self)
        #expect(!plain.contains("spot") && !plain.contains("scale"))
        try project.apply([.setCaptions(true), .setCaptionSpot(Spot(x: 300, y: 200), scale: 180)], summary: "Moved")
        #expect(project.state.captions.spot == Spot(x: 300, y: 200) && project.state.captions.scale == 180)
        #expect(project.state.style.captionScale == 180)
        // Choosing a usual place again keeps the size.
        try project.apply([.setCaptionPlacement(.top)], summary: "Top")
        #expect(project.state.captions.spot == nil && project.state.captions.scale == 180)
        try project.apply([.setCaptionSpot(nil, scale: 100)], summary: "Usual")
        #expect(project.state.captions.scale == nil)
        #expect(throws: EditError.self) { try project.apply([.setCaptionSpot(nil, scale: 900)], summary: "Huge") }
        let at = SourcePoint(asset: "c", time: .milliseconds(100))
        #expect(throws: EditError.self) { try project.apply([.setText(TextOverlay(text: "Hi", at: at, scale: 5))], summary: "Tiny") }
        try project.apply([.setText(TextOverlay(id: "t", text: "Hi", at: at, scale: 250))], summary: "Big")
        #expect(project.state.texts?.first?.scale == 250)
        try project.validate()
    }

    @Test func savedFilesRememberTheirQuality() throws {
        var project = try chat()
        let revision = project.version.currentRevisionID
        try project.recordExport(revision: revision, fileName: "a.mp4", duration: .seconds(1), date: Date(timeIntervalSince1970: 0))
        try project.recordExport(revision: revision, fileName: "a-4K.mp4", duration: .seconds(1), date: Date(timeIntervalSince1970: 0), quality: "ultra")
        let copy = try JSONDecoder().decode(ProjectDocument.self, from: JSONEncoder().encode(project))
        #expect(copy.exports.map(\.quality) == [nil, "ultra"])
    }

    @Test func soundsStartWithTheVideoOrStayWithTheirWords() throws {
        var project = try chat()
        let music = song(60)
        let sting = song(1, at: SourcePoint(asset: "c", time: .milliseconds(5200)))
        try project.apply([.setAddedSound(music), .setAddedSound(sting)], summary: "Sounds")
        #expect(project.state.placedSounds(in: project.material)[0].range == MediaRange(start: .zero, end: project.timeline.duration))
        #expect(project.insertedFiles == ["s.m4a"])
        let before = project.state.placedSounds(in: project.material)[1].range.start
        try project.apply([.cutRange("a", ms(0, 1270))], summary: "Cut")
        let placed = project.state.placedSounds(in: project.material)
        #expect(placed[0].range.start == .zero && placed[1].range.start < before)
        var quieter = music
        quieter.volume = 20
        try project.apply([.setAddedSound(quieter)], summary: "Quieter")
        #expect(project.state.sounds?.map(\.volume) == [20, 60])
        try project.apply([.removeAddedSound(music.id), .removeAddedSound(sting.id)], summary: "Gone")
        #expect(project.state.sounds == nil)
        var long = song(60)
        long.from = .seconds(1)
        #expect(throws: EditError.self) { try project.apply([.setAddedSound(long)], summary: "Too long") }
    }

    @Test func musicStepsBackWhileSomeoneTalks() {
        func placed(_ kind: AddedSound.Kind) -> Placed<AddedSound> { Placed(item: song(60, kind: kind), range: ms(0, 20_000)) }
        let levels = placed(.file).levels(talking: [ms(3000, 6000), ms(10_000, 12_000)])
        func level(_ at: Int64) -> Double { Placed<AddedSound>.level(at: .milliseconds(at), in: levels) }
        #expect(abs(level(1000) - 0.6) < 0.001 && abs(level(4000) - 0.15) < 0.001 && abs(level(8000) - 0.6) < 0.001 && abs(level(11_000) - 0.15) < 0.001)
        #expect(abs(level(15_000) - 0.6) < 0.001 && level(20_000) == 0)
        #expect(zip(levels, levels.dropFirst()).allSatisfy { $0.time < $1.time })
        let voice = placed(.voiceover).levels(talking: [ms(3000, 6000)])
        #expect(voice.filter { $0.level < 1 }.count == 1)
        // Talking from the first instant to the last.
        let under = placed(.file).levels(talking: [ms(0, 20_000)])
        #expect(under.allSatisfy { $0.level <= 0.151 })
    }

    @Test func aVoiceoverCountsAsTalking() throws {
        var project = try chat()
        let quiet = project.state.talking(in: project.material)
        let voice = AddedSound(title: "Voiceover", kind: .voiceover, file: Insert.File(name: "v.m4a", duration: .seconds(5)), length: .seconds(5))
        try project.apply([.setAddedSound(voice), .setSound(SoundSettings(volume: 0))], summary: "Voice")
        #expect(!quiet.isEmpty && project.state.talking(in: project.material) == [ms(0, 5000)])
    }

    @Test func overlaysStayInsideTheirLimits() throws {
        var project = try chat()
        let at = SourcePoint(asset: "c", time: .seconds(1))
        let logo = Insert(id: "l", file: Insert.File(name: "l.img", duration: nil), at: at, length: .seconds(2), onTop: OnTop(centre: Spot(x: 1500, y: -4), width: 5))
        #expect(logo.onTop == OnTop(centre: Spot(x: 1000, y: 0), width: 80))
        try project.apply([.setInsert(logo), .setText(TextOverlay(id: "t", text: "Hi", at: at, spot: Spot(x: 200, y: 700)))], summary: "On top")
        let copy = try JSONDecoder().decode(ProjectDocument.self, from: JSONEncoder().encode(project))
        #expect(copy == project && copy.state.texts?.first?.spot?.y == 700)
    }
}
