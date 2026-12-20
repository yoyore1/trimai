import Foundation

public struct Revision: Hashable, Codable, Sendable {
    public let number: Int
    public let summary: String
    public let state: EditState
    public let hash: String

    init(number: Int, summary: String, state: EditState) {
        self.number = number
        self.summary = summary
        self.state = state
        hash = StableHash.of(state)
    }
}

public struct Version: Hashable, Codable, Sendable {
    public let id: VersionID
    public let number: Int
    public let parent: VersionID?
    public internal(set) var revisions: [Revision]
    public internal(set) var position: Int
    /// Never reused, so a suggestion written for an undone revision can't match a newer one.
    var nextRevision: Int

    public var current: Revision { revisions[position] }
    public var currentRevisionID: RevisionID { revisionID(current) }
    public var canUndo: Bool { position > 0 }
    public var canRedo: Bool { position < revisions.count - 1 }

    func revisionID(_ revision: Revision) -> RevisionID { RevisionID("v\(number)-r\(revision.number)") }

    init(number: Int, parent: VersionID?, state: EditState, summary: String) {
        id = VersionID("v\(number)")
        self.number = number
        self.parent = parent
        revisions = [Revision(number: 1, summary: summary, state: state)]
        position = 0
        nextRevision = 2
    }
}

/// A file that was rendered and checked. It keeps its own copy of the edit, so later changes can't rewrite it.
public struct ExportRecord: Hashable, Codable, Sendable {
    public let id: ExportID
    public let versionID: VersionID
    public let revisionID: RevisionID
    public let state: EditState
    public let fileName: String
    public let duration: MediaTime
    public let date: Date
    /// Which quality it was saved in. Nil is the recommended one.
    public let quality: String?
}

/// Before and after for a suggestion, worked out without changing the project.
public struct ProposalPreview: Sendable {
    public let proposal: Proposal
    public let state: EditState
    /// The footage with the suggestion's own splits.
    public let material: SourceMaterial
    public let before: MediaTime
    public let after: MediaTime
    public let results: [RequirementResult]
}

public struct ProjectDocument: Hashable, Codable, Sendable {
    public static let currentSchema = 1

    public let schemaVersion: Int
    public let id: ProjectID
    public var title: String
    /// Hand-written sample data. The interface must label it.
    public let isSample: Bool
    public let createdAt: Date
    /// What's spoken in it, when that isn't what Preferences says. New lines for it are listened to in the same language.
    public let language: String?
    /// The footage as it was read, before anything was split.
    private var footage: SourceMaterial
    /// The footage with the splits of the edit on screen. Every moment the edit can name is in here.
    public private(set) var material: SourceMaterial
    public private(set) var versions: [Version]
    public private(set) var currentVersionID: VersionID
    public private(set) var exports: [ExportRecord]

    /// A new project takes only what it is given. Nothing carries over from another client's work.
    public init(id: ProjectID = .unique(), title: String, material: SourceMaterial, firstCut: EditState,
                isSample: Bool = false, createdAt: Date = Date(), language: String? = nil) throws {
        try self.init(id: id, title: title, footage: material, firstCut: firstCut, isSample: isSample, createdAt: createdAt, language: language)
    }

    private init(id: ProjectID = .unique(), title: String, footage: SourceMaterial, firstCut: EditState, isSample: Bool, createdAt: Date,
                 language: String?) throws {
        try footage.validate()
        let material = try footage.splitting(firstCut.splits)
        try firstCut.validate(in: material)
        guard !firstCut.timeline(in: material).clips.isEmpty else { throw EditError.wouldRemoveEverything }
        schemaVersion = Self.currentSchema
        self.id = id
        self.title = title
        self.isSample = isSample
        self.createdAt = createdAt
        self.language = language
        self.footage = footage
        self.material = material
        let version = Version(number: 1, parent: nil, state: firstCut, summary: "First cut")
        versions = [version]
        currentVersionID = version.id
        exports = []
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, id, title, isSample, createdAt, language, versions, currentVersionID, exports
        case footage = "material"
    }

