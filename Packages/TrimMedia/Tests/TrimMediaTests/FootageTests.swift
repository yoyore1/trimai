import AVFoundation
import Foundation
import Testing
import TrimCore
@testable import TrimMedia

/// Answers with a fixed transcript, so the rest of the pipeline can be tested without a recogniser.
private struct ScriptedListener: Listening {
    let lines: [(String, Double, Double)]
    var error: ListeningError?
    var downloadsFirst = false

    func prepare(for locale: Locale, onDownload: @Sendable () async -> Void) async {
        if downloadsFirst { await onDownload() }
    }

    func words(in recording: URL, locale: Locale) async throws -> [HeardWord] {
        if let error { throw error }
        let file = try AVAudioFile(forReading: recording)
        #expect(file.processingFormat.sampleRate == 16_000)
        return lines.flatMap { WordTiming.share($0.0.split(separator: " ").map(String.init), start: $0.1, end: $0.2, confidence: 0.9) }
    }
}

@Suite("Taking in footage", .serialized, .timeLimit(.minutes(3))) struct FootageTests {
    @Test func importKeepsOneUntouchedCopy() async throws {
        let clip = try await TestClip.make(seconds: 2, isRotated: true)
        let home = TestClip.folder
        let (asset, info) = try await ClipImporter.keep(clip, in: home, origin: .imported)
        #expect(info.size == CGSize(width: 360, height: 640) && info.naturalShape == .vertical)
        #expect(asset.duration == .seconds(2) && asset.hasAudio)
        #expect(try Data(contentsOf: home.appendingPathComponent(asset.fileName)) == Data(contentsOf: clip))
        let again = try await ClipImporter.keep(clip, in: home, origin: .imported)
        #expect(again.asset == asset)
        #expect(try FileManager.default.contentsOfDirectory(atPath: home.path).count == 1)

        let other = try await ClipImporter.keep(TestClip.make(seconds: 1, size: CGSize(width: 640, height: 360), tones: nil), in: home, origin: .imported)
        #expect(other.asset.fingerprint != asset.fingerprint && !other.asset.hasAudio && other.info.naturalShape == .original)
    }

    @Test func filesThatAreNotVideosAreRefused() async throws {
        let text = TestClip.folder.appendingPathComponent("notes.mov")
        try Data("hello".utf8).write(to: text)
        await #expect(throws: ImportError.unreadable) { try await ClipImporter.inspect(text) }
        await #expect(throws: ImportError.missing) { try await ClipImporter.inspect(URL(fileURLWithPath: "/nowhere.mov")) }
    }

    @Test func movementTellsAPourFromAPause() async throws {
        let clip = try await TestClip.make(seconds: 6, size: CGSize(width: 180, height: 320), movement: 3...6)
        func average(_ range: MediaRange) async -> Float {
            let samples = await MotionReader.samples(from: clip, gaps: [range], talking: [])
            return samples.reduce(0) { $0 + $1.amount } / Float(max(1, samples.count))
        }
        let still = await average(MediaRange(start: .zero, end: .milliseconds(2800)))
        let moving = await average(MediaRange(start: .milliseconds(3200), end: .seconds(6)))
        #expect(moving > 0.03 && moving > still * 1.5)
    }

    @Test func longClipsSplitInTheirQuietestPlaces() {
        let loud = (0..<6000).map { index -> Float in (2100..<2120).contains(index) || (4000..<4020).contains(index) ? -70 : -20 }
        let parts = FootageAnalyst.stretches(of: MediaRange(start: .zero, end: .seconds(120)),
                                             loudness: LoudnessTrack(step: .milliseconds(20), decibels: loud))
        #expect(parts.count == 3)
        #expect((42.0...42.4).contains(parts[0].end.seconds) && (80.0...80.4).contains(parts[1].end.seconds))
        #expect(parts.last?.end == .seconds(120) && parts.allSatisfy(\.isValid))
    }

    @Test func footageBecomesAnEditableProjectThatExports() async throws {
        let clip = try await TestClip.make(seconds: 9, tones: [1...2.5, 5...7], movement: 2.6...4.9)
        let home = TestClip.folder
        let (asset, _) = try await ClipImporter.keep(clip, in: home, origin: .imported)
        let job = ProcessingJob(title: "Kitchen", clips: [JobClip(asset: asset)])
        let analyst = FootageAnalyst(listener: ScriptedListener(lines: [("Watch what this does", 1, 2.5), ("And that is the whole trick.", 5, 7)]))
        let project = try await analyst.project(for: job, originals: { home.appendingPathComponent($0.fileName) })
        #expect(project.id == job.id && project.title == "Kitchen")
        // The quiet part moved, so it stays and gets flagged. A third of a second stays before the first line, and the dead air at the end goes.
        #expect(project.openReviewItems.count == 1)
        #expect(project.timeline.duration.seconds < 7 && project.timeline.duration.seconds > 6)
        let file = try await CutExporter.export(RenderPlan(project: project) { home.appendingPathComponent($0.fileName) },
                                                to: home.appendingPathComponent(project.exportFileName))
        #expect(file.url.lastPathComponent == "Kitchen-V1-Clean.mp4")
    }

    @Test func aPickerChoosesTheLinesAndOurRulesStepInWithoutOne() async throws {
        struct Picker: LinePicking {
            let answer: LineChoice?
            func choice(for lines: [SpokenLine]) async -> LineChoice? { lines.count == 2 ? answer : nil }
        }
        let clip = try await TestClip.make(seconds: 9, tones: [1...2.5, 5...7])
        let asset = SourceAsset(id: "clip", fileName: "clip.mov", duration: .seconds(9), hasAudio: true)
        let analyst = FootageAnalyst(listener: ScriptedListener(lines: [("Watch what this does", 1, 2.5), ("And that is the whole trick.", 5, 7)]))
        for (picker, count) in [(Picker(answer: LineChoice(leftOut: [0])), 6), (Picker(answer: nil), 10), (nil, 10)] {
            let project = try await analyst.project(for: ProcessingJob(title: "Picked", clips: [JobClip(asset: asset)]), originals: { _ in clip }, picker: picker)
            #expect(project.timeline.keptWords(in: project.material).count == count)
        }
    }

    @Test func everyStageIsReportedAsItHappens() async throws {
        actor Stages {
            var seen: [FootageAnalyst.Stage] = []
            func add(_ stage: FootageAnalyst.Stage) { seen.append(stage) }
        }
        let clip = try await TestClip.make(seconds: 3, tones: [0.5...1.5])
        let asset = SourceAsset(id: "clip", fileName: "clip.mov", duration: .seconds(3), hasAudio: true)
        for downloads in [true, false] {
            let stages = Stages()
            let analyst = FootageAnalyst(listener: ScriptedListener(lines: [("Coffee first", 0.5, 1.5)], downloadsFirst: downloads))
            _ = try await analyst.project(for: ProcessingJob(title: "Stages", clips: [JobClip(asset: asset)]), originals: { _ in clip }) { await stages.add($0) }
            let expected: [FootageAnalyst.Stage] = downloads ? [.downloading, .listening, .watching, .cutting] : [.listening, .watching, .cutting]
            #expect(await stages.seen == expected)
        }
    }

    @Test func withoutPermissionOnlySilencesAreCut() async throws {
        let clip = try await TestClip.make(seconds: 9, tones: [1...3, 6...8])
        let home = TestClip.folder
        let (asset, _) = try await ClipImporter.keep(clip, in: home, origin: .recorded)
        let analyst = FootageAnalyst(listener: ScriptedListener(lines: [], error: .notAllowed))
        let project = try await analyst.project(for: ProcessingJob(title: "Quiet", clips: [JobClip(asset: asset)]),
                                                originals: { home.appendingPathComponent($0.fileName) })
        #expect(project.material.segments.allSatisfy { $0.words.isEmpty } && project.material.takeGroups.isEmpty)
        #expect(project.timeline.duration.seconds < 6.5 && project.timeline.duration.seconds > 4)
    }

    @Test func theOlderRecogniserStepsInWhenTheNewerOneCant() async throws {
        let words = [HeardWord(text: "Coffee", range: MediaRange(start: .zero, end: .seconds(1)))]
        func hear(newer: Result<[HeardWord]?, ListeningError>, older: Result<[HeardWord], ListeningError>) async throws -> [HeardWord] {
            try await DeviceListener(newer: { _, _ in try newer.get() }, older: { _, _ in try older.get() })
                .words(in: URL(fileURLWithPath: "/nowhere.caf"), locale: Locale(identifier: "en_US"))
        }
        #expect(try await hear(newer: .success(words), older: .failure(.failed)) == words)
        #expect(try await hear(newer: .success(nil), older: .success(words)) == words)
        #expect(try await hear(newer: .failure(.needsDownload), older: .success(words)) == words)
        // With neither, the creator is told about the download, not that their language can't be read.
        await #expect(throws: ListeningError.needsDownload) { try await hear(newer: .failure(.needsDownload), older: .failure(.languageUnavailable)) }
        await #expect(throws: ListeningError.notAllowed) { try await hear(newer: .success(nil), older: .failure(.notAllowed)) }
    }

    @Test func aLanguageWithoutThatCountryUsesItsUsualVersion() {
        let available = ["en-AU", "en-GB", "en-US", "es-MX", "es-ES", "pt-BR"].map(Locale.init(identifier:))
        func best(_ name: String) -> String? { LanguageMatch.best(for: Locale(identifier: name), in: available)?.identifier(.bcp47) }
        #expect(best("en_GB") == "en-GB")
        #expect(best("en_NO") == "en-US")
        #expect(best("es_AR") == "es-ES")
        #expect(best("pt_PT") == "pt-BR")
        #expect(best("nb_NO") == nil)
    }

    @Test func aMissingOriginalStopsTheJob() async throws {
        let asset = SourceAsset(id: "gone", fileName: "gone.mov", duration: .seconds(3), hasAudio: true)
        await #expect(throws: ImportError.missing) {
            try await FootageAnalyst().project(for: ProcessingJob(title: "Gone", clips: [JobClip(asset: asset)]),
                                               originals: { URL(fileURLWithPath: "/nowhere/\($0.fileName)") })
        }
    }
}
