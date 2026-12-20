import SwiftUI
import TrimCore
import TrimMedia

/// Something that was added to the video and has its own bar under the strip.
enum Added: Hashable {
    case text(TextID), insert(InsertID), sound(SoundID)

    var kind: String {
        switch self {
        case .text: "text"
        case .insert: "clip"
        case .sound: "sound"
        }
    }

    var onPicture: OnPicture.Item? {
        switch self {
        case .text(let id): .text(id)
        case .insert(let id): .insert(id)
        case .sound: nil
        }
    }
}

/// Everything that was added, each in a row of its own under the strip: text, then clips and photos, then sounds, in the order they were added.
/// Drag a bar to move it, or drag its ends to change how long it lasts.
struct Lanes: View {
    let editor: EditorModel
    /// The width of the whole cut on the strip.
    let width: CGFloat
    @State private var shapes: [String: [Double]] = [:]
    @State private var moved: (id: Added, change: Change, by: Double)?
    @State private var scrolled: CGFloat = 0
    /// What the finger that's down is doing, decided once when it starts to move.
    @State private var finger: (start: CGPoint, isScrolling: Bool, from: CGFloat)?

    private static let height: CGFloat = 28
    private static let step: CGFloat = 32

    private enum Change { case all, start, end }
    private static let grip: CGFloat = 13

    private struct Bar {
        let id: Added, title: String, symbol: String, range: MediaRange, colour: Color
        /// How long it is by itself, even when the video ends before it does.
        let length: Double
        /// Where in its file it starts, and how long that file is. Text and photos have none.
        var from = 0.0, file: Insert.File?
    }

    private var bars: [Bar] {
        let (state, material) = (editor.state, editor.material)
        let (texts, inserts, sounds) = (state.placedTexts(in: material), state.placedInserts(in: material), state.placedSounds(in: material))
        return (state.texts ?? []).compactMap { text in texts.first { $0.item.id == text.id } }.map {
            Bar(id: .text($0.item.id), title: $0.item.text, symbol: "textformat", range: $0.range, colour: Palette.apricot,
                length: ($0.item.isWhole == true ? $0.range.duration : $0.item.length).seconds)
        } + (state.inserts ?? []).compactMap { insert in inserts.first { $0.item.id == insert.id } }.map {
            let isPhoto = $0.item.file.duration == nil
            return Bar(id: .insert($0.item.id), title: isPhoto ? "Photo" : "Clip", symbol: isPhoto ? "photo" : "film", range: $0.range, colour: Color(hex: 0xC3B1FF),
                       length: (isPhoto && $0.item.isWhole == true ? $0.range.duration : $0.item.length).seconds, from: $0.item.from.seconds, file: isPhoto ? nil : $0.item.file)
        } + (state.sounds ?? []).compactMap { sound in sounds.first { $0.item.id == sound.id } }.map {
            let isVoice = $0.item.kind == .voiceover
            return Bar(id: .sound($0.item.id), title: $0.item.title, symbol: isVoice ? "mic.fill" : "music.note", range: $0.range, colour: Palette.brightMint,
                       length: $0.item.length.seconds, from: $0.item.from.seconds, file: $0.item.file)
        }
    }

    var body: some View {
        let bars = bars
        let (room, extra) = (room(bars.count), extra(bars.count))
        let top = min(scrolled, extra)
        VStack(spacing: Self.step - Self.height) {
            ForEach(Array(bars.enumerated()), id: \.element.id) { index, bar in
                // A row that slid out of sight can't be touched either.
                let middle = CGFloat(index) * Self.step + Self.height / 2 - top
                ZStack(alignment: .leading) {
                    Color.white.opacity(0.05).clipShape(.rect(cornerRadius: 7, style: .continuous))
                    block(bar, Self.height)
                }
                .frame(width: width, height: Self.height, alignment: .leading).allowsHitTesting(middle > 0 && middle < room)
            }
        }
        .offset(y: -top)
        .frame(height: room, alignment: .top).clipped()
        .simultaneousGesture(scroll, including: extra > 0 ? .all : .subviews)
        .onChange(of: bars.first { editor.isHeld($0.id) }?.id) { _, held in
            guard let row = bars.firstIndex(where: { $0.id == held }) else { return }
            let start = CGFloat(row) * Self.step
            withAnimation(.trimQuick) { scrolled = min(max(min(scrolled, extra), start + Self.height - room), start) }
        }
        .task(id: editor.state.sounds?.map(\.file.name)) {
            for name in Set(editor.state.sounds?.map(\.file.name) ?? []) where shapes[name] == nil {
                let url = editor.app.storage.originals.appending(path: name)
                shapes[name] = await SoundImporter.shape(of: url, steps: 240)
            }
        }
    }

    // MARK: More rows than fit

    private func all(_ rows: Int) -> CGFloat { max(CGFloat(rows) * Self.step - (Self.step - Self.height), 0) }

    /// The video needs the room more. Half a row shows that there are more.
    private func room(_ rows: Int) -> CGFloat {
        let most = editor.panel == nil ? 4 : 2
        return rows > most ? (CGFloat(most) + 0.5) * Self.step : all(rows)
    }

    private func extra(_ rows: Int) -> CGFloat { all(rows) - room(rows) }

    private func isScrolling(_ touch: DragGesture.Value) -> Bool {
        if let finger, finger.start == touch.startLocation { return finger.isScrolling }
        let extra = extra(bars.count)
        let isUpOrDown = extra > 0 && abs(touch.translation.height) > abs(touch.translation.width)
        finger = (touch.startLocation, isUpOrDown, min(scrolled, extra))
        return isUpOrDown
    }

