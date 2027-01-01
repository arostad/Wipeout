import Darwin
import XCTest
@testable import WipeoutCore

final class AppBundleRenameTests: XCTestCase {
    private var tempRoot: URL!

    override func setUpWithError() throws {
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("wipeout-rename-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempRoot {
            try? FileManager.default.setAttributes(
                [.posixPermissions: 0o755],
                ofItemAtPath: tempRoot.path
            )
            try? FileManager.default.removeItem(at: tempRoot)
        }
    }

    func testLegacy0421FindsWipeoutAppInsideUnpackedZip() throws {
        let unpacked = try unpackFixtureZip(bundleName: "Wipeout.app")
        let found = try AppBundleRename.findPackedAppLegacy0421(in: unpacked)
        XCTAssertEqual(found.lastPathComponent, "Wipeout.app")
        XCTAssertTrue(FileManager.default.fileExists(atPath: found.appendingPathComponent("Contents/MacOS/wipeout").path))
    }

    func testLegacy0421StillFindsLowercaseBundle() throws {
        let unpacked = try unpackFixtureZip(bundleName: "wipeout.app")
        let found = try AppBundleRename.findPackedAppLegacy0421(in: unpacked)
        XCTAssertEqual(found.lastPathComponent.lowercased(), "wipeout.app")
    }

    func testNewLookupAcceptsEitherCaseAndPrefersWipeoutApp() throws {
        let mixed = tempRoot.appendingPathComponent("mixed", isDirectory: true)
        try FileManager.default.createDirectory(at: mixed, withIntermediateDirectories: true)
        try makeBundle(named: "wipeout.app", in: mixed)
        if volumeIsCaseSensitive(mixed) {
            try makeBundle(named: "Wipeout.app", in: mixed)
            let found = try AppBundleRename.findPackedApp(in: mixed)
            XCTAssertEqual(found.lastPathComponent, "Wipeout.app")
        } else {
            let found = try AppBundleRename.findPackedApp(in: mixed)
            XCTAssertEqual(found.lastPathComponent.lowercased(), "wipeout.app")
        }

        let capitalOnly = try unpackFixtureZip(bundleName: "Wipeout.app")
        let foundCapital = try AppBundleRename.findPackedApp(in: capitalOnly)
        XCTAssertEqual(foundCapital.lastPathComponent, "Wipeout.app")
    }

    func testOlderUpdaterExactWipeoutAppLookupAcceptsPublishedBundleName() throws {
        let unpacked = try unpackFixtureZip(bundleName: "Wipeout.app")
        XCTAssertTrue(AppBundleRename.legacyExactWipeoutAppExists(in: unpacked))
    }

