import XCTest

/// The app on a simulated iPhone, driven the way a person would.
@MainActor final class Phone {
    let app = XCUIApplication()
    private let test: XCTestCase
    private var count = 0

    init(_ test: XCTestCase, _ options: [String]) {
        self.test = test
        test.continueAfterFailure = false
        app.launchArguments = options + ["-ApplePersistenceIgnoreState", "YES", "-TrimStillPip", "YES"]
        app.launch()
    }

    static let coffee = ["-TrimFresh", "YES", "-TrimSkipIntro", "YES", "-TrimSample", "YES"]

    subscript(_ id: String) -> XCUIElement { app.descendants(matching: .any).matching(identifier: id).firstMatch }

    @discardableResult
    func find(_ id: String, within seconds: Double = 12, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let element = self[id]
        if !element.waitForExistence(timeout: seconds) {
            snap("missing \(id)")
            XCTFail("“\(id)” isn’t on screen", file: file, line: line)
        }
        return element
    }

    func tap(_ id: String, file: StaticString = #filePath, line: UInt = #line) { press(find(id, file: file, line: line)) }

    /// Finds a button by what it says.
    func tap(button title: String, file: StaticString = #filePath, line: UInt = #line) {
        let button = app.buttons[title].firstMatch
        if !button.waitForExistence(timeout: 12) {
            snap("missing \(title)")
            XCTFail("There’s no “\(title)” button", file: file, line: line)
        }
        press(button)
    }

    /// For rows, whose label also carries their detail text.
    func tap(containing text: String, file: StaticString = #filePath, line: UInt = #line) {
        let button = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
        if !button.waitForExistence(timeout: 12) {
            snap("missing \(text)")
            XCTFail("There’s no button with “\(text)”", file: file, line: line)
        }
        press(button)
    }

    /// For the first touch of a run. A simulator that has only just started can lose it, on any screen, though later
    /// launches of the app never do. It gets one more try, and the log says when that was needed.
    func tapFirst(_ id: String, leadsTo next: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        tap(id, file: file, line: line)
        guard !next.waitForExistence(timeout: 12), self[id].exists else { return }
        print("FIRST TOUCH LOST on \(id)")
        tap(id, file: file, line: line)
    }

    /// Leaves the opening screen.
    func watchPip(file: StaticString = #filePath, line: UInt = #line) {
        tapFirst("watch-pip", leadsTo: app.buttons["Skip"].firstMatch, file: file, line: line)
    }

    private func press(_ element: XCUIElement) {
        for _ in 0..<4 where !element.isHittable { app.swipeUp(velocity: .slow) }
        element.tap()
    }

    /// The switch itself sits at the end of its row.
    func flip(_ title: String, file: StaticString = #filePath, line: UInt = #line) {
        let row = app.switches.matching(NSPredicate(format: "label CONTAINS %@", title)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 12), "There’s no “\(title)” switch", file: file, line: line)
        // Half a row on screen counts as there, but its middle may not be.
        for _ in 0..<4 where !app.frame.insetBy(dx: 0, dy: 30).contains(row.frame) { app.swipeUp(velocity: .slow) }
        let before = row.value as? String
        row.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        settle(0.5)
        XCTAssertNotEqual(row.value as? String, before, "“\(title)” didn’t switch", file: file, line: line)
    }

    /// Waits until a label contains some text, because playback and saving take a moment.
    func expect(_ id: String, says text: String, within seconds: Double = 12, file: StaticString = #filePath, line: UInt = #line) {
        let element = find(id, within: max(12, seconds), file: file, line: line)
        let wait = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", text), object: element)
        if XCTWaiter.wait(for: [wait], timeout: seconds) != .completed {
            snap("wrong \(id)")
            XCTFail("“\(id)” says “\(element.label)”, not “\(text)”", file: file, line: line)
        }
    }

    func expect(button title: String, within seconds: Double = 12, file: StaticString = #filePath, line: UInt = #line) {
        if !app.buttons[title].firstMatch.waitForExistence(timeout: seconds) {
            snap("missing \(title)")
            XCTFail("There’s no “\(title)” button", file: file, line: line)
        }
    }

    /// For a control that also exists on the screen behind a sheet.
    func tap(inFront id: String, file: StaticString = #filePath, line: UInt = #line) {
        find(id, file: file, line: line)
        guard let front = app.buttons.matching(identifier: id).allElementsBoundByIndex.first(where: \.isHittable) else {
            snap("covered \(id)")
            return XCTFail("“\(id)” can’t be tapped", file: file, line: line)
        }
        front.tap()
    }

    /// Keeps a picture with the test results.
    func snap(_ name: String) {
        count += 1
        let picture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        picture.name = String(format: "%02d ", count) + name
        picture.lifetime = .keepAlways
        test.add(picture)
    }

    func settle(_ seconds: Double = 0.7) { Thread.sleep(forTimeInterval: seconds) }
}
