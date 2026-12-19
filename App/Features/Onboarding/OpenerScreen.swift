import PhotosUI
import SwiftUI
import TrimCore
import TrimMedia

/// The first frame. Footage first, no account, no permissions, and a way straight to the creator's own clip.
struct OpenerScreen: View {
    let reel: DemoReel
    @Environment(AppModel.self) private var app
    @Environment(\.allowsMotion) private var allowsMotion
    @State private var player = CutPlayer(isMuted: true)
    @State private var isPicking = false
    @State private var isMuted = true

    var body: some View {
        ZStack {
            if reel.isAvailable {
                StoryBackdrop(reel: reel, player: player, poster: .glass, shade: [
                    .init(color: Color(hex: 0x1A1007).opacity(0.52), location: 0), .init(color: .clear, location: 0.25), .init(color: .clear, location: 0.45),
                    .init(color: Color(hex: 0x180F0B).opacity(0.48), location: 0.61), .init(color: Color(hex: 0x110E0D).opacity(0.95), location: 0.83),
                    .init(color: Color(hex: 0x110F0E), location: 1),
                ])
            } else {
                drawing
            }
            VStack(spacing: 0) {
                head
                Spacer(minLength: 24)
                copy
            }
            .padding(.horizontal, 23).padding(.bottom, 8)
        }
        .statusBarHidden()
        .task { load() }
        .onDisappear { player.pause() }
        .videoPicker(isPresented: $isPicking) { items in
            Task {
                let problem = await app.importVideos(items)
                if app.path.last == .review { app.intro.start(.choose) } else if let problem { app.say(problem) }
            }
        }
    }

    /// Her face, the glass and the coffee, moving as soon as it can.
    private func load() {
        guard let clip = reel.clip, !player.isReady else { return }
        let shots = [DemoReel.Shot.glass, .pour, .cheers].compactMap(reel.range)
        let length = shots.reduce(0) { $0 + $1.duration.seconds }
        player.load(RenderPlan(clips: shots.map { (clip, $0) }, shape: .vertical), play: allowsMotion, loop: 0...length)
    }

    /// Stands in when there is no sample footage in the app.
    private var drawing: some View {
        ZStack(alignment: .top) {
            LinearGradient(colors: [Color(hex: 0xFFB27E), Color(hex: 0x7A3F1E), Color(hex: 0x15100E)], startPoint: .top, endPoint: .bottom)
            Image("TrimPipDirector").resizable().scaledToFit().padding(.horizontal, 60).padding(.top, 150)
        }
        .ignoresSafeArea().accessibilityHidden(true)
    }

    private var head: some View {
        HStack {
            // The version for dark backgrounds, which keeps the orange accent.
            Image("TrimWordmark").resizable().scaledToFit().frame(width: 99).environment(\.colorScheme, .dark).accessibilityLabel("TrimAI")
            Spacer()
            if reel.isAvailable {
                if reel.hasSound {
                    GlassButton(symbol: isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill", label: isMuted ? "Turn sound on" : "Turn sound off") {
                        isMuted.toggle()
                        player.player.isMuted = isMuted
                    }
                }
                GlassButton(symbol: player.isPlaying ? "pause.fill" : "play.fill", label: player.isPlaying ? "Pause preview" : "Play preview") { player.toggle() }
            }
        }
        .padding(.top, 14)
    }

