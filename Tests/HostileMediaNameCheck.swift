import Foundation

/// Regression check for H3: a hostile media name must not land in the script
/// source, and must round-trip through the environment sidecar without executing.
@main
enum HostileMediaNameCheck {
    static func main() {
        let hostile = #"USB"; $(touch /tmp/wipeout-h3-pwned); `id`; echo '"#
        let disk = Disk(
            id: "disk9",
            mediaName: hostile,
            sizeBytes: 16_000_000_000,
            busProtocol: "USB",
            isInternal: false,
            isRemovable: true,
            isEjectable: true,
            isSolidState: true,
            isBootDisk: false,
            volumeNames: ["UNTITLED"],
            category: .usb,
            diskUUID: "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE",
            mediaUUID: "11111111-2222-3333-4444-555555555555",
            serial: "SANDISK123"
        )

        let script = FormatRunner.scriptBody()
        let env = FormatRunner.scriptEnvironment(
            disk: disk,
            fs: .exfat,
            volumeName: "USB",
            dryRun: true,
            deepWipe: false,
            scheme: "MBR",
            logPath: "/tmp/wipeout-h3.log",
            filesystemType: "ExFAT"
        )

        var failures: [String] = []

        if script.contains(hostile) {
            failures.append("script source contains the hostile media name")
        }
        if script.contains("$(touch") || script.contains("`id`") {
            failures.append("script source contains shell metacharacters from the media name")
        }
        if script.contains(disk.mediaName) {
            failures.append("script source interpolated mediaName")
        }
        if env["WIPEOUT_MEDIA"] != hostile {
            failures.append("environment did not carry the hostile media name unchanged")
        }

        let envBody = FormatRunner.envFileBody(env)
        let tmp = FileManager.default.temporaryDirectory
        let envURL = tmp.appendingPathComponent("wipeout-h3-\(UUID().uuidString).env")
        let marker = URL(fileURLWithPath: "/tmp/wipeout-h3-pwned")
        try? FileManager.default.removeItem(at: marker)
        do {
            try envBody.write(to: envURL, atomically: true, encoding: .utf8)
        } catch {
            failures.append("could not write env sidecar: \(error.localizedDescription)")
        }

        let probe = """
        set -a
        . \(FormatRunner.shellSingleQuoted(envURL.path))
        set +a
        printf '%s' "$WIPEOUT_MEDIA"
        """
        let result = shell("/bin/bash", ["-c", probe])
        let echoed = String(data: result.out, encoding: .utf8) ?? ""
        if result.status != 0 {
            failures.append("sourcing the env sidecar failed: \(result.err)")
        }
        if echoed != hostile {
            failures.append("sourced WIPEOUT_MEDIA did not match the hostile name")
        }
        if FileManager.default.fileExists(atPath: marker.path) {
            failures.append("hostile media name executed a command")
            try? FileManager.default.removeItem(at: marker)
        }
        try? FileManager.default.removeItem(at: envURL)

        if failures.isEmpty {
            print("H3 hostile media name check passed")
            exit(0)
        }
        for failure in failures {
            fputs("FAIL: \(failure)\n", stderr)
        }
        exit(1)
    }
}
