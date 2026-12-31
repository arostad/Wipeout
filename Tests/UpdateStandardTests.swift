import XCTest
@testable import WipeoutCore

final class UpdateStandardTests: XCTestCase {
    private var suiteName = ""
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        suiteName = "wipeout.update-tests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        defaults.removePersistentDomain(forName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        super.tearDown()
    }

    func testFirstLocalDayCheckIsCountedAndLaterChecksSendCountZero() async throws {
        var requested: [URL] = []
        let today = "2026-12-31"

        let first = await UpdateVersionFetch.fetchLatest(
            skipWorker: false,
            defaults: defaults,
            today: today,
            unixMilliseconds: 1_767_200_000_000
        ) { url in
            requested.append(url)
            return "0.4.21\n"
        }
        XCTAssertEqual(first.text, "0.4.21")
        XCTAssertEqual(requested.count, 1)
        XCTAssertEqual(requested[0].host, "wipeout-update-pings.dataspike.workers.dev")
        XCTAssertEqual(query(requested[0], "t"), "1767200000000")
        XCTAssertNil(query(requested[0], "count"))
        XCTAssertEqual(UpdatePing.savedCountedDate(defaults: defaults), today)

        let second = await UpdateVersionFetch.fetchLatest(
            skipWorker: false,
            defaults: defaults,
            today: today,
            unixMilliseconds: 1_767_200_000_100
        ) { url in
            requested.append(url)
            return "0.4.21\n"
        }
        XCTAssertEqual(second.text, "0.4.21")
        XCTAssertEqual(requested.count, 2)
        XCTAssertEqual(query(requested[1], "count"), "0")
        XCTAssertEqual(UpdatePing.savedCountedDate(defaults: defaults), today)
    }

    func testFailedCountedCheckDoesNotRecordTheDate() async {
        let today = "2026-12-31"
        var requested: [URL] = []

        let result = await UpdateVersionFetch.fetchLatest(
            skipWorker: false,
            defaults: defaults,
            today: today,
            unixMilliseconds: 10
        ) { url in
            requested.append(url)
            if url.host == "wipeout-update-pings.dataspike.workers.dev" {
                throw URLError(.cannotConnectToHost)
            }
            return "0.4.22\n"
        }

        XCTAssertEqual(result.text, "0.4.22")
        XCTAssertNil(UpdatePing.savedCountedDate(defaults: defaults))
        XCTAssertEqual(requested.map(\.host), [
            "wipeout-update-pings.dataspike.workers.dev",
            "github.com",
        ])
        XCTAssertNil(query(requested[0], "count"))
        XCTAssertTrue(UpdatePing.isCountedCheck(
            savedDate: UpdatePing.savedCountedDate(defaults: defaults),
            today: today
        ))
    }

    func testLocalCalendarDayIgnoresUTCDateBoundary() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: -8 * 3600)!
        // 2026-12-31 02:30 UTC is still 2026-12-30 in UTC-8.
        let instant = Date(timeIntervalSince1970: 1_798_684_200)
        XCTAssertEqual(UpdatePing.localDateString(for: instant, calendar: calendar), "2026-12-30")
        XCTAssertTrue(UpdatePing.isCountedCheck(savedDate: "2026-12-30", today: "2026-12-31"))
        XCTAssertFalse(UpdatePing.isCountedCheck(savedDate: "2026-12-30", today: "2026-12-30"))
    }

    func testMissingOrUnreadableSavedDateIsCounted() {
        XCTAssertTrue(UpdatePing.isCountedCheck(savedDate: nil, today: "2026-12-31"))
        XCTAssertTrue(UpdatePing.isCountedCheck(savedDate: "yesterday", today: "2026-12-31"))
        XCTAssertTrue(UpdatePing.isCountedCheck(savedDate: "2026-13-01", today: "2026-12-31"))
        XCTAssertFalse(UpdatePing.isCountedCheck(savedDate: "2026-12-31", today: "2026-12-31"))
        XCTAssertTrue(UpdatePing.isCountedCheck(savedDate: "2026-12-30", today: "2026-12-31"))
    }

    func testSkipUpdatePingNeverRequestsTheWorker() async {
        var requested: [URL] = []
        let result = await UpdateVersionFetch.fetchLatest(
            skipWorker: true,
            defaults: defaults,
            today: "2026-12-31",
            unixMilliseconds: 11
        ) { url in
            requested.append(url)
            XCTAssertNotEqual(url.host, "wipeout-update-pings.dataspike.workers.dev")
            return "0.4.21\n"
        }
        XCTAssertEqual(result.text, "0.4.21")
        XCTAssertEqual(requested.map(\.host), ["github.com"])
        XCTAssertNil(UpdatePing.savedCountedDate(defaults: defaults))
    }

    func testUserAgentIsWipeout() {
        XCTAssertEqual(UpdatePing.userAgent, "Wipeout")
        XCTAssertTrue(UpdatePing.userAgent.hasPrefix("Wipeout"))
    }

    func testFreshInstallChecksForUpdatesAtLaunch() {
        XCTAssertNil(defaults.object(forKey: UpdateLaunchPreference.key))
        XCTAssertTrue(UpdateLaunchPreference.isEnabled(defaults: defaults))
    }

    func testOptedOutChoiceStaysOffAfterUpgrade() {
        defaults.set(false, forKey: UpdateLaunchPreference.key)
        UpdateLaunchPreference.applyUpgrade(defaults: defaults)
        XCTAssertFalse(UpdateLaunchPreference.isEnabled(defaults: defaults))
        XCTAssertEqual(defaults.object(forKey: UpdateLaunchPreference.key) as? Bool, false)
    }

    func testSilentUpgradeLeavesLaunchCheckSettingUnchanged() {
        defaults.set(true, forKey: UpdateLaunchPreference.key)
        UpdateLaunchPreference.applyUpgrade(defaults: defaults)
        XCTAssertTrue(UpdateLaunchPreference.isEnabled(defaults: defaults))

        defaults.set(false, forKey: UpdateLaunchPreference.key)
        UpdateLaunchPreference.applyUpgrade(defaults: defaults)
        XCTAssertFalse(UpdateLaunchPreference.isEnabled(defaults: defaults))
    }

    private func query(_ url: URL, _ name: String) -> String? {
        URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?
            .first(where: { $0.name == name })?
            .value
    }
}
