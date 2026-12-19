using System.Text.Json.Serialization;
using KPAttendance.Core.Formatting;

namespace KPAttendance.Core.Models;

public sealed record EmployeeProfile(
    string EmployeeId,
    string EmployeeName,
    string EmployeeCode = "");

public enum AttendanceStatusKind
{
    Present,
    InProgress,
    Absent,
    Sunday,
    Holiday,
    Partial,
    Other
}

public readonly record struct AttendanceStatus(AttendanceStatusKind Kind, string RawText = "")
{
    public static AttendanceStatus Present => new(AttendanceStatusKind.Present);
    public static AttendanceStatus InProgress => new(AttendanceStatusKind.InProgress);
    public static AttendanceStatus Absent => new(AttendanceStatusKind.Absent);
    public static AttendanceStatus Sunday => new(AttendanceStatusKind.Sunday);
    public static AttendanceStatus Holiday => new(AttendanceStatusKind.Holiday);
    public static AttendanceStatus Partial => new(AttendanceStatusKind.Partial);
    public static AttendanceStatus Other(string raw) => new(AttendanceStatusKind.Other, raw);

    [JsonIgnore]
    public string Label => Kind switch
    {
        AttendanceStatusKind.Present => "Present",
        AttendanceStatusKind.InProgress => "Active",
        AttendanceStatusKind.Absent => "Absent",
        AttendanceStatusKind.Sunday => "Sunday",
        AttendanceStatusKind.Holiday => "Holiday",
        AttendanceStatusKind.Partial => "Partial",
        AttendanceStatusKind.Other => string.IsNullOrWhiteSpace(RawText) ? "—" : RawText,
        _ => "—"
    };

    [JsonIgnore]
    public bool IsWorkdayStatus => Kind is
        AttendanceStatusKind.Present or
        AttendanceStatusKind.InProgress or
        AttendanceStatusKind.Partial or
        AttendanceStatusKind.Absent;
}

public enum AttendanceDataSource
{
    KnowledgePro,
    EsproFallback
}

public static class AttendanceDataSourceExtensions
{
    public static string BadgeTitle(this AttendanceDataSource source) => source switch
    {
        AttendanceDataSource.KnowledgePro => "KnowledgePro",
        AttendanceDataSource.EsproFallback => "ESPro Backup",
        _ => "KnowledgePro"
    };
}

public sealed record AttendanceDay(
    string DateString,
    DateTimeOffset Date,
    string InTimeText,
    string OutTimeText,
    string TotalHoursText,
    string RawStatusText,
    DateTimeOffset? InDate,
    DateTimeOffset? OutDate,
    double? ReportedDurationSeconds,
    long? PunchInMillis,
    AttendanceStatus Status)
{
    [JsonIgnore]
    public string Id => DateString;

    public DateTimeOffset? EffectiveCountingStartDate(
        SchedulePolicy? policy = null,
        DayScheduleMode mode = DayScheduleMode.Standard)
    {
        if (InDate is null) return null;
        policy ??= SchedulePolicy.Default;

        if (mode == DayScheduleMode.AfternoonHalfDay)
        {
            var afternoonFloor = policy.CountingStartFloorDate(Date, mode);
            return afternoonFloor is not null && afternoonFloor > InDate ? afternoonFloor : InDate;
        }

        var effective = InDate.Value;
        if (policy.EnforceMorningStartFloor)
        {
            var floor = policy.CountingStartFloorDate(Date, mode);
            if (floor is not null && floor > effective)
            {
                effective = floor.Value;
            }

            if (PunchInMillis is { } millis)
            {
                var serverStart = IstTime.FromUnixMilliseconds(millis);
                if (IstTime.IsSameIstDay(serverStart, Date) && serverStart >= InDate.Value && serverStart > effective)
                {
                    effective = serverStart;
                }
            }
        }

        return effective;
    }

    public bool IsClampedToCountingFloor(
        SchedulePolicy? policy = null,
        DayScheduleMode mode = DayScheduleMode.Standard)
    {
        if (InDate is null) return false;
        policy ??= SchedulePolicy.Default;
        var effective = EffectiveCountingStartDate(policy, mode);
        return effective is not null && (effective.Value - InDate.Value).TotalSeconds >= 60;
    }

    public bool IsAfterMorningCutoff(
        SchedulePolicy? policy = null,
        DayScheduleMode mode = DayScheduleMode.Standard)
    {
        if (mode == DayScheduleMode.AfternoonHalfDay || InDate is null) return false;
        policy ??= SchedulePolicy.Default;
        return InDate.Value > policy.MorningCutoffDate(Date);
    }

    public double WorkedDurationSeconds(
        DateTimeOffset? now = null,
        SchedulePolicy? policy = null,
        DayScheduleMode mode = DayScheduleMode.Standard)
    {
        policy ??= SchedulePolicy.Default;
        var referenceNow = now ?? IstTime.Now;

        if (ReportedDurationSeconds is { } reported &&
            Status.Kind != AttendanceStatusKind.InProgress &&
            mode is DayScheduleMode.Standard or DayScheduleMode.FullDay)
        {
            return Math.Max(0, reported);
        }

        if (EffectiveCountingStartDate(policy, mode) is { } effectiveStart)
        {
            var end = Status.Kind == AttendanceStatusKind.InProgress
                ? referenceNow
                : (OutDate ?? referenceNow);
            return Math.Max(0, (end - effectiveStart).TotalSeconds);
        }

        return Math.Max(0, ReportedDurationSeconds ?? 0);
    }

    public DateTimeOffset? TargetPunchOutDate(
        SchedulePolicy policy,
        DayScheduleMode mode = DayScheduleMode.Standard)
    {
        var effectiveStart = EffectiveCountingStartDate(policy, mode);
        if (effectiveStart is null) return null;
        var target = policy.TargetSeconds(Date, mode);
        return target > 0 ? effectiveStart.Value.AddSeconds(target) : null;
    }

    public double? DeltaSeconds(
        SchedulePolicy policy,
        DayScheduleMode mode = DayScheduleMode.Standard,
        DateTimeOffset? now = null)
    {
        if ((Status.Kind is AttendanceStatusKind.Sunday or AttendanceStatusKind.Holiday) && InDate is null)
        {
            return null;
        }

        var target = policy.TargetSeconds(Date, mode);
        if (target <= 0 && InDate is null)
        {
            return null;
        }

        return WorkedDurationSeconds(now, policy, mode) - target;
    }

    public bool MeetsTarget(
        SchedulePolicy policy,
        DayScheduleMode mode = DayScheduleMode.Standard,
        DateTimeOffset? now = null)
    {
        var target = policy.TargetSeconds(Date, mode);
        if (target <= 0) return true;
        return WorkedDurationSeconds(now, policy, mode) >= target;
    }
}

