import XCTest
@testable import WipeoutCore

final class WipeoutTests: XCTestCase {

    private func wholeDiskListPlist(_ names: [String]) -> Data {
        let items = names.map { "        <string>\($0)</string>" }.joined(separator: "\n")
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>WholeDisks</key>
            <array>
        \(items)
            </array>
        </dict>
        </plist>
        """
        return Data(xml.utf8)
    }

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
        XCTAssertFalse(usb.isSDCard)
        XCTAssertEqual(usb.defaultVolumeLabel, "USB")
        XCTAssertNil(usb.internalRemovableNote)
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
        XCTAssertTrue(sd.isSDCard)
        XCTAssertEqual(sd.defaultVolumeLabel, "SD")
        if sd.isBuiltInSDReader {
            XCTAssertEqual(
                sd.internalRemovableNote,
                "Internal removable media selected. Verify the identifier before continuing. (Apple's built-in SD card reader reports cards as internal, even though the card is removable)"
            )
        } else {
            XCTAssertEqual(
                sd.internalRemovableNote,
                "Internal removable media selected. Verify the identifier before continuing."
            )
        }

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
        XCTAssertTrue(sd.isSDCard)
        XCTAssertTrue(sd.isBuiltInSDReader)
        XCTAssertEqual(sd.defaultVolumeLabel, "SD")
        XCTAssertEqual(
            sd.internalRemovableNote,
            "Internal removable media selected. Verify the identifier before continuing. (Apple's built-in SD card reader reports cards as internal, even though the card is removable)"
        )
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
        XCTAssertEqual(hiddenPick.selectedID, "")
        XCTAssertEqual(hiddenPick.selectedIdentity, "")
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
        XCTAssertEqual(shownPick.selectedID, "")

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
        XCTAssertEqual(withUSB.selectedID, "")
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
        try wholeDiskListPlist(["disk4"]).write(to: dir.appendingPathComponent("list.plist"))
        let stubBody = """
        #!/bin/bash
        if [ "$1" = "info" ] && [ "$2" = "-plist" ]; then
          if [ "$3" = "/dev/disk4" ] || [ "$3" = "disk4" ]; then
            cat \(FormatRunner.shellSingleQuoted(swappedPath.path))
            exit 0
          fi
          exit 1
        fi
        if [ "$1" = "list" ] && [ "$2" = "-plist" ]; then
          cat \(FormatRunner.shellSingleQuoted(dir.appendingPathComponent("list.plist").path))
          exit 0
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

    func testCleanupRemovesTheEraseStartedFlagAfterTheJobEnds() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("wipeout-x1-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let scriptURL = dir.appendingPathComponent("wipeout-job.sh")
        let envURL = dir.appendingPathComponent("wipeout-job.env")
        let helperURL = dir.appendingPathComponent("wipeout-id")
        let logURL = dir.appendingPathComponent("wipeout.log")
        let flag = FormatRunner.eraseStartedFlagURL(logPath: logURL.path)
        try "script".write(to: scriptURL, atomically: true, encoding: .utf8)
        try "env".write(to: envURL, atomically: true, encoding: .utf8)
        try "helper".write(to: helperURL, atomically: true, encoding: .utf8)
        try "log".write(to: logURL, atomically: true, encoding: .utf8)
        try Data().write(to: flag)

        FormatRunner.removeStagedJobFiles(scriptURL: scriptURL, envURL: envURL, helperURL: helperURL)
        XCTAssertTrue(
            FileManager.default.fileExists(atPath: flag.path),
            "The erase-started flag must remain between the first attempt and the elevated retry."
        )

        FormatRunner.removeEraseStartedFlag(logPath: logURL.path)
        XCTAssertFalse(FileManager.default.fileExists(atPath: flag.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: logURL.path))
    }

    func testEligibilityFlagsIndependently() throws {
        let sdOnly = try parsedDisk(protocolName: "Secure Digital", removable: false, ejectable: false)
        XCTAssertTrue(sdOnly.isDefaultEligibleMedia)
        XCTAssertTrue(sdOnly.isVisibleByDefault)
        XCTAssertFalse(sdOnly.isInternalFixed)
        XCTAssertTrue(sdOnly.canWipe)

        let removableOnly = try parsedDisk(protocolName: "PCI-Express", removable: true, ejectable: false)
        XCTAssertTrue(removableOnly.isDefaultEligibleMedia)
        XCTAssertTrue(removableOnly.isVisibleByDefault)
        XCTAssertFalse(removableOnly.isInternalFixed)
        XCTAssertTrue(removableOnly.canWipe)

        let ejectableOnly = try parsedDisk(protocolName: "PCI-Express", removable: false, ejectable: true)
        XCTAssertTrue(ejectableOnly.isDefaultEligibleMedia)
        XCTAssertTrue(ejectableOnly.isVisibleByDefault)
        XCTAssertFalse(ejectableOnly.isInternalFixed)
        XCTAssertTrue(ejectableOnly.canWipe)

        let none = try parsedDisk(protocolName: "PCI-Express", removable: false, ejectable: false)
        XCTAssertFalse(none.isDefaultEligibleMedia)
        XCTAssertFalse(none.isVisibleByDefault)
        XCTAssertTrue(none.isInternalFixed)
        XCTAssertFalse(none.canWipe)
    }

    func testBootableSDCardStaysBlockedAndLabeledSystemDisk() throws {
        let disks = DiskScanner.scan(
            listPlist: try fixture("builtin-sd-list.plist"),
            infoPlists: [
                "disk4": try fixture("builtin-sd-reader-disk4-info.plist"),
                "disk7": try fixture("internal-fixed-disk7-info.plist"),
            ],
            bootMountPlists: [try fixture("boot-sd-root-info.plist")]
        )
        let sd = try XCTUnwrap(disks.first(where: { $0.id == "disk4" }))
        XCTAssertTrue(sd.isInternal)
        XCTAssertTrue(sd.isBootDisk)
        XCTAssertTrue(sd.isVisibleByDefault)
        XCTAssertFalse(sd.canWipe)
        XCTAssertTrue(sd.menuLabel.hasPrefix(Disk.systemDiskLabel), sd.menuLabel)
        XCTAssertTrue(sd.menuLabel.hasPrefix("** SYSTEM DISK **"), sd.menuLabel)
        XCTAssertEqual(
            DiskScanner.verifyTarget(
                sd,
                infoData: try fixture("builtin-sd-reader-disk4-info.plist"),
                bootWholes: ["disk4"]
            ),
            sd.hasStableIdentity
                ? "/dev/disk4 backs the running system."
                : "/dev/disk4 has no stable identifier (disk UUID, media UUID, or hardware serial)."
        )

        let identified = Disk(
            id: sd.id,
            mediaName: sd.mediaName,
            sizeBytes: sd.sizeBytes,
            busProtocol: sd.busProtocol,
            isInternal: sd.isInternal,
            isRemovable: sd.isRemovable,
            isEjectable: sd.isEjectable,
            isSolidState: sd.isSolidState,
            isBootDisk: true,
            volumeNames: sd.volumeNames,
            category: sd.category,
            diskUUID: sd.diskUUID,
            mediaUUID: sd.mediaUUID,
            serial: "926"
        )
        XCTAssertFalse(identified.canWipe)
        XCTAssertTrue(identified.menuLabel.hasPrefix("** SYSTEM DISK **"), identified.menuLabel)
        XCTAssertEqual(
            DiskScanner.verifyTarget(
                identified,
                infoData: try fixture("builtin-sd-reader-disk4-info.plist"),
                bootWholes: ["disk4"],
                liveSerial: "926"
            ),
            "/dev/disk4 backs the running system."
        )
    }

    func testMockedCIDLookupUsesOnlyTheCardNode() {
        let onCard = DiskScanner.cidSerialFromRegistryNodes([
            .init(hasCardCharacteristics: false, serial: ""),
            .init(hasCardCharacteristics: true, serial: "926"),
            .init(hasCardCharacteristics: false, serial: "READER-SERIAL"),
        ])
        XCTAssertEqual(onCard, "926")

        let ancestorOnly = DiskScanner.cidSerialFromRegistryNodes([
            .init(hasCardCharacteristics: false, serial: ""),
            .init(hasCardCharacteristics: true, serial: ""),
            .init(hasCardCharacteristics: false, serial: "READER-SERIAL"),
        ])
        XCTAssertEqual(ancestorOnly, "")
        XCTAssertEqual(
            DiskScanner.serialFromRegistryNodes([
                .init(hasCardCharacteristics: false, serial: ""),
                .init(hasCardCharacteristics: true, serial: ""),
                .init(hasCardCharacteristics: false, serial: "READER-SERIAL"),
            ]),
            ""
        )

        let allZero = DiskScanner.cidSerialFromRegistryNodes([
            .init(hasCardCharacteristics: true, serial: "0"),
            .init(hasCardCharacteristics: false, serial: "READER-SERIAL"),
        ])
        XCTAssertEqual(allZero, "")
        XCTAssertEqual(
            DiskScanner.cidSerialFromRegistryNodes([
                .init(hasCardCharacteristics: true, serial: "0000"),
            ]),
            ""
        )
        XCTAssertFalse(DiskScanner.isUsableSerial(""))
        XCTAssertFalse(DiskScanner.isUsableSerial("0"))
        XCTAssertFalse(DiskScanner.isUsableSerial("0000"))

        let parentOnly: [DiskScanner.RegistrySerialNode] = [
            .init(hasCardCharacteristics: false, serial: ""),
            .init(hasCardCharacteristics: false, serial: "READER-SERIAL"),
        ]
        XCTAssertEqual(
            DiskScanner.serialForBusProtocol(parentOnly, busProtocol: "Secure Digital"),
            ""
        )
        XCTAssertEqual(
            DiskScanner.serialForBusProtocol(parentOnly, busProtocol: "USB"),
            "READER-SERIAL"
        )
        XCTAssertEqual(
            DiskScanner.serialForBusProtocol(
                [
                    .init(hasCardCharacteristics: true, serial: "926"),
                    .init(hasCardCharacteristics: false, serial: "READER-SERIAL"),
                ],
                busProtocol: "Secure Digital"
            ),
            "926"
        )

        let missing = DiskScanner.cidSerialFromRegistryNodes([
            .init(hasCardCharacteristics: false, serial: ""),
            .init(hasCardCharacteristics: false, serial: "READER-SERIAL"),
        ])
        XCTAssertEqual(missing, "")
        XCTAssertEqual(
            DiskScanner.serialFromRegistryNodes([
                .init(hasCardCharacteristics: false, serial: ""),
                .init(hasCardCharacteristics: false, serial: "READER-SERIAL"),
            ]),
            ""
        )
        XCTAssertEqual(
            DiskScanner.firstSerialOnRegistryPath([
                .init(hasCardCharacteristics: false, serial: ""),
                .init(hasCardCharacteristics: false, serial: "USBSTICKSERIAL01"),
            ]),
            "USBSTICKSERIAL01"
        )

        let zeroCard = Disk(
            id: "disk4",
            mediaName: "Built In SDXC Reader",
            sizeBytes: 1_990_000_000,
            busProtocol: "Secure Digital",
            isInternal: true,
            isRemovable: true,
            isEjectable: true,
            isSolidState: false,
            isBootDisk: false,
            volumeNames: ["UNTITLED"],
            category: .sdCard,
            diskUUID: "",
            mediaUUID: "",
            serial: "0"
        )
        XCTAssertFalse(zeroCard.hasStableIdentity)
        XCTAssertFalse(zeroCard.canWipe)
    }

    func testPostFormatRefreshRetriesUntilVolumeNameAppears() throws {
        let before = DiskScanner.scan(
            listPlist: try fixture("datatraveler-before-list.plist"),
            infoPlists: [
                "disk5": try fixture("datatraveler-disk5-info.plist"),
                "disk4": try fixture("usb-disk4-info.plist"),
            ],
            bootMountPlists: []
        )
        let after = DiskScanner.scan(
            listPlist: try fixture("datatraveler-after-list.plist"),
            infoPlists: [
                "disk5": try fixture("datatraveler-disk5-info.plist"),
                "disk4": try fixture("usb-disk4-info.plist"),
            ],
            bootMountPlists: []
        )
        let formatted = try XCTUnwrap(before.first(where: { $0.id == "disk5" }))
        XCTAssertFalse(DiskScanner.postFormatVolumeLabelReady(formattedID: "disk5", disks: before))
        XCTAssertTrue(DiskScanner.postFormatVolumeLabelReady(formattedID: "disk5", disks: after))
        XCTAssertFalse(DiskScanner.postFormatRetryDelays.isEmpty)
        XCTAssertLessThanOrEqual(DiskScanner.postFormatRetryDelays.reduce(0, +), 2)

        let kept = DiskScanner.postFormatScanToKeep(formattedID: "disk5", attempts: [before, after])
        let refreshed = try XCTUnwrap(kept.first(where: { $0.id == "disk5" }))
        XCTAssertEqual(refreshed.volumeNames, ["USB"])
        XCTAssertTrue(refreshed.menuLabel.contains("[USB]"), refreshed.menuLabel)

        let selection = DiskScanner.selectionAfterSuccessfulFormat(
            formatted: formatted,
            disks: kept,
            showInternal: false
        )
        XCTAssertEqual(selection.selectedID, "disk5")
        XCTAssertEqual(selection.selectedIdentity, refreshed.identityKey)
        XCTAssertFalse(selection.clearedBecauseChanged)

        let exhausted = DiskScanner.postFormatScanToKeep(formattedID: "disk5", attempts: [before, before])
        XCTAssertFalse(DiskScanner.postFormatVolumeLabelReady(formattedID: "disk5", disks: exhausted))
        let stillSelected = DiskScanner.selectionAfterSuccessfulFormat(
            formatted: formatted,
            disks: exhausted,
            showInternal: false
        )
        XCTAssertEqual(stillSelected.selectedID, "disk5")
    }

    func testWeakPlaceholderSerialsGetDistinctCombinedIDs() {
        XCTAssertTrue(DiskScanner.isWeakSerial("12345678ACF2"))
        XCTAssertTrue(DiskScanner.isWeakSerial("AAAAAAAA"))
        XCTAssertTrue(DiskScanner.isWeakSerial("00000000"))
        XCTAssertFalse(DiskScanner.isWeakSerial("USBSTICKSERIAL01"))
        XCTAssertFalse(DiskScanner.isWeakSerial("DT20SERIAL01"))

        let small = placeholderStick(size: 32_000_000_000, model: "Extreme Pro", vendor: "SanDisk")
        let large = placeholderStick(size: 128_000_000_000, model: "Extreme Pro", vendor: "SanDisk")
        let otherModel = placeholderStick(size: 128_000_000_000, model: "Ultra", vendor: "SanDisk")
        XCTAssertNotEqual(small.identityKey, large.identityKey)
        XCTAssertNotEqual(large.identityKey, otherModel.identityKey)
        XCTAssertTrue(small.stableIDLabel.contains("12345678ACF2"), small.stableIDLabel)
        XCTAssertTrue(small.stableIDLabel.contains(small.sizeString), small.stableIDLabel)
        XCTAssertTrue(small.stableIDLabel.contains("Extreme Pro"), small.stableIDLabel)

        XCTAssertFalse(DiskScanner.stableIdentityMatches(
            large,
            diskUUID: "",
            mediaUUID: "",
            serial: "12345678ACF2",
            sizeBytes: small.sizeBytes,
            model: small.model,
            vendor: small.vendor
        ))
        XCTAssertFalse(DiskScanner.stableIdentityMatches(
            large,
            diskUUID: "",
            mediaUUID: "",
            serial: "12345678ACF2",
            sizeBytes: large.sizeBytes,
            model: otherModel.model,
            vendor: otherModel.vendor
        ))
        XCTAssertTrue(DiskScanner.stableIdentityMatches(
            large,
            diskUUID: "",
            mediaUUID: "",
            serial: "12345678ACF2",
            sizeBytes: large.sizeBytes,
            model: large.model,
            vendor: large.vendor
        ))
    }

    private func placeholderStick(size: Int64, model: String, vendor: String) -> Disk {
        Disk(
            id: "disk5",
            mediaName: model,
            sizeBytes: size,
            busProtocol: "USB",
            isInternal: false,
            isRemovable: true,
            isEjectable: true,
            isSolidState: true,
            isBootDisk: false,
            volumeNames: [],
            category: .usb,
            diskUUID: "",
            mediaUUID: "",
            serial: "12345678ACF2",
            vendor: vendor,
            model: model
        )
    }

    func testSDAndUSBDefaultLabelsAndInternalNotes() throws {
        let usb = try XCTUnwrap(DiskScanner.disk(
            from: try fixture("usb-disk4-info.plist"),
            ident: "disk4",
            volumes: [],
            bootWholes: []
        ))
        XCTAssertEqual(usb.defaultVolumeLabel, "USB")
        XCTAssertEqual(FSChoice.exfat.defaultLabel(for: usb), "USB")
        XCTAssertEqual(FSChoice.uefiShell.defaultLabel(for: usb), "UEFISHELL")

        let builtin = try XCTUnwrap(DiskScanner.disk(
            from: try fixture("builtin-sd-reader-disk4-info.plist"),
            ident: "disk4",
            volumes: [],
            bootWholes: []
        ))
        XCTAssertEqual(builtin.defaultVolumeLabel, "SD")
        XCTAssertEqual(FSChoice.fat32.defaultLabel(for: builtin), "SD")
        XCTAssertTrue(builtin.internalRemovableNote?.contains("built-in SD card reader") == true)

        let otherInternal = Disk(
            id: "disk8",
            mediaName: "Removable Media",
            sizeBytes: 8_000_000_000,
            busProtocol: "PCI-Express",
            isInternal: true,
            isRemovable: true,
            isEjectable: true,
            isSolidState: true,
            isBootDisk: false,
            volumeNames: [],
            category: .internalDisk,
            diskUUID: "OTHER-UUID",
            mediaUUID: "",
            serial: ""
        )
        XCTAssertFalse(otherInternal.isSDCard)
        XCTAssertEqual(
            otherInternal.internalRemovableNote,
            "Internal removable media selected. Verify the identifier before continuing."
        )
        XCTAssertFalse(otherInternal.internalRemovableNote?.contains("built-in") == true)
    }

    func testZeroPassProgressLineShowsPercentAndElapsedTime() {
        XCTAssertEqual(ZeroPassProgress.elapsedText(8), "8s")
        XCTAssertEqual(ZeroPassProgress.elapsedText(59), "59s")
        XCTAssertEqual(ZeroPassProgress.elapsedText(60), "1m 0s")
        XCTAssertEqual(ZeroPassProgress.elapsedText(72), "1m 12s")
        XCTAssertEqual(
            ZeroPassProgress.line(percent: 42, elapsedSeconds: 72, isEstimate: false),
            "Zero pass: 42% · 1m 12s elapsed"
        )
        XCTAssertEqual(
            ZeroPassProgress.line(percent: 3, elapsedSeconds: 8, isEstimate: false),
            "Zero pass: 3% · 8s elapsed"
        )
        XCTAssertEqual(
            ZeroPassProgress.line(percent: 42, elapsedSeconds: 72, isEstimate: true),
            "Zero pass: ~42% · 1m 12s elapsed (estimate)"
        )
        XCTAssertEqual(ZeroPassProgress.estimatedPercent(elapsedSeconds: 10, sizeBytes: 1_000_000_000, bytesPerSecond: 40_000_000), 40)
        XCTAssertEqual(ZeroPassProgress.estimatedPercent(elapsedSeconds: 10_000, sizeBytes: 1_000_000, bytesPerSecond: 40_000_000), 99)
        XCTAssertNil(ZeroPassProgress.parsedPercent(from: "[ / 0%..10%..20%..30%..40%..50%..60%..70%..80%..90%..100% ]"))
        XCTAssertEqual(ZeroPassProgress.parsedPercent(from: "Writing zeros 42%"), 42)
        XCTAssertEqual(
            ZeroPassProgress.line(output: "Started erase on disk4\n", elapsedSeconds: 8, sizeBytes: 50_000_000, bytesPerSecond: 40_000_000),
            "Zero pass: ~99% · 8s elapsed (estimate)"
        )
        let script = FormatRunner.scriptBody()
        XCTAssertTrue(script.contains("@@PROGRESS"))
        XCTAssertTrue(script.contains("emit_zero_progress"))
        XCTAssertFalse(script.contains("Zero pass still running"))
        XCTAssertTrue(script.contains("Finished erase on"))
    }

    func testZeroPassRejectsCanceledOutputAndAcceptsFinishedOutput() {
        let canceled = "Proceed? (y/N) Forced zeroDisk canceled\n"
        let finished = """
        Proceed? (y/N) Started erase on disk12 (WIPEZERO2)
        Finished erase on disk12 (WIPEZERO2)

        """
        XCTAssertFalse(FormatRunner.zeroPassSucceeded(exitCode: 0, output: canceled, target: "disk12"))
        XCTAssertFalse(FormatRunner.zeroPassSucceeded(exitCode: 0, output: "Proceed? (y/N) Forced zeroDisk cancelled\n", target: "disk12"))
        XCTAssertFalse(FormatRunner.zeroPassSucceeded(exitCode: 1, output: finished, target: "disk12"))
        XCTAssertFalse(FormatRunner.zeroPassSucceeded(exitCode: 0, output: "Started erase on disk12\n", target: "disk12"))
        XCTAssertTrue(FormatRunner.zeroPassSucceeded(exitCode: 0, output: finished, target: "disk12"))
        XCTAssertFalse(FormatRunner.zeroPassSucceeded(exitCode: 0, output: finished, target: "disk4"))
        XCTAssertFalse(FormatRunner.zeroPassSucceeded(exitCode: 1, output: "Started erase on disk12\ndiskutil: interrupted\n", target: "disk12"))
        XCTAssertFalse(FormatRunner.zeroPassSucceeded(exitCode: 0, output: "Started erase on disk12\ndiskutil: interrupted\n", target: "disk12"))
        let secureFinished = """
        Started erase on disk12
        Finished erase on disk12
        """
        XCTAssertTrue(FormatRunner.zeroPassSucceeded(exitCode: 0, output: secureFinished, target: "disk12"))
        let namedCanceled = """
        Proceed? (y/N) Started erase on disk4 (canceled)
        Finished erase on disk4 (canceled)
        """
        XCTAssertTrue(FormatRunner.zeroPassSucceeded(exitCode: 0, output: namedCanceled, target: "disk4"))
    }

    func testDeepWipeScriptStopsWhenZeroDiskCancelsAndContinuesWhenItFinishes() throws {
        let canceled = try runDeepWipeScript(zeroOutput: "Proceed? (y/N) Forced zeroDisk canceled\n", zeroStatus: 0)
        XCTAssertEqual(canceled.status, 11, canceled.log)
        XCTAssertTrue(canceled.log.contains("Deep wipe was canceled"), canceled.log)
        XCTAssertFalse(canceled.partitioned, canceled.log)
        XCTAssertFalse(canceled.log.contains("Drive ready"), canceled.log)

        let finished = try runDeepWipeScript(
            zeroOutput: "Proceed? (y/N) Started erase on disk4 (UNTITLED)\nFinished erase on disk4 (UNTITLED)\n",
            zeroStatus: 0
        )
        XCTAssertEqual(finished.status, 0, finished.log)
        XCTAssertTrue(finished.partitioned, finished.log)
        XCTAssertFalse(finished.log.contains("was canceled"), finished.log)
        XCTAssertTrue(finished.log.contains("Zero pass:"), finished.log)
        XCTAssertTrue(finished.log.contains("elapsed"), finished.log)
        XCTAssertFalse(finished.log.contains("still running"), finished.log)
    }

    func testDeepWipeScriptRejectsEmptyOutputAndNonzeroExit() throws {
        let empty = try runDeepWipeScript(zeroOutput: "", zeroStatus: 0)
        XCTAssertEqual(empty.status, 11, empty.log)
        XCTAssertFalse(empty.partitioned, empty.log)
        XCTAssertTrue(empty.log.contains("did not finish"), empty.log)

        let failed = try runDeepWipeScript(
            zeroOutput: "Proceed? (y/N) Started erase on disk4 (UNTITLED)\nFinished erase on disk4 (UNTITLED)\n",
            zeroStatus: 1
        )
        XCTAssertEqual(failed.status, 11, failed.log)
        XCTAssertFalse(failed.partitioned, failed.log)
        XCTAssertTrue(failed.log.contains("secureErase) failed") || failed.log.contains("Deep wipe"), failed.log)
        XCTAssertFalse(failed.log.contains("zeroDisk) failed"), failed.log)
    }

    func testDeepWipeScriptRefusesASwapAfterZeroing() throws {
        let result = try runDeepWipeScript(
            zeroOutput: "Proceed? (y/N) Started erase on disk4 (UNTITLED)\nFinished erase on disk4 (UNTITLED)\n",
            zeroStatus: 0,
            swapAfterZero: true
        )
        XCTAssertEqual(result.status, 21, result.log)
        XCTAssertFalse(result.partitioned, result.log)
        XCTAssertTrue(result.log.contains("not the same device"), result.log)
    }

    func testDeepWipeScriptDoesNotPipeYesToTheZeroPass() throws {
        let result = try runDeepWipeScript(
            zeroOutput: "Started erase on disk4 (UNTITLED)\nFinished erase on disk4 (UNTITLED)\n",
            zeroStatus: 0,
            recordStdin: true
        )
        XCTAssertEqual(result.status, 0, result.log)
        XCTAssertTrue(result.partitioned, result.log)
        XCTAssertFalse(result.stdinLog.contains("secureErase:y"), result.stdinLog)
        XCTAssertFalse(result.stdinLog.contains("zeroDisk:y"), result.stdinLog)
        XCTAssertFalse(result.stdinLog.contains("unmountDisk:y"), result.stdinLog)
        XCTAssertFalse(result.stdinLog.contains("eraseDisk:y"), result.stdinLog)
        XCTAssertFalse(result.stdinLog.contains("partitionDisk:y"), result.stdinLog)
        let script = FormatRunner.scriptBody()
        XCTAssertTrue(script.contains("secureErase 0"))
        XCTAssertFalse(script.contains("zeroDisk force"))
        XCTAssertFalse(script.contains("printf 'y"))
    }

    private func runDeepWipeScript(
        zeroOutput: String,
        zeroStatus: Int32,
        swapAfterZero: Bool = false,
        recordStdin: Bool = false
    ) throws -> (status: Int32, log: String, partitioned: Bool, stdinLog: String) {
        let disk = try XCTUnwrap(DiskScanner.disk(
            from: try fixture("usb-disk4-info.plist"),
            ident: "disk4",
            volumes: [],
            bootWholes: []
        ))
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("wipeout-zero-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let infoPath = dir.appendingPathComponent("disk4.plist")
        try fixture("usb-disk4-info.plist").write(to: infoPath)
        let marker = dir.appendingPathComponent("partitioned")
        let zeroPath = dir.appendingPathComponent("zero.txt")
        let swappedPath = dir.appendingPathComponent("swapped.plist")
        let zeroedFlag = dir.appendingPathComponent("zeroed")
        let stdinPath = dir.appendingPathComponent("stdin.txt")
        try zeroOutput.write(to: zeroPath, atomically: true, encoding: .utf8)
        try fixture("usb-disk4-swapped-info.plist").write(to: swappedPath)
        try wholeDiskListPlist(["disk4"]).write(to: dir.appendingPathComponent("list.plist"))
        let stub = dir.appendingPathComponent("diskutil")
        let stubBody = """
        #!/bin/bash
        record_stdin() {
          if [ "\(recordStdin ? "1" : "0")" = "1" ]; then
            payload=""
            if [ "$1" = "zeroDisk" ] || [ "$1" = "secureErase" ]; then
              payload=$(cat)
            elif IFS= read -r -t 0 extra; then
              payload="$extra"
            fi
            printf '%s:%s\n' "$1" "$payload" >> \(FormatRunner.shellSingleQuoted(stdinPath.path))
          fi
        }
        if [ "$1" = "info" ] && [ "$2" = "-plist" ]; then
          if [ "$3" = "/dev/disk4" ] || [ "$3" = "disk4" ]; then
            if [ "\(swapAfterZero ? "1" : "0")" = "1" ] && [ -f \(FormatRunner.shellSingleQuoted(zeroedFlag.path)) ]; then
              cat \(FormatRunner.shellSingleQuoted(swappedPath.path))
            else
              cat \(FormatRunner.shellSingleQuoted(infoPath.path))
            fi
            exit 0
          fi
          exit 1
        fi
        if [ "$1" = "list" ] && [ "$2" = "-plist" ]; then
          cat \(FormatRunner.shellSingleQuoted(dir.appendingPathComponent("list.plist").path))
          exit 0
        fi
        if [ "$1" = "list" ]; then
          echo "stub list"
          exit 0
        fi
        if [ "$1" = "unmountDisk" ] || [ "$1" = "eraseDisk" ]; then
          record_stdin "$1"
          exit 0
        fi
        if [ "$1" = "zeroDisk" ] || [ "$1" = "secureErase" ]; then
          record_stdin "$1"
          cat \(FormatRunner.shellSingleQuoted(zeroPath.path))
          touch \(FormatRunner.shellSingleQuoted(zeroedFlag.path))
          exit \(zeroStatus)
        fi
        if [ "$1" = "partitionDisk" ]; then
          record_stdin "$1"
          echo partitioned > \(FormatRunner.shellSingleQuoted(marker.path))
          exit 0
        fi
        echo "unexpected diskutil $*" >&2
        exit 1
        """
        try stubBody.write(to: stub, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: stub.path)

        let scriptURL = dir.appendingPathComponent("wipeout.sh")
        let logURL = dir.appendingPathComponent("wipeout.log")
        try FormatRunner.scriptBody(diskutilPath: stub.path).write(to: scriptURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)

        var env = FormatRunner.scriptEnvironment(
            disk: disk,
            fs: .exfat,
            volumeName: "USB",
            dryRun: false,
            deepWipe: true,
            scheme: "MBR",
            logPath: logURL.path
        )
        env["PATH"] = dir.path + ":/usr/bin:/bin:/usr/sbin"
        let result = shell("/bin/bash", [scriptURL.path], environment: env)
        let log = (try? String(contentsOf: logURL, encoding: .utf8)) ?? ""
        let stdinLog = (try? String(contentsOf: stdinPath, encoding: .utf8)) ?? ""
        return (result.status, log, FileManager.default.fileExists(atPath: marker.path), stdinLog)
    }

    func testEjectTreatsDiskVanishingMidEjectAsEjected() throws {
        XCTAssertEqual(
            FormatRunner.ejectResolution(exitOK: false, diskPresent: false, blocker: "mds"),
            .ejected
        )
        XCTAssertEqual(
            FormatRunner.ejectResolution(exitOK: true, diskPresent: true, blocker: nil),
            .ejected
        )
        XCTAssertEqual(
            FormatRunner.ejectResolution(exitOK: false, diskPresent: true, blocker: "mds"),
            .failed("mds is using the drive. Quit it, then click Eject again or use Finder.")
        )
        XCTAssertEqual(FormatRunner.blockerName(fromLsof: """
        COMMAND   PID USER   FD   TYPE DEVICE SIZE/OFF NODE NAME
        mds       412 andy  txt    REG   1,16     1234  99 /Volumes/USB
        """), "mds")
        XCTAssertLessThanOrEqual(FormatRunner.ejectRetryBudget, 5)
        XCTAssertTrue(FormatRunner.diskDevicePresent("disk0"))
        XCTAssertFalse(FormatRunner.diskDevicePresent("disk9999"))
        let mounts = FormatRunner.currentMountPoints(
            wholeDisk: "disk5",
            listPlist: try fixture("datatraveler-after-list.plist")
        ) { ident in
            ident == "disk5s1" ? "/Volumes/USB" : nil
        }
        XCTAssertEqual(mounts, ["/Volumes/USB"])
        XCTAssertFalse(mounts.contains("/Volumes/UNTITLED"))
    }

    func testEjectLooksUpAPFSVolumesOnSynthesizedContainers() throws {
        let list = try fixture("vm-list-all.plist")
        let mounts = FormatRunner.currentMountPoints(
            wholeDisk: "disk0",
            listPlist: list
        ) { _ in nil }
        XCTAssertTrue(mounts.contains("/"), "mounts: \(mounts)")
        XCTAssertTrue(mounts.contains("/System/Volumes/Preboot"), "mounts: \(mounts)")
        XCTAssertFalse(mounts.contains("/Volumes/UNTITLED"))

        let usbOnly = FormatRunner.currentMountPoints(
            wholeDisk: "disk5",
            listPlist: try fixture("datatraveler-after-list.plist")
        ) { ident in
            ident == "disk5s1" ? "/Volumes/USB" : nil
        }
        XCTAssertEqual(usbOnly, ["/Volumes/USB"])
    }

    func testConfirmDialogDismissesWhenSelectedDriveDisappears() throws {
        let disks = DiskScanner.scan(
            listPlist: try fixture("usb-list.plist"),
            infoPlists: [
                "disk4": try fixture("usb-disk4-info.plist"),
                "disk6": try fixture("internal-sd-disk6-info.plist"),
            ],
            bootMountPlists: []
        )
        XCTAssertFalse(EraseConfirmation.shouldDismiss(selectedID: "disk4", disks: disks))
        XCTAssertTrue(EraseConfirmation.shouldDismiss(selectedID: "disk4", disks: []))
        XCTAssertTrue(EraseConfirmation.shouldDismiss(selectedID: "", disks: disks))
        XCTAssertEqual(
            EraseConfirmation.driveChangedMessage,
            "Drive changed or removed. Nothing was erased."
        )
    }

    private func parsedDisk(protocolName: String, removable: Bool, ejectable: Bool) throws -> Disk {
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>BusProtocol</key><string>\(protocolName)</string>
            <key>Internal</key><true/>
            <key>RemovableMedia</key><\(removable ? "true" : "false")/>
            <key>Ejectable</key><\(ejectable ? "true" : "false")/>
            <key>MediaName</key><string>Eligibility Media</string>
            <key>DiskUUID</key><string>AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE</string>
            <key>Size</key><integer>8000000000</integer>
            <key>VirtualOrPhysical</key><string>Physical</string>
        </dict>
        </plist>
        """
        let data = try XCTUnwrap(xml.data(using: .utf8))
        return try XCTUnwrap(DiskScanner.disk(from: data, ident: "disk8", volumes: [], bootWholes: []))
    }

    func testWeakSerialScriptUsesRegistryVendorWhenDiskutilHasNone() throws {
        let plistDisk = try XCTUnwrap(DiskScanner.disk(
            from: try fixture("weak-usb-no-vendor-info.plist"),
            ident: "disk5",
            volumes: [],
            bootWholes: []
        ))
        XCTAssertEqual(plistDisk.vendor, "")
        XCTAssertTrue(plistDisk.hasWeakIdentity)

        // The app resolves vendor from IORegistry when diskutil publishes none.
        let resolved = Disk(
            id: plistDisk.id,
            mediaName: plistDisk.mediaName,
            sizeBytes: plistDisk.sizeBytes,
            busProtocol: plistDisk.busProtocol,
            isInternal: plistDisk.isInternal,
            isRemovable: plistDisk.isRemovable,
            isEjectable: plistDisk.isEjectable,
            isSolidState: plistDisk.isSolidState,
            isBootDisk: plistDisk.isBootDisk,
            volumeNames: plistDisk.volumeNames,
            category: plistDisk.category,
            diskUUID: plistDisk.diskUUID,
            mediaUUID: plistDisk.mediaUUID,
            serial: plistDisk.serial,
            vendor: "SanDisk",
            model: plistDisk.model
        )

        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("wipeout-vendor-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let infoPath = dir.appendingPathComponent("disk5.plist")
        try fixture("weak-usb-no-vendor-info.plist").write(to: infoPath)
        try wholeDiskListPlist(["disk5"]).write(to: dir.appendingPathComponent("list.plist"))
        let stub = dir.appendingPathComponent("diskutil")
        let stubBody = """
        #!/bin/bash
        if [ "$1" = "info" ] && [ "$2" = "-plist" ]; then
          if [ "$3" = "/dev/disk5" ] || [ "$3" = "disk5" ]; then
            cat \(FormatRunner.shellSingleQuoted(infoPath.path))
            exit 0
          fi
          exit 1
        fi
        if [ "$1" = "list" ] && [ "$2" = "-plist" ]; then
          cat \(FormatRunner.shellSingleQuoted(dir.appendingPathComponent("list.plist").path))
          exit 0
        fi
        if [ "$1" = "list" ]; then
          echo "stub list"
          exit 0
        fi
        echo "unexpected diskutil $*" >&2
        exit 1
        """
        try stubBody.write(to: stub, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: stub.path)

        let helper = dir.appendingPathComponent("wipeout-id")
        let helperBody = """
        #!/bin/bash
        if [ "$1" = "vendor" ]; then
          echo SanDisk
          exit 0
        fi
        echo 12345678ACF2
        """
        try helperBody.write(to: helper, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: helper.path)

        let scriptURL = dir.appendingPathComponent("wipeout.sh")
        let logURL = dir.appendingPathComponent("wipeout.log")
        try FormatRunner.scriptBody(diskutilPath: stub.path).write(to: scriptURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)

        var env = FormatRunner.scriptEnvironment(
            disk: resolved,
            fs: .exfat,
            volumeName: "USB",
            dryRun: true,
            deepWipe: false,
            scheme: "MBR",
            logPath: logURL.path
        )
        env["WIPEOUT_ID_HELPER"] = helper.path
        XCTAssertEqual(env["WIPEOUT_WEAK"], "1")
        XCTAssertEqual(env["WIPEOUT_VENDOR"], "SanDisk")

        let result = shell("/bin/bash", [scriptURL.path], environment: env)
        let log = (try? String(contentsOf: logURL, encoding: .utf8)) ?? ""
        XCTAssertEqual(result.status, 0, "status \(result.status) log:\n\(log)\nstderr:\n\(result.err)")
        XCTAssertFalse(log.contains("is not the same device that was selected."), log)
        XCTAssertTrue(FormatRunner.scriptBody().contains("\"$WIPEOUT_ID_HELPER\" vendor"))
    }

    func testVendorKeysUseTheLiveUSBRegistryNames() throws {
        XCTAssertEqual(
            DiskScanner.vendorFromInfo(["USB Vendor Name": "SanDisk"]),
            "SanDisk"
        )
        XCTAssertEqual(
            DiskScanner.vendorFromInfo(["kUSBVendorString": "SanDisk"]),
            "SanDisk"
        )
        let strong = try XCTUnwrap(DiskScanner.disk(
            from: try fixture("duplicate-strong-disk5-info.plist"),
            ident: "disk5",
            volumes: [],
            bootWholes: []
        ))
        XCTAssertEqual(strong.vendor, "SanDisk")
        let weak = try XCTUnwrap(DiskScanner.disk(
            from: try fixture("duplicate-weak-disk6-info.plist"),
            ident: "disk6",
            volumes: [],
            bootWholes: []
        ))
        XCTAssertEqual(weak.vendor, "SanDisk")
    }

    func testSameStrongSerialOnTwoDisksBlocksBoth() throws {
        let disks = DiskScanner.scan(
            listPlist: try fixture("duplicate-pair-list.plist"),
            infoPlists: [
                "disk5": try fixture("duplicate-strong-disk5-info.plist"),
                "disk6": try fixture("duplicate-strong-disk6-info.plist"),
            ],
            bootMountPlists: []
        )
        XCTAssertEqual(disks.map(\.id), ["disk5", "disk6"])
        XCTAssertTrue(disks.allSatisfy(\.isDuplicateIdentity))
        XCTAssertTrue(disks.allSatisfy { !$0.canWipe })
        XCTAssertTrue(disks.allSatisfy { $0.detailLine.contains(DiskScanner.duplicateIdentityMessage) })
        XCTAssertEqual(
            DiskScanner.verifyTarget(
                disks[0],
                infoData: try fixture("duplicate-strong-disk5-info.plist"),
                bootWholes: [],
                liveSerial: "USBSTICKSERIAL01"
            ),
            DiskScanner.duplicateIdentityMessage
        )
        XCTAssertEqual(
            DiskScanner.duplicateIdentityRefusal(disks[0], among: disks),
            DiskScanner.duplicateIdentityMessage
        )
    }

    func testWeakSerialWithSameModelAndSizeBlocksBoth() throws {
        let disks = DiskScanner.scan(
            listPlist: try fixture("duplicate-pair-list.plist"),
            infoPlists: [
                "disk5": try fixture("duplicate-weak-disk5-info.plist"),
                "disk6": try fixture("duplicate-weak-disk6-info.plist"),
            ],
            bootMountPlists: []
        )
        XCTAssertTrue(disks.allSatisfy(\.hasWeakIdentity))
        XCTAssertTrue(disks.allSatisfy(\.isDuplicateIdentity))
        XCTAssertTrue(disks.allSatisfy { !$0.canWipe })
        XCTAssertEqual(
            DiskScanner.duplicateIdentityRefusal(disks[1], among: disks),
            DiskScanner.duplicateIdentityMessage
        )
    }

    func testRemovingOneDuplicateLeavesTheOtherUsable() throws {
        let pair = DiskScanner.scan(
            listPlist: try fixture("duplicate-pair-list.plist"),
            infoPlists: [
                "disk5": try fixture("duplicate-strong-disk5-info.plist"),
                "disk6": try fixture("duplicate-strong-disk6-info.plist"),
            ],
            bootMountPlists: []
        )
        XCTAssertTrue(pair.allSatisfy(\.isDuplicateIdentity))

        let remainingList = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>AllDisksAndPartitions</key>
            <array>
                <dict>
                    <key>DeviceIdentifier</key>
                    <string>disk5</string>
                    <key>Partitions</key>
                    <array/>
                </dict>
            </array>
            <key>WholeDisks</key>
            <array>
                <string>disk5</string>
            </array>
        </dict>
        </plist>
        """.data(using: .utf8)!
        let remaining = DiskScanner.scan(
            listPlist: remainingList,
            infoPlists: ["disk5": try fixture("duplicate-strong-disk5-info.plist")],
            bootMountPlists: []
        )
        XCTAssertEqual(remaining.map(\.id), ["disk5"])
        XCTAssertFalse(remaining[0].isDuplicateIdentity)
        XCTAssertTrue(remaining[0].canWipe)
        XCTAssertFalse(remaining[0].detailLine.contains(DiskScanner.duplicateIdentityMessage))
        XCTAssertNil(DiskScanner.duplicateIdentityRefusal(remaining[0], among: remaining))
        XCTAssertNil(DiskScanner.verifyTarget(
            remaining[0],
            infoData: try fixture("duplicate-strong-disk5-info.plist"),
            bootWholes: [],
            liveSerial: "USBSTICKSERIAL01"
        ))
    }

    func testDuplicateArrivingBeforeConfirmRefusesTheErase() throws {
        let selected = try XCTUnwrap(DiskScanner.disk(
            from: try fixture("duplicate-strong-disk5-info.plist"),
            ident: "disk5",
            volumes: [],
            bootWholes: []
        ))
        XCTAssertFalse(selected.isDuplicateIdentity)
        XCTAssertTrue(selected.canWipe)
        XCTAssertFalse(EraseConfirmation.shouldRefuseDuplicate(selectedID: "disk5", disks: [selected]))

        let afterArrival = DiskScanner.scan(
            listPlist: try fixture("duplicate-pair-list.plist"),
            infoPlists: [
                "disk5": try fixture("duplicate-strong-disk5-info.plist"),
                "disk6": try fixture("duplicate-strong-disk6-info.plist"),
            ],
            bootMountPlists: []
        )
        XCTAssertTrue(EraseConfirmation.shouldRefuseDuplicate(selectedID: "disk5", disks: afterArrival))
        XCTAssertEqual(
            DiskScanner.duplicateIdentityRefusal(selected, among: afterArrival),
            DiskScanner.duplicateIdentityMessage
        )
    }

    func testScriptRefusesIORegistryOnlyDuplicateSerials() throws {
        let plistDisk = try XCTUnwrap(DiskScanner.disk(
            from: try fixture("ioreg-dup-disk5-info.plist"),
            ident: "disk5",
            volumes: [],
            bootWholes: []
        ))
        XCTAssertEqual(plistDisk.serial, "")

        let resolved = Disk(
            id: plistDisk.id,
            mediaName: plistDisk.mediaName,
            sizeBytes: plistDisk.sizeBytes,
            busProtocol: plistDisk.busProtocol,
            isInternal: plistDisk.isInternal,
            isRemovable: plistDisk.isRemovable,
            isEjectable: plistDisk.isEjectable,
            isSolidState: plistDisk.isSolidState,
            isBootDisk: plistDisk.isBootDisk,
            volumeNames: plistDisk.volumeNames,
            category: plistDisk.category,
            diskUUID: plistDisk.diskUUID,
            mediaUUID: plistDisk.mediaUUID,
            serial: "USBSTICKSERIAL01",
            vendor: plistDisk.vendor,
            model: plistDisk.model
        )

        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("wipeout-ioreg-dup-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let info5 = dir.appendingPathComponent("disk5.plist")
        let info6 = dir.appendingPathComponent("disk6.plist")
        try fixture("ioreg-dup-disk5-info.plist").write(to: info5)
        try fixture("ioreg-dup-disk6-info.plist").write(to: info6)
        try wholeDiskListPlist(["disk5", "disk6"]).write(to: dir.appendingPathComponent("list.plist"))

        let stub = dir.appendingPathComponent("diskutil")
        let stubBody = """
        #!/bin/bash
        if [ "$1" = "info" ] && [ "$2" = "-plist" ]; then
          if [ "$3" = "/dev/disk5" ] || [ "$3" = "disk5" ]; then
            cat \(FormatRunner.shellSingleQuoted(info5.path))
            exit 0
          fi
          if [ "$3" = "/dev/disk6" ] || [ "$3" = "disk6" ]; then
            cat \(FormatRunner.shellSingleQuoted(info6.path))
            exit 0
          fi
          exit 1
        fi
        if [ "$1" = "list" ] && [ "$2" = "-plist" ]; then
          cat \(FormatRunner.shellSingleQuoted(dir.appendingPathComponent("list.plist").path))
          exit 0
        fi
        if [ "$1" = "list" ]; then
          echo "stub list"
          exit 0
        fi
        echo "unexpected diskutil $*" >&2
        exit 1
        """
        try stubBody.write(to: stub, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: stub.path)

        let helper = dir.appendingPathComponent("wipeout-id")
        let helperBody = """
        #!/bin/bash
        if [ "$1" = "vendor" ]; then
          echo SanDisk
          exit 0
        fi
        echo USBSTICKSERIAL01
        """
        try helperBody.write(to: helper, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: helper.path)

        let scriptURL = dir.appendingPathComponent("wipeout.sh")
        let logURL = dir.appendingPathComponent("wipeout.log")
        try FormatRunner.scriptBody(diskutilPath: stub.path).write(to: scriptURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)

        var env = FormatRunner.scriptEnvironment(
            disk: resolved,
            fs: .exfat,
            volumeName: "USB",
            dryRun: true,
            deepWipe: false,
            scheme: "MBR",
            logPath: logURL.path
        )
        env["WIPEOUT_ID_HELPER"] = helper.path
        XCTAssertEqual(env["WIPEOUT_SERIAL"], "USBSTICKSERIAL01")

        let result = shell("/bin/bash", [scriptURL.path], environment: env)
        let log = (try? String(contentsOf: logURL, encoding: .utf8)) ?? ""
        XCTAssertEqual(result.status, 25, "status \(result.status) log:\n\(log)\nstderr:\n\(result.err)")
        XCTAssertTrue(log.contains(DiskScanner.duplicateIdentityMessage), log)
        XCTAssertTrue(FormatRunner.scriptBody().contains("\"$WIPEOUT_ID_HELPER\" \"$name\" \"$protocol\""))
    }

    func testScriptTreatsZeroSerialLikeTheAppAndFallsBackToIORegistry() throws {
        XCTAssertEqual(
            DiskScanner.serialFromInfo(["SerialNumber": "00000000", "USB Serial Number": "USBSTICKSERIAL01"]),
            "USBSTICKSERIAL01"
        )
        XCTAssertEqual(DiskScanner.usableSerial("00000000"), "")
        XCTAssertTrue(DiskScanner.isWeakSerial("00000000"))

        let plistDisk = try XCTUnwrap(DiskScanner.disk(
            from: try fixture("zero-serial-disk5-info.plist"),
            ident: "disk5",
            volumes: [],
            bootWholes: []
        ))
        XCTAssertEqual(plistDisk.serial, "")

        let resolved = Disk(
            id: plistDisk.id,
            mediaName: plistDisk.mediaName,
            sizeBytes: plistDisk.sizeBytes,
            busProtocol: plistDisk.busProtocol,
            isInternal: plistDisk.isInternal,
            isRemovable: plistDisk.isRemovable,
            isEjectable: plistDisk.isEjectable,
            isSolidState: plistDisk.isSolidState,
            isBootDisk: plistDisk.isBootDisk,
            volumeNames: plistDisk.volumeNames,
            category: plistDisk.category,
            diskUUID: plistDisk.diskUUID,
            mediaUUID: plistDisk.mediaUUID,
            serial: "USBSTICKSERIAL01",
            vendor: plistDisk.vendor,
            model: plistDisk.model
        )

        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("wipeout-zero-serial-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let info5 = dir.appendingPathComponent("disk5.plist")
        let info6 = dir.appendingPathComponent("disk6.plist")
        try fixture("zero-serial-disk5-info.plist").write(to: info5)
        try fixture("zero-serial-disk6-info.plist").write(to: info6)
        try wholeDiskListPlist(["disk5", "disk6"]).write(to: dir.appendingPathComponent("list.plist"))

        let stub = dir.appendingPathComponent("diskutil")
        let stubBody = """
        #!/bin/bash
        if [ "$1" = "info" ] && [ "$2" = "-plist" ]; then
          if [ "$3" = "/dev/disk5" ] || [ "$3" = "disk5" ]; then
            cat \(FormatRunner.shellSingleQuoted(info5.path))
            exit 0
          fi
          if [ "$3" = "/dev/disk6" ] || [ "$3" = "disk6" ]; then
            cat \(FormatRunner.shellSingleQuoted(info6.path))
            exit 0
          fi
          exit 1
        fi
        if [ "$1" = "list" ] && [ "$2" = "-plist" ]; then
          cat \(FormatRunner.shellSingleQuoted(dir.appendingPathComponent("list.plist").path))
          exit 0
        fi
        if [ "$1" = "list" ]; then
          echo "stub list"
          exit 0
        fi
        echo "unexpected diskutil $*" >&2
        exit 1
        """
        try stubBody.write(to: stub, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: stub.path)

        let helper = dir.appendingPathComponent("wipeout-id")
        let helperBody = """
        #!/bin/bash
        if [ "$1" = "vendor" ]; then
          echo SanDisk
          exit 0
        fi
        echo USBSTICKSERIAL01
        """
        try helperBody.write(to: helper, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: helper.path)

        let scriptURL = dir.appendingPathComponent("wipeout.sh")
        let logURL = dir.appendingPathComponent("wipeout.log")
        try FormatRunner.scriptBody(diskutilPath: stub.path).write(to: scriptURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)

        var env = FormatRunner.scriptEnvironment(
            disk: resolved,
            fs: .exfat,
            volumeName: "USB",
            dryRun: true,
            deepWipe: false,
            scheme: "MBR",
            logPath: logURL.path
        )
        env["WIPEOUT_ID_HELPER"] = helper.path

        let result = shell("/bin/bash", [scriptURL.path], environment: env)
        let log = (try? String(contentsOf: logURL, encoding: .utf8)) ?? ""
        XCTAssertEqual(result.status, 25, "status \(result.status) log:\n\(log)\nstderr:\n\(result.err)")
        XCTAssertTrue(log.contains(DiskScanner.duplicateIdentityMessage), log)
        let script = FormatRunner.scriptBody()
        for key in DiskScanner.diskutilSerialKeys {
            XCTAssertTrue(script.contains(key), key)
        }
    }

    func testFailedDiskListingRefusesTheDuplicateCheck() throws {
        let selected = try XCTUnwrap(DiskScanner.disk(
            from: try fixture("duplicate-strong-disk5-info.plist"),
            ident: "disk5",
            volumes: [],
            bootWholes: []
        ))
        XCTAssertEqual(
            DiskScanner.duplicateIdentityRefusal(selected, listing: nil),
            DiskScanner.listingFailedMessage
        )
        XCTAssertNil(DiskScanner.duplicateIdentityRefusal(selected, listing: [selected]))
    }

    func testUnreadableDiskInfoFailsTheListingClosed() throws {
        let list = try fixture("duplicate-pair-list.plist")
        let disk5 = try fixture("duplicate-strong-disk5-info.plist")
        let disk6 = try fixture("duplicate-strong-disk6-info.plist")
        XCTAssertNotNil(DiskScanner.completeScan(
            listPlist: list,
            infoPlists: ["disk5": disk5, "disk6": disk6],
            bootMountPlists: []
        ))
        XCTAssertNil(DiskScanner.completeScan(
            listPlist: list,
            infoPlists: ["disk5": disk5],
            bootMountPlists: []
        ))
        XCTAssertNil(DiskScanner.completeScan(
            listPlist: list,
            infoPlists: ["disk5": disk5, "disk6": Data("not a plist".utf8)],
            bootMountPlists: []
        ))
        XCTAssertEqual(
            DiskScanner.unreadableDiskMessage,
            "Could not read a connected drive. Nothing was erased."
        )
    }

    func testListingFailureAfterEraseSaysTheDiskMayBePartlyErased() throws {
        let before = try runDuplicateScript(listMode: .fail)
        XCTAssertEqual(before.status, 25, "status \(before.status) log:\n\(before.log)")
        XCTAssertTrue(before.log.contains("Nothing was erased."), before.log)
        XCTAssertFalse(before.log.contains("partly erased"), before.log)

        let after = try runDuplicateScript(listMode: .failAfterErase)
        XCTAssertEqual(after.status, 25, "status \(after.status) log:\n\(after.log)")
        XCTAssertTrue(after.log.contains("The disk may be partly erased."), after.log)
        XCTAssertTrue(after.log.contains("Click Rescan, then run the format again."), after.log)
        XCTAssertFalse(after.log.contains("Nothing was erased."), after.log)
        XCTAssertFalse(after.zeroed)
        XCTAssertFalse(after.partitioned)
    }

    func testElevatedRetryKeepsTheEraseStartedFlag() throws {
        let first = try runDuplicateScript(listMode: .failAfterErase, keepDirectory: true)
        XCTAssertEqual(first.status, 25, "status \(first.status) log:\n\(first.log)")
        XCTAssertTrue(first.log.contains("The disk may be partly erased."), first.log)
        let flag = FormatRunner.eraseStartedFlagURL(logPath: first.logPath)
        XCTAssertTrue(FileManager.default.fileExists(atPath: flag.path))

        let retry = try runDuplicateScript(
            listMode: .fail,
            existingDirectory: first.directory
        )
        XCTAssertEqual(retry.status, 25, "status \(retry.status) log:\n\(retry.log)")
        XCTAssertTrue(retry.log.contains("The disk may be partly erased."), retry.log)
        XCTAssertTrue(retry.log.contains("Click Rescan, then run the format again."), retry.log)
        XCTAssertFalse(retry.log.contains("Nothing was erased."), retry.log)
        try? FileManager.default.removeItem(at: first.directory)
    }

    func testScriptRefusesWhenAnotherDiskInfoIsUnreadable() throws {
        let unreadable = try runDuplicateScript(listMode: .unreadableSibling)
        XCTAssertEqual(unreadable.status, 25, "status \(unreadable.status) log:\n\(unreadable.log)")
        XCTAssertTrue(unreadable.log.contains("could not read a connected drive"), unreadable.log)
        XCTAssertFalse(unreadable.zeroed)
        XCTAssertFalse(unreadable.partitioned)

        let garbage = try runDuplicateScript(listMode: .unparseableSibling)
        XCTAssertEqual(garbage.status, 25, "status \(garbage.status) log:\n\(garbage.log)")
        XCTAssertTrue(garbage.log.contains("could not read a connected drive"), garbage.log)
        XCTAssertFalse(garbage.zeroed)
        XCTAssertFalse(garbage.partitioned)
    }

    func testScriptRefusesWhenDiskListingFails() throws {
        let result = try runDuplicateScript(listMode: .fail)
        XCTAssertEqual(result.status, 25, "status \(result.status) log:\n\(result.log)")
        XCTAssertTrue(result.log.contains("could not list connected drives"), result.log)
        XCTAssertFalse(result.partitioned)
        XCTAssertFalse(result.zeroed)
    }

    func testScriptRefusesDuplicateBeforeZeroPassAndPartition() throws {
        let before = try runDuplicateScript(listMode: .duplicateAlways)
        XCTAssertEqual(before.status, 25, "status \(before.status) log:\n\(before.log)")
        XCTAssertTrue(before.log.contains(DiskScanner.duplicateIdentityMessage), before.log)
        XCTAssertFalse(before.zeroed)
        XCTAssertFalse(before.partitioned)

        let afterZero = try runDuplicateScript(listMode: .singleThenDuplicate)
        XCTAssertEqual(afterZero.status, 25, "status \(afterZero.status) log:\n\(afterZero.log)")
        XCTAssertTrue(afterZero.log.contains(DiskScanner.duplicateIdentityMessage), afterZero.log)
        XCTAssertTrue(afterZero.zeroed)
        XCTAssertFalse(afterZero.partitioned)

        let script = FormatRunner.scriptBody()
        XCTAssertTrue(script.contains("refuse_duplicates"))
        let zeroRange = try XCTUnwrap(script.range(of: "secureErase 0"))
        let partitionRange = try XCTUnwrap(script.range(of: "partitionDisk"))
        let lastVerifyBeforeZero = script[..<zeroRange.lowerBound].range(of: "verify_target", options: .backwards)
        let lastVerifyBeforePartition = script[..<partitionRange.lowerBound].range(of: "verify_target", options: .backwards)
        XCTAssertNotNil(lastVerifyBeforeZero)
        XCTAssertNotNil(lastVerifyBeforePartition)
    }

    private enum DuplicateListMode {
        case fail
        case duplicateAlways
        case singleThenDuplicate
        case unreadableSibling
        case unparseableSibling
        case failAfterErase
    }

    private func runDuplicateScript(
        listMode: DuplicateListMode,
        existingDirectory: URL? = nil,
        keepDirectory: Bool = false,
        appendLog: Bool = false
    ) throws -> (status: Int32, log: String, partitioned: Bool, zeroed: Bool, directory: URL, logPath: String) {
        let disk = try XCTUnwrap(DiskScanner.disk(
            from: try fixture("duplicate-strong-disk5-info.plist"),
            ident: "disk5",
            volumes: [],
            bootWholes: []
        ))
        let dir = existingDirectory ?? FileManager.default.temporaryDirectory
            .appendingPathComponent("wipeout-dup-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer {
            if !keepDirectory && existingDirectory == nil {
                try? FileManager.default.removeItem(at: dir)
            }
        }

        let info5 = dir.appendingPathComponent("disk5.plist")
        let info6 = dir.appendingPathComponent("disk6.plist")
        try fixture("duplicate-strong-disk5-info.plist").write(to: info5)
        try fixture("duplicate-strong-disk6-info.plist").write(to: info6)
        try wholeDiskListPlist(["disk5"]).write(to: dir.appendingPathComponent("list-one.plist"))
        try wholeDiskListPlist(["disk5", "disk6"]).write(to: dir.appendingPathComponent("list-two.plist"))
        let marker = dir.appendingPathComponent("partitioned")
        let zeroedFlag = dir.appendingPathComponent("zeroed")
        let erasedFlag = dir.appendingPathComponent("erased")
        let stub = dir.appendingPathComponent("diskutil")
        let listModeValue: String
        switch listMode {
        case .fail: listModeValue = "fail"
        case .duplicateAlways: listModeValue = "duplicate"
        case .singleThenDuplicate: listModeValue = "later"
        case .unreadableSibling: listModeValue = "unreadable"
        case .unparseableSibling: listModeValue = "unparseable"
        case .failAfterErase: listModeValue = "fail-after-erase"
        }
        let stubBody = """
        #!/bin/bash
        if [ "$1" = "info" ] && [ "$2" = "-plist" ]; then
          if [ "$3" = "/dev/disk5" ] || [ "$3" = "disk5" ]; then
            cat \(FormatRunner.shellSingleQuoted(info5.path))
            exit 0
          fi
          if [ "$3" = "/dev/disk6" ] || [ "$3" = "disk6" ]; then
            if [ "\(listModeValue)" = "unreadable" ]; then
              exit 1
            fi
            if [ "\(listModeValue)" = "unparseable" ]; then
              echo "not a plist"
              exit 0
            fi
            cat \(FormatRunner.shellSingleQuoted(info6.path))
            exit 0
          fi
          exit 1
        fi
        if [ "$1" = "list" ] && [ "$2" = "-plist" ]; then
          if [ "\(listModeValue)" = "fail" ]; then
            exit 1
          fi
          if [ "\(listModeValue)" = "fail-after-erase" ] && [ -f \(FormatRunner.shellSingleQuoted(erasedFlag.path)) ]; then
            exit 1
          fi
          if [ "\(listModeValue)" = "duplicate" ] || [ "\(listModeValue)" = "unreadable" ] || [ "\(listModeValue)" = "unparseable" ] || { [ "\(listModeValue)" = "later" ] && [ -f \(FormatRunner.shellSingleQuoted(zeroedFlag.path)) ]; }; then
            cat \(FormatRunner.shellSingleQuoted(dir.appendingPathComponent("list-two.plist").path))
          else
            cat \(FormatRunner.shellSingleQuoted(dir.appendingPathComponent("list-one.plist").path))
          fi
          exit 0
        fi
        if [ "$1" = "list" ]; then
          echo "stub list"
          exit 0
        fi
        if [ "$1" = "unmountDisk" ]; then
          exit 0
        fi
        if [ "$1" = "eraseDisk" ]; then
          touch \(FormatRunner.shellSingleQuoted(erasedFlag.path))
          exit 0
        fi
        if [ "$1" = "zeroDisk" ] || [ "$1" = "secureErase" ]; then
          cat >/dev/null
          echo "Finished erase on disk5"
          touch \(FormatRunner.shellSingleQuoted(zeroedFlag.path))
          exit 0
        fi
        if [ "$1" = "partitionDisk" ]; then
          echo partitioned > \(FormatRunner.shellSingleQuoted(marker.path))
          exit 0
        fi
        echo "unexpected diskutil $*" >&2
        exit 1
        """
        try stubBody.write(to: stub, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: stub.path)

        let scriptURL = dir.appendingPathComponent("wipeout.sh")
        let logURL = dir.appendingPathComponent("wipeout.log")
        try FormatRunner.scriptBody(diskutilPath: stub.path).write(to: scriptURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)

        var env = FormatRunner.scriptEnvironment(
            disk: disk,
            fs: .exfat,
            volumeName: "USB",
            dryRun: false,
            deepWipe: true,
            scheme: "MBR",
            logPath: logURL.path
        )
        env["PATH"] = dir.path + ":/usr/bin:/bin:/usr/sbin"
        let result = shell("/bin/bash", [scriptURL.path], environment: env)
        let log = (try? String(contentsOf: logURL, encoding: .utf8)) ?? ""
        return (
            result.status,
            log,
            FileManager.default.fileExists(atPath: marker.path),
            FileManager.default.fileExists(atPath: zeroedFlag.path),
            dir,
            logURL.path
        )
    }

    func testSDCardZeroPassEstimateIncludesTheMeasured331Seconds() throws {
        let sd = try XCTUnwrap(DiskScanner.disk(
            from: try fixture("builtin-sd-reader-disk4-info.plist"),
            ident: "disk4",
            volumes: [],
            bootWholes: []
        ))
        XCTAssertEqual(sd.sizeBytes, 1_990_000_000)
        XCTAssertTrue(sd.isSDCard)
        let range = try XCTUnwrap(DeepWipeEstimate.secondsRange(for: sd))
        XCTAssertLessThanOrEqual(range.min, 331)
        XCTAssertGreaterThanOrEqual(range.max, 331)
        XCTAssertTrue(DeepWipeEstimate.contains(331, disk: sd))
        let text = try XCTUnwrap(DeepWipeEstimate.dialogText(for: sd))
        XCTAssertTrue(text.contains("estimate"), text)
        XCTAssertTrue(text.contains("–"), text)
        XCTAssertFalse(text.contains("USB 3"), text)
        XCTAssertFalse(text.contains("roughly 1 min"), text)
    }

    func testUSBEstimateIsARangeAndUnknownMediaOmitsTheEstimate() throws {
        let usb = try XCTUnwrap(DiskScanner.disk(
            from: try fixture("usb-disk4-info.plist"),
            ident: "disk4",
            volumes: [],
            bootWholes: []
        ))
        let text = try XCTUnwrap(DeepWipeEstimate.dialogText(for: usb))
        XCTAssertTrue(text.contains("estimate"), text)
        XCTAssertTrue(text.contains("–"), text)

        let other = Disk(
            id: "disk9",
            mediaName: "Thunderbolt Enclosure",
            sizeBytes: 500_000_000_000,
            busProtocol: "Thunderbolt",
            isInternal: false,
            isRemovable: true,
            isEjectable: true,
            isSolidState: true,
            isBootDisk: false,
            volumeNames: [],
            category: .externalOther,
            diskUUID: "TB-UUID",
            mediaUUID: "",
            serial: "TB123"
        )
        XCTAssertNil(DeepWipeEstimate.dialogText(for: other))
        XCTAssertNil(DeepWipeEstimate.secondsRange(for: other))
    }

    func testZeroPassPromptIsRemovedAndStartedEraseStaysOnItsOwnLine() {
        XCTAssertEqual(
            ZeroPassOutput.consoleLines(from: "Proceed? (y/N) Started erase on disk4"),
            ["Started erase on disk4"]
        )
        XCTAssertEqual(
            ZeroPassOutput.consoleLines(from: "Proceed? (y/N) Started erase on disk4 (UNTITLED)"),
            ["Started erase on disk4 (UNTITLED)"]
        )
        XCTAssertEqual(ZeroPassOutput.consoleLines(from: "Proceed? (y/N) "), [])
        XCTAssertEqual(
            ZeroPassOutput.consoleLines(from: "Finished erase on disk4"),
            ["Finished erase on disk4"]
        )
        XCTAssertTrue(FormatRunner.zeroPassSucceeded(
            exitCode: 0,
            output: "Proceed? (y/N) Started erase on disk4\nFinished erase on disk4\n",
            target: "disk4"
        ))
    }

    func testSDFilesystemDefaultsAndConfirmationDetails() throws {
        let small = try XCTUnwrap(DiskScanner.disk(
            from: try fixture("builtin-sd-reader-disk4-info.plist"),
            ident: "disk4",
            volumes: ["UNTITLED"],
            bootWholes: []
        ))
        XCTAssertEqual(FormatDefaults.filesystem(for: small), .fat32)

        let large = Disk(
            id: "disk4",
            mediaName: "Built In SDXC Reader",
            sizeBytes: 64_000_000_000,
            busProtocol: "Secure Digital",
            isInternal: true,
            isRemovable: true,
            isEjectable: true,
            isSolidState: false,
            isBootDisk: false,
            volumeNames: [],
            category: .sdCard,
            diskUUID: "",
            mediaUUID: "",
            serial: "SDSERIAL64"
        )
        XCTAssertEqual(FormatDefaults.filesystem(for: large), .exfat)

        let usb = try XCTUnwrap(DiskScanner.disk(
            from: try fixture("usb-disk4-info.plist"),
            ident: "disk4",
            volumes: [],
            bootWholes: []
        ))
        XCTAssertEqual(FormatDefaults.filesystem(for: usb), .exfat)

        let message = EraseConfirmation.message(
            disk: small,
            fs: .fat32,
            volumeName: "SD",
            scheme: "MBR",
            filesystemType: "MS-DOS FAT32",
            deepWipe: true
        )
        XCTAssertTrue(message.contains("Built In SDXC Reader"), message)
        XCTAssertTrue(message.contains(small.sizeString), message)
        XCTAssertTrue(message.contains("Device: disk4"), message)
        XCTAssertTrue(message.contains("FAT32"), message)
        XCTAssertTrue(message.contains("SD"), message)
        XCTAssertTrue(message.contains("estimate"), message)
    }

    func testFormattedVolumeVerifierReportsMatchAndMismatch() throws {
        let info = try XCTUnwrap(plist(try fixture("builtin-sd-fat32-disk4s1-info.plist")))
        let matched = FormattedVolumeVerifier.check(expectedLabel: "UNTITLED", expectedFS: .fat32, info: info)
        XCTAssertTrue(matched.confirmed, matched.line)
        XCTAssertEqual(matched.line, "Verified: UNTITLED mounted as /Volumes/UNTITLED (FAT32).")

        let mismatched = FormattedVolumeVerifier.check(expectedLabel: "SD", expectedFS: .exfat, info: info)
        XCTAssertFalse(mismatched.confirmed)
        XCTAssertTrue(mismatched.line.contains("label is UNTITLED, expected SD"), mismatched.line)
        XCTAssertTrue(mismatched.line.contains("expected exFAT"), mismatched.line)
    }

    func testPostWipeVerifyRequiresTheRecordedDeviceIdentity() throws {
        let recorded = try XCTUnwrap(DiskScanner.disk(
            from: try fixture("usb-disk4-info.plist"),
            ident: "disk4",
            volumes: [],
            bootWholes: []
        ))
        XCTAssertNil(FormattedVolumeVerifier.identityWarning(
            recorded: recorded,
            wholeDiskInfo: try fixture("usb-disk4-info.plist")
        ))

        let swapped = FormattedVolumeVerifier.identityWarning(
            recorded: recorded,
            wholeDiskInfo: try fixture("usb-disk4-swapped-info.plist")
        )
        XCTAssertEqual(
            swapped,
            "Couldn't confirm it's the same drive (it has no serial number). Check the volume in Finder."
        )
        XCTAssertFalse(swapped?.contains("Verified:") == true)

        let unread = FormattedVolumeVerifier.identityWarning(recorded: recorded, wholeDiskInfo: nil)
        XCTAssertEqual(unread, "Not verified: could not read disk4 to confirm it is the same device.")

        let empty = FormattedVolumeVerifier.identityWarning(recorded: recorded, wholeDiskInfo: Data())
        XCTAssertEqual(empty, "Not verified: could not read disk4 to confirm it is the same device.")
    }

    func testFormatSelectionFollowsDeviceDefaultsUntilTheUserEditsTheLabel() throws {
        let usb = try XCTUnwrap(DiskScanner.disk(
            from: try fixture("usb-disk4-info.plist"),
            ident: "disk4",
            volumes: [],
            bootWholes: []
        ))
        let sd = try XCTUnwrap(DiskScanner.disk(
            from: try fixture("builtin-sd-reader-disk4-info.plist"),
            ident: "disk4",
            volumes: [],
            bootWholes: []
        ))

        var state = FormatSelectionState()
        // SwiftUI delivers onChange after the default write, so drive that
        // delayed callback the same way the view does.
        state.applyDeviceDefaults(for: usb)
        state.filesystemDidChange(disk: usb)
        XCTAssertEqual(state.volumeName, "USB")
        XCTAssertEqual(state.fs, .exfat)
        XCTAssertFalse(state.userEditedLabel)

        state.applyDeviceDefaults(for: sd)
        state.filesystemDidChange(disk: sd)
        XCTAssertEqual(state.volumeName, "SD")
        XCTAssertEqual(state.fs, .fat32)
        XCTAssertFalse(state.userEditedLabel)
        XCTAssertTrue(state.fsPickedForIdentity.isEmpty)

        state.volumeName = "PHOTOS"
        XCTAssertTrue(state.userEditedLabel)
        state.applyDeviceDefaults(for: usb)
        state.filesystemDidChange(disk: usb)
        XCTAssertEqual(state.volumeName, "PHOTOS")
        XCTAssertEqual(state.fs, .exfat)

        state.volumeName = ""
        XCTAssertFalse(state.userEditedLabel)
        state.applyDeviceDefaults(for: sd)
        state.filesystemDidChange(disk: sd)
        XCTAssertEqual(state.volumeName, "SD")
        XCTAssertEqual(state.lastAppliedDefault, "SD")
    }

    func testUUIDOnlyIdentityMismatchNeverClaimsAPass() throws {
        let recorded = try XCTUnwrap(DiskScanner.disk(
            from: try fixture("usb-disk4-info.plist"),
            ident: "disk4",
            volumes: [],
            bootWholes: []
        ))
        XCTAssertTrue(recorded.serial.isEmpty)
        XCTAssertFalse(recorded.diskUUID.isEmpty)
        let warning = try XCTUnwrap(FormattedVolumeVerifier.identityWarning(
            recorded: recorded,
            wholeDiskInfo: try fixture("usb-disk4-swapped-info.plist")
        ))
        XCTAssertEqual(
            warning,
            "Couldn't confirm it's the same drive (it has no serial number). Check the volume in Finder."
        )
        XCTAssertFalse(warning.hasPrefix("Verified:"))
    }

    func testJobHelpersForSleepNotificationsAndEmptyRescan() throws {
        XCTAssertTrue(IdleSleepAssertion.shouldHold(dryRun: false))
        XCTAssertFalse(IdleSleepAssertion.shouldHold(dryRun: true))
        XCTAssertEqual(JobNotificationText.success(label: "SD"), "Wipeout finished: SD is ready")
        XCTAssertEqual(JobNotificationText.failure, "Wipeout failed: see the console")

        let usb = try XCTUnwrap(DiskScanner.disk(
            from: try fixture("usb-disk4-info.plist"),
            ident: "disk4",
            volumes: [],
            bootWholes: []
        ))
        let empty = DiskScanner.selectionAfterManualRescan(
            previousID: "",
            previousIdentity: "",
            disks: [usb],
            showInternal: false
        )
        XCTAssertEqual(empty.selectedID, "")
        let kept = DiskScanner.selectionAfterManualRescan(
            previousID: usb.id,
            previousIdentity: usb.identityKey,
            disks: [usb],
            showInternal: false
        )
        XCTAssertEqual(kept.selectedID, "disk4")
        XCTAssertEqual(kept.selectedIdentity, usb.identityKey)
    }
}
