using System.Globalization;
using System.Text;
using KPAttendance.Core.Models;

namespace KPAttendance.Core.Formatting;

public static class CsvExporter
{
    public static string ExportMonth(
        IEnumerable<AttendanceDay> days,
        SchedulePolicy policy,
        Func<AttendanceDay, DayScheduleMode> modeLookup,
        DateTimeOffset now)
    {
        var sb = new StringBuilder();
        sb.AppendLine("Date,Day,In Time,Out Time,Total Hours,Target Hours,Status");

        foreach (var day in days)
        {
            var weekday = IstTime.ToIst(day.Date).ToString("ddd", CultureInfo.InvariantCulture);
            var dayMode = modeLookup(day);
            var target = policy.TargetSeconds(day.Date, dayMode);
            var workedStr = day.InDate is not null
                ? TimeFormatting.Hms(day.WorkedDurationSeconds(now, policy, dayMode))
                : string.Empty;
            var targetStr = target > 0 ? TimeFormatting.HoursMinutes(target) : "0m";

            string[] fields =
            [
                day.DateString,
                weekday,
                day.InTimeText,
                day.OutTimeText,
                workedStr,
                targetStr,
                day.Status.Label
            ];

            sb.AppendLine(string.Join(',', fields.Select(EscapeField)));
        }

        return sb.ToString();
    }

    private static string EscapeField(string value) =>
        $"\"{value.Replace("\"", "\"\"", StringComparison.Ordinal)}\"";
}
