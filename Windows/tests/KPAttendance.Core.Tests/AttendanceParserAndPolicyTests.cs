using KPAttendance.Core.Formatting;
using KPAttendance.Core.Models;
using KPAttendance.Core.Network;
using Xunit;

namespace KPAttendance.Core.Tests;

public sealed class AttendanceParserAndPolicyTests
{
    [Fact]
    public void SchedulePolicy_WeekdaySaturdaySunday()
    {
        var policy = SchedulePolicy.Default;
        var friday = IstTime.MakeIst(2026, 12, 4);
        var saturday = IstTime.MakeIst(2026, 12, 5);
        var sunday = IstTime.MakeIst(2026, 12, 6);

        Assert.Equal(7 * 3600, policy.TargetSeconds(friday));
        Assert.Equal(4 * 3600, policy.TargetSeconds(saturday));
        Assert.Equal(0, policy.TargetSeconds(sunday));
        Assert.True(policy.IsSaturday(saturday));
        Assert.False(policy.IsSaturday(friday));
        Assert.True(policy.IsSunday(sunday));
    }

    [Fact]
    public void FormUrlEncoding_PreservesPlusAtAndSpacesCleanly()
    {
        var encoded = KnowledgeProClient.EncodeFormUrlEncoded(
        [
            ("userName", "jane.doe"),
            ("password", "TestPass@123+a b")
        ]);
        Assert.Equal("userName=jane.doe&password=TestPass%40123%2Ba+b", encoded);
    }

    [Fact]
    public void LoginAndExpiredSessionHtml_IsDetected()
    {
        const string expiredHtml = """
            <html><body>
            <form name="loginform" method="post" action="/KnowledgePro/LoginAction.do">
            <div id="errorMessage">Session has expired, please login again.</div>
            </form>
            </body></html>
            """;

        Assert.True(AttendanceHtmlParser.IsLoginPage(expiredHtml));
        var ex = Assert.Throws<AttendanceParseException>(() =>
            AttendanceHtmlParser.ParseAttendancePage(expiredHtml, 2026, 12));
        Assert.Equal(AttendanceParseErrorKind.SessionExpired, ex.Kind);
    }

    [Fact]
    public void ParseCurrentMonthHtml_WithActiveTodayRowAndSaturdayTarget()
    {
        var now = IstTime.MakeIst(2026, 12, 5, 12, 0, 0);
        const string html = """
            <html><body>
            <table width="100%"><tr><td>
            <table width="100%" cellspacing="1" cellpadding="2">
              <tbody><tr>
                <td class="row-odd"><div align="center">Employee Id</div></td>
                <td class="row-even">1000001</td>
                <td class="row-odd">Employee Name</td>
                <td class="row-even">DEMO FACULTY</td>
                <td class="row-odd">Employee Code</td>
                <td class="row-even"></td>
              </tr></tbody>
            </table>
            <input type="hidden" id="presentTime" value="1796452200000">
            <table width="100%" cellspacing="1" cellpadding="2">
              <tbody>
                <tr>
                  <td class="row-odd">Attendance Date</td>
                  <td class="row-odd">In Time</td>
                  <td class="row-odd">Out Time</td>
                  <td class="row-odd">Total Hours:</td>
                  <td class="row-odd">  Attendance Status:</td>
                </tr>
                <tr>
                  <input type="hidden" name="punchInTimeMilliSec" value="1796440500000" id="BalanceString_0">
                  <td class="row-even">05-12-2026</td>
                  <td class="row-even">08:21:00</td>
                  <td class="row-even">-</td>
                  <td class="row-even" style="color:red;" id="totalHours_0"></td>
                  <td class="row-even">-</td>
                </tr>
                <tr>
                  <input type="hidden" name="punchInTimeMilliSec" value="-" id="BalanceString_1">
                  <td class="row-white">04-12-2026</td>
                  <td class="row-white">09:49:00</td>
                  <td class="row-white">17:09:00</td>
                  <td class="row-white" id="totalHours_1">07:20:00</td>
                  <td class="row-white">Present</td>
                </tr>
                <tr>
                  <input type="hidden" name="punchInTimeMilliSec" value="-" id="BalanceString_0">
                  <td class="row-even">03-12-2026</td>
                  <td class="row-even">10:14:00</td>
                  <td class="row-even">17:26:00</td>
                  <td class="row-even" id="totalHours_0">07:12:00</td>
                  <td class="row-even">Present</td>
                </tr>
              </tbody>
            </table>
            </td></tr></table>
            </body></html>
            """;

        var snapshot = AttendanceHtmlParser.ParseAttendancePage(html, 2026, 12, now);
        Assert.Equal("1000001", snapshot.Profile.EmployeeId);
        Assert.Equal("DEMO FACULTY", snapshot.Profile.EmployeeName);
        Assert.Equal(1796452200000L, snapshot.ServerPresentTimeMillis);
        Assert.Equal(3, snapshot.Days.Count);

        var today = snapshot.Days[0];
        Assert.Equal("05-12-2026", today.DateString);
        Assert.Equal(AttendanceStatusKind.InProgress, today.Status.Kind);
        Assert.Equal(1796440500000L, today.PunchInMillis);
        Assert.True(Math.Abs(today.WorkedDurationSeconds(now) - (3 * 3600 + 15 * 60)) < 1);

        var ncrWinterPolicy = new SchedulePolicy(WinterTimingsEnabled: true);
        var expectedTargetOut = IstTime.MakeIst(2026, 12, 5, 12, 45, 0);
        Assert.Equal(expectedTargetOut, today.TargetPunchOutDate(ncrWinterPolicy));
        Assert.False(today.MeetsTarget(ncrWinterPolicy, DayScheduleMode.Standard, now));

        var friday = snapshot.Days[1];
        Assert.Equal(AttendanceStatusKind.Present, friday.Status.Kind);
        Assert.Equal(7 * 3600 + 20 * 60, friday.WorkedDurationSeconds(now));
        Assert.True(friday.MeetsTarget(ncrWinterPolicy, DayScheduleMode.Standard, now));
        Assert.True(Math.Abs((friday.DeltaSeconds(ncrWinterPolicy, DayScheduleMode.Standard, now) ?? 0) - 20 * 60) < 1);
    }

