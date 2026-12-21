import PhotosUI
import SwiftUI
import TrimCore

struct EditorScreen: View {
    let id: ProjectID
    @Environment(AppModel.self) private var app
    @State private var editor: EditorModel?

    var body: some View {
        Group {
            if let editor { EditorContent(editor: editor) } else { Color(hex: 0x18191D).ignoresSafeArea() }
        }
        .onAppear {
            if let editor { editor.reload() } else if let project = app.project(id) { editor = EditorModel(project: project, app: app) }
        }
        .onChange(of: app.project(id)) { editor?.reload() }
    }
}

private struct EditorContent: View {
    @Bindable var editor: EditorModel
    @Environment(\.dismiss) private var dismiss
    @State private var isRenaming = false
    @State private var title = ""
    @State private var isFindingClip = false

    var body: some View {
        VStack(spacing: 0) {
            bar
            viewer.padding(.horizontal, 12).padding(.top, 4)
            if editor.draft != nil {
                WritingBar(editor: editor)
            } else {
                if editor.panel == nil { prompt.padding(.top, 10) }
                transport.padding(.horizontal, 15).padding(.top, 6)
                if editor.showsWholeButton { whole.padding(.horizontal, 21) }
                Filmstrip(editor: editor).padding(.horizontal, 21).padding(.top, 2)
                Color.white.opacity(0.09).frame(height: 1).padding(.horizontal, 15).padding(.top, 9)
                tools.padding(.horizontal, 8).padding(.top, 8).padding(.bottom, 4)
            }
        }
        .background(Color(hex: 0x18191D).ignoresSafeArea())
        .environment(\.colorScheme, .dark)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .statusBarHidden()
        .sheet(item: $editor.sheet, onDismiss: editor.sheetDidClose) { sheet in
            switch sheet {
            case .pip: PipSheet(editor: editor)
            case .words: WordsSheet(editor: editor)
            case .clips: ClipsSheet(editor: editor)
            case .speed: SpeedSheet(editor: editor)
            case .voiceover: VoiceoverSheet(editor: editor)
            case .shape: ShapeSheet(editor: editor)
            case .oneClip(let id): ClipsSheet(editor: editor, id: id)
            case .moment(let id): MomentSheet(editor: editor, id: id)
            case .hooks: HooksSheet(editor: editor)
            case .cuts: CutsSheet(editor: editor)
            case .captions: CaptionsSheet(editor: editor)
            case .brief: BriefSheet(editor: editor)
            case .review: ReviewSheet(editor: editor)
            }
        }
        .onChange(of: editor.sheet) {
            guard let sheet = editor.sheet else { return }
            editor.commit()
            editor.player.pause()
            if sheet == .words { editor.app.preferences.hasSeenWordsTip = true }
        }
        .onDisappear { editor.finishWriting(); editor.commit(); editor.player.pause() }
        .task { await editor.checkLight() }
        .alert("Rename project", isPresented: $isRenaming) {
            TextField("Name", text: $title)
            Button("Save") { editor.rename(title) }
            Button("Cancel", role: .cancel) {}
        }
        .videoPicker(isPresented: $isFindingClip, limit: 1) { items in
            Task {
                guard let video = try? await items[0].loadTransferable(type: PickedVideo.self) else { return }
                let isFound = await editor.relink(video.url)
                try? FileManager.default.removeItem(at: video.url)
                editor.app.say(isFound ? "Found it. Your edit is back." : "That’s a different clip, so the edit wouldn’t line up.")
            }
        }
    }

    // MARK: Header

