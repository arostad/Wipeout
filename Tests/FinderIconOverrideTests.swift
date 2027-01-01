import XCTest
@testable import WipeoutCore

private final class FakeFinderWriter: FinderIconWriting {
    var succeed = true
    private(set) var calls: [(AppIconVariant?, String)] = []

    func setCustomIcon(_ variant: AppIconVariant?, bundlePath: String) -> Bool {
        calls.append((variant, bundlePath))
        return succeed
    }
}

final class FinderIconOverrideTests: XCTestCase {
    func testFailedFinderWriteStillAppliesDockAndLogsOnce() {
        let writer = FakeFinderWriter()
        writer.succeed = false
        var logs: [String] = []
        let applier = FinderIconApplier(
            writer: writer,
            inspect: { path in
                FinderBundleState(
                    path: path,
                    isAppBundle: true,
                    isTranslocated: false,
                    volumeIsReadOnly: false,
                    isWritable: true,
                    hasCustomIcon: false
                )
            },
            log: { logs.append($0) }
        )

        // Dock application is independent of the Finder write. The controller
        // sets the Dock image before asking Finder to change.
        let dockVariant = AppIconPreference.resolvedVariant(choice: .orange, systemIsDark: true)
        XCTAssertEqual(dockVariant, .light)

        let first = applier.apply(choice: .orange, variant: dockVariant, bundlePath: "/Apps/Wipeout.app")
        XCTAssertEqual(writer.calls.count, 1)

        // A later appearance change may try again, but one apply never loops.
        let second = applier.apply(choice: .orange, variant: dockVariant, bundlePath: "/Apps/Wipeout.app")

        XCTAssertEqual(first, .apply(.light))
        XCTAssertEqual(second, .apply(.light))
        XCTAssertEqual(writer.calls.count, 2)
        XCTAssertEqual(writer.calls.map(\.0), [.light, .light])
        XCTAssertEqual(logs.count, 1)
        XCTAssertTrue(logs[0].contains("could not set the Finder icon"))
        XCTAssertTrue(logs[0].contains("Dock icon still follows"))
    }

    func testReadOnlyBundleSkipsFinderWriteWithoutRetryLoop() {
        let writer = FakeFinderWriter()
        var logs: [String] = []
        let applier = FinderIconApplier(
            writer: writer,
            inspect: { path in
                FinderBundleState(
                    path: path,
                    isAppBundle: true,
                    isTranslocated: false,
                    volumeIsReadOnly: true,
                    isWritable: false,
                    hasCustomIcon: false
                )
            },
            log: { logs.append($0) }
        )

        let dockVariant = AppIconPreference.resolvedVariant(choice: .black, systemIsDark: false)
        XCTAssertEqual(dockVariant, .dark)

        let first = applier.apply(choice: .black, variant: .dark, bundlePath: "/Volumes/Wipeout/Wipeout.app")
        let second = applier.apply(choice: .black, variant: .dark, bundlePath: "/Volumes/Wipeout/Wipeout.app")

        XCTAssertEqual(first, .skip(.readOnlyVolume))
        XCTAssertEqual(second, .skip(.readOnlyVolume))
        XCTAssertTrue(writer.calls.isEmpty)
        XCTAssertEqual(logs.count, 1)
        XCTAssertTrue(logs[0].contains("readOnlyVolume"))
    }

    func testTranslocatedBundleSkipsFinderWrite() {
        let state = FinderBundleState(
            path: "/private/var/folders/xx/AppTranslocation/ABC/d/Wipeout.app",
            isAppBundle: true,
            isTranslocated: true,
            volumeIsReadOnly: false,
            isWritable: true,
            hasCustomIcon: false
        )
        XCTAssertEqual(
            FinderIconPolicy.action(choice: .orange, variant: .light, state: state),
            .skip(.translocated)
        )
    }

    func testAutomaticAlwaysClearsTheFinderCustomIcon() {
        var custom = FinderBundleState(
            path: "/Apps/Wipeout.app",
            isAppBundle: true,
            isTranslocated: false,
            volumeIsReadOnly: false,
            isWritable: true,
            hasCustomIcon: true
        )
        XCTAssertEqual(
            FinderIconPolicy.action(choice: .automatic, variant: .light, state: custom),
            .clear
        )
        custom.hasCustomIcon = false
        XCTAssertEqual(
            FinderIconPolicy.action(choice: .automatic, variant: .dark, state: custom),
            .clear
        )
    }

    func testUpdateReplaceReappliesForcedChoiceAndAutomaticWritesNothing() {
        let writer = FakeFinderWriter()
        var hasCustomIcon = true
        let bundle = "/Apps/Wipeout.app"
        let applier = FinderIconApplier(
            writer: writer,
            inspect: { path in
                FinderBundleState(
                    path: path,
                    isAppBundle: true,
                    isTranslocated: false,
                    volumeIsReadOnly: false,
                    isWritable: true,
                    hasCustomIcon: hasCustomIcon
                )
            },
            log: { _ in }
        )

        // An update replaces the bundle, which drops the Finder custom icon.
        hasCustomIcon = false
        let relaunchOrange = applier.apply(choice: .orange, variant: .light, bundlePath: bundle)
        XCTAssertEqual(relaunchOrange, .apply(.light))
        XCTAssertEqual(writer.calls.count, 1)
        XCTAssertEqual(writer.calls[0].0, .light)

        hasCustomIcon = false
        let relaunchBlack = applier.apply(choice: .black, variant: .dark, bundlePath: bundle)
        XCTAssertEqual(relaunchBlack, .apply(.dark))
        XCTAssertEqual(writer.calls.count, 2)
        XCTAssertEqual(writer.calls[1].0, .dark)

        hasCustomIcon = false
        let relaunchAutomatic = applier.apply(choice: .automatic, variant: .light, bundlePath: bundle)
        XCTAssertEqual(relaunchAutomatic, .clear)
        XCTAssertEqual(writer.calls.count, 3)
        XCTAssertNil(writer.calls[2].0)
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
