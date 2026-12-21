import SwiftUI
import TrimCore
import TrimMedia

/// The last look before any work starts: which clips, how much of each, in what order, and what it costs.
struct ReviewScreen: View {
    /// Something filmed in the app, which is the only copy there is.
    private enum Erasing: Equatable { case clip(AssetID), hook(AssetID) }

    @Environment(AppModel.self) private var app
    @State private var isPicking = false
    @State private var isConfirmingExit = false
    @State private var asksAboutAI = false
    @State private var problem: String?
    @State private var erasing: Erasing?
    @State private var playing: PreviewRequest?
    /// The language Preferences leads to, by name.
    @State private var usual = "Same as iPhone"
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        @Bindable var app = app
        Page(title: app.draft.clips.count == 1 ? "Your clip" : "Your clips") {
            if app.draft.clips.isEmpty {
                ContentUnavailableView("No clips yet", systemImage: "film", description: Text("Add a video to start.")).padding(.vertical, 40)
            }
            ForEach(Array(app.draft.clips.enumerated()), id: \.element.id) { index, clip in
                ClipCard(number: index + 1, count: app.draft.clips.count, clip: binding(for: clip.id),
                         play: { playing = PreviewRequest(clips: [(app.original(clip.job.asset), clip.job.selection)], shape: clip.shape) },
                         move: { move(clip.id, by: $0) }, remove: {
                             let losesHooks = app.draft.clips.count == 1 && app.draft.hooks != nil
                             if clip.job.asset.origin == .recorded || losesHooks { erasing = .clip(clip.id) } else { remove(clip.id) }
                         })
                    .padding(.bottom, 12)
            }
            Button("Add another clip", systemImage: "plus") { isPicking = true }.buttonStyle(.soft).disabled(app.importing != nil)
            if let importing = app.importing {
                HStack { ProgressView(); Text("Bringing in \(TimeText.count(importing.total, "video"))…").trimType(.small).foregroundStyle(Palette.dim) }
                    .padding(.top, 10)
            }
            if let problem { Notice(text: problem).padding(.top, 10) }

            if app.draft.clips.count > 1 {
                SectionTitle("What should Pip make?")
                ListBox {
                    option("Combine into one video", "In the order above", isOn: app.draft.combines) { app.draft.combines = true }
                    option("Edit each separately", "\(app.draft.clips.count) projects, one at a time", isOn: !app.draft.combines) { app.draft.combines = false }
                }
            }
            if let hooks = app.draft.hooks {
                SectionTitle(hooks.count == 1 ? "Your other hook" : "Your other hooks")
                ListBox { ForEach(Array(hooks.enumerated()), id: \.element.id) { index, hook in row(index + 2, hook) } }
                Text("Same video, different first line. You pick one in the editor.").trimType(.small).foregroundStyle(Palette.dim).padding(.top, 8)
            }
            SectionTitle("Goes with it")
            ListBox {
                LanguageRow(title: "Speaking", detail: "This video only", automatic: usual, selection: $app.draft.language)
                    .accessibilityIdentifier("speaking")
                attachment("Script", app.draft.script.map { "\(TimeText.count(ScriptFollower.lines(of: $0).count, "line"))" } ?? "Optional. Helps Pip pick the right take",
                           token: Token(image: "TrimCue", tint: .mint), isSet: app.draft.script != nil, open: .script) { app.draft.script = nil }
                attachment("Brand brief", app.draft.brief.map { TimeText.count($0.requirements.count, "check") } ?? "Optional. Scout checks the cut against it",
                           token: Token(image: "TrimScout", tint: .lilac), isSet: app.draft.brief != nil, open: .brief) { app.draft.brief = nil }
            }
        } footer: {
            footer
        }
        .videoPicker(isPresented: $isPicking) { items in Task { problem = await app.importVideos(items) } }
        .sheet(item: $playing) { PreviewSheet(request: $0) }
        .alert("Let Pip use AI?", isPresented: $asksAboutAI) {
            Button("Not now", role: .cancel) { app.preferences.letsPipUseAI = false; start() }
            Button("Sure") { app.preferences.letsPipUseAI = true; start() }
        } message: { Text("He sends the words you say to an AI service, never your video.") }
        .confirmationDialog(erasing.map(question) ?? "", isPresented: Binding { erasing != nil } set: { if !$0 { erasing = nil } }, titleVisibility: .visible, presenting: erasing) { what in
            Button("Erase", role: .destructive) {
                switch what {
                case .clip(let id): remove(id)
                case .hook(let id): withAnimation(.trimQuick) { app.removeDraftHook(id) }
                }
            }
        } message: { _ in Text("It can’t be brought back.") }
        .task(id: app.preferences.language) {
            let locale = app.preferences.locale
            if let found = await Task.detached(operation: { await DeviceListener.match(for: locale) }).value { usual = LanguageRow.name(found) }
        }
    }

    private func question(_ what: Erasing) -> String {
        guard case .clip = what else { return "Erase this hook?" }
        guard app.draft.clips.count == 1, let hooks = app.draft.hooks else { return "Erase this clip?" }
        return hooks.count == 1 ? "Erase this clip and its other hook?" : "Erase this clip and its other hooks?"
    }

    /// With several videos, it has to be clear which one a hook is for.
    private func detail(_ hook: JobClip) -> String {
        let length = TimeText.clock(hook.selection.duration)
        guard !app.draft.combines, app.draft.clips.count > 1 else { return length }
        let home = app.draft.clips.firstIndex { $0.id == app.draft.hookHomes?[hook.id] } ?? 0
        return "\(length) · for clip \(home + 1)"
    }

    private func row(_ number: Int, _ hook: JobClip) -> some View {
        HStack(spacing: 0) {
            Button { playing = PreviewRequest(title: "Hook \(number)", clips: [(app.original(hook.asset), hook.selection)], shape: app.draft.clips.first?.shape ?? .vertical) } label: {
                RowLabel(token: Token("play.fill", tint: .peach), title: "Hook \(number)", detail: detail(hook)) { EmptyView() }
            }
            .buttonStyle(.press).accessibilityLabel("Play hook \(number)")
            Button("Remove hook \(number)", systemImage: "xmark.circle.fill") { erasing = .hook(hook.id) }
                .labelStyle(.iconOnly).foregroundStyle(Palette.dim).frame(minWidth: 44, minHeight: 44)
        }
        .rowLine()
    }

    @ViewBuilder private var footer: some View {
        if !app.draft.clips.isEmpty {
            VStack(spacing: 9) {
                if let shortage { Notice(text: shortage) }
                Text(summary).trimType(.small).foregroundStyle(Palette.dim).multilineTextAlignment(.center)
                Button(app.draft.clips.count > 1 && !app.draft.combines ? "Make \(app.draft.clips.count) cuts" : "Make my cut", action: start)
                    .buttonStyle(.primary).disabled(shortage != nil).accessibilityIdentifier("make-cut")
            }
            .padding(.top, 10)
        }
    }

    private var summary: String {
        let cost = app.ledger.cost(of: app.draft.spans)
        let footage = "\(TimeText.clock(app.draft.duration)) of footage"
        if app.checksPlan, let left = app.timeLeft {
            return cost == .zero ? "\(footage) · already counted" : "\(footage) · uses \(TimeText.clock(cost)) of your \(TimeText.clock(left)) left"
        }
        return footage
    }

    private var shortage: String? {
        guard case .notEnough(let needed, let left) = app.blocker(for: app.draft.spans) else { return nil }
        return "This needs \(TimeText.clock(needed)) and you have \(TimeText.clock(left)) left. Trim a clip or remove one."
    }

    private func start() {
        // A plan comes first. Then this is asked once, before any words are read.
        if app.asksAboutAI, app.blocker(for: app.draft.spans) == nil { return asksAboutAI = true }
        do {
            try app.startCutting()
        } catch UsageError.needsPlan {
            app.askForPlan { start() }
        } catch { problem = "That couldn’t start. Try again." }
    }

    private func binding(for id: AssetID) -> Binding<Draft.Clip> {
        Binding {
            app.draft.clips.first { $0.id == id } ?? Draft.Clip(job: JobClip(asset: SourceAsset(id: id, fileName: "", duration: .zero, hasAudio: false)), shape: .vertical)
        } set: { clip in
            if let index = app.draft.clips.firstIndex(where: { $0.id == id }) { app.draft.clips[index] = clip }
        }
    }

    private func move(_ id: AssetID, by step: Int) {
        guard let index = app.draft.clips.firstIndex(where: { $0.id == id }), app.draft.clips.indices.contains(index + step) else { return }
        Feedback.send(.choice)
        withAnimation(.trimQuick) { app.draft.clips.swapAt(index, index + step) }
    }

    private func remove(_ id: AssetID) {
        withAnimation(.trimQuick) { app.draft.clips.removeAll { $0.id == id } }
        if app.draft.clips.isEmpty { app.discardDraftClips() }
    }

    private func option(_ title: String, _ detail: String, isOn: Bool, choose: @escaping () -> Void) -> some View {
        Button { Feedback.send(.choice); choose() } label: {
            RowLabel(token: nil, title: title, detail: detail) {
                Image(systemName: isOn ? "largecircle.fill.circle" : "circle").font(.system(size: 22)).foregroundStyle(isOn ? Palette.action : Palette.dim)
                    .accessibilityHidden(true)
            }
        }
        .buttonStyle(.press).rowLine().accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func attachment(_ title: String, _ detail: String, token: Token, isSet: Bool, open route: AppModel.Route, remove: @escaping () -> Void) -> some View {
        HStack(spacing: 0) {
            Button { app.path.append(route) } label: { RowLabel(token: token, title: title, detail: detail) { EmptyView() } }.buttonStyle(.press)
            if isSet {
                Button("Remove \(title.lowercased())", systemImage: "xmark.circle.fill", action: remove)
                    .labelStyle(.iconOnly).foregroundStyle(Palette.dim).frame(minWidth: 44, minHeight: 44)
            } else {
                Image(systemName: "chevron.right").font(.system(size: 15, weight: .semibold)).foregroundStyle(Palette.dim).accessibilityHidden(true)
            }
        }
        .rowLine()
    }
}

