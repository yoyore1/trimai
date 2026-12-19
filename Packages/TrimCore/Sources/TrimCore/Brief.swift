import Foundation

public struct Requirement: Hashable, Codable, Sendable {
    public enum Rule: Hashable, Codable, Sendable {
        case spoken(String)
        case neverSpoken(String)
        /// Strictly shorter than this.
        case shorterThan(MediaTime)
        case noLongerThan(MediaTime)
        case atLeast(MediaTime)
        case onScreen(String)
        case visual(String)
        /// Something the app can't check for itself.
        case other(String)
    }

    public let id: RequirementID
    public var title: String
    public var rule: Rule

    public init(id: RequirementID, title: String, rule: Rule) {
        self.id = id
        self.title = title
        self.rule = rule
    }
}

public struct Brief: Hashable, Codable, Sendable {
    public var requirements: [Requirement]
    /// What the creator pasted, kept so the list can be compared with it.
    public var sourceText: String?

    public init(requirements: [Requirement], sourceText: String? = nil) {
        self.requirements = requirements
        self.sourceText = sourceText
    }
}

public struct SpokenEvidence: Hashable, Sendable {
    public let segmentID: SegmentID
    /// In the original clip, so it can be played even when it isn't in the cut.
    public let source: MediaRange
}

public enum RequirementStatus: Hashable, Sendable {
    case found(SpokenEvidence?)
    /// `recovery` is where the missing line still exists in the original footage.
    case missing(recovery: SpokenEvidence?)
    /// Something the brief forbids is in the cut.
    case broken(SpokenEvidence)
    case checkManually(String)
    case confirmedByCreator
}

public struct RequirementResult: Hashable, Sendable {
    public let requirement: Requirement
    public let status: RequirementStatus

    public var needsAttention: Bool {
        switch status {
        case .found, .confirmedByCreator: false
        case .missing, .broken, .checkManually: true
        }
    }
}

public enum BriefChecker {
    /// Looks only at words still heard in the cut. Caption text is never evidence of speech.
    public static func results(for state: EditState, material: SourceMaterial) -> [RequirementResult] {
        guard let brief = state.brief else { return [] }
        let timeline = state.timeline(in: material)
        let cut = cutFingerprint(state, material: material)
        return brief.requirements.map { requirement in
            var status = check(requirement.rule, timeline: timeline, material: material, captions: state.captions)
            if case .checkManually = status, state.confirmations[requirement.id] == cut { status = .confirmedByCreator }
            return RequirementResult(requirement: requirement, status: status)
        }
    }

    /// Identifies what the viewer sees. A manual check expires when this changes.
    static func cutFingerprint(_ state: EditState, material: SourceMaterial) -> String {
        struct Seen: Encodable {
            let timeline: Timeline
            let captions: CaptionSettings
            let texts: [TextOverlay]?
            let inserts: [Insert]?
        }
        return StableHash.of(Seen(timeline: state.timeline(in: material), captions: state.captions, texts: state.texts, inserts: state.inserts))
    }

    private struct Heard {
        let word: Word
        let segmentID: SegmentID
    }

    private struct Match {
        let evidence: SpokenEvidence
        let isUncertain: Bool
        let isNegated: Bool
    }

    private static func check(_ rule: Requirement.Rule, timeline: Timeline, material: SourceMaterial,
                              captions: CaptionSettings) -> RequirementStatus {
        let phrase: String
        let mustBeSaid: Bool
        switch rule {
        case .shorterThan(let limit): return timeline.duration < limit ? .found(nil) : .missing(recovery: nil)
        case .noLongerThan(let limit): return timeline.duration <= limit ? .found(nil) : .missing(recovery: nil)
        case .atLeast(let limit): return timeline.duration >= limit ? .found(nil) : .missing(recovery: nil)
        case .onScreen(let text):
            // Captions are the only on-screen text the app can be sure of. A clean video has none.
            let shown = captions.isOn ? timeline.keptWords(in: material).map { kept in
                Heard(word: Word(id: kept.word.id, text: captions.corrections[kept.word.id] ?? kept.word.text,
                                 range: kept.word.range), segmentID: kept.segmentID)
            } : []
            let target = SpokenText.tokens(text)
            if !target.isEmpty, let match = find(target, in: shown).first { return .found(match.evidence) }
            return .checkManually("Look for this text on screen")
        case .visual: return .checkManually("Watch for this in the video")
        case .other: return .checkManually("Check this one yourself")
        case .spoken(let text): (phrase, mustBeSaid) = (text, true)
        case .neverSpoken(let text): (phrase, mustBeSaid) = (text, false)
        }

        let target = SpokenText.tokens(phrase)
        guard !target.isEmpty else { return .checkManually("This requirement has no words to listen for") }
        let kept = timeline.keptWords(in: material).map { Heard(word: $0.word, segmentID: $0.segmentID) }
        let matches = find(target, in: kept)
        let isUnclear = kept.contains { $0.word.isUncertain }

        if mustBeSaid {
            if let sure = matches.first(where: { !$0.isUncertain }) { return .found(sure.evidence) }
            if !matches.isEmpty { return .checkManually("The transcript isn't sure about this line") }
            let recovery = material.segments.lazy
                .compactMap { segment in
                    find(target, in: segment.words.map { Heard(word: $0, segmentID: segment.id) }).first?.evidence
                }.first
            if recovery == nil, isUnclear { return .checkManually("Some words in this cut were unclear") }
            return .missing(recovery: recovery)
        }
        if let plain = matches.first(where: { !$0.isUncertain && !$0.isNegated }) { return .broken(plain.evidence) }
        if !matches.isEmpty { return .checkManually("Listen to how this phrase is used") }
        return isUnclear ? .checkManually("Some words in this cut were unclear") : .found(nil)
    }

    private static let negations: Set<String> = ["not", "no", "never", "without", "dont", "doesnt", "isnt", "wont", "cant"]

    private static func find(_ target: [String], in heard: [Heard]) -> [Match] {
        let tokens = SpokenText.tokens(heard.map(\.word.text))
        guard tokens.count >= target.count else { return [] }
        return (0...(tokens.count - target.count)).compactMap { start -> Match? in
            let slice = tokens[start..<(start + target.count)]
            guard slice.map(\.text) == target, let from = slice.first?.words.lowerBound,
                  let to = slice.last?.words.upperBound else { return nil }
            let words = heard[from...to]
            guard let first = words.first,
                  let last = words.last(where: { $0.segmentID == first.segmentID }) else { return nil }
            let before = tokens[max(0, start - 3)..<start].map(\.text)
            return Match(
                evidence: SpokenEvidence(segmentID: first.segmentID,
                                         source: MediaRange(start: first.word.range.start, end: last.word.range.end)),
                isUncertain: words.contains { $0.word.isUncertain },
                isNegated: before.contains { negations.contains($0) })
        }
    }
}
