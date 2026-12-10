package com.angkit.kpattendance.core.network

import com.angkit.kpattendance.core.model.AttendanceDataSource
import com.angkit.kpattendance.core.model.AttendanceDay
import com.angkit.kpattendance.core.model.AttendanceSnapshot
import com.angkit.kpattendance.core.model.AttendanceStatus
import com.angkit.kpattendance.core.model.ESProSession
import com.angkit.kpattendance.core.model.EmployeeProfile
import com.angkit.kpattendance.core.util.IstTime
import com.angkit.kpattendance.core.util.TimeFormatting
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.decodeFromJsonElement
import kotlinx.serialization.json.put
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import java.io.IOException
import java.time.LocalDate
import java.time.LocalDateTime
import java.time.format.DateTimeFormatter
import java.util.Locale
import java.util.concurrent.TimeUnit

enum class ESProDuration(val queryValue: String) {
    CURRENT_MONTH("CURRENTMONTH"),
    LAST_THIRTY_DAYS("STARTTHIRTYDAYS"),
    PREVIOUS_SALARY_MONTH("PREVIOUSSALARYMONTH")
}

sealed class ESProException(message: String) : Exception(message) {
    data object NotConfigured : ESProException("ESPro backup session is not connected yet.")
    data object SessionExpired : ESProException(
        "ESPro backup session expired. Reconnect ESPro in Settings to refresh fallback access."
    )
    class MonthOutsideWindow(year: Int, monthIndex: Int) : ESProException(
        String.format(
            Locale.US,
            "ESPro backup only covers recent cycles (%02d/%04d is outside its reporting window).",
            monthIndex,
            year
        )
    )
    class NetworkFailure(detail: String) : ESProException("ESPro network error: $detail")
    class UnexpectedResponse(detail: String) : ESProException("Unexpected ESPro response: $detail")
}

object ESProAttendanceParser {
    @Serializable
    private data class RawRow(
        val attendanceDate: String? = null,
        val inTime: String? = null,
        val outTime: String? = null,
        val totalHours: String? = null,
        val statusName: String? = null
    )

    @Serializable
    private data class Envelope(
        val success: Boolean? = null,
        val status: String? = null,
        val message: String? = null,
        val errorMsg: String? = null,
        val data: List<RawRow>? = null
    )

    @Serializable
    private data class RefreshResponse(
        val token: String? = null,
        val refreshToken: String? = null,
        val success: Boolean? = null,
        val message: String? = null,
        val data: RefreshNested? = null
    )

    @Serializable
    private data class RefreshNested(
        val token: String? = null,
        val refreshToken: String? = null
    )

    private val json = Json {
        ignoreUnknownKeys = true
        isLenient = true
    }

    private val inputDateFormatters = listOf(
        DateTimeFormatter.ofPattern("dd-MMM-yyyy", Locale.US),
        DateTimeFormatter.ofPattern("dd-MM-yyyy", Locale.US),
        DateTimeFormatter.ofPattern("yyyy-MM-dd", Locale.US)
    )

    private val dateTimeSecondsFormatter = DateTimeFormatter.ofPattern("dd-MM-yyyy HH:mm:ss", Locale.US)
    private val dateTimeMinutesFormatter = DateTimeFormatter.ofPattern("dd-MM-yyyy HH:mm", Locale.US)
    private val dashOnlyRegex = Regex("^-+$")
    private val timeRegex = Regex("^\\d{1,2}:\\d{2}(:\\d{2})?$")

    private fun cleanField(raw: String?): String {
        val trimmed = raw?.trim().orEmpty()
        if (trimmed.isEmpty() || trimmed == "—" || dashOnlyRegex.matches(trimmed)) {
            return ""
        }
        return trimmed
    }

    private fun parseDate(raw: String): LocalDate? {
        for (fmt in inputDateFormatters) {
            val parsed = runCatching { LocalDate.parse(raw, fmt) }.getOrNull()
            if (parsed != null) return parsed
        }
        return null
    }

