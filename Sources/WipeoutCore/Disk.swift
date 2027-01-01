import DiskArbitration
import Foundation
import IOKit

// MARK: - Shell helper

@discardableResult
func shell(_ path: String, _ args: [String], environment: [String: String]? = nil) -> (status: Int32, out: Data, err: String) {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: path)
    p.arguments = args
    if let environment {
        var merged = ProcessInfo.processInfo.environment
        for (key, value) in environment { merged[key] = value }
        p.environment = merged
    }
    let outPipe = Pipe()
    let errPipe = Pipe()
    p.standardOutput = outPipe
    p.standardError = errPipe
    do {
        try p.run()
    } catch {
        return (-1, Data(), "launch failed: \(error.localizedDescription)")
    }
    let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
    let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return (p.terminationStatus, outData, String(data: errData, encoding: .utf8) ?? "")
}

func plist(_ data: Data) -> [String: Any]? {
    guard let obj = try? PropertyListSerialization.propertyList(from: data, format: nil) else { return nil }
    return obj as? [String: Any]
}

// MARK: - Model

enum DiskCategory: Int, Comparable, CaseIterable {
    case usb = 0
    case sdCard = 1
    case externalOther = 2
    case internalDisk = 3

    var title: String {
        switch self {
        case .usb: return "USB"
        case .sdCard: return "SD"
        case .externalOther: return "EXT"
        case .internalDisk: return "INT"
        }
    }

    static func < (lhs: DiskCategory, rhs: DiskCategory) -> Bool { lhs.rawValue < rhs.rawValue }
}

struct Disk: Identifiable, Hashable {
    let id: String            // "disk4"
    let mediaName: String     // "SanDisk Ultra Media"
    let sizeBytes: Int64
    let busProtocol: String   // "USB", "Secure Digital", "PCI-Express", ...
    let isInternal: Bool
    let isRemovable: Bool
    let isEjectable: Bool
    let isSolidState: Bool
    let isBootDisk: Bool
    let volumeNames: [String]
    let category: DiskCategory
    /// Disk UUID from `diskutil info -plist`, recorded at scan time. Empty when the device reports none.
    let diskUUID: String
    /// Media UUID from `diskutil info -plist`, recorded at scan time. Empty when the device reports none.
    let mediaUUID: String
    /// Hardware serial from diskutil or IORegistry, recorded at scan time. Empty when none is reported.
    let serial: String
    /// Vendor string when diskutil or IORegistry reports one. Empty otherwise.
    let vendor: String
    /// Model string used with a weak serial. Falls back to the media name.
    let model: String
    /// True when another connected disk shares this disk's stable ID.
    let isDuplicateIdentity: Bool

    init(
        id: String,
        mediaName: String,
        sizeBytes: Int64,
        busProtocol: String,
        isInternal: Bool,
        isRemovable: Bool,
        isEjectable: Bool,
        isSolidState: Bool,
        isBootDisk: Bool,
        volumeNames: [String],
        category: DiskCategory,
        diskUUID: String,
        mediaUUID: String,
        serial: String,
        vendor: String = "",
        model: String = "",
        isDuplicateIdentity: Bool = false
    ) {
        self.id = id
        self.mediaName = mediaName
        self.sizeBytes = sizeBytes
        self.busProtocol = busProtocol
        self.isInternal = isInternal
        self.isRemovable = isRemovable
        self.isEjectable = isEjectable
        self.isSolidState = isSolidState
        self.isBootDisk = isBootDisk
        self.volumeNames = volumeNames
        self.category = category
        self.diskUUID = diskUUID
        self.mediaUUID = mediaUUID
        self.serial = serial
        self.vendor = vendor
        self.model = model.isEmpty ? mediaName : model
        self.isDuplicateIdentity = isDuplicateIdentity
    }

    /// Stable identity captured at scan time: UUIDs, serial, size, and media name.
    /// A weak placeholder serial also includes vendor and model so two such sticks differ.
    var identityKey: String {
        if DiskScanner.isWeakSerial(serial) {
            return "\(diskUUID)|\(mediaUUID)|\(serial)|\(sizeBytes)|\(model)|\(vendor)"
        }
        return "\(diskUUID)|\(mediaUUID)|\(serial)|\(sizeBytes)|\(mediaName)"
    }

    /// A disk UUID, media UUID, or hardware serial. Size and media name alone are not enough.
    /// An empty or all-zero serial is not an ID. A weak serial counts only together with size and model.
    var hasStableIdentity: Bool {
        if !diskUUID.isEmpty || !mediaUUID.isEmpty { return true }
        guard DiskScanner.isUsableSerial(serial) else { return false }
        if DiskScanner.isWeakSerial(serial) {
            return sizeBytes > 0 && !model.isEmpty
        }
        return true
    }

    /// Placeholder serial and no disk or media UUID.
    var hasWeakIdentity: Bool {
        diskUUID.isEmpty && mediaUUID.isEmpty && DiskScanner.isWeakSerial(serial) && DiskScanner.isUsableSerial(serial)
    }

    /// Human-readable stable identifier for the confirmation alert.
    var stableIDLabel: String {
        if !diskUUID.isEmpty { return "Disk UUID \(diskUUID)" }
        if !mediaUUID.isEmpty { return "Media UUID \(mediaUUID)" }
        if DiskScanner.isUsableSerial(serial) {
            if DiskScanner.isWeakSerial(serial) {
                var parts = ["Serial \(serial)", sizeString, model]
                if !vendor.isEmpty { parts.append(vendor) }
                return parts.joined(separator: " · ")
            }
            return "Serial \(serial)"
        }
        return "none"
    }

