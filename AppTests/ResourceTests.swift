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

    /// A misspelt symbol shows nothing at all, so the ones the first questions and the editor use are checked by name.
    @Test(arguments: ["movieclapper", "mic", "book", "briefcase", "square.3.layers.3d", "character.cursor.ibeam", "list.clipboard",
                      "waveform", "captions.bubble", "scissors", "eye", "lock", "plus.magnifyingglass"])
    func symbolExists(name: String) {
        #expect(UIImage(systemName: name) != nil)
    }

    @Test(arguments: ["TrimCanvas", "TrimForeground", "TrimPrimaryFill", "TrimOnPrimary", "TrimActionText",
                      "TrimPrompter", "TrimBrief", "TrimCritical", "TrimPreviewSurround"])
    func colourExists(name: String) {
        #expect(UIColor(named: name) != nil)
    }
}
