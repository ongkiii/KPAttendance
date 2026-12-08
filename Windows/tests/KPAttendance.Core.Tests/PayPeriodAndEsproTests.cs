using KPAttendance.Core.Formatting;
using KPAttendance.Core.Models;
using KPAttendance.Core.Network;
using KPAttendance.Core.PayPeriod;
using Xunit;

namespace KPAttendance.Core.Tests;

public sealed class PayPeriodAndEsproTests
{
    [Fact]
    public void PayPeriod28thTo27th_ExcludesSundaysGazettedHolidaysAndThirdSaturdays()
    {
        var dec6 = IstTime.MakeIst(2026, 12, 6, 10, 0, 0);
        var current = PayPeriodIdentifier.Current(dec6);
        Assert.Equal(new PayPeriodIdentifier(2026, 12), current);

        var nov28 = IstTime.MakeIst(2026, 11, 28, 10, 0, 0);
        Assert.Equal(new PayPeriodIdentifier(2026, 12), PayPeriodIdentifier.Current(nov28));

        var nov27 = IstTime.MakeIst(2026, 11, 27, 10, 0, 0);
        Assert.Equal(new PayPeriodIdentifier(2026, 11), PayPeriodIdentifier.Current(nov27));

        var holidays = HolidayCatalog.DefaultEntries().ToDictionary(e => e.DateString, StringComparer.Ordinal);
        (string Str, DateTimeOffset Date)[] worked =
        [
            ("28-11-2026", IstTime.MakeIst(2026, 11, 28)),
            ("30-11-2026", IstTime.MakeIst(2026, 11, 30)),
            ("01-12-2026", IstTime.MakeIst(2026, 12, 1)),
            ("02-12-2026", IstTime.MakeIst(2026, 12, 2)),
            ("03-12-2026", IstTime.MakeIst(2026, 12, 3)),
            ("04-12-2026", IstTime.MakeIst(2026, 12, 4)),
            ("05-12-2026", IstTime.MakeIst(2026, 12, 5))
        ];

        var records = new Dictionary<string, AttendanceDay>(StringComparer.Ordinal);
        foreach (var (str, d) in worked)
        {
            records[str] = new AttendanceDay(
                str, d, "09:00:00", "17:00:00", "08:00:00", "Present",
                d.AddHours(9), d.AddHours(17), 8 * 3600, null, AttendanceStatus.Present);
        }

        var eval = PayPeriodCalculator.Evaluate(
            current,
            records,
            holidays,
            new Dictionary<string, PlannedDayOverride>(),
            referenceNow: dec6);

        Assert.True(Math.Abs(eval.EarnedSoFarWeight - 6.0) < 0.001);
        Assert.True(Math.Abs(eval.ElapsedScheduledWeight - 6.0) < 0.001);
        Assert.True(Math.Abs(eval.TotalScheduledWeight - 21.0) < 0.001);
        Assert.Equal(5, eval.ExcludedSundays);
        Assert.Equal(1, eval.ExcludedHolidays);
        Assert.Equal(1, eval.ExcludedThirdSaturdays);
        Assert.True(Math.Abs(eval.RemainingLeaveBudgetWeight - 3.15) < 0.001);
        Assert.Equal(3, eval.MaxRemainingFullWeekdays);
        Assert.Equal(6, eval.MaxRemainingHalfDays);

        // Enabling Winter Break Dec 23, Dec 24, Dec 26 removes 2.5 work days -> 18.5
        holidays["23-12-2026"] = holidays["23-12-2026"] with { IsEnabled = true };
        holidays["24-12-2026"] = holidays["24-12-2026"] with { IsEnabled = true };
        holidays["26-12-2026"] = holidays["26-12-2026"] with { IsEnabled = true };

        var evalBreak = PayPeriodCalculator.Evaluate(
            current,
            records,
            holidays,
            new Dictionary<string, PlannedDayOverride>(),
            referenceNow: dec6);

        Assert.True(Math.Abs(evalBreak.TotalScheduledWeight - 18.5) < 0.001);
        Assert.Equal(4, evalBreak.ExcludedHolidays);

        // 3rd Saturday worked on server counts as 0.5
        var novPeriod = new PayPeriodIdentifier(2026, 11);
        var nov21 = IstTime.MakeIst(2026, 11, 21);
        var novRecords = new Dictionary<string, AttendanceDay>
        {
            ["21-11-2026"] = new AttendanceDay(
                "21-11-2026", nov21, "07:19:00", "15:51:00", "08:06:00", "Present",
                nov21.AddHours(7).AddMinutes(19), nov21.AddHours(15).AddMinutes(51), 8 * 3600 + 6 * 60, null, AttendanceStatus.Present)
        };

        var novEval = PayPeriodCalculator.Evaluate(
            novPeriod,
            novRecords,
            holidays,
            new Dictionary<string, PlannedDayOverride>(),
            referenceNow: dec6);

        Assert.Equal(0, novEval.ExcludedThirdSaturdays);
        Assert.True(Math.Abs(novEval.EarnedSoFarWeight - 0.5) < 0.001);
    }