    /// Secure Digital, removable, or ejectable media. The built-in SD reader
    /// reports Internal true, so these flags are what keep a card eligible.
    var isDefaultEligibleMedia: Bool {
        busProtocol.lowercased().contains("secure digital") || isRemovable || isEjectable
    }

    /// Built-in reader or Secure Digital protocol, including cards whose media
    /// name is reported as an SD card.
    var isSDCard: Bool {
        category == .sdCard
            || busProtocol.lowercased().contains("secure digital")
            || mediaName.lowercased().contains("sd card")
    }

    /// Apple's built-in SD reader reports the card as internal Secure Digital
    /// media named "Built In SDXC Reader".
    var isBuiltInSDReader: Bool {
        guard isSDCard else { return false }
        let media = mediaName.lowercased()
        if media.contains("built in sdxc reader") || media.contains("built-in sd") {
            return true
        }
        return isInternal && busProtocol.lowercased().contains("secure digital")
    }

    /// Default volume label for this device. UEFI shell keeps its own label.
    var defaultVolumeLabel: String { isSDCard ? "SD" : "USB" }

    /// Yellow note for internal removable media. Built-in SD readers get the
    /// extra sentence; other internal removable media keep the plain note.
    var internalRemovableNote: String? {
        guard isInternal && isRemovable else { return nil }
        let note = "Internal removable media selected. Verify the identifier before continuing."
        if isBuiltInSDReader {
            return note + " (Apple's built-in SD card reader reports cards as internal, even though the card is removable)"
        }
        return note
    }

    /// Shown with "Show internal disks" off. External disks stay listed.
    /// Internal SD, removable, and ejectable media are listed too.
    var isVisibleByDefault: Bool { !isInternal || isDefaultEligibleMedia }

    /// Internal fixed disks are never formattable. Internal Secure Digital,
    /// removable, and ejectable media (built-in SD reader) stay allowed.
    var isInternalFixed: Bool { isInternal && !isDefaultEligibleMedia }

    var canWipe: Bool { !isBootDisk && !isInternalFixed && hasStableIdentity && !isDuplicateIdentity }

    var devNode: String { "/dev/\(id)" }
    var rawDevNode: String { "/dev/r\(id)" }

    var sizeString: String {
        let f = ByteCountFormatter()
        f.countStyle = .file
        f.allowedUnits = [.useGB, .useTB, .useMB]
        return f.string(fromByteCount: sizeBytes)
    }

    var volumeSummary: String {
        if volumeNames.isEmpty { return "no readable volumes" }
        return volumeNames.joined(separator: ", ")
    }

    /// Same picker prefix used for the internal boot disk and for a bootable SD card.
    static let systemDiskLabel = "** SYSTEM DISK **"

    var menuLabel: String {
        let body = "\(category.title) · \(id) · \(sizeString) · \(mediaName) [\(volumeSummary)]"
        if isBootDisk { return "\(Self.systemDiskLabel) · \(body)" }
        return body
    }

    var detailLine: String {
        let base = "\(devNode)  |  \(busProtocol)  |  \(isInternal ? "internal" : "external")"
            + "  |  \(isRemovable ? "removable" : "fixed")"
            + "  |  \(isSolidState ? "solid-state" : "rotational/unknown")"
        if isDuplicateIdentity {
            return base + "  |  " + DiskScanner.duplicateIdentityMessage
        }
        return base
    }
}

// MARK: - Scanner

enum DiskScanner {

    static func scan() -> [Disk] {
        liveDiskListing() ?? []
    }

    /// Live disk list, or nil when `diskutil list` fails or is unreadable.
    /// A failed listing must not be treated as "no duplicates".
    static func liveDiskListing() -> [Disk]? {
        switch liveDiskListingResult() {
        case .disks(let disks): return disks
        case .failed: return nil
        }
    }

    enum LiveDiskListingResult {
        case disks([Disk])
        case failed(String)
    }

    /// Fail closed: a missing or unreadable disk info is not skipped.
    static func liveDiskListingResult() -> LiveDiskListingResult {
        let listed = shell("/usr/sbin/diskutil", ["list", "-plist", "physical"])
        guard listed.status == 0, let root = plist(listed.out) else {
            return .failed(listingFailedMessage)
        }
        let listedAll = shell("/usr/sbin/diskutil", ["list", "-plist"])
        var infoByIdent: [String: Data] = [:]
        for ident in root["WholeDisks"] as? [String] ?? [] {
            let r = shell("/usr/sbin/diskutil", ["info", "-plist", "/dev/\(ident)"])
            guard r.status == 0, plist(r.out) != nil else {
                return .failed(unreadableDiskMessage)
            }
            infoByIdent[ident] = r.out
        }
        var bootPlists: [Data] = []
        for mount in ["/", "/System/Volumes/Data"] {
            let r = shell("/usr/sbin/diskutil", ["info", "-plist", mount])
            if r.status == 0 { bootPlists.append(r.out) }
        }
        guard let disks = completeScan(
            listPlist: listed.out,
            infoPlists: infoByIdent,
            bootMountPlists: bootPlists,
            allDisksPlist: listedAll.out
        ) else {
            return .failed(unreadableDiskMessage)
        }
        return .disks(markingDuplicateIdentities(disks.map(diskWithLiveIdentity)))
    }

