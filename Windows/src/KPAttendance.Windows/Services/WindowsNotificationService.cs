using System.IO;
using KPAttendance.Core.Formatting;
using KPAttendance.Core.Models;
using Microsoft.Toolkit.Uwp.Notifications;

namespace KPAttendance.Windows.Services;

public sealed class WindowsNotificationService
{
    private readonly Action<string, string>? _fallbackBalloon;

    public WindowsNotificationService(Action<string, string>? fallbackBalloon = null)
    {
        _fallbackBalloon = fallbackBalloon;
    }

    public bool NotifyTargetReachedIfNeeded(
        AttendanceDay today,
        SchedulePolicy policy,
        DayScheduleMode mode,
        DateTimeOffset now,
        ref string? lastNotifiedDate)
    {
        if (today.Status.Kind != AttendanceStatusKind.InProgress) return false;

        var target = policy.TargetSeconds(today.Date, mode);
        if (target <= 0) return false;

        var worked = today.WorkedDurationSeconds(now, policy, mode);
        if (worked < target) return false;

        if (string.Equals(lastNotifiedDate, today.DateString, StringComparison.Ordinal))
        {
            return false;
        }

        lastNotifiedDate = today.DateString;

        var targetFormatted = TimeFormatting.HoursMinutes(target);
        var effectiveIn = today.EffectiveCountingStartDate(policy, mode) ?? today.InDate;
        var inTime = effectiveIn is { } dt ? TimeFormatting.TimeOfDay12h(dt) : today.InTimeText;
        var targetOut = today.TargetPunchOutDate(policy, mode);
        var targetOutDisplay = targetOut is { } tOut ? $" (target {TimeFormatting.TimeOfDay12h(tOut)})" : $" (counting from {inTime})";

        const string title = "Minimum Hours Completed";
        var body = $"You've completed {targetFormatted} today{targetOutDisplay}. You're clear to punch out!";

        SendToastOrFallback(title, body);
        return true;
    }

    public void SendToastOrFallback(string title, string body)
    {
        try
        {
            var builder = new ToastContentBuilder()
                .AddText(title)
                .AddText(body);

            var iconPath = Path.Combine(AppContext.BaseDirectory, "Assets", "app-icon.png");
            if (File.Exists(iconPath))
            {
                builder.AddAppLogoOverride(new Uri(iconPath), ToastGenericAppLogoCrop.Default);
            }

            builder.Show();
        }
        catch
        {
            _fallbackBalloon?.Invoke(title, body);
        }
    }
}
