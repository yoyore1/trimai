import SwiftUI
import TrimCore

/// Pip on the home screen. He's never quite still: he breathes and sways, and every few seconds he does the next
/// thing on his list, so everybody gets to see them all. A tap gets the next one at once. With motion off he sits still with his coffee.
struct PipShow: View {
    private enum Eyes { case open, happy, shut, wide }
    /// In the order he does them.
    private enum Look: CaseIterable { case wave, director, phone, coffee, sleep }

    /// Sizes and places are shares of his own.
    private struct Pose {
        var x = 0.0
        var height = 0.0
        /// Below zero he is squashed, above it he is stretched.
        var stretch = 0.0
        var tilt = 0.0
        /// 1 faces right, -1 faces left.
        var turn = 1.0
        /// The clapper, the waving arm, the cup or his left hand. Zero is how he was drawn.
        var part = 0.0
        var otherHand = 0.0
        var snap = 0.0
        var flash = 0.0
        var dream = 0.0
        var typing = 0.0
        var jolt = 0.0
        /// The bubble he blows in his sleep, and the bang when it's gone.
        var snore = 0.0
        var pop = 0.0
        var eyes = Eyes.open
        var isShut = false
        /// With his coffee: his beak around the straw, and his eyes after it. Asleep: up for a moment.
        var isSipping = false
        var isAwake = false
    }

    private struct Cue: Equatable { let isOn: Bool; let taps: Int }

    /// Kept while the app is open, so coming back to this screen carries on where he was.
    private static var last: Look?
    @Environment(\.allowsMotion) private var allowsMotion
    @Environment(\.scenePhase) private var phase
    @State private var look = Look.coffee
    @State private var pose = Pose()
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
            TimelineView(.animation(paused: !isOn)) { now in
                let time = isOn ? now.date.timeIntervalSinceReferenceDate : 0
                figure(side, time)
                    // Breathing and swaying, under everything else he does.
                    .scaleEffect(x: 1 - 0.008 * sin(time * 2.2), y: 1 + 0.012 * sin(time * 2.2), anchor: .bottom)
                    .rotationEffect(.degrees(1.4 * sin(time * 1.25)), anchor: .bottom)
                    .offset(x: side * 0.008 * sin(time * 0.8))
            }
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

    private func figure(_ side: CGFloat, _ time: Double) -> some View {
        picture(side, time)
            .frame(width: side, height: side)
            .rotationEffect(.degrees(look == .coffee ? 5 : 0))
            .shadow(color: Color(hex: 0x873711).opacity(0.1), radius: 4, y: 5)
            .overlay { SnapLines(share: pose.snap, centre: look == .wave ? UnitPoint(x: 0.17, y: 0.3) : UnitPoint(x: 0.76, y: 0.5), start: look == .wave ? 0.14 : 0.07,
                                 angles: look == .wave ? [-175, -135, -95, -55] : [-100, -65, -30, 5]).stroke(.white, style: StrokeStyle(lineWidth: 3, lineCap: .round)).opacity(pose.snap > 0 ? 1 - pose.snap : 0) }
            .overlay {
                SnapLines(share: pose.jolt, centre: UnitPoint(x: 0.42, y: 0.3), start: 0.33, angles: [-172, -142, -112, -68, -38])
                    .stroke(.white, style: StrokeStyle(lineWidth: 3, lineCap: .round)).opacity(pose.jolt > 0 ? 1 - pose.jolt : 0)
            }
            .overlay {
                Circle().fill(RadialGradient(colors: [.white, .white.opacity(0)], center: .center, startRadius: 0, endRadius: side * 0.32))
                    .frame(width: side * 0.64, height: side * 0.64).position(x: side * 0.61, y: side * 0.5).opacity(pose.flash)
            }
            .scaleEffect(x: pose.turn * (1 - pose.stretch), y: 1 + pose.stretch, anchor: .bottom)
            .rotationEffect(.degrees(pose.tilt), anchor: .bottom)
            .offset(x: side * pose.x, y: side * pose.height)
            .overlay { dreams(side, time) }
            .overlay { bubble(side, time) }
    }

