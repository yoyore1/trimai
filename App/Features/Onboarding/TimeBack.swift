import SwiftUI
import TrimCore

// Your week, what you could save, and your year. Every number comes from the creator's own estimate.

/// A number of minutes in words, in steps of five while it is still counting.
private struct CountingTime: View, Animatable {
    var minutes: Double
    let target: Double

    var animatableData: Double {
        get { minutes }
        set { minutes = newValue }
    }

    var body: some View {
        Text(TimeText.big(minutes: minutes == target ? target : (minutes / 5).rounded() * 5)).monospacedDigit()
    }
}

extension Animation {
    /// A little overshoot, like a card landing on a table.
    fileprivate static func pop(_ duration: Double, after delay: Double = 0) -> Animation {
        .timingCurve(0.18, 0.85, 0.35, 1.22, duration: duration).delay(delay)
    }
}

/// Comes up from slightly below, at its moment in the story.
private struct Arrival: ViewModifier {
    let isHere: Bool
    let delay: Double
    @Environment(\.allowsMotion) private var allowsMotion

    func body(content: Content) -> some View {
        content.scaleEffect(isHere || !allowsMotion ? 1 : 0.5).offset(y: isHere || !allowsMotion ? 0 : 20).opacity(isHere ? 1 : 0)
            .animation(allowsMotion ? .pop(0.6, after: delay) : nil, value: isHere)
    }
}

extension View {
    fileprivate func arrives(_ isHere: Bool, after delay: Double) -> some View { modifier(Arrival(isHere: isHere, delay: delay)) }
}

/// The warm light behind the week's cards.
private struct SceneGlow: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Ellipse().fill(EllipticalGradient(colors: [Color(hex: 0xFFCB8C).opacity(0.62), Color(hex: 0xFFE8CC).opacity(0.46), .clear]))
            .opacity(scheme == .dark ? 0.22 : 1)
    }
}

// MARK: Your week in edits

struct WeekScreen: View {
    let reel: DemoReel
    @Environment(AppModel.self) private var app
    /// Changes to play the scene again.
    @State private var run = 0
    @State private var isAdjusting = false

    var body: some View {
        let estimate = app.intro.estimate ?? .example
        IntroPage(place: .story(1), replay: { run += 1 }) { height in
            VStack(spacing: 0) {
                IntroTitle(Text("Your week in edits")).padding(.top, 16)
                Spacer(minLength: 8)
                WeekScene(reel: reel, estimate: estimate, height: height).id("\(run) \(estimate.hashValue)").layoutPriority(1)
                Spacer(minLength: 12)
                Button { isAdjusting = true } label: {
                    HStack(spacing: 7) {
                        Text(estimate.videosPerWeek == 1 ? "1 video · \(estimate.minutesPerVideo) min editing"
                             : "\(estimate.videosPerWeek) videos · \(estimate.minutesPerVideo) min each")
                        Image(systemName: "pencil").font(.system(size: 14, weight: .bold))
                    }
                    .trimType(.bodyBold).foregroundStyle(Palette.onPeach).padding(.horizontal, 16).frame(minHeight: 44).background(Palette.peach, in: .capsule)
                }
                .buttonStyle(.press).accessibilityHint("Changes your estimate").accessibilityIdentifier("adjust")
                Spacer(minLength: 8)
            }
        } footer: {
            Button("See what I could save") { app.intro.next() }.buttonStyle(PrimaryButtonStyle(height: 60)).accessibilityIdentifier("next")
        }
        .sheet(isPresented: $isAdjusting) { EstimateSheet() }
    }
}

private struct WeekScene: View {
    let reel: DemoReel
    let estimate: EditingEstimate
    let height: CGFloat
    @Environment(\.allowsMotion) private var allowsMotion
    @State private var isOut = false
    @State private var isDipping = false
    @State private var minutes = 0.0

