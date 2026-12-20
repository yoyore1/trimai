import Foundation
import Testing
@testable import TrimCore

/// Two moments. The first holds three sentences, so splitting and cutting by the words has something to do.
private func chat() throws -> ProjectDocument {
    var words: [Word] = []
    func say(_ text: String, _ segment: String, from: Int64) -> [Word] {
        text.split(separator: " ").enumerated().map { index, word in
            let start = from + Int64(index) * 300
            return Word(id: WordID("\(segment)-\(from)-\(index)"), text: String(word), range: MediaRange(start: .milliseconds(start), end: .milliseconds(start + 240)))
        }
    }
    words = say("I tried this serum. My cousin got married. It works in days.", "a", from: 100)
    let first = SourceSegment(id: "a", assetID: "c", range: MediaRange(start: .zero, end: .milliseconds(3800)), kind: .speech, title: "a", words: words)
    let pause = SourceSegment(id: "p", assetID: "c", range: MediaRange(start: .milliseconds(3800), end: .milliseconds(5000)), kind: .silence, title: "Pause")
    let second = SourceSegment(id: "b", assetID: "c", range: MediaRange(start: .milliseconds(5000), end: .milliseconds(7000)), kind: .speech, title: "b",
                               words: say("Link is down below.", "b", from: 5100))
    let material = try SourceMaterial(assets: [SourceAsset(id: "c", fileName: "c.mov", duration: .seconds(10), hasAudio: true)], segments: [first, pause, second])
    return try ProjectDocument(title: "Chat", material: material, firstCut: EditState(order: [.segment("a"), .segment("p"), .segment("b")]))
}

private func roundTrip(_ project: ProjectDocument) throws -> ProjectDocument {
    let copy = try JSONDecoder().decode(ProjectDocument.self, from: JSONEncoder().encode(project))
    try copy.validate()
    return copy
}

