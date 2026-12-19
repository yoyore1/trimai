import Foundation
import Testing
@testable import TrimCore

/// Writes the test videos that `scripts/line-test` gives to our rules and to AI models. It only runs when that script asks for it.
///
/// Every word gets a sign: its place in the script for an invented shoot, or the word itself when the right answer is written down.
/// The right answer is a list of signs, so any take that says the line counts.
@Suite("Line test export") struct LineTestExport {
    private struct Piece: Codable { var text: String, quietBefore: Double, signs: [String] }
    private struct Case: Codable { var id: String, group: String, pieces: [Piece], wanted: [[String]], rules: [String] }

    private static let setting = ProcessInfo.processInfo.environment

    @Test(.enabled(if: setting["LINE_TEST_OUT"] != nil)) func export() throws {
        let out = URL(fileURLWithPath: try #require(Self.setting["LINE_TEST_OUT"]))
        var cases: [Case] = []
        // Shoots that no rule was ever tuned on.
        for (manner, count) in [(Shoot.Manner.careful, 20), (.hurried, 30), (.misheard, 50)] {
            for seed in 70_001..<(70_001 + count) {
                let shoot = Shoot(seed, manner)
                let wanted = shoot.script.indices.flatMap { line in
                    shoot.script[line].split(separator: " ").indices.enumerated().map { "\(line).\($0.offset)" }
                }
                cases.append(try make("\(manner)-\(seed)", "made up, \(manner)", shoot.take.evidence(), [wanted]) { text, start in
                    if SpokenText.tokens(text) == ["um"] { return [] }
                    return [shoot.places[start].map { "\($0.line).\($0.word)" } ?? "muttered"]
                })
            }
        }
        if let path = Self.setting["LINE_TEST_WRITTEN"] { cases += try written(String(contentsOfFile: path, encoding: .utf8)) }
        if let path = Self.setting["LINE_TEST_REAL"] { cases += try real(URL(fileURLWithPath: path)) }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(cases).write(to: out)
    }

    private func make(_ id: String, _ group: String, _ evidence: ClipEvidence, _ wanted: [[String]],
                      signs: (_ text: String, _ start: MediaTime) -> [String]) throws -> Case {
        let cut = try FirstCutBuilder.build([evidence])
        var pieces: [Piece] = [], end = MediaTime.zero
        for words in cut.material.segments.map(\.words) where !words.isEmpty {
            pieces.append(Piece(text: words.map(\.text).joined(separator: " "), quietBefore: max(0, (words[0].range.start - end).seconds),
                                signs: words.flatMap { signs($0.text, $0.range.start) }))
            end = words[words.count - 1].range.end
        }
        let kept = cut.timeline.keptWords(in: cut.material).flatMap { signs($0.word.text, $0.word.range.start) }
        return Case(id: id, group: group, pieces: pieces, wanted: wanted, rules: kept)
    }

    private func spoken(_ text: String) -> [String] { SpokenText.tokens(text).filter { !Speech.fillers.contains($0) } }

    /// "## group", then "said:" with pauses in brackets, then one "keep:" for every answer that's right.
    private func written(_ text: String) throws -> [Case] {
        var cases: [Case] = [], group = "", said = "", keeps: [String] = []
        func close() throws {
            defer { (said, keeps) = ("", []) }
            guard !said.isEmpty else { return }
            try #require(!keeps.isEmpty, "No answer for: \(said)")
            var take = Take()
            for word in said.split(separator: " ") {
                if word.hasPrefix("("), word.hasSuffix(")"), let pause = Int(word.dropFirst().dropLast()) { take.cursor += pause - 60 } else { take.say(String(word), then: 60) }
            }
            cases.append(try make("written-\(cases.count + 1)", group, take.evidence(), keeps.map(spoken)) { text, _ in spoken(text) })
        }
        for line in text.split(separator: "\n").map({ $0.trimmingCharacters(in: .whitespaces) }) {
            if line.hasPrefix("## ") { try close(); group = "written, " + line.dropFirst(3) }
            if line.hasPrefix("said: ") { try close(); said = String(line.dropFirst(6)) }
            if line.hasPrefix("keep: ") { keeps.append(String(line.dropFirst(6))) }
        }
        try close()
        return cases
    }

    /// A test report saved as "name.txt", and what should be heard in "name.keep.txt". The report lists every word as "word@1.20–1.45".
    private func real(_ folder: URL) throws -> [Case] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return try files.filter { $0.pathExtension == "txt" && !$0.lastPathComponent.hasSuffix(".keep.txt") }
            .sorted { $0.path < $1.path }.map { file in
                let name = file.deletingPathExtension().lastPathComponent
                let report = try String(contentsOf: file, encoding: .utf8)
                let words = report.matches(of: /(\S+)@(\d+\.\d+)–(\d+\.\d+)/).compactMap { match -> HeardWord? in
                    guard let start = Double(match.2), let end = Double(match.3) else { return nil }
                    return HeardWord(text: String(match.1), range: MediaRange(start: MediaTime(rounding: start), end: MediaTime(rounding: end)), confidence: nil)
                }
                let last = try #require(words.last, "No words with times in \(file.lastPathComponent)")
                let keep = try String(contentsOf: folder.appendingPathComponent(name + ".keep.txt"), encoding: .utf8)
                let asset = SourceAsset(id: "clip", fileName: "clip.mov", duration: last.range.end + .seconds(1), hasAudio: true)
                return try make("real-\(name)", "real", ClipEvidence(asset: asset, words: words), [spoken(keep)]) { text, _ in spoken(text) }
            }
    }
}
