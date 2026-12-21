import Foundation

public struct HeardWord: Hashable, Codable, Sendable {
    public let text: String
    public let range: MediaRange
    /// From 0 to 1, when the recogniser gives one.
    public let confidence: Double?

    public init(text: String, range: MediaRange, confidence: Double? = nil) {
        self.text = text
        self.range = range
        self.confidence = confidence
    }
}

/// How loud the clip is in each short step, in decibels below full scale.
public struct LoudnessTrack: Hashable, Codable, Sendable {
    public let step: MediaTime
    public let decibels: [Float]

    public init(step: MediaTime, decibels: [Float]) {
        self.step = step
        self.decibels = decibels
    }

    func values(in range: MediaRange) -> ArraySlice<Float> {
        let first = max(0, Int(range.start.seconds / step.seconds))
        let last = min(decibels.count, Int((range.end.seconds / step.seconds).rounded(.up)))
        return first < last ? decibels[first..<last] : []
    }
}

/// How much the picture changes during a short stretch, from 0 to 1.
public struct MotionSample: Hashable, Codable, Sendable {
    public let range: MediaRange
    public let amount: Float

    public init(range: MediaRange, amount: Float) {
        self.range = range
        self.amount = amount
    }
}

/// What was measured in one clip.
public struct ClipEvidence: Sendable {
    public let asset: SourceAsset
    public let selection: MediaRange
    /// Nil when speech couldn't be transcribed. An empty list means nobody spoke.
    public let words: [HeardWord]?
    public let loudness: LoudnessTrack?
    public let motion: [MotionSample]
    /// When the creator tapped "Keep this" while filming.
    public let marks: [MediaTime]

    public init(asset: SourceAsset, selection: MediaRange? = nil, words: [HeardWord]?, loudness: LoudnessTrack? = nil,
                motion: [MotionSample] = [], marks: [MediaTime] = []) {
        self.asset = asset
        self.selection = selection ?? MediaRange(start: .zero, end: asset.duration)
        self.words = words
        self.loudness = loudness
        self.motion = motion
        self.marks = marks
    }
}

/// Starting points to calibrate against real recordings, not facts about speech.
public struct CutTuning: Sendable {
    /// Silence this long ends a phrase.
    public var phraseGap = MediaTime.milliseconds(320)
    /// Anything shorter stays with the words beside it.
    public var shortestGap = MediaTime.milliseconds(120)
    public var longPause = MediaTime.milliseconds(700)
    /// Quiet stretches this long might be a product shot, so they need evidence before they are cut.
    public var possibleAction = MediaTime.milliseconds(1500)
    /// Without any picture evidence, a quiet stretch this long is kept.
    public var keepWithoutEvidence = MediaTime.milliseconds(2500)
    /// With no transcript, only silences this long are cut.
    public var silenceWithoutWords = MediaTime.milliseconds(1200)
    public var lead = MediaTime.milliseconds(80)
    public var tail = MediaTime.milliseconds(140)
    public var longestTail = MediaTime.milliseconds(320)
    /// The quiet a line keeps on each side when the sound shows where it really starts and ends.
    public var clearLead = MediaTime.milliseconds(60)
    public var clearTail = MediaTime.milliseconds(80)
    /// How far before a line its breath is looked for.
    public var longestBreath = MediaTime.milliseconds(330)
    /// The quiet left before a video's first line. Zero treats the start like any other gap.
    public var openingLead = MediaTime.milliseconds(333)
    public var uncertainWord = 0.35
    public init() {}
}

public struct FirstCut: Sendable {
    public let material: SourceMaterial
    public let state: EditState
}

public enum FirstCutBuilder {
    public static func build(_ clips: [ClipEvidence], script: String? = nil, style: EditStyle = EditStyle(),
                             brief: Brief? = nil, tuning: CutTuning = CutTuning(), choice: LineChoice? = nil) throws -> FirstCut {
        var parts: [Part] = []
        var phrases: [Phrase] = []
        for (index, clip) in clips.enumerated() {
            parts += split(clip, index: index, tuning: tuning, phrases: &phrases)
        }
        var finder = TakeFinder(phrases: phrases, script: script)
        if let choice { finder.follow(choice) }
        parts = trimmingStart(of: parts, phrases: phrases, finder: finder, lead: tuning.openingLead)
        return try assemble(clips, parts: parts, phrases: phrases, finder: finder, style: style, brief: brief, tuning: tuning)
    }

