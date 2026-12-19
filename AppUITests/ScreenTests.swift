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
        let phone = Phone(self, ["-TrimFresh", "YES", "-TrimSkipIntro", "YES"])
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
        phone.tap(button: "Zoom in on the opening")
        phone.expect("pip-title", says: "opening")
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
}
