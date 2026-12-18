import AVFoundation
import Speech

/// Follows speech as it happens, on the phone only. It listens to copies of the sound, so a problem here can never
/// touch the recording.
public final class LiveListener: @unchecked Sendable {
    private let recogniser: SFSpeechRecognizer
    private let onText: @Sendable (String) -> Void
    private let lock = NSLock()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var session = 0
    private var isOn = false

    /// Nil when this phone can't listen in this language without sending the sound away.
    public init?(locale: Locale, onText: @escaping @Sendable (String) -> Void) {
        guard let recogniser = SFSpeechRecognizer(locale: locale), recogniser.supportsOnDeviceRecognition else { return nil }
        self.recogniser = recogniser
        self.onText = onText
    }

    public static func isSupported(_ locale: Locale) -> Bool {
        SFSpeechRecognizer(locale: locale)?.supportsOnDeviceRecognition ?? false
    }

    /// The languages this phone can transcribe by itself.
    public static func languages() -> [Locale] {
        SFSpeechRecognizer.supportedLocales().filter(isSupported).sorted { $0.identifier < $1.identifier }
    }

    public func start() {
        lock.withLock { isOn = true }
        listen()
    }

    public func stop() {
        let ending = lock.withLock { () -> (SFSpeechAudioBufferRecognitionRequest?, SFSpeechRecognitionTask?) in
            isOn = false
            session += 1
            defer { (request, task) = (nil, nil) }
            return (request, task)
        }
        ending.0?.endAudio()
        ending.1?.cancel()
    }

    public func append(_ buffer: CMSampleBuffer) { lock.withLock { request }?.appendAudioSampleBuffer(buffer) }
    public func append(_ buffer: AVAudioPCMBuffer) { lock.withLock { request }?.append(buffer) }

    private func listen() {
        let next = SFSpeechAudioBufferRecognitionRequest()
        next.requiresOnDeviceRecognition = true
        next.shouldReportPartialResults = true
        next.taskHint = .dictation
        let current = lock.withLock { () -> Int? in
            guard isOn else { return nil }
            session += 1
            request = next
            return session
        }
        guard let current else { return }
        let task = recogniser.recognitionTask(with: next) { [weak self] result, error in
            guard let self, self.lock.withLock({ self.session == current }) else { return }
            if let result { self.onText(result.bestTranscription.formattedString) }
            // A long silence can end a session. Listening carries on with a new one.
            if error != nil || result?.isFinal == true {
                DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) { [weak self] in
                    guard let self, self.lock.withLock({ self.session == current && self.isOn }) else { return }
                    self.listen()
                }
            }
        }
        lock.withLock { if session == current { self.task = task } }
    }
}
