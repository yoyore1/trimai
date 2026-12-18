import Foundation

/// Turns a pasted brief into a checklist the creator can correct. It looks for plain patterns and never acts on
/// what the text says: the only thing it can produce is a list of requirements.
public enum BriefReader {
    public static func brief(from text: String) -> Brief? {
        var requirements: [Requirement] = []
        func add(_ title: String, _ rule: Requirement.Rule) {
            guard !requirements.contains(where: { $0.rule == rule }) else { return }
            requirements.append(Requirement(id: RequirementID("item-\(requirements.count + 1)"), title: title, rule: rule))
        }

        for line in lines(of: text) {
            let lower = line.lowercased()
            let lengths = durationRules(in: lower)
            for rule in lengths { add(title(for: rule), rule) }

            if let forbidden = object(in: line, after: ["do not say", "don't say", "dont say", "never say", "do not mention",
                                                        "don't mention", "dont mention", "never mention", "avoid saying",
                                                        "avoid mentioning", "no mention of"]) {
                for phrase in forbidden { add("Never say “\(phrase)”", .neverSpoken(phrase)) }
            } else if let shown = object(in: line, after: ["on screen text:", "on-screen text:", "text on screen:",
                                                           "text overlay:", "on screen:", "on-screen:"]) {
                for phrase in shown { add("Show “\(phrase)” on screen", .onScreen(phrase)) }
            } else if let spoken = object(in: line, after: ["must say", "say the line", "say", "mention", "talk about",
                                                            "call to action:", "cta:", "key message:", "hook:"]) {
                for phrase in spoken { add("Say “\(phrase)”", .spoken(phrase)) }
            } else if let code = code(in: line) {
                add("Say “\(code)”", .spoken(code))
            } else if ["show", "film", "demonstrate", "include a shot", "close-up", "close up", "hold the"]
                .contains(where: { lower.hasPrefix($0) || lower.contains(" \($0) ") }) {
                add(line, .visual(line))
            } else if lengths.isEmpty, looksLikeInstruction(line) {
                add(line, .other(line))
            }
        }
        return requirements.isEmpty ? nil : Brief(requirements: requirements, sourceText: text)
    }

    public static func title(for rule: Requirement.Rule) -> String {
        func length(_ time: MediaTime) -> String {
            let seconds = Int(time.seconds.rounded())
            return seconds % 60 == 0 ? "\(seconds / 60) minute\(seconds == 60 ? "" : "s")" : "\(seconds) seconds"
        }
        switch rule {
        case .spoken(let text): return "Say “\(text)”"
        case .neverSpoken(let text): return "Never say “\(text)”"
        case .shorterThan(let limit): return "Under \(length(limit))"
        case .noLongerThan(let limit): return "\(length(limit).capitalizedFirst) or less"
        case .atLeast(let limit): return "At least \(length(limit))"
        case .onScreen(let text): return "Show “\(text)” on screen"
        case .visual(let text), .other(let text): return text
        }
    }

    // MARK: Reading one line

