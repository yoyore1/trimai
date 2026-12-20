import Foundation

public struct SourceAsset: Hashable, Codable, Sendable {
    public enum Origin: String, Codable, Sendable { case sample, imported, recorded, pickup }

    public let id: AssetID
    /// The name of the untouched original in the app's own storage.
    public let fileName: String
    public let duration: MediaTime
    public let hasAudio: Bool
    public let origin: Origin
    /// Identifies the recording itself, so the same footage is never counted twice.
    public let fingerprint: String

    public init(id: AssetID, fileName: String, duration: MediaTime, hasAudio: Bool, origin: Origin = .imported,
                fingerprint: String? = nil) {
        self.id = id
        self.fileName = fileName
        self.duration = duration
        self.hasAudio = hasAudio
        self.origin = origin
        self.fingerprint = fingerprint ?? id.rawValue
    }
}

public struct Word: Hashable, Codable, Sendable {
    public let id: WordID
    public let text: String
    public let range: MediaRange
    /// True when the transcript isn't sure. Unsure words never prove a requirement.
    public let isUncertain: Bool

    public init(id: WordID, text: String, range: MediaRange, isUncertain: Bool = false) {
        self.id = id
        self.text = text
        self.range = range
        self.isUncertain = isUncertain
    }
}

/// One stretch of the original clip. Segments describe the source and never change.
public struct SourceSegment: Hashable, Codable, Sendable {
    public enum Kind: String, Codable, Sendable { case speech, action, silence }

    public let id: SegmentID
    public let assetID: AssetID
    public let range: MediaRange
    public let kind: Kind
    public let title: String
    public let words: [Word]
    /// The take this line was filmed with. It follows that take in and out of the cut.
    public let attachedTo: SegmentID?
    /// For a pause, the whole quiet stretch from the last sound before it to the next one after it. Part of it belongs to the lines
    /// on either side. Projects made before this was measured don't have it, and keep the pauses they had.
    public let quiet: MediaRange?
    /// Why the first cut of a hook left this out. Nil stays in. Footage that started the project keeps this in its first edit instead.
    public let leftOut: CutReason?

    public init(id: SegmentID, assetID: AssetID, range: MediaRange, kind: Kind, title: String,
                words: [Word] = [], attachedTo: SegmentID? = nil, quiet: MediaRange? = nil, leftOut: CutReason? = nil) {
        self.id = id
        self.assetID = assetID
        self.range = range
        self.kind = kind
        self.title = title
        self.words = words
        self.attachedTo = attachedTo
        self.quiet = quiet
        self.leftOut = leftOut
    }

    public var transcript: String { words.map(\.text).joined(separator: " ") }
}

/// Alternative recordings of the same moment. Every take stays available.
public struct TakeGroup: Hashable, Codable, Sendable {
    /// The group for the first line of the video, which the interface calls the hook.
    public static let opening: TakeGroupID = "opening"

    public let id: TakeGroupID
    public let title: String
    public let takes: [SegmentID]
    /// The takes say different things, so the creator should look at the choice.
    public let needsReview: Bool

    public init(id: TakeGroupID, title: String, takes: [SegmentID], needsReview: Bool = false) {
        self.id = id
        self.title = title
        self.takes = takes
        self.needsReview = needsReview
    }
}

public struct SourceMaterial: Hashable, Codable, Sendable {
    public let assets: [SourceAsset]
    public let segments: [SourceSegment]
    public let takeGroups: [TakeGroup]

    // Lookups run on every redraw of the editor, so they can't be linear searches.
    private let segmentIndex: [SegmentID: Int]
    private let groupIndex: [SegmentID: Int]
    private let lines: [SegmentID: [SegmentID]]
    private let takeIndex: [SegmentID: SegmentID]

    public init(assets: [SourceAsset], segments: [SourceSegment], takeGroups: [TakeGroup] = []) throws {
        self.assets = assets
        self.segments = segments
        self.takeGroups = takeGroups
        segmentIndex = Dictionary(segments.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        groupIndex = Dictionary(takeGroups.enumerated().flatMap { index, group in group.takes.map { ($0, index) } },
                                uniquingKeysWith: { first, _ in first })
        lines = Self.lines(of: Set(takeGroups.flatMap(\.takes)), in: segments)
        takeIndex = Dictionary(lines.flatMap { take, line in line.map { ($0, take) } }, uniquingKeysWith: { first, _ in first })
        try validate()
    }

    private enum CodingKeys: String, CodingKey { case assets, segments, takeGroups }

    public init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(assets: box.decode([SourceAsset].self, forKey: .assets),
                      segments: box.decode([SourceSegment].self, forKey: .segments),
                      takeGroups: box.decode([TakeGroup].self, forKey: .takeGroups))
    }

