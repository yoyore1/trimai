import XCTest

/// Walks through the screens the other tests don't visit and keeps a picture of each.
final class ScreenTests: XCTestCase {
    @MainActor func testAnEmptyStudio() {
        let phone = Phone(self, ["-TrimFresh", "YES", "-TrimSkipIntro", "YES"])
        phone.find("choose-videos")
        phone.settle()
        phone.snap("empty studio")
        phone.tap("create")
        phone.expect(button: "Close")
        phone.settle()
        phone.snap("create")

        // There is no camera on a simulator, so this is what someone without one sees.
        phone.tap(inFront: "record")
        phone.find("camera-blocked")
        phone.settle()
        phone.snap("no camera")
        phone.tap(button: "Close camera")
        phone.find("create")
    }

    @MainActor func testScriptAndBrief() {
        // Nobody reads the script out loud here, so it scrolls by itself.
        let phone = Phone(self, ["-TrimFresh", "YES", "-TrimSkipIntro", "YES", "-trim.followVoice", "NO"])
        phone.tap("create")
        phone.tap(containing: "Teleprompter")
        let script = phone.app.textViews["Script"]
        XCTAssertTrue(script.waitForExistence(timeout: 12))
        script.tap()
        script.typeText("I stopped buying lattes.\nThis is Sweet Coffee.\nUse code BEAN15.")
        phone.snap("script")
        phone.tap(button: "Rehearse")
        phone.expect("current-line", says: "I stopped buying lattes.")
        phone.settle(1)
        phone.snap("rehearsal")
        phone.tap(button: "Next line")
        phone.expect("current-line", says: "This is Sweet Coffee.")

        // Once it starts, the script goes back to the top, moves by itself and stops at the end.
        phone.tap("record-button")
        phone.settle(1.5)
        phone.snap("rehearsing")
        phone.expect(button: "Record it", within: 40)
        phone.settle()
        phone.snap("rehearsal finished")
    }

    @MainActor func testProfile() {
        let phone = Phone(self, Phone.coffee)
        phone.find("up-next")
        phone.tap(button: "Profile")
        phone.find("plan-card")
        phone.settle()
        phone.snap("profile")
        phone.app.swipeUp()
        phone.tap("delete-account")
        phone.expect(button: "Delete everything")
        phone.snap("delete account")
        phone.tap(button: "Cancel")
        phone.settle()
        phone.tap("plan-card")
        phone.find("plan-status")
        phone.settle()
        phone.snap("plan")
        phone.tap(button: "Back")
        for page in ["Preferences", "Storage and recordings", "Help and privacy"] {
            phone.tap(containing: page)
            phone.expect(button: "Back")
            phone.settle(1)
            phone.snap(page.lowercased())
            phone.tap(button: "Back")
        }
        phone.app.swipeUp()
        phone.tap("log-out")
        phone.settle(1)
        phone.app.buttons.matching(NSPredicate(format: "label == 'Log out'")).allElementsBoundByIndex.last?.tap()
        phone.find("watch-pip")
    }

    /// Everything goes, and the app starts over.
    @MainActor func testDeletingEverything() {
        let phone = Phone(self, Phone.coffee)
        phone.find("up-next")
        phone.settle(3)
        phone.snap("home")
        phone.tap("week")
        phone.tap(button: "3 videos a week")
        phone.settle(1)
        XCTAssertEqual(phone["week"].label, "0 of 3 videos this week")
        phone.snap("home with a goal")
        phone.tap(button: "Profile")
        phone.app.swipeUp()
        phone.tap("delete-account")
        phone.tap(button: "Delete everything")
        phone.find("watch-pip")
        phone.watchPip()
        phone.tap(button: "Skip")
        phone.settle(1)
        phone.snap("after deleting")
        XCTAssertFalse(phone["up-next"].exists)
    }

    @MainActor func testAskPipAndCuts() {
        let phone = Phone(self, Phone.coffee)
        phone.tap("up-next")
        phone.expect("clock", says: "0:13")
        phone.tap("tool-Ask Pip")
        let request = phone.find("pip-request")
        phone.settle()
        phone.snap("ask pip")
        request.tap()
        request.typeText("Tighten the pauses")
        phone.tap("pip-send")
        // The sample's pauses are already gone, and Pip says so instead of pretending.
        phone.expect("pip-answer", says: "no ordinary pauses left")
        phone.snap("pip has nothing to change")
        phone.tap(button: "Zoom in on the hook")
        phone.expect("pip-title", says: "hook")
        phone.settle(1)
        phone.snap("pip’s suggestion")
        phone.tap("pip-apply")
        phone.find("clock")
        phone.tap("tool-Cuts")
        phone.find("moment-code")
        phone.settle()
        phone.snap("cuts")
        phone.tap("moment-miss")
        phone.expect(button: "Restore")
        phone.settle()
        phone.snap("a moment that was cut")
        phone.tap("restore")
        phone.settle()
        phone.tap(button: "Close")
        phone.expect("clock", says: "0:15")
        phone.tap("compare")
        phone.settle(1)
        phone.expect("clock", says: "0:24")
        phone.snap("comparing with the original")
    }

