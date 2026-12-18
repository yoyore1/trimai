import Foundation

public struct TimelineClip: Hashable, Codable, Sendable {
    public let segmentID: SegmentID
    public let assetID: AssetID
    /// Where it comes from in the original clip.
    public let source: MediaRange
    /// Where it starts in the finished cut.
    public let start: MediaTime

    public var end: MediaTime { start + source.duration }
    public var range: MediaRange { MediaRange(start: start, end: end) }
}

/// The finished order of clips. Playback and export are both built from this one value.
public struct Timeline: Hashable, Codable, Sendable {
    public let clips: [TimelineClip]

    public var duration: MediaTime { clips.last?.end ?? .zero }
    public var segmentIDs: [SegmentID] { clips.map(\.segmentID) }

    public func clip(for id: SegmentID) -> TimelineClip? { clips.first { $0.segmentID == id } }
    public func clip(at time: MediaTime) -> TimelineClip? { clips.first { $0.range.contains(time) } }

    /// Used by Compare to show the same instant in the original.
    public func sourceTime(at time: MediaTime) -> (asset: AssetID, time: MediaTime)? {
        guard let clip = clip(at: time) else { return nil }
        return (clip.assetID, clip.source.start + (time - clip.start))
    }

    /// Nil when that instant of the original isn't in the cut.
    public func timelineTime(forSource time: MediaTime, in asset: AssetID) -> MediaTime? {
        guard let clip = clips.first(where: { $0.assetID == asset && $0.source.contains(time) }) else { return nil }
        return clip.start + (time - clip.source.start)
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
                let start = clip.start + (word.range.start - clip.source.start)
                return KeptWord(word: word, segmentID: clip.segmentID,
                                range: MediaRange(start: start, end: start + word.range.duration))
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

public struct CaptionLine: Hashable, Sendable {
    public let text: String
    public let wordIDs: [WordID]
    public let range: MediaRange
}

public enum CaptionBuilder {
    /// Lines come only from words still heard in the cut, so captions can't show a removed line.
    public static func lines(for timeline: Timeline, material: SourceMaterial, settings: CaptionSettings,
                             maxCharacters: Int = 24,
                             longestPause: MediaTime = .milliseconds(600)) -> [CaptionLine] {
        guard settings.isOn else { return [] }
        var lines: [CaptionLine] = []
        var current: [KeptWord] = []

        func text(_ words: [KeptWord]) -> String {
            words.map { settings.corrections[$0.word.id] ?? $0.word.text }.joined(separator: " ")
        }
        func flush() {
            guard let first = current.first, let last = current.last else { return }
            lines.append(CaptionLine(text: text(current), wordIDs: current.map(\.word.id),
                                     range: MediaRange(start: first.range.start, end: last.range.end)))
            current = []
        }
        for word in timeline.keptWords(in: material) {
            if let last = current.last {
                let newMoment = last.segmentID != word.segmentID
                let longPause = word.range.start - last.range.end > longestPause
                let tooLong = text(current + [word]).count > maxCharacters
                if newMoment || longPause || tooLong { flush() }
            }
            current.append(word)
        }
        flush()
        return lines
    }
}
