import Foundation

/// SD Association defaults: FAT32 at or below 32 GB, exFAT above that.
enum FormatDefaults {
    static let sdFAT32LimitBytes: Int64 = 32_000_000_000

    /// USB and other non-SD media keep the existing exFAT default.
    static func filesystem(for disk: Disk) -> FSChoice {
        guard disk.isSDCard else { return .exfat }
        return disk.sizeBytes <= sdFAT32LimitBytes ? .fat32 : .exfat
    }

    static let filesystemHint =
        "FAT32 works almost everywhere but caps files at 4 GB. exFAT handles big files. APFS and Mac OS Extended are Mac-only."
}

/// Format picker and volume-label state. A label or filesystem change counts
/// as a user edit only when it differs from the last value the app applied.
struct FormatSelectionState: Equatable {
    var fs: FSChoice = .exfat
    var volumeName: String = "USB"
    var lastAppliedDefault: String = "USB"
    var lastAppliedFilesystemDefault: FSChoice = .exfat
    var fsPickedForIdentity: [String: FSChoice] = [:]

    /// Non-empty and different from the last automatic label.
    var userEditedLabel: Bool {
        !volumeName.isEmpty && volumeName != lastAppliedDefault
    }

    mutating func applyDeviceDefaults(for disk: Disk?) {
        if let disk {
            if let picked = fsPickedForIdentity[disk.identityKey] {
                fs = picked
            } else {
                fs = FormatDefaults.filesystem(for: disk)
            }
            lastAppliedFilesystemDefault = fs
        }
        applyLabelDefaultIfNeeded(disk: disk)
    }

    /// Call after the filesystem picker changes, including the later SwiftUI
    /// update cycle. An automatic default equals `lastAppliedFilesystemDefault`.
    mutating func filesystemDidChange(disk: Disk?) {
        if fs != lastAppliedFilesystemDefault {
            if let identity = disk?.identityKey, !identity.isEmpty {
                fsPickedForIdentity[identity] = fs
            }
            lastAppliedFilesystemDefault = fs
        }
        applyLabelDefaultIfNeeded(disk: disk)
    }

    private mutating func applyLabelDefaultIfNeeded(disk: Disk?) {
        guard !userEditedLabel else { return }
        let next = fs.defaultLabel(for: disk)
        volumeName = next
        lastAppliedDefault = next
    }
}

enum JobNotificationText {
    static func success(label: String) -> String {
        "Wipeout finished: \(label) is ready"
    }

    static let failure = "Wipeout failed: see the console"
}

enum IdleSleepAssertion {
    /// Dry runs write nothing, so they do not keep the Mac awake.
    static func shouldHold(dryRun: Bool) -> Bool { !dryRun }
}

/// Cleans diskutil erase chatter before it reaches the console.
enum ZeroPassOutput {
    static let proceedPrompt = "Proceed? (y/N)"

    /// Drop the interactive prompt. A combined
    /// `Proceed? (y/N) Started erase on diskN` line becomes
    /// `Started erase on diskN`.
    static func consoleLines(from raw: String) -> [String] {
        let pieces = raw.split(separator: "\r", omittingEmptySubsequences: false).map(String.init)
        let latest = pieces.last ?? raw
        var text = latest
        if let range = text.range(of: proceedPrompt) {
            text.removeSubrange(range)
            text = text.trimmingCharacters(in: .whitespaces)
        }
        if text.isEmpty { return [] }
        return [text]
    }
}

enum FormattedVolumeVerifier {
    struct Result: Equatable {
        let confirmed: Bool
        let line: String
    }

    static func expectedFilesystemTokens(for fs: FSChoice) -> [String] {
        switch fs {
        case .exfat: return ["exfat"]
        case .fat32, .uefiShell: return ["fat32", "msdos", "fat_32", "fat 32"]
        case .ntfs: return ["ntfs"]
        case .hfsPlus: return ["hfs", "mac os extended"]
        case .apfs: return ["apfs"]
        }
    }

    static func filesystemMatches(_ fs: FSChoice, info: [String: Any]) -> Bool {
        let fields = [
            info["FilesystemName"] as? String,
            info["FilesystemType"] as? String,
            info["FilesystemUserVisibleName"] as? String,
            info["Content"] as? String,
        ]
        .compactMap { $0?.lowercased() }
        let haystack = fields.joined(separator: " ")
        return expectedFilesystemTokens(for: fs).contains { haystack.contains($0) }
    }

