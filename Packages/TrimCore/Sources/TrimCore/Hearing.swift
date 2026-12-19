import Foundation

// The recogniser every supported iPhone has was built for dictating a sentence, not for reading a long recording.
// While it listens it sends guesses whose times mean nothing, it only times words properly in an answer it has
// settled, and after a pause it can forget everything it heard before. Everything here exists to give the edit
// engine honest words anyway: one stretch of talking at a time, settled answers only, and no cutting on times
// that can't be true.

/// Where someone is talking, worked out from loudness alone.
public enum SpeechSpans {
    public struct Tuning: Sendable {
        /// Quiet this long ends a stretch.
        public var pause = MediaTime.milliseconds(450)
        /// Sound shorter than this is a click, not a word.
        public var shortest = MediaTime.milliseconds(100)
        /// Quiet kept on each side, so the first and last sounds stay whole.
        public var margin = MediaTime.milliseconds(200)
        public var longest = MediaTime.seconds(30)
        public init() {}
    }

    /// Stretches of talking with no long pause inside, in order. Nil when talking can't be told from the room, which
    /// leaves the caller to send everything.
    public static func find(in loudness: LoudnessTrack, tuning: Tuning = Tuning()) -> [MediaRange]? {
        guard let quiet = loudness.quietLevel else { return nil }
        let step = loudness.step.seconds
        let count = loudness.decibels.count
        let pause = max(1, Int((tuning.pause.seconds / step).rounded(.up)))

        // Runs of sound, joined across anything shorter than a pause.
        var runs: [(first: Int, end: Int, loud: Int)] = []
        var silence = pause
        for (index, level) in loudness.decibels.enumerated() {
            guard level > quiet else { silence += 1; continue }
            if silence >= pause || runs.isEmpty {
                runs.append((index, index + 1, 1))
            } else {
                runs[runs.count - 1].end = index + 1
                runs[runs.count - 1].loud += 1
            }
            silence = 0
        }

        var spans: [MediaRange] = []
        var floor = 0.0
        let total = Double(count) * step
        for run in runs where Double(run.loud) * step >= tuning.shortest.seconds {
            let start = max(floor, Double(run.first) * step - tuning.margin.seconds)
            let end = min(total, Double(run.end) * step + tuning.margin.seconds)
            guard end > start else { continue }
            spans += split(start: start, end: end, loudness: loudness, longest: tuning.longest.seconds)
            floor = end
        }
        return spans
    }

    /// The whole length in pieces no longer than `longest`, divided where it is quietest.
    public static func pieces(of length: MediaTime, loudness: LoudnessTrack?, longest: MediaTime = Tuning().longest) -> [MediaRange] {
        guard length > .zero else { return [] }
        guard let loudness else { return [MediaRange(start: .zero, end: length)] }
        return split(start: 0, end: length.seconds, loudness: loudness, longest: longest.seconds)
    }

    private static func split(start: Double, end: Double, loudness: LoudnessTrack, longest: Double) -> [MediaRange] {
        let step = loudness.step.seconds
        var pieces: [MediaRange] = []
        var cursor = start
        while end - cursor > longest {
            let low = Int((cursor + longest * 0.5) / step)
            let high = min(loudness.decibels.count - 10, Int((cursor + longest) / step))
            guard low < high else { break }
            // The quietest fifth of a second, so no word is cut in two.
            let quietest = (low..<high).min { a, b in
                loudness.decibels[a..<(a + 10)].reduce(0, +) < loudness.decibels[b..<(b + 10)].reduce(0, +)
            } ?? high
            let cut = (Double(quietest) + 5) * step
            pieces.append(MediaRange(start: MediaTime(rounding: cursor), end: MediaTime(rounding: cut)))
            cursor = cut
        }
        pieces.append(MediaRange(start: MediaTime(rounding: cursor), end: MediaTime(rounding: end)))
        return pieces.filter(\.isValid)
    }
}

