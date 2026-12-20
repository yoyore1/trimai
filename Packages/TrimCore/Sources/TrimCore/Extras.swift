import Foundation

/// An instant of the original footage. What is pinned to one stays with those words when the cut around it changes.
public struct SourcePoint: Hashable, Codable, Sendable {
    public let asset: AssetID
    public let time: MediaTime

    public init(asset: AssetID, time: MediaTime) {
        self.asset = asset
        self.time = time
    }
}

/// How the voice sounds in the finished video. The recording itself never changes.
public struct SoundSettings: Hashable, Codable, Sendable {
    public static let volumes = 0...200
    /// Less background noise, and an even volume.
    public var isClean: Bool
    /// A percentage of how loud it would be anyway.
    public var volume: Int

    public static let asFilmed = SoundSettings()
    public init(isClean: Bool = false, volume: Int = 100) {
        self.isClean = isClean
        self.volume = volume
    }
}

public enum Speed {
    /// Whole percentages with small fractions, so times stay exact however many are added up.
    public static let choices = [50, 75, 100, 110, 125, 150, 200]
}

public enum TextTag {}
public enum InsertTag {}
public typealias TextID = EntityID<TextTag>
public typealias InsertID = EntityID<InsertTag>

/// Words the creator puts on the picture, such as a title or an offer.
public struct TextOverlay: Hashable, Codable, Sendable, Identifiable {
    public enum Look: String, Codable, Sendable, CaseIterable { case plain, card, accent }
    public enum Place: String, Codable, Sendable, CaseIterable { case top, middle, bottom }
    public enum Size: String, Codable, Sendable, CaseIterable { case small, medium, large }
    public static let longest = 90
    /// How far words can be pinched, in percent of their usual size.
    public static let scales = 40...300

    public let id: TextID
    public var text: String
    public var look: Look
    public var place: Place
    public var size: Size
    public var at: SourcePoint
    public var length: MediaTime
    /// Up from the first moment to the last, however the cut changes. Nil goes by `at` and `length`.
    public var isWhole: Bool?
    /// Where it was dragged to. Nil is the usual spot for its place.
    public var spot: Spot?
    /// What it was pinched to, in percent of its size. Nil is 100.
    public var scale: Int?
    /// Nil is the app's own font, and a colour that fits the box.
    public var font: WordFont?
    public var colour: Int?

    public init(id: TextID = .unique(), text: String, look: Look = .card, place: Place = .top, size: Size = .medium, at: SourcePoint,
                length: MediaTime = .seconds(3), spot: Spot? = nil, scale: Int? = nil) {
        self.spot = spot
        self.scale = scale
        self.id = id
        self.text = text
        self.look = look
        self.place = place
        self.size = size
        self.at = at
        self.length = length
    }
}

/// A clip or a photo shown while the voice carries on underneath.
public struct Insert: Hashable, Codable, Sendable, Identifiable {
    public struct File: Hashable, Codable, Sendable {
        /// The name of the untouched copy in the app's own storage.
        public let name: String
        /// Nil for a photo, which can stay up for any length.
        public let duration: MediaTime?

        public init(name: String, duration: MediaTime?) {
            self.name = name
            self.duration = duration
        }
    }

    public let id: InsertID
    public let file: File
    /// Where in the inserted clip it starts.
    public var from: MediaTime
    public var at: SourcePoint
    public var length: MediaTime
    /// From the first moment to the last, or for as long as the clip is. Nil goes by `at` and `length`.
    public var isWhole: Bool?
    /// Nil covers the whole picture.
    public var onTop: OnTop?

    public init(id: InsertID = .unique(), file: File, from: MediaTime = .zero, at: SourcePoint, length: MediaTime, onTop: OnTop? = nil) {
        self.onTop = onTop
        self.id = id
        self.file = file
        self.from = from
        self.at = at
        self.length = length
    }
}

extension TextOverlay {
    /// The same words again at the same time, a little lower than they are now so both can be seen.
    public func duplicate(from middle: Spot) -> TextOverlay {
        var copy = TextOverlay(text: text, look: look, place: place, size: size, at: at, length: length, spot: middle.beside, scale: scale)
        (copy.font, copy.colour, copy.isWhole) = (font, colour, isWhole)
        return copy
    }

    /// The same words for the whole video.
    public func throughout() -> TextOverlay {
        var copy = self
        copy.isWhole = true
        return copy
    }
}

extension Insert {
    public func duplicate() -> Insert {
        var place = onTop
        if let centre = place?.centre { place?.centre = centre.beside }
        var copy = Insert(file: file, from: from, at: at, length: length, onTop: place)
        copy.isWhole = isWhole
        return copy
    }

