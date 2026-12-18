import Foundation
import TrimCore

/// Everything needed to show or save one cut. The player and the export are both built from this value.
public struct RenderPlan: Hashable, Sendable {
    public struct Piece: Hashable, Sendable {
        public let url: URL
        public let source: MediaRange
        public let start: MediaTime
        public let zoom: Zoom?
    }

    public let pieces: [Piece]
    public let captions: [CaptionLine]
    public let captionStyle: CaptionStyle
    public let captionPlacement: CaptionPlacement
    public let shape: OutputShape

    public var duration: MediaTime { pieces.last.map { $0.start + $0.source.duration } ?? .zero }

    /// The cut as it stands.
    public init(project: ProjectDocument, originals: (SourceAsset) -> URL) {
        self.init(state: project.state, material: project.material, originals: originals)
    }

    /// Any cut of this footage, including a suggestion nobody has accepted yet.
    public init(state: EditState, material: SourceMaterial, originals: (SourceAsset) -> URL) {
        let timeline = state.timeline(in: material)
        var pieces: [Piece] = []
        for clip in timeline.clips {
            guard let asset = material.asset(clip.assetID) else { continue }
            let (url, zoom) = (originals(asset), state.edits[clip.segmentID]?.zoom)
            // Footage that simply carries on stays in one piece, so there is no needless join to hear.
            if let last = pieces.last, last.url == url, last.zoom == zoom, last.source.end == clip.source.start {
                pieces[pieces.count - 1] = Piece(url: url, source: MediaRange(start: last.source.start, end: clip.source.end),
                                                 start: last.start, zoom: zoom)
            } else {
                pieces.append(Piece(url: url, source: clip.source, start: clip.start, zoom: zoom))
            }
        }
        self.init(pieces: pieces, captions: CaptionBuilder.lines(for: timeline, material: material, settings: state.captions), captionStyle: state.captions.style,
                  captionPlacement: state.captions.placement, shape: state.shape)
    }

    /// The untouched footage, one clip after another, in the same shape as the cut.
    public static func original(of project: ProjectDocument, originals: (SourceAsset) -> URL) -> RenderPlan {
        var cursor = MediaTime.zero
        let pieces = project.material.assets.filter { $0.origin != .pickup }.map { asset -> Piece in
            defer { cursor += asset.duration }
            return Piece(url: originals(asset), source: MediaRange(start: .zero, end: asset.duration), start: cursor, zoom: nil)
        }
        return RenderPlan(pieces: pieces, captions: [], captionStyle: .classic, captionPlacement: .bottom,
                          shape: project.state.shape)
    }

    /// Plain stretches of footage, one after another.
    public init(clips: [(url: URL, range: MediaRange)], shape: OutputShape) {
        var cursor = MediaTime.zero
        let pieces = clips.map { clip -> Piece in
            defer { cursor += clip.range.duration }
            return Piece(url: clip.url, source: clip.range, start: cursor, zoom: nil)
        }
        self.init(pieces: pieces, captions: [], captionStyle: .classic, captionPlacement: .bottom, shape: shape)
    }

    init(pieces: [Piece], captions: [CaptionLine], captionStyle: CaptionStyle, captionPlacement: CaptionPlacement,
         shape: OutputShape) {
        self.pieces = pieces
        self.captions = captions
        self.captionStyle = captionStyle
        self.captionPlacement = captionPlacement
        self.shape = shape
    }
}
