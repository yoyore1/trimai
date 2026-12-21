import AuthenticationServices
import SwiftUI
import UIKit
import TrimCore
import TrimMedia

/// Footage, a script and a brief waiting to become a first cut. Saved, so closing the app loses nothing.
struct Draft: Codable, Equatable {
    struct Clip: Codable, Equatable, Identifiable {
        var job: JobClip
        let shape: OutputShape
        var id: AssetID { job.id }
    }

    var clips: [Clip] = []
    var script: String?
    var brief: Brief?
    var combines = true
    /// What's spoken in this video. Nil is whatever Preferences says.
    var language: String?
    /// Other first lines that were filmed right after it.
    var hooks: [JobClip]?
    /// Which video each hook was filmed for.
    var hookHomes: [AssetID: AssetID]?

    /// The hooks that belong with these clips. One without a video of its own goes with the first.
    func hooks(for batch: [Clip], isFirst: Bool) -> [JobClip]? {
        let mine = (hooks ?? []).filter { hook in
            guard let home = hookHomes?[hook.id], clips.contains(where: { $0.id == home }) else { return isFirst }
            return batch.contains { $0.id == home }
        }
        return mine.isEmpty ? nil : mine
    }

    var spans: [SourceSpan] { clips.map(\.job.span) + (hooks ?? []).map(\.span) }
    var duration: MediaTime { (clips.map(\.job) + (hooks ?? [])).reduce(.zero) { $0 + $1.selection.duration } }
}

/// The same recording was chosen twice.
struct AlreadyHere: Error {}

struct Toast: Equatable {
    let text: String
    let id = UUID()
}

/// The library, the work queue and where the creator is.
@MainActor @Observable
final class AppModel {
    enum Tab { case studio, profile }

    enum Route: Hashable {
        case projects, review, script, brief, editor(ProjectID), export(ProjectID), saved(ProjectID, ExportID)
        case saves, preferences, plan, storage, deleted, help
    }

    enum Sheet: Identifiable, Hashable {
        case create, activity, processing([ProjectID]), offer, versions(ProjectID)
        var id: Self { self }
    }

    /// What the camera was opened for.
    enum Camera: Identifiable, Hashable {
        case newVideo, rehearsal
        /// One missing line for a project that already exists.
        case pickup(ProjectID, line: String)
        /// Another first line for a project that already exists.
        case hook(ProjectID)
        var id: Self { self }
    }

    let storage: Storage
    let preferences: Preferences
    let plans: PlanStore
    let account = Account()
    private let store: FileProjectStore
    private let analyst: FootageAnalyst

    /// Most recently changed first.
    private(set) var projects: [ProjectDocument] = []
    private(set) var deleted: [ProjectDocument] = []
    /// Projects whose file can't be read. They are kept, never overwritten.
    private(set) var unreadable: [ProjectID] = []
    private(set) var isLoaded = false
    private(set) var queue: JobQueue
    private(set) var ledger: UsageLedger
    private(set) var importing: (done: Int, total: Int)?
    var intro: OnboardingProgress { didSet { if intro != oldValue { try? introFile.save(intro) } } }
    var draft: Draft { didSet { if draft != oldValue { try? draftFile.save(draft) } } }

    var tab = Tab.studio
    var path: [Route] = []
    var sheet: Sheet?
    var camera: Camera?
    var toast: Toast?
    /// What to do once the open sheet has gone. Two things can't be presented at once.
    @ObservationIgnored private var afterSheet: (() -> Void)?
    @ObservationIgnored private var afterCamera: (() -> Void)?

    private let introFile: StoredValue<OnboardingProgress>
    private let draftFile: StoredValue<Draft>
    private let queueFile: StoredValue<JobQueue>
    private let ledgerFile: StoredValue<UsageLedger>
    @ObservationIgnored private var changedDates: [ProjectID: Date] = [:]
    @ObservationIgnored private var running: (id: ProjectID, task: Task<Void, Never>)?

