import XCTest
@testable import WipeoutCore

final class WipeoutTests: XCTestCase {

    private func fixture(_ name: String) throws -> Data {
        let url = Bundle.module.url(forResource: name, withExtension: nil, subdirectory: "Fixtures")
            ?? Bundle.module.url(forResource: (name as NSString).deletingPathExtension,
                                 withExtension: (name as NSString).pathExtension,
                                 subdirectory: "Fixtures")
        let fixtureURL = try XCTUnwrap(url, "missing fixture \(name)")
        return try Data(contentsOf: fixtureURL)
    }

    func testDiskFilteringDropsVirtualDisks() throws {
        let disks = DiskScanner.scan(
            listPlist: try fixture("usb-list.plist"),
            infoPlists: [
                "disk4": try fixture("usb-disk4-info.plist"),
                "disk5": try fixture("virtual-disk5-info.plist"),
                "disk6": try fixture("internal-sd-disk6-info.plist"),
                "disk7": try fixture("internal-fixed-disk7-info.plist"),
            ],
            bootMountPlists: []
        )
        XCTAssertEqual(disks.map(\.id), ["disk4", "disk6", "disk7"])
        XCTAssertFalse(disks.contains(where: { $0.id == "disk5" }))
        XCTAssertEqual(disks.first(where: { $0.id == "disk4" })?.category, .usb)
        XCTAssertEqual(disks.first(where: { $0.id == "disk4" })?.volumeNames, ["UNTITLED"])
    }

    func testBootDiskDetectionUsesAPFSPhysicalStores() throws {
        let boot = DiskScanner.bootWholeDisks(from: [
            try fixture("vm-root-info.plist"),
            try fixture("vm-data-info.plist"),
        ])
        XCTAssertTrue(boot.contains("disk0"), "boot wholes: \(boot)")

        let disks = DiskScanner.scan(
            listPlist: try fixture("vm-list-physical.plist"),
            infoPlists: ["disk0": try fixture("vm-disk0-info.plist")],
            bootMountPlists: [
                try fixture("vm-root-info.plist"),
                try fixture("vm-data-info.plist"),
            ]
        )
        XCTAssertEqual(disks.count, 1)
        XCTAssertEqual(disks[0].id, "disk0")
        XCTAssertTrue(disks[0].isBootDisk)
        XCTAssertTrue(disks[0].isInternal)
        XCTAssertFalse(disks[0].canWipe)
        XCTAssertTrue(disks[0].menuLabel.hasPrefix("** SYSTEM DISK **"), disks[0].menuLabel)
        XCTAssertFalse(disks[0].busProtocol.trimmingCharacters(in: .whitespaces).isEmpty)
        XCTAssertFalse(disks[0].detailLine.contains("  |    |  "))
    }

    func testAPFSVolumeNamesComeFromTheContainer() throws {
        let disks = DiskScanner.scan(
            listPlist: try fixture("vm-list-physical.plist"),
            infoPlists: ["disk0": try fixture("vm-disk0-info.plist")],
            bootMountPlists: [
                try fixture("vm-root-info.plist"),
                try fixture("vm-data-info.plist"),
            ],
            allDisksPlist: try fixture("vm-list-all.plist")
        )
        XCTAssertEqual(disks.count, 1)
        XCTAssertTrue(disks[0].volumeNames.contains("Macintosh HD"), "volumes: \(disks[0].volumeNames)")
        XCTAssertFalse(disks[0].volumeSummary == "no readable volumes")
    }

