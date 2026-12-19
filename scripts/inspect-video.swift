// Says what's really inside finished videos, and lays out one frame per second of each as a picture.
//
//   swift scripts/inspect-video.swift <folder for the pictures> <video>...
import AVFoundation
import ImageIO
import UniformTypeIdentifiers

let folder = URL(fileURLWithPath: CommandLine.arguments[1])
for path in CommandLine.arguments.dropFirst(2) {
    let url = URL(fileURLWithPath: path)
    let asset = AVURLAsset(url: url)
    let duration = try await asset.load(.duration).seconds
    let (video, audio) = (try await asset.loadTracks(withMediaType: .video), try await asset.loadTracks(withMediaType: .audio))
    let size = try await video[0].load(.naturalSize)
    print(String(format: "%@: %.3f s, %dx%d, %d picture and %d sound track(s)", url.lastPathComponent, duration, Int(size.width), Int(size.height), video.count, audio.count))

    let (wide, tall) = (180, 320)
    let count = Int(duration.rounded(.up))
    let sheet = CGContext(data: nil, width: wide * count, height: tall, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    let frames = AVAssetImageGenerator(asset: asset)
    frames.maximumSize = CGSize(width: wide, height: tall)
    (frames.requestedTimeToleranceBefore, frames.requestedTimeToleranceAfter) = (.zero, .zero)
    for second in 0..<count {
        let frame = try await frames.image(at: CMTime(seconds: min(Double(second) + 0.5, duration - 0.05), preferredTimescale: 600)).image
        sheet.draw(frame, in: CGRect(x: second * wide, y: 0, width: wide, height: tall))
    }
    let picture = folder.appendingPathComponent(url.deletingPathExtension().lastPathComponent + ".png")
    let file = CGImageDestinationCreateWithURL(picture as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(file, sheet.makeImage()!, nil)
    guard CGImageDestinationFinalize(file) else { fatalError("The picture couldn’t be saved.") }
}
