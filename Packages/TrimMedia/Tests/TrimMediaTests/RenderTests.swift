import AVFoundation
import Testing
import TrimCore
@testable import TrimMedia

/// The first cut of the coffee sample, on a numbered stand-in clip with a tone where each line is spoken.
private func coffee(isRotated: Bool = false) async throws -> (ProjectDocument, URL) {
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
    let project = try SampleManifest.project(from: Data(contentsOf: root.appendingPathComponent("Fixtures/SweetCoffee/manifest.json")))
    let clip = try await TestClip.make(seconds: 24, tones: [5.5...7.5, 8.5...10.5, 13.5...15.5, 16.4...17.6, 22.4...23.8], isRotated: isRotated)
    return (project, clip)
}

private func frames(_ asset: AVAsset, _ composition: AVVideoComposition? = nil, at seconds: [Double]) async throws -> [CGImage] {
    let generator = AVAssetImageGenerator(asset: asset)
    generator.videoComposition = composition
    generator.requestedTimeToleranceBefore = .zero
    generator.requestedTimeToleranceAfter = .zero
    var result: [CGImage] = []
    for second in seconds { result.append(try await generator.image(at: CMTime(seconds: second, preferredTimescale: 600)).image) }
    return result
}

@Suite("Rendering a cut", .serialized, .timeLimit(.minutes(3))) struct RenderTests {
    @Test func savedFileMatchesThePreviewFrameForFrame() async throws {
        let (project, clip) = try await coffee()
        let plan = RenderPlan(project: project) { _ in clip }
        let cut = try await CutRenderer.render(plan)
        let file = try await CutExporter.export(plan, to: TestClip.folder.appendingPathComponent(project.exportFileName))
        #expect(file.duration == .seconds(13))
        #expect(file.url.lastPathComponent == "Sweet-Coffee-V1-Hook1-Clean.mp4")

        // Every join, one frame either side, plus the first and last frames.
        let edge = 1.0 / Double(TestClip.fps)
        let times = [0.01, 13 - edge / 2] + project.timeline.joins.flatMap { [$0.time.seconds - edge / 2, $0.time.seconds + edge / 2] }
        let expected = times.map { time -> Int in
            let source = project.timeline.sourceTime(at: MediaTime(rounding: time))!.time
            return Int((source.seconds * Double(TestClip.fps)).rounded(.down))
        }
        let preview = try await frames(cut.asset, cut.videoComposition, at: times).map(TestClip.number)
        let saved = try await frames(AVURLAsset(url: file.url), at: times).map(TestClip.number)
        #expect(preview == expected)
        #expect(saved == expected)
    }

    @Test func soundStaysWithItsPicture() async throws {
        let (project, clip) = try await coffee()
        let file = try await CutExporter.export(RenderPlan(project: project) { _ in clip }, to: TestClip.folder.appendingPathComponent("cut.mp4"))
        let levels = try #require(try await SoundReader.loudness(of: file.url))
        func isLoud(_ second: Double) -> Bool { levels.decibels[Int(second * 50)] > -30 }
        // Opening 5 to 8, brand 16 to 18, pour 18 to 21, ending 22 to 24, code 8 to 11.
        for (second, expected) in [(0.3, false), (0.7, true), (2.3, true), (2.7, false), (3.2, false), (3.6, true), (6.5, false), (8.2, false),
                                   (8.6, true), (9.6, true), (10.3, false), (10.7, true), (12.3, true), (12.8, false)] {
            #expect(isLoud(second) == expected, "at \(second)")
        }
        // The tone that starts at 8.5 in the clip starts at 10.5 in the cut, to within a frame.
        let onset = try #require((500..<560).first { levels.decibels[$0] > -30 })
        #expect(abs(Double(onset) / 50 - 10.5) < 0.04)
    }

    /// The sound of the finished cut, in steps of a few milliseconds, the way the player and the export both mix it.
    private func loudness(_ cut: RenderedCut, stepMs: Int) async throws -> [Double] {
        let reader = try AVAssetReader(asset: cut.asset)
        let output = AVAssetReaderAudioMixOutput(audioTracks: try await cut.asset.loadTracks(withMediaType: .audio), audioSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false,
        ])
        output.audioMix = cut.audioMix
        reader.add(output)
        try #require(reader.startReading())
        var samples: [Float] = []
        while let buffer = output.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
            samples += try block.dataBytes().withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        }
        let size = 44_100 * stepMs / 1000
        return stride(from: 0, to: samples.count - size, by: size).map { start -> Double in
            var energy = 0.0
            for sample in samples[start..<(start + size)] { energy += Double(sample * sample) }
            return 10 * log10(energy / Double(size) + 1e-12)
        }
    }

    /// With a cut in the middle of a quiet room, nothing should tell you where it was.
    @Test func theRoomNeverDropsOutAtACut() async throws {
        let clip = try await TestClip.make(seconds: 6, tones: [], room: 600)
        func range(_ start: Int64, _ end: Int64) -> MediaRange { MediaRange(start: .milliseconds(start), end: .milliseconds(end)) }
        // The fourth piece is too short to blend. The last starts where the clip does, and the one before it ends where the clip does.
        let ranges = [range(0, 1000), range(2000, 2700), range(4000, 4500), range(5000, 5030), range(3000, 3600), range(0, 400),
                      range(5500, 6000), range(1000, 1400)]
        let cut = try await CutRenderer.render(RenderPlan(clips: ranges.map { (clip, $0) }, shape: .vertical))
        #expect(abs(cut.asset.duration.seconds - 4.13) < 0.002)
        let levels = try await loudness(cut, stepMs: 5)
        let usual = levels.sorted()[levels.count / 2]
        for join in [1.0, 1.7, 2.83, 3.23, 3.73] {
            let near = levels[Int(join * 200) - 8..<Int(join * 200) + 8]
            #expect(near.allSatisfy { abs($0 - usual) < 2 }, "at \(join): \(near.map { ($0 - usual).rounded() })")
        }
        #expect(levels.allSatisfy { $0 < usual + 2 })
    }

    @Test func aPhoneHeldUprightStaysUpright() async throws {
        let (project, clip) = try await coffee(isRotated: true)
        let cut = try await CutRenderer.render(RenderPlan(project: project) { _ in clip })
        #expect(cut.size == CGSize(width: 720, height: 1280))
        let image = try #require(try await frames(cut.asset, cut.videoComposition, at: [1]).first)
        let picture = TestClip.Picture(image)
        #expect(picture.isRed(0.08, 0.03))
        #expect(!picture.isRed(0.92, 0.03) && !picture.isRed(0.08, 0.97) && !picture.isRed(0.92, 0.97))
        #expect(TestClip.number(in: image) == 180)
    }

    @Test func captionsAppearOnlyWhileTheirWordsAreSpoken() async throws {
        var (project, clip) = try await coffee()
        let clean = try await CutRenderer.render(RenderPlan(project: project) { _ in clip })
        try project.apply([.setCaptions(true), .setCaptionStyle(.box)], summary: "Captions")
        let captioned = try await CutRenderer.render(RenderPlan(project: project) { _ in clip })
        let line = try #require(project.captionLines.first)
        let quiet = 6.5 // The pour has no words.
        for (time, changes) in [(line.range.start.seconds + 0.1, true), (quiet, false)] {
            let a = TestClip.Picture(try await frames(clean.asset, clean.videoComposition, at: [time])[0])
            let b = TestClip.Picture(try await frames(captioned.asset, captioned.videoComposition, at: [time])[0])
            let moved = stride(from: 0, to: a.bytes.count, by: 4).filter { abs(Int(a.bytes[$0]) - Int(b.bytes[$0])) > 40 }
            #expect(moved.isEmpty != changes, "at \(time)")
            if changes {
                // Only the caption's own band changes, clear of the top and of the buttons apps draw at the bottom.
                let rows = moved.map { CGFloat($0 / 4 / a.width) / CGFloat(a.height) }
                #expect(rows.min()! > 0.64 && rows.max()! < 0.82)
            }
        }
    }

    @Test func zoomMovesInWithoutShowingAnEdge() async throws {
        var (project, clip) = try await coffee()
        try project.apply([.zoom("pour", Zoom(percent: 200, x: 0, y: 0))], summary: "Zoom")
        let cut = try await CutRenderer.render(RenderPlan(project: project) { _ in clip })
        let images = try await frames(cut.asset, cut.videoComposition, at: [4, 6])
        #expect(!TestClip.Picture(images[0]).isRed(0.3, 0.12))
        // At twice the size, the corner square covers twice the width and height.
        #expect(TestClip.Picture(images[1]).isRed(0.3, 0.12))
    }

    @Test func silentFootageExportsWithoutASoundTrack() async throws {
        let (project, _) = try await coffee()
        let silent = try await TestClip.make(seconds: 24, tones: nil)
        let file = try await CutExporter.export(RenderPlan(project: project) { _ in silent }, to: TestClip.folder.appendingPathComponent("silent.mp4"))
        #expect(try await AVURLAsset(url: file.url).loadTracks(withMediaType: .audio).isEmpty)
    }

    @Test func aSecondVersionLeavesTheFirstFileAlone() async throws {
        var (project, clip) = try await coffee()
        let folder = TestClip.folder
        let first = try await CutExporter.export(RenderPlan(project: project) { _ in clip }, to: folder.appendingPathComponent(project.exportFileName))
        let before = try Data(contentsOf: first.url)
        try project.recordExport(revision: project.version.currentRevisionID, fileName: first.url.lastPathComponent, duration: first.duration, date: Date())
        try project.makeVersion()
        try project.apply([.chooseTake(group: "opening", take: "B"), .restoreRange("code"), .setCaptions(true)], summary: "Second hook")
        let second = try await CutExporter.export(RenderPlan(project: project) { _ in clip }, to: folder.appendingPathComponent(project.exportFileName))
        #expect(second.url.lastPathComponent == "Sweet-Coffee-V2-Hook2-Captions.mp4")
        #expect(try Data(contentsOf: first.url) == before)
        #expect(try await TestClip.number(in: frames(AVURLAsset(url: second.url), at: [0.01])[0]) == 13 * TestClip.fps)
    }

    @Test func cancellingLeavesNothingBehind() async throws {
        let (project, clip) = try await coffee()
        let folder = TestClip.folder
        let task = Task { try await CutExporter.export(RenderPlan(project: project) { _ in clip }, to: folder.appendingPathComponent("cut.mp4")) }
        try await Task.sleep(for: .milliseconds(150))
        task.cancel()
        await #expect(throws: (any Error).self) { try await task.value }
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
    }

    @Test func damagedFilesAreCaught() async throws {
        let clip = try await TestClip.make(seconds: 3, tones: [0...3])
        try await FileInspector.check(clip, lasts: .seconds(3), hasAudio: true)
        await #expect(throws: ExportError.self) { try await FileInspector.check(clip, lasts: .seconds(4), hasAudio: true) }
        await #expect(throws: ExportError.self) { try await FileInspector.check(clip, lasts: .milliseconds(2800), hasAudio: true) }
        let silent = try await TestClip.make(seconds: 3, tones: nil)
        await #expect(throws: ExportError.self) { try await FileInspector.check(silent, lasts: .seconds(3), hasAudio: true) }
        let broken = TestClip.folder.appendingPathComponent("broken.mp4")
        try Data(contentsOf: clip).prefix(20_000).write(to: broken)
        await #expect(throws: (any Error).self) { try await FileInspector.check(broken, lasts: .seconds(3), hasAudio: true) }
    }

    /// A phone that misses a few frames leaves one that is shown for longer. The encoder stores frames out of order, so it then starts
    /// the picture late inside the file and has the player skip that part. How late depends on where the gap falls, so a few starts are tried.
    @Test(arguments: [300, 334, 367, 400]) func missingFramesDontStopASave(_ start: Int) async throws {
        let clip = try await TestClip.make(seconds: 6, tones: [0...6], movement: 0...6, missing: 40..<48)
        func range(_ start: Int, _ end: Int) -> MediaRange { MediaRange(start: .milliseconds(Int64(start)), end: .milliseconds(Int64(end))) }
        let plan = RenderPlan(clips: [(clip, range(start, 2500)), (clip, range(4000, 5277))], shape: .vertical)
        let file = try await CutExporter.export(plan, to: TestClip.folder.appendingPathComponent("cut.mp4"))
        #expect(abs(try await AVURLAsset(url: file.url).load(.duration).seconds - plan.duration.seconds) < 0.05)
    }

    @Test func missingFootageIsReported() async throws {
        let (project, _) = try await coffee()
        let gone = URL(fileURLWithPath: "/nowhere/raw0.mp4")
        await #expect(throws: RenderError.missingFootage("raw0.mp4")) {
            try await CutRenderer.render(RenderPlan(project: project) { _ in gone })
        }
    }

    @Test(arguments: [
        (CGSize(width: 2160, height: 3840), OutputShape.vertical, CGSize(width: 1080, height: 1920)),
        (CGSize(width: 720, height: 1280), .vertical, CGSize(width: 720, height: 1280)),
        (CGSize(width: 3840, height: 2160), .original, CGSize(width: 1920, height: 1080)),
        (CGSize(width: 1920, height: 1080), .vertical, CGSize(width: 720, height: 1280)),
        (CGSize(width: 1000, height: 1000), .original, CGSize(width: 1000, height: 1000)),
    ])
    func sizes(source: CGSize, shape: OutputShape, expected: CGSize) {
        #expect(CutRenderer.outputSize(for: source, shape: shape) == expected)
    }
}
