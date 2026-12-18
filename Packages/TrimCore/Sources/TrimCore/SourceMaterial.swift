import Foundation

public struct SourceAsset: Hashable, Codable, Sendable {
    public let id: AssetID
    public let fileName: String
    public let duration: MediaTime
    public let hasAudio: Bool

    public init(id: AssetID, fileName: String, duration: MediaTime, hasAudio: Bool) {
        self.id = id
        self.fileName = fileName
        self.duration = duration
        self.hasAudio = hasAudio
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

    public init(id: SegmentID, assetID: AssetID, range: MediaRange, kind: Kind, title: String,
                words: [Word] = [], attachedTo: SegmentID? = nil) {
        self.id = id
        self.assetID = assetID
        self.range = range
        self.kind = kind
        self.title = title
        self.words = words
        self.attachedTo = attachedTo
    }

    public var transcript: String { words.map(\.text).joined(separator: " ") }
}

/// Alternative recordings of the same moment. Every take stays available.
public struct TakeGroup: Hashable, Codable, Sendable {
    public let id: TakeGroupID
    public let title: String
    public let takes: [SegmentID]

    public init(id: TakeGroupID, title: String, takes: [SegmentID]) {
        self.id = id
        self.title = title
        self.takes = takes
    }
}

public struct SourceMaterial: Hashable, Codable, Sendable {
    public let assets: [SourceAsset]
    public let segments: [SourceSegment]
    public let takeGroups: [TakeGroup]

    public init(assets: [SourceAsset], segments: [SourceSegment], takeGroups: [TakeGroup] = []) throws {
        self.assets = assets
        self.segments = segments
        self.takeGroups = takeGroups
        try validate()
    }

    public func segment(_ id: SegmentID) -> SourceSegment? { segments.first { $0.id == id } }
    public func takeGroup(_ id: TakeGroupID) -> TakeGroup? { takeGroups.first { $0.id == id } }
    public func takeGroup(containing id: SegmentID) -> TakeGroup? { takeGroups.first { $0.takes.contains(id) } }
    public func asset(_ id: AssetID) -> SourceAsset? { assets.first { $0.id == id } }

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
