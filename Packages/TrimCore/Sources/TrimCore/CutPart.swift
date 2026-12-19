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

extension ProjectDocument {
    /// The clips and photos that any version or saved file of this project uses.
    public var insertedFiles: Set<String> {
        let states = versions.flatMap(\.revisions).map(\.state) + exports.map(\.state)
        return Set(states.flatMap { $0.inserts ?? [] }.map(\.file.name))
    }
}
