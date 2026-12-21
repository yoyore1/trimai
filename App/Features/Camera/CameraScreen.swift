import AVFoundation
import PhotosUI
import SwiftUI
import TrimCore
import TrimMedia

struct CameraScreen: View {
    let purpose: AppModel.Camera
    @Environment(AppModel.self) private var app
    @State private var model: CameraModel?

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let model { CameraContent(purpose: purpose, model: model) }
        }
        .statusBarHidden()
        .onAppear {
            model = model ?? CameraModel(purpose: purpose, script: app.draft.script, locale: app.locale(language), preferences: app.preferences, storage: app.storage)
            UIApplication.shared.isIdleTimerDisabled = true
        }
        .onDisappear {
            model?.close()
            UIApplication.shared.isIdleTimerDisabled = false
        }
    }

    private var language: String? {
        switch purpose {
        case .pickup(let id, _), .hook(let id): app.project(id)?.language
        case .newVideo, .rehearsal: app.draft.language
        }
    }
}

private struct CameraContent: View {
    let purpose: AppModel.Camera
    @Bindable var model: CameraModel
    @Environment(AppModel.self) private var app
    @Environment(\.allowsMotion) private var allowsMotion
    @State private var isEditingScript = false
    @State private var isPicking = false
    @State private var isImporting = false
    @State private var showsScript = true
    @State private var hasDarkCard = false
    @State private var cardOffset: CGFloat = 0
    @GestureState private var drag: CGFloat = 0

