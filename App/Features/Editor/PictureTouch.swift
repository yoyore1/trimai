import SwiftUI
import TrimCore
import TrimMedia

/// Lets a finger pick up what's on the picture: drag to move, pinch or pull the corner to size. A tap anywhere else is passed on.
struct PictureTouch: View {
    let player: CutPlayer
    @Binding var held: OnPicture.Item?
    /// In a sheet there's only one thing to move, wherever the finger lands.
    var only: OnPicture.Item?
    /// Where TikTok puts its own buttons. Only a video in TikTok's shape has them.
    let showsGuides: Bool
    var tap: () -> Void = {}
    /// A second tap on what's already held.
    var again: () -> Void = {}
    var isTouching: (Bool) -> Void = { _ in }
    /// The new middle, the new size when that changed, and whether the finger has lifted.
    let change: (OnPicture.Item, Spot, Int?, Bool) -> Void

    /// `reach` is how far from the middle the finger took hold of the corner. Nil when it's moving the whole thing.
    private struct Grab {
        let item: OnPicture.Item, box: CGRect, size: Int
        var reach: CGFloat?

        init(_ found: OnPicture, reach: CGFloat? = nil) { (item, box, size, self.reach) = (found.item, found.box, found.size, reach) }

        /// The same limits the edit has.
        func size(times: CGFloat) -> Int {
            let wanted = Int((CGFloat(size) * times).rounded())
            if case .insert = item { return OnTop(centre: spot, width: wanted).width }
            return min(max(wanted, TextOverlay.scales.lowerBound), TextOverlay.scales.upperBound)
        }

        var spot: Spot { Spot(x: Int((min(max(box.midX, 0), 1) * 1000).rounded()), y: Int((min(max(box.midY, 0), 1) * 1000).rounded())) }
    }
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
                    let corner = Self.corner(of: box, space.size)
                    Image(systemName: "arrow.up.left.and.arrow.down.right").font(.system(size: 10, weight: .bold)).foregroundStyle(Palette.onApricot)
                        .frame(width: 24, height: 24).background(Palette.apricot, in: .circle)
                        .position(x: corner.x, y: corner.y).allowsHitTesting(false)
                }
            }
            .clipped()
            .highPriorityGesture(drag(space.size))
            .simultaneousGesture(pinch(space.size))
        }
    }

    private func find(_ point: CGPoint, _ size: CGSize) -> Grab? {
        let boxes = player.onPicture
        if let held = only ?? held, let box = boxes.first(where: { $0.item == held }) {
            let corner = Self.corner(of: box.box, size)
            if hypot(point.x - corner.x, point.y - corner.y) < 24 { return Grab(box, reach: Self.reach(point, box.box, size)) }
        }
        if let only { return boxes.first { $0.item == only }.map { Grab($0) } }
        // Small things are still big enough for a finger.
        return boxes.last { box in
            let (width, height) = (max(box.box.width * size.width, 44), max(box.box.height * size.height, 44))
            return abs(point.x - box.box.midX * size.width) <= width / 2 && abs(point.y - box.box.midY * size.height) <= height / 2
        }.map { Grab($0) }
    }

    /// Where the handle sits. It stays on the picture when the words go past its edge.
    private static func corner(of box: CGRect, _ size: CGSize) -> CGPoint {
        CGPoint(x: min(max(box.maxX * size.width, 14), size.width - 14), y: min(max(box.maxY * size.height, 14), size.height - 14))
    }

    private static func reach(_ point: CGPoint, _ box: CGRect, _ size: CGSize) -> CGFloat {
        max(hypot(point.x - box.midX * size.width, point.y - box.midY * size.height), 12)
    }

    private func drag(_ size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { touch in
                guard !isPinching, hypot(touch.translation.width, touch.translation.height) > 6 || isMoving else { return }
                if grab == nil {
                    grab = find(touch.startLocation, size)
                    guard grab != nil else { return }
                    player.pause()
                    isTouching(true)
                    held = grab?.item
                    withAnimation(.trimQuick) { isMoving = true }
                }
                guard let grab else { return }
                if let reach = grab.reach {
                    last = (grab.spot, grab.size(times: Self.reach(touch.location, grab.box, size) / reach))
                    return change(grab.item, grab.spot, last?.width, false)
                }
                var (x, y) = (grab.box.midX + touch.translation.width / size.width, grab.box.midY + touch.translation.height / size.height)
                let near = (x: abs(x - 0.5) < 0.018, y: abs(y - 0.5) < 0.012)
                if near.x, !isCentred.x || near.y && !isCentred.y { Feedback.send(.choice) }
                isCentred = near
                if near.x { x = 0.5 }
                if near.y { y = 0.5 }
                // The middle stays on the picture, so nothing can get lost.
                (x, y) = (min(max(x, 0), 1), min(max(y, 0), 1))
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
                    if held == found.item { again() } else { held = found.item }
                } else if only == nil, held != nil { held = nil } else { tap() }
            }
    }

    private func pinch(_ size: CGSize) -> some Gesture {
        MagnifyGesture()
            .onChanged { touch in
                if !isPinching {
                    isPinching = true
                    let boxes = player.onPicture
                    grab = boxes.first { $0.item == only ?? held }.map { Grab($0) } ?? find(touch.startLocation, size) ?? (boxes.count == 1 ? Grab(boxes[0]) : nil)
                    withAnimation(.trimQuick) { isMoving = false }
                    if let grab { isTouching(true); held = grab.item; player.pause() }
                }
                guard let grab else { return }
                last = (grab.spot, grab.size(times: touch.magnification))
                change(grab.item, grab.spot, last?.width, false)
            }
            .onEnded { _ in
                if let grab, let last { change(grab.item, last.spot, last.width, true) }
                finish()
                isPinching = false
            }
    }

    private func finish() {
        (grab, last, isCentred) = (nil, nil, (false, false))
        isTouching(false)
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
