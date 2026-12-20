import AVFoundation
import SwiftUI
import TrimCore
import TrimMedia

/// Records the creator's voice while their video plays without sound.
@MainActor @Observable
final class Voiceover {
    enum Phase: Equatable { case ready, starting, recording, finishing, refused, failed }

    private(set) var phase = Phase.ready
    @ObservationIgnored private var recorder: AVAudioRecorder?
    private var file: URL?
    /// Something was recorded that isn't in the project yet.
    var hasUnsaved: Bool { file != nil }
    private(set) var isHalted = false
    /// How far the recording already was when the picture began to move. That part is left out, so the voice matches what was on screen.
    @ObservationIgnored private var lead: Double?
    private(set) var start = 0.0

    func record(over player: CutPlayer, from start: Double) async {
        guard phase != .recording, phase != .starting, phase != .finishing else { return }
        forget()
        phase = .starting
        let isAllowed = await AVAudioApplication.requestRecordPermission()
        // The page may have been closed while the iPhone was asking. Nothing may record after that.
        guard phase == .starting else { return }
        guard isAllowed else { return phase = .refused }
        let file = FileManager.default.temporaryDirectory.appending(path: "voiceover-\(UUID().uuidString).m4a")
        do {
            CutPlayer.isMicrophoneInUse = true
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .spokenAudio, options: [.defaultToSpeaker, .allowBluetooth])
            try session.setActive(true)
            let recorder = try AVAudioRecorder(url: file, settings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 128_000,
            ])
            guard recorder.record() else { throw CocoaError(.fileWriteUnknown) }
            (self.recorder, self.file, self.start, lead) = (recorder, file, start, nil)
            Feedback.isSilenced = true
            phase = .recording
            player.seek(to: start)
            player.play()
        } catch {
            end()
            phase = .failed
        }
    }

    /// Called as the picture moves.
    func pictureMoved(to time: Double) {
        guard phase == .recording, lead == nil, let recorder, time > start + 0.02 else { return }
        lead = max(0, recorder.currentTime - (time - start))
    }

    /// The microphone was taken away. What was said until then is still good.
    func halt() {
        guard phase == .recording else { return }
        recorder?.stop()
        isHalted = true
    }

    func stop() {
        guard phase == .recording else { return }
        recorder?.stop()
        end()
        phase = .finishing
    }

    /// Copies the recording into the app, and says where in it the voice starts. The recording itself stays until `cancel`, so a full
    /// iPhone never costs anyone their take.
    func keep(in folder: URL) async throws -> (file: Insert.File, from: MediaTime) {
        guard let file else { throw ImportError.missing }
        phase = .finishing
        defer { phase = .ready }
        do {
            let kept = try await SoundImporter.keep(file, in: folder)
            let from = MediaTime.milliseconds(Int64((lead ?? 0) * 1000))
            guard let length = kept.duration, length - from >= .milliseconds(300) else { throw ImportError.tooShort }
            return (kept, from)
        } catch ImportError.tooShort {
            forget()
            throw ImportError.tooShort
        }
    }

    func cancel() {
        recorder?.stop()
        forget()
        if recorder != nil { end() }
        phase = .ready
    }

    private func forget() {
        if let file { try? FileManager.default.removeItem(at: file) }
        (file, isHalted) = (nil, false)
    }

    private func end() {
        recorder = nil
        CutPlayer.isMicrophoneInUse = false
        Feedback.isSilenced = false
        try? AVAudioSession.sharedInstance().setCategory(.playback)
    }
}
