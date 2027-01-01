import SwiftUI
import AppKit
import CoreText

@main
struct WipeoutApp: App {
    @StateObject private var updateInstall = UpdateInstallController()

    init() {
        AppBundleRename.renameLowercaseBundleIfNeeded(at: AppBundleRename.resolvedRunningBundleURL()) { message in
            NSLog("%@", message)
            FileHandle.standardError.write(Data((message + "\n").utf8))
        }
        Wordmark.registerBundledFont()
        AppIconPreference.migrateIfNeeded(defaults: .standard)
        // NSApp is still nil during App.init. The icon controller starts
        // once the first window appears.
    }

    var body: some Scene {
        WindowGroup("Wipeout Drive Formatter") {
            ThemedRoot {
                ContentView()
                    .environmentObject(updateInstall)
                    .frame(minWidth: MainWindowMetrics.minWidth, minHeight: MainWindowMetrics.minHeight)
            }
        }
        .defaultSize(width: MainWindowMetrics.minWidth, height: MainWindowMetrics.minHeight)
        .windowResizability(.contentMinSize)
        .windowToolbarStyle(.unifiedCompact)
        .commands { AboutCommands() }

        Window("About Wipeout", id: "about") {
            ThemedRoot {
                AboutView()
                    .environmentObject(updateInstall)
            }
        }
        .windowResizability(.contentSize)
        .defaultPosition(.center)

        Settings {
            ThemedRoot {
                SettingsView()
            }
        }
        .windowResizability(.contentSize)
        .defaultSize(width: 380, height: 160)
    }
}

/// Applies the saved Appearance choice to every Wipeout window immediately.
private struct ThemedRoot<Content: View>: View {
    @AppStorage(AppearancePreference.key) private var appearanceChoice = AppearancePreference.defaultChoice.rawValue
    private let content: () -> Content

    init(@ViewBuilder content: @escaping () -> Content) {
        self.content = content
    }

    var body: some View {
        content()
            .preferredColorScheme(AppearancePreference.choice(fromRaw: appearanceChoice).colorScheme)
            .onAppear {
                AppearanceController.shared.applyCurrent()
            }
            .onChange(of: appearanceChoice) { _ in
                AppearanceController.shared.applyCurrent()
            }
    }
}

private extension AppearanceChoice {
    var colorScheme: ColorScheme? {
        switch self {
        case .dark: return .dark
        case .light: return .light
        case .auto: return nil
        }
    }
}

/// Sets NSApp.appearance so AppKit chrome follows Dark, Light, or Auto.
final class AppearanceController {
    static let shared = AppearanceController()

    func applyCurrent() {
        guard NSApp != nil else { return }
        switch AppearancePreference.choice(from: .standard) {
        case .dark:
            NSApp.appearance = NSAppearance(named: .darkAqua)
        case .light:
            NSApp.appearance = NSAppearance(named: .aqua)
        case .auto:
            NSApp.appearance = nil
        }
    }
}

/// Opens the SwiftUI Settings scene so the toolbar button and Wipeout >
/// Settings… share one window. macOS 13 uses `showSettingsWindow:`.
enum SettingsWindow {
    static func open() {
        NSApplication.shared.activate(ignoringOtherApps: true)
        if bringExistingToFront() { return }
        _ = sendSettingsAction()
        // sendAction can report success without showing the SwiftUI Settings
        // scene. Invoke the Wipeout > Settings… item if the window is still missing.
        DispatchQueue.main.async {
            if bringExistingToFront() { return }
            _ = clickSettingsMenuItem()
        }
    }

    @discardableResult
    private static func bringExistingToFront() -> Bool {
        guard let window = NSApp.windows.first(where: {
            $0.title.localizedCaseInsensitiveContains("Settings")
                || $0.title.localizedCaseInsensitiveContains("Preferences")
        }) else { return false }
        window.makeKeyAndOrderFront(nil)
        return true
    }

    @discardableResult
    private static func sendSettingsAction() -> Bool {
        if NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil) {
            return true
        }
        return NSApp.sendAction(Selector(("showPreferencesWindow:")), to: nil, from: nil)
    }

    @discardableResult
    private static func clickSettingsMenuItem() -> Bool {
        guard let appMenu = NSApp.mainMenu?.items.first?.submenu else { return false }
        guard let item = appMenu.items.first(where: {
            $0.title.hasPrefix("Settings") || $0.title.hasPrefix("Preferences")
        }), let action = item.action else { return false }
        return NSApp.sendAction(action, to: item.target, from: item)
    }
}

private struct AboutCommands: Commands {
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button("About Wipeout") {
                openWindow(id: "about")
                NSApplication.shared.activate(ignoringOtherApps: true)
            }
        }
    }
}

/// Main window size. 0.4.16 was 760×620. The green Drive ready (or other
/// outcome) banner sits under the Console header and consumes
/// `outcomeBannerHeight` plus one extra `ContentView` stack spacing, which
/// had been shrinking the console and clipping its bottom edge. The window
/// does not auto-resize when the banner or update popover appears; instead
/// the default and minimum height include that room up front.
private enum MainWindowMetrics {
    static let minWidth: CGFloat = 820
    static let legacyMinHeight: CGFloat = 620
    /// Typical OutcomeBanner: 8 pt padding + 16 pt headline line + 2 pt
    /// inner stack spacing + 16 pt callout line + 8 pt padding.
    static let outcomeBannerHeight: CGFloat = 50
    /// Extra VStack spacing when the banner is inserted between the Console
    /// header and the console (`ContentView` uses spacing 14).
    static let outcomeBannerSpacing: CGFloat = 14
    static let minHeight: CGFloat = legacyMinHeight + outcomeBannerHeight + outcomeBannerSpacing

    /// Existing installs may have a saved frame at the old 620 pt content
    /// height. Raise those (and anything else below the new default) so the
    /// taller minimum actually takes effect. Larger frames are left alone.
    /// The title-bar stays put; the window grows downward.
    static func raiseSavedFrameIfNeeded() {
        for window in NSApp.windows {
            guard window.isVisible, !window.isSheet, window.canBecomeMain else { continue }
            if window.title.hasPrefix("About") { continue }
            if window.title.localizedCaseInsensitiveContains("Settings") { continue }
            let isFormatter = window.title.contains("Drive Formatter")
                || (window.title.isEmpty && window.styleMask.contains(.resizable))
            guard isFormatter else { continue }
            var frame = window.frame
            var changed = false
            let layoutHeight = window.contentLayoutRect.height
            let heightDeficit = minHeight - layoutHeight
            if heightDeficit > 0.5 {
                frame.size.height += heightDeficit
                frame.origin.y -= heightDeficit
                changed = true
            }
            let layoutWidth = window.contentLayoutRect.width
            let widthDeficit = minWidth - layoutWidth
            if widthDeficit > 0.5 {
                frame.size.width += widthDeficit
                changed = true
            }
            if changed {
                window.setFrame(frame, display: true)
            }
        }
    }
}

