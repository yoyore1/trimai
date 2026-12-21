import StoreKit
import SwiftUI
import TrimCore

/// The only place the app asks for money. The price, the dates and who gets a trial all come from the App Store.
struct OfferScreen: View {
    enum Place { case sheet, intro(DemoReel) }

    let place: Place
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.allowsMotion) private var allowsMotion
    @State private var reel: DemoReel
    @State private var showsCut = false
    @State private var message: String?
    @State private var isWorking = false
    @State private var isExplaining = false
    @State private var isManaging = false

    init(place: Place) {
        self.place = place
        let reel: DemoReel = if case .intro(let shared) = place { shared } else { DemoReel() }
        _reel = State(initialValue: reel)
    }

    var body: some View {
        VStack(spacing: 0) {
            header.padding(.horizontal, 16).padding(.top, isSheet ? 12 : 6)
            GeometryReader { space in
                ScrollView {
                    VStack(spacing: 0) {
                        Text("Keep filming.\nPip handles the cuts.").trimType(.screen, size: 34).foregroundStyle(Palette.text).multilineTextAlignment(.center)
                            .minimumScaleFactor(0.75).titleSizeLimit().fixedSize(horizontal: false, vertical: true).padding(.top, 12).accessibilityAddTraits(.isHeader)
                        Spacer(minLength: 10)
                        demonstration(height: min(max(space.size.height * 0.4, 145), 238))
                        if let estimate = app.intro.estimate, estimate.hasSaving {
                            Text("Imagine \(Text("\(TimeText.big(minutes: estimate.savedPerWeek)) back").bold().foregroundStyle(Palette.action)) every week.")
                                .trimType(.body, size: 18).foregroundStyle(Palette.text).multilineTextAlignment(.center).padding(.top, 14)
                        }
                        Spacer(minLength: 10)
                    }
                    .padding(.horizontal, 23).frame(maxWidth: .infinity, minHeight: space.size.height)
                }
                .scrollBounceBehavior(.basedOnSize).scrollIndicators(.hidden)
            }
            footer.padding(.horizontal, 23).padding(.bottom, 6)
        }
        .background(Palette.canvas.ignoresSafeArea())
        .toasts()
        .presentationDetents([.large]).presentationCornerRadius(32).presentationBackground(Palette.canvas)
        .interactiveDismissDisabled(isWorking)
        .manageSubscriptionsSheet(isPresented: $isManaging)
        .sheet(isPresented: $isExplaining) { CountsSheet() }
        .task { await app.plans.refresh() }
        // Also covers a purchase approved later by a parent, and someone who already has a plan.
        .onChange(of: app.plans.plan.isUsable(at: Date()), initial: true) { _, isUsable in if isUsable { leave() } }
        .accessibilityElement(children: .contain).accessibilityIdentifier("offer")
    }

    private var isSheet: Bool { if case .sheet = place { true } else { false } }

    private var header: some View {
        ZStack {
            Image("TrimWordmark").resizable().scaledToFit().frame(width: 86).accessibilityLabel("TrimAI")
            HStack {
                CircleButton(symbol: "xmark", label: "Not now", look: .soft, action: leave)
                Spacer()
                Button("Restore") { work { await app.plans.restore() ? nil : "No plan was found for this Apple Account." } }
                    .buttonStyle(LinkStyle(colour: Palette.dim)).disabled(isWorking).accessibilityIdentifier("restore-purchases")
            }
        }
        .frame(minHeight: 46)
    }

    private func leave() {
        switch place {
        case .sheet: dismiss()
        case .intro: app.intro.finish()
        }
    }

    // MARK: What they get

    /// The cut this creator made in the demonstration, or Pip's own.
    private var project: ProjectDocument? { isSheet ? reel.firstCut : reel.practice(app.intro.proof) ?? reel.firstCut }
    private var isTheirs: Bool { project?.state != reel.firstCut?.state }

    @ViewBuilder private func demonstration(height: CGFloat) -> some View {
        if let project {
            let seconds = (Int(reel.length.seconds.rounded()), Int(project.timeline.duration.seconds.rounded()))
            VStack(spacing: 12) {
                ShotRow(reel: reel, project: project, showsCut: showsCut).frame(height: height).accessibilityHidden(true)
                Segments(options: [(false, "Original · \(seconds.0)s"), (true, "\(isTheirs ? "Your" : "Pip’s") edit · \(seconds.1)s")], selection: $showsCut)
                Text(showsCut ? payoff(project) : "A pause. A retake. A quiet pour.").trimType(.body).foregroundStyle(Palette.dim).multilineTextAlignment(.center)
            }
            .task {
                guard allowsMotion else { showsCut = true; return }
                try? await Task.sleep(for: .seconds(1.55))
                if !Task.isCancelled { showsCut = true }
            }
        } else {
            Image("TrimPipDirector").resizable().scaledToFit().frame(height: height).accessibilityHidden(true)
        }
    }

    private func payoff(_ project: ProjectDocument) -> String {
        func has(_ shot: DemoReel.Shot) -> Bool { project.timeline.clip(for: SegmentID(shot.rawValue)) != nil }
        switch isSheet ? .deadAir : app.intro.proof {
        case .bestTake: return "One shoot. Two hooks."
        case .lines: return "Stay on script. Keep rolling."
        case .brief: return has(.code) ? "Every line your client asked for." : "Catch it before your client does."
        case .deadAir: return has(.pour) ? "Cut the pauses. Keep the pour." : "Cut the pauses. Keep it moving."
        }
    }

    // MARK: What it costs

    @ViewBuilder private var footer: some View {
        VStack(spacing: 4) {
            Divider().padding(.bottom, 9)
            if let message { Notice(text: message).padding(.bottom, 8).accessibilityIdentifier("offer-message") }
            if app.plans.plan.status == .paymentFailed {
                terms("Apple couldn’t take the last payment for your plan. Update it to keep making new cuts.")
                main("Fix the payment") { isManaging = true }
            } else if app.plans.isWaitingForApproval {
                terms("Waiting for someone to approve this. It opens by itself once they do.")
                main("Waiting for approval") {}.disabled(true)
            } else {
                switch app.plans.shelf {
                case .loading:
                    terms("Checking the price with the App Store…")
                    main("One moment") {}.disabled(true)
                case .unavailable:
                    terms("The App Store can’t be reached, so there’s no price to show and nothing to buy yet.")
                    main("Try again") { work { await app.plans.refresh(); return nil } }
                case .ready:
                    if app.plans.choices.count > 1 { PlanPicker(plans: app.plans).disabled(isWorking).padding(.bottom, 10) }
                    Text(price).trimType(.body).foregroundStyle(Palette.text).multilineTextAlignment(.center).lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("offer-terms")
                    Button { isExplaining = true } label: { Text(limits).underline() }.buttonStyle(LinkStyle(colour: Palette.dim))
                    main(app.plans.trialDays.map { "Start \($0)-day free trial" } ?? "Subscribe for \(rate)", action: buy)
                }
            }
            HStack(spacing: 20) {
                Button("Not now", action: leave).buttonStyle(LinkStyle(colour: Palette.dim)).accessibilityIdentifier("not-now")
                PlanLinks()
            }
        }
    }

    private func terms(_ text: String) -> some View {
        Text(text).trimType(.body).foregroundStyle(Palette.text).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            .padding(.bottom, 10).accessibilityIdentifier("offer-terms")
    }

    private func main(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            ZStack {
                Text(title).opacity(isWorking ? 0 : 1)
                if isWorking { ProgressView().tint(Palette.onApricot) }
            }
        }
        .buttonStyle(PrimaryButtonStyle(height: 57)).disabled(isWorking).accessibilityIdentifier("offer-button")
    }

    private var rate: String { app.plans.rate(of: app.plans.choice) ?? "" }

    private var price: AttributedString {
        let text: String
        if let days = app.plans.trialDays {
            let start = Calendar.current.date(byAdding: .day, value: days, to: Date()) ?? Date()
            text = "**Free for \(TimeText.count(days, "day"))**, then **\(rate)** starting \(start.formatted(.dateTime.day().month(.abbreviated))). Renews until you cancel in Settings."
        } else {
            text = "**\(rate)**, starting today. Renews until you cancel in Settings."
        }
        return (try? AttributedString(markdown: text)) ?? AttributedString(text)
    }

    private var limits: String {
        let terms = PlanStore.terms
        let length = app.plans.choice
        let regular = "\(terms.minutes(for: length)) min of new footage a \(length == .week ? "week" : "month")"
        return app.plans.trialDays == nil ? regular : "\(terms.trialMinutes) min free, then \(regular)"
    }

    private func buy() {
        work {
            switch await app.plans.buy() {
            case .bought, .pending: nil
            case .cancelled: "Nothing was bought."
            case .failed: "The App Store couldn’t finish that. Check your connection and try again."
            }
        }
    }

    private func work(_ job: @escaping () async -> String?) {
        guard !isWorking else { return }
        (isWorking, message) = (true, nil)
        Task {
            message = await job()
            isWorking = false
        }
    }
}

