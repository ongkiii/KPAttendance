package com.angkit.kpattendance.core.network

import com.angkit.kpattendance.core.model.AttendanceSnapshot
import com.angkit.kpattendance.core.model.PortalCredentials
import com.angkit.kpattendance.core.util.IstTime
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import okhttp3.Cookie
import okhttp3.CookieJar
import okhttp3.HttpUrl
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import java.io.IOException
import java.util.Locale
import java.util.concurrent.TimeUnit

sealed class KnowledgeProException(
    message: String,
    val isAuthBlocker: Boolean,
    val isRetryableNetworkError: Boolean
) : Exception(message) {
    class InvalidCredentials(message: String) :
        KnowledgeProException(message, isAuthBlocker = true, isRetryableNetworkError = false)

    class AccountLocked(message: String) :
        KnowledgeProException(message, isAuthBlocker = true, isRetryableNetworkError = false)

    data object CooldownActive : KnowledgeProException(
        "Portal login cooldown is active. Please wait a moment before signing in again.",
        isAuthBlocker = true,
        isRetryableNetworkError = false
    )

    data object AlreadyLoggedInElsewhere : KnowledgeProException(
        "KnowledgePro reports another active session. Log out of other tabs/browsers or wait for the session to expire.",
        isAuthBlocker = true,
        isRetryableNetworkError = false
    )

    data object SurveyDialogRequired : KnowledgeProException(
        "KnowledgePro requires completing a mandatory portal dialog in a web browser before continuing.",
        isAuthBlocker = true,
        isRetryableNetworkError = false
    )

    class NetworkFailure(detail: String) :
        KnowledgeProException("Network error: $detail", isAuthBlocker = false, isRetryableNetworkError = true)

    class UnexpectedResponse(detail: String) :
        KnowledgeProException("Unexpected portal response: $detail", isAuthBlocker = false, isRetryableNetworkError = true)

    class ParseFailure(val errorType: AttendanceParseErrorType) : KnowledgeProException(
        errorType.message,
        isAuthBlocker = false,
        isRetryableNetworkError = (errorType == AttendanceParseErrorType.INVALID_HTML)
    )
}

private class InMemoryCookieJar : CookieJar {
    private val store = LinkedHashMap<String, MutableList<Cookie>>()

    @Synchronized
    override fun saveFromResponse(url: HttpUrl, cookies: List<Cookie>) {
        val host = url.host
        val list = store.getOrPut(host) { mutableListOf() }
        for (cookie in cookies) {
            list.removeAll { it.name == cookie.name && it.path == cookie.path }
            if (cookie.expiresAt > System.currentTimeMillis()) {
                list.add(cookie)
            }
        }
    }

    @Synchronized
    override fun loadForRequest(url: HttpUrl): List<Cookie> {
        val now = System.currentTimeMillis()
        val matching = mutableListOf<Cookie>()
        val hostsToClean = mutableListOf<String>()
        for ((host, list) in store) {
            list.removeAll { it.expiresAt <= now }
            if (list.isEmpty()) {
                hostsToClean += host
            } else if (url.host == host || url.host.endsWith(".$host")) {
                matching.addAll(list.filter { it.matches(url) })
            }
        }
        hostsToClean.forEach { store.remove(it) }
        return matching
    }

    @Synchronized
    fun clear() {
        store.clear()
    }
}

