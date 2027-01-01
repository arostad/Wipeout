import Darwin
import Foundation

/// Why leftover Finder custom-icon cleanup was skipped.
enum FinderIconSkipReason: String, Equatable {
    case notAppBundle
    case translocated
    case readOnlyVolume
    case notWritable
    case symlink
}

/// Snapshot of the running bundle used to decide leftover cleanup.
struct FinderBundleState: Equatable {
    var path: String
    var isAppBundle: Bool
    var isTranslocated: Bool
    var volumeIsReadOnly: Bool
    var isWritable: Bool
    var hasCustomIcon: Bool
    var bundleIsSymlink: Bool
    var iconIsSymlink: Bool
}

enum FinderIconCleanupAction: Equatable {
    case clear
    case none
    case skip(FinderIconSkipReason)
}

enum FinderIconCleanupPolicy {
    /// Clear a leftover 0.4.24 custom icon only when one is actually present.
    static func action(state: FinderBundleState) -> FinderIconCleanupAction {
        guard state.isAppBundle else { return .skip(.notAppBundle) }
        if state.isTranslocated { return .skip(.translocated) }
        if state.volumeIsReadOnly { return .skip(.readOnlyVolume) }
        if !state.isWritable { return .skip(.notWritable) }
        if state.bundleIsSymlink || state.iconIsSymlink { return .skip(.symlink) }
        return state.hasCustomIcon ? .clear : .none
    }
}

enum FinderBundleInspector {
    static let customIconFileName = "Icon\r"
    static let finderInfoAttribute = "com.apple.FinderInfo"
    /// Finder flag kHasCustomIcon.
    static let hasCustomIconFlag: UInt16 = 0x0400

    static func inspect(_ bundle: URL, fileManager: FileManager = .default) -> FinderBundleState {
        let path = bundle.path
        let isApp = bundle.pathExtension.lowercased() == "app"
        let iconPath = bundle.appendingPathComponent(customIconFileName).path
        return FinderBundleState(
            path: path,
            isAppBundle: isApp,
            isTranslocated: isTranslocated(bundle),
            volumeIsReadOnly: volumeIsReadOnly(bundle),
            isWritable: fileManager.isWritableFile(atPath: path),
            hasCustomIcon: hasCustomIcon(bundle, fileManager: fileManager),
            bundleIsSymlink: isSymlink(path),
            iconIsSymlink: isSymlink(iconPath)
        )
    }

    static func isSymlink(_ path: String) -> Bool {
        var info = stat()
        guard lstat(path, &info) == 0 else { return false }
        return (info.st_mode & S_IFMT) == S_IFLNK
    }

    static func isTranslocated(_ bundle: URL) -> Bool {
        let paths = [bundle.path, bundle.resolvingSymlinksInPath().path]
        return paths.contains { $0.contains("/AppTranslocation/") }
    }

    static func volumeIsReadOnly(_ bundle: URL) -> Bool {
        let values = try? bundle.resourceValues(forKeys: [.volumeIsReadOnlyKey])
        return values?.volumeIsReadOnly ?? false
    }

    static func hasCustomIcon(_ bundle: URL, fileManager: FileManager = .default) -> Bool {
        let iconFile = bundle.appendingPathComponent(customIconFileName)
        if fileManager.fileExists(atPath: iconFile.path) {
            return true
        }
        return finderInfoHasCustomIcon(bundle.path)
    }

    static func finderInfoHasCustomIcon(_ path: String) -> Bool {
        var info = [UInt8](repeating: 0, count: 32)
        let read = info.withUnsafeMutableBytes { buffer -> Int in
            guard let base = buffer.baseAddress else { return -1 }
            return getxattr(path, finderInfoAttribute, base, buffer.count, 0, XATTR_NOFOLLOW)
        }
        guard read >= 10 else { return false }
        let flags = UInt16(info[8]) << 8 | UInt16(info[9])
        return flags & hasCustomIconFlag != 0
    }

    /// Remove Icon\r and clear the FinderInfo custom-icon flag. Returns false
    /// when the bundle cannot be updated. Never throws. Symlink paths are refused.
    static func removeCustomIcon(_ bundle: URL, fileManager: FileManager = .default) -> Bool {
        _ = fileManager
        if isSymlink(bundle.path) { return false }
        let iconPath = bundle.appendingPathComponent(customIconFileName).path
        if isSymlink(iconPath) { return false }
        var info = stat()
        if lstat(iconPath, &info) == 0 {
            if unlink(iconPath) != 0 { return false }
        }
        return clearCustomIconFlag(bundle.path)
    }

    static func clearCustomIconFlag(_ path: String) -> Bool {
        var info = [UInt8](repeating: 0, count: 32)
        let read = info.withUnsafeMutableBytes { buffer -> Int in
            guard let base = buffer.baseAddress else { return -1 }
            return getxattr(path, finderInfoAttribute, base, buffer.count, 0, XATTR_NOFOLLOW)
        }
        if read < 0 { return true }
        guard read >= 10 else { return true }
        var flags = UInt16(info[8]) << 8 | UInt16(info[9])
        if flags & hasCustomIconFlag == 0 { return true }
        flags &= ~hasCustomIconFlag
        info[8] = UInt8(flags >> 8)
        info[9] = UInt8(flags & 0xff)
        let wrote = info.withUnsafeBytes { buffer -> Int32 in
            guard let base = buffer.baseAddress else { return -1 }
            return setxattr(path, finderInfoAttribute, base, read, 0, XATTR_NOFOLLOW)
        }
        return wrote == 0
    }
}

/// One-time leftover cleanup for a 0.4.24 Finder custom icon. The App icon
/// setting itself never writes a Finder icon.
final class LegacyFinderIconCleanup {
    static let doneKey = "clearedLegacyFinderCustomIcon"

    private let inspect: (String) -> FinderBundleState
    private let remove: (String) -> Bool
    private let log: (String) -> Void
    private var ranThisLaunch = false

    init(
        inspect: @escaping (String) -> FinderBundleState = { path in
            FinderBundleInspector.inspect(URL(fileURLWithPath: path))
        },
        remove: @escaping (String) -> Bool = { path in
            FinderBundleInspector.removeCustomIcon(URL(fileURLWithPath: path))
        },
        log: @escaping (String) -> Void
    ) {
        self.inspect = inspect
        self.remove = remove
        self.log = log
    }

    /// Runs at most once per launch. A missing leftover is a no-op. A failed
    /// cleanup is logged once and never prompts or throws.
    @discardableResult
    func runOnce(bundlePath: String, defaults: UserDefaults = .standard) -> FinderIconCleanupAction {
        if defaults.bool(forKey: Self.doneKey) { return .none }
        if ranThisLaunch { return .none }
        ranThisLaunch = true

        let state = inspect(bundlePath)
        let action = FinderIconCleanupPolicy.action(state: state)
        switch action {
        case .none:
            defaults.set(true, forKey: Self.doneKey)
            return .none
        case .skip(let reason):
            log("Wipeout: skipped leftover Finder icon cleanup for \(bundlePath) because the app is \(reason.rawValue).")
            return action
        case .clear:
            if remove(bundlePath) {
                defaults.set(true, forKey: Self.doneKey)
            } else {
                log("Wipeout: could not clear the leftover Finder icon for \(bundlePath).")
            }
            return action
        }
    }
}