/// Week, month or year, side by side. The full price is always the biggest thing on each.
private struct PlanPicker: View {
    let plans: PlanStore
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        let row = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
        row { ForEach(plans.choices, id: \.self, content: card) }
            .fixedSize(horizontal: false, vertical: true)
    }

    private func card(_ length: PlanLength) -> some View {
        let isPicked = plans.choice == length
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return Button {
            Feedback.send(.choice)
            plans.choice = length
        } label: {
            VStack(spacing: 2) {
                Text(length.rawValue.capitalized).trimType(.smallBold).foregroundStyle(Palette.dim)
                Text(plans.price(of: length) ?? "").trimType(.bodyBold).foregroundStyle(Palette.text)
                if let note = note(length) { Text(note).trimType(.small).foregroundStyle(Palette.action) }
            }
            .lineLimit(1).minimumScaleFactor(0.7).padding(.horizontal, 6).padding(.vertical, 9)
            .frame(maxWidth: .infinity, minHeight: 66, maxHeight: .infinity)
            .background(Palette.card, in: shape)
            .overlay { shape.strokeBorder(isPicked ? Palette.apricot : Palette.soft, lineWidth: isPicked ? 2.5 : 1) }
        }
        .buttonStyle(.press).accessibilityElement(children: .combine).accessibilityAddTraits(isPicked ? .isSelected : [])
        .accessibilityIdentifier("plan-\(length.rawValue)")
    }

    private func note(_ length: PlanLength) -> String? {
        if let days = plans.trialDays(of: length) { return "\(TimeText.count(days, "day")) free" }
        return length == .year ? plans.yearSaving.map { "Save \($0)%" } : nil
    }
}