    var body: some View {
        VStack(spacing: 0) {
            fan.aspectRatio(1.13, contentMode: .fit).frame(maxHeight: max(height * 0.52, 190)).accessibilityHidden(true)
            CountingTime(minutes: minutes, target: estimate.weeklyMinutes).trimType(.display, size: 51).foregroundStyle(Palette.text)
                .lineLimit(1).minimumScaleFactor(0.7).titleSizeLimit()
                .background(alignment: .bottom) {
                    Underline().trim(from: 0, to: isOut ? 1 : 0).stroke(Palette.apricot, style: StrokeStyle(lineWidth: 6, lineCap: .round, lineJoin: .round))
                        .frame(height: 15).offset(y: 8).animation(allowsMotion ? .easeInOut(duration: 0.48).delay(1.24) : nil, value: isOut)
                }
            Text("spent editing every week").trimType(.body, size: 19).foregroundStyle(Palette.dim).padding(.top, 17)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(TimeText.big(minutes: estimate.weeklyMinutes)) spent editing every week").accessibilityIdentifier("weekly-total")
        .task { await play() }
    }

    private func play() async {
        isOut = true
        guard allowsMotion else { return minutes = estimate.weeklyMinutes }
        withAnimation(.easeInOut(duration: 1.32)) { minutes = estimate.weeklyMinutes }
        // Pip ducks as the last card lands.
        try? await Task.sleep(for: .seconds(landing))
        guard !Task.isCancelled else { return }
        Feedback.send(.cut)
        withAnimation(.easeInOut(duration: 0.2)) { isDipping = true }
        try? await Task.sleep(for: .seconds(0.2))
        withAnimation(.easeInOut(duration: 0.22)) { isDipping = false }
    }

    /// Five cards stand for any busier week. The total is always the real one.
    private var cards: [(shot: DemoReel.Shot, place: Double)] {
        let places: [Double] = switch min(estimate.videosPerWeek, 5) {
        case 1: [0]
        case 2: [-1, 1]
        case 3: [0, -1.6, 1.6]
        case 4: [-0.57, 0.57, -1.8, 1.8]
        default: [0, -0.94, 0.94, -1.83, 1.83]
        }
        let shots: [DemoReel.Shot] = [.talk, .pour, .bag, .cheers, .think]
        return zip(shots, places).map { (shot: $0, place: $1) }
    }

    private var landing: Double { 0.12 + 0.18 * Double(cards.count - 1) + 0.34 }

    private var fan: some View {
        GeometryReader { space in
            let (wide, tall) = (space.size.width, space.size.height)
            let card = CGSize(width: wide * 0.33, height: tall * 0.6)
            ZStack(alignment: .top) {
                SceneGlow().frame(width: wide * 1.1, height: tall * 1.1)
                ForEach(Array(cards.enumerated()), id: \.offset) { index, item in
                    let isHere = isOut || !allowsMotion
                    picture(item.shot, index).frame(width: card.width, height: card.height)
                        .clipShape(.rect(cornerRadius: 18, style: .continuous))
                        .overlay(alignment: .topLeading) {
                            Image(systemName: "play.fill").font(.system(size: 12)).foregroundStyle(.white).shadow(color: .black.opacity(0.3), radius: 2).padding(12)
                        }
                        .overlay { RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.white, lineWidth: 5) }
                        .shadow(color: Color(hex: 0x5C2F1A).opacity(0.16), radius: 8, y: 5)
                        .scaleEffect(isHere ? 1 : 0.43, anchor: UnitPoint(x: 0.5, y: 0.9))
                        .rotationEffect(.degrees(isHere ? item.place * 14 : -7), anchor: UnitPoint(x: 0.5, y: 0.9))
                        .offset(x: isHere ? item.place * 0.29 * card.width : 0,
                                y: tall * 0.03 + (isHere ? abs(item.place) * 0.09 * card.height : 0.42 * card.height))
                        .opacity(isHere ? 1 : 0)
                        .animation(allowsMotion ? .pop(0.66, after: 0.12 + 0.18 * Double(index)) : nil, value: isOut)
                        .zIndex(Double(cards.count - index))
                }
                Image("TrimPipDirector").resizable().scaledToFit().frame(width: wide * 0.51)
                    .scaleEffect(x: isDipping ? 1.04 : 1, y: isDipping ? 0.94 : 1, anchor: .bottom).rotationEffect(.degrees(isDipping ? -4 : 0)).offset(y: isDipping ? 6 : 0)
                    .arrives(isOut, after: 0)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom).offset(y: tall * 0.03).zIndex(10)
                Rays().stroke(Palette.apricot, style: StrokeStyle(lineWidth: wide * 0.016, lineCap: .round)).frame(width: wide * 0.13, height: wide * 0.13)
                    .rotationEffect(.degrees(15)).arrives(isOut, after: 1.05).position(x: wide * 0.83, y: tall * 0.76).zIndex(11)
                Sparkle().fill(Palette.apricot).frame(width: wide * 0.11, height: wide * 0.12)
                    .rotationEffect(.degrees(-20)).arrives(isOut, after: 1.05).position(x: wide * 0.14, y: tall * 0.83).zIndex(11)
            }
            .frame(width: wide, height: tall)
        }
    }

    @ViewBuilder private func picture(_ shot: DemoReel.Shot, _ index: Int) -> some View {
        if reel.isAvailable { ShotImage(reel: reel, shot: shot) } else { DrawnShot(index: index) }
    }
}