    /// The same picture for the whole video. A clip starts early enough in its file to last, if it can.
    public func throughout(_ video: MediaTime) -> Insert {
        var copy = self
        copy.isWhole = true
        if let all = file.duration {
            copy.from = max(.zero, min(from, all - video))
            copy.length = min(all - copy.from, EditState.overlayLengths.upperBound)
        }
        return copy
    }
}

/// Something pinned to the footage, and when it's seen in the finished cut.
public struct Placed<Item: Hashable & Sendable>: Hashable, Sendable {
    public let item: Item
    public let range: MediaRange
}

extension EditState {
    public static let overlayLengths = MediaTime.milliseconds(300)...MediaTime.seconds(3600)

    /// The texts seen in this cut, in order. One whose words were cut is left out, and comes back with them.
    public func placedTexts(in material: SourceMaterial) -> [Placed<TextOverlay>] {
        place(texts ?? [], in: material, at: { $0.isWhole == true ? nil : $0.at }, length: { $0.isWhole == true ? Self.overlayLengths.upperBound : $0.length })
    }

    public func placedInserts(in material: SourceMaterial) -> [Placed<Insert>] {
        place(inserts ?? [], in: material, at: { $0.isWhole == true ? nil : $0.at },
              length: { $0.isWhole == true && $0.file.duration == nil ? Self.overlayLengths.upperBound : $0.length })
    }

    /// No point starts with the video.
    private func place<Item: Hashable & Sendable>(_ items: [Item], in material: SourceMaterial, at point: (Item) -> SourcePoint?,
                                                  length: (Item) -> MediaTime) -> [Placed<Item>] {
        guard !items.isEmpty else { return [] }
        let timeline = timeline(in: material)
        return items.compactMap { item in
            let found = point(item).map { timeline.time(of: $0, in: material) } ?? .zero
            guard let start = found, start < timeline.duration else { return nil }
            return Placed(item: item, range: MediaRange(start: start, end: min(start + length(item), timeline.duration)))
        }
        .sorted { $0.range.start < $1.range.start }
    }

    func validateExtras(in material: SourceMaterial) throws {
        func check(_ at: SourcePoint, _ length: MediaTime) throws {
            guard let asset = material.asset(at.asset), at.time >= .zero, at.time <= asset.duration else { throw EditError.outOfBounds("place") }
            guard Self.overlayLengths.contains(length) else { throw EditError.outOfBounds("length") }
        }
        guard Set((texts ?? []).map(\.id)).count == (texts ?? []).count, Set((inserts ?? []).map(\.id)).count == (inserts ?? []).count else {
            throw EditError.invalidProject("Something was added twice")
        }
        for text in texts ?? [] {
            try check(text.at, text.length)
            guard !text.text.isEmpty, text.text.count <= TextOverlay.longest else { throw EditError.outOfBounds("text") }
            if let spot = text.spot, !spot.isValid { throw EditError.outOfBounds("place") }
            if let scale = text.scale, !TextOverlay.scales.contains(scale) { throw EditError.outOfBounds("size") }
            if let colour = text.colour, !WordColour.limits.contains(colour) { throw EditError.outOfBounds("color") }
        }
        for insert in inserts ?? [] {
            try check(insert.at, insert.length)
            guard insert.from >= .zero, insert.onTop?.isValid ?? true else { throw EditError.outOfBounds("clip") }
            if let whole = insert.file.duration, insert.from + insert.length > whole { throw EditError.outOfBounds("clip") }
        }
        if let speed, !Speed.choices.contains(speed) { throw EditError.outOfBounds("speed") }
        guard Set((sounds ?? []).map(\.id)).count == (sounds ?? []).count else { throw EditError.invalidProject("A sound was added twice") }
        for sound in sounds ?? [] {
            if let at = sound.at {
                guard let asset = material.asset(at.asset), at.time >= .zero, at.time <= asset.duration else { throw EditError.outOfBounds("place") }
            }
            guard let whole = sound.file.duration, sound.from >= .zero, sound.length >= Self.shortestSound, sound.from + sound.length <= whole,
                  AddedSound.volumes.contains(sound.volume) else { throw EditError.outOfBounds("sound") }
        }
        if let framing, !framing.isValid { throw EditError.outOfBounds("framing") }
        if let light, !light.isValid { throw EditError.outOfBounds("light") }
        try validateHooks(in: material)
        if let sound, !SoundSettings.volumes.contains(sound.volume) { throw EditError.outOfBounds("volume") }
    }
}

