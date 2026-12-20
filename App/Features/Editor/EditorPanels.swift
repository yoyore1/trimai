import SwiftUI
import TrimCore
import TrimMedia

/// What's under the video instead of the tools. The video stays on screen and shows every change at once.
struct EditorPanel: View {
    let editor: EditorModel
    let panel: EditorModel.Panel

    var body: some View {
        switch panel {
        case .text: TextTools(editor: editor)
        case .sound: SoundTools(editor: editor)
        case .style(let id): TextStylePanel(editor: editor, id: id)
        case .volume(let id): VolumePanel(editor: editor, id: id)
        case .voice: VoicePanel(editor: editor)
        case .adjust(let part): AdjustPanel(editor: editor, part: part)
        }
    }
}

/// A title, a way out and the controls. It only gets as tall as it has to, so the video keeps the room.
private struct PanelPage<Extra: View, Content: View>: View {
    let title: String
    let close: () -> Void
    @ViewBuilder let extra: Extra
    @ViewBuilder let content: Content
    @State private var height: CGFloat = 150

    var body: some View {
        VStack(spacing: 2) {
            HStack(spacing: 6) {
                Text(title).trimType(.section).foregroundStyle(Palette.text).lineLimit(1).minimumScaleFactor(0.7).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 4)
                extra
                Button(action: close) { Label("Done", systemImage: "checkmark").labelStyle(.titleAndIcon).trimType(.smallBold).foregroundStyle(Palette.brightMint).frame(minWidth: 60, minHeight: 44) }
                    .buttonStyle(.press).accessibilityIdentifier("panel-done")
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) { content }.padding(.bottom, 6).onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
            }
            .scrollBounceBehavior(.basedOnSize).scrollIndicators(.hidden).frame(height: min(height, 216))
        }
        .padding(.horizontal, 8)
    }
}

/// The small tool rows that belong to text and sound start with a way back.
private struct BackTool: View {
    let editor: EditorModel

    var body: some View {
        Button { editor.closePanel() } label: { ToolLabel(title: "Back", symbol: "chevron.left") }.buttonStyle(.press).accessibilityIdentifier("panel-back")
    }
}

// MARK: Text

private struct TextTools: View {
    let editor: EditorModel

