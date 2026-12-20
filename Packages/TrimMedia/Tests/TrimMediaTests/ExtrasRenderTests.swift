import AVFoundation
import ImageIO
import Testing
import TrimCore
import UniformTypeIdentifiers
@testable import TrimMedia

@Suite("Speed, text, clips and sound", .serialized, .timeLimit(.minutes(3))) struct ExtrasRenderTests {
    private func range(_ start: Int64, _ end: Int64) -> MediaRange { MediaRange(start: .milliseconds(start), end: .milliseconds(end)) }

    /// A plain photo in one colour.
    private func photo(red: CGFloat, green: CGFloat, blue: CGFloat) throws -> Data {
        let context = CGContext(data: nil, width: 300, height: 400, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(CGColor(srgbRed: red, green: green, blue: blue, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 300, height: 400))
        let data = NSMutableData()
        let file = try #require(CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(file, try #require(context.makeImage()), nil)
        try #require(CGImageDestinationFinalize(file))
        return data as Data
    }

    @Test func fasterFootageKeepsPictureSoundAndLengthTogether() async throws {
        var (project, clip) = try await coffee()
        try project.apply([.setSpeed(200), .speed("pour", 50)], summary: "Speed")
        let plan = RenderPlan(project: project) { _ in clip }
        #expect(plan.duration == project.timeline.duration)
        let file = try await CutExporter.export(plan, to: TestClip.folder.appendingPathComponent("fast.mp4"))
        #expect(abs(file.duration.seconds - plan.duration.seconds) < 0.05)
        for clip in project.timeline.clips {
            let at = clip.start.seconds + clip.duration.seconds * 0.45
            let source = try #require(project.timeline.sourceTime(at: MediaTime(rounding: at))).time.seconds
            let shown = TestClip.number(in: try await frames(AVURLAsset(url: file.url), at: [at])[0])
            #expect(abs(Double(shown) - source * Double(TestClip.fps)) <= 2, "\(clip.segmentID): \(shown)")
        }
        // Each tone starts where the same moment is in the cut.
        let levels = try #require(try await SoundReader.loudness(of: file.url)).decibels
        let onset = try #require(project.timeline.timelineTime(forSource: .milliseconds(5500), in: project.material.assets[0].id)).seconds
        #expect(levels[Int((onset - 0.08) * 50)] < -35 && levels[Int((onset + 0.1) * 50)] > -30)
    }

    /// Read out of the video itself, about one in twenty of these had a short silence in it.
    @Test func fasterSoundHasNoHoles() async throws {
        let (normal, clip) = try await coffee()
        func cut(_ speed: Int) async throws -> RenderedCut {
            var project = normal
            if speed != 100 { try project.apply([.setSpeed(speed)], summary: "Speed") }
            return try await CutRenderer.render(RenderPlan(project: project) { _ in clip })
        }
        func files(_ cut: RenderedCut) async throws -> Set<String> {
            let tracks = try await cut.asset.loadTracks(withMediaType: .audio)
            return Set(tracks.compactMap { $0 as? AVCompositionTrack }.flatMap(\.segments).compactMap { $0.sourceURL?.pathExtension })
        }
        #expect(try await files(cut(200)) == ["caf"])
        #expect(try await !files(cut(100)).contains("caf"))
        for round in 0..<12 {
            let levels = try await RenderTests.loudness(cut(200), stepMs: 20)
            // The first tone plays from 0.25 to 1.25.
            #expect(levels[15..<60].allSatisfy { $0 > -30 }, "round \(round)")
        }
    }

    /// Talking faster shouldn't make a voice higher. The tone is 880 Hz, so it crosses zero 1,760 times a second.
    @Test func speedKeepsTheVoicesPitch() async throws {
        let clip = try await TestClip.make(seconds: 6, tones: [0...6])
        for speed in [75, 100, 150] {
            let asset = SourceAsset(id: "c", fileName: "c.mov", duration: .seconds(6), hasAudio: true)
            let moment = SourceSegment(id: "a", assetID: "c", range: range(0, 6000), kind: .speech, title: "a")
            let state = EditState(order: [.segment("a")])
            var project = try ProjectDocument(title: "Tone", material: SourceMaterial(assets: [asset], segments: [moment]), firstCut: state)
            if speed != 100 { try project.apply([.setSpeed(speed)], summary: "Speed") }
            let file = try await CutExporter.export(RenderPlan(project: project) { _ in clip }, to: TestClip.folder.appendingPathComponent("tone.mp4"))
            var samples: [Float] = []
            _ = try await SoundReader.read(file.url, range: range(1000, 3000)) { heard, _ in samples += Array(heard) }
            let crossings = zip(samples, samples.dropFirst()).filter { ($0 < 0) != ($1 < 0) }.count
            let pitch = Double(crossings) / 2 / (Double(samples.count) / 16_000)
            #expect(abs(pitch - 880) < 25, "\(speed)%: \(pitch)")
        }
    }

    @Test func clipsAndPhotosCoverThePictureButNotTheVoice() async throws {
        var (project, clip) = try await coffee()
        let folder = TestClip.folder
        let cover = try await TestClip.make(seconds: 4, tones: [0...4])
        let image = try Photo.keep(photo(red: 0, green: 0.9, blue: 0), in: folder)
        let point = { (seconds: Double) -> SourcePoint in
            let source = project.timeline.sourceTime(at: MediaTime(rounding: seconds))!
            return SourcePoint(asset: source.asset, time: source.time)
        }
        // The clip starts in the opening and runs on over the cut at 3 seconds.
        let shot = Insert(file: Insert.File(name: "shot.mov", duration: .seconds(4)), from: .seconds(1), at: point(2), length: .seconds(2))
        let still = Insert(file: image, at: point(6), length: .seconds(1))
        let plain = RenderPlan(project: project) { _ in clip }
        try project.apply([.setInsert(shot), .setInsert(still)], summary: "Clips")
        let plan = RenderPlan(project: project, originals: { _ in clip }, inserts: { $0.name == "shot.mov" ? cover : folder.appending(path: $0.name) })
        #expect(plan.duration == plain.duration)
        let file = try await CutExporter.export(plan, to: folder.appending(path: "covered.mp4"))
        let saved = AVURLAsset(url: file.url)
        let shown = try await frames(saved, at: [1.9, 2.05, 2.95, 3.05, 3.95, 4.05]).map(TestClip.number)
        let filmed = [1.9, 4.05].map { Int(project.timeline.sourceTime(at: MediaTime(rounding: $0))!.time.seconds * 30) }
        #expect(abs(shown[0] - filmed[0]) <= 1 && abs(shown[5] - filmed[1]) <= 1)
        for (index, second) in [(1, 1.05), (2, 1.95), (3, 2.05), (4, 2.95)] { #expect(abs(shown[index] - Int(second * 30)) <= 1, "\(shown)") }
        for (second, isPhoto) in [(5.9, false), (6.1, true), (6.9, true), (7.1, false)] {
            let colour = TestClip.Picture(try await frames(saved, at: [second])[0]).colour(0.5, 0.5)
            #expect((colour.green > 180 && colour.red < 90 && colour.blue < 90) == isPhoto, "at \(second): \(colour)")
        }
        // The clip's own loud tone is never heard.
        let before = try await RenderTests.loudness(CutRenderer.render(plain), stepMs: 20)
        let after = try await RenderTests.loudness(CutRenderer.render(plan), stepMs: 20)
        #expect(before.count == after.count && zip(before, after).allSatisfy { abs($0 - $1) < 0.5 })
    }

    @Test func aMissingClipIsReported() async throws {
        var (project, clip) = try await coffee()
        let source = try #require(project.timeline.sourceTime(at: .seconds(1)))
        for file in [Insert.File(name: "gone.img", duration: nil), Insert.File(name: "gone.mov", duration: .seconds(4))] {
            let insert = Insert(id: "i", file: file, at: SourcePoint(asset: source.asset, time: source.time), length: .seconds(1))
            try project.apply([.setInsert(insert)], summary: "Clip")
            let plan = RenderPlan(project: project) { _ in clip }
            await #expect(throws: RenderError.missingFootage(file.name)) { try await CutRenderer.render(plan) }
        }
        #expect(throws: ImportError.self) { try Photo.keep(Data("not a photo".utf8), in: TestClip.folder) }
    }

    @Test(arguments: TextOverlay.Place.allCases) func textShowsOnlyInItsTimeAndPlace(place: TextOverlay.Place) async throws {
        var (project, clip) = try await coffee()
        let clean = try await CutRenderer.render(RenderPlan(project: project) { _ in clip })
        let source = try #require(project.timeline.sourceTime(at: .seconds(1)))
        for look in TextOverlay.Look.allCases {
            let text = TextOverlay(id: "t", text: "50% off today", look: look, place: place, size: .large, at: SourcePoint(asset: source.asset, time: source.time), length: .seconds(1))
            try project.apply([.setText(text)], summary: "Text")
            let cut = try await CutRenderer.render(RenderPlan(project: project) { _ in clip })
            for (second, isShown) in [(0.9, false), (1.1, true), (1.9, true), (2.1, false)] {
                let a = TestClip.Picture(try await frames(clean.asset, clean.videoComposition, at: [second])[0])
                let b = TestClip.Picture(try await frames(cut.asset, cut.videoComposition, at: [second])[0])
                let moved = stride(from: 0, to: a.bytes.count, by: 4).filter { abs(Int(a.bytes[$0]) - Int(b.bytes[$0])) > 40 }
                #expect(moved.isEmpty != isShown, "\(look) at \(second)")
                guard isShown else { continue }
                let rows = moved.map { CGFloat($0 / 4 / a.width) / CGFloat(a.height) }
                let columns = moved.map { CGFloat($0 / 4 % a.width) / CGFloat(a.width) }
                let expected: ClosedRange<CGFloat> = switch place { case .top: 0.1...0.3; case .middle: 0.4...0.6; case .bottom: 0.52...0.7 }
                #expect(expected.contains(rows.min()!) && expected.contains(rows.max()!), "\(look): \(rows.min()!) to \(rows.max()!)")
                #expect(columns.min()! > 0.03 && columns.max()! < 0.97)
            }
        }
    }

    @Test func longTextStaysInsideThePicture() throws {
        let writer = TextArtist(size: CGSize(width: 720, height: 1280), fontName: "Helvetica-Bold")
        for text in [String(repeating: "wow ", count: 22), String(repeating: "W", count: 60), "é\n🎉 sale"] {
            for size in TextOverlay.Size.allCases {
                let drawn = try #require(writer.image(for: TextOverlay(text: text, size: size, at: SourcePoint(asset: "a", time: .zero)))).extent
                #expect(drawn.minX >= 0 && drawn.maxX <= 720 && drawn.minY > 0 && drawn.maxY < 1280 && drawn.height < 1280 * 0.4, "\(size): \(drawn)")
            }
        }
    }

    @Test(arguments: [0, 50, 200]) func volumeIsWhatWasAskedFor(volume: Int) async throws {
        var (project, clip) = try await coffee()
        let before = try await RenderTests.loudness(CutRenderer.render(RenderPlan(project: project) { _ in clip }), stepMs: 20)
        try project.apply([.setSound(SoundSettings(isClean: false, volume: volume))], summary: "Volume")
        let after = try await RenderTests.loudness(CutRenderer.render(RenderPlan(project: project) { _ in clip }), stepMs: 20)
        for (a, b) in zip(before, after) where a > -20 {
            let change = b - a
            #expect(volume == 0 ? b < -80 : abs(change - 20 * log10(Double(volume) / 100)) < 0.7, "\(a) became \(b)")
        }
    }

    /// Twice as loud would go past the top here. It has to get as loud as it can without crackling.
    @Test func turningItUpNeverCrackles() async throws {
        let clip = try await TestClip.make(seconds: 3, tones: [0.5...2.5])
        let asFilmed = try #require(try await VoiceCleaner.file(for: clip, isClean: false, boost: 200, in: TestClip.folder))
        var (peak, loud): (Float, Float) = (0, 0)
        _ = try await SoundReader.read(asFilmed) { heard, _ in for sample in heard { peak = max(peak, abs(sample)) } }
        let very = try #require(try await VoiceCleaner.file(for: asFilmed, isClean: false, boost: 200, in: TestClip.folder))
        _ = try await SoundReader.read(very) { heard, _ in for sample in heard { loud = max(loud, abs(sample)) } }
        #expect(peak > 0.7 && peak < 0.76 && loud > 0.8 && loud < 0.88, "\(peak) then \(loud)")
    }

    @Test func cleanSoundIsQuieterBetweenWordsAndStaysInTime() async throws {
        let clip = try await TestClip.make(seconds: 8, tones: [1...2.5, 4...6], room: 500)
        let folder = TestClip.folder
        let made = try #require(try await VoiceCleaner.file(for: clip, in: folder))
        let (before, after) = (try #require(try await SoundReader.loudness(of: clip)).decibels, try #require(try await SoundReader.loudness(of: made)).decibels)
        #expect(abs(before.count - after.count) <= 1)
        func level(_ levels: [Float], _ from: Double, _ to: Double) -> Float { levels[Int(from * 50)..<Int(to * 50)].reduce(0, +) / Float(Int(to * 50) - Int(from * 50)) }
        let gap = { (levels: [Float]) in level(levels, 1.3, 2.3) - level(levels, 3, 3.8) }
        // Gentle on purpose. Taking more out starts to eat the voice.
        #expect(gap(after) - gap(before) > 6, "\(gap(before)) became \(gap(after))")
        for (from, to) in [(1.0, 2.5), (4.0, 6.0)] {
            #expect(after[Int(from * 50) + 2] > -30 && after[Int(to * 50) - 3] > -30 && after[Int(from * 50) - 4] < -35 && after[Int(to * 50) + 10] < -35)
        }
        // Made once, and never from the recording's own file.
        let first = try FileManager.default.attributesOfItem(atPath: made.path)[.modificationDate] as? Date
        #expect(try await VoiceCleaner.file(for: clip, in: folder) == made)
        #expect(try FileManager.default.attributesOfItem(atPath: made.path)[.modificationDate] as? Date == first)
        let silent = try await TestClip.make(seconds: 2, tones: nil)
        #expect(try await VoiceCleaner.file(for: silent, in: folder) == nil)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasSuffix(".caf") }.count == 1)
    }

    @Test func aCleanCutSavesAtTheSameLength() async throws {
        var (project, clip) = try await coffee()
        try project.apply([.setSound(SoundSettings(isClean: true)), .setSpeed(125)], summary: "Clean")
        let plan = RenderPlan(project: project) { _ in clip }
        let file = try await CutExporter.export(plan, to: TestClip.folder.appendingPathComponent("clean.mp4"))
        #expect(abs(file.duration.seconds - plan.duration.seconds) < 0.05)
    }
}
