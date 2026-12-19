import Foundation
import Testing
@testable import TrimCore

/// Gives the same "random" shoot every time it starts from the same number.
private struct Dice: RandomNumberGenerator {
    private var state: UInt64
    init(_ seed: Int) { state = UInt64(truncatingIfNeeded: seed) &* 0xD134_2543_DE82_EF95 }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = (state ^ (state >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    mutating func chance(_ share: Double) -> Bool { Double.random(in: 0..<1, using: &self) < share }
    mutating func pick<T>(_ list: [T]) -> T { list[Int.random(in: list.indices, using: &self)] }
    mutating func pause(_ range: ClosedRange<Int>) -> Int { Int.random(in: range, using: &self) }
}

/// A made-up shoot. Someone reads a script, pauses in odd places, loses lines, mutters and starts again.
private struct Shoot {
    struct Place: Hashable { var line: Int, word: Int }

    enum Manner: String, CaseIterable, CustomTestStringConvertible {
        /// Loses a line, goes quiet and starts it again.
        case careful
        /// Talks straight through mistakes, with hardly a pause before the next try.
        case hurried
        /// Either of them, and some words come back wrong.
        case misheard

        var testDescription: String { rawValue }

        /// How many shoots have to come back word for word. When words are heard wrong, two tries at a line can look like two
        /// different lines. Both stay in then, because an extra line is easy to cut and a lost one is easy to miss.
        var passMark: Double {
            switch self {
            case .careful: 0.97
            case .hurried: 0.9
            case .misheard: 0.7
            }
        }
    }

    static let lines = [
        "I stopped buying seven-dollar lattes.", "This is Sweet Coffee.", "Use code BEAN15 for ten percent off.",
        "It takes about thirty seconds to make.", "My skin was so dry last winter.", "Then I found this little bottle.",
        "I put it on right after the shower.", "You only need two or three drops.", "The texture is really light.",
        "And it never leaves my face greasy.", "Honestly I was not expecting that.", "My sister asked me what I changed.",
        "So here is the whole routine.", "First you warm it up in your hands.", "Let me know if you try it.",
        "I have tried so many of these.", "Most of them end up in a drawer.", "This one lives next to my sink.",
    ]
    static let asides = ["wait", "wait.", "sorry", "ugh", "okay", "okay.", "no no", "hold on", "oh my god", "weight.", "what", "damn",
                         "sorry, one sec"]
    static let cues = ["one more time", "let me try that again", "again", "let me start over"]
    static let slips = ["This": "These", "the": "a", "lattes.": "latte.", "drops.": "drop.", "it": "in", "little": "legal", "light.": "like.",
                        "My": "Why", "sink.": "sync.", "tried": "try", "found": "find", "warm": "warn", "hands.": "hand.", "So": "Though",
                        "seconds": "second", "asked": "ask", "code": "coat", "right": "write", "dry": "try", "end": "and"]

    var take = Take()
    var script: [String] = []
    /// Where each spoken word sits in the script. Muttering has no place.
    private(set) var places: [MediaTime: Place] = [:]
    private var dice: Dice
    private let manner: Manner
    private var isHurried = false

    init(_ seed: Int, _ manner: Manner = .careful) {
        dice = Dice(seed)
        self.manner = manner
        script = Array(Self.lines.shuffled(using: &dice).prefix(Int.random(in: 3...6, using: &dice)))
        var line = 0
        while line < script.count {
            if line > 0, line < 3, dice.chance(0.08) {
                // Goes right back to the top.
                take.say(dice.chance(0.5) ? "Let me start over." : "From the top.", then: dice.pause(500...2500))
                for earlier in 0..<line { read(earlier, then: dice.pause(300...1200)) }
            }
            isHurried = manner == .hurried || manner == .misheard && dice.chance(0.5)
            if dice.chance(0.3) { lose(line) }
            if dice.chance(0.2) {
                read(line, then: dice.pause(800...3000))
                if dice.chance(0.5) { take.say(dice.pick(Self.cues), then: dice.pause(500...2000)) }
            }
            read(line, then: dice.pause(250...1500))
            line += 1
        }
    }

    /// Breaks off part of the way through, sometimes twice, and often says something about it.
    private mutating func lose(_ line: Int) {
        let words = script[line].split(separator: " ").count
        for _ in 0..<(dice.chance(0.25) ? 2 : 1) {
            read(line, upTo: Int.random(in: 1..<words, using: &dice), then: dice.pause(isHurried ? 60...300 : 400...2000))
            if dice.chance(0.5) { take.say(dice.pick(Self.asides), then: dice.pause(isHurried ? 60...400 : 400...2500)) }
        }
    }

    private mutating func read(_ line: Int, upTo count: Int? = nil, then silence: Int) {
        let words = script[line].split(separator: " ").map(String.init).prefix(count ?? .max)
        var repair = isHurried && count == nil && dice.chance(0.2) ? Int.random(in: 2..<words.count, using: &dice) : nil
        var index = 0
        while index < words.count {
            if index == repair {
                // Goes back over the last few words without stopping: "what I, what I changed".
                repair = nil
                index -= Int.random(in: 1...min(3, index), using: &dice)
                take.cursor += dice.pause(60...300)
            }
            let word = words[index]
            defer { index += 1 }
            let isLast = index == words.count - 1
            if dice.chance(0.03) { take.say("um", then: dice.pause(60...500)) }
            // Recognisers leave out some full stops, and put others where someone only paused.
            var text = manner == .misheard && dice.chance(0.2) ? Self.slips[word] ?? word : word
            let pauses = !isLast && dice.chance(0.1)
            if isLast, count == nil, dice.chance(0.15) { text = String(text.dropLast()) }
            if pauses, dice.chance(0.15) { text += "." }
            let range = take.say(text, then: isLast ? silence : pauses ? dice.pause(340...1300) : 60)
            places[range.start] = Place(line: line, word: index)
        }
    }

    struct Result { var extra = 0, missing = 0, isInOrder = true }

    func result() throws -> (Result, FirstCut) {
        let cut = try FirstCutBuilder.build([take.evidence()])
        let heard = cut.timeline.keptWords(in: cut.material).filter { SpokenText.tokens($0.word.text) != ["um"] }
        let found = heard.compactMap { places[$0.word.range.start] }
        let wanted = script.indices.flatMap { line in script[line].split(separator: " ").indices.enumerated().map { Place(line: line, word: $0.offset) } }
        let result = Result(extra: heard.count - Set(found).count, missing: Set(wanted).subtracting(found).count,
                            isInOrder: Array(found) == found.sorted { ($0.line, $0.word) < ($1.line, $1.word) })
        return (result, cut)
    }
}

/// Real footage is messier than any example written by hand. These shoots are invented, so they measure the rules, not how well
/// anyone is heard.
@Suite("Messy shoots") struct MessyShootTests {
    /// Another range of shoots, to check that the rules aren't only right about these.
    private static let firstSeed = Int(ProcessInfo.processInfo.environment["FIRST_SHOOT"] ?? "") ?? 1

    @Test(arguments: Shoot.Manner.allCases) private func theScriptComesBack(_ manner: Shoot.Manner) throws {
        let shoots = 400
        var perfect = 0, lossy = 0, extra = 0, unordered = 0, shown = 0
        for seed in Self.firstSeed..<(Self.firstSeed + shoots) {
            let shoot = Shoot(seed, manner)
            let (result, cut) = try shoot.result()
            if result.missing > 0 { lossy += 1 }
            if result.extra > 0 { extra += 1 }
            if !result.isInOrder { unordered += 1 }
            if result.extra == 0, result.missing == 0, result.isInOrder { perfect += 1; continue }
            guard shown < 25 else { continue }
            shown += 1
            print("SHOOT \(manner) \(seed) extra \(result.extra) missing \(result.missing) ordered \(result.isInOrder)"
                + "\nSHOOT   said:  " + shoot.take.described + "\nSHOOT   heard: " + cut.heard)
        }
        print("SHOOT TOTAL \(manner): perfect \(perfect) of \(shoots), something extra in \(extra), missing in \(lossy), out of order in \(unordered)")
        #expect(Double(perfect) / Double(shoots) >= manner.passMark)
        #expect(Double(lossy) / Double(shoots) <= 0.01)
    }

    /// Scripts that repeat themselves on purpose, read without a mistake. Pauses can fall anywhere and full stops can go missing.
    @Test(arguments: [
        ["No sugar.", "No milk.", "No nonsense."],
        ["I love the smell.", "I love the taste.", "I love the crunch."],
        ["It works.", "It really works."],
        ["This is insane.", "This is the best thing I have ever tried."],
        ["I use it in the morning.", "I use it in the evening."],
        ["You need ice.", "You need milk.", "That is it."],
        ["Stop.", "Stop buying lattes.", "Make this at home."],
        ["It costs twenty dollars.", "It costs less than lunch."],
        ["Is it worth it?", "Yes.", "Is it expensive?", "No."],
        ["Day one.", "My skin was dry.", "Day two.", "My skin was better.", "Day three.", "My skin was glowing."],
        ["So good.", "So good.", "I am serious."],
        ["I tried the red one.", "I tried the blue one.", "I kept the green one."],
        ["Wait.", "You have never tried this?", "Wait for it."],
        ["First you pour the milk.", "Then you pour the coffee.", "Then you drink it."],
        ["It is not a cream.", "It is not a gel.", "It is an oil."],
        ["I was tired.", "I was really tired.", "Then I found this."],
        ["Five dollars a day.", "Thirty five dollars a week.", "That is a lot of coffee."],
        ["Would I buy it again?", "Again and again."],
        ["I do this every morning.", "Every single morning."],
        ["What I ordered.", "What I got."],
        ["Whatever it is, it is good."],
        ["Day after day after day.", "It is what it is."],
        ["What I said is what I meant.", "The more I use it the more I love it."],
    ]) func rhythmIsLeftAlone(_ script: [String]) throws {
        var whole = 0, broken: [String] = []
        for seed in 1...60 {
            var dice = Dice(seed), take = Take()
            for line in script {
                let words = line.split(separator: " ").map(String.init)
                for (index, word) in words.enumerated() {
                    let isLast = index == words.count - 1
                    take.say(isLast && dice.chance(0.1) ? String(word.dropLast()) : word,
                             then: isLast ? dice.pause(200...1200) : dice.chance(0.08) ? dice.pause(340...900) : 60)
                }
            }
            let cut = try FirstCutBuilder.build([take.evidence()])
            if cut.timeline.keptWords(in: cut.material).count == take.words.count { whole += 1; continue }
            broken.append("SHOOT   said:  \(take.described)\nSHOOT   heard: \(cut.heard)")
        }
        if !broken.isEmpty { print("SHOOT RHYTHM \(script[0]) whole \(whole) of 60\n" + broken.prefix(4).joined(separator: "\n")) }
        #expect(whole >= 59)
    }
}

private extension Take {
    /// The words, with every pause long enough to notice.
    var described: String {
        words.enumerated().map { index, word in
            let next = index + 1 < words.count ? words[index + 1].range.start : word.range.end
            let silence = Int((next - word.range.end).seconds * 1000)
            return word.text + (silence >= 100 ? " (\(silence))" : "")
        }.joined(separator: " ")
    }
}
