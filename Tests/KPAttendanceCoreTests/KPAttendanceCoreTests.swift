import Foundation
import Testing
@testable import KPAttendanceCore

@Suite("KPAttendanceCore Tests")
struct KPAttendanceCoreTests {
    private func makeISTDate(
        year: Int,
        month: Int,
        day: Int,
        hour: Int = 0,
        minute: Int = 0,
        second: Int = 0
    ) -> Date {
        var comps = DateComponents()
        comps.timeZone = .ist
        comps.year = year
        comps.month = month
        comps.day = day
        comps.hour = hour
        comps.minute = minute
        comps.second = second
        return Calendar.ist.date(from: comps)!
    }

    @Test("Weekday 7h, Saturday 4h, Sunday 0h schedule policy")
    func schedulePolicyWeekdaySaturdaySunday() {
        let policy = SchedulePolicy.default

        let friday = makeISTDate(year: 2026, month: 12, day: 4)
        let saturday = makeISTDate(year: 2026, month: 12, day: 5)
        let sunday = makeISTDate(year: 2026, month: 12, day: 6)

        #expect(policy.targetSeconds(for: friday) == 7 * 3600)
        #expect(policy.targetSeconds(for: saturday) == 4 * 3600)
        #expect(policy.targetSeconds(for: sunday) == 0)
        #expect(policy.isSaturday(saturday))
        #expect(!policy.isSaturday(friday))
        #expect(policy.isSunday(sunday))
    }

    @Test("Saturday converted to Full Day requires 7h and updates target punch-out and stats")
    func saturdayConvertedToFullDay7h() {
        let policy = SchedulePolicy.default
        let dec19Sat = makeISTDate(year: 2026, month: 12, day: 19)
        let inTime = makeISTDate(year: 2026, month: 12, day: 19, hour: 9, minute: 10)
        let checkTime = makeISTDate(year: 2026, month: 12, day: 19, hour: 15, minute: 30)

        #expect(policy.isSaturday(dec19Sat))
        #expect(policy.targetSeconds(for: dec19Sat, mode: .standard) == 4 * 3600)
        #expect(policy.targetSeconds(for: dec19Sat, mode: .fullDay) == 7 * 3600)
        #expect(policy.availableModes(for: dec19Sat) == [.standard, .fullDay])
        #expect(policy.resolvedMode(.fullDay, on: dec19Sat) == .fullDay)
        #expect(policy.resolvedMode(.forenoonHalfDay, on: dec19Sat) == .standard)

        let satDay = AttendanceDay(
            dateString: "19-12-2026",
            date: dec19Sat,
            inTimeText: "09:10:00",
            outTimeText: "-",
            totalHoursText: "",
            rawStatusText: "-",
            inDate: inTime,
            outDate: nil,
            reportedDuration: nil,
            status: .inProgress
        )

        // Worked = 6h 20m at 3:30 PM -> meets 4h default, but -40m short of 7h Full Day
        #expect(satDay.meetsTarget(policy: policy, mode: .standard, at: checkTime))
        #expect(!satDay.meetsTarget(policy: policy, mode: .fullDay, at: checkTime))
        #expect(satDay.targetPunchOutDate(policy: policy, mode: .fullDay) == makeISTDate(year: 2026, month: 12, day: 19, hour: 16, minute: 10))
        let fullDelta = satDay.deltaSeconds(policy: policy, mode: .fullDay, at: checkTime)
        #expect(fullDelta == Double(-(40 * 60)))

        let stats = MonthStats.compute(
            from: [satDay],
            policy: policy,
            modeLookup: { _ in .fullDay },
            at: checkTime
        )
        #expect(stats.totalTargetSeconds == 7 * 3600)
        #expect(stats.targetMetDays == 0)
    }

    @Test("Form URL encoding escapes @, +, and spaces cleanly")
    func formURLEncodingPreservesPlusAndAtSafely() {
        let encoded = KnowledgeProClient.encodeFormURLEncoded([
            ("userName", "jane.doe"),
            ("password", "TestPass@123+a b")
        ])
        #expect(encoded == "userName=jane.doe&password=TestPass%40123%2Ba+b")
    }

