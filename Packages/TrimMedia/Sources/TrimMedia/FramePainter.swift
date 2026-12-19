import CoreImage
import CoreMedia
import TrimCore

/// Turns a raw source frame into a finished one: upright, framed, zoomed and captioned.
final class FramePainter: @unchecked Sendable {
    struct Piece {
        let range: CMTimeRange
        /// How the camera says to turn the picture.
        let transform: CGAffineTransform
        let zoom: Zoom?
    }

    /// A photo shown instead of the footage.
    struct Photo {
        let range: CMTimeRange
        let picture: CIImage
    }

    private struct CaptionKey: Hashable {
        let line: Int
        let word: Int?
    }

    private let pieces: [Piece]
    private let photos: [Photo]
    private let captions: [CaptionLine]
    private let artist: CaptionArtist
    private let texts: [Placed<TextOverlay>]
    private let writer: TextArtist
    private let size: CGSize
    private let lock = NSLock()
    private var drawn: [CaptionKey: CIImage] = [:]
    private var written: [TextID: CIImage] = [:]

    init(pieces: [Piece], photos: [Photo], captions: [CaptionLine], artist: CaptionArtist, texts: [Placed<TextOverlay>], writer: TextArtist, size: CGSize) {
        self.pieces = pieces
        self.photos = photos
        self.texts = texts
        self.writer = writer
        self.captions = captions
        self.artist = artist
        self.size = size
    }

    func paint(_ source: CIImage, at time: CMTime) -> CIImage {
        let piece = pieces.last { $0.range.start <= time } ?? pieces[0]
        let photo = photos.last { $0.range.containsTime(time) }
        var image = photo?.picture ?? Self.upright(source, piece.transform)
        let scale = max(size.width / image.extent.width, size.height / image.extent.height)
        image = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            .transformed(by: CGAffineTransform(translationX: (size.width - image.extent.width * scale) / 2,
                                               y: (size.height - image.extent.height * scale) / 2))
        if photo == nil, let zoom = piece.zoom { image = image.transformed(by: Self.punchIn(zoom, size: size)) }
        let frame = CGRect(origin: .zero, size: size)
        image = image.cropped(to: frame)
        if let now = MediaTime(time) {
            for text in texts where text.range.contains(now) { if let text = words(of: text.item) { image = text.composited(over: image).cropped(to: frame) } }
        }
        if let caption = caption(at: time) { image = caption.composited(over: image).cropped(to: frame) }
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

    private func words(of text: TextOverlay) -> CIImage? {
        lock.lock()
        defer { lock.unlock() }
        if let ready = written[text.id] { return ready }
        let image = writer.image(for: text)
        written[text.id] = image
        return image
    }

    private func caption(at time: CMTime) -> CIImage? {
        guard let now = MediaTime(time), let index = captions.firstIndex(where: { $0.range.contains(now) }) else { return nil }
        let key = CaptionKey(line: index, word: artist.activeWord(in: captions[index], at: now))
        lock.lock()
        defer { lock.unlock() }
        if let ready = drawn[key] { return ready }
        let image = artist.image(for: captions[index], activeWord: key.word)
        drawn[key] = image
        return image
    }
}
