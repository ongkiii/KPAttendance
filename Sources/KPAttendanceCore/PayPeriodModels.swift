import Foundation

public struct PayPeriodCyclePreset: Identifiable, Equatable, Hashable, Sendable {
    public let startDay: Int
    public let title: String
    public let subtitle: String

    public var id: Int { startDay }

    public init(startDay: Int, title: String, subtitle: String) {
        self.startDay = startDay
        self.title = title
        self.subtitle = subtitle
    }

    public static let all: [PayPeriodCyclePreset] = [
        PayPeriodCyclePreset(startDay: 28, title: "28th → 27th", subtitle: "Default (Christ NCR)"),
        PayPeriodCyclePreset(startDay: 21, title: "21st → 20th", subtitle: "Bangalore (BGR)"),
        PayPeriodCyclePreset(startDay: 1, title: "1st → Month End", subtitle: "Calendar Month")
    ]
}

public struct PayPeriodIdentifier: Equatable, Hashable, Codable, Sendable {
    public static let defaultCycleStartDay = 28

    /// Closing year and month (e.g., (2026, 12, cycleStartDay: 28) is 28 Nov -> 27 Dec 2026;
    /// (2026, 12, cycleStartDay: 21) is 21 Nov -> 20 Dec 2026;
    /// (2026, 12, cycleStartDay: 1) is 1 Dec -> 31 Dec 2026).
    public let endYear: Int
    public let endMonth: Int
    public let cycleStartDay: Int

    public static func sanitizeStartDay(_ day: Int) -> Int {
        min(max(day, 1), 28)
    }

    public init(endYear: Int, endMonth: Int, cycleStartDay: Int = PayPeriodIdentifier.defaultCycleStartDay) {
        self.endYear = endYear
        self.endMonth = endMonth
        self.cycleStartDay = Self.sanitizeStartDay(cycleStartDay)
    }

    private enum CodingKeys: String, CodingKey {
        case endYear
        case endMonth
        case cycleStartDay
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.endYear = try container.decode(Int.self, forKey: .endYear)
        self.endMonth = try container.decode(Int.self, forKey: .endMonth)
        let decodedStartDay = try container.decodeIfPresent(Int.self, forKey: .cycleStartDay) ?? Self.defaultCycleStartDay
        self.cycleStartDay = Self.sanitizeStartDay(decodedStartDay)
    }

    public static func current(
        at date: Date = Date(),
        cycleStartDay: Int = PayPeriodIdentifier.defaultCycleStartDay,
        calendar: Calendar = .ist
    ) -> PayPeriodIdentifier {
        let safeDay = sanitizeStartDay(cycleStartDay)
        let day = calendar.component(.day, from: date)
        let year = calendar.component(.year, from: date)
        let month = calendar.component(.month, from: date)
        if safeDay > 1 && day >= safeDay {
            let comps = DateComponents(year: year, month: month, day: 1)
            let base = calendar.date(from: comps) ?? date
            let next = calendar.date(byAdding: .month, value: 1, to: base) ?? date
            return PayPeriodIdentifier(
                endYear: calendar.component(.year, from: next),
                endMonth: calendar.component(.month, from: next),
                cycleStartDay: safeDay
            )
        }
        return PayPeriodIdentifier(endYear: year, endMonth: month, cycleStartDay: safeDay)
    }

    public var startYearMonth: (year: Int, month: Int) {
        let safeDay = Self.sanitizeStartDay(cycleStartDay)
        if safeDay == 1 {
            return (endYear, endMonth)
        }
        let cal = Calendar.ist
        let endFirst = cal.date(from: DateComponents(year: endYear, month: endMonth, day: 1))!
        let prev = cal.date(byAdding: .month, value: -1, to: endFirst)!
        return (cal.component(.year, from: prev), cal.component(.month, from: prev))
    }

    public var startDate: Date {
        let cal = Calendar.ist
        let (sy, sm) = startYearMonth
        return cal.date(from: DateComponents(year: sy, month: sm, day: Self.sanitizeStartDay(cycleStartDay)))!
    }

