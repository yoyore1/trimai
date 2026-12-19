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
    var endsSentence: Bool { words.last.map { SpokenText.endsSentence($0.text) } ?? false }
    /// Whether a sentence ends after this many spoken words, not counting the ums.
    func endsSentence(after count: Int) -> Bool {
        var said = 0
        for word in words {
            said += SpokenText.tokens(word.text).filter { !Speech.fillers.contains($0) }.count
            if said >= count { return SpokenText.endsSentence(word.text) }
        }
        return false
    }
}

/// Finds false starts, restart cues and repeated takes in a transcript.
///
/// People pause in different places each time they say a line, so this compares stretches of words, never the pieces
/// between pauses. Every rule leans towards keeping: something is only left out when a better version of it is still in the cut.
struct TakeFinder {
    enum Verdict: Equatable { case keep, falseStart, cue, filler }

    struct Group {
        /// The first phrase of each take, in the order they were filmed.
        var takes: [Int]
        var chosen: Int
        var needsReview = false
        var isOpening = false
    }

    private(set) var verdicts: [Verdict]
    private(set) var groups: [Group] = []
    /// Phrases that come and go with a take: the rest of its line, or lines only said alongside it.
    private(set) var attached: [Int: Int] = [:]
    /// Every phrase of a take, by its first one. A line said with pauses in it has several.
    private(set) var pieces: [Int: [Int]] = [:]
    /// Phrases that stay, but that the creator should look at.
    private(set) var unsure: Set<Int> = []

    private let phrases: [Phrase]
    /// What was said, without the ums.
    private let tokens: [[String]]
    /// The same words as numbers. Words that sound alike share one.
    private let keys: [[Int]]
    private let isMutter: [Bool]
    private let isStumble: [Bool]
    private let script: [[String]]
    /// Earlier takes that already have their place in a group.
    private var isSettled: [Bool]
    /// Left out only because of where it was said, so it says nothing about the lines around it.
    private var muttered: Set<Int> = []

    init(phrases: [Phrase], script: String?) {
        self.phrases = phrases
        let said = phrases.map { $0.tokens.filter { !Speech.fillers.contains($0) } }
        tokens = said
        var known: [String: Int] = [:]
        keys = said.map { $0.map { token in
            let key = Speech.key(token), id = known[key] ?? known.count
            known[key] = id
            return id
        } }
        isMutter = said.map(Speech.isMuttering)
        isStumble = said.map { tokens in Self.isAgain(tokens) || Speech.stumbles.contains(Self.core(tokens)) || Speech.ending(of: [""] + tokens[...]).isClear
            && Speech.ending(of: [""] + tokens[...]).count == tokens.count }
        isSettled = phrases.map { _ in false }
        self.script = (script ?? "").split(whereSeparator: { ".!?\n".contains($0) }).map { SpokenText.tokens(String($0)) }
            .filter { $0.count >= 3 }
        verdicts = phrases.indices.map { index in
            let isFirst = index == 0
            let next = index + 1
            var standsAlone = !isFirst && (next == phrases.count || phrases[next].followsLongPause)
            // "Would I buy it again?" can have a pause in it.
            if Self.isAgain(said[index]), !isFirst { standsAlone = standsAlone && phrases[index - 1].endsSentence && !phrases[index].words[0].text.hasSuffix("?") }
            return Self.firstVerdict(said[index], standsAlone: standsAlone)
        }
        // The nearest tries are settled first. What's left of a longer restart then lines up with what was said again.
        for scope in [Scope.brokenOff, .sameLine, .anywhere] { findRepeats(scope) }
        groups.sort { $0.takes[0] < $1.takes[0] }
        chooseTakes()
        findOpenings()
        groups.sort { $0.takes[0] < $1.takes[0] }
    }

    private static func firstVerdict(_ tokens: [String], standsAlone: Bool) -> Verdict {
        if tokens.isEmpty { return .filler }
        let core = core(tokens)
        if Speech.cues.contains(core) || Speech.apologies.contains(core) { return .cue }
        // "Wait." can be the hook itself, so on its own it only counts as a mistake with silence after it.
        if Speech.stumbles.contains(core) || isAgain(tokens) { return standsAlone ? .cue : .keep }
        let hasCue = Speech.cues.contains { $0.count >= 2 && contains(tokens, $0) }
        return hasCue && Speech.isMuttering(tokens) ? .cue : .keep
    }

    private static func isAgain(_ tokens: [String]) -> Bool { core(tokens) == ["again"] }

