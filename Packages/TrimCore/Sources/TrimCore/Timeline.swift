import Foundation

public struct TimelineClip: Hashable, Codable, Sendable {
    public let segmentID: SegmentID
    public let assetID: AssetID
    /// Where it comes from in the original clip.
    public let source: MediaRange
    /// Where it starts in the finished cut.
    public let start: MediaTime
    /// A percentage. Nil is the speed it was filmed at.
    public let speed: Int?

    init(segmentID: SegmentID, assetID: AssetID, source: MediaRange, start: MediaTime, speed: Int? = nil) {
        self.segmentID = segmentID
        self.assetID = assetID
        self.source = source
        self.start = start
        self.speed = speed
    }

    public var duration: MediaTime { source.duration.atSpeed(speed ?? 100) }
    public var end: MediaTime { start + duration }
    /// When a moment of the original is seen in the cut, and the other way round.
    public func time(ofSource time: MediaTime) -> MediaTime { start + (time - source.start).atSpeed(speed ?? 100) }
    public func source(at time: MediaTime) -> MediaTime { source.start + (time - start).footage(atSpeed: speed ?? 100) }
    public var range: MediaRange { MediaRange(start: start, end: end) }
}

/// A point in the cut where the footage jumps. Tapping one plays into and out of it.
public struct Join: Hashable, Sendable {
    public let time: MediaTime
    public let before: SegmentID
    public let after: SegmentID
}

/// The finished order of clips. Playback and export are both built from this one value.
public struct Timeline: Hashable, Codable, Sendable {
    public let clips: [TimelineClip]

    public var duration: MediaTime { clips.last?.end ?? .zero }
    public var segmentIDs: [SegmentID] { clips.map(\.segmentID) }

    /// The first piece of a moment. A moment with words cut from its middle has several.
    public func clip(for id: SegmentID) -> TimelineClip? { clips.first { $0.segmentID == id } }
    public func clips(for id: SegmentID) -> [TimelineClip] { clips.filter { $0.segmentID == id } }
    public func clip(at time: MediaTime) -> TimelineClip? { clips.first { $0.range.contains(time) } }

    public var joins: [Join] {
        zip(clips, clips.dropFirst()).compactMap { a, b in
            if a.assetID == b.assetID, a.source.end == b.source.start { return nil }
            return Join(time: b.start, before: a.segmentID, after: b.segmentID)
        }
    }

    /// Used by Compare to show the same instant in the original.
    public func sourceTime(at time: MediaTime) -> (asset: AssetID, time: MediaTime)? {
        guard let clip = clip(at: time) else { return nil }
        return (clip.assetID, clip.source(at: time))
    }

    /// Nil when that instant of the original isn't in the cut.
    public func timelineTime(forSource time: MediaTime, in asset: AssetID) -> MediaTime? {
        guard let clip = clips.first(where: { $0.assetID == asset && $0.source.contains(time) }) else { return nil }
        return clip.time(ofSource: time)
    }
}

/// A word that is heard in full in the finished cut.
public struct KeptWord: Hashable, Sendable {
    public let word: Word
    public let segmentID: SegmentID
    public let range: MediaRange
}

extension Timeline {
    public func keptWords(in material: SourceMaterial) -> [KeptWord] {
        clips.flatMap { clip -> [KeptWord] in
            (material.segment(clip.segmentID)?.words ?? []).compactMap { word in
                guard clip.source.contains(word.range) else { return nil }
                return KeptWord(word: word, segmentID: clip.segmentID,
                                range: MediaRange(start: clip.time(ofSource: word.range.start), end: clip.time(ofSource: word.range.end)))
            }
        }
    }

    /// Words a trim cuts in half. The editor flags these before saving.
    public func clippedWords(in material: SourceMaterial) -> [Word] {
        clips.flatMap { clip -> [Word] in
            (material.segment(clip.segmentID)?.words ?? []).filter {
                $0.range.overlaps(clip.source) && !clip.source.contains($0.range)
            }
        }
    }
}

public struct CaptionWord: Hashable, Sendable {
    public let id: WordID
    public let text: String
    public let range: MediaRange
}

public struct CaptionLine: Hashable, Sendable {
    public let words: [CaptionWord]
    /// How long it stays on screen. It can outlast the last word a little so it can be read.
    public let range: MediaRange

