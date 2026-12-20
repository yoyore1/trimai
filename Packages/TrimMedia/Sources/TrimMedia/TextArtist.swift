import CoreImage
import CoreText
import Foundation
import ImageIO
import TrimCore

/// Draws the creator's own words on the picture. The same drawing appears in the player and in the saved file.
struct TextArtist: Sendable {
    let size: CGSize
    let fontName: String

    /// The text where it goes on the picture.
    func image(for text: TextOverlay) -> CIImage? { drawing(of: text).map { place($0.image, text) } }

    struct Drawing {
        let image: CIImage
        /// The size it really has, in percent. Text stops growing when it's as wide as the video.
        let scale: Int
    }

    /// The text by itself, at the bottom left.
    func drawing(of text: TextOverlay) -> Drawing? {
        var unit = min(size.width, size.height) / 1080
        var letters: CGFloat = switch text.size {
        case .small: 52
        case .medium: 74
        case .large: 108
        }
        let widest = size.width * 0.82
        let tallest = size.height * 0.3
        var page = layout(text, letters * unit, widest)
        // A long word or a lot of text gets smaller letters, never a missing end.
        while letters > 24, page.size.height > tallest || page.isBroken {
            letters *= 0.9
            page = layout(text, letters * unit, widest)
        }

        // Pinching makes everything bigger together, so the lines break in the same places.
        let room = min(size.width * 0.98 / (page.size.width + 68 * unit), size.height * 0.9 / (page.size.height + 44 * unit))
        let scale = min(CGFloat(text.scale ?? 100) / 100, max(1, room))
        if scale != 1 {
            unit *= scale
            page = layout(text, letters * unit, widest * scale)
        }

        let padding = CGSize(width: 34 * unit, height: 22 * unit)
        let margin = 24 * unit
        let box = CGRect(x: margin, y: margin, width: page.size.width + 2 * padding.width, height: page.size.height + 2 * padding.height)
        let canvas = CGSize(width: ceil(box.maxX + margin), height: ceil(box.maxY + margin))
        guard let context = CGContext(data: nil, width: Int(canvas.width), height: Int(canvas.height), bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        if text.look == .plain {
            context.setShadow(offset: CGSize(width: 0, height: -3 * unit), blur: 14 * unit, color: CaptionArtist.edge(text.letters).copy(alpha: 0.9)!)
        } else {
            context.setFillColor(text.look == .card ? CaptionArtist.paper : CaptionArtist.apricot)
            context.addPath(CGPath(roundedRect: box, cornerWidth: 26 * unit, cornerHeight: 26 * unit, transform: nil))
            context.fillPath()
        }
        let area = CGRect(x: box.minX + padding.width, y: box.minY + padding.height, width: page.size.width, height: page.size.height)
        let frame = CTFramesetterCreateFrame(page.setter, CFRange(), CGPath(rect: area, transform: nil), nil)
        for _ in 0..<(text.look == .plain ? 2 : 1) { CTFrameDraw(frame, context) }
        return context.makeImage().map { Drawing(image: CIImage(cgImage: $0), scale: Int((scale * 100).rounded())) }
    }

    func place(_ drawing: CIImage, _ text: TextOverlay) -> CIImage {
        let canvas = drawing.extent.size
        if let spot = text.spot {
            return drawing.transformed(by: CGAffineTransform(translationX: (size.width * CGFloat(spot.x) / 1000 - canvas.width / 2).rounded(),
                                                             y: (size.height * CGFloat(1000 - spot.y) / 1000 - canvas.height / 2).rounded()))
        }
        // Apps cover the top and the lower quarter of a vertical video with their own buttons. The lowest place leaves room for captions.
        let centre: CGFloat = switch text.place {
        case .top: 0.8
        case .middle: 0.5
        case .bottom: size.height > size.width ? 0.38 : 0.3
        }
        return drawing.transformed(by: CGAffineTransform(
            translationX: ((size.width - canvas.width) / 2).rounded(), y: (size.height * centre - canvas.height / 2).rounded()))
    }

    private func layout(_ text: TextOverlay, _ fontSize: CGFloat, _ widest: CGFloat) -> (setter: CTFramesetter, size: CGSize, isBroken: Bool) {
        let font = CTFontCreateWithName((text.font?.name ?? fontName) as CFString, fontSize, nil)
        var (centred, spacing) = (CTTextAlignment.center, fontSize * 1.12)
        let style = withUnsafePointer(to: &centred) { centred in
            withUnsafePointer(to: &spacing) { spacing in
                CTParagraphStyleCreate([
                    CTParagraphStyleSetting(spec: .alignment, valueSize: MemoryLayout<CTTextAlignment>.size, value: centred),
                    CTParagraphStyleSetting(spec: .minimumLineHeight, valueSize: MemoryLayout<CGFloat>.size, value: spacing),
                    CTParagraphStyleSetting(spec: .maximumLineHeight, valueSize: MemoryLayout<CGFloat>.size, value: spacing),
                ], 3)
            }
        }
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTKernAttributeName as String): -0.02 * fontSize,
            NSAttributedString.Key(kCTParagraphStyleAttributeName as String): style,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CaptionArtist.colour(text.letters),
        ]
        let setter = CTFramesetterCreateWithAttributedString(NSAttributedString(string: text.text, attributes: attributes))
        let found = CTFramesetterSuggestFrameSizeWithConstraints(setter, CFRange(), nil, CGSize(width: widest, height: .greatestFiniteMagnitude), nil)
        let longest = text.text.split(whereSeparator: \.isWhitespace).map { word -> CGFloat in
            CTLineGetTypographicBounds(CTLineCreateWithAttributedString(NSAttributedString(string: String(word), attributes: attributes)), nil, nil, nil)
        }.max() ?? 0
        return (setter, CGSize(width: ceil(found.width) + 2, height: ceil(found.height)), longest > widest)
    }
}

public enum Photo {
    /// The photo the right way up and no bigger than a video needs.
    static func picture(at url: URL) -> (image: CIImage, isSeeThrough: Bool)? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 2400,
              ] as CFDictionary) else { return nil }
        let isSeeThrough = ![.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo)
        return (CIImage(cgImage: image), isSeeThrough)
    }

    /// Puts an untouched copy in the app's own storage, once however often it's used.
    public static func keep(_ data: Data, in folder: URL) throws -> Insert.File {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0,
              CGImageSourceCreateImageAtIndex(source, 0, nil) != nil else { throw ImportError.unreadable }
        let name = "photo-\(ClipImporter.fingerprint(of: data).prefix(24)).img"
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let home = folder.appending(path: name)
        if !FileManager.default.fileExists(atPath: home.path) { try data.write(to: home, options: .atomic) }
        return Insert.File(name: name, duration: nil)
    }
}
