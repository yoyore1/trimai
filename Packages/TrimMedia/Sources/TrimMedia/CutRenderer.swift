import AVFoundation
import CoreImage
import TrimCore

public enum RenderError: Error, Equatable, Sendable {
    /// An original is gone or has no picture.
    case missingFootage(String)
    case nothingToRender
}

/// A cut that can be played or exported. Both use exactly these three parts.
public struct RenderedCut: @unchecked Sendable {
    public let asset: AVComposition
    public let videoComposition: AVVideoComposition
    public let audioMix: AVAudioMix?
    public let size: CGSize
    public var hasAudio: Bool { audioMix != nil }

    @MainActor public func playerItem() -> AVPlayerItem {
        let item = AVPlayerItem(asset: asset)
        item.videoComposition = videoComposition
        item.audioMix = audioMix
        return item
    }
}

public enum CutRenderer {
    /// Softens each join just enough to stop a click. It is far shorter than any speech sound.
    static let fade = CMTime(value: 8, timescale: 1000)

    public static func render(_ plan: RenderPlan, captionFont: String = CaptionArtist.defaultFont) async throws -> RenderedCut {
        let composition = AVMutableComposition()
        guard !plan.pieces.isEmpty,
              let video = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
              let audio = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
        else { throw RenderError.nothingToRender }

        var sources: [URL: Source] = [:]
        var painted: [FramePainter.Piece] = []
        var hasAudio = false
        for piece in plan.pieces {
            let source: Source
            if let known = sources[piece.url] { source = known } else {
                source = try await Source(piece.url)
                sources[piece.url] = source
            }
            let range = CMTimeRange(piece.source)
            let start = CMTime(piece.start)
            try video.insertTimeRange(range, of: source.video, at: start)
            if let track = source.audio {
                let heard = range.intersection(source.audioRange)
                if heard.duration > .zero {
                    try audio.insertTimeRange(heard, of: track, at: start + (heard.start - range.start))
                    hasAudio = true
                }
            }
            painted.append(FramePainter.Piece(range: CMTimeRange(start: start, duration: range.duration),
                                              transform: source.transform, zoom: piece.zoom))
        }
        if !hasAudio { composition.removeTrack(audio) }

        let size = outputSize(for: sources[plan.pieces[0].url]!.uprightSize, shape: plan.shape)
        let artist = CaptionArtist(style: plan.captionStyle, placement: plan.captionPlacement, size: size, fontName: captionFont)
        let painter = FramePainter(pieces: painted, captions: plan.captions, artist: artist, size: size)
        let videoComposition = try await AVMutableVideoComposition.videoComposition(with: composition) { request in
            request.finish(with: painter.paint(request.sourceImage, at: request.compositionTime), context: nil)
        }
        videoComposition.renderSize = size
        // Standard colour everywhere, so HDR clips look the same in the player, the file and other apps.
        videoComposition.colorPrimaries = AVVideoColorPrimaries_ITU_R_709_2
        videoComposition.colorTransferFunction = AVVideoTransferFunction_ITU_R_709_2
        videoComposition.colorYCbCrMatrix = AVVideoYCbCrMatrix_ITU_R_709_2
        if sources.values.contains(where: { $0.frameRate > 61 }) {
            videoComposition.sourceTrackIDForFrameTiming = kCMPersistentTrackID_Invalid
            videoComposition.frameDuration = CMTime(value: 1, timescale: 60)
        }
        return RenderedCut(asset: composition, videoComposition: videoComposition,
                           audioMix: hasAudio ? mix(audio, pieces: painted) : nil, size: size)
    }

    /// Up to 1080p, never larger than the footage unless a crop would leave too little to watch.
    static func outputSize(for source: CGSize, shape: OutputShape) -> CGSize {
        func even(_ value: CGFloat) -> CGFloat { max(2, (value / 2).rounded() * 2) }
        switch shape {
        case .vertical:
            let usable = min(source.height, source.width * 16 / 9)
            let height = min(1920, max(1280, usable))
            return CGSize(width: even(height * 9 / 16), height: even(height))
        case .original:
            let scale = min(1, 1080 / min(source.width, source.height), 1920 / max(source.width, source.height))
            return CGSize(width: even(source.width * scale), height: even(source.height * scale))
        }
    }

    private static func mix(_ track: AVCompositionTrack, pieces: [FramePainter.Piece]) -> AVAudioMix {
        let parameters = AVMutableAudioMixInputParameters(track: track)
        for (a, b) in zip(pieces, pieces.dropFirst()) {
            let join = b.range.start
            if a.range.duration > fade + fade + fade {
                parameters.setVolumeRamp(fromStartVolume: 1, toEndVolume: 0, timeRange: CMTimeRange(start: join - fade, end: join))
            }
            if b.range.duration > fade + fade + fade {
                parameters.setVolumeRamp(fromStartVolume: 0, toEndVolume: 1, timeRange: CMTimeRange(start: join, end: join + fade))
            }
        }
        let mix = AVMutableAudioMix()
        mix.inputParameters = [parameters]
        return mix
    }

    private struct Source {
        let asset: AVURLAsset
        let video: AVAssetTrack
        let audio: AVAssetTrack?
        let audioRange: CMTimeRange
        let transform: CGAffineTransform
        let uprightSize: CGSize
        let frameRate: Float

        init(_ url: URL) async throws {
            guard FileManager.default.fileExists(atPath: url.path) else { throw RenderError.missingFootage(url.lastPathComponent) }
            asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
            guard let video = try await asset.loadTracks(withMediaType: .video).first else {
                throw RenderError.missingFootage(url.lastPathComponent)
            }
            self.video = video
            let size: CGSize
            (size, transform, frameRate) = try await video.load(.naturalSize, .preferredTransform, .nominalFrameRate)
            let turned = CGRect(origin: .zero, size: size).applying(transform)
            uprightSize = CGSize(width: abs(turned.width), height: abs(turned.height))
            audio = try await asset.loadTracks(withMediaType: .audio).first
            audioRange = try await audio?.load(.timeRange) ?? .zero
        }
    }
}
