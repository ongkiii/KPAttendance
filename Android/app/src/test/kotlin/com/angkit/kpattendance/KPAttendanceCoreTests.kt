package com.angkit.kpattendance

import com.angkit.kpattendance.core.model.AttendanceDay
import com.angkit.kpattendance.core.model.AttendanceStatus
import com.angkit.kpattendance.core.model.DayScheduleMode
import com.angkit.kpattendance.core.model.MonthStats
import com.angkit.kpattendance.core.model.SchedulePolicy
import com.angkit.kpattendance.core.model.SharedPunchSnapshot
import com.angkit.kpattendance.core.network.AttendanceHtmlParser
import com.angkit.kpattendance.core.network.AttendanceParseErrorType
import com.angkit.kpattendance.core.network.AttendanceParseException
import com.angkit.kpattendance.core.network.ESProAttendanceParser
import com.angkit.kpattendance.core.network.ESProException
import com.angkit.kpattendance.core.network.KnowledgeProClient
import com.angkit.kpattendance.core.network.KnowledgeProException
import com.angkit.kpattendance.core.payperiod.HolidayCatalog
import com.angkit.kpattendance.core.payperiod.HolidayEntry
import com.angkit.kpattendance.core.payperiod.HolidayKind
import com.angkit.kpattendance.core.payperiod.PayPeriodCalculator
import com.angkit.kpattendance.core.payperiod.PayPeriodIdentifier
import com.angkit.kpattendance.core.update.AppVersionUtils
import com.angkit.kpattendance.core.update.GitHubReleaseInfo
import com.angkit.kpattendance.core.util.IstTime
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.LocalDateTime
import kotlin.math.abs

class KPAttendanceCoreTests {

    private val lenientJson = Json { ignoreUnknownKeys = true }

    private fun makeIstMillis(
        year: Int,
        month: Int,
        day: Int,
        hour: Int = 0,
        minute: Int = 0,
        second: Int = 0
    ): Long = LocalDateTime.of(year, month, day, hour, minute, second)
        .atZone(IstTime.zoneId)
        .toInstant()
        .toEpochMilli()

    @Test
    fun schedulePolicyWeekdaySaturdaySunday() {
        val policy = SchedulePolicy.DEFAULT
        val friday = makeIstMillis(2026, 12, 4)
        val saturday = makeIstMillis(2026, 12, 5)
        val sunday = makeIstMillis(2026, 12, 6)

        assertEquals(7 * 3600.0, policy.targetSeconds(friday), 0.01)
        assertEquals(4 * 3600.0, policy.targetSeconds(saturday), 0.01)
        assertEquals(0.0, policy.targetSeconds(sunday), 0.01)
        assertTrue(policy.isSaturday(saturday))
        assertFalse(policy.isSaturday(friday))
        assertTrue(policy.isSunday(sunday))
    }

    @Test
    fun formURLEncodingPreservesPlusAndAtSafely() {
        val encoded = KnowledgeProClient.encodeFormURLEncoded(
            listOf(
                "userName" to "jane.doe",
                "password" to "TestPass@123+a b"
            )
        )
        assertEquals("userName=jane.doe&password=TestPass%40123%2Ba+b", encoded)
    }

    @Test
    fun loginPageDetection() {
        val expiredHtml = """
            <html><body>
            <form name="loginform" method="post" action="/KnowledgePro/LoginAction.do">
            <div id="errorMessage">Session has expired, please login again.</div>
            </form>
            </body></html>
        """.trimIndent()
        assertTrue(AttendanceHtmlParser.isLoginPage(expiredHtml))

        val error = runCatching {
            AttendanceHtmlParser.parseAttendancePage(expiredHtml, 2026, 12)
        }.exceptionOrNull()
        assertTrue(error is AttendanceParseException)
        assertEquals(
            AttendanceParseErrorType.SESSION_EXPIRED,
            (error as AttendanceParseException).errorType
        )
    }

