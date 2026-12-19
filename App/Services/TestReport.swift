#if DEBUG
import Speech
import SwiftUI
import TrimCore
import TrimMedia

/// What a test build knows about one project, as text to paste to whoever is fixing the app. It holds what was said in
/// the clip, so it only leaves the phone when the tester copies it. Release builds don't have it.
enum TestReport {
    /// Changes when the way the app listens changes, so a report says which build made it.
    static let listening = "6, pauses are measured from sound to sound"

    @MainActor static func text(for project: ProjectDocument) -> String {
        let filmed = project.material.assets.reduce(MediaTime.zero) { $0 + $1.duration }
        var lines = [
            "TrimAI test report",
            "Listening: version \(listening)",
            "Speech recognition: \(recogniser), \(permission)",
            "iPhone: iOS \(UIDevice.current.systemVersion), \(model), language \(Locale.current.identifier)",
            "Project “\(project.title)”: \(seconds(filmed)) s filmed, \(seconds(project.timeline.duration)) s in the cut",
            "",
            "WHAT HAPPENED TO EACH MOMENT",
        ]
        for moment in project.state.report(in: project.material) {
            let range = moment.segment.range
            lines.append("\(seconds(range.start)) to \(seconds(range.end))  \(moment.statusText)  \(moment.segment.label)")
        }
        lines += ["", "PAUSES IN THE CUT, pace \(project.state.pace.rawValue)"]
        let words = project.timeline.keptWords(in: project.material)
        for (last, next) in zip(words, words.dropFirst()) {
            let quiet = next.range.start - last.range.end
            guard quiet >= .milliseconds(120) || last.segmentID != next.segmentID else { continue }
            let filmed = next.word.range.start - last.word.range.end
            lines.append("at \(seconds(last.range.end))  \(seconds(quiet)) s, \(seconds(filmed)) s apart when filmed")
        }
        let notes = TestNotes.text
        lines += ["", "NOTES FROM THE LAST CLIP THE APP READ OR SAVED", notes.isEmpty ? "None yet. Add the video again to make some." : notes]
        return lines.joined(separator: "\n")
    }

    private static func seconds(_ time: MediaTime) -> String { String(format: "%.2f", time.seconds) }

    private static var recogniser: String {
        #if compiler(>=6.2)
        if #available(iOS 26, *) { return "newer and older" }
        return "older only, because this iPhone is on an earlier iOS"
        #else
        return "older only, because this build was made with an older Xcode"
        #endif
    }

    private static var permission: String {
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized: return "allowed"
        case .denied: return "not allowed"
        case .restricted: return "restricted"
        case .notDetermined: return "not asked yet"
        @unknown default: return "unknown"
        }
    }

    private static var model: String {
        var system = utsname()
        uname(&system)
        return withUnsafeBytes(of: &system.machine) { bytes in String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self) }
    }
}
#endif
