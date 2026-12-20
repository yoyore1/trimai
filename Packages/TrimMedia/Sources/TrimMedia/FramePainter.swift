import CoreImage
import CoreMedia
import TrimCore

/// Turns a raw source frame into a finished one: upright, lit, framed, zoomed, with everything that was put on it.
final class FramePainter: @unchecked Sendable {
    struct Piece {
        let range: CMTimeRange
        /// How the camera says to turn the picture.
        let transform: CGAffineTransform
        /// Which piece of the plan this is. Nil for a clip that covers it.
        let index: Int?
    }

    /// A photo shown instead of the footage.
    struct Photo {
        let range: CMTimeRange
        let picture: CIImage
    }

    /// The picture of something on top: a photo, or the track its clip plays on.
    enum Layer {
        case photo(CIImage, isSeeThrough: Bool)
        case clip(track: CMPersistentTrackID, transform: CGAffineTransform, size: CGSize)
    }

    /// Quick enough not to be noticed, and softer than popping up.
    static let fade = 0.15

    private let pieces: [Piece]
    private let photos: [Photo]
    private let layers: [InsertID: Layer]
    private let size: CGSize
    private let font: String
    private let writer: TextArtist

    private let lock = NSLock()
    private var plan: RenderPlan
    private var artist: CaptionArtist
    private var drawn: [CaptionKey: CIImage] = [:]
    private var written: [TextKey: TextArtist.Drawing] = [:]

    private struct CaptionKey: Hashable {
        let line: Int
        let word: Int?
    }

    private struct TextKey: Hashable {
        let text: String
        let look: TextOverlay.Look
        let size: TextOverlay.Size
        let scale: Int?
        let font: WordFont?
        let letters: Int
    }

    init(plan: RenderPlan, pieces: [Piece], photos: [Photo], layers: [InsertID: Layer], size: CGSize, font: String) {
        (self.plan, self.pieces, self.photos, self.layers, self.size, self.font) = (plan, pieces, photos, layers, size, font)
        writer = TextArtist(size: size, fontName: font)
        artist = CaptionArtist(plan, size: size, fontName: font)
    }

    /// Changes the look of every frame from now on. False when that takes more than a new coat of paint.
    func show(_ new: RenderPlan) -> Bool {
        lock.withLock {
            guard plan.hasSameFootage(as: new) else { return false }
            if new.captions != plan.captions || new.captionStyle != plan.captionStyle || new.captionPlacement != plan.captionPlacement
                || new.captionSpot != plan.captionSpot || new.captionScale != plan.captionScale || new.captionFont != plan.captionFont
                || new.captionColour != plan.captionColour {
                artist = CaptionArtist(new, size: size, fontName: font)
                drawn = [:]
            }
            plan = new
            return true
        }
    }

    // MARK: One frame

    func paint(_ source: CIImage, at time: CMTime, layer: (CMPersistentTrackID) -> CIImage? = { _ in nil }) -> CIImage {
        let plan = lock.withLock { self.plan }
        let frame = CGRect(origin: .zero, size: size)
        let piece = pieces.last { $0.range.start <= time } ?? pieces[0]
        let photo = photos.last { $0.range.containsTime(time) }
        var image = photo?.picture ?? Self.upright(source, piece.transform)
        if photo == nil, let index = piece.index {
            image = Self.lit(image, plan.pieces[index].light)
            image = framed(image, plan.framing)
            if let zoom = plan.pieces[index].zoom { image = image.transformed(by: Self.punchIn(zoom, size: size)) }
        } else {
            image = framed(image, Framing())
        }
        image = image.cropped(to: frame)
        if let now = MediaTime(time) {
            for overlay in plan.overlays where overlay.range.contains(now) {
                guard let top = picture(of: overlay, layer) else { continue }
                image = Self.faded(top, overlay.range, at: now, in: plan).composited(over: image).cropped(to: frame)
            }
            for text in plan.texts where text.range.contains(now) {
                guard let words = words(of: text.item) else { continue }
                image = Self.faded(writer.place(words.image, text.item), text.range, at: now, in: plan).composited(over: image).cropped(to: frame)
            }
            if let caption = caption(at: now, in: plan) { image = caption.composited(over: image).cropped(to: frame) }
        }
        return image
    }

