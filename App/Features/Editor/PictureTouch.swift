import SwiftUI
import TrimCore
import TrimMedia

/// Lets a finger pick up what was put on the picture: drag to move, pinch to size. A tap anywhere else is passed on.
struct PictureTouch: View {
    let player: CutPlayer
    @Binding var held: OnPicture.Item?
    /// In a sheet there's only one thing to move, wherever the finger lands.
    var only: OnPicture.Item?
    /// Where TikTok puts its own buttons. Only a video in TikTok's shape has them.
    let showsGuides: Bool
    var tap: () -> Void = {}
    /// The new middle, the new width in thousandths, and whether the finger has lifted.
    let change: (OnPicture.Item, Spot, Int?, Bool) -> Void

    private struct Grab { let item: OnPicture.Item; let box: CGRect }
    @State private var grab: Grab?
    @State private var isMoving = false
    @State private var isPinching = false
    @State private var isCentred = (x: false, y: false)
    @State private var last: (spot: Spot, width: Int?)?

    var body: some View {
        GeometryReader { space in
            ZStack(alignment: .topLeading) {
                Color.clear.contentShape(Rectangle())
                if isMoving {
                    if showsGuides { TikTokGuides().transition(.opacity) }
                    if isCentred.x { Palette.brightMint.frame(width: 1.5, height: space.size.height).offset(x: space.size.width / 2) }
                    if isCentred.y { Palette.brightMint.frame(width: space.size.width, height: 1.5).offset(y: space.size.height / 2) }
                }
                if let held, let box = player.onPicture.first(where: { $0.item == held })?.box {
                    RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Palette.apricot, lineWidth: 2)
                        .frame(width: box.width * space.size.width, height: box.height * space.size.height)
                        .offset(x: box.minX * space.size.width, y: box.minY * space.size.height).allowsHitTesting(false)
                }
            }
            .clipped()
            .highPriorityGesture(drag(space.size))
            .simultaneousGesture(pinch(space.size))
        }
    }

    private func find(_ point: CGPoint, _ size: CGSize) -> Grab? {
        let boxes = player.onPicture
        if let only { return boxes.first { $0.item == only }.map { Grab(item: $0.item, box: $0.box) } }
        // Small things are still big enough for a finger.
        return boxes.last { box in
            let (width, height) = (max(box.box.width * size.width, 44), max(box.box.height * size.height, 44))
            return abs(point.x - box.box.midX * size.width) <= width / 2 && abs(point.y - box.box.midY * size.height) <= height / 2
        }.map { Grab(item: $0.item, box: $0.box) }
    }

    private func drag(_ size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { touch in
                guard !isPinching, hypot(touch.translation.width, touch.translation.height) > 6 || isMoving else { return }
                if grab == nil {
                    grab = find(touch.startLocation, size)
                    guard grab != nil else { return }
                    player.pause()
                    held = grab?.item
                    withAnimation(.trimQuick) { isMoving = true }
                }
                guard let grab else { return }
                var (x, y) = (grab.box.midX + touch.translation.width / size.width, grab.box.midY + touch.translation.height / size.height)
                let near = (x: abs(x - 0.5) < 0.018, y: abs(y - 0.5) < 0.012)
                if near.x, !isCentred.x || near.y && !isCentred.y { Feedback.send(.choice) }
                isCentred = near
                if near.x { x = 0.5 }
                if near.y { y = 0.5 }
                last = (Spot(x: Int((x * 1000).rounded()), y: Int((y * 1000).rounded())), nil)
                change(grab.item, last!.spot, nil, false)
            }
            .onEnded { touch in
                defer { finish() }
                if let grab, let last, !isPinching { return change(grab.item, last.spot, last.width, true) }
                guard !isPinching, hypot(touch.translation.width, touch.translation.height) <= 6 else { return }
                if only == nil, let found = find(touch.startLocation, size) {
                    Feedback.send(.choice)
                    player.pause()
                    held = found.item
                } else if only == nil, held != nil { held = nil } else { tap() }
            }
    }

    private func pinch(_ size: CGSize) -> some Gesture {
        MagnifyGesture()
            .onChanged { touch in
                if !isPinching {
                    isPinching = true
                    grab = player.onPicture.first { $0.item == held }.map { Grab(item: $0.item, box: $0.box) } ?? find(touch.startLocation, size)
                    if let grab { held = grab.item; player.pause() }
                }
                guard let grab, case .insert = grab.item else { return }
                let spot = Spot(x: Int((grab.box.midX * 1000).rounded()), y: Int((grab.box.midY * 1000).rounded()))
                last = (spot, OnTop(centre: spot, width: Int((grab.box.width * 1000 * touch.magnification).rounded())).width)
                change(grab.item, spot, last?.width, false)
            }
            .onEnded { _ in
                if let grab, let last { change(grab.item, last.spot, last.width, true) }
                finish()
                isPinching = false
            }
    }

    private func finish() {
        (grab, last, isCentred) = (nil, nil, (false, false))
        withAnimation(.trimQuick) { isMoving = false }
    }
}

/// The parts of a 9:16 picture that TikTok covers with its own buttons and text. Only seen while something is being moved.
private struct TikTokGuides: View {
    private static let free = CGRect(x: 0.04, y: 0.07, width: 0.82, height: 0.68)

    var body: some View {
        GeometryReader { space in
            let free = CGRect(x: Self.free.minX * space.size.width, y: Self.free.minY * space.size.height,
                              width: Self.free.width * space.size.width, height: Self.free.height * space.size.height)
            Path { path in
                path.addRect(CGRect(origin: .zero, size: space.size))
                path.addRect(free)
            }
            .fill(.black.opacity(0.28), style: FillStyle(eoFill: true))
            Path(free).stroke(.white.opacity(0.85), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
            Text("TikTok’s buttons go here").trimType(.caption).foregroundStyle(.white.opacity(0.9)).lineLimit(1).minimumScaleFactor(0.5)
                .frame(width: free.width).position(x: free.midX, y: free.maxY + 14)
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}