    [Fact]
    public void ParsePreviousMonthEdgeCasesAndHiddenInputs()
    {
        var now = IstTime.MakeIst(2026, 12, 5, 12, 0, 0);
        const string html = """
            <html><body>
            <form name="viewMyAttendanceForm" action="/KnowledgePro/empViewMyAttendance.do" method="post">
              <input type="hidden" name="formName" value="viewMyAttendanceForm">
              <input type="hidden" name="method" value="" id="method">
              <input type="hidden" id="tempyear" name="tempyear" value="2026">
            </form>
            <table width="100%">
              <tr>
                <td>Employee Id</td><td>1000001</td>
                <td>Employee Name</td><td>DEMO FACULTY</td>
                <td>Employee Code</td><td></td>
              </tr>
            </table>
            <table width="100%">
              <tbody>
                <tr>
                  <td class="row-odd">Attendance Date</td>
                  <td class="row-odd">In Time</td>
                  <td class="row-odd">Out Time</td>
                  <td class="row-odd">Total Hours:</td>
                  <td class="row-odd">Attendance Status:</td>
                </tr>
                <tr>
                  <td class="row-even">30-11-2026</td>
                  <td class="row-even">08:58:00</td>
                  <td class="row-even">16:52:00</td>
                  <td class="row-even">07:54:00</td>
                  <td class="row-even">Present</td>
                </tr>
                <tr>
                  <td class="row-white">29-11-2026</td>
                  <td class="row-white">Sunday</td>
                  <td class="row-white">-</td>
                  <td class="row-white"></td>
                  <td class="row-white"></td>
                </tr>
                <tr>
                  <td class="row-even">24-11-2026</td>
                  <td class="row-even">Holiday</td>
                  <td class="row-even">-</td>
                  <td class="row-even"></td>
                  <td class="row-even"></td>
                </tr>
                <tr>
                  <td class="row-white">23-11-2026</td>
                  <td class="row-white">Absent</td>
                  <td class="row-white">Absent</td>
                  <td class="row-white"></td>
                  <td class="row-white"></td>
                </tr>
                <tr>
                  <td class="row-white">15-11-2026</td>
                  <td class="row-white">13:52:00</td>
                  <td class="row-white">15:37:00</td>
                  <td class="row-white">01:45:00</td>
                  <td class="row-white"></td>
                </tr>
                <tr>
                  <td class="row-even">04-11-2026</td>
                  <td class="row-even">Absent</td>
                  <td class="row-even">15:57:00</td>
                  <td class="row-even">-</td>
                  <td class="row-even">Absent</td>
                </tr>
              </tbody>
            </table>
            </body></html>
            """;

        var hidden = AttendanceHtmlParser.ExtractHiddenInputs(html);
        Assert.Equal("viewMyAttendanceForm", hidden["formName"]);
        Assert.Equal("2026", hidden["tempyear"]);

        var snapshot = AttendanceHtmlParser.ParseAttendancePage(html, 2026, 11, now);
        Assert.Equal(6, snapshot.Days.Count);
        Assert.Equal(AttendanceStatusKind.Present, snapshot.Days[0].Status.Kind);
        Assert.Equal(AttendanceStatusKind.Sunday, snapshot.Days[1].Status.Kind);
        Assert.Equal(AttendanceStatusKind.Holiday, snapshot.Days[2].Status.Kind);
        Assert.Equal(AttendanceStatusKind.Absent, snapshot.Days[3].Status.Kind);
        Assert.Equal(AttendanceStatusKind.Partial, snapshot.Days[4].Status.Kind);
        Assert.Equal(1 * 3600 + 45 * 60, snapshot.Days[4].WorkedDurationSeconds(now));
        Assert.Equal(AttendanceStatusKind.Absent, snapshot.Days[5].Status.Kind);
        Assert.NotNull(snapshot.Days[5].OutDate);

        var stats = MonthStats.Compute(snapshot.Days, SchedulePolicy.Default, now: now);
        Assert.Equal(1, stats.PresentDays);
        Assert.Equal(2, stats.AbsentDays);
        Assert.Equal(2, stats.HolidaysAndSundays);
        Assert.Equal(1, stats.TrackedWorkdays);
        Assert.Equal(1, stats.TargetMetDays);
        Assert.Equal(9 * 3600 + 39 * 60, stats.TotalWorkedSeconds);
    }

