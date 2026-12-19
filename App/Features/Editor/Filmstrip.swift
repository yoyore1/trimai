import SwiftUI
import TrimCore

/// The cut as frames. Drag to scrub, pinch to zoom in, tap where two parts meet to hear the join.
struct Filmstrip: View {
    let editor: EditorModel
    @State private var width: CGFloat = 0
    @State private var scale: CGFloat = 1
    @State private var pinchedFrom: CGFloat?
    @State private var grabbedAt: Double?
    @State private var frames: [String: CGImage] = [:]

    fileprivate static let height: CGFloat = 54
    private static let frameWidth: CGFloat = 30.4

    struct Piece: Hashable {
        let url: URL
        let source: MediaRange
        let start: Double
        /// Left out of the cut. Only shown while comparing.
        let isCut: Bool
    }

    var body: some View {
        let pieces = editor.stripPieces
        Sliding(player: editor.player, width: width, scale: scale) {
            ZStack(alignment: .leading) {
                ForEach(Array(pieces.enumerated()), id: \.offset) { _, piece in group(piece) }
            }
            .frame(width: width * scale, height: Self.height, alignment: .leading)
        }
        .frame(maxWidth: .infinity, minHeight: 66, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .contentShape(Rectangle())
        .gesture(drag)
        .simultaneousGesture(pinch)
        .task(id: LoadKey(pieces: pieces, width: width, scale: (scale * 2).rounded() / 2)) { await load(pieces) }
        .accessibilityElement(children: .ignore)
        .accessibilityIdentifier("filmstrip")
        .accessibilityLabel("Position in the video")
        .accessibilityValue("\(TimeText.clock(editor.player.time)) of \(TimeText.clock(editor.player.duration))")
        .accessibilityAdjustableAction { editor.player.scrub(to: editor.player.time + ($0 == .increment ? 0.5 : -0.5)) }
    }

    private struct LoadKey: Hashable { let pieces: [Piece]; let width: CGFloat; let scale: CGFloat }

    // MARK: Drawing

    private func length(_ piece: Piece) -> CGFloat {
        guard editor.player.duration > 0 else { return 0 }
        return width * scale * CGFloat(piece.source.duration.seconds / editor.player.duration)
    }

    private func group(_ piece: Piece) -> some View {
        let length = length(piece)
        let corner = max(length - 3, 2)
        let whole = editor.player.duration
        return HStack(spacing: 0) {
            ForEach(times(piece, length), id: \.self) { time in
                Group {
                    if let image = frames[Self.key(piece.url, time)] { Image(decorative: image, scale: 1).resizable().scaledToFill() } else { Color.white.opacity(0.1) }
                }
                .frame(width: Self.frameWidth, height: Self.height).clipped()
            }
        }
        .frame(width: corner, height: Self.height, alignment: .leading)
        .overlay { if piece.isCut { Color(hex: 0x18191D).opacity(0.66) } }
        .clipShape(.rect(cornerRadius: min(7, corner / 2), style: .continuous))
        .offset(x: whole > 0 ? width * scale * CGFloat(piece.start / whole) : 0)
    }

    private func times(_ piece: Piece, _ length: CGFloat) -> [MediaTime] {
        guard length > 0 else { return [] }
        let count = max(1, Int((length / Self.frameWidth).rounded(.up)))
        return (0..<count).map { index in
            let share = min((CGFloat(index) + 0.5) * Self.frameWidth / length, 0.95)
            return piece.source.start + MediaTime(rounding: piece.source.duration.seconds * Double(share))
        }
    }

    private static func key(_ url: URL, _ time: MediaTime) -> String { "\(url.lastPathComponent)@\(time.seconds)" }

    private func load(_ pieces: [Piece]) async {
        guard width > 0 else { return }
        // Playback comes first. A strip that keeps changing only loads once it settles.
        try? await Task.sleep(for: .milliseconds(60))
        guard !Task.isCancelled else { return }
        for (url, group) in Dictionary(grouping: pieces, by: \.url) {
            let wanted = group.flatMap { times($0, length($0)) }.filter { frames[Self.key(url, $0)] == nil }
            guard !wanted.isEmpty else { continue }
            let found = await Thumbnails.shared.strip(url, at: wanted, height: Self.height)
            guard !Task.isCancelled else { return }
            for (time, image) in found { frames[Self.key(url, time)] = image }
        }
    }

    // MARK: Touch

    private var drag: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { touch in
                guard pinchedFrom == nil else { return }
                if grabbedAt == nil { grabbedAt = editor.player.time }
                if scale <= 1.01 {
                    editor.player.scrub(to: time(at: touch.location.x))
                } else if abs(touch.translation.width) > 3 {
                    editor.player.scrub(to: grabbedAt! - Double(touch.translation.width / (width * scale)) * editor.player.duration)
                }
            }
            .onEnded { touch in
                let wasAt = grabbedAt ?? editor.player.time
                grabbedAt = nil
                guard pinchedFrom == nil, abs(touch.translation.width) < 5, width > 0 else { return }
                let tapped = scale <= 1.01 ? time(at: touch.location.x)
                    : wasAt + Double((touch.location.x - width / 2) / (width * scale)) * editor.player.duration
                let reach = 13 / Double(width * scale) * editor.player.duration
                if !editor.isComparing, let join = editor.timeline.joins.min(by: { abs($0.time.seconds - tapped) < abs($1.time.seconds - tapped) }),
                   abs(join.time.seconds - tapped) < reach {
                    editor.audition(join)
                } else {
                    editor.player.scrub(to: tapped)
                }
            }
    }

