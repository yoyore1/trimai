import SwiftUI
import TrimCore
import TrimMedia

/// Something to watch without leaving the current screen.
struct PreviewRequest: Identifiable {
    let id = UUID()
    let title: String
    let plan: RenderPlan

    init(title: String = "Preview", clips: [(url: URL, range: MediaRange)], shape: OutputShape) {
        self.title = title
        plan = RenderPlan(clips: clips, shape: shape)
    }
}

struct PreviewSheet: View {
    let request: PreviewRequest

    var body: some View {
        SheetPage(title: request.title) {
            MiniPlayer(plan: request.plan, height: 420).padding(.bottom, 8)
        }
    }
}

/// A small player with its own copy of the cut, so the editor behind it stays where it was.
struct MiniPlayer: View {
    /// Something on the picture that can be dragged right here.
    struct Touch {
        let item: OnPicture.Item
        let change: (Spot, Int?) -> Void
    }

    let plan: RenderPlan
    var start = 0.0
    /// Plays just this stretch, over and over.
    var loop: ClosedRange<Double>?
    /// While something is being changed it's easier to look at a picture that stands still.
    var plays = true
    var height: CGFloat = 250
    var isMarked = false
    var touch: Touch?
    @State private var player = CutPlayer()

    private struct Wanted: Equatable { let plan: RenderPlan; let loop: ClosedRange<Double>? }

    var body: some View {
        let picture = ZStack {
            Palette.surround
            PlayerSurface(player: player.player)
            if let problem = player.problem {
                Text(problem).trimType(.small).foregroundStyle(.white).padding()
            } else if !player.isReady {
                ProgressView().tint(.white)
            } else if !player.isPlaying, touch == nil {
                PlayMark(size: 49)
            }
        }
        .aspectRatio(plan.shape.ratio ?? player.ratio ?? 9 / 16, contentMode: .fit)
        .overlay(alignment: .bottomTrailing) { TimeBadge(seconds: player.time).padding(9) }
        .clipShape(.rect(cornerRadius: 18, style: .continuous))
        .overlay { if isMarked { RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Palette.apricot, lineWidth: 3).allowsHitTesting(false) } }
        Group {
            if let touch {
                picture.overlay {
                    PictureTouch(player: player, held: .constant(touch.item), only: touch.item, showsGuides: plan.shape == .vertical, tap: player.toggle) { _, spot, width, isDone in
                        touch.change(spot, width)
                        if isDone, plays { player.play() }
                    }
                }
                .accessibilityElement().accessibilityAddTraits(.isButton).accessibilityAction { player.toggle() }
            } else {
                Button { player.toggle() } label: { picture }.buttonStyle(.plain)
            }
        }
        .frame(height: height).frame(maxWidth: .infinity)
        .accessibilityLabel(player.isPlaying ? "Pause preview" : "Play preview").accessibilityIdentifier("preview")
        .onChange(of: Wanted(plan: plan, loop: loop), initial: true) { old, new in
            // A new look carries on from where it is. Anything else starts again.
            if old.loop == new.loop, old != new, player.isReady, player.show(plan) { return }
            player.load(plan, at: loop?.lowerBound ?? start, play: plays, loop: loop)
        }
        .onDisappear { player.pause() }
    }
}

/// See-through, so it never hides what's in the picture.
struct PlayMark: View {
    var size: CGFloat = 57

    var body: some View {
        Image(systemName: "play.fill").font(.system(size: size * 0.4)).foregroundStyle(.white).offset(x: size * 0.03)
            .frame(width: size, height: size)
            .background(Color(hex: 0x0A0808).opacity(0.34), in: .circle).background(.ultraThinMaterial.opacity(0.6), in: .circle)
            .overlay { Circle().strokeBorder(.white.opacity(0.4), lineWidth: 1) }
            .environment(\.colorScheme, .dark)
    }
}