    @Test
    fun parseCurrentMonthHTML() {
        val now = makeIstMillis(2026, 12, 5, 12, 0, 0)
        val html = """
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
        """.trimIndent()

        val snapshot = AttendanceHtmlParser.parseAttendancePage(html, 2026, 12, now)
        assertEquals("1000001", snapshot.profile.employeeId)
        assertEquals("DEMO FACULTY", snapshot.profile.employeeName)
        assertEquals(1796452200000L, snapshot.serverPresentTimeMillis)
        assertEquals(3, snapshot.days.size)

        val today = snapshot.days[0]
        assertEquals("05-12-2026", today.dateString)
        assertEquals(AttendanceStatus.InProgress, today.status)
        assertEquals(1796440500000L, today.punchInMillis)
        assertTrue(abs(today.workedDurationSeconds(now) - (3 * 3600 + 15 * 60)) < 1.0)

        val ncrWinterPolicy = SchedulePolicy(winterTimingsEnabled = true)
        val expectedTargetOut = makeIstMillis(2026, 12, 5, 12, 45, 0)
        assertEquals(expectedTargetOut, today.targetPunchOutMillis(ncrWinterPolicy))
        assertFalse(today.meetsTarget(ncrWinterPolicy, nowMillis = now))

        val friday = snapshot.days[1]
        assertEquals(AttendanceStatus.Present, friday.status)
        assertEquals(7 * 3600.0 + 20 * 60.0, friday.workedDurationSeconds(now), 0.1)
        assertTrue(friday.meetsTarget(ncrWinterPolicy, nowMillis = now))
        assertTrue(abs((friday.deltaSeconds(ncrWinterPolicy, nowMillis = now) ?: 0.0) - 20 * 60.0) < 1.0)
    }

    @Test
    fun parsePreviousMonthEdgeCasesAndHiddenInputs() {
        val now = makeIstMillis(2026, 12, 5, 12, 0, 0)
        val html = """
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
        """.trimIndent()

        val hidden = AttendanceHtmlParser.extractHiddenInputs(html)
        assertEquals("viewMyAttendanceForm", hidden["formName"])
        assertEquals("2026", hidden["tempyear"])

        val snapshot = AttendanceHtmlParser.parseAttendancePage(html, 2026, 11, now)
        assertEquals(6, snapshot.days.size)
        assertEquals(AttendanceStatus.Present, snapshot.days[0].status)
        assertEquals(AttendanceStatus.Sunday, snapshot.days[1].status)
        assertEquals(AttendanceStatus.Holiday, snapshot.days[2].status)
        assertEquals(AttendanceStatus.Absent, snapshot.days[3].status)
        assertEquals(AttendanceStatus.Partial, snapshot.days[4].status)
        assertEquals(1 * 3600.0 + 45 * 60.0, snapshot.days[4].workedDurationSeconds(now), 0.1)
        assertEquals(AttendanceStatus.Absent, snapshot.days[5].status)
        assertNotNull(snapshot.days[5].outMillis)

        val stats = MonthStats.compute(snapshot.days, SchedulePolicy.DEFAULT, nowMillis = now)
        assertEquals(1, stats.presentDays)
        assertEquals(2, stats.absentDays)
        assertEquals(2, stats.holidaysAndSundays)
        assertEquals(1, stats.trackedWorkdays)
        assertEquals(1, stats.targetMetDays)
        assertEquals(9 * 3600.0 + 39 * 60.0, stats.totalWorkedSeconds, 0.1)
    }

