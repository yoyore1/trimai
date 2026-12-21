import AVFoundation
import TrimCore

/// Measures how much the picture changes. It can tell that something is happening, never what.
public enum MotionReader {
    private static let side = 48

    /// Watches the quiet gaps, plus a little of the talking so there is something to compare them with.
    public static func samples(from url: URL, gaps: [MediaRange], talking: [MediaRange]) async -> [MotionSample] {
        guard !gaps.isEmpty else { return [] }
        let step = max(1, talking.count / 6)
        let compare = stride(from: 0, to: talking.count, by: step).map { talking[$0] }
        var samples: [MotionSample] = []
        for range in gaps + compare {
            if Task.isCancelled { break }
            samples += await measure(url, range)
        }
        return samples
    }

    private static func measure(_ url: URL, _ range: MediaRange) async -> [MotionSample] {
        // Four looks a second is enough to see a pour. Long gaps, like a whole clip filmed for a voiceover, are spread thinner.
        let seconds = range.duration.seconds
        let count = seconds > 10 ? min(120, Int(seconds * 2)) : max(2, Int(seconds * 4))
        let times = (0..<count).map { index in
            range.start + MediaTime(rounding: range.duration.seconds * (Double(index) + 0.5) / Double(count))
        }
        let generator = FrameGrabber.generator(AVURLAsset(url: url), maximumSize: CGSize(width: 160, height: 160),
                                               tolerance: CMTime(value: 1, timescale: 30))
        var pictures: [(time: MediaTime, pixels: [UInt8])] = []
        for time in times {
            guard let frame = try? await generator.image(at: CMTime(time)).image, let pixels = gray(frame) else { continue }
            pictures.append((time, pixels))
        }
        return zip(pictures, pictures.dropFirst()).map { a, b in
            let change = zip(a.pixels, b.pixels).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) }
            return MotionSample(range: MediaRange(start: a.time, end: b.time), amount: Float(change) / Float(255 * side * side))
        }
    }

    private static func gray(_ image: CGImage) -> [UInt8]? {
        var pixels = [UInt8](repeating: 0, count: side * side)
        let drawn = pixels.withUnsafeMutableBytes { bytes -> Bool in
            guard let context = CGContext(data: bytes.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side,
                                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        return drawn ? pixels : nil
    }
}