    /// Without the "okay, so" at the front.
    private static func core(_ tokens: [String]) -> [String] {
        let rest = Array(tokens.drop { Speech.softWords.contains($0) || $0 == "sorry" })
        return rest.isEmpty ? Array(tokens.suffix(1)) : rest
    }

    private static func contains(_ tokens: [String], _ part: [String]) -> Bool {
        tokens.count >= part.count && (0...(tokens.count - part.count)).contains { Array(tokens[$0..<($0 + part.count)]) == part }
    }

    // MARK: Finding what was said again

    private enum Scope {
        /// A line that stops part of the way through and starts again right after.
        case brokenOff
        /// One whole line said again right after.
        case sameLine
        /// Several lines at once, or a line from further back.
        case anywhere
    }

    /// How many phrases back a line can be picked up again.
    private static let reach = 48

    /// Works backwards, so what comes after a phrase is already settled when it's compared.
    private mutating func findRepeats(_ scope: Scope) {
        for later in phrases.indices.reversed() where isOpen(later) {
            // Nearest first: the last failed try is out of the way before the one before it is looked at.
            for earlier in (max(0, later - Self.reach)..<later).reversed() where isOpen(earlier) && startAlike(earlier, later) {
                if let found = comparison(from: earlier, to: later, scope) { settle(found) }
            }
        }
    }

    private func isOpen(_ index: Int) -> Bool { verdicts[index] == .keep && !isSettled[index] }

    /// Two tries at a line begin the same way, give or take a word.
    private func startAlike(_ i: Int, _ j: Int) -> Bool {
        if keys[i].prefix(2).contains(where: keys[j].prefix(2).contains) { return true }
        return keys[i].suffix(Self.core(tokens[i]).count).first == keys[j].suffix(Self.core(tokens[j]).count).first
    }

    private struct Repeat {
        struct Line: Equatable {
            var earlier: [Int]
            var later: ClosedRange<Int>
            /// False when the earlier try stops part of the way through.
            var isWhole = true
        }
        var lines: [Line]
        var mutters: [Int]
        /// Nothing but muttering between the two tries.
        var isNext: Bool
    }

    private struct Spot {
        let token: String
        let key: Int
        let phrase: Int
    }

    private func spots(_ phrase: Int) -> [Spot] { zip(tokens[phrase], keys[phrase]).map { Spot(token: $0, key: $1, phrase: phrase) } }

    /// A quick look at the first phrase alone. Half of it has to come back, or lining up everything after it is wasted work.
    private func mayStartAgain(_ i: Int, at j: Int) -> Bool {
        let early = keys[i]
        var late: [Int] = []
        for phrase in j..<phrases.count where isOpen(phrase) {
            late += keys[phrase]
            if late.count >= early.count * 3 / 2 + 8 { break }
        }
        return Alignment.score(early, late) >= -4
    }

    /// One line, however many pauses it was said with.
    private static let longestLine = 10

    private func comparison(from i: Int, to j: Int, _ scope: Scope) -> Repeat? {
        guard mayStartAgain(i, at: j) else { return nil }
        let run = (i..<j).filter(isOpen)
        if scope != .anywhere, run.filter({ !isMutter[$0] }).count > Self.longestLine { return nil }
        let early = run.flatMap(spots)
        var late: [Spot] = []
        for phrase in j..<phrases.count where isOpen(phrase) {
            late += spots(phrase)
            if late.count >= early.count * 3 / 2 + 8 { break }
        }
        let alignment = Alignment(early.map(\.key), late.map(\.key), isFree: early.map { isMutter[$0.phrase] },
                                  ends: run.reduce(into: []) { ends, phrase in ends.append((ends.last ?? 0) + tokens[phrase].count) })
        // Everything since then said again is the clearest sign of a restart, so the longest stretch is tried first.
        var count = early.count
        for position in run.indices.reversed() {
            defer { count -= tokens[run[position]].count }
            if count > alignment.rows || isMutter[run[position]] && position > 0 { continue }
            if let found = judge(Array(run[...position]), others: run[(position + 1)...].filter { !isMutter[$0] },
                                 count: count, early: early, late: late, alignment: alignment, next: j) {
                switch scope {
                case .brokenOff: return found.isNext && found.lines.count == 1 && !found.lines[0].isWhole ? found : nil
                case .sameLine: return found.isNext && found.lines.count == 1 ? found : nil
                case .anywhere: return found
                }
            }
        }
        return nil
    }

