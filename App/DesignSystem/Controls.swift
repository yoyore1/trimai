import SwiftUI
import TrimCore

// MARK: Buttons

private struct PressStyle: ViewModifier {
    let isPressed: Bool
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.allowsMotion) private var allowsMotion

    func body(content: Content) -> some View {
        content.opacity(isEnabled ? 1 : 0.4)
            .scaleEffect(isPressed && allowsMotion ? 0.965 : 1)
            .animation(.easeOut(duration: 0.15), value: isPressed)
            .contentShape(Rectangle())
    }
}

/// The one main action on a screen.
struct PrimaryButtonStyle: ButtonStyle {
    var height: CGFloat = 55

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.trimType(.action)
            .multilineTextAlignment(.center)
            .foregroundStyle(Palette.onApricot)
            .padding(.horizontal, 12).padding(.vertical, 11)
            .frame(maxWidth: .infinity, minHeight: height)
            .background(Palette.apricot, in: .rect(cornerRadius: 19, style: .continuous))
            .modifier(PressStyle(isPressed: configuration.isPressed))
    }
}

struct SoftButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.trimType(.bodyBold)
            .multilineTextAlignment(.center)
            .foregroundStyle(Palette.text)
            .padding(.horizontal, 12).padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(Palette.soft, in: .rect(cornerRadius: 16, style: .continuous))
            .modifier(PressStyle(isPressed: configuration.isPressed))
    }
}

struct LinkStyle: ButtonStyle {
    var colour = Palette.action

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.trimType(.bodyBold, size: 15)
            .foregroundStyle(colour)
            .frame(minWidth: 44, minHeight: 44)
            .modifier(PressStyle(isPressed: configuration.isPressed))
    }
}

/// Keeps the label as it is and only adds the press.
struct PlainPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.modifier(PressStyle(isPressed: configuration.isPressed))
    }
}

extension ButtonStyle where Self == PrimaryButtonStyle { static var primary: PrimaryButtonStyle { .init() } }
extension ButtonStyle where Self == SoftButtonStyle { static var soft: SoftButtonStyle { .init() } }
// Not "link": SwiftUI has its own LinkButtonStyle and .link, and an older Xcode can't tell them from ours.
extension ButtonStyle where Self == LinkStyle { static var textLink: LinkStyle { .init() } }
extension ButtonStyle where Self == PlainPressStyle { static var press: PlainPressStyle { .init() } }

struct CircleButton: View {
    enum Look { case card, plain, soft, glass }

    let symbol: String
    let label: String
    var look = Look.card
    var size: CGFloat = 42
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: size * 0.43, weight: .semibold))
                .foregroundStyle(look == .glass ? Color.white : Palette.text)
                .frame(width: size, height: size)
                .background(fill, in: .circle)
                .shadow(color: .black.opacity(look == .card ? 0.06 : 0), radius: 2, y: 1)
                .frame(minWidth: 44, minHeight: 44)
        }
        .buttonStyle(.press)
        .accessibilityLabel(label)
    }

    private var fill: Color {
        switch look {
        case .card: Palette.card
        case .plain: .clear
        case .soft: Palette.soft
        case .glass: Color(hex: 0x181415).opacity(0.55)
        }
    }
}

// MARK: Lists

/// The small square at the start of a row: a symbol, or one of the helpers.
struct Token: View {
    enum Tint { case neutral, peach, mint, lilac, butter, light }
    enum Picture { case symbol(String), image(String) }

    let picture: Picture
    var tint = Tint.neutral
    var size: CGFloat = 42

    init(_ symbol: String, tint: Tint = .neutral, size: CGFloat = 42) {
        (picture, self.tint, self.size) = (.symbol(symbol), tint, size)
    }

    init(image: String, tint: Tint = .neutral, size: CGFloat = 42) {
        (picture, self.tint, self.size) = (.image(image), tint, size)
    }

    var body: some View {
        Group {
            switch picture {
            case .symbol(let name): Image(systemName: name).font(.system(size: size * 0.45, weight: .semibold))
            case .image(let name): Image(name).resizable().scaledToFit().padding(size * 0.07)
            }
        }
        .foregroundStyle(colours.1)
        .frame(width: size, height: size)
        .background(colours.0, in: .rect(cornerRadius: size / 3, style: .continuous))
        .accessibilityHidden(true)
    }

