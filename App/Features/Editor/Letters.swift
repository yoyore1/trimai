import SwiftUI
import TrimCore

/// Fonts, each written in itself.
struct FontRow: View {
    let font: WordFont?
    let choose: (WordFont?) -> Void

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(WordFont.allCases, id: \.self) { option in
                    let isOn = option == font ?? .clean
                    Button {
                        guard !isOn else { return }
                        Feedback.send(.choice)
                        choose(option == .clean ? nil : option)
                    } label: {
                        Text(option.title).font(.custom(option.name, size: 17, relativeTo: .body)).lineLimit(1).foregroundStyle(Palette.text)
                            .padding(.horizontal, 14).frame(minHeight: 44)
                            .background(isOn ? Palette.raised : Palette.soft, in: .rect(cornerRadius: 14, style: .continuous))
                            .overlay { RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(isOn ? Palette.apricot : .clear, lineWidth: 2) }
                    }
                    .buttonStyle(.press).accessibilityAddTraits(isOn ? .isSelected : []).accessibilityIdentifier("font-\(option.title)")
                }
            }
        }
        .scrollIndicators(.hidden).dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }
}

/// The usual colours, and two sliders for every other shade behind the rainbow.
struct ColourRow: View {
    let colour: Int
    /// The colour of the box behind the words, which can't be used for the words too.
    var box: Int?
    let choose: (Int) -> Void
    @State private var isMixing = false
    @State private var hue = 0.0
    /// 0 is black, the middle is the colour itself and 1 is white.
    @State private var shade = 0.5

    private static let usual: [(Int, String)] = [
        (WordColour.white, "White"), (WordColour.ink, "Black"), (WordColour.apricot, "Orange"), (0xFFDC3C, "Yellow"), (0xFF4D4D, "Red"), (0xFF6FB5, "Pink"),
        (0xA678FF, "Purple"), (0x4C8DFF, "Blue"), (0x35C7F0, "Sky"), (0x3DD68C, "Green"),
    ]
    private static let rainbow = stride(from: 0.0, through: 1, by: 1.0 / 12).map { Color(hex: UInt32(mix($0, 0.5))) }

    var body: some View {
        let options = Self.usual.filter { option in box.map { !WordColour.clashes($0, option.0) } ?? true }
        VStack(spacing: 4) {
            ScrollView(.horizontal) {
                HStack(spacing: 2) {
                    swatch(AnyShapeStyle(AngularGradient(colors: Self.rainbow, center: .center)), isOn: isMixing) {
                        if !isMixing { read(colour) }
                        withAnimation(.trimQuick) { isMixing.toggle() }
                    }
                    .accessibilityLabel("Any color").accessibilityIdentifier("color-any")
                    ForEach(options, id: \.0) { value, name in
                        swatch(AnyShapeStyle(Color(hex: UInt32(value))), isOn: value == colour) {
                            read(value)
                            choose(value)
                        }
                        .accessibilityLabel(name).accessibilityIdentifier("color-\(name)")
                    }
                }
            }
            .scrollIndicators(.hidden)
            if isMixing {
                ShadeSlider(label: "Color", colours: Self.rainbow, knob: Self.mix(hue, 0.5), value: $hue) {
                    // Black and white have no colour to slide through, so it starts from the full one.
                    if shade < 0.08 || shade > 0.92 { shade = 0.5 }
                    choose(Self.mix(hue, shade))
                }
                ShadeSlider(label: "Shade", colours: [.black, Color(hex: UInt32(Self.mix(hue, 0.5))), .white], knob: Self.mix(hue, shade), value: $shade) { choose(Self.mix(hue, shade)) }
            }
        }
    }

    private func swatch(_ fill: AnyShapeStyle, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button {
            Feedback.send(.choice)
            action()
        } label: {
            Circle().fill(fill).overlay { Circle().strokeBorder(Palette.dim.opacity(0.4)) }.frame(width: 30, height: 30)
                .padding(4).overlay { Circle().strokeBorder(isOn ? Palette.apricot : .clear, lineWidth: 2.5) }
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.press).accessibilityAddTraits(isOn ? .isSelected : [])
    }

    /// Puts the sliders where this colour is.
    private func read(_ colour: Int) {
        var (found, strength, light): (CGFloat, CGFloat, CGFloat) = (0, 0, 0)
        UIColor(Color(hex: UInt32(colour))).getHue(&found, saturation: &strength, brightness: &light, alpha: nil)
        if strength > 0.05 { hue = found }
        shade = light < 0.98 ? light / 2 : 1 - strength / 2
    }

    private static func mix(_ hue: Double, _ shade: Double) -> Int {
        var number = 0
        for offset in [0.0, 4, 2] {
            // The same even wheel as every colour picker: each part rises, stays and falls a third of the way apart.
            let place = (hue * 6 + offset).truncatingRemainder(dividingBy: 6)
            let pure = min(max(abs(place - 3) - 1, 0), 1)
            let part = shade <= 0.5 ? pure * shade * 2 : pure + (1 - pure) * (shade - 0.5) * 2
            number = number << 8 | Int((min(max(part, 0), 1) * 255).rounded())
        }
        return number
    }
}

/// A track that shows what each place on it gives.
private struct ShadeSlider: View {
    let label: String
    let colours: [Color]
    let knob: Int
    @Binding var value: Double
    let changed: () -> Void

    var body: some View {
        GeometryReader { space in
            let side: CGFloat = 28
            let travel = max(space.size.width - side, 1)
            ZStack(alignment: .leading) {
                Capsule().fill(LinearGradient(colors: colours, startPoint: .leading, endPoint: .trailing)).frame(height: 18)
                    .overlay { Capsule().strokeBorder(Palette.dim.opacity(0.35)) }
                Circle().fill(Color(hex: UInt32(knob))).overlay { Circle().strokeBorder(.white, lineWidth: 3) }.frame(width: side, height: side)
                    .shadow(color: .black.opacity(0.35), radius: 3, y: 1).offset(x: travel * value)
            }
            .frame(maxHeight: .infinity).contentShape(Rectangle())
            .gesture(SpatialTapGesture().onEnded { move((($0.location.x - side / 2) / travel)) })
            .gesture(DragGesture(minimumDistance: 4).onChanged { drag in
                guard abs(drag.translation.width) >= abs(drag.translation.height) else { return }
                move((drag.location.x - side / 2) / travel)
            })
        }
        .frame(height: 40)
        .accessibilityRepresentation { Slider(value: Binding { value } set: { move($0) }, in: 0...1) { Text(label) } }
    }

    private func move(_ share: Double) {
        value = min(max(share, 0), 1)
        changed()
    }
}