public sealed record AttendanceSnapshot(
    EmployeeProfile Profile,
    IReadOnlyList<AttendanceDay> Days,
    long? ServerPresentTimeMillis,
    DateTimeOffset FetchedAt,
    int Year,
    int MonthIndex,
    AttendanceDataSource Source = AttendanceDataSource.KnowledgePro);

public sealed record MonthStats(
    int PresentDays,
    int AbsentDays,
    int HolidaysAndSundays,
    int TargetMetDays,
    int TrackedWorkdays,
    double TotalWorkedSeconds,
    double TotalTargetSeconds,
    double NetBalanceSeconds,
    double? AverageInSecondsFromMidnight,
    double? AverageOutSecondsFromMidnight,
    double? AverageDailyWorkedSeconds)
{
    public static MonthStats Compute(
        IEnumerable<AttendanceDay> days,
        SchedulePolicy policy,
        Func<AttendanceDay, DayScheduleMode>? modeLookup = null,
        DateTimeOffset? now = null)
    {
        modeLookup ??= static _ => DayScheduleMode.Standard;
        var referenceNow = now ?? IstTime.Now;

        int presentDays = 0;
        int absentDays = 0;
        int holidaysAndSundays = 0;
        int targetMetDays = 0;
        int trackedWorkdays = 0;
        int punchedDays = 0;
        double totalWorked = 0;
        double totalTarget = 0;
        double inSum = 0;
        int inCount = 0;
        double outSum = 0;
        int outCount = 0;

        foreach (var day in days)
        {
            switch (day.Status.Kind)
            {
                case AttendanceStatusKind.Present:
                    presentDays++;
                    break;
                case AttendanceStatusKind.Absent:
                    absentDays++;
                    break;
                case AttendanceStatusKind.Sunday:
                case AttendanceStatusKind.Holiday:
                    holidaysAndSundays++;
                    break;
            }

            var mode = modeLookup(day);
            var target = policy.TargetSeconds(day.Date, mode);
            var worked = day.WorkedDurationSeconds(referenceNow, policy, mode);

            if (day.InDate is not null || worked > 0)
            {
                punchedDays++;
                totalWorked += worked;
            }

            var countsTowardTarget = target > 0 && day.Status.Kind switch
            {
                AttendanceStatusKind.Present or AttendanceStatusKind.InProgress or AttendanceStatusKind.Partial => true,
                _ => day.InDate is not null
            };

            if (countsTowardTarget)
            {
                trackedWorkdays++;
                totalTarget += target;
                if (worked >= target)
                {
                    targetMetDays++;
                }
            }

            if (day.InDate is { } inDt)
            {
                inSum += (IstTime.ToIst(inDt) - IstTime.StartOfDay(inDt)).TotalSeconds;
                inCount++;
            }

            if (day.OutDate is { } outDt)
            {
                outSum += (IstTime.ToIst(outDt) - IstTime.StartOfDay(outDt)).TotalSeconds;
                outCount++;
            }
        }

        return new MonthStats(
            PresentDays: presentDays,
            AbsentDays: absentDays,
            HolidaysAndSundays: holidaysAndSundays,
            TargetMetDays: targetMetDays,
            TrackedWorkdays: trackedWorkdays,
            TotalWorkedSeconds: totalWorked,
            TotalTargetSeconds: totalTarget,
            NetBalanceSeconds: totalWorked - totalTarget,
            AverageInSecondsFromMidnight: inCount > 0 ? inSum / inCount : null,
            AverageOutSecondsFromMidnight: outCount > 0 ? outSum / outCount : null,
            AverageDailyWorkedSeconds: punchedDays > 0 ? totalWorked / punchedDays : null);
    }
}
