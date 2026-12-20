import Foundation

/// One stretch of the cut that can be picked up on the video strip. The short pause after a line belongs to that line.
public struct CutPart: Hashable, Sendable, Identifiable {
    public let clip: TimelineClip
    /// Where the next part starts.
    public let end: MediaTime

    public var id: MediaTime { clip.start }
    public var start: MediaTime { clip.start }
    public var segmentID: SegmentID { clip.segmentID }
}

extension EditState {
    public func parts(in material: SourceMaterial) -> [CutPart] {
        var parts: [CutPart] = []
        for clip in timeline(in: material).clips {
            if let last = parts.last, material.segment(clip.segmentID).map(followsPace) ?? false {
                parts[parts.count - 1] = CutPart(clip: last.clip, end: clip.end)
            } else {
                parts.append(CutPart(clip: clip, end: clip.end))
            }
        }
        return parts
    }

    /// What a piece becomes when one of its edges is dragged. It stays between its neighbours and never ends up inside a word.
    public func dragging(_ clip: TimelineClip, isStart: Bool, to time: MediaTime, in material: SourceMaterial) -> MediaRange {
        guard let segment = material.segment(clip.segmentID) else { return clip.source }
        let pieces = timeline(in: material).clips(for: clip.segmentID).map(\.source)
        guard let index = pieces.firstIndex(of: clip.source) else { return clip.source }
        let edge = segment.offWords(time, isStart: isStart)
        let shortest = MediaTime.milliseconds(200)
        let next = isStart
            ? MediaRange(start: max(edge, index > 0 ? pieces[index - 1].end : segment.range.start), end: clip.source.end)
            : MediaRange(start: clip.source.start, end: min(edge, index + 1 < pieces.count ? pieces[index + 1].start : segment.range.end))
        return next.end - next.start >= shortest ? next : clip.source
    }

    /// Takes one piece out. The rest of the same moment stays.
    public func removing(_ clip: TimelineClip, in material: SourceMaterial) -> [EditOperation] {
        let id = clip.segmentID
        let hasOthers = timeline(in: material).clips(for: id).count > 1
        return (isProtected(id) ? [.unlock(id)] : []) + [hasOthers ? .cutRange(id, clip.source) : .removeRange(id)]
    }
}

extension Timeline {
    /// What can be moved, in order. Pauses follow their lines, and the rest of a take moves with its first part.
    public func movable(in material: SourceMaterial) -> [SegmentID] {
        var seen = Set<SegmentID>()
        return segmentIDs.filter { id in
            let isRest = material.take(including: id).map { $0 != id } ?? false
            return !isRest && material.segment(id)?.kind != .silence && seen.insert(id).inserted
        }
    }
}

/// A moment with everything that moves along with it, for dragging it somewhere else on the strip.
public struct MovableBlock: Hashable, Sendable, Identifiable {
    public let id: SegmentID
    public let range: MediaRange
}

extension Timeline {
    public func blocks(in material: SourceMaterial) -> [MovableBlock] {
        let starts = movable(in: material).compactMap { id in clip(for: id).map { (id, $0.start) } }.sorted { $0.1 < $1.1 }
        return starts.enumerated().map { index, block in
            MovableBlock(id: block.0, range: MediaRange(start: index == 0 ? .zero : block.1, end: index + 1 < starts.count ? starts[index + 1].1 : duration))
        }
    }
}

/// Where everything goes while one block is held somewhere else.
public struct Rearrangement: Hashable, Sendable {
    public let order: [MovableBlock]
    private let held: SegmentID

    /// `middle` is where the middle of the held block is now.
    public init(_ blocks: [MovableBlock], holding id: SegmentID, middle: MediaTime) {
        held = id
        guard let block = blocks.first(where: { $0.id == id }) else { order = blocks; return }
        var rest = blocks.filter { $0.id != id }
        // It lands in the place that's nearest to where it's held.
        let half = block.range.duration.halfway(to: .zero)
        let places = rest.reduce(into: [half]) { $0.append($0.last! + $1.range.duration) }
        let place = places.indices.min { abs((places[$0] - middle).seconds) < abs((places[$1] - middle).seconds) } ?? 0
        rest.insert(block, at: place)
        order = rest
    }

    /// How far each block is from where it was.
    public var shifts: [SegmentID: MediaTime] {
        var cursor = MediaTime.zero
        return order.reduce(into: [:]) { shifts, block in
            shifts[block.id] = cursor - block.range.start
            cursor += block.range.duration
        }
    }

    /// The edit that makes it so. Nil when it's back where it came from.
    public func operation(in blocks: [MovableBlock]) -> EditOperation? {
        guard order.map(\.id) != blocks.map(\.id), let index = order.firstIndex(where: { $0.id == held }) else { return nil }
        return .move(held, after: index > 0 ? order[index - 1].id : nil)
    }
}

extension ProjectDocument {
    /// The clips, photos and sounds that any version or saved file of this project uses.
    public var insertedFiles: Set<String> {
        let states = versions.flatMap(\.revisions).map(\.state) + exports.map(\.state)
        return Set(states.flatMap { ($0.inserts ?? []).map(\.file.name) + ($0.sounds ?? []).map(\.file.name) })
    }
}