    private var copy: some View {
        VStack(alignment: .leading, spacing: 0) {
            (Text("Keep rolling") + Text(".").foregroundStyle(Palette.apricot)).trimType(.display, size: 53).foregroundStyle(.white)
                .minimumScaleFactor(0.7).lineLimit(1).titleSizeLimit().accessibilityAddTraits(.isHeader)
            Text("Lost your line? Start again. Pip cuts the pauses and retakes for you.").trimType(.body, size: 18).foregroundStyle(.white)
                .lineSpacing(3).fixedSize(horizontal: false, vertical: true).padding(.top, 13).padding(.bottom, 26)
            Button { app.intro.next() } label: {
                Label(reel.isAvailable ? "Watch Pip edit" : "Set up my edit", systemImage: reel.isAvailable ? "play.circle.fill" : "sparkles")
            }
            .buttonStyle(PrimaryButtonStyle(height: 57)).accessibilityIdentifier("watch-pip")
            if app.plans.plan.isUsable(at: Date()) {
                Button("Go to my studio") { app.intro.finish() }.buttonStyle(LinkStyle(colour: .white)).frame(maxWidth: .infinity)
            }
            HStack(spacing: 4) {
                Button { isPicking = true } label: { Label("Import a clip", systemImage: "photo.on.rectangle.angled") }
                    .frame(maxWidth: .infinity)
                Rectangle().fill(.white.opacity(0.2)).frame(width: 1, height: 18)
                Button { app.camera = .newVideo; app.intro.start(.record) } label: {
                    HStack(spacing: 4) {
                        Image("TrimCue").resizable().scaledToFit().frame(width: 29, height: 30)
                        Text("Record with Cue")
                    }
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(LinkStyle(colour: .white)).padding(.top, 10).disabled(app.importing != nil)
            if app.importing != nil { ProgressView().tint(.white).frame(maxWidth: .infinity).accessibilityLabel("Bringing in your video") }
        }
    }
}

// MARK: What Pip does

/// About nineteen seconds: five of the raw take, a beat while the mistakes go, then the whole first cut.
struct RevealScreen: View {
    let reel: DemoReel
    let project: ProjectDocument
    @Environment(AppModel.self) private var app
    @Environment(\.allowsMotion) private var allowsMotion
    @State private var player = CutPlayer(isMuted: true)
    @State private var isCut = false
    @State private var isCutting = false
    @State private var beat: Task<Void, Never>?
    @State private var isComparing = false

    var body: some View {
        ZStack {
            StoryBackdrop(reel: reel, player: player, poster: .talk, shade: [
                .init(color: Color(hex: 0x140B07).opacity(0.5), location: 0), .init(color: .clear, location: 0.2), .init(color: .clear, location: 0.44),
                .init(color: Color(hex: 0x1E1008).opacity(0.24), location: 0.55), .init(color: Color(hex: 0x120E0C).opacity(0.87), location: 0.71),
                .init(color: Color(hex: 0x141213), location: 0.92),
            ])
            VStack(spacing: 0) {
                HStack {
                    label
                    Spacer()
                    Button("Skip") { app.intro.next() }.trimType(.smallBold).foregroundStyle(.white).padding(.horizontal, 16).frame(minHeight: 40)
                        .background(Color(hex: 0x13100F).opacity(0.5), in: .capsule).frame(minHeight: 44).buttonStyle(.press)
                }
                .padding(.top, 14)
                Spacer(minLength: 20)
                caption.padding(.bottom, 22)
                explanation
                SpliceBar(pieces: pieces, playhead: playhead).frame(height: 38).padding(.top, 14).padding(.bottom, 8)
                clock.padding(.bottom, 17)
                Button(isCut ? "Set up my edit" : "See the cut") {
                    // Someone who meant “See the cut” may tap just after it cut by itself. That mustn't skip the result.
                    guard !isCutting else { return }
                    isCut ? app.intro.next() : cut(isTapped: true)
                }
                    .buttonStyle(PrimaryButtonStyle(height: 57)).accessibilityIdentifier("reveal-next")
                Button("Compare full takes") { pause(); isComparing = true }.buttonStyle(LinkStyle(colour: .white)).padding(.top, 4)
            }
            .padding(.horizontal, 21).padding(.bottom, 4)
        }
        .statusBarHidden()
        .task { if !player.isReady { player.load(plan) } }
        .onChange(of: player.isReady) { if player.isReady, allowsMotion { play(from: 0) } }
        .onChange(of: player.isPlaying) {
            // The raw take has run into the long pause, so this is where Pip steps in.
            if !player.isPlaying, !isCut, player.time >= rawLength - 0.14 { cut(isTapped: false) }
        }
        .onDisappear { beat?.cancel(); player.pause() }
        .sheet(isPresented: $isComparing) { CompareSheet(reel: reel, project: project) }
    }

    // MARK: Time

    /// The raw take plays up to where the first kept line begins.
    private var rawLength: Double { project.timeline.clips.map(\.source.start.seconds).min() ?? 0 }
    private var cutLength: Double { project.timeline.duration.seconds }
    private var isOver: Bool { isCut && !isCutting && !player.isPlaying && player.time >= rawLength + cutLength - 0.15 }

    private var plan: RenderPlan {
        let clip = reel.clip ?? URL.temporaryDirectory
        var clips: [(url: URL, range: MediaRange)] = [(clip, MediaRange(start: .zero, end: MediaTime(rounding: rawLength)))]
        for kept in project.timeline.clips { clips.append((clip, kept.source)) }
        return RenderPlan(clips: clips, shape: .vertical)
    }

    /// The instant of the original on screen.
    private var source: MediaTime? {
        let time = player.time
        if time < rawLength { return MediaTime(rounding: time) }
        return project.timeline.sourceTime(at: MediaTime(rounding: min(time - rawLength, cutLength - 0.01)))?.time
    }

    private var playhead: Double {
        isCutting ? 0 : isCut ? (player.time - rawLength) / max(cutLength, 0.1) : player.time / max(reel.length.seconds, 0.1)
    }

    // MARK: Playing

    private func play(from start: Double) {
        if start < rawLength - 0.14 {
            isCut = false
            player.play(start...(rawLength - 0.1))
        } else {
            (isCut, isCutting) = (true, false)
            player.play(max(start, rawLength)...(rawLength + cutLength))
        }
    }

    private func cut(isTapped: Bool) {
        beat?.cancel()
        player.pause()
        if isTapped { Feedback.send(.cut) }
        withAnimation(allowsMotion ? .timingCurve(0.62, 0, 0.2, 1, duration: 0.62) : nil) { (isCut, isCutting) = (true, true) }
        beat = Task {
            try? await Task.sleep(for: .seconds(isTapped ? 0.5 : 0.9))
            if !Task.isCancelled { play(from: rawLength) }
        }
    }

    private func pause() {
        beat?.cancel()
        player.pause()
    }

    private func toggle() {
        if player.isPlaying || isCutting { isCutting = false; return pause() }
        play(from: isOver ? 0 : player.time)
    }

    // MARK: Words

    private var label: some View {
        HStack(spacing: 7) {
            if isCut { Image(systemName: "scissors").font(.system(size: 13, weight: .bold)) }
            else { Circle().fill(Color(hex: 0xFF7543)).frame(width: 8, height: 8).padding(3).background(Color(hex: 0xFF7543).opacity(0.17), in: .circle) }
            Text(isCut ? "Pip’s cut" : "Raw take").trimType(.smallBold)
        }
        .foregroundStyle(isCut ? Color(hex: 0xA1F5DD) : .white).padding(.horizontal, 14).frame(minHeight: 35)
        .background(Color(hex: 0x13100F).opacity(0.5), in: .capsule).accessibilityElement(children: .combine)
    }

    @ViewBuilder private var caption: some View {
        if isOver {
            (Text("Cut the pauses.\n") + Text("Keep the pour.").foregroundStyle(Color(hex: 0xFFAB75))).trimType(.screen, size: 40).foregroundStyle(.white)
                .multilineTextAlignment(.center).minimumScaleFactor(0.7).titleSizeLimit().accessibilityIdentifier("reveal-headline")
        } else {
            Text(spoken ?? " ").trimType(.section, size: 23).foregroundStyle(.white).padding(.horizontal, 13).padding(.vertical, 6)
                .background(Color(hex: 0x171517).opacity(0.95), in: .rect(cornerRadius: 10, style: .continuous)).opacity(spoken == nil ? 0 : 1)
        }
    }

    private var spoken: String? { isCutting ? nil : source.flatMap(reel.words) }

    private var explanation: some View {
        HStack(spacing: 6) {
            GlassButton(symbol: player.isPlaying || isCutting ? "pause.fill" : isOver ? "arrow.counterclockwise" : "play.fill",
                        label: player.isPlaying || isCutting ? "Pause demonstration" : isOver ? "Replay demonstration" : "Play demonstration", action: toggle)
            Spacer(minLength: 0)
            HStack(spacing: 8) {
                Image("TrimPipDirector").resizable().scaledToFit().frame(width: 44, height: 50)
                Text(status).trimType(.bodyBold).lineLimit(2).minimumScaleFactor(0.8)
            }
            .foregroundStyle(isOver || isKeepingQuiet ? Color(hex: 0xA1F5DD) : .white)
            .accessibilityElement(children: .combine).accessibilityIdentifier("reveal-status")
            Spacer(minLength: 0)
            GlassButton(symbol: "backward.end.fill", label: "Replay from the beginning") { beat?.cancel(); isCutting = false; play(from: 0) }
        }
    }

    private var segment: SourceSegment? { source.flatMap { time in project.material.segments.first { $0.range.contains(time) } } }
    private var isKeepingQuiet: Bool { isCut && !isCutting && segment?.kind == .action }

    private var status: String {
        if isCutting { return "Cutting the retakes…" }
        if isOver { return "Your \(Int(cutLength.rounded()))-second cut is ready" }
        guard let segment else { return "Listening to your take" }
        if isCut { return reel.reasonKept(segment) }
        if segment.kind == .silence { return "Long pause detected" }
        return player.time < 0.96 ? "Listening to your take" : "False start detected"
    }

    private var clock: some View {
        let saved = Int((reel.length.seconds - cutLength).rounded())
        return HStack {
            Text(isOver ? "\(saved)s trimmed" : isCut ? "Pip’s cut  \(TimeText.clock(max(0, player.time - rawLength)))" : "Original  \(TimeText.clock(player.time))")
            Spacer()
            if isCut {
                Text(TimeText.clock(reel.length)).strikethrough().opacity(0.7)
                Text(TimeText.clock(project.timeline.duration)).fontWeight(.bold)
            } else {
                Text(TimeText.clock(reel.length))
            }
        }
        .trimType(.small).foregroundStyle(Color(hex: 0xE6E4E3)).monospacedDigit().accessibilityElement(children: .combine)
    }

    // MARK: The bar

    /// Every moment of the original, then only the kept ones in the order they play.
    private var pieces: [SpliceBar.Piece] {
        let kept = project.timeline.segmentIDs
        let all = project.material.segments.sorted { $0.range.start < $1.range.start }
        let order = isCut ? kept.compactMap(project.material.segment) + all.filter { !kept.contains($0.id) } : all
        return order.map { segment in
            let isKept = kept.contains(segment.id)
            let share = isCut && !isKept ? 0 : segment.range.duration.seconds
            return SpliceBar.Piece(id: segment.id, share: share, kind: !isKept ? .cut : segment.kind == .action ? .quiet : .kept,
                                   isSilent: segment.words.isEmpty, isFinal: isCut, isPlaying: isKeepingQuiet)
        }
    }
}

/// The take as a strip of sound. The mistakes fold away when Pip cuts them.
private struct SpliceBar: View {
    struct Piece: Identifiable, Equatable {
        enum Kind { case kept, quiet, cut }
        let id: SegmentID
        let share: Double
        let kind: Kind
        let isSilent: Bool
        let isFinal: Bool
        let isPlaying: Bool
    }

    let pieces: [Piece]
    let playhead: Double

    var body: some View {
        GeometryReader { space in
            let total = max(pieces.reduce(0) { $0 + $1.share }, 0.1)
            HStack(spacing: 0) {
                ForEach(pieces) { piece in
                    let width = space.size.width * piece.share / total
                    wave(piece, width: width).frame(width: max(width - 3, 0)).padding(.horizontal, min(width / 2, 1.5)).opacity(piece.share > 0 ? 1 : 0)
                }
            }
            .overlay(alignment: .leading) {
                Capsule().fill(.white).frame(width: 3, height: space.size.height + 8).shadow(color: .black.opacity(0.45), radius: 2)
                    .offset(x: (space.size.width - 3) * min(max(playhead, 0), 1))
            }
        }
        .accessibilityHidden(true)
    }

    private func wave(_ piece: Piece, width: CGFloat) -> some View {
        let colours: (Color, Color) = switch piece.kind {
        case .cut: (Color(hex: 0xFFBC9B), Color(hex: 0xFF8D62).opacity(0.4))
        case .quiet: (Color(hex: 0x8DF4D6), piece.isPlaying ? Color(hex: 0x107E61) : Color(hex: 0x2DB78E).opacity(0.33))
        case .kept: piece.isFinal ? (Color(hex: 0xFFD8C4), Color(hex: 0xE2672E).opacity(0.63)) : (.white, .white.opacity(0.2))
        }
        // Every measurement here is a Double. Mixing them with widths in one sum takes an older Swift far too long.
        return Canvas { canvas, size in
            let count = Int(size.width / 5)
            guard count > 0 else { return }
            let full = Double(size.height)
            let step = Double(size.width) / Double(count)
            for index in 0..<count {
                let seed = Double(index) * 3.7 + Double(piece.id.rawValue.count)
                let share: Double = piece.isSilent ? 0.14 : 0.2 + 0.62 * abs(sin(seed))
                let height = full * share
                let bar = CGRect(x: (Double(index) + 0.5) * step - 1, y: (full - height) / 2, width: 2, height: height)
                canvas.fill(Path(roundedRect: bar, cornerRadius: 1), with: .color(colours.0))
            }
        }
        .background(colours.1, in: .rect(cornerRadius: 5, style: .continuous))
        .overlay { if piece.isPlaying, piece.kind == .quiet { RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(Color(hex: 0x8DF4D6), lineWidth: 2) } }
        .clipShape(.rect(cornerRadius: 5, style: .continuous))
    }
}

private struct CompareSheet: View {
    let reel: DemoReel
    let project: ProjectDocument
    @State private var showsOriginal = true

    var body: some View {
        SheetPage(title: "Compare full takes") {
            Segments(options: [(true, "Original · \(Int(reel.length.seconds.rounded()))s"), (false, "Pip’s cut · \(Int(project.timeline.duration.seconds.rounded()))s")],
                     selection: $showsOriginal)
                .padding(.bottom, 12)
            MiniPlayer(plan: showsOriginal ? RenderPlan.original(of: project, originals: reel.original) : reel.plan(for: project), height: 420)
            if !reel.hasSound {
                Text("This sample has no sound.").trimType(.small).foregroundStyle(Palette.dim).frame(maxWidth: .infinity).padding(.top, 10)
            }
        }
    }
}
