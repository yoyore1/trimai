import AVFoundation
import CryptoKit
import TrimCore

public enum ImportError: Error, Equatable, Sendable {
    case missing, unreadable, copyProtected, tooShort, noSpace
}

/// What can be learned about a clip before any work starts.
public struct ClipInfo: Hashable, Sendable {
    public let duration: MediaTime
    public let hasAudio: Bool
    /// The size once the camera's rotation is applied.
    public let size: CGSize
    public let fingerprint: String

    /// Vertical phone footage fills a vertical video. Anything else keeps its own shape until the creator crops it.
    public var naturalShape: OutputShape { abs(size.width / size.height - 9.0 / 16) < 0.03 ? .vertical : .original }
}

public enum ClipImporter {
    public static func inspect(_ url: URL) async throws -> ClipInfo {
        guard FileManager.default.fileExists(atPath: url.path) else { throw ImportError.missing }
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        guard let (isReadable, isProtected) = try? await asset.load(.isReadable, .hasProtectedContent) else { throw ImportError.unreadable }
        if isProtected { throw ImportError.copyProtected }
        guard isReadable, let video = try? await asset.loadTracks(withMediaType: .video).first,
              let (range, natural, transform) = try? await video.load(.timeRange, .naturalSize, .preferredTransform),
              let duration = MediaTime(range.duration), natural.width > 0, natural.height > 0 else { throw ImportError.unreadable }
        guard duration >= .milliseconds(500) else { throw ImportError.tooShort }
        let turned = CGRect(origin: .zero, size: natural).applying(transform)
        let hasAudio = try await !asset.loadTracks(withMediaType: .audio).isEmpty
        return ClipInfo(duration: duration, hasAudio: hasAudio, size: CGSize(width: abs(turned.width), height: abs(turned.height)),
                        fingerprint: try fingerprint(of: url))
    }

    /// Puts an untouched copy in the app's own storage, because Photos only lends the file for a moment.
    /// The same recording is stored once, however many projects use it.
    public static func keep(_ url: URL, in folder: URL, origin: SourceAsset.Origin) async throws -> (asset: SourceAsset, info: ClipInfo) {
        let info = try await inspect(url)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let kind = url.pathExtension.isEmpty ? "mov" : url.pathExtension.lowercased()
        let name = "\(info.fingerprint.prefix(24)).\(kind)"
        let home = folder.appendingPathComponent(name)
        if !FileManager.default.fileExists(atPath: home.path) {
            let partial = folder.appendingPathComponent(".\(UUID().uuidString).\(kind)")
            defer { try? FileManager.default.removeItem(at: partial) }
            do {
                // On the same disk this is instant and takes no extra space.
                try FileManager.default.copyItem(at: url, to: partial)
                try FileManager.default.moveItem(at: partial, to: home)
            } catch let error as CocoaError where error.code == .fileWriteOutOfSpace {
                throw ImportError.noSpace
            }
        }
        let asset = SourceAsset(id: AssetID("c\(info.fingerprint.prefix(10))"), fileName: name, duration: info.duration,
                                hasAudio: info.hasAudio, origin: origin, fingerprint: info.fingerprint)
        return (asset, info)
    }

    static func fingerprint(of data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }

    /// The size and both ends of the file, which is quick and different for every recording.
    static func fingerprint(of url: URL) throws -> String {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let size = try file.seekToEnd()
        let part = UInt64(1 << 20)
        var hash = SHA256()
        hash.update(data: Data("\(size)".utf8))
        try file.seek(toOffset: 0)
        hash.update(data: try file.read(upToCount: Int(part)) ?? Data())
        if size > part {
            try file.seek(toOffset: size - part)
            hash.update(data: try file.read(upToCount: Int(part)) ?? Data())
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
