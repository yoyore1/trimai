import Foundation
import Testing
@testable import TrimCore

private func range(_ a: Int64, _ b: Int64) -> MediaRange { MediaRange(start: .milliseconds(a), end: .milliseconds(b)) }

/// The edit must fail with this error and leave the project exactly as it was.
private func refuses(_ error: EditError, _ project: ProjectDocument, _ edit: (inout ProjectDocument) throws -> Void,
                     sourceLocation: SourceLocation = #_sourceLocation) {
    var copy = project
    #expect(throws: error, sourceLocation: sourceLocation) { try edit(&copy) }
    #expect(copy == project, sourceLocation: sourceLocation)
}

@Suite("Protected moments and refused edits") struct ProtectionTests {
    @Test func protectedPourCanOnlyBeCutAfterUnlocking() throws {
        var project = try coffee()
        try project.apply([.keepRange("pour")], summary: "Keep")
        for origin in [EditOrigin.creator, .proposal, .automatic] {
            refuses(.protected("pour"), project) { try $0.apply([.removeRange("pour")], origin: origin, summary: "x") }
            refuses(.protected("pour"), project) {
                try $0.apply([.trimRange("pour", to: range(18000, 19000))], origin: origin, summary: "x")
            }
        }
        refuses(.manualOnly("unlock"), project) { try $0.apply([.unlock("pour")], origin: .proposal, summary: "x") }
        try project.apply([.unlock("pour"), .removeRange("pour")], summary: "Unlock and remove")
        #expect(project.timeline.duration == .seconds(10))
    }

    @Test func automaticCleanupCannotReverseTheCreator() throws {
        var project = try coffee()
        try project.apply([.removeRange("code"), .keepRange("pour"), .unlock("pour")], summary: "Decide")
        refuses(.creatorDecided("code"), project) { try $0.apply([.restoreRange("code")], origin: .automatic, summary: "x") }
        refuses(.creatorDecided("pour"), project) { try $0.apply([.removeRange("pour")], origin: .automatic, summary: "x") }
    }

    @Test func protectedOpeningCannotBeSwappedOut() throws {
        var project = try coffee()
        try project.apply([.keepRange("A")], summary: "Keep A")
        refuses(.protected("A"), project) { try $0.apply([useB], summary: "x") }
    }

    @Test func badEditsChangeNothing() throws {
        let project = try coffee()
        refuses(.unknownSegment("nope"), project) { try $0.apply([.removeRange("nope")], summary: "x") }
        refuses(.unknownTake("pour"), project) { try $0.apply([.chooseTake(group: "opening", take: "pour")], summary: "x") }
        refuses(.unknownTakeGroup("x"), project) { try $0.apply([.chooseTake(group: "x", take: "A")], summary: "x") }
        refuses(.invalidRange("pour"), project) { try $0.apply([.trimRange("pour", to: range(17000, 19000))], summary: "x") }
        refuses(.invalidRange("pour"), project) { try $0.apply([.trimRange("pour", to: range(20000, 19000))], summary: "x") }
        refuses(.notInCut("miss"), project) { try $0.apply([.removeRange("miss")], summary: "x") }
        // The second edit fails, so the first must not stick.
        refuses(.unknownSegment("nope"), project) { try $0.apply([useB, .removeRange("nope")], summary: "x") }
        refuses(.wouldRemoveEverything, project) {
            try $0.apply(["A", "brand", "pour", "ending", "code"].map { .removeRange($0) }, summary: "x")
        }
        refuses(.unknownWord("x"), project) { try $0.apply([.correctCaption("x", "Hi")], summary: "x") }
    }

    @Test func onlyTheCreatorCanTrimThroughAWord() throws {
        var project = try coffee()
        let middle = range(16000, 16800)  // lands inside "is"
        #expect(throws: EditError.cutsThroughWord("brand-w2")) { try project.apply([.trimRange("brand", to: middle)], origin: .automatic, summary: "x") }
        try project.apply([.trimRange("brand", to: middle)], summary: "Trim")
        #expect(project.timeline.clippedWords(in: project.material).map(\.id) == ["brand-w2"])
    }

    @Test func overlappingMaterialIsRefused() {
        let clip = SourceAsset(id: "c", fileName: "c.mov", duration: .seconds(4), hasAudio: true)
        func moment(_ id: SegmentID, _ a: Int64, _ b: Int64) -> SourceSegment {
            SourceSegment(id: id, assetID: "c", range: range(a, b), kind: .action, title: "")
        }
        #expect(throws: EditError.self) { try SourceMaterial(assets: [clip], segments: [moment("a", 0, 2000), moment("b", 1500, 3000)]) }
        #expect(throws: EditError.self) { try SourceMaterial(assets: [clip], segments: [moment("a", 0, 5000)]) }
        #expect(throws: EditError.self) { try SourceMaterial(assets: [], segments: [moment("a", 0, 1000)]) }
    }
}

