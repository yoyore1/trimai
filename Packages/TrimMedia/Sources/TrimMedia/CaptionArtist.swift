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
        let letters: CGFloat = switch style {
        case .classic, .box, .highlight, .marker: 64
        case .bold: 88
        case .word: 124
        }
        var text = typeset(line, activeWord: activeWord, fontSize: letters * unit)
        if text.width > limit { text = typeset(line, activeWord: activeWord, fontSize: letters * unit * limit / text.width) }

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
        let place = CGPoint(x: box.minX + padding.width, y: box.minY + padding.height + text.descent)
        if style == .bold || style == .word {
            // An outline keeps big letters readable over anything.
            context.saveGState()
            context.setLineJoin(.round)
            context.textPosition = place
            CTLineDraw(typeset(line, activeWord: activeWord, fontSize: text.fontSize, outline: 16).line, context)
            context.restoreGState()
        }
        // Drawing twice deepens the shadow enough to read over a white wall.
        for _ in 0..<(style == .box ? 1 : 2) {
            context.textPosition = place
            CTLineDraw(text.line, context)
        }
        if let marked = text.marked {
            context.saveGState()
            context.setShadow(offset: .zero, blur: 0, color: nil)
            context.setFillColor(Self.apricot)
            let mark = CGRect(x: place.x + marked.lowerBound, y: box.minY + padding.height, width: marked.upperBound - marked.lowerBound, height: text.ascent + text.descent)
            context.addPath(CGPath(roundedRect: mark.insetBy(dx: -12 * unit, dy: -5 * unit), cornerWidth: 14 * unit, cornerHeight: 14 * unit, transform: nil))
            context.fillPath()
            // The word on the marker is dark, so it needs no shadow.
            context.textPosition = place
            CTLineDraw(text.line, context)
            context.restoreGState()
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
        switch style {
        case .highlight, .bold, .marker: line.words.lastIndex { $0.range.start <= time }
        case .classic, .box, .word: nil
        }
    }

    static let ink = CGColor(srgbRed: 0x15 / 255, green: 0x16 / 255, blue: 0x1C / 255, alpha: 1)
    static let paper = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
    static let apricot = CGColor(srgbRed: 1, green: 0x87 / 255, blue: 0x48 / 255, alpha: 1)

    private static let yellow = CGColor(srgbRed: 1, green: 0xDC / 255, blue: 0x3C / 255, alpha: 1)

    private func shown(_ word: CaptionWord) -> String {
        switch style {
        case .classic, .box, .highlight, .marker: word.text
        case .bold: word.text.uppercased()
        // One word at a time reads better without the full stop after it.
        case .word: word.text.trimmingCharacters(in: CharacterSet(charactersIn: ".,;:"))
        }
    }

    private struct Typeset {
        let line: CTLine, width: CGFloat, ascent: CGFloat, descent: CGFloat, fontSize: CGFloat
        /// Where the word on the marker starts and ends.
        let marked: ClosedRange<CGFloat>?
    }

    /// `outline` is a percentage of the letter size, as Core Text wants it.
    private func typeset(_ line: CaptionLine, activeWord: Int?, fontSize: CGFloat, outline: CGFloat? = nil) -> Typeset {
        let font = CTFontCreateWithName(fontName as CFString, fontSize, nil)
        let text = NSMutableAttributedString()
        var active: NSRange?
        for (index, word) in line.words.enumerated() {
            if index > 0 { text.append(NSAttributedString(string: " ", attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font,
                                                                                    NSAttributedString.Key(kCTKernAttributeName as String): -0.02 * fontSize])) }
            let shown = shown(word)
            if index == activeWord { active = NSRange(location: text.length, length: (shown as NSString).length) }
            let colour = index != activeWord ? Self.paper : style == .highlight ? Self.apricot : style == .bold ? Self.yellow : Self.ink
            var attributes: [NSAttributedString.Key: Any] = [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTKernAttributeName as String): -0.02 * fontSize,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): colour,
            ]
            if let outline {
                attributes[NSAttributedString.Key(kCTStrokeWidthAttributeName as String)] = outline
                attributes[NSAttributedString.Key(kCTStrokeColorAttributeName as String)] = Self.ink
            }
            text.append(NSAttributedString(string: shown, attributes: attributes))
        }
        let line = CTLineCreateWithAttributedString(text)
        var (ascent, descent): (CGFloat, CGFloat) = (0, 0)
        let width = CTLineGetTypographicBounds(line, &ascent, &descent, nil)
        let marked = style == .marker ? active.map { CTLineGetOffsetForStringIndex(line, $0.location, nil)...CTLineGetOffsetForStringIndex(line, NSMaxRange($0), nil) } : nil
        return Typeset(line: line, width: CGFloat(width), ascent: ascent, descent: descent, fontSize: fontSize, marked: marked)
    }
}