    /// Nil when the live whole-disk identity matches the recorded device.
    /// A missing or unreadable identity is not a pass.
    static func identityWarning(recorded: Disk, wholeDiskInfo: Data?, liveSerial: String = "") -> String? {
        guard let wholeDiskInfo, let info = plist(wholeDiskInfo) else {
            return "Not verified: could not read \(recorded.id) to confirm it is the same device."
        }
        let diskUUID = (info["DiskUUID"] as? String) ?? ""
        let mediaUUID = (info["MediaUUID"] as? String) ?? ""
        var serial = DiskScanner.usableSerial(DiskScanner.serialFromInfo(info))
        if serial.isEmpty { serial = DiskScanner.usableSerial(liveSerial) }
        let size = (info["Size"] as? NSNumber)?.int64Value
            ?? (info["TotalSize"] as? NSNumber)?.int64Value
            ?? 0
        let media = ((info["MediaName"] as? String)
            ?? (info["IORegistryEntryName"] as? String)
            ?? "").trimmingCharacters(in: .whitespaces)
        if diskUUID.isEmpty && mediaUUID.isEmpty && serial.isEmpty {
            return "Not verified: could not read a stable identifier for \(recorded.id)."
        }
        if !DiskScanner.stableIdentityMatches(
            recorded,
            diskUUID: diskUUID,
            mediaUUID: mediaUUID,
            serial: serial,
            sizeBytes: size,
            model: media.isEmpty ? recorded.model : media,
            vendor: recorded.vendor
        ) {
            let recordedHasSerial = DiskScanner.isUsableSerial(recorded.serial)
            let recordedHasUUID = !recorded.diskUUID.isEmpty || !recorded.mediaUUID.isEmpty
            if recordedHasUUID && !recordedHasSerial {
                return "Couldn't confirm it's the same drive (it has no serial number). Check the volume in Finder."
            }
            return "Not verified: \(recorded.id) is not the same device that was formatted."
        }
        return nil
    }

    static func check(
        expectedLabel: String,
        expectedFS: FSChoice,
        info: [String: Any]?
    ) -> Result {
        guard let info else {
            return Result(
                confirmed: false,
                line: "Could not verify the new volume: diskutil info did not return the formatted partition."
            )
        }
        let mount = (info["MountPoint"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let label = (info["VolumeName"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let fsName = (info["FilesystemUserVisibleName"] as? String)
            ?? (info["FilesystemName"] as? String)
            ?? "unknown filesystem"
        var problems: [String] = []
        if mount.isEmpty {
            problems.append("the volume is not mounted")
        }
        if label.compare(expectedLabel, options: .caseInsensitive) != .orderedSame {
            let shown = label.isEmpty ? "no label" : label
            problems.append("label is \(shown), expected \(expectedLabel)")
        }
        if !filesystemMatches(expectedFS, info: info) {
            problems.append("filesystem is \(fsName), expected \(FormatRunner.friendlyFS(expectedFS))")
        }
        if problems.isEmpty {
            return Result(
                confirmed: true,
                line: "Verified: \(expectedLabel) mounted as \(mount) (\(FormatRunner.friendlyFS(expectedFS)))."
            )
        }
        return Result(
            confirmed: false,
            line: "Could not verify the new volume: \(problems.joined(separator: "; "))."
        )
    }
}

extension EraseConfirmation {
    /// Final confirm text: name, capacity, disk identifier, filesystem, and label.
    static func message(
        disk: Disk,
        fs: FSChoice,
        volumeName: String,
        scheme: String,
        filesystemType: String,
        deepWipe: Bool
    ) -> String {
        let label = FormatRunner.sanitize(volumeName, for: fs)
        var text = """
        \(disk.mediaName) — \(disk.sizeString)
        Device: \(disk.id)
        Stable ID: \(disk.stableIDLabel)
        Volumes: \(disk.volumeSummary)

        Every partition on this device will be destroyed and replaced with one \(filesystemType) partition named \(label) on \(scheme). The new filesystem is \(FormatRunner.friendlyFS(fs)) and the new label is \(label).
        """
        if deepWipe {
            if let estimate = DeepWipeEstimate.dialogText(for: disk) {
                text += "\n\nDeep wipe is on: \(estimate)."
            } else {
                text += "\n\nDeep wipe is on: zeroes the entire device before formatting."
            }
        }
        return text
    }
}