/// Stands in for a photo when the app carries no sample footage.
struct DrawnShot: View {
    let index: Int

    var body: some View {
        let looks: [(UInt32, UInt32, String)] = [(0xFFC48F, 0xE07B42, "person.fill"), (0xBFEFE0, 0x3E9C81, "cup.and.saucer.fill"), (0xE3D9FF, 0x7C63BF, "bag.fill"),
                                                 (0xFFE2A6, 0xD09B3B, "hand.thumbsup.fill"), (0xFFD3C2, 0xC4603B, "ellipsis")]
        let look = looks[index % looks.count]
        LinearGradient(colors: [Color(hex: look.0), Color(hex: look.1)], startPoint: .top, endPoint: .bottom)
            .overlay { Image(systemName: look.2).font(.system(size: 30, weight: .semibold)).foregroundStyle(.white.opacity(0.92)) }
    }
}

/// A quick pen stroke that doubles back on itself.
private struct Underline: Shape {
    func path(in rect: CGRect) -> Path {
        func at(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: rect.minX + x / 270 * rect.width, y: rect.minY + y / 26 * rect.height) }
        return Path { path in
            path.move(to: at(6, 19))
            path.addQuadCurve(to: at(265, 10), control: at(104, 0))
            path.addQuadCurve(to: at(127, 21), control: at(200, 11))
        }
    }
}

// MARK: What you could save

struct SavingsScreen: View {
    @Environment(AppModel.self) private var app
    @Environment(\.allowsMotion) private var allowsMotion
    /// One is a week, two a month and three a year. Anything between is Pip on the way.
    @State private var place = 0.0
    @State private var stop = 1
    @State private var tour: Task<Void, Never>?
    @State private var isAdjusting = false

    var body: some View {
        let estimate = app.intro.estimate ?? .example
        IntroPage(place: .story(2)) { height in
            VStack(spacing: 0) {
                if estimate.hasSaving {
                    // The number and its unit stay on one line.
                    let saved = TimeText.big(minutes: Double(estimate.minutesSaved)).replacingOccurrences(of: " ", with: "\u{00A0}")
                    IntroTitle(Text("What if you saved \(Text(saved).foregroundStyle(Palette.action)) per edit?"), size: 33)
                        .padding(.top, 16)
                    Spacer(minLength: 8)
                    Journey(place: place, estimate: estimate, select: { select($0) }, stop: stop, chartHeight: max(min(height - 275, height * 0.5, 280), 130))
                } else {
                    IntroTitle(Text("Your time is yours."), detail: "You set no time back, so there’s nothing to add up. Change it whenever you like.").padding(.top, 60)
                    Image("TrimPipDirector").resizable().scaledToFit().frame(maxHeight: 220).padding(.top, 24).accessibilityHidden(true)
                }
                Spacer(minLength: 8)
            }
        } footer: {
            VStack(spacing: 2) {
                Button(estimate.hasSaving ? "See my year" : "Continue") { app.intro.next() }.buttonStyle(PrimaryButtonStyle(height: 60)).accessibilityIdentifier("next")
                Button { isAdjusting = true } label: { Label("Adjust my estimate", systemImage: "pencil").labelStyle(TrailingIcon()) }
                    .buttonStyle(LinkStyle(colour: Palette.dim)).accessibilityIdentifier("adjust")
            }
        }
        .onAppear(perform: start)
        .onDisappear { tour?.cancel() }
        .onChange(of: estimate) { start() }
        .sheet(isPresented: $isAdjusting) { EstimateSheet() }
    }

    /// Pip walks the line once, slowly enough to see his face change, with a short rest at each stop.
    private func start() {
        tour?.cancel()
        guard allowsMotion else { (place, stop) = (3, 3); return }
        (place, stop) = (0, 1)
        tour = Task {
            for next in 1...3 {
                try? await Task.sleep(for: .seconds(next == 1 ? 0.5 : 1.25))
                guard !Task.isCancelled else { return }
                stop = next
                withAnimation(.easeInOut(duration: 0.95)) { place = Double(next) }
            }
        }
    }

