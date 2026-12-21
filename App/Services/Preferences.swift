import SwiftUI
import TrimCore

/// Settings that stay on this phone.
@MainActor @Observable
final class Preferences {
    enum Key {
        static let touch = "trim.touch"
        static let motion = "trim.motion"
    }

    enum Appearance: String, CaseIterable { case system, light, dark }
    enum Platform: String, CaseIterable { case tikTok = "TikTok", instagram = "Instagram", youTube = "YouTube", other = "Other" }

    var name: String { didSet { save(name, "trim.name") } }
    var handle: String { didSet { save(handle, "trim.handle") } }
    var platform: Platform { didSet { save(platform.rawValue, "trim.platform") } }
    var namesFilesWithHandle: Bool { didSet { save(namesFilesWithHandle, "trim.handleInFiles") } }
    var hasTouch: Bool { didSet { save(hasTouch, Key.touch) } }
    var hasMotion: Bool { didSet { save(hasMotion, Key.motion) } }
    var appearance: Appearance { didSet { save(appearance.rawValue, "trim.appearance") } }
    /// What new projects start with. Nothing in here comes from a client.
    var style: EditStyle { didSet { save(try? JSONEncoder().encode(style), "trim.style") } }
    /// Nil follows the phone's language.
    var language: String? { didSet { save(language, "trim.language") } }
    var mirrorsFrontCamera: Bool { didSet { save(mirrorsFrontCamera, "trim.mirror") } }
    var hasCountdown: Bool { didSet { save(hasCountdown, "trim.countdown") } }
    var scriptSize: Double { didSet { save(scriptSize, "trim.scriptSize") } }
    /// The script moves along with what is said.
    var followsVoice: Bool { didSet { save(followsVoice, "trim.followVoice") } }
    var hasSeenRetakeTip: Bool { didSet { save(hasSeenRetakeTip, "trim.retakeTip") } }
    /// Nobody needs to be told twice.
    var hasSeenWordsTip: Bool { didSet { save(hasSeenWordsTip, "trim.wordsTip") } }
    /// Whether logging in was offered already.
    var hasSeenSignIn: Bool { didSet { save(hasSeenSignIn, "trim.signIn") } }
    /// Whether Pip may send the words of a video to an AI service. Nil until they were asked.
    var letsPipUseAI: Bool? { didSet { save(letsPipUseAI, "trim.useAI") } }
    var film: FilmType? { didSet { save(film?.rawValue, "trim.film") } }
    /// Videos a week. Nil until somebody sets one here.
    var weeklyGoal: Int? { didSet { save(weeklyGoal, "trim.weeklyGoal") } }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        func flag(_ key: String, _ fallback: Bool) -> Bool { defaults.object(forKey: key) == nil ? fallback : defaults.bool(forKey: key) }
        name = defaults.string(forKey: "trim.name") ?? ""
        handle = defaults.string(forKey: "trim.handle") ?? ""
        platform = Platform(rawValue: defaults.string(forKey: "trim.platform") ?? "") ?? .tikTok
        namesFilesWithHandle = flag("trim.handleInFiles", true)
        hasTouch = flag(Key.touch, true)
        hasMotion = flag(Key.motion, true)
        appearance = Appearance(rawValue: defaults.string(forKey: "trim.appearance") ?? "") ?? .system
        style = defaults.data(forKey: "trim.style").flatMap { try? JSONDecoder().decode(EditStyle.self, from: $0) } ?? EditStyle()
        language = defaults.string(forKey: "trim.language")
        mirrorsFrontCamera = flag("trim.mirror", false)
        hasCountdown = flag("trim.countdown", false)
        scriptSize = defaults.object(forKey: "trim.scriptSize") as? Double ?? 22
        followsVoice = flag("trim.followVoice", true)
        hasSeenRetakeTip = flag("trim.retakeTip", false)
        hasSeenWordsTip = defaults.bool(forKey: "trim.wordsTip")
        hasSeenSignIn = flag("trim.signIn", false)
        letsPipUseAI = defaults.object(forKey: "trim.useAI") as? Bool
        film = defaults.string(forKey: "trim.film").flatMap(FilmType.init)
        weeklyGoal = defaults.object(forKey: "trim.weeklyGoal") as? Int
    }

    var locale: Locale { language.map(Locale.init(identifier:)) ?? .current }
    var colorScheme: ColorScheme? {
        switch appearance {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }

    /// The handle to put in file names, or nil.
    var fileHandle: String? { handle.isEmpty || !namesFilesWithHandle ? nil : handle }

    var initials: String {
        let parts = name.split(separator: " ").prefix(2).compactMap(\.first)
        return String(parts).uppercased()
    }

    /// Back to how a new app starts.
    func reset() {
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix("trim.") { defaults.removeObject(forKey: key) }
        let new = Preferences(defaults: defaults)
        (name, handle, platform, namesFilesWithHandle) = (new.name, new.handle, new.platform, new.namesFilesWithHandle)
        (hasTouch, hasMotion, appearance, style, language) = (new.hasTouch, new.hasMotion, new.appearance, new.style, new.language)
        (mirrorsFrontCamera, hasCountdown, scriptSize, followsVoice) = (new.mirrorsFrontCamera, new.hasCountdown, new.scriptSize, new.followsVoice)
        letsPipUseAI = new.letsPipUseAI
        (hasSeenRetakeTip, hasSeenWordsTip, hasSeenSignIn, film, weeklyGoal) = (new.hasSeenRetakeTip, new.hasSeenWordsTip, new.hasSeenSignIn, new.film, new.weeklyGoal)
    }

    private func save(_ value: Any?, _ key: String) { defaults.set(value, forKey: key) }
}