    var body: some View {
        let hidden = (editor.state.texts?.count ?? 0) - editor.state.placedTexts(in: editor.material).count
        HStack(spacing: 0) {
            BackTool(editor: editor).frame(width: 66)
            Button { editor.addText() } label: { ToolLabel(title: "Add text", symbol: "plus", colour: Palette.apricot) }.buttonStyle(.press).frame(width: 76).accessibilityIdentifier("add-text")
            Text(hidden > 0 ? "\(TimeText.count(hidden, "text")) hidden, because that part was cut." : "Tap any text on the video, or its bar, to change it.")
                .trimType(.small).foregroundStyle(Palette.dim).minimumScaleFactor(0.8).padding(.leading, 8).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// Typing, with the words already on the video above the keyboard.
struct WritingBar: View {
    let editor: EditorModel
    @FocusState private var isWriting: Bool

    var body: some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField("Your text", text: Binding { editor.draft?.text ?? "" } set: { typed in
                // The return key is done typing. Long text starts a new line by itself.
                editor.write(String(typed.replacingOccurrences(of: "\n", with: " ").prefix(TextOverlay.longest)))
                if typed.contains("\n") { editor.finishWriting() }
            }, axis: .vertical)
                .trimType(.body).lineLimit(1...3).focused($isWriting).submitLabel(.done).foregroundStyle(Palette.text)
                .padding(.horizontal, 16).padding(.vertical, 13).background(Palette.card, in: .rect(cornerRadius: 18, style: .continuous))
                .accessibilityIdentifier("text-words")
            Button("Done") { editor.finishWriting() }.trimType(.bodyBold).foregroundStyle(Palette.onApricot).padding(.horizontal, 16).frame(minHeight: 48)
                .background(Palette.apricot, in: .rect(cornerRadius: 16, style: .continuous)).buttonStyle(.press).accessibilityIdentifier("save-text")
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .onAppear { isWriting = true }
    }
}

private struct TextStylePanel: View {
    let editor: EditorModel
    let id: TextID

    var body: some View {
        PanelPage(title: "Style", close: editor.closePanel) { EmptyView() } content: {
            if let text = editor.shown.texts?.first(where: { $0.id == id }) {
                FontRow(font: text.font) { change(text, \.font, $0) }
                ColourRow(colour: text.letters, box: text.look.box) { change(text, \.colour, $0) }.padding(.vertical, 4)
                Segments(options: [(.card, "White box"), (.accent, "Orange box"), (.plain, "No box")], selection: Binding { text.look } set: { change(text, \.look, $0) })
                SliderRow(title: "Size", says: "\(text.scale ?? 100)%", value: Binding { Double(text.scale ?? 100) } set: { change(text, \.scale, Int($0)) },
                          limits: Double(TextOverlay.scales.lowerBound)...Double(TextOverlay.scales.upperBound), step: 5).padding(.bottom, 6)
                // Words that were dragged aren't in any of these places, until one is chosen again.
                Segments(options: [(TextOverlay.Place?.some(.top), "Top"), (.some(.middle), "Middle"), (.some(.bottom), "Low")], selection: Binding {
                    text.spot == nil ? text.place : nil
                } set: { place in
                    var next = text
                    (next.spot, next.place) = (nil, place ?? .top)
                    editor.live([.setText(next)], "Moved text")
                })
            }
        }
    }

    private func change<Value>(_ text: TextOverlay, _ path: WritableKeyPath<TextOverlay, Value>, _ value: Value) {
        var next = text
        next[keyPath: path] = value
        editor.live([.setText(next)], "Changed text")
    }
}

// MARK: Sound

private struct SoundTools: View {
    let editor: EditorModel
    @State private var isFinding = false
    @State private var isPicking = false

    var body: some View {
        let sound = editor.state.sound ?? .asFilmed
        ToolRow(smallest: 66) {
            BackTool(editor: editor)
            if editor.material.assets.contains(where: \.hasAudio) {
                tool("Your voice", "waveform", "voice", colour: sound == .asFilmed ? .white : Palette.brightMint) { editor.panel = .voice }
            }
            tool("Voiceover", "mic.fill", "voiceover") { editor.sheet = .voiceover }
            tool("Add music", "music.note", "sound-file") { isFinding = true }
            if editor.isAddingSound {
                ProgressView().tint(.white).frame(height: 56)
            } else {
                tool("From video", "film", "video-sound") { isPicking = true }
            }
        }
        .disabled(editor.isAddingSound)
        .fileImporter(isPresented: $isFinding, allowedContentTypes: [.audio]) { result in
            guard case .success(let url) = result else { return }
            editor.addSound(title: url.deletingPathExtension().lastPathComponent) { folder in
                let isOpen = url.startAccessingSecurityScopedResource()
                defer { if isOpen { url.stopAccessingSecurityScopedResource() } }
                return try await SoundImporter.keep(url, in: folder)
            }
        }
        .videoPicker(isPresented: $isPicking, limit: 1) { items in
            guard let item = items.first else { return }
            editor.addSound(title: "Sound of a video") { folder in
                guard let video = try await item.loadTransferable(type: PickedVideo.self) else { throw ImportError.unreadable }
                defer { try? FileManager.default.removeItem(at: video.url) }
                return try await SoundImporter.keep(video.url, in: folder)
            }
        }
    }

    private func tool(_ title: String, _ symbol: String, _ name: String, colour: Color = .white, action: @escaping () -> Void) -> some View {
        Button(action: action) { ToolLabel(title: title, symbol: symbol, colour: colour) }.buttonStyle(.press).accessibilityIdentifier("add-\(name)")
    }
}

private struct VoicePanel: View {
    let editor: EditorModel

    var body: some View {
        let sound = editor.shown.sound ?? .asFilmed
        PanelPage(title: "Your voice", close: { editor.panel = .sound }) { if editor.player.isLoading { ProgressView() } } content: {
            ToggleRow("Clean up the voice", detail: "Less background noise, and an even volume", isOn: Binding { sound.isClean } set: {
                editor.live([.setSound(SoundSettings(isClean: $0, volume: sound.volume))], $0 ? "Cleaned up the voice" : "Put the sound back")
                editor.commit()
            })
            SliderRow(title: "Volume", says: sound.volume == 0 ? "Muted" : "\(sound.volume)%", value: Binding { Double(sound.volume) } set: {
                editor.live([.setSound(SoundSettings(isClean: sound.isClean, volume: Int($0)))], "Changed the volume")
            }, limits: 0...200, step: 10)
        }
    }
}

private struct VolumePanel: View {
    let editor: EditorModel
    let id: SoundID

    var body: some View {
        PanelPage(title: "Volume", close: editor.closePanel) { if editor.player.isLoading { ProgressView() } } content: {
            if let sound = editor.shown.sounds?.first(where: { $0.id == id }) {
                SliderRow(title: sound.title, says: sound.volume == 0 ? "Muted" : "\(sound.volume)%", value: Binding { Double(sound.volume) } set: {
                    var next = sound
                    next.volume = Int($0)
                    editor.live([.setAddedSound(next)], "Changed a sound")
                }, limits: 0...100, step: 5)
                if sound.kind == .file { Text("It gets quieter by itself while someone talks.").trimType(.small).foregroundStyle(Palette.dim).padding(.top, 2) }
            }
        }
    }
}

// MARK: Adjust

/// One button that does it, and a slider for each thing. For the whole video or one clip of it.
private struct AdjustPanel: View {
    private enum Control: String, CaseIterable {
        case auto = "Auto", brightness = "Brightness", contrast = "Contrast", highlights = "Highlights", shadows = "Shadows", saturation = "Saturation", warmth = "Warmth"

        var symbol: String {
            switch self {
            case .auto: "wand.and.stars"
            case .brightness: "sun.max"
            case .contrast: "circle.lefthalf.filled"
            case .highlights: "sun.max.fill"
            case .shadows: "moon"
            case .saturation: "drop.fill"
            case .warmth: "thermometer.medium"
            }
        }

        var path: WritableKeyPath<Light, Int>? {
            switch self {
            case .auto: nil
            case .brightness: \.brightness
            case .contrast: \.contrast
            case .highlights: \.highlights
            case .shadows: \.shadows
            case .saturation: \.saturation
            case .warmth: \.warmth
            }
        }
    }

    let editor: EditorModel
    /// Nil is the whole video.
    let part: SegmentID?
    @State private var control = Control.auto
    @State private var isMeasuring = false
    @State private var isHolding = false
    @State private var note: String?

    private var light: Light { part.flatMap { editor.shown.edits[$0]?.light } ?? editor.shown.light ?? .asFilmed }

    var body: some View {
        PanelPage(title: "Adjust", close: editor.closePanel) {
            Image(systemName: "eye").font(.system(size: 17, weight: .semibold)).foregroundStyle(isHolding ? Palette.brightMint : Palette.text).frame(width: 44, height: 44).contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { _ in hold(true) }.onEnded { _ in hold(false) })
                .accessibilityElement().accessibilityAddTraits(.isButton).accessibilityLabel("Hold to see it as filmed").accessibilityAction { hold(!isHolding) }.accessibilityIdentifier("as-filmed")
            Button("Reset") { note = nil; change(nil) }.buttonStyle(LinkStyle(colour: Palette.dim)).disabled(isReset).opacity(isReset ? 0.4 : 1).accessibilityIdentifier("light-off")
        } content: {
            Segments(options: [(false, "All clips"), (true, "This clip")], selection: Binding { part != nil } set: { note = nil; editor.adjust(onlyThisClip: $0) })
            ScrollView(.horizontal) {
                HStack(spacing: 4) { ForEach(Control.allCases, id: \.self) { button($0) } }
            }
            .scrollIndicators(.hidden).padding(.top, 8)
            if let path = control.path {
                let value = light[keyPath: path]
                SliderRow(title: control.rawValue, says: value > 0 ? "+\(value)" : value < 0 ? "−\(-value)" : "0", value: Binding { Double(value) } set: {
                    var next = light
                    next[keyPath: path] = Int($0)
                    change(next)
                }, limits: -100...100, step: 5).padding(.top, -8)
            } else {
                Button { Task { await measure() } } label: {
                    if isMeasuring { ProgressView() } else { Label("Auto adjust", systemImage: "wand.and.stars") }
                }
                .buttonStyle(.soft).disabled(isMeasuring).padding(.top, 8).accessibilityIdentifier("auto-adjust")
                Text(note ?? "Fixes light and color in one tap.").trimType(.small).foregroundStyle(Palette.dim).padding(.top, 6)
            }
        }
        .onDisappear { hold(false) }
    }

    private var isReset: Bool { part == nil ? light == .asFilmed : editor.shown.edits[part!]?.light == nil }

    private func button(_ item: Control) -> some View {
        let isOn = control == item
        let isUsed = item.path.map { light[keyPath: $0] != 0 } ?? false
        return Button { Feedback.send(.choice); control = item } label: {
            VStack(spacing: 5) {
                Image(systemName: item.symbol).font(.system(size: 19, weight: .medium)).frame(height: 24)
                Text(item.rawValue).trimType(.captionBold).lineLimit(1).fixedSize()
            }
            .foregroundStyle(isOn ? Palette.apricot : isUsed ? Palette.brightMint : Palette.text)
            .padding(.horizontal, 8).frame(minWidth: 62, minHeight: 56).background(isOn ? Palette.soft : .clear, in: .rect(cornerRadius: 14, style: .continuous)).contentShape(Rectangle())
        }
        .buttonStyle(.press).accessibilityAddTraits(isOn ? .isSelected : []).accessibilityIdentifier("adjust-\(item.rawValue)")
    }

    /// Nil goes back: to how it was filmed, or for one clip to the rest of the video.
    private func change(_ light: Light?) {
        editor.live([part.map { .light($0, light) } ?? .setLight(light)], "Changed the light")
    }

    private func hold(_ isOn: Bool) {
        guard isHolding != isOn else { return }
        isHolding = isOn
        let plan = editor.plan(for: editor.shown)
        editor.player.show(isOn ? plan.withoutLight : plan)
    }

    private func measure() async {
        isMeasuring = true
        defer { isMeasuring = false }
        let clips = part.map { editor.timeline.clips(for: $0) } ?? []
        let range = clips.first.flatMap { first in clips.last.map { MediaRange(start: first.start, end: $0.end) } }
        guard let reading = await LightMeter.reading(of: editor.plan(for: editor.state), in: range) else { return note = "The light couldn’t be measured. Try the sliders." }
        note = reading.suggestion == .asFilmed ? "The light already looks good, so nothing changed." : "Done. The sliders show what changed."
        Feedback.send(.choice)
        if reading.suggestion != .asFilmed { change(reading.suggestion) }
    }
}