    private var bar: some View {
        HStack(spacing: 2) {
            CircleButton(symbol: "chevron.left", label: "Back to Studio", look: .plain) { dismiss() }
            Button { (title, isRenaming) = (editor.project.title, true) } label: {
                VStack(alignment: .leading, spacing: 1) {
                    Text(editor.project.title).trimType(.bodyBold).foregroundStyle(.white)
                    Text(subtitle).trimType(.caption).foregroundStyle(Palette.dim)
                }
                .lineLimit(1).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityHint("Renames the project").accessibilityIdentifier("project-title")
            CircleButton(symbol: "arrow.uturn.backward", label: "Undo", look: .plain) { editor.undo() }
                .disabled(!editor.project.version.canUndo).opacity(editor.project.version.canUndo ? 1 : 0.35)
            CircleButton(symbol: "arrow.uturn.forward", label: "Redo", look: .plain) { editor.redo() }
                .disabled(!editor.project.version.canRedo).opacity(editor.project.version.canRedo ? 1 : 0.35)
            Button { editor.app.path.append(.export(editor.project.id)) } label: {
                Text("Export").trimType(.bodyBold).lineLimit(1).fixedSize().foregroundStyle(Palette.onApricot).padding(.horizontal, 16).frame(minHeight: 40)
                    .background(Palette.apricot, in: .rect(cornerRadius: 14, style: .continuous)).frame(minHeight: 44)
            }
            .buttonStyle(.press).disabled(!editor.missing.isEmpty).accessibilityIdentifier("export")
        }
        .frame(minHeight: 56).padding(.horizontal, 10)
    }

    private var subtitle: String {
        var parts = ["Version \(editor.project.version.number)"]
        if let hook = editor.project.hook { parts.append("Hook \(hook.number)") }
        if editor.project.isSample { parts.append("Sample") }
        return parts.joined(separator: " · ")
    }

    // MARK: Picture

    @ViewBuilder private var viewer: some View {
        if editor.missing.isEmpty {
            ZStack {
                Palette.surround
                PlayerSurface(player: editor.player.player)
                // Out of the way while something on the picture is being changed.
                if !editor.player.isPlaying, editor.player.isReady, editor.held == nil, editor.draft == nil, editor.panel == nil { PlayMark() }
                if let problem = editor.player.problem { Text(problem).trimType(.small).foregroundStyle(.white) }
            }
            .overlay(alignment: .topLeading) {
                if editor.isComparing { Chip(text: "Original", symbol: "film").padding(12) }
            }
            .overlay {
                if editor.draft != nil {
                    Color.clear.contentShape(Rectangle()).onTapGesture { editor.finishWriting() }
                } else if editor.player.isReady, !editor.isComparing {
                    PictureTouch(player: editor.player, held: $editor.held, showsGuides: editor.state.shape == .vertical, tap: editor.player.toggle,
                                 again: editor.editHeld, isTouching: { editor.isTouching = $0 }) {
                        editor.move($0, to: $1, size: $2, isDone: $3)
                    }
                }
            }
            .aspectRatio(editor.ratio, contentMode: .fit)
            .clipShape(.rect(cornerRadius: editor.state.shape == .vertical ? 20 : 12, style: .continuous)).contentShape(Rectangle())
            .onTapGesture { editor.player.toggle() }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityElement().accessibilityAddTraits(.isButton).accessibilityAction { editor.player.toggle() }
            .accessibilityLabel(editor.player.isPlaying ? "Pause" : "Play").accessibilityIdentifier("viewer")
        } else {
            ContentUnavailableView {
                Label("The original clip is missing", systemImage: "film")
            } description: {
                Text("Your edit is safe. Choose the same video again to carry on.")
            } actions: {
                Button("Find the clip") { isFindingClip = true }.buttonStyle(.primary).fixedSize()
            }
            .frame(maxHeight: .infinity)
        }
    }

    // MARK: What needs a decision

    @ViewBuilder private var prompt: some View {
        let items = editor.project.openReviewItems
        let brief = items.filter { if case .requirement = $0.kind { true } else { false } }
        if editor.darkFix != nil {
            HStack(spacing: 4) {
                Button { editor.answerLight(true) } label: {
                    HStack(spacing: 9) {
                        Image("TrimPipFace").resizable().scaledToFit().frame(width: 26, height: 26)
                        (Text("This looks a bit dark. ") + Text("Fix it?").foregroundStyle(Palette.apricot)).trimType(.smallBold).multilineTextAlignment(.leading)
                    }
                    .foregroundStyle(Color(hex: 0xFFE3D1)).padding(.leading, 12).frame(minHeight: 44)
                }
                .buttonStyle(.press).accessibilityLabel("This looks a bit dark. Want me to fix it?").accessibilityIdentifier("fix-light")
                CircleButton(symbol: "xmark", label: "Leave it as it is", look: .plain, size: 30) { editor.answerLight(false) }
            }
            .background(Color(hex: 0x35251F), in: .rect(cornerRadius: 15, style: .continuous))
        } else if editor.project.asksForVoiceover, editor.missing.isEmpty {
            HStack(spacing: 4) {
                Button { editor.sheet = .voiceover } label: {
                    HStack(spacing: 9) {
                        Image("TrimPipFace").resizable().scaledToFit().frame(width: 26, height: 26)
                        (Text("Nobody’s talking. ") + Text("Adding a voiceover?").foregroundStyle(Palette.apricot)).trimType(.smallBold).multilineTextAlignment(.leading)
                    }
                    .foregroundStyle(Color(hex: 0xFFE3D1)).padding(.leading, 12).frame(minHeight: 44)
                }
                .buttonStyle(.press).accessibilityLabel("Nobody’s talking. Adding a voiceover?").accessibilityIdentifier("ask-voiceover")
                CircleButton(symbol: "xmark", label: "No voiceover", look: .plain, size: 30) { editor.skipVoiceover() }
            }
            .background(Color(hex: 0x35251F), in: .rect(cornerRadius: 15, style: .continuous))
        } else if !items.isEmpty {
            // Something the brief needs comes before a moment that's probably fine.
            let isBrief = !brief.isEmpty
            Button { editor.sheet = isBrief ? .brief : .review } label: {
                HStack(spacing: 9) {
                    Image(isBrief ? "TrimScout" : "TrimPipDirector").resizable().scaledToFit().frame(width: 26, height: 26)
                    Text(isBrief ? briefPrompt(brief) : "Check \(TimeText.count(items.count, "moment"))").trimType(.smallBold)
                    Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold))
                }
                .foregroundStyle(Color(hex: 0xFFE3D1)).padding(.horizontal, 12).frame(minHeight: 36)
                .background(Color(hex: 0x35251F), in: .rect(cornerRadius: 15, style: .continuous)).frame(minHeight: 44)
            }
            .buttonStyle(.press).accessibilityIdentifier("review")
        } else if editor.material.hasUnheardSpeech {
            Button { editor.sheet = .cuts } label: {
                Label("Only long silences were cut", systemImage: "info.circle").trimType(.smallBold).foregroundStyle(Palette.dim).frame(minHeight: 44)
            }
            .buttonStyle(.press)
        }
    }

    private func briefPrompt(_ items: [ReviewItem]) -> String {
        let results = editor.project.briefResults.filter(\.needsAttention)
        guard results.count == 1, let result = results.first else { return "Check \(TimeText.count(items.count, "thing")) in the brief" }
        if case .missing = result.status { return "Check missing \(result.requirement.rule.kind == .spoken ? "line" : "detail")" }
        return "Check the brief"
    }

    // MARK: Controls

    private var transport: some View {
        HStack(spacing: 6) {
            CircleButton(symbol: editor.player.isPlaying ? "pause.fill" : "play.fill", label: editor.player.isPlaying ? "Pause" : "Play", look: .plain, size: 38) {
                editor.player.toggle()
            }
            (Text(TimeText.clock(editor.player.time)).foregroundStyle(.white) + Text(" / \(TimeText.clock(editor.player.duration))").foregroundStyle(Palette.dim))
                .trimType(.caption).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7).accessibilityIdentifier("clock")
            Spacer(minLength: 2)
            CompareButton(editor: editor)
            Button { editor.compare(false) } label: { Pill(text: "Pip’s edit", isOn: !editor.isComparing) }
                .buttonStyle(.press).accessibilityAddTraits(editor.isComparing ? [] : .isSelected)
        }
        // One row has to hold all of it, so past this size the words would be cut off.
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    /// Picks the whole video for what's added next, or puts what's held on all of it. A second tap undoes that.
    private var whole: some View {
        let isOn = editor.isOnWhole
        let isHolding = editor.held != nil || editor.heldSound != nil
        return HStack(spacing: 10) {
            Button { editor.toggleWhole() } label: {
                HStack(spacing: 6) {
                    Image(systemName: isOn ? "checkmark.circle.fill" : "circle").font(.system(size: 15, weight: .semibold))
                    Text(isOn ? "Unselect all" : "Select whole video").trimType(.smallBold)
                }
                .foregroundStyle(isOn ? Palette.ink : .white).padding(.horizontal, 12).frame(minHeight: 32)
                .background(isOn ? Palette.brightMint : .white.opacity(0.14), in: .capsule).frame(minHeight: 40).contentShape(Rectangle())
            }
            .buttonStyle(.press).accessibilityAddTraits(isOn ? .isSelected : []).accessibilityIdentifier("whole-video")
            if isOn {
                Text(isHolding ? "On the whole video" : "Now add text, a sound or a photo").trimType(.small).foregroundStyle(Palette.dim).lineLimit(1).minimumScaleFactor(0.7)
            }
            Spacer(minLength: 0)
        }
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        // Captions are always on the whole video.
        .disabled(editor.held == .captions || editor.isComparing).opacity(editor.held == .captions || editor.isComparing ? 0.35 : 1)
    }

    @ViewBuilder private var tools: some View {
        if let panel = editor.panel, panel.isOpen(over: editor) { EditorPanel(editor: editor, panel: panel) } else if let part = editor.part { PartTools(editor: editor, part: part) } else if editor.held != nil || editor.heldSound != nil {
            HeldTools(editor: editor)
        } else { allTools.overlay(alignment: .topLeading) { wordsTip.frame(height: 0, alignment: .bottom) } }
    }

    /// Said once, the first time there's a cut to look at.
    @ViewBuilder private var wordsTip: some View {
        if !editor.app.preferences.hasSeenWordsTip, editor.sheet == nil, !editor.state.sentences(in: editor.material).isEmpty {
            Button { editor.sheet = .words } label: {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Tap a sentence to cut it.").trimType(.smallBold).foregroundStyle(Palette.ink).padding(.horizontal, 14).padding(.vertical, 9)
                        .background(Palette.brightMint, in: .rect(cornerRadius: 13, style: .continuous))
                    Image(systemName: "arrowtriangle.down.fill").font(.system(size: 13)).foregroundStyle(Palette.brightMint).offset(x: 74, y: -4)
                }
            }
            .buttonStyle(.press).fixedSize().padding(.leading, 16)
            .transition(.opacity).accessibilityIdentifier("words-tip").accessibilityHint("Opens Words")
        }
    }

    private var allTools: some View {
        let hasIssue = editor.project.briefResults.contains(where: \.needsAttention)
        let state = editor.state
        let (on, off) = (Palette.brightMint, Color.white)
        return ToolRow(smallest: 66) {
            tool("Ask Pip", "sparkles", .pip, colour: Palette.apricot)
            tool("Words", "text.quote", .words)
            tool("Cuts", "scissors", .cuts)
            tool("Captions", "captions.bubble", .captions, colour: state.captions.isOn ? on : off)
            tool("Sound", "waveform", colour: state.sound?.isClean == true || state.sounds != nil ? on : off) { editor.openSound() }
            tool("Text", "textformat", colour: state.texts == nil ? off : on) { editor.openText() }
            tool("Clips", "photo.on.rectangle", .clips, colour: state.inserts == nil ? off : on)
            tool("Adjust", "slider.horizontal.3", colour: state.light == nil ? off : on) { editor.adjust(onlyThisClip: false) }
            tool("Aspect ratio", "aspectratio", .shape)
            tool("Speed", "gauge.with.needle", .speed, colour: state.speed == nil ? off : on)
            tool("Hooks", "square.3.layers.3d", .hooks)
            tool("Brief", "list.clipboard", .brief, colour: hasIssue ? Palette.apricot : .white, hasDot: hasIssue)
        }
    }

    private func tool(_ title: String, _ symbol: String, _ sheet: EditorModel.Sheet, colour: Color = .white, hasDot: Bool = false) -> some View {
        tool(title, symbol, colour: colour, hasDot: hasDot) { editor.sheet = sheet }
    }

    private func tool(_ title: String, _ symbol: String, colour: Color, hasDot: Bool = false, action: @escaping () -> Void) -> some View {
        Button { editor.app.preferences.hasSeenWordsTip = true; action() } label: { ToolLabel(title: title, symbol: symbol, colour: colour, hasDot: hasDot) }
            .buttonStyle(.press).disabled(!editor.missing.isEmpty)
            .accessibilityLabel(hasDot ? "\(title), needs a look" : title).accessibilityIdentifier("tool-\(title)")
    }
}