    var body: some View {
        ZStack {
            backdrop
            if case .blocked(let error) = model.phase {
                CameraBlocked(error: error, isWorking: isImporting) { isPicking = true }
            } else {
                VStack(spacing: 0) {
                    topBar
                    if showsScript, model.hasScript { scriptCard }
                    Spacer(minLength: 12)
                    bottom
                }
                .padding(.horizontal, 16)
                if case .counting(let number) = model.phase {
                    Text("\(number)").trimType(.display, size: 130).foregroundStyle(.white).shadow(radius: 18).allowsHitTesting(false)
                }
            }
        }
        .overlay(alignment: .topLeading) {
            if case .blocked = model.phase { CircleButton(symbol: "xmark", label: "Close camera", look: .glass, action: leave).disabled(isImporting).padding(.leading, 16).padding(.top, 8) }
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .toasts()
        .task { await model.open() }
        .sheet(isPresented: $isEditingScript) {
            ScriptSheet(text: app.draft.script ?? "") { app.draft.script = $0; model.setScript($0) }
        }
        .sheet(isPresented: $model.isReviewing, onDismiss: { if model.isOfferingHook { showReview() } }) { TakesSheet(purpose: purpose, model: model) }
        .videoPicker(isPresented: $isPicking, limit: model.pickupLine == nil && !model.isHook ? 20 : 1, importInstead)
    }

    // MARK: Picture

    @ViewBuilder private var backdrop: some View {
        Group {
            if model.isRehearsing {
                if let clip = Sample.clip {
                    FrameImage(url: clip, time: .milliseconds(11_500), height: 852)
                } else {
                    LinearGradient(colors: [Color(hex: 0x4A3327), Color(hex: 0x17110E)], startPoint: .top, endPoint: .bottom)
                }
            } else {
                CameraPreview(session: model.session)
            }
        }
        .overlay {
            LinearGradient(stops: [.init(color: .black.opacity(0.46), location: 0), .init(color: .clear, location: 0.6),
                                   .init(color: .black.opacity(0.66), location: 1)], startPoint: .top, endPoint: .bottom)
        }
        .ignoresSafeArea().accessibilityHidden(true)
    }

    // MARK: Top

    private var topBar: some View {
        HStack {
            CircleButton(symbol: "xmark", label: model.isRehearsing ? "Exit rehearsal" : "Close camera", look: .glass, action: leave)
                .opacity(model.isFilming ? 0 : 1).disabled(model.isFilming)
            Spacer()
            status
            Spacer()
            CircleButton(symbol: "doc.text", label: model.hasScript ? "Edit script" : "Add a script", look: .glass) { isEditingScript = true }
                .opacity(canEditScript ? 1 : 0).disabled(!canEditScript)
        }
        .frame(minHeight: 60)
    }

    private var canEditScript: Bool { !model.isFilming && model.pickupLine == nil && !model.isHook }

    private var status: some View {
        Group {
            if case .filming(let start) = model.phase {
                TimelineView(.periodic(from: start, by: 0.5)) { now in
                    HStack(spacing: 7) {
                        Circle().fill(Color(hex: 0xFF443B)).frame(width: 9, height: 9)
                        Text(TimeText.clock(max(0, now.date.timeIntervalSince(start)))).monospacedDigit()
                    }
                }
                .accessibilityElement(children: .combine).accessibilityLabel(model.isRehearsing ? "Rehearsing" : "Recording")
            } else {
                Text(title)
            }
        }
        .trimType(.smallBold).foregroundStyle(.white).padding(.horizontal, 14).frame(minHeight: 34)
        .background(Color(hex: 0x181415).opacity(0.5), in: .capsule)
    }

    private var title: String {
        if model.isRehearsing { return "Rehearsal" }
        if model.phase == .starting { return "Starting…" }
        if model.pickupLine != nil { return "Missing line" }
        if model.isHook, model.takes.isEmpty { return "Another hook" }
        return model.takes.isEmpty ? "Ready" : TimeText.count(model.takes.count, "take")
    }

    // MARK: Script

    /// Sits right under the lens, so reading it still looks like eye contact. It can be dragged out of the way.
    /// It scrolls like a teleprompter: the line being said stays in one place, the last one fades above it and the next one waits below.
    private var scriptCard: some View {
        let line = model.follower.currentLine
        return VStack(spacing: 6) {
            ScriptReel(line: line) {
                Text("A").trimType(.section, size: app.preferences.scriptSize).hidden().accessibilityHidden(true)
                ForEach(Array(model.follower.lines.enumerated()), id: \.offset) { index, text in scriptLine(text, index - line) }
            }
            .mask {
                LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.14), .init(color: .black, location: 0.84),
                                       .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom)
            }
            followSwitch
        }
        .multilineTextAlignment(.center).frame(maxWidth: .infinity).padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 10)
        .background(Color(hex: 0x191619).opacity(hasDarkCard ? 0.94 : 0.72), in: .rect(cornerRadius: 22, style: .continuous))
        .offset(y: min(max(cardOffset + drag, 0), 300))
        .gesture(DragGesture(minimumDistance: 8).updating($drag) { value, drag, _ in drag = value.translation.height }
            .onEnded { cardOffset = min(max(cardOffset + $0.translation.height, 0), 300) })
        .animation(allowsMotion ? .smooth(duration: 0.45) : nil, value: line)
        .padding(.top, 2)
    }

    /// How far a line is from the one being said: -1 is the last one, 1 the next. Every line is the same kind of view, so it slides instead of jumping.
    private func scriptLine(_ text: String, _ distance: Int) -> some View {
        let words = text.split(whereSeparator: \.isWhitespace), said = distance == 0 ? model.follower.wordsSaid : 0
        let colour = distance == 0 ? Palette.brightMint : .white.opacity(distance < 0 ? 0.4 : 0.75)
        return (Text(words.prefix(said).joined(separator: " ")).foregroundStyle(colour.opacity(0.45))
            + Text(said > 0 && said < words.count ? " " : "") + Text(words.dropFirst(said).joined(separator: " ")).foregroundStyle(colour))
            .trimType(.section, size: app.preferences.scriptSize).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity)
            .contentShape(Rectangle()).onTapGesture { if abs(distance) == 1 { model.step(distance) } }
            .accessibilityElement(children: .ignore).accessibilityHidden(abs(distance) > 1)
            .accessibilityLabel("\(distance == 0 ? "Current" : distance < 0 ? "Last" : "Next") line: \(text)")
            .accessibilityAddTraits(distance == 0 ? .isStaticText : .isButton).accessibilityIdentifier(distance == 0 ? "current-line" : "script-line")
    }

    private var followSwitch: some View {
        let isOn = model.followsVoice
        return Button { Task { await model.follow(!isOn) } } label: {
            HStack(spacing: 6) {
                Image(systemName: isOn ? "mic.fill" : "mic.slash.fill").font(.system(size: 13, weight: .semibold))
                Text("Follow my voice: \(isOn ? "On" : "Off")").trimType(.smallBold).lineLimit(1).minimumScaleFactor(0.7)
            }
            .foregroundStyle(isOn ? Palette.ink : .white).padding(.horizontal, 13).frame(minHeight: 30)
            .background(isOn ? Palette.brightMint : .white.opacity(0.18), in: .capsule).frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.press).disabled(model.isBusy)
        .accessibilityLabel("Follow my voice").accessibilityValue(isOn ? "On" : "Off").accessibilityIdentifier("follow-voice")
    }

    private var scriptControls: some View {
        HStack(spacing: 8) {
            Button { showsScript.toggle() } label: {
                glassPill { Image("TrimCue").resizable().scaledToFit().frame(width: 24, height: 24) } text: { showsScript ? "Hide script" : "Show script" }
            }
            .buttonStyle(.press)
            if showsScript {
                Menu {
                    Button("Bigger text", systemImage: "textformat.size.larger") { app.preferences.scriptSize = min(app.preferences.scriptSize + 3, 37) }
                    Button("Smaller text", systemImage: "textformat.size.smaller") { app.preferences.scriptSize = max(app.preferences.scriptSize - 3, 16) }
                    Toggle("Darker background", systemImage: "circle.lefthalf.filled", isOn: $hasDarkCard)
                    Toggle(model.isRehearsing && !model.followsVoice ? "Pause scrolling" : "Pause following", systemImage: "pause", isOn: $model.isScriptPaused)
                } label: {
                    Image(systemName: model.isScriptPaused ? "pause.fill" : "textformat.size").font(.system(size: 16, weight: .semibold)).foregroundStyle(.white)
                        .frame(width: 38, height: 38).background(Color(hex: 0x181415).opacity(0.55), in: .circle).frame(minWidth: 44, minHeight: 44)
                }
                .menuActionDismissBehavior(.disabled).accessibilityLabel("Script options")
            }
        }
    }

    private func glassPill<Icon: View>(@ViewBuilder _ icon: () -> Icon, text: () -> String) -> some View {
        HStack(spacing: 7) {
            icon()
            Text(text()).trimType(.smallBold)
        }
        .foregroundStyle(.white).padding(.horizontal, 13).frame(minHeight: 38)
        .background(Color(hex: 0x181415).opacity(0.55), in: .capsule).frame(minHeight: 44)
    }

    // MARK: Bottom

    private var bottom: some View {
        VStack(spacing: 14) {
            if let notice = model.notice { Notice(text: notice) }
            hint
            HStack(spacing: 10) {
                if model.hasScript { scriptControls }
                if model.isFilming, !model.isRehearsing {
                    Button { model.keepThis() } label: {
                        glassPill { Image(systemName: model.marks.isEmpty ? "bookmark" : "bookmark.fill") }
                            text: { model.marks.isEmpty ? "Keep this" : "Kept \(model.marks.count)" }
                    }
                    .buttonStyle(.press).accessibilityHint("Marks this moment so the first cut keeps it")
                } else if !model.isFilming, !model.isRehearsing {
                    CircleButton(symbol: app.preferences.hasCountdown ? "timer.circle.fill" : "timer",
                                 label: app.preferences.hasCountdown ? "Countdown on" : "Countdown off", look: .glass, size: 38) {
                        Feedback.send(.choice)
                        app.preferences.hasCountdown.toggle()
                    }
                    CircleButton(symbol: "arrow.triangle.2.circlepath.camera", label: "Switch camera", look: .glass, size: 38) { Task { await model.switchLens() } }
                }
            }
            HStack {
                stepButton("chevron.left", "Previous line", -1)
                Spacer()
                recordButton
                Spacer()
                stepButton("chevron.right", "Next line", 1)
            }
            .padding(.horizontal, 18)
        }
        .padding(.bottom, 15)
    }

    private func stepButton(_ symbol: String, _ label: String, _ change: Int) -> some View {
        CircleButton(symbol: symbol, label: label, look: .glass) { model.step(change) }
            .opacity(model.hasScript && showsScript ? 1 : 0).disabled(!model.hasScript || !showsScript)
    }

    @ViewBuilder private var hint: some View {
        let text: String? = if model.isRehearsing {
            model.isFilming ? "Rehearsing · Camera off" : "Your camera stays off while you rehearse."
        } else if model.isHook {
            model.isFilming ? "Stop when you’ve said it." : "Say just your first line, a different way."
        } else if !app.preferences.hasSeenRetakeTip {
            "Miss a line? Just say it again."
        } else if model.isFilming, model.hasScript, !model.isFollowing {
            "Use the arrows to move your script."
        } else { nil }
        if let text {
            Text(text).trimType(.smallBold).foregroundStyle(.white).multilineTextAlignment(.center).shadow(color: .black.opacity(0.5), radius: 4)
        }
    }

    private var recordButton: some View {
        Button { Task { await model.pressRecord() } } label: {
            RoundedRectangle(cornerRadius: model.isFilming ? 7 : 31, style: .continuous).fill(Color(hex: 0xFF443B))
                .frame(width: model.isFilming ? 30 : 61, height: model.isFilming ? 30 : 61)
                .frame(width: 79, height: 79)
                .background(.black.opacity(0.14), in: .circle)
                .overlay { Circle().strokeBorder(.white, lineWidth: 4) }
                .animation(.easeOut(duration: 0.22), value: model.isFilming)
        }
        .buttonStyle(.press).disabled(model.isBusy)
        .accessibilityLabel(recordLabel).accessibilityIdentifier("record-button")
    }

    private var recordLabel: String {
        let thing = model.isRehearsing ? "rehearsal" : "recording"
        if case .counting = model.phase { return "Cancel countdown" }
        return model.isFilming ? "Stop \(thing)" : "Start \(thing)"
    }

    // MARK: Leaving

    private func leave() {
        if !model.takes.isEmpty { app.say("Your takes are kept in Storage") }
        // The video itself was already filmed, so it goes on without another hook.
        if model.isHook, !isForProject { showReview() } else { app.camera = nil }
    }

    private var isForProject: Bool {
        switch purpose {
        case .pickup, .hook: true
        case .newVideo, .rehearsal: false
        }
    }

    private func showReview() {
        app.path = [.review]
        app.camera = nil
    }

    /// Without a camera, a video from the library does the same job.
    private func importInstead(_ items: [PhotosPickerItem]) {
        isImporting = true
        Task {
            defer { isImporting = false }
            guard isForProject || model.isHook else {
                let problem = await app.importVideos(items)
                if app.path.last == .review { app.camera = nil } else if let problem { app.say(problem) }
                return
            }
            guard let video = try? await items[0].loadTransferable(type: PickedVideo.self) else { return app.say("That video can’t be opened. Try another one.") }
            do {
                switch purpose {
                case .pickup(let id, _):
                    try await app.addPickup(video.url, to: id, after: nil)
                    app.say("Your line is at the end of the cut")
                case .hook(let id): try await app.addHook(video.url, to: id)
                case .newVideo, .rehearsal:
                    try await app.addHookToDraft(video.url)
                    app.path = [.review]
                }
                app.camera = nil
            } catch { app.say(AppModel.words(for: error)) }
            try? FileManager.default.removeItem(at: video.url)
        }
    }
}