    private var colours: (Color, Color) {
        switch tint {
        case .neutral: (Palette.well, Palette.text)
        case .peach: (Palette.peach, Palette.onPeach)
        case .mint: (Palette.mint, Palette.onMint)
        case .lilac: (Palette.lilac, Palette.onLilac)
        case .butter: (Palette.butter, Palette.onButter)
        case .light: (Color.white.opacity(0.44), Palette.ink)
        }
    }
}

/// A white card of rows. Each row draws a line along its top edge, and the card hides the first one.
struct ListBox<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) { content }
            .padding(.top, -1).clipShape(TopEdge())
            .padding(.horizontal, 15).padding(.vertical, 3)
            .background(Palette.card, in: .rect(cornerRadius: 22, style: .continuous))
    }
}

/// Hides the line above the first row. Switches reach a little past the right edge on newer iPhones, so the sides stay open.
private struct TopEdge: Shape {
    func path(in rect: CGRect) -> Path { Path(rect.insetBy(dx: -15, dy: 0)) }
}

extension View {
    func rowLine() -> some View { overlay(alignment: .top) { Palette.hairline.frame(height: 1).allowsHitTesting(false) } }
}

struct RowLabel<Trailing: View>: View {
    let token: Token?
    let title: String
    var detail: String?
    var detailColour = Palette.dim
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 13) {
            token
            VStack(alignment: .leading, spacing: 3) {
                Text(title).trimType(.bodyBold).foregroundStyle(Palette.text)
                if let detail { Text(detail).trimType(.small).foregroundStyle(detailColour) }
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            trailing
        }
        .padding(.vertical, 11)
        .frame(minHeight: 57)
        .contentShape(Rectangle())
    }
}

/// A row with a menu at its end. With very large text the menu goes underneath, so neither gets squashed.
struct MenuRow<Choices: View>: View {
    let token: Token
    let title: String
    let detail: String
    /// What is chosen now.
    let choice: String
    var id = ""
    @ViewBuilder let choices: Choices
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        let isStacked = textSize.isAccessibilitySize
        let layout = isStacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout())
        layout {
            RowLabel(token: token, title: title, detail: detail) { EmptyView() }
            Menu { choices } label: {
                HStack(spacing: 6) {
                    Text(choice).trimType(.bodyBold, size: 15).lineLimit(2).multilineTextAlignment(isStacked ? .leading : .trailing)
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 13, weight: .semibold))
                }
                .foregroundStyle(Palette.action).frame(minWidth: 44, minHeight: 44, alignment: isStacked ? .leading : .trailing)
            }
            .layoutPriority(1).accessibilityLabel(title).accessibilityValue(choice).accessibilityIdentifier(id)
        }
        .rowLine()
    }
}

/// A row that opens something.
struct ActionRow: View {
    let token: Token?
    let title: String
    var detail: String?
    var symbol = "chevron.right"
    var action: () -> Void

    init(_ title: String, detail: String? = nil, token: Token? = nil, symbol: String = "chevron.right", action: @escaping () -> Void) {
        (self.title, self.detail, self.token, self.symbol, self.action) = (title, detail, token, symbol, action)
    }

    var body: some View {
        Button(action: action) {
            RowLabel(token: token, title: title, detail: detail) {
                Image(systemName: symbol).font(.system(size: 15, weight: .semibold)).foregroundStyle(Palette.dim)
                    .accessibilityHidden(true)
            }
        }
        .buttonStyle(.press)
        .rowLine()
    }
}

struct ToggleRow: View {
    let title: String
    var detail: String?
    var token: Token?
    @Binding var isOn: Bool

    init(_ title: String, detail: String? = nil, token: Token? = nil, isOn: Binding<Bool>) {
        (self.title, self.detail, self.token, _isOn) = (title, detail, token, isOn)
    }

    var body: some View {
        Toggle(isOn: $isOn) { RowLabel(token: token, title: title, detail: detail) { EmptyView() } }
            .tint(Color(hex: 0x08765A))
            .onChange(of: isOn) { Feedback.send(.choice) }
            .rowLine()
    }
}

