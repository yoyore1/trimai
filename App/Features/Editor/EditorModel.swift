import SwiftUI
import TrimCore
import TrimMedia

/// One open project: its cut, its player and what the creator is looking at. Every change goes through the edit engine,
/// is saved, and then shows up in the player.
@MainActor @Observable
final class EditorModel {
    enum Sheet: Identifiable, Hashable {
        case pip, hooks, cuts, captions, brief, review
        var id: Self { self }
    }

    let player = CutPlayer()
    private(set) var project: ProjectDocument
    private(set) var isComparing = false
    private(set) var missing: [SourceAsset] = []
    var sheet: Sheet?
    let app: AppModel
    @ObservationIgnored private var afterSheet: (() -> Void)?

    init(project: ProjectDocument, app: AppModel) {
        self.project = project
        self.app = app
        refresh(at: nil)
    }

    /// For opening the camera from a sheet. Two things can't be presented at once.
    func leaveSheet(then next: @escaping () -> Void) { (afterSheet, sheet) = (next, nil) }

    func sheetDidClose() {
        let next = afterSheet
        afterSheet = nil
        next?()
    }

    var timeline: Timeline { project.timeline }
    var material: SourceMaterial { project.material }
    var state: EditState { project.state }

    // MARK: Changing the cut

    /// Returns false, with a plain reason on screen, when the engine refuses.
    @discardableResult
    func apply(_ operations: [EditOperation], _ summary: String, feedback: Feedback.Event? = .choice) -> Bool {
        change(feedback: feedback) { try $0.apply(operations, summary: summary) }
    }

    @discardableResult
    func accept(_ proposal: Proposal, _ summary: String) -> Bool {
        let base = project.version.currentRevisionID
        return change(feedback: .cut) { next in
            guard proposal.baseRevision == base else { throw EditError.staleRevision(expected: base, received: proposal.baseRevision) }
            // When this version was already saved, the suggestion lands in its new copy, which starts out identical.
            try next.accept(Proposal(baseRevision: next.version.currentRevisionID, operations: proposal.operations,
                                     preserve: proposal.preserve, requiresReview: proposal.requiresReview), summary: summary)
        }
    }

    func undo() { change(feedback: .choice, startsVersion: false) { try $0.undo() } }
    func redo() { change(feedback: .choice, startsVersion: false) { try $0.redo() } }

    func makeVersion() {
        change(feedback: nil, startsVersion: false) { try $0.makeVersion() }
        app.say("Version \(project.version.number) started")
    }

    func rename(_ title: String) {
        app.rename(project.id, to: title)
        project = app.project(project.id) ?? project
    }

    @discardableResult
    private func change(feedback: Feedback.Event?, startsVersion: Bool = true, _ edit: (inout ProjectDocument) throws -> Void) -> Bool {
        var next = project
        let before = Set(project.openReviewItems.map(\.id))
        do {
            // The saved file keeps its own edit. Changes go into a new version.
            if startsVersion, next.isCurrentRevisionSaved { try next.makeVersion() }
            try edit(&next)
        } catch {
            app.say(Self.words(for: error))
            return false
        }
        guard startsVersion ? next.state != project.state : next != project else { return true }
        let startedVersion = next.versions.count > project.versions.count
        let instant = self.instant
        guard app.save(next) else { return false }
        project = next
        let hasNewProblem = next.openReviewItems.contains { item in
            if case .requirement = item.kind { !before.contains(item.id) } else { false }
        }
        if hasNewProblem { Feedback.send(.missingLine) } else if let feedback { Feedback.send(feedback) }
        if startsVersion, startedVersion { app.say("Version \(next.version.number) started. Your saved video hasn’t changed.") }
        refresh(at: instant)
        return true
    }

    static func words(for error: Error) -> String {
        switch error as? EditError {
        case .protected: "That part is protected. Unlock it first."
        case .wouldRemoveEverything: "A video needs at least one part."
        case .cutsThroughWord: "That would cut a word in half. Move the edge a little."
        case .staleRevision: "The edit has changed since. Ask again."
        case .nothingToUndo: "Nothing to undo."
        case .nothingToRedo: "Nothing to redo."
        case .notInCut: "That part isn’t in the cut."
        default: "That change doesn’t fit this cut."
        }
    }

