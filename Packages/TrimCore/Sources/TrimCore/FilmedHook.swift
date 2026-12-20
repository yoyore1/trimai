import Foundation

public enum HookTag {}
public typealias HookID = EntityID<HookTag>

/// A first line filmed later. It can stand in for the one the video started with, and nothing after it changes.
public struct FilmedHook: Hashable, Codable, Sendable, Identifiable {
    public let id: HookID
    public internal(set) var segments: [SegmentID]
    /// What this hook replaces, when that's more than the first line because it says some of the next ones itself. Nil follows the other hooks.
    public internal(set) var replaces: [HookLine]?
}

/// A line at the start of the video that a new hook would replace. It is hidden while another hook plays, never deleted.
public struct HookLine: Hashable, Codable, Sendable {
    public let asset: AssetID
    public let range: MediaRange

    public init(asset: AssetID, range: MediaRange) { (self.asset, self.range) = (asset, range) }
}

public struct HookLines: Hashable, Codable, Sendable {
    public internal(set) var filmed: [FilmedHook] = []
    /// Nil plays the hook the video was filmed with.
    public internal(set) var chosen: HookID?
    public internal(set) var replaced: [HookLine] = []

    /// The lines that are left out while this hook plays.
    public func replaced(by id: HookID?) -> [HookLine] { filmed.first { $0.id == id }?.replaces ?? replaced }
}

/// Any hook that can start this video.
public enum HookChoice: Hashable, Sendable {
    /// One of the takes that were filmed with the video.
    case take(SegmentID)
    /// The only one filmed with the video.
    case first
    case filmed(HookID)
}

/// One sentence near the start, for marking what a new hook replaces.
public struct HookCandidate: Hashable, Sendable, Identifiable {
    public let line: HookLine
    public let segmentID: SegmentID
    public let text: String
    public let words: [Word]
    public var id: MediaRange { line.range }
}

extension EditState {
    /// The new hook on screen, if there is one.
    public var chosenHook: FilmedHook? { hooks.flatMap { hooks in hooks.filmed.first { $0.id == hooks.chosen } } }

    /// What a hook plays, without what was cut from it.
    public func played(of hook: HookID) -> [SegmentID] {
        (hooks?.filmed.first { $0.id == hook }?.segments ?? []).filter { edits[$0]?.choice != .removed }
    }

    func filmedHook(with id: SegmentID) -> FilmedHook? { hooks?.filmed.first { $0.segments.contains(id) } }

    /// What the new hook hides from one moment.
    func hidden(_ segment: SourceSegment, in material: SourceMaterial) -> [MediaRange] {
        guard let hooks, hooks.chosen != nil, filmedHook(with: segment.id) == nil else { return [] }
        let replaced = hooks.replaced(by: hooks.chosen)
        let lines = replaced.filter { $0.asset == segment.assetID && $0.range.overlaps(segment.range) }.map(\.range)
        if !lines.isEmpty { return lines }
        // Another take of a replaced line is the same line.
        guard let take = material.take(including: segment.id), let group = material.takeGroup(containing: take) else { return [] }
        let isReplaced = group.takes.contains { other in
            other != take && material.line(ofTake: other).contains { line in replaced.contains { $0.asset == line.assetID && $0.range.overlaps(line.range) } }
        }
        return isReplaced ? [segment.range] : []
    }

    public func isReplacedByHook(_ range: MediaRange, of id: SegmentID, in material: SourceMaterial) -> Bool {
        guard let segment = material.segment(id) else { return false }
        return hidden(segment, in: material).contains { $0.overlaps(range) }
    }

    private var withFirstHook: EditState {
        var state = self
        state.hooks?.chosen = nil
        return state
    }

    /// The first sentences of the video as it was filmed, so the creator can say which of them are the hook. The last one is never offered,
    /// because a new hook has to lead into something.
    public func hookCandidates(in material: SourceMaterial, limit: Int = 8) -> [HookCandidate] {
        let state = withFirstHook
        var heard = state.sentences(in: material).filter { $0.isInCut && filmedHook(with: $0.segmentID) == nil }
        let timeline = state.timeline(in: material)
        if heard.isEmpty {
            // Nobody talks, or the words couldn't be read. Whole parts are the next best thing.
            return state.parts(in: material).dropLast().prefix(limit).compactMap { part in
                material.segment(part.segmentID).map { HookCandidate(line: HookLine(asset: $0.assetID, range: part.clip.source), segmentID: $0.id, text: $0.title, words: []) }
            }
        }
        func start(_ sentence: SpokenSentence) -> MediaTime { timeline.keptWords(in: material).first { sentence.heard.contains($0.word.id) }?.range.start ?? .zero }
        heard = heard.map { (start($0), $0) }.sorted { $0.0 < $1.0 }.map(\.1)
        return heard.dropLast().prefix(limit).compactMap { sentence in
            material.segment(sentence.segmentID).map { HookCandidate(line: HookLine(asset: $0.assetID, range: sentence.range), segmentID: $0.id, text: sentence.text,
                                                                       words: $0.words.filter { sentence.range.contains($0.range) }) }
        }
    }

