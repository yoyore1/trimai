import Foundation

/// A recorded voiceover with its long pauses and retakes left out, by the same rules Pip uses on filmed talking.
public struct VoiceoverCut: Hashable, Sendable {
    /// The parts of the recording that stay, in order, in recording times.
    public let kept: [MediaRange]
    /// Where sentences end, in played time from the start of the voice.
    public let sentenceEnds: [MediaTime]

    public var length: MediaTime { kept.reduce(.zero) { $0 + $1.duration } }
    /// What the sound leaves out between its first and last kept part.
    public var skips: [MediaRange] {
        zip(kept, kept.dropFirst()).compactMap { a, b in b.start > a.end ? MediaRange(start: a.end, end: b.start) : nil }
    }

    public init(kept: [MediaRange], sentenceEnds: [MediaTime]) {
        self.kept = kept
        self.sentenceEnds = sentenceEnds
    }

    static let longestPause = MediaTime.milliseconds(450)

    /// Nil when nothing was heard, so the recording stays as it was.
    public static func make(words: [HeardWord], loudness: LoudnessTrack?, recording: MediaRange, pace: Pace) -> VoiceoverCut? {
        guard !words.isEmpty, recording.isValid else { return nil }
        let asset = SourceAsset(id: "voiceover", fileName: "voiceover", duration: recording.end, hasAudio: true, origin: .recorded)
        guard let cut = try? FirstCutBuilder.build([ClipEvidence(asset: asset, selection: recording, words: words, loudness: loudness)]) else { return nil }
        var state = cut.state
        state.pace = pace
        let timeline = state.timeline(in: cut.material)
        var kept: [MediaRange] = []
        for clip in timeline.clips {
            // In footage a long quiet stretch may be the product shot. A voice has no picture, so it's a pause like any other.
            let isQuiet = cut.material.segment(clip.segmentID)?.kind == .action
            let source = isQuiet ? MediaRange(start: clip.source.start, end: min(clip.source.end, clip.source.start + longestPause)) : clip.source
            if let last = kept.last, last.end == source.start {
                kept[kept.count - 1] = MediaRange(start: last.start, end: source.end)
            } else {
                kept.append(source)
            }
        }
        let said = timeline.keptWords(in: cut.material)
        guard !kept.isEmpty, !said.isEmpty else { return nil }
        let result = VoiceoverCut(kept: kept, sentenceEnds: [])
        // A full stop, or a real pause where the recogniser gave none.
        let ends = said.indices.compactMap { index -> MediaTime? in
            let word = said[index]
            let next = index + 1 < said.count ? said[index + 1].range.start : nil
            let isEnd = SpokenText.endsSentence(word.word.text) || next.map { $0 - word.range.end >= .milliseconds(300) } ?? true
            return isEnd ? result.played(at: word.word.range.end) : nil
        }
        return VoiceoverCut(kept: kept, sentenceEnds: ends)
    }

    /// When a moment of the recording is heard, counted from the start of the voice.
    func played(at time: MediaTime) -> MediaTime {
        var before = MediaTime.zero
        for part in kept {
            if time < part.start { return before }
            if time <= part.end { return before + (time - part.start) }
            before += part.duration
        }
        return before
    }
}

/// Lays a voiceover under the video. Footage filmed for a voiceover is also fitted to it: each clip gets shorter so the picture
/// changes where a sentence ends, and the video ends soon after the voice. Clips only ever get shorter, from their end.
public enum VoiceoverFit {
    public struct Result: Sendable {
        public let operations: [EditOperation]
        /// The voice is longer than the video, so its end isn't heard.
        public let runsLonger: Bool
        public let clipsFitted: Int
    }

    /// A clip never gets shorter than this.
    static let shortestClip = MediaTime.seconds(1)
    /// The video ends this long after the last word.
    static let afterVoice = MediaTime.milliseconds(400)

