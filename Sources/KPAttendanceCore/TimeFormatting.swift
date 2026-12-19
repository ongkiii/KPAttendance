import Foundation

public enum TimeFormatting {
    private static let hmsFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .ist
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    private static let shortTimeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .ist
        f.dateFormat = "h:mm a"
        return f
    }()

    private static let dateDisplayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .ist
        f.dateFormat = "EEE, d MMM"
        return f
    }()

    private static let fullDateDisplayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .ist
        f.dateFormat = "EEEE, d MMM yyyy"
        return f
    }()

    /// Formats seconds as `HH:mm:ss`, e.g. `03:17:56`.
    public static func hms(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        return String(format: "%02d:%02d:%02d", h, m, s)
    }

    /// Formats seconds as `HH:mm`, e.g. `07:20`.
    public static func hmColon(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        let h = total / 3600
        let m = (total % 3600) / 60
        return String(format: "%02d:%02d", h, m)
    }

    /// Formats seconds as `7h 20m`.
    public static func hoursMinutes(_ seconds: TimeInterval) -> String {
        let totalMinutes = max(0, Int((seconds / 60).rounded()))
        let h = totalMinutes / 60
        let m = totalMinutes % 60
        if h == 0 {
            return "\(m)m"
        }
        return "\(h)h \(String(format: "%02d", m))m"
    }

    /// Formats seconds compactly as `4h`, `7h`, or `4h 30m`.
    public static func compactHoursMinutes(_ seconds: TimeInterval) -> String {
        let totalMinutes = max(0, Int((seconds / 60).rounded()))
        let h = totalMinutes / 60
        let m = totalMinutes % 60
        if h == 0 {
            return "\(m)m"
        }
        if m == 0 {
            return "\(h)h"
        }
        return "\(h)h \(m)m"
    }

    /// Formats signed balance seconds as `+1h 24m` or `-0h 35m`.
    public static func signedHoursMinutes(_ seconds: TimeInterval) -> String {
        let sign = seconds >= 0 ? "+" : "-"
        let absMinutes = Int((abs(seconds) / 60).rounded())
        let h = absMinutes / 60
        let m = absMinutes % 60
        return "\(sign)\(h)h \(String(format: "%02d", m))m"
    }

    public static func timeOfDay12h(_ date: Date) -> String {
        shortTimeFormatter.string(from: date)
    }

    public static func timeOfDay24h(_ date: Date) -> String {
        hmsFormatter.string(from: date)
    }

    public static func shortDate(_ date: Date) -> String {
        dateDisplayFormatter.string(from: date)
    }

    public static func fullDate(_ date: Date) -> String {
        fullDateDisplayFormatter.string(from: date)
    }

    /// Parses `HH:mm:ss` or `HH:mm` into seconds from midnight.
    public static func parseHMSDuration(_ raw: String) -> TimeInterval? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = trimmed.split(separator: ":").compactMap { Int($0) }
        guard parts.count == 2 || parts.count == 3 else { return nil }
        let h = parts[0]
        let m = parts[1]
        let s = parts.count == 3 ? parts[2] : 0
        guard h >= 0, m >= 0, m < 60, s >= 0, s < 60 else { return nil }
        return TimeInterval(h * 3600 + m * 60 + s)
    }
}