    /// What Pip thinks the hook is. Several takes of the first line show exactly where it ends. Otherwise it's one sentence, and a word or
    /// two such as "Stop." counts together with what follows it.
    public func suggestedHook(in material: SourceMaterial) -> [HookLine] {
        let candidates = hookCandidates(in: material)
        guard let first = candidates.first else { return [] }
        if let group = material.opening, group.takes.count > 1, let take = material.take(including: first.segmentID), group.takes.contains(take) {
            let line = Set(material.line(ofTake: take).map(\.id))
            return candidates.prefix { line.contains($0.segmentID) }.map(\.line)
        }
        let isShort = SpokenText.tokens(first.text).count <= 2
        return candidates.prefix(isShort ? 2 : 1).map(\.line)
    }

    /// What follows the old hook but is also said in the new one. Without this the viewer would hear it twice.
    func repeated(by segments: [SourceSegment], after replaced: [HookLine], in material: SourceMaterial) -> [HookLine] {
        let new = SpokenText.tokens(segments.map(\.transcript).joined(separator: " "))
        let next = hookCandidates(in: material).drop { candidate in replaced.contains { $0.asset == candidate.line.asset && $0.range.overlaps(candidate.line.range) } }
        var found: [HookLine] = []
        // Only lines that come straight after the hook. The same words much later are said again on purpose.
        for candidate in next {
            let old = SpokenText.tokens(candidate.text)
            if SpokenText.says(new, old) { found.append(candidate.line); continue }
            // The new hook can also stop in the middle of an old sentence. Then the rest of that sentence carries on from there.
            guard let start = SpokenText.handover(from: new, to: candidate.words.map(\.text)), material.takeGroup(containing: material.take(including: candidate.segmentID) ?? candidate.segmentID) == nil else { break }
            let cut = candidate.words[start - 1].range.end.halfway(to: candidate.words[start].range.start)
            found.append(HookLine(asset: candidate.line.asset, range: MediaRange(start: candidate.line.range.start, end: cut)))
            break
        }
        return found
    }

    /// Every hook there is, in the order it was filmed.
    public func hookChoices(in material: SourceMaterial) -> [HookChoice] {
        let takes = (material.opening?.takes ?? []).map(HookChoice.take)
        return (takes.count > 1 ? takes : [.first]) + (hooks?.filmed ?? []).map { .filmed($0.id) }
    }

    public func currentHook(in material: SourceMaterial) -> HookChoice {
        if let hook = chosenHook { return .filmed(hook.id) }
        if let group = material.opening, group.takes.count > 1, let take = chosenTakes[group.id] { return .take(take) }
        return .first
    }

    /// The edits that put this hook at the start.
    public func using(_ hook: HookChoice, in material: SourceMaterial) -> [EditOperation] {
        switch hook {
        case .filmed(let id): [.chooseHook(id)]
        case .first: [.chooseHook(nil)]
        case .take(let take):
            material.takeGroup(containing: take).map { group in
                let locked = chosenTakes[group.id].flatMap { $0 != take && isProtected($0) ? $0 : nil }
                return [locked.map(EditOperation.unlock), .chooseHook(nil), .chooseTake(group: group.id, take: take)].compactMap { $0 }
            } ?? []
        }
    }

    /// The edits that bring a moment into the cut, whatever keeps it out: another take, another hook, or a cut.
    public func bringingBack(_ id: SegmentID, in material: SourceMaterial) -> [EditOperation] {
        if let hook = filmedHook(with: id), hook.id != hooks?.chosen { return [.chooseHook(hook.id)] }
        if let take = material.take(including: id), let group = material.takeGroup(containing: take), chosenTakes[group.id] != take {
            return [.chooseTake(group: group.id, take: take)]
        }
        return [.restoreRange(id)]
    }

    mutating func chooseHook(_ id: HookID?) throws {
        guard id != nil || hooks != nil else { return }
        guard hooks != nil, id == nil || hooks?.filmed.contains(where: { $0.id == id }) == true else { throw EditError.unknownHook }
        if let hook = hooks?.filmed.first(where: { $0.id == id }), id != hooks?.chosen {
            // Wherever its parts were before, a hook starts the video.
            let parts = hook.segments.map(TimelineSlot.segment)
            order = parts.filter(order.contains) + order.filter { !parts.contains($0) }
        }
        hooks?.chosen = id
    }