    func testInternalAndRemovableRules() throws {
        let usb = try XCTUnwrap(DiskScanner.disk(
            from: try fixture("usb-disk4-info.plist"),
            ident: "disk4",
            volumes: [],
            bootWholes: []
        ))
        XCTAssertFalse(usb.isInternal)
        XCTAssertTrue(usb.isRemovable)
        XCTAssertTrue(usb.canWipe)
        XCTAssertTrue(usb.hasStableIdentity)
        XCTAssertTrue(usb.stableIDLabel.contains(usb.diskUUID))

        let sd = try XCTUnwrap(DiskScanner.disk(
            from: try fixture("internal-sd-disk6-info.plist"),
            ident: "disk6",
            volumes: [],
            bootWholes: []
        ))
        XCTAssertTrue(sd.isInternal)
        XCTAssertTrue(sd.isRemovable)
        XCTAssertFalse(sd.isInternalFixed)
        XCTAssertTrue(sd.canWipe)
        XCTAssertEqual(sd.category, .sdCard)

        let fixed = try XCTUnwrap(DiskScanner.disk(
            from: try fixture("internal-fixed-disk7-info.plist"),
            ident: "disk7",
            volumes: [],
            bootWholes: []
        ))
        XCTAssertTrue(fixed.isInternalFixed)
        XCTAssertFalse(fixed.canWipe)
        XCTAssertFalse(fixed.isVisibleByDefault)
        XCTAssertFalse(fixed.isEjectable)
    }

    func testBuiltinSDReaderIsListedWithToggleOffAndFormattable() throws {
        let disks = DiskScanner.scan(
            listPlist: try fixture("builtin-sd-list.plist"),
            infoPlists: [
                "disk4": try fixture("builtin-sd-reader-disk4-info.plist"),
                "disk7": try fixture("internal-fixed-disk7-info.plist"),
            ],
            bootMountPlists: []
        )
        let visible = disks.filter(\.isVisibleByDefault)
        XCTAssertEqual(visible.map(\.id), ["disk4"])
        XCTAssertFalse(visible.contains(where: { $0.id == "disk7" }))

        let sd = try XCTUnwrap(disks.first(where: { $0.id == "disk4" }))
        XCTAssertTrue(sd.isInternal)
        XCTAssertTrue(sd.isRemovable)
        XCTAssertTrue(sd.isEjectable)
        XCTAssertEqual(sd.busProtocol, "Secure Digital")
        XCTAssertEqual(sd.mediaName, "Built In SDXC Reader")
        XCTAssertEqual(sd.category, .sdCard)
        XCTAssertEqual(sd.volumeNames, ["UNTITLED"])
        XCTAssertTrue(sd.isVisibleByDefault)
        XCTAssertFalse(sd.isInternalFixed)
        XCTAssertFalse(sd.isBootDisk)
        // Eligibility is no longer the internal-disk block. Wipe still needs a
        // disk UUID, media UUID, or hardware serial, same as 0.4.20.
        XCTAssertEqual(sd.canWipe, sd.hasStableIdentity)
        if sd.hasStableIdentity {
            XCTAssertNil(DiskScanner.verifyTarget(
                sd,
                infoData: try fixture("builtin-sd-reader-disk4-info.plist"),
                bootWholes: []
            ))
        } else {
            XCTAssertEqual(
                DiskScanner.verifyTarget(
                    sd,
                    infoData: try fixture("builtin-sd-reader-disk4-info.plist"),
                    bootWholes: []
                ),
                "/dev/disk4 has no stable identifier (disk UUID, media UUID, or hardware serial)."
            )
        }

        let hiddenPick = DiskScanner.selectionAfterVisibilityChange(
            previousID: "",
            previousIdentity: "",
            disks: disks,
            showInternal: false
        )
        if sd.canWipe {
            XCTAssertEqual(hiddenPick.selectedID, "disk4")
        } else {
            XCTAssertEqual(hiddenPick.selectedID, "")
        }
    }

    func testInternalSSDStaysHiddenAndBlocked() throws {
        let disks = DiskScanner.scan(
            listPlist: try fixture("builtin-sd-list.plist"),
            infoPlists: [
                "disk4": try fixture("builtin-sd-reader-disk4-info.plist"),
                "disk7": try fixture("internal-fixed-disk7-info.plist"),
            ],
            bootMountPlists: []
        )
        let ssd = try XCTUnwrap(disks.first(where: { $0.id == "disk7" }))
        XCTAssertTrue(ssd.isInternal)
        XCTAssertFalse(ssd.isRemovable)
        XCTAssertFalse(ssd.isEjectable)
        XCTAssertTrue(ssd.isInternalFixed)
        XCTAssertFalse(ssd.isVisibleByDefault)
        XCTAssertFalse(ssd.canWipe)

        XCTAssertTrue(disks.contains(where: { $0.id == "disk7" }))
        let shownPick = DiskScanner.selectionAfterVisibilityChange(
            previousID: "",
            previousIdentity: "",
            disks: disks,
            showInternal: true
        )
        XCTAssertNotEqual(shownPick.selectedID, "disk7")
        if disks.first(where: { $0.id == "disk4" })?.canWipe == true {
            XCTAssertEqual(shownPick.selectedID, "disk4")
        } else {
            XCTAssertEqual(shownPick.selectedID, "")
        }

        let blocked = DiskScanner.verifyTarget(
            ssd,
            infoData: try fixture("internal-fixed-disk7-info.plist"),
            bootWholes: []
        )
        XCTAssertEqual(blocked, "/dev/disk7 is an internal fixed disk.")
    }