    /// The phrase that this one carries on from, when nothing suggests a new line.
    private func lineBefore(_ index: Int) -> Int? {
        var previous = index - 1
        while previous >= 0, verdicts[previous] == .falseStart || verdicts[previous] == .filler { previous -= 1 }
        guard previous >= 0, isOpen(previous), phrases[previous].clip == phrases[index].clip, !finishesLine(previous) else { return nil }
        return previous
    }

    /// Decides whether the earlier stretch is a failed or a second try at what follows `next`.
    private func judge(_ run: [Int], others: [Int], count: Int, early: [Spot], late: [Spot], alignment: Alignment, next: Int) -> Repeat? {
        let last = run[run.count - 1]
        let ending = Speech.ending(of: tokens[last][...])
        var stumble = ending.count
        if stumble > 0 {
            // It belongs to the line when the next try says it too, or when nothing sets it apart.
            let said = Set(alignment.best(for: count).pairs.map(\.early))
            let words = phrases[last].words, index = words.count - stumble
            let hasPause = phrases[next].start - phrases[last].end >= .milliseconds(100)
                || index > 0 && words[index].range.start - words[index - 1].range.end >= .milliseconds(100)
            // "It is what... it is." The next try says less, so it isn't a better one.
            let sentence = late.prefix { spot in !(next..<spot.phrase).contains { phrases[$0].endsSentence } }.count
            if said.isSuperset(of: (count - stumble)..<count) || !ending.isClear && (!hasPause || sentence < count) { stumble = 0 }
        }
        let spoken = count - stumble
        var (end, pairs) = alignment.best(for: spoken)
        guard let start = pairs.first else { return nil }
        // When the words just before both tries match too, the line began earlier. The comparison from there finds all of it.
        func wordBefore(_ phrase: Int, after limit: Int) -> Int? {
            let previous = ((limit + 1)..<max(limit + 1, phrase)).last { verdicts[$0] == .keep }
            return previous.flatMap { phrases[$0].clip == phrases[phrase].clip ? keys[$0].last : nil }
        }
        let before = start.early > 0 ? early[start.early - 1].key : wordBefore(run[0], after: -1)
        let beforeNext = start.late > 0 ? late[start.late - 1].key : wordBefore(next, after: last)
        if let before, before == beforeNext { return nil }
        // Nor does this stretch end with the first words of the next try: "You only need two. Let me start over. You, only need two."
        if run.count > 1, keys[last].count <= start.early, keys[last] == early[(start.early - keys[last].count)..<start.early].map(\.key) { return nil }
        var stopsMidWord = false
        if pairs.last?.early != spoken - 1, end < late.count {
            let (word, whole) = (early[spoken - 1].token, late[end].token)
            // Silence after most of a line, with no full stop, says the last word was never finished.
            stopsMidWord = stumble == 0 && pairs.count >= 4 && !phrases[last].endsSentence && phrases[last + 1].followsLongPause
                && Speech.isBrokenOff(word, from: whole)
            if stopsMidWord || Speech.isBeginning(word, of: whole) {
                // The last word was broken off too.
                pairs.append((spoken - 1, end))
                end += 1
            }
        }
        let matched = Set(pairs.map(\.early))
        let counted = (0..<spoken).filter { matched.contains($0) || !isMutter[early[$0].phrase] }
        let missed = counted.filter { !matched.contains($0) }.map { early[$0].token }
        for phrase in run where !isMutter[phrase] {
            let own = counted.filter { early[$0].phrase == phrase }
            let lost = own.filter { !matched.contains($0) }
            guard lost.count * 2 <= own.count else { return nil }
            // "I changed" isn't said again by "I have tried", even though half the words match.
            guard phrase == last || lost.filter({ !Speech.smallWords.contains(early[$0].token) }).count * 3 <= own.count else { return nil }
        }

        let between = (last + 1)..<next
        let isNext = others.isEmpty
        let gaveUp = stumble > 0 && ending.isClear
        let cueFollows = gaveUp || between.first { verdicts[$0] != .filler }.map(isCue) == true
        let cueBefore = between.last { verdicts[$0] != .filler }.map(isCue) == true
        let hasGap = phrases[(last + 1)...next].contains(where: \.followsLongPause)

        let lastLate = late[end - 1].phrase
        let stopsThere = end == late.count || late[end].phrase != lastLate
        let finishes = stopsThere && (finishesLine(lastLate, from: next) || goOnAlike(last, lastLate) || !(lastLate + 1..<phrases.count).contains(where: isOpen))
        let isBroken = gaveUp || stopsMidWord || !finishes && (stumble > 0 || !finishesLine(last))

        if isBroken {
            let share = Double(pairs.count) / Double(counted.count)
            let said = counted.map { early[$0].token }
            guard isNext || cueFollows, Double(pairs.count) >= 0.5 * Double(end) else { return nil }
            guard cueFollows ? share >= 0.5 : share >= 0.8 && Set(missed).isSubset(of: Speech.smallWords) else { return nil }
            if counted.count < 3 {
                // "Day after day after day."
                if end < late.count, late[end].key == early[0].key { return nil }
                if counted.count == 1, !cueFollows {
                    let word = early[counted[0]].token
                    guard word == late[start.late].token else { return nil }
                    // "Let me know if you try, it. It takes a minute." The first one ends its line.
                    if Speech.endings.contains(word), phrases[next].start - phrases[last].end >= .milliseconds(320), lineBefore(run[0]) != nil { return nil }
                }
                // So few words prove little. They have to open the next try, and not be there for effect: "So good. So good."
                guard isNext, late[..<start.late].allSatisfy({ Speech.softWords.contains($0.token) }) else { return nil }
                guard cueFollows || !said.contains(where: Speech.emphasis.contains)
                    || !said.allSatisfy({ Speech.emphasis.contains($0) || $0 == "so" }) else { return nil }
            }
        } else {
            // All of the later phrase counts, not only the part that matched.
            let whole = late[..<end].count + late[end...].prefix { $0.phrase == lastLate }.count
            let similarity = 2 * Double(pairs.count) / Double(counted.count + whole)
            let added = (0..<whole).filter { index in !pairs.contains { $0.late == index } }.map { late[$0].token }
            let shortest = min(counted.count, whole)
            if isNext, cueFollows || cueBefore {
                guard similarity >= 0.6, shortest >= 2 else { return nil }
            } else {
                // When the endings differ, the rest of the later sentence shows what it says instead.
                let rest = missed.isEmpty || phrases[lastLate].endsSentence ? [] : late[whole...].prefix(4).map(\.token)
                // "I was tired. I was really tired."
                let isStronger = missed.isEmpty && !added.isEmpty && added.allSatisfy { Speech.emphasis.contains($0) || $0 == "so" }
                let isExact = missed.isEmpty && added.isEmpty
                // "So what the blanket does? So what the blanket does, it keeps you warm." The next try says all of it and goes on, so nothing
                // is lost. Someone who stops there can sound like they asked a question.
                let goesOn = isNext && missed.isEmpty && pairs.first?.late == 0 && end == pairs.count && end < late.count
                    && !phrases[late[end - 1].phrase].endsSentence(after: late[..<end].filter { $0.phrase == late[end - 1].phrase }.count)
                    && shortest >= (phrases[last].words.last?.text.hasSuffix("?") == true ? 4 : 5)
                guard goesOn || similarity >= 0.75, shortest >= 3, hasGap || shortest >= 8 || isExact && shortest >= 5 || goesOn, !isStronger,
                      !Speech.saySomethingElse(counted.map { early[$0].token }, late[..<whole].map(\.token) + rest) else { return nil }
                // A line that comes back much later can be a refrain. Going back for it needs a cue, or enough words to be sure.
                guard isNext || cueBefore || shortest >= 6 && others.count <= 6 else { return nil }
            }
        }
        return Repeat(lines: lines(run, pairs: pairs, early: early, late: late, isBroken: isBroken),
                      mutters: (run + (isNext ? Array(between) : [])).filter { phrase in
                          isOpen(phrase) && isMutter[phrase] && !pairs.contains { early[$0.early].phrase == phrase }
                      }, isNext: isNext)
    }