private let labelWidth: CGFloat = 96

/// One form row: fixed-width right-aligned label, control starts at the same x every time.
private struct LabeledRow<Content: View>: View {
    let title: String
    @ViewBuilder var content: () -> Content

    init(_ title: String, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.content = content
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(title)
                .frame(width: labelWidth, alignment: .leading)
            content()
            Spacer(minLength: 0)
        }
    }
}

/// UserDefaults key for "Check for updates at launch". Defaults to on.
let checkUpdatesAtLaunchKey = UpdateLaunchPreference.key

/// Shared install state for the main-window update popover and the About window.
@MainActor
final class UpdateInstallController: ObservableObject {
    enum Phase: Equatable {
        case idle
        case downloading
        case verifying
        case verified
        case failed(String)
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var receivedBytes: Int64 = 0
    @Published private(set) var totalBytes: Int64? = nil

    var isBusy: Bool {
        switch phase {
        case .downloading, .verifying, .verified: return true
        default: return false
        }
    }

    var failedMessage: String? {
        if case .failed(let message) = phase { return message }
        return nil
    }

    var downloadFraction: Double? {
        guard let total = totalBytes, total > 0 else { return nil }
        return min(1, Double(receivedBytes) / Double(total))
    }

    var downloadPercent: Int? {
        guard let fraction = downloadFraction else { return nil }
        return min(100, Int((fraction * 100).rounded(.down)))
    }

    func reset() {
        phase = .idle
        receivedBytes = 0
        totalBytes = nil
    }

    func start() async throws {
        phase = .downloading
        receivedBytes = 0
        totalBytes = nil
        do {
            try await UpdateChecker.downloadAndRestart { [weak self] stage in
                Task { @MainActor in
                    self?.apply(stage)
                }
            }
        } catch {
            phase = .failed(error.localizedDescription)
            throw error
        }
    }

    private func apply(_ stage: UpdateInstallStage) {
        switch stage {
        case .download(let received, let total):
            if phase != .downloading { phase = .downloading }
            receivedBytes = received
            totalBytes = total
        case .verifying:
            phase = .verifying
        case .verified:
            phase = .verified
        }
    }
}

private enum ByteCountText {
    static func format(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useKB, .useMB, .useGB]
        formatter.countStyle = .file
        formatter.includesUnit = true
        return formatter.string(fromByteCount: bytes)
    }
}

private struct UpdateInstallProgressView: View {
    @ObservedObject var installer: UpdateInstallController

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            switch installer.phase {
            case .idle:
                EmptyView()
            case .downloading:
                Text("Downloading the update…")
                    .font(.callout)
                downloadMeter
            case .verifying:
                Text("Verifying checksum…")
                    .font(.callout)
                ProgressView()
                    .progressViewStyle(.linear)
                    .tint(Color.wipeoutAccent)
                    .controlSize(.small)
            case .verified:
                Text("Checksum verified ✓")
                    .font(.callout)
                    .foregroundColor(.wipeoutSuccess)
            case .failed(let message):
                Text(message)
                    .font(.callout)
                    .foregroundColor(.wipeoutError)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private var downloadMeter: some View {
        if let fraction = installer.downloadFraction,
           let percent = installer.downloadPercent,
           let total = installer.totalBytes {
            HStack(spacing: 8) {
                ProgressView(value: fraction)
                    .progressViewStyle(LinearProgressViewStyle(tint: Color.wipeoutAccent))
                    .controlSize(.small)
                Text("\(percent)%")
                    .font(.callout.monospacedDigit())
                    .foregroundColor(.secondary)
                    .frame(minWidth: 36, alignment: .trailing)
            }
            Text("\(ByteCountText.format(installer.receivedBytes)) of \(ByteCountText.format(total))")
                .font(.caption)
                .foregroundColor(.secondary)
        } else {
            ProgressView()
                .progressViewStyle(LinearProgressViewStyle(tint: Color.wipeoutAccent))
                .controlSize(.small)
            Text("\(ByteCountText.format(installer.receivedBytes)) downloaded")
                .font(.caption)
                .foregroundColor(.secondary)
        }
    }
}

/// About wordmark: bundled Plus Jakarta Sans SemiBold at 36 pt, −0.01em tracking.
/// Falls back to the system semibold if the font is missing or failed to register.
private enum Wordmark {
    static let postScriptName = "PlusJakartaSans-SemiBold"
    static let size: CGFloat = 36
    static let tracking: CGFloat = -0.36

    static func registerBundledFont() {
        let url = AppBundleRename.resolvedRunningBundleURL()
            .appendingPathComponent("Contents/Resources/Fonts/PlusJakartaSans-SemiBold.ttf")
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
    }

    static var font: Font {
        if NSFont(name: postScriptName, size: size) != nil {
            return .custom(postScriptName, size: size)
        }
        return .system(size: size, weight: .semibold)
    }
}

private struct AboutView: View {

    @EnvironmentObject private var updateInstall: UpdateInstallController
    @State private var status = ""
    @State private var checking = false
    @State private var updateAvailable = false
    @AppStorage(checkUpdatesAtLaunchKey) private var checkAtLaunch = true