    public var endDate: Date {
        let cal = Calendar.ist
        let safeDay = Self.sanitizeStartDay(cycleStartDay)
        if safeDay == 1 {
            let monthStart = cal.date(from: DateComponents(year: endYear, month: endMonth, day: 1))!
            let daysInMonth = cal.range(of: .day, in: .month, for: monthStart)?.count ?? 28
            return cal.date(from: DateComponents(year: endYear, month: endMonth, day: daysInMonth))!
        }
        return cal.date(from: DateComponents(year: endYear, month: endMonth, day: safeDay - 1))!
    }

    public func stepped(by deltaMonths: Int) -> PayPeriodIdentifier {
        let cal = Calendar.ist
        let base = cal.date(from: DateComponents(year: endYear, month: endMonth, day: 1))!
        let moved = cal.date(byAdding: .month, value: deltaMonths, to: base)!
        return PayPeriodIdentifier(
            endYear: cal.component(.year, from: moved),
            endMonth: cal.component(.month, from: moved),
            cycleStartDay: cycleStartDay
        )
    }

    public var displayTitle: String {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.timeZone = .ist
        fmt.dateFormat = "d MMM"
        let startStr = fmt.string(from: startDate)
        fmt.dateFormat = "d MMM yyyy"
        let endStr = fmt.string(from: endDate)
        return "\(startStr) – \(endStr)"
    }

    public var cycleRangeDisplay: String {
        Self.cycleRangeDisplay(forStartDay: cycleStartDay)
    }

    public static func cycleRangeDisplay(forStartDay startDay: Int) -> String {
        let safeDay = sanitizeStartDay(startDay)
        if safeDay == 1 {
            return "1st → Month End"
        }
        return "\(ordinalDay(safeDay)) → \(ordinalDay(safeDay - 1))"
    }

    public static func ordinalDay(_ day: Int) -> String {
        let mod100 = day % 100
        if (11...13).contains(mod100) {
            return "\(day)th"
        }
        switch day % 10 {
        case 1: return "\(day)st"
        case 2: return "\(day)nd"
        case 3: return "\(day)rd"
        default: return "\(day)th"
        }
    }
}

public enum PlannedDayOverride: String, Codable, CaseIterable, Identifiable, Sendable {
    case none = "none"
    case plannedFullLeave = "plannedFullLeave"
    case plannedHalfLeave = "plannedHalfLeave"
    case forceWorkingThirdSaturday = "forceWorkingThirdSaturday"

    public var id: String { rawValue }
}

public enum PayPeriodDayClassification: Equatable, Sendable {
    case sunday
    case holiday(name: String, isGuaranteed: Bool)
    case thirdSaturdayOff
    case present(earnedWeight: Double, fullWeight: Double, isLiveToday: Bool)
    case absent(missedWeight: Double, fullWeight: Double)
    case upcomingWorkday(weight: Double, plannedLeave: Double)

    public var isExcluded: Bool {
        switch self {
        case .sunday, .holiday, .thirdSaturdayOff:
            return true
        case .present, .absent, .upcomingWorkday:
            return false
        }
    }
}

public struct PayPeriodDaySummary: Identifiable, Equatable, Sendable {
    public var id: String { dateString }
    public let dateString: String
    public let date: Date
    public let isSaturday: Bool
    public let isThirdSaturday: Bool
    public let isFullDaySaturday: Bool
    public let isFuture: Bool
    public let isToday: Bool
    public let portalRecord: AttendanceDay?
    public let classification: PayPeriodDayClassification

    /// Required working unit for denominator (`1.0` Mon-Fri, `0.5` Sat, `0.0` excluded).
    public var scheduledWeight: Double {
        switch classification {
        case .sunday, .holiday, .thirdSaturdayOff:
            return 0
        case .present(_, let fullWeight, _),
             .absent(_, let fullWeight):
            return fullWeight
        case .upcomingWorkday(let weight, _):
            return weight
        }
    }

    /// Earned working unit so far (actual portal data; future days = 0).
    public var earnedSoFarWeight: Double {
        switch classification {
        case .present(let earned, _, _):
            return earned
        case .absent, .sunday, .holiday, .thirdSaturdayOff, .upcomingWorkday:
            return 0
        }
    }

    /// Projected earned unit (actuals for elapsed days; `weight - plannedLeave` for future days).
    public var projectedEarnedWeight: Double {
        switch classification {
        case .present(let earned, _, _):
            return earned
        case .upcomingWorkday(let weight, let plannedLeave):
            return max(0, weight - plannedLeave)
        case .absent, .sunday, .holiday, .thirdSaturdayOff:
            return 0
        }
    }
}

