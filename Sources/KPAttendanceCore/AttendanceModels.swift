import Foundation

public struct EmployeeProfile: Codable, Equatable, Sendable {
    public let employeeId: String
    public let employeeName: String
    public let employeeCode: String

    public init(employeeId: String, employeeName: String, employeeCode: String = "") {
        self.employeeId = employeeId
        self.employeeName = employeeName
        self.employeeCode = employeeCode
    }
}

public enum AttendanceStatus: Equatable, Hashable, Codable, Sendable {
    case present
    case inProgress
    case absent
    case sunday
    case holiday
    case partial
    case other(String)

    public var label: String {
        switch self {
        case .present: return "Present"
        case .inProgress: return "Active"
        case .absent: return "Absent"
        case .sunday: return "Sunday"
        case .holiday: return "Holiday"
        case .partial: return "Partial"
        case .other(let raw): return raw.isEmpty ? "—" : raw
        }
    }

    public var isWorkdayStatus: Bool {
        switch self {
        case .present, .inProgress, .partial, .absent:
            return true
        case .sunday, .holiday, .other:
            return false
        }
    }
}

public struct AttendanceDay: Identifiable, Equatable, Codable, Sendable {
    public var id: String { dateString }

    /// Normalized dd-MM-yyyy string from the portal.
    public let dateString: String
    /// Start of the calendar day in IST.
    public let date: Date
    public let inTimeText: String
    public let outTimeText: String
    public let totalHoursText: String
    public let rawStatusText: String

    public let inDate: Date?
    public let outDate: Date?
    public let reportedDuration: TimeInterval?
    public let punchInMillis: Int64?
    public let status: AttendanceStatus

    public init(
        dateString: String,
        date: Date,
        inTimeText: String,
        outTimeText: String,
        totalHoursText: String,
        rawStatusText: String,
        inDate: Date?,
        outDate: Date?,
        reportedDuration: TimeInterval?,
        punchInMillis: Int64? = nil,
        status: AttendanceStatus
    ) {
        self.dateString = dateString
        self.date = date
        self.inTimeText = inTimeText
        self.outTimeText = outTimeText
        self.totalHoursText = totalHoursText
        self.rawStatusText = rawStatusText
        self.inDate = inDate
        self.outDate = outDate
        self.reportedDuration = reportedDuration
        self.punchInMillis = punchInMillis
        self.status = status
    }

    /// Effective timestamp when KnowledgePro begins counting work hours for this day.
    /// Uses the server-supplied `punchInMillis` (e.g., 08:45 AM Saturday / 07:45 AM early floor)
    /// when available on the same day, or falls back to the policy's 07:45 AM / 12:15 PM floor.
    public func effectiveCountingStartDate(
        policy: SchedulePolicy = .default,
        mode: DayScheduleMode = .standard
    ) -> Date? {
        guard let inDate else { return nil }
        if mode == .afternoonHalfDay {
            if let floor = policy.countingStartFloorDate(on: date, mode: mode) {
                return max(inDate, floor)
            }
            return inDate
        }
        var effective = inDate
        if policy.enforceMorningStartFloor {
            if let floor = policy.countingStartFloorDate(on: date, mode: mode) {
                effective = max(effective, floor)
            }
            if let punchInMillis {
                let serverStart = Date(timeIntervalSince1970: Double(punchInMillis) / 1000.0)
                if Calendar.ist.isDate(serverStart, inSameDayAs: date), serverStart >= inDate {
                    effective = max(effective, serverStart)
                }
            }
        }
        return effective
    }

    /// True when the effective counting start is later than the actual punch-in time.
    public func isClampedToCountingFloor(
        policy: SchedulePolicy = .default,
        mode: DayScheduleMode = .standard
    ) -> Bool {
        guard let inDate,
              let effective = effectiveCountingStartDate(policy: policy, mode: mode) else {
            return false
        }
        return effective.timeIntervalSince(inDate) >= 60
    }

