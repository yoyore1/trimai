import Foundation

/// A change the creator can play before saying yes. Nothing is applied until they do.
public struct PipSuggestion: Hashable, Sendable, Identifiable {
    public let title: String
    public let note: String?
    public let proposal: Proposal
    public var id: String { title + (note ?? "") }

    public init(title: String, note: String? = nil, proposal: Proposal) {
        self.title = title
        self.note = note
        self.proposal = proposal
    }
}

public enum PipReply: Hashable, Sendable {
    case suggestion(PipSuggestion)
    /// More than one thing fits, so the creator picks.
    case choose(String, [PipSuggestion])
    /// Why nothing needs changing, or why it can't be.
    case answer(String)
    case undo
    case notUnderstood
}

/// Understands everyday editing requests on the phone, without sending anything anywhere. It can only suggest the
/// engine's own edits, and it asks rather than guess when a request could mean two things.
public struct PipInterpreter {
    private let project: ProjectDocument
    private let timeline: Timeline
    private let material: SourceMaterial
    private let state: EditState

    public init(project: ProjectDocument) {
        self.project = project
        timeline = project.timeline
        material = project.material
        state = project.state
    }

    public func reply(to request: String) -> PipReply {
        let words = SpokenText.tokens(request)
        guard !words.isEmpty else { return .notUnderstood }
        let said = Set(words)
        func says(_ options: String...) -> Bool { options.contains(where: said.contains) }
        func saysPhrase(_ phrase: String) -> Bool { " \(words.joined(separator: " ")) ".contains(" \(phrase) ") }

        if words == ["undo"] || saysPhrase("undo that") || saysPhrase("undo this") || saysPhrase("go back") { return .undo }
        let removes = says("remove", "cut", "delete", "drop", "lose", "hide", "without", "kill", "skip", "trim")
            || saysPhrase("take out") || saysPhrase("take off") || saysPhrase("get rid") || saysPhrase("turn off")
        let restores = says("restore", "keep", "include", "readd") || saysPhrase("bring back") || saysPhrase("put back")
            || saysPhrase("add back") || (says("bring", "put", "add") && says("back"))

        if says("caption", "captions", "subtitle", "subtitles") { return captions(says, isOff: removes || says("off", "no")) }
        if let limit = length(in: words), !says("at") || says("make", "under", "less", "shorter", "below", "max") {
            return shorten(to: limit)
        }
        if says("zoom", "closer") || saysPhrase("punch in") { return zoom(words, isOut: says("out", "off") || removes) }
        if says("hook", "hooks", "opening", "openings", "opener", "intro", "take") || saysPhrase("first line") {
            return opening(words, says, removes: removes)
        }
        if says("um", "ums", "uh", "uhs", "filler", "fillers") { return fillers() }
        if says("pause", "pauses", "gap", "gaps", "silence", "silences", "pace", "tighten", "tighter", "snappier",
                "faster", "slower", "breathe", "breathing") {
            let slower = says("slower", "longer", "breathe", "breathing", "relaxed", "relax", "looser", "more") && !says("tighter")
            return pace(slower: slower)
        }
        if restores { return restore(words) }
        if removes { return remove(words, isEverywhere: says("where", "every", "everywhere", "all", "any", "mention", "mentions")) }
        if says("shorter", "short") { return pace(slower: false) }
        return .notUnderstood
    }

    // MARK: Simple requests

    private func suggest(_ title: String, _ operations: [EditOperation], note: String? = nil) -> PipReply {
        guard let suggestion = checked(title, operations, note: note) else {
            return .answer("That would leave nothing in the video.")
        }
        return .suggestion(suggestion)
    }

    /// Only offers edits the engine would accept.
    private func checked(_ title: String, _ operations: [EditOperation], note: String? = nil) -> PipSuggestion? {
        let proposal = Proposal(baseRevision: project.version.currentRevisionID, operations: operations)
        guard (try? project.preview(proposal)) != nil else { return nil }
        return PipSuggestion(title: title, note: note, proposal: proposal)
    }

    private func captions(_ says: (String...) -> Bool, isOff: Bool) -> PipReply {
        for (placement, name) in [(CaptionPlacement.top, "top"), (.middle, "middle"), (.bottom, "bottom")] where says(name) {
            return suggest("Captions at the \(name)", [.setCaptions(true), .setCaptionPlacement(placement)])
        }
        if isOff {
            return state.captions.isOn ? suggest("Captions off", [.setCaptions(false)]) : .answer("Captions are already off.")
        }
        guard !state.captions.isOn else { return .answer("Captions are already on.") }
        guard !timeline.keptWords(in: material).isEmpty else {
            return .answer("There are no words in this cut to caption.")
        }
        return suggest("Captions on", [.setCaptions(true)])
    }

