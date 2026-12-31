import Foundation

/// Client-side once-a-day update-check counting.
/// The saved value is only the local calendar date of the last counted check.
enum UpdatePing {
    static let countedDateKey = "lastCountedUpdateCheckLocalDate"
    static let workerVersionURL =
        "https://wipeout-update-pings.dataspike.workers.dev/version.txt"
    static let githubVersionURL =
        "https://github.com/arostad/Wipeout/releases/download/latest/version.txt"
    static let userAgent = "Wipeout"

    static func localDateString(
        for date: Date = Date(),
        calendar: Calendar = .current
    ) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(
            format: "%04d-%02d-%02d",
            parts.year ?? 0,
            parts.month ?? 0,
            parts.day ?? 0
        )
    }

    static func isReadableLocalDate(_ value: String) -> Bool {
        let parts = value.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3,
              parts[0].count == 4,
              parts[1].count == 2,
              parts[2].count == 2,
              let year = Int(parts[0]),
              let month = Int(parts[1]),
              let day = Int(parts[2]) else {
            return false
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        guard let date = calendar.date(from: components) else { return false }
        let roundTrip = calendar.dateComponents([.year, .month, .day], from: date)
        return roundTrip.year == year && roundTrip.month == month && roundTrip.day == day
    }

    /// A missing or unreadable saved date means this check is counted.
    static func isCountedCheck(savedDate: String?, today: String) -> Bool {
        guard let savedDate,
              isReadableLocalDate(savedDate),
              isReadableLocalDate(today) else {
            return true
        }
        return savedDate != today
    }

    static func savedCountedDate(defaults: UserDefaults) -> String? {
        defaults.object(forKey: countedDateKey) as? String
    }

    static func recordCountedCheck(defaults: UserDefaults, today: String) {
        defaults.set(today, forKey: countedDateKey)
    }

    static func workerURL(counted: Bool, unixMilliseconds: Int64) throws -> URL {
        try versionURL(workerVersionURL, unixMilliseconds: unixMilliseconds, countZero: !counted)
    }

    static func githubURL(unixMilliseconds: Int64) throws -> URL {
        try versionURL(githubVersionURL, unixMilliseconds: unixMilliseconds, countZero: false)
    }

    static func versionURL(
        _ base: String,
        unixMilliseconds: Int64,
        countZero: Bool
    ) throws -> URL {
        guard var components = URLComponents(string: base) else {
            throw UpdatePingError.invalidURL
        }
        var items = [
            URLQueryItem(name: "t", value: String(unixMilliseconds)),
        ]
        if countZero {
            items.append(URLQueryItem(name: "count", value: "0"))
        }
        components.queryItems = items
        guard let url = components.url else {
            throw UpdatePingError.invalidURL
        }
        return url
    }
}

enum UpdatePingError: LocalizedError {
    case invalidURL
    case unreadableVersion

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "The update URL was invalid."
        case .unreadableVersion:
            return "Latest version string was not readable."
        }
    }
}

/// Fetches `version.txt` through an injected loader so tests never contact the live Worker.
enum UpdateVersionFetch {
    static func firstLine(of text: String) -> String {
        String(text.prefix { !$0.isNewline })
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func isVersionString(_ text: String) -> Bool {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3 else { return false }
        return parts.allSatisfy { part in
            !part.isEmpty && part.allSatisfy(\.isNumber) && Int(part) != nil
        }
    }

    static func fetchLatest(
        skipWorker: Bool,
        defaults: UserDefaults,
        today: String,
        unixMilliseconds: Int64,
        fetch: @escaping @Sendable (URL) async throws -> String
    ) async -> (text: String?, error: String) {
        let counted = UpdatePing.isCountedCheck(
            savedDate: UpdatePing.savedCountedDate(defaults: defaults),
            today: today
        )
        var lastError = "Could not read the latest version."

        if !skipWorker {
            do {
                let url = try UpdatePing.workerURL(
                    counted: counted,
                    unixMilliseconds: unixMilliseconds
                )
                let text = firstLine(of: try await fetch(url))
                guard isVersionString(text) else {
                    throw UpdatePingError.unreadableVersion
                }
                if counted {
                    UpdatePing.recordCountedCheck(defaults: defaults, today: today)
                }
                return (text, "")
            } catch {
                lastError = error.localizedDescription
            }
        }

        do {
            let url = try UpdatePing.githubURL(unixMilliseconds: unixMilliseconds)
            let text = firstLine(of: try await fetch(url))
            guard isVersionString(text) else {
                throw UpdatePingError.unreadableVersion
            }
            return (text, "")
        } catch {
            lastError = error.localizedDescription
        }
        return (nil, lastError)
    }
}

/// One in-flight version check. Later callers share that check instead of
/// sending a second counted request on the same local day.
actor UpdateCheckCoalescer {
    static let shared = UpdateCheckCoalescer()
    private var inFlight: Task<(text: String?, error: String), Never>?

    func fetchLatest(
        skipWorker: Bool,
        defaults: UserDefaults,
        today: String,
        unixMilliseconds: Int64,
        fetch: @escaping @Sendable (URL) async throws -> String
    ) async -> (text: String?, error: String) {
        if let inFlight {
            return await inFlight.value
        }
        let task = Task {
            await UpdateVersionFetch.fetchLatest(
                skipWorker: skipWorker,
                defaults: defaults,
                today: today,
                unixMilliseconds: unixMilliseconds,
                fetch: fetch
            )
        }
        inFlight = task
        let result = await task.value
        inFlight = nil
        return result
    }
}

/// Launch-check preference. A missing value means a fresh install, which stays checked.
/// Upgrades replace the app bundle and leave this UserDefaults key unchanged.
enum UpdateLaunchPreference {
    static let key = "checkForUpdatesAtLaunch"

    static func isEnabled(defaults: UserDefaults) -> Bool {
        guard defaults.object(forKey: key) != nil else { return true }
        return defaults.bool(forKey: key)
    }

    /// Production launch decision. The checkbox and the next launch after an
    /// upgrade both read this same saved preference.
    static func shouldCheckAtLaunch(defaults: UserDefaults, skipUpdatePing: Bool) -> Bool {
        guard !skipUpdatePing else { return false }
        return isEnabled(defaults: defaults)
    }
}
