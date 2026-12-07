import Foundation

/// Per-day attendance mode allowing weekdays to track Full Day or Half-Day leaves.
public enum DayScheduleMode: String, CaseIterable, Codable, Identifiable, Sendable {
    case standard = "standard"
    case forenoonHalfDay = "forenoonHalfDay"
    case afternoonHalfDay = "afternoonHalfDay"

    public var id: String { rawValue }

    public var shortLabel: String {
        switch self {
        case .standard: return "Full Day"
        case .forenoonHalfDay: return "Forenoon (4h)"
        case .afternoonHalfDay: return "Afternoon (4h)"
        }
    }
}

/// Policy defining minimum required work hours and official KnowledgePro counting boundaries.
public struct SchedulePolicy: Codable, Equatable, Sendable {
    public var weekdayTargetSeconds: TimeInterval
    public var saturdayTargetSeconds: TimeInterval
    public var halfDayTargetSeconds: TimeInterval
    public var enforceMorningStartFloor: Bool
    /// When true, shifts operational timings by +1 hour (Winter Timings: 08:45-10:15, Afternoon 13:15).
    public var winterTimingsEnabled: Bool
    /// Base minutes from midnight IST when counting begins (default 07:45 = 465).
    public var morningStartMinutesFromMidnight: Int
    /// Base minutes from midnight IST for standard morning sign-in cutoff (default 09:15 = 555).
    public var morningCutoffMinutesFromMidnight: Int
    /// Base minutes from midnight IST when afternoon half-day counting begins (default 12:15 = 735).
    public var afternoonStartMinutesFromMidnight: Int

    public init(
        weekdayTargetSeconds: TimeInterval = 7 * 3600,
        saturdayTargetSeconds: TimeInterval = 4 * 3600,
        halfDayTargetSeconds: TimeInterval = 4 * 3600,
        enforceMorningStartFloor: Bool = true,
        winterTimingsEnabled: Bool = true,
        morningStartMinutesFromMidnight: Int = 7 * 60 + 45,
        morningCutoffMinutesFromMidnight: Int = 9 * 60 + 15,
        afternoonStartMinutesFromMidnight: Int = 12 * 60 + 15
    ) {
        self.weekdayTargetSeconds = weekdayTargetSeconds
        self.saturdayTargetSeconds = saturdayTargetSeconds
        self.halfDayTargetSeconds = halfDayTargetSeconds
        self.enforceMorningStartFloor = enforceMorningStartFloor
        self.winterTimingsEnabled = winterTimingsEnabled
        self.morningStartMinutesFromMidnight = morningStartMinutesFromMidnight
        self.morningCutoffMinutesFromMidnight = morningCutoffMinutesFromMidnight
        self.afternoonStartMinutesFromMidnight = afternoonStartMinutesFromMidnight
    }

    public static let `default` = SchedulePolicy()

    public var seasonalOffsetMinutes: Int {
        winterTimingsEnabled ? 60 : 0
    }

    public var effectiveMorningStartMinutes: Int {
        morningStartMinutesFromMidnight + seasonalOffsetMinutes
    }

    public var effectiveMorningCutoffMinutes: Int {
        morningCutoffMinutesFromMidnight + seasonalOffsetMinutes
    }

    public var effectiveAfternoonStartMinutes: Int {
        afternoonStartMinutesFromMidnight + seasonalOffsetMinutes
    }

    public var morningStartDisplay: String {
        Self.formatMinutes12h(effectiveMorningStartMinutes)
    }

    public var morningCutoffDisplay: String {
        Self.formatMinutes12h(effectiveMorningCutoffMinutes)
    }

    public var afternoonStartDisplay: String {
        Self.formatMinutes12h(effectiveAfternoonStartMinutes)
    }

    private static func formatMinutes12h(_ minutes: Int) -> String {
        let clamped = ((minutes % 1440) + 1440) % 1440
        let h24 = clamped / 60
        let m = clamped % 60
        let suffix = h24 >= 12 ? "PM" : "AM"
        let h12 = h24 % 12 == 0 ? 12 : h24 % 12
        return String(format: "%d:%02d %@", h12, m, suffix)
    }

    /// Returns the required minimum duration in seconds for the given calendar date and mode.
    /// Sunday returns 0.
    public func targetSeconds(
        for date: Date,
        mode: DayScheduleMode = .standard,
        calendar: Calendar = .ist
    ) -> TimeInterval {
        let weekday = calendar.component(.weekday, from: date)
        if weekday == 1 {
            return 0
        }
        if weekday == 7 {
            return saturdayTargetSeconds
        }
        switch mode {
        case .standard:
            return weekdayTargetSeconds
        case .forenoonHalfDay, .afternoonHalfDay:
            return halfDayTargetSeconds
        }
    }

    /// Returns the counting floor timestamp on `date` for the given mode, if applicable.
    public func countingStartFloorDate(
        on date: Date,
        mode: DayScheduleMode = .standard,
        calendar: Calendar = .ist
    ) -> Date? {
        let startOfDay = calendar.startOfDay(for: date)
        switch mode {
        case .standard, .forenoonHalfDay:
            guard enforceMorningStartFloor else { return nil }
            return calendar.date(byAdding: .minute, value: effectiveMorningStartMinutes, to: startOfDay)
        case .afternoonHalfDay:
            return calendar.date(byAdding: .minute, value: effectiveAfternoonStartMinutes, to: startOfDay)
        }
    }

    public func morningCutoffDate(on date: Date, calendar: Calendar = .ist) -> Date? {
        let startOfDay = calendar.startOfDay(for: date)
        return calendar.date(byAdding: .minute, value: effectiveMorningCutoffMinutes, to: startOfDay)
    }

    public func isSaturday(_ date: Date, calendar: Calendar = .ist) -> Bool {
        calendar.component(.weekday, from: date) == 7
    }

    public func isSunday(_ date: Date, calendar: Calendar = .ist) -> Bool {
        calendar.component(.weekday, from: date) == 1
    }
}

public extension Calendar {
    /// KnowledgePro at Christ University operates in India Standard Time (Asia/Kolkata).
    static let ist: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Kolkata") ?? .current
        cal.firstWeekday = 2 // Monday
        return cal
    }()
}

public extension TimeZone {
    static let ist = TimeZone(identifier: "Asia/Kolkata") ?? .current
}
