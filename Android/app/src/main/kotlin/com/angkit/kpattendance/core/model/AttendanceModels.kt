package com.angkit.kpattendance.core.model

import com.angkit.kpattendance.core.util.IstTime
import com.angkit.kpattendance.core.util.TimeFormatting
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import java.time.DayOfWeek
import java.util.Locale

@Serializable
data class PortalCredentials(
    val username: String,
    val password: String
)

/** Authenticated ESPro ERP fallback session captured after interactive sign-in. */
@Serializable
data class ESProSession(
    val token: String,
    val refreshToken: String,
    val campusIds: String = "2",
    val loginId: String = "",
    val userName: String = "",
    val capturedAtMillis: Long = System.currentTimeMillis()
)

@Serializable
data class EmployeeProfile(
    val employeeId: String = "",
    val employeeName: String = "",
    val employeeCode: String = ""
)

@Serializable
sealed interface AttendanceStatus {
    val label: String
    val isWorkdayStatus: Boolean

    @Serializable
    @SerialName("present")
    data object Present : AttendanceStatus {
        override val label: String = "Present"
        override val isWorkdayStatus: Boolean = true
    }

    @Serializable
    @SerialName("inProgress")
    data object InProgress : AttendanceStatus {
        override val label: String = "Active"
        override val isWorkdayStatus: Boolean = true
    }

    @Serializable
    @SerialName("absent")
    data object Absent : AttendanceStatus {
        override val label: String = "Absent"
        override val isWorkdayStatus: Boolean = true
    }

    @Serializable
    @SerialName("sunday")
    data object Sunday : AttendanceStatus {
        override val label: String = "Sunday"
        override val isWorkdayStatus: Boolean = false
    }

    @Serializable
    @SerialName("holiday")
    data object Holiday : AttendanceStatus {
        override val label: String = "Holiday"
        override val isWorkdayStatus: Boolean = false
    }

    @Serializable
    @SerialName("partial")
    data object Partial : AttendanceStatus {
        override val label: String = "Partial"
        override val isWorkdayStatus: Boolean = true
    }

    @Serializable
    @SerialName("other")
    data class Other(val raw: String) : AttendanceStatus {
        override val label: String
            get() = raw.ifEmpty { "—" }
        override val isWorkdayStatus: Boolean = false
    }
}

@Serializable
enum class DayScheduleMode(val shortLabel: String) {
    STANDARD("Full Day"),
    FULL_DAY("Full Day (7h)"),
    FORENOON_HALF_DAY("Forenoon (4h)"),
    AFTERNOON_HALF_DAY("Afternoon (4h)");

    fun labelFor(dayMillis: Long, policy: SchedulePolicy): String {
        if (policy.isSaturday(dayMillis)) {
            return when (this) {
                STANDARD -> "Saturday (${TimeFormatting.compactHoursMinutes(policy.saturdayTargetSeconds)})"
                FULL_DAY -> "Full Day (${TimeFormatting.compactHoursMinutes(policy.weekdayTargetSeconds)})"
                FORENOON_HALF_DAY, AFTERNOON_HALF_DAY -> shortLabel
            }
        }
        return if (this == FULL_DAY) "Full Day" else shortLabel
    }
}

