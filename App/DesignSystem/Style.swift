import SwiftUI

/// The colours in use. Named ones come from the brand catalog; the rest are soft backgrounds from the Studio design.
enum Palette {
    static let canvas = Color("TrimCanvas")
    static let text = Color("TrimForeground")
    static let apricot = Color("TrimPrimaryFill")
    static let onApricot = Color("TrimOnPrimary")
    static let action = Color("TrimActionText")
    static let cue = Color("TrimPrompter")
    static let scout = Color("TrimBrief")
    static let critical = Color("TrimCritical")
    static let surround = Color("TrimPreviewSurround")

    static let card = dynamic(0xFFFFFF, 0x22232B)
    static let well = dynamic(0xF3F1ED, 0x2E2F38)
    static let soft = dynamic(0xECEAE7, 0x2E2F38)
    /// The chosen option, which has to stand out from the track around it.
    static let raised = dynamic(0xFFFFFF, 0x4B4D5A)
    static let dim = dynamic(0x6A686B, 0xB8B5BA)
    static let hairline = dynamic(0xE6E3DF, 0x34353E)
    static let peach = dynamic(0xFFE2CC, 0x4B2A17)
    static let onPeach = dynamic(0x8B320A, 0xFFB791)
    static let mint = dynamic(0xD8F9EF, 0x153D33)
    static let onMint = dynamic(0x00674C, 0x65E6C4)
    static let lilac = dynamic(0xEAE3FF, 0x322B4D)
    static let onLilac = dynamic(0x6144A8, 0xC4B5FD)
    static let butter = dynamic(0xFFEFC9, 0x42351A)
    static let onButter = dynamic(0x795311, 0xF1CF85)
    /// Chips and filled squares that stay bright in both appearances.
    static let brightMint = Color(hex: 0x86EACB)
    static let ink = Color(hex: 0x15161C)

    static func dynamic(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(UIColor { UIColor(Color(hex: $0.userInterfaceStyle == .dark ? dark : light)) })
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB, red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

/// DM Sans at the sizes in the design. Every style grows with the reader's text size.
enum TrimType {
    case display, screen, sheet, section, action, body, bodyBold, small, smallBold, caption, captionBold

    fileprivate var size: CGFloat {
        switch self {
        case .display: 54
        case .screen: 36
        case .sheet: 25
        case .section: 22
        case .action: 18
        case .body, .bodyBold: 16
        case .small, .smallBold: 14
        case .caption, .captionBold: 13
        }
    }

    fileprivate var isBold: Bool {
        switch self {
        case .body, .small, .caption: false
        default: true
        }
    }

    /// As a share of the size.
    fileprivate var tracking: CGFloat {
        switch self {
        case .display: -0.06
        case .screen: -0.058
        case .sheet, .section: -0.047
        case .action: -0.028
        case .body, .bodyBold: -0.02
        default: -0.012
        }
    }

    fileprivate var textStyle: Font.TextStyle {
        switch self {
        case .display, .screen: .largeTitle
        case .sheet: .title2
        case .section: .title3
        case .action: .headline
        case .body, .bodyBold: .body
        case .small, .smallBold: .subheadline
        case .caption, .captionBold: .footnote
        }
    }
}

extension View {
    func trimType(_ style: TrimType, size: CGFloat? = nil) -> some View {
        let size = size ?? style.size
        return font(.custom(style.isBold ? "DMSans-Bold" : "DMSans-Regular", size: size, relativeTo: style.textStyle))
            .tracking(size * style.tracking)
    }

    /// Titles and big numbers would push everything else off the screen at the largest accessibility sizes.
    func titleSizeLimit() -> some View { dynamicTypeSize(...DynamicTypeSize.accessibility1) }
}

/// Reads both the phone's Reduce Motion setting and the one in Preferences.
struct MotionKey: EnvironmentKey { static let defaultValue = true }

extension EnvironmentValues {
    var allowsMotion: Bool {
        get { self[MotionKey.self] }
        set { self[MotionKey.self] = newValue }
    }
}

extension Animation {
    static let trimQuick = Animation.easeOut(duration: 0.2)
    static let trimSheet = Animation.timingCurve(0.25, 0.9, 0.34, 1, duration: 0.27)
}
