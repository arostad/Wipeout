import XCTest
@testable import WipeoutCore

final class AppearancePreferenceTests: XCTestCase {
    private var suiteName = ""
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        suiteName = "wipeout.appearance-tests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        defaults.removePersistentDomain(forName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        super.tearDown()
    }

    func testFreshInstallDefaultsToDark() {
        XCTAssertNil(defaults.object(forKey: AppearancePreference.key))
        XCTAssertEqual(AppearancePreference.choice(from: defaults), .dark)
        XCTAssertEqual(AppearancePreference.defaultChoice, .dark)
    }

    func testUnknownStoredValueFallsBackToDark() {
        defaults.set("sepia", forKey: AppearancePreference.key)
        XCTAssertEqual(AppearancePreference.choice(from: defaults), .dark)
    }

    func testSavedChoiceSurvivesRelaunch() {
        AppearancePreference.save(.light, to: defaults)
        XCTAssertEqual(AppearancePreference.choice(from: defaults), .light)
        AppearancePreference.save(.auto, to: defaults)
        XCTAssertEqual(AppearancePreference.choice(from: defaults), .auto)
        AppearancePreference.save(.dark, to: defaults)
        XCTAssertEqual(AppearancePreference.choice(from: defaults), .dark)
    }

    func testPickerTitlesMatchTheStandardOrder() {
        XCTAssertEqual(AppearanceChoice.allCases.map(\.title), ["Dark", "Light", "Auto"])
        XCTAssertEqual(AppearanceChoice.allCases.map(\.rawValue), ["dark", "light", "auto"])
    }
}
