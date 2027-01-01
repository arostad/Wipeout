import XCTest

final class SettingsWindowTests: XCTestCase {
    private func uiSource() throws -> String {
        try String(
            contentsOf: URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .appendingPathComponent("UI.swift"),
            encoding: .utf8
        )
    }

    func testSettingsSceneHostsTheAppIconChoice() throws {
        let ui = try uiSource()
        XCTAssertTrue(ui.contains("Settings {\n            ThemedRoot {\n                SettingsView()"), "Wipeout must use the SwiftUI Settings scene")
        XCTAssertTrue(ui.contains("private struct SettingsView: View"), "Settings window view is missing")
        XCTAssertTrue(ui.contains("Text(\"Appearance\")"), "Settings must offer the Appearance picker")
        XCTAssertTrue(ui.contains("AppearanceChoice.allCases"), "Appearance must list Dark, Light, and Auto")
        XCTAssertTrue(ui.contains("Text(\"App icon\")"), "Settings must keep the App icon choice")
        XCTAssertTrue(
            ui.contains("Notifications always use your system icon style."),
            "Settings must say notifications follow the system icon style"
        )
        XCTAssertTrue(ui.contains("AppIconChoice.allCases"), "Settings must offer Auto, Light, and Dark")
        XCTAssertTrue(ui.contains("AppIconPreference.migrateIfNeeded"), "Launch must migrate the saved App icon choice")
        XCTAssertTrue(
            ui.contains("@AppStorage(AppIconPreference.key)"),
            "App icon choice must keep the saved appIconChoice value"
        )
    }

    func testAboutNoLongerHostsTheAppIconChoice() throws {
        let ui = try uiSource()
        guard let aboutStart = ui.range(of: "private struct AboutView: View"),
              let settingsStart = ui.range(of: "private struct SettingsView: View") else {
            return XCTFail("AboutView and SettingsView must both exist")
        }
        XCTAssertLessThan(aboutStart.lowerBound, settingsStart.lowerBound)
        let about = String(ui[aboutStart.lowerBound..<settingsStart.lowerBound])
        XCTAssertFalse(about.contains("App icon"), "About must not keep the App icon picker")
        XCTAssertFalse(about.contains("appIconChoice"), "About must not bind the App icon choice")
        XCTAssertTrue(
            about.contains("Check for updates at launch (recommended)"),
            "About must keep the launch-update checkbox"
        )
        XCTAssertTrue(
            about.contains("Each update check sends one anonymous request to the Wipeout update server."),
            "About must keep the privacy disclaimer"
        )
        XCTAssertTrue(about.contains("App created by "), "About must keep the credit line")
    }

    func testToolbarPlacesSettingsWhereAboutWasAndTightensTheSharedGap() throws {
        let ui = try uiSource()
        XCTAssertTrue(ui.contains("ToolbarIconLabel(title: \"About\", systemImage: \"info.circle\")"))
        XCTAssertTrue(ui.contains("ToolbarIconLabel(title: \"Settings\", systemImage: \"gearshape\")"))
        XCTAssertTrue(ui.contains("static let iconTextSpacing: CGFloat = 3"))
        XCTAssertTrue(ui.contains("aboutToolbarButton\n        settingsToolbarButton"))
        XCTAssertTrue(ui.contains("SettingsLink {"), "macOS 14+ toolbar Settings must use SettingsLink")
        XCTAssertTrue(ui.contains("SettingsWindow.open()"))
        XCTAssertTrue(ui.contains("showSettingsWindow:"))
        XCTAssertTrue(ui.contains(".fixedSize()"), "Settings must hug its content instead of stretching wide")
    }

    func testBuildVersionIs0425() throws {
        let build = try String(
            contentsOf: URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .appendingPathComponent("build.sh"),
            encoding: .utf8
        )
        XCTAssertTrue(build.contains("VERSION=\"0.4.25\""), "This change ships as 0.4.25")
    }

    func testAutoRestoresTheSystemDockIconAndOverridesUseTheAppleGrid() throws {
        let ui = try uiSource()
        XCTAssertTrue(ui.contains("if AppIconPreference.usesSystemDockIcon(choice: choice, supportsLayeredIcon: layered)"))
        XCTAssertTrue(ui.contains("NSApp.applicationIconImage = nil"))
        XCTAssertTrue(ui.contains("AppIconPreference.systemAppearanceIsDark()"))
        XCTAssertTrue(ui.contains("AppIconImages.dock(for: variant)"))
        XCTAssertTrue(ui.contains("AppIcon-light-dock"))
        XCTAssertTrue(ui.contains("AppIcon-dark-dock"))
        XCTAssertFalse(
            ui.contains("AppIconImages.squircle(for: variant)"),
            "Dock overrides must use the Apple-grid plate, not the full-bleed squircle"
        )
        XCTAssertFalse(ui.contains("setIcon"), "The App icon setting must never write a Finder custom icon")
        XCTAssertFalse(ui.contains("FinderIconApplier"), "The App icon setting must not apply a Finder override")
        XCTAssertTrue(ui.contains("leftoverCleanup.runOnce"), "Launch must run the one-time leftover Finder icon cleanup")
        let build = try String(
            contentsOf: URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .appendingPathComponent("build.sh"),
            encoding: .utf8
        )
        XCTAssertTrue(build.contains("AppIcon-light-dock"))
        XCTAssertTrue(build.contains("AppIcon-dark-dock"))
    }
}
