import Foundation

/// App window theme. Dark is the default. Auto follows the operating system.
enum AppearanceChoice: String, CaseIterable, Identifiable {
    case dark
    case light
    case auto

    var id: String { rawValue }

    var title: String {
        switch self {
        case .dark: return "Dark"
        case .light: return "Light"
        case .auto: return "Auto"
        }
    }
}

enum AppearancePreference {
    static let key = "appearanceChoice"
    static let defaultChoice: AppearanceChoice = .dark

    static func choice(from defaults: UserDefaults) -> AppearanceChoice {
        guard let raw = defaults.string(forKey: key),
              let choice = AppearanceChoice(rawValue: raw) else {
            return defaultChoice
        }
        return choice
    }

    static func choice(fromRaw raw: String) -> AppearanceChoice {
        AppearanceChoice(rawValue: raw) ?? defaultChoice
    }

    static func save(_ choice: AppearanceChoice, to defaults: UserDefaults) {
        defaults.set(choice.rawValue, forKey: key)
    }
}