public struct PayPeriodEvaluation: Equatable, Sendable {
    public let period: PayPeriodIdentifier
    public let targetPercentage: Double // e.g. 0.85
    public let days: [PayPeriodDaySummary]

    public let totalScheduledWeight: Double
    public let elapsedScheduledWeight: Double
    public let upcomingScheduledWeight: Double

    public let earnedSoFarWeight: Double
    public let absenceUsedSoFarWeight: Double
    public let plannedFutureLeaveWeight: Double
    public let projectedEarnedWeight: Double

    public let requiredTotalEarnedWeight: Double
    public let maxTotalAbsenceWeight: Double
    public let remainingLeaveBudgetWeight: Double

    public let currentPercentage: Double?
    public let projectedPercentage: Double?

    public let excludedSundays: Int
    public let excludedHolidays: Int
    public let excludedThirdSaturdays: Int
    public let threeHalfDaysEqualOneFull: Bool

    public var halfDayLeaveUnitWeight: Double {
        threeHalfDaysEqualOneFull ? (1.0 / 3.0) : 0.5
    }

    public var maxRemainingFullWeekdays: Int {
        Int(floor(remainingLeaveBudgetWeight + 1e-9))
    }

    public var maxRemainingHalfDays: Int {
        Int(floor((remainingLeaveBudgetWeight / halfDayLeaveUnitWeight) + 1e-9))
    }

    public var isProjectedSafe: Bool {
        guard let projectedPercentage else { return true }
        return projectedPercentage + 1e-6 >= targetPercentage * 100.0
    }
}