/// Tools side by side. They share the width when they fit and slide when they don't.
struct ToolRow<Content: View>: View {
    let smallest: CGFloat
    @ViewBuilder let content: Content
    @State private var width: CGFloat = 0

    var body: some View {
        ScrollView(.horizontal) {
            HStack(alignment: .top, spacing: 0) { content.frame(minWidth: smallest, maxWidth: .infinity) }.frame(minWidth: width)
        }
        .scrollIndicators(.hidden).scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }
}

struct ToolLabel: View {
    let title: String
    let symbol: String
    var colour = Color.white
    var hasDot = false

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: symbol).font(.system(size: 20, weight: .medium)).frame(height: 25)
                .overlay(alignment: .topTrailing) {
                    if hasDot { Circle().fill(Palette.apricot).frame(width: 8, height: 8).offset(x: 6, y: -2) }
                }
            Text(title).trimType(.captionBold).lineLimit(1).minimumScaleFactor(0.75).padding(.horizontal, 4)
        }
        .foregroundStyle(colour).frame(maxWidth: .infinity, minHeight: 56).contentShape(Rectangle())
    }
}

/// What can be done with something that was put on the video.
private struct HeldTools: View {
    let editor: EditorModel

    var body: some View {
        ToolRow(smallest: 66) {
            button("Done", "checkmark", colour: Palette.brightMint) { editor.letGo() }
            if editor.heldSound != nil { button("Volume", "speaker.wave.2.fill") { editor.editHeld() } } else if case .text(let id) = editor.held {
                button("Edit", "pencil") { editor.editHeld() }
                button("Style", "paintpalette") { editor.panel = .style(id) }
            } else { button("Edit", "slider.horizontal.3") { editor.editHeld() } }
            if editor.held != .captions { button("Duplicate", "plus.square.on.square") { editor.duplicateHeld() } }
            button("Delete", "trash") { editor.deleteHeld() }
        }
    }