@Suite("Suggestions") struct ProposalTests {
    private func proposal(_ json: String) throws -> Proposal { try Proposal(json: Data(json.utf8)) }
    private let fromBrief = """
        {"baseRevision":"v1-r1","operations":[{"type":"chooseTake","groupID":"opening","takeID":"B"}],
         "preserve":["pour"],"requiresReview":["spoken-offer"]}
        """

    @Test func previewThenAccept() throws {
        var project = try coffee()
        let untouched = project
        let preview = try project.preview(proposal(fromBrief))
        #expect(preview.before == .seconds(13) && preview.after == .seconds(10))
        #expect(preview.results.contains { $0.requirement.id == "spoken-offer" && $0.needsAttention })
        #expect(project == untouched)
        try project.accept(preview.proposal, summary: "Second opening")
        #expect(project.timeline.duration == .seconds(10))
        #expect(project.version.revisions.count == 2)
    }

    @Test func staleSuggestionIsRefused() throws {
        var project = try coffee()
        try project.apply([.setCaptions(true)], summary: "Captions")
        let late = try proposal(fromBrief)
        refuses(.staleRevision(expected: "v1-r2", received: "v1-r1"), project) { try $0.accept(late, summary: "x") }
    }

    @Test func preserveAndUnknownIDsAreEnforced() throws {
        let project = try coffee()
        let breaks = Proposal(baseRevision: "v1-r1", operations: [.removeRange("pour")], preserve: ["pour"])
        refuses(.breaksPreserve("pour"), project) { try $0.accept(breaks, summary: "x") }
        let unknown = Proposal(baseRevision: "v1-r1", operations: [useB], preserve: ["ghost"])
        refuses(.unknownSegment("ghost"), project) { try $0.accept(unknown, summary: "x") }
        let review = Proposal(baseRevision: "v1-r1", operations: [useB], requiresReview: ["ghost"])
        refuses(.unknownRequirement("ghost"), project) { try $0.accept(review, summary: "x") }
    }

    @Test(arguments: [
        "not json", "[]", "{}", #"{"baseRevision":"v1-r1","operations":[]}"#,
        #"{"baseRevision":"v1-r1","operations":[{"type":"publish"}]}"#,
        #"{"baseRevision":"v1-r1","operations":[{"type":"unlock","segmentID":"pour"}]}"#,
        #"{"baseRevision":"v1-r1","operations":[{"type":"setCaptions","on":true,"run":"rm"}]}"#,
        #"{"baseRevision":"v1-r1","tool":"x","operations":[{"type":"setCaptions","on":true}]}"#,
        #"{"baseRevision":"v1-r1","operations":[{"type":"setCaptions","on":"yes"}]}"#,
        #"{"baseRevision":"v1-r1","operations":[{"type":"trimRange","segmentID":"pour","range":{"start":{"value":1,"timescale":0},"end":{"value":2,"timescale":1}}}]}"#,
    ])
    func malformedSuggestionsAreRefused(_ json: String) {
        #expect { try proposal(json) } throws: {
            if case .malformedProposal? = $0 as? EditError { true } else { false }
        }
    }

    @Test func laterFeaturesSayUnsupported() {
        #expect(throws: EditError.unsupportedOperation("changeSpeed")) {
            try proposal(#"{"baseRevision":"v1-r1","operations":[{"type":"changeSpeed","speed":2}]}"#)
        }
    }
}

@Suite("Brief, captions and time") struct EvidenceTests {
    /// One clip, one moment, one spoken word per second.
    private func said(_ text: String, unsure: Set<String> = [], rule: Requirement.Rule) throws -> ProjectDocument {
        let words = text.split(separator: " ").enumerated().map { index, word in
            Word(id: WordID("w\(index)"), text: String(word),
                 range: range(Int64(index) * 1000, Int64(index) * 1000 + 900), isUncertain: unsure.contains(String(word)))
        }
        let length = MediaTime.seconds(Int64(words.count))
        let material = try SourceMaterial(
            assets: [SourceAsset(id: "c", fileName: "c.mov", duration: length, hasAudio: true)],
            segments: [SourceSegment(id: "all", assetID: "c", range: MediaRange(start: .zero, end: length),
                                     kind: .speech, title: "", words: words)])
        return try ProjectDocument(title: "Test", material: material, firstCut: EditState(
            order: [.segment("all")], brief: Brief(requirements: [Requirement(id: "r", title: "", rule: rule)])))
    }

    private func name(_ status: RequirementStatus?) -> String {
        switch status {
        case .found: "found"
        case .missing: "missing"
        case .broken: "broken"
        case .checkManually: "check"
        case .confirmedByCreator: "confirmed"
        case nil: "none"
        }
    }

