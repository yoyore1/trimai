import Foundation

/// Keeps a script in step with a live transcript. It would rather wait than jump to the wrong line.
public struct ScriptFollower: Hashable, Sendable {
    public let lines: [String]
    public private(set) var currentLine = 0

    private struct Token: Hashable, Sendable {
        let text: String
        let line: Int
        /// How many words of the line have been said once this one has.
        let said: Int
    }

    private let tokens: [Token]
    /// The next script word expected.
    private var position = 0
    private var candidate: Int?
    /// The whole line was said, but nothing after it yet. It stays until the next line starts or there's a pause.
    private var isLineDone = false
    private var last: [String] = []
    /// What had been heard when the creator moved the script by hand. It says nothing about the new place.
    private var ignored: [String]?

    /// Fast talk arrives in big bunches, so this has room for more than one bunch.
    private static let memory = 12
    private static let lookAhead = 28
    private static let lookBack = 40

    public init(script: String) {
        lines = Self.lines(of: script)
        tokens = lines.enumerated().flatMap { index, line in
            let words = line.split(whereSeparator: \.isWhitespace).map(String.init)
            return SpokenText.tokens(words).flatMap { token in
                Self.full(token.text, from: words[token.words.lowerBound]).map { Token(text: $0, line: index, said: token.words.upperBound + 1) }
            }
        }
    }

    private static let longestLine = 12
    /// A line that ends on one of these leaves the reader hanging.
    private static let hanging: Set<String> = [
        "the", "a", "an", "my", "your", "his", "her", "our", "their", "its", "this", "these", "those", "some", "every", "i", "im", "ive", "ill", "id",
        "you", "youre", "we", "were", "they", "theyre", "he", "hes", "she", "shes", "thats", "to", "of", "for", "with", "from", "in", "on", "at", "by",
        "is", "are", "was", "be", "been", "am", "have", "has", "had", "can", "will", "would", "gonna", "really", "very", "so", "as", "like", "not", "dont",
    ]
    private static let turns: Set<String> = ["and", "but", "so", "because", "then", "or", "when", "which", "while", "if"]

    /// Splits at line breaks and sentence ends, and then whatever is still too long to read near the lens in one look.
    public static func lines(of script: String) -> [String] { sentences(of: script).flatMap(short) }