    /// Everything that was said, in the pieces a choice is made from. Their order is what a `LineChoice` counts in.
    public static func lines(in clips: [ClipEvidence], tuning: CutTuning = CutTuning()) -> [SpokenLine] {
        var phrases: [Phrase] = []
        for (index, clip) in clips.enumerated() { _ = split(clip, index: index, tuning: tuning, phrases: &phrases) }
        return phrases.indices.map { index in
            let phrase = phrases[index]
            let isFirst = index == 0 || phrases[index - 1].clip != phrase.clip
            let before = isFirst ? clips[phrase.clip].selection.start : phrases[index - 1].end
            return SpokenLine(text: phrase.words.map(\.text).joined(separator: " "), quietBefore: max(.zero, phrase.start - before))
        }
    }

    /// The stretches where the picture decides between a dead pause and a product shot. Only these need watching.
    public static func gapsWorthWatching(words: [HeardWord], selection: MediaRange, loudness: LoudnessTrack? = nil,
                                         tuning: CutTuning = CutTuning()) -> [MediaRange] {
        var cursor = selection.start
        var gaps: [MediaRange] = []
        for word in fitting(tidy(words, in: selection), to: loudness) {
            gaps.append(MediaRange(start: cursor, end: word.range.start))
            cursor = word.range.end
        }
        gaps.append(MediaRange(start: cursor, end: selection.end))
        return gaps.filter { $0.duration >= tuning.possibleAction }
    }

    // MARK: Splitting a clip

    private struct Part {
        let id: SegmentID
        let clip: Int
        let range: MediaRange
        let kind: SourceSegment.Kind
        var phrase: Int?
        /// Silence before the first words or after the last ones.
        var isEdge = false
        var isWholeClip = false
        var isMarked = false
        /// No words, but something can be heard.
        var hasSound = false
        /// From the last sound before a gap to the next one after it.
        var quiet: MediaRange?

        func with(_ range: MediaRange, kind: SourceSegment.Kind? = nil) -> Part {
            Part(id: id, clip: clip, range: range, kind: kind ?? self.kind, phrase: phrase, isEdge: isEdge, isWholeClip: isWholeClip,
                 isMarked: isMarked, hasSound: hasSound, quiet: quiet)
        }
    }

    /// The video starts shortly before its first line. The quiet before that goes, even when the picture moves: that's the phone being
    /// put down far more often than a product shot. Every take of the first line brings its own moment of quiet.
    private static func trimmingStart(of parts: [Part], phrases: [Phrase], finder: TakeFinder, lead: MediaTime) -> [Part] {
        guard lead > .zero, let first = phrases.indices.first(where: { finder.verdicts[$0] == .keep }), phrases[first].clip == 0 else { return parts }
        let takes = finder.groups.first { $0.takes.contains(first) }?.takes ?? [first]
        let opening = Set(takes.flatMap { finder.pieces[$0] ?? [$0] })
        // Where the video itself goes on. From there, a quiet moment may be worth something again.
        let goesOn = phrases.indices.first { finder.verdicts[$0] == .keep && !opening.contains($0) } ?? phrases.count
        var isBeforeStart = true
        let lastTry = takes.last { $0 < goesOn }
        var result: [Part] = []
        for part in parts {
            if let phrase = part.phrase, takes.contains(phrase) {
                var start = part.range.start
                if let gap = result.last, gap.phrase == nil, gap.clip == part.clip, gap.range.end == start, !gap.isMarked, !gap.hasSound {
                    start = min(start, max(gap.range.start, phrases[phrase].start - lead))
                    result.removeLast()
                    if start > gap.range.start { result.append(gap.with(MediaRange(start: gap.range.start, end: start))) }
                }
                result.append(part.with(MediaRange(start: start, end: part.range.end)))
                if phrase == lastTry { isBeforeStart = false }
            } else if isBeforeStart, part.phrase == nil, part.clip == 0, !part.isMarked, !part.hasSound {
                var quiet = part.with(part.range, kind: .silence)
                quiet.isEdge = true
                result.append(quiet)
            } else {
                result.append(part)
            }
        }
        return result
    }