extension LoudnessTrack {
    /// The loudest the room gets while nobody talks. Nil when the voice isn't clearly louder than the room.
    var quietLevel: Float? {
        guard decibels.count >= 50 else { return nil }
        // Digital silence says nothing about a room. It turns up in screen recordings and in clips from other apps.
        let isSilent = decibels.map { $0 <= -95 }
        let sorted = decibels.map { max($0, -70) }.sorted()
        let speech = sorted[sorted.count * 19 / 20]
        // The quietest fifth of a second with real sound in it. A clip that is nearly all talking still has a breath.
        var (sum, silent, floor) = (Float(0), 0, Float.infinity)
        for index in decibels.indices {
            sum += decibels[index]
            silent += isSilent[index] ? 1 : 0
            if index >= 10 {
                sum -= decibels[index - 10]
                silent -= isSilent[index - 10] ? 1 : 0
            }
            if index >= 9, silent == 0 { floor = min(floor, sum / 10) }
        }
        floor = floor.isFinite ? max(floor, -70) : -70
        guard speech - floor >= 12 else { return nil }
        return floor + max(6, (speech - floor) * 0.25)
    }

    /// Where there is sound in a stretch, in seconds from its start.
    public func talking(in range: MediaRange) -> [ClosedRange<Double>] {
        guard let quiet = quietLevel else { return [] }
        let step = self.step.seconds
        let first = max(0, Int(range.start.seconds / step))
        let last = min(decibels.count, Int((range.end.seconds / step).rounded(.up)))
        var found: [ClosedRange<Double>] = []
        var open: Int?
        for index in first..<max(first, last) {
            if decibels[index] > quiet {
                open = open ?? index
            } else if let start = open {
                found.append((Double(start) * step - range.start.seconds)...(Double(index) * step - range.start.seconds))
                open = nil
            }
        }
        if let start = open { found.append((Double(start) * step - range.start.seconds)...(Double(last) * step - range.start.seconds)) }
        return found.map { max(0, $0.lowerBound)...max(0, $0.upperBound) }
    }
}

/// One answer from the older recogniser while it works through a stretch of sound.
public struct HeardUpdate: Hashable, Sendable {
    public struct Piece: Hashable, Sendable {
        public let text: String
        /// Seconds from the start of the sound. Only worth anything once the answer is settled.
        public let start: Double
        public let length: Double
        public let confidence: Double?

        public init(text: String, start: Double, length: Double, confidence: Double? = nil) {
            (self.text, self.start, self.length, self.confidence) = (text, start, length, confidence)
        }
    }

    public let pieces: [Piece]
    /// The recogniser has made up its mind about these words, so their times can be trusted.
    public let isSettled: Bool

    public init(pieces: [Piece], isSettled: Bool) {
        (self.pieces, self.isSettled) = (pieces, isSettled)
    }
}

/// Keeps what the older recogniser settled on, and never mistakes a guess for speech.
public struct HeardCollector: Sendable {
    public struct Result: Sendable {
        public let words: [HeardWord]
        /// Words whose times had to be worked out from where the sound is, because the recogniser never gave any.
        public let estimated: Int
        /// Words left out because there was no sound they could belong to.
        public let dropped: Int
    }

    private struct Batch: Sendable {
        var pieces: [HeardUpdate.Piece]
        var isTimed: Bool
    }

    private var batches: [Batch] = []
    /// The newest guess, kept in case the recogniser stops before settling it.
    private var guess: [HeardUpdate.Piece] = []
    public private(set) var updates = 0
    public private(set) var settled = 0
    /// How often the recogniser started over and forgot what it had.
    public private(set) var restarts = 0

    public init() {}

    public mutating func add(_ update: HeardUpdate) {
        updates += 1
        let pieces = update.pieces.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard update.isSettled else {
            guard !pieces.isEmpty else { return }
            // A guess grows or changes a word. One that is suddenly far shorter is a new start, and the old words are gone
            // from every later answer, so they are kept here without their times.
            if guess.count >= 3, pieces.count * 2 <= guess.count, pieces.count < guess.count - 1 {
                batches.append(Batch(pieces: guess, isTimed: false))
                restarts += 1
            }
            guess = pieces
            return
        }
        settled += 1
        // Sound that hasn't been heard yet always brings guesses first. An answer with none before it says again what
        // an earlier one said, which is how a line said twice is told from one answered twice.
        let isNew = !guess.isEmpty
        guess = []
        guard !pieces.isEmpty, pieces != batches.last?.pieces else { return }
        let before = batches.reduce(0) { $0 + $1.pieces.count }
        if !isNew || pieces.count > before, repeatsEverything(pieces) {
            batches = []
        } else if !isNew, let last = batches.last, last.isTimed, Self.isSameStretch(last.pieces, pieces) {
            batches.removeLast()
        }
        batches.append(Batch(pieces: pieces, isTimed: true))
    }

