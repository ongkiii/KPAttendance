package com.angkit.kpattendance.ui

import android.app.Application
import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import com.angkit.kpattendance.core.model.AttendanceDataSource
import com.angkit.kpattendance.core.model.AttendanceDay
import com.angkit.kpattendance.core.model.AttendanceSnapshot
import com.angkit.kpattendance.core.model.DayScheduleMode
import com.angkit.kpattendance.core.model.ESProSession
import com.angkit.kpattendance.core.model.MonthStats
import com.angkit.kpattendance.core.model.PortalCredentials
import com.angkit.kpattendance.core.model.SchedulePolicy
import com.angkit.kpattendance.core.network.ESProClient
import com.angkit.kpattendance.core.network.ESProException
import com.angkit.kpattendance.core.network.KnowledgeProClient
import com.angkit.kpattendance.core.network.KnowledgeProException
import com.angkit.kpattendance.core.notifications.AttendanceNotificationManager
import com.angkit.kpattendance.core.payperiod.HolidayCatalog
import com.angkit.kpattendance.core.payperiod.HolidayEntry
import com.angkit.kpattendance.core.payperiod.HolidayKind
import com.angkit.kpattendance.core.payperiod.PayPeriodCalculator
import com.angkit.kpattendance.core.payperiod.PayPeriodEvaluation
import com.angkit.kpattendance.core.payperiod.PayPeriodIdentifier
import com.angkit.kpattendance.core.payperiod.PlannedDayOverride
import com.angkit.kpattendance.core.storage.AppPreferencesStore
import com.angkit.kpattendance.core.storage.AttendanceCache
import com.angkit.kpattendance.core.storage.SecureKeyValueStore
import com.angkit.kpattendance.core.storage.WidgetSnapshotStore
import com.angkit.kpattendance.core.sync.AttendanceSyncWorker
import com.angkit.kpattendance.core.update.GitHubReleaseInfo
import com.angkit.kpattendance.core.update.ReleaseUpdater
import com.angkit.kpattendance.core.util.IstTime
import com.angkit.kpattendance.core.util.TimeFormatting
import com.angkit.kpattendance.widget.KPAttendanceGlanceWidget
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import java.time.YearMonth
import java.time.format.DateTimeFormatter
import java.util.Locale
import kotlin.math.ceil

data class AttendanceUiState(
    val nowMillis: Long = IstTime.nowMillis(),
    val hasSavedCredentials: Boolean = false,
    val savedUsername: String = "",
    val selectedYear: Int = IstTime.localDate(IstTime.nowMillis()).year,
    val selectedMonthIndex: Int = IstTime.localDate(IstTime.nowMillis()).monthValue,
    val snapshot: AttendanceSnapshot? = null,
    val currentMonthSnapshot: AttendanceSnapshot? = null,
    val policy: SchedulePolicy = SchedulePolicy.DEFAULT,
    val dayModeOverrides: Map<String, DayScheduleMode> = emptyMap(),
    val autoRefreshMinutes: Int = 10,
    val notificationsEnabled: Boolean = true,
    val liveShiftNotificationEnabled: Boolean = true,
    val releaseSessionAfterSync: Boolean = true,
    val esproFallbackEnabled: Boolean = true,
    val isLoading: Boolean = false,
    val errorMessage: String? = null,
    val isSingleSessionConflict: Boolean = false,
    val hasESProBackupSession: Boolean = false,
    val esproUsername: String = "",
    val isUsingFallbackData: Boolean = false,
    val fallbackStatusMessage: String? = null,
    val esproNeedsReauthentication: Boolean = false,
    val nextRetryAtMillis: Long? = null,
    val autoRetryAttempt: Int = 0,
    val selectedPeriod: PayPeriodIdentifier = PayPeriodIdentifier.current(),
    val payPeriodRecordsByDate: Map<String, AttendanceDay> = emptyMap(),
    val holidays: List<HolidayEntry> = emptyList(),
    val plannedOverrides: Map<String, PlannedDayOverride> = emptyMap(),
    val thirdSatOverrides: Map<String, Boolean> = emptyMap(),
    val halfDayDates: Set<String> = emptySet(),
    val payPeriodTargetPct: Double = 85.0,
    val payPeriodCycleStartDay: Int = PayPeriodIdentifier.DEFAULT_CYCLE_START_DAY,
    val threeHalfDaysEqualOneFull: Boolean = false,
    val payPeriodEvaluation: PayPeriodEvaluation = PayPeriodCalculator.evaluate(
        period = PayPeriodIdentifier.current(),
        recordsByDate = emptyMap(),
        holidaysByDate = emptyMap(),
        overridesByDate = emptyMap()
    ),
    val isPeriodSyncing: Boolean = false,
    val periodLastSyncedAtMillis: Long? = null,
    val periodErrorMessage: String? = null,
    val periodNextRetryAtMillis: Long? = null,
    val periodIsUsingFallbackData: Boolean = false,
    val periodFallbackStatusMessage: String? = null,
    val periodEsproNeedsReauth: Boolean = false,
    val lastWidgetPushMillis: Long? = null,
    val isCheckingUpdates: Boolean = false,
    val latestRelease: GitHubReleaseInfo? = null,
    val hasUpdateAvailable: Boolean = false,
    val updateErrorMessage: String? = null
) {
    val activeDays: List<AttendanceDay>
        get() = snapshot?.days ?: emptyList()

    val todayRecord: AttendanceDay?
        get() {
            val source = currentMonthSnapshot ?: snapshot ?: return null
            return source.days.firstOrNull { IstTime.isSameIstDay(it.dateMillis, nowMillis) }
        }

    val retryCountdownSeconds: Int?
        get() = nextRetryAtMillis?.let { maxOf(0, ceil((it - nowMillis) / 1000.0).toInt()) }

    val periodRetryCountdownSeconds: Int?
        get() = periodNextRetryAtMillis?.let { maxOf(0, ceil((it - nowMillis) / 1000.0).toInt()) }

    fun modeFor(day: AttendanceDay): DayScheduleMode =
        policy.resolvedMode(dayModeOverrides[day.dateString], day.dateMillis)

    val stats: MonthStats
        get() = MonthStats.compute(
            days = activeDays,
            policy = policy,
            modeLookup = ::modeFor,
            nowMillis = nowMillis
        )

    val holidaysInSelectedPeriod: List<HolidayEntry>
        get() {
            val start = selectedPeriod.startMillis
            val end = selectedPeriod.endMillis
            return holidays.filter { entry ->
                val d = IstTime.parseDdMmYyyyStartOfDayMillis(entry.dateString) ?: return@filter false
                d in start..end
            }
        }
}