// MARK: Small pieces

/// Two or three options side by side.
/// A thick track with a dark knob. VoiceOver gets an ordinary slider.
struct TrackSlider: View {
    private let label: String
    @Binding private var value: Double
    private let limits: ClosedRange<Double>
    private let step: Double

    init(_ label: String, value: Binding<Double>, in limits: ClosedRange<Double>, step: Double) {
        (self.label, _value, self.limits, self.step) = (label, value, limits, step)
    }

    var body: some View {
        GeometryReader { space in
            let knob: CGFloat = 27
            let travel: CGFloat = max(space.size.width - knob, 1)
            let place: CGFloat = travel * CGFloat(min(max((value - limits.lowerBound) / (limits.upperBound - limits.lowerBound), 0), 1))
            ZStack(alignment: .leading) {
                Capsule().fill(Palette.soft).frame(height: 8)
                Capsule().fill(Palette.apricot).frame(width: place + knob / 2, height: 8)
                Circle().fill(Palette.text).padding(3).background(Palette.card, in: .circle).frame(width: knob, height: knob)
                    .shadow(color: .black.opacity(0.16), radius: 3, y: 1).offset(x: place)
            }
            .frame(maxHeight: .infinity).contentShape(Rectangle())
            .gesture(SpatialTapGesture().onEnded { move(to: Double(($0.location.x - knob / 2) / travel)) })
            // A finger that only passes over the track on its way up or down the page doesn't change it.
            .gesture(DragGesture(minimumDistance: 5).onChanged { drag in
                guard abs(drag.translation.width) >= abs(drag.translation.height) else { return }
                move(to: Double((drag.location.x - knob / 2) / travel))
            })
        }
        .frame(height: 44)
        .accessibilityRepresentation { Slider(value: $value, in: limits, step: step) { Text(label) } }
    }

    private func move(to share: Double) {
        let wanted = limits.lowerBound + share * (limits.upperBound - limits.lowerBound)
        let next = min(max(limits.lowerBound + ((wanted - limits.lowerBound) / step).rounded() * step, limits.lowerBound), limits.upperBound)
        guard next != value else { return }
        Feedback.send(.choice)
        value = next
    }
}

struct Segments<Value: Hashable>: View {
    let options: [(Value, String)]
    @Binding var selection: Value

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.0) { value, title in
                Button {
                    guard selection != value else { return }
                    Feedback.send(.choice)
                    selection = value
                } label: {
                    Text(title).trimType(.bodyBold, size: 15).lineLimit(title.contains(" ") ? 2 : 1).minimumScaleFactor(0.65)
                        .foregroundStyle(Palette.text).padding(.horizontal, 6)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(selection == value ? Palette.raised : .clear, in: .rect(cornerRadius: 14, style: .continuous))
                        .shadow(color: .black.opacity(selection == value ? 0.06 : 0), radius: 3, y: 1)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selection == value ? .isSelected : [])
            }
        }
        .padding(4)
        .background(Palette.soft, in: .rect(cornerRadius: 18, style: .continuous))
    }
}

/// More choices than fit side by side, each with a small picture of what it does.
struct ChoiceGrid<Value: Hashable, Sample: View>: View {
    let options: [(Value, String)]
    @Binding var selection: Value
    var smallest: CGFloat = 96
    @ViewBuilder let sample: (Value) -> Sample
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: textSize.isAccessibilitySize ? smallest * 1.5 : smallest), spacing: 8)], spacing: 8) {
            ForEach(options, id: \.0) { value, title in
                let isOn = selection == value
                Button {
                    guard !isOn else { return }
                    Feedback.send(.choice)
                    selection = value
                } label: {
                    VStack(spacing: 5) {
                        sample(value)
                        Text(title).trimType(.smallBold).foregroundStyle(Palette.text).lineLimit(1).minimumScaleFactor(0.7)
                    }
                    .padding(6).frame(maxWidth: .infinity, minHeight: 44)
                    .background(isOn ? Palette.raised : Palette.soft, in: .rect(cornerRadius: 16, style: .continuous))
                    .overlay { RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Palette.apricot, lineWidth: isOn ? 2.5 : 0) }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.press).accessibilityLabel(title).accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
    }
}