class KnowledgeProClient(
    baseClient: OkHttpClient? = null
) {
    private val cookieJar = InMemoryCookieJar()
    private val httpClient: OkHttpClient = (baseClient?.newBuilder() ?: OkHttpClient.Builder())
        .cookieJar(cookieJar)
        .connectTimeout(35, TimeUnit.SECONDS)
        .readTimeout(35, TimeUnit.SECONDS)
        .writeTimeout(35, TimeUnit.SECONDS)
        .callTimeout(65, TimeUnit.SECONDS)
        .followRedirects(true)
        .followSslRedirects(true)
        .build()

    private val mutex = Mutex()
    private var isAuthenticated = false
    private var hasPrimedAttendanceSession = false

    fun clearSession() {
        isAuthenticated = false
        hasPrimedAttendanceSession = false
        cookieJar.clear()
    }

    suspend fun logoutFromServer() = withContext(Dispatchers.IO) {
        mutex.withLock {
            logoutLocked()
        }
    }

    private fun logoutLocked() {
        try {
            if (isAuthenticated) {
                runCatching { performGetLocked("${BASE_URL}LogoutAction.do?method=logout") }
            }
        } finally {
            clearSession()
        }
    }

    suspend fun login(credentials: PortalCredentials) = withContext(Dispatchers.IO) {
        mutex.withLock {
            loginLocked(credentials)
        }
    }

    private fun loginLocked(credentials: PortalCredentials) {
        clearSession()

        // Step 1: Prime JSESSIONID cookie by requesting the login page.
        performGetLocked("${BASE_URL}LoginAction.do?method=loginAction")

        // Step 2: AJAX credential validation.
        val ajaxReply = performFormPostLocked(
            url = "${BASE_URL}LoginAction.do?method=ajaxCallForlogin",
            fields = listOf(
                "userName" to credentials.username,
                "password" to credentials.password
            ),
            isAjax = true
        ).trim()

        validateAjaxLoginReply(ajaxReply)

        // Step 3: Check optional data-collection prompt just as the web UI does.
        performFormPostLocked(
            url = "${BASE_URL}LoginAction.do?method=checkDataCollectionOpen",
            fields = listOf("userName" to credentials.username),
            isAjax = true
        )

        // Step 4: Finalize home page session state.
        val homeHtml = performGetLocked("${BASE_URL}LoginAction.do?method=loginAction&homePage=yes")
        if (AttendanceHtmlParser.isLoginPage(homeHtml)) {
            throw KnowledgeProException.UnexpectedResponse("Portal redirected back to login after sign-in.")
        }

        isAuthenticated = true
    }

    suspend fun fetchSyncBundle(
        selectedYear: Int,
        selectedMonthIndex: Int,
        credentials: PortalCredentials,
        releaseSessionAfterSync: Boolean
    ): Pair<AttendanceSnapshot, AttendanceSnapshot> = withContext(Dispatchers.IO) {
        mutex.withLock {
            val today = IstTime.localDate(IstTime.nowMillis())
            val isViewingCurrent = (selectedYear == today.year && selectedMonthIndex == today.monthValue)

            try {
                val currentSnap = fetchCurrentMonthLocked(credentials)
                val selectedSnap = if (isViewingCurrent) {
                    currentSnap
                } else {
                    fetchMonthLocked(selectedYear, selectedMonthIndex, credentials)
                }
                if (releaseSessionAfterSync) {
                    logoutLocked()
                }
                selectedSnap to currentSnap
            } catch (t: Throwable) {
                if (releaseSessionAfterSync) {
                    logoutLocked()
                }
                throw t
            }
        }
    }

    suspend fun fetchCurrentMonth(credentials: PortalCredentials): AttendanceSnapshot =
        withContext(Dispatchers.IO) {
            mutex.withLock {
                fetchCurrentMonthLocked(credentials)
            }
        }

    suspend fun fetchMonth(
        year: Int,
        monthIndex: Int,
        credentials: PortalCredentials
    ): AttendanceSnapshot = withContext(Dispatchers.IO) {
        mutex.withLock {
            fetchMonthLocked(year, monthIndex, credentials)
        }
    }

    private fun fetchCurrentMonthLocked(credentials: PortalCredentials): AttendanceSnapshot {
        val nowMillis = IstTime.nowMillis()
        val ld = IstTime.localDate(nowMillis)
        return withAutoReloginLocked(credentials) {
            val url = "${BASE_URL}empViewMyAttendance.do?method=viewMyAttendance&viewEmpAttendance=false&menuName=View%20My%20Attendance&menuId=502&flag=false&otpRequired=null&otpInstance=null"
            val html = performGetLocked(url)
            val snap = AttendanceHtmlParser.parseAttendancePage(
                html = html,
                year = ld.year,
                monthIndex = ld.monthValue,
                referenceNowMillis = IstTime.nowMillis()
            )
            hasPrimedAttendanceSession = true

            if (AttendanceHtmlParser.needsWorkDiaryOutTimeBackfill(snap, IstTime.nowMillis())) {
                try {
                    val wdHtml = performGetLocked(
                        "${BASE_URL}employeeWorkDiary.do?method=initEmployeeWorkDiary&menuName=Work%20Diary&menuId=782&flag=false&otpRequired=null&otpInstance=null"
                    )
                    val diaryEntries = AttendanceHtmlParser.parseWorkDiaryPunchTimes(wdHtml)
                    AttendanceHtmlParser.mergeWorkDiaryPunchTimes(snap, diaryEntries)
                } catch (e: AttendanceParseException) {
                    if (e.errorType == AttendanceParseErrorType.SESSION_EXPIRED) throw e
                    snap
                } catch (_: Throwable) {
                    snap
                }
            } else {
                snap
            }
        }
    }

    private fun fetchMonthLocked(
        year: Int,
        monthIndex: Int,
        credentials: PortalCredentials
    ): AttendanceSnapshot {
        if (monthIndex !in 1..12) {
            throw KnowledgeProException.UnexpectedResponse("Invalid month index: $monthIndex")
        }
        if (!hasPrimedAttendanceSession) {
            fetchCurrentMonthLocked(credentials)
        }
        val monthName = MONTH_NAMES[monthIndex - 1]
        return withAutoReloginLocked(credentials) {
            val initHtml = performGetLocked("${BASE_URL}empViewMyAttendance.do?method=getPreviousMonthsAttnDetails")
            if (AttendanceHtmlParser.isLoginPage(initHtml)) {
                throw AttendanceParseException(AttendanceParseErrorType.SESSION_EXPIRED)
            }
            val hidden = AttendanceHtmlParser.extractHiddenInputs(initHtml)
            val formName = hidden["formName"] ?: "viewMyAttendanceForm"
            val tempYear = hidden["tempyear"] ?: ""

            val resultHtml = performFormPostLocked(
                url = "${BASE_URL}empViewMyAttendance.do",
                fields = listOf(
                    "formName" to formName,
                    "method" to "viewPreviousMonthAttendance",
                    "tempyear" to tempYear,
                    "year" to year.toString(),
                    "months" to monthName
                )
            )
            AttendanceHtmlParser.parseAttendancePage(
                html = resultHtml,
                year = year,
                monthIndex = monthIndex,
                referenceNowMillis = IstTime.nowMillis()
            )
        }
    }

    private fun <T> withAutoReloginLocked(
        credentials: PortalCredentials,
        operation: () -> T
    ): T {
        if (!isAuthenticated) {
            loginLocked(credentials)
        }
        return try {
            operation()
        } catch (parseErr: AttendanceParseException) {
            if (parseErr.errorType == AttendanceParseErrorType.SESSION_EXPIRED) {
                loginLocked(credentials)
                try {
                    operation()
                } catch (retryErr: AttendanceParseException) {
                    throw KnowledgeProException.ParseFailure(retryErr.errorType)
                }
            } else {
                throw KnowledgeProException.ParseFailure(parseErr.errorType)
            }
        }
    }

    private fun validateAjaxLoginReply(reply: String) {
        when (reply) {
            "true" -> throw KnowledgeProException.CooldownActive
            "notAllowMultiple" -> throw KnowledgeProException.AlreadyLoggedInElsewhere
            "please Enter Valid", "attempt1" ->
                throw KnowledgeProException.InvalidCredentials("Invalid username or password.")
            "attempt2" ->
                throw KnowledgeProException.InvalidCredentials("Invalid password (2 attempts left).")
            "attempt3" ->
                throw KnowledgeProException.InvalidCredentials("Invalid password (1 attempt left).")
            "attempt4" ->
                throw KnowledgeProException.InvalidCredentials("Invalid password (last attempt before lock).")
            "userLocked", "userLocked1" ->
                throw KnowledgeProException.AccountLocked(
                    "Your KnowledgePro account is locked. Please reset or unlock it on the portal."
                )
        }
    }

    private fun performGetLocked(url: String): String {
        val request = Request.Builder()
            .url(url)
            .get()
            .header("User-Agent", USER_AGENT)
            .build()
        return executeStringRequest(request)
    }

    private fun performFormPostLocked(
        url: String,
        fields: List<Pair<String, String>>,
        isAjax: Boolean = false
    ): String {
        val encoded = encodeFormURLEncoded(fields)
        val body = encoded.toRequestBody("application/x-www-form-urlencoded; charset=UTF-8".toMediaType())
        val builder = Request.Builder()
            .url(url)
            .post(body)
            .header("User-Agent", USER_AGENT)
        if (isAjax) {
            builder.header("X-Requested-With", "XMLHttpRequest")
        }
        return executeStringRequest(builder.build())
    }

    private fun executeStringRequest(request: Request): String {
        val response = try {
            httpClient.newCall(request).execute()
        } catch (io: IOException) {
            throw KnowledgeProException.NetworkFailure(io.localizedMessage ?: io.javaClass.simpleName)
        }

        response.use { res ->
            if (res.code !in 200..399) {
                throw KnowledgeProException.NetworkFailure("HTTP ${res.code}")
            }
            val bytes = res.body?.bytes()
                ?: throw KnowledgeProException.UnexpectedResponse("Empty response body.")
            return bytes.toString(Charsets.UTF_8)
        }
    }

    companion object {
        const val BASE_URL = "https://kp.christuniversity.in/KnowledgePro/"
        private const val USER_AGENT =
            "Mozilla/5.0 (Linux; Android 15; Pixel 9) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36"

        private val MONTH_NAMES = listOf(
            "JANUARY", "FEBRUARY", "MARCH", "APRIL", "MAY", "JUNE",
            "JULY", "AUGUST", "SEPTEMBER", "OCTOBER", "NOVEMBER", "DECEMBER"
        )

        /** Strict `application/x-www-form-urlencoded` encoding matching Swift `KnowledgeProClient.encodeFormURLEncoded`. */
        fun encodeFormURLEncoded(fields: List<Pair<String, String>>): String {
            fun isUnreserved(ch: Int): Boolean =
                (ch in 'A'.code..'Z'.code) ||
                    (ch in 'a'.code..'z'.code) ||
                    (ch in '0'.code..'9'.code) ||
                    ch == '-'.code || ch == '.'.code || ch == '_'.code || ch == '*'.code

            fun escape(str: String): String {
                val sb = StringBuilder(str.length)
                var i = 0
                while (i < str.length) {
                    val cp = str.codePointAt(i)
                    val charCount = Character.charCount(cp)
                    if (cp == ' '.code) {
                        sb.append('+')
                    } else if (isUnreserved(cp)) {
                        sb.appendCodePoint(cp)
                    } else {
                        val bytes = str.substring(i, i + charCount).toByteArray(Charsets.UTF_8)
                        for (b in bytes) {
                            sb.append('%')
                            sb.append(String.format(Locale.US, "%02X", b.toInt() and 0xFF))
                        }
                    }
                    i += charCount
                }
                return sb.toString()
            }

            return fields.joinToString("&") { (k, v) -> "${escape(k)}=${escape(v)}" }
        }
    }
}
