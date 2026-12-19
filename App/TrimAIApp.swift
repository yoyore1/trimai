import SwiftUI
import TrimCore

@main
struct TrimAIApp: App {
    @State private var app = AppModel.launch()

    var body: some Scene {
        WindowGroup {
            RootView().environment(app).environment(app.preferences).environment(app.plans)
        }
    }
}

extension AppModel {
    /// Debug builds understand a few launch options, so tests and screenshots can start from a known place.
    static func launch() -> AppModel {
        #if DEBUG
        TestNotes.keep(in: URL.cachesDirectory.appending(path: "TrimAI-test-notes.txt"))
        let options = UserDefaults.standard
        if options.bool(forKey: "TrimFresh") {
            try? FileManager.default.removeItem(at: Storage().root)
            for key in options.dictionaryRepresentation().keys where key.hasPrefix("trim.") { options.removeObject(forKey: key) }
        }
        let app = AppModel()
        if options.bool(forKey: "TrimSkipIntro") { app.intro.finish() }
        return app
        #else
        return AppModel()
        #endif
    }
}