    /// Brings back one line the new hook had replaced, and leaves the new hook where it is.
    mutating func unhide(_ range: MediaRange, of segment: SourceSegment) {
        func isBack(_ line: HookLine) -> Bool { line.asset == segment.assetID && line.range.overlaps(range) }
        if let index = hooks?.filmed.firstIndex(where: { $0.id == hooks?.chosen && $0.replaces != nil }) {
            hooks?.filmed[index].replaces?.removeAll(where: isBack)
        } else { hooks?.replaced.removeAll(where: isBack) }
    }

    func validateHooks(in material: SourceMaterial) throws {
        guard let hooks else { return }
        let segments = hooks.filmed.flatMap(\.segments)
        guard Set(segments).count == segments.count, Set(hooks.filmed.map(\.id)).count == hooks.filmed.count else { throw EditError.invalidProject("A hook is there twice") }
        for id in segments where material.segment(id) == nil { throw EditError.unknownSegment(id) }
        if let chosen = hooks.chosen, !hooks.filmed.contains(where: { $0.id == chosen }) { throw EditError.unknownHook }
        for line in hooks.replaced + hooks.filmed.flatMap({ $0.replaces ?? [] }) {
            guard let asset = material.asset(line.asset), line.range.isValid, line.range.end <= asset.duration else { throw EditError.outOfBounds("hook") }
            let words = material.segments.filter { $0.assetID == line.asset }.flatMap(\.words)
            if let word = words.first(where: { $0.range.overlaps(line.range) && !line.range.contains($0.range) }) { throw EditError.cutsThroughWord(word.id) }
        }
    }
}

extension FirstCut {
    /// This cut as a hook for another video: its lines, the pauses between them, and what was left out, which can still be brought back.
    public var hook: [SourceSegment] {
        let kept = Set(state.timeline(in: material).segmentIDs)
        let end = material.segments.last { kept.contains($0.id) && $0.kind == .speech }?.range.end
        let parts = material.segments.map { part -> SourceSegment in
            let reason: CutReason? = if let end, part.kind != .speech, part.range.start >= end {
                // The video goes on right after the last line, so what's filmed there is a hand reaching for the phone.
                .deadAir
            } else if part.kind == .silence {
                state.edits[part.id]?.reason
            } else {
                kept.contains(part.id) ? nil : state.edits[part.id]?.reason ?? .restart
            }
            return SourceSegment(id: part.id, assetID: part.assetID, range: part.range, kind: part.kind, title: part.title, words: part.words,
                                 quiet: part.quiet, leftOut: reason)
        }
        return parts
    }
}

extension ProjectDocument {
    /// Adds a newly filmed first line beside the ones there are. What plays doesn't change until somebody picks it.
    @discardableResult
    public mutating func addHook(_ asset: SourceAsset, segments: [SourceSegment]) throws -> HookID {
        let id = HookID("\(asset.id)")
        try add(asset, segments: segments, summary: "Filmed another hook") { state, material in
            var hooks = state.hooks ?? HookLines()
            hooks.filmed.append(FilmedHook(id: id, segments: segments.map(\.id)))
            state.hooks = hooks
            state.order.insert(contentsOf: segments.map { .segment($0.id) }, at: 0)
            for segment in segments {
                if let reason = segment.leftOut {
                    state.edits[segment.id] = SegmentEdit(choice: .removed, author: .automatic, reason: reason)
                } else if segment.kind != .silence {
                    // Pauses follow the pace, like everywhere else.
                    state.edits[segment.id] = SegmentEdit(choice: .kept, author: .creator)
                }
            }
            // Decided once. After that the marked lines are the creator’s.
            if hooks.filmed.count == 1 {
                let lines = state.suggestedHook(in: material)
                state.hooks?.replaced = lines
            }
            let replaced = state.hooks?.replaced ?? []
            let repeated = state.repeated(by: segments.filter { $0.leftOut == nil }, after: replaced, in: material)
            if !repeated.isEmpty, let index = state.hooks?.filmed.firstIndex(where: { $0.id == id }) { state.hooks?.filmed[index].replaces = replaced + repeated }
        }
        return id
    }

    /// Which hook is in the cut, counting from one. Nil when only one was filmed.
    public var hook: (number: Int, count: Int)? {
        let all = state.hookChoices(in: material)
        guard all.count > 1, let index = all.firstIndex(of: state.currentHook(in: material)) else { return nil }
        return (index + 1, all.count)
    }
}

extension SourceMaterial {
    /// What is said in a hook. Nil when there are no words in it.
    public func words(of hook: HookChoice, in state: EditState) -> String? {
        let said: String = switch hook {
        case .take(let take): transcript(ofTake: take)
        case .filmed(let id): state.played(of: id).compactMap(segment).map(\.transcript).filter { !$0.isEmpty }.joined(separator: " ")
        case .first:
            state.hookCandidates(in: self).filter { candidate in (state.hooks?.replaced ?? state.suggestedHook(in: self)).contains(candidate.line) }
                .map(\.text).joined(separator: " ")
        }
        return said.isEmpty ? nil : said
    }
}
