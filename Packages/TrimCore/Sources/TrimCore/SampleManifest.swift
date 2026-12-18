import Foundation

/// Hand-written sample data. It stands in for speech and take detection, which arrive in M2 and M3.
public struct SampleManifest: Decodable, Sendable {
    struct Clip: Decodable { let id: AssetID; let fileName: String; let durationMs: Int64; let hasAudio: Bool }
    struct SpokenWord: Decodable { let text: String; let startMs: Int64; let endMs: Int64 }
    struct Moment: Decodable {
        let id: SegmentID
        let kind: SourceSegment.Kind
        let title: String
        let startMs: Int64
        let endMs: Int64
        let words: [SpokenWord]
        let attachedTo: SegmentID?
    }
    struct Group: Decodable { let id: TakeGroupID; let title: String; let takes: [SegmentID]; let chosen: SegmentID }
    struct Cut: Decodable { let takes: TakeGroupID?; let segment: SegmentID? }
    struct Rule: Decodable { let id: RequirementID; let title: String; let spoken: String?; let shorterThanMs: Int64? }

    let formatVersion: Int
    let projectID: ProjectID
    let title: String
    let clip: Clip
    let moments: [Moment]
    let takeGroups: [Group]
    let firstCut: [Cut]
    let brief: [Rule]

    public static func project(from data: Data) throws -> ProjectDocument {
        try JSONDecoder().decode(SampleManifest.self, from: data).project()
    }

    private func project() throws -> ProjectDocument {
        guard formatVersion == 1 else { throw EditError.invalidMaterial("Unknown sample format") }
        func span(_ start: Int64, _ end: Int64) -> MediaRange {
            MediaRange(start: .milliseconds(start), end: .milliseconds(end))
        }
        let segments = moments.map { moment in
            let words = moment.words.enumerated().map { index, word in
                Word(id: WordID("\(moment.id)-w\(index + 1)"), text: word.text, range: span(word.startMs, word.endMs))
            }
            return SourceSegment(id: moment.id, assetID: clip.id, range: span(moment.startMs, moment.endMs),
                                 kind: moment.kind, title: moment.title, words: words, attachedTo: moment.attachedTo)
        }
        let asset = SourceAsset(id: clip.id, fileName: clip.fileName, duration: .milliseconds(clip.durationMs),
                                hasAudio: clip.hasAudio, origin: .sample)
        let material = try SourceMaterial(assets: [asset], segments: segments,
                                          takeGroups: takeGroups.map { TakeGroup(id: $0.id, title: $0.title, takes: $0.takes) })
        let order = try firstCut.map { cut -> TimelineSlot in
            if let group = cut.takes { return .takes(group) }
            if let segment = cut.segment { return .segment(segment) }
            throw EditError.invalidMaterial("An entry in the first cut is empty")
        }
        let requirements = try brief.map { rule -> Requirement in
            if let spoken = rule.spoken { return Requirement(id: rule.id, title: rule.title, rule: .spoken(spoken)) }
            if let limit = rule.shorterThanMs {
                return Requirement(id: rule.id, title: rule.title, rule: .shorterThan(.milliseconds(limit)))
            }
            throw EditError.invalidMaterial("\(rule.id) has no rule")
        }
        var chosen: [TakeGroupID: SegmentID] = [:]
        for group in takeGroups { chosen[group.id] = group.chosen }
        let cut = EditState(order: order, chosenTakes: chosen,
                            brief: requirements.isEmpty ? nil : Brief(requirements: requirements))
        return try ProjectDocument(id: projectID, title: title, material: material, firstCut: cut, isSample: true)
    }
}
