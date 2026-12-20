import SwiftUI
import TrimCore
import TrimMedia

/// How light the picture is: one button that does it, and three sliders. For the whole video or one part.
struct LightSheet: View {
    let editor: EditorModel
    /// Nil is the whole video.
    var part: SegmentID?
    @State private var player = CutPlayer()
    @State private var light = Light.asFilmed
    @State private var isReady = false
    @State private var isHolding = false
    @State private var isMeasuring = false
    @State private var note: String?

    var body: some View {
        SheetPage(title: part == nil ? "Light" : "Light for this part") {
            picture
            Button { Task { await adjust() } } label: {
                if isMeasuring { ProgressView() } else { Label("Auto adjust", systemImage: "wand.and.stars") }
            }
            .buttonStyle(.soft).disabled(isMeasuring).padding(.top, 12).accessibilityIdentifier("auto-adjust")
            if let note { Notice(text: note, tone: .calm).padding(.top, 10) }
            slider("Brightness", \.brightness)
            slider("Contrast", \.contrast)
            slider("Warmth", \.warmth)
            if part != nil, editor.state.edits[part!]?.light != nil {
                Button("Same as the rest of the video") {
                    guard editor.apply([.light(part!, nil)], "Put the light back") else { return }
                    light = editor.state.light ?? .asFilmed
                }
                .buttonStyle(.soft).padding(.top, 12)
            } else if light != .asFilmed {
                Button("As filmed") { light = .asFilmed; show() }.buttonStyle(.soft).padding(.top, 12).accessibilityIdentifier("light-off")
            }
        }
        .onAppear {
            light = part.flatMap { editor.state.edits[$0]?.light } ?? editor.state.light ?? .asFilmed
            isReady = true
            let (now, range) = (editor.player.time, stretch)
            player.load(editor.plan(for: editor.state), at: range.map { $0.contains(now) ? now : ($0.lowerBound + $0.upperBound) / 2 } ?? now)
        }
        // The sliders move through many values. Only the ones they stop at become an edit.
        .task(id: light) {
            try? await Task.sleep(for: .milliseconds(500))
            if !Task.isCancelled { save() }
        }
        .onDisappear { save(); player.pause() }
    }

    private var picture: some View {
        VStack(spacing: 7) {
            ZStack(alignment: .topLeading) {
                Palette.surround
                PlayerSurface(player: player.player)
                if isHolding { Chip(text: "As filmed").padding(9) }
            }
            .aspectRatio(editor.state.shape.ratio ?? player.ratio ?? 9 / 16, contentMode: .fit)
            .clipShape(.rect(cornerRadius: 18, style: .continuous)).contentShape(Rectangle())
            .onTapGesture { player.toggle() }
            .onLongPressGesture(minimumDuration: 0.2, maximumDistance: 60, perform: {}, onPressingChanged: { isDown in
                if !isDown { hold(false) } else { Task { try? await Task.sleep(for: .milliseconds(180)); if pressed { hold(true) } } }
                pressed = isDown
            })
            .frame(height: 270).frame(maxWidth: .infinity)
            .accessibilityElement().accessibilityLabel("Preview of the light").accessibilityIdentifier("light-preview")
            Text("Hold the picture to see it as it was filmed.").trimType(.small).foregroundStyle(Palette.dim)
        }
    }

    @State private var pressed = false

    private func slider(_ title: String, _ path: WritableKeyPath<Light, Int>) -> some View {
        let value = light[keyPath: path]
        return SliderRow(title: title, says: value > 0 ? "+\(value)" : value < 0 ? "−\(-value)" : "0",
                         value: Binding { Double(light[keyPath: path]) } set: { light[keyPath: path] = Int($0); note = nil; show() }, limits: -100...100, step: 5)
    }

    private func operation(_ light: Light) -> EditOperation { part.map { .light($0, light) } ?? .setLight(light) }

    private func plan(_ light: Light) -> RenderPlan? {
        (try? editor.state.applying([operation(light)], origin: .creator, material: editor.material)).map { editor.plan(for: $0) }
    }

    private func show() { if !isHolding, let plan = plan(light) { player.show(plan) } }

    private func hold(_ isOn: Bool) {
        guard isHolding != isOn else { return }
        isHolding = isOn
        if isOn { player.show(editor.plan(for: editor.state).withoutLight) } else { show() }
    }

    /// The part on screen, in seconds of the cut.
    private var stretch: ClosedRange<Double>? {
        part.flatMap { id in
            let clips = editor.timeline.clips(for: id)
            guard let first = clips.first, let last = clips.last, last.end > first.start else { return nil }
            return first.start.seconds...last.end.seconds
        }
    }

    private func adjust() async {
        isMeasuring = true
        defer { isMeasuring = false }
        let range = stretch.map { MediaRange(start: MediaTime(rounding: $0.lowerBound), end: MediaTime(rounding: $0.upperBound)) }
        guard let reading = await LightMeter.reading(of: editor.plan(for: editor.state), in: range) else { return note = "The light couldn’t be measured. Try the sliders." }
        light = reading.suggestion
        note = light == .asFilmed ? "The light already looks good, so nothing changed." : nil
        Feedback.send(.choice)
        show()
        save()
    }

    private func save() {
        let now = part.flatMap { editor.state.edits[$0]?.light } ?? editor.state.light ?? .asFilmed
        guard isReady, light != now else { return }
        editor.apply([operation(light)], "Changed the light", feedback: nil)
    }
}
