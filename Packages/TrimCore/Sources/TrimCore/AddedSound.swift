import Foundation

public enum SoundTag {}
public typealias SoundID = EntityID<SoundTag>

/// A voiceover, some music or any other sound laid under the video.
public struct AddedSound: Hashable, Codable, Sendable, Identifiable {
    public enum Kind: String, Codable, Sendable { case voiceover, file }
    public static let volumes = 0...100

    public let id: SoundID
    public var title: String
    public let kind: Kind
    public let file: Insert.File
    /// Where in the file it starts.
    public var from: MediaTime
    /// The words it belongs to. Nil starts with the video, whatever the video starts with.
    public var at: SourcePoint?
    public var length: MediaTime
    public var volume: Int

    public init(id: SoundID = .unique(), title: String, kind: Kind, file: Insert.File, from: MediaTime = .zero, at: SourcePoint? = nil,
                length: MediaTime, volume: Int? = nil) {
        self.id = id
        self.title = title
        self.kind = kind
        self.file = file
        self.from = from
        self.at = at
        self.length = length
        self.volume = volume ?? (kind == .voiceover ? 100 : 60)
    }
}

/// How loud an added sound is at one moment. Between two of these it changes evenly.
public struct SoundLevel: Hashable, Sendable {
    public let time: MediaTime
    /// From 0 to 1.
    public let level: Double
}

extension EditState {
    static let shortestSound = MediaTime.milliseconds(300)

    public func placedSounds(in material: SourceMaterial) -> [Placed<AddedSound>] {
        guard let sounds, !sounds.isEmpty else { return [] }
        let timeline = timeline(in: material)
        return sounds.compactMap { sound in
            let found = sound.at.map { timeline.time(of: $0, in: material) } ?? .zero
            guard let start = found, start < timeline.duration else { return nil }
            return Placed(item: sound, range: MediaRange(start: start, end: min(start + sound.length, timeline.duration)))
        }
        .sorted { ($0.range.start, $0.item.id) < ($1.range.start, $1.item.id) }
    }

    /// When somebody is heard talking: the filmed words, and any voiceover.
    public func talking(in material: SourceMaterial) -> [MediaRange] {
        let filmed = (sound?.volume ?? 100) > 0 ? timeline(in: material).keptWords(in: material).map(\.range) : []
        let recorded = placedSounds(in: material).filter { $0.item.kind == .voiceover && $0.item.volume > 0 }.map(\.range)
        return (filmed + recorded).sorted { $0.start < $1.start }.reduce(into: []) { result, next in
            // Music that comes up between two words would pump.
            if let last = result.last, next.start - last.end <= .milliseconds(900) {
                result[result.count - 1] = MediaRange(start: last.start, end: max(last.end, next.end))
            } else { result.append(next) }
        }
    }
}

extension AddedSound {
    /// From the start of the video, and for as long as the file can.
    public func throughout(_ video: MediaTime) -> AddedSound {
        var copy = self
        copy.at = nil
        if let all = file.duration {
            copy.from = max(.zero, min(from, all - video))
            copy.length = all - copy.from
        }
        return copy
    }
}

extension Placed where Item == AddedSound {
    /// A copy that plays right after this one, or at the same time when the video ends too soon for that.
    public func duplicate(in state: EditState, of material: SourceMaterial) -> AddedSound {
        let timeline = state.timeline(in: material)
        let hasRoom = timeline.duration - range.end >= .milliseconds(500)
        let next = hasRoom ? timeline.sourceTime(at: range.end).map { SourcePoint(asset: $0.asset, time: $0.time) } : nil
        return AddedSound(title: item.title, kind: item.kind, file: item.file, from: item.from, at: next ?? item.at, length: item.length, volume: item.volume)
    }

    /// Music steps back while somebody talks, and ends softly. A voiceover keeps its own level.
    public func levels(talking: [MediaRange]) -> [SoundLevel] {
        let full = Double(item.volume) / 100
        let quiet = item.kind == .voiceover ? full : full * 0.25
        let (down, up) = (MediaTime.milliseconds(250), MediaTime.milliseconds(500))
        let tail = min(item.kind == .voiceover ? MediaTime.milliseconds(40) : .milliseconds(700), range.duration.halfway(to: .zero))
        var changes = [SoundLevel(time: min(range.start, talking.first.map { $0.start - down - down } ?? range.start), level: full)]
        for talk in talking where quiet < full {
            let before = talk.start - down
            // Too soon after the last words to have come all the way back.
            if let last = changes.last, before <= last.time { changes[changes.count - 1] = SoundLevel(time: last.time, level: quiet) } else {
                changes.append(SoundLevel(time: before, level: full))
            }
            changes += [SoundLevel(time: talk.start, level: quiet), SoundLevel(time: talk.end, level: quiet), SoundLevel(time: talk.end + up, level: full)]
        }
        // The soft ending takes over from whatever level it had.
        let fade = range.end - tail
        return [SoundLevel(time: range.start, level: Self.level(at: range.start, in: changes))]
            + changes.filter { $0.time > range.start && $0.time < fade }
            + [SoundLevel(time: fade, level: Self.level(at: fade, in: changes)), SoundLevel(time: range.end, level: 0)]
    }

    static func level(at time: MediaTime, in points: [SoundLevel]) -> Double {
        guard let next = points.firstIndex(where: { $0.time >= time }) else { return points.last?.level ?? 0 }
        guard next > 0 else { return points[0].level }
        let (a, b) = (points[next - 1], points[next])
        let share = (time - a.time).seconds / max((b.time - a.time).seconds, 0.000_1)
        return a.level + (b.level - a.level) * share
    }
}