    public var text: String { words.map(\.text).joined(separator: " ") }
    public var wordIDs: [WordID] { words.map(\.id) }
}

public enum CaptionBuilder {
    /// Lines come only from words still heard in the cut, so captions can't show a removed line.
    public static func lines(for timeline: Timeline, material: SourceMaterial, settings: CaptionSettings,
                             longestPause: MediaTime = .milliseconds(600),
                             shortestLine: MediaTime = .milliseconds(700)) -> [CaptionLine] {
        guard settings.isOn else { return [] }
        let maxCharacters = settings.style.longestLine
        var groups: [[CaptionWord]] = []
        var segment: SegmentID?
        for kept in timeline.keptWords(in: material) {
            let word = CaptionWord(id: kept.word.id, text: settings.corrections[kept.word.id] ?? kept.word.text,
                                   range: kept.range)
            let length = (groups.last ?? []).reduce(0) { $0 + $1.text.count + 1 } + word.text.count
            if let last = groups.last?.last, segment == kept.segmentID, length <= maxCharacters, !SpokenText.endsSentence(last.text),
               word.range.start - last.range.end <= longestPause {
                groups[groups.count - 1].append(word)
            } else {
                groups.append([word])
            }
            segment = kept.segmentID
        }
        if settings.style != .word { joinLoneWords(&groups, maxCharacters: maxCharacters, longestPause: longestPause) }
        return groups.enumerated().map { index, words in
            let start = words[0].range.start
            var end = words[words.count - 1].range.end
            // Hold a short line long enough to read, but never over the next one or past the video.
            let limit = index + 1 < groups.count ? groups[index + 1][0].range.start : timeline.duration
            end = min(max(end, start + shortestLine), max(end, limit))
            return CaptionLine(words: words, range: MediaRange(start: start, end: end))
        }
    }

    /// One word by itself at the end of a sentence looks like a mistake. It joins the line before, or takes that line's last word with it.
    private static func joinLoneWords(_ groups: inout [[CaptionWord]], maxCharacters: Int, longestPause: MediaTime) {
        for index in groups.indices.dropFirst().reversed() where groups[index].count == 1 {
            let (before, lone) = (groups[index - 1], groups[index][0])
            guard let last = before.last, !SpokenText.endsSentence(last.text), lone.range.start - last.range.end <= longestPause,
                  before.count > 1 else { continue }
            if before.reduce(lone.text.count, { $0 + $1.text.count + 1 }) <= maxCharacters + 5 {
                groups[index - 1].append(lone)
                groups.remove(at: index)
            } else if before.count > 2 {
                groups[index - 1].removeLast()
                groups[index].insert(last, at: 0)
            }
        }
    }
}

/// How one stretch of the original ended up, for the Cuts list.
public struct MomentReport: Hashable, Sendable, Identifiable {
    public enum Status: Hashable, Sendable {
        case kept(at: MediaTime)
        /// A pause that follows the pace.
        case shortened(to: MediaTime)
        case removed(CutReason?)
        /// Another take of the same line is in the cut.
        case otherTake
    }

    public let segment: SourceSegment
    public let status: Status
    public let isProtected: Bool
    public var id: SegmentID { segment.id }
    public var isInCut: Bool { if case .kept = status { true } else { false } }
}

extension EditState {
    public func report(in material: SourceMaterial) -> [MomentReport] {
        let played = Dictionary(grouping: timeline(in: material).clips, by: \.segmentID)
        return material.segments.map { segment in
            let clips = played[segment.id] ?? []
            let status: MomentReport.Status
            if let first = clips.first {
                let total = clips.reduce(MediaTime.zero) { $0 + $1.source.duration }
                status = followsPace(segment) && total < segment.range.duration
                    ? .shortened(to: total) : .kept(at: first.start)
            } else if let take = material.take(including: segment.id), let group = material.takeGroup(containing: take),
                      chosenTakes[group.id] != take {
                status = .otherTake
            } else if let hook = filmedHook(with: segment.id), hook.id != hooks?.chosen {
                status = .otherTake
            } else {
                status = .removed(edits[segment.id]?.reason ?? (segment.kind == .silence ? .pause : nil))
            }
            return MomentReport(segment: segment, status: status, isProtected: isProtected(segment.id))
        }
    }
}