    func testRenameLowercaseBundleOnThisVolume() throws {
        let apps = tempRoot.appendingPathComponent("Applications", isDirectory: true)
        try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)
        let lowercase = try makeBundle(named: "wipeout.app", in: apps)
        var logs: [String] = []
        let outcome = AppBundleRename.renameLowercaseBundleIfNeeded(at: lowercase) { logs.append($0) }
        guard case .renamed(let renamed) = outcome else {
            return XCTFail("expected rename, got \(outcome) logs=\(logs)")
        }
        XCTAssertEqual(renamed.lastPathComponent, "Wipeout.app")
        XCTAssertTrue(FileManager.default.fileExists(atPath: renamed.appendingPathComponent("Contents/MacOS/wipeout").path))
        let names = try FileManager.default.contentsOfDirectory(atPath: apps.path)
            .filter { $0.lowercased() == "wipeout.app" }
        XCTAssertEqual(names, ["Wipeout.app"])
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: apps.path)
            .filter { $0.hasPrefix(".Wipeout-rename-") }
        XCTAssertTrue(leftovers.isEmpty)
    }

    func testAtomicRenameLeavesNoTemporaryBundle() throws {
        let apps = tempRoot.appendingPathComponent("Atomic", isDirectory: true)
        try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)
        let lowercase = try makeBundle(named: "wipeout.app", in: apps)
        let outcome = AppBundleRename.renameLowercaseBundleIfNeeded(at: lowercase)
        guard case .renamed(let renamed) = outcome else {
            return XCTFail("expected atomic rename, got \(outcome)")
        }
        XCTAssertEqual(renamed.lastPathComponent, "Wipeout.app")
        let names = try FileManager.default.contentsOfDirectory(atPath: apps.path)
        XCTAssertEqual(names.filter { $0.lowercased() == "wipeout.app" }, ["Wipeout.app"])
        XCTAssertTrue(names.filter { $0.hasPrefix(".Wipeout-rename-") }.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: renamed.appendingPathComponent("Contents/MacOS/wipeout").path))
    }

    func testSweepRestoresLeftoverWhenNoAppExists() throws {
        let apps = tempRoot.appendingPathComponent("SweepRestore", isDirectory: true)
        try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)
        let leftover = try makeBundle(named: ".Wipeout-rename-\(UUID().uuidString).app", in: apps)
        var logs: [String] = []
        AppBundleRename.sweepRenameLeftovers(beside: leftover) { logs.append($0) }
        let names = try FileManager.default.contentsOfDirectory(atPath: apps.path)
        XCTAssertEqual(names.filter { $0.lowercased() == "wipeout.app" }, ["Wipeout.app"])
        XCTAssertTrue(names.filter { $0.hasPrefix(".Wipeout-rename-") }.isEmpty)
        XCTAssertTrue(
            FileManager.default.fileExists(
                atPath: apps.appendingPathComponent("Wipeout.app/Contents/MacOS/wipeout").path
            )
        )
        XCTAssertFalse(logs.isEmpty)
    }

    func testSweepRemovesOurLeftoverWhenAppAlreadyExists() throws {
        let apps = tempRoot.appendingPathComponent("SweepRemove", isDirectory: true)
        try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)
        let canonical = try makeBundle(named: "Wipeout.app", in: apps)
        try "keep".write(
            to: canonical.appendingPathComponent("marker.txt"),
            atomically: true,
            encoding: .utf8
        )
        let leftover = try makeBundle(named: ".Wipeout-rename-\(UUID().uuidString).app", in: apps)
        var logs: [String] = []
        AppBundleRename.sweepRenameLeftovers(beside: canonical) { logs.append($0) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: leftover.path))
        XCTAssertEqual(
            try String(contentsOf: canonical.appendingPathComponent("marker.txt"), encoding: .utf8),
            "keep"
        )
        XCTAssertFalse(logs.isEmpty)
    }

    func testSweepLeavesUnrelatedLeftoverAlone() throws {
        let apps = tempRoot.appendingPathComponent("SweepKeep", isDirectory: true)
        try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)
        let canonical = try makeBundle(named: "Wipeout.app", in: apps)
        let unrelated = apps.appendingPathComponent(".Wipeout-rename-not-ours.app", isDirectory: true)
        try FileManager.default.createDirectory(at: unrelated, withIntermediateDirectories: true)
        AppBundleRename.sweepRenameLeftovers(beside: canonical)
        XCTAssertTrue(FileManager.default.fileExists(atPath: unrelated.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: canonical.path))
    }

    func testAlreadyCanonicalBundleIsLeftAlone() throws {
        let bundle = try makeBundle(named: "Wipeout.app", in: tempRoot)
        let outcome = AppBundleRename.renameLowercaseBundleIfNeeded(at: bundle)
        XCTAssertEqual(outcome, .unchanged)
        XCTAssertTrue(FileManager.default.fileExists(atPath: bundle.path))
    }

    func testTranslocatedBundleIsLeftAlone() throws {
        let translocated = tempRoot
            .appendingPathComponent("AppTranslocation", isDirectory: true)
            .appendingPathComponent("session", isDirectory: true)
        try FileManager.default.createDirectory(at: translocated, withIntermediateDirectories: true)
        let lowercase = try makeBundle(named: "wipeout.app", in: translocated)
        var logs: [String] = []
        let outcome = AppBundleRename.renameLowercaseBundleIfNeeded(at: lowercase) { logs.append($0) }
        guard case .skipped = outcome else {
            return XCTFail("expected skip for a translocated app, got \(outcome)")
        }
        XCTAssertFalse(logs.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: lowercase.path))
        XCTAssertEqual(
            try FileManager.default.contentsOfDirectory(atPath: translocated.path)
                .filter { $0.lowercased() == "wipeout.app" },
            ["wipeout.app"]
        )
    }

    func testQuarantinedBundleIsLeftAlone() throws {
        let apps = tempRoot.appendingPathComponent("Quarantine", isDirectory: true)
        try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)
        let lowercase = try makeBundle(named: "wipeout.app", in: apps)
        try setQuarantine(on: lowercase)
        var logs: [String] = []
        let outcome = AppBundleRename.renameLowercaseBundleIfNeeded(at: lowercase) { logs.append($0) }
        guard case .skipped = outcome else {
            return XCTFail("expected skip for a quarantined app, got \(outcome)")
        }
        XCTAssertFalse(logs.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: lowercase.appendingPathComponent("Contents/MacOS/wipeout").path))
        XCTAssertEqual(
            try FileManager.default.contentsOfDirectory(atPath: apps.path)
                .filter { $0.lowercased() == "wipeout.app" },
            ["wipeout.app"]
        )
    }

    func testReadOnlyDiskImageLeavesTheOriginalBundle() throws {
        guard let volume = attachReadOnlyDiskImage() else {
            throw XCTSkip("Could not attach a read-only disk image for this test.")
        }
        defer { detachVolume(volume) }
        let lowercase = volume.appendingPathComponent("wipeout.app", isDirectory: true)
        XCTAssertTrue(FileManager.default.fileExists(atPath: lowercase.path))
        var logs: [String] = []
        let outcome = AppBundleRename.renameLowercaseBundleIfNeeded(at: lowercase) { logs.append($0) }
        guard case .skipped = outcome else {
            return XCTFail("expected skip on a read-only disk image, got \(outcome)")
        }
        XCTAssertFalse(logs.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: lowercase.appendingPathComponent("Contents/MacOS/wipeout").path))
    }

    func testRenameFailureLeavesTheOriginalBundle() throws {
        let apps = tempRoot.appendingPathComponent("Locked", isDirectory: true)
        try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)
        let lowercase = try makeBundle(named: "wipeout.app", in: apps)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: apps.path)
        var logs: [String] = []
        let outcome = AppBundleRename.renameLowercaseBundleIfNeeded(at: lowercase) { logs.append($0) }
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: apps.path)
        guard case .failed = outcome else {
            return XCTFail("expected failure on a read-only folder, got \(outcome)")
        }
        XCTAssertFalse(logs.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: lowercase.appendingPathComponent("Contents/MacOS/wipeout").path))
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: apps.path)
            .filter { $0.hasPrefix(".Wipeout-rename-") }
        XCTAssertTrue(leftovers.isEmpty)
    }

    func testCaseSensitiveVolumeRenamesAndRefusesASeparateWipeoutApp() throws {
        guard let volume = attachCaseSensitiveVolume() else {
            throw XCTSkip("Could not attach a case-sensitive APFS volume for this test.")
        }
        defer { detachVolume(volume) }

        let apps = volume.appendingPathComponent("Applications", isDirectory: true)
        try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)
        let lowercase = try makeBundle(named: "wipeout.app", in: apps)
        let outcome = AppBundleRename.renameLowercaseBundleIfNeeded(at: lowercase)
        guard case .renamed(let renamed) = outcome else {
            return XCTFail("expected case-sensitive rename, got \(outcome)")
        }
        XCTAssertEqual(renamed.lastPathComponent, "Wipeout.app")
        XCTAssertFalse(FileManager.default.fileExists(atPath: apps.appendingPathComponent("wipeout.app").path))

        let both = volume.appendingPathComponent("Both", isDirectory: true)
        try FileManager.default.createDirectory(at: both, withIntermediateDirectories: true)
        let lower = try makeBundle(named: "wipeout.app", in: both)
        let capital = try makeBundle(named: "Wipeout.app", in: both)
        try "capital".write(to: capital.appendingPathComponent("marker.txt"), atomically: true, encoding: .utf8)
        let skipped = AppBundleRename.renameLowercaseBundleIfNeeded(at: lower)
        guard case .skipped = skipped else {
            return XCTFail("expected skip when Wipeout.app already exists, got \(skipped)")
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: lower.path))
        XCTAssertEqual(try String(contentsOf: capital.appendingPathComponent("marker.txt"), encoding: .utf8), "capital")
        XCTAssertEqual(
            AppBundleRename.installDestination(forRunningBundle: lower).lastPathComponent,
            "wipeout.app"
        )
    }

    func testBundleRelativeLookupsSurviveCaseSensitiveLaunchRename() throws {
        guard let volume = attachCaseSensitiveVolume() else {
            throw XCTSkip("Could not attach a case-sensitive APFS volume for this test.")
        }
        defer { detachVolume(volume) }

        let apps = volume.appendingPathComponent("Applications", isDirectory: true)
        try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)
        let lowercase = try makeBundle(named: "wipeout.app", in: apps)
        let resources = lowercase.appendingPathComponent("Contents/Resources", isDirectory: true)
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
        try Data("efi".utf8).write(to: resources.appendingPathComponent("Shell.efi"))
        let helper = lowercase.appendingPathComponent("Contents/MacOS/wipeout-id")
        try "wipeout-id".write(to: helper, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: helper.path)

        let outcome = AppBundleRename.renameLowercaseBundleIfNeeded(at: lowercase)
        guard case .renamed = outcome else {
            return XCTFail("expected case-sensitive rename, got \(outcome)")
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: lowercase.path))

        let resolved = AppBundleRename.resolvedRunningBundleURL(
            bundleURL: lowercase,
            executablePath: lowercase.appendingPathComponent("Contents/MacOS/wipeout").path
        )
        XCTAssertEqual(resolved.lastPathComponent, "Wipeout.app")
        XCTAssertEqual(
            FormatRunner.shellBinaryURL(bundleURL: resolved)?.lastPathComponent,
            "Shell.efi"
        )
        XCTAssertTrue(
            FileManager.default.fileExists(
                atPath: resolved.appendingPathComponent("Contents/Resources/Shell.efi").path
            )
        )

        let scriptDir = tempRoot.appendingPathComponent("stage", isDirectory: true)
        try FileManager.default.createDirectory(at: scriptDir, withIntermediateDirectories: true)
        let staged = FormatRunner.stageSerialHelper(
            beside: scriptDir.appendingPathComponent("wipeout-job.sh"),
            bundleURL: resolved
        )
        XCTAssertNotNil(staged)
        XCTAssertEqual(try String(contentsOf: staged!, encoding: .utf8), "wipeout-id")
        XCTAssertEqual(
            AppBundleRename.installDestination(forRunningBundle: resolved).lastPathComponent,
            "Wipeout.app"
        )
    }

    func testResolvedRunningBundleURLReturnsOnDiskName() throws {
        let apps = tempRoot.appendingPathComponent("Resolve", isDirectory: true)
        try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)
        let lowercase = try makeBundle(named: "wipeout.app", in: apps)
        let outcome = AppBundleRename.renameLowercaseBundleIfNeeded(at: lowercase)
        guard case .renamed = outcome else {
            return XCTFail("expected rename before resolve, got \(outcome)")
        }
        let recorded = apps.appendingPathComponent("wipeout.app", isDirectory: true)
        let resolved = AppBundleRename.resolvedRunningBundleURL(
            bundleURL: recorded,
            executablePath: recorded.appendingPathComponent("Contents/MacOS/wipeout").path
        )
        XCTAssertEqual(resolved.lastPathComponent, "Wipeout.app")
        XCTAssertEqual(
            try FileManager.default.contentsOfDirectory(atPath: apps.path)
                .filter { $0.lowercased() == "wipeout.app" },
            ["Wipeout.app"]
        )
    }

    func testInstallDestinationPrefersWipeoutApp() throws {
        let running = tempRoot.appendingPathComponent("wipeout.app", isDirectory: true)
        XCTAssertEqual(
            AppBundleRename.installDestination(forRunningBundle: running).lastPathComponent,
            "Wipeout.app"
        )
    }

    private func unpackFixtureZip(bundleName: String) throws -> URL {
        let staging = tempRoot.appendingPathComponent("zip-src-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        _ = try makeBundle(named: bundleName, in: staging)
        let zip = tempRoot.appendingPathComponent("\(bundleName).zip")
        try run("/usr/bin/ditto", ["-c", "-k", "--keepParent", staging.appendingPathComponent(bundleName).path, zip.path])
        let unpacked = tempRoot.appendingPathComponent("unpacked-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: unpacked, withIntermediateDirectories: true)
        try run("/usr/bin/ditto", ["-x", "-k", zip.path, unpacked.path])
        return unpacked
    }

    @discardableResult
    private func makeBundle(named: String, in directory: URL) throws -> URL {
        let bundle = directory.appendingPathComponent(named, isDirectory: true)
        let macOS = bundle.appendingPathComponent("Contents/MacOS", isDirectory: true)
        try FileManager.default.createDirectory(at: macOS, withIntermediateDirectories: true)
        let executable = macOS.appendingPathComponent("wipeout")
        try "wipeout".write(to: executable, atomically: true, encoding: .utf8)
        return bundle
    }

    private func volumeIsCaseSensitive(_ url: URL) -> Bool {
        let probe = url.appendingPathComponent("CaseProbe")
        let probeOther = url.appendingPathComponent("caseprobe")
        FileManager.default.createFile(atPath: probe.path, contents: Data("a".utf8))
        defer {
            try? FileManager.default.removeItem(at: probe)
            try? FileManager.default.removeItem(at: probeOther)
        }
        return !FileManager.default.fileExists(atPath: probeOther.path)
    }

    private func setQuarantine(on url: URL) throws {
        let value = "0081;00000000;Wipeout;"
        let result = url.path.withCString { path in
            "com.apple.quarantine".withCString { name in
                value.withCString { bytes in
                    setxattr(path, name, bytes, strlen(bytes), 0, 0)
                }
            }
        }
        guard result == 0 else {
            throw NSError(
                domain: "AppBundleRenameTests",
                code: Int(errno),
                userInfo: [NSLocalizedDescriptionKey: "Could not set the quarantine attribute."]
            )
        }
    }

    private func attachReadOnlyDiskImage() -> URL? {
        let staging = tempRoot.appendingPathComponent("dmg-src", isDirectory: true)
        let image = tempRoot.appendingPathComponent("readonly.dmg")
        let mount = tempRoot.appendingPathComponent("ro-mount", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
            _ = try makeBundle(named: "wipeout.app", in: staging)
            try FileManager.default.createDirectory(at: mount, withIntermediateDirectories: true)
            try run("/usr/bin/hdiutil", [
                "create", "-srcfolder", staging.path, "-fs", "APFS",
                "-volname", "WipeoutRO", "-ov", "-format", "UDRO", image.path,
            ])
            try run("/usr/bin/hdiutil", [
                "attach", image.path, "-mountpoint", mount.path, "-nobrowse", "-readonly",
            ])
            return mount
        } catch {
            return nil
        }
    }

    private func attachCaseSensitiveVolume() -> URL? {
        let image = tempRoot.appendingPathComponent("case-sensitive.dmg")
        let mount = tempRoot.appendingPathComponent("cs-mount", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: mount, withIntermediateDirectories: true)
            try run("/usr/bin/hdiutil", [
                "create", "-size", "20m", "-fs", "Case-sensitive APFS",
                "-volname", "WipeoutCS", "-ov", image.path,
            ])
            try run("/usr/bin/hdiutil", [
                "attach", image.path, "-mountpoint", mount.path, "-nobrowse",
            ])
            return mount
        } catch {
            return nil
        }
    }

    private func detachVolume(_ mount: URL) {
        _ = try? run("/usr/bin/hdiutil", ["detach", mount.path, "-force"])
    }

    private func run(_ launchPath: String, _ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: launchPath)
        process.arguments = arguments
        let err = Pipe()
        process.standardError = err
        process.standardOutput = Pipe()
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let detail = String(data: err.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            throw NSError(
                domain: "AppBundleRenameTests",
                code: Int(process.terminationStatus),
                userInfo: [NSLocalizedDescriptionKey: "\(launchPath) failed: \(detail)"]
            )
        }
    }
}
