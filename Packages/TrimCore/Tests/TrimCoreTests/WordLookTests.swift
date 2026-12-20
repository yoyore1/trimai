import Foundation
import Testing
@testable import TrimCore

struct WordLookTests {
    @Test func longScriptsComeInShortLines() {
        let long = "Today we are planting tomatoes in a very small garden and you will see each step from seed to salad, because last summer half of them never grew at all"
        let lines = ScriptFollower.lines(of: long)
        #expect(lines.count > 2 && lines.allSatisfy { (3...12).contains($0.split(separator: " ").count) }, "\(lines)")
        #expect(lines.joined(separator: " ") == long)
        #expect(ScriptFollower.lines(of: "Short one. Another one!\nLast") == ["Short one.", "Another one!", "Last"])
        // It still follows the voice from one short line to the next.
        var follower = ScriptFollower(script: long)
        let start = lines[0] + " " + lines[1].split(separator: " ").prefix(2).joined(separator: " ")
        follower.hear(start)
        follower.hear(start)
        #expect(follower.currentLine == 1)
    }

    @Test func lettersNeverVanish() {
        var text = TextOverlay(text: "Hi", at: SourcePoint(asset: "a", time: .zero))
        #expect(text.letters == WordColour.ink)
        text.colour = 0xFFFFFF
        #expect(text.letters == WordColour.ink)
        text.look = .plain
        #expect(text.letters == 0xFFFFFF)
        text.colour = 0x4C8DFF
        #expect(text.letters == 0x4C8DFF)
        var captions = CaptionSettings()
        (captions.style, captions.colour) = (.box, 0)
        #expect(captions.letters == WordColour.white)
    }

    @Test func fontAndColourAreSavedAndOldProjectsStayTheSame() throws {
        var project = try coffee()
        let before = try JSONEncoder().encode(project.state)
        #expect(!String(decoding: before, as: UTF8.self).contains("colour"))
        try project.apply([.setCaptionLetters(font: .punchy, colour: 0xFFDC3C)], summary: "Letters")
        #expect(project.state.captions.font == .punchy && project.state.style.captionColour == 0xFFDC3C)
        #expect(throws: (any Error).self) { try project.apply([.setCaptionLetters(font: nil, colour: 0x1000000)], summary: "Too far") }
        let copy = try JSONDecoder().decode(ProjectDocument.self, from: JSONEncoder().encode(project))
        #expect(copy == project)
    }

    @Test func aVideoIsNamedAfterWhatIsSaid() throws {
        #expect(try coffee().nameFromWords == "I stopped buying seven-dollar")
    }

    @Test func aWeekCountsEachSavedVideoOnce() throws {
        let project = try coffee()
        #expect(Week.saved([project], now: Date()) == 0)
    }
}
