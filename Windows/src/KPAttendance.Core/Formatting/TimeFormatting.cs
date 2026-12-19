using System.Globalization;

namespace KPAttendance.Core.Formatting;

public static class TimeFormatting
{
    /// <summary>Formats seconds as HH:mm:ss, e.g. 03:17:56.</summary>
    public static string Hms(double seconds)
    {
        var total = Math.Max(0, (int)Math.Floor(seconds));
        var h = total / 3600;
        var m = (total % 3600) / 60;
        var s = total % 60;
        return $"{h:00}:{m:00}:{s:00}";
    }

    /// <summary>Formats seconds as HH:mm, e.g. 07:20.</summary>
    public static string HmColon(double seconds)
    {
        var total = Math.Max(0, (int)Math.Round(seconds, MidpointRounding.AwayFromZero));
        var h = total / 3600;
        var m = (total % 3600) / 60;
        return $"{h:00}:{m:00}";
    }

    /// <summary>Formats seconds as 7h 20m or 45m.</summary>
    public static string HoursMinutes(double seconds)
    {
        var totalMinutes = Math.Max(0, (int)Math.Round(seconds / 60.0, MidpointRounding.AwayFromZero));
        var h = totalMinutes / 60;
        var m = totalMinutes % 60;
        return h == 0 ? $"{m}m" : $"{h}h {m:00}m";
    }

    /// <summary>Formats seconds compactly as 4h, 7h, or 4h 30m.</summary>
    public static string CompactHoursMinutes(double seconds)
    {
        var totalMinutes = Math.Max(0, (int)Math.Round(seconds / 60.0, MidpointRounding.AwayFromZero));
        var h = totalMinutes / 60;
        var m = totalMinutes % 60;
        if (h == 0) return $"{m}m";
        return m == 0 ? $"{h}h" : $"{h}h {m}m";
    }

    /// <summary>Formats signed balance seconds as +1h 24m or -0h 35m.</summary>
    public static string SignedHoursMinutes(double seconds)
    {
        var sign = seconds >= 0 ? "+" : "-";
        var absMinutes = (int)Math.Round(Math.Abs(seconds) / 60.0, MidpointRounding.AwayFromZero);
        var h = absMinutes / 60;
        var m = absMinutes % 60;
        return $"{sign}{h}h {m:00}m";
    }

    public static string TimeOfDay12h(DateTimeOffset instant) =>
        IstTime.ToIst(instant).ToString("h:mm tt", CultureInfo.InvariantCulture);

    public static string TimeOfDay24h(DateTimeOffset instant) =>
        IstTime.ToIst(instant).ToString("HH:mm:ss", CultureInfo.InvariantCulture);

    public static string ShortDate(DateTimeOffset instant) =>
        IstTime.ToIst(instant).ToString("ddd, d MMM", CultureInfo.InvariantCulture);

    public static string FullDate(DateTimeOffset instant) =>
        IstTime.ToIst(instant).ToString("dddd, d MMM yyyy", CultureInfo.InvariantCulture);

    public static string DdMmYyyy(DateTimeOffset instant) =>
        IstTime.ToIst(instant).ToString("dd-MM-yyyy", CultureInfo.InvariantCulture);

    public static double? ParseHmsDuration(string? raw)
    {
        if (string.IsNullOrWhiteSpace(raw)) return null;
        var parts = raw.Trim().Split(':');
        if (parts.Length is not (2 or 3)) return null;

        if (!int.TryParse(parts[0], NumberStyles.Integer, CultureInfo.InvariantCulture, out var h)) return null;
        if (!int.TryParse(parts[1], NumberStyles.Integer, CultureInfo.InvariantCulture, out var m)) return null;
        var s = 0;
        if (parts.Length == 3 && !int.TryParse(parts[2], NumberStyles.Integer, CultureInfo.InvariantCulture, out s))
        {
            return null;
        }

        if (h < 0 || m is < 0 or >= 60 || s is < 0 or >= 60) return null;
        return h * 3600.0 + m * 60.0 + s;
    }

    public static string FormatMinutes12h(int minutes)
    {
        var clamped = ((minutes % 1440) + 1440) % 1440;
        var h24 = clamped / 60;
        var m = clamped % 60;
        var suffix = h24 >= 12 ? "PM" : "AM";
        var h12 = h24 % 12 == 0 ? 12 : h24 % 12;
        return $"{h12}:{m:00} {suffix}";
    }

    public static bool TryParseTimeMinutes(string? raw, out int minutesFromMidnight)
    {
        minutesFromMidnight = 0;
        if (string.IsNullOrWhiteSpace(raw)) return false;

        string[] formats = ["h:mm tt", "hh:mm tt", "h:mmtt", "H:mm", "HH:mm"];
        if (!DateTime.TryParseExact(
                raw.Trim(),
                formats,
                CultureInfo.InvariantCulture,
                DateTimeStyles.AllowWhiteSpaces,
                out var parsed))
        {
            return false;
        }

        minutesFromMidnight = parsed.Hour * 60 + parsed.Minute;
        return true;
    }
}