    /// Like `scan`, but nil when a listed whole disk is missing or unreadable.
    /// Virtual disks that parse successfully are omitted, as in `scan`.
    static func completeScan(
        listPlist: Data,
        infoPlists: [String: Data],
        bootMountPlists: [Data],
        allDisksPlist: Data? = nil
    ) -> [Disk]? {
        guard let root = plist(listPlist) else { return nil }
        let wholeDisks = root["WholeDisks"] as? [String] ?? []
        for ident in wholeDisks {
            guard let infoData = infoPlists[ident], let info = plist(infoData) else { return nil }
            if (info["VirtualOrPhysical"] as? String) == "Virtual" { continue }
            guard disk(from: infoData, ident: ident, volumes: [], bootWholes: []) != nil else { return nil }
        }
        return scan(
            listPlist: listPlist,
            infoPlists: infoPlists,
            bootMountPlists: bootMountPlists,
            allDisksPlist: allDisksPlist
        )
    }

    /// Parse recorded `diskutil` plists. Used by the live scanner and by tests.
    static func scan(listPlist: Data, infoPlists: [String: Data], bootMountPlists: [Data], allDisksPlist: Data? = nil) -> [Disk] {
        let bootWholes = bootWholeDisks(from: bootMountPlists)
        var volumesByDisk: [String: [String]] = [:]
        var wholeDisks: [String] = []

        if let root = plist(listPlist) {
            wholeDisks = root["WholeDisks"] as? [String] ?? []
            volumesByDisk = volumeNames(from: root)
        }
        if let allDisksPlist, let allRoot = plist(allDisksPlist) {
            let apfsNames = apfsVolumeNamesByPhysicalDisk(from: allRoot)
            for (ident, names) in apfsNames {
                var existing = volumesByDisk[ident] ?? []
                for name in names where !existing.contains(name) {
                    existing.append(name)
                }
                volumesByDisk[ident] = existing
            }
        }

        var result: [Disk] = []
        for ident in wholeDisks {
            guard let infoData = infoPlists[ident],
                  let disk = disk(from: infoData,
                                  ident: ident,
                                  volumes: volumesByDisk[ident] ?? [],
                                  bootWholes: bootWholes) else { continue }
            result.append(disk)
        }

        return markingDuplicateIdentities(result.sorted {
            if $0.category != $1.category { return $0.category < $1.category }
            return numericSuffix($0.id) < numericSuffix($1.id)
        })
    }

    static let duplicateIdentityMessage =
        "Two identical drives are connected with the same serial number. Unplug one, then click Rescan."

    static let listingFailedMessage =
        "Could not list connected drives. Nothing was erased."

    static let unreadableDiskMessage =
        "Could not read a connected drive. Nothing was erased."

    /// Same stable ID, or the same weak serial with the same model and size and no unique UUID.
    static func disksShareStableID(_ a: Disk, _ b: Disk) -> Bool {
        guard a.id != b.id else { return false }
        if !a.diskUUID.isEmpty && a.diskUUID == b.diskUUID { return true }
        if !a.mediaUUID.isEmpty && a.mediaUUID == b.mediaUUID { return true }
        let serialA = usableSerial(a.serial)
        let serialB = usableSerial(b.serial)
        guard !serialA.isEmpty, serialA == serialB else { return false }
        if isWeakSerial(serialA) || isWeakSerial(serialB) {
            guard a.hasWeakIdentity, b.hasWeakIdentity else { return false }
            return a.sizeBytes == b.sizeBytes && a.model == b.model
        }
        return true
    }

    static func markingDuplicateIdentities(_ disks: [Disk]) -> [Disk] {
        disks.map { disk in
            let duplicate = disks.contains { disksShareStableID(disk, $0) }
            if disk.isDuplicateIdentity == duplicate { return disk }
            return Disk(
                id: disk.id,
                mediaName: disk.mediaName,
                sizeBytes: disk.sizeBytes,
                busProtocol: disk.busProtocol,
                isInternal: disk.isInternal,
                isRemovable: disk.isRemovable,
                isEjectable: disk.isEjectable,
                isSolidState: disk.isSolidState,
                isBootDisk: disk.isBootDisk,
                volumeNames: disk.volumeNames,
                category: disk.category,
                diskUUID: disk.diskUUID,
                mediaUUID: disk.mediaUUID,
                serial: disk.serial,
                vendor: disk.vendor,
                model: disk.model,
                isDuplicateIdentity: duplicate
            )
        }
    }

    /// Result of applying a Rescan or post-Eject refresh to the current pick.
    struct RescanSelection: Equatable {
        let selectedID: String
        let selectedIdentity: String
        /// True when a previous pick was dropped because the disk changed or vanished.
        let clearedBecauseChanged: Bool
    }

    /// Keep the current pick only when the same identity is still present.
    /// A swapped disk under the same BSD name clears the selection and does not
    /// auto-pick a replacement. An empty previous selection may still auto-pick.
    static func selectionAfterManualRescan(
        previousID: String,
        previousIdentity: String,
        disks: [Disk],
        showInternal: Bool
    ) -> RescanSelection {
        let visible = disks.filter { showInternal || $0.isVisibleByDefault }
        if previousID.isEmpty {
            let pick = firstWipeableID(in: visible)
            let identity = visible.first(where: { $0.id == pick })?.identityKey ?? ""
            return RescanSelection(selectedID: pick, selectedIdentity: identity, clearedBecauseChanged: false)
        }
        if let current = visible.first(where: { $0.id == previousID }),
           !previousIdentity.isEmpty,
           current.identityKey == previousIdentity {
            return RescanSelection(selectedID: previousID, selectedIdentity: previousIdentity, clearedBecauseChanged: false)
        }
        return RescanSelection(selectedID: "", selectedIdentity: "", clearedBecauseChanged: true)
    }

