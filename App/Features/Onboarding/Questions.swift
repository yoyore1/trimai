import SwiftUI
import TrimCore

extension FilmType {
    var words: (title: String, detail: String, symbol: String, tint: Token.Tint) {
        switch self {
        case .ugc: ("UGC & brand deals", "Product demos, reviews, ads", "movieclapper", .peach)
        case .talking: ("Talking to camera", "Shorts, Reels, stories", "mic", .mint)
        case .howTo: ("How-to videos", "Tutorials and walkthroughs", "book", .lilac)
        case .business: ("Business & education", "Demos, coaching, courses", "briefcase", .butter)
        case .mix: ("A mix of things", "A little of everything", "square.3.layers.3d", .neutral)
        }
    }

    /// Tutorials need their pauses. Talking videos rarely do.
    var startingStyle: EditStyle {
        var style = EditStyle()
        style.pace = switch self {
        case .howTo: .relaxed
        case .talking: .tight
        default: .natural
        }
        return style
    }

    fileprivate var painQuestion: String {
        switch self {
        case .ugc: "Choose the biggest headache on a brand shoot."
        case .talking: "Where do you get stuck on a talking video?"
        case .howTo: "What gets in the way of a clear demo?"
        case .business: "What takes the most effort on a shoot?"
        case .mix: "Pick the one you’d most like to fix."
        }
    }

    /// The likeliest answer comes first.
    fileprivate var painOrder: [EditingPain] {
        switch self {
        case .ugc: [.deadAir, .bestTake, .lines, .brief]
        case .talking: [.bestTake, .deadAir, .lines, .brief]
        case .business: [.lines, .deadAir, .bestTake, .brief]
        case .howTo, .mix: [.deadAir, .lines, .bestTake, .brief]
        }
    }
}

struct FilmQuestion: View {
    let reel: DemoReel
    @Environment(AppModel.self) private var app

    var body: some View {
        IntroPage(place: .question(1)) { height in
            VStack(spacing: 0) {
                art.frame(height: height < 600 ? 84 : min(height * 0.2, 132)).padding(.top, 4)
                IntroTitle(Text("What do you film?"), detail: "Pip will use your answer to set up your first edit.").padding(.top, 14).padding(.bottom, 18)
                VStack(spacing: 9) {
                    ForEach(FilmType.allCases, id: \.self) { film in
                        let words = film.words
                        AnswerRow(title: words.title, detail: words.detail, symbol: words.symbol, tint: words.tint, isChosen: app.intro.film == film) { choose(film) }
                            .accessibilityIdentifier("film-\(film.rawValue)")
                    }
                }
                Spacer(minLength: 0)
            }
        } footer: {
            Text("One tap to choose · 3 quick questions").trimType(.caption).foregroundStyle(Palette.dim)
        }
        .background { WarmGlow() }
    }

    private func choose(_ film: FilmType) {
        Feedback.send(.choice)
        let preferences = app.preferences
        // Settings the creator has already changed stay theirs.
        if preferences.style == (preferences.film?.startingStyle ?? EditStyle()) { preferences.style = film.startingStyle }
        preferences.film = film
        app.intro.choose(film: film)
    }

    /// Pip between two strips of film.
    private var art: some View {
        GeometryReader { space in
            let height = space.size.height
            ZStack {
                if reel.isAvailable {
                    strip([.bag, .pour], height: height * 0.45).rotationEffect(.degrees(-12)).offset(x: -height * 0.68, y: height * 0.05)
                    strip([.laugh, .glass], height: height * 0.45).rotationEffect(.degrees(10)).offset(x: height * 0.68, y: height * 0.05)
                }
                Image("TrimPipDirector").resizable().scaledToFit().frame(height: height)
            }
            .frame(width: space.size.width, height: height)
        }
        .accessibilityHidden(true)
    }

    private func strip(_ shots: [DemoReel.Shot], height: CGFloat) -> some View {
        HStack(spacing: 3) {
            ForEach(shots, id: \.self) { shot in
                ShotImage(reel: reel, shot: shot, height: 90).frame(width: height * 0.78, height: height - 8)
                    .clipShape(.rect(cornerRadius: 8, style: .continuous))
            }
        }
        .padding(4).background(Color(hex: 0x25252B), in: .rect(cornerRadius: 12, style: .continuous))
        .shadow(color: Color(hex: 0x603319).opacity(0.12), radius: 6, y: 5)
    }
}

