import AVFoundation
import SwiftUI
import TrimCore
import TrimMedia

/// One visit to the camera: what it is doing, the takes filmed so far and where the script is.
@MainActor @Observable
final class CameraModel {
    enum Phase: Equatable { case starting, ready, counting(Int), filming(since: Date), busy, blocked(CameraError) }

    struct Take: Identifiable, Equatable {
        let url: URL
        let duration: MediaTime
        let shape: OutputShape
        let marks: [MediaTime]
        var id: URL { url }
        var range: MediaRange { MediaRange(start: .zero, end: duration) }
    }

    /// The line a pickup is for. Nil for a whole video.
    let pickupLine: String?
    /// Filming only another first line, for a video that already exists or was just filmed.
    private(set) var isHook: Bool
    /// Cue asks once the takes are in. Saying no is as easy as closing the question.
    var isOfferingHook = false
    private(set) var isRehearsing: Bool
    private(set) var phase = Phase.starting
    /// A retake never replaces an earlier take.
    private(set) var takes: [Take] = []
    private(set) var chosen: Set<URL> = []
    private(set) var marks: [MediaTime] = []
    private(set) var follower: ScriptFollower
    /// True only while the phone is really listening for the script.
    private(set) var isFollowing = false
    /// Why the script can't follow the voice here. Nil while nothing stands in the way.
    private var cantFollow: String?
    private(set) var position = AVCaptureDevice.Position.front
    var isScriptPaused = false
    var isReviewing = false
    var notice: String?

    @ObservationIgnored private lazy var recorder = CameraRecorder { [weak self] event in
        Task { @MainActor [weak self] in await self?.handle(event) }
    }
    @ObservationIgnored private var listener: LiveListener?
    /// Only for rehearsing. While filming, the camera passes its own sound on.
    @ObservationIgnored private lazy var microphone = Microphone()
    @ObservationIgnored private var waiting: Task<Void, Never>?
    /// Runs out when nothing new is said for a moment.
    @ObservationIgnored private var silence: Task<Void, Never>?
    @ObservationIgnored private var heard = ""
    private let preferences: Preferences
    private let locale: Locale
    private let storage: Storage

    init(purpose: AppModel.Camera, script: String?, locale: Locale, preferences: Preferences, storage: Storage) {
        self.locale = locale
        self.preferences = preferences
        self.storage = storage
        isRehearsing = purpose == .rehearsal
        if case .pickup(_, let line) = purpose { pickupLine = line } else { pickupLine = nil }
        let isHook = if case .hook = purpose { true } else { false }
        self.isHook = isHook
        follower = ScriptFollower(script: pickupLine ?? (isHook ? nil : script) ?? "")
    }

    var session: AVCaptureSession { recorder.session }
    var hasScript: Bool { !follower.lines.isEmpty }
    var isFilming: Bool { if case .filming = phase { true } else { false } }
    var isBusy: Bool { phase == .starting || phase == .busy }

    // MARK: The camera

    /// Asks for the camera and microphone only now, when the creator opened them. A rehearsal never needs the camera.
    func open() async {
        guard !isRehearsing else { return phase = .ready }
        phase = .starting
        #if DEBUG
        if Self.pretends { return phase = .ready }
        #endif
        do {
            guard CameraRecorder.hasCamera else { throw CameraError.noCamera }
            try await CameraRecorder.requestPermission()
            try await recorder.open(position, mirrored: preferences.mirrorsFrontCamera)
            CutPlayer.isMicrophoneInUse = true
            phase = .ready
            await prepareListening()
        } catch {
            phase = .blocked(error as? CameraError ?? .failed(""))
        }
    }

    func close() {
        waiting?.cancel()
        if isRehearsing, isFollowing { microphone.stop() }
        stopListening()
        if isRehearsing { phase = .ready } else { recorder.close() }
        CutPlayer.isMicrophoneInUse = false
        Feedback.isSilenced = false
    }

    func switchLens() async {
        guard phase == .ready else { return }
        let next: AVCaptureDevice.Position = position == .front ? .back : .front
        do {
            try await recorder.open(next, mirrored: preferences.mirrorsFrontCamera)
            position = next
            Feedback.send(.choice)
        } catch { notice = "That camera isn’t available." }
    }

    private func handle(_ event: CameraRecorder.Event) async {
        switch event {
        case .interrupted(let url):
            guard isFilming else { return }
            await finish(url, because: "Filming stopped because something else needed the camera. What you filmed is kept.")
        case .stoppedForSpace(let url):
            await finish(url, because: "Your iPhone is nearly full, so filming stopped. What you filmed is kept.")
        case .resumed:
            if !isFilming, takes.isEmpty { notice = nil }
        }
    }

