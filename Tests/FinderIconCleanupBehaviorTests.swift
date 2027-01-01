import AppKit
import XCTest
@testable import WipeoutCore

final class FinderIconCleanupBehaviorTests: XCTestCase {
    func testAutomaticCleanupRemovesARealCustomIconAndIsANoOpWhenNoneExists() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("wipeout-finder-cleanup-\(UUID().uuidString)", isDirectory: true)
        let bundle = root.appendingPathComponent("Wipeout.app", isDirectory: true)
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        defer {
            _ = NSWorkspace.shared.setIcon(nil, forFile: bundle.path, options: [])
            try? FileManager.default.removeItem(at: root)
        }

        XCTAssertFalse(FinderBundleInspector.hasCustomIcon(bundle))

        let writer = WorkspaceFinderIconWriter { _ in Self.solidIcon() }
        let applier = FinderIconApplier(writer: writer) { _ in }

        let idle = applier.apply(choice: .automatic, variant: .light, bundlePath: bundle.path)
        XCTAssertEqual(idle, .none)
        XCTAssertFalse(FinderBundleInspector.hasCustomIcon(bundle))
        XCTAssertFalse(iconFileExists(bundle))
        XCTAssertFalse(FinderBundleInspector.finderInfoHasCustomIcon(bundle.path))

        XCTAssertTrue(
            NSWorkspace.shared.setIcon(Self.solidIcon(), forFile: bundle.path, options: []),
            "NSWorkspace.setIcon must install a real custom icon"
        )
        XCTAssertTrue(iconFileExists(bundle), "setIcon must write Icon\\r")
        XCTAssertTrue(
            FinderBundleInspector.finderInfoHasCustomIcon(bundle.path),
            "setIcon must set the FinderInfo custom-icon flag"
        )
        XCTAssertTrue(FinderBundleInspector.hasCustomIcon(bundle))

        let cleared = applier.apply(choice: .automatic, variant: .dark, bundlePath: bundle.path)
        XCTAssertEqual(cleared, .clear)
        XCTAssertFalse(iconFileExists(bundle), "cleanup must remove Icon\\r")
        XCTAssertFalse(
            FinderBundleInspector.finderInfoHasCustomIcon(bundle.path),
            "cleanup must clear the FinderInfo custom-icon flag"
        )
        XCTAssertFalse(FinderBundleInspector.hasCustomIcon(bundle))

        let again = applier.apply(choice: .automatic, variant: .light, bundlePath: bundle.path)
        XCTAssertEqual(again, .none)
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