    /// Breaks a long sentence where somebody would breathe: after a comma, or before a word like "and". Otherwise into even parts.
    private static func short(_ line: String) -> [String] {
        var rest = line.split(whereSeparator: \.isWhitespace).map(String.init)[...]
        guard rest.count > longestLine else { return [line] }
        var result: [String] = []
        while rest.count > longestLine {
            let places = Array(3...min(longestLine, rest.count - 3))
            let even = Int((Double(rest.count) / (Double(rest.count) / 9).rounded(.up)).rounded(.up))
            func nearest(_ fits: (Int) -> Bool) -> Int? { places.filter(fits).min { abs($0 - even) < abs($1 - even) } }
            let words = Array(rest)
            func hangs(_ place: Int) -> Bool {
                let word = SpokenText.tokens(words[place - 1]).last ?? ""
                return hanging.contains(word) || turns.contains(word)
            }
            let cut = nearest { ",;:–—".contains(words[$0 - 1].last ?? " ") } ?? nearest { turns.contains(words[$0].lowercased()) && !hangs($0) }
                ?? nearest { !hangs($0) } ?? min(max(even, 4), places.last!)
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

    public var isAtEnd: Bool { position >= tokens.count || (isLineDone && currentLine == lines.count - 1) }

    /// How many words of the current line were said already.
    public var wordsSaid: Int {
        guard lines.indices.contains(currentLine) else { return 0 }
        if isLineDone { return lines[currentLine].split(whereSeparator: \.isWhitespace).count }
        guard position > 0, tokens[position - 1].line == currentLine else { return 0 }
        return tokens[position - 1].said
    }

    /// Manual control always wins over listening.
    public mutating func move(toLine line: Int) {
        guard lines.indices.contains(line) else { return }
        currentLine = line
        position = tokens.firstIndex { $0.line >= line } ?? tokens.count
        candidate = nil
        isLineDone = false
        ignored = last
    }

    /// Nothing new was said for a moment. A line that was said to its end makes way for the next one. Returns true when the line changed.
    @discardableResult
    public mutating func pause() -> Bool {
        guard isLineDone, currentLine + 1 < lines.count else { return false }
        currentLine += 1
        position = tokens.firstIndex { $0.line >= currentLine } ?? tokens.count
        isLineDone = false
        return true
    }

    /// Takes everything heard so far in this take. Returns true when the line changed.
    @discardableResult
    public mutating func hear(_ transcript: String) -> Bool {
        // "Um" and "uh" are never in a script, and fast talkers say plenty of them.
        let heard = Array(Self.spoken(transcript).filter { !Speech.fillers.contains($0) }.suffix(Self.memory))
        last = heard
        guard !heard.isEmpty, heard != ignored else { return false }
        ignored = nil
        var found = bestEnd(for: heard)
        if found == nil {
            // A name is easily misheard. When only the last word is missing and something was said in its place, that was it.
            // A name the phone doesn't know can come out as one, two or three words ("rob in" for "Robin").
            if left == 1, position > 0, tokens[position - 1].line == currentLine,
               (1...3).contains(where: { heard.count > $0 + 1 && bestEnd(for: heard.dropLast($0))?.end == position }) {
                candidate = nil
                isLineDone = true
                return false
            }
            // Fast talk is misheard more. One or two wrong words at the very end don't hide the ones before them.
            for drop in [1, 2] where found == nil && heard.count - drop >= 3 {
                found = bestEnd(for: heard.dropLast(drop)).flatMap { $0.matched >= 3 ? $0 : nil }
            }
        }
        guard let found else {
            candidate = nil
            return false
        }
        let match = found.end
        // Live transcripts change their mind, so a place usually has to show up twice before the script moves. Fast talk moves
        // several words between two updates, so the second only has to agree with the direction. Four or more words in a row that
        // carry on from where the script was are proof enough the first time.
        let carriesOn = found.matched >= 4 && match >= position && match - found.matched <= position + 6
        let agrees = candidate.map { match >= $0 - 2 && match <= $0 + Self.memory } ?? false
        candidate = match
        guard carriesOn || agrees else { return false }
        let next = tokens[max(match - 1, 0)].line
        // The end of the line before, heard once more after moving on. That's nothing new.
        if match == position, next < currentLine { return false }
        position = match
        // The phone often guesses the last word before it's finished, so the line stays where it is for now.
        isLineDone = match == tokens.count || tokens[match].line != next
        defer { currentLine = next }
        return next != currentLine
    }

    /// Words of the current line still to come.
    private var left: Int { tokens[min(position, tokens.count)...].prefix { $0.line == currentLine }.count }

    /// The script position just after the words that best match what was heard last.
    private func bestEnd(for words: some BidirectionalCollection<String>) -> (end: Int, matched: Int)? {
        let heard = words.map(Close.init)
        guard let last = heard.last, !tokens.isEmpty else { return nil }
        var best: (end: Int, matched: Int, score: Double)?
        let first = max(1, position - Self.lookBack)
        for end in first...max(first, min(tokens.count, position + Self.lookAhead)) {
            // Anchoring on the last word heard stops a match from running ahead of the voice.
            guard Close(tokens[end - 1].text) == last else { continue }
            let nearby = tokens[max(0, end - heard.count - 2)..<end].map { Close($0.text) }
            let matched = TakeFinder.commonLength(heard, nearby)
            let isBackwards = end <= position - 2
            // Going back needs stronger proof, because common words repeat.
            let needed = min(isBackwards ? 4 : 2, tokens.count)
            // Judged on the most recent words. The rest are only there so a big bunch of fast talk still fits.
            guard matched >= needed, Double(matched) >= 0.55 * Double(min(heard.count, 7)) else { continue }
            // Words come back all through a script. Leaving a line halfway takes more than one or two words of a later one.
            let line = tokens[end - 1].line
            if line > currentLine, !isLineDone, left > 1 {
                let there = tokens[..<end].reversed().prefix { $0.line == line }.reversed().map { Close($0.text) }
                // Unless the end of the line before was heard as well, because several words can arrive at once.
                let wasFinished = end > there.count && heard.dropLast(there.count).suffix(2).contains(Close(tokens[end - there.count - 1].text)) && matched >= 4
                guard wasFinished || TakeFinder.commonLength(heard, there) >= 3 else { continue }
            }
            let distance = Double(abs(end - (position + 1)))
            let score = Double(matched) - distance * (isBackwards ? 0.05 : 0.03)
            if score > best?.score ?? -.infinity { best = (end, matched, score) }
        }
        return best.map { ($0.end, $0.matched) }
    }

    // MARK: Words that count as the same

    /// Short forms, written or said either way: "I'm" is "I am" and "gonna" is "going to".
    private static let shortForms: [String: [String]] = [
        "im": ["i", "am"], "ive": ["i", "have"], "youre": ["you", "are"], "youve": ["you", "have"], "youll": ["you", "will"],
        "theyre": ["they", "are"], "theyve": ["they", "have"], "weve": ["we", "have"], "dont": ["do", "not"], "doesnt": ["does", "not"],
        "didnt": ["did", "not"], "cant": ["can", "not"], "cannot": ["can", "not"], "wont": ["will", "not"], "isnt": ["is", "not"],
        "arent": ["are", "not"], "wasnt": ["was", "not"], "couldnt": ["could", "not"], "shouldnt": ["should", "not"],
        "wouldnt": ["would", "not"], "gonna": ["going", "to"], "wanna": ["want", "to"], "gotta": ["got", "to"], "thats": ["that", "is"],
        "whats": ["what", "is"], "theres": ["there", "is"], "heres": ["here", "is"], "hes": ["he", "is"], "shes": ["she", "is"],
    ]

    /// One word of a script or of what was heard, with any short form written out. "Name's" becomes "name is".
    static func full(_ token: String, from word: String) -> [String] {
        if let words = shortForms[token] { return words }
        let written = word.replacingOccurrences(of: "’", with: "'").lowercased()
        if token.count > 1, token.hasSuffix("s"), written.contains("'s") { return [String(token.dropLast()), "is"] }
        return [token]
    }

    static func spoken(_ transcript: String) -> [String] {
        let words = transcript.split(whereSeparator: \.isWhitespace).map(String.init)
        return SpokenText.tokens(words).flatMap { full($0.text, from: words[$0.words.lowerBound]) }
    }

    /// A heard word that counts as a script word when it's spelled nearly the same. Short words never do, because "is" and "it"
    /// are a letter apart.
    private struct Close: Equatable {
        let text: String
        init(_ text: String) { self.text = text }

        static func == (a: Close, b: Close) -> Bool {
            guard a.text != b.text else { return true }
            let (x, y) = (Array(a.text), Array(b.text))
            let shorter = min(x.count, y.count)
            guard shorter >= 4, abs(x.count - y.count) <= 2, x.allSatisfy(\.isLetter), y.allSatisfy(\.isLetter) else { return false }
            return distance(x, y) <= (shorter >= 6 ? 2 : 1)
        }

        private static func distance(_ x: [Character], _ y: [Character]) -> Int {
            var row = Array(0...y.count)
            for (i, a) in x.enumerated() {
                var previous = row[0]
                row[0] = i + 1
                for (j, b) in y.enumerated() {
                    let next = min(row[j + 1] + 1, row[j] + 1, previous + (a == b ? 0 : 1))
                    previous = row[j + 1]
                    row[j + 1] = next
                }
            }
            return row[y.count]
        }
    }

    /// Unusual words of a script, such as names, for the phone to expect.
    public var expectedWords: [String] {
        let words = lines.flatMap { $0.split(whereSeparator: \.isWhitespace) }.map { $0.trimmingCharacters(in: .punctuationCharacters) }
        var seen: Set<String> = []
        return words.filter { $0.count >= 4 && seen.insert($0.lowercased()).inserted }.sorted { ($0.first?.isUppercase ?? false) && !($1.first?.isUppercase ?? false) }
            .prefix(100).map { $0 }
    }
}