    [Fact]
    public void MorningAndAfternoonCountingFloors_RegularAndWinter()
    {
        var regularPolicy = new SchedulePolicy(WinterTimingsEnabled: false);
        var satDate = IstTime.MakeIst(2026, 11, 21);
        var satIn = IstTime.MakeIst(2026, 11, 21, 7, 19, 0);
        var beforeFloor = IstTime.MakeIst(2026, 11, 21, 7, 40, 0);
        var satOut = IstTime.MakeIst(2026, 11, 21, 15, 51, 0);

        var earlyActive = new AttendanceDay(
            "21-11-2026", satDate, "07:19:00", "-", "", "-", satIn, null, null, null, AttendanceStatus.InProgress);

        Assert.True(earlyActive.IsClampedToCountingFloor(regularPolicy));
        Assert.Equal(IstTime.MakeIst(2026, 11, 21, 7, 45, 0), earlyActive.EffectiveCountingStartDate(regularPolicy));
        Assert.Equal(0, earlyActive.WorkedDurationSeconds(beforeFloor, regularPolicy));
        Assert.Equal(8 * 3600 + 6 * 60, earlyActive.WorkedDurationSeconds(satOut, regularPolicy));
        Assert.Equal(IstTime.MakeIst(2026, 11, 21, 11, 45, 0), earlyActive.TargetPunchOutDate(regularPolicy));

        var monDate = IstTime.MakeIst(2026, 11, 30);
        var monIn = IstTime.MakeIst(2026, 11, 30, 11, 50, 0);
        var monCheck = IstTime.MakeIst(2026, 11, 30, 14, 15, 0);
        var afternoon = new AttendanceDay(
            "30-11-2026", monDate, "11:50:00", "-", "", "-", monIn, null, null, null, AttendanceStatus.InProgress);

        Assert.Equal(4 * 3600, regularPolicy.TargetSeconds(monDate, DayScheduleMode.AfternoonHalfDay));
        Assert.True(afternoon.IsClampedToCountingFloor(regularPolicy, DayScheduleMode.AfternoonHalfDay));
        Assert.Equal(2 * 3600, afternoon.WorkedDurationSeconds(monCheck, regularPolicy, DayScheduleMode.AfternoonHalfDay));
        Assert.Equal(IstTime.MakeIst(2026, 11, 30, 16, 15, 0), afternoon.TargetPunchOutDate(regularPolicy, DayScheduleMode.AfternoonHalfDay));

        var winterPolicy = new SchedulePolicy(WinterTimingsEnabled: true);
        Assert.Equal("8:45 AM", winterPolicy.MorningStartDisplay);
        Assert.Equal("10:15 AM", winterPolicy.MorningCutoffDisplay);
        Assert.Equal("1:15 PM", winterPolicy.AfternoonStartDisplay);

        var dec4 = IstTime.MakeIst(2026, 12, 4);
        var winterDay = new AttendanceDay(
            "04-12-2026", dec4, "08:20:00", "-", "", "-", IstTime.MakeIst(2026, 12, 4, 8, 20, 0), null, null, null, AttendanceStatus.InProgress);
        Assert.Equal(IstTime.MakeIst(2026, 12, 4, 8, 45, 0), winterDay.EffectiveCountingStartDate(winterPolicy));
        Assert.Equal(IstTime.MakeIst(2026, 12, 4, 15, 45, 0), winterDay.TargetPunchOutDate(winterPolicy));
        Assert.False(winterDay.IsAfterMorningCutoff(winterPolicy));
    }