class AttendanceViewModel(application: Application) : AndroidViewModel(application) {
    private val appContext = application.applicationContext
    private val secureStore = SecureKeyValueStore(appContext)
    private val prefsStore = AppPreferencesStore(appContext)
    private val cache = AttendanceCache(appContext)
    private val widgetStore = WidgetSnapshotStore(appContext)
    private val notificationManager = AttendanceNotificationManager(appContext)
    private val kpClient = KnowledgeProClient()
    private val esproClient = ESProClient()
    private val releaseUpdater = ReleaseUpdater()

    private val _uiState = MutableStateFlow(AttendanceUiState())
    val uiState: StateFlow<AttendanceUiState> = _uiState.asStateFlow()

    private var authBlocked = false
    private var autoRefreshJob: Job? = null
    private var retryJob: Job? = null
    private var periodRetryJob: Job? = null
    private var periodRetryAttempt = 0
    private var lastForegroundSyncMillis = 0L
    private var lastUpdateCheckMillis = 0L
    private var wasNetworkAvailable: Boolean? = null

    private val connectivityManager =
        appContext.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
    private val networkCallback = object : ConnectivityManager.NetworkCallback() {
        override fun onAvailable(network: Network) {
            val prev = wasNetworkAvailable
            wasNetworkAvailable = true
            val st = _uiState.value
            if (prev == false && st.hasSavedCredentials && !authBlocked &&
                (st.nextRetryAtMillis != null || st.errorMessage != null)
            ) {
                viewModelScope.launch {
                    delay(1000)
                    refreshAll()
                }
            }
        }

        override fun onLost(network: Network) {
            wasNetworkAvailable = false
        }
    }

    init {
        bootstrap()
    }

    private fun bootstrap() {
        val nowMs = IstTime.nowMillis()
        val ld = IstTime.localDate(nowMs)
        val creds = secureStore.loadCredentials()
        val esproSession = secureStore.loadESProSession()
        val policy = prefsStore.loadPolicy()
        val dayModes = prefsStore.loadDayModeOverrides()
        val holidays = prefsStore.loadHolidays()
        val plannedOverrides = prefsStore.loadPlannedOverrides()
        val thirdSat = prefsStore.loadThirdSatOverrides()
        val halfDays = prefsStore.loadHalfDayDates()
        val targetPct = prefsStore.loadPayPeriodTargetPct()
        val cycleStartDay = prefsStore.loadPayPeriodCycleStartDay()
        val threeHalfs = prefsStore.loadThreeHalfDaysEqualOneFull()
        val period = PayPeriodIdentifier.current(nowMs, cycleStartDay)

        val cachedCurrent = cache.load(ld.year, ld.monthValue)
        val periodRecords = loadCachedRecordsForPeriod(period, cachedCurrent)
        val evaluation = computePayPeriodEval(
            period = period,
            records = periodRecords,
            holidays = holidays,
            planned = plannedOverrides,
            thirdSat = thirdSat,
            halfDays = halfDays,
            dayModes = dayModes,
            targetPct = targetPct,
            nowMs = nowMs,
            threeHalfDaysEqualOneFull = threeHalfs
        )

        _uiState.value = AttendanceUiState(
            nowMillis = nowMs,
            hasSavedCredentials = creds != null,
            savedUsername = creds?.username.orEmpty(),
            selectedYear = ld.year,
            selectedMonthIndex = ld.monthValue,
            snapshot = cachedCurrent,
            currentMonthSnapshot = cachedCurrent,
            policy = policy,
            dayModeOverrides = dayModes,
            autoRefreshMinutes = prefsStore.loadAutoRefreshMinutes(),
            notificationsEnabled = prefsStore.loadNotificationsEnabled(),
            liveShiftNotificationEnabled = prefsStore.loadLiveShiftNotificationEnabled(),
            releaseSessionAfterSync = prefsStore.loadReleaseSessionAfterSync(),
            esproFallbackEnabled = prefsStore.loadEsproFallbackEnabled(),
            hasESProBackupSession = esproSession != null,
            esproUsername = esproSession?.let { it.loginId.ifEmpty { it.userName } }.orEmpty(),
            isUsingFallbackData = cachedCurrent?.source == AttendanceDataSource.ESPRO_FALLBACK,
            selectedPeriod = period,
            payPeriodRecordsByDate = periodRecords,
            holidays = holidays,
            plannedOverrides = plannedOverrides,
            thirdSatOverrides = thirdSat,
            halfDayDates = halfDays,
            payPeriodTargetPct = targetPct,
            payPeriodCycleStartDay = cycleStartDay,
            threeHalfDaysEqualOneFull = threeHalfs,
            payPeriodEvaluation = evaluation,
            lastWidgetPushMillis = widgetStore.load()?.syncedAtMillis
        )

        startTickLoop()
        registerNetworkCallback()
        notificationManager.ensureChannels()
        syncWidgetsAndNotifications()

        if (creds != null) {
            AttendanceSyncWorker.schedulePeriodic(appContext, prefsStore.loadAutoRefreshMinutes())
            restartAutoRefreshLoop()
            viewModelScope.launch { refreshAll() }
        }
    }

