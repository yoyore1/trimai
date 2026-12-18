import AVFoundation
import Speech
import TrimCore

public enum ListeningError: Error, Equatable, Sendable {
    /// The creator said no to speech recognition.
    case notAllowed
    /// This phone can't transcribe this language without sending the sound away, so it doesn't.
    case languageUnavailable
    case failed
}

/// Turns a plain recording into timed words, measured from its start.
public protocol Listening: Sendable {
    func words(in recording: URL, locale: Locale) async throws -> [HeardWord]
}

/// Uses the best speech recognition the phone has. Sound never leaves the device.
public struct DeviceListener: Listening {
    public init() {}

    public func words(in recording: URL, locale: Locale) async throws -> [HeardWord] {
        if #available(iOS 26, macOS 26, *), let words = try await NewerListener().words(in: recording, locale: locale) {
            return words
        }
        return try await OlderListener().words(in: recording, locale: locale)
    }
}

/// Apple's newer recogniser, which is built for long recordings.
@available(iOS 26, macOS 26, *)
private struct NewerListener {
    /// Nil when this phone or language doesn't support it.
    func words(in recording: URL, locale: Locale) async throws -> [HeardWord]? {
        guard SpeechTranscriber.isAvailable, let supported = await SpeechTranscriber.supportedLocale(equivalentTo: locale) else { return nil }
        let transcriber = SpeechTranscriber(locale: supported, transcriptionOptions: [], reportingOptions: [],
                                            attributeOptions: [.audioTimeRange, .transcriptionConfidence])
        if let download = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            try await download.downloadAndInstall()
        }
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        let collecting = Task {
            var words: [HeardWord] = []
            for try await result in transcriber.results where result.isFinal { words += Self.words(in: result.text) }
            return words
        }
        do {
            if let end = try await analyzer.analyzeSequence(from: AVAudioFile(forReading: recording)) {
                try await analyzer.finalizeAndFinish(through: end)
            } else {
                await analyzer.cancelAndFinishNow()
            }
            return try await collecting.value
        } catch {
            collecting.cancel()
            throw error
        }
    }

    /// A stretch of text can hold several words with one time range, so they share it by length.
    static func words(in text: AttributedString) -> [HeardWord] {
        text.runs.flatMap { run -> [HeardWord] in
            guard let range = run.audioTimeRange, range.duration.isNumeric else { return [] }
            let parts = String(text[run.range].characters).split(whereSeparator: \.isWhitespace).map(String.init)
            return WordTiming.share(parts, start: range.start.seconds, end: range.end.seconds, confidence: run.transcriptionConfidence)
        }
    }
}

enum WordTiming {
    static func share(_ parts: [String], start: Double, end: Double, confidence: Double?) -> [HeardWord] {
        let total = Double(parts.reduce(0) { $0 + $1.count })
        guard total > 0 else { return [] }
        var cursor = start
        return parts.map { part in
            let next = cursor + (end - start) * Double(part.count) / total
            defer { cursor = next }
            return HeardWord(text: part, range: MediaRange(start: MediaTime(rounding: cursor), end: MediaTime(rounding: next)),
                             confidence: confidence)
        }
    }
}

/// The recogniser every supported iPhone has. Short recordings suit it best, so callers pass it one stretch at a time.
private struct OlderListener {
    func words(in recording: URL, locale: Locale) async throws -> [HeardWord] {
        guard await SpeechPermission.request() else { throw ListeningError.notAllowed }
        guard let recogniser = SFSpeechRecognizer(locale: locale), recogniser.isAvailable, recogniser.supportsOnDeviceRecognition
        else { throw ListeningError.languageUnavailable }
        let request = SFSpeechURLRecognitionRequest(url: recording)
        request.requiresOnDeviceRecognition = true
        request.addsPunctuation = true
        request.taskHint = .dictation
        let session = Session()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                session.start(recogniser, request, continuation)
            }
        } onCancel: { session.cancel() }
    }

    /// After a pause the recogniser can start its transcript again, so each stretch is collected as it goes by.
    private final class Session: @unchecked Sendable {
        private let lock = NSLock()
        private var finished: [HeardWord] = []
        private var current: [HeardWord] = []
        private var continuation: CheckedContinuation<[HeardWord], Error>?
        private var task: SFSpeechRecognitionTask?

        func start(_ recogniser: SFSpeechRecognizer, _ request: SFSpeechRecognitionRequest,
                   _ continuation: CheckedContinuation<[HeardWord], Error>) {
            lock.withLock { self.continuation = continuation }
            let task = recogniser.recognitionTask(with: request) { [self] result, error in
                if let result { collect(result.bestTranscription.segments) }
                if result?.isFinal == true { finish(nil) } else if let error { finish(error) }
            }
            lock.withLock { self.task = task }
        }

        func cancel() {
            lock.withLock { task }?.cancel()
            finish(CancellationError())
        }

        private func collect(_ segments: [SFTranscriptionSegment]) {
            let words = segments.map { segment in
                HeardWord(text: segment.substring, range: MediaRange(start: MediaTime(rounding: segment.timestamp),
                                                                     end: MediaTime(rounding: segment.timestamp + max(segment.duration, 0.02))),
                          confidence: segment.confidence > 0 ? Double(segment.confidence) : nil)
            }
            lock.withLock {
                guard let first = words.first else { return }
                if let last = current.last, first.range.start >= last.range.start { finished += current }
                current = words
            }
        }

        private func finish(_ error: Error?) {
            let (continuation, words) = lock.withLock { () -> (CheckedContinuation<[HeardWord], Error>?, [HeardWord]) in
                defer { self.continuation = nil }
                return (self.continuation, finished + current)
            }
            if error is CancellationError {
                continuation?.resume(throwing: CancellationError())
            } else if let error = error as NSError?, words.isEmpty, !Self.meansNobodySpoke(error) {
                continuation?.resume(throwing: ListeningError.failed)
            } else {
                continuation?.resume(returning: words)
            }
        }

        private static func meansNobodySpoke(_ error: NSError) -> Bool {
            error.domain == "kAFAssistantErrorDomain" && (error.code == 1110 || error.code == 203)
        }
    }
}

public enum SpeechPermission {
    public static func request() async -> Bool {
        await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0 == .authorized) }
        }
    }
}
