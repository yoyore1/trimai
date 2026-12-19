import SwiftUI
import TrimCore

/// The first run, one step at a time. The step is saved, so closing the app and coming back carries on from here.
struct OnboardingFlow: View {
    @Environment(AppModel.self) private var app
    @Environment(\.allowsMotion) private var allowsMotion
    @State private var reel = DemoReel()

    var body: some View {
        ZStack {
            Palette.canvas.ignoresSafeArea()
            step.id(app.intro.step).transition(.opacity)
        }
        .animation(allowsMotion ? .trimQuick : nil, value: app.intro.step)
        .onChange(of: app.intro.step, initial: true) {
            // Without sample footage there is nothing true to show in these two.
            if !reel.isAvailable, app.intro.step == .reveal || app.intro.step == .proof { app.intro.next() }
        }
    }

    @ViewBuilder private var step: some View {
        switch app.intro.step {
        case .opener: OpenerScreen(reel: reel)
        case .reveal: if let project = reel.firstCut { RevealScreen(reel: reel, project: project) }
        case .film: FilmQuestion(reel: reel)
        case .pain: PainQuestion()
        case .workload: WorkloadQuestion()
        case .week: WeekScreen(reel: reel)
        case .savings: SavingsScreen()
        case .year: YearScreen(reel: reel)
        case .proof: ProofScreen(reel: reel)
        case .offer: OfferScreen(place: .intro(reel))
        }
    }
}

/// The frame around a step: a way back, where you are, a way past it, and one button that stays in reach. What's
/// between them scrolls only when the phone is too small for it.
struct IntroPage<Content: View, Footer: View>: View {
    enum Place: Equatable { case question(Int), story(Int), proof }

    let place: Place
    /// The first story screen plays again instead of going back.
    var replay: (() -> Void)?
    /// Gets the height it has to fill.
    @ViewBuilder let content: (CGFloat) -> Content
    @ViewBuilder let footer: Footer
    @Environment(AppModel.self) private var app

    var body: some View {
        VStack(spacing: 0) {
            header.padding(.horizontal, 16).padding(.top, 6)
            if case .story(let number) = place { StepBar(done: number, count: 4, height: 5).padding(.horizontal, 24).padding(.top, 12) }
            GeometryReader { space in
                ScrollView {
                    content(space.size.height).padding(.horizontal, 23).frame(maxWidth: .infinity, minHeight: space.size.height)
                }
                .scrollBounceBehavior(.basedOnSize).scrollIndicators(.hidden)
            }
            footer.padding(.horizontal, 23).padding(.top, 8).padding(.bottom, 8)
        }
        .background(Palette.canvas.ignoresSafeArea())
    }

    private var header: some View {
        ZStack {
            switch place {
            case .question(let number): StepBar(done: number, count: 3, height: 5).frame(width: 96)
            case .story: Image("TrimWordmark").resizable().scaledToFit().frame(width: 86).accessibilityLabel("TrimAI")
            case .proof: Text("Try it").trimType(.bodyBold).foregroundStyle(Palette.text)
            }
            HStack {
                CircleButton(symbol: "chevron.left", label: "Back", look: isStory ? .soft : .plain) { app.intro.back() }
                    .opacity(app.intro.canGoBack ? 1 : 0).disabled(!app.intro.canGoBack)
                if let replay { CircleButton(symbol: "arrow.counterclockwise", label: "Replay", look: .plain, action: replay) }
                Spacer()
                Button("Skip") { app.intro.skip() }.buttonStyle(LinkButtonStyle(colour: Palette.dim)).padding(.trailing, 6)
                    .accessibilityIdentifier("skip")
            }
        }
        .frame(minHeight: 46)
    }

    private var isStory: Bool { if case .story = place { true } else { false } }
}

struct StepBar: View {
    let done: Int
    let count: Int
    let height: CGFloat

    var body: some View {
        HStack(spacing: 5) {
            ForEach(1...count, id: \.self) { number in
                Capsule().fill(number <= done ? Palette.apricot : Palette.soft).frame(height: height)
            }
        }
        .accessibilityElement().accessibilityLabel("Step \(done) of \(count)")
    }
}

struct IntroTitle: View {
    let text: Text
    var detail: String?
    var size: CGFloat = 36

    init(_ text: Text, detail: String? = nil, size: CGFloat = 36) { (self.text, self.detail, self.size) = (text, detail, size) }

    var body: some View {
        VStack(spacing: 10) {
            text.trimType(.screen, size: size).foregroundStyle(Palette.text).minimumScaleFactor(0.75).titleSizeLimit().accessibilityAddTraits(.isHeader)
            if let detail { Text(detail).trimType(.body).foregroundStyle(Palette.dim).lineSpacing(2).frame(maxWidth: 330) }
        }
        .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
    }
}