    private func button(_ title: String, _ symbol: String, colour: Color = .white, action: @escaping () -> Void) -> some View {
        Button(action: action) { ToolLabel(title: title, symbol: symbol, colour: colour) }.buttonStyle(.press).accessibilityIdentifier("held-\(title)")
    }
}

/// What can be done with the part that's lit up on the strip.
private struct PartTools: View {
    let editor: EditorModel
    let part: CutPart

    var body: some View {
        let id = part.segmentID
        let index = editor.place(of: id)
        ToolRow(smallest: 51) {
            button("Done", "checkmark", colour: Palette.brightMint) { editor.pick(nil) }
            button("Trim", "crop") { editor.sheet = .moment(id) }
            button("Split", "square.split.2x1") { editor.split() }
            button("Delete", "trash") { editor.deletePart() }
            Menu {
                Picker("Zoom", selection: Binding { editor.state.edits[id]?.zoom?.percent ?? 100 } set: { percent in
                    editor.apply([.zoom(id, percent == 100 ? nil : Zoom(percent: percent))], percent == 100 ? "Removed a zoom" : "Zoomed in")
                }) {
                    Text("No zoom").tag(100)
                    ForEach([110, 125, 150, 200], id: \.self) { Text("\($0)%").tag($0) }
                }
            } label: { ToolLabel(title: "Zoom", symbol: "plus.magnifyingglass", colour: editor.state.edits[id]?.zoom == nil ? .white : Palette.brightMint) }
                .accessibilityIdentifier("part-Zoom")
            Menu {
                Picker("Speed", selection: Binding { part.clip.speed ?? 100 } set: { editor.apply([.speed(id, $0)], "Changed the speed of a part") }) {
                    ForEach(Speed.choices, id: \.self) { Text(SpeedText.times($0)).tag($0) }
                }
            } label: { ToolLabel(title: "Speed", symbol: "gauge.with.needle", colour: part.clip.speed == nil ? .white : Palette.brightMint) }
                .accessibilityIdentifier("part-Speed")
            button("Adjust", "slider.horizontal.3", colour: editor.state.edits[id]?.light == nil ? .white : Palette.brightMint) { editor.adjust(onlyThisClip: true) }
            Menu {
                Button("Earlier", systemImage: "arrow.left") { editor.move(id, isEarlier: true) }.disabled((index ?? 0) == 0)
                Button("Later", systemImage: "arrow.right") { editor.move(id, isEarlier: false) }.disabled(index.map { $0 >= editor.movable.count - 1 } ?? true)
            } label: { ToolLabel(title: "Move", symbol: "arrow.left.arrow.right") }
                .accessibilityIdentifier("part-Move")
        }
    }

