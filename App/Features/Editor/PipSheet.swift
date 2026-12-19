import AVFoundation
import SwiftUI
import TrimCore
import TrimMedia

/// Ask for a change in plain words. Pip shows it playing before anything is applied.
struct PipSheet: View {
    let editor: EditorModel
    @Environment(\.dismiss) private var dismiss
    @State private var request = ""
    @State private var reply: PipReply?
    @State private var picked: PipSuggestion?
    /// What the online Pip would do, and the lines the creator wants to keep after all.
    @State private var plan: PipPlan?
    @State private var kept: Set<WordID> = []
    @State private var thinking: Task<Void, Never>?
    @State private var isOffline = false
    @State private var dictation = Dictation()
    @FocusState private var isWriting: Bool

    var body: some View {
        SheetPage(title: picked == nil && plan == nil ? "Ask Pip" : "Pip’s suggestion") {
            if picked != nil || plan != nil { suggestion(picked) } else { ask }
        }
        .onDisappear { dictation.stop(); thinking?.cancel() }
        .onChange(of: dictation.text) { if !dictation.text.isEmpty { request = dictation.text } }
    }

    // MARK: Asking

    @ViewBuilder private var ask: some View {
        HStack(spacing: 13) {
            Token(image: "TrimPipDirector", tint: .peach)
            VStack(alignment: .leading, spacing: 2) {
                Text("What would you change?").trimType(.bodyBold).foregroundStyle(Palette.text)
                Text("Say it your way, or try one below.").trimType(.small).foregroundStyle(Palette.dim)
            }
        }
        .padding(.bottom, 12)
        HStack(spacing: 8) {
            TextField("Describe an edit", text: $request, axis: .vertical).trimType(.body).lineLimit(1...4).focused($isWriting)
                .submitLabel(.send).accessibilityIdentifier("pip-request")
                .onChange(of: request) {
                    // The return key sends, even though the field can grow.
                    if request.last == "\n" { request.removeLast(); send() }
                }
            Button(dictation.isListening ? "Stop dictating" : "Dictate", systemImage: dictation.isListening ? "stop.fill" : "mic.fill") {
                Task { await dictation.toggle(editor.app.preferences.locale) }
            }
            .labelStyle(.iconOnly).foregroundStyle(dictation.isListening ? Palette.critical : Palette.dim).frame(minWidth: 40, minHeight: 44)
            Button("Send", systemImage: "arrow.up", action: send).labelStyle(.iconOnly).font(.system(size: 17, weight: .bold))
                .foregroundStyle(Palette.onApricot).frame(width: 38, height: 38).background(Palette.apricot, in: .circle).frame(minHeight: 44)
                .disabled(request.trimmingCharacters(in: .whitespaces).isEmpty || thinking != nil).accessibilityIdentifier("pip-send")
        }
        .padding(.leading, 16).padding(.trailing, 8).padding(.vertical, 5)
        .background(Palette.card, in: .rect(cornerRadius: 20, style: .continuous))
        if let problem = dictation.problem { Notice(text: problem).padding(.top, 10) }

        if editor.app.thinker != nil { quickButtons.padding(.top, 10) }
        answer.padding(.top, 12)

        ListBox {
            ForEach(ideas, id: \.text) { idea in
                ActionRow(idea.text, token: Token(idea.symbol)) { request = idea.text; send() }
            }
        }
        .padding(.top, 12)
        Text(editor.app.thinker == nil ? "Pip works on your iPhone. Nothing you type leaves it."
            : "Simple requests stay on your iPhone. For the rest, Pip sends your request and the words that were said, never the video.")
            .trimType(.small).foregroundStyle(Palette.dim).multilineTextAlignment(.center).frame(maxWidth: .infinity).padding(.top, 14)
    }

    private static let quick = [("Punchier", "Make it punchier"), ("Less rambling", "Cut the parts where I ramble"),
                                ("Shorter", "Make it shorter"), ("Stronger start", "Make the start stronger")]

    private var quickButtons: some View {
        Flow(spacing: 8) {
            ForEach(Self.quick, id: \.0) { title, wish in
                Button { request = wish; think(wish) } label: {
                    Text(title).trimType(.smallBold).foregroundStyle(Palette.onPeach).padding(.horizontal, 13).frame(minHeight: 38)
                        .background(Palette.peach, in: .capsule).frame(minHeight: 44)
                }
                .buttonStyle(.press).disabled(thinking != nil).accessibilityIdentifier("pip-\(title)")
            }
        }
    }

    @ViewBuilder private var answer: some View {
        if thinking != nil {
            HStack(spacing: 10) {
                ProgressView()
                Text("Pip is reading what you said…").trimType(.body).foregroundStyle(Palette.dim)
            }
            .frame(minHeight: 44).accessibilityElement(children: .combine).accessibilityIdentifier("pip-thinking")
        } else if isOffline {
            Notice(text: "Pip couldn’t get an answer. Check your internet and try again. Simple requests, such as “tighten the pauses”, work without it.", tone: .calm)
                .accessibilityIdentifier("pip-answer")
        } else { localAnswer }
    }