    @Test
    fun morningAndAfternoonCountingFloors() {
        val regularPolicy = SchedulePolicy(winterTimingsEnabled = false)
        val satDate = makeIstMillis(2026, 11, 21)
        val satIn = makeIstMillis(2026, 11, 21, 7, 19, 0)
        val beforeFloor = makeIstMillis(2026, 11, 21, 7, 40, 0)
        val satOut = makeIstMillis(2026, 11, 21, 15, 51, 0)

        val earlyActiveDay = AttendanceDay(
            dateString = "21-11-2026",
            dateMillis = satDate,
            inTimeText = "07:19:00",
            outTimeText = "-",
            totalHoursText = "",
            rawStatusText = "-",
            inMillis = satIn,
            status = AttendanceStatus.InProgress
        )

        assertTrue(earlyActiveDay.isClampedToCountingFloor(regularPolicy, DayScheduleMode.STANDARD))
        assertEquals(
            makeIstMillis(2026, 11, 21, 7, 45, 0),
            earlyActiveDay.effectiveCountingStartMillis(regularPolicy, DayScheduleMode.STANDARD)
        )
        assertEquals(0.0, earlyActiveDay.workedDurationSeconds(beforeFloor, regularPolicy, DayScheduleMode.STANDARD), 0.1)
        assertEquals(
            8 * 3600.0 + 6 * 60.0,
            earlyActiveDay.workedDurationSeconds(satOut, regularPolicy, DayScheduleMode.STANDARD),
            0.1
        )
        assertEquals(
            makeIstMillis(2026, 11, 21, 11, 45, 0),
            earlyActiveDay.targetPunchOutMillis(regularPolicy, DayScheduleMode.STANDARD)
        )

        val winterPolicy = SchedulePolicy(winterTimingsEnabled = true)
        assertEquals("8:45 AM", winterPolicy.morningStartDisplay)
        assertEquals("10:15 AM", winterPolicy.morningCutoffDisplay)
        assertEquals("1:15 PM", winterPolicy.afternoonStartDisplay)

        val dec4 = makeIstMillis(2026, 12, 4)
        val dec4In = makeIstMillis(2026, 12, 4, 8, 20, 0)
        val winterMorningDay = AttendanceDay(
            dateString = "04-12-2026",
            dateMillis = dec4,
            inTimeText = "08:20:00",
            outTimeText = "-",
            totalHoursText = "",
            rawStatusText = "-",
            inMillis = dec4In,
            status = AttendanceStatus.InProgress
        )
        assertEquals(
            makeIstMillis(2026, 12, 4, 8, 45, 0),
            winterMorningDay.effectiveCountingStartMillis(winterPolicy, DayScheduleMode.STANDARD)
        )
        assertEquals(
            makeIstMillis(2026, 12, 4, 15, 45, 0),
            winterMorningDay.targetPunchOutMillis(winterPolicy, DayScheduleMode.STANDARD)
        )
        assertFalse(winterMorningDay.isAfterMorningCutoff(winterPolicy, DayScheduleMode.STANDARD))
    }

    @Test
    fun payPeriodCalculationAndAbsenceBudget() {
        val dec6 = makeIstMillis(2026, 12, 6, 10, 0, 0)
        val currentPeriod = PayPeriodIdentifier.current(dec6)
        assertEquals(PayPeriodIdentifier(2026, 12), currentPeriod)
        assertEquals(PayPeriodIdentifier(2026, 12), PayPeriodIdentifier.current(makeIstMillis(2026, 11, 28, 10, 0, 0)))
        assertEquals(PayPeriodIdentifier(2026, 11), PayPeriodIdentifier.current(makeIstMillis(2026, 11, 27, 10, 0, 0)))

        val holidays = HolidayCatalog.defaultEntries().associateBy { it.dateString }.toMutableMap()
        val workedDates = listOf(
            "28-11-2026" to makeIstMillis(2026, 11, 28),
            "30-11-2026" to makeIstMillis(2026, 11, 30),
            "01-12-2026" to makeIstMillis(2026, 12, 1),
            "02-12-2026" to makeIstMillis(2026, 12, 2),
            "03-12-2026" to makeIstMillis(2026, 12, 3),
            "04-12-2026" to makeIstMillis(2026, 12, 4),
            "05-12-2026" to makeIstMillis(2026, 12, 5)
        )
        val records = workedDates.associate { (str, ms) ->
            str to AttendanceDay(
                dateString = str,
                dateMillis = ms,
                inTimeText = "09:00:00",
                outTimeText = "17:00:00",
                totalHoursText = "08:00:00",
                rawStatusText = "Present",
                inMillis = ms + 9 * 3600_000L,
                outMillis = ms + 17 * 3600_000L,
                reportedDurationSeconds = 8 * 3600.0,
                status = AttendanceStatus.Present
            )
        }

        val eval = PayPeriodCalculator.evaluate(
            period = currentPeriod,
            recordsByDate = records,
            holidaysByDate = holidays,
            overridesByDate = emptyMap(),
            targetPercentage = 0.85,
            referenceNowMillis = dec6
        )

        assertEquals(6.0, eval.earnedSoFarWeight, 0.001)
        assertEquals(6.0, eval.elapsedScheduledWeight, 0.001)
        assertEquals(21.0, eval.totalScheduledWeight, 0.001)
        assertEquals(5, eval.excludedSundays)
        assertEquals(1, eval.excludedHolidays)
        assertEquals(1, eval.excludedThirdSaturdays)
        assertEquals(3.15, eval.remainingLeaveBudgetWeight, 0.001)
        assertEquals(3, eval.maxRemainingFullWeekdays)
        assertEquals(6, eval.maxRemainingHalfDays)

        for (d in listOf("23-12-2026", "24-12-2026", "26-12-2026")) {
            holidays[d] = holidays.getValue(d).copy(isEnabled = true)
        }
        val evalWithBreak = PayPeriodCalculator.evaluate(
            period = currentPeriod,
            recordsByDate = records,
            holidaysByDate = holidays,
            overridesByDate = emptyMap(),
            targetPercentage = 0.85,
            referenceNowMillis = dec6
        )
        assertEquals(18.5, evalWithBreak.totalScheduledWeight, 0.001)
        assertEquals(4, evalWithBreak.excludedHolidays)

        // Converting a Saturday (e.g. 3rd Saturday Dec 19) to Full Day weights it as 1.0 / 1.0 in Pay Period.
        val dec19 = makeIstMillis(2026, 12, 19)
        val decRecords = records + ("19-12-2026" to AttendanceDay(
            dateString = "19-12-2026",
            dateMillis = dec19,
            inTimeText = "09:09:00",
            outTimeText = "17:11:00",
            totalHoursText = "08:02:00",
            rawStatusText = "Present",
            inMillis = dec19 + 9 * 3600_000L + 9 * 60_000L,
            outMillis = dec19 + 17 * 3600_000L + 11 * 60_000L,
            reportedDurationSeconds = 8 * 3600.0 + 120.0,
            status = AttendanceStatus.Present
        ))
        val satDefaultEval = PayPeriodCalculator.evaluate(
            period = currentPeriod,
            recordsByDate = decRecords,
            holidaysByDate = holidays,
            overridesByDate = emptyMap(),
            targetPercentage = 0.85,
            referenceNowMillis = dec19
        )
        val satFullEval = PayPeriodCalculator.evaluate(
            period = currentPeriod,
            recordsByDate = decRecords,
            holidaysByDate = holidays,
            overridesByDate = emptyMap(),
            fullDaySaturdayDates = setOf("19-12-2026"),
            targetPercentage = 0.85,
            referenceNowMillis = dec19
        )
        val rowDefault = satDefaultEval.days.first { it.dateString == "19-12-2026" }
        val rowFull = satFullEval.days.first { it.dateString == "19-12-2026" }
        assertFalse(rowDefault.isFullDaySaturday)
        assertEquals(0.5, rowDefault.scheduledWeight, 0.001)
        assertTrue(rowFull.isFullDaySaturday)
        assertEquals(1.0, rowFull.scheduledWeight, 0.001)
        assertEquals(1.0, rowFull.earnedSoFarWeight, 0.001)
    }