    /// A recogniser can put a full stop after one or two lonely words: "The. Texture is light."
    private func finishesLine(_ phrase: Int, from start: Int = 0) -> Bool {
        guard phrases[phrase].endsSentence else { return false }
        var words = 0, part: Int? = phrase
        while words <= 2, let current = part, current >= start {
            words += tokens[current].count
            part = lineBefore(current)
        }
        return words > 2
    }

    /// Both are followed by takes of the same line, so they end in the same place.
    private func goOnAlike(_ i: Int, _ j: Int) -> Bool {
        func following(_ index: Int) -> Int? { (index + 1..<phrases.count).first { verdicts[$0] == .keep } }
        guard let a = following(i), let b = following(j) else { return false }
        return groups.contains { $0.takes.contains(a) && $0.takes.contains(b) }
    }

    private func isCue(_ phrase: Int) -> Bool { verdicts[phrase] == .cue && !muttered.contains(phrase) || isStumble[phrase] }

    /// Pairs up whole lines. One can be a single piece in one take and three in the next, so pieces join until a sentence ends.
    private func lines(_ run: [Int], pairs: [(early: Int, late: Int)], early: [Spot], late: [Spot], isBroken: Bool) -> [Repeat.Line] {
        var lines: [Repeat.Line] = []
        for phrase in run {
            var partners: [Int: Int] = [:]
            for pair in pairs where early[pair.early].phrase == phrase { partners[late[pair.late].phrase, default: 0] += 1 }
            if partners.isEmpty, isMutter[phrase] { continue }
            let most = partners.values.max() ?? 0
            let same = partners.filter { $0.value == most || $0.value * 2 >= min(tokens[phrase].count, tokens[$0.key].count) }.keys
            guard let low = same.min(), let high = same.max() else {
                if !lines.isEmpty { lines[lines.count - 1].earlier.append(phrase) }
                continue
            }
            if let line = lines.last, let before = line.earlier.last,
               low <= line.later.upperBound || !phrases[before].endsSentence && !phrases[line.later.upperBound].endsSentence {
                lines[lines.count - 1] = Repeat.Line(earlier: line.earlier + [phrase], later: min(low, line.later.lowerBound)...max(high, line.later.upperBound))
            } else {
                lines.append(Repeat.Line(earlier: [phrase], later: low...high))
            }
        }
        if isBroken, !lines.isEmpty { lines[lines.count - 1].isWhole = false }
        return lines
    }