    public init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try box.decode(Int.self, forKey: .schemaVersion)
        id = try box.decode(ProjectID.self, forKey: .id)
        title = try box.decode(String.self, forKey: .title)
        isSample = try box.decode(Bool.self, forKey: .isSample)
        createdAt = try box.decode(Date.self, forKey: .createdAt)
        language = try box.decodeIfPresent(String.self, forKey: .language)
        footage = try box.decode(SourceMaterial.self, forKey: .footage)
        versions = try box.decode([Version].self, forKey: .versions)
        currentVersionID = try box.decode(VersionID.self, forKey: .currentVersionID)
        exports = try box.decode([ExportRecord].self, forKey: .exports)
        material = footage
        // A damaged file is reported by validate(), which runs after every load.
        if versions.contains(where: { $0.id == currentVersionID && $0.revisions.indices.contains($0.position) }) {
            material = try footage.splitting(state.splits)
        }
    }

    /// The footage an edit of this project was made with.
    public func material(for state: EditState) throws -> SourceMaterial {
        state.splits == self.state.splits ? material : try footage.splitting(state.splits)
    }

    /// Splits belong to the edit, so undoing one, or opening another version, changes which moments there are.
    private mutating func edit(_ change: (inout ProjectDocument) throws -> Void) throws {
        let before = state.splits
        try change(&self)
        if state.splits != before { material = try footage.splitting(state.splits) }
    }

    // MARK: Reading

    public var version: Version { versions[currentIndex] }
    public var state: EditState { version.current.state }
    public var timeline: Timeline { state.timeline(in: material) }
    public var captionLines: [CaptionLine] {
        CaptionBuilder.lines(for: timeline, material: material, settings: state.captions)
    }
    public var briefResults: [RequirementResult] { BriefChecker.results(for: state, material: material) }
    public func version(_ id: VersionID) -> Version? { versions.first { $0.id == id } }

    /// True when the revision on screen has already been saved as a file.
    public var isCurrentRevisionSaved: Bool { exports.contains { $0.revisionID == version.currentRevisionID } }

    private var currentIndex: Int { versions.firstIndex { $0.id == currentVersionID }! }

    // MARK: Editing

    public mutating func apply(_ operations: [EditOperation], origin: EditOrigin = .creator, summary: String) throws {
        try commit(state.applying(operations, origin: origin, material: material), summary: summary)
    }

    public func preview(_ proposal: Proposal) throws -> ProposalPreview {
        let current = version.currentRevisionID
        guard proposal.baseRevision == current else {
            throw EditError.staleRevision(expected: current, received: proposal.baseRevision)
        }
        for id in proposal.preserve where material.segment(id) == nil { throw EditError.unknownSegment(id) }
        let known = Set((state.brief?.requirements ?? []).map(\.id))
        for id in proposal.requiresReview where !known.contains(id) { throw EditError.unknownRequirement(id) }

        let next = try state.applying(proposal.operations, origin: .proposal, material: material)
        let after = try next.timeline(in: material(for: next))
        for id in proposal.preserve {
            let before = timeline.clips(for: id).map(\.source)
            guard before.isEmpty || after.clips(for: id).map(\.source) == before else { throw EditError.breaksPreserve(id) }
        }
        let material = try material(for: next)
        return ProposalPreview(proposal: proposal, state: next, material: material, before: timeline.duration, after: after.duration,
                               results: BriefChecker.results(for: next, material: material))
    }

    public mutating func accept(_ proposal: Proposal, summary: String) throws {
        try commit(preview(proposal).state, summary: summary)
    }

    /// Remembers that the creator has answered about the light.
    public static let lightMark = "light"

    /// Pip only asks about the light of a fresh cut that nobody has saved, lit or answered about.
    public var canOfferLight: Bool {
        exports.isEmpty && state.light == nil && !state.reviewed.contains(Self.lightMark) && !state.edits.values.contains { $0.light != nil }
    }

    /// Adds a newly filmed line and puts it in this version, protected. Other versions don't change.
    public mutating func addPickup(_ asset: SourceAsset, segments: [SourceSegment], after anchor: SegmentID?) throws {
        let before = material
        try add(asset, segments: segments, summary: "Added a pickup") { next, _ in
            var position = next.order.count
            if let anchor {
                let slot = before.takeGroup(containing: anchor).map { TimelineSlot.takes($0.id) } ?? .segment(anchor)
                guard let index = next.order.firstIndex(of: slot) else { throw EditError.notInCut(anchor) }
                position = EditState.end(ofSlotAt: index, in: next.order, material: before)
            }
            next.order.insert(contentsOf: segments.map { .segment($0.id) }, at: position)
            for segment in segments where segment.kind != .silence {
                next.edits[segment.id] = SegmentEdit(choice: .kept, author: .creator, isProtected: true)
            }
        }
    }

    /// New footage, and the edit that uses it.
    mutating func add(_ asset: SourceAsset, segments: [SourceSegment], summary: String, _ change: (inout EditState, SourceMaterial) throws -> Void) throws {
        guard !isCurrentRevisionSaved else { throw EditError.versionIsSaved(currentVersionID) }
        // After an undo the recording is still here. It can join the cut again, but never twice.
        let isKnown = footage.asset(asset.id) != nil
        guard !isKnown || !isUsing(asset.id) else { throw EditError.invalidMaterial("That recording is already in the cut") }
        let grown = isKnown ? footage : try footage.adding(asset, segments: segments)
        var next = state
        let divided = try grown.splitting(next.splits)
        try change(&next, divided)
        try next.validate(in: divided)
        (footage, material) = (grown, divided)
        try commit(next, summary: summary)
    }

    /// Whether the edit on screen has anything from this recording. After an undo it may not.
    public func isUsing(_ asset: AssetID) -> Bool {
        let parts = Set(material.segments.filter { $0.assetID == asset }.map(\.id))
        return state.order.contains { slot in
            switch slot {
            case .segment(let id): parts.contains(id)
            case .takes(let group): material.takeGroup(group)?.takes.contains(where: parts.contains) == true
            }
        }
    }

    /// The moments of a recording, the way they first came in.
    public func lines(of asset: AssetID) -> [SourceSegment] { footage.segments.filter { $0.assetID == asset } }

    public mutating func undo() throws {
        guard version.canUndo else { throw EditError.nothingToUndo }
        try edit { $0.versions[$0.currentIndex].position -= 1 }
    }

    public mutating func redo() throws {
        guard version.canRedo else { throw EditError.nothingToRedo }
        try edit { $0.versions[$0.currentIndex].position += 1 }
    }

    private mutating func commit(_ next: EditState, summary: String) throws {
        guard !isCurrentRevisionSaved else { throw EditError.versionIsSaved(currentVersionID) }
        guard next != state else { return }
        var version = self.version
        version.revisions.removeSubrange((version.position + 1)...)
        version.revisions.append(Revision(number: version.nextRevision, summary: summary, state: next))
        version.nextRevision += 1
        version.position = version.revisions.count - 1
        try edit { $0.versions[$0.currentIndex] = version }
    }

    // MARK: Versions and saved files

    /// Copies the edit into a new draft and opens it. The parent isn't touched.
    @discardableResult
    public mutating func makeVersion(from id: VersionID? = nil) throws -> VersionID {
        let parentID = id ?? currentVersionID
        guard let parent = version(parentID) else { throw EditError.unknownVersion(parentID) }
        let number = (versions.map(\.number).max() ?? 0) + 1
        let child = Version(number: number, parent: parentID, state: parent.current.state,
                            summary: "Copied from version \(parent.number)")
        versions.append(child)
        try edit { $0.currentVersionID = child.id }
        return child.id
    }

    public mutating func open(_ id: VersionID) throws {
        guard version(id) != nil else { throw EditError.unknownVersion(id) }
        try edit { $0.currentVersionID = id }
    }

    /// For example "Sweet-Coffee-V2-Hook2-Clean.mp4".
    public var exportFileName: String { exportFileName(handle: nil) }

    public func exportFileName(handle: String?) -> String {
        func safe(_ text: String) -> String { text.split { !($0.isLetter || $0.isNumber) }.joined(separator: "-") }
        var parts = [safe(handle ?? ""), safe(title).isEmpty ? "Video" : safe(title), "V\(version.number)"]
        if let hook { parts.append("Hook\(hook.number)") }
        parts.append(state.captions.isOn ? "Captions" : "Clean")
        return parts.filter { !$0.isEmpty }.joined(separator: "-") + ".mp4"
    }

    /// The same footage and current edit as a separate project. Saved files and history stay with the original.
    public func duplicated(title: String, date: Date = Date()) throws -> ProjectDocument {
        try ProjectDocument(title: title, footage: footage, firstCut: state, isSample: isSample, createdAt: date, language: language)
    }

    /// Call only after the file has been rendered and checked. `revision` is the one that was rendered, which
    /// may no longer be the one on screen.
    public mutating func recordExport(revision: RevisionID, fileName: String, duration: MediaTime, date: Date, quality: String? = nil) throws {
        for version in versions {
            guard let rendered = version.revisions.first(where: { version.revisionID($0) == revision }) else { continue }
            exports.append(ExportRecord(id: .unique(), versionID: version.id, revisionID: revision,
                                        state: rendered.state, fileName: fileName, duration: duration, date: date, quality: quality))
            return
        }
        throw EditError.staleRevision(expected: version.currentRevisionID, received: revision)
    }

    // MARK: Safety after loading

    public func validate() throws {
        func fail(_ reason: String) -> EditError { .invalidProject(reason) }
        try footage.validate()
        guard !versions.isEmpty, Set(versions.map(\.id)).count == versions.count else {
            throw fail("The list of versions is damaged")
        }
        guard version(currentVersionID) != nil else { throw EditError.unknownVersion(currentVersionID) }
        for version in versions {
            guard version.revisions.indices.contains(version.position) else { throw fail("The edit history is damaged") }
            guard version.revisions.allSatisfy({ $0.number < version.nextRevision }) else {
                throw fail("The edit history is out of order")
            }
            for revision in version.revisions {
                guard revision.hash == StableHash.of(revision.state) else { throw fail("A saved edit has been altered") }
                try revision.state.validate(in: footage.splitting(revision.state.splits))
            }
        }
    }
}
