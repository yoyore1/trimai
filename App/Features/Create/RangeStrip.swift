import SwiftUI
import TrimCore

/// A strip of frames with a handle at each end, for choosing part of a clip.
struct RangeStrip: View {
    let url: URL
    let bounds: MediaRange
    @Binding var selection: MediaRange
    var minimum = 0.4
    /// Called when a finger lifts, so playback can follow without redoing work on every move.
    var onCommit: () -> Void = {}

    @State private var frames: [MediaTime: CGImage] = [:]
    @State private var width: CGFloat = 0
    @State private var dragStart: MediaRange?

    private static let height: CGFloat = 54
    private static let handle: CGFloat = 16

    var body: some View {
        ZStack(alignment: .leading) {
            HStack(spacing: 0) {
                ForEach(times, id: \.self) { time in
                    Group {
                        if let image = frames[time] { Image(decorative: image, scale: 1).resizable().scaledToFill() } else { Palette.soft }
                    }
                    .frame(width: max(width / CGFloat(max(times.count, 1)), 1), height: Self.height).clipped()
                }
            }
            Color.black.opacity(0.58).frame(width: max(x(selection.start), 0))
            Color.black.opacity(0.58).frame(width: max(width - x(selection.end), 0)).offset(x: x(selection.end))
            RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Palette.apricot, lineWidth: 3)
                .frame(width: max(x(selection.end) - x(selection.start), 6)).offset(x: x(selection.start)).allowsHitTesting(false)
            grip(isStart: true)
            grip(isStart: false)
        }
        .frame(height: Self.height).frame(maxWidth: .infinity, alignment: .leading)
        .clipShape(.rect(cornerRadius: 9, style: .continuous))
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .task(id: "\(url.lastPathComponent)\(times.count)\(bounds.start.seconds)") {
            guard !times.isEmpty else { return }
            frames = await Thumbnails.shared.strip(url, at: times, height: Self.height)
        }
        .accessibilityElement(children: .contain)
    }

    private var times: [MediaTime] {
        let count = Int((width / 32).rounded(.up))
        guard count > 0 else { return [] }
        return (0..<count).map { bounds.start + MediaTime(rounding: bounds.duration.seconds * (Double($0) + 0.5) / Double(count)) }
    }

    private func x(_ time: MediaTime) -> CGFloat {
        guard bounds.duration > .zero else { return 0 }
        return width * CGFloat((time - bounds.start).seconds / bounds.duration.seconds)
    }

    private func grip(isStart: Bool) -> some View {
        let edge = isStart ? x(selection.start) : x(selection.end) - Self.handle
        return RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Palette.apricot)
            .frame(width: Self.handle, height: Self.height)
            .overlay { Capsule().fill(Palette.ink.opacity(0.7)).frame(width: 3, height: 18) }
            .frame(width: 44).contentShape(Rectangle())
            .offset(x: edge - (44 - Self.handle) / 2)
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { drag in
                        let start = dragStart ?? selection
                        dragStart = start
                        let moved = Double(drag.translation.width / max(width, 1)) * bounds.duration.seconds
                        move(isStart: isStart, to: (isStart ? start.start : start.end).seconds + moved)
                    }
                    .onEnded { _ in
                        dragStart = nil
                        onCommit()
                    }
            )
            .accessibilityElement()
            .accessibilityLabel(isStart ? "Start" : "End")
            .accessibilityValue(TimeText.clock(((isStart ? selection.start : selection.end) - bounds.start).seconds))
            .accessibilityAdjustableAction { direction in
                let step = direction == .increment ? 0.2 : -0.2
                move(isStart: isStart, to: (isStart ? selection.start : selection.end).seconds + step)
                onCommit()
            }
    }

    private func move(isStart: Bool, to seconds: Double) {
        let (low, high) = (bounds.start.seconds, bounds.end.seconds)
        if isStart {
            let time = min(max(seconds, low), max(selection.end.seconds - minimum, low))
            selection = MediaRange(start: time <= low ? bounds.start : MediaTime(rounding: time), end: selection.end)
        } else {
            let time = max(min(seconds, high), min(selection.start.seconds + minimum, high))
            selection = MediaRange(start: selection.start, end: time >= high ? bounds.end : MediaTime(rounding: time))
        }
    }
}