    /// True if punched in after the standard 09:15 AM morning cutoff (flexi-time).
    public func isAfterMorningCutoff(
        policy: SchedulePolicy = .default,
        mode: DayScheduleMode = .standard
    ) -> Bool {
        guard mode != .afternoonHalfDay,
              let inDate,
              let cutoff = policy.morningCutoffDate(on: date) else {
            return false
        }
        return inDate > cutoff
    }

    /// Worked duration at a reference instant (`now`).
    /// For completed days, uses the portal's reported total unless overridden into afternoon half-day mode.
    /// For an active in-progress day, computes live elapsed time from `effectiveCountingStartDate`.
    public func workedDuration(
        at now: Date = Date(),
        policy: SchedulePolicy = .default,
        mode: DayScheduleMode = .standard
    ) -> TimeInterval {
        if let reportedDuration, status != .inProgress, (mode == .standard || mode == .fullDay) {
            return max(0, reportedDuration)
        }
        if let effectiveStart = effectiveCountingStartDate(policy: policy, mode: mode) {
            let end = (status == .inProgress) ? now : (outDate ?? now)
            return max(0, end.timeIntervalSince(effectiveStart))
        }
        return max(0, reportedDuration ?? 0)
    }

    /// Expected punch-out timestamp to meet the policy's target duration for this day.
    public func targetPunchOutDate(
        policy: SchedulePolicy,
        mode: DayScheduleMode = .standard
    ) -> Date? {
        guard let effectiveStart = effectiveCountingStartDate(policy: policy, mode: mode) else { return nil }
        let target = policy.targetSeconds(for: date, mode: mode)
        guard target > 0 else { return nil }
        return effectiveStart.addingTimeInterval(target)
    }

    /// Difference (`worked - target`). Positive means surplus, negative means deficit.
    /// Returns nil for Sundays and Holidays when there is no punch.
    public func deltaSeconds(
        policy: SchedulePolicy,
        mode: DayScheduleMode = .standard,
        at now: Date = Date()
    ) -> TimeInterval? {
        if (status == .sunday || status == .holiday) && inDate == nil {
            return nil
        }
        let target = policy.targetSeconds(for: date, mode: mode)
        guard target > 0 || inDate != nil else { return nil }
        return workedDuration(at: now, policy: policy, mode: mode) - target
    }

    public func meetsTarget(
        policy: SchedulePolicy,
        mode: DayScheduleMode = .standard,
        at now: Date = Date()
    ) -> Bool {
        let target = policy.targetSeconds(for: date, mode: mode)
        guard target > 0 else { return true }
        return workedDuration(at: now, policy: policy, mode: mode) >= target
    }
}

public enum AttendanceDataSource: String, Codable, Equatable, Sendable {
    case knowledgePro
    case esproFallback

    public var badgeTitle: String {
        switch self {
        case .knowledgePro: return "KnowledgePro"
        case .esproFallback: return "ESPro Backup"
        }
    }
}

public struct AttendanceSnapshot: Codable, Equatable, Sendable {
    public let profile: EmployeeProfile
    public let days: [AttendanceDay]
    public let serverPresentTimeMillis: Int64?
    public let fetchedAt: Date
    public let year: Int
    public let monthIndex: Int // 1...12
    public let source: AttendanceDataSource

    private enum CodingKeys: String, CodingKey {
        case profile
        case days
        case serverPresentTimeMillis
        case fetchedAt
        case year
        case monthIndex
        case source
    }

    public init(
        profile: EmployeeProfile,
        days: [AttendanceDay],
        serverPresentTimeMillis: Int64? = nil,
        fetchedAt: Date = Date(),
        year: Int,
        monthIndex: Int,
        source: AttendanceDataSource = .knowledgePro
    ) {
        self.profile = profile
        self.days = days
        self.serverPresentTimeMillis = serverPresentTimeMillis
        self.fetchedAt = fetchedAt
        self.year = year
        self.monthIndex = monthIndex
        self.source = source
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        profile = try c.decode(EmployeeProfile.self, forKey: .profile)
        days = try c.decode([AttendanceDay].self, forKey: .days)
        serverPresentTimeMillis = try c.decodeIfPresent(Int64.self, forKey: .serverPresentTimeMillis)
        fetchedAt = try c.decode(Date.self, forKey: .fetchedAt)
        year = try c.decode(Int.self, forKey: .year)
        monthIndex = try c.decode(Int.self, forKey: .monthIndex)
        source = try c.decodeIfPresent(AttendanceDataSource.self, forKey: .source) ?? .knowledgePro
    }
}