    private func pace(slower: Bool) -> PipReply {
        let steps: [Pace] = [.relaxed, .natural, .tight]
        guard let index = steps.firstIndex(of: state.pace) else { return .notUnderstood }
        let next = index + (slower ? -1 : 1)
        guard steps.indices.contains(next) else {
            return .answer(slower ? "The pauses are already relaxed. Restore one in Cuts to play it in full."
                : "The pauses are already as tight as they go. Give me a length, like “under 30 seconds”.")
        }
        guard timeline != changed([.setPace(steps[next])])?.timeline(in: material) else {
            return .answer("There are no ordinary pauses left to change.")
        }
        return suggest(slower ? "More breathing room" : "Tighter pauses", [.setPace(steps[next])])
    }

    private func changed(_ operations: [EditOperation]) -> EditState? {
        try? state.applying(operations, origin: .proposal, material: material)
    }

    private func opening(_ words: [String], _ says: (String...) -> Bool, removes: Bool) -> PipReply {
        guard !removes else { return remove(words, isEverywhere: false) }
        var hooks = state.hookChoices(in: material)
        var index = hooks.firstIndex(of: state.currentHook(in: material)) ?? 0
        if hooks.count == 1, material.takeGroups.count == 1, let current = state.chosenTakes[material.takeGroups[0].id] {
            // The only line with several takes, even if it isn't the first one.
            hooks = material.takeGroups[0].takes.map(HookChoice.take)
            index = hooks.firstIndex(of: .take(current)) ?? 0
        }
        guard hooks.count > 1 else { return .answer("I only found one hook in this footage. You can film another one in Hooks.") }
        var wanted: Int?
        for (number, names) in [["1", "first", "original"], ["2", "second"], ["3", "third"], ["4", "fourth"]].enumerated()
        where names.contains(where: words.contains) { wanted = number }
        if says("last") { wanted = hooks.count - 1 }
        let target = wanted ?? (index + 1) % hooks.count
        guard hooks.indices.contains(target) else { return .answer("There are \(hooks.count) hooks in this footage.") }
        guard target != index else { return .answer("Hook \(target + 1) is already in.") }
        let edits = state.using(hooks[target], in: material)
        let locked = edits.compactMap { if case .unlock(let id) = $0 { id } else { nil } }
        guard locked.isEmpty else { return self.locked(locked) }
        return suggest("Use hook \(target + 1)", edits, note: material.words(of: hooks[target], in: state).map { "“\($0)”" })
    }

    private func fillers() -> PipReply {
        let fillers: Set<String> = ["um", "uh", "uhm", "umm", "er", "erm", "hmm"]
        let found = timeline.keptWords(in: material).filter {
            fillers.contains(SpokenText.tokens($0.word.text).joined()) && !state.isProtected($0.segmentID)
        }
        guard !found.isEmpty else { return .answer("I didn’t hear any ums in this cut.") }
        return suggest("Remove \(TimeText.count(found.count, "filler word"))", found.map { .cutRange($0.segmentID, $0.word.range) })
    }

    // MARK: Finding the moment someone means

    private static let connecting: Set<String> = ["the", "a", "an", "my", "i", "where", "when", "that", "this", "part", "bit", "to",
        "of", "in", "on", "it", "is", "me", "about", "say", "said", "saying", "mention", "mentions", "mentioned", "talk", "talking",
        "talked", "line", "lines", "please", "can", "you", "pip", "back", "bring", "put", "add", "restore", "keep", "include",
        "remove", "cut", "delete", "drop", "lose", "out", "take", "get", "rid", "off", "from", "video", "clip", "moment", "shot",
        "scene", "section", "trim", "skip", "zoom", "punch", "closer", "up", "and", "with", "everything", "every", "all", "any",
        "everywhere", "time", "at", "for", "just", "hide", "without", "word", "words", "sentence", "whole"]
    private static let quietWords: Set<String> = ["quiet", "silent", "demo", "demonstration", "broll", "product"]

    private enum Found {
        case moments([SegmentID])
        /// The request names something nobody said, and it might be one of the quiet moments.
        case maybeQuiet([SegmentID])
        case nothing
    }