    /// Some versions keep the whole transcript and settle all of it again at the end, with a word or two changed.
    private func repeatsEverything(_ pieces: [HeardUpdate.Piece]) -> Bool {
        let before = batches.flatMap { batch in batch.pieces.map { (piece: $0, isTimed: batch.isTimed) } }
        guard !before.isEmpty, pieces.count >= before.count else { return false }
        var (sameWords, timed, sameTimes) = (0, 0, 0)
        for (old, new) in zip(before, pieces) {
            if Self.plain(old.piece.text) == Self.plain(new.text) { sameWords += 1 }
            guard old.isTimed else { continue }
            timed += 1
            if abs(old.piece.start - new.start) < 0.15 { sameTimes += 1 }
        }
        // A few words may have been corrected. The times are what show it is the same speech.
        return sameWords * 2 >= before.count && sameTimes * 5 >= timed * 4
    }

    /// The last stretch, settled a second time: mostly the same words, and not after them.
    private static func isSameStretch(_ old: [HeardUpdate.Piece], _ new: [HeardUpdate.Piece]) -> Bool {
        guard let first = new.first, let last = old.last, first.start < last.start + last.length else { return false }
        var left = old.map { plain($0.text) }
        var shared = 0
        for word in new.map({ plain($0.text) }) {
            guard let index = left.firstIndex(of: word) else { continue }
            left.remove(at: index)
            shared += 1
        }
        return shared * 2 >= min(old.count, new.count)
    }

    /// A word without its capitals and punctuation, which the recogniser adds late and not every time.
    private static func plain(_ text: String) -> String {
        let letters = text.lowercased().filter { $0.isLetter || $0.isNumber }
        return letters.isEmpty ? text.lowercased() : letters
    }

    /// The words in a stretch that lasts `length` seconds. `talking` says where there is sound in it.
    public func words(length: Double, talking: [ClosedRange<Double>] = []) -> Result {
        var all = batches
        if !guess.isEmpty { all.append(Batch(pieces: guess, isTimed: false)) }
        var words: [HeardWord] = []
        var waiting: [HeardUpdate.Piece] = []
        var (cursor, estimated, dropped) = (0.0, 0, 0)

        func place(until end: Double) {
            guard !waiting.isEmpty else { return }
            let placed = Self.spread(waiting, from: cursor, to: end, talking: talking)
            if placed.isEmpty { dropped += waiting.count } else { estimated += placed.count }
            words += placed
            if let last = placed.last { cursor = last.range.end.seconds }
            waiting = []
        }

        for batch in all {
            // Times that go backwards belong to an answer that counted from somewhere else, so they are not used.
            guard batch.isTimed, Self.hasRealTimes(batch.pieces, within: length), batch.pieces[0].start >= cursor - 0.05 else {
                waiting += batch.pieces
                continue
            }
            place(until: batch.pieces[0].start)
            for (index, piece) in batch.pieces.enumerated() {
                let start = min(max(piece.start, 0), length)
                // A word that came without a length lasts until the next one starts, or about as long as a short word.
                let next = index + 1 < batch.pieces.count ? batch.pieces[index + 1].start : length
                let lasts = piece.length > 0.02 ? piece.length : min(0.35, next - piece.start)
                let end = min(max(piece.start + lasts, start + 0.02), max(length, start + 0.02))
                words.append(HeardWord(text: piece.text, range: MediaRange(start: MediaTime(rounding: start), end: MediaTime(rounding: end)),
                                       confidence: piece.confidence))
                cursor = max(cursor, end)
            }
        }
        place(until: length)
        return Result(words: words, estimated: estimated, dropped: dropped)
    }

    /// Real times move forward and leave room for each word. A guess has them all at once, or none.
    static func hasRealTimes(_ pieces: [HeardUpdate.Piece], within length: Double) -> Bool {
        guard let first = pieces.first, let last = pieces.last else { return false }
        guard pieces.allSatisfy({ $0.start.isFinite && $0.length.isFinite && $0.start >= 0 && $0.length >= 0 && $0.start <= length + 0.5 }),
              zip(pieces, pieces.dropFirst()).allSatisfy({ $1.start >= $0.start - 0.02 }) else { return false }
        if pieces.count == 1 { return first.start > 0 || first.length > 0 }
        return last.start - first.start >= 0.05 * Double(pieces.count - 1)
    }