    private func select(_ next: Int) {
        tour?.cancel()
        if stop != next { Feedback.send(.choice) }
        stop = next
        withAnimation(allowsMotion ? .easeInOut(duration: 0.48) : nil) { place = Double(next) }
    }
}

private struct TrailingIcon: LabelStyle {
    func makeBody(configuration: Configuration) -> some View { HStack(spacing: 6) { configuration.title; configuration.icon } }
}

/// Pip on his way up the line. He starts out plain, with his arm down and his beak shut, smiles on the way, and waves
/// with happy eyes at the top. Going back down, it all goes back too.
private struct ClimbingPip: View {
    let place: Double
    let side: CGFloat
    @Environment(\.allowsMotion) private var allowsMotion

    private var isOn: Bool {
        #if DEBUG
        // Screen tests wait for things to stop moving.
        if UserDefaults.standard.bool(forKey: "TrimStillPip") { return false }
        #endif
        return allowsMotion
    }

    /// Zero until he's nearly at the top, where it's one.
    private var joy: Double { min(max((place - 2.7) / 0.3, 0), 1) }

    /// How far his arm is from being up, in degrees.
    private var arm: Double {
        let stops = [-135.0, -125, -72, 0]
        let from = min(max(Int(place), 0), 2)
        return stops[from] + (stops[from + 1] - stops[from]) * (place - Double(from))
    }

    var body: some View {
        TimelineView(.animation(paused: !isOn)) { now in
            let time = isOn ? now.date.timeIntervalSinceReferenceDate : 0
            // Three steps between one stop and the next.
            let step = isOn ? sin(place * 3 * .pi) : 0
            // Two hops, and then a moment on his feet.
            let beat = time.truncatingRemainder(dividingBy: 2.6)
            let hop = beat < 0.8 ? abs(sin(beat / 0.4 * .pi)) * joy : 0
            ZStack {
                layer("TrimPipWaveBody")
                layer(place > 1.5 ? "TrimPipFaceOpen" : "TrimPipFaceShut")
                if joy > 0.3 { layer("TrimPipFaceHappy") }
                else if isOn, time.truncatingRemainder(dividingBy: 3.4) < 0.13 { layer("TrimPipFaceBlink") }
                layer("TrimPipWavePart").rotationEffect(.degrees(arm + 15 * sin(time * 9) * joy), anchor: UnitPoint(x: 0.34, y: 0.51))
            }
            .frame(width: side, height: side)
            .shadow(color: Color(hex: 0x58200A).opacity(0.1), radius: 3, y: 4)
            .scaleEffect(x: 1 - 0.008 * sin(time * 2.2), y: 1 + 0.012 * sin(time * 2.2) + 0.03 * hop, anchor: .bottom)
            .rotationEffect(.degrees(7 * step + 3 * sin(time * 4.5) * joy), anchor: .bottom)
            .offset(y: -side * (0.05 * abs(step) + 0.1 * hop))
        }
        .frame(width: side, height: side)
    }

    private func layer(_ name: String) -> some View { Image(name).resizable().scaledToFit() }
}

/// The total and the line it belongs to. The height of the line is only an illustration, so the labels carry the amounts.
private struct Journey: View, Animatable {
    var place: Double
    let estimate: EditingEstimate
    let select: (Int) -> Void
    let stop: Int
    let chartHeight: CGFloat

    var animatableData: Double {
        get { place }
        set { place = newValue }
    }

    private static let canvas = CGSize(width: 350, height: 222)
    private static let ground = 201.0
    private static let stops: [CGPoint] = [CGPoint(x: 18, y: 186), CGPoint(x: 59, y: 177), CGPoint(x: 175, y: 148), CGPoint(x: 291, y: 67)]
    private static let bends: [(CGPoint, CGPoint)] = [(CGPoint(x: 34, y: 183.3), CGPoint(x: 47.7, y: 180.3)), (CGPoint(x: 106, y: 164), CGPoint(x: 128, y: 160)),
                                                      (CGPoint(x: 224, y: 135), CGPoint(x: 259, y: 95))]

    private var totals: [Double] { [0, estimate.savedPerWeek, estimate.savedPerMonth, estimate.savedPerYear] }

