import XCTest

final class LaunchTests: XCTestCase {
    @MainActor func testStartsWithTheOpener() {
        let app = XCUIApplication()
        app.launchArguments = ["-TrimFresh", "YES"]
        app.launch()
        XCTAssertTrue(app.buttons["watch-pip"].waitForExistence(timeout: 30))
    }
}
