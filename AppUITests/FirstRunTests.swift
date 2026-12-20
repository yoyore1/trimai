import UIKit
import XCTest

final class FirstRunTests: XCTestCase {
    @MainActor func testTheWholeFirstRun() {
        let phone = Phone(self, ["-TrimFresh", "YES"])
        phone.find("watch-pip", within: 30)
        phone.settle(2.5)
        phone.snap("opener")
        // The film behind it lasts a few seconds and has to keep going. With Reduce Motion it waits to be started instead.
        if ProcessInfo.processInfo.environment["TRIM_REDUCE_MOTION"] == "YES" || UIAccessibility.isReduceMotionEnabled {
            XCTAssertTrue(phone.app.buttons["Play preview"].exists, "The opening film started by itself with Reduce Motion on")
        } else {
            XCTAssertTrue(phone.app.buttons["Pause preview"].waitForExistence(timeout: 20), "The opening film never started")
            phone.settle(15)
            XCTAssertTrue(phone.app.buttons["Pause preview"].exists, "The opening film stopped")
        }

        phone.watchPip()
        phone.find("reveal-next")
        phone.settle(1.2)
        phone.snap("reveal, raw take")
        // It cuts by itself after a few seconds, so by now it may be showing the raw take, cutting, or playing the cut.
        // Pausing first means the button can't change while it's being pressed.
        let pause = phone.app.buttons["Pause demonstration"]
        if pause.exists { pause.tap() }
        if phone["reveal-next"].label == "See the cut" {
            phone.tap("reveal-next")
        } else if phone.app.buttons["Play demonstration"].waitForExistence(timeout: 3) {
            phone.tap(button: "Play demonstration")
        }
        phone.settle(4)
        phone.snap("reveal, Pip’s cut")
        phone.expect("reveal-status", says: "Your 13-second cut is ready", within: 60)
        phone.settle()
        phone.snap("reveal, finished")
        phone.tap("reveal-next")

        phone.find("film-ugc")
        phone.settle()
        phone.snap("question 1")
        phone.tap("film-ugc")
        phone.find("pain-deadAir")
        phone.settle()
        phone.snap("question 2")
        phone.tap("pain-deadAir")
        phone.expect("videos", says: "5 videos a week")
        phone.settle()
        phone.snap("question 3")
        phone.tap("see-breakdown")

        phone.expect("weekly-total", says: "7½ hours")
        phone.settle(2.5)
        phone.snap("your week")
        phone.tap("next")
        phone.settle(3.5)
        phone.expect("saved-total", says: "130 hours")
        phone.snap("what you could save")
        phone.tap("span-1")
        phone.settle(1)
        phone.expect("saved-total", says: "2½ hours")
        phone.tap("next")
        phone.settle(4)
        phone.expect("year-total", says: "5 full days and 10 hours")
        phone.snap("your year")
        phone.tap("next")

        phone.expect("proof-status", says: "Pour protected")
        phone.settle(1)
        phone.snap("demo, dead air")
        phone.tap(button: "Cut 3 sec")
        phone.expect("proof-status", says: "Pour removed")
        phone.settle(1)
        phone.snap("demo, pour removed")
        phone.tap("next")

        phone.find("offer-button")
        phone.settle(3)
        phone.snap("offer")
        phone.tap("not-now")
        phone.find("create")
        phone.settle()
        phone.snap("studio after the first run")
    }

    @MainActor func testEachDemonstration() {
        for (pain, before, act, after) in [("bestTake", "Hook 1", "Hook 2", "Hook 2"), ("brief", "2 of 3 checks passed", "Restore BEAN15 · +3s", "3 of 3 checks passed"),
                                           ("lines", "Line 1 of", "Next line", "Line 2 of")] {
            let phone = Phone(self, ["-TrimFresh", "YES"])
            phone.watchPip()
            phone.tap(button: "Skip")
            phone.tap("film-talking")
            phone.tap("pain-\(pain)")
            phone.find("see-breakdown")
            phone.tap("skip")
            phone.expect("proof-status", says: before)
            phone.settle(1)
            phone.snap("demo, \(pain)")
            phone.tap(button: act)
            phone.expect("proof-status", says: after)
            phone.settle(1)
            phone.snap("demo, \(pain), changed")
        }
    }

    /// Closing the app halfway through carries on from the same step, with the answers still there.
    @MainActor func testComingBackHalfway() {
        var phone = Phone(self, ["-TrimFresh", "YES"])
        phone.watchPip()
        phone.tap(button: "Skip")
        phone.tap("film-howTo")
        phone.tap("pain-lines")
        phone.find("videos")
        phone.app.terminate()
        phone = Phone(self, [])
        phone.find("videos", within: 30)
        phone.tap(button: "Back")
        XCTAssertTrue(phone.find("pain-lines").isSelected)
    }
}
