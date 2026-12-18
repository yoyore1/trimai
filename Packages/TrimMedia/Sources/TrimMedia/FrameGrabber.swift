import AVFoundation
import TrimCore

public enum FrameGrabber {
    /// The exact frame at a time in the original clip, scaled down to fit `maximumSize` pixels.
    public static func frame(from url: URL, at time: MediaTime, maximumSize: CGSize) async throws -> CGImage {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = maximumSize
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        return try await generator.image(at: CMTime(time)).image
    }
}