    @Test
    fun autoRetrySafetyClassification() {
        assertTrue(KnowledgeProException.NetworkFailure("timeout").isRetryableNetworkError)
        assertFalse(KnowledgeProException.NetworkFailure("timeout").isAuthBlocker)

        assertFalse(KnowledgeProException.InvalidCredentials("bad").isRetryableNetworkError)
        assertTrue(KnowledgeProException.InvalidCredentials("bad").isAuthBlocker)

        assertFalse(KnowledgeProException.AlreadyLoggedInElsewhere.isRetryableNetworkError)
        assertTrue(KnowledgeProException.AlreadyLoggedInElsewhere.isAuthBlocker)

        assertFalse(KnowledgeProException.AccountLocked("locked").isRetryableNetworkError)
        assertTrue(KnowledgeProException.AccountLocked("locked").isAuthBlocker)
    }

    @Test
    fun releaseVersionComparisonAndApkDecoding() {
        assertTrue(AppVersionUtils.isNewerVersion("v1.1.1", "1.1.0"))
        assertTrue(AppVersionUtils.isNewerVersion("1.2.0", "v1.1.10"))
        assertFalse(AppVersionUtils.isNewerVersion("v1.1.0", "1.1.0"))
        assertFalse(AppVersionUtils.isNewerVersion("1.0.9", "1.1.0"))

        val releaseJson = """
            {
              "tag_name": "v1.1.11",
              "name": "KP Attendance v1.1.11",
              "body": "Android release support",
              "html_url": "https://github.com/ongkiii/KPAttendance/releases/tag/v1.1.11",
              "assets": [
                {
                  "name": "KPAttendance-v1.1.11-macOS.zip",
                  "size": 1900000,
                  "browser_download_url": "https://github.com/ongkiii/KPAttendance/releases/download/v1.1.11/KPAttendance-v1.1.11-macOS.zip"
                },
                {
                  "name": "KPAttendance-v1.1.11-unsigned.ipa",
                  "size": 2400000,
                  "browser_download_url": "https://github.com/ongkiii/KPAttendance/releases/download/v1.1.11/KPAttendance-v1.1.11-unsigned.ipa"
                },
                {
                  "name": "KPAttendance-v1.1.11.apk",
                  "size": 5200000,
                  "browser_download_url": "https://github.com/ongkiii/KPAttendance/releases/download/v1.1.11/KPAttendance-v1.1.11.apk"
                }
              ]
            }
        """.trimIndent()
        val decoded = lenientJson.decodeFromString<GitHubReleaseInfo>(releaseJson)
        assertEquals("KPAttendance-v1.1.11.apk", decoded.apkDownloadUrl?.substringAfterLast('/'))
        assertEquals("KPAttendance-v1.1.11-unsigned.ipa", decoded.ipaDownloadUrl?.substringAfterLast('/'))
        assertEquals("KPAttendance-v1.1.11-macOS.zip", decoded.macDownloadUrl?.substringAfterLast('/'))
    }

