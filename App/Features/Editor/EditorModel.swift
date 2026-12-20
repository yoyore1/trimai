import SwiftUI
import TrimCore
import TrimMedia

/// One open project: its cut, its player and what the creator is looking at. Every change goes through the edit engine,
/// is saved, and then shows up in the player.
@MainActor @Observable
final class EditorModel {
    enum Sheet: Identifiable, Hashable {
        case pip, words, cuts, captions, sound, text, clips, speed, hooks, brief, review, moment(SegmentID)
        case voiceover, shape, light(SegmentID?), oneText(TextID), oneClip(InsertID), oneSound(SoundID)
        var id: Self { self }
    }

    let player = CutPlayer()
    private(set) var project: ProjectDocument
    private(set) var isComparing = false
    private(set) var missing: [SourceAsset] = []
    var sheet: Sheet?
    /// The cut in pieces, the way the strip picks them up.
    private(set) var parts: [CutPart] = []
    private(set) var part: CutPart?
    /// The words, photo or clip that's picked up on the picture.
    var held: OnPicture.Item? { didSet { if held != nil { (part, heldSound) = (nil, nil) } } }
    private(set) var heldSound: SoundID?
    /// What would fix the light, when the first cut looks too dark and nobody has decided yet.
    private(set) var darkFix: Light?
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
        // Something slow, such as a sound from a video, can finish after the project was changed somewhere else.
        guard app.project(project.id) != nil else {
            app.say("That project isn’t in your library any more.")
            return false
        }
        reload()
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

    // MARK: One part

    func part(at seconds: Double) -> CutPart? { parts.last { $0.start.seconds <= seconds + 0.001 } }
    func pick(_ part: CutPart?) {
        self.part = part
        if part != nil { (held, heldSound) = (nil, nil) }
    }

    func hold(_ sound: SoundID?) {
        heldSound = sound
        if sound != nil { (part, held) = (nil, nil) }
    }

    /// The same piece of footage after an edit, even when its edges moved.
    private func find(_ old: CutPart?) -> CutPart? {
        guard let old else { return nil }
        let pieces = parts.filter { $0.segmentID == old.segmentID }
        return pieces.first { $0.clip.source == old.clip.source } ?? pieces.first { $0.clip.source.overlaps(old.clip.source) }
    }

    /// Where the selected part would be divided: at the playhead, or in its middle when the playhead is somewhere else.
    var splitPoint: MediaTime? {
        guard let part, let segment = material.segment(part.segmentID) else { return nil }
        let now = MediaTime(rounding: player.time)
        let wanted = now > part.start && now < part.clip.end ? timeline.sourceTime(at: now)?.time : nil
        let middle = part.clip.source.start + MediaTime(rounding: part.clip.source.duration.seconds / 2)
        return segment.splitPoint(near: wanted ?? middle).flatMap { part.clip.source.contains($0) && $0 > part.clip.source.start ? $0 : nil }
    }

    func split() {
        guard let part, let point = splitPoint else { return app.say("There’s nowhere to split this part without cutting a word.") }
        guard apply([.split(part.segmentID, at: point)], "Split a part", feedback: .cut) else { return }
        if let start = timeline.timelineTime(forSource: point, in: part.clip.assetID) {
            player.scrub(to: start.seconds)
            pick(self.part(at: start.seconds))
        }
    }

    func deletePart() {
        guard let part else { return }
        if apply(state.removing(part.clip, in: material), "Deleted a part", feedback: .cut) { pick(nil) }
    }

    /// Moves one edge, then plays the join so the creator hears what they did.
    func reshape(_ part: CutPart, to range: MediaRange, isStart: Bool) {
        guard range != part.clip.source, apply([.reshape(part.segmentID, from: part.clip.source, to: range)], "Trimmed a part", feedback: .cut) else { return }
        guard let now = parts.first(where: { $0.segmentID == part.segmentID && $0.clip.source == range }) else { return }
        pick(now)
        let edge = (isStart ? now.start : now.clip.end).seconds
        player.load(app.plan(for: project), at: max(0, edge - 1), play: true, stop: min(edge + 1, timeline.duration.seconds))
    }

    /// The moments that can change places, in order.
    var movable: [SegmentID] { timeline.movable(in: material) }

    func place(of id: SegmentID) -> Int? { movable.firstIndex(of: material.take(including: id) ?? id) }

    /// Lets go of a part that was held on the strip.
    func drop(_ next: Rearrangement) {
        guard let operation = next.operation(in: timeline.blocks(in: material)) else { return }
        apply([operation], "Moved a moment", feedback: .cut)
    }

    func move(_ id: SegmentID, isEarlier: Bool) {
        let order = movable
        guard let index = place(of: id) else { return }
        let target: SegmentID? = isEarlier ? (index > 1 ? order[index - 2] : nil) : order[index + 1]
        apply([.move(order[index], after: target)], "Moved a moment")
    }