    private static func split(_ clip: ClipEvidence, index: Int, tuning: CutTuning, phrases: inout [Phrase]) -> [Part] {
        var parts: [Part] = []
        func add(_ range: MediaRange, _ kind: SourceSegment.Kind, phrase: Int? = nil, isEdge: Bool = false) {
            guard range.isValid else { return }
            let id = SegmentID("\(clip.asset.id)-s\(parts.count + 1)")
            parts.append(Part(id: id, clip: index, range: range, kind: kind, phrase: phrase, isEdge: isEdge))
        }

        // Times that can't be true are worse than no words at all: cutting on them chops the clip into pieces.
        let heard = clip.words.flatMap { $0.hasBelievableTiming ? $0 : nil }
        let words = fitting(tidy(heard ?? [], in: clip.selection), to: clip.loudness)
        if words.isEmpty || barelyTalks(words, in: clip.selection) {
            if heard == nil, let loudness = clip.loudness {
                for (range, isQuiet) in quietStretches(loudness, in: clip.selection, atLeast: tuning.silenceWithoutWords,
                                                             lead: index == 0 ? tuning.openingLead : .zero) {
                    let isEdge = range.start == clip.selection.start || range.end == clip.selection.end
                    add(range, isQuiet ? .silence : .speech, isEdge: isQuiet && isEdge)
                }
                if parts.contains(where: { $0.kind != .silence }) { return mark(parts, clip.marks) }
                parts = []
            }
            // Filmed for a voiceover, or just a shot of the product. Being quiet is never a reason to cut it.
            for (range, kind, isEdge) in quietClip(clip) { add(range, kind, isEdge: isEdge) }
            for index in parts.indices where parts[index].kind == .action { parts[index].isWholeClip = true }
            return mark(parts, clip.marks)
        }

        let groups = phraseGroups(words, tuning: tuning)
        let sound = SoundLevels(clip.loudness, words: words)
        var (cursor, lastSound) = (clip.selection.start, clip.selection.start)
        for (position, group) in groups.enumerated() {
            let (first, last) = (group[0].range.start, group[group.count - 1].range.end)
            let previousWord = position == 0 ? clip.selection.start : groups[position - 1].last!.range.end
            let nextWord = position + 1 < groups.count ? groups[position + 1][0].range.start : clip.selection.end

            let starting = sound.start(of: group[0].range, notBefore: max(cursor, previousWord), tuning: tuning)
            var start = max(cursor, starting.edge)
            if start - cursor < tuning.shortestGap { start = cursor }
            let before = MediaRange(start: cursor, end: start)
            add(before, kind(of: before, clip, sound, tuning), isEdge: position == 0)
            if before.isValid {
                parts[parts.count - 1].hasSound = before.duration >= tuning.possibleAction && sound.activity(in: before) >= 0.3
                if position > 0 { parts[parts.count - 1].quiet = MediaRange(start: min(lastSound, cursor), end: max(starting.sound, start)) }
            }

            // Leave at least half of a short gap for the first sound of the next word.
            let room = last + (nextWord - last).half
            let ending = sound.end(of: group[group.count - 1].range, notAfter: nextWord, tuning: tuning)
            let end = min(ending.edge, room)
            let phrase = Phrase(words: group, clip: index, segment: SegmentID("\(clip.asset.id)-s\(parts.count + 1)"),
                                followsLongPause: position == 0 || first - previousWord >= tuning.longPause)
            add(MediaRange(start: start, end: end), .speech, phrase: phrases.count)
            phrases.append(phrase)
            (cursor, lastSound) = (end, ending.sound)
        }
        let rest = MediaRange(start: cursor, end: clip.selection.end)
        if rest.duration < tuning.shortestGap, let last = parts.popLast() {
            parts.append(Part(id: last.id, clip: index, range: MediaRange(start: last.range.start, end: clip.selection.end),
                              kind: last.kind, phrase: last.phrase))
        } else {
            add(rest, kind(of: rest, clip, sound, tuning), isEdge: true)
        }
        return mark(parts, clip.marks)
    }

