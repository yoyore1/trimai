import CoreGraphics
import Foundation
import TrimCore

/// Looks at a handful of frames and says how light they are. Nothing leaves the phone.
public enum LightMeter {
    /// `range` is a stretch of the finished cut. Nil looks at all of it. Clips laid over the video aren't counted.
    public static func reading(of plan: RenderPlan, in range: MediaRange? = nil) async -> LightReading? {
        let all = range ?? MediaRange(start: .zero, end: plan.duration)
        let count = 9
        var wanted: [URL: [MediaTime]] = [:]
        for step in 0..<count {
            let time = all.start + MediaTime(rounding: all.duration.seconds * (Double(step) + 0.5) / Double(count))
            guard let piece = plan.pieces.last(where: { $0.start <= time }) else { continue }
            wanted[piece.url, default: []].append(min(piece.source.start + MediaTime(rounding: (time - piece.start).seconds * Double(piece.speed) / 100), piece.source.end))
        }
        var frames: [CGImage] = []
        for (url, times) in wanted { frames += await FrameGrabber.strip(from: url, at: times, maximumSize: CGSize(width: 96, height: 96)).values }
        return reading(of: frames)
    }

    static func reading(of frames: [CGImage]) -> LightReading? {
        var tones = [Int](repeating: 0, count: 256)
        var (red, blue, total) = (0.0, 0.0, 0)
        for frame in frames {
            let (width, height) = (min(frame.width, 96), min(frame.height, 96))
            var bytes = [UInt8](repeating: 0, count: width * height * 4)
            guard let context = CGContext(data: &bytes, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                          space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { continue }
            context.draw(frame, in: CGRect(x: 0, y: 0, width: width, height: height))
            for index in stride(from: 0, to: bytes.count, by: 4) {
                let (r, g, b) = (Double(bytes[index]), Double(bytes[index + 1]), Double(bytes[index + 2]))
                tones[min(255, Int(0.2126 * r + 0.7152 * g + 0.0722 * b))] += 1
                red += r
                blue += b
            }
            total += width * height
        }
        guard total > 0 else { return nil }
        func tone(_ share: Double) -> Double {
            var left = Int(Double(total) * share)
            for (tone, count) in tones.enumerated() {
                left -= count
                if left < 0 { return Double(tone) / 255 }
            }
            return 1
        }
        return LightReading(middle: tone(0.5), low: tone(0.05), high: tone(0.95), red: red / Double(total) / 255, blue: blue / Double(total) / 255)
    }
}
