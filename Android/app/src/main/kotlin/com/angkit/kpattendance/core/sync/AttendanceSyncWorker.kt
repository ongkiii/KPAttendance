package com.angkit.kpattendance.core.sync

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import androidx.work.Constraints
import androidx.work.CoroutineWorker
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.ExistingWorkPolicy
import androidx.work.NetworkType
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.WorkerParameters
import com.angkit.kpattendance.core.model.AttendanceSnapshot
import com.angkit.kpattendance.core.model.DayScheduleMode
import com.angkit.kpattendance.core.model.SchedulePolicy
import com.angkit.kpattendance.core.model.SharedPunchSnapshot
import com.angkit.kpattendance.core.notifications.AttendanceNotificationManager
import com.angkit.kpattendance.core.payperiod.PayPeriodCalculator
import com.angkit.kpattendance.core.payperiod.PayPeriodEvaluation
import com.angkit.kpattendance.core.payperiod.PayPeriodIdentifier
import com.angkit.kpattendance.core.network.ESProClient
import com.angkit.kpattendance.core.network.KnowledgeProClient
import com.angkit.kpattendance.core.storage.AppPreferencesStore
import com.angkit.kpattendance.core.storage.AttendanceCache
import com.angkit.kpattendance.core.storage.SecureKeyValueStore
import com.angkit.kpattendance.core.storage.WidgetSnapshotStore
import com.angkit.kpattendance.core.util.IstTime
import com.angkit.kpattendance.widget.KPAttendanceGlanceWidget
import java.util.concurrent.TimeUnit

class BootCompletedReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != Intent.ACTION_BOOT_COMPLETED) return
        val secure = SecureKeyValueStore(context)
        if (secure.loadCredentials() != null) {
            val prefs = AppPreferencesStore(context)
            AttendanceSyncWorker.schedulePeriodic(context, prefs.loadAutoRefreshMinutes())
            AttendanceSyncWorker.enqueueImmediateSync(context)
        }
    }
}

