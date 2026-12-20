import SwiftUI
import TrimCore

/// Pip on the home screen. Every few seconds he does something, never the same thing twice in a row, and breathes in between.
/// A tap gets another one at once. With motion off he sits still with his coffee.
struct PipShow: View {
    private enum Look: String { case coffee = "TrimPipCoffee", director = "TrimPipDirector", wave = "TrimPipWave", phone = "TrimPipPhone", sleep = "TrimPipSleep" }
    private enum Move: CaseIterable { case action, laugh, peek, walk, wave, selfie, nap }

    /// Sizes and places are shares of his own.
    private struct Pose {
        var x = 0.0
        var height = 0.0
        /// Below zero he is squashed, above it he is stretched.
        var stretch = 0.0
        var tilt = 0.0
        /// 1 faces right, -1 faces left.
        var turn = 1.0
        var snap = 0.0
        var flash = 0.0
        var dream = 0.0
    }

    private struct Cue: Equatable { let isOn: Bool; let taps: Int }

    private static var hasSaidHello = false
    @Environment(\.allowsMotion) private var allowsMotion
    @Environment(\.scenePhase) private var phase
    @State private var look = Look.coffee
    @State private var pose = Pose()
    @State private var last: Move?
    @State private var taps = 0

    private var isOn: Bool {
        #if DEBUG
        // Screen tests wait for things to stop moving.
        if UserDefaults.standard.bool(forKey: "TrimStillPip") { return false }
        #endif
        return allowsMotion && phase == .active
    }

    var body: some View {
        GeometryReader { space in
            let side = space.size.width
            Image(look.rawValue).resizable().scaledToFit()
                .rotationEffect(.degrees(look == .coffee ? 5 : 0))
                .shadow(color: Color(hex: 0x873711).opacity(0.1), radius: 4, y: 5)
                .overlay { SnapLines(share: pose.snap).stroke(.white, style: StrokeStyle(lineWidth: 3, lineCap: .round)).opacity(pose.snap > 0 ? 1 - pose.snap : 0) }
                .overlay {
                    Circle().fill(RadialGradient(colors: [.white, .white.opacity(0)], center: .center, startRadius: 0, endRadius: side * 0.32))
                        .frame(width: side * 0.64, height: side * 0.64).position(x: side * 0.61, y: side * 0.5).opacity(pose.flash)
                }
                .scaleEffect(x: pose.turn * (1 - pose.stretch), y: 1 + pose.stretch, anchor: .bottom)
                .rotationEffect(.degrees(pose.tilt), anchor: .bottom)
                .offset(x: side * pose.x, y: side * pose.height)
                .overlay { dreams(side) }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            guard isOn else { return }
            Feedback.send(.choice)
            taps += 1
        }
        // He ducks behind the bottom and the side of his card, and can still hop out over the top.
        .clipShape(CardEdge())
        .task(id: Cue(isOn: isOn, taps: taps)) { await perform() }
        .accessibilityHidden(true)
    }

    private func dreams(_ side: CGFloat) -> some View {
        ForEach(0..<3, id: \.self) { index in
            let share = min(max(pose.dream * 3 - Double(index) * 0.6, 0), 1.8) / 1.8
            Text("z").trimType(.bodyBold, size: 13 + CGFloat(index) * 4).foregroundStyle(Palette.ink.opacity(0.7))
                .position(x: side * (0.16 - 0.05 * CGFloat(index)), y: side * (0.3 - 0.14 * CGFloat(index)) - side * 0.12 * share)
                .opacity(share > 0 && share < 1 ? sin(share * .pi) : 0)
        }
    }

    // MARK: The show

    private func perform() async {
        withAnimation(.easeOut(duration: 0.15)) { pose = Pose() }
        guard isOn else { return }
        do {
            // Waits until the screen has settled, so nobody misses the start.
            try await rest(taps == 0 ? 0.7 : 0.15)
            while true {
                let next = Self.hasSaidHello ? Move.allCases.filter { $0 != last }.randomElement()! : .wave
                (Self.hasSaidHello, last) = (true, next)
                try await play(next)
                for _ in 0..<3 {
                    try await to(1.3) { $0.stretch = 0.018 }
                    try await to(1.3) { $0.stretch = 0 }
                }
            }
        } catch { /* He was tapped, or the screen went away. */ }
    }