    init(storage: Storage = Storage(), preferences: Preferences? = nil, plans: PlanStore? = nil,
         analyst: FootageAnalyst = FootageAnalyst()) {
        self.storage = storage
        self.preferences = preferences ?? Preferences()
        self.plans = plans ?? PlanStore(storage: storage)
        self.analyst = analyst
        // The folder was just made, so this can only fail when the disk itself has failed.
        store = try! FileProjectStore(directory: storage.projects)
        introFile = StoredValue(url: storage.intro)
        draftFile = StoredValue(url: storage.root.appending(path: "draft.json"))
        queueFile = StoredValue(url: storage.queue)
        ledgerFile = StoredValue(url: storage.ledger)
        intro = introFile.load() ?? OnboardingProgress()
        draft = draftFile.load() ?? Draft()
        queue = queueFile.load() ?? JobQueue()
        ledger = ledgerFile.load() ?? UsageLedger()
    }

    func start() async {
        guard !isLoaded else { return }
        let store = self.store
        let found = await Task.detached { Self.readLibrary(store) }.value
        projects = found.projects
        deleted = found.deleted
        unreadable = found.unreadable
        changedDates = found.dates
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "TrimSample"), project("sample-sweet-coffee") == nil { addSample() }
        if UserDefaults.standard.bool(forKey: "TrimDressed"), let dressed = try? await DressedSample.make(in: storage) { save(dressed) }
        #endif
        isLoaded = true
        queue.recoverAfterRestart()
        saveQueue()
        tidyOriginals()
        runNext()
        await plans.start()
    }

    private nonisolated static func readLibrary(_ store: FileProjectStore)
        -> (projects: [ProjectDocument], deleted: [ProjectDocument], unreadable: [ProjectID], dates: [ProjectID: Date]) {
        var projects: [ProjectDocument] = []
        var unreadable: [ProjectID] = []
        var dates: [ProjectID: Date] = [:]
        for id in (try? store.projectIDs()) ?? [] {
            guard let project = try? store.load(id) else { unreadable.append(id); continue }
            projects.append(project)
            dates[id] = store.modificationDate(id) ?? project.createdAt
        }
        projects.sort { dates[$0.id]! > dates[$1.id]! }
        let deleted = ((try? store.trashedIDs()) ?? []).compactMap { try? store.loadTrashed($0) }
        return (projects, deleted, unreadable, dates)
    }

    func say(_ text: String) {
        toast = Toast(text: text)
        AccessibilityNotification.Announcement(text).post()
    }

    func leaveSheet(then next: @escaping () -> Void) {
        guard sheet != nil else { return next() }
        afterSheet = next
        sheet = nil
    }

    /// Opens the offer. What needed a plan carries on by itself once there is one.
    func askForPlan(then next: @escaping () -> Void) {
        leaveSheet {
            self.sheet = .offer
            self.afterSheet = { if self.plans.plan.isUsable(at: Date()) { next() } }
        }
    }

    func sheetDidClose() {
        let next = afterSheet
        afterSheet = nil
        next?()
    }

    func openCamera(_ purpose: Camera, then next: @escaping () -> Void) { (afterCamera, camera) = (next, purpose) }

    func cameraDidClose() {
        let next = afterCamera
        afterCamera = nil
        next?()
    }

    // MARK: Projects

    func project(_ id: ProjectID) -> ProjectDocument? { projects.first { $0.id == id } }

    /// Saves first. The library on screen never shows something that isn't on disk.
    @discardableResult
    func save(_ project: ProjectDocument) -> Bool {
        do {
            try store.save(project)
        } catch {
            say("That couldn’t be saved. Check your iPhone’s storage.")
            return false
        }
        projects.removeAll { $0.id == project.id }
        projects.insert(project, at: 0)
        changedDates[project.id] = Date()
        return true
    }

    func rename(_ id: ProjectID, to title: String) {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, var project = project(id), project.title != title else { return }
        project.title = title
        save(project)
    }

    func duplicate(_ id: ProjectID) {
        guard let project = project(id), let copy = try? project.duplicated(title: "\(project.title) copy") else { return }
        if save(copy) { say("Copied as “\(copy.title)”") }
    }

    func delete(_ id: ProjectID) {
        guard let project = project(id) else { return }
        do {
            try store.moveToTrash(id)
            projects.removeAll { $0.id == id }
            deleted.insert(project, at: 0)
            say("Moved to Recently deleted")
        } catch { say("That couldn’t be deleted. Try again.") }
    }

    func restore(_ id: ProjectID) {
        guard let project = deleted.first(where: { $0.id == id }), (try? store.restoreFromTrash(id)) != nil else { return }
        deleted.removeAll { $0.id == id }
        projects.insert(project, at: 0)
        say("“\(project.title)” is back")
    }

    /// Erases the project, its saved videos and any footage nothing else uses.
    func deleteForever(_ id: ProjectID) {
        guard (try? store.deleteForever(id)) != nil else { return }
        deleted.removeAll { $0.id == id }
        try? FileManager.default.removeItem(at: storage.exportFolder(id))
        tidyOriginals()
    }

    @discardableResult
    func addSample() -> ProjectDocument? {
        guard let sample = Sample.project() else { return nil }
        return save(sample) ? sample : nil
    }

    func openSample() {
        guard let sample = project("sample-sweet-coffee") ?? addSample() else { return }
        open(sample.id)
    }

    func open(_ id: ProjectID) {
        sheet = nil
        path = [.editor(id)]
    }

    func original(_ asset: SourceAsset) -> URL { storage.original(asset) }
    func inserted(_ file: Insert.File) -> URL { storage.originals.appending(path: file.name) }
    /// Listens to a voiceover on the phone and leaves out its long pauses and retakes. Nil keeps it as it was recorded.
    func voiceoverCut(_ url: URL, recording: MediaRange, language: String?, pace: Pace) async -> VoiceoverCut? {
        guard let words = try? await DeviceListener().words(in: url, locale: locale(language)) else { return nil }
        let loudness = (try? await SoundReader.loudness(of: url)) ?? nil
        return VoiceoverCut.make(words: words, loudness: loudness, recording: recording, pace: pace)
    }

    func plan(for project: ProjectDocument) -> RenderPlan { RenderPlan(project: project, originals: original, inserts: inserted) }

    func missingFootage(in project: ProjectDocument) -> [SourceAsset] {
        project.material.assets.filter { !FileManager.default.fileExists(atPath: original($0).path) }
    }

    /// Puts the right clip back. A different recording is refused, because the edit wouldn't line up with it.
    func relink(_ asset: SourceAsset, with url: URL) async -> Bool {
        guard let info = try? await ClipImporter.inspect(url), info.hasAudio == asset.hasAudio,
              info.fingerprint == asset.fingerprint || abs((info.duration - asset.duration).seconds) < 0.04 else { return false }
        return (try? FileManager.default.copyItem(at: url, to: original(asset))) != nil
    }

    @ObservationIgnored private var arrivals = 0
    @ObservationIgnored private var owesTidying = false

    /// Call before footage is copied in, and `doneAdding` once something needs it. Nothing is tidied away in between.
    func startAdding() { arrivals += 1 }
    func doneAdding() {
        arrivals -= 1
        if arrivals == 0, owesTidying { tidyOriginals() }
    }

    /// Removes footage that no project, deleted project, job or draft needs.
    private func tidyOriginals() {
        guard unreadable.isEmpty else { return }
        // Something that's still being added isn't part of anything yet.
        guard arrivals == 0 else { return owesTidying = true }
        owesTidying = false
        var needed = Set((projects + deleted).flatMap(\.material.assets).map(\.fileName))
        for project in projects + deleted { needed.formUnion(project.insertedFiles) }
        needed.formUnion(queue.jobs.flatMap(\.files).map(\.asset.fileName))
        needed.formUnion((draft.clips.map(\.job) + (draft.hooks ?? [])).map(\.asset.fileName))
        let files = (try? FileManager.default.contentsOfDirectory(at: storage.originals, includingPropertiesForKeys: nil)) ?? []
        for file in files where !needed.contains(file.lastPathComponent) { try? FileManager.default.removeItem(at: file) }
    }

    // MARK: This week

    var savedThisWeek: Int { Week.saved(projects, now: Date()) }
    /// What was picked on the home screen, or what they said when they started. Nobody is given a goal.
    var weeklyGoal: Int? { preferences.weeklyGoal ?? intro.estimate?.videosPerWeek }

    // MARK: Leaving

    /// Back to the opening screen. Everything stays on the iPhone.
    func logOut() {
        preferences.weeklyGoal = weeklyGoal
        preferences.hasSeenSignIn = false
        startOver()
        Task { await account.signOut() }
    }

    func signIn(with browser: WebAuthenticationSession) async -> Bool { await signIn { try await self.account.signIn(with: browser) } }
    func signIn(with answer: Result<ASAuthorization, Error>) async -> Bool { await signIn { try await self.account.signIn(with: answer) } }

    private func signIn(_ attempt: () async throws -> Bool) async -> Bool {
        do {
            guard try await attempt() else { return false }
            if preferences.name.isEmpty, let name = account.person?.name { preferences.name = name }
            preferences.hasSeenSignIn = true
            say("You’re logged in")
            return true
        } catch {
            say(error as? Account.Problem == .offline ? "You’re offline. Try again when you’re connected." : "That didn’t work. Try again.")
            return false
        }
    }

    /// The account goes first. If that fails, nothing here is erased either, so it can be tried again.
    func deleteAccount() async {
        do { try await account.delete() } catch {
            return say("Your account couldn’t be deleted, so nothing was erased. Try again.")
        }
        eraseEverything()
    }

    private func startOver() {
        (path, sheet, tab) = ([], nil, .studio)
        intro = OnboardingProgress()
    }

    /// Erases every project, recording and saved video. The minutes already used stay counted, because the plan is Apple's to cancel.
    func eraseEverything() {
        running?.task.cancel()
        running = nil
        for job in queue.jobs { close(job.id.rawValue, isDone: false) }
        queue = JobQueue()
        saveQueue()
        let files = FileManager.default
        var isDone = true
        for folder in [storage.projects, storage.originals, storage.recordings, storage.exports, URL.temporaryDirectory] {
            for file in (try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] {
                do { try files.removeItem(at: file) } catch { if folder != URL.temporaryDirectory { isDone = false } }
            }
        }
        (projects, deleted, unreadable, changedDates) = ([], [], [], [:])
        draft = Draft()
        preferences.reset()
        startOver()
        say(isDone ? "Everything was erased" : "Some files couldn’t be erased. Try again.")
    }

    // MARK: Bringing in footage

    /// Copies videos into the app and adds them to the draft. Returns how many made it and what went wrong.
    func addToDraft(count: Int, _ load: (Int) async throws -> URL, origin: SourceAsset.Origin = .imported) async -> (added: Int, problem: String?) {
        importing = (0, count)
        defer { importing = nil }
        var (added, problem): (Int, String?) = (0, nil)
        for index in 0..<count {
            do {
                let url = try await load(index)
                try await addToDraft(url, origin: origin)
                try? FileManager.default.removeItem(at: url)
                added += 1
            } catch { problem = Self.words(for: error) }
            importing = (index + 1, count)
        }
        return (added, problem)
    }

    func addToDraft(_ url: URL, origin: SourceAsset.Origin, marks: [MediaTime] = []) async throws {
        startAdding()
        defer { doneAdding() }
        let (asset, info) = try await ClipImporter.keep(url, in: storage.originals, origin: origin)
        guard !draft.clips.contains(where: { $0.id == asset.id }) else { return }
        draft.clips.append(Draft.Clip(job: JobClip(asset: asset, marks: marks), shape: info.naturalShape))
    }

    /// Another first line for the video that was just filmed. It isn't a clip of its own.
    func addHookToDraft(_ url: URL) async throws {
        startAdding()
        defer { doneAdding() }
        let (asset, _) = try await ClipImporter.keep(url, in: storage.originals, origin: .pickup)
        guard !((draft.hooks ?? []) + draft.clips.map(\.job)).contains(where: { $0.id == asset.id }) else { throw AlreadyHere() }
        draft.hooks = (draft.hooks ?? []) + [JobClip(asset: asset)]
        if let video = draft.clips.last { draft.hookHomes = (draft.hookHomes ?? [:]).merging([asset.id: video.id]) { $1 } }
    }

    func removeDraftHook(_ id: AssetID) {
        let left = (draft.hooks ?? []).filter { $0.id != id }
        draft.hooks = left.isEmpty ? nil : left
        tidyOriginals()
    }

    func discardDraftClips() {
        (draft.clips, draft.hooks, draft.hookHomes) = ([], nil, nil)
        tidyOriginals()
    }

    nonisolated static func words(for error: Error) -> String {
        if error is AlreadyHere { return "That video is already in here. Choose another one." }
        if error as? ListeningError == .needsDownload { return JobFailure.needsDownload.words }
        switch error as? UsageError {
        case .needsPlan: return JobFailure.needsPlan.words
        case .notEnough: return JobFailure.notEnoughMinutes.words
        case nil: break
        }
        return switch error as? ImportError {
        case .copyProtected: "That video is copy-protected, so it can’t be edited."
        case .tooShort: "That video is too short to edit."
        case .noSpace: "Your iPhone is out of storage. Free some space and try again."
        case .missing, .unreadable, nil: "That video can’t be opened. Try another one."
        }
    }

    // MARK: Minutes

    /// A test build without a plan to sell can't check anything, so it lets footage through and Profile says so.
    var checksPlan: Bool {
        #if DEBUG
        plans.shelf != .unavailable
        #else
        true
        #endif
    }

    var allowance: Allowance? { plans.plan.allowance(PlanStore.terms, at: Date()) }
    var timeLeft: MediaTime? { allowance.map(ledger.left(in:)) }

    /// Nil when the work can start now.
    func blocker(for spans: [SourceSpan]) -> UsageError? {
        let needed = ledger.cost(of: spans)
        guard checksPlan, needed > .zero else { return nil }
        guard let left = timeLeft else { return .needsPlan }
        return needed > left ? .notEnough(needed: needed, left: left) : nil
    }

    private func reserve(_ id: String, _ spans: [SourceSpan]) throws {
        guard checksPlan else { return }
        try ledger.reserve(id, spans: spans, allowance: allowance, now: Date())
        try ledgerFile.save(ledger)
    }

    private func close(_ id: String, isDone: Bool) {
        isDone ? ledger.settle(id) : ledger.release(id)
        try? ledgerFile.save(ledger)
    }

    // MARK: First cuts

    /// Turns the draft into one or more jobs. Throws before anything starts when there aren't enough minutes.
    func startCutting() throws {
        guard !draft.clips.isEmpty else { return }
        if let blocker = blocker(for: draft.spans) { throw blocker }
        let batches = draft.combines ? [draft.clips] : draft.clips.map { [$0] }
        let language = draft.language ?? preferences.language
        let jobs = zip(titles(batches.count), batches).enumerated().map { index, batch in
            let (title, clips) = batch
            var style = preferences.style
            if clips.contains(where: { $0.shape == .original }) { style.shape = .original }
            return ProcessingJob(title: title, clips: clips.map(\.job), script: draft.script, brief: draft.brief, style: style,
                                 language: language, hooks: draft.hooks(for: clips, isFirst: index == 0))
        }
        for job in jobs {
            try reserve(job.id.rawValue, job.spans)
            queue.add(job)
        }
        saveQueue()
        // The script and brief belonged to this video. The next one starts clean.
        draft = Draft()
        path = []
        sheet = .processing(jobs.map(\.id))
        runNext()
    }

    /// "Video, 18 Dec", then "Video, 18 Dec 2". A brief's own first line makes a better name.
    private func titles(_ count: Int) -> [String] {
        let base = draft.brief?.sourceText.flatMap(Self.firstLine) ?? "\(Self.unnamed)\(Date().formatted(.dateTime.month(.abbreviated).day()))"
        var used = Set(projects.map(\.title) + queue.jobs.map(\.title))
        return (0..<count).map { _ in
            let title = Self.free(base, used)
            used.insert(title)
            return title
        }
    }

    private static let unnamed = "Video, "
    private static func free(_ name: String, _ used: Set<String>) -> String {
        var (title, copy) = (name, 1)
        while used.contains(title) { copy += 1; title = "\(name) \(copy)" }
        return title
    }

    private static func firstLine(_ text: String) -> String? {
        let line = text.split(whereSeparator: \.isNewline).first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
        return (3...32).contains(line.count) && !line.contains(":") ? line : nil
    }

    func cancel(_ id: ProjectID) {
        if running?.id == id { running?.task.cancel() }
        queue.remove(id)
        close(id.rawValue, isDone: false)
        saveQueue()
        tidyOriginals()
    }

    func retry(_ id: ProjectID) {
        guard let job = queue[id] else { return }
        do {
            try reserve(id.rawValue, job.spans)
            queue.retry(id)
            saveQueue()
            runNext()
        } catch UsageError.needsPlan {
            askForPlan { self.retry(id) }
        } catch { say("There aren’t enough minutes left for this video.") }
    }

    func locale(_ language: String?) -> Locale { language.map(Locale.init(identifier:)) ?? preferences.locale }

    private func saveQueue() { try? queueFile.save(queue) }

    private func runNext() {
        guard running == nil, let job = queue.startNext() else { return }
        saveQueue()
        let background = UIApplication.shared.beginBackgroundTask(withName: "First cut") { [weak self] in
            // iOS is about to pause the app. The job starts again next time.
            self?.running?.task.cancel()
        }
        let (analyst, storage, locale) = (self.analyst, self.storage, self.locale(job.language))
        let picker = self.picker
        let task = Task { [weak self] in
            let result: Result<ProjectDocument, Error>
            do {
                result = .success(try await analyst.project(for: job, originals: storage.original, locale: locale, picker: picker) { stage in
                    await self?.advance(job.id, to: stage)
                })
            } catch { result = .failure(error) }
            self?.finish(job, result)
            UIApplication.shared.endBackgroundTask(background)
        }
        running = (job.id, task)
    }

    private func advance(_ id: ProjectID, to stage: FootageAnalyst.Stage) {
        let next: ProcessingJob.Stage = switch stage {
        case .downloading: .downloading
        case .listening: .listening
        case .watching: .watching
        case .cutting: .cutting
        }
        queue.advance(id, to: next)
    }

    private func finish(_ job: ProcessingJob, _ result: Result<ProjectDocument, Error>) {
        running = nil
        // A cancelled job has already left the queue.
        guard queue[job.id] != nil else { return runNext() }
        switch result {
        case .success(var project):
            // A date says nothing. What was said does, and it can be renamed like any other.
            if project.title.hasPrefix(Self.unnamed), let name = project.nameFromWords { project.title = Self.free(name, Set(projects.map(\.title))) }
            if save(project) {
                close(job.id.rawValue, isDone: true)
                queue.remove(job.id)
            } else {
                fail(job, .noSpace)
            }
        case .failure(is CancellationError):
            queue.recoverAfterRestart()
            saveQueue()
            return
        case .failure(let error): fail(job, Self.failure(for: error))
        }
        saveQueue()
        runNext()
    }

    private func fail(_ job: ProcessingJob, _ reason: JobFailure) {
        close(job.id.rawValue, isDone: false)
        queue.advance(job.id, to: .failed(reason))
    }

    private nonisolated static func failure(for error: Error) -> JobFailure {
        if error as? ListeningError == .needsDownload { return .needsDownload }
        return switch error as? ImportError {
        case .missing: .missingFile
        case .unreadable, .copyProtected, .tooShort: .unreadable
        case .noSpace: .noSpace
        case nil: (error as? CocoaError)?.code == .fileWriteOutOfSpace ? .noSpace : .unexpected
        }
    }

    /// Picks up where iOS paused the work.
    func becameActive() {
        runNext()
        Task { await plans.refresh() }
    }

    /// Chooses which lines stay. Nil leaves it to our own rules.
    private var picker: (any LinePicking)? {
        online
    }

    /// Only once the creator said yes.
    private var online: OnlinePicker? { preferences.letsPipUseAI == true ? .ready(proof: plans.proof) : nil }

    /// The first video is when it matters, so that's when they're asked.
    var asksAboutAI: Bool { OnlinePicker.isAvailable && preferences.letsPipUseAI == nil }

    /// Understands requests the phone's own Pip doesn't. Nil when there's none to ask.
    var thinker: (any PipThinking)? {
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "TrimPretendPip") { return PretendPip() }
        #endif
        return online
    }

    // MARK: Filming for a project that exists

    /// Adds a newly filmed line to a project.
    func addPickup(_ url: URL, to id: ProjectID, after anchor: SegmentID?) async throws {
        let analyst = analyst
        try await add(url, to: id) { try await analyst.pickup($0, url: $1, locale: $2) } joining: { try $0.addPickup($1, segments: $2, after: anchor) }
    }

    /// Cuts another first line like a whole video and adds it beside the ones there are. The video's cut doesn't change until somebody picks it.
    func addHook(_ url: URL, to id: ProjectID) async throws {
        let (analyst, picker) = (analyst, picker)
        try await add(url, to: id) { try await analyst.hook($0, url: $1, locale: $2, picker: picker) } joining: { try $0.addHook($1, segments: $2) }
    }

    /// Its minutes count like any other footage.
    private func add(_ url: URL, to id: ProjectID, cutting cut: (SourceAsset, URL, Locale) async throws -> [SourceSegment],
                     joining change: (inout ProjectDocument, SourceAsset, [SourceSegment]) throws -> Void) async throws {
        startAdding()
        defer { doneAdding() }
        let (asset, _) = try await ClipImporter.keep(url, in: storage.originals, origin: .pickup)
        if var known = project(id), known.material.asset(asset.id) != nil {
            // It was undone, or another version has it. Its words are known, so it only has to join the cut again.
            guard !known.isUsing(asset.id) else { throw AlreadyHere() }
            if known.isCurrentRevisionSaved { try known.makeVersion() }
            try change(&known, asset, known.lines(of: asset.id))
            guard save(known) else { throw ImportError.noSpace }
            return
        }
        let span = SourceSpan(fingerprint: asset.fingerprint, range: MediaRange(start: .zero, end: asset.duration))
        let ticket = "pickup-\(asset.id)"
        try reserve(ticket, [span])
        do {
            let lines = try await cut(asset, original(asset), locale(project(id)?.language))
            guard var project = project(id) else { throw ProjectStoreError.notFound(id) }
            if project.isCurrentRevisionSaved { try project.makeVersion() }
            try change(&project, asset, lines)
            guard save(project) else { throw ImportError.noSpace }
            close(ticket, isDone: true)
        } catch {
            close(ticket, isDone: false)
            throw error
        }
    }
}
