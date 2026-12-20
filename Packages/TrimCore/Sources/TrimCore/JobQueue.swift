import Foundation

/// One clip waiting to be turned into a project.
public struct JobClip: Hashable, Codable, Sendable, Identifiable {
    public let asset: SourceAsset
    public var selection: MediaRange
    public let marks: [MediaTime]
    public var id: AssetID { asset.id }

    public init(asset: SourceAsset, selection: MediaRange? = nil, marks: [MediaTime] = []) {
        self.asset = asset
        self.selection = selection ?? MediaRange(start: .zero, end: asset.duration)
        self.marks = marks
    }

    public var span: SourceSpan { SourceSpan(fingerprint: asset.fingerprint, range: selection) }
}

public enum JobFailure: String, Codable, Sendable {
    case missingFile, unreadable, noSpace, needsPlan, notEnoughMinutes, needsDownload, unexpected

    /// Whether trying again without changing anything could work.
    public var canRetry: Bool { self != .missingFile && self != .unreadable }
}

/// Footage on its way to a first cut. Its ID becomes the project's ID.
public struct ProcessingJob: Hashable, Codable, Sendable, Identifiable {
    public enum Stage: Hashable, Codable, Sendable {
        /// Downloading happens once for each language, the first time the phone has to read it.
        case waiting, downloading, listening, watching, cutting, failed(JobFailure)
    }

    public let id: ProjectID
    public var title: String
    public let clips: [JobClip]
    public let script: String?
    public let brief: Brief?
    public let style: EditStyle
    public let createdAt: Date
    /// What's spoken in it. Nil is the phone's own language.
    public let language: String?
    /// Other first lines that were filmed along with it.
    public let hooks: [JobClip]?
    public internal(set) var stage = Stage.waiting

    public init(id: ProjectID = .unique(), title: String, clips: [JobClip], script: String? = nil, brief: Brief? = nil,
                style: EditStyle = EditStyle(), createdAt: Date = Date(), language: String? = nil, hooks: [JobClip]? = nil) {
        self.language = language
        self.hooks = hooks
        self.id = id
        self.title = title
        self.clips = clips
        self.script = script
        self.brief = brief
        self.style = style
        self.createdAt = createdAt
    }

    public var isRunning: Bool { stage != .waiting && failure == nil }
    public var failure: JobFailure? { if case .failed(let reason) = stage { reason } else { nil } }
    public var spans: [SourceSpan] { files.map(\.span) }
    /// Everything it needs to have on the phone.
    public var files: [JobClip] { clips + (hooks ?? []) }
}

/// One job runs at a time, because phones get hot. A job that fails never holds up the others.
public struct JobQueue: Hashable, Codable, Sendable {
    public private(set) var jobs: [ProcessingJob] = []

    public init() {}

    public subscript(id: ProjectID) -> ProcessingJob? { jobs.first { $0.id == id } }

    public mutating func add(_ job: ProcessingJob) {
        guard self[job.id] == nil else { return }
        jobs.append(job)
    }

    /// The next job to run, marked as started. Nil while one is running.
    public mutating func startNext() -> ProcessingJob? {
        guard !jobs.contains(where: \.isRunning),
              let index = jobs.firstIndex(where: { $0.stage == .waiting }) else { return nil }
        jobs[index].stage = .listening
        return jobs[index]
    }

    /// Ignores news about a job that was cancelled or has already failed.
    public mutating func advance(_ id: ProjectID, to stage: ProcessingJob.Stage) {
        guard let index = jobs.firstIndex(where: { $0.id == id }), jobs[index].isRunning else { return }
        jobs[index].stage = stage
    }

    public mutating func retry(_ id: ProjectID) {
        guard let index = jobs.firstIndex(where: { $0.id == id }), jobs[index].failure != nil else { return }
        jobs[index].stage = .waiting
    }

    /// Removes a job that finished or was cancelled. Its footage is the caller's to keep or delete.
    @discardableResult
    public mutating func remove(_ id: ProjectID) -> ProcessingJob? {
        jobs.firstIndex { $0.id == id }.map { jobs.remove(at: $0) }
    }

    /// After the app was closed mid-job, the work starts again from the saved originals.
    public mutating func recoverAfterRestart() {
        for index in jobs.indices where jobs[index].isRunning { jobs[index].stage = .waiting }
    }
}