    @ViewBuilder private var localAnswer: some View {
        switch reply {
        case .choose(let question, let options):
            Text(question).trimType(.bodyBold).foregroundStyle(Palette.text).padding(.bottom, 8)
            ListBox {
                ForEach(options) { option in
                    ActionRow(option.title, detail: option.note) { picked = option }
                }
            }
        case .answer(let text): Notice(text: text, tone: .calm).accessibilityIdentifier("pip-answer")
        case .notUnderstood: Notice(text: "Pip doesn’t know that one yet. Name one change, such as “tighten the pauses”.", tone: .calm).accessibilityIdentifier("pip-answer")
        case .suggestion, .undo, nil: EmptyView()
        }
    }

    /// Only things that would really change this cut.
    private var ideas: [(text: String, symbol: String)] {
        var ideas: [(text: String, symbol: String)] = []
        let pip = PipInterpreter(project: editor.project)
        func offer(_ text: String, _ symbol: String) {
            switch pip.reply(to: text) {
            case .suggestion, .choose: ideas.append((text, symbol))
            default: break
            }
        }
        if let hook = editor.project.hook, hook.count > 1 { offer(hook.number == 1 ? "Use my second opening" : "Use my first opening", "square.3.layers.3d") }
        offer("Tighten the pauses", "scissors")
        offer(editor.state.captions.isOn ? "Take the captions off" : "Put captions on", "captions.bubble")
        if let limit = [60, 30, 15].first(where: { editor.timeline.duration.seconds > Double($0) }) { offer("Make this under \(limit) seconds", "timer") }
        if let quiet = editor.state.report(in: editor.material).first(where: { $0.segment.kind == .action && !$0.isInCut && !$0.segment.title.isEmpty }) {
            offer("Bring back \(quiet.segment.title.lowercased())", "arrow.uturn.backward")
        }
        offer("Zoom in on the opening", "plus.magnifyingglass")
        return Array(ideas.prefix(4))
    }

    private func send() {
        isWriting = false
        dictation.stop()
        let text = request.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let found = PipInterpreter(project: editor.project).reply(to: text)
        isOffline = false
        // Without an answer from online, what the phone itself made of it is still there.
        if !found.isCertain(for: text), editor.app.thinker != nil { return think(text, otherwise: found) }
        show(found)
    }

    private func show(_ found: PipReply) {
        reply = found
        switch found {
        case .suggestion(let suggestion): picked = suggestion
        case .undo:
            editor.undo()
            dismiss()
        default: break
        }
    }

    /// Asks online. Whatever comes back is only a suggestion until the creator applies it.
    private func think(_ text: String, otherwise local: PipReply? = nil) {
        guard let thinker = editor.app.thinker, thinking == nil else { return }
        isWriting = false
        dictation.stop()
        let project = editor.project
        let lines = PipQuestion.lines(of: project)
        guard !lines.isEmpty else { return reply = .answer("No words could be read from this video, so there’s nothing for Pip to go on.") }
        (reply, isOffline) = (nil, false)
        thinking = Task {
            let answer = await thinker.answer(to: text, about: lines)
            guard !Task.isCancelled else { return }
            thinking = nil
            switch answer.flatMap({ PipQuestion.read($0, to: text, about: lines, in: project) }) {
            case .plan(let found):
                (plan, kept) = (found, [])
                picked = PipQuestion.suggestion(found, keeping: [], in: project)
            case .say(let words): reply = .answer(words)
            case nil:
                if let local, local != .notUnderstood { show(local) } else { isOffline = true }
            }
        }
    }

    // MARK: Deciding

    @ViewBuilder private func suggestion(_ suggestion: PipSuggestion?) -> some View {
        if let plan, suggestion == nil {
            Text(plan.say).trimType(.action).foregroundStyle(Palette.text).padding(.bottom, 10)
            cuts(plan)
            Text("Nothing is left to change.").trimType(.small).foregroundStyle(Palette.dim).padding(.top, 10)
            Button("Change request") { startOver() }.buttonStyle(.soft).padding(.top, 10)
        } else if let suggestion, let preview = try? editor.project.preview(suggestion.proposal) {
            SheetCopy("Preview the change before applying. You can undo it later.")
            MiniPlayer(plan: editor.plan(for: preview.state, material: preview.material),
                       start: firstChange(preview), height: 250)
                .padding(.bottom, 12)
            Text(suggestion.title).trimType(.action).foregroundStyle(Palette.text).accessibilityIdentifier("pip-title")
            Text(effect(preview)).trimType(.small).foregroundStyle(Palette.dim).padding(.top, 3)
            if let plan { cuts(plan).padding(.top, 12) }
            if let note = suggestion.note { Notice(text: note, tone: .calm).padding(.top, 10) }
            if let lost = newlyMissing(preview) { Notice(text: "This would leave out something your brief asks for: \(lost).").padding(.top, 10) }
            Button("Apply edit") { if editor.accept(suggestion.proposal, suggestion.title) { dismiss() } }
                .buttonStyle(.primary).padding(.top, 14).accessibilityIdentifier("pip-apply")
            Button("Change request") { startOver() }.buttonStyle(.soft).padding(.top, 10)
        } else {
            SheetCopy("The edit has changed since. Ask again.")
            Button("Ask again") { startOver(); reply = nil }.buttonStyle(.primary)
        }
    }