extension Timeline {
    /// When a moment of the original is seen. If it was trimmed off, the nearest part of the same moment that's still there.
    public func time(of point: SourcePoint, in material: SourceMaterial) -> MediaTime? {
        if let exact = timelineTime(forSource: point.time, in: point.asset) { return exact }
        guard let owner = material.segments.last(where: { $0.assetID == point.asset && $0.range.start <= point.time }) else { return nil }
        let pieces = clips(for: owner.id)
        if let next = pieces.first(where: { $0.source.start >= point.time }) ?? pieces.last { return next.start }
        // A pause comes and goes with the pace. What follows it is close enough.
        guard owner.kind == .silence else { return nil }
        return clips.first { $0.assetID == point.asset && $0.source.start == owner.range.end }?.start
    }
}

// MARK: Splitting

/// A moment divided in two. The first part keeps its name, and everything that works on moments works on both.
public struct Split: Hashable, Codable, Sendable {
    public let segment: SegmentID
    public let at: MediaTime

    /// The same split always gives the same name, so a suggestion can use it before it exists.
    public var second: SegmentID { SegmentID("\(segment)~\(Int64((at.seconds * 1000).rounded()))") }
}

extension SourceSegment {
    /// The closest place to split without cutting a word in half. Nil when there is none.
    public func splitPoint(near time: MediaTime) -> MediaTime? {
        guard kind != .silence else { return nil }
        let edge = MediaTime.milliseconds(150)
        guard !words.isEmpty else { return time - range.start >= edge && range.end - time >= edge ? time : nil }
        let gaps = zip(words, words.dropFirst()).map { $0.range.end.halfway(to: $1.range.start) }
        return gaps.min { abs(($0 - time).seconds) < abs(($1 - time).seconds) }
    }

    /// Moves an edge out of the middle of a word, to whichever side is closer, with a little air around the word.
    public func offWords(_ time: MediaTime, isStart: Bool) -> MediaTime {
        guard let index = words.firstIndex(where: { $0.range.start < time && time < $0.range.end }) else { return min(max(time, range.start), range.end) }
        let word = words[index].range
        let before = index > 0 ? words[index - 1].range.end : range.start
        let after = index + 1 < words.count ? words[index + 1].range.start : range.end
        let air = MediaTime.milliseconds(60)
        return time - word.start < word.end - time ? max(word.start - air, before.halfway(to: word.start)) : min(word.end + air, word.end.halfway(to: after))
    }
}

extension SourceMaterial {
    func splitting(_ split: Split) throws -> SourceMaterial {
        guard let index = segments.firstIndex(where: { $0.id == split.segment }) else { throw EditError.unknownSegment(split.segment) }
        let whole = segments[index]
        guard whole.kind != .silence, split.at > whole.range.start, split.at < whole.range.end, segment(split.second) == nil else {
            throw EditError.invalidRange(split.segment)
        }
        if let word = whole.words.first(where: { $0.range.start < split.at && split.at < $0.range.end }) { throw EditError.cutsThroughWord(word.id) }
        func part(_ id: SegmentID, _ range: MediaRange, _ owner: SegmentID?) -> SourceSegment {
            let words = whole.words.filter { range.contains($0.range) }
            return SourceSegment(id: id, assetID: whole.assetID, range: range, kind: whole.kind, title: words.isEmpty ? whole.title : Self.title(words),
                                 words: words, attachedTo: owner)
        }
        var all = segments
        // The rest of a take still comes and goes with that take.
        all[index] = part(whole.id, MediaRange(start: whole.range.start, end: split.at), whole.attachedTo)
        all.insert(part(split.second, MediaRange(start: split.at, end: whole.range.end), takeGroup(containing: whole.id) == nil ? whole.attachedTo : whole.id),
                   at: index + 1)
        return try SourceMaterial(assets: assets, segments: all, takeGroups: takeGroups)
    }

    func splitting(_ splits: [Split]?) throws -> SourceMaterial { try (splits ?? []).reduce(self) { try $0.splitting($1) } }

    static func title(_ words: [Word]) -> String { words.prefix(6).map(\.text).joined(separator: " ") + (words.count > 6 ? "…" : "") }
}

extension MediaTime {
    public func halfway(to other: MediaTime) -> MediaTime {
        let sum = self + other
        return MediaTime(value: sum.value, timescale: sum.timescale * 2)
    }

    /// How long this much footage lasts at a speed, and the other way round.
    func atSpeed(_ percent: Int) -> MediaTime { percent == 100 ? self : MediaTime(value: value * 100, timescale: timescale * Int64(percent)) }
    func footage(atSpeed percent: Int) -> MediaTime { percent == 100 ? self : MediaTime(value: value * Int64(percent), timescale: timescale * 100) }
}
