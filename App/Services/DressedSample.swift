#if DEBUG
import AVFoundation
import TrimCore
import TrimMedia
import UIKit

/// The sample with a photo, a sound and a second hook already in it, so the screen tests don't have to film or find files.
enum DressedSample {
    @MainActor static func make(in storage: Storage) async throws -> ProjectDocument? {
        guard var project = Sample.project(), let clip = Sample.clip, let filmed = project.material.assets.first,
              let face = UIImage(named: "TrimPipFace")?.pngData(), let start = project.timeline.clips.first else { return nil }
        try face.write(to: storage.originals.appending(path: "test-photo.png"))
        let point = SourcePoint(asset: start.assetID, time: start.source.start)
        let photo = Insert(id: "test-photo", file: Insert.File(name: "test-photo.png", duration: nil), at: point, length: .seconds(6), onTop: OnTop())
        let text = TextOverlay(id: "test-text", text: "50% off today", at: point, length: .seconds(6))

        let beep = FileManager.default.temporaryDirectory.appending(path: "beep.wav")
        try tone(at: beep, seconds: 7)
        let music = try await SoundImporter.keep(beep, in: storage.originals)
        let sounds = [AddedSound(id: "test-music", title: "Music", kind: .file, file: music, length: music.duration ?? .seconds(6)),
                      AddedSound(id: "test-voice", title: "Voiceover", kind: .voiceover, file: music, at: point, length: .seconds(3))]
        try project.apply([.setInsert(photo), .setText(text)] + sounds.map(EditOperation.setAddedSound), summary: "Dressed for a test")

        // The same footage under another name stands in for a newly filmed line.
        let copy = storage.originals.appending(path: "test-hook.mp4")
        if !FileManager.default.fileExists(atPath: copy.path) { try FileManager.default.copyItem(at: clip, to: copy) }
        let asset = SourceAsset(id: "test-hook", fileName: copy.lastPathComponent, duration: filmed.duration, hasAudio: filmed.hasAudio, origin: .pickup)
        let words = ["Your", "coffee", "is", "costing", "you", "a", "holiday."].enumerated().map { index, text in
            Word(id: WordID("test-hook-\(index)"), text: text, range: MediaRange(start: .milliseconds(Int64(12_000 + index * 350)), end: .milliseconds(Int64(12_300 + index * 350))))
        }
        try project.addHook(asset, segments: [SourceSegment(id: "test-hook-line", assetID: asset.id, range: MediaRange(start: .milliseconds(11_900), end: .milliseconds(14_500)),
                                                            kind: .speech, title: "Your coffee is costing you a holiday", words: words)])
        return project
    }

    private static func tone(at url: URL, seconds: Double) throws {
        let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        let count = AVAudioFrameCount(seconds * 44_100)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count), let samples = buffer.floatChannelData?[0] else { return }
        buffer.frameLength = count
        for index in 0..<Int(count) {
            let time = Double(index) / 44_100
            samples[index] = Float(0.25 * sin(time * 440 * 2 * .pi) * (0.55 + 0.45 * sin(time * 5)))
        }
        try file.write(from: buffer)
    }
}
#endif