    /// Words without times, shared out over the sound between two moments. Nothing comes back when there isn't enough sound
    /// for them to have been said there.
    private static func spread(_ pieces: [HeardUpdate.Piece], from start: Double, to end: Double,
                               talking: [ClosedRange<Double>]) -> [HeardWord] {
        guard end > start else { return [] }
        var room = talking.compactMap { range -> ClosedRange<Double>? in
            let (low, high) = (max(range.lowerBound, start), min(range.upperBound, end))
            // What is left of a sound that timed words already sit in is their own edge, unless there is a lot of it.
            let isShared = range.lowerBound < start || range.upperBound > end
            return high - low >= (isShared ? 0.5 : 0.04) ? low...high : nil
        }
        if talking.isEmpty { room = [start...end] }
        let total = room.reduce(0) { $0 + ($1.upperBound - $1.lowerBound) }
        // Nobody says ten words in a second.
        guard total >= 0.1 * Double(pieces.count) else { return [] }

        // Each word goes to the sound its middle falls in, then the words in one sound share it by length.
        let letters = pieces.map { Double(max($0.text.count, 1)) }
        let all = letters.reduce(0, +)
        var groups = [[Int]](repeating: [], count: room.count)
        var (passed, current, before) = (0.0, 0, 0.0)
        for (index, size) in letters.enumerated() {
            let middle = (passed + size / 2) / all * total
            while current + 1 < room.count, middle > before + (room[current].upperBound - room[current].lowerBound) {
                before += room[current].upperBound - room[current].lowerBound
                current += 1
            }
            groups[current].append(index)
            passed += size
        }
        return zip(room, groups).flatMap { range, group -> [HeardWord] in
            let shared = HeardWord.sharing(group.map { pieces[$0].text }, start: range.lowerBound, end: range.upperBound, confidence: nil)
            return zip(shared, group).map { word, index in HeardWord(text: word.text, range: word.range, confidence: pieces[index].confidence) }
        }
    }
}

extension HeardWord {
    /// Several words that only have one time between them share it by length.
    public static func sharing(_ texts: [String], start: Double, end: Double, confidence: Double?) -> [HeardWord] {
        let total = Double(texts.reduce(0) { $0 + $1.count })
        guard total > 0 else { return [] }
        var cursor = start
        return texts.map { text in
            let next = cursor + (end - start) * Double(text.count) / total
            defer { cursor = next }
            return HeardWord(text: text, range: MediaRange(start: MediaTime(rounding: cursor), end: MediaTime(rounding: next)),
                             confidence: confidence)
        }
    }
}

extension Array where Element == HeardWord {
    /// Nobody says twelve words in a second, and spoken words take time. Times like that are a recogniser's mistake, and
    /// cutting on them chops a clip into pieces.
    public var hasBelievableTiming: Bool {
        let starts = map(\.range.start).sorted()
        if starts.count >= 12, zip(starts, starts.dropFirst(11)).contains(where: { $1 - $0 < .seconds(1) }) { return false }
        let instant = filter { $0.range.duration <= .milliseconds(20) }.count
        return count < 8 || instant * 2 <= count
    }
}

/// Notes a test build keeps about its last piece of work, so a problem on a real iPhone can be read afterwards.
/// They hold what was said in the clip, so they never leave the phone by themselves and a release build keeps none.
public enum TestNotes {
    private final class Store: @unchecked Sendable {
        let lock = NSLock()
        var lines: [String] = []
        var file: URL?
    }

    private static let store = Store()
    private static let limit = 700

    public static var isOn: Bool {
        #if DEBUG
        return true
        #else
        return false
        #endif
    }

    /// Where the notes are kept between launches. Whatever is already there is read back.
    public static func keep(in file: URL) {
        guard isOn else { return }
        let saved = (try? String(contentsOf: file, encoding: .utf8))?.split(separator: "\n", omittingEmptySubsequences: false).map(String.init) ?? []
        store.lock.withLock {
            store.file = file
            store.lines = Array((saved + store.lines).suffix(limit))
        }
    }

    public static func add(_ line: @autoclosure () -> String) {
        guard isOn else { return }
        let text = line()
        store.lock.withLock {
            store.lines.append(text)
            if store.lines.count > limit { store.lines.removeFirst(store.lines.count - limit) }
            if let file = store.file { try? store.lines.joined(separator: "\n").write(to: file, atomically: true, encoding: .utf8) }
        }
    }

    public static var text: String { store.lock.withLock { store.lines.joined(separator: "\n") } }

    public static func clear() {
        store.lock.withLock {
            store.lines = []
            if let file = store.file { try? FileManager.default.removeItem(at: file) }
        }
    }
}
