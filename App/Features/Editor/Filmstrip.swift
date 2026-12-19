import SwiftUI
import TrimCore

/// The cut as frames. Drag to scrub, pinch to zoom in, tap a part to pick it up, then drag its ends.
struct Filmstrip: View {
    let editor: EditorModel
    @State private var width: CGFloat = 0
    @State private var scale: CGFloat = 1
    @State private var pinchedFrom: CGFloat?
    @State private var grabbedAt: Double?
    @State private var frames: [String: CGImage] = [:]
    @State private var dragged: MediaRange?
    /// Zoomed in by itself to make a short part big enough to hold.
    @State private var zoomedForPart = false

    fileprivate static let height: CGFloat = 54
    private static let frameWidth: CGFloat = 30.4

    struct Piece: Hashable {
        let url: URL
        let source: MediaRange
        let start: Double
        /// How long it lasts on screen.
        let length: Double
        /// Left out of the cut. Only shown while comparing.
        let isCut: Bool
    }

    var body: some View {
        let pieces = editor.stripPieces
        Sliding(player: editor.player, width: width, scale: scale) {
            ZStack(alignment: .leading) {
                ForEach(Array(pieces.enumerated()), id: \.offset) { _, piece in group(piece) }
                if !editor.isComparing { extras }
                if let part = editor.part { frame(around: part) }
            }
            .frame(width: width * scale, height: Self.height, alignment: .leading)
        }
        .frame(maxWidth: .infinity, minHeight: 66, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .contentShape(Rectangle())
        .gesture(drag)
        .simultaneousGesture(pinch)
        .onChange(of: editor.part) { makeRoom() }
        .task(id: LoadKey(pieces: pieces, width: width, scale: (scale * 2).rounded() / 2)) { await load(pieces) }
        .accessibilityElement(children: .ignore)
        .accessibilityIdentifier("filmstrip")
        .accessibilityLabel("Position in the video")
        .accessibilityValue("\(TimeText.clock(editor.player.time)) of \(TimeText.clock(editor.player.duration))")
        .accessibilityAction(named: "Pick up this part") { editor.pick(editor.part(at: editor.player.time)) }
        .accessibilityAdjustableAction { editor.player.scrub(to: editor.player.time + ($0 == .increment ? 0.5 : -0.5)) }
    }

    private struct LoadKey: Hashable { let pieces: [Piece]; let width: CGFloat; let scale: CGFloat }

    // MARK: The part that's picked up

    private func x(_ seconds: Double) -> CGFloat { editor.player.duration > 0 ? width * scale * CGFloat(seconds / editor.player.duration) : 0 }

    private static let grip: CGFloat = 15

    private func frame(around part: CutPart) -> some View {
        let (source, speed) = (part.clip.source, Double(part.clip.speed ?? 100) / 100)
        let now = dragged ?? source
        let left = x(part.start.seconds + (now.start - source.start).seconds / speed)
        let right = x(part.clip.end.seconds + (now.end - source.end).seconds / speed)
        // Grips sit outside the part, so even a very short one can be held at both ends.
        let start = max(left - Self.grip, 0)
        let end = min(right, width * scale - Self.grip)
        return ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Palette.apricot, lineWidth: 3)
                .background(Palette.apricot.opacity(0.12)).frame(width: max(right - left, 4), height: Self.height).offset(x: left)
            if dragged != nil {
                Text("\(((now.end - now.start).seconds / speed).formatted(.number.precision(.fractionLength(1)))) s").trimType(.captionBold).monospacedDigit()
                    .foregroundStyle(.white).padding(.horizontal, 6).background(.black.opacity(0.6), in: .capsule).fixedSize()
                    .frame(width: max(right - left, 4)).offset(x: left)
            }
            handle(part, isStart: true).offset(x: start - 14)
            handle(part, isStart: false).offset(x: end - 14)
        }
        .frame(width: width * scale, height: Self.height, alignment: .leading)
    }

    private func handle(_ part: CutPart, isStart: Bool) -> some View {
        UnevenRoundedRectangle(topLeadingRadius: isStart ? 7 : 0, bottomLeadingRadius: isStart ? 7 : 0, bottomTrailingRadius: isStart ? 0 : 7,
                               topTrailingRadius: isStart ? 0 : 7, style: .continuous)
            .fill(Palette.apricot).frame(width: Self.grip, height: Self.height)
            .overlay { Capsule().fill(Palette.ink.opacity(0.7)).frame(width: 3, height: 18) }
            .frame(width: Self.grip + 28, height: 66).contentShape(Rectangle())
            .highPriorityGesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .global)
                    .onChanged { touch in
                        guard width > 0 else { return }
                        let source = part.clip.source
                        let moved = Double(touch.translation.width / (width * scale)) * editor.player.duration * Double(part.clip.speed ?? 100) / 100
                        let edge = (isStart ? source.start : source.end).seconds + moved
                        if dragged == nil { editor.player.pause() }
                        dragged = editor.state.dragging(part.clip, isStart: isStart, to: MediaTime(rounding: max(0, edge)), in: editor.material)
                    }
                    .onEnded { _ in
                        if let dragged { editor.reshape(part, to: dragged, isStart: isStart) }
                        dragged = nil
                    }
            )
    }

    private func makeRoom() {
        guard let part = editor.part else {
            if zoomedForPart { withAnimation(.trimQuick) { scale = 1 } }
            zoomedForPart = false
            return
        }
        let length = x((part.clip.end - part.start).seconds) / scale
        guard length > 0, length * scale < 80 else { return }
        if scale <= 1.01 { zoomedForPart = true }
        withAnimation(.trimQuick) { scale = min(80 / length, 16) }
    }

    /// Thin lines that show where text and extra clips are.
    private var extras: some View {
        let (state, material) = (editor.state, editor.material)
        return ZStack(alignment: .leading) {
            ForEach(state.placedInserts(in: material), id: \.item.id) { line($0.range, Palette.brightMint).offset(y: -24) }
            ForEach(state.placedTexts(in: material), id: \.item.id) { line($0.range, Palette.apricot).offset(y: 24) }
        }
        .allowsHitTesting(false)
    }

    private func line(_ range: MediaRange, _ colour: Color) -> some View {
        Capsule().fill(colour).frame(width: max(x(range.duration.seconds) - 5, 4), height: 4).shadow(color: .black.opacity(0.7), radius: 1.5).offset(x: x(range.start.seconds))
    }

    // MARK: Drawing

    private func length(_ piece: Piece) -> CGFloat {
        guard editor.player.duration > 0 else { return 0 }
        return width * scale * CGFloat(piece.length / editor.player.duration)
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
                editor.player.scrub(to: tapped)
                guard !editor.isComparing, let part = editor.part(at: tapped), part != editor.part else { return }
                Feedback.send(.choice)
                editor.pick(part)
            }
    }

    private var pinch: some Gesture {
        MagnifyGesture()
            .onChanged { touch in
                let start = pinchedFrom ?? scale
                pinchedFrom = start
                zoomedForPart = false
                scale = min(max(start * touch.magnification, 1), 16)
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
                url(clip.assetID).map { Filmstrip.Piece(url: $0, source: clip.source, start: clip.start.seconds, length: clip.duration.seconds, isCut: false) }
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
                Filmstrip.Piece(url: app.original(asset), source: range, start: cursor + range.start.seconds, length: range.duration.seconds, isCut: isCut)
            }
        }
    }
}