    private func play(_ move: Move) async throws {
        switch move {
        case .action:
            try await hop(.director)
            try await rest(0.45)
            try await to(0.2) { $0.tilt = -7 }
            pose.snap = 0.01
            withAnimation(.easeOut(duration: 0.4)) { pose.snap = 1 }
            try await to(0.1) { ($0.tilt, $0.stretch) = (5, -0.05) }
            try await settle()
            try await rest(1)
            pose.snap = 0
            try await hop(.coffee)
        case .laugh:
            if look != .coffee { try await hop(.coffee) }
            for turn in 0..<7 { try await to(0.12) { ($0.tilt, $0.height) = (turn.isMultiple(of: 2) ? -4 : 4, turn.isMultiple(of: 2) ? -0.05 : 0) } }
            try await settle()
        case .peek:
            try await to(0.3) { $0.height = 1.2 }
            look = look == .wave ? .director : .wave
            try await rest(0.5)
            try await to(0.3) { $0.height = 0.55 }
            try await rest(0.6)
            try await to(0.18) { $0.height = 0.8 }
            try await settle()
        case .walk:
            for step in 1...6 { try await to(0.18) { ($0.x, $0.tilt) = (Double(step) * 0.2, step.isMultiple(of: 2) ? 6 : -6) } }
            look = look == .director ? .phone : .director
            pose.turn = -1
            try await rest(0.7)
            for step in 1...6 { try await to(0.18) { ($0.x, $0.tilt) = (1.2 - Double(step) * 0.2, step.isMultiple(of: 2) ? 6 : -6) } }
            try await to(0.2) { ($0.turn, $0.tilt) = (1, 0) }
            try await settle()
        case .wave:
            try await hop(.wave)
            for turn in 0..<6 { try await to(0.17) { $0.tilt = turn.isMultiple(of: 2) ? -6 : 4 } }
            try await settle()
        case .selfie:
            try await hop(.phone)
            try await rest(0.5)
            try await to(0.2) { $0.tilt = -5 }
            withAnimation(.easeOut(duration: 0.06)) { pose.flash = 1 }
            try await rest(0.08)
            try await to(0.45) { $0.flash = 0 }
            try await settle()
        case .nap:
            try await hop(.sleep)
            withAnimation(.linear(duration: 4.8)) { pose.dream = 1 }
            for _ in 0..<3 {
                try await to(0.8) { $0.stretch = 0.035 }
                try await to(0.8) { $0.stretch = -0.015 }
            }
            pose.dream = 0
            // Awake again, with a start.
            try await hop(.coffee)
        }
    }

    /// He turns once in the air, and the pictures swap while he's side on.
    private func hop(_ next: Look) async throws {
        try await to(0.12) { $0.stretch = -0.1 }
        try await to(0.16) { ($0.stretch, $0.height, $0.turn) = (0.07, -0.2, 0.06) }
        look = next
        try await to(0.16) { ($0.height, $0.turn) = (0, 1) }
        try await to(0.08) { $0.stretch = -0.09 }
        try await settle()
    }

    private func to(_ seconds: Double, _ change: (inout Pose) -> Void) async throws {
        withAnimation(.easeInOut(duration: seconds)) { change(&pose) }
        try await rest(seconds)
    }

    private func settle() async throws {
        withAnimation(.spring(duration: 0.4, bounce: 0.45)) { (pose.x, pose.height, pose.stretch, pose.tilt) = (0, 0, 0, 0) }
        try await rest(0.4)
    }

    private func rest(_ seconds: Double) async throws { try await Task.sleep(for: .seconds(seconds)) }
}

/// The bottom and right edges of the card he sits on. The other sides are open.
private struct CardEdge: Shape {
    func path(in rect: CGRect) -> Path {
        let room = CGRect(x: rect.minX - 80, y: rect.minY - 120, width: rect.width + 82, height: rect.height + 122)
        return UnevenRoundedRectangle(bottomTrailingRadius: 25, style: .continuous).path(in: room)
    }
}

/// The little lines that fly off the clapperboard when it shuts.
private struct SnapLines: Shape {
    var share: Double
    var animatableData: Double { get { share } set { share = newValue } }

    func path(in rect: CGRect) -> Path {
        Path { path in
            let centre = CGPoint(x: rect.width * 0.76, y: rect.height * 0.5)
            for angle in [-100.0, -65, -30, 5] {
                let way = CGPoint(x: cos(angle * .pi / 180), y: sin(angle * .pi / 180))
                let (near, far) = (rect.width * (0.07 + 0.1 * share), rect.width * (0.12 + 0.16 * share))
                path.move(to: CGPoint(x: centre.x + way.x * near, y: centre.y + way.y * near))
                path.addLine(to: CGPoint(x: centre.x + way.x * far, y: centre.y + way.y * far))
            }
        }
    }
}

/// How many videos were saved this week, next to what the creator is going for.
struct WeekCard: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let saved = app.savedThisWeek
        let goal = app.weeklyGoal
        Menu {
            Picker("Videos per week", selection: Binding { goal } set: { app.preferences.weeklyGoal = $0 }) {
                ForEach(1...14, id: \.self) { Text($0 == 1 ? "1 video a week" : "\($0) videos a week").tag(Optional($0)) }
                if let goal, goal > 14 { Text("\(goal) videos a week").tag(Optional(goal)) }
            }
        } label: {
            HStack(spacing: 12) {
                Text(words(saved, goal)).trimType(.smallBold).foregroundStyle(Palette.text).lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 0)
                if let goal {
                    if saved >= goal { Image(systemName: "checkmark.circle.fill").font(.system(size: 20)).foregroundStyle(Palette.onMint) }
                    else if goal <= 7 { dots(saved, goal) }
                    else { Meter(share: Double(saved) / Double(goal), track: Palette.soft).frame(width: 110) }
                } else {
                    Text("Set a goal").trimType(.smallBold).foregroundStyle(Palette.action)
                }
            }
            .padding(.horizontal, 16).frame(minHeight: 48)
            .background(Palette.card, in: .rect(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.press).titleSizeLimit().padding(.top, 10)
        .accessibilityLabel(words(saved, goal)).accessibilityHint("Changes your goal for the week").accessibilityIdentifier("week")
    }

    private func words(_ saved: Int, _ goal: Int?) -> String {
        guard let goal else { return "\(TimeText.count(saved, "video")) this week" }
        if saved >= goal { return "\(TimeText.count(saved, "video")) this week. Nice!" }
        return "\(saved) of \(TimeText.count(goal, "video")) this week"
    }

    private func dots(_ saved: Int, _ goal: Int) -> some View {
        HStack(spacing: 5) { ForEach(0..<goal, id: \.self) { Capsule().fill($0 < saved ? Palette.apricot : Palette.soft).frame(width: 18, height: 8) } }
    }
}