    private let sourceURL = URL(string: "https://github.com/arostad/Wipeout")!
    private let licenseURL = URL(string: "https://github.com/arostad/Wipeout/blob/main/LICENSE")!

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .center, spacing: 16) {
                    Image(nsImage: AppIconImages.inApp)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 72, height: 72)
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 3) {
                        Text("Wipeout")
                            .font(Wordmark.font)
                            .tracking(Wordmark.tracking)
                        Text("Version \(BuildInfo.version)")
                            .font(.headline.weight(.bold))
                        Link("GitHub project page", destination: sourceURL)
                            .font(.callout)
                            .underline()
                    }
                }

                Text("Wipes a USB stick, SD card, or any non-system drive back to one full-size partition with the file system of your choosing.")
                    .fixedSize(horizontal: false, vertical: true)

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 0) {
                        Text("App created by ")
                        Link(BuildInfo.author, destination: URL(string: BuildInfo.githubURL)!)
                    }
                    HStack(spacing: 0) {
                        Text("Released under the ")
                        Link("MIT License", destination: licenseURL)
                    }
                }

                OrangeCheckbox(title: "Check for updates at launch (recommended)", isOn: $checkAtLaunch)

                Text("Each update check sends one anonymous request to the Wipeout update server. The server counts only the country and region the request came from, which gives me a rough idea of the app’s popularity (or lack thereof). Your IP address is never stored. To avoid counting repeat checks, the server keeps a one-way scrambled code for up to one day, then deletes it. No cookies, telemetry, or lasting identifiers are used.")
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if updateInstall.phase != .idle {
                    UpdateInstallProgressView(installer: updateInstall)
                } else if !status.isEmpty {
                    Text(status)
                        .font(.callout)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(20)

            Divider()

            HStack {
                Button(updateAvailable ? "Update now" : "Check for updates") {
                    if updateAvailable {
                        installUpdate()
                    } else {
                        checkForUpdates()
                    }
                }
                .disabled(checking || updateInstall.isBusy)
                Spacer()
                Button("Close") { NSApp.keyWindow?.close() }
                    .buttonStyle(PrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .frame(width: 460)
    }

    private func checkForUpdates() {
        checking = true
        status = "Checking…"
        updateInstall.reset()
        Task {
            let info = await UpdateChecker.check()
            checking = false
            if let error = info.error, !info.isNewer {
                status = error
            } else if !info.isNewer {
                status = "You're on the latest version (\(BuildInfo.version))."
            } else {
                status = "Version \(info.remoteVersion) is available."
                updateAvailable = true
            }
        }
    }

    private func installUpdate() {
        checking = true
        status = ""
        Task {
            do {
                try await updateInstall.start()
                NSApplication.shared.terminate(nil)
            } catch {
                status = error.localizedDescription
                checking = false
            }
        }
    }
}

/// App preferences. The Dock icon choice lives here; About no longer hosts it.
private struct SettingsView: View {
    @AppStorage(AppearancePreference.key) private var appearanceChoice = AppearancePreference.defaultChoice.rawValue
    @AppStorage(AppIconPreference.key) private var appIconChoice = AppIconChoice.auto.rawValue

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("Appearance")
                Picker("", selection: $appearanceChoice) {
                    ForEach(AppearanceChoice.allCases) { choice in
                        Text(choice.title).tag(choice.rawValue)
                    }
                }
                .labelsHidden()
                .fixedSize()
                .onChange(of: appearanceChoice) { _ in
                    AppearanceController.shared.applyCurrent()
                }
            }
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("App icon")
                Picker("", selection: $appIconChoice) {
                    ForEach(AppIconChoice.allCases) { choice in
                        Text(choice.title).tag(choice.rawValue)
                    }
                }
                .labelsHidden()
                .fixedSize()
                .onChange(of: appIconChoice) { _ in
                    AppIconController.shared.applyCurrentChoice()
                }
            }
            Text("Notifications always use your system icon style.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize()
        }
        .padding(20)
        .fixedSize()
        .onAppear {
            AppearanceController.shared.applyCurrent()
            AppIconController.shared.start()
        }
    }
}

struct ContentView: View {

    @Environment(\.openWindow) private var openWindow
    @EnvironmentObject private var updateInstall: UpdateInstallController
    @StateObject private var runner = FormatRunner()
    @StateObject private var diskMonitor = DiskAppearanceMonitor()

    @State private var disks: [Disk] = []
    @State private var selectedID: String = ""
    @State private var selectedIdentity: String = ""
    @State private var formatChoices = FormatSelectionState()
    @State private var showInternal: Bool = false
    @State private var dryRun: Bool = false
    @State private var deepWipe: Bool = false
    @State private var uefiScheme: String = "MBR"
    @FocusState private var labelFocused: Bool
    @State private var confirming: Bool = false
    @State private var didCheckForUpdates = false
    @State private var availableUpdate: UpdateInfo?
    @State private var showingUpdatePopover = false
    @State private var updateMessage = ""
    @State private var showDetails = false

    /// Everything that defines a format job. Changing any of it drops the Eject state.
    private var settingsKey: String {
        "\(selectedID)|\(formatChoices.fs.rawValue)|\(runner.ntfsFormatter?.personality ?? "")|\(FormatRunner.sanitize(formatChoices.volumeName, for: formatChoices.fs))|\(uefiScheme)|\(deepWipe)|\(dryRun)"
    }

    private var ntfsAvailable: Bool { runner.ntfsFormatter != nil }

    /// The drive just formatted with the current settings, ready to eject.
    private var ejectTarget: Disk? {
        guard let d = runner.readyDisk, runner.readyKey == settingsKey, d.id == selectedID else { return nil }
        return d
    }

    private var visibleDisks: [Disk] {
        disks.filter { showInternal || $0.isVisibleByDefault }
    }

    private var selected: Disk? {
        visibleDisks.first { $0.id == selectedID }
    }

    private var deepWipeEstimate: String {
        DeepWipeEstimate.dialogText(for: selected) ?? "zeroes the entire device before formatting"
    }

    private var canFormat: Bool {
        guard let d = selected else { return false }
        if formatChoices.fs.isUefiShell && FormatRunner.shellBinaryURL() == nil { return false }
        if formatChoices.fs == .ntfs && !ntfsAvailable { return false }
        return !runner.isRunning && d.canWipe
    }

