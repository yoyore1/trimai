import AVFoundation
import TrimCore

public enum SoundReader {
    static let rate = 16_000.0
    static let step = MediaTime.milliseconds(20)

    /// How loud the clip is every 20 milliseconds. Nil when it has no sound.
    public static func loudness(of url: URL) async throws -> LoudnessTrack? {
        let window = Int(rate * step.seconds)
        var energy: [Float] = []
        var counts: [Int] = []
        let found = try await read(url) { samples, first in
            for (offset, sample) in samples.enumerated() {
                let index = (first + offset) / window
                guard first + offset >= 0 else { continue }
                if index >= energy.count {
                    energy.append(contentsOf: repeatElement(0, count: index - energy.count + 1))
                    counts.append(contentsOf: repeatElement(0, count: index - counts.count + 1))
                }
                energy[index] += sample * sample
                counts[index] += 1
            }
        }
        guard found, !energy.isEmpty else { return nil }
        let decibels = zip(energy, counts).map { sum, count -> Float in
            count == 0 ? -100 : max(-100, 10 * log10(sum / Float(count) + 1e-10))
        }
        return LoudnessTrack(step: step, decibels: decibels)
    }

    /// Writes part of the sound as a plain recording, which is what speech recognition reads best.
    static func extract(_ url: URL, range: MediaRange, to output: URL) async throws {
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 1, interleaved: false)!
        let file = try AVAudioFile(forWriting: output, settings: format.settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        _ = try await read(url, range: range) { samples, _ in
            guard !samples.isEmpty, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
                  let channel = buffer.floatChannelData else { return }
            buffer.frameLength = AVAudioFrameCount(samples.count)
            channel[0].update(from: samples.baseAddress!, count: samples.count)
            try file.write(from: buffer)
        }
    }

    /// Streams the sound as mono, 16 kHz unless told otherwise, with the position of each batch's first sample. Returns false without sound.
    static func read(_ url: URL, range: MediaRange? = nil, rate: Double = rate,
                     _ body: (UnsafeBufferPointer<Float>, Int) throws -> Void) async throws -> Bool {
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else { return false }
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ])
        output.alwaysCopiesSampleData = false
        reader.add(output)
        if let range { reader.timeRange = CMTimeRange(range) }
        guard reader.startReading() else { throw ImportError.unreadable }
        let pieces = BufferWait(output)
        while let buffer = await pieces.next() {
            try Task.checkCancellation()
            guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
            let first = Int((CMSampleBufferGetPresentationTimeStamp(buffer).seconds * rate).rounded())
            let bytes = try block.dataBytes()
            try bytes.withUnsafeBytes { try body($0.bindMemory(to: Float.self), first) }
        }
        if reader.status == .failed { throw ImportError.unreadable }
        return true
    }
}
