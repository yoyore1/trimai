import Foundation
import Testing
@testable import TrimCore

/// Someone else choosing the lines, while our own code still does the cutting.
@Suite("Choosing the lines") struct PickingTests {
    private func build(_ take: Take, _ choice: LineChoice?) throws -> FirstCut { try FirstCutBuilder.build([take.evidence()], choice: choice) }

    /// Whatever is chosen, exactly those lines are heard, in the order they were said.
    @Test(arguments: Shoot.Manner.allCases) func exactlyTheChosenLinesAreHeard(_ manner: Shoot.Manner) throws {
        var random = SystemRandomNumberGenerator(), swappable = 0
        for seed in 1...150 {
            let take = Shoot(seed, manner).take
            let lines = FirstCutBuilder.lines(in: [take.evidence()])
            let own = try build(take, nil)
            #expect(lines.map(\.text) == own.material.segments.filter { !$0.words.isEmpty }.map(\.transcript))
            let kept = own.timeline.clips.map(\.segmentID)
            // Once close to what the rules would do, so takes are still found, and once at random.
            let spoken = own.material.segments.filter { !$0.words.isEmpty }
            let close = Set(lines.indices.filter { !kept.contains(spoken[$0].id) || Int.random(in: 0..<12, using: &random) == 0 })
            for leftOut in [close, Set(lines.indices.filter { _ in Bool.random(using: &random) })] where leftOut.count < lines.count {
                let check = Set(lines.indices.filter { _ in Int.random(in: 0..<6, using: &random) == 0 })
                let cut = try build(take, LineChoice(leftOut: leftOut, toCheck: check))
                let wanted = lines.indices.filter { !leftOut.contains($0) && !SpokenText.tokens(lines[$0].text).allSatisfy(Speech.fillers.contains) }
                guard !wanted.isEmpty else { continue }
                #expect(cut.heard == wanted.map { lines[$0].text }.joined(separator: " "), "\(manner) \(seed) without \(leftOut.sorted())")
                swappable += cut.material.takeGroups.count
            }
        }
        #expect(swappable > 50)
    }

    @Test func theOtherTakeCanStillBeUsed() throws {
        var take = Take()
        take.say("I found this last summer.", then: 900)
        take.say("You only need two or three drops.", then: 1500)
        take.say("You only need two or three drops.", then: 900)
        take.say("It smells great.")
        for (leftOut, start) in [(1, 2), (2, 1)] {
            let cut = try build(take, LineChoice(leftOut: [leftOut]))
            #expect(cut.heard == "I found this last summer. You only need two or three drops. It smells great.")
            let group = try #require(cut.material.takeGroups.first), spoken = cut.material.segments.filter { !$0.words.isEmpty }
            #expect(group.takes == [spoken[1].id, spoken[2].id] && cut.state.chosenTakes[group.id] == spoken[start].id)
        }
        // With both of them in, there's nothing to swap.
        #expect(try build(take, LineChoice(leftOut: [])).material.takeGroups.isEmpty)
    }

    @Test func anUnsureLineStaysAndIsAskedAbout() throws {
        var take = Take()
        take.say("I found this last summer.", then: 900)
        take.say("That one was a bit loud.", then: 900)
        take.say("It smells great.")
        let project = try build(take, LineChoice(leftOut: [], toCheck: [1])).project()
        let item = try #require(project.openReviewItems.first), line = project.material.segments.filter { !$0.words.isEmpty }[1]
        #expect(project.openReviewItems.count == 1 && item.kind == .unsureLine(line.id))
        #expect(project.timeline.keptWords(in: project.material).count == 14)
    }

    @Test func theAppAsksWhatTheLineTestAsked() throws {
        let file = URL(fileURLWithPath: #filePath).appending(path: "../../../../../scripts/line-test/rules.md").standardized
        #expect(try String(contentsOf: file, encoding: .utf8) == LineQuestion.rules)
        let lines = [SpokenLine(text: "Hello there.", quietBefore: .milliseconds(1250)), SpokenLine(text: "Bye.", quietBefore: .zero)]
        #expect(LineQuestion.prompt(for: lines) == "<lines>\n1. (quiet 1.2) Hello there.\n2. (quiet 0.0) Bye.\n</lines>")
    }

    @Test func theServerAsksTheSameThing() throws {
        let file = URL(fileURLWithPath: #filePath).appending(path: "../../../../../Server/pip/questions.ts").standardized
        let server = try String(contentsOf: file, encoding: .utf8)
        #expect(server.contains("rules: `\(LineQuestion.rules)`") && server.contains("rules: `\(PipQuestion.rules)`"))
    }

    @Test func anAnswerThatCantBeUsedIsRefused() {
        #expect(LineQuestion.choice(from: #"{"cut":[1,3],"check":[2,9]}"#, lineCount: 4) == LineChoice(leftOut: [0, 2], toCheck: [1]))
        #expect(LineQuestion.choice(from: #"{"cut":[]}"#, lineCount: 4) == LineChoice(leftOut: []))
        for answer in ["", "Cut line 2.", #"{"cut":["2"]}"#, #"{"cut":[0]}"#, #"{"cut":[5]}"#, #"{"cut":[1,2,3,4]}"#, #"{"check":[1]}"#] {
            #expect(LineQuestion.choice(from: answer, lineCount: 4) == nil, "\(answer)")
        }
        #expect(LineQuestion.choice(from: #"{"cut":[]}"#, lineCount: 0) == nil)
    }
}