    [Fact]
    public void AutoRetrySafetyClassification()
    {
        var timeout = new KnowledgeProException(KnowledgeProErrorKind.NetworkFailure, "Timed out");
        Assert.True(timeout.IsRetryableNetworkError);
        Assert.False(timeout.IsAuthBlocker);

        var invalidPass = new KnowledgeProException(KnowledgeProErrorKind.InvalidCredentials, "Invalid password");
        Assert.False(invalidPass.IsRetryableNetworkError);
        Assert.True(invalidPass.IsAuthBlocker);

        var conflict = new KnowledgeProException(KnowledgeProErrorKind.AlreadyLoggedInElsewhere, "Active elsewhere");
        Assert.False(conflict.IsRetryableNetworkError);
        Assert.True(conflict.IsAuthBlocker);
    }

    [Fact]
    public void CustomCampusTimings_AndOptionalNcrWinterShift()
    {
        Assert.False(SchedulePolicy.Default.WinterTimingsEnabled);
        Assert.Equal("7:45 AM", SchedulePolicy.Default.MorningStartDisplay);
        Assert.Equal("2:45 PM – 4:15 PM", SchedulePolicy.Default.FullDayOutWindowDisplay);

        var campusPolicy = new SchedulePolicy(
            WinterTimingsEnabled: false,
            MorningStartMinutesFromMidnight: 8 * 60 + 30,
            MorningCutoffMinutesFromMidnight: 9 * 60 + 30,
            AfternoonStartMinutesFromMidnight: 13 * 60);

        Assert.Equal("8:30 AM", campusPolicy.MorningStartDisplay);
        Assert.Equal("9:30 AM", campusPolicy.MorningCutoffDisplay);
        Assert.Equal("1:00 PM", campusPolicy.AfternoonStartDisplay);
        Assert.Equal("3:30 PM – 4:30 PM", campusPolicy.FullDayOutWindowDisplay);

        var monDate = IstTime.MakeIst(2026, 12, 14);
        var earlyDay = new AttendanceDay(
            "14-12-2026",
            monDate,
            "08:10:00",
            "-",
            "",
            "-",
            IstTime.MakeIst(2026, 12, 14, 8, 10, 0),
            null,
            null,
            null,
            AttendanceStatus.InProgress);

        Assert.True(earlyDay.IsClampedToCountingFloor(campusPolicy));
        Assert.Equal(IstTime.MakeIst(2026, 12, 14, 8, 30, 0), earlyDay.EffectiveCountingStartDate(campusPolicy));
        Assert.Equal(IstTime.MakeIst(2026, 12, 14, 15, 30, 0), earlyDay.TargetPunchOutDate(campusPolicy));

        var ncrWinter = campusPolicy with { WinterTimingsEnabled = true };
        Assert.Equal("9:30 AM", ncrWinter.MorningStartDisplay);
        Assert.Equal("10:30 AM", ncrWinter.MorningCutoffDisplay);
        Assert.Equal("2:00 PM", ncrWinter.AfternoonStartDisplay);

        Assert.True(TimeFormatting.TryParseTimeMinutes("8:30 AM", out int parsedAm) && parsedAm == 8 * 60 + 30);
        Assert.True(TimeFormatting.TryParseTimeMinutes("13:15", out int parsed24) && parsed24 == 13 * 60 + 15);
    }