    private func startOver() { (picked, plan, kept) = (nil, nil, []) }

    /// The exact lines that would go, each with a tick the creator can take off.
    @ViewBuilder private func cuts(_ plan: PipPlan) -> some View {
        if !plan.cuts.isEmpty {
            Text("Pip would cut these. Untick any you want to keep.").trimType(.small).foregroundStyle(Palette.dim).padding(.bottom, 8)
            ListBox {
                ForEach(plan.cuts) { line in
                    let goes = !kept.contains(line.id)
                    Button { keep(line, goes) } label: {
                        HStack(spacing: 12) {
                            Image(systemName: goes ? "checkmark.circle.fill" : "circle").font(.system(size: 22)).foregroundStyle(goes ? Palette.action : Palette.dim)
                            Text(line.text).trimType(.body).strikethrough(goes).foregroundStyle(goes ? Palette.dim : Palette.text)
                                .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.vertical, 10).frame(minHeight: 48).contentShape(Rectangle())
                    }
                    .buttonStyle(.press).rowLine()
                    .accessibilityLabel(line.text).accessibilityValue(goes ? "Will be cut" : "Stays").accessibilityIdentifier("pip-line-\(line.id)")
                }
            }
            if plan.locked > 0 {
                Text("\(TimeText.count(plan.locked, "protected line")) left alone.").trimType(.small).foregroundStyle(Palette.dim).padding(.top, 8)
            }
        }
    }

    private func keep(_ line: SpokenSentence, _ stays: Bool) {
        guard let plan else { return }
        Feedback.send(.choice)
        if stays { kept.insert(line.id) } else { kept.remove(line.id) }
        picked = PipQuestion.suggestion(plan, keeping: kept, in: editor.project)
    }

    private func effect(_ preview: ProposalPreview) -> String {
        let (before, after) = (TimeText.clock(preview.before), TimeText.clock(preview.after))
        return before == after ? "Stays \(after) long" : "\(before) becomes \(after)"
    }

    private func newlyMissing(_ preview: ProposalPreview) -> String? {
        let now = Set(editor.project.briefResults.filter(\.needsAttention).map(\.requirement.id))
        return preview.results.first { $0.needsAttention && !now.contains($0.requirement.id) }?.requirement.title
    }

    /// A second before the first place where the two cuts differ, so the change is the first thing to watch.
    private func firstChange(_ preview: ProposalPreview) -> Double {
        let (old, new) = (editor.timeline.clips, preview.state.timeline(in: preview.material).clips)
        let same = zip(old, new).prefix { $0 == $1 }.count
        guard same < new.count, same > 0 else { return 0 }
        return max(0, new[same].start.seconds - 1)
    }
}

/// Turns speech into text on the phone, for asking Pip out loud.
@MainActor @Observable
final class Dictation {
    private(set) var text = ""
    private(set) var isListening = false
    private(set) var problem: String?
    @ObservationIgnored private let engine = AVAudioEngine()
    @ObservationIgnored private var listener: LiveListener?

    func toggle(_ locale: Locale) async {
        if isListening { return stop() }
        (problem, text) = (nil, "")
        guard await AVCaptureDevice.requestAccess(for: .audio), await SpeechPermission.request() else {
            problem = "Dictation needs the microphone and speech recognition. You can allow both in Settings."
            return
        }
        let listener = LiveListener(locale: locale) { [weak self] heard in Task { @MainActor in self?.text = heard } }
        guard let listener else {
            problem = "Your iPhone can’t transcribe this language by itself yet. Type instead."
            return
        }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .measurement, options: [.duckOthers, .defaultToSpeaker])
            try session.setActive(true)
            let input = engine.inputNode
            let format = input.outputFormat(forBus: 0)
            guard format.sampleRate > 0, format.channelCount > 0 else { throw CocoaError(.featureUnsupported) }
            input.removeTap(onBus: 0)
            input.installTap(onBus: 0, bufferSize: 2048, format: format) { buffer, _ in listener.append(buffer) }
            engine.prepare()
            try engine.start()
            listener.start()
            (self.listener, isListening) = (listener, true)
        } catch { problem = "The microphone isn’t available right now." }
    }

    func stop() {
        guard isListening else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        listener?.stop()
        (listener, isListening) = (nil, false)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}
