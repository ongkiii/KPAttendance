using System.Globalization;
using KPAttendance.Core.Formatting;
using KPAttendance.Core.Models;

namespace KPAttendance.Core.PayPeriod;

public sealed record PayPeriodCyclePreset(int StartDay, string Title, string Subtitle);

public static class PayPeriodCyclePresets
{
    public static IReadOnlyList<PayPeriodCyclePreset> All { get; } =
    [
        new PayPeriodCyclePreset(28, "28th → 27th", "Default (Christ NCR)"),
        new PayPeriodCyclePreset(21, "21st → 20th", "Bangalore (BGR)"),
        new PayPeriodCyclePreset(1, "1st → Month End", "Calendar Month")
    ];
}

public readonly record struct PayPeriodIdentifier(
    int EndYear,
    int EndMonth,
    int CycleStartDay = PayPeriodIdentifier.DefaultCycleStartDay)
{
    public const int DefaultCycleStartDay = 28;

    public static int SanitizeStartDay(int day) => Math.Clamp(day, 1, 28);

    public int SanitizedStartDay => CycleStartDay <= 0 ? DefaultCycleStartDay : Math.Clamp(CycleStartDay, 1, 28);

    public static PayPeriodIdentifier Current(
        DateTimeOffset? date = null,
        int cycleStartDay = DefaultCycleStartDay)
    {
        var safeDay = SanitizeStartDay(cycleStartDay);
        var ist = IstTime.ToIst(date ?? IstTime.Now);
        if (safeDay > 1 && ist.Day >= safeDay)
        {
            var next = new DateTime(ist.Year, ist.Month, 1).AddMonths(1);
            return new PayPeriodIdentifier(next.Year, next.Month, safeDay);
        }

        return new PayPeriodIdentifier(ist.Year, ist.Month, safeDay);
    }

    public (int Year, int Month) StartYearMonth
    {
        get
        {
            if (SanitizedStartDay == 1) return (EndYear, EndMonth);
            var prev = new DateTime(EndYear, EndMonth, 1).AddMonths(-1);
            return (prev.Year, prev.Month);
        }
    }

    public DateTimeOffset StartDate
    {
        get
        {
            var (sy, sm) = StartYearMonth;
            return IstTime.MakeIst(sy, sm, SanitizedStartDay);
        }
    }

    public DateTimeOffset EndDate
    {
        get
        {
            var safeDay = SanitizedStartDay;
            var endDay = safeDay == 1
                ? DateTime.DaysInMonth(EndYear, EndMonth)
                : safeDay - 1;
            return IstTime.MakeIst(EndYear, EndMonth, endDay);
        }
    }

    public PayPeriodIdentifier Stepped(int deltaMonths)
    {
        var moved = new DateTime(EndYear, EndMonth, 1).AddMonths(deltaMonths);
        return new PayPeriodIdentifier(moved.Year, moved.Month, SanitizedStartDay);
    }

    public string DisplayTitle
    {
        get
        {
            var startStr = StartDate.ToString("d MMM", CultureInfo.InvariantCulture);
            var endStr = EndDate.ToString("d MMM yyyy", CultureInfo.InvariantCulture);
            return $"{startStr} – {endStr}";
        }
    }

    public string CycleRangeDisplay => FormatCycleRange(SanitizedStartDay);

    public static string FormatCycleRange(int startDay)
    {
        var safeDay = SanitizeStartDay(startDay);
        return safeDay == 1
            ? "1st → Month End"
            : $"{OrdinalDay(safeDay)} → {OrdinalDay(safeDay - 1)}";
    }

    public static string OrdinalDay(int day)
    {
        var mod100 = day % 100;
        if (mod100 is >= 11 and <= 13) return $"{day}th";
        return (day % 10) switch
        {
            1 => $"{day}st",
            2 => $"{day}nd",
            3 => $"{day}rd",
            _ => $"{day}th"
        };
    }
}

public enum PlannedDayOverride
{
    None,
    PlannedFullLeave,
    PlannedHalfLeave,
    ForceWorkingThirdSaturday
}

public enum PayPeriodDayClassificationKind
{
    Sunday,
    Holiday,
    ThirdSaturdayOff,
    Present,
    Absent,
    UpcomingWorkday
}

