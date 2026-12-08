using System.Text.Json.Serialization;
using KPAttendance.Core.Formatting;

namespace KPAttendance.Core.Models;

public enum HolidayKind
{
    Gazetted,
    CampusOrRestricted,
    Custom
}

public static class HolidayKindExtensions
{
    public static string Label(this HolidayKind kind) => kind switch
    {
        HolidayKind.Gazetted => "Gazetted",
        HolidayKind.CampusOrRestricted => "Campus / Restricted",
        HolidayKind.Custom => "Custom",
        _ => "Custom"
    };

    public static bool IsGuaranteed(this HolidayKind kind) => kind == HolidayKind.Gazetted;
}

public sealed record HolidayEntry(
    string DateString,
    string Name,
    HolidayKind Kind,
    bool IsEnabled)
{
    [JsonIgnore]
    public string Id => DateString;
}

public static class HolidayCatalog
{
    public static readonly IReadOnlySet<string> OfficialWorkingThirdSaturdays = new HashSet<string>
    {
        "20-03-2027"
    };

    public static List<HolidayEntry> DefaultEntries()
    {
        var entries = new List<HolidayEntry>();

        (string Date, string Name)[] public2026 =
        [
            ("03-01-2026", "Hazrat Ali Jayanti"),
            ("26-01-2026", "Republic Day"),
            ("15-02-2026", "Maha Shivaratri"),
            ("02-03-2026", "Holika Dahan"),
            ("04-03-2026", "Holi"),
            ("21-03-2026", "Id-ul-Fitr"),
            ("26-03-2026", "Ram Navami"),
            ("31-03-2026", "Mahavir Jayanti"),
            ("03-04-2026", "Good Friday"),
            ("14-04-2026", "Dr. B.R. Ambedkar Jayanti"),
            ("01-05-2026", "Buddha Purnima"),
            ("27-05-2026", "Bakrid / Eid-Ul-Zuha"),
            ("26-06-2026", "Muharram"),
            ("15-08-2026", "Independence Day"),
            ("26-08-2026", "Eid-E-Milad / Barawafat"),
            ("28-08-2026", "Raksha Bandhan"),
            ("04-09-2026", "Janmashtami"),
            ("02-10-2026", "Mahatma Gandhi Jayanti"),
            ("19-10-2026", "Dusshera (Maha Ashtami)"),
            ("20-10-2026", "Dusshera (Maha Navami) / Vijayadashami"),
            ("08-11-2026", "Deepawali"),
            ("09-11-2026", "Govardhan Puja"),
            ("11-11-2026", "Bhai Dooj / Chitragupt Jayanti"),
            ("24-11-2026", "Guru Nanak Jayanti / Kartik Purnima"),
            ("25-12-2026", "Christmas Day")
        ];

        foreach (var (date, name) in public2026)
        {
            entries.Add(new HolidayEntry(date, name, HolidayKind.Gazetted, true));
        }

        (string Date, string Name)[] public2027 =
        [
            ("14-01-2027", "Makar Sankranti (UP)"),
            ("26-01-2027", "Republic Day"),
            ("20-02-2027", "Sant Ravidas Jayanti (UP)"),
            ("06-03-2027", "Maha Shivratri"),
            ("10-03-2027", "Id-ul-Fitr"),
            ("22-03-2027", "Holi"),
            ("26-03-2027", "Good Friday"),
            ("14-04-2027", "Dr. B.R. Ambedkar Jayanti"),
            ("15-04-2027", "Ram Navami"),
            ("19-04-2027", "Mahavir Jayanti"),
            ("27-04-2027", "Buddha Purnima"),
            ("17-05-2027", "Bakrid / Eid-Ul-Zuha"),
            ("15-06-2027", "Muharram (UP)"),
            ("15-08-2027", "Independence Day"),
            ("17-08-2027", "Raksha Bandhan"),
            ("02-10-2027", "Mahatma Gandhi Jayanti"),
            ("25-12-2027", "Christmas Day")
        ];

        foreach (var (date, name) in public2027)
        {
            entries.Add(new HolidayEntry(date, name, HolidayKind.Gazetted, true));
        }

        (string Date, string Name)[] campusAndRestricted =
        [
            ("23-12-2026", "Winter Break / Chaudhary Charan Singh Jayanti"),
            ("24-12-2026", "Winter Break / Christmas Eve"),
            ("26-12-2026", "Christmas Vacation / Winter Break"),
            ("28-12-2026", "Christmas Vacation / Winter Break"),
            ("29-12-2026", "Christmas Vacation / Winter Break"),
            ("30-12-2026", "Christmas Vacation / Winter Break"),
            ("31-12-2026", "Christmas Vacation / Winter Break"),
            ("01-01-2027", "Christmas Vacation / New Year's Day"),
            ("02-01-2027", "Christmas Vacation / Winter Break"),
            ("16-11-2026", "Virangana Uda Devi Shahid Diwas (Restricted)"),
            ("16-12-2026", "Hazrat Khawaja Moinuddin Chishti Urs (Restricted)"),
            ("27-03-2027", "Campus Holiday (Academic Calendar)"),
            ("24-05-2027", "Faculty Vacation (May 24 - Jun 13)"),
            ("25-05-2027", "Faculty Vacation"),
            ("26-05-2027", "Faculty Vacation"),
            ("27-05-2027", "Faculty Vacation")
        ];

        var existing = entries.Select(e => e.DateString).ToHashSet(StringComparer.Ordinal);
        foreach (var (date, name) in campusAndRestricted)
        {
            if (existing.Add(date))
            {
                entries.Add(new HolidayEntry(date, name, HolidayKind.CampusOrRestricted, false));
            }
        }

        entries.Sort((a, b) =>
        {
            var da = IstTime.TryParseDateDdMmYyyy(a.DateString, out var parsedA) ? parsedA : DateTimeOffset.MaxValue;
            var db = IstTime.TryParseDateDdMmYyyy(b.DateString, out var parsedB) ? parsedB : DateTimeOffset.MaxValue;
            return da.CompareTo(db);
        });

        return entries;
    }
}