    /// After Show internal disks changes: keep a still-visible pick, otherwise
    /// select a wipeable disk. Never auto-select a disk that cannot be wiped.
    static func selectionAfterVisibilityChange(
        previousID: String,
        previousIdentity: String,
        disks: [Disk],
        showInternal: Bool
    ) -> RescanSelection {
        let visible = disks.filter { showInternal || $0.isVisibleByDefault }
        if let current = visible.first(where: { $0.id == previousID }) {
            return RescanSelection(
                selectedID: current.id,
                selectedIdentity: current.identityKey,
                clearedBecauseChanged: false
            )
        }
        let pick = firstWipeableID(in: visible)
        let identity = visible.first(where: { $0.id == pick })?.identityKey ?? ""
        return RescanSelection(selectedID: pick, selectedIdentity: identity, clearedBecauseChanged: false)
    }

    /// First disk that can actually be wiped. Empty when every visible disk is blocked.
    static func firstWipeableID(in disks: [Disk]) -> String {
        disks.first(where: { $0.canWipe })?.id ?? ""
    }

    /// After a successful format, keep the same disk selected and adopt its
    /// refreshed volume labels. Format can rewrite partition UUIDs, so this
    /// compares the stable identifiers recorded before the wipe. A missing
    /// disk or a different serial/UUID clears the pick and does not auto-select
    /// another drive. This does not replace `verifyTarget`.
    static func selectionAfterSuccessfulFormat(
        formatted: Disk,
        disks: [Disk],
        showInternal: Bool
    ) -> RescanSelection {
        let visible = disks.filter { showInternal || $0.isVisibleByDefault }
        guard let current = visible.first(where: { $0.id == formatted.id }),
              formatted.hasStableIdentity,
              current.hasStableIdentity,
              stableIdentityMatches(
                formatted,
                diskUUID: current.diskUUID,
                mediaUUID: current.mediaUUID,
                serial: current.serial,
                sizeBytes: current.sizeBytes,
                model: current.model,
                vendor: current.vendor
              ) else {
            return RescanSelection(selectedID: "", selectedIdentity: "", clearedBecauseChanged: true)
        }
        return RescanSelection(
            selectedID: current.id,
            selectedIdentity: current.identityKey,
            clearedBecauseChanged: false
        )
    }

    /// Short bounded backoff after a successful format. The volume name can
    /// appear a moment after the wipe finishes, so one immediate scan is not enough.
    static let postFormatRetryDelays: [TimeInterval] = [0.15, 0.35, 0.7]

    /// True when the formatted disk is present and diskutil has published a volume name.
    static func postFormatVolumeLabelReady(formattedID: String, disks: [Disk]) -> Bool {
        guard let disk = disks.first(where: { $0.id == formattedID }) else { return false }
        return !disk.volumeNames.isEmpty
    }

    /// Prefer the first scan that already shows the new volume name. If none
    /// do, keep the last scan. Selection is applied separately and is unchanged.
    static func postFormatScanToKeep(formattedID: String, attempts: [[Disk]]) -> [Disk] {
        for scan in attempts where postFormatVolumeLabelReady(formattedID: formattedID, disks: scan) {
            return scan
        }
        return attempts.last ?? []
    }

    private static func volumeNames(from root: [String: Any]) -> [String: [String]] {
        var volumesByDisk: [String: [String]] = [:]
        if let all = root["AllDisksAndPartitions"] as? [[String: Any]] {
            for entry in all {
                guard let ident = entry["DeviceIdentifier"] as? String else { continue }
                var names: [String] = []
                if let parts = entry["Partitions"] as? [[String: Any]] {
                    names += parts.compactMap { $0["VolumeName"] as? String }
                }
                if let apfs = entry["APFSVolumes"] as? [[String: Any]] {
                    names += apfs.compactMap { $0["VolumeName"] as? String }
                }
                volumesByDisk[ident] = names
            }
        }
        return volumesByDisk
    }

    /// APFS volume names live on the synthesized container, not the physical disk.
    static func apfsVolumeNamesByPhysicalDisk(from root: [String: Any]) -> [String: [String]] {
        var out: [String: [String]] = [:]
        guard let all = root["AllDisksAndPartitions"] as? [[String: Any]] else { return out }
        for entry in all {
            guard let stores = entry["APFSPhysicalStores"] as? [[String: Any]],
                  let volumes = entry["APFSVolumes"] as? [[String: Any]] else { continue }
            var names: [String] = []
            for volume in volumes {
                if (volume["OSInternal"] as? Bool) == true { continue }
                if let name = volume["VolumeName"] as? String, !name.isEmpty, !names.contains(name) {
                    names.append(name)
                }
            }
            for store in stores {
                guard let dev = (store["DeviceIdentifier"] as? String) ?? (store["APFSPhysicalStore"] as? String) else { continue }
                let wholeIdent = whole(dev)
                var existing = out[wholeIdent] ?? []
                for name in names where !existing.contains(name) {
                    existing.append(name)
                }
                out[wholeIdent] = existing
            }
        }
        return out
    }