    @Test
    fun sharedPunchSnapshotRoundTrip() {
        val now = makeIstMillis(2026, 12, 7, 12, 0, 0)
        val start = makeIstMillis(2026, 12, 7, 8, 45, 0)
        val targetOut = makeIstMillis(2026, 12, 7, 15, 45, 0)
        val snapshot = SharedPunchSnapshot(
            employeeName = "DEMO FACULTY",
            employeeId = "1000001",
            dateString = "07-12-2026",
            statusLabel = "Active",
            isActivePunch = true,
            isOffDay = false,
            isSaturday = false,
            winterTimingsEnabled = true,
            inMillis = start,
            effectiveStartMillis = start,
            targetOutMillis = targetOut,
            targetSeconds = 7 * 3600.0,
            payPeriodCurrentPct = 95.2,
            payPeriodProjectedPct = 95.2,
            payPeriodLeaveBudgetDays = 3.1,
            payPeriodTitle = "28 Nov – 27 Dec 2026",
            syncedAtMillis = now
        )
        val encoded = Json.encodeToString(snapshot)
        val decoded = Json.decodeFromString<SharedPunchSnapshot>(encoded)
        assertEquals(snapshot, decoded)
        assertEquals(3 * 3600.0 + 15 * 60.0, decoded.workedDurationSeconds(now), 0.1)
    }

    @Test
    fun esproAttendanceParserRowsAndRefresh() {
        val now = makeIstMillis(2026, 12, 7, 13, 30, 0)
        val json = """
            [
              {"attendanceDate":"07-Dec-2026","inTime":"08:50:00","outTime":"-","totalHours":"-","statusName":"Present"},
              {"attendanceDate":"06-Dec-2026","inTime":"11:28:00","outTime":"17:15:00","totalHours":"05:47:00","statusName":"Sunday"},
              {"attendanceDate":"05-Dec-2026","inTime":"08:21:00","outTime":"12:46:00","totalHours":"04:01:00","statusName":"Present"},
              {"attendanceDate":"04-Nov-2026","inTime":null,"outTime":"15:57:00","totalHours":"00:00:00","statusName":"Absent"},
              {"attendanceDate":"01-Nov-2026","inTime":null,"outTime":null,"totalHours":null,"statusName":"Holiday"}
            ]
        """.trimIndent()
        val days = ESProAttendanceParser.parseAttendanceRows(json, now)
        assertEquals(5, days.size)
        assertEquals(AttendanceStatus.InProgress, days.first { it.dateString == "07-12-2026" }.status)
        assertEquals(AttendanceStatus.Sunday, days.first { it.dateString == "06-12-2026" }.status)
        assertEquals(AttendanceStatus.Present, days.first { it.dateString == "05-12-2026" }.status)
        assertEquals(AttendanceStatus.Absent, days.first { it.dateString == "04-11-2026" }.status)
        assertEquals(AttendanceStatus.Holiday, days.first { it.dateString == "01-11-2026" }.status)

        val (tok1, rt1) = ESProAttendanceParser.parseRefreshTokenResponse("""{"token":"jwt.header.sig"}""")
        assertEquals("jwt.header.sig", tok1)
        assertNull(rt1)

        val (tok2, rt2) = ESProAttendanceParser.parseRefreshTokenResponse("""{"data":{"token":"jwt2","refreshToken":"rt2"}}""")
        assertEquals("jwt2", tok2)
        assertEquals("rt2", rt2)

        val err = runCatching {
            ESProAttendanceParser.parseRefreshTokenResponse("""{"success":false,"message":"Session expired"}""")
        }.exceptionOrNull()
        assertTrue(err is ESProException.SessionExpired)
    }