class AttendanceSyncWorker(
    appContext: Context,
    params: WorkerParameters
) : CoroutineWorker(appContext, params) {

    override suspend fun doWork(): Result {
        val secure = SecureKeyValueStore(applicationContext)
        val creds = secure.loadCredentials() ?: return Result.success()

        val prefs = AppPreferencesStore(applicationContext)
        val cache = AttendanceCache(applicationContext)
        val widgetStore = WidgetSnapshotStore(applicationContext)
        val notificationManager = AttendanceNotificationManager(applicationContext)

        val nowMillis = IstTime.nowMillis()
        val ld = IstTime.localDate(nowMillis)
        val releaseAfter = prefs.loadReleaseSessionAfterSync()
        val policy = prefs.loadPolicy()
        val dayModes = prefs.loadDayModeOverrides()

        val kpClient = KnowledgeProClient()
        val currentSnap: AttendanceSnapshot? = try {
            val (_, current) = kpClient.fetchSyncBundle(
                selectedYear = ld.year,
                selectedMonthIndex = ld.monthValue,
                credentials = creds,
                releaseSessionAfterSync = releaseAfter
            )
            cache.save(current)
            current
        } catch (_: Throwable) {
            if (prefs.loadEsproFallbackEnabled()) {
                val esproSession = secure.loadESProSession()
                if (esproSession != null) {
                    runCatching {
                        val esproClient = ESProClient()
                        val res = esproClient.fetchSyncBundle(
                            selectedYear = ld.year,
                            selectedMonthIndex = ld.monthValue,
                            esproSession = esproSession,
                            fallbackProfile = cache.load(ld.year, ld.monthValue)?.profile
                        )
                        if (res.third != esproSession) {
                            secure.saveESProSession(res.third)
                        }
                        cache.save(res.second)
                        res.second
                    }.getOrNull()
                } else null
            } else null
        }

        if (currentSnap != null) {
            val period = PayPeriodIdentifier.current(nowMillis)
            val (sy, sm) = period.startYearMonth
            val recordsByDate = LinkedHashMap<String, com.angkit.kpattendance.core.model.AttendanceDay>()
            cache.load(sy, sm)?.days?.forEach { recordsByDate[it.dateString] = it }
            cache.load(period.endYear, period.endMonth)?.days?.forEach { recordsByDate[it.dateString] = it }
            currentSnap.days.forEach { recordsByDate[it.dateString] = it }

            val holidaysByDate = prefs.loadHolidays().associateBy { it.dateString }
            val payEval = PayPeriodCalculator.evaluate(
                period = period,
                recordsByDate = recordsByDate,
                holidaysByDate = holidaysByDate,
                overridesByDate = prefs.loadPlannedOverrides(),
                thirdSatOverrides = prefs.loadThirdSatOverrides(),
                halfDayDates = prefs.loadHalfDayDates(),
                targetPercentage = prefs.loadPayPeriodTargetPct() / 100.0,
                referenceNowMillis = nowMillis
            )

            val shared = buildSharedSnapshot(
                currentSnap = currentSnap,
                policy = policy,
                dayModes = dayModes,
                payEval = payEval,
                nowMillis = nowMillis
            )
            if (shared != null) {
                widgetStore.save(shared)
                if (prefs.loadNotificationsEnabled()) {
                    val today = currentSnap.days.firstOrNull { IstTime.isSameIstDay(it.dateMillis, nowMillis) }
                    if (today != null) {
                        val todayMode = effectiveMode(today, policy, dayModes)
                        notificationManager.scheduleTargetNotificationIfNeeded(today, policy, todayMode, nowMillis)
                        notificationManager.notifyTargetReachedIfNeeded(today, policy, todayMode, nowMillis)
                    }
                }
                notificationManager.updateOrCancelLiveShiftNotification(
                    snapshot = shared,
                    enabled = prefs.loadLiveShiftNotificationEnabled(),
                    nowMillis = nowMillis
                )
            }
        }

        KPAttendanceGlanceWidget.refreshAll(applicationContext)
        return if (currentSnap != null) Result.success() else Result.retry()
    }

    companion object {
        private const val WORK_PERIODIC = "kp_attendance_periodic_sync"
        private const val WORK_IMMEDIATE = "kp_attendance_immediate_sync"

        fun schedulePeriodic(context: Context, intervalMinutes: Int) {
            val wm = WorkManager.getInstance(context.applicationContext)
            if (intervalMinutes <= 0) {
                wm.cancelUniqueWork(WORK_PERIODIC)
                return
            }
            val repeatMins = intervalMinutes.toLong().coerceAtLeast(15L)
            val req = PeriodicWorkRequestBuilder<AttendanceSyncWorker>(repeatMins, TimeUnit.MINUTES)
                .setConstraints(
                    Constraints.Builder()
                        .setRequiredNetworkType(NetworkType.CONNECTED)
                        .build()
                )
                .build()
            wm.enqueueUniquePeriodicWork(WORK_PERIODIC, ExistingPeriodicWorkPolicy.UPDATE, req)
        }

        fun enqueueImmediateSync(context: Context) {
            val wm = WorkManager.getInstance(context.applicationContext)
            val req = OneTimeWorkRequestBuilder<AttendanceSyncWorker>()
                .setConstraints(
                    Constraints.Builder()
                        .setRequiredNetworkType(NetworkType.CONNECTED)
                        .build()
                )
                .build()
            wm.enqueueUniqueWork(WORK_IMMEDIATE, ExistingWorkPolicy.REPLACE, req)
        }

        fun cancelAll(context: Context) {
            val wm = WorkManager.getInstance(context.applicationContext)
            wm.cancelUniqueWork(WORK_PERIODIC)
            wm.cancelUniqueWork(WORK_IMMEDIATE)
        }

        fun effectiveMode(
            day: com.angkit.kpattendance.core.model.AttendanceDay,
            policy: SchedulePolicy,
            overrides: Map<String, DayScheduleMode>
        ): DayScheduleMode {
            if (policy.isSaturday(day.dateMillis) || policy.isSunday(day.dateMillis)) {
                return DayScheduleMode.STANDARD
            }
            return overrides[day.dateString] ?: DayScheduleMode.STANDARD
        }

        fun buildSharedSnapshot(
            currentSnap: AttendanceSnapshot,
            policy: SchedulePolicy,
            dayModes: Map<String, DayScheduleMode>,
            payEval: PayPeriodEvaluation?,
            nowMillis: Long
        ): SharedPunchSnapshot? {
            val today = currentSnap.days.firstOrNull { IstTime.isSameIstDay(it.dateMillis, nowMillis) }
            val profile = currentSnap.profile
            if (today != null) {
                val mode = effectiveMode(today, policy, dayModes)
                val target = policy.targetSeconds(today.dateMillis, mode)
                val effStart = today.effectiveCountingStartMillis(policy, mode)
                val targetOut = today.targetPunchOutMillis(policy, mode)
                val isOff = today.status == com.angkit.kpattendance.core.model.AttendanceStatus.Sunday ||
                    today.status == com.angkit.kpattendance.core.model.AttendanceStatus.Holiday
                val completed = if (today.status == com.angkit.kpattendance.core.model.AttendanceStatus.InProgress) {
                    null
                } else {
                    today.workedDurationSeconds(nowMillis, policy, mode)
                }
                return SharedPunchSnapshot(
                    employeeName = profile.employeeName,
                    employeeId = profile.employeeId,
                    dateString = today.dateString,
                    statusLabel = today.status.label,
                    isActivePunch = today.status == com.angkit.kpattendance.core.model.AttendanceStatus.InProgress,
                    isOffDay = isOff,
                    isSaturday = policy.isSaturday(today.dateMillis),
                    winterTimingsEnabled = policy.winterTimingsEnabled,
                    inMillis = today.inMillis,
                    effectiveStartMillis = effStart,
                    outMillis = today.outMillis,
                    targetOutMillis = targetOut,
                    targetSeconds = target,
                    completedDurationSeconds = completed,
                    payPeriodCurrentPct = payEval?.currentPercentage,
                    payPeriodProjectedPct = payEval?.projectedPercentage,
                    payPeriodLeaveBudgetDays = payEval?.remainingLeaveBudgetWeight,
                    payPeriodTitle = payEval?.period?.displayTitle,
                    dataSource = currentSnap.source,
                    syncedAtMillis = nowMillis
                )
            }
            val isSun = policy.isSunday(nowMillis)
            return SharedPunchSnapshot(
                employeeName = profile.employeeName,
                employeeId = profile.employeeId,
                dateString = IstTime.formatDdMmYyyy(nowMillis),
                statusLabel = if (isSun) "Sunday" else "No Punch Yet",
                isActivePunch = false,
                isOffDay = isSun,
                isSaturday = policy.isSaturday(nowMillis),
                winterTimingsEnabled = policy.winterTimingsEnabled,
                targetSeconds = policy.targetSeconds(nowMillis, DayScheduleMode.STANDARD),
                payPeriodCurrentPct = payEval?.currentPercentage,
                payPeriodProjectedPct = payEval?.projectedPercentage,
                payPeriodLeaveBudgetDays = payEval?.remainingLeaveBudgetWeight,
                payPeriodTitle = payEval?.period?.displayTitle,
                dataSource = currentSnap.source,
                syncedAtMillis = nowMillis
            )
        }
    }
}