public struct MonthStats: Equatable, Sendable {
    public let presentDays: Int
    public let absentDays: Int
    public let holidaysAndSundays: Int
    public let targetMetDays: Int
    public let trackedWorkdays: Int
    public let totalWorkedSeconds: TimeInterval
    public let totalTargetSeconds: TimeInterval
    public let netBalanceSeconds: TimeInterval
    public let averageInSecondsFromMidnight: TimeInterval?
    public let averageOutSecondsFromMidnight: TimeInterval?
    public let averageDailyWorkedSeconds: TimeInterval?

    public static func compute(
        from days: [AttendanceDay],
        policy: SchedulePolicy,
        modeLookup: (AttendanceDay) -> DayScheduleMode = { _ in .standard },
        at now: Date = Date()
    ) -> MonthStats {
        var presentDays = 0
        var absentDays = 0
        var holidaysAndSundays = 0
        var targetMetDays = 0
        var trackedWorkdays = 0
        var punchedDays = 0
        var totalWorked: TimeInterval = 0
        var totalTarget: TimeInterval = 0
        var inSecondsSum: TimeInterval = 0
        var inCount = 0
        var outSecondsSum: TimeInterval = 0
        var outCount = 0

        let calendar = Calendar.ist

        for day in days {
            switch day.status {
            case .present:
                presentDays += 1
            case .absent:
                absentDays += 1
            case .sunday, .holiday:
                holidaysAndSundays += 1
            case .inProgress, .partial, .other:
                break
            }

            let mode = modeLookup(day)
            let target = policy.targetSeconds(for: day.date, mode: mode, calendar: calendar)
            let worked = day.workedDuration(at: now, policy: policy, mode: mode)

            if day.inDate != nil || worked > 0 {
                punchedDays += 1
                totalWorked += worked
            }

            // Count scheduled workdays (Mon-Sat with target > 0) toward target compliance.
            let countsTowardWorkdayTarget: Bool = {
                guard target > 0 else { return false }
                switch day.status {
                case .present, .inProgress, .partial:
                    return true
                case .absent, .sunday, .holiday, .other:
                    return day.inDate != nil
                }
            }()

            if countsTowardWorkdayTarget {
                trackedWorkdays += 1
                totalTarget += target
                if worked >= target {
                    targetMetDays += 1
                }
            }

            if let inDate = day.inDate {
                let startOfDay = calendar.startOfDay(for: inDate)
                inSecondsSum += inDate.timeIntervalSince(startOfDay)
                inCount += 1
            }
            if let outDate = day.outDate {
                let startOfDay = calendar.startOfDay(for: outDate)
                outSecondsSum += outDate.timeIntervalSince(startOfDay)
                outCount += 1
            }
        }

        return MonthStats(
            presentDays: presentDays,
            absentDays: absentDays,
            holidaysAndSundays: holidaysAndSundays,
            targetMetDays: targetMetDays,
            trackedWorkdays: trackedWorkdays,
            totalWorkedSeconds: totalWorked,
            totalTargetSeconds: totalTarget,
            netBalanceSeconds: totalWorked - totalTarget,
            averageInSecondsFromMidnight: inCount > 0 ? inSecondsSum / Double(inCount) : nil,
            averageOutSecondsFromMidnight: outCount > 0 ? outSecondsSum / Double(outCount) : nil,
            averageDailyWorkedSeconds: punchedDays > 0 ? totalWorked / Double(punchedDays) : nil
        )
    }
}