    func testFAT32BuiltinSDCardStableIdentifiers() throws {
        let whole = try fixture("builtin-sd-fat32-disk4-info.plist")
        let part = try fixture("builtin-sd-fat32-disk4s1-info.plist")
        let wholeInfo = try XCTUnwrap(plist(whole))
        let partInfo = try XCTUnwrap(plist(part))

        XCTAssertNil(wholeInfo["DiskUUID"])
        XCTAssertNil(wholeInfo["MediaUUID"])
        XCTAssertNil(wholeInfo["VolumeUUID"])
        XCTAssertNil(wholeInfo["SerialNumber"])
        XCTAssertEqual(partInfo["VolumeUUID"] as? String, "83FFC12E-67E1-307F-91AD-E584C2E01E87")
        XCTAssertEqual(partInfo["FilesystemType"] as? String, "msdos")
        XCTAssertEqual(partInfo["ParentWholeDisk"] as? String, "disk4")

        let sd = try XCTUnwrap(DiskScanner.disk(
            from: whole,
            ident: "disk4",
            volumes: ["UNTITLED"],
            bootWholes: []
        ))
        XCTAssertTrue(sd.isVisibleByDefault)
        XCTAssertFalse(sd.isInternalFixed)
        XCTAssertTrue(sd.diskUUID.isEmpty)
        XCTAssertTrue(sd.mediaUUID.isEmpty)
        XCTAssertTrue(sd.serial.isEmpty)
        XCTAssertFalse(sd.hasStableIdentity)
        XCTAssertFalse(sd.canWipe)
        XCTAssertEqual(
            DiskScanner.verifyTarget(sd, infoData: whole, bootWholes: []),
            "/dev/disk4 has no stable identifier (disk UUID, media UUID, or hardware serial)."
        )

        // Built-in slot Card Characteristics publishes Serial Number as an integer.
        XCTAssertEqual(DiskScanner.serialString(926), "926")
        XCTAssertEqual(DiskScanner.serialString(NSNumber(value: 926)), "926")
        let identified = Disk(
            id: sd.id,
            mediaName: sd.mediaName,
            sizeBytes: sd.sizeBytes,
            busProtocol: sd.busProtocol,
            isInternal: sd.isInternal,
            isRemovable: sd.isRemovable,
            isEjectable: sd.isEjectable,
            isSolidState: sd.isSolidState,
            isBootDisk: sd.isBootDisk,
            volumeNames: sd.volumeNames,
            category: sd.category,
            diskUUID: sd.diskUUID,
            mediaUUID: sd.mediaUUID,
            serial: DiskScanner.serialString(926)
        )
        XCTAssertTrue(identified.hasStableIdentity)
        XCTAssertTrue(identified.canWipe)
        XCTAssertNil(DiskScanner.verifyTarget(
            identified,
            infoData: whole,
            bootWholes: [],
            liveSerial: "926"
        ))
        XCTAssertEqual(
            DiskScanner.verifyTarget(
                identified,
                infoData: whole,
                bootWholes: [],
                liveSerial: "927"
            ),
            "/dev/disk4 is not the same device that was selected."
        )
    }