    @Test
    fun `saturday converted to full day requires 7h and updates target out`() {
        val policy = SchedulePolicy.DEFAULT
        val satStart = IstTime.startOfDayMillis(
            LocalDateTime.of(2026, 12, 19, 0, 0).atZone(IstTime.zoneId).toInstant().toEpochMilli()
        )
        val inMs = LocalDateTime.of(2026, 12, 19, 9, 10).atZone(IstTime.zoneId).toInstant().toEpochMilli()
        val checkMs = LocalDateTime.of(2026, 12, 19, 15, 30).atZone(IstTime.zoneId).toInstant().toEpochMilli()

        assertTrue(policy.isSaturday(satStart))
        assertEquals(4 * 3600.0, policy.targetSeconds(satStart, DayScheduleMode.STANDARD), 0.01)
        assertEquals(7 * 3600.0, policy.targetSeconds(satStart, DayScheduleMode.FULL_DAY), 0.01)
        assertEquals(listOf(DayScheduleMode.STANDARD, DayScheduleMode.FULL_DAY), policy.availableModes(satStart))
        assertEquals(DayScheduleMode.FULL_DAY, policy.resolvedMode(DayScheduleMode.FULL_DAY, satStart))
        assertEquals(DayScheduleMode.STANDARD, policy.resolvedMode(DayScheduleMode.FORENOON_HALF_DAY, satStart))

        val satDay = AttendanceDay(
            dateString = "19-12-2026",
            dateMillis = satStart,
            inTimeText = "09:10:00",
            outTimeText = "-",
            totalHoursText = "",
            rawStatusText = "-",
            inMillis = inMs,
            outMillis = null,
            reportedDurationSeconds = null,
            status = AttendanceStatus.InProgress
        )

        assertTrue(satDay.meetsTarget(policy, DayScheduleMode.STANDARD, checkMs))
        assertFalse(satDay.meetsTarget(policy, DayScheduleMode.FULL_DAY, checkMs))
        val expectedOutMs = LocalDateTime.of(2026, 12, 19, 16, 10).atZone(IstTime.zoneId).toInstant().toEpochMilli()
        assertEquals(expectedOutMs, satDay.targetPunchOutMillis(policy, DayScheduleMode.FULL_DAY))
        assertEquals(-(40 * 60.0), satDay.deltaSeconds(policy, DayScheduleMode.FULL_DAY, checkMs)!!, 0.01)
    }

    @Test
    fun `custom campus punch in timings and optional NCR winter shift`() {
        assertFalse(SchedulePolicy.DEFAULT.winterTimingsEnabled)
        assertEquals("7:45 AM", SchedulePolicy.DEFAULT.morningStartDisplay)
        assertEquals("2:45 PM – 4:15 PM", SchedulePolicy.DEFAULT.fullDayOutWindowDisplay)

        val campusPolicy = SchedulePolicy(
            winterTimingsEnabled = false,
            morningStartMinutesFromMidnight = 8 * 60 + 30,
            morningCutoffMinutesFromMidnight = 9 * 60 + 30,
            afternoonStartMinutesFromMidnight = 13 * 60
        )
        assertEquals("8:30 AM", campusPolicy.morningStartDisplay)
        assertEquals("9:30 AM", campusPolicy.morningCutoffDisplay)
        assertEquals("1:00 PM", campusPolicy.afternoonStartDisplay)
        assertEquals("3:30 PM – 4:30 PM", campusPolicy.fullDayOutWindowDisplay)

        val monStart = makeIstMillis(2026, 12, 14)
        val earlyDay = AttendanceDay(
            dateString = "14-12-2026",
            dateMillis = monStart,
            inTimeText = "08:10:00",
            outTimeText = "-",
            totalHoursText = "",
            rawStatusText = "-",
            inMillis = makeIstMillis(2026, 12, 14, 8, 10, 0),
            status = AttendanceStatus.InProgress
        )
        assertTrue(earlyDay.isClampedToCountingFloor(campusPolicy, DayScheduleMode.STANDARD))
        assertEquals(
            makeIstMillis(2026, 12, 14, 8, 30, 0),
            earlyDay.effectiveCountingStartMillis(campusPolicy, DayScheduleMode.STANDARD)
        )
        assertEquals(
            makeIstMillis(2026, 12, 14, 15, 30, 0),
            earlyDay.targetPunchOutMillis(campusPolicy, DayScheduleMode.STANDARD)
        )

        val ncrWinter = campusPolicy.copy(winterTimingsEnabled = true)
        assertEquals("9:30 AM", ncrWinter.morningStartDisplay)
        assertEquals("10:30 AM", ncrWinter.morningCutoffDisplay)
        assertEquals("2:00 PM", ncrWinter.afternoonStartDisplay)
    }

