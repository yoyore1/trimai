import Foundation
import Testing
@testable import TrimCore

/// Loads the same manifest the app uses, so the tests and the app can't disagree about the sample.
func coffee() throws -> ProjectDocument {
    let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
    return try SampleManifest.project(from: Data(contentsOf: root.appendingPathComponent("Fixtures/SweetCoffee/manifest.json")))
}

let useA = EditOperation.chooseTake(group: "opening", take: "A")
let useB = EditOperation.chooseTake(group: "opening", take: "B")

extension ProjectDocument {
    func status(_ id: RequirementID) -> RequirementStatus? {
        briefResults.first { $0.requirement.id == id }?.status
    }
}

@Suite("Sweet Coffee") struct CoffeeTests {
    @Test func originalIs24SecondsAndFirstCutIs13() throws {
        let project = try coffee()
        #expect(project.isSample)
        #expect(project.material.assets[0].duration == .seconds(24))
        #expect(project.timeline.duration == .seconds(13))
        #expect(project.timeline.segmentIDs == ["A", "brand", "pour", "ending", "code"])
        #expect(project.briefResults.allSatisfy { !$0.needsAttention })
    }

    @Test func fullRevisionGoes13Then10Then13() throws {
        var project = try coffee()
        try project.apply([useB], summary: "Second opening")
        #expect(project.timeline.duration == .seconds(10))
        #expect(project.timeline.segmentIDs == ["B", "brand", "pour", "ending"])
        guard case .missing(let recovery?) = project.status("spoken-offer") else {
            Issue.record("The line should be missing but recoverable"); return
        }
        #expect(recovery.segmentID == "code")
        #expect(recovery.source.start >= .seconds(8) && recovery.source.end <= .seconds(11))

        try project.apply([.restoreRange(recovery.segmentID)], summary: "Discount line back")
        #expect(project.timeline.duration == .seconds(13))
        #expect(project.state.isProtected("code"))
        #expect(project.briefResults.allSatisfy { !$0.needsAttention })
    }

    @Test func restoredLineSurvivesEverySwap() throws {
        var project = try coffee()
        try project.apply([useB], summary: "B")
        try project.apply([.restoreRange("code")], summary: "Restore")
        for take in [useA, useB, useA, useB] {
            try project.apply([take], summary: "Swap")
            #expect(project.timeline.clip(for: "code") != nil)
            #expect(project.timeline.duration == .seconds(13))
        }
    }

    @Test func removedLineStaysRemoved() throws {
        var project = try coffee()
        try project.apply([.removeRange("code")], summary: "Remove")
        #expect(project.timeline.duration == .seconds(10))
        try project.apply([useB], summary: "B")
        try project.apply([useA], summary: "A")
        #expect(project.timeline.clip(for: "code") == nil)
    }

    @Test func untouchedLineFollowsItsTake() throws {
        var project = try coffee()
        try project.apply([useB], summary: "B")
        try project.apply([useA], summary: "A")
        #expect(project.timeline.duration == .seconds(13))
    }

    @Test func removingOnlyThePourIsAlsoTenSecondsWithADifferentChecklist() throws {
        var project = try coffee()
        try project.apply([.removeRange("pour")], summary: "No pour")
        #expect(project.timeline.duration == .seconds(10))
        #expect(project.briefResults.allSatisfy { !$0.needsAttention })
        try project.apply([useB], summary: "B")
        #expect(project.timeline.duration == .seconds(7))
        #expect(project.status("spoken-offer").map { if case .missing(_?) = $0 { true } else { false } } == true)
    }

    @Test func swapChangesOnlyTheOpening() throws {
        var project = try coffee()
        try project.apply([.trimRange("pour", to: MediaRange(start: .seconds(18), end: .seconds(20)))], summary: "Trim")
        let body = project.timeline.clips.filter { ["brand", "pour", "ending"].contains($0.segmentID) }.map(\.source)
        try project.apply([useB], summary: "B")
        #expect(project.timeline.clips.filter { ["brand", "pour", "ending"].contains($0.segmentID) }.map(\.source) == body)
        #expect(project.material.takeGroups[0].takes == ["A", "B"])
    }

