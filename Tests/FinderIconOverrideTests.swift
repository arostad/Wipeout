import XCTest
@testable import WipeoutCore

final class FinderIconOverrideTests: XCTestCase {
    func testCleanupClearsOnlyWhenACustomIconExists() {
        var custom = FinderBundleState(
            path: "/Apps/Wipeout.app",
            isAppBundle: true,
            isTranslocated: false,
            volumeIsReadOnly: false,
            isWritable: true,
            hasCustomIcon: true,
            bundleIsSymlink: false,
            iconIsSymlink: false
        )
        XCTAssertEqual(FinderIconCleanupPolicy.action(state: custom), .clear)
        custom.hasCustomIcon = false
        XCTAssertEqual(FinderIconCleanupPolicy.action(state: custom), .none)
    }

    func testReadOnlyBundleSkipsCleanupWithoutRetryLoop() {
        var logs: [String] = []
        var removeCalls = 0
        let cleanup = LegacyFinderIconCleanup(
            inspect: { path in
                FinderBundleState(
                    path: path,
                    isAppBundle: true,
                    isTranslocated: false,
                    volumeIsReadOnly: true,
                    isWritable: false,
                    hasCustomIcon: true,
                    bundleIsSymlink: false,
                    iconIsSymlink: false
                )
            },
            remove: { _ in
                removeCalls += 1
                return false
            },
            log: { logs.append($0) }
        )
        let defaults = UserDefaults(suiteName: "wipeout.cleanup-readonly.\(UUID().uuidString)")!

        let first = cleanup.runOnce(bundlePath: "/Volumes/Wipeout/Wipeout.app", defaults: defaults)
        let second = cleanup.runOnce(bundlePath: "/Volumes/Wipeout/Wipeout.app", defaults: defaults)

        XCTAssertEqual(first, .skip(.readOnlyVolume))
        XCTAssertEqual(second, .none)
        XCTAssertEqual(removeCalls, 0)
        XCTAssertEqual(logs.count, 1)
        XCTAssertTrue(logs[0].contains("readOnlyVolume"))
        XCTAssertFalse(defaults.bool(forKey: LegacyFinderIconCleanup.doneKey))
    }

    func testFailedCleanupFailsQuietlyAndDoesNotMarkDone() {
        var logs: [String] = []
        let cleanup = LegacyFinderIconCleanup(
            inspect: { path in
                FinderBundleState(
                    path: path,
                    isAppBundle: true,
                    isTranslocated: false,
                    volumeIsReadOnly: false,
                    isWritable: true,
                    hasCustomIcon: true,
                    bundleIsSymlink: false,
                    iconIsSymlink: false
                )
            },
            remove: { _ in false },
            log: { logs.append($0) }
        )
        let suite = "wipeout.cleanup-fail.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        XCTAssertEqual(cleanup.runOnce(bundlePath: "/Apps/Wipeout.app", defaults: defaults), .clear)
        XCTAssertEqual(cleanup.runOnce(bundlePath: "/Apps/Wipeout.app", defaults: defaults), .none)
        XCTAssertEqual(logs.count, 1)
        XCTAssertTrue(logs[0].contains("could not clear the leftover Finder icon"))
        XCTAssertFalse(defaults.bool(forKey: LegacyFinderIconCleanup.doneKey))
    }

    func testAbsentLeftoverIsLeftAloneAndMarkedDone() {
        var removeCalls = 0
        let cleanup = LegacyFinderIconCleanup(
            inspect: { path in
                FinderBundleState(
                    path: path,
                    isAppBundle: true,
                    isTranslocated: false,
                    volumeIsReadOnly: false,
                    isWritable: true,
                    hasCustomIcon: false,
                    bundleIsSymlink: false,
                    iconIsSymlink: false
                )
            },
            remove: { _ in
                removeCalls += 1
                return true
            },
            log: { _ in }
        )
        let suite = "wipeout.cleanup-absent.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        XCTAssertEqual(cleanup.runOnce(bundlePath: "/Apps/Wipeout.app", defaults: defaults), .none)
        XCTAssertEqual(removeCalls, 0)
        XCTAssertTrue(defaults.bool(forKey: LegacyFinderIconCleanup.doneKey))
        XCTAssertEqual(cleanup.runOnce(bundlePath: "/Apps/Wipeout.app", defaults: defaults), .none)
        XCTAssertEqual(removeCalls, 0)
    }

    func testTranslocatedBundleSkipsCleanup() {
        let state = FinderBundleState(
            path: "/private/var/folders/xx/AppTranslocation/ABC/d/Wipeout.app",
            isAppBundle: true,
            isTranslocated: true,
            volumeIsReadOnly: false,
            isWritable: true,
            hasCustomIcon: true,
            bundleIsSymlink: false,
            iconIsSymlink: false
        )
        XCTAssertEqual(FinderIconCleanupPolicy.action(state: state), .skip(.translocated))
    }

    func testSymlinkBundleOrIconSkipsCleanup() {
        var state = FinderBundleState(
            path: "/Apps/Wipeout.app",
            isAppBundle: true,
            isTranslocated: false,
            volumeIsReadOnly: false,
            isWritable: true,
            hasCustomIcon: true,
            bundleIsSymlink: true,
            iconIsSymlink: false
        )
        XCTAssertEqual(FinderIconCleanupPolicy.action(state: state), .skip(.symlink))
        state.bundleIsSymlink = false
        state.iconIsSymlink = true
        XCTAssertEqual(FinderIconCleanupPolicy.action(state: state), .skip(.symlink))
    }

    func testInspectorSeesCustomIconFileAndWritableBundle() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("wipeout-finder-icon-\(UUID().uuidString)", isDirectory: true)
        let bundle = root.appendingPathComponent("Wipeout.app", isDirectory: true)
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        var state = FinderBundleInspector.inspect(bundle)
        XCTAssertTrue(state.isAppBundle)
        XCTAssertTrue(state.isWritable)
        XCTAssertFalse(state.hasCustomIcon)
        XCTAssertFalse(state.isTranslocated)

        let icon = bundle.appendingPathComponent(FinderBundleInspector.customIconFileName)
        XCTAssertTrue(FileManager.default.createFile(atPath: icon.path, contents: Data()))
        state = FinderBundleInspector.inspect(bundle)
        XCTAssertTrue(state.hasCustomIcon)
    }
}
