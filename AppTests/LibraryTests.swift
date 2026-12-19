import Foundation
import Testing
import TrimCore
import TrimMedia
@testable import TrimAI

@Suite("Library and first cuts", .timeLimit(.minutes(3))) @MainActor struct LibraryTests {
    private let library = TestLibrary()
    private let kitchen = ScriptedListener(lines: [("Watch what this does", 1000, 2500), ("And that is the whole trick.", 5000, 7000)])

    @Test func theLibraryComesBackAfterClosing() async throws {
        let first = await library.open()
        var project = try #require(first.addSample())
        try project.apply([.setCaptions(true)], summary: "Turned captions on")
        #expect(first.save(project))
        first.intro.next()
        first.draft.script = "Line one"

        let second = await library.open()
        #expect(second.projects == [project])
        #expect(second.intro == first.intro && second.draft.script == "Line one")
    }

    @Test func aVideoBecomesAnEditableProject() async throws {
        let app = await library.open(listener: kitchen)
        let clip = try await TestClip.make(seconds: 9, tones: [1...2.5, 5...7])
        let result = await app.addToDraft(count: 1) { _ in clip }
        #expect(result.added == 1 && result.problem == nil && app.draft.clips.count == 1)
        // The borrowed copy is cleared away. The app keeps its own.
        #expect(!FileManager.default.fileExists(atPath: clip.path) && library.originals.count == 1)

        try app.startCutting()
        #expect(app.draft == Draft())
        try await eventually("The first cut never arrived") { app.projects.count == 1 }
        var project = try #require(app.projects.first)
        #expect(app.queue.jobs.isEmpty)
        #expect(project.timeline.duration < .seconds(9))
        // Captions start off, and have every kept word once they're on.
        #expect(project.captionLines.isEmpty)
        try project.apply([.setCaptions(true)], summary: "Turned captions on")
        #expect(project.captionLines.map(\.text).joined(separator: " ").contains("the whole trick"))
        #expect(app.missingFootage(in: project).isEmpty)
    }

    @Test func aFileThatIsntAVideoDoesntStopTheOthers() async throws {
        let app = await library.open()
        let good = try await TestClip.make(seconds: 2)
        let bad = TestClip.folder.appendingPathComponent("notes.mov")
        try Data("hello".utf8).write(to: bad)
        let result = await app.addToDraft(count: 2) { $0 == 0 ? bad : good }
        #expect(result.added == 1 && result.problem == "That video can’t be opened. Try another one.")
        #expect(app.draft.clips.count == 1)
    }

    @Test func oneFailureInABatchLeavesTheRestAlone() async throws {
        let app = await library.open(listener: kitchen)
        for seconds in [8.0, 9, 10] { try await app.addToDraft(TestClip.make(seconds: seconds, tones: [1...2.5, 5...7]), origin: .imported) }
        app.draft.combines = false
        let lost = app.draft.clips[1].job.asset
        try FileManager.default.removeItem(at: app.original(lost))
        try app.startCutting()
        #expect(app.queue.jobs.count == 3)
        try await eventually("The other two didn’t finish") { app.projects.count == 2 && app.queue.jobs.count == 1 }
        #expect(app.queue.jobs[0].failure == .missingFile && app.queue.jobs[0].clips[0].asset == lost)
    }

    @Test func workThatWasCutShortStartsAgainNextTime() async throws {
        let first = await library.open(listener: ScriptedListener(neverAnswers: true))
        try await first.addToDraft(TestClip.make(seconds: 9, tones: [1...2.5, 5...7]), origin: .recorded)
        try first.startCutting()
        let job = first.queue.jobs[0].id
        try await eventually("The job didn’t start") { first.queue.jobs[0].isRunning }

        let second = await library.open(listener: kitchen)
        try await eventually("The job didn’t pick up again") { second.project(job) != nil }
        #expect(second.queue.jobs.isEmpty)
        first.cancel(job)
    }

    @Test func withoutSpeechRecognitionThereIsStillACut() async throws {
        let app = await library.open(listener: ScriptedListener(error: .notAllowed))
        try await app.addToDraft(TestClip.make(seconds: 9, tones: [1...3, 6...8]), origin: .imported)
        try app.startCutting()
        try await eventually("The first cut never arrived") { app.projects.count == 1 }
        #expect(app.projects[0].material.hasUnheardSpeech)
    }

    @Test func missingSpeechFilesCanBeTriedAgain() async throws {
        let app = await library.open(listener: ScriptedListener(error: .needsDownload))
        try await app.addToDraft(TestClip.make(seconds: 9, tones: [1...3, 6...8]), origin: .imported)
        try app.startCutting()
        try await eventually("The job didn’t stop") { app.queue.jobs.first?.failure != nil }
        #expect(app.queue.jobs[0].failure == .needsDownload && JobFailure.needsDownload.canRetry && app.projects.isEmpty)
    }

    @Test func deletedFootageIsKeptUntilItIsErased() async throws {
        let app = await library.open(listener: kitchen)
        try await app.addToDraft(TestClip.make(seconds: 9, tones: [1...2.5, 5...7]), origin: .imported)
        try app.startCutting()
        try await eventually("The first cut never arrived") { app.projects.count == 1 }
        let project = app.projects[0]
        app.delete(project.id)
        #expect(app.projects.isEmpty && app.deleted == [project] && library.originals.count == 1)
        app.restore(project.id)
        #expect(app.projects == [project])
        app.delete(project.id)
        app.deleteForever(project.id)
        #expect(app.deleted.isEmpty && library.originals.isEmpty)
    }

    @Test func onlyTheSameRecordingCanReplaceAMissingOne() async throws {
        let app = await library.open(listener: kitchen)
        let clip = try await TestClip.make(seconds: 9, tones: [1...2.5, 5...7])
        try await app.addToDraft(clip, origin: .imported)
        try app.startCutting()
        try await eventually("The first cut never arrived") { app.projects.count == 1 }
        try FileManager.default.removeItem(at: app.original(app.projects[0].material.assets[0]))
        let missing = app.missingFootage(in: app.projects[0])
        #expect(missing.count == 1)
        let other = try await TestClip.make(seconds: 5, tones: [1...2])
        #expect(await app.relink(missing[0], with: other) == false)
        #expect(await app.relink(missing[0], with: clip))
        #expect(app.missingFootage(in: app.projects[0]).isEmpty)
    }

    @Test func aPickupJoinsTheProject() async throws {
        let app = await library.open(listener: ScriptedListener(lines: [("Use code BEAN15.", 500, 2000)]))
        let sample = try #require(app.addSample())
        let before = sample.timeline.duration
        try await app.addPickup(TestClip.make(seconds: 3, tones: [0.5...2]), to: sample.id, after: nil)
        let project = try #require(app.project(sample.id))
        #expect(project.timeline.duration > before && project.material.assets.count == 2)
        #expect(project.material.segments.last?.transcript == "Use code BEAN15.")
    }

    @Test func savingPastASavedVersionLeavesItAlone() async throws {
        let app = await library.open()
        var project = try #require(app.addSample())
        try project.recordExport(revision: project.version.currentRevisionID, fileName: "One.mp4", duration: project.timeline.duration, date: Date())
        #expect(app.save(project))
        let editor = EditorModel(project: project, app: app)
        #expect(editor.apply([.setCaptions(true)], "Turned captions on"))
        #expect(editor.project.versions.count == 2 && editor.project.version.number == 2)
        #expect(editor.project.versions[0] == project.versions[0])
        editor.undo()
        #expect(!editor.state.captions.isOn)
    }

    @Test func anOldSuggestionIsRefused() async throws {
        let app = await library.open()
        let editor = EditorModel(project: try #require(app.addSample()), app: app)
        let old = Proposal(baseRevision: editor.project.version.currentRevisionID, operations: [.setPace(.tight)], preserve: [], requiresReview: [])
        #expect(editor.apply([.setCaptions(true)], "Turned captions on"))
        let before = editor.project
        #expect(!editor.accept(old, "Tighter"))
        #expect(editor.project == before && app.toast?.text == "The edit has changed since. Ask again.")
    }
}
