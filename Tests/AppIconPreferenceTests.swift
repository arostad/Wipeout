import XCTest
@testable import WipeoutCore

final class AppIconPreferenceTests: XCTestCase {
    private var suiteName = ""
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        suiteName = "wipeout.app-icon-tests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        defaults.removePersistentDomain(forName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        super.tearDown()
    }

    func testFreshInstallDefaultsToAuto() {
        XCTAssertNil(defaults.object(forKey: AppIconPreference.key))
        XCTAssertEqual(AppIconPreference.choice(from: defaults), .auto)
    }

    func testUnknownStoredValueFallsBackToAuto() {
        defaults.set("sepia", forKey: AppIconPreference.key)
        XCTAssertEqual(AppIconPreference.choice(from: defaults), .auto)
        XCTAssertEqual(defaults.string(forKey: AppIconPreference.key), "auto")
    }

    func testLegacySavedValuesMigrateToAutoLightAndDark() {
        defaults.set("automatic", forKey: AppIconPreference.key)
        XCTAssertEqual(AppIconPreference.choice(from: defaults), .auto)
        XCTAssertEqual(defaults.string(forKey: AppIconPreference.key), "auto")

        defaults.set("orange", forKey: AppIconPreference.key)
        XCTAssertEqual(AppIconPreference.choice(from: defaults), .light)
        XCTAssertEqual(defaults.string(forKey: AppIconPreference.key), "light")

        defaults.set("black", forKey: AppIconPreference.key)
        XCTAssertEqual(AppIconPreference.choice(from: defaults), .dark)
        XCTAssertEqual(defaults.string(forKey: AppIconPreference.key), "dark")
    }

    func testSavedChoiceSurvivesRelaunch() {
        AppIconPreference.save(.dark, to: defaults)
        XCTAssertEqual(AppIconPreference.choice(from: defaults), .dark)
        AppIconPreference.save(.light, to: defaults)
        XCTAssertEqual(AppIconPreference.choice(from: defaults), .light)
        AppIconPreference.save(.auto, to: defaults)
        XCTAssertEqual(AppIconPreference.choice(from: defaults), .auto)
    }

    func testAutoFollowsSystemAppearance() {
        XCTAssertEqual(
            AppIconPreference.resolvedVariant(choice: .auto, systemIsDark: false),
            .light
        )
        XCTAssertEqual(
            AppIconPreference.resolvedVariant(choice: .auto, systemIsDark: true),
            .dark
        )
    }

    func testLightAndDarkIgnoreSystemAppearance() {
        XCTAssertEqual(
            AppIconPreference.resolvedVariant(choice: .light, systemIsDark: true),
            .light
        )
        XCTAssertEqual(
            AppIconPreference.resolvedVariant(choice: .light, systemIsDark: false),
            .light
        )
        XCTAssertEqual(
            AppIconPreference.resolvedVariant(choice: .dark, systemIsDark: false),
            .dark
        )
        XCTAssertEqual(
            AppIconPreference.resolvedVariant(choice: .dark, systemIsDark: true),
            .dark
        )
    }

    func testInAppIconIsAlwaysOrange() {
        XCTAssertEqual(AppIconPreference.inAppVariant, .light)
    }

    func testAutoUsesTheSystemDockIconOnlyWhenLayeredIconsExist() {
        XCTAssertTrue(
            AppIconPreference.usesSystemDockIcon(
                choice: .auto,
                supportsLayeredIcon: true
            )
        )
        XCTAssertFalse(
            AppIconPreference.usesSystemDockIcon(
                choice: .auto,
                supportsLayeredIcon: false
            )
        )
        XCTAssertFalse(
            AppIconPreference.usesSystemDockIcon(
                choice: .light,
                supportsLayeredIcon: true
            )
        )
        XCTAssertFalse(
            AppIconPreference.usesSystemDockIcon(
                choice: .dark,
                supportsLayeredIcon: false
            )
        )
        XCTAssertTrue(
            AppIconPreference.usesSystemLayeredDockIcon(
                choice: .auto,
                supportsLayeredIcon: true
            )
        )
        XCTAssertFalse(
            AppIconPreference.usesSystemLayeredDockIcon(
                choice: .auto,
                supportsLayeredIcon: false
            )
        )
    }

    func testChoiceTitlesMatchTheSettingsPicker() {
        XCTAssertEqual(AppIconChoice.auto.title, "Auto")
        XCTAssertEqual(AppIconChoice.light.title, "Light")
        XCTAssertEqual(AppIconChoice.dark.title, "Dark")
        XCTAssertEqual(AppIconChoice.allCases.map(\.rawValue), ["auto", "light", "dark"])
        XCTAssertEqual(AppIconChoice.allCases.map(\.title), ["Auto", "Light", "Dark"])
    }
}