public sealed record PayPeriodDayClassification(
    PayPeriodDayClassificationKind Kind,
    string HolidayName = "",
    bool IsGuaranteedHoliday = false,
    double EarnedWeight = 0,
    double FullWeight = 0,
    bool IsLiveToday = false,
    double MissedWeight = 0,
    double UpcomingWeight = 0,
    double PlannedLeave = 0)
{
    public bool IsExcluded => Kind is
        PayPeriodDayClassificationKind.Sunday or
        PayPeriodDayClassificationKind.Holiday or
        PayPeriodDayClassificationKind.ThirdSaturdayOff;

    public static PayPeriodDayClassification Sunday() => new(PayPeriodDayClassificationKind.Sunday);
    public static PayPeriodDayClassification Holiday(string name, bool isGuaranteed) =>
        new(PayPeriodDayClassificationKind.Holiday, HolidayName: name, IsGuaranteedHoliday: isGuaranteed);
    public static PayPeriodDayClassification ThirdSaturdayOff() => new(PayPeriodDayClassificationKind.ThirdSaturdayOff);
    public static PayPeriodDayClassification Present(double earnedWeight, double fullWeight, bool isLiveToday) =>
        new(PayPeriodDayClassificationKind.Present, EarnedWeight: earnedWeight, FullWeight: fullWeight, IsLiveToday: isLiveToday);
    public static PayPeriodDayClassification Absent(double missedWeight, double fullWeight) =>
        new(PayPeriodDayClassificationKind.Absent, MissedWeight: missedWeight, FullWeight: fullWeight);
    public static PayPeriodDayClassification UpcomingWorkday(double weight, double plannedLeave) =>
        new(PayPeriodDayClassificationKind.UpcomingWorkday, UpcomingWeight: weight, PlannedLeave: plannedLeave);
}

public sealed record PayPeriodDaySummary(
    string DateString,
    DateTimeOffset Date,
    bool IsSaturday,
    bool IsThirdSaturday,
    bool IsFuture,
    bool IsToday,
    AttendanceDay? PortalRecord,
    PayPeriodDayClassification Classification,
    bool IsFullDaySaturday = false)
{
    public double ScheduledWeight => Classification.Kind switch
    {
        PayPeriodDayClassificationKind.Present or PayPeriodDayClassificationKind.Absent => Classification.FullWeight,
        PayPeriodDayClassificationKind.UpcomingWorkday => Classification.UpcomingWeight,
        _ => 0
    };

    public double EarnedSoFarWeight => Classification.Kind == PayPeriodDayClassificationKind.Present
        ? Classification.EarnedWeight
        : 0;

    public double ProjectedEarnedWeight => Classification.Kind switch
    {
        PayPeriodDayClassificationKind.Present => Classification.EarnedWeight,
        PayPeriodDayClassificationKind.UpcomingWorkday => Math.Max(0, Classification.UpcomingWeight - Classification.PlannedLeave),
        _ => 0
    };
}

public sealed record PayPeriodEvaluation(
    PayPeriodIdentifier Period,
    double TargetPercentage,
    IReadOnlyList<PayPeriodDaySummary> Days,
    double TotalScheduledWeight,
    double ElapsedScheduledWeight,
    double UpcomingScheduledWeight,
    double EarnedSoFarWeight,
    double AbsenceUsedSoFarWeight,
    double PlannedFutureLeaveWeight,
    double ProjectedEarnedWeight,
    double RequiredTotalEarnedWeight,
    double MaxTotalAbsenceWeight,
    double RemainingLeaveBudgetWeight,
    double? CurrentPercentage,
    double? ProjectedPercentage,
    int ExcludedSundays,
    int ExcludedHolidays,
    int ExcludedThirdSaturdays,
    bool ThreeHalfDaysEqualOneFull = false)
{
    public double HalfDayLeaveUnitWeight => ThreeHalfDaysEqualOneFull ? (1.0 / 3.0) : 0.5;
    public int MaxRemainingFullWeekdays => (int)Math.Floor(RemainingLeaveBudgetWeight + 1e-9);
    public int MaxRemainingHalfDays => (int)Math.Floor((RemainingLeaveBudgetWeight / HalfDayLeaveUnitWeight) + 1e-9);
    public bool IsProjectedSafe => ProjectedPercentage is null || ProjectedPercentage.Value + 1e-6 >= TargetPercentage * 100.0;
}

