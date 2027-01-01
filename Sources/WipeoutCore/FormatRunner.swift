import Foundation
import IOKit.pwr_mgt
import UserNotifications

// MARK: - Filesystem choices

enum FSChoice: String, CaseIterable, Identifiable {
    case exfat
    case fat32
    case ntfs
    case hfsPlus
    case apfs
    case uefiShell

    var id: String { rawValue }

    /// Label shown in the picker. The NTFS row stays in the list even when no
    /// third-party formatter is installed; the UI greys it out and explains why.
    var title: String {
        switch self {
        case .exfat:   return "ExFAT — MBR (Windows / macOS / Linux, >32 GB)"
        case .fat32:   return "FAT32 — MBR (firmware, BIOS, embedded)"
        case .ntfs:    return "NTFS — MBR (Windows)"
        case .hfsPlus: return "Mac OS Extended (Journaled) — GPT"
        case .apfs:    return "APFS — GPT (macOS only)"
        case .uefiShell: return "UEFI shell — FAT32 / MBR (bootable, adds Update folder)"
        }
    }

    /// Format token passed to `diskutil partitionDisk`.
    /// For NTFS, callers must pass the detected third-party personality instead
    /// (see `diskutilType(ntfsPersonality:)`). The built-in "NTFS" personality
    /// is not formattable on macOS.
    var fsArg: String {
        switch self {
        case .exfat:   return "ExFAT"
        case .fat32:   return "MS-DOS FAT32"
        case .ntfs:    return "NTFS"
        case .hfsPlus: return "JHFS+"
        case .apfs:    return "APFS"
        case .uefiShell: return "MS-DOS FAT32"
        }
    }

    /// Token actually handed to diskutil. For NTFS this is the detected
    /// personality (`UFSD_NTFS` or `Tuxera NTFS`), never Apple's `NTFS`.
    func diskutilType(ntfsPersonality: String?) -> String {
        if self == .ntfs { return ntfsPersonality ?? fsArg }
        return fsArg
    }

    var scheme: String {
        switch self {
        case .exfat, .fat32, .ntfs, .uefiShell: return "MBR"
        case .hfsPlus, .apfs: return "GPT"
        }
    }

    /// Only the UEFI shell option exposes a scheme choice; everything else is fixed.
    var allowsSchemeOverride: Bool { self == .uefiShell }

    /// FAT/ExFAT labels: 11 chars, uppercase, no punctuation.
    var requiresShortUppercaseName: Bool {
        switch self {
        case .exfat, .fat32, .uefiShell: return true
        case .ntfs, .hfsPlus, .apfs: return false
        }
    }

    /// NTFS volume labels are up to 32 characters. HFS+/APFS keep the existing 24.
    var maxLabelLength: Int {
        switch self {
        case .exfat, .fat32, .uefiShell: return 11
        case .ntfs: return 32
        case .hfsPlus, .apfs: return 24
        }
    }

    var isUefiShell: Bool { self == .uefiShell }

    var defaultLabel: String { self == .uefiShell ? "UEFISHELL" : "USB" }

    func defaultLabel(for disk: Disk?) -> String {
        if self == .uefiShell { return "UEFISHELL" }
        return disk?.defaultVolumeLabel ?? "USB"
    }
}

// MARK: - Third-party NTFS formatter detection

/// Looks for a formattable NTFS personality registered by Paragon or Tuxera.
/// If both are installed, Paragon (`UFSD_NTFS`) wins. Apple's built-in `NTFS`
/// personality is ignored: macOS can read it but cannot format it.
enum NTFSFilesystemProbe {

    struct Match: Equatable {
        enum Vendor: String {
            case paragon
            case tuxera
        }
        let vendor: Vendor
        /// Exact diskutil personality string, e.g. `UFSD_NTFS` or `Tuxera NTFS`.
        let personality: String
        var displayName: String { vendor == .paragon ? "Paragon" : "Tuxera" }
    }

    static func detect() -> Match? {
        let plistRun = shell("/usr/sbin/diskutil", ["listFilesystems", "-plist"])
        if plistRun.status == 0 {
            switch parsePlist(plistRun.out) {
            case .invalid:
                break
            case .none:
                return nil
            case .found(let match):
                return match
            }
        }
        let textRun = shell("/usr/sbin/diskutil", ["listFilesystems"])
        let text = (String(data: textRun.out, encoding: .utf8) ?? "") + "\n" + textRun.err
        return parseText(text)
    }

    enum Result {
        case invalid
        case none
        case found(Match)
    }

    static func parsePlist(_ data: Data) -> Result {
        guard let obj = try? PropertyListSerialization.propertyList(from: data, format: nil) else {
            return .invalid
        }
        let entries: [[String: Any]]
        if let root = obj as? [String: Any],
           let arr = root["AllFilesystems"] as? [[String: Any]] {
            entries = arr
        } else if let arr = obj as? [[String: Any]] {
            entries = arr
        } else {
            return .invalid
        }

        var paragon: Match?
        var tuxera: Match?
        for entry in entries {
            let personality = stringValue(entry["Personality"])
                ?? stringValue(entry["Name"])
                ?? ""
            let canFormat = boolish(entry["CanFormat"])
            guard let match = classify(personality: personality, canFormat: canFormat) else { continue }
            switch match.vendor {
            case .paragon: if paragon == nil { paragon = match }
            case .tuxera:  if tuxera == nil { tuxera = match }
            }
        }
        if let paragon { return .found(paragon) }
        if let tuxera { return .found(tuxera) }
        return .none
    }

    static func parseText(_ text: String) -> Match? {
        var paragon: Match?
        var tuxera: Match?
        var current: String?
        var canFormat: Bool?

        func flush() {
            guard let personality = current else { return }
            if let match = classify(personality: personality, canFormat: canFormat) {
                switch match.vendor {
                case .paragon: if paragon == nil { paragon = match }
                case .tuxera:  if tuxera == nil { tuxera = match }
                }
            }
            current = nil
            canFormat = nil
        }

        for raw in text.components(separatedBy: .newlines) {
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }
            let indented = raw.first?.isWhitespace == true
            let lower = trimmed.lowercased()
            if !indented && looksLikePersonalityHeader(trimmed) {
                flush()
                current = trimmed
                canFormat = nil
                continue
            }
            if lower.contains("can format") {
                if lower.contains("yes") || lower.hasSuffix("true") { canFormat = true }
                else if lower.contains("no") || lower.hasSuffix("false") { canFormat = false }
            }
            if lower.contains("cannot be used for formatting")
                || lower.contains("formatting is not supported") {
                canFormat = false
            }
        }
        flush()
        return paragon ?? tuxera
    }

    /// Matches only Paragon / Tuxera personalities that can format.
    /// Never accepts Apple's built-in `NTFS` personality.
    static func classify(personality: String, canFormat: Bool?) -> Match? {
        let name = personality.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }
        if name.compare("NTFS", options: .caseInsensitive) == .orderedSame { return nil }

        let folded = name.lowercased()
        let isParagon = name.compare("UFSD_NTFS", options: .caseInsensitive) == .orderedSame
            || (folded.contains("ufsd") && folded.contains("ntfs"))
        let isTuxera = name.compare("Tuxera NTFS", options: .caseInsensitive) == .orderedSame
            || (folded.contains("tuxera") && folded.contains("ntfs"))
        guard isParagon || isTuxera else { return nil }
        if let canFormat, !canFormat { return nil }
        if isParagon { return Match(vendor: .paragon, personality: name) }
        return Match(vendor: .tuxera, personality: name)
    }

    private static func looksLikePersonalityHeader(_ line: String) -> Bool {
        if line.hasPrefix("-") { return false }
        let lower = line.lowercased()
        let skipPrefixes = [
            "personalit", "formattable", "these file", "these are",
            "file system types", "available:", "----"
        ]
        if skipPrefixes.contains(where: { lower.hasPrefix($0) }) { return false }
        if lower.hasPrefix("used for") || lower.hasPrefix("type:") { return false }
        if lower.hasPrefix("can format") || lower.hasPrefix("supports") { return false }
        return true
    }

    private static func stringValue(_ value: Any?) -> String? {
        if let s = value as? String {
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            return t.isEmpty ? nil : t
        }
        return nil
    }

    private static func boolish(_ value: Any?) -> Bool? {
        if let b = value as? Bool { return b }
        if let n = value as? NSNumber { return n.boolValue }
        if let s = value as? String {
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if ["yes", "true", "1"].contains(t) { return true }
            if ["no", "false", "0"].contains(t) { return false }
        }
        return nil
    }
}