    static func disk(from infoData: Data, ident: String, volumes: [String], bootWholes: Set<String>) -> Disk? {
        guard let d = plist(infoData) else { return nil }
        if (d["VirtualOrPhysical"] as? String) == "Virtual" { return nil }

        let size = (d["Size"] as? NSNumber)?.int64Value
            ?? (d["TotalSize"] as? NSNumber)?.int64Value
            ?? 0
        if size <= 0 { return nil }

        let rawProto = ((d["BusProtocol"] as? String) ?? "").trimmingCharacters(in: .whitespaces)
        let proto = rawProto.isEmpty ? "Unknown" : rawProto
        let isInternal = (d["Internal"] as? Bool) ?? false
        let removable = (d["RemovableMedia"] as? Bool)
            ?? (d["Removable"] as? Bool)
            ?? (d["RemovableMediaOrExternalDevice"] as? Bool)
            ?? false
        let ejectable = (d["Ejectable"] as? Bool) ?? false
        let ssd = (d["SolidState"] as? Bool) ?? false
        let media = (d["MediaName"] as? String)
            ?? (d["IORegistryEntryName"] as? String)
            ?? "Unknown device"
        let diskUUID = (d["DiskUUID"] as? String) ?? ""
        let mediaUUID = (d["MediaUUID"] as? String) ?? ""
        let serial = usableSerial(serialFromInfo(d))
        let vendor = vendorFromInfo(d)
        let model = media.trimmingCharacters(in: .whitespaces)

        let category: DiskCategory
        let protoLower = proto.lowercased()
        if protoLower == "usb" && !isInternal {
            category = .usb
        } else if protoLower.contains("secure digital") || media.lowercased().contains("sd card") {
            category = .sdCard
        } else if !isInternal {
            category = .externalOther
        } else {
            category = .internalDisk
        }

        return Disk(id: ident,
                    mediaName: media.trimmingCharacters(in: .whitespaces),
                    sizeBytes: size,
                    busProtocol: proto,
                    isInternal: isInternal,
                    isRemovable: removable,
                    isEjectable: ejectable,
                    isSolidState: ssd,
                    isBootDisk: bootWholes.contains(ident),
                    volumeNames: volumes,
                    category: category,
                    diskUUID: diskUUID,
                    mediaUUID: mediaUUID,
                    serial: serial,
                    vendor: vendor,
                    model: model)
    }

    static func diskWithLiveSerial(_ disk: Disk) -> Disk {
        diskWithLiveIdentity(disk)
    }

    static func diskWithLiveIdentity(_ disk: Disk) -> Disk {
        var serial = disk.serial
        var vendor = disk.vendor
        if !isUsableSerial(serial) {
            serial = hardwareSerial(bsdName: disk.id, busProtocol: disk.busProtocol)
        }
        if vendor.isEmpty {
            vendor = hardwareVendor(bsdName: disk.id)
        }
        if serial == disk.serial && vendor == disk.vendor { return disk }
        return Disk(id: disk.id,
                    mediaName: disk.mediaName,
                    sizeBytes: disk.sizeBytes,
                    busProtocol: disk.busProtocol,
                    isInternal: disk.isInternal,
                    isRemovable: disk.isRemovable,
                    isEjectable: disk.isEjectable,
                    isSolidState: disk.isSolidState,
                    isBootDisk: disk.isBootDisk,
                    volumeNames: disk.volumeNames,
                    category: disk.category,
                    diskUUID: disk.diskUUID,
                    mediaUUID: disk.mediaUUID,
                    serial: serial,
                    vendor: vendor,
                    model: disk.model,
                    isDuplicateIdentity: disk.isDuplicateIdentity)
    }

    /// diskutil info on the attached disks publishes no vendor key. The USB
    /// headers and the live IORegistry publish `USB Vendor Name`
    /// (`kUSBVendorString`) and `kUSBVendorString`.
    static func vendorFromInfo(_ d: [String: Any]) -> String {
        let keys = ["USB Vendor Name", "kUSBVendorString"]
        for key in keys {
            if let value = d[key] as? String {
                let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { return trimmed }
            }
        }
        return ""
    }

    static func hardwareVendor(bsdName: String) -> String {
        guard let matching = IOBSDNameMatching(kIOMainPortDefault, 0, bsdName) else { return "" }
        var service = IOServiceGetMatchingService(kIOMainPortDefault, matching)
        while service != 0 {
            for key in ["USB Vendor Name", "kUSBVendorString"] {
                if let cf = IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue(),
                   let value = cf as? String {
                    let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty {
                        IOObjectRelease(service)
                        return trimmed
                    }
                }
            }
            var parent: io_registry_entry_t = 0
            let kr = IORegistryEntryGetParentEntry(service, kIOServicePlane, &parent)
            IOObjectRelease(service)
            if kr != KERN_SUCCESS { break }
            service = parent
        }
        return ""
    }

    /// diskutil info serial keys, in the order the app and the format script read them.
    static let diskutilSerialKeys = ["SerialNumber", "Serial Number", "USB Serial Number", "Serial"]

    static func serialFromInfo(_ d: [String: Any]) -> String {
        for key in diskutilSerialKeys {
            if let value = d[key] as? String {
                let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                if isUsableSerial(trimmed) { return trimmed }
            }
        }
        return ""
    }

    /// One IORegistry node on the path from a BSD disk toward the root.
    struct RegistrySerialNode: Equatable {
        /// True on the SD card node that publishes Card Characteristics.
        var hasCardCharacteristics: Bool
        /// Serial read from this node only.
        var serial: String
    }

    /// Walk IORegistry from the BSD media node. Secure Digital uses only the
    /// Card Characteristics serial. If that node is missing, the serial is
    /// empty and a parent serial is never used. USB disks still use the first
    /// hardware serial on the path.
    static func hardwareSerial(bsdName: String, busProtocol: String) -> String {
        serialForBusProtocol(registrySerialNodes(bsdName: bsdName), busProtocol: busProtocol)
    }

