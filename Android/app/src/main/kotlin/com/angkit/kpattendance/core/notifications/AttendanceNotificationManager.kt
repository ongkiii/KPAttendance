package com.angkit.kpattendance.core.notifications

import android.Manifest
import android.app.AlarmManager
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import com.angkit.kpattendance.MainActivity
import com.angkit.kpattendance.R
import com.angkit.kpattendance.core.model.AttendanceDay
import com.angkit.kpattendance.core.model.AttendanceStatus
import com.angkit.kpattendance.core.model.DayScheduleMode
import com.angkit.kpattendance.core.model.SchedulePolicy
import com.angkit.kpattendance.core.model.SharedPunchSnapshot
import com.angkit.kpattendance.core.storage.AppPreferencesStore
import com.angkit.kpattendance.core.sync.AttendanceSyncWorker
import com.angkit.kpattendance.core.util.IstTime
import com.angkit.kpattendance.core.util.TimeFormatting
import java.util.Locale

class AttendanceAlarmReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val dateString = intent.getStringExtra(EXTRA_DATE_STRING) ?: return
        val targetDisplay = intent.getStringExtra(EXTRA_TARGET_DISPLAY) ?: "target time"
        val minHoursDisplay = intent.getStringExtra(EXTRA_MIN_HOURS) ?: "7h 00m"
        AttendanceNotificationManager(context).deliverTargetReachedNotification(
            dateString = dateString,
            targetDisplay = targetDisplay,
            minHoursDisplay = minHoursDisplay
        )
    }

    companion object {
        const val EXTRA_DATE_STRING = "extra_date_string"
        const val EXTRA_TARGET_DISPLAY = "extra_target_display"
        const val EXTRA_MIN_HOURS = "extra_min_hours"
    }
}

class ShiftNotificationActionReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        when (intent.action) {
            ACTION_SYNC_NOW -> AttendanceSyncWorker.enqueueImmediateSync(context)
            ACTION_STOP_LIVE -> {
                AppPreferencesStore(context).saveLiveShiftNotificationEnabled(false)
                AttendanceNotificationManager(context).cancelLiveShiftNotification()
            }
        }
    }

    companion object {
        const val ACTION_SYNC_NOW = "com.angkit.kpattendance.action.SYNC_NOW"
        const val ACTION_STOP_LIVE = "com.angkit.kpattendance.action.STOP_LIVE"
    }
}

class AttendanceNotificationManager(private val context: Context) {
    private val appContext = context.applicationContext
    private val prefs = appContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
    private val notifManager =
        appContext.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager

    fun ensureChannels() {
        val targetChannel = NotificationChannel(
            CHANNEL_TARGET_REACHED,
            "Minimum Hours Completed",
            NotificationManager.IMPORTANCE_HIGH
        ).apply {
            description = "Alerts when your daily minimum required work hours are complete."
            enableVibration(true)
        }
        val liveChannel = NotificationChannel(
            CHANNEL_LIVE_SHIFT,
            "Live Shift Timer",
            NotificationManager.IMPORTANCE_LOW
        ).apply {
            description = "Ongoing live shift elapsed timer and target punch-out summary."
            setShowBadge(false)
        }
        notifManager.createNotificationChannel(targetChannel)
        notifManager.createNotificationChannel(liveChannel)
    }

    fun hasNotificationPermission(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return true
        return ContextCompat.checkSelfPermission(
            appContext,
            Manifest.permission.POST_NOTIFICATIONS
        ) == PackageManager.PERMISSION_GRANTED
    }