    private fun parseTimeMillis(dateString: String, timeText: String): Long? {
        if (timeText.isEmpty() || !timeRegex.matches(timeText)) return null
        val combined = "$dateString $timeText"
        val ldt = runCatching { LocalDateTime.parse(combined, dateTimeSecondsFormatter) }.getOrNull()
            ?: runCatching { LocalDateTime.parse(combined, dateTimeMinutesFormatter) }.getOrNull()
            ?: return null
        return ldt.atZone(IstTime.zoneId).toInstant().toEpochMilli()
    }

    fun parseRefreshTokenResponse(rawJson: String): Pair<String, String?> {
        val decoded = try {
            json.decodeFromString<RefreshResponse>(rawJson)
        } catch (_: Throwable) {
            throw ESProException.UnexpectedResponse("Unable to decode ESPro token refresh response.")
        }

        if (decoded.success == false) {
            throw ESProException.SessionExpired
        }
        val newToken = cleanField(decoded.token ?: decoded.data?.token)
        if (newToken.isEmpty()) {
            throw ESProException.SessionExpired
        }
        val nextRefresh = cleanField(decoded.refreshToken ?: decoded.data?.refreshToken)
        return newToken to nextRefresh.ifEmpty { null }
    }

    fun parseAttendanceRows(
        rawJson: String,
        referenceNowMillis: Long = IstTime.nowMillis()
    ): List<AttendanceDay> {
        val rows: List<RawRow> = try {
            when (val element = json.parseToJsonElement(rawJson)) {
                is JsonArray -> json.decodeFromJsonElement<List<RawRow>>(element)
                is JsonObject -> {
                    val envelope = json.decodeFromJsonElement<Envelope>(element)
                    if (envelope.success == false || envelope.status?.uppercase(Locale.US) == "ERROR") {
                        val msg = cleanField(envelope.message ?: envelope.errorMsg)
                        val lower = msg.lowercase(Locale.US)
                        if (lower.contains("token") ||
                            lower.contains("unauth") ||
                            lower.contains("expired") ||
                            lower.contains("denied")
                        ) {
                            throw ESProException.SessionExpired
                        }
                        throw ESProException.UnexpectedResponse(
                            msg.ifEmpty { "ESPro returned an error response." }
                        )
                    }
                    envelope.data
                        ?: throw ESProException.UnexpectedResponse("ESPro response did not include attendance rows.")
                }
                else -> throw ESProException.UnexpectedResponse("Unrecognized JSON payload from ESPro attendance API.")
            }
        } catch (e: ESProException) {
            throw e
        } catch (_: Throwable) {
            throw ESProException.UnexpectedResponse("Unrecognized JSON payload from ESPro attendance API.")
        }

        val todayDate = IstTime.localDate(referenceNowMillis)
        val dedupedByDate = LinkedHashMap<String, AttendanceDay>()

        for (row in rows) {
            val rawDate = cleanField(row.attendanceDate)
            if (rawDate.isEmpty()) continue
            val localDate = parseDate(rawDate) ?: continue
            val dayDateMillis = IstTime.startOfDayMillis(localDate)
            val normalizedDateStr = IstTime.formatDdMmYyyy(dayDateMillis)

            val inText = cleanField(row.inTime)
            val outText = cleanField(row.outTime)
            val totalHoursRaw = cleanField(row.totalHours)
            val rawStatus = cleanField(row.statusName)

            val inMillis = parseTimeMillis(normalizedDateStr, inText)
            val outMillis = parseTimeMillis(normalizedDateStr, outText)
            val isToday = (localDate == todayDate)
            val status = classifyStatus(
                inMillis = inMillis,
                outMillis = outMillis,
                rawStatus = rawStatus,
                isToday = isToday
            )

            val reportedDuration: Double? = if (status == AttendanceStatus.InProgress) {
                null
            } else {
                val parsed = TimeFormatting.parseHMSDuration(totalHoursRaw)
                if (parsed == null || (parsed == 0.0 && outMillis == null)) null else parsed
            }

            dedupedByDate[normalizedDateStr] = AttendanceDay(
                dateString = normalizedDateStr,
                dateMillis = dayDateMillis,
                inTimeText = inText.ifEmpty { "-" },
                outTimeText = outText.ifEmpty { "-" },
                totalHoursText = totalHoursRaw.ifEmpty { "-" },
                rawStatusText = rawStatus.ifEmpty { status.label },
                inMillis = inMillis,
                outMillis = outMillis,
                reportedDurationSeconds = reportedDuration,
                punchInMillis = null,
                status = status
            )
        }

        return dedupedByDate.values.sortedByDescending { it.dateMillis }
    }

