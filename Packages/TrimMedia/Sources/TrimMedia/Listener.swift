import AVFoundation
import Speech
import TrimCore

// Apple's newer recognisers came with the iOS 26 toolkit, which Xcode 26 brought. Built with an older Xcode they
// aren't there to call, so the app leaves them out and uses the recogniser every supported iPhone already has.
// Swift 6.2 is that Xcode's compiler.

public enum ListeningError: Error, Equatable, Sendable {
    /// The creator said no to speech recognition.
    case notAllowed
    /// This phone can't transcribe this language without sending the sound away, so it doesn't.
    case languageUnavailable
    /// The phone has to fetch its speech files from Apple first, and couldn't.
    case needsDownload
    case failed
}

/// Turns a plain recording into timed words, measured from its start.
public protocol Listening: Sendable {
    /// Fetches what the phone still needs to read this language. Calls back first if that takes a download.
    func prepare(for locale: Locale, onDownload: @Sendable () async -> Void) async
    func words(in recording: URL, locale: Locale) async throws -> [HeardWord]
}

extension Listening {
    public func prepare(for locale: Locale, onDownload: @Sendable () async -> Void) async {}
}

/// Uses the best speech recognition the phone has. Sound never leaves the device.
public struct DeviceListener: Listening {
    /// Answers nil when this phone or language doesn't have it.
    private let newer: @Sendable (URL, Locale) async throws -> [HeardWord]?
    private let older: @Sendable (URL, Locale) async throws -> [HeardWord]

    public init() {
        self.init(newer: { recording, locale in
            #if compiler(>=6.2)
            guard #available(iOS 26, macOS 26, *) else { return nil }
            return try await NewerListener().words(in: recording, locale: locale)
            #else
            return nil
            #endif
        }, older: { recording, locale in try await OlderListener().words(in: recording, locale: locale) })
    }

    init(newer: @escaping @Sendable (URL, Locale) async throws -> [HeardWord]?,
         older: @escaping @Sendable (URL, Locale) async throws -> [HeardWord]) {
        (self.newer, self.older) = (newer, older)
    }

    public func prepare(for locale: Locale, onDownload: @Sendable () async -> Void) async {
        #if compiler(>=6.2)
        if #available(iOS 26, macOS 26, *) { await NewerListener().prepare(for: locale, onDownload: onDownload) }
        #endif
    }

    public func words(in recording: URL, locale: Locale) async throws -> [HeardWord] {
        var problem: Error?
        do {
            if let words = try await newer(recording, locale) { return words }
        } catch {
            try Task.checkCancellation()
            problem = error
        }
        // Without a connection the newer one may be missing its files, while the older one already has its own.
        do {
            return try await older(recording, locale)
        } catch ListeningError.languageUnavailable {
            throw problem ?? ListeningError.languageUnavailable
        }
    }

    /// The languages this phone can read by itself, or could after a download from Apple.
    public static func languages() async -> [Locale] {
        var found = SFSpeechRecognizer.supportedLocales().filter { SFSpeechRecognizer(locale: $0)?.supportsOnDeviceRecognition ?? false }
        #if compiler(>=6.2)
        if #available(iOS 26, macOS 26, *) {
            if SpeechTranscriber.isAvailable { found.formUnion(await SpeechTranscriber.supportedLocales) }
            found.formUnion(await DictationTranscriber.supportedLocales)
        }
        #endif
        var seen: Set<String> = []
        return found.filter { seen.insert($0.identifier(.bcp47)).inserted }.sorted { $0.identifier < $1.identifier }
    }

    public static func canRead(_ locale: Locale) async -> Bool { LanguageMatch.best(for: locale, in: await languages()) != nil }
}

/// Phones are often set to a language in a country without its own version of it, such as English in Norway.
enum LanguageMatch {
    /// The same language and country, or else that language's most common version.
    static func best(for locale: Locale, in available: [Locale]) -> Locale? {
        guard let code = locale.language.languageCode else { return nil }
        let same = available.filter { $0.language.languageCode == code }
        let usual = Locale.Language(identifier: Locale.Language(languageCode: code).maximalIdentifier).region
        return same.first { $0.region == locale.region } ?? same.first { $0.region == usual } ?? same.first
    }

    static func recogniser(for locale: Locale) -> SFSpeechRecognizer? {
        best(for: locale, in: Array(SFSpeechRecognizer.supportedLocales())).flatMap(SFSpeechRecognizer.init(locale:))
    }
}

#if compiler(>=6.2)
/// Apple's newer recognisers, which are built for long recordings.
@available(iOS 26, macOS 26, *)
struct NewerListener {
    /// The first is the better one. The second works on older phones too.
    private enum Recogniser: Sendable {
        case speech(SpeechTranscriber), dictation(DictationTranscriber)

        var module: any SpeechModule {
            switch self {
            case .speech(let transcriber): transcriber
            case .dictation(let transcriber): transcriber
            }
        }

        func words() async throws -> [HeardWord] {
            var words: [HeardWord] = []
            switch self {
            case .speech(let transcriber): for try await result in transcriber.results where result.isFinal { words += NewerListener.words(in: result.text) }
            case .dictation(let transcriber): for try await result in transcriber.results where result.isFinal { words += NewerListener.words(in: result.text) }
            }
            return words
        }
    }

    /// Nil when this phone or language has neither.
    private func recogniser(for locale: Locale) async -> Recogniser? {
        if SpeechTranscriber.isAvailable, let supported = LanguageMatch.best(for: locale, in: await SpeechTranscriber.supportedLocales) {
            return .speech(SpeechTranscriber(locale: supported, transcriptionOptions: [], reportingOptions: [],
                                             attributeOptions: [.audioTimeRange, .transcriptionConfidence]))
        }
        guard let supported = LanguageMatch.best(for: locale, in: await DictationTranscriber.supportedLocales) else { return nil }
        return .dictation(DictationTranscriber(locale: supported, contentHints: [], transcriptionOptions: [.punctuation], reportingOptions: [],
                                               attributeOptions: [.audioTimeRange, .transcriptionConfidence]))
    }

    /// Nil when everything is already on the phone.
    private func missingFiles(for module: any SpeechModule) async throws -> AssetInstallationRequest? {
        do {
            return try await AssetInventory.assetInstallationRequest(supporting: [module])
        } catch {
            // An app can only hold a few languages. Letting go of earlier ones makes room for this one.
            for locale in await AssetInventory.reservedLocales { _ = await AssetInventory.release(reservedLocale: locale) }
            return try await AssetInventory.assetInstallationRequest(supporting: [module])
        }
    }

    /// A problem here comes up again in `words`, which knows what to do instead.
    func prepare(for locale: Locale, onDownload: @Sendable () async -> Void) async {
        guard let recogniser = await recogniser(for: locale), let files = try? await missingFiles(for: recogniser.module) else { return }
        await onDownload()
        try? await files.downloadAndInstall()
    }

    func words(in recording: URL, locale: Locale) async throws -> [HeardWord]? {
        guard let recogniser = await recogniser(for: locale) else { return nil }
        do {
            if let files = try await missingFiles(for: recogniser.module) { try await files.downloadAndInstall() }
        } catch {
            try Task.checkCancellation()
            throw ListeningError.needsDownload
        }
        let analyzer = SpeechAnalyzer(modules: [recogniser.module])
        let collecting = Task { try await recogniser.words() }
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
#endif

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
        guard let recogniser = LanguageMatch.recogniser(for: locale), recogniser.isAvailable, recogniser.supportsOnDeviceRecognition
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
