import SwiftUI
import TrimCore
import TrimMedia

/// The shape of the video, and which part of the footage is seen in it.
struct ShapeSheet: View {
    let editor: EditorModel
    @State private var player = CutPlayer()
    /// Where the picture is while a finger moves it.
    @State private var moved: Framing?

    var body: some View {
        let shape = editor.state.shape
        let footage = player.cut.map { Double($0.footage.width / $0.footage.height) }
        let differs = footage.flatMap { footage in shape.ratio.map { abs($0 - footage) > 0.02 } } ?? false
        let showsWhole = footage.flatMap { footage in shape.ratio.map { (editor.state.framing ?? Framing()).showsWhole(footage, in: $0) } } ?? false
        SheetPage(title: "Aspect ratio") {
            preview(footage, canMove: differs && !showsWhole)
            ChoiceGrid(options: [(.vertical, "9:16"), (.wide, "16:9"), (.portrait, "4:5"), (.square, "1:1"), (.original, "As filmed")],
                       selection: Binding { shape } set: { editor.apply([.setShape($0)], "Changed the aspect ratio", feedback: nil) }, smallest: 60) { icon($0) }
                .padding(.top, 14)
            Text(Self.about(shape)).trimType(.small).foregroundStyle(Palette.dim).padding(.top, 9).accessibilityIdentifier("about-shape")
            if differs {
                ListBox {
                    ToggleRow("Show the whole picture", detail: "With a soft copy of it filling the rest", token: Token("rectangle.inset.filled"), isOn: Binding { showsWhole } set: {
                        editor.apply([.setFraming(Framing(showsWhole: $0))], $0 ? "Showed the whole picture" : "Filled the picture", feedback: nil)
                    })
                }
                .padding(.top, 12)
            }
        }
        .onAppear { player.load(editor.plan(for: editor.state), at: editor.player.time) }
        .onChange(of: editor.state) { player.load(editor.plan(for: editor.state), at: player.time) }
        .onDisappear { player.pause() }
    }

    static func about(_ shape: OutputShape) -> String {
        switch shape {
        case .vertical: "Recommended. For TikTok, Reels and Shorts."
        case .wide: "For YouTube and wide screens."
        case .portrait: "For the Instagram feed."
        case .square: "Fits any feed."
        case .original: "The shape your phone filmed it in."
        }
    }

    private func icon(_ shape: OutputShape) -> some View {
        Group {
            if let ratio = shape.ratio {
                RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(Palette.text, lineWidth: 2)
                    .frame(width: ratio >= 1 ? 26 : 26 * ratio, height: ratio >= 1 ? 26 / ratio : 26)
            } else {
                Image(systemName: "film").font(.system(size: 20, weight: .medium)).foregroundStyle(Palette.text)
            }
        }
        .frame(height: 28).padding(.top, 4).accessibilityHidden(true)
    }

    private func preview(_ footage: Double?, canMove: Bool) -> some View {
        let ratio = editor.state.shape.ratio ?? player.ratio ?? 9 / 16
        return VStack(spacing: 7) {
            GeometryReader { space in
                ZStack {
                    Palette.surround
                    PlayerSurface(player: player.player)
                }
                .clipShape(.rect(cornerRadius: 18, style: .continuous)).contentShape(Rectangle())
                .onTapGesture { player.toggle() }
                .highPriorityGesture(canMove ? move(footage ?? ratio, in: space.size) : nil)
            }
            .aspectRatio(ratio, contentMode: .fit).frame(height: 270).frame(maxWidth: .infinity)
            .accessibilityElement().accessibilityLabel("Preview of the aspect ratio").accessibilityIdentifier("shape-preview")
            .accessibilityAdjustableAction { step in
                guard canMove, let footage else { return }
                var next = editor.state.framing ?? Framing()
                let by = step == .increment ? 10 : -10
                if footage > ratio { next.x = min(max(next.x + by, 0), 100) } else { next.y = min(max(next.y + by, 0), 100) }
                editor.apply([.setFraming(next)], "Moved the picture")
            }
            Text(canMove ? "Drag the picture to choose what stays." : " ").trimType(.small).foregroundStyle(Palette.dim).accessibilityHidden(!canMove)
        }
    }

    private func move(_ footage: Double, in size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 3)
            .onChanged { touch in
                let start = editor.state.framing ?? Framing()
                // How much of the footage hangs over the edges.
                let over = CGSize(width: max(size.height * footage - size.width, 0), height: max(size.width / footage - size.height, 0))
                func slide(_ from: Int, _ by: CGFloat, _ room: CGFloat) -> Int { room < 1 ? from : min(max(Int((CGFloat(from) - by / room * 100).rounded()), 0), 100) }
                player.pause()
                let next = Framing(x: slide(start.x, touch.translation.width, over.width), y: slide(start.y, touch.translation.height, over.height), showsWhole: start.showsWhole)
                moved = next
                if let state = try? editor.state.applying([.setFraming(next)], origin: .creator, material: editor.material) { player.show(editor.plan(for: state)) }
            }
            .onEnded { _ in
                if let moved { editor.apply([.setFraming(moved)], "Moved the picture", feedback: nil) }
                moved = nil
            }
    }
}
