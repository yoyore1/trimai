import SwiftUI
import TrimCore
import TrimMedia

/// Added sounds under the strip. Drag one to move it, or drag its ends to make it shorter. It's only there when there is something in it.
struct SoundRow: View {
    let editor: EditorModel
    /// The width of the whole cut on the strip.
    let width: CGFloat
    @State private var shapes: [String: [Double]] = [:]
    @State private var moved: (id: SoundID, change: Change, by: Double)?

    private enum Change { case all, start, end }
    static let height: CGFloat = 30
    private static let grip: CGFloat = 13

    var body: some View {
        let lanes = Self.lanes(editor.state.placedSounds(in: editor.material))
        VStack(spacing: 4) {
            ForEach(Array(lanes.enumerated()), id: \.offset) { _, lane in
                ZStack(alignment: .leading) {
                    Color.white.opacity(0.05).clipShape(.rect(cornerRadius: 7, style: .continuous))
                    ForEach(lane, id: \.item.id) { block($0) }
                }
                .frame(width: width, height: Self.height, alignment: .leading)
            }
        }
        .task(id: editor.state.sounds?.map(\.file.name)) {
            for name in Set(editor.state.sounds?.map(\.file.name) ?? []) where shapes[name] == nil {
                let url = editor.app.storage.originals.appending(path: name)
                shapes[name] = await SoundImporter.shape(of: url, steps: 240)
            }
        }
    }

    /// Sounds that play at the same time go under each other.
    static func lanes(_ sounds: [Placed<AddedSound>]) -> [[Placed<AddedSound>]] {
        sounds.reduce(into: []) { lanes, sound in
            if let free = lanes.firstIndex(where: { $0.last.map { $0.range.end <= sound.range.start } ?? true }) { lanes[free].append(sound) } else { lanes.append([sound]) }
        }
    }

    private var whole: Double { max(editor.timeline.duration.seconds, 0.01) }
    private func x(_ seconds: Double) -> CGFloat { width * CGFloat(seconds / whole) }

    private func block(_ placed: Placed<AddedSound>) -> some View {
        let sound = placed.item
        let isHeld = editor.heldSound == sound.id
        let now = reshaped(placed)
        let wide = max(x(now.end - now.start), 6)
        let colour = sound.kind == .voiceover ? Palette.apricot : Palette.brightMint
        return ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: 7, style: .continuous).fill(colour.opacity(0.24))
            wave(sound, from: now.from, length: now.end - now.start, colour)
            Text(sound.title).trimType(.caption).foregroundStyle(.white).shadow(color: .black, radius: 2).lineLimit(1).padding(.horizontal, isHeld ? 17 : 7)
            RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(colour, lineWidth: isHeld ? 2.5 : 1)
        }
        .frame(width: wide, height: Self.height).contentShape(Rectangle())
        .onTapGesture { Feedback.send(.choice); editor.hold(isHeld ? nil : sound.id) }
        .highPriorityGesture(drag(placed, .all), including: .gesture)
        .overlay(alignment: .leading) { if isHeld { handle(placed, .start, colour) } }
        .overlay(alignment: .trailing) { if isHeld { handle(placed, .end, colour) } }
        .offset(x: x(now.start))
        .accessibilityElement().accessibilityLabel("\(sound.title), \(TimeText.clock(placed.range.start)) to \(TimeText.clock(placed.range.end))")
        .accessibilityAddTraits(.isButton).accessibilityAction { editor.hold(sound.id) }.accessibilityIdentifier("sound-\(sound.title)")
    }

    private func wave(_ sound: AddedSound, from: Double, length: Double, _ colour: Color) -> some View {
        let shape = shapes[sound.file.name] ?? []
        let all = sound.file.duration?.seconds ?? 1
        return Canvas { context, size in
            guard !shape.isEmpty, all > 0 else { return }
            for x in stride(from: 2.0, to: size.width - 2, by: 4) {
                let time = from + length * x / size.width
                let level = shape[min(shape.count - 1, max(0, Int(time / all * Double(shape.count))))]
                let height = max(2, level * (size.height - 8))
                context.fill(Path(roundedRect: CGRect(x: x, y: (size.height - height) / 2, width: 2, height: height), cornerRadius: 1), with: .color(colour.opacity(0.75)))
            }
        }
        .allowsHitTesting(false)
    }

    private func handle(_ placed: Placed<AddedSound>, _ change: Change, _ colour: Color) -> some View {
        UnevenRoundedRectangle(topLeadingRadius: change == .start ? 7 : 0, bottomLeadingRadius: change == .start ? 7 : 0,
                               bottomTrailingRadius: change == .start ? 0 : 7, topTrailingRadius: change == .start ? 0 : 7, style: .continuous)
            .fill(colour).frame(width: Self.grip, height: Self.height)
            .overlay { Capsule().fill(Palette.ink.opacity(0.7)).frame(width: 3, height: 12) }
            .padding(change == .start ? .trailing : .leading, 10).padding(change == .start ? .leading : .trailing, 14).contentShape(Rectangle())
            .highPriorityGesture(drag(placed, change))
            .padding(change == .start ? .leading : .trailing, -14)
    }

    // MARK: Moving

    private func drag(_ placed: Placed<AddedSound>, _ change: Change) -> some Gesture {
        DragGesture(minimumDistance: 5, coordinateSpace: .global)
            .onChanged { touch in
                if moved == nil { editor.player.pause(); editor.hold(placed.item.id) }
                moved = (placed.item.id, change, Double(touch.translation.width / max(width, 1)) * whole)
            }
            .onEnded { _ in
                let now = reshaped(placed)
                moved = nil
                var sound = placed.item
                if abs(now.start - placed.range.start.seconds) > 0.01 { sound.at = editor.soundPoint(at: now.start) }
                sound.from = MediaTime.milliseconds(Int64((now.from * 1000).rounded()))
                if change != .all { sound.length = .milliseconds(Int64(((now.end - now.start) * 1000).rounded(.down))) }
                if let all = sound.file.duration { sound.length = min(sound.length, all - sound.from) }
                guard sound != placed.item else { return }
                editor.apply([.setAddedSound(sound)], change == .all ? "Moved a sound" : "Trimmed a sound")
            }
    }

    /// Where it is while a finger has it, in seconds.
    private func reshaped(_ placed: Placed<AddedSound>) -> (start: Double, end: Double, from: Double) {
        let (start, end, from) = (placed.range.start.seconds, placed.range.end.seconds, placed.item.from.seconds)
        guard let moved, moved.id == placed.item.id else { return (start, end, from) }
        let all = placed.item.file.duration?.seconds ?? end
        switch moved.change {
        case .all:
            let next = min(max(start + moved.by, 0), whole - 0.3)
            return (next, min(next + placed.item.length.seconds, whole), from)
        case .start:
            let by = min(max(moved.by, -min(from, start)), end - start - 0.3)
            return (start + by, end, from + by)
        case .end: return (start, min(max(end + moved.by, start + 0.3), min(start + all - from, whole)), from)
        }
    }
}
