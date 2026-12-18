import Testing
import UIKit
@testable import TrimAI

@Suite("Bundled resources") struct ResourceTests {
    @Test(arguments: ["DMSans-Regular", "DMSans-Bold"]) func fontIsRegistered(name: String) {
        #expect(UIFont(name: name, size: 17) != nil)
    }

    @Test(arguments: ["TrimPip", "TrimPipDirector", "TrimPipCoffee", "TrimCue", "TrimScout", "TrimWordmark"])
    func imageExists(name: String) {
        #expect(UIImage(named: name) != nil)
    }

    @Test(arguments: ["TrimCanvas", "TrimForeground", "TrimPrimaryFill", "TrimOnPrimary", "TrimActionText",
                      "TrimPrompter", "TrimBrief", "TrimCritical", "TrimPreviewSurround"])
    func colourExists(name: String) {
        #expect(UIColor(named: name) != nil)
    }
}
