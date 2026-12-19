import Foundation

/// A decision worth the creator's time. An edit with nothing uncertain has none.
public struct ReviewItem: Hashable, Sendable, Identifiable {
    public enum Kind: Hashable, Sendable {
        /// Nobody is talking, but the app kept it because it may be the product shot.
        case quietMoment(SegmentID)
        /// The takes say different things.
        case takes(TakeGroupID)
        /// A line that stayed in, though it may not belong there.
        case unsureLine(SegmentID)
        /// A line that was only said alongside a take that isn't in the cut.
        case droppedLine(SegmentID)
        case clippedWord(SegmentID, WordID)
        case requirement(RequirementID)
    }

    public let kind: Kind

    public var id: String {
        switch kind {
        case .quietMoment(let id): "quiet:\(id)"
        case .takes(let id): "takes:\(id)"
        case .unsureLine(let id): "line:\(id)"
        case .droppedLine(let id): "dropped:\(id)"
        case .clippedWord(_, let id): "word:\(id)"
        case .requirement(let id): "brief:\(id)"
        }
    }
}

extension EditState {
    public func reviewItems(in material: SourceMaterial) -> [ReviewItem] {
        let timeline = timeline(in: material)
        var items = timeline.clippedWords(in: material).compactMap { word -> ReviewItem? in
            let owner = material.segments.first { $0.words.contains { $0.id == word.id } }
            return owner.map { ReviewItem(kind: .clippedWord($0.id, word.id)) }
        }
        let problems = BriefChecker.results(for: self, material: material).filter(\.needsAttention)
        items += problems.map { ReviewItem(kind: .requirement($0.requirement.id)) }
        // A line the brief is already asking for isn't a second thing to check.
        let askedFor = problems.compactMap { problem -> SegmentID? in
            if case .missing(let recovery) = problem.status { recovery?.segmentID } else { nil }
        }
        for segment in material.segments {
            let edit = edits[segment.id]
            guard edit?.author != .creator, edit?.isProtected != true else { continue }
            if segment.kind == .action, timeline.clip(for: segment.id) != nil {
                items.append(ReviewItem(kind: .quietMoment(segment.id)))
            }
            if edit?.author == .automatic, edit?.choice == .kept, !segment.words.isEmpty, timeline.clip(for: segment.id) != nil {
                items.append(ReviewItem(kind: .unsureLine(segment.id)))
            }
            if let owner = segment.attachedTo, !segment.words.isEmpty, !chosenTakes.values.contains(owner), !askedFor.contains(segment.id),
               material.take(including: segment.id) == nil, !isSaid(segment, insteadOf: owner, in: material) {
                items.append(ReviewItem(kind: .droppedLine(segment.id)))
            }
        }
        items += material.takeGroups.filter { $0.needsReview && $0.takes.count > 1 }.map { ReviewItem(kind: .takes($0.id)) }
        return items
    }

    /// True when the take in the cut already has every word that matters.
    private func isSaid(_ segment: SourceSegment, insteadOf take: SegmentID, in material: SourceMaterial) -> Bool {
        guard let group = material.takeGroup(containing: take), let chosen = chosenTakes[group.id] else { return false }
        let heard = material.segments.filter { $0.id == chosen || $0.attachedTo == chosen }
        let known = Set(heard.flatMap { SpokenText.tokens($0.transcript) }.map(Speech.key))
        return SpokenText.tokens(segment.transcript).allSatisfy { word in
            Speech.fillers.contains(word) || Speech.smallWords.contains(word) || known.contains(Speech.key(word))
        }
    }
}

extension ProjectDocument {
    /// Everything uncertain in this cut, including what the creator has already looked at.
    public var reviewItems: [ReviewItem] { state.reviewItems(in: material) }

    /// A brief item stays open until it is fixed or confirmed. Looking at it isn't enough.
    public var openReviewItems: [ReviewItem] {
        reviewItems.filter { item in
            if case .requirement = item.kind { return true }
            return !state.reviewed.contains(item.id)
        }
    }
}
