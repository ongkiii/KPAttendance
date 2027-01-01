package com.angkit.kpattendance.core.storage

import android.content.Context
import com.angkit.kpattendance.core.model.AttendanceSnapshot
import com.angkit.kpattendance.core.model.DayScheduleMode
import com.angkit.kpattendance.core.model.SchedulePolicy
import com.angkit.kpattendance.core.model.SharedPunchSnapshot
import com.angkit.kpattendance.core.payperiod.HolidayCatalog
import com.angkit.kpattendance.core.payperiod.HolidayEntry
import com.angkit.kpattendance.core.payperiod.PlannedDayOverride
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import java.io.File
import java.util.Locale

class AttendanceCache(context: Context) {
    private val cacheDir = File(context.applicationContext.filesDir, "kp_attendance_cache")
    private val json = Json { ignoreUnknownKeys = true }

    private fun fileFor(year: Int, monthIndex: Int): File =
        File(cacheDir, String.format(Locale.US, "snapshot-%04d-%02d.json", year, monthIndex))

    fun save(snapshot: AttendanceSnapshot) {
        runCatching {
            if (!cacheDir.exists()) cacheDir.mkdirs()
            val target = fileFor(snapshot.year, snapshot.monthIndex)
            val tmp = File(cacheDir, "${target.name}.tmp")
            tmp.writeText(json.encodeToString(snapshot), Charsets.UTF_8)
            tmp.renameTo(target)
        }
    }

    fun load(year: Int, monthIndex: Int): AttendanceSnapshot? =
        runCatching {
            val f = fileFor(year, monthIndex)
            if (!f.exists()) return null
            json.decodeFromString<AttendanceSnapshot>(f.readText(Charsets.UTF_8))
        }.getOrNull()

    fun clearAll() {
        runCatching { cacheDir.deleteRecursively() }
    }
}

class AppPreferencesStore(context: Context) {
    private val prefs = context.applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
    private val json = Json { ignoreUnknownKeys = true }

    fun loadPolicy(): SchedulePolicy {
        val morningStart = prefs.getInt(KEY_MORNING_START_MIN, 7 * 60 + 45).coerceIn(300, 720)
        val rawCutoff = prefs.getInt(KEY_MORNING_CUTOFF_MIN, 9 * 60 + 15).coerceIn(300, 840)
        val morningCutoff = maxOf(morningStart, rawCutoff)
        val afternoonStart = prefs.getInt(KEY_AFTERNOON_START_MIN, 12 * 60 + 15).coerceIn(600, 1080)
        return SchedulePolicy(
            weekdayTargetSeconds = prefs.getFloat(KEY_WEEKDAY_SEC, 7 * 3600f).toDouble(),
            saturdayTargetSeconds = prefs.getFloat(KEY_SAT_SEC, 4 * 3600f).toDouble(),
            halfDayTargetSeconds = prefs.getFloat(KEY_HALFDAY_SEC, 4 * 3600f).toDouble(),
            enforceMorningStartFloor = prefs.getBoolean(KEY_ENFORCE_FLOOR, true),
            winterTimingsEnabled = prefs.getBoolean(KEY_WINTER_TIMINGS, false),
            morningStartMinutesFromMidnight = morningStart,
            morningCutoffMinutesFromMidnight = morningCutoff,
            afternoonStartMinutesFromMidnight = afternoonStart
        )
    }

    fun savePolicy(policy: SchedulePolicy) {
        prefs.edit()
            .putFloat(KEY_WEEKDAY_SEC, policy.weekdayTargetSeconds.toFloat())
            .putFloat(KEY_SAT_SEC, policy.saturdayTargetSeconds.toFloat())
            .putFloat(KEY_HALFDAY_SEC, policy.halfDayTargetSeconds.toFloat())
            .putBoolean(KEY_ENFORCE_FLOOR, policy.enforceMorningStartFloor)
            .putBoolean(KEY_WINTER_TIMINGS, policy.winterTimingsEnabled)
            .putInt(KEY_MORNING_START_MIN, policy.morningStartMinutesFromMidnight)
            .putInt(KEY_MORNING_CUTOFF_MIN, policy.morningCutoffMinutesFromMidnight)
            .putInt(KEY_AFTERNOON_START_MIN, policy.afternoonStartMinutesFromMidnight)
            .apply()
    }

    fun loadAutoRefreshMinutes(): Int = prefs.getInt(KEY_REFRESH_MINUTES, 10)
    fun saveAutoRefreshMinutes(minutes: Int) {
        prefs.edit().putInt(KEY_REFRESH_MINUTES, minutes).apply()
    }

