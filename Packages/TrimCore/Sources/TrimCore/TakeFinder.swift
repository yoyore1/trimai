import Foundation

/// A run of speech between pauses or sentence ends, before anyone decides whether it belongs in the cut.
struct Phrase {
    var words: [HeardWord]
    var clip: Int
    var segment: SegmentID
    /// Longer than an ordinary breath since the phrase before it.
    var followsLongPause: Bool

    var start: MediaTime { words[0].range.start }
    var end: MediaTime { words[words.count - 1].range.end }
    var tokens: [String] { SpokenText.tokens(words.map(\.text).joined(separator: " ")) }
    var endsSentence: Bool { words.last?.text.last.map { ".!?".contains($0) } ?? false }
}

/// Finds false starts, restart cues and repeated takes in a transcript. Every rule leans towards keeping:
/// something is only left out when a better version of it is still in the cut.
struct TakeFinder {
    enum Verdict: Equatable { case keep, falseStart, cue, filler }

    struct Group {
        var takes: [Int]
        var chosen: Int
        var needsReview: Bool
        var isOpening = false
    }

    private(set) var verdicts: [Verdict]
    private(set) var groups: [Group] = []
    /// Lines only said alongside a take, by phrase index.
    private(set) var attached: [Int: Int] = [:]

    private let phrases: [Phrase]
    private let tokens: [[String]]
    private let script: [[String]]

    private static let fillers: Set<String> = ["um", "uh", "uhm", "umm", "er", "erm", "hmm", "mm", "ah", "mhm"]
    private static let softWords: Set<String> = fillers.union(["okay", "ok", "so", "alright", "right", "and", "no", "oh", "like", "well"])
    /// Nobody says these to an audience.
    private static let cues: [[String]] = ["one more time", "1 more time", "let me start over", "start over", "start again",
        "let me try that again", "try that again", "try again", "do that again", "say that again", "take that again",
        "let me say that again", "from the top", "scratch that", "take 2", "take 3", "take 4", "i messed up", "i messed that up",
        "let me redo that", "redo that", "what was it", "what is my line", "whats my line", "lost my line",
        "i forgot my line", "another 1", "lets go again", "go again", "again", "let me do that again"].map(SpokenText.tokens)
    /// Ordinary words that only mean "stop" when the sentence breaks off there.
    private static let stumbles: [[String]] = ["wait", "no wait", "oh wait", "sorry", "hold on", "hang on", "oops", "cut", "ugh"].map(SpokenText.tokens)
    private static let smallWords: Set<String> = ["a", "an", "the", "i", "you", "we", "it", "is", "are", "was", "to", "of", "in", "on",
        "and", "or", "but", "this", "that", "my", "your", "so", "just", "really", "very", "for", "with", "at", "be", "do",
        "im", "its", "have", "has", "youre", "am", "because", "then"]
    private static let negations: Set<String> = ["not", "no", "never", "dont", "doesnt", "isnt", "wont", "cant", "didnt", "without"]

    init(phrases: [Phrase], script: String?) {
        self.phrases = phrases
        tokens = phrases.map(\.tokens)
        self.script = (script ?? "").split(whereSeparator: { ".!?\n".contains($0) }).map { SpokenText.tokens(String($0)) }
            .filter { $0.count >= 3 }
        verdicts = tokens.map(Self.firstVerdict)
        findFalseStarts()
        findRetakes()
        findOpenings()
        groups.sort { $0.takes[0] < $1.takes[0] }
    }

    private static func firstVerdict(_ tokens: [String]) -> Verdict {
        if tokens.allSatisfy(fillers.contains) { return .filler }
        let core = Array(tokens.drop(while: softWords.contains))
        if core.isEmpty { return .keep }
        if cues.contains(core) || stumbles.contains(core) { return .cue }
        let strong = cues.filter { $0.count >= 2 }
        return tokens.count <= 7 && strong.contains { contains(tokens, $0) } ? .cue : .keep
    }

    private static func contains(_ tokens: [String], _ part: [String]) -> Bool {
        tokens.count >= part.count && (0...(tokens.count - part.count)).contains { Array(tokens[$0..<($0 + part.count)]) == part }
    }

    // MARK: False starts

    private mutating func findFalseStarts() {
        for i in phrases.indices where verdicts[i] == .keep {
            let stumble = Self.stumbles.first { tokens[i].count > $0.count && Array(tokens[i].suffix($0.count)) == $0 }
            let spoken = stumble.map { Array(tokens[i].dropLast($0.count)) } ?? tokens[i]
            let later = following(i, limit: 5).filter { verdicts[$0] == .keep }
            let isRepeated = later.contains { j in
                guard spoken.count < tokens[j].count, spoken.count >= (stumble == nil ? 2 : 1) else { return false }
                let matched = zip(spoken, tokens[j]).prefix { $0 == $1 }.count
                // A finished sentence that happens to open the next one is a rhythm, not a mistake.
                let brokeOff = stumble != nil || !phrases[i].endsSentence
                return brokeOff && Double(matched) >= 0.8 * Double(spoken.count)
            }
            if isRepeated { verdicts[i] = .falseStart }
        }
    }

    /// Later phrases near enough to be another try at the same line.
    private func following(_ i: Int, limit: Int) -> [Int] {
        Array(phrases.indices.dropFirst(i + 1).prefix(limit))
    }

    // MARK: Retakes