    private var consoleIdleText: String {
        guard let d = selected else {
            return "Idle. Pick a drive and a format, then click Erase & Format."
        }
        if d.isBootDisk {
            return "\(d.devNode) backs the running system. Formatting is blocked."
        }
        if d.isInternalFixed {
            return "\(d.devNode) is an internal fixed disk. Formatting is blocked."
        }
        if !d.hasStableIdentity {
            return "\(d.devNode) has no stable identifier (disk UUID, media UUID, or hardware serial). Formatting is blocked."
        }
        if d.isDuplicateIdentity {
            return DiskScanner.duplicateIdentityMessage
        }
        return "Idle. \(d.devNode) is selected. Choose a format, then click Erase & Format."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {

            // Device selection
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Device").font(.headline)
                    Spacer()
                    OrangeCheckbox(title: "Show internal disks", isOn: $showInternal)
                    Button("Rescan") { rescan() }
                        .disabled(runner.isRunning)
                }

                FullWidthDiskPicker(
                    disks: visibleDisks,
                    selectedID: $selectedID,
                    enabled: !runner.isRunning
                )
                .frame(maxWidth: .infinity, minHeight: 24, alignment: .leading)

                if let d = selected {
                    if d.isBootDisk {
                        Text(Disk.systemDiskLabel)
                            .font(.caption).bold()
                            .foregroundColor(.wipeoutError)
                    }
                    Text(d.detailLine)
                        .font(.caption)
                        .foregroundColor(.secondary)
                    if d.isBootDisk {
                        Text("This disk backs the running system. Formatting is blocked.")
                            .font(.caption).bold()
                            .foregroundColor(.wipeoutError)
                    } else if d.isInternalFixed {
                        Text("Internal fixed disks cannot be formatted.")
                            .font(.caption).bold()
                            .foregroundColor(.wipeoutError)
                    } else if let note = d.internalRemovableNote {
                        Text(note)
                            .font(.caption).bold()
                            .foregroundColor(.wipeoutWarning)
                            .fixedSize(horizontal: false, vertical: true)
                    } else if !d.hasStableIdentity {
                        Text("This disk has no stable identifier (disk UUID, media UUID, or hardware serial). Formatting is blocked.")
                            .font(.caption).bold()
                            .foregroundColor(.wipeoutError)
                    } else if d.isDuplicateIdentity {
                        Text(DiskScanner.duplicateIdentityMessage)
                            .font(.caption).bold()
                            .foregroundColor(.wipeoutError)
                    }
                }
            }

            Divider()