struct PainQuestion: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let film = app.intro.film ?? .mix
        IntroPage(place: .question(2)) { height in
            VStack(spacing: 0) {
                let size: CGFloat = height < 600 ? 84 : min(height * 0.18, 122)
                HStack(spacing: -size * 0.07) {
                    face("TrimCue", 0xBAF7E4, size: size * 0.77)
                    face("TrimPipListening", 0xFFB480, size: size).zIndex(1)
                    face("TrimScout", 0xDACCFF, size: size * 0.77)
                }
                .accessibilityHidden(true).padding(.top, 10)
                IntroTitle(Text("What slows you down?"), detail: film.painQuestion).padding(.top, 14).padding(.bottom, 20)
                VStack(spacing: 10) {
                    ForEach(film.painOrder, id: \.self) { pain in
                        let words = words(pain, film)
                        AnswerRow(title: words.0, detail: words.1, symbol: words.2, tint: words.3, isChosen: app.intro.pain == pain) {
                            Feedback.send(.choice)
                            app.intro.choose(pain: pain)
                        }
                        .accessibilityIdentifier("pain-\(pain.rawValue)")
                    }
                }
                Spacer(minLength: 0)
            }
        } footer: {
            Text("We’ll show you how to fix it.").trimType(.caption).foregroundStyle(Palette.dim)
        }
        .background { WarmGlow() }
    }

    private func face(_ image: String, _ colour: UInt32, size: CGFloat) -> some View {
        Image(image).resizable().scaledToFit().padding(size * 0.09).frame(width: size, height: size)
            .background(Color(hex: colour), in: .circle).overlay { Circle().strokeBorder(.white, lineWidth: 4) }
            .shadow(color: Color(hex: 0x6E4120).opacity(0.1), radius: 6, y: 4)
    }

    private func words(_ pain: EditingPain, _ film: FilmType) -> (String, String, String, Token.Tint) {
        switch pain {
        case .deadAir: ("Cutting dead air", film == .talking ? "Keep your natural rhythm." : "Keep the important quiet shots.", "scissors", .peach)
        case .bestTake: ("Picking the best take", "Try the other opening in one tap.", "movieclapper", .neutral)
        case .lines: ("Forgetting my lines", "Put the script right by the lens.", "character.cursor.ibeam", .mint)
        case .brief: ("Checking the brief", "Find a missing line before delivery.", "list.clipboard", .lilac)
        }
    }
}

struct WorkloadQuestion: View {
    @Environment(AppModel.self) private var app
    @State private var videos = Double(EditingEstimate.example.videosPerWeek)
    @State private var minutes = Double(EditingEstimate.example.minutesPerVideo)
    @State private var isExample = true

