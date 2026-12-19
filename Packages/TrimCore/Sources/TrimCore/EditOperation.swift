import Foundation

public enum EditOperation: Hashable, Sendable {
    case chooseTake(group: TakeGroupID, take: SegmentID)
    case keepRange(SegmentID)
    case restoreRange(SegmentID)
    case removeRange(SegmentID)
    case trimRange(SegmentID, to: MediaRange)
    /// Cuts a part out of the middle of a moment, such as a few words.
    case cutRange(SegmentID, MediaRange)
    /// Nil moves it to the start.
    case move(SegmentID, after: SegmentID?)
    case zoom(SegmentID, Zoom?)
    case setPace(Pace)
    case setShape(OutputShape)
    case setCaptions(Bool)
    case setCaptionStyle(CaptionStyle)
    case setCaptionPlacement(CaptionPlacement)

    // The creator does these directly. A proposal can't ask for them.
    case unlock(SegmentID)
    case correctCaption(WordID, String?)
    case setBrief(Brief?)
    case confirm(RequirementID)
    case markReviewed(String)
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
                edits[take]?.reason = nil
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
            edit.reason = nil
            edit.isProtected = edit.isProtected || origin != .automatic
            if case .restoreRange = operation {
                edit.trim = nil
                edit.holes = []
            }
            edits[id] = edit

        case .removeRange(let id):
            try checkCanCut(id, origin: origin, material: material)
            var edit = edits[id] ?? SegmentEdit()
            edit.choice = .removed
            edit.author = author
            edit.reason = nil
            edits[id] = edit

        case .trimRange(let id, let range):
            let target = try checkCanCut(id, origin: origin, material: material)
            guard range.isValid, target.range.contains(range) else { throw EditError.invalidRange(id) }
            if origin != .creator,
               let word = target.words.first(where: { $0.range.overlaps(range) && !range.contains($0.range) }) {
                throw EditError.cutsThroughWord(word.id)
            }
            edits[id, default: SegmentEdit()].trim = range == target.range ? nil : range

        case .cutRange(let id, let range):
            let target = try checkCanCut(id, origin: origin, material: material)
            guard range.isValid, target.range.contains(range) else { throw EditError.invalidRange(id) }
            if let word = target.words.first(where: { $0.range.overlaps(range) && !range.contains($0.range) }) {
                throw EditError.cutsThroughWord(word.id)
            }
            var edit = edits[id] ?? SegmentEdit()
            guard !(edit.trim ?? target.range).removing(edit.holes + [range]).isEmpty else {
                throw EditError.invalidRange(id)
            }
            edit.holes = Self.merged(edit.holes + [range])
            edits[id] = edit

        case .move(let id, let target):
            guard origin != .automatic else { throw EditError.manualOnly("move") }
            let moving = try slot(for: id, in: material)
            guard let from = order.firstIndex(of: moving) else { throw EditError.notInCut(id) }
            var next = order
            let block = from..<Self.end(ofSlotAt: from, in: order, material: material)
            next.removeSubrange(block)
            if let target {
                let anchor = try slot(for: target, in: material)
                guard let index = next.firstIndex(of: anchor) else { throw EditError.notInCut(target) }
                next.insert(contentsOf: order[block], at: Self.end(ofSlotAt: index, in: next, material: material))
            } else {
                next.insert(contentsOf: order[block], at: 0)
            }
            order = next

        case .zoom(let id, let zoom):
            _ = try segment(id, in: material)
            if let zoom, !zoom.isValid { throw EditError.outOfBounds("zoom") }
            edits[id, default: SegmentEdit()].zoom = zoom?.percent == 100 ? nil : zoom

        case .setPace(let new): pace = new
        case .setShape(let new): shape = new
        case .setCaptions(let isOn): captions.isOn = isOn
        case .setCaptionStyle(let style): captions.style = style
        case .setCaptionPlacement(let placement): captions.placement = placement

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

        case .markReviewed(let item):
            guard origin == .creator else { throw EditError.manualOnly("markReviewed") }
            reviewed = Array(Set(reviewed + [item])).sorted()
        }
    }

    private func segment(_ id: SegmentID, in material: SourceMaterial) throws -> SourceSegment {
        guard let found = material.segment(id) else { throw EditError.unknownSegment(id) }
        return found
    }

    private func slot(for id: SegmentID, in material: SourceMaterial) throws -> TimelineSlot {
        _ = try segment(id, in: material)
        return material.takeGroup(containing: id).map { .takes($0.id) } ?? .segment(id)
    }

    /// Where a slot ends. The rest of a take's line travels with it, along with whatever sits in between.
    static func end(ofSlotAt index: Int, in order: [TimelineSlot], material: SourceMaterial) -> Int {
        guard case .takes(let id) = order[index], let takes = material.takeGroup(id)?.takes else { return index + 1 }
        var end = index + 1
        for next in order.indices[(index + 1)...] {
            guard case .segment(let id) = order[next], let segment = material.segment(id) else { break }
            if let take = material.take(including: id), takes.contains(take) { end = next + 1 } else if segment.attachedTo != nil { break }
        }
        return end
    }

    private static func merged(_ ranges: [MediaRange]) -> [MediaRange] {
        ranges.sorted { $0.start < $1.start }.reduce(into: []) { result, next in
            if let last = result.last, next.start <= last.end {
                result[result.count - 1] = MediaRange(start: last.start, end: max(last.end, next.end))
            } else {
                result.append(next)
            }
        }
    }

    /// Automatic cleanup can repeat the creator's decision but never reverse it.
    private func checkCreatorAllows(_ choice: SegmentEdit.Choice, for id: SegmentID, origin: EditOrigin) throws {
        guard origin == .automatic, let edit = edits[id], edit.author == .creator, let made = edit.choice else { return }
        guard made == choice else { throw EditError.creatorDecided(id) }
    }

    @discardableResult
    private func checkCanCut(_ id: SegmentID, origin: EditOrigin, material: SourceMaterial) throws -> SourceSegment {
        let target = try segment(id, in: material)
        guard !isProtected(id) else { throw EditError.protected(id) }
        try checkCreatorAllows(.removed, for: id, origin: origin)
        // An ordinary pause can be cut even when the pace has already squeezed it out.
        let isOrdinaryPause = followsPace(target) && order.contains(.segment(id))
        guard isOrdinaryPause || timeline(in: material).clip(for: id) != nil else { throw EditError.notInCut(id) }
        return target
    }

    /// Puts a recovered moment back after the closest earlier moment from the same footage.
    private mutating func insert(_ slot: TimelineSlot, material: SourceMaterial) {
        func source(_ slot: TimelineSlot) -> SourceSegment? { segmentID(in: slot).flatMap { material.segment($0) } }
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