            // Format options
            VStack(alignment: .leading, spacing: 8) {
                Text("Format").font(.headline)

                LabeledRow("Filesystem") {
                    VStack(alignment: .leading, spacing: 4) {
                        Picker("", selection: $formatChoices.fs) {
                            ForEach(FSChoice.allCases) { choice in
                                if choice == .ntfs && !ntfsAvailable {
                                    Text("NTFS — needs Paragon or Tuxera")
                                        .foregroundColor(.secondary)
                                        .help("NTFS needs Paragon NTFS or Tuxera NTFS for Mac installed")
                                        .tag(choice)
                                        .disabled(true)
                                } else {
                                    Text(choice.title)
                                        .tag(choice)
                                }
                            }
                        }
                        .labelsHidden()
                        .fixedSize()
                        .disabled(runner.isRunning)
                        .onChange(of: formatChoices.fs) { _ in
                            formatChoices.filesystemDidChange(disk: selected)
                        }
                        Text(FormatDefaults.filesystemHint)
                            .font(.custom("Helvetica Neue", size: 11))
                            .foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        // Only if NTFS is the current selection without a driver; otherwise
                        // the disabled menu item carries the hint and this line stays gone
                        // so the layout under the picker does not shift.
                        if formatChoices.fs == .ntfs && !ntfsAvailable {
                            Text("NTFS needs Paragon NTFS or Tuxera NTFS for Mac installed")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }
                }

                LabeledRow("Volume label") {
                    HStack(spacing: 8) {
                        TextField("e.g. UBUNTU", text: $formatChoices.volumeName)
                            .frame(width: 240)
                            .focused($labelFocused)
                            .onSubmit { labelFocused = false }
                            .disabled(runner.isRunning)
                        Text("mounts as \(FormatRunner.sanitize(formatChoices.volumeName, for: formatChoices.fs))")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }

                if formatChoices.fs.allowsSchemeOverride {
                    LabeledRow("Scheme") {
                        HStack(spacing: 8) {
                            Picker("", selection: $uefiScheme) {
                                Text("MBR").tag("MBR")
                                Text("GPT").tag("GPT")
                            }
                            .labelsHidden()
                            .pickerStyle(.segmented)
                            .fixedSize()
                            .disabled(runner.isRunning)
                            Text(uefiScheme == "MBR"
                                 ? "one partition, no stray ESP"
                                 : "adds a 200 MB ESP; for firmware that only sees ESP-typed disks")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }
                }

                if formatChoices.fs.isUefiShell {
                    if FormatRunner.shellBinaryURL() == nil {
                        Text("Shell.efi not found. Put it at \(FormatRunner.shellBinaryHint) or in the app bundle's Resources folder.")
                            .font(.caption).bold()
                            .foregroundColor(.wipeoutError)
                    } else {
                        Text("Writes EFI/BOOT/BOOTX64.EFI plus an empty Update folder. Firmware boots it as removable media.")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }

                if runner.removableAccessBlocked {
                    HStack(spacing: 8) {
                        Text("macOS blocked writing to the removable volume.")
                            .font(.caption).bold()
                            .foregroundColor(.wipeoutError)
                        Button("Open privacy settings") {
                            if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders") {
                                NSWorkspace.shared.open(u)
                            }
                        }
                    }
                }

                HStack(spacing: 16) {
                    OrangeCheckbox(title: "Dry run (print commands only)", isOn: $dryRun)
                        .disabled(runner.isRunning)
                    OrangeCheckbox(title: "Deep wipe (zero whole device)", isOn: $deepWipe)
                        .disabled(runner.isRunning)
                        .help(deepWipeEstimate)
                    Spacer()
                    if runner.isRunning { ProgressView().controlSize(.small) }
                    if let target = ejectTarget {
                        Button("Eject") {
                            runner.eject(target) { rescan() }
                        }
                        .buttonStyle(PrimaryButtonStyle())
                        .keyboardShortcut(.defaultAction)
                        .disabled(runner.isRunning)
                        .help("Eject \(target.id) so it is safe to unplug")
                    } else {
                        Button(dryRun ? "Preview" : "Erase & Format") { confirming = true }
                            .buttonStyle(PrimaryButtonStyle())
                            .keyboardShortcut(.defaultAction)
                            .disabled(!canFormat)
                    }
                }
            }

            Divider()

            // Console
            HStack {
                Text("Console").font(.headline)
                Spacer()
                if runner.outcome == nil, let ok = runner.lastExitOK {
                    Text(ok ? "last run: OK" : "last run: FAILED")
                        .font(.caption)
                        .foregroundColor(ok ? .wipeoutSuccess : .wipeoutError)
                }
                OrangeCheckbox(
                    title: "Show details",
                    isOn: $showDetails,
                    helpText: "Show the commands and full output in the console."
                )
                Button("Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(runner.console, forType: .string)
                }
                .help("Copy the full raw log")
                .disabled(runner.console.isEmpty)
                Button("Clear") { runner.clear() }
                    .disabled(runner.isRunning || runner.console.isEmpty)
            }

            if let outcome = runner.outcome {
                OutcomeBanner(outcome: outcome)
            }

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 3) {
                        if runner.lines.isEmpty {
                            Text(consoleIdleText)
                                .foregroundColor(.secondary)
                        }
                        ForEach(runner.lines.filter { showDetails || $0.level != .detail }) { line in
                            ConsoleLineView(line: line)
                        }
                    }
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    Color.clear.frame(height: 1).id("bottom")
                }
                .background(Color(nsColor: .textBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.25)))
                .onChange(of: runner.lines.count) { _ in
                    proxy.scrollTo("bottom", anchor: .bottom)
                }
                .onChange(of: showDetails) { _ in
                    proxy.scrollTo("bottom", anchor: .bottom)
                }
            }
            .frame(minHeight: 160, maxHeight: .infinity)
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .toolbar {
            // Settings is always in the trailing-most slot so the compact
            // title-bar height and the window stay put. About sits just to
            // its left. When an update exists, Update Available sits left of About.
            // No empty placeholder (that drew a glass capsule on macOS 26).
            if #available(macOS 26.0, *) {
                ToolbarItemGroup(placement: .primaryAction) {
                    trailingToolbarButtons
                }
                .sharedBackgroundVisibility(.hidden)
            } else {
                ToolbarItemGroup(placement: .primaryAction) {
                    trailingToolbarButtons
                }
            }
        }
        .onChange(of: showingUpdatePopover) { open in
            // Clicking outside must not lose the download / checksum UI;
            // the popover stays up until relaunch or an error.
            if !open && updateInstall.isBusy {
                DispatchQueue.main.async { showingUpdatePopover = true }
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { labelFocused = false }
        .onChange(of: settingsKey) { _ in runner.clearReady() }
        .onChange(of: selectedID) { newValue in
            selectedIdentity = disks.first(where: { $0.id == newValue })?.identityKey ?? ""
            if confirming && EraseConfirmation.shouldDismiss(selectedID: newValue, disks: disks) {
                confirming = false
            }
            applyDeviceDefaults(for: newValue)
        }
        .onChange(of: showInternal) { _ in
            reconcileSelection()
        }
        .onChange(of: diskMonitor.generation) { _ in
            rescanAfterHardwareChange()
        }
        .onChange(of: runner.lastExitOK) { ok in
            if ok == false { showDetails = true }
        }
        .onChange(of: runner.readyKey) { key in
            if key != nil { refreshAfterSuccessfulFormat() }
        }
        .onAppear {
            diskMonitor.start()
            rescan()
            checkForUpdatesOnce()
            MainWindowMetrics.raiseSavedFrameIfNeeded()
            AppearanceController.shared.applyCurrent()
            AppIconController.shared.start()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                labelFocused = false
                for w in NSApp.windows where w.isVisible { w.makeFirstResponder(nil) }
                MainWindowMetrics.raiseSavedFrameIfNeeded()
            }
        }
        .alert("Erase \(selected?.devNode ?? "")?", isPresented: $confirming) {
            Button("Cancel", role: .cancel) { }
            Button(dryRun ? "Preview" : "Erase", role: .destructive) { launch() }
        } message: {
            if let d = selected {
                Text(EraseConfirmation.message(
                    disk: d,
                    fs: formatChoices.fs,
                    volumeName: formatChoices.volumeName,
                    scheme: formatChoices.fs.allowsSchemeOverride ? uefiScheme : formatChoices.fs.scheme,
                    filesystemType: formatChoices.fs.diskutilType(ntfsPersonality: runner.ntfsFormatter?.personality),
                    deepWipe: deepWipe
                ))
            }
        }
    }

    // MARK: Actions

    @ViewBuilder
    private var trailingToolbarButtons: some View {
        if let update = availableUpdate {
            updateToolbarButton(update)
        }
        aboutToolbarButton
        settingsToolbarButton
    }

    @ViewBuilder
    private func updateToolbarButton(_ update: UpdateInfo) -> some View {
        Button {
            showingUpdatePopover = true
        } label: {
            Label {
                Text("Update Available")
            } icon: {
                Image(systemName: "arrow.down.circle")
                    .foregroundStyle(Color.wipeoutAccent)
            }
        }
        .labelStyle(.titleAndIcon)
        .help("Version \(update.remoteVersion) is available (you have \(BuildInfo.version)).")
        .popover(isPresented: $showingUpdatePopover, arrowEdge: .bottom) {
            updatePopover(update)
        }
    }

    @ViewBuilder
    private var aboutToolbarButton: some View {
        Button {
            openWindow(id: "about")
            NSApplication.shared.activate(ignoringOtherApps: true)
        } label: {
            ToolbarIconLabel(title: "About", systemImage: "info.circle")
        }
        .help("About Wipeout")
    }

    @ViewBuilder
    private var settingsToolbarButton: some View {
        Group {
            if #available(macOS 14.0, *) {
                SettingsLink {
                    ToolbarIconLabel(title: "Settings", systemImage: "gearshape")
                }
            } else {
                Button {
                    SettingsWindow.open()
                } label: {
                    ToolbarIconLabel(title: "Settings", systemImage: "gearshape")
                }
            }
        }
        .help("Settings")
        // Trailing inset from the title-bar edge; Settings is always rightmost.
        .padding(.trailing, 10)
    }

    @ViewBuilder
    private func updatePopover(_ update: UpdateInfo) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if updateInstall.phase == .idle {
                Text(updateMessage.isEmpty
                     ? "Version \(update.remoteVersion) is available (you have \(BuildInfo.version))."
                     : updateMessage)
                    .font(.callout)
                    .foregroundColor(updateMessage.isEmpty ? .primary : .wipeoutError)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                UpdateInstallProgressView(installer: updateInstall)
            }

            if !updateInstall.isBusy {
                HStack {
                    Button("Update") { installUpdate() }
                        .buttonStyle(PrimaryButtonStyle())
                        .keyboardShortcut(.defaultAction)
                    Button("Later") {
                        showingUpdatePopover = false
                        availableUpdate = nil
                        updateMessage = ""
                        updateInstall.reset()
                    }
                }
            }
        }
        .padding(14)
        .frame(width: 340, alignment: .leading)
    }

    private func checkForUpdatesOnce() {
        guard !didCheckForUpdates else { return }
        didCheckForUpdates = true
        // Automated runs set WIPEOUT_SKIP_UPDATE_PING=1 and leave launch checks off.
        guard UpdateLaunchPreference.shouldCheckAtLaunch(
            defaults: .standard,
            skipUpdatePing: UpdateChecker.skipUpdatePing
        ) else { return }
        Task {
            let info = await UpdateChecker.check()
            if info.isNewer {
                availableUpdate = info
            }
        }
    }

    private func installUpdate() {
        guard availableUpdate != nil else { return }
        updateMessage = ""
        showingUpdatePopover = true
        Task {
            do {
                try await updateInstall.start()
                NSApplication.shared.terminate(nil)
            } catch {
                updateMessage = error.localizedDescription
            }
        }
    }

    private func rescan() {
        runner.refreshNTFSSupport()
        let found = DiskScanner.scan()
        disks = found
        let result = DiskScanner.selectionAfterManualRescan(
            previousID: selectedID,
            previousIdentity: selectedIdentity,
            disks: found,
            showInternal: showInternal
        )
        selectedID = result.selectedID
        selectedIdentity = result.selectedIdentity
        if result.clearedBecauseChanged {
            runner.appendLocal("The selected drive changed or was removed. Pick a drive again.")
        }
    }

    /// Keep the picker on a visible disk after Show internal disks changes.
    /// Never auto-select a disk that cannot be wiped.
    private func reconcileSelection() {
        let result = DiskScanner.selectionAfterVisibilityChange(
            previousID: selectedID,
            previousIdentity: selectedIdentity,
            disks: disks,
            showInternal: showInternal
        )
        selectedID = result.selectedID
        selectedIdentity = result.selectedIdentity
    }

    /// After a successful format, reload volume labels from diskutil and keep
    /// the same disk selected. Retries briefly if the volume name is not
    /// published yet. Does not auto-pick a replacement, and does not skip the
    /// later identity re-check.
    private func refreshAfterSuccessfulFormat(attempt: Int = 0) {
        guard let formatted = runner.readyDisk else { return }
        runner.refreshNTFSSupport()
        let found = DiskScanner.scan()
        disks = found
        let result = DiskScanner.selectionAfterSuccessfulFormat(
            formatted: formatted,
            disks: found,
            showInternal: showInternal
        )
        selectedID = result.selectedID
        selectedIdentity = result.selectedIdentity
        if result.clearedBecauseChanged {
            runner.appendLocal("The selected drive changed or was removed. Pick a drive again.")
            return
        }
        guard !DiskScanner.postFormatVolumeLabelReady(formattedID: formatted.id, disks: found),
              attempt < DiskScanner.postFormatRetryDelays.count else { return }
        let delay = DiskScanner.postFormatRetryDelays[attempt]
        let readyKey = runner.readyKey
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            guard runner.readyKey == readyKey else { return }
            refreshAfterSuccessfulFormat(attempt: attempt + 1)
        }
    }

    /// DiskArbitration refresh: keep the current pick only when the same device is still present.
    private func rescanAfterHardwareChange() {
        runner.refreshNTFSSupport()
        let found = DiskScanner.scan()
        disks = found
        let visible = found.filter { showInternal || $0.isVisibleByDefault }
        if selectedID.isEmpty {
            selectedIdentity = ""
            return
        }
        if let current = visible.first(where: { $0.id == selectedID }),
           current.identityKey == selectedIdentity {
            if confirming && current.isDuplicateIdentity {
                confirming = false
                runner.appendLocal(DiskScanner.duplicateIdentityMessage)
            }
            return
        }
        selectedID = ""
        selectedIdentity = ""
        if confirming {
            confirming = false
        }
        runner.appendLocal("The selected drive changed or was removed. Pick a drive again.")
    }

    /// Switching devices updates the default label and, for SD cards, the
    /// filesystem, unless the user already chose those for this device.
    private func applyDeviceDefaults(for id: String) {
        formatChoices.applyDeviceDefaults(for: disks.first(where: { $0.id == id }))
    }

    private func launch() {
        guard let d = selected else {
            confirming = false
            runner.appendLocal(EraseConfirmation.driveChangedMessage)
            return
        }
        if EraseConfirmation.shouldRefuseDuplicate(selectedID: d.id, disks: disks)
            || DiskScanner.duplicateIdentityRefusal(d, among: disks) != nil {
            confirming = false
            runner.appendLocal(DiskScanner.duplicateIdentityMessage)
            return
        }
        runner.start(disk: d, fs: formatChoices.fs, volumeName: formatChoices.volumeName, dryRun: dryRun, deepWipe: deepWipe,
                     schemeOverride: formatChoices.fs.allowsSchemeOverride ? uefiScheme : nil,
                     settingsKey: settingsKey)
    }
}