    public func segment(_ id: SegmentID) -> SourceSegment? { segmentIndex[id].map { segments[$0] } }
    /// The pause that ends where this stretch of the same clip starts.
    func pause(before start: MediaTime, of id: SegmentID) -> SourceSegment? {
        guard let index = segmentIndex[id], index > 0 else { return nil }
        let pause = segments[index - 1]
        return pause.kind == .silence && pause.assetID == segments[index].assetID && pause.range.end == start ? pause : nil
    }
    public func takeGroup(_ id: TakeGroupID) -> TakeGroup? { takeGroups.first { $0.id == id } }
    public func takeGroup(containing id: SegmentID) -> TakeGroup? { groupIndex[id].map { takeGroups[$0] } }
    /// Every moment of one take. Someone who pauses in the middle of a line leaves it in several.
    public func line(ofTake id: SegmentID) -> [SourceSegment] { (lines[id] ?? [id]).compactMap(segment) }
    /// The take whose line this moment is part of. Nil for a line that was only filmed alongside a take.
    public func take(including id: SegmentID) -> SegmentID? { takeIndex[id] }
    public func transcript(ofTake id: SegmentID) -> String { line(ofTake: id).map(\.transcript).joined(separator: " ") }
    public func asset(_ id: AssetID) -> SourceAsset? { assets.first { $0.id == id } }
    public var opening: TakeGroup? { takeGroup(TakeGroup.opening) }

    private static func lines(of takes: Set<SegmentID>, in segments: [SourceSegment]) -> [SegmentID: [SegmentID]] {
        var lines: [SegmentID: [SegmentID]] = [:]
        for (index, take) in segments.enumerated() where takes.contains(take.id) {
            var (line, words) = ([take.id], take.words)
            for next in segments[(index + 1)...] where next.kind == .speech {
                // A full stop after a word or two is usually a pause that was written down as one.
                let isOver = words.count > 2 && words.last.map { SpokenText.endsSentence($0.text) } == true
                if isOver || next.assetID != take.assetID || takes.contains(next.id) { break }
                guard next.attachedTo == take.id else { continue }
                line.append(next.id)
                words += next.words
            }
            lines[take.id] = line
        }
        return lines
    }

    /// Footage is only ever added. Existing versions and saved files keep pointing at what they used.
    func adding(_ asset: SourceAsset, segments new: [SourceSegment]) throws -> SourceMaterial {
        try SourceMaterial(assets: assets + [asset], segments: segments + new, takeGroups: takeGroups)
    }

    public func validate() throws {
        func fail(_ reason: String) -> EditError { .invalidMaterial(reason) }
        guard Set(assets.map(\.id)).count == assets.count else { throw fail("Two clips share an ID") }
        guard Set(segments.map(\.id)).count == segments.count else { throw fail("Two moments share an ID") }
        let words = segments.flatMap(\.words)
        guard Set(words.map(\.id)).count == words.count else { throw fail("Two words share an ID") }

        for segment in segments {
            guard let asset = asset(segment.assetID) else { throw fail("\(segment.id) has no source clip") }
            guard segment.range.isValid, segment.range.end <= asset.duration else {
                throw fail("\(segment.id) is outside its clip")
            }
            var cursor = segment.range.start
            for word in segment.words {
                guard word.range.isValid, word.range.start >= cursor, word.range.end <= segment.range.end else {
                    throw fail("The word \(word.id) is out of order or outside \(segment.id)")
                }
                cursor = word.range.end
            }
            if let owner = segment.attachedTo, takeGroup(containing: owner) == nil {
                throw fail("\(segment.id) follows an unknown take")
            }
        }
        let sorted = segments.sorted { ($0.assetID, $0.range.start) < ($1.assetID, $1.range.start) }
        for (a, b) in zip(sorted, sorted.dropFirst()) where a.assetID == b.assetID && a.range.overlaps(b.range) {
            throw fail("\(a.id) overlaps \(b.id)")
        }
        guard Set(takeGroups.map(\.id)).count == takeGroups.count else { throw fail("Two take groups share an ID") }
        let takes = takeGroups.flatMap(\.takes)
        guard Set(takes).count == takes.count else { throw fail("A take is in two groups") }
        for group in takeGroups {
            guard !group.takes.isEmpty, group.takes.allSatisfy({ segment($0) != nil }) else {
                throw fail("\(group.id) has an unknown take")
            }
        }
    }
}
