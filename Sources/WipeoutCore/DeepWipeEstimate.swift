import Foundation

/// Conservative zero-pass time range for the confirm dialog.
/// SD figures contain the measured ~5–6 MB/s built-in reader writes.
enum DeepWipeEstimate {

    /// Slow and fast write rates in bytes per second.
    struct RateRange: Equatable {
        let slowBytesPerSecond: Double
        let fastBytesPerSecond: Double
    }

    /// Built-in SD reader and SD cards. 4–8 MB/s contains a 5.7 MB/s pass.
    static let sdRates = RateRange(slowBytesPerSecond: 4_000_000, fastBytesPerSecond: 8_000_000)
    /// USB sticks. Wider and slower than a USB 3 peak so the range stays honest.
    static let usbRates = RateRange(slowBytesPerSecond: 15_000_000, fastBytesPerSecond: 40_000_000)

    static func rates(for disk: Disk) -> RateRange? {
        if disk.isSDCard { return sdRates }
        if disk.category == .usb || disk.busProtocol.lowercased() == "usb" { return usbRates }
        return nil
    }

    /// Inclusive second range. Nil when no device-type figure fits.
    static func secondsRange(for disk: Disk) -> (min: Int, max: Int)? {
        guard let rates = rates(for: disk), disk.sizeBytes > 0 else { return nil }
        let fastest = Int((Double(disk.sizeBytes) / rates.fastBytesPerSecond).rounded(.up))
        let slowest = Int((Double(disk.sizeBytes) / rates.slowBytesPerSecond).rounded(.up))
        return (min: max(1, fastest), max: max(1, slowest))
    }

    static func contains(_ seconds: Int, disk: Disk) -> Bool {
        guard let range = secondsRange(for: disk) else { return false }
        return seconds >= range.min && seconds <= range.max
    }

    /// Confirm-dialog and help text. Nil means leave the estimate out.
    static func dialogText(for disk: Disk?) -> String? {
        guard let disk, let range = secondsRange(for: disk) else { return nil }
        return "full zero pass, estimate \(displayRange(minSeconds: range.min, maxSeconds: range.max))"
    }

    static func displayRange(minSeconds: Int, maxSeconds: Int) -> String {
        let low = max(1, minSeconds)
        let high = max(low, maxSeconds)
        if high < 60 {
            if low == high { return "about \(low) s" }
            return "about \(low)–\(high) s"
        }
        let lowMin = max(1, Int((Double(low) / 60.0).rounded(.down)))
        let highMin = max(lowMin, Int((Double(high) / 60.0).rounded(.up)))
        if lowMin == highMin { return "about \(lowMin) min" }
        return "about \(lowMin)–\(highMin) min"
    }
}