    /// Him without the part that moves, the part on top, and whatever is in front of it.
    @ViewBuilder private func picture(_ side: CGFloat, _ time: Double) -> some View {
        switch look {
        case .director:
            ZStack {
                layer("TrimPipDirectorBody")
                face(time)
                layer("TrimPipDirectorPart").rotationEffect(.degrees(15.3 * pose.part), anchor: UnitPoint(x: 0.486, y: 0.614))
                layer("TrimPipDirectorFront")
            }
        case .wave:
            ZStack {
                layer("TrimPipWaveBody")
                face(time)
                layer("TrimPipWavePart").rotationEffect(.degrees(15 * pose.part), anchor: UnitPoint(x: 0.34, y: 0.51))
            }
        case .coffee:
            ZStack {
                layer(pose.isSipping ? "TrimPipCoffeeSip" : "TrimPipCoffeeBody")
                layer("TrimPipCoffeePart").rotationEffect(.degrees(-13 * pose.part), anchor: UnitPoint(x: 0.78, y: 0.58))
                    .offset(x: side * -0.035 * pose.part, y: side * 0.055 * pose.part)
                // The straw goes behind the tip of his beak.
                if pose.isSipping { layer("TrimPipCoffeeBeak") }
                if pose.isAwake { layer("TrimPipCoffeeEyes") }
            }
        case .phone:
            ZStack {
                layer("TrimPipPhoneBody")
                face(time)
                layer("TrimPipPhonePart").rotationEffect(.degrees(4 * pose.part), anchor: UnitPoint(x: 0.37, y: 0.54))
                layer("TrimPipPhoneFront").rotationEffect(.degrees(6 * pose.otherHand), anchor: UnitPoint(x: 0.76, y: 0.62))
            }
        case .sleep:
            ZStack {
                layer("TrimPipSleep")
                if pose.isAwake { layer("TrimPipSleepAwake") }
                Circle().fill(RadialGradient(colors: [.white.opacity(0.95), .white.opacity(0.35)], center: UnitPoint(x: 0.35, y: 0.3), startRadius: 0, endRadius: side * 0.13))
                    .overlay { Circle().strokeBorder(.white.opacity(0.9), lineWidth: 1) }
                    .frame(width: side * 0.2, height: side * 0.2).scaleEffect(max(pose.snore, 0.001), anchor: .leading)
                    .position(x: side * 0.865, y: side * 0.49).opacity(pose.snore > 0 ? 1 : 0)
                SnapLines(share: pose.pop, centre: UnitPoint(x: 0.86, y: 0.49), start: 0.06, angles: [-160, -110, -60, -10, 40, 90])
                    .stroke(.white, style: StrokeStyle(lineWidth: 2.5, lineCap: .round)).opacity(pose.pop > 0 ? 1 - pose.pop : 0)
            }
        }
    }

    /// The beak and the eyes go over the three pictures where he stands. He blinks every few seconds.
    @ViewBuilder private func face(_ time: Double) -> some View {
        layer(pose.isShut ? "TrimPipFaceShut" : "TrimPipFaceOpen")
        switch pose.eyes {
        case .open: if isOn, time.truncatingRemainder(dividingBy: 3.4) < 0.13 { layer("TrimPipFaceBlink") }
        case .happy: layer("TrimPipFaceHappy")
        case .shut: layer("TrimPipFaceBlink")
        case .wide: layer("TrimPipFaceWide")
        }
    }

    private func layer(_ name: String) -> some View { Image(name).resizable().scaledToFit() }