    /// A few stray words in a long clip are a mumble, a word from the next room or the recogniser guessing at noise.
    private static func barelyTalks(_ words: [HeardWord], in selection: MediaRange) -> Bool {
        guard selection.duration >= .seconds(4) else { return false }
        let spoken = words.reduce(MediaTime.zero) { $0 + $1.range.duration }
        return words.count <= 2 || (words.count <= 6 && spoken.seconds < selection.duration.seconds * 0.08)
    }

    /// A clip with nobody talking keeps everything except the shake of starting and stopping the recording, and long stretches where
    /// the picture barely changes compared with the rest of it.
    private static func quietClip(_ clip: ClipEvidence) -> [(MediaRange, SourceSegment.Kind, Bool)] {
        let selection = clip.selection
        guard selection.duration >= .seconds(3) else { return [(selection, .action, false)] }
        let samples = clip.motion.filter { selection.contains($0.range) }.sorted { $0.range.start < $1.range.start }
        let amounts = samples.map(\.amount).sorted()
        let usual = amounts.isEmpty ? 0 : amounts[amounts.count / 2]
        var start = selection.start + .milliseconds(300)
        var end = selection.end - .milliseconds(500)
        if usual > 0 {
            let shake = max(usual * 2.5, 0.04)
            let (earliest, latest) = (selection.start + .milliseconds(1500), selection.end - .milliseconds(2000))
            for sample in samples {
                guard sample.range.start < earliest, sample.amount > shake else { break }
                start = max(start, min(sample.range.end, earliest))
            }
            for sample in samples.reversed() {
                guard sample.range.end > latest, sample.amount > shake else { break }
                end = min(end, max(sample.range.start, latest))
            }
        }
        var result: [(MediaRange, SourceSegment.Kind, Bool)] = [(MediaRange(start: selection.start, end: start), .silence, true)]
        var cursor = start
        if usual > 0 {
            var still: MediaRange?
            func close() {
                defer { still = nil }
                guard let run = still, run.duration >= .seconds(3) else { return }
                let cut = MediaRange(start: run.start + .milliseconds(500), end: run.end - .milliseconds(500))
                result.append((MediaRange(start: cursor, end: cut.start), .action, false))
                result.append((cut, .silence, false))
                cursor = cut.end
            }
            for sample in samples where sample.range.start >= start && sample.range.end <= end {
                if sample.amount < usual * 0.25 { still = still.map { MediaRange(start: $0.start, end: sample.range.end) } ?? sample.range } else { close() }
            }
            close()
        }
        result.append((MediaRange(start: cursor, end: end), .action, false))
        result.append((MediaRange(start: end, end: selection.end), .silence, true))
        return result.filter { $0.0.isValid }
    }

    /// Recognisers sometimes return words that overlap or have no length.
    private static func tidy(_ words: [HeardWord], in selection: MediaRange) -> [HeardWord] {
        var cursor = selection.start
        return joiningPunctuation(words).sorted { $0.range.start < $1.range.start }.compactMap { word in
            let start = max(word.range.start, cursor)
            let end = min(max(word.range.end, start + .milliseconds(20)), selection.end)
            let text = word.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard end > start, !text.isEmpty, word.range.start >= selection.start else { return nil }
            cursor = end
            return HeardWord(text: text, range: MediaRange(start: start, end: end), confidence: word.confidence)
        }
    }

    /// Recognisers can let the last word before a pause run on into the silence, which hides most of the pause.
    private static func fitting(_ words: [HeardWord], to loudness: LoudnessTrack?) -> [HeardWord] {
        let sound = SoundLevels(loudness, words: words)
        return words.map { HeardWord(text: $0.text, range: sound.heard(in: $0.range), confidence: $0.confidence) }
    }

    /// A full stop can arrive as a word of its own, timed with the next line. It belongs to the word before it.
    private static func joiningPunctuation(_ words: [HeardWord]) -> [HeardWord] {
        words.reduce(into: []) { joined, word in
            let text = word.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty, text.allSatisfy({ ".,!?;:…".contains($0) }) else { joined.append(word); return }
            guard let last = joined.popLast() else { return }
            let isMarked = last.text.last.map { ".,!?;:…".contains($0) } ?? true
            joined.append(HeardWord(text: isMarked ? last.text : last.text + text, range: last.range, confidence: last.confidence))
        }
    }