    private mutating func settle(_ found: Repeat) {
        for phrase in found.mutters where verdicts[phrase] == .keep {
            verdicts[phrase] = .cue
            muttered.insert(phrase)
        }
        for line in found.lines {
            let later = line.later.filter { isOpen($0) }
            if line.isWhole, canBeTake(line.earlier), canBeTake(later) {
                join(line.earlier, later)
                for phrase in line.earlier { isSettled[phrase] = true }
            } else {
                drop(line.earlier)
            }
        }
    }

    /// A phrase can only belong to one take.
    private func canBeTake(_ run: [Int]) -> Bool {
        guard let first = run.first, run.allSatisfy({ phrases[$0].clip == phrases[first].clip }) else { return false }
        return pieces[first].map { $0 == run } ?? run.allSatisfy { attached[$0] == nil && pieces[$0] == nil }
    }

    private mutating func join(_ earlier: [Int], _ later: [Int]) {
        for run in [earlier, later] where pieces[run[0]] == nil {
            pieces[run[0]] = run
            for phrase in run.dropFirst() { attached[phrase] = run[0] }
        }
        let known = groups.indices.filter { groups[$0].takes.contains(earlier[0]) || groups[$0].takes.contains(later[0]) }
        let takes = Set(known.flatMap { groups[$0].takes } + [earlier[0], later[0]])
        for index in known.reversed() { groups.remove(at: index) }
        groups.append(Group(takes: takes.sorted(), chosen: later[0]))
    }

    /// Leaves out a try that was said again in full. Any take it was part of goes too, along with that line's other tries.
    private mutating func drop(_ run: [Int]) {
        var gone = Set(run)
        for (index, group) in groups.enumerated().reversed() where group.takes.contains(where: { !gone.isDisjoint(with: pieces[$0] ?? [$0]) }) {
            gone.formUnion(group.takes.flatMap { pieces[$0] ?? [$0] })
            groups.remove(at: index)
        }
        for phrase in gone {
            verdicts[phrase] = .falseStart
            (pieces[phrase], attached[phrase]) = (nil, nil)
        }
    }

    // MARK: Choosing between takes