// MARK: - Console views

private struct ConsoleLineView: View {
    let line: ConsoleLine

    var body: some View {
        switch line.level {
        case .detail:
            Text(line.text.isEmpty ? " " : line.text)
                .font(.system(.caption, design: .monospaced))
                .foregroundColor(.secondary)
                .padding(.leading, 22)
        default:
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: symbol)
                    .foregroundColor(color)
                    .frame(width: 16)
                Text(line.text)
                    .font(line.level == .step ? .callout.weight(.semibold) : .callout)
                    .foregroundColor(line.level == .step || line.level == .info ? .primary : color)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var symbol: String {
        switch line.level {
        case .step: return "arrow.right.circle"
        case .info: return "info.circle"
        case .success: return "checkmark.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .error: return "xmark.octagon.fill"
        case .detail: return "circle"
        }
    }

    private var color: Color {
        switch line.level {
        case .step: return .primary
        case .info: return .secondary
        case .success: return .wipeoutSuccess
        case .warning: return .wipeoutWarning
        case .error: return .wipeoutError
        case .detail: return .secondary
        }
    }
}

private struct OutcomeBanner: View {
    let outcome: RunOutcome

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol)
                .font(.title2)
                .foregroundColor(color)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(detail)
                    .font(.callout)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(color.opacity(0.14))
        .overlay(RoundedRectangle(cornerRadius: 7).stroke(color.opacity(0.45)))
        .clipShape(RoundedRectangle(cornerRadius: 7))
    }

    private var title: String {
        switch outcome {
        case .success(let t, _), .preview(let t, _), .failure(let t, _), .ejected(let t, _): return t
        }
    }

    private var detail: String {
        switch outcome {
        case .success(_, let d), .preview(_, let d), .failure(_, let d), .ejected(_, let d): return d
        }
    }

    private var symbol: String {
        switch outcome {
        case .success: return "checkmark.seal.fill"
        case .preview: return "eye"
        case .failure: return "xmark.octagon.fill"
        case .ejected: return "eject.circle.fill"
        }
    }

    private var color: Color {
        switch outcome {
        case .success, .ejected: return .wipeoutSuccess
        case .preview: return .secondary
        case .failure: return .wipeoutError
        }
    }
}

