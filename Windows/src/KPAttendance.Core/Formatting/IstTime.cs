using System.Globalization;

namespace KPAttendance.Core.Formatting;

public static class IstTime
{
    public static readonly TimeSpan Offset = TimeSpan.FromMinutes(330);
    public static readonly TimeZoneInfo Zone = ResolveIstZone();

    private static TimeZoneInfo ResolveIstZone()
    {
        foreach (var id in new[] { "Asia/Kolkata", "India Standard Time" })
        {
            try
            {
                return TimeZoneInfo.FindSystemTimeZoneById(id);
            }
            catch (TimeZoneNotFoundException)
            {
            }
            catch (InvalidTimeZoneException)
            {
            }
        }

        return TimeZoneInfo.CreateCustomTimeZone(
            "IST",
            Offset,
            "India Standard Time",
            "IST");
    }

    public static DateTimeOffset Now => ToIst(DateTimeOffset.UtcNow);

    public static DateTimeOffset ToIst(DateTimeOffset instant) =>
        TimeZoneInfo.ConvertTime(instant, Zone);

    public static DateTimeOffset MakeIst(
        int year,
        int month,
        int day,
        int hour = 0,
        int minute = 0,
        int second = 0) =>
        new(year, month, day, hour, minute, second, Offset);

    public static DateTimeOffset StartOfDay(DateTimeOffset instant)
    {
        var ist = ToIst(instant);
        return new DateTimeOffset(ist.Year, ist.Month, ist.Day, 0, 0, 0, Offset);
    }

    public static bool IsSameIstDay(DateTimeOffset a, DateTimeOffset b)
    {
        var ia = ToIst(a);
        var ib = ToIst(b);
        return ia.Year == ib.Year && ia.Month == ib.Month && ia.Day == ib.Day;
    }

    public static DateTimeOffset FromUnixMilliseconds(long millis) =>
        ToIst(DateTimeOffset.FromUnixTimeMilliseconds(millis));

    public static bool TryParseDateDdMmYyyy(string? raw, out DateTimeOffset result)
    {
        result = default;
        if (string.IsNullOrWhiteSpace(raw)) return false;
        if (DateTime.TryParseExact(
                raw.Trim(),
                "dd-MM-yyyy",
                CultureInfo.InvariantCulture,
                DateTimeStyles.None,
                out var dt))
        {
            result = new DateTimeOffset(dt.Year, dt.Month, dt.Day, 0, 0, 0, Offset);
            return true;
        }
        return false;
    }

    public static bool TryParseAnyDate(string? raw, out DateTimeOffset result)
    {
        result = default;
        if (string.IsNullOrWhiteSpace(raw)) return false;
        string[] formats = ["dd-MMM-yyyy", "dd-MM-yyyy", "yyyy-MM-dd"];
        if (DateTime.TryParseExact(
                raw.Trim(),
                formats,
                CultureInfo.InvariantCulture,
                DateTimeStyles.None,
                out var dt))
        {
            result = new DateTimeOffset(dt.Year, dt.Month, dt.Day, 0, 0, 0, Offset);
            return true;
        }
        return false;
    }
}
