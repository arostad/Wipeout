import AppKit
import Darwin
import Foundation

/// Why a Finder custom-icon write was skipped before calling the workspace.
enum FinderIconSkipReason: String, Equatable {
    case notAppBundle
    case translocated
    case readOnlyVolume
    case notWritable
}

/// Snapshot of the running bundle used to decide whether Finder can be updated.
struct FinderBundleState: Equatable {
    var path: String
    var isAppBundle: Bool
    var isTranslocated: Bool
    var volumeIsReadOnly: Bool
    var isWritable: Bool
    var hasCustomIcon: Bool
}

enum FinderIconAction: Equatable {
    case apply(AppIconVariant)
    case clear
    case none
    case skip(FinderIconSkipReason)
}

enum FinderIconPolicy {
    /// Decide the Finder write. The Dock icon is applied separately and does not
    /// depend on this result.
    static func action(
        choice: AppIconChoice,
        variant: AppIconVariant,
        state: FinderBundleState
    ) -> FinderIconAction {
        guard state.isAppBundle else { return .skip(.notAppBundle) }
        if state.isTranslocated { return .skip(.translocated) }
        if state.volumeIsReadOnly { return .skip(.readOnlyVolume) }
        if !state.isWritable { return .skip(.notWritable) }
        if AppIconPreference.appliesFinderOverride(choice) {
            return .apply(variant)
        }
        // Automatic restores the bundle icon only when a custom icon is present.
        return state.hasCustomIcon ? .clear : .none
    }
}

/// Real Finder custom-icon write through NSWorkspace.
final class WorkspaceFinderIconWriter: FinderIconWriting {
    private let imageForVariant: (AppIconVariant) -> NSImage?

    init(imageForVariant: @escaping (AppIconVariant) -> NSImage?) {
        self.imageForVariant = imageForVariant
    }

    func setCustomIcon(_ variant: AppIconVariant?, bundlePath: String) -> Bool {
        if let variant {
            guard let image = imageForVariant(variant) else { return false }
            return NSWorkspace.shared.setIcon(image, forFile: bundlePath, options: [])
        }
        return NSWorkspace.shared.setIcon(nil, forFile: bundlePath, options: [])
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
        return FinderBundleState(
            path: path,
            isAppBundle: isApp,
            isTranslocated: isTranslocated(bundle),
            volumeIsReadOnly: volumeIsReadOnly(bundle),
            isWritable: fileManager.isWritableFile(atPath: path),
            hasCustomIcon: hasCustomIcon(bundle, fileManager: fileManager)
        )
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
            return getxattr(path, finderInfoAttribute, base, buffer.count, 0, 0)
        }
        guard read >= 10 else { return false }
        let flags = UInt16(info[8]) << 8 | UInt16(info[9])
        return flags & hasCustomIconFlag != 0
    }
}

/// Workspace write used by the Finder override. Tests substitute a fake.
protocol FinderIconWriting: AnyObject {
    /// Pass nil to clear a custom icon. Returns false when the write is rejected.
    func setCustomIcon(_ variant: AppIconVariant?, bundlePath: String) -> Bool
}

/// Applies the Finder half of the App icon setting.
final class FinderIconApplier {
    private let writer: FinderIconWriting
    private let inspect: (String) -> FinderBundleState
    private let log: (String) -> Void
    private var reported = Set<String>()

    init(
        writer: FinderIconWriting,
        inspect: @escaping (String) -> FinderBundleState = { path in
            FinderBundleInspector.inspect(URL(fileURLWithPath: path))
        },
        log: @escaping (String) -> Void
    ) {
        self.writer = writer
        self.inspect = inspect
        self.log = log
    }

    /// One workspace call at most. A skip or failure is logged once for this
    /// bundle path and choice.
    @discardableResult
    func apply(choice: AppIconChoice, variant: AppIconVariant, bundlePath: String) -> FinderIconAction {
        let state = inspect(bundlePath)
        let action = FinderIconPolicy.action(choice: choice, variant: variant, state: state)
        switch action {
        case .none:
            return .none
        case .skip(let reason):
            reportOnce(
                path: bundlePath,
                choice: choice,
                message: "Wipeout: skipped the Finder icon update for \(bundlePath) because the app is \(reason.rawValue). The Dock icon still follows the App icon setting."
            )
            return action
        case .apply(let variant):
            if !writer.setCustomIcon(variant, bundlePath: bundlePath) {
                reportOnce(
                    path: bundlePath,
                    choice: choice,
                    message: "Wipeout: could not set the Finder icon for \(bundlePath). The Dock icon still follows the App icon setting."
                )
            }
            return action
        case .clear:
            if !writer.setCustomIcon(nil, bundlePath: bundlePath) {
                reportOnce(
                    path: bundlePath,
                    choice: choice,
                    message: "Wipeout: could not clear the Finder icon for \(bundlePath). The Dock icon still follows the App icon setting."
                )
            }
            return action
        }
    }

    private func reportOnce(path: String, choice: AppIconChoice, message: String) {
        let key = path + "\u{1e}" + choice.rawValue
        guard reported.insert(key).inserted else { return }
        log(message)
    }
}