public enum PayPeriodCalculator {
    public static func evaluate(
        period: PayPeriodIdentifier,
        recordsByDate: [String: AttendanceDay],
        holidaysByDate: [String: HolidayEntry],
        overridesByDate: [String: PlannedDayOverride],
        thirdSatOverrides: [String: Bool] = [:], // true = working day, false = off
        halfDayDates: Set<String> = [],
        fullDaySaturdayDates: Set<String> = [],
        targetPercentage: Double = 0.85,
        threeHalfDaysEqualOneFull: Bool = false,
        referenceNow: Date = Date(),
        calendar: Calendar = .ist
    ) -> PayPeriodEvaluation {
        let todayStart = calendar.startOfDay(for: referenceNow)
        let start = period.startDate
        let end = period.endDate

        var summaries: [PayPeriodDaySummary] = []
        var cursor = start
        while cursor <= end {
            let dateStr = HolidayCatalog.dateFormatter.string(from: cursor)
            let weekday = calendar.component(.weekday, from: cursor)
            let dayOfMonth = calendar.component(.day, from: cursor)
            let isSunday = (weekday == 1)
            let isSaturday = (weekday == 7)
            let isThirdSaturday = isSaturday && (15...21).contains(dayOfMonth)
            let isFullDaySat = isSaturday && fullDaySaturdayDates.contains(dateStr)
            let baseWeight: Double = (isSaturday && !isFullDaySat) ? 0.5 : 1.0
            let isHalfDayFullWeight = (!isSaturday || isFullDaySat) && halfDayDates.contains(dateStr)
            let isToday = calendar.isDate(cursor, inSameDayAs: todayStart)
            let isFuture = cursor > todayStart
            let portalRecord = recordsByDate[dateStr]
            let holiday = holidaysByDate[dateStr]
            let override = overridesByDate[dateStr] ?? .none

            let classification: PayPeriodDayClassification

            if isSunday {
                classification = .sunday
            } else if let holiday, holiday.isEnabled && holiday.kind == .gazetted {
                // Gazetted holidays are guaranteed off unless server explicitly recorded Present.
                if let portalRecord, portalRecord.status == .present || portalRecord.status == .inProgress {
                    let earned = earnedUnit(for: portalRecord, baseWeight: baseWeight, isHalfDayWeekday: isHalfDayFullWeight)
                    classification = .present(earnedWeight: earned, fullWeight: baseWeight, isLiveToday: portalRecord.status == .inProgress)
                } else {
                    classification = .holiday(name: holiday.name, isGuaranteed: true)
                }
            } else if let portalRecord, portalRecord.status == .holiday {
                // Server explicitly marked this date as Holiday (e.g. local campus holiday).
                classification = .holiday(name: holiday?.name ?? "Portal Holiday", isGuaranteed: false)
            } else if let holiday, holiday.isEnabled {
                // User-enabled campus / restricted / custom holiday (unless server explicitly marked Present/InProgress).
                if let portalRecord, portalRecord.status == .present || portalRecord.status == .inProgress {
                    let earned = earnedUnit(for: portalRecord, baseWeight: baseWeight, isHalfDayWeekday: isHalfDayFullWeight)
                    classification = .present(earnedWeight: earned, fullWeight: baseWeight, isLiveToday: portalRecord.status == .inProgress)
                } else {
                    classification = .holiday(name: holiday.name, isGuaranteed: false)
                }
            } else if isThirdSaturday {
                let serverWorkedOrMarked: Bool = {
                    guard let portalRecord else { return false }
                    switch portalRecord.status {
                    case .present, .inProgress, .partial, .absent:
                        return true
                    case .sunday, .holiday, .other:
                        return portalRecord.inDate != nil
                    }
                }()
                let explicitThirdSatWorking = thirdSatOverrides[dateStr]
                    ?? (override == .forceWorkingThirdSaturday ? true : nil)
                    ?? (HolidayCatalog.officialWorkingThirdSaturdays.contains(dateStr) ? true : nil)
                    ?? (isFullDaySat ? true : nil)

                let isWorkingThirdSat = serverWorkedOrMarked || (explicitThirdSatWorking == true)

                if !isWorkingThirdSat {
                    classification = .thirdSaturdayOff
                } else {
                    classification = classifyWorkday(
                        baseWeight: baseWeight,
                        isFuture: isFuture,
                        isToday: isToday,
                        portalRecord: portalRecord,
                        override: override,
                        isHalfDayWeekday: isHalfDayFullWeight
                    )
                }
            } else {
                classification = classifyWorkday(
                    baseWeight: baseWeight,
                    isFuture: isFuture,
                    isToday: isToday,
                    portalRecord: portalRecord,
                    override: override,
                    isHalfDayWeekday: isHalfDayFullWeight
                )
            }

            summaries.append(
                PayPeriodDaySummary(
                    dateString: dateStr,
                    date: cursor,
                    isSaturday: isSaturday,
                    isThirdSaturday: isThirdSaturday,
                    isFullDaySaturday: isFullDaySat,
                    isFuture: isFuture,
                    isToday: isToday,
                    portalRecord: portalRecord,
                    classification: classification
                )
            )

            cursor = calendar.date(byAdding: .day, value: 1, to: cursor)!
        }

        var totalScheduled = 0.0
        var elapsedScheduled = 0.0
        var upcomingScheduled = 0.0
        var earnedSoFar = 0.0
        var plannedFutureLeave = 0.0
        var excludedSundays = 0
        var excludedHolidays = 0
        var excludedThirdSats = 0

        let halfLeaveUnitWeight = threeHalfDaysEqualOneFull ? (1.0 / 3.0) : 0.5

        for item in summaries {
            switch item.classification {
            case .sunday:
                excludedSundays += 1
            case .holiday:
                excludedHolidays += 1
            case .thirdSaturdayOff:
                excludedThirdSats += 1
            case .present(let earned, let full, _):
                totalScheduled += full
                elapsedScheduled += full
                let rawLoss = max(0, full - earned)
                if threeHalfDaysEqualOneFull && abs(rawLoss - 0.5) < 1e-6 {
                    earnedSoFar += max(0, full - halfLeaveUnitWeight)
                } else {
                    earnedSoFar += earned
                }
            case .absent(_, let full):
                totalScheduled += full
                elapsedScheduled += full
                if threeHalfDaysEqualOneFull && abs(full - 0.5) < 1e-6 {
                    earnedSoFar += max(0, full - halfLeaveUnitWeight)
                }
            case .upcomingWorkday(let weight, let plannedLeave):
                totalScheduled += weight
                upcomingScheduled += weight
                if threeHalfDaysEqualOneFull && abs(plannedLeave - 0.5) < 1e-6 {
                    plannedFutureLeave += halfLeaveUnitWeight
                } else {
                    plannedFutureLeave += plannedLeave
                }
            }
        }

        let absenceUsedSoFar = max(0, elapsedScheduled - earnedSoFar)
        let requiredEarned = targetPercentage * totalScheduled
        let maxTotalAbsence = max(0, totalScheduled - requiredEarned)
        let remainingBudget = max(0, maxTotalAbsence - absenceUsedSoFar)
        let projectedEarned = earnedSoFar + max(0, upcomingScheduled - plannedFutureLeave)

        let currentPct: Double? = elapsedScheduled > 0 ? (earnedSoFar / elapsedScheduled) * 100.0 : nil
        let projectedPct: Double? = totalScheduled > 0 ? (projectedEarned / totalScheduled) * 100.0 : nil

        return PayPeriodEvaluation(
            period: period,
            targetPercentage: targetPercentage,
            days: summaries,
            totalScheduledWeight: totalScheduled,
            elapsedScheduledWeight: elapsedScheduled,
            upcomingScheduledWeight: upcomingScheduled,
            earnedSoFarWeight: earnedSoFar,
            absenceUsedSoFarWeight: absenceUsedSoFar,
            plannedFutureLeaveWeight: plannedFutureLeave,
            projectedEarnedWeight: projectedEarned,
            requiredTotalEarnedWeight: requiredEarned,
            maxTotalAbsenceWeight: maxTotalAbsence,
            remainingLeaveBudgetWeight: remainingBudget,
            currentPercentage: currentPct,
            projectedPercentage: projectedPct,
            excludedSundays: excludedSundays,
            excludedHolidays: excludedHolidays,
            excludedThirdSaturdays: excludedThirdSats,
            threeHalfDaysEqualOneFull: threeHalfDaysEqualOneFull
        )
    }

