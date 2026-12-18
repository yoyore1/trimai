import AVFoundation
import TrimCore

public enum FrameGrabber {
    /// The exact frame at a time in the original clip, scaled down to fit `maximumSize` pixels.
    public static func frame(from url: URL, at time: MediaTime, maximumSize: CGSize) async throws -> CGImage {
        let generator = generator(AVURLAsset(url: url), maximumSize: maximumSize, tolerance: .zero)
        return try await generator.image(at: CMTime(time)).image
    }

    /// Frames for a filmstrip. They can be a few frames off, which makes them much quicker to find.
    /// A frame that can't be read is left out of the result.
    public static func strip(from url: URL, at times: [MediaTime], maximumSize: CGSize) async -> [MediaTime: CGImage] {
        let generator = generator(AVURLAsset(url: url), maximumSize: maximumSize, tolerance: CMTime(value: 1, timescale: 4))
        let requests = Dictionary(times.map { (CMTime($0), $0) }, uniquingKeysWith: { first, _ in first })
        var frames: [MediaTime: CGImage] = [:]
        for await result in generator.images(for: Array(requests.keys)) {
            guard case .success(let requested, let image, _) = result, let time = requests[requested] else { continue }
            frames[time] = image
        }
        return frames
    }

    static func generator(_ asset: AVAsset, maximumSize: CGSize, tolerance: CMTime) -> AVAssetImageGenerator {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = maximumSize
        generator.requestedTimeToleranceBefore = tolerance
        generator.requestedTimeToleranceAfter = tolerance
        return generator
    }
}
