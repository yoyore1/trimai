import AVFoundation
import TrimCore

/// Brings a sound into the app: a sound file, or only the sound of a video.
public enum SoundImporter {
    public static func keep(_ url: URL, in folder: URL) async throws -> Insert.File {
        guard FileManager.default.fileExists(atPath: url.path) else { throw ImportError.missing }
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        guard let (isReadable, isProtected) = try? await asset.load(.isReadable, .hasProtectedContent) else { throw ImportError.unreadable }
        if isProtected { throw ImportError.copyProtected }
        guard isReadable, let track = try? await asset.loadTracks(withMediaType: .audio).first else { throw ImportError.unreadable }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let home = folder.appending(path: "sound-\(try ClipImporter.fingerprint(of: url).prefix(24)).m4a")
        if !FileManager.default.fileExists(atPath: home.path) {
            // One kind of file for every sound, so nothing later has to care where it came from.
            let range = try await track.load(.timeRange)
            let composition = AVMutableComposition()
            guard let sound = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else { throw ImportError.unreadable }
            try sound.insertTimeRange(range, of: track, at: .zero)
            guard let session = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetAppleM4A) else { throw ImportError.unreadable }
            let partial = folder.appending(path: ".\(UUID().uuidString).m4a")
            defer { try? FileManager.default.removeItem(at: partial) }
            (session.outputURL, session.outputFileType) = (partial, .m4a)
            await session.export()
            guard session.status == .completed else {
                if (session.error as? AVError)?.code == .diskFull { throw ImportError.noSpace }
                throw ImportError.unreadable
            }
            try FileManager.default.moveItem(at: partial, to: home)
        }
        let made = AVURLAsset(url: home, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        guard let heard = try? await made.loadTracks(withMediaType: .audio).first?.load(.timeRange), let length = MediaTime(heard.duration) else { throw ImportError.unreadable }
        guard length >= .milliseconds(300) else { throw ImportError.tooShort }
        // Whole milliseconds, rounded down, so no edit ever asks for more than there is.
        return Insert.File(name: home.lastPathComponent, duration: .milliseconds(Int64(length.seconds * 1000)))
    }

    /// How loud the file is from start to end, for drawing it. Values from 0 to 1.
    public static func shape(of url: URL, steps: Int) async -> [Double] {
        guard steps > 0, let track = try? await SoundReader.loudness(of: url), !track.decibels.isEmpty else { return [] }
        let levels = track.decibels
        return (0..<steps).map { step in
            let part = levels[(step * levels.count / steps)..<max(step * levels.count / steps + 1, (step + 1) * levels.count / steps)]
            return Double(min(max(((part.max() ?? -60) + 50) / 42, 0), 1))
        }
    }
}