    fun loadNotificationsEnabled(): Boolean = prefs.getBoolean(KEY_NOTIFICATIONS, true)
    fun saveNotificationsEnabled(enabled: Boolean) {
        prefs.edit().putBoolean(KEY_NOTIFICATIONS, enabled).apply()
    }

    fun loadLiveShiftNotificationEnabled(): Boolean = prefs.getBoolean(KEY_LIVE_SHIFT_NOTIF, true)
    fun saveLiveShiftNotificationEnabled(enabled: Boolean) {
        prefs.edit().putBoolean(KEY_LIVE_SHIFT_NOTIF, enabled).apply()
    }

    fun loadReleaseSessionAfterSync(): Boolean = prefs.getBoolean(KEY_RELEASE_AFTER_SYNC, true)
    fun saveReleaseSessionAfterSync(enabled: Boolean) {
        prefs.edit().putBoolean(KEY_RELEASE_AFTER_SYNC, enabled).apply()
    }

    fun loadEsproFallbackEnabled(): Boolean = prefs.getBoolean(KEY_ESPRO_FALLBACK, true)
    fun saveEsproFallbackEnabled(enabled: Boolean) {
        prefs.edit().putBoolean(KEY_ESPRO_FALLBACK, enabled).apply()
    }

    fun loadDayModeOverrides(): Map<String, DayScheduleMode> {
        val raw = prefs.getString(KEY_DAY_MODE_OVERRIDES, null) ?: return emptyMap()
        return runCatching { json.decodeFromString<Map<String, DayScheduleMode>>(raw) }.getOrDefault(emptyMap())
    }

    fun saveDayModeOverrides(overrides: Map<String, DayScheduleMode>) {
        prefs.edit().putString(KEY_DAY_MODE_OVERRIDES, json.encodeToString(overrides)).apply()
    }

    fun loadHolidays(): List<HolidayEntry> {
        val defaults = HolidayCatalog.defaultEntries()
        val raw = prefs.getString(KEY_HOLIDAYS, null) ?: return defaults
        val saved = runCatching { json.decodeFromString<List<HolidayEntry>>(raw) }.getOrNull()
            ?: return defaults
        val merged = LinkedHashMap<String, HolidayEntry>()
        defaults.forEach { merged[it.dateString] = it }
        for (item in saved) {
            val existing = merged[item.dateString]
            if (existing != null && existing.kind.isGuaranteed) continue
            merged[item.dateString] = item
        }
        return merged.values.sortedBy {
            com.angkit.kpattendance.core.util.IstTime.parseDdMmYyyyStartOfDayMillis(it.dateString)
                ?: Long.MAX_VALUE
        }
    }

    fun saveHolidays(holidays: List<HolidayEntry>) {
        prefs.edit().putString(KEY_HOLIDAYS, json.encodeToString(holidays)).apply()
    }

    fun loadPlannedOverrides(): Map<String, PlannedDayOverride> {
        val raw = prefs.getString(KEY_PLANNED_OVERRIDES, null) ?: return emptyMap()
        return runCatching { json.decodeFromString<Map<String, PlannedDayOverride>>(raw) }.getOrDefault(emptyMap())
    }

    fun savePlannedOverrides(map: Map<String, PlannedDayOverride>) {
        prefs.edit().putString(KEY_PLANNED_OVERRIDES, json.encodeToString(map)).apply()
    }

    fun loadThirdSatOverrides(): Map<String, Boolean> {
        val raw = prefs.getString(KEY_THIRD_SAT_OVERRIDES, null) ?: return emptyMap()
        return runCatching { json.decodeFromString<Map<String, Boolean>>(raw) }.getOrDefault(emptyMap())
    }

    fun saveThirdSatOverrides(map: Map<String, Boolean>) {
        prefs.edit().putString(KEY_THIRD_SAT_OVERRIDES, json.encodeToString(map)).apply()
    }

    fun loadHalfDayDates(): Set<String> {
        val raw = prefs.getString(KEY_HALF_DAY_DATES, null) ?: return emptySet()
        return runCatching { json.decodeFromString<Set<String>>(raw) }.getOrDefault(emptySet())
    }

    fun saveHalfDayDates(dates: Set<String>) {
        prefs.edit().putString(KEY_HALF_DAY_DATES, json.encodeToString(dates)).apply()
    }