    var body: some View {
        VStack(spacing: 4) {
            VStack(spacing: 5) {
                Text(total).trimType(.display, size: 51).foregroundStyle(Palette.action).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7).titleSizeLimit()
                Text("back in a \(["week", "month", "year"][max(Int(place.rounded()), 1) - 1])").trimType(.body, size: 19).foregroundStyle(Palette.dim)
            }
            .accessibilityElement(children: .combine).accessibilityIdentifier("saved-total")
            chart.frame(height: chartHeight).accessibilityHidden(true)
            HStack(spacing: 6) { ForEach(1...3, id: \.self, content: choice) }.frame(maxWidth: 380)
        }
    }

    private var total: String {
        let from = min(Int(place), 2)
        let share = place - Double(from)
        // Exact at a stop, in steps of five on the way there.
        if share == 0 { return TimeText.big(minutes: totals[from]) }
        if share >= 1 { return TimeText.big(minutes: totals[from + 1]) }
        return TimeText.big(minutes: ((totals[from] + (totals[from + 1] - totals[from]) * share) / 5).rounded() * 5)
    }

    private func choice(_ number: Int) -> some View {
        Button { select(number) } label: {
            Text(["Week", "Month", "Year"][number - 1]).trimType(.bodyBold).foregroundStyle(stop == number ? Palette.onPeach : Palette.dim)
                .frame(maxWidth: .infinity, minHeight: 44).background(stop == number ? Palette.peach : .clear, in: .capsule).contentShape(Capsule())
        }
        .buttonStyle(.plain).accessibilityAddTraits(stop == number ? .isSelected : [])
        .accessibilityLabel("\(["Week", "Month", "Year"][number - 1]), \(TimeText.big(minutes: totals[number])) back")
        .accessibilityIdentifier("span-\(number)")
    }

    private var chart: some View {
        GeometryReader { space in
            let scale = min(space.size.width / Self.canvas.width, space.size.height / Self.canvas.height)
            let pip = Self.point(at: place)
            ZStack(alignment: .topLeading) {
                Canvas { canvas, _ in
                    canvas.scaleBy(x: scale, y: scale)
                    draw(in: &canvas, pip: pip)
                }
                ClimbingPip(place: place, side: 84 * scale)
                    .frame(width: 0, height: 0, alignment: .bottom)
                    .offset(x: pip.x * scale, y: (pip.y - 3) * scale)
            }
            .frame(width: Self.canvas.width * scale, height: Self.canvas.height * scale)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        }
    }

    private func draw(in canvas: inout GraphicsContext, pip: CGPoint) {
        let ground = Self.ground
        canvas.stroke(Path { $0.move(to: CGPoint(x: 14, y: ground)); $0.addLine(to: CGPoint(x: 336, y: ground)) }, with: .color(Palette.hairline), lineWidth: 1.4)
        let walked = Self.line(to: place)
        var area = walked
        area.addLine(to: CGPoint(x: pip.x, y: ground))
        area.addLine(to: CGPoint(x: Self.stops[0].x, y: ground))
        area.closeSubpath()
        canvas.fill(area, with: .linearGradient(Gradient(colors: [Color(hex: 0xFF914F).opacity(0.45), Color(hex: 0xFFB960).opacity(0.07)]),
                                                startPoint: CGPoint(x: 0, y: 67), endPoint: CGPoint(x: 0, y: ground)))
        canvas.stroke(Self.line(to: 3), with: .color(Color(hex: 0xF7D7BF).opacity(0.9)), style: StrokeStyle(lineWidth: 3, lineCap: .round, dash: [2, 8]))
        canvas.stroke(walked, with: .color(Color(hex: 0xFF853D)), style: StrokeStyle(lineWidth: 5.5, lineCap: .round, lineJoin: .round))
        for number in 1...3 where place >= Double(number) - 0.01 {
            let spot = Self.stops[number]
            canvas.stroke(Path { $0.move(to: spot); $0.addLine(to: CGPoint(x: spot.x, y: ground)) }, with: .color(Color(hex: 0xCE8961)), style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
            let dot = Path(ellipseIn: CGRect(x: spot.x - 7, y: spot.y - 7, width: 14, height: 14))
            canvas.fill(dot, with: .color(Color(hex: 0xFF833C)))
            canvas.stroke(dot, with: .color(.white), lineWidth: 3)
            // A label waits until Pip has moved off it. The last one sits under the line, out of Pip's way.
            guard number == 3 || abs(pip.x - spot.x) >= 49 else { continue }
            let label = Text(TimeText.short(minutes: totals[number])).font(.custom("DMSans-Bold", size: 16)).foregroundStyle(Palette.text)
            canvas.draw(label, at: CGPoint(x: spot.x, y: number == 3 ? spot.y + 27 : spot.y - 23))
        }
    }

    /// Where the line is after this much of the way, with equal steps along the ground.
    private static func point(at place: Double) -> CGPoint {
        let from = min(max(Int(place), 0), 2)
        let (start, end, bend) = (stops[from], stops[from + 1], bends[from])
        let x = start.x + (end.x - start.x) * min(max(place - Double(from), 0), 1)
        func curve(_ t: Double) -> CGPoint {
            let (a, b, c, d) = (pow(1 - t, 3), 3 * pow(1 - t, 2) * t, 3 * (1 - t) * t * t, t * t * t)
            return CGPoint(x: a * start.x + b * bend.0.x + c * bend.1.x + d * end.x, y: a * start.y + b * bend.0.y + c * bend.1.y + d * end.y)
        }
        var (low, high) = (0.0, 1.0)
        for _ in 0..<14 {
            let middle = (low + high) / 2
            if curve(middle).x < x { low = middle } else { high = middle }
        }
        return curve(high)
    }

    private static func line(to place: Double) -> Path {
        Path { path in
            path.move(to: stops[0])
            for step in stride(from: 0.04, to: place, by: 0.04) { path.addLine(to: point(at: step)) }
            path.addLine(to: point(at: place))
        }
    }
}