    private static func phraseGroups(_ words: [HeardWord], tuning: CutTuning) -> [[HeardWord]] {
        let shortened: Set<String> = ["mr.", "mrs.", "ms.", "dr.", "vs.", "st.", "no.", "e.g.", "i.e.", "etc."]
        let breaks = Speech.hiddenBreaks(in: words)
        return words.enumerated().reduce(into: []) { groups, item in
            let (index, word) = item
            guard let last = groups.last?.last else { groups.append([word]); return }
            let endsSentence = SpokenText.endsSentence(last.text) && last.text.count > 2 && !shortened.contains(last.text.lowercased())
            if endsSentence || breaks.contains(index) || word.range.start - last.range.end >= tuning.phraseGap {
                groups.append([word])
            } else {
                groups[groups.count - 1].append(word)
            }
        }
    }

    /// Cut a quiet stretch only when nothing suggests a product shot.
    private static func kind(of gap: MediaRange, _ clip: ClipEvidence, _ sound: SoundLevels,
                             _ tuning: CutTuning) -> SourceSegment.Kind {
        guard gap.duration >= tuning.possibleAction else { return .silence }
        if sound.activity(in: gap) >= 0.3 { return .action }
        func average(_ samples: [MotionSample]) -> Float? {
            samples.isEmpty ? nil : samples.reduce(0) { $0 + $1.amount } / Float(samples.count)
        }
        guard let movement = average(clip.motion.filter { $0.range.overlaps(gap) }) else {
            return gap.duration >= tuning.keepWithoutEvidence ? .action : .silence
        }
        let words = clip.words ?? []
        let talking = average(clip.motion.filter { sample in words.contains { $0.range.overlaps(sample.range) } }) ?? 0.02
        return movement > max(0.012, talking * 1.25) ? .action : .silence
    }

    private static func mark(_ parts: [Part], _ marks: [MediaTime]) -> [Part] {
        var parts = parts
        for mark in marks {
            // People tap just after the moment they want to keep.
            let window = MediaRange(start: max(.zero, mark - .milliseconds(1500)), end: mark + .milliseconds(300))
            let quiet = parts.indices.filter { parts[$0].phrase == nil && parts[$0].range.overlaps(window) }
            let chosen = quiet.isEmpty ? parts.indices.filter { parts[$0].range.contains(mark) } : quiet
            for index in chosen { parts[index].isMarked = true }
        }
        return parts
    }

    private static func quietStretches(_ loudness: LoudnessTrack, in selection: MediaRange,
                                       atLeast shortest: MediaTime, lead: MediaTime) -> [(MediaRange, Bool)] {
        let levels = SoundLevels(loudness, words: [])
        var result: [(MediaRange, Bool)] = []
        var cursor = selection.start
        var quietStart: MediaTime?
        func close(_ quiet: MediaRange) {
            // Dead air at either end is safer to lose than a pause between words.
            let isEdge = quiet.start == selection.start || quiet.end == selection.end
            guard quiet.duration >= (isEdge ? shortest.half : shortest) else { return }
            // Keep a breath on each side, because loudness alone can miss a soft word.
            let breath = quiet.start == selection.start ? max(lead, .milliseconds(250)) : .milliseconds(250)
            let cut = MediaRange(start: quiet.start == selection.start ? quiet.start : quiet.start + .milliseconds(250),
                                 end: quiet.end == selection.end ? quiet.end : quiet.end - breath)
            guard cut.isValid else { return }
            if cut.start > cursor { result.append((MediaRange(start: cursor, end: cut.start), false)) }
            result.append((cut, true))
            cursor = cut.end
        }
        var time = selection.start
        while time < selection.end {
            let next = min(time + loudness.step, selection.end)
            if levels.isQuiet(MediaRange(start: time, end: next)) {
                quietStart = quietStart ?? time
            } else if let start = quietStart {
                close(MediaRange(start: start, end: time))
                quietStart = nil
            }
            time = next
        }
        if let start = quietStart { close(MediaRange(start: start, end: selection.end)) }
        if cursor < selection.end { result.append((MediaRange(start: cursor, end: selection.end), false)) }
        return result
    }

    // MARK: Putting the cut together