    fun loadPayPeriodTargetPct(): Double {
        val pct = prefs.getFloat(KEY_TARGET_PCT, 85.0f).toDouble()
        return if (pct in 50.0..100.0) pct else 85.0
    }

    fun savePayPeriodTargetPct(pct: Double) {
        prefs.edit().putFloat(KEY_TARGET_PCT, pct.toFloat()).apply()
    }

    fun loadPayPeriodCycleStartDay(): Int {
        val day = prefs.getInt(KEY_CYCLE_START_DAY, com.angkit.kpattendance.core.payperiod.PayPeriodIdentifier.DEFAULT_CYCLE_START_DAY)
        return com.angkit.kpattendance.core.payperiod.PayPeriodIdentifier.sanitizeStartDay(day)
    }

    fun savePayPeriodCycleStartDay(day: Int) {
        prefs.edit().putInt(
            KEY_CYCLE_START_DAY,
            com.angkit.kpattendance.core.payperiod.PayPeriodIdentifier.sanitizeStartDay(day)
        ).apply()
    }

    fun loadThreeHalfDaysEqualOneFull(): Boolean =
        prefs.getBoolean(KEY_THREE_HALFS_ONE_FULL, false)

    fun saveThreeHalfDaysEqualOneFull(enabled: Boolean) {
        prefs.edit().putBoolean(KEY_THREE_HALFS_ONE_FULL, enabled).apply()
    }

    companion object {
        private const val PREFS_NAME = "kp_app_settings"
        private const val KEY_WEEKDAY_SEC = "kp.policy.weekdayTargetSeconds"
        private const val KEY_SAT_SEC = "kp.policy.saturdayTargetSeconds"
        private const val KEY_HALFDAY_SEC = "kp.policy.halfDayTargetSeconds"
        private const val KEY_ENFORCE_FLOOR = "kp.policy.enforceMorningStartFloor"
        private const val KEY_WINTER_TIMINGS = "kp.policy.winterTimingsEnabled"
        private const val KEY_MORNING_START_MIN = "kp.policy.morningStartMinutes"
        private const val KEY_MORNING_CUTOFF_MIN = "kp.policy.morningCutoffMinutes"
        private const val KEY_AFTERNOON_START_MIN = "kp.policy.afternoonStartMinutes"
        private const val KEY_DAY_MODE_OVERRIDES = "kp.policy.dayModeOverrides"
        private const val KEY_REFRESH_MINUTES = "kp.settings.autoRefreshMinutes"
        private const val KEY_NOTIFICATIONS = "kp.settings.notificationsEnabled"
        private const val KEY_LIVE_SHIFT_NOTIF = "kp.settings.liveShiftNotificationEnabled"
        private const val KEY_RELEASE_AFTER_SYNC = "kp.settings.releaseSessionAfterSync"
        private const val KEY_ESPRO_FALLBACK = "kp.settings.esproFallbackEnabled"
        private const val KEY_HOLIDAYS = "kp.payperiod.holidays.v1"
        private const val KEY_PLANNED_OVERRIDES = "kp.payperiod.plannedOverrides.v1"
        private const val KEY_THIRD_SAT_OVERRIDES = "kp.payperiod.thirdSatOverrides.v1"
        private const val KEY_HALF_DAY_DATES = "kp.payperiod.halfDayDates.v1"
        private const val KEY_TARGET_PCT = "kp.payperiod.targetPct.v1"
        private const val KEY_CYCLE_START_DAY = "kp.payperiod.cycleStartDay.v1"
        private const val KEY_THREE_HALFS_ONE_FULL = "kp.payperiod.threeHalfDaysEqualOneFull.v1"
    }
}

class WidgetSnapshotStore(context: Context) {
    private val prefs = context.applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
    private val json = Json { ignoreUnknownKeys = true }

    fun save(snapshot: SharedPunchSnapshot) {
        prefs.edit().putString(KEY_SNAPSHOT, json.encodeToString(snapshot)).commit()
    }

    fun load(): SharedPunchSnapshot? {
        val raw = prefs.getString(KEY_SNAPSHOT, null) ?: return null
        return runCatching { json.decodeFromString<SharedPunchSnapshot>(raw) }.getOrNull()
    }

    fun clear() {
        prefs.edit().remove(KEY_SNAPSHOT).commit()
    }

    companion object {
        private const val PREFS_NAME = "kp_widget_snapshot"
        private const val KEY_SNAPSHOT = "kp.widget.sharedPunchSnapshot.v1"
    }
}