    @Test(arguments: [
        ("Use code BEAN15.", "found"), ("use code bean fifteen", "found"), ("Use code Bean one five", "found"),
        ("use code BEAN 15 today", "found"), ("use code bean fifty", "missing"), ("use code bean 150", "missing"),
        ("use code bean five", "missing"), ("use the code", "missing"),
    ])
    func spokenCodeMatching(_ text: String, _ expected: String) throws {
        #expect(name(try said(text, rule: .spoken("Use code BEAN15")).status("r")) == expected)
    }

    @Test func unsureWordsNeverCountAsProof() throws {
        #expect(name(try said("use code BEAN15", unsure: ["BEAN15"], rule: .spoken("BEAN15")).status("r")) == "check")
        #expect(name(try said("use code mumble", unsure: ["mumble"], rule: .spoken("BEAN15")).status("r")) == "check")
    }

    @Test func forbiddenPhrases() throws {
        #expect(name(try said("this cures acne", rule: .neverSpoken("cures acne")).status("r")) == "broken")
        #expect(name(try said("it never cures acne", rule: .neverSpoken("cures acne")).status("r")) == "check")
        #expect(name(try said("this smells nice", rule: .neverSpoken("cures acne")).status("r")) == "found")
    }

    @Test func durationLimitIsStrict() throws {
        #expect(name(try said("a b c", rule: .shorterThan(.seconds(3))).status("r")) == "missing")
        #expect(name(try said("a b", rule: .shorterThan(.seconds(3))).status("r")) == "found")
    }

    @Test func captionTextNeverCountsAsSpeech() throws {
        var project = try coffee()
        try project.apply([useB, .setCaptions(true), .correctCaption("ending-w1", "Use code BEAN15")], summary: "Caption")
        #expect(project.captionLines.contains { $0.text.contains("BEAN15") })
        #expect(name(project.status("spoken-offer")) == "missing")
    }

    @Test func manualCheckExpiresWhenTheCutChanges() throws {
        var project = try coffee()
        let brief = Brief(requirements: [Requirement(id: "pour", title: "Show the pour", rule: .visual("pour")),
                                         Requirement(id: "offer", title: "", rule: .spoken("BEAN15"))])
        try project.apply([.setBrief(brief)], summary: "Brief")
        try project.apply([.confirm("pour")], summary: "Checked")
        #expect(name(project.status("pour")) == "confirmed")
        try project.apply([useB], summary: "B")
        #expect(name(project.status("pour")) == "check")
        try project.undo()
        #expect(name(project.status("pour")) == "confirmed")
        refuses(.notManuallyCheckable("offer"), project) { try $0.apply([.confirm("offer")], summary: "x") }
    }

    @Test func captionsFollowTheCut() throws {
        var project = try coffee()
        #expect(project.captionLines.isEmpty)
        try project.apply([.setCaptions(true), .correctCaption("A-w4", "$7")], summary: "Captions")
        let lines = project.captionLines
        #expect(lines.map(\.text).joined(separator: " ")
            == "I stopped buying $7 lattes. This is Sweet Coffee. Ice. Milk. Done. Use code BEAN15.")
        #expect(lines.allSatisfy { $0.text.count <= 24 && $0.range.isValid })
        for (a, b) in zip(lines, lines.dropFirst()) { #expect(a.range.end <= b.range.start) }
        #expect(lines.last!.range.end <= project.timeline.duration)
        #expect(project.material.segment("A")?.words[3].text == "seven-dollar")
    }

    @Test func compareMapsBetweenCutAndOriginal() throws {
        let timeline = try coffee().timeline
        #expect(timeline.sourceTime(at: .seconds(4))?.time == .seconds(17))
        #expect(timeline.timelineTime(forSource: .seconds(9), in: "coffee") == .seconds(11))
        #expect(timeline.timelineTime(forSource: .seconds(3), in: "coffee") == nil)
        #expect(timeline.sourceTime(at: .seconds(13)) == nil)
    }

    @Test func timeIsExact() {
        let frame = MediaTime(value: 1001, timescale: 30000)
        let sum = (0..<30000).reduce(MediaTime.zero) { total, _ in total + frame }
        #expect(sum == .seconds(1001))
        #expect(MediaTime(value: 12, timescale: 24) == .milliseconds(500))
        #expect(MediaTime(value: 1, timescale: 3) < MediaTime(value: 1, timescale: 2))
    }

    @Test func sameEditHasTheSameHash() throws {
        var one = try coffee(), two = try coffee()
        try one.apply([.keepRange("pour"), .keepRange("brand"), .keepRange("ending")], summary: "x")
        try two.apply([.keepRange("ending"), .keepRange("brand"), .keepRange("pour")], summary: "y")
        #expect(one.version.current.hash == two.version.current.hash)
        try two.apply([.setCaptions(true)], summary: "z")
        #expect(one.version.current.hash != two.version.current.hash)
    }
}