    private static func classifyWorkday(
        baseWeight: Double,
        isFuture: Bool,
        isToday: Bool,
        portalRecord: AttendanceDay?,
        override: PlannedDayOverride,
        isHalfDayWeekday: Bool
    ) -> PayPeriodDayClassification {
        if isFuture {
            let plannedLeave: Double = {
                switch override {
                case .plannedFullLeave:
                    return baseWeight
                case .plannedHalfLeave:
                    return min(baseWeight, 0.5)
                case .none, .forceWorkingThirdSaturday:
                    return 0
                }
            }()
            return .upcomingWorkday(weight: baseWeight, plannedLeave: plannedLeave)
        }

        if let portalRecord {
            switch portalRecord.status {
            case .present, .inProgress:
                let earned = earnedUnit(for: portalRecord, baseWeight: baseWeight, isHalfDayWeekday: isHalfDayWeekday)
                return .present(earnedWeight: earned, fullWeight: baseWeight, isLiveToday: portalRecord.status == .inProgress)
            case .partial:
                let worked = portalRecord.workedDuration()
                if worked >= 4 * 3600 {
                    let full = baseWeight <= 0.5 ? 0.5 : 1.0
                    return .present(earnedWeight: 0.5, fullWeight: full, isLiveToday: false)
                } else {
                    return .absent(missedWeight: baseWeight, fullWeight: baseWeight)
                }
            case .absent:
                return .absent(missedWeight: baseWeight, fullWeight: baseWeight)
            case .sunday, .holiday:
                return .holiday(name: portalRecord.status.label, isGuaranteed: false)
            case .other:
                if portalRecord.inDate != nil {
                    return .present(earnedWeight: baseWeight, fullWeight: baseWeight, isLiveToday: false)
                }
                return .absent(missedWeight: baseWeight, fullWeight: baseWeight)
            }
        }

        if isToday {
            let plannedLeave: Double = {
                switch override {
                case .plannedFullLeave: return baseWeight
                case .plannedHalfLeave: return min(baseWeight, 0.5)
                case .none, .forceWorkingThirdSaturday: return 0
                }
            }()
            return .upcomingWorkday(weight: baseWeight, plannedLeave: plannedLeave)
        }

        return .absent(missedWeight: baseWeight, fullWeight: baseWeight)
    }

    private static func earnedUnit(
        for record: AttendanceDay,
        baseWeight: Double,
        isHalfDayWeekday: Bool
    ) -> Double {
        if baseWeight == 0.5 {
            return 0.5
        }
        return isHalfDayWeekday ? 0.5 : 1.0
    }
}
