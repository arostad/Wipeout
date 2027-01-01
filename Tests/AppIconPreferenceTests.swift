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

    func testFreshInstallDefaultsToAutomatic() {
        XCTAssertNil(defaults.object(forKey: AppIconPreference.key))
        XCTAssertEqual(AppIconPreference.choice(from: defaults), .automatic)
    }

    func testUnknownStoredValueFallsBackToAutomatic() {
        defaults.set("sepia", forKey: AppIconPreference.key)
        XCTAssertEqual(AppIconPreference.choice(from: defaults), .automatic)
    }

    func testSavedChoiceSurvivesRelaunch() {
        AppIconPreference.save(.black, to: defaults)
        XCTAssertEqual(AppIconPreference.choice(from: defaults), .black)
        AppIconPreference.save(.orange, to: defaults)
        XCTAssertEqual(AppIconPreference.choice(from: defaults), .orange)
        AppIconPreference.save(.automatic, to: defaults)
        XCTAssertEqual(AppIconPreference.choice(from: defaults), .automatic)
    }

    func testAutomaticFollowsSystemAppearance() {
        XCTAssertEqual(
            AppIconPreference.resolvedVariant(choice: .automatic, systemIsDark: false),
            .light
        )
        XCTAssertEqual(
            AppIconPreference.resolvedVariant(choice: .automatic, systemIsDark: true),
            .dark
        )
    }

    func testOrangeAndBlackIgnoreSystemAppearance() {
        XCTAssertEqual(
            AppIconPreference.resolvedVariant(choice: .orange, systemIsDark: true),
            .light
        )
        XCTAssertEqual(
            AppIconPreference.resolvedVariant(choice: .orange, systemIsDark: false),
            .light
        )
        XCTAssertEqual(
            AppIconPreference.resolvedVariant(choice: .black, systemIsDark: false),
            .dark
        )
        XCTAssertEqual(
            AppIconPreference.resolvedVariant(choice: .black, systemIsDark: true),
            .dark
        )
    }

    func testInAppIconIsAlwaysOrange() {
        XCTAssertEqual(AppIconPreference.inAppVariant, .light)
    }

    func testFinderOverrideOnlyForForcedChoices() {
        XCTAssertFalse(AppIconPreference.appliesFinderOverride(.automatic))
        XCTAssertTrue(AppIconPreference.appliesFinderOverride(.orange))
        XCTAssertTrue(AppIconPreference.appliesFinderOverride(.black))
    }

    func testAutomaticUsesTheSystemDockIconOnlyWhenLayeredIconsExist() {
        XCTAssertTrue(
            AppIconPreference.usesSystemDockIcon(
                choice: .automatic,
                supportsLayeredIcon: true
            )
        )
        XCTAssertFalse(
            AppIconPreference.usesSystemDockIcon(
                choice: .automatic,
                supportsLayeredIcon: false
            )
        )
        XCTAssertFalse(
            AppIconPreference.usesSystemDockIcon(
                choice: .orange,
                supportsLayeredIcon: true
            )
        )
        XCTAssertFalse(
            AppIconPreference.usesSystemDockIcon(
                choice: .black,
                supportsLayeredIcon: false
            )
        )
        XCTAssertTrue(
            AppIconPreference.usesSystemLayeredDockIcon(
                choice: .automatic,
                supportsLayeredIcon: true
            )
        )
        XCTAssertFalse(
            AppIconPreference.usesSystemLayeredDockIcon(
                choice: .automatic,
                supportsLayeredIcon: false
            )
        )
    }

    func testChoiceTitlesMatchTheSettingsPicker() {
        XCTAssertEqual(AppIconChoice.automatic.title, "Automatic")
        XCTAssertEqual(AppIconChoice.orange.title, "Orange")
        XCTAssertEqual(AppIconChoice.black.title, "Black")
        XCTAssertEqual(AppIconChoice.allCases.map(\.rawValue), ["automatic", "orange", "black"])
    }
}