    @Test
    fun `work diary backfills missing saturday out time when attendance table shows dash`() {
        val now = makeIstMillis(2026, 12, 19, 20, 30, 0)
        val attnHtml = """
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
        """.trimIndent()

        val workDiaryHtml = """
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
        """.trimIndent()

        val rawSnap = AttendanceHtmlParser.parseAttendancePage(attnHtml, 2026, 12, now)
        assertEquals(AttendanceStatus.InProgress, rawSnap.days[0].status)
        assertTrue(AttendanceHtmlParser.needsWorkDiaryOutTimeBackfill(rawSnap, now))

        val diaryEntries = AttendanceHtmlParser.parseWorkDiaryPunchTimes(workDiaryHtml)
        val expectedOut = makeIstMillis(2026, 12, 19, 17, 11, 0)
        assertEquals(expectedOut, diaryEntries["19-12-2026"]?.outMillis)

        val merged = AttendanceHtmlParser.mergeWorkDiaryPunchTimes(rawSnap, diaryEntries)
        val sat = merged.days[0]
        assertEquals(AttendanceStatus.Present, sat.status)
        assertEquals("17:11:00", sat.outTimeText)
        assertEquals(expectedOut, sat.outMillis)
        assertEquals(8 * 3600.0 + 2 * 60.0, sat.workedDurationSeconds(now, SchedulePolicy.DEFAULT), 0.1)
        assertFalse(AttendanceHtmlParser.needsWorkDiaryOutTimeBackfill(merged, now))

        val inOnlyHtml = """
            <html><body><table><tr>
              <td id=satTd><div>In : 09:09 AM</div><div id=saturdayDate>19/12/2026</div><div>Saturday</div></td>
            </tr></table></body></html>
        """.trimIndent()
        val stillOpen = AttendanceHtmlParser.mergeWorkDiaryPunchTimes(
            rawSnap,
            AttendanceHtmlParser.parseWorkDiaryPunchTimes(inOnlyHtml)
        )
        assertEquals(AttendanceStatus.InProgress, stillOpen.days[0].status)
        assertEquals(null, stillOpen.days[0].outMillis)
    }

    @Test
    fun configurablePayPeriodCycleRangeSupportsBgrAndCalendarMonth() {
        assertEquals(28, PayPeriodIdentifier.DEFAULT_CYCLE_START_DAY)
        assertEquals("28th → 27th", PayPeriodIdentifier(2026, 12).cycleRangeDisplay)

        // Bangalore (BGR) 21st -> 20th cycle
        val dec20 = makeIstMillis(2026, 12, 20, 18, 0, 0)
        val bgrDec = PayPeriodIdentifier.current(dec20, cycleStartDay = 21)
        assertEquals(PayPeriodIdentifier(2026, 12, 21), bgrDec)
        assertEquals(2026 to 11, bgrDec.startYearMonth)
        assertEquals("21 Nov – 20 Dec 2026", bgrDec.displayTitle)
        assertEquals("21st → 20th", bgrDec.cycleRangeDisplay)

        val dec21 = makeIstMillis(2026, 12, 21, 9, 0, 0)
        val bgrJan = PayPeriodIdentifier.current(dec21, cycleStartDay = 21)
        assertEquals(PayPeriodIdentifier(2027, 1, 21), bgrJan)
        assertEquals(2026 to 12, bgrJan.startYearMonth)
        assertEquals(bgrDec, bgrJan.stepped(-1))

        val eval = PayPeriodCalculator.evaluate(
            period = bgrDec,
            recordsByDate = emptyMap(),
            holidaysByDate = emptyMap(),
            overridesByDate = emptyMap(),
            referenceNowMillis = dec20
        )
        assertEquals(30, eval.days.size)
        assertEquals("21-11-2026", eval.days.first().dateString)
        assertEquals("20-12-2026", eval.days.last().dateString)

        // Calendar month (1st -> Month End)
        val febNonLeap = PayPeriodIdentifier(2026, 2, cycleStartDay = 1)
        assertEquals(2026 to 2, febNonLeap.startYearMonth)
        assertEquals(28, febNonLeap.endLocalDate.dayOfMonth)
        assertEquals("1st → Month End", febNonLeap.cycleRangeDisplay)

        val febLeap = PayPeriodIdentifier(2024, 2, cycleStartDay = 1)
        assertEquals(29, febLeap.endLocalDate.dayOfMonth)

        assertEquals(1, PayPeriodIdentifier.sanitizeStartDay(0))
        assertEquals(28, PayPeriodIdentifier.sanitizeStartDay(31))
    }

