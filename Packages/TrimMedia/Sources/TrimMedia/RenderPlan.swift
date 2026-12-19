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

    public let pieces: [Piece]
    public let captions: [CaptionLine]
    public let captionStyle: CaptionStyle
    public let captionPlacement: CaptionPlacement
    public let shape: OutputShape
    public let texts: [Placed<TextOverlay>]
    /// In order, and never two at once.
    public let cutaways: [Cutaway]
    public let sound: SoundSettings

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
            // Footage that simply carries on stays in one piece, so there is no needless join to hear.
            if let last = pieces.last, last.url == url, last.zoom == zoom, last.speed == speed, last.source.end == clip.source.start {
                pieces[pieces.count - 1] = Piece(url: url, source: MediaRange(start: last.source.start, end: clip.source.end),
                                                 start: last.start, zoom: zoom, speed: speed)
            } else {
                pieces.append(Piece(url: url, source: clip.source, start: clip.start, zoom: zoom, speed: speed))
            }
        }
        self.init(pieces: pieces, captions: CaptionBuilder.lines(for: timeline, material: material, settings: state.captions), captionStyle: state.captions.style,
                  captionPlacement: state.captions.placement, shape: state.shape, texts: state.placedTexts(in: material),
                  cutaways: Self.cutaways(state.placedInserts(in: material), order: state.inserts ?? [], inserts), sound: state.sound ?? .asFilmed)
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
                          shape: project.state.shape)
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
         shape: OutputShape, texts: [Placed<TextOverlay>] = [], cutaways: [Cutaway] = [], sound: SoundSettings = .asFilmed) {
        self.texts = texts
        self.cutaways = cutaways
        self.sound = sound
        self.pieces = pieces
        self.captions = captions
        self.captionStyle = captionStyle
        self.captionPlacement = captionPlacement
        self.shape = shape
    }
}