    /// Choose the serial from already-read registry nodes using the known bus protocol.
    static func serialForBusProtocol(_ nodes: [RegistrySerialNode], busProtocol: String) -> String {
        if busProtocol.lowercased().contains("secure digital")
            || nodes.contains(where: { $0.hasCardCharacteristics }) {
            return serialFromRegistryNodes(nodes)
        }
        return firstSerialOnRegistryPath(nodes)
    }

    /// SD serial choice. With no Card Characteristics node, return no serial
    /// and never fall back to a parent.
    static func serialFromRegistryNodes(_ nodes: [RegistrySerialNode]) -> String {
        cidSerialFromRegistryNodes(nodes)
    }

    /// USB and other non-SD disks may take the first usable serial on the path.
    static func firstSerialOnRegistryPath(_ nodes: [RegistrySerialNode]) -> String {
        for node in nodes where isUsableSerial(node.serial) {
            return node.serial
        }
        return ""
    }

    /// SD CID serial only. Empty when the card node is missing, or when that
    /// node has no usable serial. Ancestor serials are ignored.
    static func cidSerialFromRegistryNodes(_ nodes: [RegistrySerialNode]) -> String {
        guard let card = nodes.first(where: { $0.hasCardCharacteristics }) else { return "" }
        return usableSerial(card.serial)
    }

