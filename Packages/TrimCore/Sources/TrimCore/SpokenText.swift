import Foundation

/// Makes "bean fifteen", "Bean 15" and "BEAN15" comparable without guessing at anything looser.
enum SpokenText {
    struct Token: Equatable {
        var text: String
        /// Which of the original words this came from.
        var words: ClosedRange<Int>
        /// Came from one spoken digit, so it can join its neighbours: "one five" is the code "15".
        var isSingleDigit = false
    }

    /// A recogniser also puts a full stop where someone only stopped talking: "what I. changed". No sentence ends on these words.
    private static let neverLast: Set<String> = ["the", "a", "an", "my", "your", "our", "their", "i", "of", "and", "or", "but",
        "because", "if", "im", "its", "every", "than", "from", "into"]

    static func endsSentence(_ word: String) -> Bool {
        guard let last = word.last, ".!?".contains(last) else { return false }
        // "Vitamin A." is fine.
        return word == "A." || !neverLast.contains(pieces(word).joined())
    }

    static func tokens(_ text: String) -> [String] {
        tokens(text.split(whereSeparator: \.isWhitespace).map(String.init)).map(\.text)
    }

    static func tokens(_ words: [String]) -> [Token] {
        let raw = words.enumerated().flatMap { index, word in
            pieces(word).map { Token(text: $0, words: index...index) }
        }
        return joinDigits(readNumbers(raw))
    }

    /// Splits where letters meet digits, and at hyphens. Apostrophes disappear: "don't" becomes "dont".
    private static func pieces(_ word: String) -> [String] {
        var result: [String] = []
        var current = ""
        func flush() {
            if !current.isEmpty { result.append(current) }
            current = ""
        }
        for character in word.lowercased() {
            if character == "'" || character == "\u{2019}" { continue }
            guard character.isLetter || character.isNumber else { flush(); continue }
            if let last = current.last, last.isNumber != character.isNumber { flush() }
            current.append(character)
        }
        flush()
        return result
    }

    private static let small = ["zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten",
        "eleven", "twelve", "thirteen", "fourteen", "fifteen", "sixteen", "seventeen", "eighteen", "nineteen"]
    private static let tens = ["twenty", "thirty", "forty", "fifty", "sixty", "seventy", "eighty", "ninety"]

    private static func readNumbers(_ raw: [Token]) -> [Token] {
        var result: [Token] = []
        var index = 0
        while index < raw.count {
            var token = raw[index]
            if let ten = tens.firstIndex(of: token.text) {
                var value = (ten + 2) * 10
                if index + 1 < raw.count, let unit = small.firstIndex(of: raw[index + 1].text), (1...9).contains(unit) {
                    value += unit
                    index += 1
                    token.words = token.words.lowerBound...raw[index].words.upperBound
                }
                token.text = String(value)
            } else if let value = small.firstIndex(of: token.text) {
                token.text = String(value)
                token.isSingleDigit = value < 10
            } else {
                token.isSingleDigit = token.text.count == 1 && token.text.allSatisfy(\.isNumber)
            }
            result.append(token)
            index += 1
        }
        return result
    }

    private static func joinDigits(_ tokens: [Token]) -> [Token] {
        tokens.reduce(into: []) { joined, token in
            if token.isSingleDigit, let last = joined.last, last.isSingleDigit {
                joined[joined.count - 1].text += token.text
                joined[joined.count - 1].words = last.words.lowerBound...token.words.upperBound
            } else {
                joined.append(token)
            }
        }
    }
}