// MARK: - Console model

enum LogLevel {
    case step      // plain-English "what's happening now"
    case info
    case success
    case warning
    case error
    case detail    // raw tool output, shown dimmed / behind "Show details"
}

struct ConsoleLine: Identifiable {
    let id: Int
    let level: LogLevel
    let text: String
}

enum RunOutcome: Equatable {
    case success(title: String, detail: String)
    case preview(title: String, detail: String)
    case failure(title: String, detail: String)
    case ejected(title: String, detail: String)
}

// MARK: - Runner

final class FormatRunner: ObservableObject {

    /// Full raw log (no level markers). The Copy button copies this.
    @Published private(set) var console: String = ""
    /// Parsed lines for the friendly console view.
    @Published private(set) var lines: [ConsoleLine] = []
    @Published private(set) var isRunning: Bool = false
    @Published private(set) var lastExitOK: Bool? = nil
    @Published private(set) var removableAccessBlocked: Bool = false
    @Published private(set) var outcome: RunOutcome? = nil
    /// Set after a real (non-dry-run) format succeeds. Holds the settings key the
    /// format ran with, so the UI can offer Eject until the user changes something.
    @Published private(set) var readyDisk: Disk? = nil
    @Published private(set) var readyKey: String? = nil
    /// Set by `refreshNTFSSupport()`. The diskutil personality to use when
    /// formatting NTFS, or nil if Paragon / Tuxera is not installed.
    @Published private(set) var ntfsFormatter: NTFSFilesystemProbe.Match? = nil

    private var pendingStageLabel: String? = nil
    private var tailTimer: Timer?
    private var logURL: URL?
    private var readOffset: UInt64 = 0
    private var partial: String = ""
    private var nextLineID = 0
    private var sleepAssertionID: IOPMAssertionID = 0
    private var sleepAssertionHeld = false
    private var askedForNotificationAuthorization = false

    // Current job context
    private var job: Job?

    private struct Job {
        let disk: Disk
        let fs: FSChoice
        let label: String
        let scheme: String
        let dryRun: Bool
        let key: String
        let scriptURL: URL
        let envURL: URL
        let helperURL: URL?
        let environment: [String: String]
        var elevated: Bool
        var attemptStartOffset: UInt64
    }

    /// Where the UEFI shell payload lives: bundle Resources first, then Application Support.
    static func shellBinaryURL(
        bundleURL: URL = AppBundleRename.resolvedRunningBundleURL()
    ) -> URL? {
        let bundled = bundleURL
            .appendingPathComponent("Contents/Resources/Shell.efi")
        if FileManager.default.fileExists(atPath: bundled.path) { return bundled }
        let support = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Wipeout/Shell.efi")
        if FileManager.default.fileExists(atPath: support.path) { return support }
        return nil
    }

    static var shellBinaryHint: String {
        "~/Library/Application Support/Wipeout/Shell.efi"
    }

