import Foundation

/// One sentence somebody said, for editing a video by its words.
public struct SpokenSentence: Hashable, Sendable, Identifiable {
    public let segmentID: SegmentID
    public let words: [Word]
    /// The footage that goes when the sentence goes. Sentences in the same moment share it out without gaps.
    public let range: MediaRange
    /// The words that are heard in the cut.
    public let heard: Set<WordID>
    /// Said in a take that isn't the one in the cut.
    public let isOtherTake: Bool
    /// A new hook plays instead of it.
    public let isReplaced: Bool

    public var id: WordID { words[0].id }
    public var text: String { words.map(\.text).joined(separator: " ") }
    public var isInCut: Bool { !heard.isEmpty }
}

extension EditState {
    /// Everything that was said, in the order of the cut, with what was left out in its place.
    public func sentences(in material: SourceMaterial) -> [SpokenSentence] {
        let heard = Set(timeline(in: material).keptWords(in: material).map(\.word.id))
        var ids: [SegmentID] = []
        for slot in order {
            switch slot {
            case .segment(let id): ids.append(id)
            case .takes(let id):
                let chosen = chosenTakes[id]
                ids += [chosen].compactMap { $0 } + (material.takeGroup(id)?.takes ?? []).filter { $0 != chosen }
            }
        }
        let known = Set(ids)
        ids += material.segments.map(\.id).filter { !known.contains($0) }
        return ids.compactMap(material.segment).flatMap { segment -> [SpokenSentence] in
            let isOther = material.take(including: segment.id).map { take in material.takeGroup(containing: take).map { chosenTakes[$0.id] != take } ?? false }
                ?? (filmedHook(with: segment.id).map { $0.id != hooks?.chosen } ?? false)
            return segment.sentences.map { words, range in
                SpokenSentence(segmentID: segment.id, words: words, range: range, heard: heard.intersection(words.map(\.id)),
                               isOtherTake: isOther && !words.contains { heard.contains($0.id) },
                               isReplaced: !isOther && isReplacedByHook(range, of: segment.id, in: material))
            }
        }
    }

    /// Takes one sentence out. Nothing else in the same moment changes.
    public func cutting(_ sentence: SpokenSentence, in material: SourceMaterial, unlocks: Bool = true) -> [EditOperation] {
        let id = sentence.segmentID
        let others = sentences(in: material).contains { $0.segmentID == id && $0.id != sentence.id && $0.isInCut }
        return (unlocks && isProtected(id) ? [.unlock(id)] : []) + [others ? .cutRange(id, sentence.range) : .removeRange(id)]
    }

    /// Puts one sentence back, and only that one.
    public func restoring(_ sentence: SpokenSentence, in material: SourceMaterial) -> [EditOperation] {
        let id = sentence.segmentID
        if sentence.isOtherTake, let hook = filmedHook(with: id) { return [.chooseHook(hook.id)] }
        if sentence.isOtherTake, let take = material.take(including: id), let group = material.takeGroup(containing: take) {
            return [.chooseTake(group: group.id, take: take)]
        }
        guard timeline(in: material).clip(for: id) == nil, !sentence.isReplaced else { return [.uncutRange(id, sentence.range)] }
        let others = sentences(in: material).filter { $0.segmentID == id && $0.id != sentence.id }
        return [.restoreRange(id)] + (others.isEmpty ? [] : [.unlock(id)]) + others.map { .cutRange(id, $0.range) }
    }
}

extension SourceSegment {
    /// A recogniser that writes no full stops would make one endless sentence, so a long one also ends at a comma or where it runs on.
    private static let longest = 28

    var sentences: [(words: [Word], range: MediaRange)] {
        var groups: [[Word]] = [[]]
        for word in words {
            groups[groups.count - 1].append(word)
            let count = groups[groups.count - 1].count
            if SpokenText.endsSentence(word.text) || count >= Self.longest || (count > 16 && word.text.hasSuffix(",")) { groups.append([]) }
        }
        groups.removeAll(where: \.isEmpty)
        var start = range.start
        return groups.enumerated().map { index, words in
            let end = index + 1 < groups.count ? words[words.count - 1].range.end.halfway(to: groups[index + 1][0].range.start) : range.end
            defer { start = end }
            return (words, MediaRange(start: start, end: end))
        }
    }
}
