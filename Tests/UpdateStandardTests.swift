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
        let requested = UpdateURLLog()
        let today = "2026-12-31"

        let first = await UpdateVersionFetch.fetchLatest(
            skipWorker: false,
            defaults: defaults,
            today: today,
            unixMilliseconds: 1_767_200_000_000
        ) { url in
            await requested.add(url)
            return "0.4.21\n"
        }
        XCTAssertEqual(first.text, "0.4.21")
        var urls = await requested.urls
        XCTAssertEqual(urls.count, 1)
        XCTAssertEqual(urls[0].host, "wipeout-update-pings.dataspike.workers.dev")
        XCTAssertEqual(query(urls[0], "t"), "1767200000000")
        XCTAssertNil(query(urls[0], "count"))
        XCTAssertEqual(UpdatePing.savedCountedDate(defaults: defaults), today)

        let second = await UpdateVersionFetch.fetchLatest(
            skipWorker: false,
            defaults: defaults,
            today: today,
            unixMilliseconds: 1_767_200_000_100
        ) { url in
            await requested.add(url)
            return "0.4.21\n"
        }
        XCTAssertEqual(second.text, "0.4.21")
        urls = await requested.urls
        XCTAssertEqual(urls.count, 2)
        XCTAssertEqual(query(urls[1], "count"), "0")
        XCTAssertEqual(UpdatePing.savedCountedDate(defaults: defaults), today)
    }

    func testFailedCountedCheckDoesNotRecordTheDate() async {
        let today = "2026-12-31"
        let requested = UpdateURLLog()

        let result = await UpdateVersionFetch.fetchLatest(
            skipWorker: false,
            defaults: defaults,
            today: today,
            unixMilliseconds: 10
        ) { url in
            await requested.add(url)
            if url.host == "wipeout-update-pings.dataspike.workers.dev" {
                throw URLError(.cannotConnectToHost)
            }
            return "0.4.22\n"
        }

        XCTAssertEqual(result.text, "0.4.22")
        XCTAssertNil(UpdatePing.savedCountedDate(defaults: defaults))
        let urls = await requested.urls
        XCTAssertEqual(urls.map(\.host), [
            "wipeout-update-pings.dataspike.workers.dev",
            "github.com",
        ])
        XCTAssertNil(query(urls[0], "count"))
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
        let requested = UpdateURLLog()
        let result = await UpdateVersionFetch.fetchLatest(
            skipWorker: true,
            defaults: defaults,
            today: "2026-12-31",
            unixMilliseconds: 11
        ) { url in
            await requested.add(url)
            XCTAssertNotEqual(url.host, "wipeout-update-pings.dataspike.workers.dev")
            return "0.4.21\n"
        }
        XCTAssertEqual(result.text, "0.4.21")
        let urls = await requested.urls
        XCTAssertEqual(urls.map(\.host), ["github.com"])
        XCTAssertNil(UpdatePing.savedCountedDate(defaults: defaults))
    }

    func testOverlappingFirstDayChecksShareOneCountedRequest() async {
        let coalescer = UpdateCheckCoalescer()
        let log = UpdateURLLog()
        let today = "2026-12-31"

        async let first = coalescer.fetchLatest(
            skipWorker: false,
            defaults: defaults,
            today: today,
            unixMilliseconds: 20
        ) { url in
            await log.add(url)
            try await Task.sleep(nanoseconds: 80_000_000)
            return "0.4.21\n"
        }
        async let second = coalescer.fetchLatest(
            skipWorker: false,
            defaults: defaults,
            today: today,
            unixMilliseconds: 21
        ) { url in
            await log.add(url)
            return "0.4.21\n"
        }

        let results = await (first, second)
        XCTAssertEqual(results.0.text, "0.4.21")
        XCTAssertEqual(results.1.text, "0.4.21")
        let urls = await log.urls
        XCTAssertEqual(urls.count, 1)
        XCTAssertEqual(urls[0].host, "wipeout-update-pings.dataspike.workers.dev")
        XCTAssertNil(query(urls[0], "count"))
        XCTAssertEqual(UpdatePing.savedCountedDate(defaults: defaults), today)
    }

    func testUserAgentIsWipeout() {
        XCTAssertEqual(UpdatePing.userAgent, "Wipeout")
        XCTAssertTrue(UpdatePing.userAgent.hasPrefix("Wipeout"))
    }

    func testAboutPrivacyDisclaimerMatchesStandardV0176() throws {
        let ui = try String(
            contentsOf: URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .appendingPathComponent("UI.swift"),
            encoding: .utf8
        )
        let required = "Each update check sends one anonymous request to the Wipeout update server. The server counts only the country and region the request came from, which gives me a rough idea of the app’s popularity (or lack thereof). Your IP address is never stored. To avoid counting repeat checks, the server keeps a one-way scrambled code for up to one day, then deletes it. No cookies, telemetry, or lasting identifiers are used."
        let old = "Each update check sends one anonymous request to the Wipeout update server. It counts only the country and region the request came from, for a rough guesstimate of the app’s popularity (or lack thereof) for my own curiosity. Your IP address is never stored; to avoid counting repeat checks, the server keeps a one-way scrambled code for up to one day, then deletes it. No identifiers, cookies, or telemetry are used."
        XCTAssertTrue(ui.contains(required), "About privacy disclaimer must match standard v0.1.76 exactly")
        XCTAssertFalse(ui.contains(old), "About privacy disclaimer still has the old wording")
        XCTAssertFalse(ui.contains("guesstimate"), "About privacy disclaimer still uses the old guesstimate wording")
    }

    func testFreshInstallChecksForUpdatesAtLaunch() {
        XCTAssertNil(defaults.object(forKey: UpdateLaunchPreference.key))
        XCTAssertTrue(UpdateLaunchPreference.shouldCheckAtLaunch(
            defaults: defaults,
            skipUpdatePing: false
        ))
    }

    func testOptedOutChoiceStaysOffAfterUpgrade() {
        defaults.set(false, forKey: UpdateLaunchPreference.key)
        // An upgrade replaces the app bundle and relaunches. Launch reads the
        // same UserDefaults key the checkbox writes.
        XCTAssertFalse(UpdateLaunchPreference.shouldCheckAtLaunch(
            defaults: defaults,
            skipUpdatePing: false
        ))
        XCTAssertEqual(defaults.object(forKey: UpdateLaunchPreference.key) as? Bool, false)
    }

    func testSilentUpgradeLeavesLaunchCheckSettingUnchanged() {
        defaults.set(true, forKey: UpdateLaunchPreference.key)
        XCTAssertTrue(UpdateLaunchPreference.shouldCheckAtLaunch(
            defaults: defaults,
            skipUpdatePing: false
        ))

        defaults.set(false, forKey: UpdateLaunchPreference.key)
        XCTAssertFalse(UpdateLaunchPreference.shouldCheckAtLaunch(
            defaults: defaults,
            skipUpdatePing: false
        ))
    }

    private actor UpdateURLLog {
        var urls: [URL] = []
        func add(_ url: URL) { urls.append(url) }
    }

    private func query(_ url: URL, _ name: String) -> String? {
        URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?
            .first(where: { $0.name == name })?
            .value
    }
}