/// Shared About / Settings toolbar label. The icon-to-text gap is slightly
/// tighter than the default Label spacing, and both buttons use the same value.
private enum ToolbarLabelMetrics {
    static let iconTextSpacing: CGFloat = 3
}

private struct ToolbarIconLabel: View {
    let title: String
    let systemImage: String

    var body: some View {
        HStack(alignment: .center, spacing: ToolbarLabelMetrics.iconTextSpacing) {
            Image(systemName: systemImage)
            Text(title)
        }
    }
}

/// Bundled icon images. About always uses the orange (light) squircle.
enum AppIconImages {
    static var inApp: NSImage {
        image(named: "AppIcon-light-squircle") ?? NSApplication.shared.applicationIconImage
    }

    static func squircle(for variant: AppIconVariant) -> NSImage? {
        image(named: variant == .dark ? "AppIcon-dark-squircle" : "AppIcon-light-squircle")
    }

    /// Dock and Finder override plate on Apple's 1024 / 824 icon grid.
    static func dock(for variant: AppIconVariant) -> NSImage? {
        image(named: variant == .dark ? "AppIcon-dark-dock" : "AppIcon-light-dock")
    }

    private static func image(named name: String) -> NSImage? {
        let url = AppBundleRename.resolvedRunningBundleURL()
            .appendingPathComponent("Contents/Resources/\(name).png")
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return NSImage(contentsOf: url)
    }
}

/// Applies the Settings "App icon" choice to the running Dock icon only.
final class AppIconController {
    static let shared = AppIconController()

    private lazy var leftoverCleanup = LegacyFinderIconCleanup { message in
        NSLog("%@", message)
        FileHandle.standardError.write(Data((message + "\n").utf8))
    }
    private var appearanceObserver: NSKeyValueObservation?
    private var started = false

    func start() {
        // SwiftUI can construct the App before NSApplication exists.
        guard NSApp != nil else { return }
        guard !started else {
            applyCurrentChoice()
            return
        }
        started = true
        leftoverCleanup.runOnce(bundlePath: AppBundleRename.resolvedRunningBundleURL().path)
        applyCurrentChoice()
        appearanceObserver = NSApp.observe(\.effectiveAppearance, options: [.new]) { [weak self] _, _ in
            DispatchQueue.main.async {
                self?.applyCurrentChoice()
            }
        }
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("AppleInterfaceThemeChangedNotification"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.applyCurrentChoice()
        }
    }

    func applyCurrentChoice() {
        guard NSApp != nil else { return }
        let choice = AppIconPreference.choice(from: .standard)
        let systemIsDark = AppIconPreference.systemAppearanceIsDark()
        let variant = AppIconPreference.resolvedVariant(choice: choice, systemIsDark: systemIsDark)
        let layered = ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 26

        if AppIconPreference.usesSystemDockIcon(choice: choice, supportsLayeredIcon: layered) {
            NSApp.applicationIconImage = nil
        } else if let image = AppIconImages.dock(for: variant) {
            NSApp.applicationIconImage = image
        }
    }
}

/// AppKit popup that takes the proposed width. SwiftUI Menu and Picker hug
/// their titles on macOS, which left the empty picker short and truncated
/// the closed SYSTEM DISK label.
private struct FullWidthDiskPicker: NSViewRepresentable {
    let disks: [Disk]
    @Binding var selectedID: String
    var enabled: Bool

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSPopUpButton {
        let button = NSPopUpButton(frame: .zero, pullsDown: false)
        button.target = context.coordinator
        button.action = #selector(Coordinator.changed(_:))
        button.setContentHuggingPriority(.defaultLow, for: .horizontal)
        button.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        (button.cell as? NSPopUpButtonCell)?.lineBreakMode = .byTruncatingMiddle
        button.setAccessibilityTitle("Device")
        return button
    }

    func updateNSView(_ button: NSPopUpButton, context: Context) {
        context.coordinator.parent = self
        let titles = disks.map(\.menuLabel)
        let ids = disks.map(\.id)
        let placeholder = disks.isEmpty ? "No eligible devices found" : "Pick a drive"
        if button.itemTitles != [placeholder] + titles {
            button.removeAllItems()
            button.addItem(withTitle: placeholder)
            button.lastItem?.representedObject = ""
            for (id, title) in zip(ids, titles) {
                button.addItem(withTitle: title)
                button.lastItem?.representedObject = id
            }
        }
        if disks.isEmpty {
            button.selectItem(at: 0)
            button.isEnabled = false
        } else {
            button.isEnabled = enabled
            if let index = ids.firstIndex(of: selectedID) {
                button.selectItem(at: index + 1)
            } else {
                button.selectItem(at: 0)
            }
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSPopUpButton, context: Context) -> CGSize? {
        let height = nsView.intrinsicContentSize.height
        let width = proposal.width ?? nsView.intrinsicContentSize.width
        return CGSize(width: width, height: height)
    }

    final class Coordinator: NSObject {
        var parent: FullWidthDiskPicker
        init(_ parent: FullWidthDiskPicker) { self.parent = parent }
        @objc func changed(_ sender: NSPopUpButton) {
            parent.selectedID = (sender.selectedItem?.representedObject as? String) ?? ""
        }
    }
}

// MARK: - Palette and control styles (mockup A, 0.3.11)

private func dynamicColor(light: UInt32, dark: UInt32) -> Color {
    func ns(_ hex: UInt32) -> NSColor {
        NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
                green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255,
                alpha: 1)
    }
    return Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? ns(dark) : ns(light)
    })
}