    /// Every way to change the video by hand, one after another, then all of it undone.
    @MainActor func testEditingByHand() {
        let phone = Phone(self, Phone.coffee)
        phone.tap("up-next")
        phone.expect("clock", says: "0:13")
        phone.expect(button: "Redo")
        XCTAssertFalse(phone.app.buttons["Redo"].isEnabled)

        // A part on the strip.
        phone.tap("filmstrip")
        phone.find("part-Split")
        phone.settle(1)
        phone.snap("a part picked up")
        let strip = phone["filmstrip"]
        phone.tap("part-Split")
        phone.settle(1)
        phone.snap("split in two")
        phone.tap("part-Delete")
        phone.settle(1)
        phone.snap("half deleted")
        XCTAssertFalse((phone["clock"].label).contains("/ 0:13"), "Deleting a part didn’t shorten the video")
        phone.tap(button: "Undo")
        phone.expect("clock", says: "/ 0:13")
        XCTAssertTrue(phone.app.buttons["Redo"].isEnabled)
        strip.tap()
        phone.tap("part-Zoom")
        phone.settle()
        phone.snap("zoom choices")
        phone.tap(button: "150%")
        phone.tap("part-Trim")
        phone.settle(1)
        phone.snap("trimming a part")
        phone.tap(button: "Close")
        phone.tap("part-Done")

        // By the words.
        phone.tap("tool-Words")
        phone.settle()
        phone.snap("words")
        let sentence = phone.app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'sentence-' AND value == 'In the cut'")).element(boundBy: 1)
        XCTAssertTrue(sentence.waitForExistence(timeout: 12))
        sentence.tap()
        phone.settle()
        phone.snap("a sentence cut")
        phone.tap(button: "Close")

        // The stand-in sample is silent, so there is nothing to clean up.
        phone.tap("tool-Sound")
        phone.settle(1)
        phone.snap("sound")
        phone.tap("panel-back")

        phone.tap("tool-Text")
        let words = phone.find("text-words")
        words.typeText("50% off today\n")
        phone.settle(2)
        phone.snap("added text")
        phone.tap("held-Done")

        phone.tap("tool-Speed")
        phone.tap(button: "1.5×")
        phone.settle()
        phone.snap("speed")
        phone.tap(button: "Close")

        phone.tap("tool-Captions")
        phone.flip("Show captions")
        phone.tap(button: "Marker")
        phone.tap("font-Serif")
        phone.tap("color-Red")
        phone.settle(1)
        phone.snap("caption styles")
        phone.tap(button: "Close")
        phone.settle(1.5)
        phone.snap("text, captions and speed together")

        phone.tap("tool-Clips")
        phone.find("add-clip")
        phone.settle()
        phone.snap("clips")
        phone.tap(button: "Close")
        while phone.app.buttons["Undo"].isEnabled { phone.tap(button: "Undo") }
        phone.expect("clock", says: "/ 0:13")
    }

    /// The online Pip, with a made-up answer so it needs no internet.
    @MainActor func testSmarterPip() {
        let phone = Phone(self, Phone.coffee + ["-TrimPretendPip", "YES"])
        phone.tap("up-next")
        phone.tap("tool-Ask Pip")
        phone.find("pip-Punchier")
        phone.settle()
        phone.snap("quick buttons")
        phone.tap("pip-Punchier")
        phone.find("pip-apply", within: 20)
        phone.settle(1.5)
        phone.snap("lines to cut")
        let line = phone.app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'pip-line-'")).firstMatch
        for _ in 0..<3 where !line.isHittable { phone.app.swipeUp(velocity: .slow) }
        line.tap()
        XCTAssertEqual(line.value as? String, "Stays")
        phone.settle()
        phone.snap("one line kept")
        phone.tap("pip-apply")
        phone.find("clock")
        phone.settle()
        XCTAssertTrue(phone.app.buttons["Undo"].isEnabled)
        phone.snap("pip’s edit applied")
    }

    /// Picks a real photo from the phone's own library and shows it over the voice.
    @MainActor func testAddingAPhoto() {
        let phone = Phone(self, Phone.coffee)
        phone.tap("up-next")
        phone.find("clock")
        phone.tap("tool-Clips")
        phone.tap("add-clip")
        let photo = phone.app.images.matching(NSPredicate(format: "identifier == 'PXGGridLayout-Info'")).element(boundBy: 2)
        XCTAssertTrue(photo.waitForExistence(timeout: 30), "The photo library didn’t open")
        // Newer versions of iOS say the picker's photos can't be tapped, though a finger can. So this touches the spot.
        // The photos are also listed before they show, so a touch that came too early gets another try.
        for _ in 0..<6 where photo.exists {
            phone.settle(2)
            guard photo.exists else { break }
            photo.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            if phone["save-clip"].waitForExistence(timeout: 8) { break }
        }
        phone.find("save-clip", within: 30)
        phone.settle(2)
        phone.snap("a photo over the voice")
        phone.tap("save-clip")
        phone.settle(1)
        phone.snap("photo in the list")
        phone.tap(button: "Close")
        phone.settle(1)
        phone.snap("photo in the cut")
        phone.expect("clock", says: "/ 0:13")
        phone.tap(button: "Undo")
    }
}
