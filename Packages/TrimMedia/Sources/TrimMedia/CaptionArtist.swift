import CoreImage
import CoreText
import Foundation
import TrimCore

/// Draws one caption. The same drawing appears in the player and in the saved file.
public struct CaptionArtist: Sendable {
    public static let defaultFont = "DMSans-Bold"

    let style: CaptionStyle
    let placement: CaptionPlacement
    /// Where they were dragged to, and what they were pinched to.
    let spot: Spot?
    let scale: CGFloat
    let size: CGSize
    let fontName: String
    let letters: Int

    init(_ plan: RenderPlan, size: CGSize, fontName: String) {
        (style, placement, spot, scale) = (plan.captionStyle, plan.captionPlacement, plan.captionSpot, CGFloat(plan.captionScale ?? 100) / 100)
        (self.size, self.fontName, letters) = (size, plan.captionFont?.name ?? fontName, plan.captionColour)
    }

    /// The caption placed on a transparent frame of the video's size.
    func image(for line: CaptionLine, activeWord: Int?) -> CIImage? {
        // Measured against the short side so vertical and wide videos get the same readable size.
        let unit = min(size.width, size.height) / 1080 * scale
        let limit = size.width * (scale > 1 ? 0.92 : 0.84)
        let letters: CGFloat = switch style {
        case .classic, .box, .highlight, .marker: 64
        case .bold: 88
        case .word: 124
        }
        // Bigger captions go on to another row. A row that's still too wide gets smaller letters.
        let rows = scale > 1 ? rows(line, fontSize: letters * unit, limit: limit) : [line.words.indices]
        func set(_ fontSize: CGFloat, outline: CGFloat? = nil) -> [Typeset] {
            rows.map { typeset(line, $0, activeWord: activeWord, fontSize: fontSize, outline: outline) }
        }
        var texts = set(letters * unit)
        var width = texts.map(\.width).max() ?? 0
        if width > limit {
            texts = set(letters * unit * limit / width)
            width = texts.map(\.width).max() ?? 0
        }
        guard let one = texts.first else { return nil }
        let height = one.ascent + one.descent

        let padding = CGSize(width: 30 * unit, height: 18 * unit)
        let margin = 24 * unit
        let box = CGRect(x: margin, y: margin, width: width + 2 * padding.width,
                         height: height * CGFloat(texts.count) + 2 * padding.height)
        let canvas = CGSize(width: ceil(box.maxX + margin), height: ceil(box.maxY + margin))
        guard let context = CGContext(data: nil, width: Int(canvas.width), height: Int(canvas.height), bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        if style == .box {
            context.setFillColor(Self.ink.copy(alpha: 0.84)!)
            context.addPath(CGPath(roundedRect: box, cornerWidth: 20 * unit, cornerHeight: 20 * unit, transform: nil))
            context.fillPath()
        } else {
            context.setShadow(offset: CGSize(width: 0, height: -3 * unit), blur: 14 * unit, color: Self.edge(self.letters).copy(alpha: 0.9)!)
        }
        let places = texts.enumerated().map { row, text in
            CGPoint(x: box.minX + padding.width + (width - text.width) / 2, y: box.minY + padding.height + height * CGFloat(texts.count - 1 - row) + text.descent)
        }
        if style == .bold || style == .word {
            // An outline keeps big letters readable over anything.
            context.saveGState()
            context.setLineJoin(.round)
            for (text, place) in zip(set(one.fontSize, outline: 16), places) {
                context.textPosition = place
                CTLineDraw(text.line, context)
            }
            context.restoreGState()
        }
        // Drawing twice deepens the shadow enough to read over a white wall.
        for _ in 0..<(style == .box ? 1 : 2) {
            for (text, place) in zip(texts, places) {
                context.textPosition = place
                CTLineDraw(text.line, context)
            }
        }
        for (text, place) in zip(texts, places) {
            guard let marked = text.marked else { continue }
            context.saveGState()
            context.setShadow(offset: .zero, blur: 0, color: nil)
            context.setFillColor(Self.apricot)
            let mark = CGRect(x: place.x + marked.lowerBound, y: place.y - text.descent, width: marked.upperBound - marked.lowerBound, height: height)
            context.addPath(CGPath(roundedRect: mark.insetBy(dx: -12 * unit, dy: -5 * unit), cornerWidth: 14 * unit, cornerHeight: 14 * unit, transform: nil))
            context.fillPath()
            // The word on the marker is dark, so it needs no shadow.
            context.textPosition = place
            CTLineDraw(text.line, context)
            context.restoreGState()
        }
        guard let drawing = context.makeImage() else { return nil }

        if let spot {
            return CIImage(cgImage: drawing).transformed(by: CGAffineTransform(translationX: (size.width * CGFloat(spot.x) / 1000 - canvas.width / 2).rounded(),
                                                                               y: (size.height * CGFloat(1000 - spot.y) / 1000 - canvas.height / 2).rounded()))
        }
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

    static func colour(_ number: Int) -> CGColor {
        CGColor(srgbRed: CGFloat(number >> 16 & 0xFF) / 255, green: CGFloat(number >> 8 & 0xFF) / 255, blue: CGFloat(number & 0xFF) / 255, alpha: 1)
    }

    /// What goes around letters of this colour, so they can be read over anything.
    static func edge(_ letters: Int) -> CGColor { WordColour.isDark(letters) ? paper : ink }

    /// The word being said has to look different from the others, whatever colour those are.
    private var spoken: CGColor {
        let (first, second) = style == .bold ? (0xFFDC3C, WordColour.white) : (WordColour.apricot, WordColour.white)
        return Self.colour(WordColour.clashes(first, letters) ? second : first)
    }

    static let ink = CGColor(srgbRed: 0x15 / 255, green: 0x16 / 255, blue: 0x1C / 255, alpha: 1)
    static let paper = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
    static let apricot = CGColor(srgbRed: 1, green: 0x87 / 255, blue: 0x48 / 255, alpha: 1)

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

    /// As many words on each row as fit, with the rows about as long as each other.
    private func rows(_ line: CaptionLine, fontSize: CGFloat, limit: CGFloat) -> [Range<Int>] {
        func width(_ words: Range<Int>) -> CGFloat { typeset(line, words, activeWord: nil, fontSize: fontSize).width }
        func fill(_ widest: CGFloat) -> [Range<Int>] {
            var (rows, start): ([Range<Int>], Int) = ([], line.words.startIndex)
            for index in line.words.indices where index > start && width(start..<index + 1) > widest {
                rows.append(start..<index)
                start = index
            }
            return rows + [start..<line.words.endIndex]
        }
        let fewest = fill(limit)
        guard fewest.count > 1 else { return fewest }
        // The narrowest way to keep to that many rows leaves no word alone on the last one.
        return stride(from: limit * 0.4, to: limit, by: limit * 0.05).lazy.map(fill).first { $0.count == fewest.count } ?? fewest
    }

    /// `outline` is a percentage of the letter size, as Core Text wants it.
    private func typeset(_ line: CaptionLine, _ words: Range<Int>, activeWord: Int?, fontSize: CGFloat, outline: CGFloat? = nil) -> Typeset {
        let font = CTFontCreateWithName(fontName as CFString, fontSize, nil)
        let text = NSMutableAttributedString()
        var active: NSRange?
        for index in words {
            let word = line.words[index]
            if index > words.lowerBound { text.append(NSAttributedString(string: " ", attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font,
                                                                                    NSAttributedString.Key(kCTKernAttributeName as String): -0.02 * fontSize])) }
            let shown = shown(word)
            if index == activeWord { active = NSRange(location: text.length, length: (shown as NSString).length) }
            let colour = index != activeWord ? Self.colour(letters) : style == .marker ? Self.ink : spoken
            var attributes: [NSAttributedString.Key: Any] = [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTKernAttributeName as String): -0.02 * fontSize,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): colour,
            ]
            if let outline {
                attributes[NSAttributedString.Key(kCTStrokeWidthAttributeName as String)] = outline
                attributes[NSAttributedString.Key(kCTStrokeColorAttributeName as String)] = Self.edge(letters)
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
