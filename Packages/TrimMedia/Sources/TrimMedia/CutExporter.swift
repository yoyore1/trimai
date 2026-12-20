import AVFoundation
import TrimCore

public enum ExportError: Error, Equatable, Sendable {
    case noSpace
    case failed(String)
    /// The file was written but didn't pass its checks, so it was thrown away.
    case didNotCheckOut(String)
}

public struct ExportedFile: Hashable, Sendable {
    public let url: URL
    public let duration: MediaTime
    public let size: CGSize
}

public enum CutExporter {
    /// Renders to a temporary file, checks it, and only then puts it in place. Nothing half-finished is ever left
    /// where the creator would find it. Cancelling the task cancels the render.
    public static func export(_ plan: RenderPlan, to destination: URL, quality: SaveQuality = .standard, captionFont: String = CaptionArtist.defaultFont,
                              progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> ExportedFile {
        let folder = destination.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try checkSpace(in: folder, for: plan.duration, quality: quality)
        let shortest = plan.pieces.map(\.duration.seconds).min() ?? 0
        TestNotes.add("Saving \(plan.pieces.count) pieces, \(Self.exact(plan.duration.seconds)) s in all, the shortest \(Self.exact(shortest)) s")
        let cut = try await CutRenderer.render(plan, quality: quality, captionFont: captionFont)
        let temporary = folder.appendingPathComponent(".\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at: temporary) }

        guard let session = AVAssetExportSession(asset: cut.asset, presetName: AVAssetExportPresetHighestQuality) else {
            throw ExportError.failed("This video can’t be exported on this device")
        }
        session.videoComposition = cut.videoComposition
        session.audioMix = cut.audioMix
        session.outputURL = temporary
        session.outputFileType = .mp4
        session.shouldOptimizeForNetworkUse = true
        try await run(Session(value: session), progress: progress)

        try Task.checkCancellation()
        do {
            try await FileInspector.check(temporary, lasts: plan.duration, hasAudio: cut.hasAudio, soundLasts: cut.soundEnd)
        } catch {
            TestNotes.add("  The file was thrown away: \(error)")
            throw error
        }
        if FileManager.default.fileExists(atPath: destination.path) {
            _ = try FileManager.default.replaceItemAt(destination, withItemAt: temporary)
        } else {
            try FileManager.default.moveItem(at: temporary, to: destination)
        }
        // The sizes on Export are estimates. This is what tells us how good they are.
        let bytes = (try? destination.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        let guess = quality.bytesPerSecond * plan.duration.seconds
        TestNotes.add("  Saved \(Int(cut.size.width)) by \(Int(cut.size.height)), \(Self.megabytes(Double(bytes))) MB. Export said about \(Self.megabytes(guess)) MB")
        progress(1)
        return ExportedFile(url: destination, duration: plan.duration, size: cut.size)
    }

    private static func megabytes(_ bytes: Double) -> String { String(format: "%.1f", bytes / 1_000_000) }

    static func exact(_ seconds: Double) -> String { String(format: "%.3f", seconds) }

    private struct Session: @unchecked Sendable { let value: AVAssetExportSession }

    private static func run(_ session: Session, progress: @escaping @Sendable (Double) -> Void) async throws {
        let watcher = Task {
            while !Task.isCancelled {
                // The last stretch belongs to the checks, so the bar never says "done" early.
                progress(Double(session.value.progress) * 0.97)
                try await Task.sleep(for: .milliseconds(150))
            }
        }
        defer { watcher.cancel() }
        await withTaskCancellationHandler { await session.value.export() } onCancel: { session.value.cancelExport() }
        switch session.value.status {
        case .completed: return
        case .cancelled: throw CancellationError()
        default:
            let error = session.value.error as NSError?
            if error?.domain == AVFoundationErrorDomain, error?.code == AVError.Code.diskFull.rawValue { throw ExportError.noSpace }
            throw ExportError.failed(error?.localizedDescription ?? "The export stopped")
        }
    }

    /// A generous guess at the file size, so a long export doesn't fail at the very end.
    static func checkSpace(in folder: URL, for duration: MediaTime, quality: SaveQuality = .standard) throws {
        let values = try? folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        guard let free = values?.volumeAvailableCapacityForImportantUsage else { return }
        if free < Int64(duration.seconds * (quality == .ultra ? 12_000_000 : 3_000_000)) + 50_000_000 { throw ExportError.noSpace }
    }
}

/// Opens a finished file and checks that it plays from the first frame to the last.
public enum FileInspector {
    public static func check(_ url: URL, lasts expected: MediaTime, hasAudio: Bool, soundLasts: MediaTime? = nil) async throws {
        func fail(_ reason: String) -> ExportError { .didNotCheckOut(reason) }
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        guard let video = try await asset.loadTracks(withMediaType: .video).first else { throw fail("The picture is missing") }
        let audio = try await asset.loadTracks(withMediaType: .audio).first
        guard !hasAudio || audio != nil else { throw fail("The sound is missing") }

        let wanted = CutExporter.exact(expected.seconds)
        let picture = try await timing(of: video, in: asset)
        TestNotes.add("  Picture: \(picture.count) frames ending at \(CutExporter.exact(picture.end)) s, wanted \(wanted) s, in order: \(picture.isInOrder)")
        guard picture.isInOrder else { throw fail("The frames are out of order") }
        guard abs(picture.end - expected.seconds) < 0.1 else {
            throw fail("The picture lasts \(CutExporter.exact(picture.end)) s instead of \(wanted) s")
        }
        if hasAudio, let audio {
            let sound = try await timing(of: audio, in: asset)
            let due = (soundLasts ?? expected).seconds
            TestNotes.add("  Sound: ending at \(CutExporter.exact(sound.end)) s, wanted \(CutExporter.exact(due)) s, in order: \(sound.isInOrder)")
            guard sound.isInOrder else { throw fail("The sound is out of order") }
            guard abs(sound.end - due) < 0.25 else {
                throw fail("The sound lasts \(CutExporter.exact(sound.end)) s instead of \(CutExporter.exact(due)) s")
            }
        }
        // Decoding the last frame proves the file isn't cut short.
        let generator = FrameGrabber.generator(asset, maximumSize: CGSize(width: 64, height: 64), tolerance: CMTime(value: 1, timescale: 10))
        let last = CMTime(seconds: max(0, expected.seconds - 0.05), preferredTimescale: 600)
        guard (try? await generator.image(at: last)) != nil else { throw fail("The last frame can’t be read") }
    }

    struct Timing {
        var isInOrder = true
        var end = 0.0
        var count = 0
    }

    /// Reads every sample's time without decoding the picture. The encoder stores frames out of order, so a file can start late inside
    /// and tell the player to skip that part. Footage with missing frames can start late by more than a whole gap, so these are the times
    /// a player shows.
    static func timing(of track: AVAssetTrack, in asset: AVAsset) async throws -> Timing {
        let first = try await track.load(.segments).first { !$0.isEmpty }?.timeMapping
        let late = first.map { $0.source.start - $0.target.start } ?? .zero
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        output.alwaysCopiesSampleData = false
        reader.add(output)
        guard reader.startReading() else { throw ExportError.didNotCheckOut("The file can’t be opened") }
        var timing = Timing()
        var lastDecode = CMTime.negativeInfinity
        let pieces = BufferWait(output)
        while let buffer = await pieces.next() {
            guard CMSampleBufferGetNumSamples(buffer) > 0 else { continue }
            let shown = CMSampleBufferGetPresentationTimeStamp(buffer)
            let decoded = CMSampleBufferGetDecodeTimeStamp(buffer)
            let order = decoded.isNumeric ? decoded : shown
            if order <= lastDecode { timing.isInOrder = false }
            lastDecode = order
            let duration = CMSampleBufferGetDuration(buffer)
            timing.end = max(timing.end, (shown - late + (duration.isNumeric ? duration : .zero)).seconds)
            timing.count += CMSampleBufferGetNumSamples(buffer)
        }
        if reader.status == .failed { throw ExportError.didNotCheckOut("The file can’t be read to the end") }
        return timing
    }
}
