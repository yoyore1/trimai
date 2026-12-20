import Foundation

/// Why something was left out, so the creator can see it at a glance.
public enum CutReason: String, Codable, Sendable { case pause, deadAir, falseStart, restart, filler }

/// A fixed punch-in. Whole percentages keep the saved value identical on every device.
public struct Zoom: Hashable, Codable, Sendable {
    public static let limits = 100...200

    public let percent: Int
    /// The point to move towards, as a percentage across and down the frame.
    public let x: Int
    public let y: Int

    public init(percent: Int, x: Int = 50, y: Int = 40) {
        self.percent = percent
        self.x = x
        self.y = y
    }

    var isValid: Bool { Self.limits.contains(percent) && (0...100).contains(x) && (0...100).contains(y) }
}

/// How much of each ordinary pause stays in. Pauses the creator keeps are never shortened.
public enum Pace: String, Codable, Sendable, CaseIterable {
    case relaxed, natural, tight

    /// What stays of a pause nobody measured, on top of the quiet that belongs to the lines beside it.
    public var pause: MediaTime {
        switch self {
        case .relaxed: .milliseconds(400)
        case .natural: .milliseconds(160)
        case .tight: .zero
        }
    }

    /// All the quiet heard between two lines, from the last sound to the next. Starting points to tune by ear.
    public func quiet(afterSentence: Bool) -> MediaTime {
        switch self {
        case .relaxed: .milliseconds(afterSentence ? 500 : 300)
        case .natural: .milliseconds(afterSentence ? 350 : 220)
        case .tight: .milliseconds(afterSentence ? 220 : 140)
        }
    }

    /// A jump in the picture is worth more than this much quiet. A pause that would lose less stays whole.
    static let leastWorthCutting = MediaTime.milliseconds(100)
}

public struct SegmentEdit: Hashable, Codable, Sendable {
    public enum Choice: String, Codable, Sendable { case kept, removed }
    public enum Author: String, Codable, Sendable { case creator, automatic }

    public var choice: Choice?
    public var author: Author?
    public var reason: CutReason?
    public var isProtected = false
    public var trim: MediaRange?
    /// Parts cut out of the middle, in the original clip's time, in order.
    public var holes: [MediaRange] = []
    public var zoom: Zoom?
    /// A percentage for this moment alone. Nil follows the whole video.
    public var speed: Int?
    /// Nil follows the whole video.
    public var light: Light?

    public init(choice: Choice? = nil, author: Author? = nil, reason: CutReason? = nil, isProtected: Bool = false) {
        self.choice = choice
        self.author = author
        self.reason = reason
        self.isProtected = isProtected
    }
}

/// A position in the finished order: one fixed moment, or whichever take is chosen.
public enum TimelineSlot: Hashable, Codable, Sendable {
    case segment(SegmentID)
    case takes(TakeGroupID)
}

public enum CaptionStyle: String, Codable, Sendable, CaseIterable {
    case classic, box, highlight, bold, marker, word

    /// How many letters fit on one line.
    var longestLine: Int {
        switch self {
        case .classic, .box, .highlight, .marker: 24
        case .bold: 17
        case .word: 0
        }
    }
}
public enum CaptionPlacement: String, Codable, Sendable, CaseIterable { case top, middle, bottom }

public struct CaptionSettings: Hashable, Codable, Sendable {
    public var isOn = false
    public var style = CaptionStyle.classic
    public var placement = CaptionPlacement.bottom
    /// Where they were dragged to. Nil is the usual spot for their placement.
    public var spot: Spot?
    /// What they were pinched to, in percent of their usual size. Nil is 100.
    public var scale: Int?
    public var font: WordFont?
    public var colour: Int?
    /// Display corrections. The original transcript is never overwritten.
    public var corrections: [WordID: String] = [:]
    public init() {}
}

/// Preferences worth reusing. It holds no footage, words, brief or names, so a new client starts clean.
public struct EditStyle: Hashable, Codable, Sendable {
    public var pace = Pace.natural
    public var shape = OutputShape.vertical
    public var captionsOn = false
    public var captionStyle = CaptionStyle.classic
    public var captionPlacement = CaptionPlacement.bottom
    public var captionSpot: Spot?
    public var captionScale: Int?
    public var captionFont: WordFont?
    public var captionColour: Int?
    public init() {}
}

