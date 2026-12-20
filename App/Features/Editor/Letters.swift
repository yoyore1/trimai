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

/// The usual colours, and any other one at the end.
struct ColourRow: View {
    let colour: Int
    /// The colour of the box behind the words, which can't be used for the words too.
    var box: Int?
    let choose: (Int) -> Void

    private static let usual: [(Int, String)] = [
        (WordColour.white, "White"), (WordColour.ink, "Black"), (WordColour.apricot, "Orange"), (0xFFDC3C, "Yellow"), (0xFF4D4D, "Red"), (0xFF6FB5, "Pink"),
        (0xA678FF, "Purple"), (0x4C8DFF, "Blue"), (0x35C7F0, "Sky"), (0x3DD68C, "Green"),
    ]

    var body: some View {
        let options = Self.usual.filter { option in box.map { !WordColour.clashes($0, option.0) } ?? true }
        ScrollView(.horizontal) {
            HStack(spacing: 2) {
                ForEach(options, id: \.0) { value, name in
                    Button {
                        Feedback.send(.choice)
                        choose(value)
                    } label: {
                        Circle().fill(Color(hex: UInt32(value))).overlay { Circle().strokeBorder(Palette.dim.opacity(0.4)) }.frame(width: 30, height: 30)
                            .padding(4).overlay { Circle().strokeBorder(value == colour ? Palette.apricot : .clear, lineWidth: 2.5) }
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.press).accessibilityLabel(name).accessibilityAddTraits(value == colour ? .isSelected : []).accessibilityIdentifier("color-\(name)")
                }
                ColorPicker("Any color", selection: Binding { Color(hex: UInt32(colour)) } set: { choose(Self.number($0)) }, supportsOpacity: false)
                    .labelsHidden().frame(width: 44, height: 44)
            }
        }
        .scrollIndicators(.hidden)
    }

    private static func number(_ colour: Color) -> Int {
        var (red, green, blue): (CGFloat, CGFloat, CGFloat) = (0, 0, 0)
        UIColor(colour).getRed(&red, green: &green, blue: &blue, alpha: nil)
        func part(_ share: CGFloat) -> Int { Int((min(max(share, 0), 1) * 255).rounded()) }
        return part(red) << 16 | part(green) << 8 | part(blue)
    }
}