    @Test
    fun threeHalfDaysEqualOneFullRuleMatchesNcrDecScenario() {
        val period = PayPeriodIdentifier(2026, 12, cycleStartDay = 28)
        val refNow = makeIstMillis(2026, 12, 28, 10, 0, 0)
        val holidays = HolidayCatalog.defaultEntries().associateBy { it.dateString }.toMutableMap()
        for (d in listOf("23-12-2026", "24-12-2026", "26-12-2026")) {
            holidays[d]?.let { holidays[d] = it.copy(isEnabled = true) }
        }
        holidays["14-12-2026"] = HolidayEntry("14-12-2026", "Portal Holiday", HolidayKind.CUSTOM, true)

        val records = mutableMapOf<String, AttendanceDay>()
        var cursor = period.startLocalDate
        val end = period.endLocalDate
        while (!cursor.isAfter(end)) {
            val ms = IstTime.startOfDayMillis(cursor)
            val ds = IstTime.formatDdMmYyyy(ms)
            if (ds in setOf("14-12-2026", "23-12-2026", "24-12-2026", "25-12-2026", "26-12-2026")) {
                cursor = cursor.plusDays(1)
                continue
            }
            val isAbsent = ds == "01-12-2026" || ds == "02-12-2026" || ds == "05-12-2026"
            records[ds] = AttendanceDay(
                dateString = ds,
                dateMillis = ms,
                inTimeText = if (isAbsent) "Absent" else "09:00:00",
                outTimeText = if (isAbsent) "Absent" else "16:30:00",
                totalHoursText = if (isAbsent) "" else "07:30:00",
                rawStatusText = if (isAbsent) "Absent" else "Present",
                inMillis = null,
                outMillis = null,
                reportedDurationSeconds = if (isAbsent) null else 7.5 * 3600.0,
                status = if (isAbsent) AttendanceStatus.Absent else AttendanceStatus.Present
            )
            cursor = cursor.plusDays(1)
        }

        val standardEval = PayPeriodCalculator.evaluate(
            period = period,
            recordsByDate = records,
            holidaysByDate = holidays,
            overridesByDate = emptyMap(),
            halfDayDates = setOf("03-12-2026"),
            fullDaySaturdayDates = setOf("19-12-2026"),
            targetPercentage = 0.85,
            threeHalfDaysEqualOneFull = false,
            referenceNowMillis = refNow
        )
        assertEquals(18.5, standardEval.totalScheduledWeight, 1e-6)
        assertEquals(3.0, standardEval.absenceUsedSoFarWeight, 1e-6)
        assertFalse(standardEval.isProjectedSafe)

        val threeHalfEval = PayPeriodCalculator.evaluate(
            period = period,
            recordsByDate = records,
            holidaysByDate = holidays,
            overridesByDate = emptyMap(),
            halfDayDates = setOf("03-12-2026"),
            fullDaySaturdayDates = setOf("19-12-2026"),
            targetPercentage = 0.85,
            threeHalfDaysEqualOneFull = true,
            referenceNowMillis = refNow
        )
        assertEquals(18.5, threeHalfEval.totalScheduledWeight, 1e-6)
        assertEquals(2.0 + 2.0 / 3.0, threeHalfEval.absenceUsedSoFarWeight, 1e-6)
        assertTrue(threeHalfEval.isProjectedSafe)
        assertEquals(1.0 / 3.0, threeHalfEval.halfDayLeaveUnitWeight, 1e-6)
    }
}