    /// Copy the identity helper next to the staged script so the elevated re-check
    /// can read the same IORegistry serial and vendor as the app.
    static func stageSerialHelper(
        beside scriptURL: URL,
        bundleURL: URL = AppBundleRename.resolvedRunningBundleURL()
    ) -> URL? {
        let candidates = [
            bundleURL.appendingPathComponent("Contents/MacOS/wipeout-id"),
        ]
        guard let source = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0.path) }) else {
            return nil
        }
        let dest = scriptURL.deletingLastPathComponent().appendingPathComponent("wipeout-id-\(UUID().uuidString)")
        do {
            if FileManager.default.fileExists(atPath: dest.path) {
                try FileManager.default.removeItem(at: dest)
            }
            try FileManager.default.copyItem(at: source, to: dest)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dest.path)
            return dest
        } catch {
            return nil
        }
    }

    // MARK: Public

    func clear() {
        console = ""
        lines = []
        lastExitOK = nil
        outcome = nil
    }

    func appendLocal(_ line: String) {
        emit(.info, line)
    }

    /// Forget the "drive ready" state (user changed device or settings).
    func clearReady() {
        guard readyDisk != nil || readyKey != nil else { return }
        readyDisk = nil
        readyKey = nil
        if case .success = outcome { outcome = nil }
    }

    /// Re-probe `diskutil listFilesystems` for a formattable Paragon or Tuxera
    /// NTFS personality. Called at launch and whenever the disk list is rescanned.
    func refreshNTFSSupport() {
        let found = NTFSFilesystemProbe.detect()
        if found != ntfsFormatter {
            ntfsFormatter = found
        }
    }

    func start(disk: Disk, fs: FSChoice, volumeName: String, dryRun: Bool, deepWipe: Bool,
               schemeOverride: String? = nil, settingsKey: String = "") {
        guard !isRunning else { return }
        guard !disk.isBootDisk else {
            emit(.error, "Refused: \(disk.devNode) backs the running system.")
            return
        }
        guard !disk.isInternalFixed else {
            emit(.error, "Refused: \(disk.devNode) is an internal fixed disk.")
            return
        }
        guard disk.hasStableIdentity else {
            emit(.error, "Refused: \(disk.devNode) has no stable identifier (disk UUID, media UUID, or hardware serial).")
            return
        }
        if disk.isDuplicateIdentity {
            emit(.error, DiskScanner.duplicateIdentityMessage)
            return
        }
        switch DiskScanner.liveDiskListingResult() {
        case .failed(let message):
            emit(.error, message)
            return
        case .disks(let disks):
            if DiskScanner.duplicateIdentityRefusal(disk, among: disks) != nil {
                emit(.error, DiskScanner.duplicateIdentityMessage)
                return
            }
        }
        if let reason = DiskScanner.verifyTarget(disk) {
            emit(.error, "Refused: \(reason)")
            return
        }

        if fs.isUefiShell && FormatRunner.shellBinaryURL() == nil {
            emit(.error, "Refused: Shell.efi not found. Put it at \(FormatRunner.shellBinaryHint) and try again.")
            return
        }

        if fs == .ntfs && ntfsFormatter == nil {
            emit(.error, "NTFS needs Paragon NTFS or Tuxera NTFS for Mac installed.")
            return
        }

        let label = FormatRunner.sanitize(volumeName, for: fs)
        let scheme = schemeOverride ?? fs.scheme
        let tmp = FileManager.default.temporaryDirectory
        let token = UUID().uuidString
        let scriptURL = tmp.appendingPathComponent("wipeout-\(token).sh")
        let envURL = tmp.appendingPathComponent("wipeout-\(token).env")
        let logFileURL = tmp.appendingPathComponent("wipeout-\(token).log")

        var environment = FormatRunner.scriptEnvironment(
            disk: disk,
            fs: fs,
            volumeName: label,
            dryRun: dryRun,
            deepWipe: deepWipe,
            scheme: scheme,
            logPath: logFileURL.path,
            filesystemType: fs.diskutilType(ntfsPersonality: ntfsFormatter?.personality)
        )
        let helperURL = FormatRunner.stageSerialHelper(beside: scriptURL)
        if let helperURL {
            environment["WIPEOUT_ID_HELPER"] = helperURL.path
        }
        let body = FormatRunner.scriptBody()
        do {
            try body.write(to: scriptURL, atomically: true, encoding: .utf8)
            try FormatRunner.envFileBody(environment).write(to: envURL, atomically: true, encoding: .utf8)
            FileManager.default.createFile(atPath: logFileURL.path, contents: nil)
        } catch {
            FormatRunner.removeStagedJobFiles(scriptURL: scriptURL, envURL: envURL, helperURL: helperURL)
            emit(.error, "Could not stage the format script: \(error.localizedDescription)")
            return
        }

        isRunning = true
        if IdleSleepAssertion.shouldHold(dryRun: dryRun) {
            holdIdleSleepAssertion()
            requestNotificationAuthorizationIfNeeded()
        }
        lastExitOK = nil
        outcome = nil
        readyDisk = nil
        readyKey = nil
        removableAccessBlocked = false
        pendingStageLabel = (fs.isUefiShell && !dryRun) ? label : nil
        readOffset = 0
        partial = ""
        logURL = logFileURL
        job = Job(disk: disk, fs: fs, label: label, scheme: scheme, dryRun: dryRun,
                  key: settingsKey, scriptURL: scriptURL, envURL: envURL, helperURL: helperURL,
                  environment: environment, elevated: false, attemptStartOffset: 0)
        startTail()
        if dryRun {
            emit(.info, "Dry run: nothing will be written, and no password is requested.")
        } else {
            emit(.info, "This format runs as you. External drives do not need an administrator password or Full Disk Access. A password is requested only if macOS refuses a diskutil step for lack of permission, or if diskutil reports it couldn't open the device.")
        }
        runAttempt()
    }

    /// Total time spent retrying an eject before giving up.
    static let ejectRetryBudget: TimeInterval = 4

    enum EjectResolution: Equatable {
        case ejected
        case failed(String)
    }

    /// A successful eject, or a disk that vanished mid-eject, counts as ejected.
    /// A disk that is still present is a failure, and the blocking process is named when known.
    static func ejectResolution(exitOK: Bool, diskPresent: Bool, blocker: String?) -> EjectResolution {
        if exitOK || !diskPresent { return .ejected }
        if let blocker, !blocker.isEmpty {
            return .failed("\(blocker) is using the drive. Quit it, then click Eject again or use Finder.")
        }
        return .failed("Quit any app using the drive, then click Eject again or use Finder.")
    }

    /// First process named by `lsof` on the mount point, if any.
    static func blockerName(fromLsof output: String) -> String? {
        for line in output.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("COMMAND") { continue }
            let command = trimmed.split(whereSeparator: { $0.isWhitespace }).first.map(String.init) ?? ""
            if !command.isEmpty { return command }
        }
        return nil
    }

    /// The disk is gone only when its /dev node no longer exists.
    /// A failed `diskutil info` is not treated as ejected.
    static func diskDevicePresent(_ bsdName: String) -> Bool {
        FileManager.default.fileExists(atPath: "/dev/\(bsdName)")
    }

    /// Mount points currently published for this whole disk, its partitions,
    /// and any APFS container synthesized from those partitions.
    /// Pre-format volume names are not used.
    static func currentMountPoints(
        wholeDisk: String,
        listPlist: Data,
        mountPointFor: (String) -> String?
    ) -> [String] {
        var idents = [wholeDisk]
        var listedMounts: [String: String] = [:]
        if let root = plist(listPlist),
           let disks = root["AllDisksAndPartitions"] as? [[String: Any]] {
            var stores: Set<String> = [wholeDisk]
            for disk in disks where (disk["DeviceIdentifier"] as? String) == wholeDisk {
                if let mount = disk["MountPoint"] as? String, !mount.isEmpty {
                    listedMounts[wholeDisk] = mount
                }
                for part in disk["Partitions"] as? [[String: Any]] ?? [] {
                    if let ident = part["DeviceIdentifier"] as? String, !idents.contains(ident) {
                        idents.append(ident)
                        stores.insert(ident)
                    }
                    if let ident = part["DeviceIdentifier"] as? String,
                       let mount = part["MountPoint"] as? String, !mount.isEmpty {
                        listedMounts[ident] = mount
                    }
                }
            }
            for disk in disks {
                let physicalStores = disk["APFSPhysicalStores"] as? [[String: Any]] ?? []
                let belongs = physicalStores.contains { store in
                    let dev = (store["DeviceIdentifier"] as? String)
                        ?? (store["APFSPhysicalStore"] as? String)
                        ?? ""
                    return stores.contains(dev) || wholeDiskIdentifier(dev) == wholeDisk
                }
                guard belongs else { continue }
                if let ident = disk["DeviceIdentifier"] as? String, !idents.contains(ident) {
                    idents.append(ident)
                }
                for volume in disk["APFSVolumes"] as? [[String: Any]] ?? [] {
                    if let ident = volume["DeviceIdentifier"] as? String, !idents.contains(ident) {
                        idents.append(ident)
                    }
                    if let ident = volume["DeviceIdentifier"] as? String,
                       let mount = volume["MountPoint"] as? String, !mount.isEmpty {
                        listedMounts[ident] = mount
                    }
                }
            }
        }
        var mounts: [String] = []
        for ident in idents {
            let mount = mountPointFor(ident) ?? listedMounts[ident]
            if let mount, !mount.isEmpty, !mounts.contains(mount) {
                mounts.append(mount)
            }
        }
        return mounts
    }

    private static func wholeDiskIdentifier(_ ident: String) -> String {
        var name = ident
        if name.hasPrefix("/dev/") { name.removeFirst(5) }
        if name.hasPrefix("r") { name.removeFirst() }
        if let range = name.range(of: #"s[0-9].*$"#, options: .regularExpression) {
            name.removeSubrange(range)
        }
        return name
    }

    /// Eject the drive that was just formatted. Runs as the logged-in user.
    /// Retries are bounded to a few seconds. If the disk disappears, that is
    /// reported as ejected even when diskutil returned an error.
    func eject(_ disk: Disk, completion: @escaping () -> Void) {
        guard !isRunning else { return }
        isRunning = true
        let name = disk.id
        emit(.step, "Ejecting \(name)…")
        DispatchQueue.global(qos: .userInitiated).async {
            let deadline = Date().addingTimeInterval(FormatRunner.ejectRetryBudget)
            var lines: [String] = []
            var exitOK = false
            while Date() < deadline {
                if !FormatRunner.diskDevicePresent(name) {
                    exitOK = false
                    break
                }
                let remaining = max(0.2, deadline.timeIntervalSinceNow)
                let r = FormatRunner.shellWithTimeout("/usr/sbin/diskutil", ["eject", disk.devNode], timeout: remaining)
                let out = String(data: r.out, encoding: .utf8) ?? ""
                lines.append(contentsOf: (out + r.err).split(separator: "\n").map(String.init))
                if r.status == 0 {
                    exitOK = true
                    break
                }
                if !FormatRunner.diskDevicePresent(name) { break }
                Thread.sleep(forTimeInterval: 0.25)
            }
            let present = FormatRunner.diskDevicePresent(name)
            let blocker = present ? FormatRunner.blockingProcess(for: disk, diskutilMessage: lines.joined(separator: "\n")) : nil
            let resolution = FormatRunner.ejectResolution(exitOK: exitOK, diskPresent: present, blocker: blocker)
            DispatchQueue.main.async {
                for l in lines { self.emit(.detail, l) }
                switch resolution {
                case .ejected:
                    self.emit(.success, "Ejected \(name). You can unplug the drive.")
                    self.outcome = .ejected(title: "Ejected", detail: "\(disk.mediaName) is safe to unplug.")
                    self.readyDisk = nil
                    self.readyKey = nil
                case .failed(let detail):
                    self.emit(.error, "Couldn't eject \(name). \(detail)")
                    self.outcome = .failure(title: "Eject failed", detail: detail)
                }
                self.isRunning = false
                completion()
            }
        }
    }

    private static func blockingProcess(for disk: Disk, diskutilMessage: String) -> String? {
        let listed = shell("/usr/sbin/diskutil", ["list", "-plist"])
        let mounts = currentMountPoints(wholeDisk: disk.id, listPlist: listed.out) { ident in
            let info = shell("/usr/sbin/diskutil", ["info", "-plist", "/dev/\(ident)"])
            guard info.status == 0, let d = plist(info.out) else { return nil }
            return d["MountPoint"] as? String
        }
        for mount in mounts {
            let listed = shell("/usr/sbin/lsof", [mount])
            let text = String(data: listed.out, encoding: .utf8) ?? ""
            if let name = blockerName(fromLsof: text) { return name }
        }
        let lower = diskutilMessage.lowercased()
        if lower.contains("mds") || lower.contains("spotlight") { return "Spotlight" }
        return nil
    }

    /// Run a command and stop it if it exceeds `timeout`.
    static func shellWithTimeout(_ path: String, _ args: [String], timeout: TimeInterval) -> (status: Int32, out: Data, err: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        let outPipe = Pipe()
        let errPipe = Pipe()
        p.standardOutput = outPipe
        p.standardError = errPipe
        do {
            try p.run()
        } catch {
            return (-1, Data(), "launch failed: \(error.localizedDescription)")
        }
        let group = DispatchGroup()
        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            p.waitUntilExit()
            group.leave()
        }
        if group.wait(timeout: .now() + timeout) == .timedOut {
            p.terminate()
            _ = group.wait(timeout: .now() + 0.5)
            if p.isRunning { kill(p.processIdentifier, SIGKILL) }
        }
        let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
        let status = p.isRunning ? Int32(-1) : p.terminationStatus
        return (status, outData, String(data: errData, encoding: .utf8) ?? "")
    }

    // MARK: Running

    /// First attempt runs the script as the logged-in user (no password).
    /// diskutil talks to DiskArbitration / diskmanagementd, which lets the console
    /// user erase and partition external drives. Only if macOS refuses with a
    /// permission error do we retry once through the old administrator prompt.
    private func runAttempt() {
        guard var j = job else { return }
        j.attemptStartOffset = readOffset
        job = j
        let scriptPath = j.scriptURL.path
        let envPath = j.envURL.path
        let environment = j.environment
        let elevated = j.elevated
        DispatchQueue.global(qos: .userInitiated).async {
            let r: (status: Int32, out: Data, err: String)
            if elevated {
                // Administrator privileges starts a clean root environment, so the
                // job values are loaded from a sidecar file with shell quoting.
                let command = "set -a; . \(FormatRunner.shellSingleQuoted(envPath)); set +a; exec /bin/bash \(FormatRunner.shellSingleQuoted(scriptPath))"
                let osa = "do shell script \(FormatRunner.appleScriptString(command)) with administrator privileges"
                r = shell("/usr/bin/osascript", ["-e", osa])
            } else {
                r = shell("/bin/bash", [scriptPath], environment: environment)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                self.attemptFinished(status: r.status, stderr: r.err)
            }
        }
    }

    private func attemptFinished(status: Int32, stderr: String) {
        drain()
        guard var j = job else { return }

        if status != 0 && !j.elevated && !j.dryRun && permissionFailure(since: j.attemptStartOffset, stderr: stderr) {
            emit(.warning, "macOS refused this diskutil step, or reported it couldn't open the device. Asking for your password once to finish.")
            j.elevated = true
            job = j
            runAttempt()
            return
        }

        flushPartial()
        tailTimer?.invalidate()
        tailTimer = nil

        if status == 0 {
            if pendingStageLabel != nil {
                pendingStageLabel = nil
                stageUefiShell()
                return
            }
            succeed()
        } else {
            let err = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            if j.elevated && err.contains("-128") {
                emit(.error, "Cancelled: administrator approval was dismissed. Nothing more was written.")
                fail(title: "Cancelled", detail: "The password prompt was dismissed. The drive may be partly erased; run again to finish.")
            } else {
                if !err.isEmpty { emit(.error, err) }
                let reason = lastErrorLine() ?? "The format script exited with code \(status)."
                fail(title: "Format failed", detail: reason)
            }
        }
    }

    private func succeed() {
        guard let j = job else { return }
        lastExitOK = true
        if j.dryRun {
            emit(.success, "Preview finished. Nothing was written to \(j.disk.id).")
            outcome = .preview(title: "Preview finished",
                               detail: "Nothing was written. Turn off Dry run to format \(j.disk.id).")
        } else {
            let what = "\(j.disk.sizeString) \(FormatRunner.friendlyFS(j.fs)) (\(j.scheme))"
            emit(.success, "Done. \(j.label) is ready: \(what).")
            // Keep the job running until the off-main verify finishes so the
            // main thread is not blocked on diskutil.
            DispatchQueue.global(qos: .userInitiated).async {
                let result = FormatRunner.formattedVolumeResult(job: j)
                DispatchQueue.main.async {
                    self.emit(result.confirmed ? .info : .warning, result.line)
                    self.outcome = .success(title: "Drive ready", detail: "\(j.label) on \(j.disk.id) — \(what). Eject it before unplugging.")
                    self.readyDisk = j.disk
                    self.readyKey = j.key
                    self.postJobNotification(JobNotificationText.success(label: j.label))
                    self.cleanupJob()
                }
            }
            return
        }
        cleanupJob()
    }

    private func fail(title: String, detail: String) {
        lastExitOK = false
        outcome = .failure(title: title, detail: detail)
        if let j = job, !j.dryRun {
            postJobNotification(JobNotificationText.failure)
        }
        cleanupJob()
    }

    private func cleanupJob() {
        releaseIdleSleepAssertion()
        if let j = job {
            FormatRunner.removeStagedJobFiles(scriptURL: j.scriptURL, envURL: j.envURL, helperURL: j.helperURL)
            if let logPath = j.environment["WIPEOUT_LOG"] {
                FormatRunner.removeEraseStartedFlag(logPath: logPath)
            }
        } else if let logURL {
            FormatRunner.removeEraseStartedFlag(logPath: logURL.path)
        }
        job = nil
        isRunning = false
    }

    /// Remove the staged script, env sidecar, and serial helper for one job.
    /// The erase-started flag stays until `cleanupJob`, so the elevated retry
    /// can still see that the disk may already be partly erased.
    static func removeStagedJobFiles(scriptURL: URL, envURL: URL, helperURL: URL?) {
        try? FileManager.default.removeItem(at: scriptURL)
        try? FileManager.default.removeItem(at: envURL)
        if let helperURL {
            try? FileManager.default.removeItem(at: helperURL)
        }
    }

    /// Delete the erase-started sidecar after the job has fully ended.
    static func removeEraseStartedFlag(logPath: String) {
        try? FileManager.default.removeItem(at: eraseStartedFlagURL(logPath: logPath))
    }

    /// Sidecar written when a destructive step begins, so the elevated retry
    /// still knows the disk may already be partly erased.
    static func eraseStartedFlagURL(logPath: String) -> URL {
        URL(fileURLWithPath: logPath + ".erase-started")
    }

    /// A zero pass counts as finished only when diskutil exits 0, does not print
    /// the zeroDisk cancel line, and prints `Finished erase on` the actual target.
    /// A volume name that merely contains "canceled" does not fail the pass.
    static func zeroPassSucceeded(exitCode: Int32, output: String, target: String) -> Bool {
        if exitCode != 0 { return false }
        let lower = output.lowercased()
        if lower.contains("forced zerodisk canceled") || lower.contains("forced zerodisk cancelled") {
            return false
        }
        if lower.contains("diskutil: interrupted") {
            return false
        }
        let name = target.hasPrefix("/dev/") ? String(target.dropFirst(5)) : target
        for line in output.split(whereSeparator: \.isNewline) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if finishedEraseLine(trimmed, disk: name) { return true }
        }
        return false
    }

    static func finishedEraseLine(_ line: String, disk: String) -> Bool {
        let prefixes = ["Finished erase on \(disk)", "Finished erase on /dev/\(disk)"]
        for prefix in prefixes {
            if line == prefix { return true }
            if line.hasPrefix(prefix + " ") || line.hasPrefix(prefix + "(") { return true }
        }
        return false
    }

    /// True when this attempt's output looks like macOS refused for lack of privilege.
    private func permissionFailure(since offset: UInt64, stderr: String) -> Bool {
        var text = stderr
        if let url = logURL, let fh = try? FileHandle(forReadingFrom: url) {
            defer { try? fh.close() }
            try? fh.seek(toOffset: offset)
            text += String(data: fh.readDataToEndOfFile(), encoding: .utf8) ?? ""
        }
        let t = text.lowercased()
        let needles = ["permission denied", "not permitted", "not privileged", "insufficient privilege",
                       "must be root", "requires root", "run as root", "root privileges",
                       "not authorized", "authorization", "couldn't open device", "-69877"]
        return needles.contains { t.contains($0) }
    }

    private func lastErrorLine() -> String? {
        lines.last(where: { $0.level == .error })?.text
    }

    // MARK: Log tailing / parsing

    private func startTail() {
        tailTimer?.invalidate()
        let t = Timer(timeInterval: 0.2, repeats: true) { [weak self] _ in self?.drain() }
        RunLoop.main.add(t, forMode: .common)
        tailTimer = t
    }

    private func drain() {
        guard let url = logURL, let fh = try? FileHandle(forReadingFrom: url) else { return }
        defer { try? fh.close() }
        try? fh.seek(toOffset: readOffset)
        let data = fh.readDataToEndOfFile()
        guard !data.isEmpty else { return }
        readOffset += UInt64(data.count)
        guard let chunk = String(data: data, encoding: .utf8) else { return }
        partial += chunk
        while let nl = partial.firstIndex(of: "\n") {
            let raw = String(partial[..<nl])
            partial = String(partial[partial.index(after: nl)...])
            ingest(raw)
        }
    }

    private func flushPartial() {
        if !partial.isEmpty {
            ingest(partial)
            partial = ""
        }
    }

    /// Script lines carry an optional "@@LEVEL " marker; anything else is raw tool output.
    private func ingest(_ rawLine: String) {
        // Progress bars use carriage returns; keep only the latest state.
        let line = rawLine.split(separator: "\r", omittingEmptySubsequences: false).last.map(String.init) ?? rawLine
        if line.hasPrefix("@@PROGRESS ") {
            emitProgress(String(line.dropFirst("@@PROGRESS ".count)))
            return
        }
        let markers: [(String, LogLevel)] = [("@@STEP ", .step), ("@@INFO ", .info), ("@@OK ", .success),
                                             ("@@WARN ", .warning), ("@@ERR ", .error), ("@@CMD ", .detail)]
        for (m, level) in markers where line.hasPrefix(m) {
            let text = String(line.dropFirst(m.count))
            emit(level, level == .detail ? "$ " + text : text)
            return
        }
        for cleaned in ZeroPassOutput.consoleLines(from: line) {
            emit(.detail, cleaned)
        }
    }

    /// Replace the last zero-pass status line instead of appending a new one.
    private func emitProgress(_ text: String) {
        if let last = lines.last, last.text.hasPrefix("Zero pass:") {
            lines[lines.count - 1] = ConsoleLine(id: last.id, level: .info, text: text)
            if console.hasSuffix(last.text + "\n") {
                console.removeLast(last.text.count + 1)
            }
            console += text + "\n"
            return
        }
        emit(.info, text)
    }

    private func emit(_ level: LogLevel, _ text: String) {
        console += text + "\n"
        lines.append(ConsoleLine(id: nextLineID, level: level, text: text))
        nextLineID += 1
    }

    // MARK: UEFI staging (runs in-process so macOS can prompt for removable volume access)

    private func stageUefiShell() {
        guard let src = FormatRunner.shellBinaryURL() else {
            emit(.error, "Shell.efi went missing between format and staging.")
            fail(title: "Staging failed", detail: "Shell.efi went missing between format and staging.")
            return
        }
        emit(.step, "Copying the UEFI shell onto the drive…")
        let diskID = job?.disk.id ?? ""
        let scheme = job?.scheme ?? "MBR"

        DispatchQueue.global(qos: .userInitiated).async {
            let fm = FileManager.default
            var waited = 0.0
            var mountPath = FormatRunner.formattedMountPoint(diskID: diskID, scheme: scheme)
            while mountPath == nil && waited < 15.0 {
                Thread.sleep(forTimeInterval: 0.5)
                waited += 0.5
                mountPath = FormatRunner.formattedMountPoint(diskID: diskID, scheme: scheme)
            }

            var out: [(LogLevel, String)] = []
            var ok = true
            var blocked = false

            if let mountPath, fm.fileExists(atPath: mountPath) {
                let volume = URL(fileURLWithPath: mountPath)
                out.append((.detail, "volume  : \(volume.path)"))
                let boot = volume.appendingPathComponent("EFI/BOOT")
                let dest = boot.appendingPathComponent("BOOTX64.EFI")
                do {
                    try fm.createDirectory(at: boot, withIntermediateDirectories: true)
                    if fm.fileExists(atPath: dest.path) { try fm.removeItem(at: dest) }
                    try fm.copyItem(at: src, to: dest)
                    try fm.createDirectory(at: volume.appendingPathComponent("Update"),
                                           withIntermediateDirectories: true)
                    out.append((.detail, "wrote   : EFI/BOOT/BOOTX64.EFI"))
                    out.append((.detail, "created : Update/"))
                    out.append((.info, "At the server's shell prompt: fs0: then cd \\Update"))
                } catch {
                    ok = false
                    let ns = error as NSError
                    if ns.code == NSFileWriteNoPermissionError || ns.code == 513 || ns.code == 1 {
                        blocked = true
                        out.append((.error, "macOS blocked writing to the removable volume."))
                        out.append((.warning, "Allow Wipeout under Privacy & Security > Files and Folders > Removable Volumes, then run again. The drive is already formatted, so a rerun only re-stages the files."))
                    } else {
                        out.append((.error, "Staging failed: \(error.localizedDescription)"))
                    }
                }
            } else {
                out.append((.error, "The formatted volume on \(diskID) never mounted."))
                ok = false
            }

            DispatchQueue.main.async {
                for (lvl, l) in out { self.emit(lvl, l) }
                self.removableAccessBlocked = blocked
                if ok {
                    self.succeed()
                } else {
                    self.fail(title: "UEFI shell not staged",
                              detail: blocked ? "macOS blocked writing to the drive. Allow Removable Volumes access and run again."
                                              : (self.lastErrorLine() ?? "Staging failed."))
                }
            }
        }
    }

    /// Identifier of the formatted data partition. GPT puts the data volume on s2.
    static func formattedPartitionID(diskID: String, scheme: String) -> [String] {
        scheme == "GPT" ? ["\(diskID)s2", "\(diskID)s1"] : ["\(diskID)s1", "\(diskID)s2"]
    }

    /// Confirm the recorded device is still present, then check the new volume.
    /// Safe to call off the main thread.
    static func formattedVolumeResult(jobDisk: Disk, fs: FSChoice, label: String, scheme: String) -> FormattedVolumeVerifier.Result {
        let whole = shell("/usr/sbin/diskutil", ["info", "-plist", jobDisk.devNode])
        let wholeData = whole.status == 0 ? whole.out : nil
        var liveSerial = ""
        if let wholeData, let info = plist(wholeData) {
            liveSerial = DiskScanner.usableSerial(DiskScanner.serialFromInfo(info))
            if liveSerial.isEmpty {
                var liveProtocol = jobDisk.busProtocol
                if let proto = info["BusProtocol"] as? String, !proto.isEmpty {
                    liveProtocol = proto
                }
                liveSerial = DiskScanner.hardwareSerial(bsdName: jobDisk.id, busProtocol: liveProtocol)
            }
        }
        if let warning = FormattedVolumeVerifier.identityWarning(
            recorded: jobDisk,
            wholeDiskInfo: wholeData,
            liveSerial: liveSerial
        ) {
            return FormattedVolumeVerifier.Result(confirmed: false, line: warning)
        }

        var info: [String: Any]?
        var waited = 0.0
        while waited <= 2.0 {
            for ident in FormatRunner.formattedPartitionID(diskID: jobDisk.id, scheme: scheme) {
                let r = shell("/usr/sbin/diskutil", ["info", "-plist", ident])
                guard r.status == 0, let d = plist(r.out) else { continue }
                let content = ((d["Content"] as? String) ?? "").uppercased()
                if content == "EFI" || content.contains("EFI") { continue }
                info = d
                if let mount = d["MountPoint"] as? String, !mount.isEmpty { break }
            }
            if let mount = info?["MountPoint"] as? String, !mount.isEmpty { break }
            Thread.sleep(forTimeInterval: 0.4)
            waited += 0.4
        }
        return FormattedVolumeVerifier.check(expectedLabel: label, expectedFS: fs, info: info)
    }

    private static func formattedVolumeResult(job: Job) -> FormattedVolumeVerifier.Result {
        formattedVolumeResult(jobDisk: job.disk, fs: job.fs, label: job.label, scheme: job.scheme)
    }

    private func holdIdleSleepAssertion() {
        guard !sleepAssertionHeld else { return }
        var assertionID: IOPMAssertionID = 0
        let status = IOPMAssertionCreateWithName(
            kIOPMAssertionTypePreventUserIdleSystemSleep as CFString,
            IOPMAssertionLevel(kIOPMAssertionLevelOn),
            "Wipeout is formatting a drive" as CFString,
            &assertionID
        )
        if status == kIOReturnSuccess {
            sleepAssertionID = assertionID
            sleepAssertionHeld = true
        }
    }

    private func releaseIdleSleepAssertion() {
        guard sleepAssertionHeld else { return }
        IOPMAssertionRelease(sleepAssertionID)
        sleepAssertionHeld = false
        sleepAssertionID = 0
    }

    private func requestNotificationAuthorizationIfNeeded() {
        guard Bundle.main.bundleURL.pathExtension == "app" else { return }
        guard !askedForNotificationAuthorization else { return }
        askedForNotificationAuthorization = true
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert]) { _, _ in }
    }

    private func postJobNotification(_ body: String) {
        guard Bundle.main.bundleURL.pathExtension == "app" else { return }
        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { settings in
            guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else {
                return
            }
            let content = UNMutableNotificationContent()
            content.title = "Wipeout"
            content.body = body
            let request = UNNotificationRequest(
                identifier: "wipeout-job-\(UUID().uuidString)",
                content: content,
                trigger: nil
            )
            center.add(request, withCompletionHandler: nil)
        }
    }

    /// Mount point of the formatted data partition. Uses diskutil's MountPoint
    /// for the slice that belongs to this disk, never `/Volumes/<label>`, which
    /// can already be taken by another volume.
    static func formattedMountPoint(diskID: String, scheme: String) -> String? {
        let slices = formattedPartitionID(diskID: diskID, scheme: scheme)
        for ident in slices {
            let r = shell("/usr/sbin/diskutil", ["info", "-plist", ident])
            guard r.status == 0, let d = plist(r.out) else { continue }
            let content = ((d["Content"] as? String) ?? "").uppercased()
            if content == "EFI" || content.contains("EFI") { continue }
            if let mount = d["MountPoint"] as? String, !mount.isEmpty {
                return mount
            }
        }
        return nil
    }

    // MARK: Script generation

    static func friendlyFS(_ fs: FSChoice) -> String {
        switch fs {
        case .exfat: return "exFAT"
        case .fat32, .uefiShell: return "FAT32"
        case .ntfs: return "NTFS"
        case .hfsPlus: return "Mac OS Extended"
        case .apfs: return "APFS"
        }
    }

    static func sanitize(_ raw: String, for fs: FSChoice) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        s = String(String.UnicodeScalarView(s.unicodeScalars.filter { allowed.contains($0) }))
        if s.isEmpty { s = "UNTITLED" }
        if fs.requiresShortUppercaseName {
            s = s.uppercased()
        }
        let limit = fs.maxLabelLength
        if s.count > limit { s = String(s.prefix(limit)) }
        return s
    }

    /// Values the format script reads from the environment. Device- and
    /// user-supplied strings never appear in the script source.
    static func scriptEnvironment(disk: Disk, fs: FSChoice, volumeName: String, dryRun: Bool, deepWipe: Bool, scheme: String, logPath: String, filesystemType: String? = nil) -> [String: String] {
        [
            "WIPEOUT_LOG": logPath,
            "WIPEOUT_DRY": dryRun ? "1" : "0",
            "WIPEOUT_DEEP": deepWipe ? "1" : "0",
            "WIPEOUT_UEFI": fs.isUefiShell ? "1" : "0",
            "WIPEOUT_DISK": disk.devNode,
            "WIPEOUT_NAME": disk.id,
            "WIPEOUT_SCHEME": scheme,
            "WIPEOUT_FSTYPE": filesystemType ?? fs.diskutilType(ntfsPersonality: nil),
            "WIPEOUT_FRIENDLY": friendlyFS(fs),
            "WIPEOUT_VOLNAME": volumeName,
            "WIPEOUT_SIZE": String(disk.sizeBytes),
            "WIPEOUT_MEDIA": disk.mediaName,
            "WIPEOUT_SIZESTR": disk.sizeString,
            "WIPEOUT_NTFS_NOTE": (fs == .exfat && scheme == "MBR") ? "1" : "0",
            "WIPEOUT_DISK_UUID": disk.diskUUID,
            "WIPEOUT_MEDIA_UUID": disk.mediaUUID,
            "WIPEOUT_SERIAL": disk.serial,
            "WIPEOUT_VENDOR": disk.vendor,
            "WIPEOUT_MODEL": disk.model,
            "WIPEOUT_WEAK": DiskScanner.isWeakSerial(disk.serial) && disk.diskUUID.isEmpty && disk.mediaUUID.isEmpty ? "1" : "0",
            "WIPEOUT_ZERO_BPS": String(Int(ZeroPassProgress.bytesPerSecond(isSDCard: disk.isSDCard))),
        ]
    }

    /// Sidecar used when the script is re-run through the administrator prompt,
    /// which does not inherit the app's environment.
    static func envFileBody(_ environment: [String: String]) -> String {
        environment.keys.sorted().map { key in
            "export \(key)=\(shellSingleQuoted(environment[key] ?? ""))"
        }.joined(separator: "\n") + "\n"
    }

    /// Static format script. All job values come from WIPEOUT_* environment variables.
    /// Production always pins `/usr/sbin/diskutil`. Tests may pass a stub path;
    /// that path is written into the script and is never read from the environment.
    static func scriptBody(diskutilPath: String = "/usr/sbin/diskutil") -> String {
        let diskutil = shellSingleQuoted(diskutilPath)
        let serialKeys = DiskScanner.diskutilSerialKeys.map { key in
            key.contains(" ") ? "\"\(key)\"" : key
        }.joined(separator: " ")
        return """
        #!/bin/bash
        set -u
        : "${WIPEOUT_LOG:?}"
        exec >>"$WIPEOUT_LOG" 2>&1

        DRY="${WIPEOUT_DRY:-0}"
        DEEP="${WIPEOUT_DEEP:-0}"
        UEFI="${WIPEOUT_UEFI:-0}"
        DISK="${WIPEOUT_DISK:?}"
        NAME="${WIPEOUT_NAME:?}"
        SCHEME="${WIPEOUT_SCHEME:?}"
        FSTYPE="${WIPEOUT_FSTYPE:?}"
        FRIENDLY="${WIPEOUT_FRIENDLY:?}"
        VOLNAME="${WIPEOUT_VOLNAME:?}"
        SIZE="${WIPEOUT_SIZE:?}"
        MEDIA="${WIPEOUT_MEDIA:-}"
        SIZESTR="${WIPEOUT_SIZESTR:-}"
        NTFS_NOTE="${WIPEOUT_NTFS_NOTE:-0}"
        EXPECT_DISK_UUID="${WIPEOUT_DISK_UUID:-}"
        EXPECT_MEDIA_UUID="${WIPEOUT_MEDIA_UUID:-}"
        EXPECT_SERIAL="${WIPEOUT_SERIAL:-}"
        EXPECT_VENDOR="${WIPEOUT_VENDOR:-}"
        EXPECT_MODEL="${WIPEOUT_MODEL:-}"
        EXPECT_WEAK="${WIPEOUT_WEAK:-0}"
        ERASE_FLAG="${WIPEOUT_LOG}.erase-started"
        if [ -f "$ERASE_FLAG" ]; then
          ERASE_STARTED=1
        else
          ERASE_STARTED=0
        fi
        MB=$(( SIZE / 1048576 ))

        step() { echo "@@STEP $*"; }
        info() { echo "@@INFO $*"; }
        progress() { echo "@@PROGRESS $*"; }
        ok()   { echo "@@OK $*"; }
        warn() { echo "@@WARN $*"; }
        err()  { echo "@@ERR $*"; }

        elapsed_text() {
          local s="$1"
          if [ "$s" -lt 60 ]; then
            printf '%ss' "$s"
          else
            printf '%dm %ds' $((s / 60)) $((s % 60))
          fi
        }

        # Live percent only when diskutil prints a standalone N%. The TTY
        # scale 0%..10%..20% is ignored. Redirected output usually has none.
        parsed_percent() {
          local text parsed
          text=$(/usr/bin/tr '\\r' '\\n' < "$ZERO_LOG" 2>/dev/null | /usr/bin/sed -E 's/[0-9]+%\\.\\.[0-9%.]+//g')
          parsed=$(printf '%s' "$text" | /usr/bin/grep -oE '[0-9]{1,3}%' | /usr/bin/tail -n 1 | /usr/bin/tr -d '%')
          printf '%s' "$parsed"
        }

        emit_zero_progress() {
          local elapsed="$1"
          local elapsed_s parsed pct bps
          elapsed_s=$(elapsed_text "$elapsed")
          parsed=$(parsed_percent)
          if [ -n "$parsed" ] && [ "$parsed" -ge 0 ] 2>/dev/null && [ "$parsed" -le 100 ]; then
            if [ "$parsed" -gt 99 ]; then parsed=99; fi
            progress "Zero pass: ${parsed}% · ${elapsed_s} elapsed"
            return
          fi
          bps="${WIPEOUT_ZERO_BPS:-40000000}"
          if [ "$SIZE" -gt 0 ] && [ "$bps" -gt 0 ]; then
            pct=$(( elapsed * bps * 100 / SIZE ))
          else
            pct=0
          fi
          if [ "$pct" -gt 99 ]; then pct=99; fi
          if [ "$pct" -lt 0 ]; then pct=0; fi
          progress "Zero pass: ~${pct}% · ${elapsed_s} elapsed (estimate)"
        }
        run() {
          echo "@@CMD $*"
          if [ "$DRY" -eq 1 ]; then return 0; fi
          "$@"
        }

        DISKUTIL=\(diskutil)

        plist_raw() {
          printf '%s' "$1" | /usr/bin/plutil -extract "$2" raw -o - - 2>/dev/null || true
        }

        whole_disk() {
          local ident="$1"
          ident="${ident#/dev/}"
          ident="${ident#r}"
          printf '%s' "$ident" | /usr/bin/sed -E 's/s[0-9].*$//'
        }

        usable_serial() {
          local serial="$1"
          serial="${serial#"${serial%%[![:space:]]*}"}"
          serial="${serial%"${serial##*[![:space:]]}"}"
          case "$serial" in
            ""|*[!0]*) printf '%s' "$serial" ;;
            *) printf '' ;;
          esac
        }

        read_serial() {
          local info="$1" name="$2" protocol="$3" key serial=""
          for key in \(serialKeys); do
            serial=$(usable_serial "$(plist_raw "$info" "$key")")
            if [ -n "$serial" ]; then
              printf '%s' "$serial"
              return
            fi
          done
          if [ -n "${WIPEOUT_ID_HELPER:-}" ] && [ -x "$WIPEOUT_ID_HELPER" ]; then
            serial=$(usable_serial "$("$WIPEOUT_ID_HELPER" "$name" "$protocol" 2>/dev/null || true)")
          fi
          printf '%s' "$serial"
        }

        is_weak_serial() {
          local serial="$1" first stripped i len c start end run a b asc desc
          serial=$(usable_serial "$serial")
          if [ -z "$serial" ]; then return 0; fi
          first="${serial:0:1}"
          stripped="${serial//$first/}"
          if [ -z "$stripped" ]; then return 0; fi
          i=0
          len=${#serial}
          while [ "$i" -lt "$len" ]; do
            c="${serial:$i:1}"
            case "$c" in
              [0-9])
                start=$i
                end=$((i + 1))
                while [ "$end" -lt "$len" ]; do
                  c="${serial:$end:1}"
                  case "$c" in
                    [0-9]) end=$((end + 1)) ;;
                    *) break ;;
                  esac
                done
                run=$((end - start))
                if [ "$run" -ge 6 ]; then
                  asc=1
                  desc=1
                  a=$start
                  while [ $((a + 1)) -lt "$end" ]; do
                    b=$((a + 1))
                    if [ $(( ${serial:$b:1} - ${serial:$a:1} )) -ne 1 ]; then asc=0; fi
                    if [ $(( ${serial:$a:1} - ${serial:$b:1} )) -ne 1 ]; then desc=0; fi
                    a=$b
                  done
                  if [ "$asc" -eq 1 ] || [ "$desc" -eq 1 ]; then return 0; fi
                fi
                i=$end
                ;;
              *) i=$((i + 1)) ;;
            esac
          done
          return 1
        }

        listing_refusal() {
          local why="$1"
          if [ "$ERASE_STARTED" = "1" ]; then
            err "Refused: ${why}. The disk may be partly erased. Click Rescan, then run the format again."
          else
            err "Refused: ${why}. Nothing was erased."
          fi
          exit 25
        }

        refuse_duplicates() {
          local list other info i found oserial ouuid omedia_uuid osize omedia oprotocol
          if ! list=$("$DISKUTIL" list -plist physical 2>/dev/null); then
            listing_refusal "could not list connected drives"
          fi
          if ! printf '%s' "$list" | /usr/bin/plutil -lint - >/dev/null 2>&1; then
            listing_refusal "could not list connected drives"
          fi
          found=0
          i=0
          while other=$(plist_raw "$list" "WholeDisks.$i"); [ -n "$other" ]; do
            i=$((i + 1))
            if [ "$other" = "$NAME" ]; then
              found=1
              continue
            fi
            if ! info=$("$DISKUTIL" info -plist "/dev/$other" 2>/dev/null); then
              listing_refusal "could not read a connected drive"
            fi
            if ! printf '%s' "$info" | /usr/bin/plutil -lint - >/dev/null 2>&1; then
              listing_refusal "could not read a connected drive"
            fi
            ouuid=$(plist_raw "$info" DiskUUID)
            omedia_uuid=$(plist_raw "$info" MediaUUID)
            osize=$(plist_raw "$info" Size)
            if [ -z "$osize" ]; then osize=$(plist_raw "$info" TotalSize); fi
            omedia=$(plist_raw "$info" MediaName)
            if [ -z "$omedia" ]; then omedia=$(plist_raw "$info" IORegistryEntryName); fi
            omedia="${omedia#"${omedia%%[![:space:]]*}"}"
            omedia="${omedia%"${omedia##*[![:space:]]}"}"
            oprotocol=$(plist_raw "$info" BusProtocol)
            oserial=$(read_serial "$info" "$other" "$oprotocol")
            if [ -n "$EXPECT_DISK_UUID" ] && [ -n "$ouuid" ] && [ "$ouuid" = "$EXPECT_DISK_UUID" ]; then
              err "Two identical drives are connected with the same serial number. Unplug one, then click Rescan."
              exit 25
            fi
            if [ -n "$EXPECT_MEDIA_UUID" ] && [ -n "$omedia_uuid" ] && [ "$omedia_uuid" = "$EXPECT_MEDIA_UUID" ]; then
              err "Two identical drives are connected with the same serial number. Unplug one, then click Rescan."
              exit 25
            fi
            if [ -n "$EXPECT_SERIAL" ] && [ -n "$oserial" ] && [ "$oserial" = "$EXPECT_SERIAL" ]; then
              if [ "$EXPECT_WEAK" = "1" ]; then
                if [ -z "$ouuid" ] && [ -z "$omedia_uuid" ] && is_weak_serial "$oserial" \\
                  && [ "$osize" = "$SIZE" ] && [ "$omedia" = "$EXPECT_MODEL" ]; then
                  err "Two identical drives are connected with the same serial number. Unplug one, then click Rescan."
                  exit 25
                fi
              else
                err "Two identical drives are connected with the same serial number. Unplug one, then click Rescan."
                exit 25
              fi
            fi
          done
          if [ "$found" -ne 1 ]; then
            listing_refusal "could not list connected drives"
          fi
        }

        verify_target() {
          local info uuid media_uuid size media internal removable ejectable protocol root data store boot
          if ! info=$("$DISKUTIL" info -plist "$DISK" 2>/dev/null); then
            err "Refused: ${NAME} disappeared before the wipe."
            exit 20
          fi
          uuid=$(plist_raw "$info" DiskUUID)
          media_uuid=$(plist_raw "$info" MediaUUID)
          size=$(plist_raw "$info" Size)
          if [ -z "$size" ]; then size=$(plist_raw "$info" TotalSize); fi
          media=$(plist_raw "$info" MediaName)
          if [ -z "$media" ]; then media=$(plist_raw "$info" IORegistryEntryName); fi
          media="${media#"${media%%[![:space:]]*}"}"
          media="${media%"${media##*[![:space:]]}"}"
          protocol=$(plist_raw "$info" BusProtocol)
          serial=$(read_serial "$info" "$NAME" "$protocol")
          internal=$(plist_raw "$info" Internal)
          removable=$(plist_raw "$info" RemovableMedia)
          if [ -z "$removable" ]; then removable=$(plist_raw "$info" Removable); fi
          ejectable=$(plist_raw "$info" Ejectable)
          if [ -z "$uuid" ] && [ -z "$media_uuid" ] && [ -z "$serial" ]; then
            err "Refused: ${NAME} has no stable identifier (disk UUID, media UUID, or hardware serial)."
            exit 24
          fi
          if [ -z "$EXPECT_DISK_UUID" ] && [ -z "$EXPECT_MEDIA_UUID" ] && [ -z "$EXPECT_SERIAL" ]; then
            err "Refused: ${NAME} has no stable identifier (disk UUID, media UUID, or hardware serial)."
            exit 24
          fi
          if [ -n "$EXPECT_DISK_UUID" ] || [ -n "$uuid" ]; then
            if [ -z "$EXPECT_DISK_UUID" ] || [ -z "$uuid" ] || [ "$uuid" != "$EXPECT_DISK_UUID" ]; then
              err "Refused: ${NAME} is not the same device that was selected."
              exit 21
            fi
          fi
          if [ -n "$EXPECT_MEDIA_UUID" ] || [ -n "$media_uuid" ]; then
            if [ -z "$EXPECT_MEDIA_UUID" ] || [ -z "$media_uuid" ] || [ "$media_uuid" != "$EXPECT_MEDIA_UUID" ]; then
              err "Refused: ${NAME} is not the same device that was selected."
              exit 21
            fi
          fi
          if [ -z "$EXPECT_DISK_UUID" ] && [ -z "$EXPECT_MEDIA_UUID" ]; then
            if [ -z "$EXPECT_SERIAL" ] || [ -z "$serial" ] || [ "$serial" != "$EXPECT_SERIAL" ]; then
              err "Refused: ${NAME} is not the same device that was selected."
              exit 21
            fi
          elif [ -n "$EXPECT_SERIAL" ] || [ -n "$serial" ]; then
            if [ -z "$EXPECT_SERIAL" ] || [ -z "$serial" ] || [ "$serial" != "$EXPECT_SERIAL" ]; then
              err "Refused: ${NAME} is not the same device that was selected."
              exit 21
            fi
          fi
          if [ "$EXPECT_WEAK" = "1" ]; then
            vendor=$(plist_raw "$info" "USB Vendor Name")
            if [ -z "$vendor" ]; then vendor=$(plist_raw "$info" kUSBVendorString); fi
            if [ -z "$vendor" ] && [ -n "${WIPEOUT_ID_HELPER:-}" ] && [ -x "$WIPEOUT_ID_HELPER" ]; then
              vendor=$("$WIPEOUT_ID_HELPER" vendor "$NAME" 2>/dev/null || true)
            fi
            if [ "$size" != "$SIZE" ] || [ "$media" != "$EXPECT_MODEL" ] || [ "$vendor" != "$EXPECT_VENDOR" ]; then
              err "Refused: ${NAME} is not the same device that was selected."
              exit 21
            fi
          fi
          if [ "$size" != "$SIZE" ]; then
            err "Refused: ${NAME} size changed since it was selected."
            exit 21
          fi
          if [ "$media" != "$MEDIA" ]; then
            err "Refused: ${NAME} media name changed since it was selected."
            exit 21
          fi
          if [ "$internal" = "true" ] && [ "$removable" != "true" ] && [ "$ejectable" != "true" ] && [ "$protocol" != "Secure Digital" ]; then
            err "Refused: ${NAME} is an internal fixed disk."
            exit 22
          fi
          boot=0
          for mount in / /System/Volumes/Data; do
            local minfo parent ident stores i
            minfo=$("$DISKUTIL" info -plist "$mount" 2>/dev/null) || continue
            parent=$(plist_raw "$minfo" ParentWholeDisk)
            ident=$(plist_raw "$minfo" DeviceIdentifier)
            if [ "$(whole_disk "$parent")" = "$NAME" ] || [ "$(whole_disk "$ident")" = "$NAME" ]; then
              boot=1
            fi
            i=0
            while store=$(plist_raw "$minfo" "APFSPhysicalStores.${i}.APFSPhysicalStore"); [ -n "$store" ]; do
              if [ "$(whole_disk "$store")" = "$NAME" ]; then boot=1; fi
              i=$((i + 1))
            done
          done
          if [ "$boot" -eq 1 ]; then
            err "Refused: ${NAME} backs the running system."
            exit 23
          fi
          refuse_duplicates
        }

        echo "=== Wipeout $(date '+%Y-%m-%d %H:%M:%S') ($(id -un)) ==="
        info "Target: $NAME ($MEDIA, $SIZESTR) -> $FRIENDLY ($SCHEME), label $VOLNAME"
        if [ "$UEFI" -eq 1 ]; then info "Mode: UEFI shell boot media"; fi
        if [ "$DEEP" -eq 1 ]; then info "Mode: deep wipe (full zero pass)"; fi
        if [ "$DRY" -eq 1 ]; then warn "Dry run: commands are shown but nothing will be written."; fi

        echo "--- layout before ---"
        "$DISKUTIL" list "$DISK"

        verify_target
        step "Unmounting ${NAME}…"
        run diskutil unmountDisk force "$DISK"
        if [ $? -ne 0 ] && [ "$DRY" -eq 0 ]; then
          err "Couldn't unmount $NAME. Quit any app using the drive and try again."
          exit 10
        fi

        step "Clearing the old partition map…"
        verify_target
        if [ "$DRY" -eq 0 ]; then
          ERASE_STARTED=1
          : > "$ERASE_FLAG"
        fi
        run diskutil eraseDisk free NONE "$SCHEME" "$DISK"
        if [ $? -ne 0 ] && [ "$DRY" -eq 0 ]; then
          err "Couldn't clear the old partition map. Stopping so the disk is not left in a partial state."
          exit 13
        fi

        if [ "$DEEP" -eq 1 ]; then
          step "Writing zeros to all ${MB} MiB (this takes a while)…"
          verify_target
          echo "@@CMD diskutil secureErase 0 $DISK"
          if [ "$DRY" -eq 0 ]; then
            ZERO_LOG=$(/usr/bin/mktemp /tmp/wipeout-zero.XXXXXX)
            ZERO_START=$(/bin/date +%s)
            # secureErase 0 is a single-pass zero fill and does not prompt.
            # Keep the same redirected capture so the Finished erase check
            # still sees a clean line.
            "$DISKUTIL" secureErase 0 "$DISK" >"$ZERO_LOG" 2>&1 &
            ZERO_PID=$!
            ZERO_LAST_NOTE=$ZERO_START
            emit_zero_progress 0
            while /bin/kill -0 "$ZERO_PID" 2>/dev/null; do
              /bin/sleep 0.2
              if /bin/kill -0 "$ZERO_PID" 2>/dev/null; then
                ZERO_NOW=$(/bin/date +%s)
                if [ $((ZERO_NOW - ZERO_LAST_NOTE)) -ge 1 ]; then
                  ZERO_LAST_NOTE=$ZERO_NOW
                  emit_zero_progress $((ZERO_NOW - ZERO_START))
                fi
              fi
            done
            wait "$ZERO_PID"
            ZERO_STATUS=$?
            /bin/cat "$ZERO_LOG"
            ZERO_NOW=$(/bin/date +%s)
            info "Zero pass ended after $((ZERO_NOW - ZERO_START))s."
            ZERO_OUT=$(/bin/cat "$ZERO_LOG")
            /bin/rm -f "$ZERO_LOG"
            ZERO_LOWER=$(printf '%s' "$ZERO_OUT" | /usr/bin/tr '[:upper:]' '[:lower:]')
            if [ "$ZERO_STATUS" -ne 0 ]; then
              err "Deep wipe (secureErase) failed."
              exit 11
            fi
            case "$ZERO_LOWER" in
              *"forced zerodisk canceled"*|*"forced zerodisk cancelled"*|*"diskutil: interrupted"*)
                err "Deep wipe was canceled. The disk was not zeroed."
                exit 11
                ;;
            esac
            ZERO_FINISHED=0
            while IFS= read -r ZERO_LINE || [ -n "$ZERO_LINE" ]; do
              case "$ZERO_LINE" in
                "Finished erase on $NAME"|"Finished erase on $NAME "*|"Finished erase on $NAME("*|"Finished erase on $DISK"|"Finished erase on $DISK "*|"Finished erase on $DISK("*)
                  ZERO_FINISHED=1
                  ;;
              esac
            done < <(/usr/bin/printf '%s\n' "$ZERO_OUT")
            if [ "$ZERO_FINISHED" -ne 1 ]; then
              err "Deep wipe did not finish. The disk was not confirmed zeroed."
              exit 11
            fi
          fi
        fi

        if [ "$UEFI" -eq 1 ] && [ "$SCHEME" = "GPT" ]; then
          info "GPT adds a 200 MB EFI System partition; the shell goes on the data volume."
        fi

        step "Erasing and formatting as $FRIENDLY ($SCHEME), label ${VOLNAME}…"
        verify_target
        run diskutil partitionDisk "$DISK" 1 "$SCHEME" "$FSTYPE" "$VOLNAME" R
        if [ $? -ne 0 ] && [ "$DRY" -eq 0 ]; then
          err "Formatting (partitionDisk) failed."
          exit 12
        fi

        echo "--- layout after ---"
        "$DISKUTIL" list "$DISK"
        if [ "$NTFS_NOTE" -eq 1 ]; then
          info "Note: exFAT on MBR shows as Windows_NTFS in the table above. That is expected; both use partition type 0x07."
        fi
        exit 0
        """
    }

    /// Single-quote a value for bash. Safe for env files and command strings.
    static func shellSingleQuoted(_ raw: String) -> String {
        "'" + raw.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// Quote a string for an AppleScript double-quoted literal.
    static func appleScriptString(_ raw: String) -> String {
        "\"" + raw
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            + "\""
    }
}