// MARK: When there's no camera

private struct CameraBlocked: View {
    let error: CameraError
    let isWorking: Bool
    let choose: () -> Void
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(spacing: 14) {
            Image("TrimPipListening").resizable().scaledToFit().padding(13).frame(width: 140, height: 140).background(Color(hex: 0xFFB480), in: .circle).accessibilityHidden(true)
            Text(title).trimType(.sheet).foregroundStyle(.white).accessibilityAddTraits(.isHeader).accessibilityIdentifier("camera-blocked")
            Text(detail).trimType(.body).foregroundStyle(.white.opacity(0.8)).lineSpacing(2)
            VStack(spacing: 10) {
                Button(action: choose) { if isWorking { ProgressView().tint(Palette.onApricot) } else { Text("Choose a video") } }
                    .buttonStyle(.primary).disabled(isWorking)
                if isDenied {
                    Button("Open Settings") { openURL(URL(string: UIApplication.openSettingsURLString)!) }.buttonStyle(LinkStyle(colour: .white))
                }
            }
            .padding(.top, 8)
        }
        .multilineTextAlignment(.center).padding(.horizontal, 32).frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(hex: 0x18191D).ignoresSafeArea())
    }

    private var isDenied: Bool { error == .cameraDenied || error == .microphoneDenied }

    private var title: String {
        switch error {
        case .cameraDenied: "TrimAI can’t use the camera"
        case .microphoneDenied: "TrimAI can’t hear you"
        case .noCamera: "There’s no camera here"
        case .noSpace: "Your iPhone is full"
        case .failed: "The camera didn’t start"
        }
    }

    private var detail: String {
        switch error {
        case .cameraDenied: "Allow the camera in Settings, or bring in a video you’ve already filmed."
        case .microphoneDenied: "Allow the microphone in Settings, or bring in a video you’ve already filmed."
        case .noCamera: "Bring in a video you’ve already filmed instead."
        case .noSpace: "Free some space to film, or bring in a video you’ve already filmed."
        case .failed: "Close other apps that use it and try again, or bring in a video you’ve already filmed."
        }
    }
}

private struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession

    final class Surface: UIView {
        override static var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }

    func makeUIView(context: Context) -> Surface {
        let view = Surface()
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspectFill
        return view
    }

    func updateUIView(_ view: Surface, context: Context) {}
}

// MARK: Sheets

private struct ScriptSheet: View {
    @State var text: String
    let done: (String?) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        SheetPage(title: "Your script") {
            SheetCopy("One thought per line reads best.")
            TextEditor(text: $text).trimType(.body, size: 18).scrollContentBackground(.hidden).padding(12).frame(height: 260)
                .background(Palette.card, in: .rect(cornerRadius: 22, style: .continuous)).accessibilityLabel("Script")
            Button("Use this script") {
                done(ScriptFollower.lines(of: text).isEmpty ? nil : text)
                dismiss()
            }
            .buttonStyle(.primary).padding(.top, 14)
        }
    }
}

/// After filming: watch it, use it, or go again. Earlier takes are always still here.
private struct TakesSheet: View {
    let purpose: AppModel.Camera
    @Bindable var model: CameraModel
    @Environment(AppModel.self) private var app
    @State private var isWorking = false
    @State private var problem: String?
    @State private var showsOffer = false

    var body: some View {
        SheetPage(title: model.isOfferingHook ? "One more idea" : "That’s a wrap", isBusy: isWorking) {
            if model.isRehearsing { rehearsal } else if model.isOfferingHook { offer } else { takes }
        }
        .sheet(isPresented: $showsOffer, onDismiss: { if app.plans.plan.isUsable(at: Date()) { use() } }) { OfferScreen(place: .sheet) }
    }

