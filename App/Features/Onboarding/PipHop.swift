import SwiftUI

/// Pip's small hop when a question appears, and the happier one when it's answered. He stands still when motion is off.
@MainActor @Observable
final class PipHop {
    /// The answer that was just tapped. It shows as chosen while Pip is still in the air.
    private(set) var answer: String?
    fileprivate(set) var cheers = 0
    @ObservationIgnored fileprivate var allowsMotion = true

    /// Moves on once the hop has been seen. A second tap on the way doesn't count.
    func cheer(for answer: String, then move: @escaping () -> Void) {
        guard self.answer == nil else { return }
        Feedback.send(.choice)
        guard allowsMotion else { return move() }
        self.answer = answer
        cheers += 1
        Task {
            try? await Task.sleep(for: .milliseconds(430))
            move()
        }
    }
}

private struct Pose {
    var height = 0.0
    /// Below zero he is squashed, above it he is stretched.
    var stretch = 0.0
    var tilt = 0.0
}

private struct Hops: ViewModifier {
    let hop: PipHop
    @Environment(\.allowsMotion) private var allowsMotion
    @State private var arrivals = 0

    func body(content: Content) -> some View {
        content
            .keyframeAnimator(initialValue: Pose(), trigger: arrivals) { view, pose in stand(view, pose) } keyframes: { _ in
                KeyframeTrack(\.height) { MoveKeyframe(0); LinearKeyframe(0, duration: 0.34); CubicKeyframe(-0.11, duration: 0.17); CubicKeyframe(0, duration: 0.17) }
                KeyframeTrack(\.stretch) {
                    LinearKeyframe(0, duration: 0.22); CubicKeyframe(-0.07, duration: 0.12); CubicKeyframe(0.05, duration: 0.12)
                    LinearKeyframe(0.02, duration: 0.2); CubicKeyframe(-0.06, duration: 0.09); SpringKeyframe(0, duration: 0.3)
                }
            }
            .keyframeAnimator(initialValue: Pose(), trigger: hop.cheers) { view, pose in stand(view, pose) } keyframes: { _ in
                KeyframeTrack(\.height) { CubicKeyframe(0, duration: 0.06); CubicKeyframe(-0.24, duration: 0.16); CubicKeyframe(0, duration: 0.18) }
                KeyframeTrack(\.stretch) {
                    CubicKeyframe(-0.12, duration: 0.07); CubicKeyframe(0.1, duration: 0.12); LinearKeyframe(0.03, duration: 0.18)
                    CubicKeyframe(-0.09, duration: 0.07); SpringKeyframe(0, duration: 0.25)
                }
                KeyframeTrack(\.tilt) { LinearKeyframe(0, duration: 0.06); CubicKeyframe(-7, duration: 0.13); CubicKeyframe(6, duration: 0.14); SpringKeyframe(0, duration: 0.2) }
            }
            .onAppear {
                hop.allowsMotion = allowsMotion
                if allowsMotion { arrivals += 1 }
            }
            .onChange(of: allowsMotion) { hop.allowsMotion = allowsMotion }
    }

    private func stand(_ view: PlaceholderContentView<some View>, _ pose: Pose) -> some View {
        view.scaleEffect(x: 1 - pose.stretch, y: 1 + pose.stretch, anchor: .bottom).rotationEffect(.degrees(pose.tilt), anchor: .bottom)
            .visualEffect { view, space in view.offset(y: space.size.height * pose.height) }
    }
}

extension View {
    func hops(_ hop: PipHop) -> some View { modifier(Hops(hop: hop)) }
}

/// Pip with a line of his own. His name is on it, so nobody takes it for a review.
struct PipSays: View {
    let line: String
    let hop: PipHop

    init(_ line: String, hop: PipHop) { (self.line, self.hop) = (line, hop) }

    var body: some View {
        HStack(spacing: 4) {
            Image("TrimPipDirector").resizable().scaledToFit().frame(height: 82).hops(hop).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("“\(line)”").trimType(.bodyBold).foregroundStyle(Palette.text)
                Text("Pip").trimType(.captionBold).foregroundStyle(Palette.dim)
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 15).padding(.vertical, 11)
            .background(Palette.card, in: .rect(cornerRadius: 18, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Palette.hairline) }
        }
        .frame(maxWidth: .infinity).accessibilityElement(children: .ignore).accessibilityLabel("Pip says: \(line)")
    }
}
