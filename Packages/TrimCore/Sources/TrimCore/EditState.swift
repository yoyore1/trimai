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

    public var pause: MediaTime {
        switch self {
        case .relaxed: .milliseconds(400)
        case .natural: .milliseconds(160)
        case .tight: .zero
        }
    }
}

public enum OutputShape: String, Codable, Sendable, CaseIterable { case vertical, original }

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

public enum CaptionStyle: String, Codable, Sendable, CaseIterable { case classic, box, highlight }
public enum CaptionPlacement: String, Codable, Sendable, CaseIterable { case top, middle, bottom }

public struct CaptionSettings: Hashable, Codable, Sendable {
    public var isOn = false
    public var style = CaptionStyle.classic
    public var placement = CaptionPlacement.bottom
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
            return style
        }
        set {
            pace = newValue.pace
            shape = newValue.shape
            captions.isOn = newValue.captionsOn
            captions.style = newValue.captionStyle
            captions.placement = newValue.captionPlacement
        }
    }

    /// The rule for what is in the cut. A creator's own decision always wins.
    public func includes(_ segment: SourceSegment, in material: SourceMaterial) -> Bool {
        if let group = material.takeGroup(containing: segment.id), chosenTakes[group.id] != segment.id { return false }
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
        for slot in order {
            guard let id = segmentID(in: slot), let segment = material.segment(id),
                  includes(segment, in: material) else { continue }
            let edit = edits[id]
            var range = edit?.trim ?? segment.range
            if followsPace(segment) {
                // A pause belongs to the words it came after. If those are gone, so is the pause.
                guard let last = clips.last, last.assetID == segment.assetID, last.source.end == range.start,
                      pace.pause > .zero else { continue }
                range = MediaRange(start: range.start, end: min(range.end, range.start + pace.pause))
            }
            for piece in range.removing(edit?.holes ?? []) {
                clips.append(TimelineClip(segmentID: id, assetID: segment.assetID, source: piece, start: cursor))
                cursor += piece.duration
            }
        }
        return Timeline(clips: clips)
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
        }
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