    @ViewBuilder private var rehearsal: some View {
        SheetCopy("That was a rehearsal, so your camera was off and nothing was recorded.")
        Button("Record it") { Task { await model.filmForReal() } }.buttonStyle(.primary)
        Button("Rehearse again") { model.rehearseAgain() }.buttonStyle(.soft).padding(.top, 10)
    }

    /// Cue's question, once the video is in.
    @ViewBuilder private var offer: some View {
        let count = app.draft.hooks?.count ?? 0
        VStack(spacing: 8) {
            Image("TrimCue").resizable().scaledToFit().frame(height: 120).accessibilityHidden(true)
            Text(count == 0 ? "Want to film another hook?" : "Hook \(count + 1) is in. One more?").trimType(.sheet).foregroundStyle(Palette.text)
                .accessibilityAddTraits(.isHeader).accessibilityIdentifier("hook-offer")
            Text("Same video, different first line. You pick the best one in the editor, and the rest stays the same.").trimType(.body).foregroundStyle(Palette.dim)
        }
        .multilineTextAlignment(.center).frame(maxWidth: .infinity).padding(.bottom, 18)
        Button("Film another hook") { model.filmHook() }.buttonStyle(.primary).accessibilityIdentifier("film-hook")
        Button(count == 0 ? "Not now" : "That’s all") { model.isReviewing = false }.buttonStyle(.soft).padding(.top, 10).accessibilityIdentifier("skip-hook")
    }