    /// Camera rotation is written for a picture that starts at the top left. Core Image starts at the bottom left.
    static func upright(_ image: CIImage, _ transform: CGAffineTransform) -> CIImage {
        let extent = image.extent
        let turn = CGAffineTransform(a: transform.a, b: transform.b, c: transform.c, d: transform.d, tx: 0, ty: 0)
        let turned = CGRect(origin: .zero, size: extent.size).applying(turn)
        return image.transformed(by: CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: -extent.minX, ty: extent.maxY)
            .concatenating(turn)
            .concatenating(CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: -turned.minX, ty: turned.maxY)))
    }

    static func punchIn(_ zoom: Zoom, size: CGSize) -> CGAffineTransform {
        let scale = CGFloat(zoom.percent) / 100
        let (width, height) = (size.width / scale, size.height / scale)
        // The focus stops at the edges, so a zoom never shows past the picture.
        let x = min(max(size.width * CGFloat(zoom.x) / 100 - width / 2, 0), size.width - width)
        let y = min(max(size.height * CGFloat(100 - zoom.y) / 100 - height / 2, 0), size.height - height)
        return CGAffineTransform(translationX: -x, y: -y).concatenating(CGAffineTransform(scaleX: scale, y: scale))
    }

    /// The same amounts for every frame, so nothing flickers.
    static func lit(_ image: CIImage, _ light: Light) -> CIImage {
        var image = image
        if light.brightness != 0 { image = image.applyingFilter("CIGammaAdjust", parameters: ["inputPower": light.gamma]) }
        if [light.contrast, light.highlights, light.shadows, light.saturation].contains(where: { $0 != 0 }) {
            // These work on the tones as they look. Contrast, for one, turns around the middle of what is seen.
            image = image.applyingFilter("CILinearToSRGBToneCurve")
            if light.highlights != 0 || light.shadows != 0 {
                let curve = light.curve
                let line = CIVector(x: 0, y: curve.0, z: curve.1, w: curve.2)
                image = image.applyingFilter("CIColorClamp").applyingFilter("CIColorPolynomial", parameters: ["inputRedCoefficients": line, "inputGreenCoefficients": line, "inputBlueCoefficients": line])
            }
            if light.contrast != 0 || light.saturation != 0 {
                image = image.applyingFilter("CIColorControls", parameters: [kCIInputContrastKey: light.contrastFactor, kCIInputSaturationKey: light.saturationFactor])
            }
            image = image.applyingFilter("CISRGBToneCurveToLinear")
        }
        if light.warmth != 0 {
            let share = CGFloat(light.warmth) / 100
            image = image.applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: 1 + 0.24 * share, y: 0, z: 0, w: 0), "inputBVector": CIVector(x: 0, y: 0, z: 1 - 0.3 * share, w: 0),
            ])
        }
        return image
    }

    /// Fills the frame, or shows the whole picture in front of a soft copy of itself.
    private func framed(_ image: CIImage, _ framing: Framing) -> CIImage {
        let picture = image.extent.size
        let fill = max(size.width / picture.width, size.height / picture.height)
        func scaled(_ scale: CGFloat, x: CGFloat, y: CGFloat) -> CIImage {
            image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
                .transformed(by: CGAffineTransform(translationX: (size.width - picture.width * scale) * x, y: (size.height - picture.height * scale) * (1 - y)))
        }
        guard framing.showsWhole(picture.width / picture.height, in: size.width / size.height) else {
            return scaled(fill, x: CGFloat(framing.x) / 100, y: CGFloat(framing.y) / 100)
        }
        let whole = scaled(min(size.width / picture.width, size.height / picture.height), x: 0.5, y: 0.5)
        // Blurring a small copy looks the same and takes a fraction of the work.
        let small: CGFloat = 12 * min(size.width, size.height) / 1080
        let frame = CGRect(origin: .zero, size: size)
        let soft = scaled(fill, x: 0.5, y: 0.5).cropped(to: frame).transformed(by: CGAffineTransform(scaleX: 1 / small, y: 1 / small))
            .clampedToExtent().applyingGaussianBlur(sigma: 4)
            .transformed(by: CGAffineTransform(scaleX: small, y: small)).cropped(to: frame)
            .applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: 0.6, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: 0.6, z: 0, w: 0),
                                                          "inputBVector": CIVector(x: 0, y: 0, z: 0.6, w: 0)])
        return whole.composited(over: soft)
    }

    // MARK: On top

    private func picture(of overlay: RenderPlan.Overlay, _ track: (CMPersistentTrackID) -> CIImage?) -> CIImage? {
        guard let layer = layers[overlay.id] else { return nil }
        let picture: CIImage
        switch layer {
        case .photo(let photo, _): picture = photo
        case .clip(let id, let transform, _):
            guard let frame = track(id) else { return nil }
            picture = Self.upright(frame, transform)
        }
        let box = box(of: overlay.place, layer)
        let scale = box.width / picture.extent.width
        let placed = picture.transformed(by: CGAffineTransform(scaleX: scale, y: scale)).transformed(by: CGAffineTransform(translationX: box.minX, y: box.minY))
        if case .photo(_, true) = layer { return placed }
        let corner = CIFilter(name: "CIRoundedRectangleGenerator", parameters: [
            kCIInputExtentKey: CIVector(cgRect: box), kCIInputRadiusKey: min(box.width, box.height) * 0.06, kCIInputColorKey: CIColor.white,
        ])?.outputImage
        guard let corner else { return placed }
        return placed.applyingFilter("CIBlendWithAlphaMask", parameters: [kCIInputMaskImageKey: corner, kCIInputBackgroundImageKey: CIImage.empty()])
    }

    /// In pixels from the bottom left.
    private func box(of place: OnTop, _ layer: Layer) -> CGRect {
        let shape = switch layer {
        case .photo(let photo, _): photo.extent.size
        case .clip(_, _, let size): size
        }
        // A tall picture never grows past the top and bottom.
        let width = min(size.width * CGFloat(place.width) / 1000, size.height * shape.width / shape.height)
        let height = width * shape.height / shape.width
        return CGRect(x: size.width * CGFloat(place.centre.x) / 1000 - width / 2, y: size.height * CGFloat(1000 - place.centre.y) / 1000 - height / 2,
                      width: width, height: height)
    }

    /// Where everything on the picture is at one moment, from 0 to 1 and from the top left, with the front one last.
    func boxes(at time: MediaTime) -> [OnPicture] {
        let plan = lock.withLock { self.plan }
        func share(_ box: CGRect) -> CGRect {
            CGRect(x: box.minX / size.width, y: 1 - box.maxY / size.height, width: box.width / size.width, height: box.height / size.height)
        }
        let pictures = plan.overlays.filter { $0.range.contains(time) }.compactMap { overlay in
            layers[overlay.id].map { OnPicture(item: .insert(overlay.id), box: share(box(of: overlay.place, $0)), size: overlay.place.width) }
        }
        let texts = plan.texts.filter { $0.range.contains(time) }.compactMap { text in
            words(of: text.item).map { OnPicture(item: .text(text.item.id), box: share(writer.place($0.image, text.item).extent), size: $0.scale) }
        }
        let captions = caption(at: time, in: plan).map { [OnPicture(item: .captions, box: share($0.extent), size: plan.captionScale ?? 100)] } ?? []
        return pictures + texts + captions
    }

    /// Something that starts with the video, or lasts to its end, is simply there.
    private static func faded(_ image: CIImage, _ range: MediaRange, at now: MediaTime, in plan: RenderPlan) -> CIImage {
        let sinceStart = range.start == .zero ? 1 : (now - range.start).seconds / fade
        let untilEnd = range.end >= plan.duration ? 1 : (range.end - now).seconds / fade
        let share = min(1, max(0, min(sinceStart, untilEnd)))
        return share == 1 ? image : image.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: share)])
    }

    private func words(of text: TextOverlay) -> TextArtist.Drawing? {
        let key = TextKey(text: text.text, look: text.look, size: text.size, scale: text.scale, font: text.font, letters: text.letters)
        return lock.withLock {
            if let ready = written[key] { return ready }
            // A pinch goes through a lot of sizes.
            if written.count > 30 { written = [:] }
            let drawing = writer.drawing(of: text)
            written[key] = drawing
            return drawing
        }
    }

    private func caption(at now: MediaTime, in plan: RenderPlan) -> CIImage? {
        guard let index = plan.captions.firstIndex(where: { $0.range.contains(now) }) else { return nil }
        return lock.withLock {
            let key = CaptionKey(line: index, word: artist.activeWord(in: plan.captions[index], at: now))
            if let ready = drawn[key] { return ready }
            let image = artist.image(for: plan.captions[index], activeWord: key.word)
            drawn[key] = image
            return image
        }
    }
}

/// Something that can be picked up on the picture.
public struct OnPicture: Hashable, Sendable {
    /// Captions are one thing: moving the line on screen moves them all.
    public enum Item: Hashable, Sendable { case text(TextID), insert(InsertID), captions }
    public let item: Item
    public let box: CGRect
    /// For words, the percentage of their usual size. For pictures, the width in thousandths of the video.
    public let size: Int
}