    fun scheduleTargetNotificationIfNeeded(
        day: AttendanceDay,
        policy: SchedulePolicy,
        mode: DayScheduleMode,
        nowMillis: Long = IstTime.nowMillis()
    ) {
        if (day.status != AttendanceStatus.InProgress) {
            cancelTargetAlarm(day.dateString)
            return
        }
        val target = policy.targetSeconds(day.dateMillis, mode)
        if (target <= 0.0) {
            cancelTargetAlarm(day.dateString)
            return
        }
        val targetOutMillis = day.targetPunchOutMillis(policy, mode) ?: return
        if (targetOutMillis <= nowMillis) {
            notifyTargetReachedIfNeeded(day, policy, mode, nowMillis)
            return
        }
        if (wasNotified(day.dateString)) {
            return
        }

        val alarmManager = appContext.getSystemService(Context.ALARM_SERVICE) as? AlarmManager ?: return
        val pi = alarmPendingIntent(
            dateString = day.dateString,
            targetDisplay = TimeFormatting.timeOfDay12h(targetOutMillis),
            minHoursDisplay = TimeFormatting.hoursMinutes(target)
        )
        runCatching {
            val canExact = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                alarmManager.canScheduleExactAlarms()
            } else {
                true
            }
            if (canExact) {
                alarmManager.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, targetOutMillis, pi)
            } else {
                alarmManager.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, targetOutMillis, pi)
            }
        }
    }

    fun resetNotifiedIfTargetNotMet(
        day: AttendanceDay,
        policy: SchedulePolicy,
        mode: DayScheduleMode,
        nowMillis: Long = IstTime.nowMillis()
    ) {
        if (!day.meetsTarget(policy, mode, nowMillis) && wasNotified(day.dateString)) {
            prefs.edit().remove("$KEY_NOTIFIED_PREFIX${day.dateString}").apply()
        }
    }

    fun notifyTargetReachedIfNeeded(
        day: AttendanceDay,
        policy: SchedulePolicy,
        mode: DayScheduleMode,
        nowMillis: Long = IstTime.nowMillis()
    ) {
        if (day.status != AttendanceStatus.InProgress) return
        val target = policy.targetSeconds(day.dateMillis, mode)
        if (target <= 0.0) return
        if (!day.meetsTarget(policy, mode, nowMillis)) return
        if (wasNotified(day.dateString)) return

        val targetOut = day.targetPunchOutMillis(policy, mode)
        val targetDisplay = targetOut?.let { TimeFormatting.timeOfDay12h(it) } ?: "target time"
        deliverTargetReachedNotification(
            dateString = day.dateString,
            targetDisplay = targetDisplay,
            minHoursDisplay = TimeFormatting.hoursMinutes(target)
        )
    }

    fun deliverTargetReachedNotification(
        dateString: String,
        targetDisplay: String,
        minHoursDisplay: String
    ) {
        if (wasNotified(dateString)) return
        if (!hasNotificationPermission()) return

        ensureChannels()
        markNotified(dateString)

        val openIntent = Intent(appContext, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val contentPi = PendingIntent.getActivity(
            appContext,
            100,
            openIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        val body = "You've reached $minHoursDisplay for today (target $targetDisplay). You can punch out now!"
        val notification = NotificationCompat.Builder(appContext, CHANNEL_TARGET_REACHED)
            .setSmallIcon(R.drawable.ic_stat_kp_clock)
            .setContentTitle("Minimum Hours Completed")
            .setContentText(body)
            .setStyle(NotificationCompat.BigTextStyle().bigText(body))
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setAutoCancel(true)
            .setContentIntent(contentPi)
            .build()

        runCatching {
            NotificationManagerCompat.from(appContext).notify(TARGET_NOTIFICATION_ID, notification)
        }
    }

    fun updateOrCancelLiveShiftNotification(
        snapshot: SharedPunchSnapshot?,
        enabled: Boolean,
        nowMillis: Long = IstTime.nowMillis()
    ) {
        if (!enabled || snapshot == null || !snapshot.isActivePunch || !hasNotificationPermission()) {
            cancelLiveShiftNotification()
            return
        }
        val effStart = snapshot.effectiveStartMillis ?: snapshot.inMillis ?: run {
            cancelLiveShiftNotification()
            return
        }

        ensureChannels()

        val workedSeconds = snapshot.workedDurationSeconds(nowMillis)
        val targetSeconds = maxOf(60.0, snapshot.targetSeconds)
        val progressMax = (targetSeconds / 60.0).toInt().coerceAtLeast(1)
        val progressCurrent = (workedSeconds / 60.0).toInt().coerceIn(0, progressMax)
        val met = workedSeconds >= snapshot.targetSeconds && snapshot.targetSeconds > 0

        val openIntent = Intent(appContext, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val contentPi = PendingIntent.getActivity(
            appContext,
            101,
            openIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        val syncPi = PendingIntent.getBroadcast(
            appContext,
            102,
            Intent(appContext, ShiftNotificationActionReceiver::class.java).apply {
                action = ShiftNotificationActionReceiver.ACTION_SYNC_NOW
            },
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        val stopPi = PendingIntent.getBroadcast(
            appContext,
            103,
            Intent(appContext, ShiftNotificationActionReceiver::class.java).apply {
                action = ShiftNotificationActionReceiver.ACTION_STOP_LIVE
            },
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        val targetCompact = if (snapshot.targetSeconds > 0.0) {
            TimeFormatting.compactHoursMinutes(snapshot.targetSeconds)
        } else if (snapshot.isSaturday) "4h" else "7h"
        val title = if (met) {
            if (snapshot.isSaturday) "Saturday Shift • Target Met ✓" else "Campus Shift • Target Met ✓"
        } else {
            val outText = snapshot.targetOutMillis?.let { "Min Out ${TimeFormatting.timeOfDay12h(it)}" } ?: "Active"
            if (snapshot.isSaturday) "Saturday ($targetCompact) • $outText" else "Campus ($targetCompact) • $outText"
        }

        val subParts = mutableListOf<String>()
        snapshot.inMillis?.let { subParts += "In ${TimeFormatting.timeOfDay12h(it)}" }
        snapshot.payPeriodCurrentPct?.let {
            subParts += String.format(Locale.US, "85%% Cycle %.1f%%", it)
        }
        snapshot.payPeriodLeaveBudgetDays?.let {
            subParts += String.format(Locale.US, "Leave %.1fd", it)
        }
        val subText = subParts.joinToString(" • ").ifEmpty { snapshot.statusLabel }

        val builder = NotificationCompat.Builder(appContext, CHANNEL_LIVE_SHIFT)
            .setSmallIcon(R.drawable.ic_stat_kp_clock)
            .setContentTitle(title)
            .setContentText(subText)
            .setWhen(effStart)
            .setShowWhen(true)
            .setUsesChronometer(true)
            .setChronometerCountDown(false)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setSilent(true)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setContentIntent(contentPi)
            .addAction(0, "Sync", syncPi)
            .addAction(0, "Stop", stopPi)

        if (snapshot.targetSeconds > 0.0) {
            builder.setProgress(progressMax, progressCurrent, false)
        }

        runCatching {
            NotificationManagerCompat.from(appContext).notify(LIVE_SHIFT_NOTIFICATION_ID, builder.build())
        }
    }

    fun cancelLiveShiftNotification() {
        runCatching {
            NotificationManagerCompat.from(appContext).cancel(LIVE_SHIFT_NOTIFICATION_ID)
        }
    }

    fun cancelTargetAlarm(dateString: String) {
        val alarmManager = appContext.getSystemService(Context.ALARM_SERVICE) as? AlarmManager ?: return
        val pi = alarmPendingIntent(dateString, "", "")
        alarmManager.cancel(pi)
    }

    private fun alarmPendingIntent(
        dateString: String,
        targetDisplay: String,
        minHoursDisplay: String
    ): PendingIntent {
        val intent = Intent(appContext, AttendanceAlarmReceiver::class.java).apply {
            action = "com.angkit.kpattendance.TARGET_ALARM.$dateString"
            putExtra(AttendanceAlarmReceiver.EXTRA_DATE_STRING, dateString)
            putExtra(AttendanceAlarmReceiver.EXTRA_TARGET_DISPLAY, targetDisplay)
            putExtra(AttendanceAlarmReceiver.EXTRA_MIN_HOURS, minHoursDisplay)
        }
        return PendingIntent.getBroadcast(
            appContext,
            dateString.hashCode(),
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
    }

    private fun wasNotified(dateString: String): Boolean =
        prefs.getBoolean("$KEY_NOTIFIED_PREFIX$dateString", false)

    private fun markNotified(dateString: String) {
        prefs.edit().putBoolean("$KEY_NOTIFIED_PREFIX$dateString", true).apply()
    }

    companion object {
        const val CHANNEL_TARGET_REACHED = "kp_target_reached"
        const val CHANNEL_LIVE_SHIFT = "kp_live_shift"
        private const val TARGET_NOTIFICATION_ID = 2001
        private const val LIVE_SHIFT_NOTIFICATION_ID = 2002
        private const val PREFS_NAME = "kp_notification_state"
        private const val KEY_NOTIFIED_PREFIX = "kp.notified."
    }
}
