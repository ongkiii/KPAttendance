using KPAttendance.Core.Formatting;

namespace KPAttendance.Core.Models;

public enum DayScheduleMode
{
    Standard,
    ForenoonHalfDay,
    AfternoonHalfDay
}

public enum TrayDisplayMode
{
    ElapsedAndRemaining,
    ElapsedOnly,
    Compact
}

public static class ScheduleEnumsExtensions
{
    public static string ShortLabel(this DayScheduleMode mode) => mode switch
    {
        DayScheduleMode.Standard => "Full Day",
        DayScheduleMode.ForenoonHalfDay => "Forenoon (4h)",
        DayScheduleMode.AfternoonHalfDay => "Afternoon (4h)",
        _ => "Full Day"
    };

    public static string Title(this TrayDisplayMode mode) => mode switch
    {
        TrayDisplayMode.ElapsedAndRemaining => "Elapsed & Remaining",
        TrayDisplayMode.ElapsedOnly => "Elapsed Only",
        TrayDisplayMode.Compact => "Compact (HH:MM)",
        _ => "Elapsed & Remaining"
    };
}

public sealed record SchedulePolicy(
    double WeekdayTargetSeconds = 7 * 3600,
    double SaturdayTargetSeconds = 4 * 3600,
    double HalfDayTargetSeconds = 4 * 3600,
    bool EnforceMorningStartFloor = true,
    bool WinterTimingsEnabled = true,
    int MorningStartMinutesFromMidnight = 7 * 60 + 45,
    int MorningCutoffMinutesFromMidnight = 9 * 60 + 15,
    int AfternoonStartMinutesFromMidnight = 12 * 60 + 15)
{
    public static SchedulePolicy Default { get; } = new();

    public int SeasonalOffsetMinutes => WinterTimingsEnabled ? 60 : 0;
    public int EffectiveMorningStartMinutes => MorningStartMinutesFromMidnight + SeasonalOffsetMinutes;
    public int EffectiveMorningCutoffMinutes => MorningCutoffMinutesFromMidnight + SeasonalOffsetMinutes;
    public int EffectiveAfternoonStartMinutes => AfternoonStartMinutesFromMidnight + SeasonalOffsetMinutes;

    public string MorningStartDisplay => TimeFormatting.FormatMinutes12h(EffectiveMorningStartMinutes);
    public string MorningCutoffDisplay => TimeFormatting.FormatMinutes12h(EffectiveMorningCutoffMinutes);
    public string AfternoonStartDisplay => TimeFormatting.FormatMinutes12h(EffectiveAfternoonStartMinutes);

    public double TargetSeconds(DateTimeOffset date, DayScheduleMode mode = DayScheduleMode.Standard)
    {
        var dayOfWeek = IstTime.ToIst(date).DayOfWeek;
        if (dayOfWeek == DayOfWeek.Sunday) return 0;
        if (dayOfWeek == DayOfWeek.Saturday) return SaturdayTargetSeconds;
        return mode switch
        {
            DayScheduleMode.Standard => WeekdayTargetSeconds,
            DayScheduleMode.ForenoonHalfDay => HalfDayTargetSeconds,
            DayScheduleMode.AfternoonHalfDay => HalfDayTargetSeconds,
            _ => WeekdayTargetSeconds
        };
    }

    public DateTimeOffset? CountingStartFloorDate(DateTimeOffset date, DayScheduleMode mode = DayScheduleMode.Standard)
    {
        var startOfDay = IstTime.StartOfDay(date);
        return mode switch
        {
            DayScheduleMode.Standard or DayScheduleMode.ForenoonHalfDay =>
                EnforceMorningStartFloor ? startOfDay.AddMinutes(EffectiveMorningStartMinutes) : null,
            DayScheduleMode.AfternoonHalfDay =>
                startOfDay.AddMinutes(EffectiveAfternoonStartMinutes),
            _ => null
        };
    }

    public DateTimeOffset MorningCutoffDate(DateTimeOffset date) =>
        IstTime.StartOfDay(date).AddMinutes(EffectiveMorningCutoffMinutes);

    public bool IsSaturday(DateTimeOffset date) =>
        IstTime.ToIst(date).DayOfWeek == DayOfWeek.Saturday;

    public bool IsSunday(DateTimeOffset date) =>
        IstTime.ToIst(date).DayOfWeek == DayOfWeek.Sunday;
}
