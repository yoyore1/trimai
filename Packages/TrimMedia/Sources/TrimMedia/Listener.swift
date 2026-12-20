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
            if let words = try await newer(recording, locale) {
                TestNotes.add("  Newer recogniser: \(words.count) words")
                return words
            }
        } catch {
            try Task.checkCancellation()
            TestNotes.add("  Newer recogniser failed (\(error)), so the older one is used")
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

    /// The one that will really be used for what somebody speaks.
    public static func match(for locale: Locale) async -> Locale? { LanguageMatch.best(for: locale, in: await languages()) }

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
        // It times a word to the next one, across any pause between them. Hearing one stretch of talking at a time keeps every word
        // where it was said. A recogniser can only be used once, so each stretch gets its own.
        return try await Stretches.words(in: recording, called: "Newer") { part, _, _ in
            guard let fresh = await self.recogniser(for: locale) else { throw ListeningError.failed }
            let words = try await Self.hear(part, with: fresh)
            return (words, "\(words.count) words")
        }
    }

    private static func hear(_ recording: URL, with recogniser: Recogniser) async throws -> [HeardWord] {
        let analyzer = SpeechAnalyzer(modules: [recogniser.module], options: .init(priority: .userInitiated, modelRetention: .lingering))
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
        HeardWord.sharing(parts, start: start, end: end, confidence: confidence)
    }
}

/// Hears a recording one stretch of talking at a time, so that no word can reach across a long pause.
enum Stretches {
    /// Hears one stretch: the recording of it, its length, and where there is sound in it. Answers with words timed from its start,
    /// and what to write down about them.
    typealias Hear = (URL, Double, [ClosedRange<Double>]) async throws -> (words: [HeardWord], note: String)

    static func words(in recording: URL, called name: String, hear: Hear) async throws -> [HeardWord] {
        guard let loudness = try await SoundReader.loudness(of: recording) else { return [] }
        let length = MediaTime(rounding: Double(loudness.decibels.count) * loudness.step.seconds)
        let found = SpeechSpans.find(in: loudness)
        let spans = found ?? SpeechSpans.pieces(of: length, loudness: loudness)
        let room = found == nil ? " (the room is too loud to find the pauses)" : ""
        TestNotes.add("  \(name) recogniser: \(clock(length.seconds)) s of sound, \(spans.count) stretches of talking\(room)")

        var words: [HeardWord] = []
        var (unheard, total) = (0.0, 0.0)
        for span in spans {
            try Task.checkCancellation()
            let part = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).caf")
            defer { try? FileManager.default.removeItem(at: part) }
            try await SoundReader.extract(recording, range: span, to: part)
            total += span.duration.seconds
            let place = "    \(clock(span.start.seconds))–\(clock(span.end.seconds))"
            do {
                let heard = try await hear(part, span.duration.seconds, loudness.talking(in: span))
                let placed = heard.words.map { word in
                    HeardWord(text: word.text, range: MediaRange(start: span.start + word.range.start, end: span.start + word.range.end),
                              confidence: word.confidence)
                }
                words += placed
                let said = placed.map { "\($0.text)@\(clock($0.range.start.seconds))–\(clock($0.range.end.seconds))" }.joined(separator: " ")
                TestNotes.add("\(place): \(heard.note) → \(said)")
            } catch ListeningError.failed {
                // One stretch that can't be read isn't a reason to give up on the rest.
                unheard += span.duration.seconds
                TestNotes.add("\(place): couldn't be read")
            }
        }
        try Task.checkCancellation()
        // When much of the talking couldn't be read, the words that were are no basis for a cut.
        if unheard > total * 0.25 { throw ListeningError.failed }
        return words
    }

    private static func clock(_ seconds: Double) -> String { String(format: "%.2f", seconds) }
}

/// The recogniser every supported iPhone has. It was made for dictating a sentence: while it listens it sends guesses whose
/// times mean nothing, after a pause it can forget what came before, and it only times words properly in an answer it has
/// settled. So it hears one stretch of talking at a time, and only what it settled becomes words.
struct OlderListener {
    /// Hears one short recording. Tests put something else here, because the real one needs a person to allow it.
    var hear: @Sendable (URL, Locale) async throws -> HeardCollector = { try await OlderListener.recognise($0, $1) }