    // MARK: Filming

    func pressRecord() async {
        switch phase {
        case .ready: start()
        case .counting:
            waiting?.cancel()
            phase = .ready
        case .filming: isRehearsing ? endRehearsal() : await stop()
        default: break
        }
    }

    private func start() {
        notice = nil
        guard preferences.hasCountdown else { return begin() }
        waiting = Task {
            for number in [3, 2, 1] {
                phase = .counting(number)
                AccessibilityNotification.Announcement("\(number)").post()
                try? await Task.sleep(for: .seconds(1))
                if Task.isCancelled { return }
            }
            begin()
        }
    }

    private func begin() {
        (marks, isScriptPaused) = ([], false)
        if hasScript { follower.move(toLine: 0) }
        if isRehearsing {
            phase = .busy
            Task {
                await followRehearsal()
                // It may have been closed while iOS asked for the microphone.
                guard phase == .busy else { return }
                phase = .filming(since: Date())
                notice = cantFollow
                if !isFollowing { scroll() }
            }
            return
        }
        phase = .busy
        #if DEBUG
        if Self.pretends { return pretend() }
        #endif
        Task {
            // Nothing may buzz into the microphone from here on.
            Feedback.isSilenced = true
            do {
                let name = "take-\(Int(Date().timeIntervalSince1970))"
                try await recorder.startRecording(to: storage.recordings.appending(path: "\(name).mov"))
                phase = .filming(since: Date())
                if let listener, preferences.followsVoice {
                    listener.start()
                    isFollowing = true
                }
            } catch {
                Feedback.isSilenced = false
                phase = .ready
                notice = error as? CameraError == .noSpace ? "Your iPhone is out of storage. Free some space to film." : "The camera isn’t ready yet. Try again."
            }
        }
    }

    #if DEBUG
    /// Simulators have no camera. Screen tests get a few seconds of the sample each time they press record.
    private static var pretends: Bool { UserDefaults.standard.bool(forKey: "TrimPretendCamera") }
    private static var pretended = 0

    private func pretend() {
        Task {
            guard let clip = Sample.clip, let session = AVAssetExportSession(asset: AVURLAsset(url: clip), presetName: AVAssetExportPresetPassthrough) else { return }
            Self.pretended += 1
            let file = storage.recordings.appending(path: "pretend-\(Self.pretended)-\(Int(Date().timeIntervalSince1970)).mov")
            (session.outputURL, session.outputFileType) = (file, .mov)
            session.timeRange = CMTimeRange(start: CMTime(value: CMTimeValue(Self.pretended - 1) * 4, timescale: 1), duration: CMTime(value: Self.pretended == 1 ? 9 : 3, timescale: 1))
            await session.export()
            await finish(file)
        }
    }
    #endif

    private func stop() async {
        phase = .busy
        await finish(await recorder.stopRecording())
    }

    private func finish(_ url: URL?, because reason: String? = nil) async {
        phase = .busy
        listener?.stop()
        isFollowing = false
        Feedback.isSilenced = false
        notice = reason
        defer { phase = .ready }
        guard let url, let info = try? await ClipImporter.inspect(url) else {
            notice = reason ?? "That was too short to keep. Try again."
            return
        }
        takes.append(Take(url: url, duration: info.duration, shape: info.naturalShape, marks: marks))
        chosen = [url]
        preferences.hasSeenRetakeTip = true
        isReviewing = true
    }

    /// Remembers this instant, so the first cut keeps it even if nobody is talking.
    func keepThis() {
        guard case .filming(let start) = phase else { return }
        marks.append(MediaTime(rounding: Date().timeIntervalSince(start)))
    }

    // MARK: Takes

    func choose(_ take: Take) {
        if pickupLine != nil {
            chosen = [take.id]
        } else if !chosen.insert(take.id).inserted, chosen.count > 1 {
            chosen.remove(take.id)
        }
    }

    var chosenTakes: [Take] { takes.filter { chosen.contains($0.id) } }

    /// The take has been copied into a project, so this copy can go.
    func used(_ take: Take) {
        takes.removeAll { $0.id == take.id }
        chosen.remove(take.id)
        try? FileManager.default.removeItem(at: take.url)
    }

    /// The video is in. Now only its first line again, said differently. The takes that weren't used stay in Storage.
    func filmHook() {
        stopListening()
        (isHook, isOfferingHook, isReviewing) = (true, false, false)
        (takes, chosen, notice) = ([], [], nil)
        follower = ScriptFollower(script: "")
    }

    // MARK: Script