    private func button(_ title: String, _ symbol: String, colour: Color = .white, action: @escaping () -> Void) -> some View {
        Button(action: action) { ToolLabel(title: title, symbol: symbol, colour: colour) }.buttonStyle(.press).accessibilityIdentifier("part-\(title)")
    }
}

extension EditorModel.Panel {
    /// Text and sound only show their own small row while nothing is picked up. The tools for that thing come first.
    @MainActor func isOpen(over editor: EditorModel) -> Bool {
        switch self {
        case .text, .sound: editor.held == nil && editor.heldSound == nil
        default: true
        }
    }
}

extension SourceMaterial {
    /// There is sound, but no words could be read from any of it.
    var hasUnheardSpeech: Bool { assets.contains(where: \.hasAudio) && segments.allSatisfy(\.words.isEmpty) }
}

private struct Pill: View {
    let text: String
    var symbol: String?
    let isOn: Bool

    var body: some View {
        HStack(spacing: 6) {
            if let symbol { Image(systemName: symbol).font(.system(size: 13, weight: .semibold)) }
            Text(text).trimType(.captionBold).lineLimit(1).minimumScaleFactor(0.55)
        }
        .foregroundStyle(isOn ? Color(hex: 0x18191D) : .white)
        .padding(.horizontal, 10).frame(minHeight: 34)
        .background(isOn ? Palette.brightMint : Color.white.opacity(0.1), in: .rect(cornerRadius: 12, style: .continuous))
        .frame(minHeight: 44).contentShape(Rectangle())
    }
}

/// A tap switches. Holding plays the original until the finger lifts.
private struct CompareButton: View {
    let editor: EditorModel
    @State private var waiting: Task<Void, Never>?
    @State private var isHolding = false

    var body: some View {
        Pill(text: "Original", symbol: "eye", isOn: editor.isComparing)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in
                        guard waiting == nil else { return }
                        waiting = Task {
                            try? await Task.sleep(for: .milliseconds(280))
                            guard !Task.isCancelled, !editor.isComparing else { return }
                            isHolding = true
                            editor.compare(true, play: true)
                        }
                    }
                    .onEnded { _ in
                        waiting?.cancel()
                        waiting = nil
                        editor.compare(isHolding ? false : !editor.isComparing)
                        isHolding = false
                    }
            )
            .accessibilityElement(children: .ignore).accessibilityAddTraits(.isButton)
            .accessibilityLabel(editor.isComparing ? "Showing the original" : "Show the original")
            .accessibilityAction { editor.compare(!editor.isComparing) }
            .accessibilityIdentifier("compare")
    }
}
