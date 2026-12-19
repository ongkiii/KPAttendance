import Foundation

/// Per-day attendance mode allowing weekdays to track Full Day or Half-Day leaves,
/// and Saturdays to track default Half-Day (4h) or converted Full Day (7h).
public enum DayScheduleMode: String, CaseIterable, Codable, Identifiable, Sendable {
    case standard = "standard"
    case fullDay = "fullDay"
    case forenoonHalfDay = "forenoonHalfDay"
    case afternoonHalfDay = "afternoonHalfDay"

    public var id: String { rawValue }

    public var shortLabel: String {
        switch self {
        case .standard: return "Full Day"
        case .fullDay: return "Full Day (7h)"
        case .forenoonHalfDay: return "Forenoon (4h)"
        case .afternoonHalfDay: return "Afternoon (4h)"
        }
    }

    public func label(
        for date: Date,
        policy: SchedulePolicy,
        calendar: Calendar = .ist
    ) -> String {
        if policy.isSaturday(date, calendar: calendar) {
            switch self {
            case .standard:
                return "Saturday (\(TimeFormatting.compactHoursMinutes(policy.saturdayTargetSeconds)))"
            case .fullDay:
                return "Full Day (\(TimeFormatting.compactHoursMinutes(policy.weekdayTargetSeconds)))"
            case .forenoonHalfDay, .afternoonHalfDay:
                return shortLabel
            }
        }
        return self == .fullDay ? "Full Day" : shortLabel
    }
}

/// Policy defining minimum required work hours and official KnowledgePro counting boundaries.
public struct SchedulePolicy: Codable, Equatable, Sendable {
    public var weekdayTargetSeconds: TimeInterval
    public var saturdayTargetSeconds: TimeInterval
    public var halfDayTargetSeconds: TimeInterval
    public var enforceMorningStartFloor: Bool
    /// When true, shifts operational timings by +1 hour (Christ NCR Winter Timings).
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
        winterTimingsEnabled: Bool = false,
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

    public var baseMorningStartDisplay: String {
        Self.formatMinutes12h(morningStartMinutesFromMidnight)
    }

    public var baseMorningCutoffDisplay: String {
        Self.formatMinutes12h(morningCutoffMinutesFromMidnight)
    }

    public var baseAfternoonStartDisplay: String {
        Self.formatMinutes12h(afternoonStartMinutesFromMidnight)
    }

    public var fullDayOutWindowDisplay: String {
        let targetMinutes = Int((weekdayTargetSeconds / 60).rounded())
        let outStart = Self.formatMinutes12h(effectiveMorningStartMinutes + targetMinutes)
        let outEnd = Self.formatMinutes12h(effectiveMorningCutoffMinutes + targetMinutes)
        return "\(outStart) – \(outEnd)"
    }

    public static func formatMinutes12h(_ minutes: Int) -> String {
        let clamped = ((minutes % 1440) + 1440) % 1440
        let h24 = clamped / 60
        let m = clamped % 60
        let suffix = h24 >= 12 ? "PM" : "AM"
        let h12 = h24 % 12 == 0 ? 12 : h24 % 12
        return String(format: "%d:%02d %@", h12, m, suffix)
    }

    /// Returns the required minimum duration in seconds for the given calendar date and mode.
    /// Sunday returns 0. Saturdays default to `saturdayTargetSeconds` unless converted to `.fullDay`.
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
            switch mode {
            case .fullDay:
                return weekdayTargetSeconds
            case .forenoonHalfDay, .afternoonHalfDay:
                return halfDayTargetSeconds
            case .standard:
                return saturdayTargetSeconds
            }
        }
        switch mode {
        case .standard, .fullDay:
            return weekdayTargetSeconds
        case .forenoonHalfDay, .afternoonHalfDay:
            return halfDayTargetSeconds
        }
    }

    /// Returns the selectable modes for the given calendar date (`[]` on Sundays).
    public func availableModes(for date: Date, calendar: Calendar = .ist) -> [DayScheduleMode] {
        let weekday = calendar.component(.weekday, from: date)
        if weekday == 1 {
            return []
        }
        if weekday == 7 {
            return [.standard, .fullDay]
        }
        return [.standard, .forenoonHalfDay, .afternoonHalfDay]
    }

    /// Normalizes a stored override for the given date so weekday vs Saturday overrides remain valid.
    public func resolvedMode(
        _ storedMode: DayScheduleMode?,
        on date: Date,
        calendar: Calendar = .ist
    ) -> DayScheduleMode {
        let weekday = calendar.component(.weekday, from: date)
        if weekday == 1 {
            return .standard
        }
        if weekday == 7 {
            return storedMode == .fullDay ? .fullDay : .standard
        }
        switch storedMode {
        case .forenoonHalfDay, .afternoonHalfDay:
            return storedMode!
        case .standard, .fullDay, .none:
            return .standard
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
        case .standard, .fullDay, .forenoonHalfDay:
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
