import Foundation

/// What people say around a take, and how alike two words have to be. English only for now: in other languages nothing here
/// matches, so repeated lines are still found but muttering stays in.
enum Speech {
    static let fillers: Set<String> = ["um", "uh", "uhm", "umm", "er", "erm", "hmm", "mm", "ah", "mhm"]
    static let softWords: Set<String> = fillers.union(["okay", "ok", "so", "alright", "right", "and", "no", "oh", "like", "well"])

    private static func lines(_ texts: [String]) -> Set<[String]> { Set(texts.map(SpokenText.tokens)) }

    /// Nobody says these to an audience.
    static let cues = lines(["one more time", "let me start over", "let me start again", "start over", "start again",
        "let me try that again", "let me try again", "try that again", "try again", "do that again", "say that again", "take that again",
        "let me say that again", "let me do that again", "from the top", "scratch that", "take 2", "take 3", "take 4", "i messed up",
        "i messed that up", "let me redo that", "redo that", "what was it", "what is my line", "whats my line", "what was my line",
        "lost my line", "i lost my line", "i forgot my line", "another 1", "lets go again", "go again", "one sec", "one second",
        "give me a sec", "give me a second"])
    /// These ask for a moment. They don't say that a line is coming again.
    static let delays = lines(["one sec", "one second", "give me a sec", "give me a second", "what was it", "what is my line", "whats my line",
        "what was my line", "lost my line", "i lost my line", "i forgot my line"])
    static let apologies = lines(["sorry", "oops", "ugh"])
    /// Ordinary words that only mean "stop" when nothing follows them.
    static let stumbles = lines(["no wait", "oh wait", "wait", "sorry", "hold on", "hang on", "oops", "cut", "ugh"])
    /// What else people blurt out when a line goes wrong, and what a recogniser hears instead: "wait" comes back as "weight".
    private static let outbursts = stumbles.union(lines(["weight", "wade", "whoops", "argh", "oh my god", "my god", "oh my gosh", "god",
        "damn", "damn it", "dammit", "dang", "shoot", "shit", "crap", "fuck", "jesus", "jeez", "i mean", "no no"]))
    /// These can belong to the line too, so they only count with a pause beside them.
    private static let unclear = lines(["okay", "ok", "no", "nope", "what", "yeah", "oh", "cut", "shoot", "god", "again"])

    /// Something people mutter to themselves between two tries. It's left out when it sits between a line and its next try, and
    /// nowhere else.
    static func isMuttering(_ tokens: [String]) -> Bool {
        tokens == ["what"] || tokens.count <= 7 && tokens.contains(where: telling.contains)
            && tokens.allSatisfy { telling.contains($0) || padding.contains($0) }
    }
    private static let telling: Set<String> = Set(outbursts.joined()).subtracting(["on", "my", "i", "mean", "it"]).union(["okay", "ok",
        "alright", "no", "nope", "nah", "oh", "yeah", "yes", "yep", "well", "whoa", "gosh", "man", "bro", "dude", "sec", "again", "redo",
        "messed", "forgot", "line", "talk", "speak", "words", "saying", "scratch"])
    private static let padding: Set<String> = softWords.union(["on", "my", "i", "mean", "it", "guys", "please", "what", "1", "second",
        "minute", "let", "me", "lets", "try", "that", "do", "start", "over", "take", "2", "3", "4", "from", "the", "top", "more", "time",
        "last", "up", "lost", "was", "is", "whats", "a", "go", "stop", "why", "cant", "how", "did", "say", "said", "am", "im", "even",
        "just", "this", "give", "another"])

    static let smallWords: Set<String> = ["a", "an", "the", "i", "you", "we", "it", "is", "are", "was", "to", "of", "in", "on",
        "and", "or", "but", "this", "that", "these", "those", "my", "your", "so", "just", "really", "very", "for", "with", "at", "be",
        "do", "im", "its", "have", "has", "youre", "am", "because", "then"]
    private static let negations: Set<String> = ["not", "no", "never", "dont", "doesnt", "isnt", "wont", "cant", "didnt", "without"]
    /// Said twice on purpose.
    static let emphasis: Set<String> = ["no", "really", "very", "never", "yes", "yeah", "stop", "go", "more", "please", "good", "wow",
        "many", "much", "super", "too", "wait", "now", "look", "listen", "hey", "hi", "bye", "come", "knock", "blah", "ha", "yum"]

    /// Small words that can end a line as well as start one.
    static let endings: Set<String> = ["it", "this", "you", "me", "here", "there", "in", "on", "up", "out"]

    // MARK: Saying hello

    private static let hellos = lines(["hey", "hi", "hello", "yo", "whats up", "sup", "good morning", "good evening", "good afternoon"])
    private static let audience: Set<String> = ["guys", "everyone", "everybody", "yall", "friends", "folks", "people", "fam", "gang",
        "team", "besties", "ladies", "all", "there"]

