import Foundation

/// A suggested set of edits from outside the engine. Its text is untrusted: it can only name edits listed here,
/// and it is checked against the creator's current revision before anything changes.
public struct Proposal: Hashable, Sendable {
    public let baseRevision: RevisionID
    public let operations: [EditOperation]
    public let preserve: [SegmentID]
    public let requiresReview: [RequirementID]

    public init(baseRevision: RevisionID, operations: [EditOperation], preserve: [SegmentID] = [],
                requiresReview: [RequirementID] = []) {
        self.baseRevision = baseRevision
        self.operations = operations
        self.preserve = preserve
        self.requiresReview = requiresReview
    }

    public init(json: Data) throws {
        do {
            let wire = try JSONDecoder().decode(Wire.self, from: json)
            guard !wire.operations.isEmpty else { throw EditError.malformedProposal("The suggestion has no edits") }
            self.init(baseRevision: wire.baseRevision, operations: wire.operations.map(\.value),
                      preserve: wire.preserve, requiresReview: wire.requiresReview)
        } catch let error as EditError {
            throw error
        } catch {
            throw EditError.malformedProposal("The suggestion isn't in the expected format")
        }
    }
}

private typealias Box = KeyedDecodingContainer<AnyCodingKey>

private func open(_ decoder: Decoder, allowing names: Set<String>) throws -> Box {
    let box = try decoder.container(keyedBy: AnyCodingKey.self)
    guard box.allKeys.allSatisfy({ names.contains($0.stringValue) }) else {
        throw EditError.malformedProposal("The suggestion has unexpected fields")
    }
    return box
}

private struct Wire: Decodable {
    let baseRevision: RevisionID
    let operations: [WireOperation]
    let preserve: [SegmentID]
    let requiresReview: [RequirementID]

    init(from decoder: Decoder) throws {
        let box = try open(decoder, allowing: ["baseRevision", "operations", "preserve", "requiresReview"])
        baseRevision = try box.decode(RevisionID.self, forKey: AnyCodingKey("baseRevision"))
        operations = try box.decode([WireOperation].self, forKey: AnyCodingKey("operations"))
        preserve = try box.decodeIfPresent([SegmentID].self, forKey: AnyCodingKey("preserve")) ?? []
        requiresReview = try box.decodeIfPresent([RequirementID].self, forKey: AnyCodingKey("requiresReview")) ?? []
    }
}

private struct WireOperation: Decodable {
    let value: EditOperation

    init(from decoder: Decoder) throws {
        let typeKey = AnyCodingKey("type")
        let type = try decoder.container(keyedBy: AnyCodingKey.self).decode(String.self, forKey: typeKey)

        func segment(_ box: Box) throws -> SegmentID { try box.decode(SegmentID.self, forKey: AnyCodingKey("segmentID")) }

        switch type {
        case "chooseTake":
            let box = try open(decoder, allowing: ["type", "groupID", "takeID"])
            value = .chooseTake(group: try box.decode(TakeGroupID.self, forKey: AnyCodingKey("groupID")),
                                take: try box.decode(SegmentID.self, forKey: AnyCodingKey("takeID")))
        case "keepRange":
            value = .keepRange(try segment(open(decoder, allowing: ["type", "segmentID"])))
        case "restoreRange":
            value = .restoreRange(try segment(open(decoder, allowing: ["type", "segmentID"])))
        case "removeRange":
            value = .removeRange(try segment(open(decoder, allowing: ["type", "segmentID"])))
        case "trimRange":
            let box = try open(decoder, allowing: ["type", "segmentID", "range"])
            value = .trimRange(try segment(box), to: try box.decode(MediaRange.self, forKey: AnyCodingKey("range")))
        case "cutRange":
            let box = try open(decoder, allowing: ["type", "segmentID", "range"])
            value = .cutRange(try segment(box), try box.decode(MediaRange.self, forKey: AnyCodingKey("range")))
        case "moveRange":
            let box = try open(decoder, allowing: ["type", "segmentID", "after"])
            value = .move(try segment(box), after: try box.decodeIfPresent(SegmentID.self, forKey: AnyCodingKey("after")))
        case "setCaptions":
            let box = try open(decoder, allowing: ["type", "on"])
            value = .setCaptions(try box.decode(Bool.self, forKey: AnyCodingKey("on")))
        case "changePace":
            let box = try open(decoder, allowing: ["type", "pace"])
            value = .setPace(try box.decode(Pace.self, forKey: AnyCodingKey("pace")))
        case "crop":
            let box = try open(decoder, allowing: ["type", "shape"])
            value = .setShape(try box.decode(OutputShape.self, forKey: AnyCodingKey("shape")))
        case "zoom":
            let box = try open(decoder, allowing: ["type", "segmentID", "percent"])
            value = .zoom(try segment(box), Zoom(percent: try box.decode(Int.self, forKey: AnyCodingKey("percent"))))
        case "changeSpeed", "addMusic", "addEffect":
            throw EditError.unsupportedOperation(type)
        default:
            throw EditError.malformedProposal("The suggestion has an unknown edit type")
        }
    }
}
