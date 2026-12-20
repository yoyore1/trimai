import Foundation

/// The letters somebody can pick for captions and for their own text. They all come with the iPhone, except the app's own.
public enum WordFont: String, Codable, Sendable, CaseIterable {
    case clean, modern, punchy, serif, typewriter, handwritten, fancy

    public var title: String {
        switch self {
        case .clean: "Clean"
        case .modern: "Modern"
        case .punchy: "Punchy"
        case .serif: "Serif"
        case .typewriter: "Typewriter"
        case .handwritten: "Handwritten"
        case .fancy: "Fancy"
        }
    }

    /// What the iPhone calls it.
    public var name: String {
        switch self {
        case .clean: "DMSans-Bold"
        case .modern: "AvenirNext-Heavy"
        case .punchy: "Futura-CondensedExtraBold"
        case .serif: "Georgia-Bold"
        case .typewriter: "AmericanTypewriter-Bold"
        case .handwritten: "MarkerFelt-Wide"
        case .fancy: "SnellRoundhand-Black"
        }
    }
}

/// Colours are kept as one number, the way they're written on the web.
public enum WordColour {
    public static let white = 0xFFFFFF
    public static let ink = 0x15161C
    public static let apricot = 0xFF8748
    static let limits = 0...0xFFFFFF

    private static func parts(_ colour: Int) -> [Int] { [colour >> 16 & 0xFF, colour >> 8 & 0xFF, colour & 0xFF] }

    /// Dark letters need something light around them, or they can't be read over a video.
    public static func isDark(_ colour: Int) -> Bool {
        let part = parts(colour)
        return part[0] * 299 + part[1] * 587 + part[2] * 114 < 85_000
    }

    /// Too close to tell apart.
    public static func clashes(_ one: Int, _ other: Int) -> Bool { zip(parts(one), parts(other)).reduce(0) { $0 + abs($1.0 - $1.1) } < 70 }
}

extension TextOverlay.Look {
    /// Nil when there's no box.
    public var box: Int? {
        switch self {
        case .card: WordColour.white
        case .accent: WordColour.apricot
        case .plain: nil
        }
    }
}

extension TextOverlay {
    /// The colour the letters really get. One that would vanish into its own box isn't used.
    public var letters: Int {
        let usual = look.box == nil ? WordColour.white : WordColour.ink
        guard let colour else { return usual }
        return look.box.map { WordColour.clashes($0, colour) } == true ? usual : colour
    }
}

extension CaptionSettings {
    public var letters: Int {
        let colour = colour ?? WordColour.white
        return style == .box && WordColour.isDark(colour) ? WordColour.white : colour
    }
}

extension ProjectDocument {
    private static let greetings: [[String]] = [
        ["whats", "going", "on"], ["whats", "up"], ["welcome", "back"], ["good", "morning"], ["how", "are", "you"], ["hey"], ["hi"], ["hello"], ["yo"],
        ["guys"], ["everyone"], ["everybody"], ["so"], ["okay"], ["ok"], ["alright"], ["um"], ["uh"], ["and"], ["well"],
    ]
    private static let loose: Set<String> = ["a", "an", "the", "and", "or", "but", "to", "of", "my", "this", "that", "i", "im", "its", "is", "in", "on", "for", "with", "so"]

    /// A name from the first thing that's said, without the hello. Nil when nobody talks.
    public var nameFromWords: String? {
        let spoken = timeline.clips.lazy.compactMap { self.material.segment($0.segmentID) }.filter { $0.kind == .speech && !$0.words.isEmpty }
        let words = spoken.prefix(3).flatMap { $0.words.map(\.text) }.filter { $0.contains { $0.isLetter || $0.isNumber } }
        func plain(_ word: String) -> String { String(word.lowercased().filter { $0.isLetter || $0.isNumber }) }
        var rest = words[...]
        while let greeting = Self.greetings.first(where: { rest.prefix($0.count).map(plain) == $0 }) { rest = rest.dropFirst(greeting.count) }
        if rest.count < 2 { rest = words[...] }
        var name: [String] = []
        for word in rest {
            guard name.count < 6, (name + [word]).joined(separator: " ").count <= 30 else { break }
            name.append(word)
            if let end = word.last, ".!?".contains(end), name.count > 1 { break }
        }
        while name.count > 2, let last = name.last, Self.loose.contains(plain(last)) { name.removeLast() }
        let title = name.joined(separator: " ").trimmingCharacters(in: .punctuationCharacters.union(.whitespaces))
        return title.isEmpty ? nil : title.prefix(1).uppercased() + title.dropFirst()
    }
}

public enum Week {
    /// How many videos were saved this week. Saving one twice doesn't make it two.
    public static func saved(_ projects: [ProjectDocument], now: Date, calendar: Calendar = .current) -> Int {
        guard let week = calendar.dateInterval(of: .weekOfYear, for: now) else { return 0 }
        return projects.filter { $0.exports.contains { week.start <= $0.date && $0.date < week.end } }.count
    }
}
