import AVFoundation
import CoreImage
import CoreText
import ImageIO
import Testing
import TrimCore
import UniformTypeIdentifiers
@testable import TrimMedia

@Suite("Shape, light, overlays and sounds in the picture", .serialized, .timeLimit(.minutes(3))) struct LookRenderTests {
    private func range(_ start: Int64, _ end: Int64) -> MediaRange { MediaRange(start: .milliseconds(start), end: .milliseconds(end)) }

    /// One moment that fills the whole clip.
    private func single(_ seconds: Int64 = 4, words: [Word] = []) throws -> ProjectDocument {
        let asset = SourceAsset(id: "c", fileName: "c.mov", duration: .seconds(seconds), hasAudio: true)
        let moment = SourceSegment(id: "a", assetID: "c", range: range(0, seconds * 1000), kind: words.isEmpty ? .action : .speech, title: "a", words: words)
        return try ProjectDocument(title: "One", material: SourceMaterial(assets: [asset], segments: [moment]), firstCut: EditState(order: [.segment("a")]))
    }

    private func picture(_ plan: RenderPlan, at second: Double = 1, quality: SaveQuality = .standard) async throws -> TestClip.Picture {
        let cut = try await CutRenderer.render(plan, quality: quality)
        return TestClip.Picture(try await frames(cut.asset, cut.videoComposition, at: [second])[0])
    }

    /// A photo with a plain middle and, if asked, nothing at all around it.
    private func photo(_ colour: CGColor, isCutOut: Bool = false) throws -> Data {
        let context = CGContext(data: nil, width: 400, height: 400, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(colour)
        context.fill(isCutOut ? CGRect(x: 100, y: 100, width: 200, height: 200) : CGRect(x: 0, y: 0, width: 400, height: 400))
        let data = NSMutableData()
        let file = try #require(CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(file, try #require(context.makeImage()), nil)
        try #require(CGImageDestinationFinalize(file))
        return data as Data
    }

    // MARK: Shape

    @Test(arguments: [
        (CGSize(width: 1080, height: 1920), OutputShape.wide, SaveQuality.standard, CGSize(width: 1920, height: 1080)),
        (CGSize(width: 1080, height: 1920), .portrait, .standard, CGSize(width: 1080, height: 1350)),
        (CGSize(width: 2160, height: 3840), .square, .standard, CGSize(width: 1080, height: 1080)),
        (CGSize(width: 2160, height: 3840), .vertical, .ultra, CGSize(width: 2160, height: 3840)),
        (CGSize(width: 3840, height: 2160), .original, .ultra, CGSize(width: 3840, height: 2160)),
        (CGSize(width: 1080, height: 1920), .vertical, .small, CGSize(width: 720, height: 1280)),
        (CGSize(width: 1080, height: 1920), .original, .small, CGSize(width: 720, height: 1280)),
    ])
    func sizes(source: CGSize, shape: OutputShape, quality: SaveQuality, expected: CGSize) {
        #expect(CutRenderer.outputSize(for: source, shape: shape, quality: quality) == expected)
    }

    @Test func onlyUsefulQualitiesAreOffered() async throws {
        let small = try await TestClip.make(seconds: 1)
        let full = try await TestClip.make(seconds: 1, size: CGSize(width: 1080, height: 1920))
        func offered(_ clip: URL) async throws -> [SaveQuality] {
            try await CutRenderer.qualities(for: RenderPlan(clips: [(clip, range(0, 1000))], shape: .vertical)).map(\.quality)
        }
        #expect(try await offered(small) == [.standard])
        #expect(try await offered(full) == [.small, .standard])
    }

    /// An upright hook on a wide video fits into it. It used to turn the whole video upright.
    @Test func aHookNeverChangesTheSizeOfTheVideo() async throws {
        let wide = try await TestClip.make(seconds: 4, size: CGSize(width: 1280, height: 720))
        let upright = try await TestClip.make(seconds: 2)
        var project = try single()
        try project.apply([.setShape(.original)], summary: "As filmed")
        func plan() -> RenderPlan { RenderPlan(project: project, originals: { $0.id == "c" ? wide : upright }) }
        let before = try await CutRenderer.render(plan())
        let hook = SourceAsset(id: "h", fileName: "h.mov", duration: .seconds(2), hasAudio: true, origin: .pickup)
        let id = try project.addHook(hook, segments: [SourceSegment(id: "h-1", assetID: "h", range: range(0, 2000), kind: .action, title: "Hook")])
        // Keep the one moment there is, so there's something after the hook.
        try project.apply([.setHookLines([]), .chooseHook(id)], summary: "Hook 2")
        let after = try await CutRenderer.render(plan())
        #expect(plan().pieces.first?.url == upright && before.size == after.size && after.size == CGSize(width: 1280, height: 720))
        #expect(after.footage == CGSize(width: 1280, height: 720))
        // The person in the hook is all there.
        #expect(TestClip.number(in: try await frames(after.asset, after.videoComposition, at: [1])[0]) == 30)
    }

    @Test func draggingChoosesWhatStays() async throws {
        let clip = try await TestClip.make(seconds: 4)
        var project = try single()
        try project.apply([.setShape(.square)], summary: "1:1")
        for (y, isTop) in [(0, true), (50, false), (100, false)] {
            try project.apply([.setFraming(Framing(y: y))], summary: "Frame")
            let shown = try await picture(RenderPlan(project: project) { _ in clip })
            #expect(shown.width == 720 && shown.height == 720)
            #expect(shown.isRed(0.1, 0.05) == isTop, "y \(y)")
        }
    }

    @Test func aWideVideoKeepsTheWholePersonAndNoBlackBars() async throws {
        let clip = try await TestClip.make(seconds: 4)
        var project = try single()
        try project.apply([.setShape(.wide)], summary: "16:9")
        let cut = try await CutRenderer.render(RenderPlan(project: project) { _ in clip })
        #expect(cut.size == CGSize(width: 1280, height: 720))
        let image = try await frames(cut.asset, cut.videoComposition, at: [1])[0]
        // Every band is there, so nothing was cropped.
        #expect(TestClip.number(in: image) == 30)
        let whole = TestClip.Picture(image)
        #expect(whole.isRed(0.36, 0.04))
        for x in [0.02, 0.2, 0.8, 0.98] { #expect((15...140).contains(whole.brightness(x, 0.5)), "side at \(x): \(whole.brightness(x, 0.5))") }
        try project.apply([.setFraming(Framing(showsWhole: false))], summary: "Fill")
        let filled = try await picture(RenderPlan(project: project) { _ in clip })
        #expect(!filled.isRed(0.36, 0.04))
    }

    // MARK: Light

    @Test func lightChangesTheMiddleTonesAndCanBeCompared() async throws {
        let clip = try await TestClip.make(seconds: 4)
        var project = try single()
        let before = try await picture(RenderPlan(project: project) { _ in clip })
        // The grey edge, a white band and a black band of frame 30.
        let (grey, white, black) = ((0.95, 0.5), (0.5, 2.5 / 12), (0.5, 1.5 / 12))
        try project.apply([.setLight(Light(brightness: 60))], summary: "Light")
        let plan = RenderPlan(project: project) { _ in clip }
        let brighter = try await picture(plan)
        #expect(brighter.brightness(grey.0, grey.1) > before.brightness(grey.0, grey.1) + 25)
        #expect(brighter.brightness(white.0, white.1) > 245 && brighter.brightness(black.0, black.1) < 12)
        // Holding the picture shows it as it was filmed, without building the cut again.
        let cut = try await CutRenderer.render(plan)
        #expect(cut.show(plan.withoutLight))
        let held = TestClip.Picture(try await frames(cut.asset, cut.videoComposition, at: [1])[0])
        #expect(abs(held.brightness(grey.0, grey.1) - before.brightness(grey.0, grey.1)) <= 2)
        try project.apply([.setSpeed(150)], summary: "Faster")
        #expect(!cut.show(RenderPlan(project: project) { _ in clip }))

        try project.apply([.setSpeed(100), .setLight(Light(warmth: 80))], summary: "Warm")
        let warm = try await picture(RenderPlan(project: project) { _ in clip }).colour(grey.0, grey.1)
        #expect(warm.red > warm.blue + 20)
        try project.apply([.setLight(Light(contrast: 60))], summary: "Contrast")
        let strong = try await picture(RenderPlan(project: project) { _ in clip })
        #expect(strong.brightness(grey.0, grey.1) < before.brightness(grey.0, grey.1) - 5)

        // Shadows lift the dark half more than the bright one, highlights the other way round, and black and white stay.
        func look(_ light: Light) async throws -> TestClip.Picture {
            try project.apply([.setLight(light)], summary: "Look")
            return try await picture(RenderPlan(project: project) { _ in clip })
        }
        let start = before.brightness(grey.0, grey.1)
        for light in [Light(shadows: 100), Light(highlights: 100)] {
            let shown = try await look(light)
            #expect(shown.brightness(grey.0, grey.1) > start + 8, "\(light)")
            #expect(shown.brightness(white.0, white.1) > 245 && shown.brightness(black.0, black.1) < 12, "\(light)")
        }
        #expect(try await look(Light(highlights: -100)).brightness(grey.0, grey.1) < start - 8)
        #expect(try await look(Light(shadows: -100)).brightness(grey.0, grey.1) < start - 8)
        // The clip is grey, so colour is checked on one plain orange picture.
        func orange(_ saturation: Int) -> (red: Int, blue: Int) {
            let paint = CIImage(color: CIColor(red: 0.7, green: 0.45, blue: 0.3, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)!).cropped(to: CGRect(x: 0, y: 0, width: 4, height: 4))
            var bytes = [UInt8](repeating: 0, count: 4)
            CIContext().render(FramePainter.lit(paint, Light(saturation: saturation)), toBitmap: &bytes, rowBytes: 4, bounds: CGRect(x: 1, y: 1, width: 1, height: 1),
                               format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
            return (Int(bytes[0]), Int(bytes[2]))
        }
        let (none, usual, more) = (orange(-100), orange(0), orange(60))
        #expect(abs(none.red - none.blue) <= 3 && usual.red - usual.blue > 90 && more.red - more.blue > usual.red - usual.blue + 30)
    }

    /// Two parts of one recording with different light stay two pieces, and each has its own.
    @Test func onePartCanHaveItsOwnLight() async throws {
        var (project, clip) = try await coffee()
        try project.apply([.light("pour", Light(brightness: 80))], summary: "Light")
        let plan = RenderPlan(project: project) { _ in clip }
        let cut = try await CutRenderer.render(plan)
        let pour = try #require(project.timeline.clips.first { $0.segmentID == "pour" }).start.seconds
        let shown = try await frames(cut.asset, cut.videoComposition, at: [1, pour + 1]).map { TestClip.Picture($0).brightness(0.95, 0.5) }
        #expect(shown[1] > shown[0] + 25)
    }

    @Test func theMeterKnowsDarkFromBright() async throws {
        func flat(_ grey: CGFloat) -> CGImage {
            let context = CGContext(data: nil, width: 90, height: 90, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                    bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
            context.setFillColor(CGColor(srgbRed: grey, green: grey, blue: grey, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: 90, height: 90))
            return context.makeImage()!
        }
        let dark = try #require(LightMeter.reading(of: [flat(0.1), flat(0.12)]))
        #expect(dark.isTooDark && dark.suggestion.brightness > 20)
        #expect(try #require(LightMeter.reading(of: [flat(0.5)])).isTooDark == false)
        #expect(LightMeter.reading(of: []) == nil)
        let (project, clip) = try await coffee()
        let reading = try #require(await LightMeter.reading(of: RenderPlan(project: project) { _ in clip }))
        #expect(!reading.isTooDark && reading.high > 0.9)
    }

    // MARK: On top

    @Test func aPhotoOnTopLeavesTheRestOfThePictureAlone() async throws {
        let clip = try await TestClip.make(seconds: 4)
        let folder = TestClip.folder
        var project = try single()
        let plain = try await picture(RenderPlan(project: project) { _ in clip }, at: 2)
        let solid = try Photo.keep(photo(CGColor(srgbRed: 0, green: 0.9, blue: 0, alpha: 1)), in: folder)
        let logo = try Photo.keep(photo(CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1), isCutOut: true), in: folder)
        func at(_ ms: Int64) -> SourcePoint { SourcePoint(asset: "c", time: .milliseconds(ms)) }
        try project.apply([
            .setInsert(Insert(id: "s", file: solid, at: at(1000), length: .seconds(2), onTop: OnTop(centre: Spot(x: 800, y: 250), width: 300))),
            .setInsert(Insert(id: "l", file: logo, at: at(1000), length: .seconds(2), onTop: OnTop(centre: Spot(x: 200, y: 800), width: 300))),
        ], summary: "On top")
        let plan = RenderPlan(project: project, originals: { _ in clip }, inserts: { folder.appending(path: $0.name) })
        let cut = try await CutRenderer.render(plan)
        let images = try await frames(cut.asset, cut.videoComposition, at: [0.9, 1.06, 2, 3.2])
        let shown = images.map(TestClip.Picture.init)
        #expect(shown[2].colour(0.8, 0.25).green > 200 && shown[2].colour(0.8, 0.25).red < 60)
        #expect(shown[2].colour(0.2, 0.8).blue > 200 && shown[2].colour(0.2, 0.8).red < 60)
        // Around the logo, and everywhere else, the video still shows.
        for (x, y) in [(0.08, 0.8), (0.05, 0.5), (0.5, 0.5), (0.95, 0.9)] { #expect(abs(shown[2].brightness(x, y) - plain.brightness(x, y)) <= 3, "\(x), \(y)") }
        #expect(TestClip.number(in: images[2]) == 60)
        // It comes in softly, and is gone before and after.
        #expect(shown[0].colour(0.8, 0.25).green < 120 && shown[3].colour(0.8, 0.25).green < 120)
        #expect((100..<225).contains(shown[1].colour(0.8, 0.25).green))

        let boxes = cut.onPicture(at: .seconds(2))
        #expect(boxes.map(\.item) == [.insert("s"), .insert("l")])
        #expect(abs(boxes[0].box.midX - 0.8) < 0.01 && abs(boxes[0].box.midY - 0.25) < 0.01 && abs(boxes[0].box.width - 0.3) < 0.01)
        #expect(cut.onPicture(at: .milliseconds(500)).isEmpty)
        // Dragging it only repaints.
        try project.apply([.setInsert(Insert(id: "s", file: solid, at: at(1000), length: .seconds(2), onTop: OnTop(centre: Spot(x: 300, y: 250), width: 300)))], summary: "Moved")
        #expect(cut.show(RenderPlan(project: project, originals: { _ in clip }, inserts: { folder.appending(path: $0.name) })))
        let moved = TestClip.Picture(try await frames(cut.asset, cut.videoComposition, at: [2])[0])
        #expect(moved.colour(0.3, 0.25).green > 200 && moved.colour(0.8, 0.25).green < 120)
    }

    /// A clip on top needs two pictures at once. The video underneath has to look exactly as it does without it, in the player and the file.
    @Test func clipsOnTopPlayOverTheVideo() async throws {
        let clip = try await TestClip.make(seconds: 6)
        let top = try await TestClip.make(seconds: 6, tones: [0...6], isRotated: true)
        var project = try single(6)
        let plain = try await picture(RenderPlan(project: project) { _ in clip }, at: 3)
        func insert(_ id: InsertID, _ from: Int64, _ at: Int64, _ x: Int) -> EditOperation {
            .setInsert(Insert(id: id, file: Insert.File(name: "top.mov", duration: .seconds(6)), from: .seconds(from), at: SourcePoint(asset: "c", time: .seconds(at)),
                              length: .seconds(3), onTop: OnTop(centre: Spot(x: x, y: 500), width: 240)))
        }
        // They overlap between 2 and 4 seconds.
        try project.apply([insert("x", 1, 1, 130), insert("y", 2, 2, 870), .setCaptions(false)], summary: "Clips")
        let plan = RenderPlan(project: project, originals: { _ in clip }, inserts: { _ in top })
        let cut = try await CutRenderer.render(plan)
        let file = try await CutExporter.export(plan, to: TestClip.folder.appending(path: "two.mp4"))
        for (name, images) in [("player", try await frames(cut.asset, cut.videoComposition, at: [0.5, 3, 5.5])), ("file", try await frames(AVURLAsset(url: file.url), at: [0.5, 3, 5.5]))] {
            #expect(images.map(TestClip.number) == [15, 90, 165], "\(name)")
            let shown = TestClip.Picture(images[1])
            for (x, y) in [(0.5, 0.06), (0.95, 0.95), (0.05, 0.2)] {
                #expect(abs(shown.brightness(x, y) - plain.brightness(x, y)) <= 4, "\(name) \(x), \(y): \(shown.brightness(x, y)) for \(plain.brightness(x, y))")
            }
            // Each one at its own moment: 1 + 2 seconds in, and 2 + 1.
            for (left, number) in [(0.13, 90), (0.87, 90)] {
                let height = 0.24
                let read = (0..<TestClip.bits).reduce(0) { value, bit in
                    let y = 0.5 - height / 2 + height * (Double(bit) + 1.5) / 12
                    return value | (shown.brightness(left, y) > 128 ? 1 << bit : 0)
                }
                #expect(abs(read - number) <= 1, "\(name): \(read)")
            }
            #expect(shown.isRed(0.13 - 0.12 + 0.03, 0.5 - 0.12 + 0.012))
        }
        // The sound of a clip on top is never heard.
        #expect(try await RenderTests.loudness(cut, stepMs: 20).allSatisfy { $0 < -60 })
    }

    @Test func draggedTextSitsWhereItWasPut() async throws {
        let clip = try await TestClip.make(seconds: 4)
        var project = try single()
        let text = TextOverlay(id: "t", text: "Link below", at: SourcePoint(asset: "c", time: .zero), length: .seconds(4), spot: Spot(x: 400, y: 900))
        try project.apply([.setText(text)], summary: "Text")
        let cut = try await CutRenderer.render(RenderPlan(project: project) { _ in clip })
        let box = try #require(cut.onPicture(at: .seconds(1)).first)
        #expect(box.item == .text("t") && abs(box.box.midX - 0.4) < 0.01 && abs(box.box.midY - 0.9) < 0.01)
        // It starts with the video, so it's fully there from the first frame.
        let plain = try await frames(cut.asset, at: [0])[0]
        let first = TestClip.Picture(try await frames(cut.asset, cut.videoComposition, at: [0])[0])
        let later = TestClip.Picture(try await frames(cut.asset, cut.videoComposition, at: [0.5])[0])
        #expect(first.brightness(0.4, 0.882) == later.brightness(0.4, 0.882) && plain.width > 0)
    }

    @Test func pinchedTextGrowsButNeverPastTheEdges() throws {
        let writer = TextArtist(size: CGSize(width: 1080, height: 1920), fontName: CaptionArtist.defaultFont)
        func drawn(_ text: String, _ scale: Int?) throws -> TextArtist.Drawing {
            try #require(writer.drawing(of: TextOverlay(text: text, at: SourcePoint(asset: "a", time: .zero), scale: scale)))
        }
        let (usual, double) = (try drawn("Sale", nil), try drawn("Sale", 200))
        #expect(usual.scale == 100 && double.scale == 200)
        #expect(abs(double.image.extent.width / usual.image.extent.width - 2) < 0.15)
        let long = try drawn("Everything in the shop is half price until Sunday", 300)
        #expect(long.image.extent.width <= 1080 + 48 && long.scale < 300 && long.scale > 100)
    }

    @Test func everyFontAndColourReallyChangesTheLetters() throws {
        let context = CIContext()
        func bytes(_ image: CIImage) -> [UInt8] {
            var bytes = [UInt8](repeating: 0, count: Int(image.extent.width) * Int(image.extent.height) * 4)
            context.render(image, toBitmap: &bytes, rowBytes: Int(image.extent.width) * 4, bounds: image.extent, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
            return bytes
        }
        let writer = TextArtist(size: CGSize(width: 1080, height: 1920), fontName: "Helvetica-Bold")
        var text = TextOverlay(text: "Sale today", look: .plain, at: SourcePoint(asset: "a", time: .zero))
        var seen: Set<[UInt8]> = []
        for font in WordFont.allCases where font != .clean {
            #expect(CTFontCopyPostScriptName(CTFontCreateWithName(font.name as CFString, 40, nil)) as String == font.name)
            text.font = font
            seen.insert(bytes(try #require(writer.drawing(of: text)).image))
        }
        #expect(seen.count == WordFont.allCases.count - 1)
        text.colour = 0x4C8DFF
        let blue = bytes(try #require(writer.drawing(of: text)).image)
        #expect(stride(from: 0, to: blue.count, by: 4).contains { blue[$0 + 3] == 255 && abs(Int(blue[$0]) - 0x4C) < 4 && blue[$0 + 2] > 250 })
    }

    @Test func captionsSitWhereTheyWerePutAndWrapWhenTheyreBig() throws {
        let frame = CGSize(width: 1080, height: 1920)
        var project = try single(words: "I stopped buying lattes".split(separator: " ").enumerated().map { (index: Int, word: Substring) -> Word in
            Word(id: WordID("\(index)"), text: String(word), range: range(Int64(index) * 300, Int64(index) * 300 + 280))
        })
        func box(_ style: CaptionStyle, _ spot: Spot?, _ scale: Int?) throws -> CGRect {
            try project.apply([.setCaptions(true), .setCaptionStyle(style), .setCaptionSpot(spot, scale: scale)], summary: "Captions")
            let plan = RenderPlan(project: project) { _ in URL(filePath: "/nowhere") }
            let line = try #require(plan.captions.first)
            return try #require(CaptionArtist(plan, size: frame, fontName: CaptionArtist.defaultFont).image(for: line, activeWord: 1)).extent
        }
        for style in CaptionStyle.allCases where style != .word {
            let usual = try box(style, nil, nil)
            #expect(abs(usual.midY - 1920 * 0.27) < 2)
            let moved = try box(style, Spot(x: 400, y: 200), nil)
            #expect(abs(moved.midX - 432) < 2 && abs(moved.midY - 1536) < 2 && moved.size == usual.size)
            let small = try box(style, nil, 50)
            #expect(abs(small.height / usual.height - 0.5) < 0.05)
            let big = try box(style, nil, 220)
            #expect(big.width <= 1080 + 120 && big.height > usual.height * 3, "\(style)")
        }
    }

    // MARK: Sounds

    @Test func musicPlaysUnderTheVoiceAndEndsSoftly() async throws {
        let words = (0..<5).map { (index: Int64) -> Word in
            Word(id: WordID("\(index)"), text: "word", range: range(2000 + index * 400, 2300 + index * 400))
        }
        let clip = try await TestClip.make(seconds: 8, tones: [])
        let folder = TestClip.folder
        let song = try await SoundImporter.keep(TestClip.make(seconds: 10, tones: [0...10]), in: folder)
        #expect(song.name.hasSuffix(".m4a") && abs(song.duration!.seconds - 10) < 0.06)
        let drawn = await SoundImporter.shape(of: folder.appending(path: song.name), steps: 20)
        #expect(drawn.count == 20)
        var project = try single(8, words: words)
        let music = AddedSound(id: "m", title: "Song", kind: .file, file: song, length: song.duration!, volume: 100)
        try project.apply([.setAddedSound(music)], summary: "Music")
        func plan() -> RenderPlan { RenderPlan(project: project, originals: { _ in clip }, inserts: { folder.appending(path: $0.name) }) }
        let levels = try await RenderTests.loudness(CutRenderer.render(plan()), stepMs: 50)
        func level(_ second: Double) -> Double { levels[Int(second * 20)] }
        #expect(abs(level(1) - level(5.5)) < 1)
        // A quarter as loud is 12 dB less.
        #expect(abs(level(1) - level(3) - 12) < 1)
        #expect(level(7.9) < level(6) - 8)
        // Half the video without any sound at the end is fine too, with footage that has no sound at all.
        let silent = try await TestClip.make(seconds: 8, tones: nil)
        var short = music
        short.length = .seconds(4)
        try project.apply([.setAddedSound(short)], summary: "Shorter")
        let saved = try await CutExporter.export(RenderPlan(project: project, originals: { _ in silent }, inserts: { folder.appending(path: $0.name) }),
                                                 to: folder.appending(path: "song.mp4"))
        #expect(abs(saved.duration.seconds - 8) < 0.05)
        // Two sounds at once each get their own track.
        let over = AddedSound(id: "v", title: "Voiceover", kind: .voiceover, file: song, at: SourcePoint(asset: "c", time: .seconds(1)), length: .seconds(2))
        try project.apply([.setAddedSound(over)], summary: "Voiceover")
        #expect(try await CutRenderer.render(plan()).audioMix?.inputParameters.count == 3)
    }

    @Test func aVoiceoverSkipsItsLongPauseWithoutAGap() async throws {
        let folder = TestClip.folder
        // Talking for 2 seconds, a 3 second pause, then 2 more seconds.
        let voice = try await SoundImporter.keep(TestClip.make(seconds: 8, tones: [0...2, 5...7]), in: folder)
        let silent = try await TestClip.make(seconds: 8, tones: nil)
        var project = try single(8)
        let over = AddedSound(id: "v", title: "Voiceover", kind: .voiceover, file: voice, length: .seconds(4), skips: [range(2000, 5000)])
        try project.apply([.setAddedSound(over)], summary: "Voiceover")
        let plan = RenderPlan(project: project, originals: { _ in silent }, inserts: { folder.appending(path: $0.name) })
        let levels = try await RenderTests.loudness(CutRenderer.render(plan), stepMs: 50)
        func level(_ second: Double) -> Double { levels[Int(second * 20)] }
        // The pause is gone: sound all the way from 0 to 4 seconds, loudest on both sides of the join.
        for second in [0.5, 1.5, 1.85, 2.15, 2.5, 3.5] { #expect(abs(level(second) - level(1)) < 1.5, "\(second)") }
        #expect(level(5) < level(1) - 20 && level(7) < level(1) - 20)
        let saved = try await CutExporter.export(plan, to: folder.appending(path: "voiceover.mp4"))
        #expect(abs(saved.duration.seconds - 8) < 0.05)
    }

    @Test func onlyTheSoundOfAVideoIsKept() async throws {
        let folder = TestClip.folder
        let file = try await SoundImporter.keep(TestClip.make(seconds: 3, tones: [0...3]), in: folder)
        let kept = AVURLAsset(url: folder.appending(path: file.name))
        let (pictures, sounds) = (try await kept.loadTracks(withMediaType: .video), try await kept.loadTracks(withMediaType: .audio))
        #expect(pictures.isEmpty && sounds.count == 1)
        let silent = try await TestClip.make(seconds: 2, tones: nil)
        await #expect(throws: ImportError.self) { try await SoundImporter.keep(silent, in: folder) }
        await #expect(throws: ImportError.missing) { try await SoundImporter.keep(URL(fileURLWithPath: "/nowhere.mp3"), in: folder) }
    }
}