private struct ClipCard: View {
    let number: Int
    let count: Int
    @Binding var clip: Draft.Clip
    let play: () -> Void
    let move: (Int) -> Void
    let remove: () -> Void
    @Environment(AppModel.self) private var app

    var body: some View {
        let url = app.original(clip.job.asset)
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 13) {
                Button(action: play) {
                    FrameImage(url: url, time: clip.job.selection.start + .milliseconds(300), height: 92)
                        .frame(width: 66, height: 88).clipShape(.rect(cornerRadius: 13, style: .continuous))
                        .overlay { Image(systemName: "play.fill").font(.system(size: 15)).foregroundStyle(.white).padding(10).background(.black.opacity(0.45), in: .circle) }
                        .overlay(alignment: .topLeading) {
                            if count > 1 {
                                Text("\(number)").trimType(.captionBold).foregroundStyle(Palette.ink).frame(width: 23, height: 23)
                                    .background(Palette.brightMint, in: .circle).offset(x: -5, y: -5)
                            }
                        }
                }
                .buttonStyle(.press).accessibilityLabel("Play clip \(number)")
                VStack(alignment: .leading, spacing: 3) {
                    Text("Clip \(number)").trimType(.bodyBold).foregroundStyle(Palette.text)
                    Text(isWhole ? TimeText.clock(clip.job.asset.duration) : "\(TimeText.clock(clip.job.selection.duration)) of \(TimeText.clock(clip.job.asset.duration))")
                        .trimType(.small).foregroundStyle(Palette.dim).monospacedDigit()
                    if !clip.job.asset.hasAudio { Text("No sound").trimType(.small).foregroundStyle(Palette.onPeach) }
                }
                Spacer(minLength: 0)
                HStack(spacing: 0) {
                    if count > 1 {
                        icon("arrow.up", "Move clip \(number) earlier") { move(-1) }.disabled(number == 1).opacity(number == 1 ? 0.3 : 1)
                        icon("arrow.down", "Move clip \(number) later") { move(1) }.disabled(number == count).opacity(number == count ? 0.3 : 1)
                    }
                    icon("trash", "Remove clip \(number)", action: remove)
                }
            }
            RangeStrip(url: url, bounds: MediaRange(start: .zero, end: clip.job.asset.duration), selection: $clip.job.selection, minimum: 1)
        }
        .padding(14)
        .background(Palette.card, in: .rect(cornerRadius: 22, style: .continuous))
    }

    private var isWhole: Bool { clip.job.selection.duration == clip.job.asset.duration }

    private func icon(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(label, systemImage: symbol, action: action).labelStyle(.iconOnly).font(.system(size: 16, weight: .semibold))
            .foregroundStyle(Palette.text).frame(width: 44, height: 44)
    }
}
