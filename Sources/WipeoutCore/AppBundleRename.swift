import Darwin
import Foundation

/// Bundle folder helpers for the Wipeout.app rename.
/// The executable, helper, and bundle identifier stay unchanged.
enum AppBundleRename {
    static let canonicalFolderName = "Wipeout.app"
    static let legacyFolderName = "wipeout.app"

    enum Outcome: Equatable {
        case unchanged
        case renamed(URL)
        case skipped(String)
        case failed(String)
    }

    /// Accept either Wipeout.app or wipeout.app from an unpacked update zip.
    static func findPackedApp(in directory: URL) throws -> URL {
        let items = try FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: []
        )
        let matches = items.filter { url in
            url.pathExtension.lowercased() == "app"
                && url.deletingPathExtension().lastPathComponent.lowercased() == "wipeout"
        }
        guard !matches.isEmpty else {
            throw NSError(
                domain: "AppBundleRename",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "The downloaded update did not contain Wipeout.app."]
            )
        }
        if let exact = matches.first(where: { $0.lastPathComponent == canonicalFolderName }) {
            return exact
        }
        return matches[0]
    }

    /// 0.4.16 through 0.4.21 locate the unpacked bundle by lowercasing the
    /// folder name and preferring an exact `wipeout.app` match.
    static func findPackedAppLegacy0421(in directory: URL) throws -> URL {
        let items = try FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: []
        )
        let matches = items.filter { url in
            url.pathExtension.lowercased() == "app"
                && url.deletingPathExtension().lastPathComponent.lowercased() == "wipeout"
        }
        guard !matches.isEmpty else {
            throw NSError(
                domain: "AppBundleRename",
                code: 2,
                userInfo: [NSLocalizedDescriptionKey: "The downloaded update did not contain wipeout.app."]
            )
        }
        if let exact = matches.first(where: { $0.lastPathComponent == legacyFolderName }) {
            return exact
        }
        return matches[0]
    }

    /// 0.2.10 through 0.4.15 look for a directory named exactly `Wipeout.app`.
    /// On case-insensitive APFS that lookup also succeeds for `wipeout.app`.
    static func legacyExactWipeoutAppExists(in directory: URL) -> Bool {
        let candidate = directory.appendingPathComponent(canonicalFolderName, isDirectory: true)
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: candidate.path, isDirectory: &isDirectory)
            && isDirectory.boolValue
    }

    /// Folder name as stored on disk. Case-insensitive volumes can open
    /// `wipeout.app` even when the directory entry is already `Wipeout.app`.
    static func onDiskBundleURL(_ bundleURL: URL, fileManager: FileManager = .default) -> URL {
        let bundle = bundleURL.standardizedFileURL
        let parent = bundle.deletingLastPathComponent()
        guard let names = try? fileManager.contentsOfDirectory(atPath: parent.path) else {
            return bundle
        }
        var bundleStat = stat()
        guard bundle.path.withCString({ stat($0, &bundleStat) }) == 0 else {
            return bundle
        }
        for name in names where name.lowercased() == legacyFolderName {
            let candidate = parent.appendingPathComponent(name, isDirectory: true)
            var candidateStat = stat()
            if candidate.path.withCString({ stat($0, &candidateStat) }) == 0,
               candidateStat.st_dev == bundleStat.st_dev,
               candidateStat.st_ino == bundleStat.st_ino {
                return candidate
            }
        }
        return bundle
    }

    /// If `bundleURL` is the lowercase `wipeout.app` folder, rename it to
    /// `Wipeout.app`. Failures stay silent to the user: the caller logs and
    /// keeps running from the original bundle.
    @discardableResult
    static func renameLowercaseBundleIfNeeded(
        at bundleURL: URL,
        fileManager: FileManager = .default,
        log: (String) -> Void = { _ in }
    ) -> Outcome {
        let bundle = onDiskBundleURL(bundleURL, fileManager: fileManager)
        guard bundle.lastPathComponent == legacyFolderName else {
            return .unchanged
        }
        guard isDirectory(bundle, fileManager: fileManager) else {
            let message = "Wipeout rename skipped: \(bundle.path) is not an app bundle folder."
            log(message)
            return .failed(message)
        }
        if isTranslocated(bundle) {
            let message = "Wipeout rename skipped: the app is translocated at \(bundle.path)."
            log(message)
            return .skipped(message)
        }
        if isQuarantined(bundle) {
            let message = "Wipeout rename skipped: the app is quarantined at \(bundle.path)."
            log(message)
            return .skipped(message)
        }
        if volumeIsReadOnly(bundle) {
            let message = "Wipeout rename skipped: \(bundle.path) is on a read-only volume or disk image."
            log(message)
            return .skipped(message)
        }

        let parent = bundle.deletingLastPathComponent()
        let destination = parent.appendingPathComponent(canonicalFolderName, isDirectory: true)
        if distinctItemExists(at: destination, besides: bundle) {
            let message = "Wipeout rename skipped: \(destination.path) already exists as a separate item."
            log(message)
            return .skipped(message)
        }

        // Same inode, or nothing at the new name: APFS can rename a case-only
        // change atomically. A two-step move would leave a window with no app.
        let renamed = bundle.path.withCString { oldPath in
            destination.path.withCString { newPath in
                Darwin.rename(oldPath, newPath)
            }
        }
        guard renamed == 0 else {
            let detail = String(cString: strerror(errno))
            let stillThere = isDirectory(bundle, fileManager: fileManager)
                || isDirectory(destination, fileManager: fileManager)
            let message = stillThere
                ? "Wipeout rename failed: \(detail). The app is still at \(bundle.path)."
                : "Wipeout rename failed: \(detail)."
            log(message)
            return .failed(message)
        }

        let onDisk = onDiskBundleURL(destination, fileManager: fileManager)
        guard isDirectory(onDisk, fileManager: fileManager),
              onDisk.lastPathComponent == canonicalFolderName else {
            let message = "Wipeout rename failed: \(destination.path) is missing after the rename."
            log(message)
            return .failed(message)
        }
        log("Renamed \(legacyFolderName) to \(canonicalFolderName).")
        return .renamed(onDisk)
    }

    /// Recover or remove `.Wipeout-rename-*.app` leftovers from the old
    /// two-step rename. Restore to Wipeout.app when no app is present;
    /// otherwise delete the leftover only when it is clearly ours.
    static func sweepRenameLeftovers(
        beside bundleURL: URL,
        fileManager: FileManager = .default,
        log: (String) -> Void = { _ in }
    ) {
        let parent = bundleURL.standardizedFileURL.deletingLastPathComponent()
        guard let names = try? fileManager.contentsOfDirectory(atPath: parent.path) else {
            return
        }
        let leftovers = names.filter { name in
            name.hasPrefix(".Wipeout-rename-") && name.hasSuffix(".app")
        }
        guard !leftovers.isEmpty else { return }

        let destination = parent.appendingPathComponent(canonicalFolderName, isDirectory: true)

        for name in leftovers {
            let leftover = parent.appendingPathComponent(name, isDirectory: true)
            guard isOurRenameLeftover(leftover, fileManager: fileManager) else {
                continue
            }
            let currentNames = (try? fileManager.contentsOfDirectory(atPath: parent.path)) ?? []
            let appPresent = currentNames.contains { $0.lowercased() == legacyFolderName }
            if !appPresent {
                if distinctItemExists(at: destination, besides: leftover) {
                    continue
                }
                let restored = leftover.path.withCString { oldPath in
                    destination.path.withCString { newPath in
                        Darwin.rename(oldPath, newPath)
                    }
                }
                if restored == 0 {
                    log("Restored \(canonicalFolderName) from \(name).")
                } else {
                    log("Wipeout rename leftover restore failed: \(String(cString: strerror(errno))).")
                }
            } else {
                do {
                    try fileManager.removeItem(at: leftover)
                    log("Removed leftover \(name).")
                } catch {
                    log("Wipeout rename leftover cleanup failed: \(error.localizedDescription).")
                }
            }
        }
    }

    /// Destination for a 0.4.22+ update install. Prefer Wipeout.app unless a
    /// separate Wipeout.app already sits beside a lowercase running bundle.
    static func installDestination(forRunningBundle target: URL) -> URL {
        let parent = target.deletingLastPathComponent()
        let canonical = parent.appendingPathComponent(canonicalFolderName, isDirectory: true)
        if target.lastPathComponent == legacyFolderName,
           distinctItemExists(at: canonical, besides: target) {
            return target.standardizedFileURL
        }
        return canonical.standardizedFileURL
    }

    static func resolvedRunningBundleURL(
        bundleURL: URL = Bundle.main.bundleURL,
        executablePath: String = CommandLine.arguments[0]
    ) -> URL {
        let recorded = bundleURL.standardizedFileURL
        if FileManager.default.fileExists(atPath: recorded.path) {
            return onDiskBundleURL(recorded)
        }
        let executable = URL(fileURLWithPath: executablePath).standardizedFileURL
        let walked = executable
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        if walked.pathExtension.lowercased() == "app",
           FileManager.default.fileExists(atPath: walked.path) {
            return onDiskBundleURL(walked)
        }
        let parent = recorded.deletingLastPathComponent()
        let canonical = parent.appendingPathComponent(canonicalFolderName, isDirectory: true)
        if FileManager.default.fileExists(atPath: canonical.path) {
            return onDiskBundleURL(canonical)
        }
        if let names = try? FileManager.default.contentsOfDirectory(atPath: parent.path),
           let match = names.first(where: { $0.lowercased() == legacyFolderName }) {
            return parent.appendingPathComponent(match, isDirectory: true)
        }
        return recorded
    }

    private static func isOurRenameLeftover(_ url: URL, fileManager: FileManager) -> Bool {
        guard isDirectory(url, fileManager: fileManager) else { return false }
        let executable = url.appendingPathComponent("Contents/MacOS/wipeout")
        return fileManager.fileExists(atPath: executable.path)
    }

    private static func isDirectory(_ url: URL, fileManager: FileManager) -> Bool {
        var isDirectory: ObjCBool = false
        return fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory) && isDirectory.boolValue
    }

    private static func isTranslocated(_ url: URL) -> Bool {
        url.path.contains("/AppTranslocation/")
    }

    private static func isQuarantined(_ url: URL) -> Bool {
        url.path.withCString { path in
            "com.apple.quarantine".withCString { name in
                getxattr(path, name, nil, 0, 0, 0) >= 0
            }
        }
    }

    private static func volumeIsReadOnly(_ url: URL) -> Bool {
        if let values = try? url.resourceValues(forKeys: [.volumeIsReadOnlyKey]),
           values.volumeIsReadOnly == true {
            return true
        }
        var stats = statfs()
        guard url.path.withCString({ statfs($0, &stats) }) == 0 else {
            return false
        }
        return (stats.f_flags & UInt32(MNT_RDONLY)) != 0
    }

    /// True when `url` exists and is not the same directory as `other`.
    /// On case-insensitive APFS, Wipeout.app and wipeout.app are the same item.
    static func distinctItemExists(at url: URL, besides other: URL) -> Bool {
        var urlStat = stat()
        var otherStat = stat()
        let urlExists = url.path.withCString { stat($0, &urlStat) } == 0
        guard urlExists else { return false }
        let otherExists = other.path.withCString { stat($0, &otherStat) } == 0
        guard otherExists else { return true }
        return urlStat.st_dev != otherStat.st_dev || urlStat.st_ino != otherStat.st_ino
    }
}