    func setScript(_ script: String?) {
        follower = ScriptFollower(script: script ?? "")
        if !isRehearsing, phase == .ready { Task { await prepareListening() } }
    }

    func step(_ change: Int) {
        guard follower.lines.indices.contains(follower.currentLine + change) else { return }
        follower.move(toLine: follower.currentLine + change)
        if isRehearsing, isFilming, !isFollowing { scroll() }
    }

    /// Following the voice is a bonus. Filming works the same when it isn't available.
    private func prepareListening() async {
        guard hasScript, preferences.followsVoice else { return }
        if listener == nil {
            guard LiveListener.isSupported(locale) else { return cantFollow = "Your iPhone can’t follow this language. Use the arrows to move your script." }
            guard await SpeechPermission.request() else { return cantFollow = "To follow your voice, allow speech recognition for TrimAI in Settings." }
            listener = LiveListener(locale: locale) { [weak self] heard in
                Task { @MainActor [weak self] in self?.hear(heard) }
            }
        }
        cantFollow = nil
        listener?.expect(follower.expectedWords)
        if !isRehearsing { recorder.listen(with: listener) }
    }

    /// What the switch on the script shows.
    var followsVoice: Bool { preferences.followsVoice && cantFollow == nil }

    /// Works before filming and in the middle of a take. Without it, the arrows move the script, and a rehearsal scrolls by itself.
    func follow(_ isOn: Bool) async {
        preferences.followsVoice = isOn
        notice = nil
        guard isOn else {
            if isFollowing {
                if isRehearsing {
                    microphone.stop()
                    CutPlayer.isMicrophoneInUse = false
                }
                listener?.stop()
                isFollowing = false
            }
            if isRehearsing, isFilming { scroll() }
            return
        }
        cantFollow = nil
        if isRehearsing {
            guard isFilming else { return }
            waiting?.cancel()
            await followRehearsal()
            if isFilming, !isFollowing { scroll() }
        } else {
            await prepareListening()
            if isFilming, !isFollowing, let listener {
                listener.start()
                isFollowing = true
            }
        }
        notice = cantFollow
    }

    /// Listens with the camera off. Nothing is recorded.
    private func followRehearsal() async {
        guard hasScript, preferences.followsVoice, !isFollowing else { return }
        guard await AVCaptureDevice.requestAccess(for: .audio) else { return cantFollow = "To follow your voice, allow the microphone for TrimAI in Settings." }
        await prepareListening()
        guard isRehearsing, isFilming || phase == .busy, preferences.followsVoice, let listener else { return }
        do {
            CutPlayer.isMicrophoneInUse = true
            try microphone.start(listener)
            isFollowing = true
        } catch {
            CutPlayer.isMicrophoneInUse = false
            cantFollow = "The microphone isn’t available right now, so the script scrolls by itself."
        }
    }

    private func stopListening() {
        listener?.stop()
        listener = nil
        isFollowing = false
    }

    private func hear(_ text: String) {
        guard isFilming, !isScriptPaused else { return }
        follower.hear(text)
        // The same words can arrive several times. Only new ones mean somebody is still talking.
        if text != heard {
            heard = text
            silence?.cancel()
            silence = Task {
                try? await Task.sleep(for: .milliseconds(550))
                if !Task.isCancelled, isFilming, !isScriptPaused { follower.pause() }
            }
        }
        guard isRehearsing, follower.isAtEnd else { return }
        waiting?.cancel()
        waiting = Task {
            try? await Task.sleep(for: .seconds(1))
            if !Task.isCancelled, isFilming { endRehearsal() }
        }
    }

    // MARK: Rehearsing

    /// When nobody is listening, the script moves at an easy reading pace.
    private func scroll() {
        waiting?.cancel()
        guard hasScript else { return }
        waiting = Task {
            while !Task.isCancelled {
                let words = follower.lines[follower.currentLine].split(separator: " ").count
                try? await Task.sleep(for: .seconds(max(1.6, Double(words) / 2.5 + 0.7)))
                if Task.isCancelled { return }
                if isScriptPaused { continue }
                guard follower.lines.indices.contains(follower.currentLine + 1) else { return endRehearsal() }
                follower.move(toLine: follower.currentLine + 1)
            }
        }
    }

    private func endRehearsal() {
        waiting?.cancel()
        if isFollowing {
            microphone.stop()
            listener?.stop()
            isFollowing = false
            CutPlayer.isMicrophoneInUse = false
        }
        phase = .ready
        isReviewing = true
    }

    func rehearseAgain() {
        follower.move(toLine: 0)
        isReviewing = false
    }

    func filmForReal() async {
        isReviewing = false
        isRehearsing = false
        follower.move(toLine: 0)
        await open()
    }
}