/// Five moments from the shoot. The ones the cut drops lift away and the rest take their room.
private struct ShotRow: View {
    let reel: DemoReel
    let project: ProjectDocument
    let showsCut: Bool
    @Environment(\.allowsMotion) private var allowsMotion

    private var shots: [(shot: DemoReel.Shot, isKept: Bool)] {
        let kept = Set(project.timeline.clips.compactMap { project.material.segment($0.segmentID)?.id })
        return [(.think, false), (.talk, true), (.laugh, false), (.pour, kept.contains(SegmentID(DemoReel.Shot.pour.rawValue))), (.cheers, true)]
    }

    var body: some View {
        GeometryReader { space in
            let kept = Double(max(shots.filter(\.isKept).count, 1))
            let spread = allowsMotion ? Animation.timingCurve(0.19, 1, 0.28, 1, duration: 0.54).delay(showsCut ? 0.17 : 0) : nil
            HStack(spacing: 0) {
                ForEach(shots, id: \.shot) { item in
                    let isGone = showsCut && !item.isKept
                    let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
                    ShotImage(reel: reel, shot: item.shot, height: 238)
                        .overlay(alignment: .bottom) {
                            Image(systemName: item.isKept ? "checkmark" : "xmark").font(.system(size: 12, weight: .heavy)).foregroundStyle(Palette.ink)
                                .frame(width: 25, height: 25).background(item.isKept ? Palette.brightMint : Color(hex: 0xFFC2A5), in: .circle).padding(.bottom, 10)
                        }
                        .clipShape(shape).overlay { shape.strokeBorder(Palette.canvas, lineWidth: 2) }
                        .frame(width: isGone ? 0 : space.size.width / (showsCut ? kept : 5), height: space.size.height * (showsCut && item.isKept ? 0.99 : 0.83))
                        .animation(spread, value: showsCut)
                        .opacity(isGone ? 0 : 1).rotationEffect(.degrees(isGone ? -9 : 0)).offset(y: isGone ? -18 : 0)
                        .animation(allowsMotion ? .easeOut(duration: 0.24) : nil, value: showsCut)
                }
            }
            .frame(width: space.size.width, height: space.size.height)
        }
    }
}

// MARK: Shared with the plan screen

struct CountsSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        SheetPage(title: "What counts as a minute") {
            CountsText()
            Button("Got it") { dismiss() }.buttonStyle(.primary).padding(.top, 14)
        }
    }
}

struct CountsText: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("One minute of new footage uses one minute, however long the finished video is.")
            Text("Editing, captions, new versions, retries and saving again use nothing more, as long as it’s the same footage. The sample is always free.")
            Text("If something doesn’t fit, you’ll see that before any work starts. You can pick a shorter part or wait for your plan to renew.")
        }
        .trimType(.body).foregroundStyle(Palette.dim).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
    }
}

struct PlanLinks: View {
    var body: some View {
        HStack(spacing: 20) {
            if let terms = Self.address("TrimTermsURL") { Link("Terms", destination: terms) }
            if let privacy = Self.address("TrimPrivacyURL") {
                Link("Privacy", destination: privacy)
            } else {
                #if DEBUG
                Text("No privacy link yet")
                #endif
            }
        }
        .buttonStyle(LinkStyle(colour: Palette.dim)).trimType(.small).foregroundStyle(Palette.dim)
    }

    /// Set in the build settings. An empty one shows nothing in the version people get.
    private static func address(_ key: String) -> URL? {
        (Bundle.main.object(forInfoDictionaryKey: key) as? String).flatMap { $0.isEmpty ? nil : URL(string: $0) }
    }
}