    private var scroll: some Gesture {
        DragGesture(minimumDistance: 5, coordinateSpace: .global).onChanged { touch in
            guard isScrolling(touch), let finger else { return }
            scrolled = min(max(finger.from - touch.translation.height, 0), extra(bars.count))
        }
    }

    private var whole: Double { max(editor.timeline.duration.seconds, 0.01) }
    private func x(_ seconds: Double) -> CGFloat { width * CGFloat(seconds / whole) }

    private func block(_ bar: Bar, _ height: CGFloat) -> some View {
        let isHeld = editor.isHeld(bar.id)
        let now = reshaped(bar)
        let wide = max(x(now.end - now.start), 6)
        return ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: 7, style: .continuous).fill(bar.colour.opacity(isHeld ? 0.45 : 0.24))
            if case .sound = bar.id, let file = bar.file { wave(file, from: now.from, length: now.end - now.start, bar.colour) }
            HStack(spacing: 4) {
                Image(systemName: bar.symbol).font(.system(size: 10, weight: .bold))
                Text(bar.title).trimType(.caption).lineLimit(1)
            }
            .foregroundStyle(.white).shadow(color: .black, radius: 2).padding(.horizontal, isHeld ? 17 : 7).frame(width: wide, alignment: .leading).clipped()
            RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(bar.colour, lineWidth: isHeld ? 2.5 : 1)
        }
        .dynamicTypeSize(...DynamicTypeSize.large)
        .frame(width: wide, height: height).contentShape(Rectangle())
        .onTapGesture { Feedback.send(.choice); editor.hold(isHeld ? nil : bar.id) }
        .highPriorityGesture(drag(bar, .all), including: .gesture)
        .overlay(alignment: .leading) { if isHeld { handle(bar, .start, height) } }
        .overlay(alignment: .trailing) { if isHeld { handle(bar, .end, height) } }
        .offset(x: x(now.start))
        .accessibilityElement().accessibilityLabel("\(bar.title), \(TimeText.clock(bar.range.start)) to \(TimeText.clock(bar.range.end))")
        .accessibilityAddTraits(isHeld ? [.isButton, .isSelected] : .isButton).accessibilityAction { editor.hold(bar.id) }
        .accessibilityAdjustableAction { change(bar, .all, by: $0 == .increment ? 0.5 : -0.5) }
        .accessibilityAction(named: "Longer") { change(bar, .end, by: 0.5) }
        .accessibilityAction(named: "Shorter") { change(bar, .end, by: -0.5) }
        .accessibilityIdentifier("\(bar.id.kind)-\(bar.title)")
    }

    private func wave(_ file: Insert.File, from: Double, length: Double, _ colour: Color) -> some View {
        let shape = shapes[file.name] ?? []
        let all = file.duration?.seconds ?? 1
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

    private func handle(_ bar: Bar, _ change: Change, _ height: CGFloat) -> some View {
        UnevenRoundedRectangle(topLeadingRadius: change == .start ? 7 : 0, bottomLeadingRadius: change == .start ? 7 : 0,
                               bottomTrailingRadius: change == .start ? 0 : 7, topTrailingRadius: change == .start ? 0 : 7, style: .continuous)
            .fill(bar.colour).frame(width: Self.grip, height: height)
            .overlay { Capsule().fill(Palette.ink.opacity(0.7)).frame(width: 3, height: 12) }
            .padding(change == .start ? .trailing : .leading, 10).padding(change == .start ? .leading : .trailing, 14).contentShape(Rectangle())
            .highPriorityGesture(drag(bar, change))
            .padding(change == .start ? .leading : .trailing, -14)
    }

    // MARK: Moving

    private func drag(_ bar: Bar, _ change: Change) -> some Gesture {
        DragGesture(minimumDistance: 5, coordinateSpace: .global)
            .onChanged { touch in
                if change == .all, isScrolling(touch) { return }
                if moved == nil { editor.player.pause(); if !editor.isHeld(bar.id) { editor.hold(bar.id) } }
                moved = (bar.id, change, Double(touch.translation.width / max(width, 1)) * whole)
            }
            .onEnded { _ in
                guard let by = moved?.by else { return }
                moved = nil
                self.change(bar, change, by: by)
            }
    }

    private func change(_ bar: Bar, _ change: Change, by: Double) {
        let (was, now) = (reshaped(bar, change, 0), reshaped(bar, change, by))
        guard abs(now.start - was.start) > 0.01 || abs(now.end - was.end) > 0.01 else { return }
        editor.place(bar.id, start: change == .end ? nil : now.start, length: change == .all ? nil : now.end - now.start, from: now.from)
    }

    /// Where it is while a finger has it, in seconds.
    private func reshaped(_ bar: Bar) -> (start: Double, end: Double, from: Double) {
        guard let moved, moved.id == bar.id else { return reshaped(bar, .all, 0) }
        return reshaped(bar, moved.change, moved.by)
    }

    private func reshaped(_ bar: Bar, _ change: Change, _ by: Double) -> (start: Double, end: Double, from: Double) {
        let (start, end, from) = (bar.range.start.seconds, bar.range.end.seconds, bar.from)
        switch change {
        case .all:
            guard by != 0 else { return (start, end, from) }
            let next = min(max(start + by, 0), max(whole - 0.3, 0))
            return (next, min(next + bar.length, whole), from)
        case .start:
            // Sound and clips can't start before their file does.
            let by = min(max(by, -min(bar.file == nil ? start : from, start)), end - start - 0.3)
            return (start + by, end, bar.file == nil ? 0 : from + by)
        case .end:
            let longest = bar.file?.duration.map { $0.seconds - from } ?? whole
            return (start, min(max(end + by, start + 0.3), min(start + longest, whole)), from)
        }
    }
}