    @Test func anotherProjectInheritsNothing() throws {
        var first = try coffee()
        try first.apply([useB, .restoreRange("code"), .setCaptions(true)], summary: "Edits")
        let clip = SourceAsset(id: "serum", fileName: "serum.mov", duration: .seconds(5), hasAudio: true)
        let material = try SourceMaterial(assets: [clip], segments: [
            SourceSegment(id: "hello", assetID: "serum", range: MediaRange(start: .zero, end: .seconds(5)),
                          kind: .speech, title: "Hello"),
        ])
        var second = try ProjectDocument(title: "Serum", material: material,
                                         firstCut: EditState(order: [.segment("hello")]))
        #expect(second.state.brief == nil && second.briefResults.isEmpty)
        #expect(!second.state.captions.isOn && second.state.edits.isEmpty)
        #expect(throws: EditError.unknownSegment("code")) { try second.apply([.restoreRange("code")], summary: "x") }
        #expect(!String(decoding: try JSONEncoder().encode(second), as: UTF8.self).contains("BEAN15"))
    }

    @Test func recoveredMomentGoesBackInSourceOrder() throws {
        var project = try coffee()
        try project.apply([.restoreRange("hold")], summary: "Hold")
        #expect(project.timeline.segmentIDs == ["A", "brand", "pour", "hold", "ending", "code"])
    }
}

@Suite("Versions, undo and saving") struct VersionTests {
    @Test func versionTwoNeverChangesVersionOne() throws {
        var project = try coffee()
        try project.recordExport(revision: "v1-r1", fileName: project.exportFileName, duration: .seconds(13), date: .now)
        #expect(project.exports[0].fileName == "Sweet-Coffee-V1-Hook1-Clean.mp4")
        let original = project.version("v1")

        #expect(throws: EditError.versionIsSaved("v1")) { try project.apply([useB], summary: "B") }
        #expect(try project.makeVersion() == "v2")
        try project.apply([useB], summary: "B")
        try project.apply([.restoreRange("code")], summary: "Restore")
        try project.apply([.setCaptions(true)], summary: "Captions")
        #expect(project.exportFileName == "Sweet-Coffee-V2-Hook2-Captions.mp4")
        try project.recordExport(revision: project.version.currentRevisionID, fileName: project.exportFileName,
                                 duration: project.timeline.duration, date: .now)
        try project.undo()
        #expect(project.version("v1") == original)
        #expect(project.version("v2")?.parent == "v1")
        #expect(project.exports.map(\.fileName) == ["Sweet-Coffee-V1-Hook1-Clean.mp4", "Sweet-Coffee-V2-Hook2-Captions.mp4"])
        #expect(project.exports[1].state.captions.isOn)
    }

    @Test func undoWorksAfterReopening() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("trim-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        var project = try coffee()
        try project.apply([useB], summary: "B")
        try project.apply([.setCaptions(true)], summary: "Captions")
        try project.apply([.restoreRange("code")], summary: "Restore")
        try FileProjectStore(directory: folder).save(project)

        let store = try FileProjectStore(directory: folder)
        #expect(try store.projectIDs() == [project.id])
        var reopened = try store.load(project.id)
        #expect(reopened == project)
        #expect(reopened.state.isProtected("code"))

        try reopened.undo()
        #expect(reopened.timeline.duration == .seconds(10))
        #expect(!reopened.captionLines.contains { $0.text.contains("BEAN15") })
        #expect(reopened.status("spoken-offer").map { if case .missing = $0 { true } else { false } } == true)
        try reopened.redo()
        #expect(reopened == project)
        try reopened.undo(); try reopened.undo(); try reopened.undo()
        #expect(throws: EditError.nothingToUndo) { try reopened.undo() }
    }

    @Test func revisionNumbersAreNeverReused() throws {
        var project = try coffee()
        try project.apply([useB], summary: "B")
        let undone = project.version.currentRevisionID
        try project.undo()
        try project.apply([.setCaptions(true)], summary: "Captions")
        #expect(undone == "v1-r2")
        #expect(project.version.currentRevisionID == "v1-r3")
        #expect(!project.version.canRedo)
    }

    @Test func damagedAndNewerFilesAreRefused() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("trim-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try FileProjectStore(directory: folder)
        let project = try coffee()
        try store.save(project)
        let file = folder.appendingPathComponent("sample-sweet-coffee.json")
        let good = try String(contentsOf: file, encoding: .utf8)

        try good.replacingOccurrences(of: "\"isOn\":false", with: "\"isOn\":true").write(to: file, atomically: true, encoding: .utf8)
        #expect(throws: ProjectStoreError.damaged(project.id)) { try store.load(project.id) }
        try String(good.prefix(200)).write(to: file, atomically: true, encoding: .utf8)
        #expect(throws: ProjectStoreError.damaged(project.id)) { try store.load(project.id) }
        try "{\"schemaVersion\":99}".write(to: file, atomically: true, encoding: .utf8)
        #expect(throws: ProjectStoreError.newerSchema(99)) { try store.load(project.id) }
        #expect(throws: ProjectStoreError.notFound("other")) { try store.load("other") }
    }
}
