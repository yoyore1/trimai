import Foundation

/// Keeps a script in step with a live transcript. It would rather wait than jump to the wrong line.
public struct ScriptFollower: Hashable, Sendable {
    public let lines: [String]
    public private(set) var currentLine = 0

    private struct Token: Hashable, Sendable {
        let text: String
        let line: Int
    }

    private let tokens: [Token]
    /// The next script word expected.
    private var position = 0
    private var candidate: Int?

    private static let memory = 7
    private static let lookAhead = 28
    private static let lookBack = 40

    public init(script: String) {
        lines = Self.lines(of: script)
        tokens = lines.enumerated().flatMap { index, line in
            SpokenText.tokens(line).map { Token(text: $0, line: index) }
        }
    }

    private static let longestLine = 12
    private static let turns: Set<String> = ["and", "but", "so", "because", "then", "or", "when", "which", "while", "if"]

    /// Splits at line breaks and sentence ends, and then whatever is still too long to read near the lens in one look.
    public static func lines(of script: String) -> [String] { sentences(of: script).flatMap(short) }

    /// Breaks a long sentence where somebody would breathe: after a comma, or before a word like "and". Otherwise into even parts.
    private static func short(_ line: String) -> [String] {
        var rest = line.split(whereSeparator: \.isWhitespace).map(String.init)[...]
        guard rest.count > longestLine else { return [line] }
        var result: [String] = []
        while rest.count > longestLine {
            let places = Array(4...min(longestLine, rest.count - 3))
            let even = Int((Double(rest.count) / (Double(rest.count) / 9).rounded(.up)).rounded(.up))
            func nearest(_ fits: (Int) -> Bool) -> Int? { places.filter(fits).min { abs($0 - even) < abs($1 - even) } }
            let words = Array(rest)
            let cut = nearest { ",;:–—".contains(words[$0 - 1].last ?? " ") } ?? nearest { turns.contains(words[$0].lowercased()) } ?? min(max(even, 4), places.last!)
            result.append(words[..<cut].joined(separator: " "))
            rest = rest.dropFirst(cut)
        }
        return result + [rest.joined(separator: " ")]
    }

    private static func sentences(of script: String) -> [String] {
        var result: [String] = []
        var current = ""
        func flush() {
            let line = current.trimmingCharacters(in: .whitespaces)
            if line.contains(where: { $0.isLetter || $0.isNumber }) { result.append(line) }
            current = ""
        }
        let characters = Array(script)
        for (index, character) in characters.enumerated() {
            if character.isNewline { flush(); continue }
            current.append(character)
            let isLast = index + 1 == characters.count || characters[index + 1].isWhitespace
            if ".!?".contains(character), isLast { flush() }
        }
        flush()
        return result
    }

    public var isAtEnd: Bool { position >= tokens.count }

    /// Manual control always wins over listening.
    public mutating func move(toLine line: Int) {
        guard lines.indices.contains(line) else { return }
        currentLine = line
        position = tokens.firstIndex { $0.line >= line } ?? tokens.count
        candidate = nil
    }

    /// Takes everything heard so far in this take. Returns true when the line changed.
    @discardableResult
    public mutating func hear(_ transcript: String) -> Bool {
        let heard = Array(SpokenText.tokens(transcript).suffix(Self.memory))
        guard !heard.isEmpty, let match = bestEnd(for: heard) else { candidate = nil; return false }
        // Live transcripts change their mind, so a position has to show up twice before the script moves.
        guard let previous = candidate, abs(previous - match) <= 2 else { candidate = match; return false }
        candidate = match
        position = match
        let spoken = tokens[max(match - 1, 0)].line
        let isLineDone = match < tokens.count && tokens[match].line != spoken
        let next = isLineDone ? tokens[match].line : spoken
        let didChange = next != currentLine
        currentLine = next
        return didChange
    }

    /// The script position just after the words that best match what was heard last.
    private func bestEnd(for heard: [String]) -> Int? {
        guard let last = heard.last, !tokens.isEmpty else { return nil }
        var best: (end: Int, score: Double)?
        let first = max(1, position - Self.lookBack)
        for end in first...max(first, min(tokens.count, position + Self.lookAhead)) {
            // Anchoring on the last word heard stops a match from running ahead of the voice.
            guard tokens[end - 1].text == last else { continue }
            let nearby = tokens[max(0, end - heard.count - 2)..<end].map(\.text)
            let matched = TakeFinder.commonLength(heard, nearby)
            let isBackwards = end <= position - 2
            // Going back needs stronger proof, because common words repeat.
            let needed = min(isBackwards ? 4 : 2, tokens.count)
            guard matched >= needed, Double(matched) >= 0.55 * Double(heard.count) else { continue }
            let distance = Double(abs(end - (position + 1)))
            let score = Double(matched) - distance * (isBackwards ? 0.05 : 0.03)
            if score > best?.score ?? -.infinity { best = (end, score) }
        }
        return best?.end
    }
}