    /// Big ones that grow as they float up from the top of his head, for as long as he sleeps.
    private func dreams(_ side: CGFloat, _ time: Double) -> some View {
        ForEach(0..<3, id: \.self) { index in
            let share = (time / 2.8 + Double(index) / 3).truncatingRemainder(dividingBy: 1)
            Text("Z").trimType(.bodyBold, size: 25).foregroundStyle(Palette.ink)
                .shadow(color: .white, radius: 1).shadow(color: .white, radius: 1)
                .scaleEffect(0.5 + 0.6 * share).rotationEffect(.degrees(12 * sin(share * 7)))
                .position(x: side * (0.7 + 0.2 * share + 0.025 * sin(share * 8)), y: side * (0.17 - 0.24 * share))
                .opacity(pose.dream * min(1, sin(share * .pi) * 1.8))
        }
    }

    /// Three dots while he types, like in any chat.
    private func bubble(_ side: CGFloat, _ time: Double) -> some View {
        HStack(spacing: 3) {
            ForEach(0..<3, id: \.self) { index in
                Circle().fill(Palette.ink).frame(width: 4, height: 4).offset(y: -1.5 * max(0, sin(time * 7 - Double(index) * 0.9)))
            }
        }
        .padding(.horizontal, 7).frame(height: 17).background(.white, in: .capsule)
        .scaleEffect(0.6 + 0.4 * pose.typing).opacity(pose.typing)
        .position(x: side * 0.86, y: side * 0.52)
    }

    // MARK: The show

    private func perform() async {
        withAnimation(.easeOut(duration: 0.15)) { pose = Pose() }
        guard isOn else {
            if !allowsMotion { look = .coffee }
            return
        }
        do {
            // Waits until the screen has settled, so nobody misses the start.
            try await rest(taps == 0 ? 0.6 : 0.15)
            while true {
                let all = Look.allCases
                let next = Self.last.map { all[(all.firstIndex(of: $0)! + 1) % all.count] } ?? .wave
                try await change(to: next)
                Self.last = next
                try await act()
                try await rest(1.2)
            }
        } catch { /* He was tapped, or the screen went away. */ }
    }