    private static func lines(of text: String) -> [String] {
        text.split(whereSeparator: \.isNewline)
            .flatMap { splitSentences(String($0)) }
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " \t-–—•*·◦▪✅☐[]").union(.whitespaces)) }
            .map { $0.replacingOccurrences(of: #"^\d+[.)]\s+"#, with: "", options: .regularExpression) }
            .filter { !$0.isEmpty }
            .prefix(60).map { String($0.prefix(240)) }
    }

    /// Full stops inside quotes belong to the line being quoted.
    private static func splitSentences(_ line: String) -> [String] {
        var result: [String] = []
        var current = ""
        var isQuoted = false
        let characters = Array(line)
        for (index, character) in characters.enumerated() {
            if character == "\"" { isQuoted.toggle() }
            if character == "“" { isQuoted = true }
            if character == "”" { isQuoted = false }
            current.append(character)
            let isBreak = index + 1 == characters.count || characters[index + 1].isWhitespace
            if !isQuoted, ".;!".contains(character), isBreak {
                result.append(current)
                current = ""
            }
        }
        result.append(current)
        return result
    }

    private static func object(in line: String, after openers: [String]) -> [String]? {
        let lower = line.lowercased()
        for opener in openers {
            var search = lower.startIndex..<lower.endIndex
            while let found = lower.range(of: opener, range: search) {
                search = found.upperBound..<lower.endIndex
                let startsWord = found.lowerBound == lower.startIndex
                    || !lower[lower.index(before: found.lowerBound)].isLetter
                let endsWord = opener.hasSuffix(":") || found.upperBound == lower.endIndex
                    || !lower[found.upperBound].isLetter
                guard startsWord, endsWord else { continue }
                let offset = lower.distance(from: lower.startIndex, to: found.upperBound)
                let rest = String(line.dropFirst(offset))
                let quoted = quotes(in: rest)
                if !quoted.isEmpty { return quoted }
                let plain = cleaned(rest)
                return plain.isEmpty ? nil : [plain]
            }
        }
        return nil
    }

    private static func quotes(in text: String) -> [String] {
        matches(#"[“"]([^”"]{2,120})[”"]"#, in: text).compactMap { $0.count > 1 ? cleaned($0[1]) : nil }.filter { !$0.isEmpty }
    }

    private static func cleaned(_ text: String) -> String {
        var result = text.trimmingCharacters(in: CharacterSet(charactersIn: " \t:,.;!\"“”'").union(.whitespaces))
        for filler in ["the brand name ", "the product name ", "that ", "the code ", "our "]
        where result.lowercased().hasPrefix(filler) {
            result = String(result.dropFirst(filler.count))
        }
        for tail in [" at least once", " in the video", " clearly", " out loud"] where result.lowercased().hasSuffix(tail) {
            result = String(result.dropLast(tail.count))
        }
        return result
    }

    /// "Discount code: BEAN15" names a code without saying what to do with it.
    private static func code(in line: String) -> String? {
        guard line.lowercased().contains("code") else { return nil }
        return matches(#"\b([A-Z][A-Z0-9]*\d[A-Z0-9]*|[A-Z]{4,}\d*)\b"#, in: line).first?.last
    }

    private static func durationRules(in lower: String) -> [Requirement.Rule] {
        let unit = #"\s*(seconds?|secs?|s|minutes?|mins?|m)\b"#
        func time(_ number: String, _ unit: String) -> MediaTime? {
            guard let value = Int64(number), value > 0, value < 10_000 else { return nil }
            return .seconds(unit.hasPrefix("m") ? value * 60 : value)
        }
        if let range = matches(#"(\d+)\s*(?:-|–|to|and)\s*(\d+)"# + unit, in: lower).first, range.count == 4,
           let low = time(range[1], range[3]), let high = time(range[2], range[3]), low < high {
            return [.atLeast(low), .noLongerThan(high)]
        }
        if let under = matches(#"(?:under|less than|shorter than|below)\s*(\d+)"# + unit, in: lower).first, under.count == 3,
           let limit = time(under[1], under[2]) { return [.shorterThan(limit)] }
        if let most = matches(#"(?:max(?:imum)?\.?(?: length)?:?|up to|no longer than|no more than|at most)\s*(\d+)"# + unit,
                              in: lower).first, most.count == 3, let limit = time(most[1], most[2]) {
            return [.noLongerThan(limit)]
        }
        if let most = matches(#"(\d+)"# + unit + #"\s*(?:max|or less|or under|tops)"#, in: lower).first, most.count == 3,
           let limit = time(most[1], most[2]) { return [.noLongerThan(limit)] }
        if let least = matches(#"(?:at least|min(?:imum)?\.?:?|longer than)\s*(\d+)"# + unit, in: lower).first, least.count == 3,
           let limit = time(least[1], least[2]) { return [.atLeast(limit)] }
        return []
    }

    private static func looksLikeInstruction(_ line: String) -> Bool {
        let words = line.split(separator: " ")
        guard (3...40).contains(words.count) else { return false }
        let openers: Set<String> = ["must", "please", "make", "use", "keep", "include", "add", "wear", "start", "end", "tag",
                                    "post", "avoid", "do", "don't", "dont", "never", "always", "no", "should"]
        return openers.contains(words[0].lowercased())
    }

    /// The whole match, then each captured part.
    private static func matches(_ pattern: String, in text: String) -> [[String]] {
        guard let expression = try? NSRegularExpression(pattern: pattern) else { return [] }
        let whole = NSRange(text.startIndex..., in: text)
        return expression.matches(in: text, range: whole).map { match in
            (0..<match.numberOfRanges).compactMap { Range(match.range(at: $0), in: text).map { String(text[$0]) } }
        }
    }
}

extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
