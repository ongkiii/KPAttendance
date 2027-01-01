using System.Net;
using System.Text;
using KPAttendance.Core.Formatting;
using KPAttendance.Core.Models;
using KPAttendance.Core.Network;
using KPAttendance.Core.PayPeriod;
using KPAttendance.Core.Storage;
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

        // Converting a Saturday (e.g. 3rd Saturday Dec 19) to Full Day weights it as 1.0 / 1.0 in Pay Period.
        var dec19 = IstTime.MakeIst(2026, 12, 19);
        var decRecords = new Dictionary<string, AttendanceDay>(records)
        {
            ["19-12-2026"] = new AttendanceDay(
                "19-12-2026",
                dec19,
                "09:09:00",
                "17:11:00",
                "08:02:00",
                "Present",
                dec19.AddHours(9).AddMinutes(9),
                dec19.AddHours(17).AddMinutes(11),
                8 * 3600 + 120,
                null,
                AttendanceStatus.Present)
        };
        var satDefault = PayPeriodCalculator.Evaluate(current, decRecords, holidays, new Dictionary<string, PlannedDayOverride>(), referenceNow: dec19);
        var satFull = PayPeriodCalculator.Evaluate(
            current,
            decRecords,
            holidays,
            new Dictionary<string, PlannedDayOverride>(),
            referenceNow: dec19,
            fullDaySaturdayDates: new HashSet<string> { "19-12-2026" });

        var rowDef = satDefault.Days.First(d => d.DateString == "19-12-2026");
        var rowFull = satFull.Days.First(d => d.DateString == "19-12-2026");
        Assert.False(rowDef.IsFullDaySaturday);
        Assert.Equal(0.5, rowDef.ScheduledWeight);
        Assert.True(rowFull.IsFullDaySaturday);
        Assert.Equal(1.0, rowFull.ScheduledWeight);
        Assert.Equal(1.0, rowFull.EarnedSoFarWeight);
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

    private sealed class StubMessageHandler(
        Func<HttpRequestMessage, HttpResponseMessage> responder
    ) : HttpMessageHandler
    {
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancellationToken)
            => Task.FromResult(responder(request));
    }

    [Fact]
    public async Task EsproRefreshAccessToken_AttachesHeadersAndRecoversFromTransient502()
    {
        var attempts = 0;
        string? auth = null;
        string? jwtId = null;
        string? campus = null;
        string? jwtType = null;

        using var handler = new StubMessageHandler(req =>
        {
            attempts++;
            auth = req.Headers.TryGetValues("Authorization", out var a) ? a.FirstOrDefault() : null;
            jwtId = req.Headers.TryGetValues("x_jwt_id", out var j) ? j.FirstOrDefault() : null;
            campus = req.Headers.TryGetValues("__campus_ids", out var c) ? c.FirstOrDefault() : null;
            jwtType = req.Headers.TryGetValues("x_jwt_type", out var t) ? t.FirstOrDefault() : null;

            var status = attempts < 3 ? HttpStatusCode.BadGateway : HttpStatusCode.OK;
            var json = status == HttpStatusCode.OK
                ? """{"token":"fresh.jwt.token","refreshToken":"fresh.rt"}"""
                : "Bad Gateway";
            return new HttpResponseMessage(status)
            {
                Content = new StringContent(json, Encoding.UTF8, "application/json")
            };
        });

        using var client = new EsproClient(handler, [TimeSpan.FromMilliseconds(1), TimeSpan.FromMilliseconds(1)]);
        var updated = await client.RefreshAccessTokenAsync(new EsproSession("old.jwt", "old.rt", "2,3"));

        Assert.Equal(3, attempts);
        Assert.Equal("Bearer old.jwt", auth);
        Assert.Equal("1", jwtId);
        Assert.Equal("2,3", campus);
        Assert.Equal("EMP", jwtType);
        Assert.Equal("fresh.jwt.token", updated.Token);
        Assert.Equal("fresh.rt", updated.RefreshToken);
    }

    [Fact]
    public async Task EsproRefreshAccessToken_MapsHttp400ToSessionExpired()
    {
        using var handler = new StubMessageHandler(_ => new HttpResponseMessage(HttpStatusCode.BadRequest)
        {
            Content = new StringContent("""{"errorCode":0,"errorMsg":"Sorry, something went wrong..","success":false}""", Encoding.UTF8, "application/json")
        });

        using var client = new EsproClient(handler, []);
        var ex = await Assert.ThrowsAsync<EsproException>(() =>
            client.RefreshAccessTokenAsync(new EsproSession("old.jwt", "expired.rt")));
        Assert.Equal(EsproErrorKind.SessionExpired, ex.Kind);
    }

    [Fact]
    public async Task EsproRefreshAccessToken_Persistent502PreservesSession()
    {
        var attempts = 0;
        using var handler = new StubMessageHandler(_ =>
        {
            attempts++;
            return new HttpResponseMessage(HttpStatusCode.BadGateway)
            {
                Content = new StringContent("Bad Gateway", Encoding.UTF8, "text/plain")
            };
        });

        using var client = new EsproClient(handler, [TimeSpan.FromMilliseconds(1), TimeSpan.FromMilliseconds(1)]);
        var ex = await Assert.ThrowsAsync<EsproException>(() =>
            client.RefreshAccessTokenAsync(new EsproSession("old.jwt", "valid.rt")));
        Assert.Equal(3, attempts);
        Assert.Equal(EsproErrorKind.UnexpectedResponse, ex.Kind);
        Assert.Contains("HTTP 502", ex.Message, StringComparison.Ordinal);
        Assert.Contains("temporarily unavailable", ex.Message, StringComparison.Ordinal);
    }

    [Fact]
    public void SaturdayConvertedToFullDay_Requires7hAndUpdatesTargetOut()
    {
        var policy = SchedulePolicy.Default;
        var dec19 = IstTime.MakeIst(2026, 12, 19, 0, 0, 0);
        var inTime = IstTime.MakeIst(2026, 12, 19, 9, 10, 0);
        var checkTime = IstTime.MakeIst(2026, 12, 19, 15, 30, 0);

        Assert.True(policy.IsSaturday(dec19));
        Assert.Equal(4 * 3600, policy.TargetSeconds(dec19, DayScheduleMode.Standard));
        Assert.Equal(7 * 3600, policy.TargetSeconds(dec19, DayScheduleMode.FullDay));
        Assert.Equal([DayScheduleMode.Standard, DayScheduleMode.FullDay], policy.AvailableModes(dec19));
        Assert.Equal(DayScheduleMode.FullDay, policy.ResolvedMode(DayScheduleMode.FullDay, dec19));
        Assert.Equal(DayScheduleMode.Standard, policy.ResolvedMode(DayScheduleMode.ForenoonHalfDay, dec19));

        var satDay = new AttendanceDay(
            "19-12-2026",
            dec19,
            "09:10:00",
            "-",
            "",
            "-",
            inTime,
            null,
            null,
            null,
            AttendanceStatus.InProgress);

        Assert.True(satDay.MeetsTarget(policy, DayScheduleMode.Standard, checkTime));
        Assert.False(satDay.MeetsTarget(policy, DayScheduleMode.FullDay, checkTime));
        Assert.Equal(IstTime.MakeIst(2026, 12, 19, 16, 10, 0), satDay.TargetPunchOutDate(policy, DayScheduleMode.FullDay));
        Assert.Equal(-(40 * 60), satDay.DeltaSeconds(policy, DayScheduleMode.FullDay, checkTime));
    }

    [Fact]
    public void ConfigurableCycleRange_SupportsBangalore21To20_AndCalendarMonth()
    {
        Assert.Equal(28, PayPeriodIdentifier.DefaultCycleStartDay);
        Assert.Equal("28th → 27th", new PayPeriodIdentifier(2026, 12).CycleRangeDisplay);

        // Bangalore (BGR) 21st -> 20th cycle
        var dec20 = IstTime.MakeIst(2026, 12, 20, 18, 0, 0);
        var bgrDec = PayPeriodIdentifier.Current(dec20, cycleStartDay: 21);
        Assert.Equal(new PayPeriodIdentifier(2026, 12, 21), bgrDec);
        Assert.Equal((2026, 11), bgrDec.StartYearMonth);
        Assert.Equal(IstTime.MakeIst(2026, 11, 21), bgrDec.StartDate);
        Assert.Equal(IstTime.MakeIst(2026, 12, 20), bgrDec.EndDate);
        Assert.Equal("21 Nov – 20 Dec 2026", bgrDec.DisplayTitle);
        Assert.Equal("21st → 20th", bgrDec.CycleRangeDisplay);

        var dec21 = IstTime.MakeIst(2026, 12, 21, 9, 0, 0);
        var bgrJan = PayPeriodIdentifier.Current(dec21, cycleStartDay: 21);
        Assert.Equal(new PayPeriodIdentifier(2027, 1, 21), bgrJan);
        Assert.Equal((2026, 12), bgrJan.StartYearMonth);
        Assert.Equal(bgrDec, bgrJan.Stepped(-1));

        var eval = PayPeriodCalculator.Evaluate(
            bgrDec,
            new Dictionary<string, AttendanceDay>(),
            new Dictionary<string, HolidayEntry>(),
            new Dictionary<string, PlannedDayOverride>(),
            referenceNow: dec20);
        Assert.Equal(30, eval.Days.Count);
        Assert.Equal("21-11-2026", eval.Days[0].DateString);
        Assert.Equal("20-12-2026", eval.Days[^1].DateString);

        // Calendar month (1st -> Month End)
        var febNonLeap = new PayPeriodIdentifier(2026, 2, 1);
        Assert.Equal((2026, 2), febNonLeap.StartYearMonth);
        Assert.Equal(28, febNonLeap.EndDate.Day);
        Assert.Equal("1st → Month End", febNonLeap.CycleRangeDisplay);

        var febLeap = new PayPeriodIdentifier(2024, 2, 1);
        Assert.Equal(29, febLeap.EndDate.Day);

        // Clamp and legacy PayPeriodConfigData fallback
        Assert.Equal(1, PayPeriodIdentifier.SanitizeStartDay(0));
        Assert.Equal(28, PayPeriodIdentifier.SanitizeStartDay(31));
        Assert.Equal(28, new PayPeriodConfigData().CycleStartDay);
    }

    [Fact]
    public void ThreeHalfDaysEqualOneFull_MatchesNcrDecScenario()
    {
        var period = new PayPeriodIdentifier(2026, 12, 28);
        var refNow = IstTime.MakeIst(2026, 12, 28, 10, 0, 0);
        var holidays = HolidayCatalog.DefaultEntries().ToDictionary(h => h.DateString, StringComparer.Ordinal);
        foreach (var d in new[] { "23-12-2026", "24-12-2026", "26-12-2026" })
        {
            if (holidays.TryGetValue(d, out var h)) holidays[d] = h with { IsEnabled = true };
        }
        holidays["14-12-2026"] = new HolidayEntry("14-12-2026", "Portal Holiday", HolidayKind.Custom, true);

        var records = new Dictionary<string, AttendanceDay>();
        var cursor = period.StartDate;
        while (cursor <= period.EndDate)
        {
            var ds = TimeFormatting.DdMmYyyy(cursor);
            if (ds is "14-12-2026" or "23-12-2026" or "24-12-2026" or "25-12-2026" or "26-12-2026")
            {
                var hIst = IstTime.ToIst(cursor);
                var hNext = IstTime.MakeIst(hIst.Year, hIst.Month, hIst.Day).AddDays(1);
                var hNextIst = IstTime.ToIst(hNext);
                cursor = IstTime.MakeIst(hNextIst.Year, hNextIst.Month, hNextIst.Day);
                continue;
            }
            var isAbsent = ds is "01-12-2026" or "02-12-2026" or "05-12-2026";
            records[ds] = new AttendanceDay(
                ds, cursor,
                isAbsent ? "Absent" : "09:00:00",
                isAbsent ? "Absent" : "16:30:00",
                isAbsent ? "" : "07:30:00",
                isAbsent ? "Absent" : "Present",
                null, null,
                isAbsent ? null : 7.5 * 3600,
                null,
                isAbsent ? AttendanceStatus.Absent : AttendanceStatus.Present);
            var ist = IstTime.ToIst(cursor);
            var next = IstTime.MakeIst(ist.Year, ist.Month, ist.Day).AddDays(1);
            var nextIst = IstTime.ToIst(next);
            cursor = IstTime.MakeIst(nextIst.Year, nextIst.Month, nextIst.Day);
        }

        var standardEval = PayPeriodCalculator.Evaluate(
            period, records, holidays, new Dictionary<string, PlannedDayOverride>(),
            halfDayDates: new HashSet<string> { "03-12-2026" },
            targetPercentage: 0.85,
            referenceNow: refNow,
            fullDaySaturdayDates: new HashSet<string> { "19-12-2026" },
            threeHalfDaysEqualOneFull: false);
        Assert.Equal(18.5, standardEval.TotalScheduledWeight, 6);
        Assert.Equal(3.0, standardEval.AbsenceUsedSoFarWeight, 6);
        Assert.False(standardEval.IsProjectedSafe);

        var threeHalfEval = PayPeriodCalculator.Evaluate(
            period, records, holidays, new Dictionary<string, PlannedDayOverride>(),
            halfDayDates: new HashSet<string> { "03-12-2026" },
            targetPercentage: 0.85,
            referenceNow: refNow,
            fullDaySaturdayDates: new HashSet<string> { "19-12-2026" },
            threeHalfDaysEqualOneFull: true);
        Assert.Equal(18.5, threeHalfEval.TotalScheduledWeight, 6);
        Assert.Equal(2.0 + (2.0 / 3.0), threeHalfEval.AbsenceUsedSoFarWeight, 6);
        Assert.True(threeHalfEval.IsProjectedSafe);
        Assert.Equal(1.0 / 3.0, threeHalfEval.HalfDayLeaveUnitWeight, 6);
    }
}
