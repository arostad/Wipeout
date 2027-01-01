import Foundation

/// User choice for the running Dock icon. In-app artwork always stays orange.
enum AppIconChoice: String, CaseIterable, Identifiable {
    case auto
    case light
    case dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .auto: return "Auto"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }
}

enum AppIconVariant: String, Equatable {
    case light
    case dark
}

enum AppIconPreference {
    static let key = "appIconChoice"

    static func choice(from defaults: UserDefaults) -> AppIconChoice {
        migrateIfNeeded(defaults: defaults)
        guard let raw = defaults.string(forKey: key),
              let choice = AppIconChoice(rawValue: raw) else {
            return .auto
        }
        return choice
    }

    static func save(_ choice: AppIconChoice, to defaults: UserDefaults) {
        defaults.set(choice.rawValue, forKey: key)
    }

    /// Old 0.4.24 values: automatic -> auto, orange -> light, black -> dark.
    /// Unknown values fall back to auto.
    static func migrateIfNeeded(defaults: UserDefaults) {
        guard let raw = defaults.string(forKey: key) else { return }
        if AppIconChoice(rawValue: raw) != nil { return }
        defaults.set(migratedChoice(fromLegacy: raw).rawValue, forKey: key)
    }

    static func migratedChoice(fromLegacy raw: String) -> AppIconChoice {
        switch raw {
        case "automatic", "auto":
            return .auto
        case "orange", "light":
            return .light
        case "black", "dark":
            return .dark
        default:
            return .auto
        }
    }

    /// Dock variant for a stored choice. Auto follows the system appearance.
    /// Light is the orange icon. Dark is the black-and-orange icon.
    static func resolvedVariant(choice: AppIconChoice, systemIsDark: Bool) -> AppIconVariant {
        switch choice {
        case .auto:
            return systemIsDark ? .dark : .light
        case .light:
            return .light
        case .dark:
            return .dark
        }
    }

    /// About and every other in-app image always use the orange (light) icon.
    static var inAppVariant: AppIconVariant { .light }

    /// On macOS 26+, Auto leaves the Dock on the layered bundle icon.
    /// Older macOS has no layered icon, so Auto swaps the Dock tile itself.
    static func usesSystemDockIcon(
        choice: AppIconChoice,
        supportsLayeredIcon: Bool
    ) -> Bool {
        choice == .auto && supportsLayeredIcon
    }

    /// Kept for older tests.
    static func usesSystemLayeredDockIcon(
        choice: AppIconChoice,
        supportsLayeredIcon: Bool
    ) -> Bool {
        usesSystemDockIcon(choice: choice, supportsLayeredIcon: supportsLayeredIcon)
    }

    /// System light/dark, independent of the app's own Appearance override.
    static func systemAppearanceIsDark(defaults: UserDefaults = .standard) -> Bool {
        defaults.string(forKey: "AppleInterfaceStyle") == "Dark"
    }
}