    private mutating func findRetakes() {
        var groupOf: [Int: Int] = [:]
        for j in phrases.indices where verdicts[j] == .keep && tokens[j].count >= 3 {
            let candidates = phrases.indices.prefix(j).suffix(16).reversed().filter { verdicts[$0] == .keep && tokens[$0].count >= 3 }
            guard let i = candidates.first(where: { isRetake($0, j) }) else { continue }
            if let group = groupOf[i] {
                groups[group].takes.append(j)
                groupOf[j] = group
            } else {
                groupOf[i] = groups.count
                groupOf[j] = groups.count
                groups.append(Group(takes: [i, j], chosen: j, needsReview: false))
            }
        }
        chooseTakes()
    }

    private func isRetake(_ i: Int, _ j: Int) -> Bool {
        let (a, b) = (tokens[i], tokens[j])
        let similarity = 2 * Double(Self.commonLength(a, b)) / Double(a.count + b.count)
        let hasCue = phrases.indices[(i + 1)..<j].contains { verdicts[$0] == .cue }
        if hasCue { return similarity >= 0.6 }
        guard similarity >= 0.75, !Self.saysSomethingElse(a, b) else { return false }
        // Said twice in one breath is emphasis. A retake has a gap, or is too long to be a refrain.
        let hasGap = phrases.indices[(i + 1)...j].contains { phrases[$0].followsLongPause }
        return hasGap || min(a.count, b.count) >= 8
    }

    /// Both sides have a meaningful word the other lacks, or they disagree on a number or a "not".
    private static func saysSomethingElse(_ a: [String], _ b: [String]) -> Bool {
        let (x, y) = (Set(a), Set(b))
        let (onlyA, onlyB) = (x.subtracting(y), y.subtracting(x))
        let isNumber = { (token: String) in token.allSatisfy(\.isNumber) }
        if onlyA.union(onlyB).contains(where: { isNumber($0) || negations.contains($0) }) { return true }
        return !onlyA.subtracting(smallWords).isEmpty && !onlyB.subtracting(smallWords).isEmpty
    }

    /// Takes filmed as one run are judged together, so the cut doesn't hop between performances.
    private mutating func chooseTakes() {
        var run: [Int] = []
        func isNextTo(_ a: Group, _ b: Group) -> Bool {
            a.takes.count == b.takes.count && zip(a.takes, b.takes).allSatisfy { $0 + 1 == $1 }
        }
        func settle(_ run: [Int]) {
            guard let first = run.first else { return }
            let totals = groups[first].takes.indices.map { attempt in
                run.reduce(0) { $0 + score(groups[$1].takes[attempt], attempt: attempt) }
            }
            guard let best = totals.indices.max(by: { totals[$0] < totals[$1] }) else { return }
            for group in run {
                groups[group].chosen = groups[group].takes[best]
                let texts = groups[group].takes.map { Set(tokens[$0]).subtracting(Self.smallWords) }
                groups[group].needsReview = Set(texts).count > 1
            }
        }
        for index in groups.indices {
            if let last = run.last, !isNextTo(groups[last], groups[index]) {
                settle(run)
                run = []
            }
            run.append(index)
        }
        settle(run)
    }

    private func score(_ i: Int, attempt: Int) -> Double {
        let words = phrases[i].words
        var score = 0.1 * Double(attempt)
        if phrases[i].endsSentence { score += 0.5 }
        score += 0.02 * Double(min(tokens[i].count, 30))
        score -= 0.4 * Double(tokens[i].filter(Self.fillers.contains).count)
        let known = words.compactMap(\.confidence)
        if !known.isEmpty { score += known.reduce(0, +) / Double(known.count) }
        for (a, b) in zip(words, words.dropFirst()) where b.range.start - a.range.end > .milliseconds(250) { score -= 0.15 }
        if Self.stumbles.contains(where: { tokens[i].count > $0.count && Array(tokens[i].suffix($0.count)) == $0 }) { score -= 2 }
        let scripted = script.map { 2 * Double(Self.commonLength($0, tokens[i])) / Double($0.count + tokens[i].count) }.max()
        return score + 5 * (scripted ?? 0)
    }

    // MARK: Alternative openings

    /// "One more time" followed by a different first line means two openings for the same video.
    private mutating func findOpenings() {
        guard let first = phrases.indices.first(where: { verdicts[$0] == .keep }),
              let cue = phrases.indices.first(where: { $0 > first && verdicts[$0] == .cue && isStrongCue($0) }),
              let next = phrases.indices.first(where: { $0 > cue && verdicts[$0] == .keep }) else { return }
        let inGroups = Set(groups.flatMap(\.takes))
        if inGroups.contains(first) {
            if let index = groups.firstIndex(where: { $0.takes.contains(first) }) { groups[index].isOpening = true }
            return
        }
        let between = phrases.indices[(first + 1)..<cue].filter { verdicts[$0] == .keep }
        // A long first attempt is the video itself, and the cue belongs to a line further in.
        guard !inGroups.contains(next), between.count <= 3 else { return }
        let unique = between.filter { !inGroups.contains($0) }
        for line in unique { attached[line] = first }
        // Keep the opening that still has its own lines, so nothing disappears without the creator choosing it.
        groups.append(Group(takes: [first, next], chosen: unique.isEmpty ? next : first, needsReview: true, isOpening: true))
    }

    private func isStrongCue(_ i: Int) -> Bool {
        let core = Array(tokens[i].drop(while: Self.softWords.contains))
        return !Self.stumbles.contains(core)
    }

    static func commonLength(_ a: [String], _ b: [String]) -> Int {
        var row = [Int](repeating: 0, count: b.count + 1)
        for x in a {
            var diagonal = 0
            for (index, y) in b.enumerated() {
                let above = row[index + 1]
                row[index + 1] = x == y ? diagonal + 1 : max(above, row[index])
                diagonal = above
            }
        }
        return row[b.count]
    }
}
