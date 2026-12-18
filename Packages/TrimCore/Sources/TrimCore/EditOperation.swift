import Foundation

public enum EditOperation: Hashable, Sendable {
    case chooseTake(group: TakeGroupID, take: SegmentID)
    case keepRange(SegmentID)
    case restoreRange(SegmentID)
    case removeRange(SegmentID)
    case trimRange(SegmentID, to: MediaRange)
    case setCaptions(Bool)

    // The creator does these directly. A proposal can't ask for them.
    case unlock(SegmentID)
    case correctCaption(WordID, String?)
    case setBrief(Brief?)
    case confirm(RequirementID)
}

public enum EditOrigin: Sendable {
    /// A direct tap by the creator.
    case creator
    /// A suggestion the creator accepted. It counts as their decision but can't touch protected moments.
    case proposal
    /// Automatic cleanup. It can't touch protected moments or reverse the creator's decisions.
    case automatic
}

extension EditState {
    /// Returns a new state or throws. The original is never half-changed.
    public func applying(_ operations: [EditOperation], origin: EditOrigin,
                         material: SourceMaterial) throws -> EditState {
        var next = self
        for operation in operations { try next.apply(operation, origin: origin, material: material) }
        guard !next.timeline(in: material).clips.isEmpty else { throw EditError.wouldRemoveEverything }
        try next.validate(in: material)
        return next
    }

    private mutating func apply(_ operation: EditOperation, origin: EditOrigin, material: SourceMaterial) throws {
        let author: SegmentEdit.Author = origin == .automatic ? .automatic : .creator

        switch operation {
        case .chooseTake(let groupID, let take):
            guard let group = material.takeGroup(groupID) else { throw EditError.unknownTakeGroup(groupID) }
            guard group.takes.contains(take) else { throw EditError.unknownTake(take) }
            if let current = chosenTakes[groupID], current != take, isProtected(current) {
                throw EditError.protected(current)
            }
            try checkCreatorAllows(.kept, for: take, origin: origin)
            chosenTakes[groupID] = take
            if edits[take]?.choice == .removed {
                edits[take]?.choice = nil
                edits[take]?.author = nil
            }
            if !order.contains(.takes(groupID)) { insert(.takes(groupID), material: material) }

        case .keepRange(let id), .restoreRange(let id):
            _ = try segment(id, in: material)
            try checkCreatorAllows(.kept, for: id, origin: origin)
            if let group = material.takeGroup(containing: id) {
                guard chosenTakes[group.id] == id else { throw EditError.notInCut(id) }
            } else if !order.contains(.segment(id)) {
                insert(.segment(id), material: material)
            }
            var edit = edits[id] ?? SegmentEdit()
            edit.choice = .kept
            edit.author = author
            edit.isProtected = edit.isProtected || origin != .automatic
            if case .restoreRange = operation { edit.trim = nil }
            edits[id] = edit

        case .removeRange(let id):
            try checkCanCut(id, origin: origin, material: material)
            var edit = edits[id] ?? SegmentEdit()
            edit.choice = .removed
            edit.author = author
            edits[id] = edit

        case .trimRange(let id, let range):
            try checkCanCut(id, origin: origin, material: material)
            let target = try segment(id, in: material)
            guard range.isValid, target.range.contains(range) else { throw EditError.invalidRange(id) }
            if origin != .creator,
               let word = target.words.first(where: { $0.range.overlaps(range) && !range.contains($0.range) }) {
                throw EditError.cutsThroughWord(word.id)
            }
            edits[id, default: SegmentEdit()].trim = range == target.range ? nil : range

        case .setCaptions(let isOn):
            captions.isOn = isOn

        case .unlock(let id):
            guard origin == .creator else { throw EditError.manualOnly("unlock") }
            _ = try segment(id, in: material)
            edits[id]?.isProtected = false

        case .correctCaption(let id, let text):
            guard origin == .creator else { throw EditError.manualOnly("correctCaption") }
            let cleaned = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            captions.corrections[id] = cleaned.isEmpty ? nil : cleaned

        case .setBrief(let new):
            guard origin == .creator else { throw EditError.manualOnly("setBrief") }
            brief = new
            confirmations = [:]

        case .confirm(let id):
            guard origin == .creator else { throw EditError.manualOnly("confirm") }
            guard brief != nil else { throw EditError.noBrief }
            let results = BriefChecker.results(for: self, material: material)
            guard let result = results.first(where: { $0.requirement.id == id }) else {
                throw EditError.unknownRequirement(id)
            }
            guard case .checkManually = result.status else { throw EditError.notManuallyCheckable(id) }
            confirmations[id] = BriefChecker.cutFingerprint(self, material: material)
        }
    }

    private func segment(_ id: SegmentID, in material: SourceMaterial) throws -> SourceSegment {
        guard let found = material.segment(id) else { throw EditError.unknownSegment(id) }
        return found
    }

    /// Automatic cleanup can repeat the creator's decision but never reverse it.
    private func checkCreatorAllows(_ choice: SegmentEdit.Choice, for id: SegmentID, origin: EditOrigin) throws {
        guard origin == .automatic, let edit = edits[id], edit.author == .creator, let made = edit.choice else { return }
        guard made == choice else { throw EditError.creatorDecided(id) }
    }

    private func checkCanCut(_ id: SegmentID, origin: EditOrigin, material: SourceMaterial) throws {
        _ = try segment(id, in: material)
        guard !isProtected(id) else { throw EditError.protected(id) }
        try checkCreatorAllows(.removed, for: id, origin: origin)
        guard timeline(in: material).clip(for: id) != nil else { throw EditError.notInCut(id) }
    }

    /// Puts a recovered moment back after the closest earlier moment from the same footage.
    private mutating func insert(_ slot: TimelineSlot, material: SourceMaterial) {
        func source(_ slot: TimelineSlot) -> SourceSegment? {
            switch slot {
            case .segment(let id): material.segment(id)
            case .takes(let id): chosenTakes[id].flatMap { material.segment($0) }
            }
        }
        guard let target = source(slot) else { return }
        var position = 0
        var closest: MediaTime?
        for (index, existing) in order.enumerated() {
            guard let other = source(existing), other.assetID == target.assetID,
                  other.range.start < target.range.start else { continue }
            if let closest, other.range.start < closest { continue }
            closest = other.range.start
            position = index + 1
        }
        order.insert(slot, at: position)
    }
}