    /// "Hey guys", "hi everyone", "welcome back". A video says this once. On its own, "hey" could be said to anybody.
    static func isGreeting(_ tokens: [String]) -> Bool {
        let rest = Array(tokens.drop(while: softWords.contains))
        if rest.starts(with: ["welcome", "back"]) { return true }
        return hellos.contains { rest.count > $0.count && rest.starts(with: $0) && audience.contains(rest[$0.count]) }
    }

    // MARK: Giving up on a line

    struct Ending {
        /// How many words at the end aren't part of the line.
        var count = 0
        /// Only said when something went wrong.
        var isClear = false
    }

    /// "I stopped buying, wait", "a little bottle, let me start over". Something of the line is always left.
    static func ending(of tokens: ArraySlice<String>) -> Ending {
        var ending = Ending()
        while true {
            let rest = tokens.dropLast(ending.count)
            let last = (1...6).reversed().lazy.filter { rest.count > $0 }.map { Array(rest.suffix($0)) }
                .first { outbursts.contains($0) || unclear.contains($0) || $0.count > 1 && cues.contains($0) }
            guard let last else { return ending }
            ending.count += last.count
            if !unclear.contains(last) { ending.isClear = true }
        }
    }

    // MARK: Comparing words

    /// Recognisers hear the same word a little differently each time: "latte" and "lattes", "right" and "write", "warm" and "warn".
    /// Words that sound alike get the same key.
    static func key(_ token: String) -> String {
        if let usual = ["a": "the", "an": "the", "these": "this"][token] { return usual }
        guard !isExact(token), !smallWords.contains(token), token.utf8.allSatisfy({ (97...122).contains($0) }) else { return token }
        var word = token
        let vowels: Set<Character> = ["a", "e", "i", "o", "u"]
        for ending in ["ing", "ed", "es", "s"] where word.hasSuffix(ending) && word.dropLast(ending.count).count >= 3 {
            let stem = word.dropLast(ending.count)
            if stem.contains(where: { vowels.contains($0) || $0 == "y" }) { word = String(stem); break }
        }
        if word == token, word.count > 3, word.hasSuffix("ed") { word.removeLast() }
        for (spelling, sound) in [("wr", "r"), ("kn", "n"), ("wh", "w")] where word.hasPrefix(spelling) { word = sound + word.dropFirst(2) }
        for (spelling, sound) in [("igh", "i"), ("eigh", "e"), ("ough", "o"), ("augh", "a"), ("tch", "%"), ("ch", "%"), ("sh", "$"),
                                  ("th", "0"), ("ph", "f"), ("ck", "k"), ("ce", "se"), ("ci", "si"), ("cy", "si"), ("x", "ks")] {
            word = word.replacingOccurrences(of: spelling, with: sound)
        }
        let alike: [Character: Character] = ["y": "i", "c": "k", "q": "k", "z": "s", "d": "t", "n": "m"]
        let sounds = word.map { alike[$0] ?? $0 }
        var key = vowels.contains(sounds[0]) ? "-" : ""
        for (index, sound) in sounds.enumerated() where !vowels.contains(sound) && (index == 0 || sound != sounds[index - 1]) { key.append(sound) }
        guard key.count > 2 || key.count == 2 && key.first != "-", let vowel = sounds.first(where: vowels.contains) else { return token }
        return key + String(vowel)
    }

    private static func same(_ a: String, _ b: String) -> Bool { a == b || key(a) == key(b) }

    /// "Cho" and "choose". Only for the last word before someone breaks off.
    static func isBeginning(_ part: String, of word: String) -> Bool {
        part.count >= 2 && word.hasPrefix(part) && !isExact(part) && !isExact(word)
    }

    /// "Blam" for the start of "blanket". What's heard of half a word is often another word that starts the same way.
    static func isBrokenOff(_ part: String, from word: String) -> Bool {
        if isBeginning(part, of: word) { return true }
        guard part.count >= 4, word.count >= part.count + 2, !isExact(part), !isExact(word) else { return false }
        return word.commonPrefix(with: part).count >= part.count - 1
    }

    /// Numbers and "not" change what a sentence says, so close isn't good enough.
    private static func isExact(_ token: String) -> Bool { token.allSatisfy(\.isNumber) || negations.contains(token) }

    /// Both sides have a meaningful word the other lacks, or they disagree on a number or a "not".
    static func saySomethingElse(_ a: [String], _ b: [String]) -> Bool {
        let (onlyA, onlyB) = differences(a, b)
        return (onlyA + onlyB).contains(where: isExact) || !onlyA.isEmpty && !onlyB.isEmpty
    }

    /// Different enough for the creator to pick which one they meant.
    static func differ(_ a: [String], _ b: [String]) -> Bool {
        let (onlyA, onlyB) = differences(a, b)
        return saySomethingElse(a, b) || onlyA.count + onlyB.count >= 2
    }

