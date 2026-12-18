import Foundation

public struct SegmentEdit: Hashable, Codable, Sendable {
    public enum Choice: String, Codable, Sendable { case kept, removed }
    public enum Author: String, Codable, Sendable { case creator, automatic }

    public var choice: Choice?
    public var author: Author?
    public var isProtected = false
    public var trim: MediaRange?

    public init() {}
}

/// A position in the finished order: one fixed moment, or whichever take is chosen.
public enum TimelineSlot: Hashable, Codable, Sendable {
    case segment(SegmentID)
    case takes(TakeGroupID)
}

public struct CaptionSettings: Hashable, Codable, Sendable {
    public var isOn = false
    /// Display corrections. The original transcript is never overwritten.
    public var corrections: [WordID: String] = [:]
    public init() {}
}

/// Everything one revision needs. Undo swaps the whole value, so clips, captions and brief results
/// can't get out of step with each other.
public struct EditState: Hashable, Codable, Sendable {
    public var order: [TimelineSlot]
    public var chosenTakes: [TakeGroupID: SegmentID]
    public var edits: [SegmentID: SegmentEdit] = [:]
    public var captions = CaptionSettings()
    public var brief: Brief?
    /// What the creator checked by eye, and the exact cut they checked.
    public var confirmations: [RequirementID: String] = [:]

    public init(order: [TimelineSlot], chosenTakes: [TakeGroupID: SegmentID] = [:], brief: Brief? = nil) {
        self.order = order
        self.chosenTakes = chosenTakes
        self.brief = brief
    }

    public func isProtected(_ id: SegmentID) -> Bool { edits[id]?.isProtected ?? false }

    /// The rule for what is in the cut. A creator's own decision always wins.
    public func includes(_ segment: SourceSegment, in material: SourceMaterial) -> Bool {
        if let group = material.takeGroup(containing: segment.id), chosenTakes[group.id] != segment.id { return false }
        let edit = edits[segment.id]
        if edit?.isProtected == true { return true }
        if let choice = edit?.choice { return choice == .kept }
        if let owner = segment.attachedTo { return chosenTakes.values.contains(owner) }
        return true
    }

    public func timeline(in material: SourceMaterial) -> Timeline {
        var clips: [TimelineClip] = []
        var cursor = MediaTime.zero
        for slot in order {
            let slotID: SegmentID?
            switch slot {
            case .segment(let segment): slotID = segment
            case .takes(let group): slotID = chosenTakes[group]
            }
            guard let id = slotID, let segment = material.segment(id), includes(segment, in: material) else { continue }
            let source = edits[id]?.trim ?? segment.range
            clips.append(TimelineClip(segmentID: id, assetID: segment.assetID, source: source, start: cursor))
            cursor += source.duration
        }
        return Timeline(clips: clips)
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
            if let trim = edit.trim {
                guard trim.isValid, segment.range.contains(trim) else { throw EditError.invalidRange(id) }
            }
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
