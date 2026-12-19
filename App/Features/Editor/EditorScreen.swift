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
            prompt.padding(.top, 10)
            transport.padding(.horizontal, 15).padding(.top, 6)
            Filmstrip(editor: editor).padding(.horizontal, 21).padding(.top, 2)
            Color.white.opacity(0.09).frame(height: 1).padding(.horizontal, 15).padding(.top, 9)
            tools.padding(.horizontal, 8).padding(.top, 8).padding(.bottom, 4)
        }
        .background(Color(hex: 0x18191D).ignoresSafeArea())
        .environment(\.colorScheme, .dark)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .statusBarHidden()
        .sheet(item: $editor.sheet, onDismiss: editor.sheetDidClose) { sheet in
            switch sheet {
            case .pip: PipSheet(editor: editor)
            case .hooks: HooksSheet(editor: editor)
            case .cuts: CutsSheet(editor: editor)
            case .captions: CaptionsSheet(editor: editor)
            case .brief: BriefSheet(editor: editor)
            case .review: ReviewSheet(editor: editor)
            }
        }
        .onChange(of: editor.sheet) { if editor.sheet != nil { editor.player.pause() } }
        .onDisappear { editor.player.pause() }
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
            if editor.project.version.canRedo {
                CircleButton(symbol: "arrow.uturn.forward", label: "Redo", look: .plain) { editor.redo() }
            }
            Button { editor.app.path.append(.export(editor.project.id)) } label: {
                Text("Export").trimType(.bodyBold).foregroundStyle(Palette.onApricot).padding(.horizontal, 16).frame(minHeight: 40)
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
            let fills = editor.state.shape == .vertical
            let picture = ZStack {
                Palette.surround
                PlayerSurface(player: editor.player.player, fills: fills)
                if !editor.player.isPlaying, editor.player.isReady { PlayMark() }
                if let problem = editor.player.problem { Text(problem).trimType(.small).foregroundStyle(.white) }
            }
            .overlay(alignment: .topLeading) {
                if editor.isComparing { Chip(text: "Original", symbol: "film").padding(12) }
            }
            Button { editor.player.toggle() } label: {
                Group { if fills { picture.aspectRatio(9 / 16, contentMode: .fit) } else { picture } }
                    .clipShape(.rect(cornerRadius: 20, style: .continuous)).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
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
        if !items.isEmpty {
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
            Button { editor.compare(false) } label: { Pill(text: "Pip’s cut", isOn: !editor.isComparing) }
                .buttonStyle(.press).accessibilityAddTraits(editor.isComparing ? [] : .isSelected)
        }
    }

    private var tools: some View {
        let hasIssue = editor.project.briefResults.contains(where: \.needsAttention)
        return HStack(alignment: .top, spacing: 0) {
            tool("Ask Pip", "sparkles", .pip, colour: Palette.apricot)
            tool("Hooks", "square.3.layers.3d", .hooks)
            tool("Cuts", "scissors", .cuts)
            tool("Captions", "captions.bubble", .captions, colour: editor.state.captions.isOn ? Palette.brightMint : .white)
            tool("Brief", "list.clipboard", .brief, colour: hasIssue ? Palette.apricot : .white, hasDot: hasIssue)
        }
    }

    private func tool(_ title: String, _ symbol: String, _ sheet: EditorModel.Sheet, colour: Color = .white, hasDot: Bool = false) -> some View {
        Button { editor.sheet = sheet } label: {
            VStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 20, weight: .medium)).frame(height: 25)
                    .overlay(alignment: .topTrailing) {
                        if hasDot { Circle().fill(Palette.apricot).frame(width: 8, height: 8).offset(x: 6, y: -2) }
                    }
                Text(title).trimType(.captionBold).lineLimit(1).minimumScaleFactor(0.75)
            }
            .foregroundStyle(colour).frame(maxWidth: .infinity, minHeight: 56).contentShape(Rectangle())
        }
        .buttonStyle(.press).disabled(!editor.missing.isEmpty)
        .accessibilityLabel(hasDot ? "\(title), needs a look" : title).accessibilityIdentifier("tool-\(title)")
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
        Pill(text: editor.isComparing ? "Original" : "Compare", symbol: "eye", isOn: editor.isComparing)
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
            .accessibilityLabel(editor.isComparing ? "Showing the original" : "Compare with the original")
            .accessibilityAction { editor.compare(!editor.isComparing) }
            .accessibilityIdentifier("compare")
    }
}
