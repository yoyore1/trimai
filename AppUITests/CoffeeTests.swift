import XCTest

/// The coffee ad from start to finish: save one version, change the hook, rescue the discount line, save another.
/// scripts/check.sh takes the two finished videos off the simulator afterwards and inspects them.
final class CoffeeTests: XCTestCase {
    @MainActor func testTheCoffeeRevision() {
        var phone = Phone(self, Phone.coffee)
        phone.find("up-next")
        phone.settle()
        phone.snap("studio")

        // Version 1 with the first opening.
        phone.tapFirst("up-next", leadsTo: phone["project-title"])
        phone.expect("project-title", says: "Version 1 · Hook 1")
        phone.expect("clock", says: "0:13")
        phone.settle(1.5)
        phone.snap("editor, hook 1")
        phone.tap("export")
        phone.find("save-version")
        phone.settle()
        phone.snap("export")
        phone.tap("save-version")
        phone.expect("saved-title", says: "Version 1 saved", within: 90)
        phone.expect("file-name", says: "Sweet-Coffee-V1-Hook1-Clean.mp4")
        phone.settle()
        phone.snap("version 1 saved")

        // Version 2 with the other opening, which was filmed without the discount line.
        phone.tap("another-version")
        phone.expect("project-title", says: "Version 2 · Hook 1")
        phone.tap("tool-Hooks")
        phone.tap("hook-2")
        phone.settle(1.5)
        phone.snap("choosing hook 2")
        phone.tap("use-hook")
        phone.expect("project-title", says: "Version 2 · Hook 2")
        phone.expect("clock", says: "0:10")
        phone.expect("review", says: "Check missing line")
        phone.settle()
        phone.snap("the discount line is missing")

        // Scout finds it in the original.
        phone.tap("review")
        phone.expect("brief-headline", says: "One thing to check")
        phone.settle()
        phone.snap("brief, one thing to check")
        phone.tap("restore-line")
        phone.expect("brief-headline", says: "All 3 checks passed")
        phone.settle()
        phone.snap("brief, all passed")
        phone.tap(button: "Close")
        phone.expect("clock", says: "0:13")

        // The restored line stays through later hook changes.
        phone.tap("tool-Hooks")
        phone.tap("hook-1")
        phone.tap("use-hook")
        phone.expect("project-title", says: "Hook 1")
        phone.expect("clock", says: "0:13")
        phone.tap("tool-Hooks")
        phone.tap("hook-2")
        phone.tap("use-hook")
        phone.expect("project-title", says: "Hook 2")
        phone.expect("clock", says: "0:13")

        phone.tap("tool-Captions")
        phone.flip("Show captions")
        phone.settle()
        phone.snap("captions")
        phone.tap(button: "Close")
        phone.settle(1.5)
        phone.snap("editor with captions")
        phone.tap("export")
        phone.tap("save-version")
        phone.expect("saved-title", says: "Version 2 saved", within: 90)
        phone.expect("file-name", says: "Sweet-Coffee-V2-Hook2-Captions.mp4")
        phone.snap("version 2 saved")

        // Closing the app loses nothing, and undo still works.
        phone.app.terminate()
        phone = Phone(self, ["-TrimSkipIntro", "YES"])
        phone.tap("up-next")
        phone.expect("project-title", says: "Version 2 · Hook 2")
        phone.tap(button: "Undo")
        phone.settle(1.5)
        phone.snap("reopened, captions undone")
        phone.tap("export")
        phone.expect(button: "Save version 2")
    }
}
