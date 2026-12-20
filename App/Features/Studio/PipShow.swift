import SwiftUI
import TrimCore

/// Pip on the home screen: he snaps the clapperboard, hops, and comes down with his coffee. It plays each time the home screen comes up,
/// every ten seconds while it stays there, and when he's tapped. Not at all with motion off.
struct PipShow: View {
    private struct Pose {
        /// 0 is the director, 1 is the coffee.
        var coffee = 1.0
        var height = 0.0
        var stretch = 0.0
        var tilt = 0.0
        var turn = 1.0
        var snap = 0.0
    }

    @Environment(\.allowsMotion) private var allowsMotion
    @Environment(\.scenePhase) private var phase
    @State private var shows = 0

    var body: some View {
        KeyframeAnimator(initialValue: Pose(), trigger: shows) { pose in
            ZStack {
                Image("TrimPipCoffee").resizable().scaledToFit().rotationEffect(.degrees(5)).opacity(pose.coffee >= 0.5 ? 1 : 0)
                Image("TrimPipDirector").resizable().scaledToFit().opacity(pose.coffee < 0.5 ? 1 : 0)
                    .overlay { SnapLines(share: pose.snap) }
            }
            .shadow(color: Color(hex: 0x873711).opacity(0.1), radius: 4, y: 5)
            .scaleEffect(x: pose.turn * (1 - pose.stretch), y: 1 + pose.stretch, anchor: .bottom)
            .rotationEffect(.degrees(pose.tilt), anchor: .bottom)
            .visualEffect { view, space in view.offset(y: space.size.height * pose.height) }
        } keyframes: { _ in
            KeyframeTrack(\.coffee) { MoveKeyframe(0); LinearKeyframe(0, duration: 1.48); MoveKeyframe(1) }
            KeyframeTrack(\.tilt) {
                LinearKeyframe(0, duration: 0.35); CubicKeyframe(-7, duration: 0.2); CubicKeyframe(5, duration: 0.1); SpringKeyframe(0, duration: 0.35)
                LinearKeyframe(0, duration: 0.7); CubicKeyframe(4, duration: 0.14); SpringKeyframe(0, duration: 0.4)
            }
            KeyframeTrack(\.stretch) {
                LinearKeyframe(0, duration: 0.55); CubicKeyframe(-0.06, duration: 0.1); SpringKeyframe(0, duration: 0.35)
                LinearKeyframe(0, duration: 0.2); CubicKeyframe(-0.1, duration: 0.12); CubicKeyframe(0.06, duration: 0.16)
                LinearKeyframe(0.02, duration: 0.18); CubicKeyframe(-0.09, duration: 0.09); SpringKeyframe(0, duration: 0.4)
            }
            KeyframeTrack(\.height) {
                LinearKeyframe(0, duration: 1.3); CubicKeyframe(-0.2, duration: 0.18); CubicKeyframe(0, duration: 0.18)
            }
            // He turns once in the air, and the swap happens while he's side on.
            KeyframeTrack(\.turn) { LinearKeyframe(1, duration: 1.32); CubicKeyframe(0.08, duration: 0.16); CubicKeyframe(1, duration: 0.16) }
            KeyframeTrack(\.snap) { LinearKeyframe(0, duration: 0.63); LinearKeyframe(1, duration: 0.3); MoveKeyframe(0) }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            guard allowsMotion else { return }
            Feedback.send(.choice)
            shows += 1
        }
        // Waits until the app is really in front and the screen has settled, so nobody misses it.
        .task(id: allowsMotion && phase == .active) {
            guard allowsMotion, phase == .active else { return }
            try? await Task.sleep(for: .milliseconds(700))
            while !Task.isCancelled {
                shows += 1
                try? await Task.sleep(for: .seconds(10))
            }
        }
        .accessibilityHidden(true)
    }
}

/// The little lines that fly off the clapperboard when it shuts.
private struct SnapLines: View {
    let share: Double

    var body: some View {
        Canvas { canvas, size in
            guard share > 0, share < 1 else { return }
            let centre = CGPoint(x: size.width * 0.76, y: size.height * 0.5)
            for angle in [-100.0, -65, -30, 5] {
                let way = CGPoint(x: cos(angle * .pi / 180), y: sin(angle * .pi / 180))
                let (near, far) = (size.width * (0.07 + 0.1 * share), size.width * (0.12 + 0.16 * share))
                var line = Path()
                line.move(to: CGPoint(x: centre.x + way.x * near, y: centre.y + way.y * near))
                line.addLine(to: CGPoint(x: centre.x + way.x * far, y: centre.y + way.y * far))
                canvas.stroke(line, with: .color(.white.opacity(1 - share)), style: StrokeStyle(lineWidth: 3, lineCap: .round))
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
