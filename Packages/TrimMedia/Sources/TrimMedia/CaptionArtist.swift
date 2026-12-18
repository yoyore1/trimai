import CoreImage
import CoreText
import Foundation
import TrimCore

/// Draws one caption. The same drawing appears in the player and in the saved file.
public struct CaptionArtist: Sendable {
    public static let defaultFont = "DMSans-Bold"

    let style: CaptionStyle
    let placement: CaptionPlacement
    let size: CGSize
    let fontName: String

    /// The caption placed on a transparent frame of the video's size.
    func image(for line: CaptionLine, activeWord: Int?) -> CIImage? {
        // Measured against the short side so vertical and wide videos get the same readable size.
        let unit = min(size.width, size.height) / 1080
        let limit = size.width * 0.84
        var text = typeset(line, activeWord: activeWord, fontSize: 64 * unit)
        if text.width > limit { text = typeset(line, activeWord: activeWord, fontSize: 64 * unit * limit / text.width) }

        let padding = CGSize(width: 30 * unit, height: 18 * unit)
        let margin = 24 * unit
        let box = CGRect(x: margin, y: margin, width: text.width + 2 * padding.width,
                         height: text.ascent + text.descent + 2 * padding.height)
        let canvas = CGSize(width: ceil(box.maxX + margin), height: ceil(box.maxY + margin))
        guard let context = CGContext(data: nil, width: Int(canvas.width), height: Int(canvas.height), bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        if style == .box {
            context.setFillColor(Self.ink.copy(alpha: 0.84)!)
            context.addPath(CGPath(roundedRect: box, cornerWidth: 20 * unit, cornerHeight: 20 * unit, transform: nil))
            context.fillPath()
        } else {
            context.setShadow(offset: CGSize(width: 0, height: -3 * unit), blur: 14 * unit, color: Self.ink.copy(alpha: 0.9)!)
        }
        // Drawing twice deepens the shadow enough to read over a white wall.
        for _ in 0..<(style == .box ? 1 : 2) {
            context.textPosition = CGPoint(x: box.minX + padding.width, y: box.minY + padding.height + text.descent)
            CTLineDraw(text.line, context)
        }
        guard let drawing = context.makeImage() else { return nil }

        // Apps cover the top and the lower quarter of a vertical video with their own buttons.
        let centre: CGFloat = switch placement {
        case .top: 0.84
        case .middle: 0.5
        case .bottom: size.height > size.width ? 0.27 : 0.14
        }
        return CIImage(cgImage: drawing).transformed(by: CGAffineTransform(
            translationX: ((size.width - canvas.width) / 2).rounded(), y: (size.height * centre - canvas.height / 2).rounded()))
    }

    /// Which word is being said, for the style that follows along.
    func activeWord(in line: CaptionLine, at time: MediaTime) -> Int? {
        style == .highlight ? line.words.lastIndex { $0.range.start <= time } : nil
    }

    private static let ink = CGColor(srgbRed: 0x15 / 255, green: 0x16 / 255, blue: 0x1C / 255, alpha: 1)
    private static let paper = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
    private static let apricot = CGColor(srgbRed: 1, green: 0x87 / 255, blue: 0x48 / 255, alpha: 1)

    private func typeset(_ line: CaptionLine, activeWord: Int?,
                         fontSize: CGFloat) -> (line: CTLine, width: CGFloat, ascent: CGFloat, descent: CGFloat) {
        let font = CTFontCreateWithName(fontName as CFString, fontSize, nil)
        let text = NSMutableAttributedString()
        for (index, word) in line.words.enumerated() {
            text.append(NSAttributedString(string: (index > 0 ? " " : "") + word.text, attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTKernAttributeName as String): -0.02 * fontSize,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): index == activeWord ? Self.apricot : Self.paper,
            ]))
        }
        let line = CTLineCreateWithAttributedString(text)
        var (ascent, descent): (CGFloat, CGFloat) = (0, 0)
        let width = CTLineGetTypographicBounds(line, &ascent, &descent, nil)
        return (line, CGFloat(width), ascent, descent)
    }
}
