import AVFoundation
import Speech

/// Follows speech as it happens, on the phone only. It listens to copies of the sound, so a problem here can never
/// touch the recording. On iOS 26 it uses Apple's newer recogniser, which keeps up with fast talk better, once its files are
/// on the phone. Otherwise it uses the one every iPhone has.
public final class LiveListener: @unchecked Sendable {
    private let recogniser: SFSpeechRecognizer
    private let locale: Locale
    private let onText: @Sendable (String) -> Void
    private let lock = NSLock()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    /// The newer recogniser, while it's listening.
    private var feed: (@Sendable (AVAudioPCMBuffer) -> Void)?
    private var finish: (@Sendable () -> Void)?
    private var session = 0
    private var isOn = false
    /// Words of the script, such as names, that the phone should be ready for.
    private var expected: [String] = []

    /// Nil when this phone can't listen in this language without sending the sound away.
    public init?(locale: Locale, onText: @escaping @Sendable (String) -> Void) {
        guard let recogniser = LanguageMatch.recogniser(for: locale), recogniser.supportsOnDeviceRecognition else { return nil }
        self.recogniser = recogniser
        self.locale = locale
        self.onText = onText
    }

    /// Used from the next start. Names the phone doesn't know are heard far more often when it's told to expect them.
    public func expect(_ words: [String]) { lock.withLock { expected = Array(words.prefix(100)) } }

    public static func isSupported(_ locale: Locale) -> Bool {
        LanguageMatch.recogniser(for: locale)?.supportsOnDeviceRecognition ?? false
    }

    public func start() {
        let (current, expected) = lock.withLock { () -> (Int, [String]) in
            isOn = true
            session += 1
            return (session, self.expected)
        }
        #if compiler(>=6.2)
        if #available(iOS 26, macOS 26, *) {
            Task { [self] in
                let newer = await NewerLive.start(locale: locale, expecting: expected, onText: { [weak self] text in
                    guard let self, self.lock.withLock({ self.session == current }) else { return }
                    self.onText(text)
                })
                let isCurrent = lock.withLock { () -> Bool in
                    guard session == current, isOn, let newer else { return false }
                    (feed, finish) = (newer.feed, newer.finish)
                    return true
                }
                if isCurrent { return }
                newer?.finish()
                listen()
            }
            return
        }
        #endif
        listen()
    }

    public func stop() {
        let ending = lock.withLock { () -> (SFSpeechAudioBufferRecognitionRequest?, SFSpeechRecognitionTask?, (@Sendable () -> Void)?) in
            isOn = false
            session += 1
            defer { (request, task, feed, finish) = (nil, nil, nil, nil) }
            return (request, task, finish)
        }
        ending.0?.endAudio()
        ending.1?.cancel()
        ending.2?()
    }

    public func append(_ buffer: CMSampleBuffer) {
        let (request, feed) = lock.withLock { () -> (SFSpeechAudioBufferRecognitionRequest?, (@Sendable (AVAudioPCMBuffer) -> Void)?) in (self.request, self.feed) }
        request?.appendAudioSampleBuffer(buffer)
        if let feed, let pcm = Self.pcm(buffer) { feed(pcm) }
    }

    public func append(_ buffer: AVAudioPCMBuffer) {
        let (request, feed) = lock.withLock { () -> (SFSpeechAudioBufferRecognitionRequest?, (@Sendable (AVAudioPCMBuffer) -> Void)?) in (self.request, self.feed) }
        request?.append(buffer)
        feed?(buffer)
    }

    private func listen() {
        let next = SFSpeechAudioBufferRecognitionRequest()
        next.requiresOnDeviceRecognition = true
        next.shouldReportPartialResults = true
        next.taskHint = .dictation
        let current = lock.withLock { () -> Int? in
            guard isOn else { return nil }
            next.contextualStrings = expected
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

    /// The camera hands over its sound in its own wrapping.
    static func pcm(_ sample: CMSampleBuffer) -> AVAudioPCMBuffer? {
        guard var description = sample.formatDescription?.audioStreamBasicDescription,
              let format = AVAudioFormat(streamDescription: &description) else { return nil }
        let frames = AVAudioFrameCount(sample.numSamples)
        guard frames > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else { return nil }
        buffer.frameLength = frames
        let status = CMSampleBufferCopyPCMDataIntoAudioBufferList(sample, at: 0, frameCount: Int32(frames), into: buffer.mutableAudioBufferList)
        return status == noErr ? buffer : nil
    }
}

/// Turns sound into the one kind a recogniser takes.
final class SoundConverter: @unchecked Sendable {
    private let target: AVAudioFormat
    private var converter: AVAudioConverter?
    private let lock = NSLock()

    init(to target: AVAudioFormat) { self.target = target }

    func convert(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard buffer.format != target else { return buffer }
        return lock.withLock { () -> AVAudioPCMBuffer? in
            if converter?.inputFormat != buffer.format { converter = AVAudioConverter(from: buffer.format, to: target) }
            guard let converter else { return nil }
            let capacity = AVAudioFrameCount((Double(buffer.frameLength) * target.sampleRate / buffer.format.sampleRate).rounded(.up)) + 16
            guard let converted = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return nil }
            var isGiven = false
            var error: NSError?
            converter.convert(to: converted, error: &error) { _, status in
                if isGiven {
                    status.pointee = .noDataNow
                    return nil
                }
                isGiven = true
                status.pointee = .haveData
                return buffer
            }
            return error == nil && converted.frameLength > 0 ? converted : nil
        }
    }
}

#if compiler(>=6.2)
/// Apple's newer recogniser, listening live. It sends quick guesses for the words still being said and settles them soon after.
@available(iOS 26, macOS 26, *)
private enum NewerLive {
    struct Running {
        let feed: @Sendable (AVAudioPCMBuffer) -> Void
        let finish: @Sendable () -> Void
    }

    /// Nil when this phone or language can't, or its files aren't on the phone yet. Cuts download them, so they usually are.
    static func start(locale: Locale, expecting: [String], onText: @escaping @Sendable (String) -> Void) async -> Running? {
        guard SpeechTranscriber.isAvailable, let supported = LanguageMatch.best(for: locale, in: await SpeechTranscriber.supportedLocales) else { return nil }
        let transcriber = SpeechTranscriber(locale: supported, transcriptionOptions: [], reportingOptions: [.volatileResults, .fastResults],
                                            attributeOptions: [])
        guard await AssetInventory.status(forModules: [transcriber]) == .installed,
              let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else { return nil }
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        if !expecting.isEmpty {
            let context = AnalysisContext()
            context.contextualStrings[.general] = expecting
            try? await analyzer.setContext(context)
        }
        let (input, continuation) = AsyncStream<AnalyzerInput>.makeStream(bufferingPolicy: .bufferingNewest(64))
        do {
            try await analyzer.start(inputSequence: input)
        } catch {
            return nil
        }
        let reading = Task {
            var settled = ""
            do {
                for try await result in transcriber.results {
                    let text = String(result.text.characters)
                    if result.isFinal {
                        settled += " " + text
                        onText(settled)
                    } else {
                        onText(settled + " " + text)
                    }
                }
            } catch {}
        }
        let converter = SoundConverter(to: format)
        return Running(
            feed: { buffer in
                if let converted = converter.convert(buffer) { continuation.yield(AnalyzerInput(buffer: converted)) }
            },
            finish: {
                continuation.finish()
                reading.cancel()
                Task { await analyzer.cancelAndFinishNow() }
            })
    }
}
#endif