public static class PayPeriodCalculator
{
    public static PayPeriodEvaluation Evaluate(
        PayPeriodIdentifier period,
        IReadOnlyDictionary<string, AttendanceDay> recordsByDate,
        IReadOnlyDictionary<string, HolidayEntry> holidaysByDate,
        IReadOnlyDictionary<string, PlannedDayOverride> overridesByDate,
        IReadOnlyDictionary<string, bool>? thirdSatOverrides = null,
        IReadOnlySet<string>? halfDayDates = null,
        double targetPercentage = 0.85,
        DateTimeOffset? referenceNow = null,
        IReadOnlySet<string>? fullDaySaturdayDates = null,
        bool threeHalfDaysEqualOneFull = false)
    {
        thirdSatOverrides ??= new Dictionary<string, bool>();
        halfDayDates ??= new HashSet<string>();
        fullDaySaturdayDates ??= new HashSet<string>();

        var nowIst = IstTime.ToIst(referenceNow ?? IstTime.Now);
        var todayStart = IstTime.StartOfDay(nowIst);
        var cursor = period.StartDate;
        var end = period.EndDate;

        var summaries = new List<PayPeriodDaySummary>();
        while (cursor <= end)
        {
            var dateStr = TimeFormatting.DdMmYyyy(cursor);
            var istCursor = IstTime.ToIst(cursor);
            var isSunday = istCursor.DayOfWeek == DayOfWeek.Sunday;
            var isSaturday = istCursor.DayOfWeek == DayOfWeek.Saturday;
            var isThirdSat = isSaturday && istCursor.Day is >= 15 and <= 21;
            var isFullDaySat = isSaturday && fullDaySaturdayDates.Contains(dateStr);
            var baseWeight = (isSaturday && !isFullDaySat) ? 0.5 : 1.0;
            var isFullDayHalfCredit = (!isSaturday || isFullDaySat) && halfDayDates.Contains(dateStr);
            var isToday = cursor == todayStart;
            var isFuture = cursor > todayStart;

            recordsByDate.TryGetValue(dateStr, out var portalRecord);
            holidaysByDate.TryGetValue(dateStr, out var holiday);
            var dayOverride = overridesByDate.TryGetValue(dateStr, out var ov) ? ov : PlannedDayOverride.None;

            PayPeriodDayClassification classification;
            if (isSunday)
            {
                classification = PayPeriodDayClassification.Sunday();
            }
            else if (holiday is { IsEnabled: true, Kind: HolidayKind.Gazetted })
            {
                if (portalRecord is not null &&
                    portalRecord.Status.Kind is AttendanceStatusKind.Present or AttendanceStatusKind.InProgress)
                {
                    var earned = EarnedUnit(baseWeight, isFullDayHalfCredit);
                    classification = PayPeriodDayClassification.Present(earned, baseWeight, portalRecord.Status.Kind == AttendanceStatusKind.InProgress);
                }
                else
                {
                    classification = PayPeriodDayClassification.Holiday(holiday.Name, true);
                }
            }
            else if (portalRecord is not null && portalRecord.Status.Kind == AttendanceStatusKind.Holiday)
            {
                classification = PayPeriodDayClassification.Holiday(holiday?.Name ?? "Portal Holiday", false);
            }
            else if (holiday is { IsEnabled: true })
            {
                if (portalRecord is not null &&
                    portalRecord.Status.Kind is AttendanceStatusKind.Present or AttendanceStatusKind.InProgress)
                {
                    var earned = EarnedUnit(baseWeight, isFullDayHalfCredit);
                    classification = PayPeriodDayClassification.Present(earned, baseWeight, portalRecord.Status.Kind == AttendanceStatusKind.InProgress);
                }
                else
                {
                    classification = PayPeriodDayClassification.Holiday(holiday.Name, false);
                }
            }
            else if (isThirdSat)
            {
                var serverWorkedOrMarked = portalRecord is not null && portalRecord.Status.Kind switch
                {
                    AttendanceStatusKind.Present or AttendanceStatusKind.InProgress or AttendanceStatusKind.Partial or AttendanceStatusKind.Absent => true,
                    _ => portalRecord.InDate is not null
                };

                bool? explicitThirdSatWorking = null;
                if (thirdSatOverrides.TryGetValue(dateStr, out var ovThird))
                {
                    explicitThirdSatWorking = ovThird;
                }
                else if (dayOverride == PlannedDayOverride.ForceWorkingThirdSaturday)
                {
                    explicitThirdSatWorking = true;
                }
                else if (HolidayCatalog.OfficialWorkingThirdSaturdays.Contains(dateStr))
                {
                    explicitThirdSatWorking = true;
                }
                else if (isFullDaySat)
                {
                    explicitThirdSatWorking = true;
                }

                var isWorkingThirdSat = serverWorkedOrMarked || explicitThirdSatWorking == true;
                classification = !isWorkingThirdSat
                    ? PayPeriodDayClassification.ThirdSaturdayOff()
                    : ClassifyWorkday(baseWeight, isFuture, isToday, portalRecord, dayOverride, isFullDayHalfCredit);
            }
            else
            {
                classification = ClassifyWorkday(
                    baseWeight,
                    isFuture,
                    isToday,
                    portalRecord,
                    dayOverride,
                    isFullDayHalfCredit);
            }

            summaries.Add(new PayPeriodDaySummary(
                dateStr,
                cursor,
                isSaturday,
                isThirdSat,
                isFuture,
                isToday,
                portalRecord,
                classification,
                isFullDaySat));

            cursor = IstTime.MakeIst(istCursor.Year, istCursor.Month, istCursor.Day).AddDays(1);
            var nextIst = IstTime.ToIst(cursor);
            cursor = IstTime.MakeIst(nextIst.Year, nextIst.Month, nextIst.Day);
        }

        double totalScheduled = 0;
        double elapsedScheduled = 0;
        double upcomingScheduled = 0;
        double earnedSoFar = 0;
        double plannedFutureLeave = 0;
        int excludedSundays = 0;
        int excludedHolidays = 0;
        int excludedThirdSats = 0;

        var halfLeaveUnitWeight = threeHalfDaysEqualOneFull ? (1.0 / 3.0) : 0.5;

        foreach (var item in summaries)
        {
            switch (item.Classification.Kind)
            {
                case PayPeriodDayClassificationKind.Sunday:
                    excludedSundays++;
                    break;
                case PayPeriodDayClassificationKind.Holiday:
                    excludedHolidays++;
                    break;
                case PayPeriodDayClassificationKind.ThirdSaturdayOff:
                    excludedThirdSats++;
                    break;
                case PayPeriodDayClassificationKind.Present:
                    totalScheduled += item.Classification.FullWeight;
                    elapsedScheduled += item.Classification.FullWeight;
                    var rawLoss = Math.Max(0, item.Classification.FullWeight - item.Classification.EarnedWeight);
                    earnedSoFar += threeHalfDaysEqualOneFull && Math.Abs(rawLoss - 0.5) < 1e-6
                        ? Math.Max(0, item.Classification.FullWeight - halfLeaveUnitWeight)
                        : item.Classification.EarnedWeight;
                    break;
                case PayPeriodDayClassificationKind.Absent:
                    totalScheduled += item.Classification.FullWeight;
                    elapsedScheduled += item.Classification.FullWeight;
                    if (threeHalfDaysEqualOneFull && Math.Abs(item.Classification.FullWeight - 0.5) < 1e-6)
                    {
                        earnedSoFar += Math.Max(0, item.Classification.FullWeight - halfLeaveUnitWeight);
                    }
                    break;
                case PayPeriodDayClassificationKind.UpcomingWorkday:
                    totalScheduled += item.Classification.UpcomingWeight;
                    upcomingScheduled += item.Classification.UpcomingWeight;
                    plannedFutureLeave += threeHalfDaysEqualOneFull && Math.Abs(item.Classification.PlannedLeave - 0.5) < 1e-6
                        ? halfLeaveUnitWeight
                        : item.Classification.PlannedLeave;
                    break;
            }
        }

        var absenceUsedSoFar = Math.Max(0, elapsedScheduled - earnedSoFar);
        var requiredEarned = targetPercentage * totalScheduled;
        var maxTotalAbsence = Math.Max(0, totalScheduled - requiredEarned);
        var remainingBudget = Math.Max(0, maxTotalAbsence - absenceUsedSoFar);
        var projectedEarned = earnedSoFar + Math.Max(0, upcomingScheduled - plannedFutureLeave);

        double? currentPct = elapsedScheduled > 0 ? (earnedSoFar / elapsedScheduled) * 100.0 : null;
        double? projectedPct = totalScheduled > 0 ? (projectedEarned / totalScheduled) * 100.0 : null;

        return new PayPeriodEvaluation(
            Period: period,
            TargetPercentage: targetPercentage,
            Days: summaries,
            TotalScheduledWeight: totalScheduled,
            ElapsedScheduledWeight: elapsedScheduled,
            UpcomingScheduledWeight: upcomingScheduled,
            EarnedSoFarWeight: earnedSoFar,
            AbsenceUsedSoFarWeight: absenceUsedSoFar,
            PlannedFutureLeaveWeight: plannedFutureLeave,
            ProjectedEarnedWeight: projectedEarned,
            RequiredTotalEarnedWeight: requiredEarned,
            MaxTotalAbsenceWeight: maxTotalAbsence,
            RemainingLeaveBudgetWeight: remainingBudget,
            CurrentPercentage: currentPct,
            ProjectedPercentage: projectedPct,
            ExcludedSundays: excludedSundays,
            ExcludedHolidays: excludedHolidays,
            ExcludedThirdSaturdays: excludedThirdSats,
            ThreeHalfDaysEqualOneFull: threeHalfDaysEqualOneFull);
    }