    private var pinch: some Gesture {
        MagnifyGesture()
            .onChanged { touch in
                let start = pinchedFrom ?? scale
                pinchedFrom = start
                scale = min(max(start * touch.magnification, 1), 8)
            }
            .onEnded { _ in
                pinchedFrom = nil
                if scale < 1.15 { withAnimation(.trimQuick) { scale = 1 } }
            }
    }

    private func time(at x: CGFloat) -> Double { width > 0 ? Double(x / width) * editor.player.duration : 0 }
}

/// Keeps the fast-changing part, the playhead, apart from the frames, so playing doesn't redraw the strip.
private struct Sliding<Content: View>: View {
    let player: CutPlayer
    let width: CGFloat
    let scale: CGFloat
    @ViewBuilder let content: Content

    var body: some View {
        let share = CGFloat(player.duration > 0 ? min(max(player.time / player.duration, 0), 1) : 0)
        let isZoomed = scale > 1.01
        content
            .offset(x: isZoomed ? width / 2 - width * scale * share : 0)
            .frame(width: width, alignment: .leading)
            .clipped()
            .overlay(alignment: .leading) {
                Capsule().fill(.white).frame(width: 4, height: 66).shadow(color: .black.opacity(0.4), radius: 2)
                    .offset(x: isZoomed ? width / 2 - 2 : width * share - 2).allowsHitTesting(false)
            }
    }
}

extension EditorModel {
    var stripPieces: [Filmstrip.Piece] {
        func url(_ id: AssetID) -> URL? { material.asset(id).map(app.original) }
        guard isComparing else {
            return timeline.clips.compactMap { clip in
                url(clip.assetID).map { Filmstrip.Piece(url: $0, source: clip.source, start: clip.start.seconds, isCut: false) }
            }
        }
        // The whole original, with what was left out dimmed.
        var cursor = 0.0
        return material.assets.filter { $0.origin != .pickup }.flatMap { asset -> [Filmstrip.Piece] in
            defer { cursor += asset.duration.seconds }
            let whole = MediaRange(start: .zero, end: asset.duration)
            let kept = timeline.clips.filter { $0.assetID == asset.id }.map(\.source)
            let cut = whole.removing(kept)
            return (kept.map { ($0, false) } + cut.map { ($0, true) }).sorted { $0.0.start < $1.0.start }.map { range, isCut in
                Filmstrip.Piece(url: app.original(asset), source: range, start: cursor + range.start.seconds, isCut: isCut)
            }
        }
    }
}