    private func act() async throws {
        switch look {
        case .director:
            pose.isShut = true
            try await rest(0.3)
            try await to(0.2) { ($0.stretch, $0.tilt) = (0.03, -3) }
            try await chat(3)
            try await clap()
            try await hops(2)
            try await shuffle()
            pose.eyes = .open
            try await to(0.35) { $0.part = 0 }
            try await chat(2)
            try await rest(0.3)
            try await clap()
            try await hops(2)
            try await to(0.4) { $0.part = 0 }
            pose.eyes = .open
        case .wave:
            for _ in 0..<2 {
                // Down first, then up and out.
                try await to(0.2) { ($0.stretch, $0.part) = (-0.07, -1) }
                pose.eyes = .happy
                pose.snap = 0.01
                withAnimation(.easeOut(duration: 0.5)) { pose.snap = 1 }
                try await to(0.14) { ($0.stretch, $0.height, $0.part) = (0.06, -0.06, 1) }
                for turn in 0..<8 {
                    let isOut = turn.isMultiple(of: 2)
                    pose.isShut = !isOut
                    try await to(0.17) { ($0.part, $0.tilt, $0.height, $0.stretch) = (isOut ? -1 : 1, isOut ? 3 : -3, isOut ? -0.03 : 0, 0) }
                }
                (pose.snap, pose.isShut) = (0, false)
                try await to(0.2) { $0.part = 0 }
                try await settle()
                pose.eyes = .open
                try await chat(3)
                try await rest(0.8)
            }
        case .coffee:
            for _ in 0..<2 {
                try await rest(0.6)
                try await to(0.5) { ($0.part, $0.tilt) = (1, 2) }
                pose.isSipping = true
                try await gulp(3)
                // And then it hits him.
                pose.isAwake = true
                try await startle()
                try await gulp(2)
                pose.isSipping = false
                try await to(0.4) { $0.part = 0 }
                try await hops(2)
                try await rest(0.9)
                pose.isAwake = false
                try await rest(0.6)
            }
        case .phone:
            try await rest(0.4)
            pose.eyes = .happy
            try await to(0.2) { ($0.tilt, $0.stretch) = (-5, 0.03) }
            try await rest(0.3)
            withAnimation(.easeOut(duration: 0.06)) { pose.flash = 1 }
            try await rest(0.08)
            // A bit too bright.
            (pose.eyes, pose.isShut) = (.shut, true)
            withAnimation(.easeOut(duration: 0.45)) { pose.flash = 0 }
            for turn in 0..<5 { try await to(0.1) { $0.tilt = turn.isMultiple(of: 2) ? 3 : -3 } }
            try await settle()
            pose.eyes = .open
            try await to(0.2) { $0.typing = 1 }
            for burst in [9, 6, 10] {
                for tap in 0..<burst {
                    try await to(0.11) { ($0.part, $0.otherHand, $0.tilt) = tap.isMultiple(of: 2) ? (-0.9, 0.5, 1) : (0.4, -0.9, -0.5) }
                }
                try await to(0.12) { ($0.part, $0.otherHand, $0.tilt) = (0, 0, 0) }
                try await rest(0.35)
            }
            try await to(0.2) { $0.typing = 0 }
            // Somebody wrote back something good.
            (pose.eyes, pose.isShut) = (.wide, false)
            try await startle()
            try await rest(0.3)
            pose.eyes = .happy
            for turn in 0..<8 {
                pose.isShut = !turn.isMultiple(of: 2)
                try await to(0.12) { ($0.tilt, $0.height) = turn.isMultiple(of: 2) ? (-4, -0.04) : (4, 0) }
            }
            (pose.eyes, pose.isShut) = (.open, false)
            try await settle()
        case .sleep:
            withAnimation(.easeIn(duration: 0.5)) { pose.dream = 1 }
            for size in [0.55, 0.8, 1.15] {
                try await to(1) { ($0.stretch, $0.tilt, $0.snore) = (0.04, 1, size) }
                try await to(1) { ($0.stretch, $0.tilt, $0.snore) = (-0.015, 4, size * 0.6) }
            }
            try await to(0.8) { ($0.stretch, $0.snore) = (0.05, 1.35) }
            // It bursts, and he's wide awake for a moment.
            (pose.snore, pose.pop, pose.dream, pose.isAwake) = (0, 0.01, 0, true)
            withAnimation(.easeOut(duration: 0.4)) { pose.pop = 1 }
            try await startle()
            pose.pop = 0
            try await rest(0.5)
            for wait in [0.5, 0.7] {
                pose.isAwake = false
                try await rest(0.13)
                pose.isAwake = true
                try await rest(wait)
            }
            pose.isAwake = false
            withAnimation(.easeIn(duration: 0.5)) { pose.dream = 1 }
            for _ in 0..<2 {
                try await to(1) { ($0.stretch, $0.tilt) = (-0.02, 4) }
                try await to(1) { ($0.stretch, $0.tilt) = (0.035, 1) }
            }
            try await to(0.3) { ($0.stretch, $0.tilt, $0.dream) = (0, 0, 0) }
        }
    }

    /// His beak goes as if he's saying something.
    private func chat(_ words: Int) async throws {
        for _ in 0..<words {
            pose.isShut = false
            try await to(0.12) { $0.stretch = 0.02 }
            pose.isShut = true
            try await to(0.1) { $0.stretch = 0 }
        }
        pose.isShut = false
    }

    private func hops(_ count: Int) async throws {
        for _ in 0..<count {
            try await to(0.12) { $0.height = -0.045 }
            try await to(0.12) { $0.height = 0 }
        }
        try await settle()
    }

    /// Up he goes, and then he shakes a little.
    private func startle() async throws {
        pose.jolt = 0.01
        withAnimation(.easeOut(duration: 0.5)) { pose.jolt = 1 }
        try await to(0.09) { ($0.stretch, $0.height, $0.tilt) = (0.08, -0.05, 0) }
        try await settle()
        pose.jolt = 0
        for turn in 0..<10 { try await to(0.04) { $0.x = turn.isMultiple(of: 2) ? -0.007 : 0.007 } }
        try await to(0.04) { $0.x = 0 }
    }