    private func find(_ words: [String], among candidates: [SourceSegment]) -> Found {
        func stem(_ word: String) -> String { word.count > 3 && word.hasSuffix("s") ? String(word.dropLast()) : word }
        let wanted = words.filter { !Self.connecting.contains($0) }.map(stem)
        guard !wanted.isEmpty else { return .nothing }
        let quiet = candidates.filter { $0.kind == .action }
        if wanted.contains(where: Self.quietWords.contains), !quiet.isEmpty { return .moments(quiet.map(\.id)) }
        let scored = candidates.map { segment -> (SegmentID, Double) in
            let known = Set((SpokenText.tokens(segment.title) + SpokenText.tokens(segment.transcript)).map(stem))
            return (segment.id, Double(wanted.filter(known.contains).count) / Double(wanted.count))
        }
        let best = scored.map(\.1).max() ?? 0
        if best >= 0.6 { return .moments(scored.filter { $0.1 == best }.map(\.0)) }
        return quiet.isEmpty ? .nothing : .maybeQuiet(quiet.map(\.id))
    }

    private var inCut: [SourceSegment] {
        Array(Set(timeline.segmentIDs)).compactMap(material.segment).filter { $0.kind != .silence }
            .sorted { (timeline.clip(for: $0.id)?.start ?? .zero) < (timeline.clip(for: $1.id)?.start ?? .zero) }
    }

    private func name(_ id: SegmentID) -> String {
        guard let segment = material.segment(id) else { return "that moment" }
        return segment.words.isEmpty ? "\(segment.title) at \(TimeText.clock(segment.range.start))" : "“\(segment.title)”"
    }

    private func locked(_ ids: [SegmentID]) -> PipReply {
        .answer("You locked \(ids.map(name).joined(separator: " and ")). Unlock it in Cuts first.")
    }

    private func options(_ prompt: String, _ ids: [SegmentID], verb: String,
                         _ operation: (SegmentID) -> EditOperation) -> PipReply {
        let choices = ids.prefix(6).compactMap { checked("\(verb) \(name($0))", [operation($0)]) }
        return choices.isEmpty ? .answer("I couldn’t find that in this footage.") : .choose(prompt, choices)
    }

    private func restore(_ words: [String]) -> PipReply {
        let missing = material.segments.filter { segment in
            guard segment.kind != .silence, timeline.clip(for: segment.id) == nil else { return false }
            let group = material.takeGroup(containing: segment.id)
            return group == nil || state.chosenTakes[group!.id] == segment.id
        }
        switch find(words, among: missing) {
        case .moments(let ids) where ids.count == 1: return suggest("Bring back \(name(ids[0]))", [.restoreRange(ids[0])])
        case .moments(let ids): return options("Which one should come back?", ids, verb: "Bring back") { .restoreRange($0) }
        case .maybeQuiet(let ids):
            return options("I can’t see what’s in the picture. Is it one of these?", ids, verb: "Bring back") { .restoreRange($0) }
        case .nothing: break
        }
        // "Keep the pour" when it is already in means "don't lose it".
        if case .moments(let ids) = find(words, among: inCut) {
            let open = ids.filter { !state.isProtected($0) }
            if open.isEmpty { return .answer("It’s already in, and locked so it stays.") }
            return suggest("Lock \(open.map(name).joined(separator: " and "))", open.map { .keepRange($0) },
                           note: "It’s already in. This keeps it there.")
        }
        return .answer("I couldn’t find that in this footage.")
    }

    private func remove(_ words: [String], isEverywhere: Bool) -> PipReply {
        let candidates = inCut
        if words.contains("last"), let last = candidates.last(where: { !$0.words.isEmpty }) {
            return state.isProtected(last.id) ? locked([last.id]) : suggest("Remove \(name(last.id))", [.removeRange(last.id)])
        }
        switch find(words, among: candidates) {
        case .moments(let ids):
            let open = ids.filter { !state.isProtected($0) }
            guard !open.isEmpty else { return locked(ids) }
            if open.count == 1 { return suggest("Remove \(name(open[0]))", [.removeRange(open[0])]) }
            let single = open.prefix(5).compactMap { checked("Remove \(name($0))", [.removeRange($0)]) }
            let all = checked("Remove all \(open.count)", open.map { .removeRange($0) })
            return .choose("That comes up \(open.count) times. Which should go?",
                           isEverywhere ? [all].compactMap { $0 } + single : single + [all].compactMap { $0 })
        case .maybeQuiet(let ids):
            return options("I can’t see what’s in the picture. Is it one of these?", ids.filter { !state.isProtected($0) },
                           verb: "Remove") { .removeRange($0) }
        case .nothing: return .answer("I couldn’t find that in this cut.")
        }
    }