// MARK: Your year

struct YearScreen: View {
    let reel: DemoReel
    @Environment(AppModel.self) private var app
    @State private var isExplaining = false

    var body: some View {
        let estimate = app.intro.estimate ?? .example
        IntroPage(place: .story(3)) { height in
            VStack(spacing: 0) {
                IntroTitle(Text("What would you do with \(Text(TimeText.big(minutes: estimate.savedPerYear)).foregroundStyle(Palette.action))?"), size: 34).padding(.top, 16)
                Spacer(minLength: 8)
                YearScene(estimate: estimate, height: height).layoutPriority(1)
                Spacer(minLength: 8)
            }
        } footer: {
            VStack(spacing: 2) {
                Button(reel.isAvailable && !app.intro.hasTriedSample ? "Try a sample edit" : "Continue") { app.intro.next() }
                    .buttonStyle(PrimaryButtonStyle(height: 60)).accessibilityIdentifier("next")
                Button("How we worked it out") { isExplaining = true }.buttonStyle(LinkStyle(colour: Palette.dim))
            }
        }
        .sheet(isPresented: $isExplaining) { MathSheet(estimate: estimate) }
    }
}

private struct YearScene: View {
    let estimate: EditingEstimate
    let height: CGFloat
    @Environment(\.allowsMotion) private var allowsMotion
    @State private var isOn = false

    /// How many cells one sheet of the calendar holds.
    private static let sheet = 28

    private var days: Double { estimate.savedPerYear / 1440 }

    var body: some View {
        VStack(spacing: 0) {
            scene.aspectRatio(1.07, contentMode: .fit).frame(maxHeight: max(min(height * 0.56, height - 235), 170)).accessibilityHidden(true)
            VStack(spacing: 11) {
                Text(TimeText.fullDays(minutes: estimate.savedPerYear) ?? "Time for you").trimType(.screen, size: 32).foregroundStyle(Palette.text)
                    .minimumScaleFactor(0.75).titleSizeLimit().accessibilityIdentifier("year-total")
                Text(days >= 1 ? "Over a year, that’s extra time to film your next idea or take a day off."
                     : "That’s time you could spend filming something just for you over the next year.")
                    .trimType(.body, size: 17).foregroundStyle(Palette.dim).lineSpacing(2).frame(maxWidth: 325)
            }
            .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            .opacity(isOn ? 1 : 0).offset(y: isOn || !allowsMotion ? 0 : 12)
            .animation(allowsMotion ? .easeOut(duration: 0.5).delay(1.24) : nil, value: isOn)
        }
        .task {
            isOn = true
            guard allowsMotion else { return }
            try? await Task.sleep(for: .seconds(1.5))
            if !Task.isCancelled { Feedback.send(.cut) }
        }
    }

