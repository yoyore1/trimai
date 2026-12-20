import XCTest

/// Shape, light, things on the picture, sounds, hooks and moving parts around. Each test starts from a project that's already dressed up.
final class LookTests: XCTestCase {
    private static let dressed = Phone.coffee + ["-TrimDressed", "YES"]

    @MainActor private func open(_ options: [String] = []) -> Phone {
        let phone = Phone(self, Self.dressed + options)
        // The extra sound and hook are made first, which takes a busy Mac a while.
        phone.find("up-next", within: 60).tap()
        phone.find("clock")
        return phone
    }

    /// Tools slide when there are more than fit.
    @MainActor private func tool(_ name: String, _ phone: Phone) {
        let tool = phone.find("tool-\(name)")
        for _ in 0..<4 where !tool.isHittable {
            let first = phone["tool-Captions"]
            first.isHittable ? first.swipeLeft() : phone["tool-Speed"].swipeRight()
        }
        tool.tap()
        phone.settle(1)
    }

    @MainActor func testShape() {
        let phone = open()
        phone.settle(1.5)
        phone.snap("words tip")
        tool("Shape", phone)
        XCTAssertFalse(phone["words-tip"].exists, "The tip came back")
        phone.expect("about-shape", says: "TikTok")
        phone.snap("shape")
        for (shape, says) in [("16:9", "YouTube"), ("1:1", "any feed"), ("4:5", "Instagram")] {
            phone.tap(button: shape)
            phone.expect("about-shape", says: says)
            phone.settle(1.5)
            phone.snap("shape \(shape.replacingOccurrences(of: ":", with: "x"))")
        }
        let picture = phone.find("shape-preview")
        picture.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)).press(forDuration: 0.05, thenDragTo: picture.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9)))
        phone.settle(1)
        phone.snap("picture moved")
        phone.flip("Show the whole picture")
        phone.settle(1.5)
        phone.snap("whole picture")
        phone.tap(button: "16:9")
        phone.settle(1)
        phone.tap(button: "Close")
        phone.settle(1.5)
        phone.snap("wide video in the editor")
    }

    @MainActor func testLight() {
        let phone = open(["-TrimPretendDark", "YES"])
        phone.find("fix-light", within: 20)
        phone.settle()
        phone.snap("pip offers to fix the light")
        phone.tap("fix-light")
        phone.settle(1)
        XCTAssertFalse(phone["fix-light"].exists)
        phone.snap("light fixed")
        tool("Light", phone)
        phone.snap("light")
        phone.tap("light-off")
        phone.tap("auto-adjust")
        phone.settle(3)
        phone.snap("auto adjust")
        phone.find("light-preview").press(forDuration: 1)
        phone.tap(button: "Close")
        phone.settle(1)
        phone.find("filmstrip").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2)).tap()
        phone.settle(1)
        let part = phone.find("part-Light")
        for _ in 0..<3 where !part.isHittable { phone["part-Split"].swipeLeft() }
        part.tap()
        phone.settle(1.5)
        phone.snap("light for one part")
    }

    @MainActor func testMovingThingsOnThePicture() {
        let phone = open()
        phone.settle(1.5)
        let picture = phone.find("viewer")
        func spot(_ x: Double, _ y: Double) -> XCUICoordinate { picture.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y)) }
        phone.snap("a photo and text on top")
        spot(0.7, 0.3).tap()
        phone.find("held-Delete")
        phone.snap("the photo is held")
        spot(0.7, 0.3).press(forDuration: 0.1, thenDragTo: spot(0.35, 0.6), withVelocity: .slow, thenHoldForDuration: 1.5)
        phone.settle(1)
        phone.snap("the photo was dragged")
        picture.pinch(withScale: 1.5, velocity: 1)
        phone.settle(1)
        phone.snap("the photo is bigger")
        phone.tap("held-Edit")
        phone.settle(1.5)
        phone.snap("a photo on top, in clips")
        phone.tap(button: "Full screen")
        phone.settle(4)
        phone.snap("the same photo, full screen")
        phone.tap(button: "On top")
        phone.tap(button: "Close")
        phone.settle(1)
        if phone["held-Done"].exists { phone.tap("held-Done") }
        tool("Text", phone)
        phone.tap(containing: "50% off today")
        phone.settle(1.5)
        phone.snap("text that can be dragged")
        phone.tap(button: "Close")
    }

    @MainActor func testSounds() {
        let phone = open()
        let music = phone.find("sound-Music", within: 20)
        phone.settle(1.5)
        phone.snap("the sound row")
        music.tap()
        phone.find("held-Edit")
        phone.snap("a sound is held")
        let before = music.label
        music.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 0.1, thenDragTo: music.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5)))
        phone.settle(1)
        XCTAssertNotEqual(phone["sound-Music"].label, before, "The sound didn’t move")
        phone.snap("the sound was moved")
        phone.tap("held-Edit")
        phone.settle(1)
        phone.snap("one sound")
        phone.tap(button: "Close")
        phone.settle()
        phone.tap("held-Delete")
        phone.settle(1)
        XCTAssertFalse(phone["sound-Music"].exists)
        phone.tap(button: "Undo")
        phone.find("sound-Music")
        tool("Sound", phone)
        phone.snap("sound")
        phone.app.swipeUp()
        phone.settle()
        phone.snap("sounds that were added")
        phone.tap("add-voiceover")
        phone.find("record-voice")
        phone.settle(1.5)
        phone.snap("voiceover")
    }

    @MainActor func testHooks() {
        let phone = open()
        tool("Hooks", phone)
        phone.find("hook-3")
        phone.settle(1)
        phone.snap("hooks")
        phone.app.scrollViews.firstMatch.swipeLeft()
        phone["hook-3"].tap()
        phone.settle(2)
        phone.snap("a new hook")
        phone.app.swipeUp()
        phone.settle()
        phone.snap("what it replaces")
        phone.tap("replaced-2")
        phone.settle(1)
        phone.snap("one more line replaced")
        phone.tap("replaced-2")
        phone.tap("use-hook")
        phone.settle(2)
        phone.snap("the new hook in the cut")
        tool("Words", phone)
        phone.snap("words with a replaced line")
        phone.tap(button: "Close")
        tool("Hooks", phone)
        phone.app.swipeUp()
        phone.tap("film-hook")
        phone.find("camera-blocked", within: 20)
        phone.settle(1)
        phone.snap("filming a hook")
        phone.tap(button: "Close camera")
        phone.find("clock")
    }

    @MainActor func testMovingAPart() {
        let phone = open()
        phone.settle(1.5)
        let strip = phone.find("filmstrip")
        func spot(_ x: Double) -> XCUICoordinate { strip.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.3)) }
        spot(0.1).press(forDuration: 0.9, thenDragTo: spot(0.9), withVelocity: .slow, thenHoldForDuration: 1)
        phone.settle(1.5)
        phone.snap("the first part is at the end")
        XCTAssertTrue(phone.app.buttons["Undo"].isEnabled)
        phone.tap(button: "Undo")
        phone.settle()
        phone.snap("and back")
    }

    @MainActor func testQuality() {
        let phone = open(["-TrimPretendSharp", "YES"])
        phone.tap(button: "Export")
        phone.find("quality", within: 20)
        phone.settle(1.5)
        phone.snap("export")
        phone.tap("quality")
        phone.settle()
        phone.snap("quality choices")
        phone.tap(containing: "smaller file")
        phone.settle()
        phone.snap("smaller file")
        phone.tap("save-version")
        phone.find("saved-title", within: 120)
        phone.settle(1)
        phone.snap("saved")
    }

    /// Films a video and then another hook, with a pretend camera, and follows both into a first cut.
    @MainActor func testFilmingAnotherHook() {
        let phone = Phone(self, ["-TrimFresh", "YES", "-TrimSkipIntro", "YES", "-TrimPretendCamera", "YES"])
        phone.tap(containing: "Ready to film")
        phone.settle(1)
        phone.tap(containing: "With camera")
        phone.settle(1)
        phone.snap("camera")
        phone.tap("record-button")
        phone.tap("use-take")
        phone.find("hook-offer", within: 20)
        phone.settle(1)
        phone.snap("cue offers another hook")
        phone.tap("film-hook")
        phone.settle(1)
        phone.snap("camera for a hook")
        phone.tap("record-button")
        phone.find("use-take")
        phone.settle(1)
        phone.snap("the hook was filmed")
        phone.tap("use-take")
        phone.expect("hook-offer", says: "One more", within: 20)
        phone.settle()
        phone.snap("one more")
        phone.tap("skip-hook")
        phone.find("make-cut")
        phone.settle(1)
        phone.snap("clip, hook and language")
        phone.app.swipeUp()
        phone.settle()
        phone.snap("language")
        phone.tap("make-cut")
        phone.find("clock", within: 60)
        tool("Hooks", phone)
        phone.find("hook-2")
        phone.settle(3)
        phone.snap("both hooks in the editor")
    }
}