    private static func assemble(_ clips: [ClipEvidence], parts: [Part], phrases: [Phrase], finder: TakeFinder,
                                 style: EditStyle, brief: Brief?, tuning: CutTuning) throws -> FirstCut {
        var wordCount = [Int](repeating: 0, count: clips.count)
        let segments = parts.map { part -> SourceSegment in
            var words: [Word] = []
            var title = part.kind == .silence ? "Pause" : part.kind == .action ? "Quiet moment" : "Sound"
            if let phrase = part.phrase {
                words = phrases[phrase].words.map { word in
                    wordCount[part.clip] += 1
                    return Word(id: WordID("\(clips[part.clip].asset.id)-w\(wordCount[part.clip])"), text: word.text,
                                range: word.range, isUncertain: (word.confidence ?? 1) < tuning.uncertainWord)
                }
                title = SourceMaterial.title(words)
            }
            let owner = part.phrase.flatMap { finder.attached[$0] }.map { phrases[$0].segment }
            return SourceSegment(id: part.id, assetID: clips[part.clip].asset.id, range: part.range,
                                 kind: part.isMarked && part.kind == .silence ? .action : part.kind,
                                 title: title, words: words, attachedTo: owner, quiet: part.quiet)
        }

        let opening = finder.groups.firstIndex { $0.isOpening }
        let groups = finder.groups.enumerated().map { index, group in
            TakeGroup(id: index == opening ? TakeGroup.opening : TakeGroupID("line-\(index + 1)"),
                      title: index == opening ? "Hook" : "Same line, \(group.takes.count) takes",
                      takes: group.takes.map { phrases[$0].segment }, needsReview: group.needsReview)
        }
        let material = try SourceMaterial(assets: clips.map(\.asset), segments: segments, takeGroups: groups)

        var chosen: [TakeGroupID: SegmentID] = [:]
        for (group, found) in zip(groups, finder.groups) { chosen[group.id] = phrases[found.chosen].segment }
        var order: [TimelineSlot] = []
        var placed: Set<TimelineSlot> = []
        // A take can be filmed in several pieces. They stay right behind it, wherever the take ends up.
        let place = Dictionary(uniqueKeysWithValues: segments.enumerated().map { ($1.id, $0) })
        func rest(of take: Int) -> ArraySlice<SourceSegment> {
            guard let last = finder.pieces[take]?.last, let first = place[phrases[take].segment], let end = place[phrases[last].segment] else { return [] }
            return segments[(first + 1)..<(end + 1)]
        }
        let takes = zip(groups, finder.groups).map { group, found in (group.id, found.takes.flatMap(rest)) }
        let following = Dictionary(uniqueKeysWithValues: takes)
        for segment in segments {
            guard let group = material.takeGroup(containing: segment.id) else {
                if placed.insert(.segment(segment.id)).inserted { order.append(.segment(segment.id)) }
                continue
            }
            guard placed.insert(.takes(group.id)).inserted else { continue }
            order.append(.takes(group.id))
            for piece in following[group.id] ?? [] where placed.insert(.segment(piece.id)).inserted { order.append(.segment(piece.id)) }
        }

        var state = EditState(order: order, chosenTakes: chosen, brief: brief)
        state.style = style
        // One switch in Sound turns it off.
        if clips.contains(where: \.asset.hasAudio) { state.sound = SoundSettings(isClean: true) }
        for part in parts {
            if part.isMarked {
                state.edits[part.id] = SegmentEdit(choice: .kept, author: .creator, isProtected: true)
            } else if part.isWholeClip {
                state.reviewed.append(ReviewItem(kind: .quietMoment(part.id)).id)
            } else if part.isEdge, part.kind == .silence {
                state.edits[part.id] = SegmentEdit(choice: .removed, author: .automatic, reason: .deadAir)
            } else if let phrase = part.phrase, let reason = finder.verdicts[phrase].reason {
                state.edits[part.id] = SegmentEdit(choice: .removed, author: .automatic, reason: reason)
            } else if let phrase = part.phrase, finder.unsure.contains(phrase) {
                state.edits[part.id] = SegmentEdit(choice: .kept, author: .automatic)
            }
        }
        state.reviewed.sort()
        if state.timeline(in: material).clips.isEmpty {
            // Never hand back an empty video. If nothing looked usable, leave the choice to the creator.
            state.edits = state.edits.filter { $0.value.author == .creator }
        }
        try state.validate(in: material)
        return FirstCut(material: material, state: state)
    }
}

