import SwiftUI
import UIKit

/// The only touches of haptics in the app: a choice, a cut, a new problem and a finished save.
@MainActor
enum Feedback {
    enum Event { case choice, cut, missingLine, saved }

    /// Off while the camera records, so nothing buzzes into the microphone.
    static var isSilenced = false

    static func send(_ event: Event) {
        guard !isSilenced, UserDefaults.standard.object(forKey: Preferences.Key.touch) as? Bool ?? true else { return }
        switch event {
        case .choice: UISelectionFeedbackGenerator().selectionChanged()
        case .cut: UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.7)
        case .missingLine: UINotificationFeedbackGenerator().notificationOccurred(.warning)
        case .saved: UINotificationFeedbackGenerator().notificationOccurred(.success)
        }
    }
}