extension ChoiceGrid where Sample == EmptyView {
    init(options: [(Value, String)], selection: Binding<Value>, smallest: CGFloat = 70) {
        self.init(options: options, selection: selection, smallest: smallest) { _ in EmptyView() }
    }
}

/// A slider with its name and what it's set to.
struct SliderRow: View {
    let title: String
    let says: String
    @Binding var value: Double
    let limits: ClosedRange<Double>
    let step: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(title).trimType(.bodyBold).foregroundStyle(Palette.text)
                Spacer(minLength: 8)
                Text(says).trimType(.bodyBold).monospacedDigit().foregroundStyle(Palette.dim)
            }
            .accessibilityHidden(true)
            TrackSlider(title, value: $value, in: limits, step: step)
        }
        .padding(.top, 14)
    }
}

struct Chip: View {
    let text: String
    var symbol: String?

    var body: some View {
        HStack(spacing: 5) {
            if let symbol { Image(systemName: symbol).font(.system(size: 12, weight: .bold)) }
            Text(text).trimType(.captionBold)
        }
        .foregroundStyle(Color(hex: 0x06392E))
        .padding(.horizontal, 11).padding(.vertical, 7)
        .background(Color(hex: 0xCCF8E9), in: .capsule)
    }
}

struct TimeBadge: View {
    let seconds: Double

    var body: some View {
        Text(TimeText.clock(seconds)).trimType(.captionBold, size: 12).monospacedDigit().foregroundStyle(.white)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(Color(hex: 0x0B0A0B).opacity(0.58), in: .rect(cornerRadius: 7, style: .continuous))
    }
}

/// A warning or a hint, never colour alone.
struct Notice: View {
    enum Tone { case warning, calm }

    let text: String
    var tone = Tone.warning

    var body: some View {
        Label { Text(text).trimType(.small).frame(maxWidth: .infinity, alignment: .leading) } icon: {
            Image(systemName: tone == .warning ? "exclamationmark.circle.fill" : "info.circle.fill").accessibilityHidden(true)
        }
        .foregroundStyle(tone == .warning ? Palette.onPeach : Palette.onMint)
        .padding(12)
        .background(tone == .warning ? Palette.peach : Palette.mint, in: .rect(cornerRadius: 14, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

struct Meter: View {
    let share: Double
    var track = Palette.soft

    var body: some View {
        GeometryReader { space in
            Capsule().fill(track).overlay(alignment: .leading) {
                Capsule().fill(Palette.apricot).frame(width: space.size.width * min(max(share, 0), 1))
            }
        }
        .frame(height: 7)
    }
}

// MARK: Sheets

/// A sheet that is exactly as tall as what's in it, and scrolls when that doesn't fit.
struct SheetPage<Content: View>: View {
    let title: String
    var closeLabel = "Close"
    /// Keeps it open while closing would lose something.
    var isBusy = false
    @ViewBuilder let content: Content
    @Environment(\.dismiss) private var dismiss
    @State private var height: CGFloat = 340

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text(title).trimType(.sheet).foregroundStyle(Palette.text).titleSizeLimit()
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 8)
                    CircleButton(symbol: "xmark", label: closeLabel, look: .soft, size: 36) { dismiss() }
                        .disabled(isBusy).opacity(isBusy ? 0.35 : 1)
                }
                .padding(.top, 19).padding(.bottom, 11)
                content
            }
            .padding(.horizontal, 20).padding(.bottom, 14)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .toasts()
        .interactiveDismissDisabled(isBusy)
        .presentationDetents([.height(height)])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(32)
        .presentationBackground(Palette.canvas)
    }
}

/// The short explanation under a sheet's title.
struct SheetCopy: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).trimType(.body).foregroundStyle(Palette.dim).lineSpacing(2)
            .frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, 14)
    }
}

struct SectionTitle<Trailing: View>: View {
    let title: String
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack {
            Text(title).trimType(.section).foregroundStyle(Palette.text).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            trailing
        }
        .frame(minHeight: 56).padding(.top, 6)
    }
}

extension SectionTitle where Trailing == EmptyView {
    init(_ title: String) { self.init(title: title) { EmptyView() } }
}
