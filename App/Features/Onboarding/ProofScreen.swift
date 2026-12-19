import SwiftUI
import TrimCore
import TrimMedia

/// One thing to try, chosen by what slows this creator down. Every change goes through the real edit engine.
struct ProofScreen: View {
    let reel: DemoReel
    @Environment(AppModel.self) private var app
    @Environment(\.allowsMotion) private var allowsMotion
    @State private var player = CutPlayer(isMuted: true)
    @State private var line = 0

    private var pain: EditingPain { app.intro.proof }

    var body: some View {
        if let project = reel.practice(pain) {
            let words = words(for: project)
            IntroPage(place: .proof) { height in
                VStack(alignment: .leading, spacing: 0) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(words.title).trimType(.screen, size: 32).foregroundStyle(Palette.text).minimumScaleFactor(0.75).titleSizeLimit()
                            .accessibilityAddTraits(.isHeader)
                        Text(words.detail).trimType(.body).foregroundStyle(Palette.dim).lineSpacing(2)
                    }
                    .fixedSize(horizontal: false, vertical: true).padding(.top, 8).padding(.bottom, 14)
                    picture(project).frame(height: min(max(height - 292, 170), 330))
                        .overlay(alignment: .bottom) { status(words.status, words.helper, project).padding(.bottom, 12).allowsHitTesting(false) }
                        .padding(.bottom, 10)
                    strip(project).frame(height: 50).padding(.bottom, 13)
                    controls(project)
                    Text("Silent sample · Tap play to see the change").trimType(.caption).foregroundStyle(Palette.dim)
                        .frame(maxWidth: .infinity).padding(.top, 11)
                    Spacer(minLength: 0)
                }
            } footer: {
                VStack(spacing: 2) {
                    Button(app.plans.canStartTrial ? "See my free trial" : "See the plan") { app.intro.finishedSample() }
                        .buttonStyle(PrimaryButtonStyle(height: 57)).accessibilityIdentifier("next")
                    Button("Open it in the full editor") { openEditor(project) }.buttonStyle(LinkStyle(colour: Palette.dim))
                }
            }
            .onAppear {
                player.load(reel.plan(for: project))
                if pain == .brief, focus(in: project).map({ !$0.isInCut }) == true { Feedback.send(.missingLine) }
            }
            .onChange(of: player.isReady) { if player.isReady, allowsMotion { watch(project) } }
            .onDisappear { player.pause() }
        }
    }

    // MARK: What it says

    private func words(for project: ProjectDocument) -> (title: String, detail: String, status: String, helper: String) {
        let isIn = focus(in: project)?.isInCut ?? false
        switch pain {
        case .deadAir:
            return ("Cut the pauses.\nKeep the pour.", "Pip cut the false start. You decide if the quiet pour stays.", isIn ? "Pour protected" : "Pour removed", "TrimPipFace")
        case .bestTake:
            return ("One shoot. Two openings.", "Choose how the same video starts. You can change it again in the editor.", "Hook \(project.hook?.number ?? 1)", "TrimPipFace")
        case .lines:
            return ("Stay on script.\nKeep rolling.", "Tap through a few lines with Cue. The words stay by the camera as you rehearse.", "Line \(line + 1) of \(spoken(project).count)", "TrimCue")
        case .brief:
            let results = project.briefResults
            return ("Catch it before your client does.", "The second take left out \(code(project)). Scout found it in take one. Try putting it back.",
                    "\(results.filter { !$0.needsAttention }.count) of \(results.count) checks passed", "TrimScout")
        }
    }

    /// "BEAN15", from the line the brief asks for.
    private func code(_ project: ProjectDocument) -> String {
        let spoken = project.material.segment(SegmentID(DemoReel.Shot.code.rawValue))?.words.map(\.text) ?? []
        return spoken.first { $0.contains(where: \.isNumber) }.map { $0.trimmingCharacters(in: .punctuationCharacters) } ?? "the discount"
    }

    /// The moment this demonstration is about.
    private func focus(in project: ProjectDocument) -> (segment: SourceSegment, isInCut: Bool)? {
        let segment: SourceSegment? = switch pain {
        case .deadAir: project.material.segment(SegmentID(DemoReel.Shot.pour.rawValue))
        case .bestTake: project.material.opening.flatMap { project.state.chosenTakes[$0.id] }.flatMap(project.material.segment)
        case .lines: spoken(project).indices.contains(line) ? spoken(project)[line] : nil
        case .brief: project.material.segment(SegmentID(DemoReel.Shot.code.rawValue))
        }
        return segment.map { ($0, project.timeline.clip(for: $0.id) != nil) }
    }

    /// The first three spoken lines, which are the script in Cue's example.
    private func spoken(_ project: ProjectDocument) -> [SourceSegment] {
        Array(project.timeline.segmentIDs.compactMap(project.material.segment).filter { !$0.words.isEmpty }.prefix(3))
    }

    // MARK: What it shows

    private func picture(_ project: ProjectDocument) -> some View {
        Button { player.isPlaying ? player.pause() : watch(project) } label: {
            GeometryReader { space in
                // Faces sit above the middle, so the crop does too.
                let tall = max(space.size.width * 16 / 9, space.size.height)
                ZStack {
                    ShotImage(reel: reel, shot: .talk, height: 420)
                    if player.isReady { PlayerSurface(player: player.player) }
                }
                .frame(width: space.size.width, height: tall).offset(y: -(tall - space.size.height) * 0.39)
            }
            .overlay(alignment: .topTrailing) {
                if pain != .lines {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").font(.system(size: 17)).foregroundStyle(.white)
                        .frame(width: 44, height: 44).background(Color(hex: 0x15161C).opacity(0.73), in: .circle).padding(12)
                }
            }
            .overlay { if pain == .lines, !player.isPlaying { PlayMark(size: 49) } }
            .overlay(alignment: .top) { if pain == .lines { script(project) } }
            .overlay(alignment: .topLeading) { if pain != .lines { length(project).padding(12) } }
            .overlay(alignment: .bottom) {
                if pain != .lines, let caption = caption(project) {
                    Text(caption).trimType(.action).foregroundStyle(.white).padding(.horizontal, 11).padding(.vertical, 5)
                        .background(Color(hex: 0x171517).opacity(0.92), in: .rect(cornerRadius: 9, style: .continuous)).padding(.bottom, 62)
                }
            }
            .background(Palette.surround).clipShape(.rect(cornerRadius: 23, style: .continuous))
            .contentShape(.rect(cornerRadius: 23, style: .continuous))
        }
        .buttonStyle(.plain).accessibilityLabel(player.isPlaying ? "Pause the sample" : "Play the sample")
    }

    private func caption(_ project: ProjectDocument) -> String? {
        guard player.isPlaying else { return nil }
        return project.timeline.sourceTime(at: MediaTime(rounding: player.time)).flatMap { reel.words(at: $0.time) }
    }

    private func length(_ project: ProjectDocument) -> some View {
        HStack(spacing: 5) {
            Text("\(Int(reel.length.seconds.rounded()))s").opacity(0.75)
            Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold)).opacity(0.75)
            Text("\(Int(project.timeline.duration.seconds.rounded()))s")
        }
        .trimType(.smallBold).foregroundStyle(.white).padding(.horizontal, 11).padding(.vertical, 6).background(Color(hex: 0x15161C).opacity(0.73), in: .capsule)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(Int(reel.length.seconds.rounded())) seconds filmed, \(Int(project.timeline.duration.seconds.rounded())) in the cut")
    }

    /// The words sit right under the lens, like they do in the camera.
    private func script(_ project: ProjectDocument) -> some View {
        let lines = spoken(project).map(\.transcript)
        return VStack(spacing: 6) {
            if lines.indices.contains(line) { Text(lines[line]).trimType(.section, size: 22).foregroundStyle(Palette.brightMint) }
            if lines.indices.contains(line + 1) { Text(lines[line + 1]).trimType(.body).foregroundStyle(.white.opacity(0.7)) }
        }
        .multilineTextAlignment(.center).frame(maxWidth: .infinity).padding(.horizontal, 44).padding(.vertical, 15)
        .background(Color(hex: 0x191619).opacity(0.86), in: .rect(cornerRadius: 18, style: .continuous))
        .overlay(alignment: .topTrailing) { Image("TrimCue").resizable().scaledToFit().frame(width: 34, height: 36).padding(6).accessibilityHidden(true) }
        .padding(10)
    }

    private func status(_ text: String, _ helper: String, _ project: ProjectDocument) -> some View {
        let isWrong = pain == .brief && project.briefResults.contains(where: \.needsAttention)
        return HStack(spacing: 8) {
            Image(helper).resizable().scaledToFit().padding(4).frame(width: 34, height: 34).background(Color(hex: 0xFFF3E6), in: .circle).accessibilityHidden(true)
            Text(text).trimType(.bodyBold, size: 15).foregroundStyle(.white).contentTransition(.opacity).accessibilityIdentifier("proof-status")
            Image(systemName: isWrong ? "exclamationmark" : "checkmark").font(.system(size: 13, weight: .bold))
                .foregroundStyle(Palette.apricot).accessibilityHidden(true)
        }
        .padding(.leading, 5).padding(.trailing, 14).padding(.vertical, 5).background(Color(hex: 0x15161C).opacity(0.86), in: .capsule)
    }

    /// The cut as a row of scenes. The one being decided stands out, and a gap shows where a missing one would go.
    private func strip(_ project: ProjectDocument) -> some View {
        GeometryReader { space in
            let slots = reel.slots(in: project)
            let total = max(slots.reduce(0) { $0 + $1.range.duration.seconds }, 0.1)
            let focus = focus(in: project)?.segment.id
            HStack(spacing: 4) {
                // Widths are CGFloat and lengths are Double, so the crossing is written out for an older Swift.
                let gaps = 4 * Double(slots.count - 1)
                let room = Double(space.size.width) - gaps
                ForEach(slots, id: \.id) { segment in
                    let isIn = project.timeline.clip(for: segment.id) != nil
                    let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
                    Group {
                        if isIn { FrameImage(url: reel.clip, time: reel.time(of: segment.id), height: 60) } else { Palette.well }
                    }
                    .overlay { if !isIn { Image(systemName: pain == .brief ? "questionmark" : "scissors").font(.system(size: 13, weight: .bold)).foregroundStyle(Palette.dim) } }
                    .clipShape(shape).opacity(segment.id == focus || !isIn ? 1 : 0.55)
                    .overlay {
                        if segment.id == focus { shape.strokeBorder(isIn ? Palette.action : Palette.apricot, style: StrokeStyle(lineWidth: isIn ? 2.5 : 3, dash: isIn ? [] : [5, 4])) }
                    }
                    .frame(width: CGFloat(max(room * segment.range.duration.seconds / total, 20)))
                }
            }
        }
        .accessibilityHidden(true)
    }

    // MARK: What it lets them do

    @ViewBuilder private func controls(_ project: ProjectDocument) -> some View {
        let isIn = focus(in: project)?.isInCut ?? false
        switch pain {
        case .deadAir:
            let pour = SegmentID(DemoReel.Shot.pour.rawValue)
            let seconds = Int((project.material.segment(pour)?.range.duration.seconds ?? 0).rounded())
            HStack(spacing: 10) {
                choice("Keep pour", "lock", isOn: isIn) { change([.keepRange(pour)]) }
                choice("Cut \(seconds) sec", "scissors", isOn: !isIn) { change([.unlock(pour), .removeRange(pour)]) }
            }
        case .bestTake:
            if let group = project.material.opening {
                HStack(spacing: 10) {
                    ForEach(Array(group.takes.enumerated()), id: \.element) { index, take in
                        choice("Hook \(index + 1)", "square.3.layers.3d", isOn: project.state.chosenTakes[group.id] == take) { change([.chooseTake(group: group.id, take: take)]) }
                    }
                }
            }
        case .lines:
            let isLast = line + 1 >= spoken(project).count
            action(isLast ? "Rehearse again" : "Next line", isLast ? "arrow.counterclockwise" : "chevron.right") {
                Feedback.send(.choice)
                line = isLast ? 0 : line + 1
                watch(project)
            }
        case .brief:
            let line = SegmentID(DemoReel.Shot.code.rawValue)
            let seconds = Int((project.material.segment(line)?.range.duration.seconds ?? 0).rounded())
            if isIn {
                action("Undo restore", "arrow.uturn.backward") { change([.unlock(line), .removeRange(line)]) }
            } else {
                action("Restore \(code(project)) · +\(seconds)s", "plus") { change([.restoreRange(line)]) }
            }
        }
    }

    private func choice(_ title: String, _ symbol: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button { if !isOn { action() } } label: {
            Label(title, systemImage: symbol).trimType(.bodyBold).foregroundStyle(isOn ? Palette.onPeach : Palette.text)
                .frame(maxWidth: .infinity, minHeight: 49).background(isOn ? Palette.peach : Palette.soft, in: .rect(cornerRadius: 15, style: .continuous))
                .overlay { if isOn { RoundedRectangle(cornerRadius: 15, style: .continuous).strokeBorder(Palette.action, lineWidth: 1.5) } }
        }
        .buttonStyle(.press).accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func action(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Label(title, systemImage: symbol) }.buttonStyle(.soft).accessibilityIdentifier("proof-action")
    }

    private func change(_ operations: [EditOperation]) {
        Feedback.send(.cut)
        withAnimation(allowsMotion ? .trimQuick : nil) { reel.change(pain, operations) }
        guard let project = reel.practice(pain) else { return }
        let part = moment(in: project)
        player.load(reel.plan(for: project), at: part.lowerBound, play: true, stop: part.upperBound)
    }

    private func watch(_ project: ProjectDocument) { player.play(moment(in: project)) }

    /// Runs into the change and out of it, so the join can be judged.
    private func moment(in project: ProjectDocument) -> ClosedRange<Double> {
        let (timeline, end) = (project.timeline, project.timeline.duration.seconds)
        guard let focus = focus(in: project) else { return 0...end }
        if let clip = timeline.clip(for: focus.segment.id) {
            switch pain {
            case .lines: return clip.start.seconds...clip.end.seconds
            default: return max(0, clip.start.seconds - 1.5)...min(end, clip.end.seconds + 1.6)
            }
        }
        // It isn't in the cut, so show the place where it would have been.
        let slots = reel.slots(in: project)
        let before = slots.prefix { $0.id != focus.segment.id }.last { timeline.clip(for: $0.id) != nil }
        let join = before.flatMap { timeline.clip(for: $0.id)?.end.seconds } ?? 0
        return max(0, join - 1.6)...min(end, join + 1.6)
    }

    /// Their choices come along, and stay in the library.
    private func openEditor(_ project: ProjectDocument) {
        player.pause()
        guard app.save(project) else { return }
        app.intro.finish()
        app.open(project.id)
    }
}