    private fun registerNetworkCallback() {
        runCatching {
            val active = connectivityManager?.activeNetwork
            val caps = active?.let { connectivityManager.getNetworkCapabilities(it) }
            wasNetworkAvailable = caps?.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET) == true
            connectivityManager?.registerDefaultNetworkCallback(networkCallback)
        }
    }

    private fun startTickLoop() {
        viewModelScope.launch {
            while (isActive) {
                delay(1000)
                val nowMs = IstTime.nowMillis()
                _uiState.update { it.copy(nowMillis = nowMs) }
                val st = _uiState.value
                val today = st.todayRecord
                if (st.notificationsEnabled && today != null) {
                    notificationManager.notifyTargetReachedIfNeeded(
                        day = today,
                        policy = st.policy,
                        mode = st.modeFor(today),
                        nowMillis = nowMs
                    )
                }
            }
        }
    }

    private fun restartAutoRefreshLoop() {
        autoRefreshJob?.cancel()
        val st = _uiState.value
        if (!st.hasSavedCredentials || st.autoRefreshMinutes <= 0) return
        val intervalMs = maxOf(60_000L, st.autoRefreshMinutes * 60_000L)
        autoRefreshJob = viewModelScope.launch {
            while (isActive) {
                delay(intervalMs)
                if (!authBlocked) refreshAll()
            }
        }
    }

    fun onForegroundOrDeepLink(force: Boolean = false) {
        syncWidgetsAndNotifications()
        val st = _uiState.value
        if (!st.hasSavedCredentials || st.isLoading) return
        val elapsed = IstTime.nowMillis() - lastForegroundSyncMillis
        val minInterval = if (force) 1500L else 4000L
        if (elapsed < minInterval) return
        lastForegroundSyncMillis = IstTime.nowMillis()
        viewModelScope.launch { refreshAll() }
    }

    suspend fun signIn(username: String, password: String): Boolean {
        val trimmedUser = username.trim()
        if (trimmedUser.isEmpty() || password.isEmpty()) {
            _uiState.update {
                it.copy(errorMessage = "Please enter both your KnowledgePro username and password.")
            }
            return false
        }

        _uiState.update {
            it.copy(isLoading = true, errorMessage = null, isSingleSessionConflict = false)
        }
        authBlocked = false

        val creds = PortalCredentials(username = trimmedUser, password = password)
        val st = _uiState.value
        return try {
            val (selectedSnap, currentSnap) = kpClient.fetchSyncBundle(
                selectedYear = st.selectedYear,
                selectedMonthIndex = st.selectedMonthIndex,
                credentials = creds,
                releaseSessionAfterSync = st.releaseSessionAfterSync
            )
            secureStore.saveCredentials(creds)
            cache.save(selectedSnap)
            cache.save(currentSnap)
            applySnapshotsSuccess(
                selectedSnap = selectedSnap,
                currentSnap = currentSnap,
                hasCreds = true,
                username = trimmedUser
            )
            AttendanceSyncWorker.schedulePeriodic(appContext, _uiState.value.autoRefreshMinutes)
            restartAutoRefreshLoop()
            true
        } catch (kpError: KnowledgeProException) {
            authBlocked = kpError.isAuthBlocker
            _uiState.update {
                it.copy(
                    isLoading = false,
                    isSingleSessionConflict = kpError is KnowledgeProException.AlreadyLoggedInElsewhere,
                    errorMessage = kpError.message
                )
            }
            false
        } catch (t: Throwable) {
            _uiState.update {
                it.copy(
                    isLoading = false,
                    errorMessage = t.localizedMessage ?: "Sign-in failed."
                )
            }
            false
        }
    }

    fun signOut() {
        autoRefreshJob?.cancel()
        retryJob?.cancel()
        periodRetryJob?.cancel()
        authBlocked = false

        viewModelScope.launch {
            kpClient.logoutFromServer()
        }
        secureStore.clearCredentials()
        secureStore.clearESProSession()
        cache.clearAll()
        widgetStore.clear()
        notificationManager.cancelLiveShiftNotification()
        AttendanceSyncWorker.cancelAll(appContext)

        _uiState.update { st ->
            val periodRecords = emptyMap<String, AttendanceDay>()
            st.copy(
                hasSavedCredentials = false,
                savedUsername = "",
                hasESProBackupSession = false,
                esproUsername = "",
                esproNeedsReauthentication = false,
                isUsingFallbackData = false,
                fallbackStatusMessage = null,
                snapshot = null,
                currentMonthSnapshot = null,
                errorMessage = null,
                isSingleSessionConflict = false,
                nextRetryAtMillis = null,
                autoRetryAttempt = 0,
                payPeriodRecordsByDate = periodRecords,
                payPeriodEvaluation = computePayPeriodEval(
                    st.selectedPeriod,
                    periodRecords,
                    st.holidays,
                    st.plannedOverrides,
                    st.thirdSatOverrides,
                    st.halfDayDates,
                    st.dayModeOverrides,
                    st.payPeriodTargetPct,
                    st.nowMillis
                ),
                lastWidgetPushMillis = null
            )
        }
        viewModelScope.launch { KPAttendanceGlanceWidget.refreshAll(appContext) }
    }

    fun endPortalSession() {
        viewModelScope.launch { kpClient.logoutFromServer() }
    }

    fun saveESProSession(session: ESProSession) {
        secureStore.saveESProSession(session)
        _uiState.update {
            it.copy(
                hasESProBackupSession = true,
                esproUsername = session.loginId.ifEmpty { session.userName },
                esproNeedsReauthentication = false,
                periodEsproNeedsReauth = false
            )
        }
        val st = _uiState.value
        if (st.isUsingFallbackData || st.errorMessage != null || st.snapshot == null) {
            refreshAll()
        }
    }

    fun clearESProSession() {
        secureStore.clearESProSession()
        _uiState.update {
            it.copy(
                hasESProBackupSession = false,
                esproUsername = "",
                esproNeedsReauthentication = false,
                fallbackStatusMessage = if (it.isUsingFallbackData) null else it.fallbackStatusMessage
            )
        }
    }

    fun refreshAll() {
        val creds = secureStore.loadCredentials()
        if (creds == null) {
            _uiState.update { it.copy(hasSavedCredentials = false) }
            return
        }
        if (_uiState.value.isLoading) return

        retryJob?.cancel()
        authBlocked = false
        _uiState.update {
            it.copy(
                isLoading = true,
                errorMessage = null,
                isSingleSessionConflict = false,
                nextRetryAtMillis = null
            )
        }
        val st = _uiState.value
        viewModelScope.launch {
            syncBundle(st.selectedYear, st.selectedMonthIndex, creds)
            _uiState.update { it.copy(isLoading = false) }
        }
    }

    fun stepMonth(delta: Int) {
        val st = _uiState.value
        val ym = YearMonth.of(st.selectedYear, st.selectedMonthIndex).plusMonths(delta.toLong())
        val cached = cache.load(ym.year, ym.monthValue)
        _uiState.update {
            it.copy(
                selectedYear = ym.year,
                selectedMonthIndex = ym.monthValue,
                snapshot = cached ?: it.snapshot
            )
        }
        val creds = secureStore.loadCredentials() ?: return
        retryJob?.cancel()
        _uiState.update {
            it.copy(isLoading = true, errorMessage = null, isSingleSessionConflict = false, nextRetryAtMillis = null)
        }
        viewModelScope.launch {
            syncBundle(ym.year, ym.monthValue, creds)
            _uiState.update { it.copy(isLoading = false) }
        }
    }

    private suspend fun syncBundle(year: Int, monthIndex: Int, creds: PortalCredentials) {
        val releaseAfter = _uiState.value.releaseSessionAfterSync
        try {
            val (selectedSnap, currentSnap) = kpClient.fetchSyncBundle(
                selectedYear = year,
                selectedMonthIndex = monthIndex,
                credentials = creds,
                releaseSessionAfterSync = releaseAfter
            )
            cache.save(selectedSnap)
            cache.save(currentSnap)
            applySnapshotsSuccess(selectedSnap, currentSnap)
        } catch (kpError: KnowledgeProException) {
            authBlocked = kpError.isAuthBlocker
            val conflict = kpError is KnowledgeProException.AlreadyLoggedInElsewhere
            handlePrimaryFailure(
                kpReason = kpError.message ?: "KnowledgePro request failed.",
                kpRetryable = kpError.isRetryableNetworkError,
                isConflict = conflict,
                year = year,
                monthIndex = monthIndex
            )
        } catch (t: Throwable) {
            authBlocked = false
            handlePrimaryFailure(
                kpReason = t.localizedMessage ?: "Network error.",
                kpRetryable = true,
                isConflict = false,
                year = year,
                monthIndex = monthIndex
            )
        }
    }

    private fun applySnapshotsSuccess(
        selectedSnap: AttendanceSnapshot,
        currentSnap: AttendanceSnapshot,
        hasCreds: Boolean? = null,
        username: String? = null
    ) {
        authBlocked = false
        _uiState.update { st ->
            val mergedRecords = st.payPeriodRecordsByDate.toMutableMap().apply {
                currentSnap.days.forEach { put(it.dateString, it) }
                selectedSnap.days.forEach { put(it.dateString, it) }
            }
            val nextEval = computePayPeriodEval(
                st.selectedPeriod,
                mergedRecords,
                st.holidays,
                st.plannedOverrides,
                st.thirdSatOverrides,
                st.halfDayDates,
                st.dayModeOverrides,
                st.payPeriodTargetPct,
                st.nowMillis
            )
            st.copy(
                hasSavedCredentials = hasCreds ?: st.hasSavedCredentials,
                savedUsername = username ?: st.savedUsername,
                snapshot = selectedSnap,
                currentMonthSnapshot = currentSnap,
                isLoading = false,
                isUsingFallbackData = false,
                fallbackStatusMessage = null,
                isSingleSessionConflict = false,
                autoRetryAttempt = 0,
                nextRetryAtMillis = null,
                errorMessage = null,
                payPeriodRecordsByDate = mergedRecords,
                payPeriodEvaluation = nextEval
            )
        }
        syncWidgetsAndNotifications()
    }

    private suspend fun handlePrimaryFailure(
        kpReason: String,
        kpRetryable: Boolean,
        isConflict: Boolean,
        year: Int,
        monthIndex: Int
    ) {
        val st = _uiState.value
        val esproSession = if (st.esproFallbackEnabled) secureStore.loadESProSession() else null
        if (st.esproFallbackEnabled && esproSession != null) {
            try {
                val fallbackProfile = st.currentMonthSnapshot?.profile ?: st.snapshot?.profile
                val (selectedSnap, currentSnap, updatedSession) = esproClient.fetchSyncBundle(
                    selectedYear = year,
                    selectedMonthIndex = monthIndex,
                    esproSession = esproSession,
                    fallbackProfile = fallbackProfile
                )
                if (updatedSession != esproSession) {
                    secureStore.saveESProSession(updatedSession)
                }
                cache.save(selectedSnap)
                cache.save(currentSnap)

                _uiState.update { cur ->
                    val mergedRecords = cur.payPeriodRecordsByDate.toMutableMap().apply {
                        currentSnap.days.forEach { put(it.dateString, it) }
                        selectedSnap.days.forEach { put(it.dateString, it) }
                    }
                    cur.copy(
                        snapshot = selectedSnap,
                        currentMonthSnapshot = currentSnap,
                        hasESProBackupSession = true,
                        esproUsername = updatedSession.loginId.ifEmpty { updatedSession.userName },
                        isUsingFallbackData = true,
                        esproNeedsReauthentication = false,
                        fallbackStatusMessage =
                            "Showing ESPro backup ($kpReason). KnowledgePro remains primary and will retake control when available.",
                        errorMessage = null,
                        isSingleSessionConflict = isConflict,
                        payPeriodRecordsByDate = mergedRecords,
                        payPeriodEvaluation = computePayPeriodEval(
                            cur.selectedPeriod,
                            mergedRecords,
                            cur.holidays,
                            cur.plannedOverrides,
                            cur.thirdSatOverrides,
                            cur.halfDayDates,
                            cur.dayModeOverrides,
                            cur.payPeriodTargetPct,
                            cur.nowMillis
                        )
                    )
                }
                syncWidgetsAndNotifications()
                if (kpRetryable) scheduleAutoRetry() else clearAutoRetry()
                return
            } catch (esproErr: ESProException) {
                val expired = esproErr is ESProException.SessionExpired
                _uiState.update { cur ->
                    cur.copy(
                        esproNeedsReauthentication = expired,
                        isUsingFallbackData = (cur.snapshot?.source == AttendanceDataSource.ESPRO_FALLBACK),
                        isSingleSessionConflict = isConflict,
                        errorMessage = "$kpReason (ESPro backup unavailable: ${esproErr.message})"
                    )
                }
            } catch (t: Throwable) {
                _uiState.update { cur ->
                    cur.copy(
                        isUsingFallbackData = (cur.snapshot?.source == AttendanceDataSource.ESPRO_FALLBACK),
                        isSingleSessionConflict = isConflict,
                        errorMessage = "$kpReason (ESPro backup unavailable: ${t.localizedMessage})"
                    )
                }
            }
        } else {
            _uiState.update { cur ->
                cur.copy(
                    isUsingFallbackData = (cur.snapshot?.source == AttendanceDataSource.ESPRO_FALLBACK),
                    isSingleSessionConflict = isConflict,
                    errorMessage = kpReason
                )
            }
        }

        if (kpRetryable) scheduleAutoRetry() else clearAutoRetry()
    }

    private fun scheduleAutoRetry() {
        val st = _uiState.value
        if (!st.hasSavedCredentials || authBlocked) return
        retryJob?.cancel()
        val delaySec = RETRY_DELAYS_SECONDS[minOf(st.autoRetryAttempt, RETRY_DELAYS_SECONDS.lastIndex)]
        val nextAt = IstTime.nowMillis() + delaySec * 1000L
        _uiState.update {
            it.copy(autoRetryAttempt = st.autoRetryAttempt + 1, nextRetryAtMillis = nextAt)
        }
        retryJob = viewModelScope.launch {
            delay(delaySec * 1000L)
            if (!authBlocked && _uiState.value.hasSavedCredentials) {
                _uiState.update { it.copy(nextRetryAtMillis = null) }
                refreshAll()
            }
        }
    }

    private fun clearAutoRetry() {
        retryJob?.cancel()
        _uiState.update { it.copy(nextRetryAtMillis = null, autoRetryAttempt = 0) }
    }

    // MARK: - Settings & Rule Mutations

    fun updatePolicy(transform: (SchedulePolicy) -> SchedulePolicy) {
        val next = transform(_uiState.value.policy)
        prefsStore.savePolicy(next)
        _uiState.update { it.copy(policy = next) }
        syncWidgetsAndNotifications()
    }

    fun setDayMode(day: AttendanceDay, mode: DayScheduleMode) {
        val stBefore = _uiState.value
        val resolved = stBefore.policy.resolvedMode(mode, day.dateMillis)
        val updated = stBefore.dayModeOverrides.toMutableMap()
        if (resolved == DayScheduleMode.STANDARD) {
            updated.remove(day.dateString)
        } else {
            updated[day.dateString] = resolved
        }
        prefsStore.saveDayModeOverrides(updated)
        val nextHalf = if (stBefore.policy.isSaturday(day.dateMillis) && resolved != DayScheduleMode.FULL_DAY) {
            (stBefore.halfDayDates - day.dateString).also { prefsStore.saveHalfDayDates(it) }
        } else {
            stBefore.halfDayDates
        }
        _uiState.update { st ->
            st.copy(
                dayModeOverrides = updated,
                halfDayDates = nextHalf,
                payPeriodEvaluation = computePayPeriodEval(
                    st.selectedPeriod,
                    st.payPeriodRecordsByDate,
                    st.holidays,
                    st.plannedOverrides,
                    st.thirdSatOverrides,
                    nextHalf,
                    updated,
                    st.payPeriodTargetPct,
                    st.nowMillis
                )
            )
        }
        val st = _uiState.value
        notificationManager.resetNotifiedIfTargetNotMet(day, st.policy, resolved, st.nowMillis)
        syncWidgetsAndNotifications()
    }

    fun toggleSaturdayFullDay(dateString: String) {
        val stBefore = _uiState.value
        val isCurrentlyFull = stBefore.dayModeOverrides[dateString] == DayScheduleMode.FULL_DAY
        val nextFull = !isCurrentlyFull
        val existingDay = stBefore.payPeriodRecordsByDate[dateString]
            ?: stBefore.activeDays.firstOrNull { it.dateString == dateString }
            ?: stBefore.currentMonthSnapshot?.days?.firstOrNull { it.dateString == dateString }

        val updatedModes = stBefore.dayModeOverrides.toMutableMap()
        if (nextFull) {
            updatedModes[dateString] = DayScheduleMode.FULL_DAY
        } else {
            updatedModes.remove(dateString)
        }
        prefsStore.saveDayModeOverrides(updatedModes)

        val updatedHalf = if (!nextFull && dateString in stBefore.halfDayDates) {
            (stBefore.halfDayDates - dateString).also { prefsStore.saveHalfDayDates(it) }
        } else {
            stBefore.halfDayDates
        }

        val updatedThirdSat = if (nextFull && stBefore.thirdSatOverrides[dateString] == false) {
            stBefore.thirdSatOverrides.toMutableMap().apply { put(dateString, true) }
                .also { prefsStore.saveThirdSatOverrides(it) }
        } else {
            stBefore.thirdSatOverrides
        }

        _uiState.update { st ->
            st.copy(
                dayModeOverrides = updatedModes,
                halfDayDates = updatedHalf,
                thirdSatOverrides = updatedThirdSat,
                payPeriodEvaluation = computePayPeriodEval(
                    st.selectedPeriod,
                    st.payPeriodRecordsByDate,
                    st.holidays,
                    st.plannedOverrides,
                    updatedThirdSat,
                    updatedHalf,
                    updatedModes,
                    st.payPeriodTargetPct,
                    st.nowMillis
                )
            )
        }

        val stAfter = _uiState.value
        if (existingDay != null) {
            val mode = if (nextFull) DayScheduleMode.FULL_DAY else DayScheduleMode.STANDARD
            notificationManager.resetNotifiedIfTargetNotMet(existingDay, stAfter.policy, mode, stAfter.nowMillis)
        }
        syncWidgetsAndNotifications()
    }

    fun toggleHalfDayCredit(dateString: String) {
        val stBefore = _uiState.value
        val nextHalf = if (dateString in stBefore.halfDayDates) {
            stBefore.halfDayDates - dateString
        } else {
            stBefore.halfDayDates + dateString
        }
        prefsStore.saveHalfDayDates(nextHalf)
        _uiState.update { st ->
            st.copy(
                halfDayDates = nextHalf,
                payPeriodEvaluation = computePayPeriodEval(
                    st.selectedPeriod,
                    st.payPeriodRecordsByDate,
                    st.holidays,
                    st.plannedOverrides,
                    st.thirdSatOverrides,
                    nextHalf,
                    st.dayModeOverrides,
                    st.payPeriodTargetPct,
                    st.nowMillis
                )
            )
        }
        syncWidgetsAndNotifications()
    }

    fun setReleaseSessionAfterSync(enabled: Boolean) {
        prefsStore.saveReleaseSessionAfterSync(enabled)
        _uiState.update { it.copy(releaseSessionAfterSync = enabled) }
    }

    fun setNotificationsEnabled(enabled: Boolean) {
        prefsStore.saveNotificationsEnabled(enabled)
        _uiState.update { it.copy(notificationsEnabled = enabled) }
        syncWidgetsAndNotifications()
    }

    fun setLiveShiftNotificationEnabled(enabled: Boolean) {
        prefsStore.saveLiveShiftNotificationEnabled(enabled)
        _uiState.update { it.copy(liveShiftNotificationEnabled = enabled) }
        syncWidgetsAndNotifications()
    }

    fun setEsproFallbackEnabled(enabled: Boolean) {
        prefsStore.saveEsproFallbackEnabled(enabled)
        _uiState.update { it.copy(esproFallbackEnabled = enabled) }
    }

    fun setAutoRefreshMinutes(minutes: Int) {
        prefsStore.saveAutoRefreshMinutes(minutes)
        _uiState.update { it.copy(autoRefreshMinutes = minutes) }
        if (_uiState.value.hasSavedCredentials) {
            AttendanceSyncWorker.schedulePeriodic(appContext, minutes)
            restartAutoRefreshLoop()
        }
    }

    // MARK: - Pay Period Actions

    fun stepPayPeriod(delta: Int) {
        val nextPeriod = _uiState.value.selectedPeriod.stepped(delta)
        val merged = loadCachedRecordsForPeriod(nextPeriod, _uiState.value.currentMonthSnapshot) +
            _uiState.value.payPeriodRecordsByDate
        _uiState.update { st ->
            st.copy(
                selectedPeriod = nextPeriod,
                payPeriodRecordsByDate = merged,
                payPeriodEvaluation = computePayPeriodEval(
                    nextPeriod,
                    merged,
                    st.holidays,
                    st.plannedOverrides,
                    st.thirdSatOverrides,
                    st.halfDayDates,
                    st.dayModeOverrides,
                    st.payPeriodTargetPct,
                    st.nowMillis
                )
            )
        }
    }

    fun jumpToCurrentPayPeriod() {
        val stNow = _uiState.value
        val nextPeriod = PayPeriodIdentifier.current(stNow.nowMillis, stNow.payPeriodCycleStartDay)
        val merged = loadCachedRecordsForPeriod(nextPeriod, stNow.currentMonthSnapshot) +
            stNow.payPeriodRecordsByDate
        _uiState.update { st ->
            st.copy(
                selectedPeriod = nextPeriod,
                payPeriodRecordsByDate = merged,
                payPeriodEvaluation = computePayPeriodEval(
                    nextPeriod,
                    merged,
                    st.holidays,
                    st.plannedOverrides,
                    st.thirdSatOverrides,
                    st.halfDayDates,
                    st.dayModeOverrides,
                    st.payPeriodTargetPct,
                    st.nowMillis
                )
            )
        }
        syncWidgetsAndNotifications()
    }

    fun setPayPeriodCycleStartDay(day: Int) {
        val safeDay = PayPeriodIdentifier.sanitizeStartDay(day)
        val stBefore = _uiState.value
        if (stBefore.payPeriodCycleStartDay == safeDay) return
        prefsStore.savePayPeriodCycleStartDay(safeDay)
        val nextPeriod = PayPeriodIdentifier.current(stBefore.nowMillis, safeDay)
        val merged = loadCachedRecordsForPeriod(nextPeriod, stBefore.currentMonthSnapshot) +
            stBefore.payPeriodRecordsByDate
        _uiState.update { st ->
            st.copy(
                payPeriodCycleStartDay = safeDay,
                selectedPeriod = nextPeriod,
                payPeriodRecordsByDate = merged,
                payPeriodEvaluation = computePayPeriodEval(
                    nextPeriod,
                    merged,
                    st.holidays,
                    st.plannedOverrides,
                    st.thirdSatOverrides,
                    st.halfDayDates,
                    st.dayModeOverrides,
                    st.payPeriodTargetPct,
                    st.nowMillis
                )
            )
        }
        syncWidgetsAndNotifications()
    }

    fun setThreeHalfDaysEqualOneFull(enabled: Boolean) {
        if (_uiState.value.threeHalfDaysEqualOneFull == enabled) return
        prefsStore.saveThreeHalfDaysEqualOneFull(enabled)
        _uiState.update { st ->
            st.copy(
                threeHalfDaysEqualOneFull = enabled,
                payPeriodEvaluation = computePayPeriodEval(
                    st.selectedPeriod,
                    st.payPeriodRecordsByDate,
                    st.holidays,
                    st.plannedOverrides,
                    st.thirdSatOverrides,
                    st.halfDayDates,
                    st.dayModeOverrides,
                    st.payPeriodTargetPct,
                    st.nowMillis,
                    threeHalfDaysEqualOneFull = enabled
                )
            )
        }
        syncWidgetsAndNotifications()
    }

    fun hasCachedBothPeriodMonths(): Boolean {
        val p = _uiState.value.selectedPeriod
        val (sy, sm) = p.startYearMonth
        return cache.load(sy, sm) != null && cache.load(p.endYear, p.endMonth) != null
    }

    fun syncPayPeriod() {
        val creds = secureStore.loadCredentials() ?: return
        if (_uiState.value.isPeriodSyncing) return
        periodRetryJob?.cancel()
        _uiState.update {
            it.copy(isPeriodSyncing = true, periodErrorMessage = null, periodNextRetryAtMillis = null)
        }

        val st = _uiState.value
        val (startYear, startMonth) = st.selectedPeriod.startYearMonth
        val endYear = st.selectedPeriod.endYear
        val endMonth = st.selectedPeriod.endMonth
        val ld = IstTime.localDate(st.nowMillis)

        viewModelScope.launch {
            try {
                val curSnap = kpClient.fetchCurrentMonth(creds)
                cache.save(curSnap)

                val startSnap = if (startYear == ld.year && startMonth == ld.monthValue) {
                    curSnap
                } else {
                    kpClient.fetchMonth(startYear, startMonth, creds).also { cache.save(it) }
                }

                val endSnap = when {
                    endYear == ld.year && endMonth == ld.monthValue -> curSnap
                    endYear == startYear && endMonth == startMonth -> startSnap
                    else -> kpClient.fetchMonth(endYear, endMonth, creds).also { cache.save(it) }
                }

                if (st.releaseSessionAfterSync) {
                    kpClient.logoutFromServer()
                }
                periodRetryAttempt = 0
                mergePayPeriodSnapshots(listOf(curSnap, startSnap, endSnap), fromFallback = false, fallbackNote = null)
            } catch (kpError: KnowledgeProException) {
                if (st.releaseSessionAfterSync) kpClient.logoutFromServer()
                handlePayPeriodFailure(kpError.message ?: "Sync failed", kpError.isRetryableNetworkError)
            } catch (t: Throwable) {
                if (st.releaseSessionAfterSync) kpClient.logoutFromServer()
                handlePayPeriodFailure(t.localizedMessage ?: "Network error", true)
            }
            _uiState.update { it.copy(isPeriodSyncing = false) }
        }
    }

    private suspend fun handlePayPeriodFailure(kpReason: String, kpRetryable: Boolean) {
        val st = _uiState.value
        val esproSession = if (st.esproFallbackEnabled) secureStore.loadESProSession() else null
        if (st.esproFallbackEnabled && esproSession != null) {
            try {
                val profile = st.currentMonthSnapshot?.profile ?: st.snapshot?.profile
                val (snaps, updatedSession) = esproClient.fetchRecentWindowSnapshots(esproSession, profile)
                if (updatedSession != esproSession) {
                    secureStore.saveESProSession(updatedSession)
                }
                snaps.forEach { cache.save(it) }
                mergePayPeriodSnapshots(
                    snaps,
                    fromFallback = true,
                    fallbackNote = "Pay period updated from ESPro backup ($kpReason)."
                )
                if (kpRetryable) schedulePeriodAutoRetry()
                return
            } catch (esproErr: ESProException) {
                _uiState.update {
                    it.copy(
                        periodEsproNeedsReauth = esproErr is ESProException.SessionExpired,
                        periodErrorMessage = "$kpReason (ESPro backup unavailable: ${esproErr.message})"
                    )
                }
            } catch (t: Throwable) {
                _uiState.update {
                    it.copy(periodErrorMessage = "$kpReason (ESPro backup unavailable: ${t.localizedMessage})")
                }
            }
        } else {
            _uiState.update { it.copy(periodErrorMessage = kpReason) }
        }
        if (kpRetryable) schedulePeriodAutoRetry()
    }

    private fun schedulePeriodAutoRetry() {
        periodRetryJob?.cancel()
        val delaySec = RETRY_DELAYS_SECONDS[minOf(periodRetryAttempt, RETRY_DELAYS_SECONDS.lastIndex)]
        periodRetryAttempt++
        val nextAt = IstTime.nowMillis() + delaySec * 1000L
        _uiState.update { it.copy(periodNextRetryAtMillis = nextAt) }
        periodRetryJob = viewModelScope.launch {
            delay(delaySec * 1000L)
            _uiState.update { it.copy(periodNextRetryAtMillis = null) }
            syncPayPeriod()
        }
    }

    private fun mergePayPeriodSnapshots(
        snapshots: List<AttendanceSnapshot>,
        fromFallback: Boolean,
        fallbackNote: String?
    ) {
        _uiState.update { st ->
            val merged = st.payPeriodRecordsByDate.toMutableMap()
            for (snap in snapshots) {
                for (day in snap.days) {
                    merged[day.dateString] = day
                }
            }
            st.copy(
                payPeriodRecordsByDate = merged,
                periodLastSyncedAtMillis = IstTime.nowMillis(),
                periodIsUsingFallbackData = fromFallback,
                periodFallbackStatusMessage = fallbackNote,
                periodEsproNeedsReauth = false,
                periodErrorMessage = null,
                payPeriodEvaluation = computePayPeriodEval(
                    st.selectedPeriod,
                    merged,
                    st.holidays,
                    st.plannedOverrides,
                    st.thirdSatOverrides,
                    st.halfDayDates,
                    st.dayModeOverrides,
                    st.payPeriodTargetPct,
                    st.nowMillis
                )
            )
        }
        syncWidgetsAndNotifications()
    }

    fun setPlannedOverride(dateString: String, override: PlannedDayOverride) {
        val next = _uiState.value.plannedOverrides.toMutableMap()
        if (override == PlannedDayOverride.NONE) next.remove(dateString) else next[dateString] = override
        prefsStore.savePlannedOverrides(next)
        _uiState.update { st ->
            st.copy(
                plannedOverrides = next,
                payPeriodEvaluation = computePayPeriodEval(
                    st.selectedPeriod,
                    st.payPeriodRecordsByDate,
                    st.holidays,
                    next,
                    st.thirdSatOverrides,
                    st.halfDayDates,
                    st.dayModeOverrides,
                    st.payPeriodTargetPct,
                    st.nowMillis
                )
            )
        }
    }

    fun clearPlannedLeaves() {
        prefsStore.savePlannedOverrides(emptyMap())
        _uiState.update { st ->
            st.copy(
                plannedOverrides = emptyMap(),
                payPeriodEvaluation = computePayPeriodEval(
                    st.selectedPeriod,
                    st.payPeriodRecordsByDate,
                    st.holidays,
                    emptyMap(),
                    st.thirdSatOverrides,
                    st.halfDayDates,
                    st.dayModeOverrides,
                    st.payPeriodTargetPct,
                    st.nowMillis
                )
            )
        }
    }

    fun toggleThirdSaturdayWorking(dateString: String) {
        val st = _uiState.value
        val cur = st.thirdSatOverrides[dateString] ?: (dateString in HolidayCatalog.officialWorkingThirdSaturdays)
        val next = st.thirdSatOverrides.toMutableMap().apply { put(dateString, !cur) }
        prefsStore.saveThirdSatOverrides(next)
        _uiState.update {
            it.copy(
                thirdSatOverrides = next,
                payPeriodEvaluation = computePayPeriodEval(
                    it.selectedPeriod,
                    it.payPeriodRecordsByDate,
                    it.holidays,
                    it.plannedOverrides,
                    next,
                    it.halfDayDates,
                    it.dayModeOverrides,
                    it.payPeriodTargetPct,
                    it.nowMillis
                )
            )
        }
    }

    fun toggleHoliday(dateString: String) {
        val list = _uiState.value.holidays.toMutableList()
        val idx = list.indexOfFirst { it.dateString == dateString }
        if (idx < 0 || list[idx].kind.isGuaranteed) return
        list[idx] = list[idx].copy(isEnabled = !list[idx].isEnabled)
        prefsStore.saveHolidays(list)
        _uiState.update {
            it.copy(
                holidays = list,
                payPeriodEvaluation = computePayPeriodEval(
                    it.selectedPeriod,
                    it.payPeriodRecordsByDate,
                    list,
                    it.plannedOverrides,
                    it.thirdSatOverrides,
                    it.halfDayDates,
                    it.dayModeOverrides,
                    it.payPeriodTargetPct,
                    it.nowMillis
                )
            )
        }
    }

    fun addCustomHoliday(dateMillis: Long, name: String) {
        val trimmed = name.trim()
        if (trimmed.isEmpty()) return
        val dateStr = IstTime.formatDdMmYyyy(dateMillis)
        val list = _uiState.value.holidays.toMutableList()
        val idx = list.indexOfFirst { it.dateString == dateStr }
        if (idx >= 0) {
            if (list[idx].kind.isGuaranteed) return
            list[idx] = HolidayEntry(dateStr, trimmed, HolidayKind.CUSTOM, true)
        } else {
            list += HolidayEntry(dateStr, trimmed, HolidayKind.CUSTOM, true)
            list.sortBy { IstTime.parseDdMmYyyyStartOfDayMillis(it.dateString) ?: Long.MAX_VALUE }
        }
        prefsStore.saveHolidays(list)
        _uiState.update {
            it.copy(
                holidays = list,
                payPeriodEvaluation = computePayPeriodEval(
                    it.selectedPeriod,
                    it.payPeriodRecordsByDate,
                    list,
                    it.plannedOverrides,
                    it.thirdSatOverrides,
                    it.halfDayDates,
                    it.dayModeOverrides,
                    it.payPeriodTargetPct,
                    it.nowMillis
                )
            )
        }
    }

    fun removeCustomHoliday(dateString: String) {
        val list = _uiState.value.holidays.filterNot { it.dateString == dateString && it.kind == HolidayKind.CUSTOM }
        prefsStore.saveHolidays(list)
        _uiState.update {
            it.copy(
                holidays = list,
                payPeriodEvaluation = computePayPeriodEval(
                    it.selectedPeriod,
                    it.payPeriodRecordsByDate,
                    list,
                    it.plannedOverrides,
                    it.thirdSatOverrides,
                    it.halfDayDates,
                    it.dayModeOverrides,
                    it.payPeriodTargetPct,
                    it.nowMillis
                )
            )
        }
    }

    // MARK: - CSV Export & Updates

    fun exportSelectedMonthCsv(): String {
        val st = _uiState.value
        val lines = mutableListOf("Date,Day,In Time,Out Time,Total Hours,Target Hours,Status")
        val dayFmt = DateTimeFormatter.ofPattern("EEE", Locale.US)

        for (day in st.activeDays) {
            val ld = IstTime.localDate(day.dateMillis)
            val weekday = dayFmt.format(ld)
            val mode = st.modeFor(day)
            val target = st.policy.targetSeconds(day.dateMillis, mode)
            val workedStr = if (day.inMillis != null) {
                TimeFormatting.hms(day.workedDurationSeconds(st.nowMillis, st.policy, mode))
            } else ""
            val targetStr = if (target > 0) TimeFormatting.hoursMinutes(target) else "0m"
            val row = listOf(
                day.dateString,
                weekday,
                day.inTimeText,
                day.outTimeText,
                workedStr,
                targetStr,
                day.status.label
            ).joinToString(",") { "\"${it.replace("\"", "\"\"")}\"" }
            lines += row
        }
        return lines.joinToString("\n")
    }

    fun checkForUpdates(force: Boolean = false) {
        val st = _uiState.value
        if (st.isCheckingUpdates) return
        val nowMs = IstTime.nowMillis()
        if (!force && st.latestRelease != null && (nowMs - lastUpdateCheckMillis) < 1_800_000L) return

        _uiState.update { it.copy(isCheckingUpdates = true, updateErrorMessage = null) }
        viewModelScope.launch {
            val result = releaseUpdater.checkForUpdates()
            lastUpdateCheckMillis = IstTime.nowMillis()
            _uiState.update {
                it.copy(
                    isCheckingUpdates = false,
                    latestRelease = result.release ?: it.latestRelease,
                    hasUpdateAvailable = result.hasUpdateAvailable,
                    updateErrorMessage = result.errorMessage
                )
            }
        }
    }

    // MARK: - Widget & Notification Sync

    fun syncWidgetsAndNotifications() {
        val st = _uiState.value
        val currentSnap = st.currentMonthSnapshot ?: st.snapshot
        if (currentSnap != null) {
            val shared = AttendanceSyncWorker.buildSharedSnapshot(
                currentSnap = currentSnap,
                policy = st.policy,
                dayModes = st.dayModeOverrides,
                payEval = st.payPeriodEvaluation,
                nowMillis = st.nowMillis
            )
            if (shared != null) {
                widgetStore.save(shared)
                _uiState.update { it.copy(lastWidgetPushMillis = shared.syncedAtMillis) }
                notificationManager.updateOrCancelLiveShiftNotification(
                    snapshot = shared,
                    enabled = st.liveShiftNotificationEnabled,
                    nowMillis = st.nowMillis
                )
            }
            val today = st.todayRecord
            if (st.notificationsEnabled && today != null) {
                notificationManager.scheduleTargetNotificationIfNeeded(
                    day = today,
                    policy = st.policy,
                    mode = st.modeFor(today),
                    nowMillis = st.nowMillis
                )
            }
        }
        viewModelScope.launch { KPAttendanceGlanceWidget.refreshAll(appContext) }
    }

    private fun loadCachedRecordsForPeriod(
        period: PayPeriodIdentifier,
        currentSnap: AttendanceSnapshot?
    ): Map<String, AttendanceDay> {
        val map = LinkedHashMap<String, AttendanceDay>()
        val (sy, sm) = period.startYearMonth
        cache.load(sy, sm)?.days?.forEach { map[it.dateString] = it }
        cache.load(period.endYear, period.endMonth)?.days?.forEach { map[it.dateString] = it }
        currentSnap?.days?.forEach { map[it.dateString] = it }
        return map
    }

    private fun computePayPeriodEval(
        period: PayPeriodIdentifier,
        records: Map<String, AttendanceDay>,
        holidays: List<HolidayEntry>,
        planned: Map<String, PlannedDayOverride>,
        thirdSat: Map<String, Boolean>,
        halfDays: Set<String>,
        dayModes: Map<String, DayScheduleMode>,
        targetPct: Double,
        nowMs: Long,
        threeHalfDaysEqualOneFull: Boolean = _uiState.value.threeHalfDaysEqualOneFull
    ): PayPeriodEvaluation = PayPeriodCalculator.evaluate(
        period = period,
        recordsByDate = records,
        holidaysByDate = holidays.associateBy { it.dateString },
        overridesByDate = planned,
        thirdSatOverrides = thirdSat,
        halfDayDates = halfDays,
        fullDaySaturdayDates = dayModes.filterValues { it == DayScheduleMode.FULL_DAY }.keys,
        targetPercentage = targetPct / 100.0,
        threeHalfDaysEqualOneFull = threeHalfDaysEqualOneFull,
        referenceNowMillis = nowMs
    )

    override fun onCleared() {
        super.onCleared()
        runCatching { connectivityManager?.unregisterNetworkCallback(networkCallback) }
    }

    companion object {
        private val RETRY_DELAYS_SECONDS = listOf(5, 15, 30, 60)
    }
}