    private static PayPeriodDayClassification ClassifyWorkday(
        double baseWeight,
        bool isFuture,
        bool isToday,
        AttendanceDay? portalRecord,
        PlannedDayOverride dayOverride,
        bool isHalfDayWeekday)
    {
        if (isFuture)
        {
            var planned = dayOverride switch
            {
                PlannedDayOverride.PlannedFullLeave => baseWeight,
                PlannedDayOverride.PlannedHalfLeave => Math.Min(baseWeight, 0.5),
                _ => 0.0
            };
            return PayPeriodDayClassification.UpcomingWorkday(baseWeight, planned);
        }

        if (portalRecord is not null)
        {
            switch (portalRecord.Status.Kind)
            {
                case AttendanceStatusKind.Present:
                case AttendanceStatusKind.InProgress:
                    var earned = EarnedUnit(baseWeight, isHalfDayWeekday);
                    return PayPeriodDayClassification.Present(
                        earned,
                        baseWeight,
                        portalRecord.Status.Kind == AttendanceStatusKind.InProgress);

                case AttendanceStatusKind.Partial:
                    var worked = portalRecord.WorkedDurationSeconds();
                    if (worked >= 4 * 3600)
                    {
                        var full = Math.Abs(baseWeight - 0.5) < 1e-6 ? 0.5 : 1.0;
                        return PayPeriodDayClassification.Present(0.5, full, false);
                    }
                    return PayPeriodDayClassification.Absent(baseWeight, baseWeight);

                case AttendanceStatusKind.Absent:
                    return PayPeriodDayClassification.Absent(baseWeight, baseWeight);

                case AttendanceStatusKind.Sunday:
                case AttendanceStatusKind.Holiday:
                    return PayPeriodDayClassification.Holiday(portalRecord.Status.Label, false);

                case AttendanceStatusKind.Other:
                    return portalRecord.InDate is not null
                        ? PayPeriodDayClassification.Present(baseWeight, baseWeight, false)
                        : PayPeriodDayClassification.Absent(baseWeight, baseWeight);
            }
        }

        if (isToday)
        {
            var planned = dayOverride switch
            {
                PlannedDayOverride.PlannedFullLeave => baseWeight,
                PlannedDayOverride.PlannedHalfLeave => Math.Min(baseWeight, 0.5),
                _ => 0.0
            };
            return PayPeriodDayClassification.UpcomingWorkday(baseWeight, planned);
        }

        return PayPeriodDayClassification.Absent(baseWeight, baseWeight);
    }

    private static double EarnedUnit(double baseWeight, bool isHalfDayWeekday) =>
        Math.Abs(baseWeight - 0.5) < 1e-6 ? 0.5 : (isHalfDayWeekday ? 0.5 : 1.0);
}