    [Fact]
    public void EsproAttendanceParser_ParsesActiveCompletedAbsentHolidayAndSunday()
    {
        var now = IstTime.MakeIst(2026, 12, 7, 13, 30, 0);
        const string json = """
            [
              {
                "attendanceDate": "07-Dec-2026",
                "inTime": "08:50:00",
                "outTime": "-",
                "totalHours": "-",
                "statusName": "Present"
              },
              {
                "attendanceDate": "06-Dec-2026",
                "inTime": "11:28:00",
                "outTime": "17:15:00",
                "totalHours": "05:47:00",
                "statusName": "Sunday"
              },
              {
                "attendanceDate": "05-Dec-2026",
                "inTime": "08:21:00",
                "outTime": "12:46:00",
                "totalHours": "04:01:00",
                "statusName": "Present"
              },
              {
                "attendanceDate": "04-Nov-2026",
                "inTime": null,
                "outTime": "15:57:00",
                "totalHours": "00:00:00",
                "statusName": "Absent"
              },
              {
                "attendanceDate": "01-Nov-2026",
                "inTime": null,
                "outTime": null,
                "totalHours": null,
                "statusName": "Holiday"
              }
            ]
            """;

        var days = EsproAttendanceParser.ParseAttendanceRows(json, now);
        Assert.Equal(5, days.Count);

        var dec7 = days.First(d => d.DateString == "07-12-2026");
        Assert.Equal(AttendanceStatusKind.InProgress, dec7.Status.Kind);
        Assert.NotNull(dec7.InDate);
        Assert.Null(dec7.OutDate);
        Assert.Null(dec7.ReportedDurationSeconds);

        var dec6 = days.First(d => d.DateString == "06-12-2026");
        Assert.Equal(AttendanceStatusKind.Sunday, dec6.Status.Kind);
        Assert.Equal(5 * 3600 + 47 * 60, dec6.ReportedDurationSeconds);

        var dec5 = days.First(d => d.DateString == "05-12-2026");
        Assert.Equal(AttendanceStatusKind.Present, dec5.Status.Kind);
        Assert.Equal(4 * 3600 + 60, dec5.ReportedDurationSeconds);

        var nov4 = days.First(d => d.DateString == "04-11-2026");
        Assert.Equal(AttendanceStatusKind.Absent, nov4.Status.Kind);
        Assert.Null(nov4.InDate);
        Assert.NotNull(nov4.OutDate);

        var nov1 = days.First(d => d.DateString == "01-11-2026");
        Assert.Equal(AttendanceStatusKind.Holiday, nov1.Status.Kind);
    }

    [Fact]
    public void EsproRefreshTokenParsing_AndExpiredFlag()
    {
        var topLevel = EsproAttendanceParser.ParseRefreshTokenResponse("""{"token":"jwt.header.sig"}""");
        Assert.Equal("jwt.header.sig", topLevel.Token);
        Assert.Null(topLevel.RefreshToken);

        var nested = EsproAttendanceParser.ParseRefreshTokenResponse("""{"data":{"token":"jwt2","refreshToken":"rt2"}}""");
        Assert.Equal("jwt2", nested.Token);
        Assert.Equal("rt2", nested.RefreshToken);

        var ex = Assert.Throws<EsproException>(() =>
            EsproAttendanceParser.ParseRefreshTokenResponse("""{"success":false,"message":"Session expired"}"""));
        Assert.Equal(EsproErrorKind.SessionExpired, ex.Kind);
    }
}