    func words(in recording: URL, locale: Locale) async throws -> [HeardWord] {
        try await Stretches.words(in: recording, called: "Older") { part, length, talking in
            let collector = try await hear(part, locale)
            let heard = collector.words(length: length, talking: talking)
            let counts = "\(collector.updates) answers, \(collector.settled) settled, \(collector.restarts) restarts"
            return (heard.words, "\(counts), \(heard.estimated) placed by sound, \(heard.dropped) left out")
        }
    }

    static func recognise(_ recording: URL, _ locale: Locale) async throws -> HeardCollector {
        guard await SpeechPermission.request() else { throw ListeningError.notAllowed }
        guard let recogniser = LanguageMatch.recogniser(for: locale), recogniser.isAvailable, recogniser.supportsOnDeviceRecognition
        else { throw ListeningError.languageUnavailable }
        let request = SFSpeechURLRecognitionRequest(url: recording)
        request.requiresOnDeviceRecognition = true
        // Its guesses are never used as words, but they show when it has started over, so they are still asked for.
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        request.taskHint = .dictation
        let session = Session()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                session.start(recogniser, request, continuation)
            }
        } onCancel: { session.cancel() }
    }

    private final class Session: @unchecked Sendable {
        private let lock = NSLock()
        private var collector = HeardCollector()
        private var continuation: CheckedContinuation<HeardCollector, Error>?
        private var task: SFSpeechRecognitionTask?
        private var isCancelled = false

        func start(_ recogniser: SFSpeechRecognizer, _ request: SFSpeechRecognitionRequest,
                   _ continuation: CheckedContinuation<HeardCollector, Error>) {
            let wasCancelled = lock.withLock { () -> Bool in
                self.continuation = continuation
                return isCancelled
            }
            // Cancelled before it began, so there is nothing to stop and nothing to wait for.
            if wasCancelled { return finish(CancellationError()) }
            let task = recogniser.recognitionTask(with: request) { [self] result, error in
                if let result { take(result) }
                if result?.isFinal == true { finish(nil) } else if let error { finish(error) }
            }
            lock.withLock { self.task = task }
            // It has been known to go quiet and never answer. Whatever it settled by then is kept.
            DispatchQueue.global().asyncAfter(deadline: .now() + Self.patience) { [self] in
                let task = lock.withLock { self.task }
                task?.cancel()
                finish(nil)
            }
        }

        func cancel() {
            let task = lock.withLock { () -> SFSpeechRecognitionTask? in
                isCancelled = true
                return self.task
            }
            task?.cancel()
            finish(CancellationError())
        }

        private func take(_ result: SFSpeechRecognitionResult) {
            let pieces = result.bestTranscription.segments.map { segment in
                HeardUpdate.Piece(text: segment.substring, start: segment.timestamp, length: segment.duration,
                                  confidence: segment.confidence > 0 ? Double(segment.confidence) : nil)
            }
            // An answer is settled when it's the last one, or when it comes with the measurements the recogniser only makes
            // once it has finished a stretch.
            let isSettled = result.isFinal || result.speechRecognitionMetadata != nil
            lock.withLock { collector.add(HeardUpdate(pieces: pieces, isSettled: isSettled)) }
        }

        private func finish(_ error: Error?) {
            let (continuation, collector) = lock.withLock { () -> (CheckedContinuation<HeardCollector, Error>?, HeardCollector) in
                defer { self.continuation = nil }
                return (self.continuation, self.collector)
            }
            guard let continuation else { return }
            if error is CancellationError {
                continuation.resume(throwing: CancellationError())
            } else if let error = error as NSError?, collector.updates == 0, !Self.meansNobodySpoke(error) {
                TestNotes.add("      the recogniser stopped: \(error.domain) \(error.code)")
                continuation.resume(throwing: ListeningError.failed)
            } else {
                continuation.resume(returning: collector)
            }
        }

        /// Longer than any stretch takes on a slow phone.
        private static let patience = 90.0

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
