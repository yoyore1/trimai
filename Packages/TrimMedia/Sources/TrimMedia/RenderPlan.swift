import Foundation
import TrimCore

/// Everything needed to show or save one cut. The player and the export are both built from this value.
public struct RenderPlan: Hashable, Sendable {
    public struct Piece: Hashable, Sendable {
        public let url: URL
        public let source: MediaRange
        public let start: MediaTime
        public let zoom: Zoom?
        /// A percentage.
        public let speed: Int
        public var light: Light = .asFilmed

        public var duration: MediaTime { speed == 100 ? source.duration : MediaTime(value: source.duration.value * 100, timescale: source.duration.timescale * Int64(speed)) }
        public var end: MediaTime { start + duration }
    }

    /// A clip or photo that covers the picture while the voice carries on.
    public struct Cutaway: Hashable, Sendable {
        public let url: URL
        /// Where the clip starts. Nil for a photo.
        public let from: MediaTime?
        public let range: MediaRange
    }

    /// A photo or clip that sits on the picture, with the video still showing around it.
    public struct Overlay: Hashable, Sendable {
        public let id: InsertID
        public let url: URL
        public let from: MediaTime?
        public let range: MediaRange
        public let place: OnTop
    }

    /// A voiceover or music, and how loud it is from moment to moment.
    public struct Sound: Hashable, Sendable {
        public let url: URL
        public let from: MediaTime
        public let range: MediaRange
        public let levels: [SoundLevel]
    }

    public private(set) var pieces: [Piece]
    public let captions: [CaptionLine]
    public let captionStyle: CaptionStyle
    public let captionPlacement: CaptionPlacement
    public private(set) var captionSpot: Spot?
    public private(set) var captionScale: Int?
    public private(set) var captionFont: WordFont?
    public private(set) var captionColour = WordColour.white
    public let shape: OutputShape
    public let texts: [Placed<TextOverlay>]
    /// In order, and never two at once.
    public let cutaways: [Cutaway]
    /// In the order they were added. A later one is in front.
    public let overlays: [Overlay]
    public let sound: SoundSettings
    public let sounds: [Sound]
    public let framing: Framing
    /// The footage that decides how big the video is. A line or hook filmed later fits into it and never changes it.
    public private(set) var lead: URL?

    public var duration: MediaTime { pieces.last?.end ?? .zero }

    /// The cut as it stands.
    public init(project: ProjectDocument, originals: (SourceAsset) -> URL, inserts: (Insert.File) -> URL = Self.nowhere) {
        self.init(state: project.state, material: project.material, originals: originals, inserts: inserts)
    }

    /// Any cut of this footage, including a suggestion nobody has accepted yet.
    public init(state: EditState, material: SourceMaterial, originals: (SourceAsset) -> URL, inserts: (Insert.File) -> URL = Self.nowhere) {
        let timeline = state.timeline(in: material)
        var pieces: [Piece] = []
        for clip in timeline.clips {
            guard let asset = material.asset(clip.assetID) else { continue }
            let (url, zoom, speed) = (originals(asset), state.edits[clip.segmentID]?.zoom, clip.speed ?? 100)
            let light = state.edits[clip.segmentID]?.light ?? state.light ?? .asFilmed
            // Footage that simply carries on stays in one piece, so there is no needless join to hear.
            if let last = pieces.last, last.url == url, last.zoom == zoom, last.speed == speed, last.light == light, last.source.end == clip.source.start {
                pieces[pieces.count - 1] = Piece(url: url, source: MediaRange(start: last.source.start, end: clip.source.end),
                                                 start: last.start, zoom: zoom, speed: speed, light: light)
            } else {
                pieces.append(Piece(url: url, source: clip.source, start: clip.start, zoom: zoom, speed: speed, light: light))
            }
        }
        let inserted = state.placedInserts(in: material)
        let overlays = (state.inserts ?? []).compactMap { insert -> Overlay? in
            guard let place = insert.onTop, let placed = inserted.first(where: { $0.item.id == insert.id }) else { return nil }
            return Overlay(id: insert.id, url: inserts(insert.file), from: insert.file.duration == nil ? nil : insert.from, range: placed.range, place: place)
        }
        let talking = state.sounds == nil ? [] : state.talking(in: material)
        let sounds = state.placedSounds(in: material).flatMap { placed in
            placed.parts(talking: talking).map { Sound(url: inserts(placed.item.file), from: $0.from, range: $0.range, levels: $0.levels) }
        }
        self.init(pieces: pieces, captions: CaptionBuilder.lines(for: timeline, material: material, settings: state.captions), captionStyle: state.captions.style,
                  captionPlacement: state.captions.placement, shape: state.shape, texts: state.placedTexts(in: material),
                  cutaways: Self.cutaways(inserted, order: (state.inserts ?? []).filter { $0.onTop == nil }, inserts), overlays: overlays,
                  sound: state.sound ?? .asFilmed, sounds: sounds, framing: state.framing ?? Framing())
        (captionSpot, captionScale) = (state.captions.spot, state.captions.scale)
        (captionFont, captionColour) = (state.captions.font, state.captions.letters)
        let first = timeline.clips.lazy.compactMap { material.asset($0.assetID) }.first { $0.origin != .pickup }
        lead = first.map(originals)
    }