    public static func lay(_ cut: VoiceoverCut, as sound: AddedSound, start: MediaTime, fitsPicture: Bool,
                           state: EditState, material: SourceMaterial) -> Result {
        var voice = sound
        voice.from = cut.kept.first?.start ?? sound.from
        voice.length = cut.length
        voice.skips = cut.skips.isEmpty ? nil : cut.skips
        let timeline = state.timeline(in: material)
        let voiceEnd = start + cut.length
        guard fitsPicture else {
            return Result(operations: [.setAddedSound(voice)], runsLonger: voiceEnd > timeline.duration, clipsFitted: 0)
        }

        // A shot is a run of the cut that comes from one recording.
        var shots: [[TimelineClip]] = []
        for clip in timeline.clips {
            if let last = shots.last?.last, last.assetID == clip.assetID { shots[shots.count - 1].append(clip) } else { shots.append([clip]) }
        }
        let ends = cut.sentenceEnds.map { start + $0 }
        var spare = max(.zero, timeline.duration - (voiceEnd + afterVoice))
        // Each shot keeps its share of the voice: a clip that was a third of the video covers about a third of what's said.
        let share = min(1, (voiceEnd + afterVoice - start).seconds / max((timeline.duration - start).seconds, 0.001))
        var shift = MediaTime.zero
        var operations: [EditOperation] = []
        var fitted = 0
        for (index, shot) in shots.enumerated() {
            guard let first = shot.first, let last = shot.last, spare > .zero else { break }
            let (shotStart, shotEnd) = (first.start - shift, last.end - shift)
            guard shotEnd > start else { continue }
            let earliest = max(shotStart + shortestClip, start + .milliseconds(500))
            guard earliest < shotEnd else { continue }
            let target: MediaTime
            if index == shots.count - 1 {
                target = max(earliest, shotEnd - spare)
            } else {
                // The sentence end nearest its share that this shot can reach by getting shorter, within what the video can spare.
                let wanted = (start + MediaTime(rounding: max(0, (last.end - start).seconds) * share)).seconds
                let reachable = ends.filter { $0 >= max(earliest, shotEnd - spare) && $0 <= shotEnd }
                guard let end = reachable.min(by: { abs($0.seconds - wanted) < abs($1.seconds - wanted) }) else { continue }
                target = end
            }
            let cutBy = shotEnd - target
            guard cutBy > .milliseconds(100) else { continue }
            operations += shorten(shot, by: cutBy, state: state, material: material)
            spare = spare - cutBy
            shift += cutBy
            fitted += 1
        }
        let fittedLength = timeline.duration - shift
        return Result(operations: operations + [.setAddedSound(voice)], runsLonger: voiceEnd > fittedLength, clipsFitted: fitted)
    }

    /// Takes time off the end of a shot: whole moments first, then part of the last one left.
    private static func shorten(_ shot: [TimelineClip], by amount: MediaTime, state: EditState, material: SourceMaterial) -> [EditOperation] {
        var left = amount
        var operations: [EditOperation] = []
        for clip in shot.reversed() where left > .zero {
            guard let segment = material.segment(clip.segmentID) else { continue }
            if clip.duration <= left || segment.kind == .silence {
                operations.append(.removeRange(clip.segmentID))
                left = clip.duration >= left ? .zero : left - clip.duration
            } else {
                let keep = (clip.duration - left).footage(atSpeed: clip.speed ?? 100)
                let shown = state.edits[clip.segmentID]?.trim ?? segment.range
                operations.append(.trimRange(clip.segmentID, to: MediaRange(start: shown.start, end: clip.source.start + keep)))
                left = .zero
            }
        }
        return operations
    }
}

extension EditState {
    /// The cut has next to no talking in it, so it was probably filmed for a voiceover.
    public func isQuiet(in material: SourceMaterial) -> Bool {
        let timeline = timeline(in: material)
        return timeline.duration >= .seconds(2) && timeline.keptWords(in: material).count <= 2
    }

    public var hasVoiceover: Bool { sounds?.contains { $0.kind == .voiceover } ?? false }
}

extension ProjectDocument {
    public static let voiceoverMark = "voiceover"

    /// Nobody talks in this cut and there's no voiceover yet. Pip asks once.
    public var asksForVoiceover: Bool {
        !state.hasVoiceover && !state.reviewed.contains(Self.voiceoverMark) && state.isQuiet(in: material)
    }
}
