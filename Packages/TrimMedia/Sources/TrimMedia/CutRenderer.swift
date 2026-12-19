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
        for piece in plan.pieces where sources[piece.url] == nil { sources[piece.url] = try await Source(piece.url, sound: plan.sound) }
        var covers: [URL: Source] = [:]
        var photos: [FramePainter.Photo] = []
        for cutaway in plan.cutaways {
            if cutaway.from == nil {
                guard let picture = Photo.picture(at: cutaway.url) else { throw RenderError.missingFootage(cutaway.url.lastPathComponent) }
                photos.append(FramePainter.Photo(range: CMTimeRange(cutaway.range), picture: picture))
            } else if covers[cutaway.url] == nil { covers[cutaway.url] = try await Source(cutaway.url, sound: .asFilmed) }
        }
        let joins = plan.pieces.indices.map { blend(before: $0, in: plan, sources: sources) } + [nil]
        // Neighbours are on different tracks, so one can fade in while the other fades out.
        let tracks = [first, second]
        let fades = tracks.map { AVMutableAudioMixInputParameters(track: $0) }
        // A fade starts from the volume its track already has, so that is set while the track is silent.
        // Louder than it was comes from the sound files themselves. Only quieter is done here.
        let full = Float(min(plan.sound.volume, 100)) / 100
        var (volume, end): ([Float], [CMTime]) = ([1, 1], [.zero, .zero])
        var used: Set<Int> = []
        for (index, piece) in plan.pieces.enumerated() {
            let source = sources[piece.url]!
            let range = CMTimeRange(piece.source)
            let (start, stop) = (CMTime(piece.start), CMTime(piece.end))
            /// How much footage goes into this much of the finished video.
            func footage(_ time: CMTime) -> CMTime { CMTimeMultiplyByRatio(time, multiplier: Int32(piece.speed), divisor: 100) }
            if let track = source.audio {
                let (fadeIn, fadeOut) = (joins[index], joins[index + 1])
                let wanted = CMTimeRange(start: range.start - footage(fadeIn?.before ?? .zero), end: range.end + footage(fadeOut?.after ?? .zero))
                let heard = wanted.intersection(source.audioRange)
                if heard.duration > .zero {
                    func played(_ time: CMTime) -> CMTime { CMTimeMultiplyByRatio(time, multiplier: 100, divisor: Int32(piece.speed)) }
                    let (place, lane) = (start + played(heard.start - range.start), index % 2)
                    let last = place + played(heard.duration)
                    try tracks[lane].insertTimeRange(heard, of: track, at: place)
                    if piece.speed != 100 {
                        tracks[lane].scaleTimeRange(CMTimeRange(start: place, duration: heard.duration), toDuration: last - place)
                        // Faster talking, not a higher voice.
                        fades[lane].audioTimePitchAlgorithm = .timeDomain
                    }
                    used.insert(lane)
                    if volume[lane] != (fadeIn == nil ? full : 0) { fades[lane].setVolume(fadeIn == nil ? full : 0, at: end[lane]) }
                    if let fadeIn { fade(fades[lane], in: true, to: full, from: place, until: start + max(fadeIn.after, overlap - fadeIn.before)) }
                    if let fadeOut { fade(fades[lane], in: false, to: full, from: stop - max(fadeOut.before, overlap - fadeOut.after), until: last) }
                    (volume[lane], end[lane]) = (fadeOut == nil ? full : 0, last)
                }
            }
        }
        let painted = try picture(plan, on: video, sources: sources, covers: covers)
        for index in tracks.indices where !used.contains(index) { composition.removeTrack(tracks[index]) }
        let mix = AVMutableAudioMix()
        mix.inputParameters = used.sorted().map { fades[$0] }

        let size = outputSize(for: sources[plan.pieces[0].url]!.uprightSize, shape: plan.shape)
        let artist = CaptionArtist(style: plan.captionStyle, placement: plan.captionPlacement, size: size, fontName: captionFont)
        let painter = FramePainter(pieces: painted, photos: photos, captions: plan.captions, artist: artist, texts: plan.texts,
                                   writer: TextArtist(size: size, fontName: captionFont), size: size)
        let videoComposition = try await AVMutableVideoComposition.videoComposition(with: composition) { request in
            request.finish(with: painter.paint(request.sourceImage, at: request.compositionTime), context: nil)
        }
        videoComposition.renderSize = size
        // Standard colour everywhere, so HDR clips look the same in the player, the file and other apps.
        videoComposition.colorPrimaries = AVVideoColorPrimaries_ITU_R_709_2
        videoComposition.colorTransferFunction = AVVideoTransferFunction_ITU_R_709_2
        videoComposition.colorYCbCrMatrix = AVVideoYCbCrMatrix_ITU_R_709_2
        let fastest = plan.pieces.map { sources[$0.url]!.frameRate * Float($0.speed) / 100 }.max() ?? 0
        if max(fastest, covers.values.map(\.frameRate).max() ?? 0) > 61 {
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

    /// Lays the picture down from start to end, with inserted clips where they cover the footage.
    private static func picture(_ plan: RenderPlan, on track: AVMutableCompositionTrack, sources: [URL: Source],
                                covers: [URL: Source]) throws -> [FramePainter.Piece] {
        let clips = plan.cutaways.filter { $0.from != nil }
        var painted: [FramePainter.Piece] = []
        func lay(_ source: Source, _ range: CMTimeRange, at place: MediaRange, zoom: Zoom?) throws {
            let (start, length) = (CMTime(place.start), CMTime(place.end) - CMTime(place.start))
            try track.insertTimeRange(range, of: source.video, at: start)
            if range.duration != length { track.scaleTimeRange(CMTimeRange(start: start, duration: range.duration), toDuration: length) }
            painted.append(FramePainter.Piece(range: CMTimeRange(start: start, duration: length), transform: source.transform, zoom: zoom))
        }
        for piece in plan.pieces {
            let whole = MediaRange(start: piece.start, end: piece.end)
            for seen in whole.removing(clips.map(\.range)) {
                func footage(_ time: MediaTime) -> MediaTime {
                    let passed = time - piece.start
                    return piece.source.start + (piece.speed == 100 ? passed : MediaTime(value: passed.value * Int64(piece.speed), timescale: passed.timescale * 100))
                }
                try lay(sources[piece.url]!, CMTimeRange(MediaRange(start: footage(seen.start), end: footage(seen.end))), at: seen, zoom: piece.zoom)
            }
            // A clip can run on over a cut. It's laid down once, with the piece it starts in.
            for clip in clips where whole.contains(clip.range.start) {
                try lay(covers[clip.url]!, CMTimeRange(MediaRange(start: clip.from!, end: clip.from! + clip.range.duration)), at: clip.range, zoom: nil)
            }
        }
        return painted
    }

    /// How long both sounds are heard before and after the join in front of a piece. At the very start or end of a clip there is
    /// nothing more to hear, so the other side gives more. Nil leaves the join alone: with very short pieces, three would be heard at once.
    private static func blend(before index: Int, in plan: RenderPlan, sources: [URL: Source]) -> (before: CMTime, after: CMTime)? {
        guard index > 0 else { return nil }
        let (last, next) = (plan.pieces[index - 1], plan.pieces[index])
        let all = overlap + overlap
        guard min(CMTime(last.duration), CMTime(next.duration)) >= all + all else { return nil }
        guard let a = sources[last.url], let b = sources[next.url], a.audio != nil, b.audio != nil else { return (.zero, .zero) }
        func played(_ footage: CMTime, _ speed: Int) -> CMTime { max(.zero, CMTimeMultiplyByRatio(footage, multiplier: 100, divisor: Int32(speed))) }
        let roomAfter = played(a.audioRange.end - CMTime(last.source.end), last.speed)
        let roomBefore = played(CMTime(next.source.start) - b.audioRange.start, next.speed)
        let after = min(all - min(overlap, roomBefore), roomAfter)
        return (min(all - after, roomBefore), after)
    }

    /// Two different sounds add up to the same loudness when each is at about 70% halfway through.
    private static func fade(_ parameters: AVMutableAudioMixInputParameters, in isIn: Bool, to full: Float, from start: CMTime, until end: CMTime) {
        let half = CMTimeMultiplyByRatio(end - start, multiplier: 1, divisor: 2)
        guard half > .zero else { return }
        let levels = (isIn ? [0, 0.7071, 1] : [1, 0.7071, 0]).map { $0 * full }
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

        /// Keeps the file with the new sound open while its track is used.
        private let cleaned: AVURLAsset?

        init(_ url: URL, sound: SoundSettings) async throws {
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
            let filmed = try await asset.loadTracks(withMediaType: .audio).first
            if sound.isClean || sound.volume > 100, filmed != nil,
               let file = try await VoiceCleaner.file(for: url, isClean: sound.isClean, boost: max(sound.volume, 100)) {
                let cleaned = AVURLAsset(url: file, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
                self.cleaned = cleaned
                audio = try await cleaned.loadTracks(withMediaType: .audio).first
            } else { (cleaned, audio) = (nil, filmed) }
            audioRange = try await audio?.load(.timeRange) ?? .zero
        }
    }
}