    private func zoom(_ words: [String], isOut: Bool) -> PipReply {
        let candidates = inCut
        if isOut {
            let zoomed = candidates.map(\.id).filter { state.edits[$0]?.zoom != nil }
            return zoomed.isEmpty ? .answer("Nothing is zoomed in.") : suggest("Remove the zoom", zoomed.map { .zoom($0, nil) })
        }
        func zoomIn(_ id: SegmentID) -> EditOperation { .zoom(id, Zoom(percent: 125)) }
        let isHook = !Set(words).isDisjoint(with: ["hook", "opening", "opener", "intro"])
        if isHook, let first = timeline.clips.first(where: { clip in candidates.contains { $0.id == clip.segmentID } }) {
            return suggest("Zoom in on the hook", [zoomIn(first.segmentID)])
        }
        if case .moments(let ids) = find(words, among: candidates) {
            if ids.count == 1 { return suggest("Zoom in on \(name(ids[0]))", [zoomIn(ids[0])]) }
            return options("Which shot?", ids, verb: "Zoom in on", zoomIn)
        }
        return options("Which shot should I zoom in on?", candidates.map(\.id), verb: "Zoom in on", zoomIn)
    }

    // MARK: Hitting a length

    private func length(in words: [String]) -> MediaTime? {
        for (index, word) in words.enumerated() {
            guard let number = Int64(word), number > 0, number < 3600, index + 1 < words.count else { continue }
            if ["second", "seconds", "sec", "secs", "s"].contains(words[index + 1]) { return .seconds(number) }
            if ["minute", "minutes", "min", "mins", "m"].contains(words[index + 1]) { return .seconds(number * 60) }
        }
        return nil
    }

    /// Squeezes pauses, then quiet moments, and only then asks which line can go. It never picks a line by itself.
    private func shorten(to limit: MediaTime) -> PipReply {
        guard timeline.duration >= limit else { return .answer("It’s already \(TimeText.clock(timeline.duration)).") }
        func duration(_ operations: [EditOperation]) -> MediaTime {
            changed(operations)?.timeline(in: material).duration ?? timeline.duration
        }
        let goal = "Under \(TimeText.clock(limit))"
        var operations: [EditOperation] = []
        var done: [String] = []
        if state.pace != .tight, duration([.setPace(.tight)]) < timeline.duration {
            operations.append(.setPace(.tight))
            done.append("tighter pauses")
        }
        for segment in inCut where segment.kind == .action && duration(operations) >= limit {
            let range = state.edits[segment.id]?.trim ?? segment.range
            guard !state.isProtected(segment.id), range.duration > .seconds(2), state.edits[segment.id]?.holes.isEmpty != false
            else { continue }
            operations.append(.trimRange(segment.id, to: MediaRange(start: range.start, end: range.start + .seconds(2))))
            done.append("a shorter quiet moment at \(TimeText.clock(timeline.clip(for: segment.id)?.start ?? .zero))")
        }
        let reached = duration(operations)
        if reached < limit { return suggest(goal, operations, note: "With \(done.joined(separator: " and ")).") }

        // Lines the brief needs, the hook, and anything locked aren't on offer.
        let needed = Set(project.briefResults.compactMap { result -> SegmentID? in
            if case .found(let evidence?) = result.status { evidence.segmentID } else { nil }
        })
        let first = inCut.first?.id
        let lines = inCut.filter { $0.id != first && !needed.contains($0.id) && !state.isProtected($0.id) }
        let choices = lines.compactMap { line -> (MediaTime, PipSuggestion)? in
            let all = operations.filter { if case .trimRange(line.id, _) = $0 { false } else { true } } + [.removeRange(line.id)]
            let result = duration(all)
            let note = result < limit ? "Gets to \(TimeText.clock(result))" : "Gets to \(TimeText.clock(result)), still over"
            return checked("Lose \(name(line.id))", all, note: note).map { (result, $0) }
        }
        if !choices.isEmpty {
            // Offer the smallest loss that gets there. If nothing does, offer what gets closest.
            let enough = choices.filter { $0.0 < limit }.sorted { $0.0 > $1.0 }
            let rest = choices.filter { $0.0 >= limit }.sorted { $0.0 < $1.0 }
            let start = done.isEmpty ? "The pauses are already tight." : "I can get to \(TimeText.clock(reached)) with \(done.joined(separator: " and "))."
            return .choose("\(start) Which line can go?", (enough + rest).prefix(5).map(\.1))
        }
        let held = inCut.filter { state.isProtected($0.id) }.map { name($0.id) }
        let why = held.isEmpty ? "Everything left is the hook or needed for the brief."
            : "These are locked: \(held.joined(separator: ", ")). Unlock one to go shorter."
        guard !operations.isEmpty else { return .answer("\(TimeText.clock(timeline.duration)) is the shortest I can get. \(why)") }
        return suggest("Down to \(TimeText.clock(reached))", operations, note: "That’s the shortest I can get. \(why)")
    }
}
