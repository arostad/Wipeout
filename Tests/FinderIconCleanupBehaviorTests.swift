import AppKit
import XCTest
@testable import WipeoutCore

final class FinderIconCleanupBehaviorTests: XCTestCase {
    func testAppIconSettingNeverWritesAFinderIcon() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("wipeout-no-finder-write-\(UUID().uuidString)", isDirectory: true)
        let bundle = root.appendingPathComponent("Wipeout.app", isDirectory: true)
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let suite = "wipeout.no-finder-write.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        AppIconPreference.save(.orange, to: defaults)
        AppIconPreference.save(.black, to: defaults)
        AppIconPreference.save(.automatic, to: defaults)

        let cleanup = LegacyFinderIconCleanup { _ in }
        XCTAssertEqual(cleanup.runOnce(bundlePath: bundle.path, defaults: defaults), .none)
        XCTAssertFalse(iconFileExists(bundle))
        XCTAssertFalse(FinderBundleInspector.finderInfoHasCustomIcon(bundle.path))
        XCTAssertFalse(FinderBundleInspector.hasCustomIcon(bundle))
    }

    func testLeftoverCustomIconIsClearedOnceWhenPresentAndLeftAloneWhenAbsent() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("wipeout-finder-cleanup-\(UUID().uuidString)", isDirectory: true)
        let bundle = root.appendingPathComponent("Wipeout.app", isDirectory: true)
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        defer {
            _ = FinderBundleInspector.removeCustomIcon(bundle)
            try? FileManager.default.removeItem(at: root)
        }

        let suite = "wipeout.finder-cleanup.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let cleanup = LegacyFinderIconCleanup { _ in }

        XCTAssertFalse(FinderBundleInspector.hasCustomIcon(bundle))
        XCTAssertEqual(cleanup.runOnce(bundlePath: bundle.path, defaults: defaults), .none)
        XCTAssertFalse(iconFileExists(bundle))
        XCTAssertFalse(FinderBundleInspector.finderInfoHasCustomIcon(bundle.path))

        let again = LegacyFinderIconCleanup { _ in }
        XCTAssertEqual(again.runOnce(bundlePath: bundle.path, defaults: defaults), .none)

        XCTAssertTrue(
            NSWorkspace.shared.setIcon(Self.solidIcon(), forFile: bundle.path, options: []),
            "The test fixture must install a real 0.4.24-style custom icon"
        )
        XCTAssertTrue(iconFileExists(bundle), "setIcon must write Icon\\r")
        XCTAssertTrue(
            FinderBundleInspector.finderInfoHasCustomIcon(bundle.path),
            "setIcon must set the FinderInfo custom-icon flag"
        )

        defaults.set(false, forKey: LegacyFinderIconCleanup.doneKey)
        let present = LegacyFinderIconCleanup { _ in }
        XCTAssertEqual(present.runOnce(bundlePath: bundle.path, defaults: defaults), .clear)
        XCTAssertFalse(iconFileExists(bundle), "cleanup must remove Icon\\r")
        XCTAssertFalse(
            FinderBundleInspector.finderInfoHasCustomIcon(bundle.path),
            "cleanup must clear the FinderInfo custom-icon flag"
        )
        XCTAssertFalse(FinderBundleInspector.hasCustomIcon(bundle))
        XCTAssertTrue(defaults.bool(forKey: LegacyFinderIconCleanup.doneKey))

        XCTAssertEqual(present.runOnce(bundlePath: bundle.path, defaults: defaults), .none)
        let third = LegacyFinderIconCleanup { _ in }
        XCTAssertEqual(third.runOnce(bundlePath: bundle.path, defaults: defaults), .none)
        XCTAssertFalse(iconFileExists(bundle))
        XCTAssertFalse(FinderBundleInspector.finderInfoHasCustomIcon(bundle.path))
    }

    private func iconFileExists(_ bundle: URL) -> Bool {
        FileManager.default.fileExists(
            atPath: bundle.appendingPathComponent(FinderBundleInspector.customIconFileName).path
        )
    }

    private static func solidIcon() -> NSImage {
        let image = NSImage(size: NSSize(width: 32, height: 32))
        image.lockFocus()
        NSColor.orange.setFill()
        NSBezierPath(rect: NSRect(x: 0, y: 0, width: 32, height: 32)).fill()
        image.unlockFocus()
        return image
    }
}
