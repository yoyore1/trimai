import SwiftUI
import TrimCore
import TrimMedia

/// Frames from the footage itself, kept in memory while they're useful.
actor Thumbnails {
    static let shared = Thumbnails()

    private final class Frame { let image: CGImage; init(_ image: CGImage) { self.image = image } }
    private let cache = NSCache<NSString, Frame>()

    init() { cache.totalCostLimit = 60_000_000 }

    func frame(_ url: URL, at time: MediaTime, height: CGFloat) async -> CGImage? {
        let key = key(url, time, height)
        if let ready = cache.object(forKey: key) { return ready.image }
        let side = height * 3
        guard let image = try? await FrameGrabber.frame(from: url, at: time, maximumSize: CGSize(width: side, height: side)) else { return nil }
        keep(image, key)
        return image
    }

    /// A row of small frames in one pass.
    func strip(_ url: URL, at times: [MediaTime], height: CGFloat) async -> [MediaTime: CGImage] {
        var found: [MediaTime: CGImage] = [:]
        var missing: [MediaTime] = []
        for time in times {
            if let ready = cache.object(forKey: key(url, time, height)) { found[time] = ready.image } else { missing.append(time) }
        }
        guard !missing.isEmpty else { return found }
        let side = height * 3
        for (time, image) in await FrameGrabber.strip(from: url, at: missing, maximumSize: CGSize(width: side, height: side)) {
            keep(image, key(url, time, height))
            found[time] = image
        }
        return found
    }

    private func key(_ url: URL, _ time: MediaTime, _ height: CGFloat) -> NSString {
        "\(url.lastPathComponent)@\(time.seconds)x\(Int(height))" as NSString
    }

    private func keep(_ image: CGImage, _ key: NSString) {
        cache.setObject(Frame(image), forKey: key, cost: image.bytesPerRow * image.height)
    }
}

/// A frame of real footage filling its space. Plain while it loads or when the clip is gone.
struct FrameImage: View {
    let url: URL?
    let time: MediaTime
    var height: CGFloat = 240
    /// Where the interesting part usually is. Faces sit above the middle.
    var anchor = UnitPoint(x: 0.5, y: 0.3)
    @State private var image: CGImage?
    @State private var isMissing = false

    var body: some View {
        GeometryReader { space in
            Group {
                if let image {
                    let frame = CGSize(width: image.width, height: image.height)
                    let scale = max(space.size.width / frame.width, space.size.height / frame.height)
                    let size = CGSize(width: frame.width * scale, height: frame.height * scale)
                    Image(decorative: image, scale: 1).resizable().frame(width: size.width, height: size.height)
                        .offset(x: -(size.width - space.size.width) * anchor.x, y: -(size.height - space.size.height) * anchor.y)
                        .transition(.opacity)
                } else {
                    LinearGradient(colors: [Color(hex: 0x6B4A38), Color(hex: 0x2E211B)], startPoint: .top, endPoint: .bottom)
                        .overlay { if isMissing { Image(systemName: "film").font(.title2).foregroundStyle(.white.opacity(0.6)) } }
                }
            }
            .frame(width: space.size.width, height: space.size.height, alignment: .topLeading)
            .clipped()
        }
        .task(id: "\(url?.path() ?? "")\(time.seconds)") {
            guard let url else { return isMissing = true }
            let loaded = await Thumbnails.shared.frame(url, at: time, height: height)
            withAnimation(.easeOut(duration: 0.15)) { (image, isMissing) = (loaded, loaded == nil) }
        }
        .accessibilityHidden(true)
    }
}