    /// For cuts without inserted clips. A cut that has one anyway says the file is missing instead of leaving it out quietly.
    public static func nowhere(_ file: Insert.File) -> URL { URL(filePath: "/nowhere/\(file.name)") }

    /// Where two overlap, the one added last is seen.
    private static func cutaways(_ placed: [Placed<Insert>], order: [Insert], _ url: (Insert.File) -> URL) -> [Cutaway] {
        var (taken, result): ([MediaRange], [Cutaway]) = ([], [])
        for insert in order.reversed() {
            guard let place = placed.first(where: { $0.item.id == insert.id }) else { continue }
            for free in place.range.removing(taken) {
                result.append(Cutaway(url: url(insert.file), from: insert.file.duration == nil ? nil : insert.from + (free.start - place.range.start), range: free))
            }
            taken.append(place.range)
        }
        return result.sorted { $0.range.start < $1.range.start }
    }

    /// The untouched footage, one clip after another, in the same shape as the cut.
    public static func original(of project: ProjectDocument, originals: (SourceAsset) -> URL) -> RenderPlan {
        var cursor = MediaTime.zero
        let pieces = project.material.assets.filter { $0.origin != .pickup }.map { asset -> Piece in
            defer { cursor += asset.duration }
            return Piece(url: originals(asset), source: MediaRange(start: .zero, end: asset.duration), start: cursor, zoom: nil, speed: 100)
        }
        return RenderPlan(pieces: pieces, captions: [], captionStyle: .classic, captionPlacement: .bottom,
                          shape: project.state.shape, framing: project.state.framing ?? Framing())
    }

    /// Plain stretches of footage, one after another.
    public init(clips: [(url: URL, range: MediaRange)], shape: OutputShape) {
        var cursor = MediaTime.zero
        let pieces = clips.map { clip -> Piece in
            defer { cursor += clip.range.duration }
            return Piece(url: clip.url, source: clip.range, start: cursor, zoom: nil, speed: 100)
        }
        self.init(pieces: pieces, captions: [], captionStyle: .classic, captionPlacement: .bottom, shape: shape)
    }

    init(pieces: [Piece], captions: [CaptionLine], captionStyle: CaptionStyle, captionPlacement: CaptionPlacement,
         shape: OutputShape, texts: [Placed<TextOverlay>] = [], cutaways: [Cutaway] = [], overlays: [Overlay] = [], sound: SoundSettings = .asFilmed,
         sounds: [Sound] = [], framing: Framing = Framing()) {
        self.overlays = overlays
        self.sounds = sounds
        self.framing = framing
        self.texts = texts
        self.cutaways = cutaways
        self.sound = sound
        self.pieces = pieces
        self.captions = captions
        self.captionStyle = captionStyle
        self.captionPlacement = captionPlacement
        self.shape = shape
    }

    /// The same cut with the light it was filmed in, to compare.
    public var withoutLight: RenderPlan {
        var plan = self
        for index in plan.pieces.indices { plan.pieces[index].light = .asFilmed }
        return plan
    }

    /// True when only the look differs: light, zoom, words on the picture, and where things sit. The picture can then change at once,
    /// without putting the video together again.
    func hasSameFootage(as other: RenderPlan) -> Bool {
        lead == other.lead && shape == other.shape && sound == other.sound && sounds == other.sounds && cutaways == other.cutaways
            && pieces.count == other.pieces.count && overlays.count == other.overlays.count
            && zip(pieces, other.pieces).allSatisfy { $0.url == $1.url && $0.source == $1.source && $0.start == $1.start && $0.speed == $1.speed }
            && overlays.allSatisfy { overlay in other.overlays.contains { $0.id == overlay.id && $0.url == overlay.url && $0.from == overlay.from && $0.range == overlay.range } }
    }
}