@Serializable
data class SchedulePolicy(
    val weekdayTargetSeconds: Double = 7 * 3600.0,
    val saturdayTargetSeconds: Double = 4 * 3600.0,
    val halfDayTargetSeconds: Double = 4 * 3600.0,
    val enforceMorningStartFloor: Boolean = true,
    /** When true, shifts operational timings by +1 hour (Christ NCR Winter Timings). */
    val winterTimingsEnabled: Boolean = false,
    val morningStartMinutesFromMidnight: Int = 7 * 60 + 45,
    val morningCutoffMinutesFromMidnight: Int = 9 * 60 + 15,
    val afternoonStartMinutesFromMidnight: Int = 12 * 60 + 15
) {
    val seasonalOffsetMinutes: Int
        get() = if (winterTimingsEnabled) 60 else 0

    val effectiveMorningStartMinutes: Int
        get() = morningStartMinutesFromMidnight + seasonalOffsetMinutes

    val effectiveMorningCutoffMinutes: Int
        get() = morningCutoffMinutesFromMidnight + seasonalOffsetMinutes

    val effectiveAfternoonStartMinutes: Int
        get() = afternoonStartMinutesFromMidnight + seasonalOffsetMinutes

    val morningStartDisplay: String
        get() = formatMinutes12h(effectiveMorningStartMinutes)

    val morningCutoffDisplay: String
        get() = formatMinutes12h(effectiveMorningCutoffMinutes)

    val afternoonStartDisplay: String
        get() = formatMinutes12h(effectiveAfternoonStartMinutes)

    val baseMorningStartDisplay: String
        get() = formatMinutes12h(morningStartMinutesFromMidnight)

    val baseMorningCutoffDisplay: String
        get() = formatMinutes12h(morningCutoffMinutesFromMidnight)

    val baseAfternoonStartDisplay: String
        get() = formatMinutes12h(afternoonStartMinutesFromMidnight)

    val fullDayOutWindowDisplay: String
        get() {
            val targetMinutes = (weekdayTargetSeconds / 60.0).toInt()
            val outStart = formatMinutes12h(effectiveMorningStartMinutes + targetMinutes)
            val outEnd = formatMinutes12h(effectiveMorningCutoffMinutes + targetMinutes)
            return "$outStart – $outEnd"
        }

    fun targetSeconds(dayMillis: Long, mode: DayScheduleMode = DayScheduleMode.STANDARD): Double {
        val dow = IstTime.localDate(dayMillis).dayOfWeek
        if (dow == DayOfWeek.SUNDAY) return 0.0
        if (dow == DayOfWeek.SATURDAY) {
            return when (mode) {
                DayScheduleMode.FULL_DAY -> weekdayTargetSeconds
                DayScheduleMode.FORENOON_HALF_DAY, DayScheduleMode.AFTERNOON_HALF_DAY -> halfDayTargetSeconds
                DayScheduleMode.STANDARD -> saturdayTargetSeconds
            }
        }
        return when (mode) {
            DayScheduleMode.STANDARD, DayScheduleMode.FULL_DAY -> weekdayTargetSeconds
            DayScheduleMode.FORENOON_HALF_DAY, DayScheduleMode.AFTERNOON_HALF_DAY -> halfDayTargetSeconds
        }
    }

    fun availableModes(dayMillis: Long): List<DayScheduleMode> = when (IstTime.localDate(dayMillis).dayOfWeek) {
        DayOfWeek.SUNDAY -> emptyList()
        DayOfWeek.SATURDAY -> listOf(DayScheduleMode.STANDARD, DayScheduleMode.FULL_DAY)
        else -> listOf(
            DayScheduleMode.STANDARD,
            DayScheduleMode.FORENOON_HALF_DAY,
            DayScheduleMode.AFTERNOON_HALF_DAY
        )
    }

    fun resolvedMode(storedMode: DayScheduleMode?, dayMillis: Long): DayScheduleMode {
        return when (IstTime.localDate(dayMillis).dayOfWeek) {
            DayOfWeek.SUNDAY -> DayScheduleMode.STANDARD
            DayOfWeek.SATURDAY -> if (storedMode == DayScheduleMode.FULL_DAY) DayScheduleMode.FULL_DAY else DayScheduleMode.STANDARD
            else -> when (storedMode) {
                DayScheduleMode.FORENOON_HALF_DAY, DayScheduleMode.AFTERNOON_HALF_DAY -> storedMode
                else -> DayScheduleMode.STANDARD
            }
        }
    }

    fun countingStartFloorMillis(dayMillis: Long, mode: DayScheduleMode = DayScheduleMode.STANDARD): Long? {
        val dayStart = IstTime.startOfDayMillis(dayMillis)
        return when (mode) {
            DayScheduleMode.STANDARD, DayScheduleMode.FULL_DAY, DayScheduleMode.FORENOON_HALF_DAY -> {
                if (!enforceMorningStartFloor) null
                else dayStart + effectiveMorningStartMinutes * 60_000L
            }
            DayScheduleMode.AFTERNOON_HALF_DAY -> dayStart + effectiveAfternoonStartMinutes * 60_000L
        }
    }

    fun morningCutoffMillis(dayMillis: Long): Long =
        IstTime.startOfDayMillis(dayMillis) + effectiveMorningCutoffMinutes * 60_000L

    fun isSaturday(dayMillis: Long): Boolean =
        IstTime.localDate(dayMillis).dayOfWeek == DayOfWeek.SATURDAY

    fun isSunday(dayMillis: Long): Boolean =
        IstTime.localDate(dayMillis).dayOfWeek == DayOfWeek.SUNDAY

    companion object {
        val DEFAULT = SchedulePolicy()

        fun formatMinutes12h(minutes: Int): String {
            val clamped = ((minutes % 1440) + 1440) % 1440
            val h24 = clamped / 60
            val m = clamped % 60
            val suffix = if (h24 >= 12) "PM" else "AM"
            val h12 = if (h24 % 12 == 0) 12 else h24 % 12
            return String.format(Locale.US, "%d:%02d %s", h12, m, suffix)
        }
    }
}