extension Color {
    /// Icon orange. Checkbox fills, button edges.
    static let wipeoutAccent = dynamicColor(light: WipeoutPalette.accent, dark: WipeoutPalette.accent)
    /// Deeper icon orange for fills behind white text (5.0:1 with white).
    static let wipeoutAccentFill = dynamicColor(light: WipeoutPalette.accentFill, dark: WipeoutPalette.accentFill)
    /// Accent text. Deeper orange on light, lighter orange on dark.
    static let wipeoutAccentText = dynamicColor(light: WipeoutPalette.accentTextLight, dark: WipeoutPalette.accentTextDark)
    /// Warnings are yellow so they never read as the accent orange.
    static let wipeoutWarning = dynamicColor(light: WipeoutPalette.warningTextLight, dark: WipeoutPalette.warningTextDark)
    static let wipeoutSuccess = dynamicColor(light: WipeoutPalette.successTextLight, dark: WipeoutPalette.successTextDark)
    static let wipeoutError = dynamicColor(light: WipeoutPalette.errorTextLight, dark: WipeoutPalette.errorTextDark)
}

/// Filled orange primary button. Ignores the system accent color on purpose.
struct PrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        PrimaryButtonBody(configuration: configuration)
    }

    private struct PrimaryButtonBody: View {
        let configuration: ButtonStyle.Configuration
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .font(.body.weight(.semibold))
                .foregroundColor(.white)
                .padding(.horizontal, 16)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(Color.wipeoutAccentFill)
                        .brightness(configuration.isPressed ? -0.08 : 0)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .strokeBorder(Color.wipeoutAccent, lineWidth: 1)
                )
                .opacity(isEnabled ? 1 : 0.45)
                .contentShape(RoundedRectangle(cornerRadius: 6))
        }
    }
}

/// Checkbox that is orange when checked, regardless of the system accent color.
/// AppKit-backed so the title is the accessibility name, matching a standard checkbox.
struct OrangeCheckbox: View {
    let title: String
    @Binding var isOn: Bool
    var helpText: String? = nil
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        let box = OrangeCheckboxRepresentable(title: title, isOn: $isOn, isEnabled: isEnabled, helpText: helpText)
            .fixedSize()
            .opacity(isEnabled ? 1 : 0.5)
        if let helpText, !helpText.isEmpty {
            box.help(helpText)
        } else {
            box
        }
    }
}

private struct OrangeCheckboxRepresentable: NSViewRepresentable {
    let title: String
    @Binding var isOn: Bool
    var isEnabled: Bool
    var helpText: String?

    func makeNSView(context: Context) -> OrangeCheckboxNSView {
        let view = OrangeCheckboxNSView()
        view.onToggle = { isOn.toggle() }
        return view
    }

    func updateNSView(_ view: OrangeCheckboxNSView, context: Context) {
        view.titleText = title
        view.isOn = isOn
        view.enabled = isEnabled
        view.onToggle = { isOn.toggle() }
        view.invalidateIntrinsicContentSize()
        view.needsDisplay = true
        view.toolTip = helpText
        view.setAccessibilityTitle(title)
        view.setAccessibilityValue(NSNumber(value: isOn))
        view.setAccessibilityEnabled(isEnabled)
        if let helpText, !helpText.isEmpty {
            view.setAccessibilityHelp(helpText)
        }
    }
}

final class OrangeCheckboxNSView: NSView {
    var titleText = ""
    var isOn = false
    var enabled = true
    var onToggle: (() -> Void)?

    private let boxSize: CGFloat = 14
    private let gap: CGFloat = 6
    private let accent = NSColor(calibratedRed: 254 / 255, green: 80 / 255, blue: 0, alpha: 1)

    override var intrinsicContentSize: NSSize {
        let text = (titleText as NSString).size(withAttributes: titleAttributes)
        return NSSize(width: ceil(boxSize + gap + text.width),
                      height: max(boxSize, ceil(text.height)))
    }

    override var acceptsFirstResponder: Bool { enabled }

    private var titleAttributes: [NSAttributedString.Key: Any] {
        [
            .font: NSFont.systemFont(ofSize: NSFont.systemFontSize),
            .foregroundColor: NSColor.labelColor
        ]
    }

    override func draw(_ dirtyRect: NSRect) {
        let boxRect = NSRect(x: 0,
                             y: (bounds.height - boxSize) / 2,
                             width: boxSize,
                             height: boxSize)
        let path = NSBezierPath(roundedRect: boxRect.insetBy(dx: 0.5, dy: 0.5),
                                xRadius: 3.5, yRadius: 3.5)
        if isOn {
            accent.setFill()
            path.fill()
            if let symbol = NSImage(systemSymbolName: "checkmark", accessibilityDescription: nil)?
                .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 9, weight: .heavy)) {
                symbol.isTemplate = true
                NSColor.white.set()
                let symbolSize = NSSize(width: 10, height: 10)
                let symbolRect = NSRect(x: boxRect.midX - symbolSize.width / 2,
                                        y: boxRect.midY - symbolSize.height / 2,
                                        width: symbolSize.width,
                                        height: symbolSize.height)
                symbol.draw(in: symbolRect)
            }
        } else {
            NSColor.controlBackgroundColor.setFill()
            path.fill()
            NSColor.secondaryLabelColor.withAlphaComponent(0.6).setStroke()
            path.lineWidth = 1
            path.stroke()
        }

        let textSize = (titleText as NSString).size(withAttributes: titleAttributes)
        let textRect = NSRect(x: boxSize + gap,
                              y: (bounds.height - textSize.height) / 2,
                              width: textSize.width,
                              height: textSize.height)
        (titleText as NSString).draw(in: textRect, withAttributes: titleAttributes)
    }

    override func mouseDown(with event: NSEvent) {
        guard enabled else { return }
        onToggle?()
    }

    override func keyDown(with event: NSEvent) {
        if event.charactersIgnoringModifiers == " " {
            guard enabled else { return }
            onToggle?()
        } else {
            super.keyDown(with: event)
        }
    }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .checkBox }
    override func accessibilityTitle() -> String? { titleText }
    override func accessibilityLabel() -> String? { titleText }
    override func accessibilityValue() -> Any? { NSNumber(value: isOn) }
    override func accessibilityPerformPress() -> Bool {
        guard enabled else { return false }
        onToggle?()
        return true
    }
}
