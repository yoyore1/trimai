import Testing
import UIKit
import TrimCore
@testable import TrimAI

@Suite("Bundled resources") struct ResourceTests {
    @Test(arguments: ["DMSans-Regular", "DMSans-Bold"]) func fontIsRegistered(name: String) {
        #expect(UIFont(name: name, size: 17) != nil)
    }

    /// A name the iPhone doesn't know would quietly become another font.
    @Test(arguments: WordFont.allCases) func fontToChooseExists(font: WordFont) {
        #expect(UIFont(name: font.name, size: 17)?.fontName == font.name)
    }

    @Test(arguments: ["TrimPip", "TrimPipDirector", "TrimPipCoffee", "TrimCue",
                      "TrimPipDirectorBody", "TrimPipDirectorPart", "TrimPipDirectorFront", "TrimPipWaveBody", "TrimPipWavePart", "TrimPipCoffeeBody", "TrimPipCoffeePart", "TrimPipCoffeeSip", "TrimPipCoffeeBeak", "TrimPipCoffeeEyes",
                      "TrimPipFaceOpen", "TrimPipFaceShut", "TrimPipFaceHappy", "TrimPipFaceBlink", "TrimPipFaceWide", "TrimPipSleepAwake",
                      "TrimPipPhoneBody", "TrimPipPhonePart", "TrimPipPhoneFront", "TrimPipSleep", "TrimScout", "TrimWordmark"])
    func imageExists(name: String) {
        #expect(UIImage(named: name) != nil)
    }

    /// A misspelt symbol shows nothing at all, so the ones the first questions and the editor use are checked by name.
    @Test(arguments: ["movieclapper", "mic", "book", "briefcase", "square.3.layers.3d", "character.cursor.ibeam", "list.clipboard",
                      "waveform", "captions.bubble", "scissors", "eye", "lock", "plus.magnifyingglass", "rectangle.portrait.and.arrow.right", "plus.square.on.square"])
    func symbolExists(name: String) {
        #expect(UIImage(systemName: name) != nil)
    }

    @Test(arguments: ["TrimCanvas", "TrimForeground", "TrimPrimaryFill", "TrimOnPrimary", "TrimActionText",
                      "TrimPrompter", "TrimBrief", "TrimCritical", "TrimPreviewSurround"])
    func colourExists(name: String) {
        #expect(UIColor(named: name) != nil)
    }
}