    private var scene: some View {
        GeometryReader { space in
            let (wide, tall) = (space.size.width, space.size.height)
            ZStack(alignment: .topLeading) {
                if allowsMotion { clock.frame(width: wide * 0.86, height: wide * 0.86).offset(x: wide * 0.07, y: tall * 0.03) }
                calendar(width: wide * 0.78).offset(x: wide * 0.05, y: tall * 0.1)
                Image("TrimPipCoffee").resizable().scaledToFit().frame(width: wide * 0.5)
                    .shadow(color: Color(hex: 0x3E2715).opacity(0.1), radius: 4, y: 8).arrives(isOn, after: 1.76)
                    .frame(width: wide * 1.01, height: tall, alignment: .bottomTrailing)
                Rays().stroke(Palette.apricot, style: StrokeStyle(lineWidth: wide * 0.015, lineCap: .round)).frame(width: wide * 0.12, height: wide * 0.12)
                    .rotationEffect(.degrees(15)).arrives(isOn, after: 1.98).position(x: wide * 0.94, y: tall * 0.28)
                Sparkle().fill(Palette.apricot).frame(width: wide * 0.1, height: wide * 0.11)
                    .rotationEffect(.degrees(-20)).arrives(isOn, after: 1.84).position(x: wide * 0.1, y: tall * 0.94)
            }
        }
    }

    /// A year goes by in under a second, then the clock tips away.
    private var clock: some View {
        GeometryReader { space in
            let side = space.size.width
            ZStack {
                Circle().fill(Palette.card).overlay { Circle().strokeBorder(Color(hex: 0xFFB077), lineWidth: 9) }
                    .shadow(color: Color(hex: 0x71431D).opacity(0.13), radius: 13, y: 10)
                ForEach(0..<12, id: \.self) { mark in
                    Capsule().fill(Palette.text).frame(width: 3, height: side * 0.045).offset(y: -side * 0.4).rotationEffect(.degrees(Double(mark) * 30))
                }
                Capsule().fill(Palette.text).frame(width: side * 0.05, height: side * 0.22).offset(y: -side * 0.1).rotationEffect(.degrees(-48))
                Capsule().fill(Color(hex: 0xFF8340)).frame(width: side * 0.04, height: side * 0.33).offset(y: -side * 0.155).rotationEffect(.degrees(isOn ? 60 : -350))
                    .animation(.timingCurve(0.45, 0, 0.2, 1, duration: 0.93), value: isOn)
                Circle().fill(Palette.text).frame(width: side * 0.07)
            }
        }
        .rotation3DEffect(.degrees(isOn ? -85 : 0), axis: (x: 1, y: 0, z: 0), perspective: 0.4).scaleEffect(isOn ? 0.82 : 1).opacity(isOn ? 0 : 1)
        .animation(.easeIn(duration: 0.48).delay(0.79), value: isOn)
    }

    private func calendar(width: CGFloat) -> some View {
        let isOpen = isOn || !allowsMotion
        let gap = width * 0.017
        let cell = (width * 0.88 - gap * 6) / 7
        let more = Int(days.rounded(.down)) - Self.sheet
        return VStack(spacing: width * 0.06) {
            Color(hex: 0xFF9659).frame(height: width * 0.15).overlay(alignment: .top) {
                HStack { ForEach(0..<3, id: \.self) { _ in Capsule().fill(Color(hex: 0x27242B)).frame(width: width * 0.045, height: width * 0.11).frame(maxWidth: .infinity) } }
                    .offset(y: -width * 0.035)
            }
            VStack(spacing: gap) {
                ForEach(0..<4, id: \.self) { row in
                    HStack(spacing: gap) { ForEach(0..<7, id: \.self) { day(row * 7 + $0, side: cell) } }
                }
            }
            .padding(.bottom, width * 0.06)
        }
        .frame(width: width).background(Palette.card)
        .clipShape(.rect(cornerRadius: 21, style: .continuous))
        .shadow(color: Color(hex: 0x71431D).opacity(0.13), radius: 13, y: 10)
        .overlay(alignment: .topTrailing) {
            if more > 0 {
                Text("+\(more) more \(more == 1 ? "day" : "days")").trimType(.smallBold).foregroundStyle(Palette.onMint).padding(.horizontal, 11).padding(.vertical, 6)
                    .background(Palette.mint, in: .capsule).offset(x: 12, y: -13).arrives(isOn, after: 2.1)
            }
        }
        .rotationEffect(.degrees(-7))
        .rotation3DEffect(.degrees(isOpen ? 0 : 82), axis: (x: 1, y: 0, z: 0), perspective: 0.4).scaleEffect(isOpen ? 1 : 0.8).opacity(isOn ? 1 : 0)
        .animation(allowsMotion ? .pop(0.58, after: 1.08) : nil, value: isOn)
    }