    var body: some View {
        IntroPage(place: .question(3)) { _ in
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("How much time goes into editing?").trimType(.screen, size: 34).foregroundStyle(Palette.text).minimumScaleFactor(0.75)
                        .titleSizeLimit().accessibilityAddTraits(.isHeader)
                    Text("Use a typical week. Estimates are fine.").trimType(.body).foregroundStyle(Palette.dim)
                }
                .fixedSize(horizontal: false, vertical: true).padding(.top, 18).padding(.bottom, 22)
                VStack(alignment: .leading, spacing: 10) {
                    Text("Videos per week").trimType(.bodyBold).foregroundStyle(Palette.text)
                    HStack {
                        step("minus", "One fewer video", -1)
                        Spacer()
                        Text("\(Int(videos))").trimType(.display, size: 57).foregroundStyle(Palette.text).monospacedDigit().contentTransition(.numericText())
                            .titleSizeLimit().accessibilityLabel(TimeText.count(Int(videos), "video") + " a week").accessibilityIdentifier("videos")
                        Spacer()
                        step("plus", "One more video", 1)
                    }
                    slider($videos, EditingEstimate.videoLimits, step: 1, "Videos per week", from: "1", to: "30")
                    Divider().padding(.vertical, 6)
                    HStack {
                        Text("Editing time per video").trimType(.bodyBold)
                        Spacer()
                        Text("\(Int(minutes)) min").trimType(.action).monospacedDigit().foregroundStyle(Palette.action).accessibilityIdentifier("minutes")
                    }
                    .foregroundStyle(Palette.text)
                    slider($minutes, EditingEstimate.minuteLimits, step: 5, "Editing minutes per video", from: "5 min", to: "3 hours")
                }
                .padding(18).background(Palette.card, in: .rect(cornerRadius: 24, style: .continuous))
                HStack(spacing: 10) {
                    Image(systemName: "clock").font(.system(size: 18, weight: .semibold)).accessibilityHidden(true)
                    Text("\(Int(videos)) × \(Int(minutes)) min").trimType(.small)
                    Spacer(minLength: 4)
                    Text("\(TimeText.short(minutes: videos * minutes)) / week").trimType(.bodyBold)
                }
                .foregroundStyle(Palette.onPeach).padding(15).background(Palette.peach, in: .rect(cornerRadius: 17, style: .continuous)).padding(.top, 12)
                .accessibilityElement(children: .combine)
                Text(isExample ? "These are example numbers. Change them to yours." : "This is time spent editing, not how much you film.")
                    .trimType(.small).foregroundStyle(Palette.dim).padding(.top, 10)
                Spacer(minLength: 0)
            }
        } footer: {
            VStack(spacing: 3) {
                Button(action: accept) { Label("See my time breakdown", systemImage: "waveform") }.buttonStyle(.primary).accessibilityIdentifier("see-breakdown")
                Button("Skip the estimate") { app.intro.skip() }.buttonStyle(LinkButtonStyle(colour: Palette.text))
            }
        }
        .onAppear {
            guard let known = app.intro.estimate else { return }
            (videos, minutes, isExample) = (Double(known.videosPerWeek), Double(known.minutesPerVideo), false)
        }
        .onChange(of: [videos, minutes]) { isExample = false }
    }

    private func accept() {
        let known = app.intro.estimate
        // A saving the creator chose still holds while the length of an edit is the same.
        let saved = known?.minutesPerVideo == Int(minutes) ? known?.minutesSaved : nil
        app.intro.accept(EditingEstimate(videosPerWeek: Int(videos), minutesPerVideo: Int(minutes), minutesSaved: saved))
    }

    private func step(_ symbol: String, _ label: String, _ change: Double) -> some View {
        let limits = Double(EditingEstimate.videoLimits.lowerBound)...Double(EditingEstimate.videoLimits.upperBound)
        return Button {
            Feedback.send(.choice)
            withAnimation(.trimQuick) { videos = min(max(videos + change, limits.lowerBound), limits.upperBound) }
        } label: {
            Image(systemName: symbol).font(.system(size: 21, weight: .semibold)).foregroundStyle(Palette.text)
                .frame(width: 57, height: 57).background(Palette.well, in: .circle)
        }
        .buttonStyle(.press).disabled(!limits.contains(videos + change)).accessibilityLabel(label)
    }

    private func slider(_ value: Binding<Double>, _ limits: ClosedRange<Int>, step: Double, _ label: String, from: String, to: String) -> some View {
        VStack(spacing: 0) {
            TrackSlider(label, value: value, in: Double(limits.lowerBound)...Double(limits.upperBound), step: step)
            HStack { Text(from); Spacer(); Text(to) }.trimType(.caption).foregroundStyle(Palette.dim).accessibilityHidden(true)
        }
    }
}

// MARK: Pieces

private struct AnswerRow: View {
    let title: String
    let detail: String
    let symbol: String
    let tint: Token.Tint
    let isChosen: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            RowLabel(token: Token(symbol, tint: tint, size: 44), title: title, detail: detail) {
                Image(systemName: isChosen ? "checkmark.circle.fill" : "chevron.right").font(.system(size: isChosen ? 20 : 15, weight: .semibold))
                    .foregroundStyle(isChosen ? Palette.action : Palette.dim).accessibilityHidden(true)
            }
            .padding(.horizontal, 13)
            .background(Palette.card, in: .rect(cornerRadius: 19, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 19, style: .continuous).strokeBorder(isChosen ? Palette.apricot : Palette.hairline) }
        }
        .buttonStyle(.press).accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}

private struct WarmGlow: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        RadialGradient(colors: [Color(hex: 0xFFDAA8).opacity(scheme == .dark ? 0.1 : 0.75), .clear], center: UnitPoint(x: 0.5, y: 0.14), startRadius: 0, endRadius: 330)
            .ignoresSafeArea().allowsHitTesting(false)
    }
}