extension TakeFinder.Verdict {
    var reason: CutReason? {
        switch self {
        case .keep: nil
        case .falseStart: .falseStart
        case .cue: .restart
        case .filler: .filler
        }
    }
}

extension MediaTime {
    var half: MediaTime { MediaTime(value: value, timescale: timescale * 2) }
}

/// Separates talking from the room. Loudness protects the edges of a word. It only shortens one that claims a clear silence.
private struct SoundLevels {
    private let track: LoudnessTrack?
    private let quiet: Float
    /// Above this, something soft is heard: a fading word or a breath.
    private let soft: Float
    private let isReliable: Bool

    init(_ track: LoudnessTrack?, words: [HeardWord]) {
        guard let track, !track.decibels.isEmpty else {
            (self.track, quiet, soft, isReliable) = (nil, 0, 0, false)
            return
        }
        let sorted = track.decibels.sorted()
        let floor = sorted[sorted.count / 10]
        let spoken = words.flatMap { track.values(in: $0.range) }.sorted()
        let speech = spoken.isEmpty ? sorted[sorted.count * 9 / 10] : Self.voice(in: spoken, floor: floor)
        self.track = track
        quiet = floor + max(6, (speech - floor) * 0.3)
        let limit = quiet, room = sorted.prefix { $0 <= limit }
        soft = min(quiet, room[room.count / 2] + 4)
        // In a loud room the gap between voice and background is too small to mean anything.
        isReliable = speech - floor >= 12
    }

    /// How loud the voice usually is. Some recognisers stretch every word over the pause beside it, so the silence inside the words
    /// is left out. Otherwise a quiet room with long pauses looks like a loud one.
    private static func voice(in spoken: [Float], floor: Float) -> Float {
        let loud = spoken.drop { $0 <= floor + 6 }
        return loud.count * 10 >= spoken.count ? loud[loud.startIndex + loud.count / 2] : spoken[spoken.count / 2]
    }

    func isQuiet(_ range: MediaRange) -> Bool {
        guard isReliable, let track else { return false }
        return track.values(in: range).allSatisfy { $0 <= quiet }
    }

    /// Where a word is really said, when the times it came with take in a silence. A word too soft to hear keeps its times.
    func heard(in range: MediaRange) -> MediaRange {
        guard isReliable, let track else { return range }
        let step = track.step.seconds, values = track.values(in: range)
        var runs: [Range<Int>] = []
        for index in values.indices where values[index] > quiet {
            if let last = runs.last, last.upperBound == index { runs[runs.count - 1] = last.lowerBound..<(index + 1) } else { runs.append(index..<(index + 1)) }
        }
        // A click in the middle of a silence isn't part of the word.
        let isolated = 0.1, click = 0.04
        runs = runs.enumerated().filter { position, run in
            guard Double(run.count) * step <= click + 0.001, run.lowerBound > values.startIndex, run.upperBound < values.endIndex else { return true }
            let before = position > 0 ? run.lowerBound - runs[position - 1].upperBound : run.lowerBound - values.startIndex
            let after = position + 1 < runs.count ? runs[position + 1].lowerBound - run.upperBound : values.endIndex - run.upperBound
            return Double(min(before, after)) * step < isolated
        }.map(\.element)
        // The tail of the word before, or the first sound of the next one, with a pause between it and this word. The words it
        // belongs to look after it.
        let crumb = 0.12, apart = 0.3
        if runs.count > 1, runs[0].lowerBound == values.startIndex, Double(runs[0].count) * step <= crumb + 0.001,
           Double(runs[1].lowerBound - runs[0].upperBound) * step >= apart { runs.removeFirst() }
        if runs.count > 1, let last = runs.last, last.upperBound == values.endIndex, Double(last.count) * step <= crumb + 0.001,
           Double(last.lowerBound - runs[runs.count - 2].upperBound) * step >= apart { runs.removeLast() }
        guard let first = runs.first, let last = runs.last else { return range }
        // The softest part of a sound is too quiet to see, so a little is left around it. Shorter silences belong to the word.
        let margin = MediaTime.milliseconds(60), silence = MediaTime.milliseconds(150)
        let begins = MediaTime(rounding: Double(first.lowerBound) * step), ends = MediaTime(rounding: Double(last.upperBound) * step)
        let start = begins - range.start >= silence ? begins - margin : range.start
        let end = range.end - ends >= silence ? ends + margin : range.end
        return end > start ? MediaRange(start: start, end: end) : range
    }