    func testSuccessfulFormatRefreshesPickerLabelToUSB() throws {
        let before = DiskScanner.scan(
            listPlist: try fixture("datatraveler-before-list.plist"),
            infoPlists: [
                "disk5": try fixture("datatraveler-disk5-info.plist"),
                "disk4": try fixture("usb-disk4-info.plist"),
            ],
            bootMountPlists: []
        )
        let formatted = try XCTUnwrap(before.first(where: { $0.id == "disk5" }))
        XCTAssertTrue(formatted.menuLabel.contains("[no readable volumes]"), formatted.menuLabel)
        XCTAssertEqual(formatted.serial, "DT20SERIAL01")

        let after = DiskScanner.scan(
            listPlist: try fixture("datatraveler-after-list.plist"),
            infoPlists: [
                "disk5": try fixture("datatraveler-disk5-info.plist"),
                "disk4": try fixture("usb-disk4-info.plist"),
            ],
            bootMountPlists: []
        )
        let refreshed = try XCTUnwrap(after.first(where: { $0.id == "disk5" }))
        XCTAssertEqual(refreshed.volumeNames, ["USB"])
        XCTAssertTrue(refreshed.menuLabel.contains("[USB]"), refreshed.menuLabel)
        XCTAssertFalse(refreshed.menuLabel.contains("no readable volumes"), refreshed.menuLabel)

        let kept = DiskScanner.selectionAfterSuccessfulFormat(
            formatted: formatted,
            disks: after,
            showInternal: false
        )
        XCTAssertEqual(kept.selectedID, "disk5")
        XCTAssertEqual(kept.selectedIdentity, refreshed.identityKey)
        XCTAssertFalse(kept.clearedBecauseChanged)
        XCTAssertNotEqual(kept.selectedID, "disk4")

        let swapped = DiskScanner.scan(
            listPlist: try fixture("datatraveler-after-list.plist"),
            infoPlists: [
                "disk5": try fixture("datatraveler-disk5-swapped-info.plist"),
                "disk4": try fixture("usb-disk4-info.plist"),
            ],
            bootMountPlists: []
        )
        let refused = DiskScanner.selectionAfterSuccessfulFormat(
            formatted: formatted,
            disks: swapped,
            showInternal: false
        )
        XCTAssertEqual(refused.selectedID, "")
        XCTAssertEqual(refused.selectedIdentity, "")
        XCTAssertTrue(refused.clearedBecauseChanged)
        XCTAssertEqual(
            DiskScanner.verifyTarget(
                formatted,
                infoData: try fixture("datatraveler-disk5-swapped-info.plist"),
                bootWholes: []
            ),
            "/dev/disk5 is not the same device that was selected."
        )
    }

    func testLabelSanitizing() {
        XCTAssertEqual(FormatRunner.sanitize("  ubuntu 22! ", for: .exfat), "UBUNTU22")
        XCTAssertEqual(FormatRunner.sanitize("", for: .fat32), "UNTITLED")
        XCTAssertEqual(FormatRunner.sanitize("My Volume Name That Is Long", for: .exfat), "MYVOLUMENAM")
        XCTAssertEqual(FormatRunner.sanitize("Hello World", for: .apfs), "HelloWorld")
        XCTAssertEqual(FormatRunner.sanitize("ok-label_1", for: .hfsPlus), "ok-label_1")
    }

    func testScriptGenerationDoesNotInterpolateJobValues() {
        let script = FormatRunner.scriptBody()
        XCTAssertTrue(script.contains("WIPEOUT_DISK"))
        XCTAssertTrue(script.contains("WIPEOUT_MEDIA"))
        XCTAssertFalse(script.contains("/dev/disk4"))
        XCTAssertFalse(script.contains("SanDisk"))
        XCTAssertTrue(script.contains("verify_target"))
        XCTAssertTrue(script.contains("WIPEOUT_SERIAL"))
        XCTAssertTrue(script.contains("Couldn't clear the old partition map. Stopping"))
        XCTAssertTrue(script.contains("DISKUTIL='/usr/sbin/diskutil'"))
        XCTAssertFalse(script.contains("WIPEOUT_DISKUTIL"))
    }