@Serializable
data class AttendanceDay(
    val dateString: String,
    val dateMillis: Long,
    val inTimeText: String,
    val outTimeText: String,
    val totalHoursText: String,
    val rawStatusText: String,
    val inMillis: Long? = null,
    val outMillis: Long? = null,
    val reportedDurationSeconds: Double? = null,
    val punchInMillis: Long? = null,
    val status: AttendanceStatus
) {
    fun effectiveCountingStartMillis(
        policy: SchedulePolicy = SchedulePolicy.DEFAULT,
        mode: DayScheduleMode = DayScheduleMode.STANDARD
    ): Long? {
        val inMs = inMillis ?: return null
        if (mode == DayScheduleMode.AFTERNOON_HALF_DAY) {
            val floor = policy.countingStartFloorMillis(dateMillis, mode)
            return if (floor != null) maxOf(inMs, floor) else inMs
        }
        var effective = inMs
        if (policy.enforceMorningStartFloor) {
            policy.countingStartFloorMillis(dateMillis, mode)?.let { floor ->
                effective = maxOf(effective, floor)
            }
            punchInMillis?.let { serverStart ->
                if (IstTime.isSameIstDay(serverStart, dateMillis) && serverStart >= inMs) {
                    effective = maxOf(effective, serverStart)
                }
            }
        }
        return effective
    }

    fun isClampedToCountingFloor(
        policy: SchedulePolicy = SchedulePolicy.DEFAULT,
        mode: DayScheduleMode = DayScheduleMode.STANDARD
    ): Boolean {
        val inMs = inMillis ?: return false
        val eff = effectiveCountingStartMillis(policy, mode) ?: return false
        return (eff - inMs) >= 60_000L
    }

    fun isAfterMorningCutoff(
        policy: SchedulePolicy = SchedulePolicy.DEFAULT,
        mode: DayScheduleMode = DayScheduleMode.STANDARD
    ): Boolean {
        if (mode == DayScheduleMode.AFTERNOON_HALF_DAY) return false
        val inMs = inMillis ?: return false
        return inMs > policy.morningCutoffMillis(dateMillis)
    }

    fun workedDurationSeconds(
        nowMillis: Long = IstTime.nowMillis(),
        policy: SchedulePolicy = SchedulePolicy.DEFAULT,
        mode: DayScheduleMode = DayScheduleMode.STANDARD
    ): Double {
        if (reportedDurationSeconds != null &&
            status != AttendanceStatus.InProgress &&
            (mode == DayScheduleMode.STANDARD || mode == DayScheduleMode.FULL_DAY)
        ) {
            return maxOf(0.0, reportedDurationSeconds)
        }
        val effStart = effectiveCountingStartMillis(policy, mode)
        if (effStart != null) {
            val end = if (status == AttendanceStatus.InProgress) nowMillis else (outMillis ?: nowMillis)
            return maxOf(0.0, (end - effStart) / 1000.0)
        }
        return maxOf(0.0, reportedDurationSeconds ?: 0.0)
    }

    fun targetPunchOutMillis(
        policy: SchedulePolicy,
        mode: DayScheduleMode = DayScheduleMode.STANDARD
    ): Long? {
        val effStart = effectiveCountingStartMillis(policy, mode) ?: return null
        val target = policy.targetSeconds(dateMillis, mode)
        if (target <= 0.0) return null
        return effStart + (target * 1000.0).toLong()
    }

    fun deltaSeconds(
        policy: SchedulePolicy,
        mode: DayScheduleMode = DayScheduleMode.STANDARD,
        nowMillis: Long = IstTime.nowMillis()
    ): Double? {
        if ((status == AttendanceStatus.Sunday || status == AttendanceStatus.Holiday) && inMillis == null) {
            return null
        }
        val target = policy.targetSeconds(dateMillis, mode)
        if (target <= 0.0 && inMillis == null) return null
        return workedDurationSeconds(nowMillis, policy, mode) - target
    }

    fun meetsTarget(
        policy: SchedulePolicy,
        mode: DayScheduleMode = DayScheduleMode.STANDARD,
        nowMillis: Long = IstTime.nowMillis()
    ): Boolean {
        val target = policy.targetSeconds(dateMillis, mode)
        if (target <= 0.0) return true
        return workedDurationSeconds(nowMillis, policy, mode) >= target
    }
}

@Serializable
enum class AttendanceDataSource(val badgeTitle: String) {
    KNOWLEDGE_PRO("KnowledgePro"),
    ESPRO_FALLBACK("ESPro Backup")
}

@Serializable
data class AttendanceSnapshot(
    val profile: EmployeeProfile,
    val days: List<AttendanceDay>,
    val serverPresentTimeMillis: Long? = null,
    val fetchedAtMillis: Long = System.currentTimeMillis(),
    val year: Int,
    val monthIndex: Int, // 1..12
    val source: AttendanceDataSource = AttendanceDataSource.KNOWLEDGE_PRO
)

