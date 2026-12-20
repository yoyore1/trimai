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
    /// Where the creator put them, and their size in percent. Nil is the usual.
    case setCaptionSpot(Spot?, scale: Int?)
    /// Nil is the usual font or colour.
    case setCaptionLetters(font: WordFont?, colour: Int?)
    /// Divides a moment in two, so each half can be cut, moved or zoomed by itself.
    case split(SegmentID, at: MediaTime)
    /// Nil follows the speed of the whole video.
    case speed(SegmentID, Int?)
    case setSpeed(Int)

    // The creator does these directly. A proposal can't ask for them.
    case unlock(SegmentID)
    case correctCaption(WordID, String?)
    case setBrief(Brief?)
    case confirm(RequirementID)
    case markReviewed(String)
    /// Drags the edges of one piece. It can grow back into footage that was cut, up to the piece beside it.
    case reshape(SegmentID, from: MediaRange, to: MediaRange)
    /// Puts back part of a moment that is still in the cut.
    case uncutRange(SegmentID, MediaRange)
    case setSound(SoundSettings)
    /// Adds it, or replaces the one with the same ID.
    case setText(TextOverlay)
    case removeText(TextID)
    case setInsert(Insert)
    case removeInsert(InsertID)
    /// Which part of the footage is seen. Nil is the middle.
    case setFraming(Framing?)
    case setLight(Light?)
    /// Nil follows the light of the whole video.
    case light(SegmentID, Light?)
    case setAddedSound(AddedSound)
    case removeAddedSound(SoundID)
    /// Nil goes back to the hook the video was filmed with.
    case chooseHook(HookID?)
    /// The lines a new hook replaces.
    /// Without a hook, every hook replaces the same lines.
    case setHookLines([HookLine], for: HookID? = nil)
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
        var (next, material) = (self, material)
        for operation in operations {
            if case .split(let id, let time) = operation {
                material = try next.split(id, at: time, material: material)
            } else {
                try next.apply(operation, origin: origin, material: material)
            }
        }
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
            // Picking a take means hearing it, so a newer hook that hides it steps aside.
            if let segment = material.segment(take), !hidden(segment, in: material).isEmpty { hooks?.chosen = nil }
            chosenTakes[groupID] = take
            if edits[take]?.choice == .removed {
                edits[take]?.choice = nil
                edits[take]?.author = nil
                edits[take]?.reason = nil
            }
            if !order.contains(.takes(groupID)) { insert(.takes(groupID), material: material) }

        case .keepRange(let id), .restoreRange(let id):
            let target = try segment(id, in: material)
            try checkCreatorAllows(.kept, for: id, origin: origin)
            if let hook = filmedHook(with: id), hook.id != hooks?.chosen { throw EditError.notInCut(id) }
            if case .restoreRange = operation, origin != .automatic { unhide(target.range, of: target) }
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
        case .setShape(let new):
            // Where the picture sat in the old shape says nothing about the new one.
            if new != shape { framing = nil }
            shape = new
        case .setCaptions(let isOn): captions.isOn = isOn
        case .setCaptionStyle(let style): captions.style = style
        case .setCaptionPlacement(let placement): (captions.placement, captions.spot) = (placement, nil)
        case .setCaptionLetters(let font, let colour): (captions.font, captions.colour) = (font == .clean ? nil : font, colour)
        case .setCaptionSpot(let spot, let scale): (captions.spot, captions.scale) = (spot, scale == 100 ? nil : scale)

        case .split: preconditionFailure("A split changes the footage list, so applying(_:) handles it")

        case .speed(let id, let percent):
            _ = try segment(id, in: material)
            if let percent, !Speed.choices.contains(percent) { throw EditError.outOfBounds("speed") }
            edits[id, default: SegmentEdit()].speed = percent == speed ?? 100 ? nil : percent

        case .setSpeed(let percent):
            guard Speed.choices.contains(percent) else { throw EditError.outOfBounds("speed") }
            speed = percent == 100 ? nil : percent
            for id in edits.keys { edits[id]?.speed = nil }

        case .reshape(let id, let old, let new):
            guard origin == .creator else { throw EditError.manualOnly("reshape") }
            let target = try segment(id, in: material)
            var pieces = timeline(in: material).clips(for: id).map(\.source)
            guard let index = pieces.firstIndex(of: old) else { throw EditError.notInCut(id) }
            let room = MediaRange(start: index > 0 ? pieces[index - 1].end : target.range.start,
                                  end: index + 1 < pieces.count ? pieces[index + 1].start : target.range.end)
            guard new.isValid, room.contains(new) else { throw EditError.invalidRange(id) }
            pieces[index] = new
            let whole = MediaRange(start: pieces[0].start, end: pieces[pieces.count - 1].end)
            var edit = edits[id] ?? SegmentEdit()
            edit.trim = whole == target.range ? nil : whole
            edit.holes = whole.removing(pieces)
            edits[id] = edit

        case .uncutRange(let id, let range):
            guard origin == .creator else { throw EditError.manualOnly("uncutRange") }
            let target = try segment(id, in: material)
            guard range.isValid, target.range.contains(range) else { throw EditError.invalidRange(id) }
            unhide(range, of: target)
            guard var edit = edits[id] else { return }
            edit.holes = edit.holes.flatMap { $0.removing([range]) }
            if let trim = edit.trim, !trim.contains(range) {
                // Reaching past the trim brings back this range, and leaves what lies between them out.
                let whole = MediaRange(start: min(trim.start, range.start), end: max(trim.end, range.end))
                edit.holes = Self.merged(edit.holes + whole.removing([trim, range]))
                edit.trim = whole == target.range ? nil : whole
            }
            edits[id] = edit

        case .setSound(let new):
            guard origin == .creator else { throw EditError.manualOnly("setSound") }
            sound = new == .asFilmed ? nil : new

        case .setText(var text):
            guard origin == .creator else { throw EditError.manualOnly("setText") }
            text.text = text.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if text.scale == 100 { text.scale = nil }
            // It keeps its place, so its row stays where it is.
            let index = texts?.firstIndex { $0.id == text.id }
            if let index { texts?[index] = text } else { texts = (texts ?? []) + [text] }

        case .removeText(let id):
            guard origin == .creator else { throw EditError.manualOnly("removeText") }
            let rest = (texts ?? []).filter { $0.id != id }
            texts = rest.isEmpty ? nil : rest

        case .setInsert(let insert):
            guard origin == .creator else { throw EditError.manualOnly("setInsert") }
            let index = inserts?.firstIndex { $0.id == insert.id }
            if let index { inserts?[index] = insert } else { inserts = (inserts ?? []) + [insert] }

        case .removeInsert(let id):
            guard origin == .creator else { throw EditError.manualOnly("removeInsert") }
            let rest = (inserts ?? []).filter { $0.id != id }
            inserts = rest.isEmpty ? nil : rest

        case .setFraming(let new):
            guard origin == .creator else { throw EditError.manualOnly("setFraming") }
            if let new, !new.isValid { throw EditError.outOfBounds("framing") }
            framing = new == Framing() ? nil : new

        case .setLight(let new):
            guard origin == .creator else { throw EditError.manualOnly("setLight") }
            light = new == .asFilmed ? nil : new

        case .light(let id, let new):
            guard origin == .creator else { throw EditError.manualOnly("light") }
            _ = try segment(id, in: material)
            edits[id, default: SegmentEdit()].light = new == light ?? .asFilmed ? nil : new

        case .setAddedSound(let added):
            guard origin == .creator else { throw EditError.manualOnly("setAddedSound") }
            let index = sounds?.firstIndex { $0.id == added.id }
            if let index { sounds?[index] = added } else { sounds = (sounds ?? []) + [added] }

        case .removeAddedSound(let id):
            guard origin == .creator else { throw EditError.manualOnly("removeAddedSound") }
            let rest = (sounds ?? []).filter { $0.id != id }
            sounds = rest.isEmpty ? nil : rest

        case .chooseHook(let id):
            guard origin != .automatic else { throw EditError.manualOnly("chooseHook") }
            try chooseHook(id)

        case .setHookLines(let lines, let id):
            guard origin == .creator else { throw EditError.manualOnly("setHookLines") }
            guard hooks != nil else { throw EditError.unknownHook }
            let sorted = lines.sorted { ($0.asset, $0.range.start) < ($1.asset, $1.range.start) }
            if let id, let index = hooks?.filmed.firstIndex(where: { $0.id == id && $0.replaces != nil }) { hooks?.filmed[index].replaces = sorted } else {
                hooks?.replaced = sorted
                if id == nil { for index in (hooks?.filmed ?? []).indices { hooks?.filmed[index].replaces = nil } }
            }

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

    /// Both halves keep the trims, cuts and choices that fall in them. Returns the footage with the new moment in it.
    private mutating func split(_ id: SegmentID, at time: MediaTime, material: SourceMaterial) throws -> SourceMaterial {
        let split = Split(segment: id, at: time)
        let divided = try material.splitting(split)
        guard let slot = order.firstIndex(of: try self.slot(for: id, in: material)), let first = divided.segment(id), let second = divided.segment(split.second) else {
            throw EditError.notInCut(id)
        }
        if let edit = edits[id] {
            for part in [first, second] {
                var own = edit
                own.holes = edit.holes.compactMap { $0.clamped(to: part.range) }
                if let trim = edit.trim {
                    // Nothing of this half was in the cut, so it starts out cut.
                    if let inside = trim.clamped(to: part.range) { own.trim = inside == part.range ? nil : inside } else {
                        (own.trim, own.choice, own.author, own.isProtected) = (nil, .removed, .creator, false)
                    }
                }
                edits[part.id] = own
            }
        }
        order.insert(.segment(split.second), at: slot + 1)
        splits = (splits ?? []) + [split]
        if let hook = hooks?.filmed.firstIndex(where: { $0.segments.contains(id) }), let part = hooks?.filmed[hook].segments.firstIndex(of: id) {
            hooks?.filmed[hook].segments.insert(split.second, at: part + 1)
        }
        // One quiet moment is one thing to check, however many pieces it's in.
        if second.kind == .action { reviewed = (reviewed + [ReviewItem(kind: .quietMoment(second.id)).id]).sorted() }
        return divided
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
