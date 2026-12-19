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
    /// How far each side of a join the two sounds run on into each other, so the room never drops out. Apple's mixer needs about
    /// 25 ms to go from silent to full, so anything much shorter turns into a dip.
    static let overlap = CMTime(value: 20, timescale: 1000)

    public static func render(_ plan: RenderPlan, captionFont: String = CaptionArtist.defaultFont) async throws -> RenderedCut {
        let composition = AVMutableComposition()
        guard !plan.pieces.isEmpty,
              let video = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
              let first = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid),
              let second = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
        else { throw RenderError.nothingToRender }

        var sources: [URL: Source] = [:]
        for piece in plan.pieces where sources[piece.url] == nil { sources[piece.url] = try await Source(piece.url) }
        let joins = plan.pieces.indices.map { blend(before: $0, in: plan, sources: sources) } + [nil]
        var painted: [FramePainter.Piece] = []
        // Neighbours are on different tracks, so one can fade in while the other fades out.
        let tracks = [first, second]
        let fades = tracks.map { AVMutableAudioMixInputParameters(track: $0) }
        // A fade starts from the volume its track already has, so that is set while the track is silent.
        var (volume, end): ([Float], [CMTime]) = ([1, 1], [.zero, .zero])
        var used: Set<Int> = []
        for (index, piece) in plan.pieces.enumerated() {
            let source = sources[piece.url]!
            let range = CMTimeRange(piece.source)
            let start = CMTime(piece.start)
            try video.insertTimeRange(range, of: source.video, at: start)
            if let track = source.audio {
                let (fadeIn, fadeOut) = (joins[index], joins[index + 1])
                let wanted = CMTimeRange(start: range.start - (fadeIn?.before ?? .zero), end: range.end + (fadeOut?.after ?? .zero))
                let heard = wanted.intersection(source.audioRange)
                if heard.duration > .zero {
                    let (place, lane) = (start + (heard.start - range.start), index % 2)
                    try tracks[lane].insertTimeRange(heard, of: track, at: place)
                    used.insert(lane)
                    if volume[lane] != (fadeIn == nil ? 1 : 0) { fades[lane].setVolume(fadeIn == nil ? 1 : 0, at: end[lane]) }
                    if let fadeIn { fade(fades[lane], in: true, from: place, to: start + max(fadeIn.after, overlap - fadeIn.before)) }
                    let stop = start + range.duration
                    if let fadeOut { fade(fades[lane], in: false, from: stop - max(fadeOut.before, overlap - fadeOut.after), to: place + heard.duration) }
                    (volume[lane], end[lane]) = (fadeOut == nil ? 1 : 0, place + heard.duration)
                }
            }
            painted.append(FramePainter.Piece(range: CMTimeRange(start: start, duration: range.duration),
                                              transform: source.transform, zoom: piece.zoom))
        }
        for index in tracks.indices where !used.contains(index) { composition.removeTrack(tracks[index]) }
        let mix = AVMutableAudioMix()
        mix.inputParameters = used.sorted().map { fades[$0] }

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
                           audioMix: used.isEmpty ? nil : mix, size: size)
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

    /// How long both sounds are heard before and after the join in front of a piece. At the very start or end of a clip there is
    /// nothing more to hear, so the other side gives more. Nil leaves the join alone: with very short pieces, three would be heard at once.
    private static func blend(before index: Int, in plan: RenderPlan, sources: [URL: Source]) -> (before: CMTime, after: CMTime)? {
        guard index > 0 else { return nil }
        let (last, next) = (plan.pieces[index - 1], plan.pieces[index])
        let all = overlap + overlap
        guard min(CMTime(last.source.duration), CMTime(next.source.duration)) >= all + all else { return nil }
        guard let a = sources[last.url], let b = sources[next.url], a.audio != nil, b.audio != nil else { return (.zero, .zero) }
        let roomAfter = max(.zero, a.audioRange.end - CMTime(last.source.end))
        let roomBefore = max(.zero, CMTime(next.source.start) - b.audioRange.start)
        let after = min(all - min(overlap, roomBefore), roomAfter)
        return (min(all - after, roomBefore), after)
    }

    /// Two different sounds add up to the same loudness when each is at about 70% halfway through.
    private static func fade(_ parameters: AVMutableAudioMixInputParameters, in isIn: Bool, from start: CMTime, to end: CMTime) {
        let half = CMTimeMultiplyByRatio(end - start, multiplier: 1, divisor: 2)
        guard half > .zero else { return }
        let levels: [Float] = isIn ? [0, 0.7071, 1] : [1, 0.7071, 0]
        parameters.setVolumeRamp(fromStartVolume: levels[0], toEndVolume: levels[1], timeRange: CMTimeRange(start: start, end: start + half))
        parameters.setVolumeRamp(fromStartVolume: levels[1], toEndVolume: levels[2], timeRange: CMTimeRange(start: start + half, end: end))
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