    /// Takes filmed as one run are judged together, so the cut doesn't hop between performances.
    private mutating func chooseTakes() {
        var run: [Int] = []
        func isNextTo(_ a: Group, _ b: Group) -> Bool {
            a.takes.count == b.takes.count && zip(a.takes, b.takes).allSatisfy { first, second in
                let end = (pieces[first]?.last ?? first) + 1
                return end <= second && (end..<second).allSatisfy { verdicts[$0] != .keep }
            }
        }
        func settle(_ run: [Int]) {
            guard let first = run.first else { return }
            let totals = groups[first].takes.indices.map { attempt in
                run.reduce(0) { total, group in
                    let takes = groups[group].takes
                    return total + score(takes[attempt], attempt: attempt, others: takes.filter { $0 != takes[attempt] })
                }
            }
            guard let best = totals.indices.max(by: { totals[$0] < totals[$1] }) else { return }
            for group in run {
                let chosen = groups[group].takes[best]
                groups[group].chosen = chosen
                groups[group].needsReview = groups[group].takes.contains { $0 != chosen && Speech.differ(line($0), line(chosen)) }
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

    private func line(_ take: Int) -> [String] { (pieces[take] ?? [take]).filter { verdicts[$0] == .keep }.flatMap { tokens[$0] } }

    private func score(_ take: Int, attempt: Int, others: [Int]) -> Double {
        let parts = (pieces[take] ?? [take]).filter { verdicts[$0] == .keep }
        let words = parts.flatMap { phrases[$0].words }
        let said = line(take)
        var score = 0.1 * Double(attempt)
        // Running on into the rest of the sentence is as good as a full stop: "So what the blanket does, | it keeps you warm."
        if parts.last.map({ phrases[$0].endsSentence || runsOn($0, others: others) }) == true { score += 0.5 }
        score += 0.02 * Double(min(said.count, 30))
        // Without a full stop, the start of the next line can be stuck to the end of this one. Losing it would lose words.
        if others.contains(where: { goesOn(said, past: line($0)) }) { score += 4 }
        score -= 0.4 * Double(parts.flatMap { phrases[$0].tokens }.filter(Speech.fillers.contains).count)
        let known = words.compactMap(\.confidence)
        if !known.isEmpty { score += known.reduce(0, +) / Double(known.count) }
        for (a, b) in zip(words, words.dropFirst()) where b.range.start - a.range.end > .milliseconds(250) { score -= 0.15 }
        let scripted = script.map { 2 * Double(Self.commonLength($0, said)) / Double($0.count + said.count) }.max()
        return score + 5 * (scripted ?? 0)
    }

    private func runsOn(_ phrase: Int, others: [Int]) -> Bool {
        guard let next = (phrase + 1..<phrases.count).first(where: { verdicts[$0] == .keep }) else { return false }
        return phrases[next].clip == phrases[phrase].clip && !others.contains(next)
    }

    private func goesOn(_ said: [String], past other: [String]) -> Bool {
        guard said.count > other.count, !Speech.isMuttering(Array(said[other.count...])) else { return false }
        let (a, b) = (other.map(Speech.key), said.prefix(other.count).map(Speech.key))
        return a == b || said.count >= other.count + 2 && Self.commonLength(a, b) * 4 >= a.count * 3
    }

    // MARK: Someone else's choice

    /// Leaves out exactly these phrases instead of what the rules found. Takes of one line stay side by side, so they can still be
    /// swapped, as long as the choice keeps one of them whole and nothing has to move.
    mutating func follow(_ choice: LineChoice) {
        let (found, members, owners) = (groups, pieces, attached)
        (groups, pieces, attached) = ([], [:], [:])
        func isSaid(_ phrase: Int) -> Bool { !tokens[phrase].isEmpty }
        func isIn(_ phrase: Int) -> Bool { isSaid(phrase) && !choice.leftOut.contains(phrase) }
        verdicts = phrases.indices.map { !isSaid($0) ? .filler : isIn($0) ? .keep : verdicts[$0] == .cue ? .cue : .falseStart }
        unsure = choice.toCheck.filter { phrases.indices.contains($0) && isIn($0) }
        for var group in found {
            let parts = group.takes.map { take in
                Set((members[take] ?? [take]) + owners.filter { $0.value == take }.keys).filter(isSaid)
            }
            let whole = parts.indices.filter { parts[$0].allSatisfy(isIn) }
            // The cut puts everything between the first and last piece of a take beside it, so nothing that stays can be in there.
            func isClear(_ take: Int) -> Bool { !(take...(members[take]?.last ?? take)).contains(where: isIn) }
            guard whole.count == 1, let index = whole.first,
                  parts.indices.allSatisfy({ $0 == index || !parts[$0].contains(where: isIn) && isClear(group.takes[$0]) }),
                  !(group.takes[0]..<group.takes[index]).contains(where: isIn) else { continue }
            for (take, part) in zip(group.takes, parts) {
                pieces[take] = members[take]
                for phrase in part {
                    verdicts[phrase] = .keep
                    attached[phrase] = owners[phrase]
                }
            }
            let chosen = group.takes[index]
            if chosen != group.chosen { group.needsReview = group.takes.contains { $0 != chosen && Speech.differ(line($0), line(chosen)) } }
            if !unsure.isDisjoint(with: parts[index]) {
                group.needsReview = true
                unsure.subtract(parts[index])
            }
            group.chosen = chosen
            groups.append(group)
        }
    }

    // MARK: Alternative openings

    /// "One more time" followed by a different first line means two openings for the same video.
    private mutating func findOpenings() {
        guard let first = phrases.indices.first(where: { verdicts[$0] == .keep }) else { return }
        if findSecondGreeting(after: first) { return }
        let cues = phrases.indices.filter { index in
            let core = Self.core(tokens[index])
            return index > first && verdicts[index] == .cue && !muttered.contains(index)
                && (Speech.cues.contains(core) && !Speech.delays.contains(core) || Self.isAgain(tokens[index]))
        }
        if let index = groups.firstIndex(where: { $0.takes.contains(first) }) {
            if cues.contains(where: { $0 < groups[index].takes[groups[index].takes.count - 1] }) { groups[index].isOpening = true }
            return
        }
        // A cue after a failed or repeated line belongs to that line.
        let cue = cues.first { cue in
            let before = (first..<cue).last { verdicts[$0] == .keep || verdicts[$0] == .falseStart }
            return before.map { verdicts[$0] == .keep && !isSettled[$0] } ?? false
        }
        guard let cue, let next = (cue..<phrases.count).first(where: { verdicts[$0] == .keep }) else { return }
        let inGroups = Set(groups.flatMap(\.takes)).union(attached.keys)
        func sentence(from start: Int, before limit: Int) -> [Int] {
            var line = [start]
            for phrase in (start + 1)..<max(start + 1, limit) where verdicts[phrase] == .keep {
                let last = line[line.count - 1]
                guard !phrases[last].endsSentence, !phrases[phrase].followsLongPause, !inGroups.contains(phrase), line.count < 4 else { break }
                line.append(phrase)
            }
            return line
        }
        let hook = sentence(from: first, before: cue)
        let between = ((hook[hook.count - 1] + 1)..<cue).filter { verdicts[$0] == .keep }
        // A long first attempt is the video itself, and the cue belongs to a line further in.
        guard !inGroups.contains(next), between.count <= 4 else { return }
        let other = sentence(from: next, before: phrases.count)
        // Nor is it another opening when it says a later part of the first one again.
        let words = other.flatMap { keys[$0] }
        if hook.dropFirst().contains(where: { Self.commonLength(keys[$0], words) * 2 >= keys[$0].count }) { return }
        let unique = between.filter { !inGroups.contains($0) }
        for line in hook.dropFirst() + unique { attached[line] = first }
        for line in other.dropFirst() { attached[line] = next }
        (pieces[first], pieces[next]) = (hook, other)
        // Keep the opening that still has its own lines, so nothing disappears without the creator choosing it.
        groups.append(Group(takes: [first, next], chosen: unique.isEmpty ? next : first, needsReview: true, isOpening: true))
    }

    /// More words than this before the second greeting could be the video itself.
    private static let longestFailedOpening = 25

    /// A video says hello once. "Hey guys" again after a pause means it started over, whatever comes next. Everything before that is
    /// one try, kept as another opening so nothing is lost.
    private mutating func findSecondGreeting(after first: Int) -> Bool {
        guard greets(first) else { return false }
        var tries: [[Int]] = []
        var start = first
        for next in (first + 1)..<max(first + 1, phrases.count) where verdicts[next] == .keep && phrases[next].followsLongPause && greets(next) {
            guard phrases[next].clip == phrases[first].clip else { break }
            let said = (start..<next).filter { verdicts[$0] == .keep }
            if said.reduce(0, { $0 + tokens[$1].count }) > Self.longestFailedOpening { break }
            tries.append(said)
            start = next
        }
        guard !tries.isEmpty else { return false }

        // The failed tries leave as a whole, so none of their lines can stand in for one that was said again later.
        let failed = Set(tries.joined())
        for index in groups.indices.reversed() {
            let takes = groups[index].takes, left = takes.filter { $0 != start && failed.isDisjoint(with: pieces[$0] ?? [$0]) }
            guard left.count < takes.count else { continue }
            let isOver = left.count < 2
            for take in isOver ? takes : takes.filter({ !left.contains($0) }) {
                for phrase in pieces[take] ?? [take] { (pieces[phrase], attached[phrase]) = (nil, nil) }
            }
            if isOver {
                groups.remove(at: index)
            } else {
                groups[index].takes = left
                if !left.contains(groups[index].chosen) { groups[index].chosen = left[left.count - 1] }
            }
        }
        for said in tries + [[start]] {
            pieces[said[0]] = said
            for phrase in said.dropFirst() { attached[phrase] = said[0] }
        }
        let saidAgain = phrases.indices.filter { $0 >= start && verdicts[$0] == .keep }.prefix(Self.longestLine).flatMap { tokens[$0] }
        groups.append(Group(takes: tries.map { $0[0] } + [start], chosen: start,
                            needsReview: tries.contains { Speech.hasMore($0.flatMap { tokens[$0] }, than: saidAgain) }, isOpening: true))
        return true
    }

    /// "Hey" and "guys" can have a breath between them.
    private func greets(_ index: Int) -> Bool {
        let next = index + 1
        let isSplit = tokens[index].count < 3 && next < phrases.count && !phrases[next].followsLongPause && phrases[next].clip == phrases[index].clip
        return Speech.isGreeting(tokens[index] + (isSplit ? tokens[next] : []))
    }

    static func commonLength<Word: Equatable>(_ a: [Word], _ b: [Word]) -> Int {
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

/// Lines up two stretches of words, allowing for extra, missing and different ones.
private struct Alignment {
    private let early: [Int]
    private let late: [Int]
    private let isFree: [Bool]
    private var table: [Int]
    /// How many of the earlier words are lined up. Once a phrase has drifted too far from what was said later, the rest can't belong to it.
    private(set) var rows = 0
    private let columns: Int

    /// Words marked as free, like a muttered "okay", cost nothing to leave out.
    init(_ early: [Int], _ late: [Int], isFree: [Bool], ends: [Int]) {
        (self.early, self.late, self.isFree, columns) = (early, late, isFree, late.count + 1)
        table = [Int](repeating: 0, count: (early.count + 1) * (late.count + 1))
        for column in 1..<(late.count + 1) { table[column] = -column }
        for end in ends {
            for row in (rows + 1)..<(end + 1) {
                table[row * columns] = table[(row - 1) * columns] - skip(row)
                for column in 1..<columns { table[row * columns + column] = max(match(row, column), up(row, column), left(row, column)) }
            }
            rows = end
            if (table[(end * columns)..<((end + 1) * columns)].max() ?? 0) < -8 { break }
        }
    }

    private func skip(_ row: Int) -> Int { isFree[row - 1] ? 0 : 1 }
    private func match(_ row: Int, _ column: Int) -> Int {
        table[(row - 1) * columns + column - 1] + (early[row - 1] == late[column - 1] ? 2 : -2)
    }
    private func up(_ row: Int, _ column: Int) -> Int { table[(row - 1) * columns + column] - skip(row) }
    private func left(_ row: Int, _ column: Int) -> Int { table[row * columns + column - 1] - 1 }

    /// How well the whole of one stretch fits anywhere at the start of another.
    static func score(_ early: [Int], _ late: [Int]) -> Int {
        var row = Array((0...late.count).map { -$0 })
        for word in early {
            var diagonal = row[0]
            row[0] -= 1
            for column in late.indices {
                let above = row[column + 1]
                row[column + 1] = max(diagonal + (word == late[column] ? 2 : -2), above - 1, row[column] - 1)
                diagonal = above
            }
        }
        return row.max() ?? 0
    }

    /// Where the first `count` earlier words end in the later stretch, and which words match.
    func best(for count: Int) -> (end: Int, pairs: [(early: Int, late: Int)]) {
        guard count > 0 else { return (0, []) }
        let scores = table[(count * columns)..<((count + 1) * columns)]
        guard let top = scores.max(), top > 0, let end = scores.firstIndex(of: top) else { return (0, []) }
        var (row, column) = (count, end - count * columns)
        let last = column
        var pairs: [(early: Int, late: Int)] = []
        while row > 0, column > 0 {
            let value = table[row * columns + column]
            if value == match(row, column), early[row - 1] == late[column - 1] {
                pairs.append((row - 1, column - 1))
                (row, column) = (row - 1, column - 1)
            } else if value == up(row, column) {
                row -= 1
            } else if value == left(row, column) {
                column -= 1
            } else {
                (row, column) = (row - 1, column - 1)
            }
        }
        return (last, pairs.reversed())
    }
}
