using KPAttendance.Core.Formatting;

namespace KPAttendance.Core.Models;

public enum DayScheduleMode
{
    Standard,
    ForenoonHalfDay,
    AfternoonHalfDay,
    FullDay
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
        DayScheduleMode.FullDay => "Full Day (7h)",
        DayScheduleMode.ForenoonHalfDay => "Forenoon (4h)",
        DayScheduleMode.AfternoonHalfDay => "Afternoon (4h)",
        _ => "Full Day"
    };

    public static string LabelFor(this DayScheduleMode mode, DateTimeOffset date, SchedulePolicy policy)
    {
        if (policy.IsSaturday(date))
        {
            return mode switch
            {
                DayScheduleMode.Standard => $"Saturday ({TimeFormatting.CompactHoursMinutes(policy.SaturdayTargetSeconds)})",
                DayScheduleMode.FullDay => $"Full Day ({TimeFormatting.CompactHoursMinutes(policy.WeekdayTargetSeconds)})",
                _ => mode.ShortLabel()
            };
        }
        return mode == DayScheduleMode.FullDay ? "Full Day" : mode.ShortLabel();
    }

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
    bool WinterTimingsEnabled = false,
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

    public string BaseMorningStartDisplay => TimeFormatting.FormatMinutes12h(MorningStartMinutesFromMidnight);
    public string BaseMorningCutoffDisplay => TimeFormatting.FormatMinutes12h(MorningCutoffMinutesFromMidnight);
    public string BaseAfternoonStartDisplay => TimeFormatting.FormatMinutes12h(AfternoonStartMinutesFromMidnight);

    public string FullDayOutWindowDisplay
    {
        get
        {
            int targetMinutes = (int)Math.Round(WeekdayTargetSeconds / 60.0);
            var outStart = TimeFormatting.FormatMinutes12h(EffectiveMorningStartMinutes + targetMinutes);
            var outEnd = TimeFormatting.FormatMinutes12h(EffectiveMorningCutoffMinutes + targetMinutes);
            return $"{outStart} – {outEnd}";
        }
    }

    public double TargetSeconds(DateTimeOffset date, DayScheduleMode mode = DayScheduleMode.Standard)
    {
        var dayOfWeek = IstTime.ToIst(date).DayOfWeek;
        if (dayOfWeek == DayOfWeek.Sunday) return 0;
        if (dayOfWeek == DayOfWeek.Saturday)
        {
            return mode switch
            {
                DayScheduleMode.FullDay => WeekdayTargetSeconds,
                DayScheduleMode.ForenoonHalfDay or DayScheduleMode.AfternoonHalfDay => HalfDayTargetSeconds,
                _ => SaturdayTargetSeconds
            };
        }
        return mode switch
        {
            DayScheduleMode.Standard or DayScheduleMode.FullDay => WeekdayTargetSeconds,
            DayScheduleMode.ForenoonHalfDay => HalfDayTargetSeconds,
            DayScheduleMode.AfternoonHalfDay => HalfDayTargetSeconds,
            _ => WeekdayTargetSeconds
        };
    }

    public IReadOnlyList<DayScheduleMode> AvailableModes(DateTimeOffset date) => IstTime.ToIst(date).DayOfWeek switch
    {
        DayOfWeek.Sunday => [],
        DayOfWeek.Saturday => [DayScheduleMode.Standard, DayScheduleMode.FullDay],
        _ => [DayScheduleMode.Standard, DayScheduleMode.ForenoonHalfDay, DayScheduleMode.AfternoonHalfDay]
    };

    public DayScheduleMode ResolvedMode(DayScheduleMode? storedMode, DateTimeOffset date) => IstTime.ToIst(date).DayOfWeek switch
    {
        DayOfWeek.Sunday => DayScheduleMode.Standard,
        DayOfWeek.Saturday => storedMode == DayScheduleMode.FullDay ? DayScheduleMode.FullDay : DayScheduleMode.Standard,
        _ => storedMode is DayScheduleMode.ForenoonHalfDay or DayScheduleMode.AfternoonHalfDay
            ? storedMode.Value
            : DayScheduleMode.Standard
    };

    public DateTimeOffset? CountingStartFloorDate(DateTimeOffset date, DayScheduleMode mode = DayScheduleMode.Standard)
    {
        var startOfDay = IstTime.StartOfDay(date);
        return mode switch
        {
            DayScheduleMode.Standard or DayScheduleMode.FullDay or DayScheduleMode.ForenoonHalfDay =>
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