    /// The first has a meaningful word that never comes back.
    static func hasMore(_ a: [String], than b: [String]) -> Bool { !differences(a, b).0.isEmpty }

    private static func differences(_ a: [String], _ b: [String]) -> ([String], [String]) {
        func only(_ x: [String], _ y: [String]) -> [String] {
            let known = Set(y.map(key))
            return x.filter { !known.contains(key($0)) && (isExact($0) || !smallWords.contains($0)) }
        }
        return (only(a, b), only(b, a))
    }

    // MARK: Going back inside one breath

    /// Where a line might start or end without a pause that shows it. Each piece becomes a phrase of its own, so it can be judged like
    /// any other. Splitting alone changes nothing.
    static func hiddenBreaks(in words: [HeardWord]) -> Set<Int> {
        let spoken = words.indices.compactMap { index -> (index: Int, text: String, key: String)? in
            let tokens = SpokenText.tokens(words[index].text)
            let text = tokens.joined(separator: " ")
            return text.isEmpty || fillers.contains(text) ? nil : (index, text, tokens.map(key).joined(separator: " "))
        }
        let texts = spoken.map(\.text)
        let hiccup = MediaTime.milliseconds(100), breath = MediaTime.milliseconds(320)
        var points: Set<Int> = []
        func silence(before position: Int) -> MediaTime { words[spoken[position].index].range.start - words[spoken[position - 1].index].range.end }
        func stops(at position: Int) -> Bool { SpokenText.endsSentence(words[spoken[position].index].text) }
        func isSubject(_ word: String) -> Bool {
            ["whatever", "what", "how", "who", "where", "if", "when", "thing", "problem", "point", "truth", "question"].contains(word)
        }
        func opensLine(_ position: Int) -> Bool {
            position == 0 || stops(at: position - 1) || silence(before: position) >= breath || points.contains(spoken[position].index)
        }
        // Someone going back over their words without stopping: "what I, what I changed", or "I stopped drinking, sorry, I stopped buying".
        for next in spoken.indices.dropFirst() {
            let pause = silence(before: next)
            let ending = ending(of: texts[..<next])
            let gaveUp = ending.count > 0 && (ending.isClear || pause >= hiccup || silence(before: next - ending.count) >= hiccup)
            if !gaveUp, stops(at: next - 1) { continue }
            func isRestart(from earlier: Int, limit: Int, gaveUp: Bool) -> Bool {
                if earlier > 0 {
                    if !opensLine(earlier), stops(at: earlier), silence(before: earlier + 1) >= hiccup { return false }
                    // The middle of a repeated stretch isn't where it starts. Neither is the second word after one that was misheard.
                    if spoken[earlier - 1].key == spoken[next - 1].key { return false }
                    if pause < hiccup, next - 1 > earlier, opensLine(earlier - 1), opensLine(next - 1) { return false }
                }
                let matches = (0..<3).map { earlier + $0 < limit && next + $0 < spoken.count && spoken[earlier + $0].key == spoken[next + $0].key }
                let count = matches.filter { $0 }.count
                // The first word can be misheard, but then both tries have to start after a pause.
                if !matches[0] { return count == 2 && opensLine(earlier) && pause >= hiccup && silence(before: next + 1) < hiccup }
                if gaveUp { return count >= 2 || opensLine(earlier) }
                switch limit - earlier {
                case 1:
                    let word = texts[next]
                    if emphasis.contains(word) || outbursts.contains([word]) || unclear.contains([word]) { return false }
                    if opensLine(earlier) { return word != "so" || pause >= hiccup }
                    switch word {
                    // "I know that that works", "so so good" and "what it is is a cream" are fine.
                    case "that", "had", "so": return pause >= breath
                    case "is" where texts[max(0, earlier - 4)..<earlier].contains(where: isSubject): return false
                    // After a longer pause it's the end of one line and the start of the next: "if you try it. It takes a minute."
                    case _ where endings.contains(word): return pause >= hiccup && pause < breath
                    default: return pause >= hiccup
                    }
                case 2:
                    if opensLine(earlier), pause >= hiccup { return true }
                    // So are "whatever it is, it is good" and "day after day after day".
                    let isPattern = next + 2 < spoken.count && spoken[next + 2].key == spoken[next].key
                    return count == 2 && (pause >= hiccup || opensLine(earlier)) && !isPattern && !(earlier > 0 && isSubject(texts[earlier - 1]))
                default:
                    return count >= 2 || opensLine(earlier) && pause >= hiccup
                }
            }
            // "What" and "okay" can be part of the line, so the plain reading goes first.
            let nearest = (max(0, next - 14)..<next).last { isRestart(from: $0, limit: next, gaveUp: false) }
                ?? (gaveUp ? (max(0, next - ending.count - 14)..<(next - ending.count)).last { isRestart(from: $0, limit: next - ending.count, gaveUp: true) } : nil)
            if let nearest { points.formUnion([spoken[nearest].index, spoken[next].index]) }
        }
        return points
    }
}