    private func gulp(_ count: Int) async throws {
        for _ in 0..<count {
            try await to(0.2) { $0.stretch = 0.016 }
            try await to(0.2) { $0.stretch = 0 }
        }
    }

    /// The stick lifts a little, then comes down.
    private func clap() async throws {
        (pose.eyes, pose.isShut) = (.wide, true)
        try await to(0.28) { ($0.part, $0.tilt, $0.stretch) = (-0.25, -5, 0.04) }
        try await rest(0.12)
        (pose.eyes, pose.isShut) = (.happy, false)
        pose.snap = 0.01
        withAnimation(.easeOut(duration: 0.4)) { pose.snap = 1 }
        try await to(0.09) { ($0.part, $0.tilt, $0.stretch) = (1, 4, -0.07) }
        try await settle()
        pose.snap = 0
    }

    /// Two small steps over and two back.
    private func shuffle() async throws {
        for (step, place) in [-0.03, -0.06, -0.03, 0].enumerated() {
            try await to(0.13) { ($0.x, $0.tilt, $0.height) = (($0.x + place) / 2, step.isMultiple(of: 2) ? -3 : 3, -0.02) }
            try await to(0.13) { ($0.x, $0.height) = (place, 0) }
        }
        try await settle()
    }

    /// He walks off to fetch the clapper, ducks down for his coffee, and hops into the rest.
    private func change(to next: Look) async throws {
        switch next {
        case .coffee:
            try await to(0.3) { $0.height = 1.2 }
            wear(next)
            try await rest(0.4)
            try await to(0.3) { $0.height = 0.55 }
            try await rest(0.5)
            try await to(0.18) { $0.height = 0.8 }
        case .director:
            for step in 1...6 { try await to(0.18) { ($0.x, $0.tilt) = (Double(step) * 0.2, step.isMultiple(of: 2) ? 6 : -6) } }
            wear(next)
            pose.turn = -1
            try await rest(0.4)
            for step in 1...6 { try await to(0.18) { ($0.x, $0.tilt) = (1.2 - Double(step) * 0.2, step.isMultiple(of: 2) ? 6 : -6) } }
            try await to(0.2) { ($0.turn, $0.tilt) = (1, 0) }
        default:
            // He turns once in the air, and the pictures swap while he's side on.
            try await to(0.12) { $0.stretch = -0.1 }
            try await to(0.16) { ($0.stretch, $0.height, $0.turn) = (0.07, -0.2, 0.06) }
            wear(next)
            try await to(0.16) { ($0.height, $0.turn) = (0, 1) }
            try await to(0.08) { $0.stretch = -0.09 }
        }
        try await settle()
    }

    private func wear(_ next: Look) {
        (look, pose.part, pose.otherHand) = (next, 0, 0)
        (pose.isSipping, pose.isAwake, pose.eyes, pose.isShut) = (false, false, .open, false)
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

/// The little lines that fly off the clapperboard when it shuts, and off his head when the coffee works.
private struct SnapLines: Shape {
    var share: Double
    var centre = UnitPoint(x: 0.76, y: 0.5)
    /// How far from the centre they begin.
    var start = 0.07
    var angles: [Double] = [-100, -65, -30, 5]
    var animatableData: Double { get { share } set { share = newValue } }

    func path(in rect: CGRect) -> Path {
        Path { path in
            let centre = CGPoint(x: rect.width * self.centre.x, y: rect.height * self.centre.y)
            for angle in angles {
                let way = CGPoint(x: cos(angle * .pi / 180), y: sin(angle * .pi / 180))
                let (near, far) = (rect.width * (start + 0.1 * share), rect.width * (start + 0.05 + 0.16 * share))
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
