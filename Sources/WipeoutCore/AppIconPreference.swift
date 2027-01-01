import Foundation

/// User choice for the Dock / Finder app icon. In-app artwork always stays orange.
enum AppIconChoice: String, CaseIterable, Identifiable {
    case automatic
    case orange
    case black

    var id: String { rawValue }

    var title: String {
        switch self {
        case .automatic: return "Automatic"
        case .orange: return "Orange"
        case .black: return "Black"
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
        guard let raw = defaults.string(forKey: key),
              let choice = AppIconChoice(rawValue: raw) else {
            return .automatic
        }
        return choice
    }

    static func save(_ choice: AppIconChoice, to defaults: UserDefaults) {
        defaults.set(choice.rawValue, forKey: key)
    }

    /// Dock / Finder variant for a stored choice. Automatic follows the system appearance.
    static func resolvedVariant(choice: AppIconChoice, systemIsDark: Bool) -> AppIconVariant {
        switch choice {
        case .automatic:
            return systemIsDark ? .dark : .light
        case .orange:
            return .light
        case .black:
            return .dark
        }
    }

    /// About and every other in-app image always use the orange (light) icon.
    static var inAppVariant: AppIconVariant { .light }

    /// Forced Orange / Black write a Finder custom icon. Automatic clears it.
    static func appliesFinderOverride(_ choice: AppIconChoice) -> Bool {
        choice != .automatic
    }

    /// On macOS 26+, Automatic leaves the Dock on the layered bundle icon.
    /// Older macOS has no layered icon, so Automatic swaps the Dock tile itself.
    static func usesSystemDockIcon(
        choice: AppIconChoice,
        supportsLayeredIcon: Bool
    ) -> Bool {
        choice == .automatic && supportsLayeredIcon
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
