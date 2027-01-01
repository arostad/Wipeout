import XCTest
@testable import WipeoutCore

final class WipeoutPaletteContrastTests: XCTestCase {
    func testTextTintsReachFourPointFiveOnWindowAndConsoleBackgrounds() {
        let pairs: [(String, UInt32, UInt32)] = [
            ("accent text light on window", WipeoutPalette.accentTextLight, WipeoutPalette.lightWindow),
            ("accent text light on console", WipeoutPalette.accentTextLight, WipeoutPalette.lightConsole),
            ("accent text dark on window", WipeoutPalette.accentTextDark, WipeoutPalette.darkWindow),
            ("accent text dark on console", WipeoutPalette.accentTextDark, WipeoutPalette.darkConsole),
            ("warning text light on window", WipeoutPalette.warningTextLight, WipeoutPalette.lightWindow),
            ("warning text light on console", WipeoutPalette.warningTextLight, WipeoutPalette.lightConsole),
            ("warning text dark on window", WipeoutPalette.warningTextDark, WipeoutPalette.darkWindow),
            ("warning text dark on console", WipeoutPalette.warningTextDark, WipeoutPalette.darkConsole),
            ("success text light on window", WipeoutPalette.successTextLight, WipeoutPalette.lightWindow),
            ("success text light on console", WipeoutPalette.successTextLight, WipeoutPalette.lightConsole),
            ("success text dark on window", WipeoutPalette.successTextDark, WipeoutPalette.darkWindow),
            ("success text dark on console", WipeoutPalette.successTextDark, WipeoutPalette.darkConsole),
            ("error text light on window", WipeoutPalette.errorTextLight, WipeoutPalette.lightWindow),
            ("error text light on console", WipeoutPalette.errorTextLight, WipeoutPalette.lightConsole),
            ("error text dark on window", WipeoutPalette.errorTextDark, WipeoutPalette.darkWindow),
            ("error text dark on console", WipeoutPalette.errorTextDark, WipeoutPalette.darkConsole),
        ]

        for (name, foreground, background) in pairs {
            let ratio = WipeoutPalette.contrastRatio(foreground: foreground, background: background)
            XCTAssertGreaterThanOrEqual(
                ratio,
                4.5,
                "\(name): #\(String(format: "%06X", foreground)) on #\(String(format: "%06X", background)) is \(String(format: "%.2f", ratio)):1"
            )
        }
    }

    func testBrandOrangeStaysOnFillsAndWhiteTextOnAccentFillStaysReadable() {
        XCTAssertEqual(WipeoutPalette.accent, 0xFE5000)
        XCTAssertEqual(WipeoutPalette.accentFill, 0xC93F00)
        let whiteOnFill = WipeoutPalette.contrastRatio(foreground: 0xFFFFFF, background: WipeoutPalette.accentFill)
        XCTAssertGreaterThanOrEqual(whiteOnFill, 4.5)
    }
}