/// Everything one revision needs. Undo swaps the whole value, so clips, captions and brief results
/// can't get out of step with each other.
public struct EditState: Hashable, Codable, Sendable {
    public var order: [TimelineSlot]
    public var chosenTakes: [TakeGroupID: SegmentID]
    public var edits: [SegmentID: SegmentEdit] = [:]
    public var pace = Pace.natural
    public var shape = OutputShape.vertical
    public var captions = CaptionSettings()
    public var brief: Brief?
    /// What the creator checked by eye, and the exact cut they checked.
    public var confirmations: [RequirementID: String] = [:]
    /// Review prompts the creator has dealt with. Kept sorted so equal edits have equal hashes.
    public var reviewed: [String] = []

    // Everything below came later. It is nil until it's used, so projects saved before it existed keep their fingerprints.
    /// Moments divided in two, in the order it was done.
    public var splits: [Split]?
    public var speed: Int?
    public var sound: SoundSettings?
    public var texts: [TextOverlay]?
    public var inserts: [Insert]?
    public var framing: Framing?
    public var light: Light?
    public var sounds: [AddedSound]?
    public var hooks: HookLines?

    public init(order: [TimelineSlot], chosenTakes: [TakeGroupID: SegmentID] = [:], brief: Brief? = nil) {
        self.order = order
        self.chosenTakes = chosenTakes
        self.brief = brief
    }

    public func isProtected(_ id: SegmentID) -> Bool { edits[id]?.isProtected ?? false }

    public var style: EditStyle {
        get {
            var style = EditStyle()
            style.pace = pace
            style.shape = shape
            style.captionsOn = captions.isOn
            style.captionStyle = captions.style
            style.captionPlacement = captions.placement
            (style.captionSpot, style.captionScale) = (captions.spot, captions.scale)
            (style.captionFont, style.captionColour) = (captions.font, captions.colour)
            return style
        }
        set {
            pace = newValue.pace
            shape = newValue.shape
            captions.isOn = newValue.captionsOn
            captions.style = newValue.captionStyle
            captions.placement = newValue.captionPlacement
            (captions.spot, captions.scale) = (newValue.captionSpot, newValue.captionScale)
            (captions.font, captions.colour) = (newValue.captionFont, newValue.captionColour)
        }
    }

    /// The rule for what is in the cut. A creator's own decision always wins.
    public func includes(_ segment: SourceSegment, in material: SourceMaterial) -> Bool {
        if let group = material.takeGroup(containing: segment.id), chosenTakes[group.id] != segment.id { return false }
        if let hook = filmedHook(with: segment.id), hook.id != hooks?.chosen { return false }
        let edit = edits[segment.id]
        if edit?.isProtected == true { return true }
        if let choice = edit?.choice { return choice == .kept }
        if let owner = segment.attachedTo { return chosenTakes.values.contains(owner) }
        return true
    }

    /// An ordinary pause follows the pace. One the creator kept plays in full.
    public func followsPace(_ segment: SourceSegment) -> Bool {
        let edit = edits[segment.id]
        return segment.kind == .silence && edit?.isProtected != true && edit?.choice == nil
    }

    public func timeline(in material: SourceMaterial) -> Timeline {
        var clips: [TimelineClip] = []
        var cursor = MediaTime.zero
        let played = order.compactMap { segmentID(in: $0).flatMap(material.segment) }.filter { includes($0, in: material) }
        for (index, segment) in played.enumerated() {
            let (id, edit) = (segment.id, edits[segment.id])
            var range = edit?.trim ?? segment.range
            if followsPace(segment) {
                // A pause belongs to the words it came after. If those are gone, so is the pause.
                guard let last = clips.last, last.assetID == segment.assetID, last.source.end == range.start else { continue }
                let next = played[(index + 1)...].first { !followsPace($0) }
                let length = kept(of: segment, after: last, before: next, in: material)
                guard length > .zero else { continue }
                range = MediaRange(start: range.start, end: min(range.end, range.start + length))
            }
            let pace = edit?.speed ?? speed ?? 100
            for piece in range.removing((edit?.holes ?? []) + hidden(segment, in: material)) {
                let clip = TimelineClip(segmentID: id, assetID: segment.assetID, source: piece, start: cursor, speed: pace == 100 ? nil : pace)
                clips.append(clip)
                cursor = clip.end
            }
        }
        return Timeline(clips: clips)
    }

