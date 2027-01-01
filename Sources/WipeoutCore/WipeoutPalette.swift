import Foundation

/// Hex tokens for Wipeout text and fills. Brand orange stays on fills, buttons,
/// and icons. Text tints are separate so they can reach 4.5:1.
enum WipeoutPalette {
    static let accent: UInt32 = 0xFE5000
    static let accentFill: UInt32 = 0xC93F00

    static let accentTextLight: UInt32 = 0xB34700
    static let accentTextDark: UInt32 = 0xFF7A33
    static let warningTextLight: UInt32 = 0x7A5C00
    static let warningTextDark: UInt32 = 0xFFD60A
    static let successTextLight: UInt32 = 0x1B7A32
    static let successTextDark: UInt32 = 0x30D158
    static let errorTextLight: UInt32 = 0xC40012
    static let errorTextDark: UInt32 = 0xFF6961

    /// macOS window and console backgrounds used for contrast checks.
    static let lightWindow: UInt32 = 0xECECEC
    static let lightConsole: UInt32 = 0xFFFFFF
    static let darkWindow: UInt32 = 0x323232
    static let darkConsole: UInt32 = 0x1E1E1E

    static func relativeLuminance(_ hex: UInt32) -> Double {
        func channel(_ shift: UInt32) -> Double {
            let value = Double((hex >> shift) & 0xFF) / 255
            if value <= 0.04045 { return value / 12.92 }
            return pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel(16) + 0.7152 * channel(8) + 0.0722 * channel(0)
    }

    static func contrastRatio(foreground: UInt32, background: UInt32) -> Double {
        let first = relativeLuminance(foreground)
        let second = relativeLuminance(background)
        let lighter = max(first, second)
        let darker = min(first, second)
        return (lighter + 0.05) / (darker + 0.05)
    }
}