data class MonthStats(
    val presentDays: Int,
    val absentDays: Int,
    val holidaysAndSundays: Int,
    val targetMetDays: Int,
    val trackedWorkdays: Int,
    val totalWorkedSeconds: Double,
    val totalTargetSeconds: Double,
    val netBalanceSeconds: Double,
    val averageInSecondsFromMidnight: Double?,
    val averageOutSecondsFromMidnight: Double?,
    val averageDailyWorkedSeconds: Double?
) {
    companion object {
        fun compute(
            days: List<AttendanceDay>,
            policy: SchedulePolicy,
            modeLookup: (AttendanceDay) -> DayScheduleMode = { DayScheduleMode.STANDARD },
            nowMillis: Long = IstTime.nowMillis()
        ): MonthStats {
            var presentDays = 0
            var absentDays = 0
            var holidaysAndSundays = 0
            var targetMetDays = 0
            var trackedWorkdays = 0
            var punchedDays = 0
            var totalWorked = 0.0
            var totalTarget = 0.0
            var inSecondsSum = 0.0
            var inCount = 0
            var outSecondsSum = 0.0
            var outCount = 0

            for (day in days) {
                when (day.status) {
                    AttendanceStatus.Present -> presentDays++
                    AttendanceStatus.Absent -> absentDays++
                    AttendanceStatus.Sunday, AttendanceStatus.Holiday -> holidaysAndSundays++
                    AttendanceStatus.InProgress, AttendanceStatus.Partial, is AttendanceStatus.Other -> {}
                }

                val mode = modeLookup(day)
                val target = policy.targetSeconds(day.dateMillis, mode)
                val worked = day.workedDurationSeconds(nowMillis, policy, mode)

                if (day.inMillis != null || worked > 0.0) {
                    punchedDays++
                    totalWorked += worked
                }

                val countsTowardWorkdayTarget = if (target <= 0.0) {
                    false
                } else {
                    when (day.status) {
                        AttendanceStatus.Present, AttendanceStatus.InProgress, AttendanceStatus.Partial -> true
                        AttendanceStatus.Absent, AttendanceStatus.Sunday, AttendanceStatus.Holiday, is AttendanceStatus.Other ->
                            day.inMillis != null
                    }
                }

                if (countsTowardWorkdayTarget) {
                    trackedWorkdays++
                    totalTarget += target
                    if (worked >= target) {
                        targetMetDays++
                    }
                }

                day.inMillis?.let { inMs ->
                    val startOfDay = IstTime.startOfDayMillis(inMs)
                    inSecondsSum += (inMs - startOfDay) / 1000.0
                    inCount++
                }
                day.outMillis?.let { outMs ->
                    val startOfDay = IstTime.startOfDayMillis(outMs)
                    outSecondsSum += (outMs - startOfDay) / 1000.0
                    outCount++
                }
            }

            return MonthStats(
                presentDays = presentDays,
                absentDays = absentDays,
                holidaysAndSundays = holidaysAndSundays,
                targetMetDays = targetMetDays,
                trackedWorkdays = trackedWorkdays,
                totalWorkedSeconds = totalWorked,
                totalTargetSeconds = totalTarget,
                netBalanceSeconds = totalWorked - totalTarget,
                averageInSecondsFromMidnight = if (inCount > 0) inSecondsSum / inCount else null,
                averageOutSecondsFromMidnight = if (outCount > 0) outSecondsSum / outCount else null,
                averageDailyWorkedSeconds = if (punchedDays > 0) totalWorked / punchedDays else null
            )
        }
    }
}

@Serializable
data class SharedPunchSnapshot(
    val employeeName: String,
    val employeeId: String,
    val dateString: String,
    val statusLabel: String,
    val isActivePunch: Boolean,
    val isOffDay: Boolean,
    val isSaturday: Boolean,
    val winterTimingsEnabled: Boolean,
    val inMillis: Long? = null,
    val effectiveStartMillis: Long? = null,
    val outMillis: Long? = null,
    val targetOutMillis: Long? = null,
    val targetSeconds: Double,
    val completedDurationSeconds: Double? = null,
    val payPeriodCurrentPct: Double? = null,
    val payPeriodProjectedPct: Double? = null,
    val payPeriodLeaveBudgetDays: Double? = null,
    val payPeriodTitle: String? = null,
    val dataSource: AttendanceDataSource? = null,
    val syncedAtMillis: Long = System.currentTimeMillis()
) {
    fun workedDurationSeconds(nowMillis: Long = IstTime.nowMillis()): Double {
        if (completedDurationSeconds != null && !isActivePunch) {
            return maxOf(0.0, completedDurationSeconds)
        }
        val start = effectiveStartMillis ?: inMillis ?: return maxOf(0.0, completedDurationSeconds ?: 0.0)
        val end = if (isActivePunch) nowMillis else (outMillis ?: nowMillis)
        return maxOf(0.0, (end - start) / 1000.0)
    }
}