    private fun classifyStatus(
        inMillis: Long?,
        outMillis: Long?,
        rawStatus: String,
        isToday: Boolean
    ): AttendanceStatus {
        val lower = rawStatus.lowercase(Locale.US)
        if (lower.contains("sunday")) return AttendanceStatus.Sunday
        if (lower.contains("holiday")) return AttendanceStatus.Holiday
        if (lower.contains("absent")) return AttendanceStatus.Absent
        if (inMillis != null && outMillis == null) {
            return if (isToday) AttendanceStatus.InProgress else AttendanceStatus.Partial
        }
        if (lower.contains("present") || lower.contains("late")) return AttendanceStatus.Present
        if (inMillis != null && outMillis != null) return AttendanceStatus.Present
        if (rawStatus.isNotEmpty()) return AttendanceStatus.Other(rawStatus)
        return AttendanceStatus.Absent
    }
}

class ESProClient(
    baseClient: OkHttpClient? = null,
    private val retryDelaysMillis: List<Long> = listOf(400L, 1_200L)
) {
    private val httpClient: OkHttpClient = (baseClient?.newBuilder() ?: OkHttpClient.Builder())
        .connectTimeout(25, TimeUnit.SECONDS)
        .readTimeout(25, TimeUnit.SECONDS)
        .callTimeout(45, TimeUnit.SECONDS)
        .build()

    private val refreshMutex = Mutex()
    private var lastRefreshed: LastRefreshEntry? = null

    private data class LastRefreshEntry(
        val accessToken: String,
        val refreshToken: String,
        val refreshed: ESProSession,
        val timestampMillis: Long
    )

    suspend fun refreshAccessToken(esproSession: ESProSession): ESProSession = withContext(Dispatchers.IO) {
        val refreshToken = esproSession.refreshToken.trim()
        if (refreshToken.isEmpty()) throw ESProException.SessionExpired
        val accessToken = esproSession.token.trim()

        refreshMutex.withLock {
            val nowMs = IstTime.nowMillis()
            lastRefreshed?.let { cached ->
                if (cached.accessToken == accessToken &&
                    cached.refreshToken == refreshToken &&
                    (nowMs - cached.timestampMillis) in 0 until 60_000L
                ) {
                    return@withContext cached.refreshed
                }
            }

            val payload = buildJsonObject { put("refreshToken", refreshToken) }.toString()
            val request = Request.Builder()
                .url("${API_BASE_URL}Public/Security/refresh")
                .post(payload.toRequestBody("application/json;charset=UTF-8".toMediaType()))
                .applyCommonApiHeaders(accessToken, esproSession.campusIds)
                .build()

            val (code, bodyText) = executeRequest(request)
            if (code == 400 || code == 401 || code == 403) throw ESProException.SessionExpired
            if (code in TRANSIENT_GATEWAY_CODES) {
                throw ESProException.UnexpectedResponse(
                    "ESPro server is temporarily unavailable (HTTP $code gateway error while refreshing ESPro session)."
                )
            }
            if (code !in 200..299) {
                throw ESProException.UnexpectedResponse("HTTP $code while refreshing ESPro session.")
            }
            val (newToken, nextRefresh) = ESProAttendanceParser.parseRefreshTokenResponse(bodyText)
            val updated = esproSession.copy(
                token = newToken,
                refreshToken = nextRefresh ?: esproSession.refreshToken,
                capturedAtMillis = IstTime.nowMillis()
            )
            lastRefreshed = LastRefreshEntry(accessToken, refreshToken, updated, IstTime.nowMillis())
            updated
        }
    }

    suspend fun fetchDuration(
        duration: ESProDuration,
        esproSession: ESProSession,
        referenceNowMillis: Long = IstTime.nowMillis()
    ): Pair<List<AttendanceDay>, ESProSession> =
        try {
            val days = fetchDurationOnce(duration, esproSession, referenceNowMillis)
            days to esproSession
        } catch (_: ESProException.SessionExpired) {
            val refreshed = refreshAccessToken(esproSession)
            val days = fetchDurationOnce(duration, refreshed, referenceNowMillis)
            days to refreshed
        }

    suspend fun fetchSyncBundle(
        selectedYear: Int,
        selectedMonthIndex: Int,
        esproSession: ESProSession,
        fallbackProfile: EmployeeProfile? = null,
        referenceNowMillis: Long = IstTime.nowMillis()
    ): Triple<AttendanceSnapshot, AttendanceSnapshot, ESProSession> {
        val today = IstTime.localDate(referenceNowMillis)
        val curYear = today.year
        val curMonth = today.monthValue

        val (byDate, updatedSession) = fetchMergedRecentDays(esproSession, referenceNowMillis)
        val resolvedProfile = resolveProfile(updatedSession, fallbackProfile)
        val allDays = byDate.values

        val currentMonthDays = allDays
            .filter {
                val ld = IstTime.localDate(it.dateMillis)
                ld.year == curYear && ld.monthValue == curMonth
            }
            .sortedByDescending { it.dateMillis }

        val currentSnap = AttendanceSnapshot(
            profile = resolvedProfile,
            days = currentMonthDays,
            serverPresentTimeMillis = null,
            fetchedAtMillis = referenceNowMillis,
            year = curYear,
            monthIndex = curMonth,
            source = AttendanceDataSource.ESPRO_FALLBACK
        )

        if (selectedYear == curYear && selectedMonthIndex == curMonth) {
            return Triple(currentSnap, currentSnap, updatedSession)
        }

        val selectedDays = allDays
            .filter {
                val ld = IstTime.localDate(it.dateMillis)
                ld.year == selectedYear && ld.monthValue == selectedMonthIndex
            }
            .sortedByDescending { it.dateMillis }

        if (selectedDays.isEmpty()) {
            throw ESProException.MonthOutsideWindow(selectedYear, selectedMonthIndex)
        }

        val selectedSnap = AttendanceSnapshot(
            profile = resolvedProfile,
            days = selectedDays,
            serverPresentTimeMillis = null,
            fetchedAtMillis = referenceNowMillis,
            year = selectedYear,
            monthIndex = selectedMonthIndex,
            source = AttendanceDataSource.ESPRO_FALLBACK
        )
        return Triple(selectedSnap, currentSnap, updatedSession)
    }

    suspend fun fetchRecentWindowSnapshots(
        esproSession: ESProSession,
        fallbackProfile: EmployeeProfile? = null,
        referenceNowMillis: Long = IstTime.nowMillis()
    ): Pair<List<AttendanceSnapshot>, ESProSession> {
        val (byDate, updatedSession) = fetchMergedRecentDays(esproSession, referenceNowMillis)
        val resolvedProfile = resolveProfile(updatedSession, fallbackProfile)

        val grouped = LinkedHashMap<Pair<Int, Int>, MutableList<AttendanceDay>>()
        for (day in byDate.values) {
            val ld = IstTime.localDate(day.dateMillis)
            grouped.getOrPut(ld.year to ld.monthValue) { mutableListOf() }.add(day)
        }

        val snapshots = grouped.map { (ym, days) ->
            AttendanceSnapshot(
                profile = resolvedProfile,
                days = days.sortedByDescending { it.dateMillis },
                serverPresentTimeMillis = null,
                fetchedAtMillis = referenceNowMillis,
                year = ym.first,
                monthIndex = ym.second,
                source = AttendanceDataSource.ESPRO_FALLBACK
            )
        }
        return snapshots to updatedSession
    }

    private suspend fun fetchMergedRecentDays(
        esproSession: ESProSession,
        referenceNowMillis: Long
    ): Pair<Map<String, AttendanceDay>, ESProSession> = coroutineScope {
        val (currentDays, activeSession) = fetchDuration(ESProDuration.CURRENT_MONTH, esproSession, referenceNowMillis)
        val thirtyDeferred = async {
            runCatching {
                fetchDuration(ESProDuration.LAST_THIRTY_DAYS, activeSession, referenceNowMillis).first
            }.getOrDefault(emptyList())
        }
        val prevSalaryDeferred = async {
            runCatching {
                fetchDuration(ESProDuration.PREVIOUS_SALARY_MONTH, activeSession, referenceNowMillis).first
            }.getOrDefault(emptyList())
        }

        val byDate = LinkedHashMap<String, AttendanceDay>()
        for (day in prevSalaryDeferred.await()) byDate[day.dateString] = day
        for (day in thirtyDeferred.await()) byDate[day.dateString] = day
        for (day in currentDays) byDate[day.dateString] = day
        byDate to activeSession
    }

    private fun resolveProfile(session: ESProSession, fallbackProfile: EmployeeProfile?): EmployeeProfile =
        EmployeeProfile(
            employeeId = fallbackProfile?.employeeId.orEmpty(),
            employeeName = session.userName.ifEmpty { fallbackProfile?.employeeName ?: session.loginId },
            employeeCode = fallbackProfile?.employeeCode.orEmpty()
        )

    private suspend fun fetchDurationOnce(
        duration: ESProDuration,
        esproSession: ESProSession,
        referenceNowMillis: Long
    ): List<AttendanceDay> = withContext(Dispatchers.IO) {
        val accessToken = esproSession.token.trim()
        if (accessToken.isEmpty()) throw ESProException.SessionExpired

        val request = Request.Builder()
            .url("${API_BASE_URL}Protected/KPServiceNew/rest/getEmpAttendance?duration=${duration.queryValue}")
            .post("{}".toRequestBody("application/json;charset=UTF-8".toMediaType()))
            .applyCommonApiHeaders(accessToken, esproSession.campusIds)
            .build()

        val (code, bodyText) = executeRequest(request)
        if (code == 401 || code == 403) throw ESProException.SessionExpired
        if (code in TRANSIENT_GATEWAY_CODES) {
            throw ESProException.UnexpectedResponse(
                "ESPro server is temporarily unavailable (HTTP $code gateway error)."
            )
        }
        if (code !in 200..299) {
            throw ESProException.UnexpectedResponse("HTTP $code from ESPro attendance API.")
        }
        ESProAttendanceParser.parseAttendanceRows(bodyText, referenceNowMillis)
    }

    private fun Request.Builder.applyCommonApiHeaders(
        accessToken: String,
        campusIds: String
    ): Request.Builder {
        if (accessToken.isNotEmpty()) {
            header("Authorization", "Bearer $accessToken")
        }
        val cleanCampus = campusIds.trim(',', ' ', '\t', '\r', '\n').ifEmpty { "2" }
        return header("x_jwt_id", "1")
            .header("__campus_ids", cleanCampus)
            .header("x_jwt_type", "EMP")
            .header("Accept", "application/json, text/plain, */*")
            .header("Origin", "https://espro.christuniversity.in")
            .header("Referer", PORTAL_URL)
    }

    private suspend fun executeRequest(request: Request): Pair<Int, String> {
        val totalAttempts = 1 + retryDelaysMillis.size
        for (attempt in 0 until totalAttempts) {
            val response = try {
                httpClient.newCall(request).execute()
            } catch (io: IOException) {
                if (attempt < retryDelaysMillis.size) {
                    delay(retryDelaysMillis[attempt])
                    continue
                }
                throw ESProException.NetworkFailure(io.localizedMessage ?: io.javaClass.simpleName)
            }
            val (code, bodyText) = response.use { res ->
                res.code to (res.body?.string().orEmpty())
            }
            if (code in TRANSIENT_GATEWAY_CODES && attempt < retryDelaysMillis.size) {
                delay(retryDelaysMillis[attempt])
                continue
            }
            return code to bodyText
        }
        throw ESProException.NetworkFailure("Exhausted retries contacting ESPro.")
    }

    companion object {
        const val PORTAL_URL = "https://espro.christuniversity.in/ERP/"
        const val API_BASE_URL = "https://espro.christuniversity.in:81/"
        private val TRANSIENT_GATEWAY_CODES = setOf(502, 503, 504)
    }
}