    [Fact]
    public void WorkDiary_BackfillsMissingSaturdayOutTimeWhenAttendanceTableShowsDash()
    {
        var now = IstTime.MakeIst(2026, 12, 19, 20, 30, 0);
        const string attnHtml = """
            <html><body>
            <table width="100%">
              <tr><td>Employee Id</td><td>1000001</td><td>Employee Name</td><td>DEMO FACULTY</td><td>Employee Code</td><td></td></tr>
            </table>
            <input type="hidden" id="presentTime" value="1797692400000">
            <table width="100%">
              <tbody>
                <tr><td>Attendance Date</td><td>In Time</td><td>Out Time</td><td>Total Hours:</td><td>Attendance Status:</td></tr>
                <tr>
                  <input type="hidden" name="punchInTimeMilliSec" value="1797651540000">
                  <td>19-12-2026</td><td>09:09:00</td><td>-</td><td></td><td>-</td>
                </tr>
              </tbody>
            </table>
            </body></html>
            """;

        const string workDiaryHtml = """
            <html><body>
            <form name="employeeWorkDiaryForm">
              <table><tr>
                <!-- <td id="satTd"><div id="saturdayDate">19/12/2026</div></td> -->
                <td style="border: 1px solid;" id=satTd class=workDiaryDay>
                  <div>In &nbsp;&nbsp;&nbsp;:&nbsp;09:09 AM</div>
                  <div id=saturdayDate>19/12/2026</div>
                  <div id=saturday>Saturday</div>
                  <div>Out :&nbsp;05:11 PM</div>
                </td>
                <td id=sunTd><div id=sundayDate>20/12/2026</div><div>Sunday</div></td>
              </tr></table>
            </form>
            </body></html>
            """;

        var rawSnap = AttendanceHtmlParser.ParseAttendancePage(attnHtml, 2026, 12, now);
        Assert.Equal(AttendanceStatusKind.InProgress, rawSnap.Days[0].Status.Kind);
        Assert.True(AttendanceHtmlParser.NeedsWorkDiaryOutTimeBackfill(rawSnap, now));

        var diaryEntries = AttendanceHtmlParser.ParseWorkDiaryPunchTimes(workDiaryHtml);
        var expectedOut = IstTime.MakeIst(2026, 12, 19, 17, 11, 0);
        Assert.Equal(expectedOut, diaryEntries["19-12-2026"].OutDate);

        var merged = AttendanceHtmlParser.MergeWorkDiaryPunchTimes(rawSnap, diaryEntries);
        var sat = merged.Days[0];
        Assert.Equal(AttendanceStatusKind.Present, sat.Status.Kind);
        Assert.Equal("17:11:00", sat.OutTimeText);
        Assert.Equal(expectedOut, sat.OutDate);
        Assert.Equal(8 * 3600 + 2 * 60, sat.WorkedDurationSeconds(now, SchedulePolicy.Default));
        Assert.False(AttendanceHtmlParser.NeedsWorkDiaryOutTimeBackfill(merged, now));

        const string inOnlyHtml = """
            <html><body><table><tr>
              <td id=satTd><div>In : 09:09 AM</div><div id=saturdayDate>19/12/2026</div><div>Saturday</div></td>
            </tr></table></body></html>
            """;
        var stillOpen = AttendanceHtmlParser.MergeWorkDiaryPunchTimes(
            rawSnap,
            AttendanceHtmlParser.ParseWorkDiaryPunchTimes(inOnlyHtml));
        Assert.Equal(AttendanceStatusKind.InProgress, stillOpen.Days[0].Status.Kind);
        Assert.Null(stillOpen.Days[0].OutDate);
    }
}