    /// How much of a pause stays, so that all the quiet between the two lines comes to what the pace asks for.
    private func kept(of pause: SourceSegment, after last: TimelineClip, before next: SourceSegment?, in material: SourceMaterial) -> MediaTime {
        guard let quiet = pause.quiet else { return pace.pause }
        let before = max(.zero, pause.range.start - quiet.start)
        var (after, isWhole) = (MediaTime.zero, false)
        if let next {
            let start = (edits[next.id]?.trim ?? next.range).removing((edits[next.id]?.holes ?? []) + hidden(next, in: material)).first?.start ?? next.range.start
            // The line that follows may not be the one this pause led to. It brings its own moment of quiet, and any breath.
            if let own = material.pause(before: start, of: next.id), let quiet = own.quiet { after = max(.zero, quiet.end - start) }
            isWhole = next.assetID == pause.assetID && start == pause.range.end
        }
        let endsSentence = material.segment(last.segmentID)?.words.last.map { SpokenText.endsSentence($0.text) } ?? true
        let length = max(.zero, pace.quiet(afterSentence: endsSentence) - before - after)
        return isWhole && pause.range.duration - length < Pace.leastWorthCutting ? pause.range.duration : length
    }

    func segmentID(in slot: TimelineSlot) -> SegmentID? {
        switch slot {
        case .segment(let id): id
        case .takes(let group): chosenTakes[group]
        }
    }

    public func validate(in material: SourceMaterial) throws {
        guard Set(order).count == order.count else { throw EditError.invalidProject("A moment appears twice") }
        for slot in order {
            switch slot {
            case .segment(let id):
                guard material.segment(id) != nil else { throw EditError.unknownSegment(id) }
                guard material.takeGroup(containing: id) == nil else {
                    throw EditError.invalidProject("\(id) is a take and needs its group")
                }
            case .takes(let id):
                guard material.takeGroup(id) != nil else { throw EditError.unknownTakeGroup(id) }
                guard chosenTakes[id] != nil else { throw EditError.invalidProject("No take is chosen for \(id)") }
            }
        }
        for (groupID, take) in chosenTakes {
            guard let group = material.takeGroup(groupID) else { throw EditError.unknownTakeGroup(groupID) }
            guard group.takes.contains(take) else { throw EditError.unknownTake(take) }
        }
        for (id, edit) in edits {
            guard let segment = material.segment(id) else { throw EditError.unknownSegment(id) }
            for part in edit.holes + [edit.trim].compactMap({ $0 }) {
                guard part.isValid, segment.range.contains(part) else { throw EditError.invalidRange(id) }
            }
            if let zoom = edit.zoom, !zoom.isValid { throw EditError.outOfBounds("zoom") }
            if let speed = edit.speed, !Speed.choices.contains(speed) { throw EditError.outOfBounds("speed") }
            if let light = edit.light, !light.isValid { throw EditError.outOfBounds("light") }
        }
        try validateExtras(in: material)
        if let spot = captions.spot, !spot.isValid { throw EditError.outOfBounds("place") }
        if let scale = captions.scale, !TextOverlay.scales.contains(scale) { throw EditError.outOfBounds("size") }
        if let colour = captions.colour, !WordColour.limits.contains(colour) { throw EditError.outOfBounds("color") }
        let words = Set(material.segments.flatMap(\.words).map(\.id))
        for id in captions.corrections.keys where !words.contains(id) { throw EditError.unknownWord(id) }
    }
}

enum StableHash {
    /// FNV-1a over sorted JSON. It spots changes and is the same on every platform. It is not for security.
    static func of<T: Encodable>(_ value: T) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(value) else { preconditionFailure("Edit values always encode") }
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in data { hash = (hash ^ UInt64(byte)) &* 0x100_0000_01b3 }
        let hex = String(hash, radix: 16)
        return String(repeating: "0", count: 16 - hex.count) + hex
    }
}