    /// Picks up changes made elsewhere, such as a pickup that was just filmed.
    func reload() {
        guard let latest = app.project(project.id), latest != project else { return }
        let instant = self.instant
        project = latest
        refresh(at: instant)
    }

    // MARK: Playing

    /// The moment of original footage on screen. It stays put while the edit around it changes.
    private var instant: (asset: AssetID, time: MediaTime)? {
        let now = MediaTime(rounding: player.time)
        guard isComparing else {
            return timeline.sourceTime(at: now) ?? timeline.clips.last.map { ($0.assetID, $0.source.end - .milliseconds(1)) }
        }
        return originals.last { $0.start <= now }.map { ($0.asset.id, now - $0.start) }
    }

    /// Where each original starts when they play one after another.
    private var originals: [(asset: SourceAsset, start: MediaTime)] {
        var cursor = MediaTime.zero
        return material.assets.filter { $0.origin != .pickup }.map { asset in
            defer { cursor += asset.duration }
            return (asset, cursor)
        }
    }

    private func position(of instant: (asset: AssetID, time: MediaTime)?) -> Double {
        guard let instant else { return 0 }
        if isComparing {
            return originals.first { $0.asset.id == instant.asset }.map { ($0.start + instant.time).seconds } ?? 0
        }
        if let exact = timeline.timelineTime(forSource: instant.time, in: instant.asset) { return exact.seconds }
        // That moment was cut, so go to the next thing that's still there.
        let next = timeline.clips.first { $0.assetID == instant.asset && $0.source.start >= instant.time }
        return next?.start.seconds ?? min(player.time, timeline.duration.seconds)
    }

    private func refresh(at instant: (asset: AssetID, time: MediaTime)?, play: Bool = false) {
        missing = app.missingFootage(in: project)
        guard missing.isEmpty else { return }
        let plan = isComparing ? RenderPlan.original(of: project, originals: app.original) : app.plan(for: project)
        player.load(plan, at: position(of: instant), play: play)
    }

    /// Switches to the untouched footage at the same instant, and back.
    func compare(_ isOn: Bool, play: Bool? = nil) {
        guard isOn != isComparing else { return }
        let (instant, wasPlaying) = (self.instant, player.isPlaying)
        isComparing = isOn
        Feedback.send(.choice)
        refresh(at: instant, play: play ?? wasPlaying)
    }

    /// About a second either side of a join, over and over.
    func audition(_ join: Join) { player.loop((join.time.seconds - 1)...(join.time.seconds + 1)) }

    func show(_ id: SegmentID) {
        compare(false, play: false)
        if let clip = timeline.clip(for: id) { player.scrub(to: clip.start.seconds) }
    }

    /// A stretch of the original, for playing evidence and checking cuts.
    func preview(_ segment: SourceSegment, range: MediaRange? = nil, title: String = "From the original") -> PreviewRequest? {
        guard let asset = material.asset(segment.assetID) else { return nil }
        return PreviewRequest(title: title, clips: [(app.original(asset), range ?? segment.range)], shape: state.shape)
    }

    func relink(_ url: URL) async -> Bool {
        for asset in missing where await app.relink(asset, with: url) {
            refresh(at: nil)
            return true
        }
        return false
    }
}

// MARK: Words for moments

extension SourceSegment {
    /// What was said, or a plain description when nobody was talking.
    var label: String {
        if !transcript.isEmpty { return "“\(transcript)”" }
        switch kind {
        case .silence: return "Pause"
        case .action, .speech: return title.isEmpty ? "Quiet moment" : title
        }
    }
}

extension SourceMaterial {
    /// Everything said in one take, with the pauses in it left out.
    func label(ofTake id: SegmentID) -> String {
        let words = transcript(ofTake: id)
        return words.isEmpty ? segment(id)?.label ?? "" : "“\(words)”"
    }
}

extension MomentReport {
    var statusText: String {
        switch status {
        case .kept: isProtected ? "In the cut · Protected" : "In the cut"
        case .shortened(let time): "Shortened to \(time.seconds.formatted(.number.precision(.fractionLength(1)))) s"
        case .removed(let reason):
            switch reason {
            case .pause: "Cut · Pause"
            case .deadAir: "Cut · Nothing happening"
            case .falseStart: "Cut · False start"
            case .restart: "Cut · Said again later"
            case .filler: "Cut · Filler"
            case nil: "Cut"
            }
        case .otherTake: "Another take is in the cut"
        }
    }
}