    // MARK: Things added on top

    func plan(for state: EditState, material: SourceMaterial? = nil) -> RenderPlan {
        RenderPlan(state: state, material: material ?? self.material, originals: app.original, inserts: app.inserted)
    }

    /// The footage at a time in the cut. Text and clips are pinned to it, so they stay with the words being said.
    func point(at seconds: Double) -> SourcePoint? {
        let latest = max(0, timeline.duration.seconds - 0.3)
        return timeline.sourceTime(at: MediaTime(rounding: min(max(seconds, 0), latest))).map { SourcePoint(asset: $0.asset, time: $0.time) }
    }

    /// Where something new goes. The picture on screen began up to a frame before the playhead, and it has to be part of it.
    var playhead: SourcePoint? {
        let now = player.time
        let part = timeline.clip(at: MediaTime(rounding: now))?.start.seconds ?? 0
        return point(at: max(part, now - 0.045))
    }

    /// Where a sound goes. At the very start it belongs to the video itself, whatever that starts with.
    func soundPoint(at seconds: Double) -> SourcePoint? { seconds < 0.1 ? nil : point(at: seconds) }

    /// Follows a finger that moves or sizes something on the picture. It becomes an edit when the finger lifts.
    func move(_ item: OnPicture.Item, to spot: Spot, size: Int?, isDone: Bool) {
        let operation: EditOperation
        switch item {
        case .text(let id):
            guard var text = state.texts?.first(where: { $0.id == id }) else { return }
            text.spot = spot
            if let size { text.scale = size }
            operation = .setText(text)
        case .insert(let id):
            guard var insert = state.inserts?.first(where: { $0.id == id }), var place = insert.onTop else { return }
            place.centre = spot
            if let size { place.width = size }
            insert.onTop = place
            operation = .setInsert(insert)
        case .captions: operation = .setCaptionSpot(spot, scale: size ?? state.captions.scale)
        }
        if isDone {
            apply([operation], size == nil ? "Moved something on the picture" : "Changed a size")
        } else if let next = try? state.applying([operation], origin: .creator, material: material) {
            player.show(plan(for: next))
        }
    }

    func deleteHeld() {
        if let heldSound {
            apply([.removeAddedSound(heldSound)], "Removed a sound", feedback: .cut)
            return hold(nil)
        }
        switch held {
        case .text(let id): apply([.removeText(id)], "Removed text", feedback: .cut)
        case .insert(let id): apply([.removeInsert(id)], "Removed a clip", feedback: .cut)
        case .captions: apply([.setCaptions(false)], "Turned captions off", feedback: .cut)
        case nil: return
        }
        held = nil
    }

    // MARK: Hooks

    /// The one that was just filmed, so it's the one that plays first.
    private(set) var newHook: HookID?

    func filmHook() {
        let before = state.hooks?.filmed.count ?? 0
        leaveSheet {
            self.app.openCamera(.hook(self.project.id)) {
                self.reload()
                guard let filmed = self.state.hooks?.filmed, filmed.count > before else { return }
                self.newHook = filmed.last?.id
                self.sheet = .hooks
            }
        }
    }

    // MARK: Light

    /// Looks at the picture once, and only offers. Nothing changes without a yes.
    func checkLight() async {
        guard darkFix == nil, project.canOfferLight, missing.isEmpty else { return }
        #if DEBUG
        let pretends = UserDefaults.standard.bool(forKey: "TrimPretendDark")
        #else
        let pretends = false
        #endif
        guard pretends || !project.isSample else { return }
        if pretends { darkFix = Light(brightness: 45, contrast: 10); return }
        guard let reading = await LightMeter.reading(of: plan(for: state)), reading.isTooDark, project.canOfferLight else { return }
        darkFix = reading.suggestion
    }

    func answerLight(_ isYes: Bool) {
        guard let fix = darkFix else { return }
        apply((isYes ? [.setLight(fix)] : []) + [.markReviewed(ProjectDocument.lightMark)], isYes ? "Fixed the light" : "Kept the light")
        darkFix = nil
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

    /// The shape on screen, width divided by height.
    var ratio: Double { state.shape.ratio ?? player.ratio ?? 9 / 16 }

    private func refresh(at instant: (asset: AssetID, time: MediaTime)?, play: Bool = false) {
        missing = app.missingFootage(in: project)
        parts = state.parts(in: material)
        part = isComparing ? nil : find(part)
        if isComparing { (held, heldSound) = (nil, nil) }
        if let sound = heldSound, state.sounds?.contains(where: { $0.id == sound }) != true { heldSound = nil }
        switch held {
        case .text(let id): if state.texts?.contains(where: { $0.id == id }) != true { held = nil }
        case .insert(let id): if state.inserts?.contains(where: { $0.id == id && $0.onTop != nil }) != true { held = nil }
        case .captions: if !state.captions.isOn { held = nil }
        case nil: break
        }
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