    @ViewBuilder private var takes: some View {
        if let take = model.chosenTakes.last {
            MiniPlayer(plan: RenderPlan(clips: [(take.url, take.range)], shape: take.shape), height: 300).padding(.bottom, 12)
        }
        if let notice = model.notice { Notice(text: notice).padding(.bottom, 12) }
        if model.takes.count > 1 {
            ListBox {
                ForEach(Array(model.takes.enumerated()), id: \.element.id) { index, take in row(index + 1, take) }
            }
            .padding(.bottom, 12)
        }
        if let problem { Notice(text: problem).padding(.bottom, 12) }
        Button(action: use) {
            if isWorking { ProgressView().tint(Palette.onApricot) } else { Text(useTitle) }
        }
        .buttonStyle(.primary).disabled(isWorking || model.chosen.isEmpty).accessibilityIdentifier("use-take")
        Button("Film another take") { model.isReviewing = false }.buttonStyle(.soft).disabled(isWorking).padding(.top, 10)
    }

    private func row(_ number: Int, _ take: CameraModel.Take) -> some View {
        let isChosen = model.chosen.contains(take.id)
        return Button { Feedback.send(.choice); model.choose(take) } label: {
            RowLabel(token: nil, title: "Take \(number)", detail: TimeText.clock(take.duration)) {
                Image(systemName: isChosen ? "checkmark.circle.fill" : "circle").font(.system(size: 23))
                    .foregroundStyle(isChosen ? Palette.action : Palette.dim).accessibilityHidden(true)
            }
        }
        .buttonStyle(.press).rowLine().accessibilityAddTraits(isChosen ? .isSelected : [])
    }

    private var useTitle: String {
        if model.pickupLine != nil { return "Add this line" }
        if model.isHook { return model.chosen.count > 1 ? "Use \(model.chosen.count) hooks" : "Use this hook" }
        return model.chosen.count > 1 ? "Use \(model.chosen.count) takes" : "Use this take"
    }

    private func use() {
        guard !isWorking else { return }
        (isWorking, problem) = (true, nil)
        Task {
            defer { isWorking = false }
            do {
                for take in model.chosenTakes {
                    switch purpose {
                    case .pickup(let id, _): try await app.addPickup(take.url, to: id, after: nil)
                    case .hook(let id): try await app.addHook(take.url, to: id)
                    case .newVideo, .rehearsal:
                        if model.isHook {
                            try await app.addHookToDraft(take.url)
                        } else {
                            try await app.addToDraft(take.url, origin: .recorded, marks: take.marks)
                        }
                    }
                    model.used(take)
                }
                switch purpose {
                case .pickup:
                    app.say("Your line is at the end of the cut")
                    app.camera = nil
                case .hook: app.camera = nil
                case .newVideo, .rehearsal: withAnimation(.trimQuick) { model.isOfferingHook = true }
                }
            } catch UsageError.needsPlan {
                showsOffer = true
            } catch UsageError.notEnough {
                problem = "There aren’t enough minutes left for this line. Your take is kept in Storage."
            } catch {
                problem = AppModel.words(for: error)
            }
        }
    }
}

/// Stacks the whole script and slides it so that the line being said is always in the same place. The first view is one row of text to measure by.
private struct ScriptReel: Layout {
    let line: Int
    private let gap: CGFloat = 10

    private func heights(_ subviews: Subviews, _ width: CGFloat?) -> (row: CGFloat, lines: [CGFloat]) {
        let all = subviews.map { $0.sizeThatFits(.init(width: width, height: nil)).height }
        return (all.first ?? 0, Array(all.dropFirst()))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let (row, lines) = heights(subviews, proposal.width)
        let now = lines.indices.contains(line) ? lines[line] : row
        return CGSize(width: proposal.width ?? 0, height: (row + gap) * 2 + max(now, row * 2))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let (row, lines) = heights(subviews, bounds.width)
        subviews.first?.place(at: bounds.origin, proposal: .init(width: bounds.width, height: row))
        var y = bounds.minY + row + gap - lines.prefix(line).reduce(0) { $0 + $1 + gap }
        for (view, height) in zip(subviews.dropFirst(), lines) {
            view.place(at: CGPoint(x: bounds.minX, y: y), proposal: .init(width: bounds.width, height: height))
            y += height + gap
        }
    }
}
