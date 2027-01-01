import Foundation

/// Formats the single in-place zero-pass status line.
/// Redirected `diskutil zeroDisk` output has no live percent on current macOS,
/// so a missing percent is estimated from elapsed time and disk size.
enum ZeroPassProgress {

    /// Conservative write speeds used only for the labeled estimate.
    static let sdBytesPerSecond: Double = 15_000_000
    static let usbBytesPerSecond: Double = 40_000_000

    static func bytesPerSecond(isSDCard: Bool) -> Double {
        isSDCard ? sdBytesPerSecond : usbBytesPerSecond
    }

    /// Seconds only under a minute (`8s`); otherwise `1m 12s`.
    static func elapsedText(_ seconds: Int) -> String {
        let s = max(0, seconds)
        if s < 60 { return "\(s)s" }
        return "\(s / 60)m \(s % 60)s"
    }

    /// A live percent from diskutil, ignoring the static `0%..10%..20%` scale.
    static func parsedPercent(from output: String) -> Int? {
        let stripped = output.replacingOccurrences(
            of: #"[0-9]+%(?:\.\.[0-9]+%)+"#,
            with: " ",
            options: .regularExpression
        )
        let pattern = #"(?<![0-9.])([0-9]{1,3})%"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(stripped.startIndex..<stripped.endIndex, in: stripped)
        let matches = regex.matches(in: stripped, range: range)
        guard let last = matches.last,
              let valueRange = Range(last.range(at: 1), in: stripped),
              let value = Int(stripped[valueRange]),
              value >= 0, value <= 100 else {
            return nil
        }
        return value
    }

    /// Whole-number estimate, capped at 99 until the pass actually finishes.
    static func estimatedPercent(elapsedSeconds: Int, sizeBytes: Int64, bytesPerSecond: Double) -> Int {
        guard sizeBytes > 0, bytesPerSecond > 0 else { return 0 }
        let written = Double(max(0, elapsedSeconds)) * bytesPerSecond
        let pct = Int((written / Double(sizeBytes) * 100.0).rounded(.down))
        return min(99, max(0, pct))
    }

    /// `Zero pass: 42% · 1m 12s elapsed`, or the labeled estimate form.
    static func line(percent: Int, elapsedSeconds: Int, isEstimate: Bool) -> String {
        let pct = min(99, max(0, percent))
        let elapsed = elapsedText(elapsedSeconds)
        if isEstimate {
            return "Zero pass: ~\(pct)% · \(elapsed) elapsed (estimate)"
        }
        return "Zero pass: \(pct)% · \(elapsed) elapsed"
    }

    static func line(
        output: String,
        elapsedSeconds: Int,
        sizeBytes: Int64,
        bytesPerSecond: Double
    ) -> String {
        if let parsed = parsedPercent(from: output) {
            return line(percent: parsed, elapsedSeconds: elapsedSeconds, isEstimate: false)
        }
        let estimated = estimatedPercent(
            elapsedSeconds: elapsedSeconds,
            sizeBytes: sizeBytes,
            bytesPerSecond: bytesPerSecond
        )
        return line(percent: estimated, elapsedSeconds: elapsedSeconds, isEstimate: true)
    }
}
