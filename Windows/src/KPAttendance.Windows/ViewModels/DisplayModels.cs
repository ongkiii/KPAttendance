using System.Windows.Media;
using KPAttendance.Core.Models;

namespace KPAttendance.Windows.ViewModels;

public static class UiPalette
{
    public static readonly Color AccentBlue = Color.FromRgb(0x1F, 0x8F, 0xF5);
    public static readonly Color AccentTeal = Color.FromRgb(0x40, 0xC7, 0xAD);
    public static readonly Color MetGreen = Color.FromRgb(0x29, 0xB8, 0x73);
    public static readonly Color ActiveAmber = Color.FromRgb(0xF2, 0x94, 0x1F);
    public static readonly Color DeficitRed = Color.FromRgb(0xE6, 0x4D, 0x52);
    public static readonly Color OffDayIndigo = Color.FromRgb(0x73, 0x85, 0xC7);
    public static readonly Color MutedSlate = Color.FromRgb(0x6E, 0x77, 0x8A);
    public static readonly Color WinterCyan = Color.FromRgb(0x17, 0xA8, 0xC7);
    public static readonly Color EsproBlue = Color.FromRgb(0x25, 0x63, 0xEB);

    public static readonly Brush AccentBlueBrush = FrozenBrush(AccentBlue);
    public static readonly Brush MetGreenBrush = FrozenBrush(MetGreen);
    public static readonly Brush ActiveAmberBrush = FrozenBrush(ActiveAmber);
    public static readonly Brush DeficitRedBrush = FrozenBrush(DeficitRed);
    public static readonly Brush OffDayIndigoBrush = FrozenBrush(OffDayIndigo);
    public static readonly Brush MutedSlateBrush = FrozenBrush(MutedSlate);
    public static readonly Brush WinterCyanBrush = FrozenBrush(WinterCyan);
    public static readonly Brush EsproBlueBrush = FrozenBrush(EsproBlue);

    public static readonly Brush NeutralRowBg = FrozenBrush(Color.FromArgb(0x0B, 0x0F, 0x17, 0x2A));
    public static readonly Brush TodayRowBg = FrozenBrush(Color.FromArgb(0x18, 0x1F, 0x8F, 0xF5));

    public static Brush FrozenBrush(Color c)
    {
        var b = new SolidColorBrush(c);
        b.Freeze();
        return b;
    }

    public static Brush Translucent(Color c, byte alpha = 34) =>
        FrozenBrush(Color.FromArgb(alpha, c.R, c.G, c.B));

    public static Color BadgeColor(AttendanceDay day, SchedulePolicy policy, DayScheduleMode mode, DateTimeOffset now) =>
        day.Status.Kind switch
        {
            AttendanceStatusKind.Present or AttendanceStatusKind.InProgress =>
                day.MeetsTarget(policy, mode, now) ? MetGreen : ActiveAmber,
            AttendanceStatusKind.Absent => DeficitRed,
            AttendanceStatusKind.Partial =>
                day.MeetsTarget(policy, mode, now) ? MetGreen : DeficitRed,
            AttendanceStatusKind.Sunday or AttendanceStatusKind.Holiday => OffDayIndigo,
            _ => MutedSlate
        };
}

public sealed record DayRowItem(
    AttendanceDay SourceDay,
    string DateString,
    string ShortDate,
    string FullDate,
    string PunchWindowText,
    string RequiredText,
    string WorkedText,
    string BalanceText,
    string StatusLabel,
    Brush StatusBrush,
    Brush StatusBgBrush,
    Brush BalanceBrush,
    bool CanSelectMode,
    bool IsSaturday,
    DayScheduleMode CurrentMode,
    string ModeChipText,
    bool IsFullDaySaturday,
    string SatDefaultMenuLabel,
    string SatFullDayMenuLabel);

public sealed record DailyHoursBarItem(
    string ShortDate,
    double Hours,
    string HoursLabel,
    double TargetHours,
    Brush BarBrush);

public sealed record InOutSpanItem(
    string ShortDate,
    double StartHour,
    double EndHour,
    string TooltipText,
    Brush BarBrush);

public sealed record DeltaBarItem(
    string ShortDate,
    double DeltaHours,
    string TooltipText,
    Brush BarBrush);

public sealed record PayPeriodDayRowItem(
    string DateString,
    DateTimeOffset Date,
    string ShortDate,
    string SubBadgeText,
    Brush SubBadgeBrush,
    Brush SubBadgeBgBrush,
    bool IsToday,
    Brush RowBgBrush,
    string StatusLabel,
    Brush StatusBrush,
    Brush StatusBgBrush,
    string PunchText,
    bool CanManageActions,
    bool IsFutureOrToday,
    bool IsSaturday,
    bool CanPlanHalfLeave,
    bool CanToggleHalfDayCredit,
    string HalfDayCreditLabel,
    bool IsFullDaySaturday,
    string FullDaySaturdayToggleLabel,
    bool IsThirdSaturday,
    string ThirdSatToggleLabel,
    bool CanToggleHoliday,
    string HolidayToggleLabel,
    bool CanAddCustomHoliday);

public sealed record HolidayRowItem(
    string DateString,
    string Name,
    string KindLabel,
    bool IsGuaranteed,
    bool IsCustom,
    bool IsEnabled,
    Brush KindBrush);