    @Test("Login / expired session HTML is detected")
    func loginPageDetection() {
        let expiredHTML = """
        <html><body>
        <form name="loginform" method="post" action="/KnowledgePro/LoginAction.do">
        <div id="errorMessage">Session has expired, please login again.</div>
        </form>
        </body></html>
        """
        #expect(AttendanceHTMLParser.isLoginPage(html: expiredHTML))
        #expect(throws: AttendanceParseError.sessionExpired) {
            try AttendanceHTMLParser.parseAttendancePage(html: expiredHTML, year: 2026, monthIndex: 12)
        }
    }

    @Test("Parses current month HTML with active today row and Saturday 4h target")
    func parseCurrentMonthHTML() throws {
        let now = makeISTDate(year: 2026, month: 12, day: 5, hour: 12, minute: 0, second: 0)
        // Wrap tables inside an outer layout <table> to match live KnowledgePro HTML.
        // punchInTimeMilliSec = 1796440500000 (05-12-2026 08:45:00 IST) while In Time is 08:21:00.
        let html = """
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
        """

        let snapshot = try AttendanceHTMLParser.parseAttendancePage(
            html: html,
            year: 2026,
            monthIndex: 12,
            referenceNow: now
        )

        #expect(snapshot.profile.employeeId == "1000001")
        #expect(snapshot.profile.employeeName == "DEMO FACULTY")
        #expect(snapshot.serverPresentTimeMillis == 1796452200000)
        #expect(snapshot.days.count == 3)

        let today = snapshot.days[0]
        #expect(today.dateString == "05-12-2026")
        #expect(today.status == .inProgress)
        #expect(today.punchInMillis == 1796440500000)
        // Server punchInTimeMilliSec is 08:45:00 IST -> 12:00:00 - 08:45:00 = 3h 15m
        #expect(abs(today.workedDuration(at: now) - Double(3 * 3600 + 15 * 60)) < 1)

        // Saturday rule: 4h minimum; with NCR Winter floor (08:45 AM) -> target punch out 12:45:00 IST
        let ncrWinterPolicy = SchedulePolicy(winterTimingsEnabled: true)
        let expectedTargetOut = makeISTDate(year: 2026, month: 12, day: 5, hour: 12, minute: 45, second: 0)
        #expect(today.targetPunchOutDate(policy: ncrWinterPolicy) == expectedTargetOut)
        #expect(!today.meetsTarget(policy: ncrWinterPolicy, at: now))

        let friday = snapshot.days[1]
        #expect(friday.status == .present)
        #expect(friday.workedDuration(at: now) == Double(7 * 3600 + 20 * 60))
        #expect(friday.meetsTarget(policy: ncrWinterPolicy, at: now))
        #expect(abs((friday.deltaSeconds(policy: ncrWinterPolicy, at: now) ?? 0) - Double(20 * 60)) < 1)
    }

    @Test("Parses previous month edge cases (Sunday, Holiday, Absent, Partial)")
    func parsePreviousMonthEdgeCasesAndHiddenInputs() throws {
        let now = makeISTDate(year: 2026, month: 12, day: 5, hour: 12, minute: 0, second: 0)
        let html = """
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
        """

        let hidden = AttendanceHTMLParser.extractHiddenInputs(html: html)
        #expect(hidden["formName"] == "viewMyAttendanceForm")
        #expect(hidden["tempyear"] == "2026")

        let snapshot = try AttendanceHTMLParser.parseAttendancePage(
            html: html,
            year: 2026,
            monthIndex: 11,
            referenceNow: now
        )
        #expect(snapshot.days.count == 6)

        #expect(snapshot.days[0].status == .present)
        #expect(snapshot.days[1].status == .sunday)
        #expect(snapshot.days[2].status == .holiday)
        #expect(snapshot.days[3].status == .absent)
        #expect(snapshot.days[4].status == .partial)
        #expect(snapshot.days[4].workedDuration(at: now) == Double(1 * 3600 + 45 * 60))
        #expect(snapshot.days[5].status == .absent)
        #expect(snapshot.days[5].outDate != nil)

        let stats = MonthStats.compute(from: snapshot.days, policy: .default, at: now)
        #expect(stats.presentDays == 1)
        #expect(stats.absentDays == 2)
        #expect(stats.holidaysAndSundays == 2)
        #expect(stats.trackedWorkdays == 1)
        #expect(stats.targetMetDays == 1)
        #expect(stats.totalWorkedSeconds == Double(9 * 3600 + 39 * 60))
    }

    @Test("Enforces 07:45 AM / 12:15 PM in Regular mode and +1 hr (08:45 AM / 1:15 PM) in Winter mode")
    func morningAndAfternoonCountingFloors() {
        let regularPolicy = SchedulePolicy(winterTimingsEnabled: false)

        // Proof against 21-11-2026 (Saturday): In 07:19:00, Out 15:51:00 -> portal counts 07:45 to 15:51 = 08:06:00
        let satDate = makeISTDate(year: 2026, month: 11, day: 21)
        let satIn = makeISTDate(year: 2026, month: 11, day: 21, hour: 7, minute: 19, second: 0)
        let beforeFloor = makeISTDate(year: 2026, month: 11, day: 21, hour: 7, minute: 40, second: 0)
        let satOut = makeISTDate(year: 2026, month: 11, day: 21, hour: 15, minute: 51, second: 0)

        let earlyActiveDay = AttendanceDay(
            dateString: "21-11-2026",
            date: satDate,
            inTimeText: "07:19:00",
            outTimeText: "-",
            totalHoursText: "",
            rawStatusText: "-",
            inDate: satIn,
            outDate: nil,
            reportedDuration: nil,
            status: .inProgress
        )

        #expect(earlyActiveDay.isClampedToCountingFloor(policy: regularPolicy, mode: .standard))
        #expect(earlyActiveDay.effectiveCountingStartDate(policy: regularPolicy, mode: .standard) == makeISTDate(year: 2026, month: 11, day: 21, hour: 7, minute: 45, second: 0))
        #expect(earlyActiveDay.workedDuration(at: beforeFloor, policy: regularPolicy, mode: .standard) == 0)
        #expect(earlyActiveDay.workedDuration(at: satOut, policy: regularPolicy, mode: .standard) == Double(8 * 3600 + 6 * 60))
        #expect(earlyActiveDay.targetPunchOutDate(policy: regularPolicy, mode: .standard) == makeISTDate(year: 2026, month: 11, day: 21, hour: 11, minute: 45, second: 0))

        // Regular Afternoon half-day (forenoon leave): punched in 11:50 -> counts from 12:15 for 4h -> 16:15
        let monDate = makeISTDate(year: 2026, month: 11, day: 30)
        let monIn = makeISTDate(year: 2026, month: 11, day: 30, hour: 11, minute: 50, second: 0)
        let monCheck = makeISTDate(year: 2026, month: 11, day: 30, hour: 14, minute: 15, second: 0)
        let afternoonDay = AttendanceDay(
            dateString: "30-11-2026",
            date: monDate,
            inTimeText: "11:50:00",
            outTimeText: "-",
            totalHoursText: "",
            rawStatusText: "-",
            inDate: monIn,
            outDate: nil,
            reportedDuration: nil,
            status: .inProgress
        )

        #expect(regularPolicy.targetSeconds(for: monDate, mode: .afternoonHalfDay) == 4 * 3600)
        #expect(afternoonDay.isClampedToCountingFloor(policy: regularPolicy, mode: .afternoonHalfDay))
        #expect(afternoonDay.workedDuration(at: monCheck, policy: regularPolicy, mode: .afternoonHalfDay) == 2 * 3600)
        #expect(afternoonDay.targetPunchOutDate(policy: regularPolicy, mode: .afternoonHalfDay) == makeISTDate(year: 2026, month: 11, day: 30, hour: 16, minute: 15, second: 0))

        // Winter Timings (+1 hr): 08:45 AM - 10:15 AM morning window, 13:15 (1:15 PM) afternoon start
        let winterPolicy = SchedulePolicy(winterTimingsEnabled: true)
        #expect(winterPolicy.morningStartDisplay == "8:45 AM")
        #expect(winterPolicy.morningCutoffDisplay == "10:15 AM")
        #expect(winterPolicy.afternoonStartDisplay == "1:15 PM")

        let dec4 = makeISTDate(year: 2026, month: 12, day: 4)
        let dec4EarlyIn = makeISTDate(year: 2026, month: 12, day: 4, hour: 8, minute: 20, second: 0)
        let winterMorningDay = AttendanceDay(
            dateString: "04-12-2026",
            date: dec4,
            inTimeText: "08:20:00",
            outTimeText: "-",
            totalHoursText: "",
            rawStatusText: "-",
            inDate: dec4EarlyIn,
            outDate: nil,
            reportedDuration: nil,
            status: .inProgress
        )
        #expect(winterMorningDay.effectiveCountingStartDate(policy: winterPolicy, mode: .standard) == makeISTDate(year: 2026, month: 12, day: 4, hour: 8, minute: 45, second: 0))
        #expect(winterMorningDay.targetPunchOutDate(policy: winterPolicy, mode: .standard) == makeISTDate(year: 2026, month: 12, day: 4, hour: 15, minute: 45, second: 0))
        #expect(!winterMorningDay.isAfterMorningCutoff(policy: winterPolicy, mode: .standard))

        // 09:55 AM punch-in is inside 08:45 - 10:15 Winter morning window (NOT late), while afternoon leave starts at 13:15
        let dec1In955 = makeISTDate(year: 2026, month: 12, day: 1, hour: 9, minute: 55, second: 0)
        let winterNineFiftyFive = AttendanceDay(
            dateString: "01-12-2026",
            date: makeISTDate(year: 2026, month: 12, day: 1),
            inTimeText: "09:55:00",
            outTimeText: "-",
            totalHoursText: "",
            rawStatusText: "-",
            inDate: dec1In955,
            outDate: nil,
            reportedDuration: nil,
            status: .inProgress
        )
        #expect(!winterNineFiftyFive.isAfterMorningCutoff(policy: winterPolicy, mode: .standard))
        #expect(winterNineFiftyFive.targetPunchOutDate(policy: winterPolicy, mode: .afternoonHalfDay) == makeISTDate(year: 2026, month: 12, day: 1, hour: 17, minute: 15, second: 0))
    }

    @Test("Pay period 28th to 27th excludes Sundays, Gazetted holidays, and off 3rd Saturdays with 0.5 Sat weight")
    func payPeriodCalculationAndAbsenceBudget() {
        let dec6 = makeISTDate(year: 2026, month: 12, day: 6, hour: 10, minute: 0, second: 0)
        let currentPeriod = PayPeriodIdentifier.current(at: dec6)
        #expect(currentPeriod == PayPeriodIdentifier(endYear: 2026, endMonth: 12))

        let nov28 = makeISTDate(year: 2026, month: 11, day: 28, hour: 10, minute: 0, second: 0)
        #expect(PayPeriodIdentifier.current(at: nov28) == PayPeriodIdentifier(endYear: 2026, endMonth: 12))

        let nov27 = makeISTDate(year: 2026, month: 11, day: 27, hour: 10, minute: 0, second: 0)
        #expect(PayPeriodIdentifier.current(at: nov27) == PayPeriodIdentifier(endYear: 2026, endMonth: 11))

        let holidays = Dictionary(uniqueKeysWithValues: HolidayCatalog.defaultEntries().map { ($0.dateString, $0) })

        // Provide present records for 28 Nov (Sat 0.5), 30 Nov (Mon 1.0), 01-04 Dec (4x1.0), 05 Dec (Sat 0.5)
        let workedDates: [(String, Date)] = [
            ("28-11-2026", makeISTDate(year: 2026, month: 11, day: 28)),
            ("30-11-2026", makeISTDate(year: 2026, month: 11, day: 30)),
            ("01-12-2026", makeISTDate(year: 2026, month: 12, day: 1)),
            ("02-12-2026", makeISTDate(year: 2026, month: 12, day: 2)),
            ("03-12-2026", makeISTDate(year: 2026, month: 12, day: 3)),
            ("04-12-2026", makeISTDate(year: 2026, month: 12, day: 4)),
            ("05-12-2026", makeISTDate(year: 2026, month: 12, day: 5))
        ]
        var records: [String: AttendanceDay] = [:]
        for (str, d) in workedDates {
            records[str] = AttendanceDay(
                dateString: str,
                date: d,
                inTimeText: "09:00:00",
                outTimeText: "17:00:00",
                totalHoursText: "08:00:00",
                rawStatusText: "Present",
                inDate: d.addingTimeInterval(9 * 3600),
                outDate: d.addingTimeInterval(17 * 3600),
                reportedDuration: 8 * 3600,
                status: .present
            )
        }

        let eval = PayPeriodCalculator.evaluate(
            period: currentPeriod,
            recordsByDate: records,
            holidaysByDate: holidays,
            overridesByDate: [:],
            targetPercentage: 0.85,
            referenceNow: dec6
        )

        // Nov 28 (0.5) + Nov 30 (1) + Dec 1-4 (4) + Dec 5 (0.5) = 6.0 earned/elapsed.
        // Upcoming: Dec 7-11 (5), Dec 12 Sat (0.5), Dec 14-18 (5), Dec 19 (3rd Sat excl), Dec 21-24 (4), Dec 25 (Xmas excl), Dec 26 Sat (0.5), Dec 27 (Sun excl).
        // Total = 6.0 + 15.0 = 21.0
        #expect(abs(eval.earnedSoFarWeight - 6.0) < 0.001)
        #expect(abs(eval.elapsedScheduledWeight - 6.0) < 0.001)
        #expect(abs(eval.totalScheduledWeight - 21.0) < 0.001)
        #expect(eval.excludedSundays == 5) // Nov 29, Dec 6, Dec 13, Dec 20, Dec 27
        #expect(eval.excludedHolidays == 1) // Dec 25 Christmas
        #expect(eval.excludedThirdSaturdays == 1) // Dec 19
        #expect(abs(eval.remainingLeaveBudgetWeight - 3.15) < 0.001)
        #expect(eval.maxRemainingFullWeekdays == 3)
        #expect(eval.maxRemainingHalfDays == 6)

        // Enabling Winter Break Dec 23 (1.0), Dec 24 (1.0), Dec 26 (0.5) removes 2.5 work days -> 18.5 total.
        var editedHolidays = holidays
        editedHolidays["23-12-2026"]?.isEnabled = true
        editedHolidays["24-12-2026"]?.isEnabled = true
        editedHolidays["26-12-2026"]?.isEnabled = true
        let evalWithBreak = PayPeriodCalculator.evaluate(
            period: currentPeriod,
            recordsByDate: records,
            holidaysByDate: editedHolidays,
            overridesByDate: [:],
            targetPercentage: 0.85,
            referenceNow: dec6
        )
        #expect(abs(evalWithBreak.totalScheduledWeight - 18.5) < 0.001)
        #expect(evalWithBreak.excludedHolidays == 4)

        // 3rd Saturday working on server (e.g., 21-11-2026 in Nov 2026 cycle) counts as 0.5 working day.
        let novPeriod = PayPeriodIdentifier(endYear: 2026, endMonth: 11)
        let nov21 = makeISTDate(year: 2026, month: 11, day: 21)
        let novRecords: [String: AttendanceDay] = [
            "21-11-2026": AttendanceDay(
                dateString: "21-11-2026",
                date: nov21,
                inTimeText: "07:19:00",
                outTimeText: "15:51:00",
                totalHoursText: "08:06:00",
                rawStatusText: "Present",
                inDate: nov21.addingTimeInterval(7 * 3600 + 19 * 60),
                outDate: nov21.addingTimeInterval(15 * 3600 + 51 * 60),
                reportedDuration: 8 * 3600 + 6 * 60,
                status: .present
            )
        ]
        let novEval = PayPeriodCalculator.evaluate(
            period: novPeriod,
            recordsByDate: novRecords,
            holidaysByDate: holidays,
            overridesByDate: [:],
            targetPercentage: 0.85,
            referenceNow: dec6
        )
        #expect(novEval.excludedThirdSaturdays == 0)
        #expect(abs(novEval.earnedSoFarWeight - 0.5) < 0.001)

        // Converting a Saturday (even 3rd Saturday Dec 19) to Full Day makes it +1.0 / 1.0 in Pay Period too.
        let dec19 = makeISTDate(year: 2026, month: 12, day: 19)
        var decRecords = records
        decRecords["19-12-2026"] = AttendanceDay(
            dateString: "19-12-2026",
            date: dec19,
            inTimeText: "09:09:00",
            outTimeText: "17:11:00",
            totalHoursText: "08:02:00",
            rawStatusText: "Present",
            inDate: dec19.addingTimeInterval(9 * 3600 + 9 * 60),
            outDate: dec19.addingTimeInterval(17 * 3600 + 11 * 60),
            reportedDuration: 8 * 3600 + 2 * 60,
            status: .present
        )
        let satDefaultEval = PayPeriodCalculator.evaluate(
            period: currentPeriod,
            recordsByDate: decRecords,
            holidaysByDate: holidays,
            overridesByDate: [:],
            targetPercentage: 0.85,
            referenceNow: dec19
        )
        let sat19Default = satDefaultEval.days.first { $0.dateString == "19-12-2026" }!
        #expect(!sat19Default.isFullDaySaturday)
        #expect(sat19Default.classification == .present(earnedWeight: 0.5, fullWeight: 0.5, isLiveToday: false))

        let satFullEval = PayPeriodCalculator.evaluate(
            period: currentPeriod,
            recordsByDate: decRecords,
            holidaysByDate: holidays,
            overridesByDate: [:],
            fullDaySaturdayDates: ["19-12-2026"],
            targetPercentage: 0.85,
            referenceNow: dec19
        )
        let sat19Full = satFullEval.days.first { $0.dateString == "19-12-2026" }!
        #expect(sat19Full.isFullDaySaturday)
        #expect(sat19Full.classification == .present(earnedWeight: 1.0, fullWeight: 1.0, isLiveToday: false))
        #expect(abs(satFullEval.earnedSoFarWeight - (satDefaultEval.earnedSoFarWeight + 0.5)) < 0.001)
    }

    @Test("Auto-retry classification retries timeouts/network errors but never retries credential or session locks")
    func autoRetrySafetyClassification() {
        #expect(KnowledgeProError.networkFailure("The request timed out.").isRetryableNetworkError)
        #expect(!KnowledgeProError.networkFailure("The request timed out.").isAuthBlocker)

        #expect(!KnowledgeProError.invalidCredentials("Invalid password").isRetryableNetworkError)
        #expect(KnowledgeProError.invalidCredentials("Invalid password").isAuthBlocker)

        #expect(!KnowledgeProError.alreadyLoggedInElsewhere.isRetryableNetworkError)
        #expect(KnowledgeProError.alreadyLoggedInElsewhere.isAuthBlocker)

        #expect(!KnowledgeProError.accountLocked("Locked").isRetryableNetworkError)
        #expect(KnowledgeProError.accountLocked("Locked").isAuthBlocker)
    }

    @Test("Release updater version comparison and GitHub Release decoding work across macOS and iOS")
    func releaseVersionComparisonAndDecoding() throws {
        #expect(AppMetadata.isNewerVersion("v1.1.1", than: "1.1.0"))
        #expect(AppMetadata.isNewerVersion("1.2.0", than: "v1.1.9"))
        #expect(AppMetadata.isNewerVersion("v2.0.0", than: "1.9.9"))
        #expect(!AppMetadata.isNewerVersion("v1.1.0", than: "1.1.0"))
        #expect(!AppMetadata.isNewerVersion("1.0.9", than: "1.1.0"))

        let json = """
        {
          "tag_name": "v1.1.9",
          "name": "KP Attendance v1.1.9",
          "body": "### Added\\n- Automated releases",
          "html_url": "https://github.com/ongkiii/KPAttendance/releases/tag/v1.1.9",
          "published_at": "2026-12-07T05:30:00Z",
          "assets": [
            {
              "name": "KPAttendance-v1.1.9-macOS.zip",
              "size": 123456,
              "browser_download_url": "https://github.com/ongkiii/KPAttendance/releases/download/v1.1.9/KPAttendance-v1.1.9-macOS.zip"
            },
            {
              "name": "KPAttendance-v1.1.9-unsigned.ipa",
              "size": 880123,
              "browser_download_url": "https://github.com/ongkiii/KPAttendance/releases/download/v1.1.9/KPAttendance-v1.1.9-unsigned.ipa"
            },
            {
              "name": "KPAttendance-v1.1.9-Windows-Setup.exe",
              "size": 45000000,
              "browser_download_url": "https://github.com/ongkiii/KPAttendance/releases/download/v1.1.9/KPAttendance-v1.1.9-Windows-Setup.exe"
            }
          ]
        }
        """
        let decoded = try JSONDecoder().decode(GitHubReleaseInfo.self, from: Data(json.utf8))
        #expect(decoded.tagName == "v1.1.9")
        #expect(decoded.macDownloadURL?.lastPathComponent == "KPAttendance-v1.1.9-macOS.zip")
        #expect(decoded.ipaDownloadURL?.lastPathComponent == "KPAttendance-v1.1.9-unsigned.ipa")
        #expect(decoded.windowsDownloadURL?.lastPathComponent == "KPAttendance-v1.1.9-Windows-Setup.exe")
    }

    @Test("SharedPunchSnapshot ISO-8601 encoding preserves live punch and pay-period fields for widgets")
    func sharedPunchSnapshotRoundTrip() throws {
        let now = makeISTDate(year: 2026, month: 12, day: 7, hour: 12, minute: 0, second: 0)
        let start = makeISTDate(year: 2026, month: 12, day: 7, hour: 8, minute: 45, second: 0)
        let targetOut = makeISTDate(year: 2026, month: 12, day: 7, hour: 15, minute: 45, second: 0)
        let snapshot = SharedPunchSnapshot(
            employeeName: "DEMO FACULTY",
            employeeId: "1000001",
            dateString: "07-12-2026",
            statusLabel: "Active",
            isActivePunch: true,
            isOffDay: false,
            isSaturday: false,
            winterTimingsEnabled: true,
            inDate: start,
            effectiveStartDate: start,
            outDate: nil,
            targetOutDate: targetOut,
            targetSeconds: 7 * 3600,
            completedDurationSeconds: nil,
            payPeriodCurrentPct: 95.2,
            payPeriodProjectedPct: 95.2,
            payPeriodLeaveBudgetDays: 3.1,
            payPeriodTitle: "28 Nov – 27 Dec 2026",
            syncedAt: now
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(snapshot)

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(SharedPunchSnapshot.self, from: data)

        #expect(decoded == snapshot)
        #expect(abs(decoded.workedDuration(at: now) - Double(3 * 3600 + 15 * 60)) < 1)
    }

    @Test("Provisioning profile App Group parser extracts groups inside binary CMS wrapper")
    func parseAppGroupsFromProvisioningBlob() {
        let plistXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>AppIDName</key>
            <string>KPAttendance</string>
            <key>Entitlements</key>
            <dict>
                <key>application-identifier</key>
                <string>TEAM123.com.angkit.KPAttendance</string>
                <key>com.apple.security.application-groups</key>
                <array>
                    <string>group.com.angkit.KPAttendance.sideload</string>
                    <string>group.com.example.other</string>
                </array>
            </dict>
        </dict>
        </plist>
        """
        var cmsBlob = Data([0x30, 0x82, 0xFF, 0x00, 0x06, 0x09])
        cmsBlob.append(Data(plistXML.utf8))
        cmsBlob.append(Data([0xA0, 0x00, 0xFE, 0xFF]))

        let groups = SharedWidgetStorage.parseAppGroups(fromProvisioningData: cmsBlob)
        #expect(groups == ["group.com.angkit.KPAttendance.sideload", "group.com.example.other"])

        let missingEntitlementXML = """
        <plist version="1.0"><dict><key>Entitlements</key><dict></dict></dict></plist>
        """
        #expect(SharedWidgetStorage.parseAppGroups(fromProvisioningData: Data(missingEntitlementXML.utf8)).isEmpty)
    }

    @Test("SharedWidgetStorage diagnostics returns non-empty status detail")
    func widgetStorageDiagnosticsSmokeTest() {
        let status = SharedWidgetStorage.diagnostics()
        #expect(status.defaultGroupIdentifier == SharedWidgetStorage.appGroupIdentifier)
        #expect(!status.detailMessage.isEmpty)
    }

    @Test("ESProAttendanceParser parses active, completed, absent, holiday, and Sunday JSON rows")
    func esproAttendanceParserRows() throws {
        let now = makeISTDate(year: 2026, month: 12, day: 7, hour: 13, minute: 30, second: 0)
        let json = """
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
        """
        let days = try ESProAttendanceParser.parseAttendanceRows(data: Data(json.utf8), referenceNow: now)
        #expect(days.count == 5)

        let dec7 = days.first { $0.dateString == "07-12-2026" }
        #expect(dec7?.status == .inProgress)
        #expect(dec7?.inDate != nil)
        #expect(dec7?.outDate == nil)
        #expect(dec7?.reportedDuration == nil)

        let dec6 = days.first { $0.dateString == "06-12-2026" }
        #expect(dec6?.status == .sunday)
        #expect(dec6?.reportedDuration == TimeInterval(5 * 3600 + 47 * 60))

        let dec5 = days.first { $0.dateString == "05-12-2026" }
        #expect(dec5?.status == .present)
        #expect(dec5?.reportedDuration == TimeInterval(4 * 3600 + 60))

        let nov4 = days.first { $0.dateString == "04-11-2026" }
        #expect(nov4?.status == .absent)
        #expect(nov4?.inDate == nil)
        #expect(nov4?.outDate != nil)

        let nov1 = days.first { $0.dateString == "01-11-2026" }
        #expect(nov1?.status == .holiday)
    }

    @Test("ESProAttendanceParser parses refresh token payloads and flags expired sessions")
    func esproRefreshTokenParsing() throws {
        let topLevel = try ESProAttendanceParser.parseRefreshTokenResponse(
            data: Data(#"{"token":"jwt.header.sig"}"#.utf8)
        )
        #expect(topLevel.token == "jwt.header.sig")
        #expect(topLevel.refreshToken == nil)

        let nested = try ESProAttendanceParser.parseRefreshTokenResponse(
            data: Data(#"{"data":{"token":"jwt2","refreshToken":"rt2"}}"#.utf8)
        )
        #expect(nested.token == "jwt2")
        #expect(nested.refreshToken == "rt2")

        #expect(throws: ESProError.sessionExpired) {
            _ = try ESProAttendanceParser.parseRefreshTokenResponse(
                data: Data(#"{"success":false,"message":"Session expired"}"#.utf8)
            )
        }
    }

    @Test("AttendanceSnapshot decoding preserves legacy default KnowledgePro source")
    func attendanceSnapshotSourceBackwardCompatibility() throws {
        let json = """
        {
          "profile": { "employeeId": "1000001", "employeeName": "DEMO FACULTY", "employeeCode": "" },
          "days": [],
          "fetchedAt": "2026-12-07T08:00:00Z",
          "year": 2026,
          "monthIndex": 12
        }
        """
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        let snap = try dec.decode(AttendanceSnapshot.self, from: Data(json.utf8))
        #expect(snap.source == .knowledgePro)
    }

    @Test("Custom campus punch-in timings and optional Christ NCR Winter shift")
    func customCampusTimingsAndOptionalNCRWinter() {
        #expect(!SchedulePolicy.default.winterTimingsEnabled)
        #expect(SchedulePolicy.default.morningStartDisplay == "7:45 AM")
        #expect(SchedulePolicy.default.fullDayOutWindowDisplay == "2:45 PM – 4:15 PM")

        // e.g. Bangalore / Kengeri / Lavasa custom campus schedule: 8:30 AM floor, 9:30 AM cutoff, 1:00 PM afternoon
        let campusPolicy = SchedulePolicy(
            winterTimingsEnabled: false,
            morningStartMinutesFromMidnight: 8 * 60 + 30,
            morningCutoffMinutesFromMidnight: 9 * 60 + 30,
            afternoonStartMinutesFromMidnight: 13 * 60
        )
        #expect(campusPolicy.morningStartDisplay == "8:30 AM")
        #expect(campusPolicy.morningCutoffDisplay == "9:30 AM")
        #expect(campusPolicy.afternoonStartDisplay == "1:00 PM")
        #expect(campusPolicy.fullDayOutWindowDisplay == "3:30 PM – 4:30 PM")

        let monDate = makeISTDate(year: 2026, month: 12, day: 14)
        let earlyDay = AttendanceDay(
            dateString: "14-12-2026",
            date: monDate,
            inTimeText: "08:10:00",
            outTimeText: "-",
            totalHoursText: "",
            rawStatusText: "-",
            inDate: makeISTDate(year: 2026, month: 12, day: 14, hour: 8, minute: 10),
            outDate: nil,
            reportedDuration: nil,
            status: .inProgress
        )
        #expect(earlyDay.isClampedToCountingFloor(policy: campusPolicy, mode: .standard))
        #expect(earlyDay.effectiveCountingStartDate(policy: campusPolicy, mode: .standard) == makeISTDate(year: 2026, month: 12, day: 14, hour: 8, minute: 30))
        #expect(earlyDay.targetPunchOutDate(policy: campusPolicy, mode: .standard) == makeISTDate(year: 2026, month: 12, day: 14, hour: 15, minute: 30))

        // Enabling NCR Winter adds +1 hr on top of base campus timings
        var ncrWinter = campusPolicy
        ncrWinter.winterTimingsEnabled = true
        #expect(ncrWinter.morningStartDisplay == "9:30 AM")
        #expect(ncrWinter.morningCutoffDisplay == "10:30 AM")
        #expect(ncrWinter.afternoonStartDisplay == "2:00 PM")
    }

    @Test("Work Diary backfills missing Saturday punch-out time while attendance table still shows '-'")
    func workDiaryBackfillsSaturdayOutTime() throws {
        let now = makeISTDate(year: 2026, month: 12, day: 19, hour: 20, minute: 30, second: 0)
        let attnHTML = """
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
            <tr>
              <input type="hidden" name="punchInTimeMilliSec" value="-">
              <td>18-12-2026</td><td>10:12:00</td><td>17:35:00</td><td>07:23:00</td><td>Present</td>
            </tr>
          </tbody>
        </table>
        </body></html>
        """

        let workDiaryHTML = """
        <html><body>
        <form name="employeeWorkDiaryForm">
          <table><tr>
            <!-- <td id="satTd"><div id="saturdayDate">19/12/2026</div></td> -->
            <td style="border: 1px solid;" id=friTd class=workDiaryDay>
              <div>In &nbsp;&nbsp;&nbsp;:&nbsp;10:12 AM</div>
              <div id=fridayDate>18/12/2026</div>
              <div id=friday>Friday</div>
              <div>Out :&nbsp;05:35 PM</div>
            </td>
            <td style="border: 1px solid;" id=satTd class=workDiaryDay>
              <div>In &nbsp;&nbsp;&nbsp;:&nbsp;09:09 AM</div>
              <div id=saturdayDate>19/12/2026</div>
              <div id=saturday>Saturday</div>
              <div>Out :&nbsp;05:11 PM</div>
            </td>
            <td style="border: 1px solid;" id=sunTd>
              <div id=sundayDate>20/12/2026</div>
              <div id=sunday>Sunday</div>
            </td>
          </tr></table>
        </form>
        </body></html>
        """

        let rawSnap = try AttendanceHTMLParser.parseAttendancePage(html: attnHTML, year: 2026, monthIndex: 12, referenceNow: now)
        #expect(rawSnap.days[0].status == .inProgress)
        #expect(rawSnap.days[0].outDate == nil)
        #expect(AttendanceHTMLParser.needsWorkDiaryOutTimeBackfill(snapshot: rawSnap, referenceNow: now))

        let diaryEntries = try AttendanceHTMLParser.parseWorkDiaryPunchTimes(html: workDiaryHTML)
        #expect(diaryEntries["19-12-2026"]?.outDate == makeISTDate(year: 2026, month: 12, day: 19, hour: 17, minute: 11))

        let merged = AttendanceHTMLParser.mergeWorkDiaryPunchTimes(snapshot: rawSnap, diaryTimesByDate: diaryEntries)
        let sat = merged.days[0]
        #expect(sat.status == .present)
        #expect(sat.outTimeText == "17:11:00")
        #expect(sat.outDate == makeISTDate(year: 2026, month: 12, day: 19, hour: 17, minute: 11))
        #expect(sat.workedDuration(at: now, policy: .default) == Double(8 * 3600 + 2 * 60))
        #expect(!AttendanceHTMLParser.needsWorkDiaryOutTimeBackfill(snapshot: merged, referenceNow: now))

        // If Work Diary has only In time (not punched out yet), day remains .inProgress
        let partialDiaryHTML = """
        <html><body><table><tr>
          <td id=satTd><div>In : 09:09 AM</div><div id=saturdayDate>19/12/2026</div><div>Saturday</div></td>
        </tr></table></body></html>
        """
        let stillRunning = AttendanceHTMLParser.mergeWorkDiaryPunchTimes(
            snapshot: rawSnap,
            diaryTimesByDate: try AttendanceHTMLParser.parseWorkDiaryPunchTimes(html: partialDiaryHTML)
        )
        #expect(stillRunning.days[0].status == .inProgress)
        #expect(stillRunning.days[0].outDate == nil)
    }

    @Test("Configurable pay period cycle range supports Bangalore 21st-20th and calendar month 1st-end")
    func configurablePayPeriodCycleRange() throws {
        // Default 28th -> 27th
        #expect(PayPeriodIdentifier.defaultCycleStartDay == 28)
        #expect(PayPeriodIdentifier(endYear: 2026, endMonth: 12).cycleRangeDisplay == "28th → 27th")

        // Bangalore (BGR) 21st -> 20th cycle boundaries
        let dec20 = makeISTDate(year: 2026, month: 12, day: 20, hour: 18, minute: 0, second: 0)
        let bgrDec = PayPeriodIdentifier.current(at: dec20, cycleStartDay: 21)
        #expect(bgrDec == PayPeriodIdentifier(endYear: 2026, endMonth: 12, cycleStartDay: 21))
        #expect(bgrDec.startYearMonth.year == 2026)
        #expect(bgrDec.startYearMonth.month == 11)
        #expect(bgrDec.startDate == makeISTDate(year: 2026, month: 11, day: 21))
        #expect(bgrDec.endDate == makeISTDate(year: 2026, month: 12, day: 20))
        #expect(bgrDec.displayTitle == "21 Nov – 20 Dec 2026")
        #expect(bgrDec.cycleRangeDisplay == "21st → 20th")

        let dec21 = makeISTDate(year: 2026, month: 12, day: 21, hour: 9, minute: 0, second: 0)
        let bgrJan = PayPeriodIdentifier.current(at: dec21, cycleStartDay: 21)
        #expect(bgrJan == PayPeriodIdentifier(endYear: 2027, endMonth: 1, cycleStartDay: 21))
        #expect(bgrJan.startYearMonth.year == 2026)
        #expect(bgrJan.startYearMonth.month == 12)
        #expect(bgrJan.startDate == makeISTDate(year: 2026, month: 12, day: 21))
        #expect(bgrJan.endDate == makeISTDate(year: 2027, month: 1, day: 20))
        #expect(bgrJan.stepped(by: -1) == bgrDec)

        let eval = PayPeriodCalculator.evaluate(
            period: bgrDec,
            recordsByDate: [:],
            holidaysByDate: [:],
            overridesByDate: [:],
            referenceNow: dec20
        )
        #expect(eval.days.count == 30)
        #expect(eval.days.first?.dateString == "21-11-2026")
        #expect(eval.days.last?.dateString == "20-12-2026")

        // Calendar month (cycleStartDay == 1), including leap vs non-leap February
        let febNonLeap = PayPeriodIdentifier(endYear: 2026, endMonth: 2, cycleStartDay: 1)
        #expect(febNonLeap.startYearMonth.year == 2026)
        #expect(febNonLeap.startYearMonth.month == 2)
        #expect(febNonLeap.startDate == makeISTDate(year: 2026, month: 2, day: 1))
        #expect(febNonLeap.endDate == makeISTDate(year: 2026, month: 2, day: 28))
        #expect(febNonLeap.cycleRangeDisplay == "1st → Month End")

        let febLeap = PayPeriodIdentifier(endYear: 2024, endMonth: 2, cycleStartDay: 1)
        #expect(febLeap.endDate == makeISTDate(year: 2024, month: 2, day: 29))

        // Out-of-range clamp & backward-compatible JSON decode
        #expect(PayPeriodIdentifier.sanitizeStartDay(0) == 1)
        #expect(PayPeriodIdentifier.sanitizeStartDay(31) == 28)
        let legacyJSON = #"{"endYear":2026,"endMonth":12}"#.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(PayPeriodIdentifier.self, from: legacyJSON)
        #expect(decoded == PayPeriodIdentifier(endYear: 2026, endMonth: 12, cycleStartDay: 28))
    }

    @Test("Three half-days equal one full day option matches 18.5-day NCR Dec 2026 scenario")
    func threeHalfDaysEqualOneFullRule() {
        let period = PayPeriodIdentifier(endYear: 2026, endMonth: 12, cycleStartDay: 28)
        let refNow = makeISTDate(year: 2026, month: 12, day: 28, hour: 10, minute: 0, second: 0)
        var holidays = Dictionary(uniqueKeysWithValues: HolidayCatalog.defaultEntries().map { ($0.dateString, $0) })
        for d in ["23-12-2026", "24-12-2026", "26-12-2026"] {
            if var h = holidays[d] { h.isEnabled = true; holidays[d] = h }
        }
        holidays["14-12-2026"] = HolidayEntry(dateString: "14-12-2026", name: "Portal Holiday", kind: .custom, isEnabled: true)

        var records: [String: AttendanceDay] = [:]
        var cursor = period.startDate
        let end = period.endDate
        while cursor <= end {
            let ds = HolidayCatalog.dateFormatter.string(from: cursor)
            if ["14-12-2026", "23-12-2026", "24-12-2026", "25-12-2026", "26-12-2026"].contains(ds) {
                cursor = Calendar.ist.date(byAdding: .day, value: 1, to: cursor)!
                continue
            }
            let isAbsent = (ds == "01-12-2026" || ds == "02-12-2026" || ds == "05-12-2026") // 2 full + 1 Sat
            let status: AttendanceStatus = isAbsent ? .absent : .present
            records[ds] = AttendanceDay(
                dateString: ds,
                date: cursor,
                inTimeText: isAbsent ? "Absent" : "09:00:00",
                outTimeText: isAbsent ? "Absent" : "16:30:00",
                totalHoursText: isAbsent ? "" : "07:30:00",
                rawStatusText: isAbsent ? "Absent" : "Present",
                inDate: nil,
                outDate: nil,
                reportedDuration: isAbsent ? nil : 7.5 * 3600,
                status: status
            )
            cursor = Calendar.ist.date(byAdding: .day, value: 1, to: cursor)!
        }

        let standardEval = PayPeriodCalculator.evaluate(
            period: period,
            recordsByDate: records,
            holidaysByDate: holidays,
            overridesByDate: [:],
            halfDayDates: ["03-12-2026"],
            fullDaySaturdayDates: ["19-12-2026"],
            targetPercentage: 0.85,
            threeHalfDaysEqualOneFull: false,
            referenceNow: refNow
        )
        #expect(abs(standardEval.totalScheduledWeight - 18.5) < 1e-6)
        #expect(abs(standardEval.absenceUsedSoFarWeight - 3.0) < 1e-6)
        #expect(!standardEval.isProjectedSafe)

        let threeHalfEval = PayPeriodCalculator.evaluate(
            period: period,
            recordsByDate: records,
            holidaysByDate: holidays,
            overridesByDate: [:],
            halfDayDates: ["03-12-2026"],
            fullDaySaturdayDates: ["19-12-2026"],
            targetPercentage: 0.85,
            threeHalfDaysEqualOneFull: true,
            referenceNow: refNow
        )
        #expect(abs(threeHalfEval.totalScheduledWeight - 18.5) < 1e-6)
        #expect(abs(threeHalfEval.absenceUsedSoFarWeight - (2.0 + 2.0 / 3.0)) < 1e-6)
        #expect(threeHalfEval.isProjectedSafe)
        let expectedPct: Double = (18.5 - (2.0 + 2.0 / 3.0)) / 18.5 * 100.0
        let actualPct: Double = threeHalfEval.projectedPercentage ?? 0
        #expect(abs(actualPct - expectedPct) < 1e-4)
        #expect(abs(threeHalfEval.halfDayLeaveUnitWeight - (1.0 / 3.0)) < 1e-6)
    }

    #if os(macOS)
    @Test("macOS credential store persists AES-GCM encrypted data without Keychain prompts")
    func macOSEncryptedCredentialStore() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("kp-cred-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let storeA = KeychainStore(service: "com.angkit.KPAttendance.test", storageDirectory: tempDir)
        let creds = PortalCredentials(username: "demo.user", password: "SuperSecretPassword!")
        let espro = ESProSession(token: "tok.123", refreshToken: "ref.456", campusIds: "2", loginId: "demo")

        try storeA.save(creds)
        try storeA.saveESProSession(espro)

        let vaultData = try Data(contentsOf: tempDir.appendingPathComponent("credentials.enc"))
        #expect(vaultData.range(of: Data("SuperSecretPassword!".utf8)) == nil)
        #expect(vaultData.range(of: Data("tok.123".utf8)) == nil)

        let storeB = KeychainStore(service: "com.angkit.KPAttendance.test", storageDirectory: tempDir)
        #expect(try storeB.load() == creds)
        #expect(try storeB.loadESProSession() == espro)

        try storeB.clear()
        #expect(try storeA.load() == nil)
        #expect(try storeA.loadESProSession() == espro)

        try storeB.clearESProSession()
        #expect(try storeA.loadESProSession() == nil)
        #expect(!FileManager.default.fileExists(atPath: tempDir.appendingPathComponent("credentials.enc").path))
    }
    #endif
}