    /// The share of a stretch with clear sound in it.
    func activity(in range: MediaRange) -> Double {
        guard isReliable, let values = track?.values(in: range), !values.isEmpty else { return 0 }
        return Double(values.filter { $0 > quiet }.count) / Double(values.count)
    }

    /// Where a line stops being heard, and where to cut after it. A voice fades, so some quiet always stays.
    func end(of word: MediaRange, notAfter limit: MediaTime, tuning: CutTuning) -> (sound: MediaTime, edge: MediaTime) {
        let spare = word.end + tuning.tail
        guard isReliable, let track else { return (word.end, min(spare, limit)) }
        let (first, last) = (steps(to: word.start), steps(to: min(limit, word.end + tuning.longestTail)))
        var sound: Int?
        for index in first..<max(first, last) where track.decibels[index] > quiet {
            // After the word, only sound that carries straight on from it belongs to it.
            let isApart = sound.map { time(index) - time($0 + 1) > .milliseconds(100) } ?? (time(index) >= spare)
            if time(index) >= word.end, isApart { break }
            sound = index
        }
        // A word too soft to hear keeps its times and all the room it had.
        guard let sound else { return (word.end, min(spare, limit)) }
        var edge = sound + 1
        while edge < track.decibels.count, time(edge) < time(sound + 1) + tuning.clearTail, track.decibels[edge] > soft { edge += 1 }
        return (time(sound + 1), min(max(word.end, time(edge) + tuning.clearTail), limit))
    }

    /// Where a line starts being heard, and where to cut before it. A breath just before it stays with it.
    func start(of word: MediaRange, notBefore limit: MediaTime, tuning: CutTuning) -> (sound: MediaTime, edge: MediaTime) {
        let spare = word.start - tuning.lead
        guard isReliable, let track else { return (word.start, max(spare, limit)) }
        let (first, last) = (steps(to: max(limit, spare - tuning.lead)), steps(to: word.end))
        var sound: Int?
        for index in (first..<max(first, last)).reversed() where track.decibels[index] > quiet {
            let isApart = sound.map { time($0) - time(index + 1) > .milliseconds(40) } ?? (time(index) < spare)
            if time(index) < word.start, isApart { break }
            sound = index
        }
        guard let sound else { return (word.start, max(spare, limit)) }
        let edge = min(word.start, time(sound) - tuning.clearLead)
        let earliest = max(limit, time(sound) - tuning.longestBreath)
        return (time(sound), max(limit, breath(before: edge, notBefore: earliest).map { $0 - .milliseconds(20) } ?? edge))
    }

    /// The start of a breath: soft sound that lasts, clearly above the room. One that began too long ago is cut at its quietest moment.
    private func breath(before edge: MediaTime, notBefore earliest: MediaTime) -> MediaTime? {
        guard let track else { return nil }
        let (first, last) = (steps(to: earliest), steps(to: edge))
        guard last - first >= 4 else { return nil }
        let isSoft = (first..<last).map { track.decibels[$0] > soft }
        var (begins, length) = (last, 0)
        var index = last - 1
        while index >= first {
            let end = index
            // One quiet step in the middle is still the same breath.
            while index >= first, isSoft[index - first] || (index > first && index < end && isSoft[index - first - 1]) { index -= 1 }
            if end - index >= 4 { (begins, length) = (index + 1, length + end - index) }
            index -= 1
        }
        guard length > 0 else { return nil }
        guard begins == first else { return time(begins) }
        let quietest = (first..<last).min { track.decibels[$0] < track.decibels[$1] } ?? first
        return time(quietest)
    }

    private func steps(to time: MediaTime) -> Int {
        guard let track else { return 0 }
        return min(track.decibels.count, max(0, Int((time.seconds / track.step.seconds + 0.001).rounded(.down))))
    }
    private func time(_ index: Int) -> MediaTime { MediaTime(rounding: Double(index) * (track?.step.seconds ?? 0)) }
}