    /// Empty and all-zero serials are not identifiers. A blank CID must not
    /// make two cards look like the same device, and must not allow a wipe.
    static func isUsableSerial(_ serial: String) -> Bool {
        let trimmed = serial.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return false }
        return trimmed.contains(where: { $0 != "0" })
    }

    /// Placeholder serials shared across units: one repeated character, or a
    /// sequential digit run such as 12345678. These are not unique by themselves.
    static func isWeakSerial(_ serial: String) -> Bool {
        let trimmed = serial.trimmingCharacters(in: .whitespacesAndNewlines)
        if !isUsableSerial(trimmed) { return true }
        if Set(trimmed).count == 1 { return true }
        return hasSequentialDigitRun(trimmed, minimum: 6)
    }

    private static func hasSequentialDigitRun(_ serial: String, minimum: Int) -> Bool {
        let chars = Array(serial)
        var index = 0
        while index < chars.count {
            guard chars[index].isNumber else {
                index += 1
                continue
            }
            var end = index + 1
            while end < chars.count && chars[end].isNumber { end += 1 }
            if end - index >= minimum && isSequentialDigits(Array(chars[index..<end])) {
                return true
            }
            index = end
        }
        return false
    }

    private static func isSequentialDigits(_ digits: [Character]) -> Bool {
        guard digits.count >= 2 else { return false }
        let values = digits.compactMap { $0.wholeNumberValue }
        guard values.count == digits.count else { return false }
        let ascending = zip(values, values.dropFirst()).allSatisfy { $1 == $0 + 1 }
        let descending = zip(values, values.dropFirst()).allSatisfy { $1 == $0 - 1 }
        return ascending || descending
    }

    static func usableSerial(_ serial: String) -> String {
        isUsableSerial(serial) ? serial.trimmingCharacters(in: .whitespacesAndNewlines) : ""
    }

    static func registrySerialNodes(bsdName: String) -> [RegistrySerialNode] {
        guard let matching = IOBSDNameMatching(kIOMainPortDefault, 0, bsdName) else { return [] }
        var service = IOServiceGetMatchingService(kIOMainPortDefault, matching)
        var nodes: [RegistrySerialNode] = []
        while service != 0 {
            let card = cardCharacteristicsSerial(service)
            nodes.append(RegistrySerialNode(
                hasCardCharacteristics: card.found,
                serial: card.found ? card.serial : (serialProperty(service) ?? "")
            ))
            if card.found {
                IOObjectRelease(service)
                break
            }
            var parent: io_registry_entry_t = 0
            let kr = IORegistryEntryGetParentEntry(service, kIOServicePlane, &parent)
            IOObjectRelease(service)
            if kr != KERN_SUCCESS { break }
            service = parent
        }
        return nodes
    }

    /// Serial published on the SD card node itself. `found` is true when the
    /// node has Card Characteristics, even if that dictionary has no serial.
    private static func cardCharacteristicsSerial(_ service: io_registry_entry_t) -> (found: Bool, serial: String) {
        guard let cf = IORegistryEntryCreateCFProperty(service, "Card Characteristics" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue(),
              let dict = cf as? [String: Any] else {
            return (false, "")
        }
        let fromCard = usableSerial(serialString(dict["Serial Number"]))
        if !fromCard.isEmpty { return (true, fromCard) }
        if let cfSerial = IORegistryEntryCreateCFProperty(service, "Serial Number" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() {
            let fromNode = usableSerial(serialString(cfSerial))
            if !fromNode.isEmpty { return (true, fromNode) }
        }
        return (true, "")
    }

    /// Normalize a diskutil or IORegistry serial. SD Card Characteristics
    /// publishes Serial Number as an integer; USB serials are strings.
    static func serialString(_ value: Any?) -> String {
        if let text = value as? String {
            return text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() {
            return String(number.uint64Value)
        }
        if let data = value as? Data, !data.isEmpty {
            return data.map { String(format: "%02x", $0) }.joined()
        }
        return ""
    }

    private static func serialProperty(_ service: io_registry_entry_t) -> String? {
        let keys = ["USB Serial Number", "Serial Number", "kUSBSerialNumberString", "Serial"]
        for key in keys {
            if let cf = IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() {
                let serial = usableSerial(serialString(cf))
                if !serial.isEmpty { return serial }
            }
        }
        if let cf = IORegistryEntryCreateCFProperty(service, "Device Characteristics" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue(),
           let dict = cf as? [String: Any] {
            let serial = usableSerial(serialString(dict["Serial Number"]))
            if !serial.isEmpty { return serial }
        }
        return nil
    }

    /// Re-read the live disk and abort if it is gone, swapped, internal, or a system disk.
    /// Returns nil when the scanned identity still matches and the disk is safe to target.
    static func verifyTarget(_ disk: Disk) -> String? {
        let r = shell("/usr/sbin/diskutil", ["info", "-plist", disk.devNode])
        let infoData = r.status == 0 ? r.out : nil
        var liveSerial = ""
        if let infoData, let d = plist(infoData) {
            liveSerial = serialFromInfo(d)
        }
        liveSerial = usableSerial(liveSerial)
        if liveSerial.isEmpty {
            var liveProtocol = disk.busProtocol
            if let infoData, let d = plist(infoData),
               let proto = d["BusProtocol"] as? String, !proto.isEmpty {
                liveProtocol = proto
            }
            liveSerial = hardwareSerial(bsdName: disk.id, busProtocol: liveProtocol)
        }
        switch liveDiskListingResult() {
        case .failed(let message):
            return message
        case .disks(let disks):
            if let duplicate = duplicateIdentityRefusal(disk, among: disks) {
                return duplicate
            }
        }
        return verifyTarget(disk, infoData: infoData, bootWholes: bootWholeDisks(), liveSerial: liveSerial)
    }

    static func duplicateIdentityRefusal(_ disk: Disk, among disks: [Disk]) -> String? {
        let marked = markingDuplicateIdentities(disks)
        if marked.contains(where: { $0.id == disk.id && $0.isDuplicateIdentity }) {
            return duplicateIdentityMessage
        }
        if marked.contains(where: { disksShareStableID(disk, $0) }) {
            return duplicateIdentityMessage
        }
        return nil
    }

    /// `listing` is nil when the disk list could not be read.
    static func duplicateIdentityRefusal(_ disk: Disk, listing: [Disk]?) -> String? {
        guard let listing else { return listingFailedMessage }
        return duplicateIdentityRefusal(disk, among: listing)
    }

    /// Empty or missing identifiers never count as a match. When both sides
    /// lack UUIDs, the hardware serial must be present and equal.
    static func stableIdentityMatches(_ disk: Disk, diskUUID: String, mediaUUID: String, serial: String) -> Bool {
        stableIdentityMatches(disk, diskUUID: diskUUID, mediaUUID: mediaUUID, serial: serial,
                              sizeBytes: disk.sizeBytes, model: disk.model, vendor: disk.vendor)
    }

    /// Empty or missing identifiers never count as a match. When both sides
    /// lack UUIDs, the hardware serial must be present and equal. A weak
    /// placeholder serial must also match size, model, and vendor.
    static func stableIdentityMatches(
        _ disk: Disk,
        diskUUID: String,
        mediaUUID: String,
        serial: String,
        sizeBytes: Int64,
        model: String,
        vendor: String
    ) -> Bool {
        if !disk.diskUUID.isEmpty || !diskUUID.isEmpty {
            if disk.diskUUID.isEmpty || diskUUID.isEmpty || disk.diskUUID != diskUUID {
                return false
            }
        }
        if !disk.mediaUUID.isEmpty || !mediaUUID.isEmpty {
            if disk.mediaUUID.isEmpty || mediaUUID.isEmpty || disk.mediaUUID != mediaUUID {
                return false
            }
        }
        let scannedHasUUID = !disk.diskUUID.isEmpty || !disk.mediaUUID.isEmpty
        let liveHasUUID = !diskUUID.isEmpty || !mediaUUID.isEmpty
        let serialMatches = isUsableSerial(disk.serial) && isUsableSerial(serial) && disk.serial == serial
        if !scannedHasUUID || !liveHasUUID {
            guard serialMatches else { return false }
        } else if isUsableSerial(disk.serial) || isUsableSerial(serial) {
            guard serialMatches else { return false }
        }
        if isWeakSerial(disk.serial) || isWeakSerial(serial) {
            if disk.sizeBytes != sizeBytes { return false }
            if disk.model != model { return false }
            if disk.vendor != vendor { return false }
        }
        return true
    }

    /// Pure identity check over recorded `diskutil info -plist` data.
    /// `infoData` is nil when the disk is gone. `liveSerial` is the serial read
    /// from the plist or IORegistry at check time.
    static func verifyTarget(_ disk: Disk, infoData: Data?, bootWholes: Set<String>, liveSerial: String = "") -> String? {
        guard let infoData, let d = plist(infoData) else {
            return "\(disk.devNode) disappeared. Rescan and pick the drive again."
        }
        if (d["VirtualOrPhysical"] as? String) == "Virtual" {
            return "\(disk.devNode) is no longer a physical disk."
        }

        let size = (d["Size"] as? NSNumber)?.int64Value
            ?? (d["TotalSize"] as? NSNumber)?.int64Value
            ?? 0
        let media = ((d["MediaName"] as? String)
            ?? (d["IORegistryEntryName"] as? String)
            ?? "Unknown device").trimmingCharacters(in: .whitespaces)
        let diskUUID = (d["DiskUUID"] as? String) ?? ""
        let mediaUUID = (d["MediaUUID"] as? String) ?? ""
        var serial = usableSerial(serialFromInfo(d))
        if serial.isEmpty { serial = usableSerial(liveSerial) }
        let isInternal = (d["Internal"] as? Bool) ?? false
        let removable = (d["RemovableMedia"] as? Bool)
            ?? (d["Removable"] as? Bool)
            ?? (d["RemovableMediaOrExternalDevice"] as? Bool)
            ?? false
        let ejectable = (d["Ejectable"] as? Bool) ?? false
        let proto = ((d["BusProtocol"] as? String) ?? "").trimmingCharacters(in: .whitespaces)
        let defaultEligible = proto.lowercased().contains("secure digital") || removable || ejectable

        if !disk.hasStableIdentity || (diskUUID.isEmpty && mediaUUID.isEmpty && serial.isEmpty) {
            return "\(disk.devNode) has no stable identifier (disk UUID, media UUID, or hardware serial)."
        }
        var liveVendor = vendorFromInfo(d)
        if liveVendor.isEmpty {
            liveVendor = hardwareVendor(bsdName: disk.id)
        }
        if !stableIdentityMatches(
            disk,
            diskUUID: diskUUID,
            mediaUUID: mediaUUID,
            serial: serial,
            sizeBytes: size,
            model: media,
            vendor: liveVendor
        ) {
            return "\(disk.devNode) is not the same device that was selected."
        }
        if size != disk.sizeBytes {
            return "\(disk.devNode) size changed since it was selected."
        }
        if media != disk.mediaName {
            return "\(disk.devNode) media name changed since it was selected."
        }
        if disk.isDuplicateIdentity {
            return duplicateIdentityMessage
        }
        if bootWholes.contains(disk.id) {
            return "\(disk.devNode) backs the running system."
        }
        if isInternal && !defaultEligible {
            return "\(disk.devNode) is an internal fixed disk."
        }
        return nil
    }

    /// Every whole disk that backs "/" — these are hard-blocked in the UI.
    static func bootWholeDisks() -> Set<String> {
        var bootPlists: [Data] = []
        for mount in ["/", "/System/Volumes/Data"] {
            let r = shell("/usr/sbin/diskutil", ["info", "-plist", mount])
            if r.status == 0 { bootPlists.append(r.out) }
        }
        return bootWholeDisks(from: bootPlists)
    }

    static func bootWholeDisks(from bootMountPlists: [Data]) -> Set<String> {
        var out = Set<String>()
        for data in bootMountPlists {
            guard let d = plist(data) else { continue }
            if let parent = d["ParentWholeDisk"] as? String { out.insert(whole(parent)) }
            if let ident = d["DeviceIdentifier"] as? String { out.insert(whole(ident)) }
            if let stores = d["APFSPhysicalStores"] as? [[String: Any]] {
                for s in stores {
                    if let dev = (s["APFSPhysicalStore"] as? String) ?? (s["DeviceIdentifier"] as? String) {
                        out.insert(whole(dev))
                    }
                }
            }
        }
        return out
    }

    /// "disk0s2" -> "disk0"
    private static func whole(_ ident: String) -> String {
        var result = ""
        var seenDigit = false
        for ch in ident {
            if ch.isNumber { seenDigit = true; result.append(ch); continue }
            if seenDigit { break }
            result.append(ch)
        }
        return result.isEmpty ? ident : result
    }

    private static func numericSuffix(_ ident: String) -> Int {
        Int(ident.drop(while: { !$0.isNumber })) ?? 0
    }
}

/// Confirm-dialog rules when the selected drive disappears before Erase.
enum EraseConfirmation {
    static let driveChangedMessage = "Drive changed or removed. Nothing was erased."

    /// The open confirm dialog is stale once the selected disk is gone.
    static func shouldDismiss(selectedID: String, disks: [Disk]) -> Bool {
        selectedID.isEmpty || !disks.contains(where: { $0.id == selectedID })
    }

    /// A matching drive that appears while the confirm dialog is open refuses the erase.
    static func shouldRefuseDuplicate(selectedID: String, disks: [Disk]) -> Bool {
        disks.contains(where: { $0.id == selectedID && $0.isDuplicateIdentity })
    }
}

// MARK: - DiskArbitration attach / detach

/// Refreshes the disk list when a disk appears or disappears.
final class DiskAppearanceMonitor: ObservableObject {
    @Published private(set) var generation: Int = 0

    private var session: DASession?
    private var pending: DispatchWorkItem?

    func start() {
        guard session == nil else { return }
        guard let session = DASessionCreate(kCFAllocatorDefault) else { return }
        self.session = session
        DASessionSetDispatchQueue(session, DispatchQueue.main)
        let context = Unmanaged.passUnretained(self).toOpaque()
        DARegisterDiskAppearedCallback(session, nil, { _, context in
            guard let context else { return }
            Unmanaged<DiskAppearanceMonitor>.fromOpaque(context).takeUnretainedValue().schedule()
        }, context)
        DARegisterDiskDisappearedCallback(session, nil, { _, context in
            guard let context else { return }
            Unmanaged<DiskAppearanceMonitor>.fromOpaque(context).takeUnretainedValue().schedule()
        }, context)
        // Mount and volume-name changes do not always look like appear/disappear.
        DARegisterDiskDescriptionChangedCallback(session, nil, nil, { _, _, context in
            guard let context else { return }
            Unmanaged<DiskAppearanceMonitor>.fromOpaque(context).takeUnretainedValue().schedule()
        }, context)
    }

    deinit {
        pending?.cancel()
        if let session {
            DASessionSetDispatchQueue(session, nil)
        }
    }

    private func schedule() {
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.generation += 1
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
    }
}