@Suite("Editing by hand") struct ExtrasTests {
    @Test func anUntouchedProjectIsWrittenAsBefore() throws {
        let text = String(decoding: try JSONEncoder().encode(chat()), as: UTF8.self)
        for new in ["splits", "speed", "sound", "texts", "inserts", "footage"] { #expect(!text.contains("\"\(new)\"")) }
        #expect(text.contains("\"material\""))
    }

    @Test func aSplitMakesTwoMomentsAndUndoTakesItBack() throws {
        var project = try chat()
        let whole = project.timeline.duration
        let at = try #require(project.material.segment("a")?.splitPoint(near: .milliseconds(1300)))
        try project.apply([.split("a", at: at)], summary: "Split")
        let second = Split(segment: "a", at: at).second
        #expect(project.heard == "I tried this serum. My cousin got married. It works in days. Link is down below." && project.timeline.duration == whole)
        #expect(project.material.segment("a")?.transcript == "I tried this serum.")
        // Both halves behave like any other moment.
        try project.apply([.zoom(second, Zoom(percent: 125)), .move(second, after: "b")], summary: "Moved")
        #expect(project.heard.hasPrefix("I tried this serum. Link is down below. My cousin"))
        #expect(project.state.edits["a"]?.zoom == nil)
        #expect(try roundTrip(project) == project)
        try project.apply([.removeRange(second)], summary: "Cut")
        #expect(project.heard == "I tried this serum. Link is down below.")
        for _ in 0..<3 { try project.undo() }
        #expect(project.material.segment(second) == nil && project.timeline.duration == whole)
        try project.redo()
        #expect(project.material.segment(second) != nil)
    }

    @Test func aSplitNeverCutsAWordAndKeepsWhatWasDone() throws {
        var project = try chat()
        #expect(throws: EditError.self) { try project.apply([.split("a", at: .milliseconds(200))], summary: "Split") }
        #expect(project.material.segment("p")?.splitPoint(near: .seconds(4)) == nil)
        try project.apply([.trimRange("a", to: MediaRange(start: .milliseconds(1250), end: .milliseconds(3800))), .zoom("a", Zoom(percent: 125))], summary: "Trim")
        let before = project.timeline
        let at = try #require(project.material.segment("a")?.splitPoint(near: .milliseconds(2500)))
        try project.apply([.split("a", at: at)], summary: "Split")
        #expect(project.timeline.duration == before.duration && project.heard.hasPrefix("My cousin got married. It works"))
        #expect(project.state.edits[Split(segment: "a", at: at).second]?.zoom?.percent == 125)
        // The trimmed part is still there to bring back.
        try project.apply([.restoreRange("a")], summary: "Back")
        #expect(project.heard.hasPrefix("I tried this serum. My cousin"))
    }

    @Test func splittingATakeKeepsBothHalvesTogether() throws {
        var project = try coffee()
        let group = try #require(project.material.opening)
        let chosen = try #require(project.state.chosenTakes[group.id])
        let at = try #require(project.material.segment(chosen).flatMap { $0.splitPoint(near: $0.range.start.halfway(to: $0.range.end)) })
        let before = project.heard
        try project.apply([.split(chosen, at: at)], summary: "Split")
        #expect(project.heard == before)
        let other = try #require(group.takes.first { $0 != chosen })
        try project.apply([.chooseTake(group: group.id, take: other)], summary: "Swap")
        #expect(project.timeline.clip(for: Split(segment: chosen, at: at).second) == nil)
        try project.apply([.chooseTake(group: group.id, take: chosen)], summary: "Swap")
        #expect(project.heard == before)
        #expect(try roundTrip(project) == project)
    }

    @Test func splittingAQuietMomentAsksNothingNew() throws {
        var project = try coffee()
        let before = project.openReviewItems
        let pour = try #require(project.material.segment("pour"))
        try project.apply([.split("pour", at: #require(pour.splitPoint(near: pour.range.start.halfway(to: pour.range.end))))], summary: "Split")
        #expect(project.openReviewItems == before)
    }

    @Test func draggingAnEdgeStaysBetweenItsNeighbours() throws {
        var project = try chat()
        try project.apply([.cutRange("a", MediaRange(start: .milliseconds(1250), end: .milliseconds(2450)))], summary: "Cut")
        let pieces = project.timeline.clips(for: "a").map(\.source)
        #expect(pieces.count == 2)
        let wider = MediaRange(start: .milliseconds(1850), end: pieces[1].end)
        try project.apply([.reshape("a", from: pieces[1], to: wider)], summary: "Wider")
        #expect(project.timeline.clips(for: "a").map(\.source) == [pieces[0], wider])
        #expect(throws: EditError.self) {
            try project.apply([.reshape("a", from: wider, to: MediaRange(start: .milliseconds(600), end: wider.end))], summary: "Too far")
        }
        // Closing the gap leaves one piece and no trace of a cut.
        try project.apply([.reshape("a", from: wider, to: MediaRange(start: pieces[0].end, end: wider.end))], summary: "Closed")
        #expect(project.state.edits["a"]?.holes == [] && project.state.edits["a"]?.trim == nil)
    }

    @Test func theStripPicksUpLinesWithTheirPauses() throws {
        var project = try chat()
        #expect(project.state.parts(in: project.material).map(\.segmentID) == ["a", "b"])
        try project.apply([.cutRange("a", MediaRange(start: .milliseconds(1250), end: .milliseconds(2450)))], summary: "Cut")
        let parts = project.state.parts(in: project.material)
        #expect(parts.map(\.segmentID) == ["a", "a", "b"] && parts[0].start == .zero && parts[2].end == project.timeline.duration)
        for (a, b) in zip(parts, parts.dropFirst()) { #expect(a.end == b.start) }
        #expect(project.timeline.movable(in: project.material) == ["a", "b"])

        // Dragging past a neighbour stops at it, and an edge in the middle of a word moves off it.
        let second = parts[1].clip
        #expect(project.state.dragging(second, isStart: true, to: .zero, in: project.material).start == .milliseconds(1250))
        for at in stride(from: Int64(0), through: 7000, by: 90) {
            for isStart in [true, false] {
                let next = project.state.dragging(second, isStart: isStart, to: .milliseconds(at), in: project.material)
                var copy = project
                try copy.apply([.reshape("a", from: second.source, to: next)], summary: "Drag")
                #expect(copy.timeline.clippedWords(in: copy.material).isEmpty)
            }
        }

        // Deleting one piece leaves the other, even when the moment is protected.
        try project.apply([.keepRange("a")], summary: "Protect")
        let first = project.state.parts(in: project.material)[0].clip
        try project.apply(project.state.removing(first, in: project.material), summary: "Delete")
        #expect(!project.heard.hasPrefix("I tried"))
        #expect(project.heard.hasSuffix("Link is down below."))
        try project.apply(project.state.removing(project.state.parts(in: project.material)[0].clip, in: project.material), summary: "Delete")
        if project.timeline.clip(for: "a") == nil { #expect(project.heard == "Link is down below.") }
    }

    @Test func everyVersionsClipsAreStillNeeded() throws {
        var project = try chat()
        let insert = Insert(id: "i", file: Insert.File(name: "photo.img", duration: nil), at: SourcePoint(asset: "c", time: .zero), length: .seconds(1))
        try project.apply([.setInsert(insert)], summary: "Photo")
        try project.makeVersion()
        try project.apply([.removeInsert("i")], summary: "No photo")
        #expect(project.insertedFiles == ["photo.img"])
    }

    @Test func newVideosStartWithACleanVoice() throws {
        var take = Take()
        take.say("This one has sound.", then: 400)
        #expect(try FirstCutBuilder.build([take.evidence()]).state.sound == SoundSettings(isClean: true))
    }

    @Test func edgesStayOutOfWords() throws {
        let moment = try #require(try chat().material.segment("a"))
        for at in stride(from: Int64(0), through: 3800, by: 37) {
            for isStart in [true, false] {
                let edge = moment.offWords(.milliseconds(at), isStart: isStart)
                #expect(moment.range.start <= edge && edge <= moment.range.end)
                #expect(!moment.words.contains { $0.range.start < edge && edge < $0.range.end })
            }
        }
    }

    @Test func cuttingByTheWordsGoesBothWays() throws {
        var project = try chat()
        func sentence(_ text: String) throws -> SpokenSentence { try #require(project.state.sentences(in: project.material).first { $0.text.hasPrefix(text) }) }
        #expect(project.state.sentences(in: project.material).map(\.text) == ["I tried this serum.", "My cousin got married.", "It works in days.", "Link is down below."])
        try project.apply(project.state.cutting(sentence("My cousin"), in: project.material), summary: "Cut")
        #expect(project.heard == "I tried this serum. It works in days. Link is down below.")
        try project.apply(project.state.cutting(sentence("I tried"), in: project.material), summary: "Cut")
        try project.apply(project.state.cutting(sentence("It works"), in: project.material), summary: "Cut")
        #expect(project.heard == "Link is down below.")
        // Only the one that was asked for comes back.
        try project.apply(project.state.restoring(sentence("My cousin"), in: project.material), summary: "Back")
        #expect(project.heard == "My cousin got married. Link is down below.")
        try project.apply(project.state.restoring(sentence("I tried"), in: project.material), summary: "Back")
        try project.apply(project.state.restoring(sentence("It works"), in: project.material), summary: "Back")
        #expect(try project.heard == chat().heard)
        // A protected moment can still be cut by hand.
        try project.apply([.keepRange("b")], summary: "Protect")
        try project.apply(project.state.cutting(sentence("Link"), in: project.material), summary: "Cut")
        #expect(!project.heard.contains("Link"))
    }

    @Test func aTrimmedSentenceComesBackWithoutItsNeighbour() throws {
        var project = try chat()
        try project.apply([.trimRange("a", to: MediaRange(start: .milliseconds(2470), end: .milliseconds(3800)))], summary: "Trim")
        let first = try #require(project.state.sentences(in: project.material).first)
        #expect(!first.isInCut)
        try project.apply(project.state.restoring(first, in: project.material), summary: "Back")
        #expect(project.heard == "I tried this serum. It works in days. Link is down below.")
    }

    @Test func speedChangesLengthsAndCaptionsTogether() throws {
        var project = try chat()
        let before = project.timeline
        try project.apply([.setCaptions(true), .setSpeed(200)], summary: "Fast")
        #expect(project.timeline.duration == before.duration.atSpeed(200))
        #expect(project.captionLines.allSatisfy { $0.range.end <= project.timeline.duration })
        try project.apply([.speed("b", 100)], summary: "One part as filmed")
        #expect(project.timeline.clip(for: "b")?.duration == .seconds(2))
        // The same instant, there and back.
        for clip in project.timeline.clips {
            let at = clip.start + .milliseconds(120)
            let source = try #require(project.timeline.sourceTime(at: at))
            #expect(project.timeline.timelineTime(forSource: source.time, in: source.asset) == at)
        }
        try project.apply([.setSpeed(100)], summary: "Normal")
        #expect(project.timeline == before)
        #expect(throws: EditError.self) { try project.apply([.setSpeed(400)], summary: "Too fast") }
    }

    @Test func textAndClipsStayWithTheirWords() throws {
        var project = try chat()
        let point = SourcePoint(asset: "c", time: .milliseconds(5100))
        let title = TextOverlay(id: "t", text: "  Link below ", at: point)
        let photo = Insert(id: "i", file: Insert.File(name: "photo.jpg", duration: nil), at: point, length: .seconds(1))
        try project.apply([.setText(title), .setInsert(photo)], summary: "Added")
        let at = try #require(project.state.placedTexts(in: project.material).first)
        #expect(at.item.text == "Link below" && at.range.start == project.timeline.timelineTime(forSource: point.time, in: "c"))
        #expect(at.range.end == project.timeline.duration)
        // Cutting something earlier moves it along.
        let sentence = project.state.sentences(in: project.material)[1]
        try project.apply(project.state.cutting(sentence, in: project.material), summary: "Cut")
        #expect(try #require(project.state.placedInserts(in: project.material).first).range.start == project.timeline.timelineTime(forSource: point.time, in: "c"))
        // Cutting its own words hides it until they come back.
        try project.apply([.removeRange("b")], summary: "Cut")
        #expect(project.state.placedTexts(in: project.material).isEmpty && project.state.texts?.count == 1)
        try project.undo()
        #expect(project.state.placedTexts(in: project.material).count == 1)
        #expect(try roundTrip(project) == project)
        try project.apply([.removeText("t"), .removeInsert("i")], summary: "Removed")
        #expect(project.state.texts == nil && project.state.inserts == nil)
        let clip = Insert(file: Insert.File(name: "clip.mov", duration: .seconds(2)), from: .seconds(1), at: point, length: .seconds(2))
        #expect(throws: EditError.self) { try project.apply([.setInsert(clip)], summary: "Past its end") }
    }

    @Test func wholeVideoStaysWholeWhenTheCutChanges() throws {
        var project = try chat()
        let point = SourcePoint(asset: "c", time: .milliseconds(100))
        let title = TextOverlay(id: "t", text: "Offer", at: point).throughout()
        let whole = project.timeline.duration
        let photo = Insert(id: "p", file: Insert.File(name: "p.jpg", duration: nil), at: point, length: .seconds(1)).throughout(whole)
        let short = Insert(id: "s", file: Insert.File(name: "s.mov", duration: .seconds(2)), from: .seconds(1), at: point, length: .seconds(1)).throughout(whole)
        let song = Insert.File(name: "song.m4a", duration: whole + .seconds(10))
        let music = AddedSound(id: "m", title: "Song", kind: .file, file: song, from: .seconds(4), at: point, length: .seconds(1)).throughout(whole)
        #expect(music.from == .seconds(4) && short.from == .zero)
        try project.apply([.setText(title), .setInsert(photo), .setInsert(short), .setAddedSound(music)], summary: "Whole")
        func check(_ project: ProjectDocument) {
            let all = MediaRange(start: .zero, end: project.timeline.duration)
            #expect(project.state.placedTexts(in: project.material).map(\.range) == [all])
            #expect(project.state.placedInserts(in: project.material).first { $0.item.id == "p" }?.range == all)
            #expect(project.state.placedInserts(in: project.material).first { $0.item.id == "s" }?.range == MediaRange(start: .zero, end: min(.seconds(2), all.end)))
            #expect(project.state.placedSounds(in: project.material).map(\.range) == [all])
        }
        check(project)
        // Even when the words it was added at are gone.
        let first = project.state.sentences(in: project.material)[0]
        try project.apply(project.state.cutting(first, in: project.material), summary: "Cut")
        #expect(project.timeline.duration < whole)
        check(project)
        #expect(try roundTrip(project) == project)
        #expect(title.duplicate(from: Spot(x: 500, y: 200)).isWhole == true)
    }

    @Test func changingSomethingKeepsItsRow() throws {
        var project = try chat()
        let point = SourcePoint(asset: "c", time: .milliseconds(100))
        var first = TextOverlay(id: "1", text: "One", at: point)
        try project.apply([.setText(first), .setText(TextOverlay(id: "2", text: "Two", at: point))], summary: "Added")
        first.text = "Uno"
        try project.apply([.setText(first)], summary: "Changed")
        #expect(project.state.texts?.map(\.text) == ["Uno", "Two"])
    }

    @Test func suggestionsCantUseTheHandTools() throws {
        let project = try chat()
        let point = SourcePoint(asset: "c", time: .zero)
        for operation in [EditOperation.setSound(SoundSettings(isClean: true)), .setText(TextOverlay(text: "Hi", at: point)), .removeText("t"), .removeInsert("i"),
                          .uncutRange("a", MediaRange(start: .zero, end: .seconds(1)))] {
            #expect(throws: EditError.self) { try project.preview(Proposal(baseRevision: project.version.currentRevisionID, operations: [operation])) }
        }
    }

    @Test func noCaptionLeavesOneWordBehind() throws {
        var take = Take()
        take.say("I usually put two drops on after my shower with warm water.", then: 400)
        let cut = try FirstCutBuilder.build([take.evidence()])
        var project = try ProjectDocument(title: "Serum", material: cut.material, firstCut: cut.state)
        for style in CaptionStyle.allCases {
            try project.apply([.setCaptions(true), .setCaptionStyle(style)], summary: "Captions")
            #expect(project.captionLines.flatMap(\.words).map(\.text).joined(separator: " ") == project.heard)
            if style == .word { #expect(project.captionLines.allSatisfy { $0.words.count == 1 }) } else {
                #expect(project.captionLines.allSatisfy { $0.words.count > 1 }, "\(style): \(project.captionLines.map(\.text))")
            }
        }
    }
}

@Suite("Asking Pip in your own words") struct PipQuestionTests {
    private func answer(_ text: String, to request: String = "cut the rambling", in project: ProjectDocument) -> PipAnswer? {
        PipQuestion.read(text, to: request, about: PipQuestion.lines(of: project), in: project)
    }
    private func edit(cut: [Int] = [], pace: String = "same", start: Int = 0, zoom: [Int] = [], captions: String = "same", kind: String = "edit") -> String {
        "{\"kind\":\"\(kind)\",\"cut\":\(cut),\"pace\":\"\(pace)\",\"start\":\(start),\"zoom\":\(zoom),\"captions\":\"\(captions)\",\"say\":\"I’d cut that.\"}"
    }
    private func plan(_ text: String, to request: String = "cut the rambling", in project: ProjectDocument) throws -> PipPlan {
        guard case .plan(let plan)? = answer(text, to: request, in: project) else { throw EditError.malformedProposal("no plan") }
        return plan
    }

    @Test func theTestAndTheAppAskTheSameThing() throws {
        let file = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../../scripts/pip-test/rules.md")
        #expect(try String(contentsOf: file, encoding: .utf8) == PipQuestion.rules)
    }

    @Test func theQuestionNumbersTheSentencesInTheCut() throws {
        let project = try chat()
        let lines = PipQuestion.lines(of: project)
        #expect(lines.map(\.text) == ["I tried this serum.", "My cousin got married.", "It works in days.", "Link is down below."])
        #expect(PipQuestion.prompt(for: "shorter", about: lines).contains("\n2. (1.2 s) My cousin got married.\n"))
    }

    @Test func aPlanCutsMovesAndZoomsSingleSentences() throws {
        var project = try chat()
        let plan = try plan(edit(cut: [2], pace: "tight", start: 3, zoom: [3], captions: "on"), in: project)
        let suggestion = try #require(PipQuestion.suggestion(plan, keeping: [], in: project))
        try project.accept(suggestion.proposal, summary: "Pip")
        #expect(project.heard == "It works in days. I tried this serum. Link is down below.")
        #expect(project.state.pace == .tight && project.state.captions.isOn)
        let first = try #require(project.timeline.clips.first?.segmentID)
        #expect(project.state.edits[first]?.zoom != nil && project.state.edits["a"]?.zoom == nil)
        try project.undo()
        #expect(try project.state == chat().state)
    }

    @Test func theCreatorCanKeepLines() throws {
        var project = try chat()
        let plan = try plan(edit(cut: [2, 3]), in: project)
        let kept = Set([plan.cuts[1].id])
        try project.accept(#require(PipQuestion.suggestion(plan, keeping: kept, in: project)).proposal, summary: "Pip")
        #expect(project.heard == "I tried this serum. It works in days. Link is down below.")
        #expect(try PipQuestion.suggestion(plan, keeping: Set(plan.cuts.map(\.id)), in: chat()) == nil)
    }

    @Test func theOpeningStaysUnlessSomeoneAsks() throws {
        let project = try chat()
        #expect(try plan(edit(cut: [1, 2]), to: "make it 5 seconds", in: project).cuts.map(\.text) == ["My cousin got married."])
        #expect(try plan(edit(cut: [1]), to: "cut the first line", in: project).cuts.count == 1)
        #expect(try plan(edit(cut: [1]), to: "take out the serum part", in: project).cuts.count == 1)
        #expect(try plan(edit(cut: [1], start: 3), to: "make it 5 seconds", in: project).cuts.count == 1)
        #expect(answer(edit(cut: [1]), to: "make it 5 seconds", in: project) == .say("I wouldn’t change anything for that."))
    }

    @Test func protectedLinesAreLeftAlone() throws {
        var project = try chat()
        try project.apply([.keepRange("b")], summary: "Protect")
        #expect(answer(edit(cut: [4]), in: project) == .say("The lines I’d cut are protected. Unlock them in Cuts first."))
        #expect(try plan(edit(cut: [2, 4]), in: project).locked == 1)
    }

    @Test(arguments: ["", "sure!", "{}", "{\"kind\":\"edit\",\"cut\":[9],\"pace\":\"same\",\"start\":0,\"zoom\":[],\"captions\":\"same\",\"say\":\"\"}",
                      "{\"kind\":\"edit\",\"cut\":[1,2,3,4],\"pace\":\"same\",\"start\":2,\"zoom\":[],\"captions\":\"same\",\"say\":\"\"}"])
    func badAnswersChangeNothing(text: String) throws {
        let project = try chat()
        if case .plan(let plan)? = answer(text, to: "cut the first", in: project) { #expect(PipQuestion.suggestion(plan, keeping: [], in: project) == nil) }
    }

    @Test func thePhoneOnlyKeepsWhatItsSureAbout() throws {
        let (talk, ad) = (try chat(), try coffee())
        for request in ["cut the part where I ramble", "make it shorter", "make it 5 seconds", "it feels slow", "add some music"] {
            #expect(!PipInterpreter(project: talk).reply(to: request).isCertain(for: request), "\(request)")
        }
        for request in ["put captions on", "tighten the pauses", "undo"] { #expect(PipInterpreter(project: talk).reply(to: request).isCertain(for: request), "\(request)") }
        #expect(PipInterpreter(project: ad).reply(to: "use my second opening").isCertain(for: "use my second opening"))
    }

    @Test func questionsAndRefusalsAreOnlyWords() throws {
        let project = try chat()
        #expect(answer(edit(cut: [2], kind: "ask"), in: project) == .say("I’d cut that."))
        #expect(answer(edit(kind: "none"), in: project) == .say("I’d cut that."))
    }
}