    func testHostileMediaNameStaysOutOfTheScript() throws {
        let hostile = #"USB"; $(touch /tmp/wipeout-h3-pwned); `id`; echo '"#
        let disk = try XCTUnwrap(DiskScanner.disk(
            from: try fixture("hostile-disk4-info.plist"),
            ident: "disk4",
            volumes: [],
            bootWholes: []
        ))
        XCTAssertEqual(disk.mediaName, hostile)

        let script = FormatRunner.scriptBody()
        XCTAssertFalse(script.contains(hostile))
        XCTAssertFalse(script.contains("$(touch"))
        XCTAssertFalse(script.contains("`id`"))

        let env = FormatRunner.scriptEnvironment(
            disk: disk,
            fs: .exfat,
            volumeName: "USB",
            dryRun: true,
            deepWipe: false,
            scheme: "MBR",
            logPath: "/tmp/wipeout-h3.log"
        )
        XCTAssertEqual(env["WIPEOUT_MEDIA"], hostile)

        let envBody = FormatRunner.envFileBody(env)
        let envURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("wipeout-h3-\(UUID().uuidString).env")
        try envBody.write(to: envURL, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: envURL) }

        let marker = "/tmp/wipeout-h3-pwned"
        try? FileManager.default.removeItem(atPath: marker)
        let probe = """
        set -a
        . \(FormatRunner.shellSingleQuoted(envURL.path))
        set +a
        printf '%s' "$WIPEOUT_MEDIA"
        """
        let result = shell("/bin/bash", ["-c", probe])
        XCTAssertEqual(result.status, 0, result.err)
        XCTAssertEqual(String(data: result.out, encoding: .utf8), hostile)
        XCTAssertFalse(FileManager.default.fileExists(atPath: marker))
    }

    func testSwappedDiskUnderTheSameBSDNameChangesIdentity() throws {
        let original = try XCTUnwrap(DiskScanner.disk(
            from: try fixture("usb-disk4-info.plist"),
            ident: "disk4",
            volumes: [],
            bootWholes: []
        ))
        let swapped = try XCTUnwrap(DiskScanner.disk(
            from: try fixture("usb-disk4-swapped-info.plist"),
            ident: "disk4",
            volumes: [],
            bootWholes: []
        ))
        XCTAssertEqual(original.id, swapped.id)
        XCTAssertNotEqual(original.identityKey, swapped.identityKey)
        XCTAssertNotEqual(original.diskUUID, swapped.diskUUID)
        XCTAssertNotEqual(original.sizeBytes, swapped.sizeBytes)
        XCTAssertNotEqual(original.mediaName, swapped.mediaName)
    }

    func testManualRescanClearsSelectionWhenTheSameBSDNameIsADifferentDrive() throws {
        let original = try XCTUnwrap(DiskScanner.disk(
            from: try fixture("usb-disk4-info.plist"),
            ident: "disk4",
            volumes: [],
            bootWholes: []
        ))
        let swapped = try XCTUnwrap(DiskScanner.disk(
            from: try fixture("usb-disk4-swapped-info.plist"),
            ident: "disk4",
            volumes: [],
            bootWholes: []
        ))

        let kept = DiskScanner.selectionAfterManualRescan(
            previousID: original.id,
            previousIdentity: original.identityKey,
            disks: [original],
            showInternal: false
        )
        XCTAssertEqual(kept.selectedID, "disk4")
        XCTAssertEqual(kept.selectedIdentity, original.identityKey)
        XCTAssertFalse(kept.clearedBecauseChanged)

        let cleared = DiskScanner.selectionAfterManualRescan(
            previousID: original.id,
            previousIdentity: original.identityKey,
            disks: [swapped],
            showInternal: false
        )
        XCTAssertEqual(cleared.selectedID, "")
        XCTAssertEqual(cleared.selectedIdentity, "")
        XCTAssertTrue(cleared.clearedBecauseChanged)
    }

    func testShowInternalDisksDoesNotAutoSelectABlockedDisk() throws {
        let boot = try XCTUnwrap(DiskScanner.disk(
            from: try fixture("vm-disk0-info.plist"),
            ident: "disk0",
            volumes: ["Macintosh HD"],
            bootWholes: ["disk0"]
        ))
        XCTAssertFalse(boot.canWipe)

        let shown = DiskScanner.selectionAfterVisibilityChange(
            previousID: "",
            previousIdentity: "",
            disks: [boot],
            showInternal: true
        )
        XCTAssertEqual(shown.selectedID, "")
        XCTAssertEqual(shown.selectedIdentity, "")

        let emptyRescan = DiskScanner.selectionAfterManualRescan(
            previousID: "",
            previousIdentity: "",
            disks: [boot],
            showInternal: true
        )
        XCTAssertEqual(emptyRescan.selectedID, "")

        let usb = try XCTUnwrap(DiskScanner.disk(
            from: try fixture("usb-disk4-info.plist"),
            ident: "disk4",
            volumes: ["UNTITLED"],
            bootWholes: []
        ))
        XCTAssertTrue(usb.canWipe)
        let withUSB = DiskScanner.selectionAfterVisibilityChange(
            previousID: "",
            previousIdentity: "",
            disks: [boot, usb],
            showInternal: true
        )
        XCTAssertEqual(withUSB.selectedID, "disk4")
    }

    func testSerialIsPartOfIdentityAndNoStableIDCannotWipe() throws {
        let serialOnly = try XCTUnwrap(DiskScanner.disk(
            from: try fixture("usb-disk4-serial-only.plist"),
            ident: "disk4",
            volumes: [],
            bootWholes: []
        ))
        XCTAssertTrue(serialOnly.diskUUID.isEmpty)
        XCTAssertTrue(serialOnly.mediaUUID.isEmpty)
        XCTAssertEqual(serialOnly.serial, "USBSTICKSERIAL01")
        XCTAssertTrue(serialOnly.hasStableIdentity)
        XCTAssertTrue(serialOnly.canWipe)
        XCTAssertEqual(serialOnly.stableIDLabel, "Serial USBSTICKSERIAL01")
        XCTAssertTrue(serialOnly.identityKey.contains("USBSTICKSERIAL01"))

        let unstable = try XCTUnwrap(DiskScanner.disk(
            from: try fixture("usb-disk4-no-stable-id.plist"),
            ident: "disk4",
            volumes: [],
            bootWholes: []
        ))
        XCTAssertFalse(unstable.hasStableIdentity)
        XCTAssertFalse(unstable.canWipe)
        XCTAssertEqual(unstable.stableIDLabel, "none")
    }

    func testVerifyTargetAgreesWithMatchingFixture() throws {
        let disk = try XCTUnwrap(DiskScanner.disk(
            from: try fixture("usb-disk4-info.plist"),
            ident: "disk4",
            volumes: [],
            bootWholes: []
        ))
        XCTAssertNil(DiskScanner.verifyTarget(
            disk,
            infoData: try fixture("usb-disk4-info.plist"),
            bootWholes: []
        ))
    }

    func testVerifyTargetRefusesSwapMissingAndNoStableID() throws {
        let original = try XCTUnwrap(DiskScanner.disk(
            from: try fixture("usb-disk4-info.plist"),
            ident: "disk4",
            volumes: [],
            bootWholes: []
        ))
        let swapReason = DiskScanner.verifyTarget(
            original,
            infoData: try fixture("usb-disk4-swapped-info.plist"),
            bootWholes: []
        )
        XCTAssertEqual(swapReason, "/dev/disk4 is not the same device that was selected.")

        let missingReason = DiskScanner.verifyTarget(original, infoData: nil, bootWholes: [])
        XCTAssertEqual(missingReason, "/dev/disk4 disappeared. Rescan and pick the drive again.")

        let unstable = try XCTUnwrap(DiskScanner.disk(
            from: try fixture("usb-disk4-no-stable-id.plist"),
            ident: "disk4",
            volumes: [],
            bootWholes: []
        ))
        let unstableReason = DiskScanner.verifyTarget(
            unstable,
            infoData: try fixture("usb-disk4-no-stable-id.plist"),
            bootWholes: []
        )
        XCTAssertEqual(
            unstableReason,
            "/dev/disk4 has no stable identifier (disk UUID, media UUID, or hardware serial)."
        )
    }

    func testGeneratedScriptVerifyTargetExits21OnSwap() throws {
        let original = try XCTUnwrap(DiskScanner.disk(
            from: try fixture("usb-disk4-info.plist"),
            ident: "disk4",
            volumes: [],
            bootWholes: []
        ))
        let swapped = try fixture("usb-disk4-swapped-info.plist")

        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("wipeout-d3-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let stub = dir.appendingPathComponent("diskutil")
        let swappedPath = dir.appendingPathComponent("swapped.plist")
        try swapped.write(to: swappedPath)
        let stubBody = """
        #!/bin/bash
        if [ "$1" = "info" ] && [ "$2" = "-plist" ]; then
          if [ "$3" = "/dev/disk4" ] || [ "$3" = "disk4" ]; then
            cat \(FormatRunner.shellSingleQuoted(swappedPath.path))
            exit 0
          fi
          exit 1
        fi
        if [ "$1" = "list" ]; then
          echo "stub list $2"
          exit 0
        fi
        echo "unexpected diskutil $*" >&2
        exit 1
        """
        try stubBody.write(to: stub, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: stub.path)

        let scriptURL = dir.appendingPathComponent("wipeout.sh")
        let logURL = dir.appendingPathComponent("wipeout.log")
        let script = FormatRunner.scriptBody(diskutilPath: stub.path)
        XCTAssertFalse(script.contains("WIPEOUT_DISKUTIL"))
        try script.write(to: scriptURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)

        let env = FormatRunner.scriptEnvironment(
            disk: original,
            fs: .exfat,
            volumeName: "USB",
            dryRun: true,
            deepWipe: false,
            scheme: "MBR",
            logPath: logURL.path
        )

        let result = shell("/bin/bash", [scriptURL.path], environment: env)
        let log = (try? String(contentsOf: logURL, encoding: .utf8)) ?? ""
        XCTAssertEqual(result.status, 21, "status \(result.status) log:\n\(log)\nstderr:\n\(result.err)")
        XCTAssertTrue(log.contains("is not the same device that was selected."), log)
    }

    func testEmptyIdentifiersNeverCountAsAMatch() throws {
        let unstable = try XCTUnwrap(DiskScanner.disk(
            from: try fixture("usb-disk4-no-stable-id.plist"),
            ident: "disk4",
            volumes: [],
            bootWholes: []
        ))
        XCTAssertFalse(DiskScanner.stableIdentityMatches(
            unstable,
            diskUUID: "",
            mediaUUID: "",
            serial: ""
        ))

        let serialOnly = try XCTUnwrap(DiskScanner.disk(
            from: try fixture("usb-disk4-serial-only.plist"),
            ident: "disk4",
            volumes: [],
            bootWholes: []
        ))
        XCTAssertTrue(DiskScanner.stableIdentityMatches(
            serialOnly,
            diskUUID: "",
            mediaUUID: "",
            serial: "USBSTICKSERIAL01"
        ))
        XCTAssertFalse(DiskScanner.stableIdentityMatches(
            serialOnly,
            diskUUID: "",
            mediaUUID: "",
            serial: ""
        ))

        let vmDisk = try XCTUnwrap(DiskScanner.disk(
            from: try fixture("vm-disk0-info.plist"),
            ident: "disk0",
            volumes: [],
            bootWholes: ["disk0"]
        ))
        XCTAssertTrue(vmDisk.diskUUID.isEmpty)
        XCTAssertTrue(vmDisk.mediaUUID.isEmpty)
        let reason = DiskScanner.verifyTarget(
            vmDisk,
            infoData: try fixture("vm-disk0-info.plist"),
            bootWholes: ["disk0"]
        )
        XCTAssertEqual(
            reason,
            "/dev/disk0 has no stable identifier (disk UUID, media UUID, or hardware serial)."
        )
    }

    func testCleanupRemovesTheStagedSerialHelper() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("wipeout-d8-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let scriptURL = dir.appendingPathComponent("wipeout-job.sh")
        let envURL = dir.appendingPathComponent("wipeout-job.env")
        let helperURL = dir.appendingPathComponent("wipeout-id-\(UUID().uuidString)")
        try "script".write(to: scriptURL, atomically: true, encoding: .utf8)
        try "env".write(to: envURL, atomically: true, encoding: .utf8)
        try "helper".write(to: helperURL, atomically: true, encoding: .utf8)

        FormatRunner.removeStagedJobFiles(scriptURL: scriptURL, envURL: envURL, helperURL: helperURL)

        XCTAssertFalse(FileManager.default.fileExists(atPath: scriptURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: envURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: helperURL.path))
    }
}