    /// Full days get a tick. The last one fills as far as it goes.
    private func day(_ index: Int, side: CGFloat) -> some View {
        let share = min(max(days - Double(index), 0), 1)
        let wait = 1.32 + Double(index) * min(0.074, 0.86 / max(1, days))
        return RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Palette.well).frame(width: side, height: side).overlay(alignment: .leading) {
            if share > 0 {
                Palette.brightMint.frame(width: side * share)
                    .overlay { if share == 1 { Image(systemName: "checkmark").font(.system(size: side * 0.42, weight: .heavy)).foregroundStyle(Color(hex: 0x154034)) } }
                    .opacity(isOn ? 1 : 0).scaleEffect(isOn || !allowsMotion ? 1 : 0.5)
                    .animation(allowsMotion ? .pop(0.34, after: wait) : nil, value: isOn)
            }
        }
        .clipShape(.rect(cornerRadius: 7, style: .continuous))
    }
}

// MARK: Sheets

/// Changes the estimate behind all three screens.
private struct EstimateSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var videos = EditingEstimate.example.videosPerWeek
    @State private var minutes = EditingEstimate.example.minutesPerVideo
    @State private var saved = EditingEstimate.example.minutesSaved

    private var estimate: EditingEstimate { EditingEstimate(videosPerWeek: videos, minutesPerVideo: minutes, minutesSaved: saved) }

    var body: some View {
        SheetPage(title: "Your editing week") {
            SheetCopy("Try a different routine. The time back is a goal you set and depends on your footage.")
            ListBox {
                row("Videos per week", "\(videos)", $videos, EditingEstimate.videoLimits, step: 1)
                row("Editing per video", "\(minutes) min", $minutes, EditingEstimate.minuteLimits, step: 5)
                row("Time to save per video", saved == 0 ? "None" : "\(saved) min", $saved, 0...(minutes - 1), step: EditingEstimate.savingStep(for: minutes))
            }
            Text(estimate.hasSaving ? MathSheet.sum(estimate) : "With no time saved there’s nothing to add up.").trimType(.small).foregroundStyle(Palette.action)
                .lineSpacing(2).padding(.vertical, 14).accessibilityIdentifier("math")
            Button("Update my estimate") {
                app.intro.accept(estimate)
                dismiss()
            }
            .buttonStyle(.primary).accessibilityIdentifier("update-estimate")
        }
        .onAppear {
            guard let known = app.intro.estimate else { return }
            (videos, minutes, saved) = (known.videosPerWeek, known.minutesPerVideo, known.minutesSaved)
        }
        // A goal that still fits stays as it is.
        .onChange(of: minutes) { if saved >= minutes { saved = EditingEstimate.suggestedSaving(for: minutes) } }
    }

    private func row(_ title: String, _ value: String, _ number: Binding<Int>, _ limits: ClosedRange<Int>, step: Int) -> some View {
        Stepper(value: number, in: limits, step: step) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).trimType(.small).foregroundStyle(Palette.dim)
                Text(value).trimType(.action).foregroundStyle(Palette.text).monospacedDigit()
            }
        }
        .accessibilityValue(value).frame(minHeight: 66).rowLine()
    }
}

private struct MathSheet: View {
    let estimate: EditingEstimate
    @Environment(\.dismiss) private var dismiss

    /// "2h 30m a week × 52 weeks = 130h a year. …"
    static func sum(_ estimate: EditingEstimate) -> String {
        "\(TimeText.short(minutes: estimate.savedPerWeek)) a week × 52 weeks = \(TimeText.short(minutes: estimate.savedPerYear)) a year. Monthly estimates use the yearly total divided by 12."
    }

    var body: some View {
        SheetPage(title: "How we worked it out") {
            ListBox {
                line("Videos a week", "\(estimate.videosPerWeek)")
                line("Time back per video", "\(estimate.minutesSaved) min")
                line("A week", TimeText.short(minutes: estimate.savedPerWeek))
                line("A year, 52 weeks", TimeText.short(minutes: estimate.savedPerYear))
                if let days = TimeText.fullDays(minutes: estimate.savedPerYear) { line("In 24-hour days", days) }
            }
            Text("These are your numbers and your goal, not a promise. What you really save depends on your footage.")
                .trimType(.small).foregroundStyle(Palette.dim).lineSpacing(2).padding(.vertical, 14)
            Button("Got it") { dismiss() }.buttonStyle(.primary)
        }
    }

    private func line(_ title: String, _ value: String) -> some View {
        RowLabel(token: nil, title: title) { Text(value).trimType(.bodyBold).foregroundStyle(Palette.action).monospacedDigit().multilineTextAlignment(.trailing) }.rowLine()
    }
}
