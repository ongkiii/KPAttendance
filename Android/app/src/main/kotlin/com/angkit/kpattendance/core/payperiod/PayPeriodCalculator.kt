package com.angkit.kpattendance.core.payperiod

import com.angkit.kpattendance.core.model.AttendanceDay
import com.angkit.kpattendance.core.model.AttendanceStatus
import com.angkit.kpattendance.core.util.IstTime
import kotlinx.serialization.Serializable
import java.time.DayOfWeek
import java.time.LocalDate
import java.time.YearMonth
import java.time.format.DateTimeFormatter
import java.util.Locale
import kotlin.math.floor

data class PayPeriodCyclePreset(
    val startDay: Int,
    val title: String,
    val subtitle: String
)

object PayPeriodCyclePresets {
    val all: List<PayPeriodCyclePreset> = listOf(
        PayPeriodCyclePreset(startDay = 28, title = "28th → 27th", subtitle = "Default (Christ NCR)"),
        PayPeriodCyclePreset(startDay = 21, title = "21st → 20th", subtitle = "Bangalore (BGR)"),
        PayPeriodCyclePreset(startDay = 1, title = "1st → Month End", subtitle = "Calendar Month")
    )
}

@Serializable
data class PayPeriodIdentifier(
    val endYear: Int,
    val endMonth: Int, // 1..12
    val cycleStartDay: Int = DEFAULT_CYCLE_START_DAY
) {
    val sanitizedStartDay: Int
        get() = sanitizeStartDay(cycleStartDay)

    val startYearMonth: Pair<Int, Int>
        get() {
            if (sanitizedStartDay == 1) return endYear to endMonth
            val prev = YearMonth.of(endYear, endMonth).minusMonths(1)
            return prev.year to prev.monthValue
        }

    val startLocalDate: LocalDate
        get() {
            val (sy, sm) = startYearMonth
            return LocalDate.of(sy, sm, sanitizedStartDay)
        }

    val endLocalDate: LocalDate
        get() = if (sanitizedStartDay == 1) {
            YearMonth.of(endYear, endMonth).atEndOfMonth()
        } else {
            LocalDate.of(endYear, endMonth, sanitizedStartDay - 1)
        }

    val startMillis: Long
        get() = IstTime.startOfDayMillis(startLocalDate)

    val endMillis: Long
        get() = IstTime.startOfDayMillis(endLocalDate)

    fun stepped(deltaMonths: Int): PayPeriodIdentifier {
        val moved = YearMonth.of(endYear, endMonth).plusMonths(deltaMonths.toLong())
        return PayPeriodIdentifier(
            endYear = moved.year,
            endMonth = moved.monthValue,
            cycleStartDay = sanitizedStartDay
        )
    }

    val displayTitle: String
        get() {
            val sFmt = DateTimeFormatter.ofPattern("d MMM", Locale.US)
            val eFmt = DateTimeFormatter.ofPattern("d MMM yyyy", Locale.US)
            return "${sFmt.format(startLocalDate)} – ${eFmt.format(endLocalDate)}"
        }

    val cycleRangeDisplay: String
        get() = cycleRangeDisplay(sanitizedStartDay)

    companion object {
        const val DEFAULT_CYCLE_START_DAY = 28

        fun sanitizeStartDay(day: Int): Int = day.coerceIn(1, 28)

        fun ordinalDay(day: Int): String {
            val mod100 = day % 100
            if (mod100 in 11..13) return "${day}th"
            return when (day % 10) {
                1 -> "${day}st"
                2 -> "${day}nd"
                3 -> "${day}rd"
                else -> "${day}th"
            }
        }

        fun cycleRangeDisplay(startDay: Int): String {
            val safeDay = sanitizeStartDay(startDay)
            if (safeDay == 1) return "1st → Month End"
            return "${ordinalDay(safeDay)} → ${ordinalDay(safeDay - 1)}"
        }

        fun current(
            nowMillis: Long = IstTime.nowMillis(),
            cycleStartDay: Int = DEFAULT_CYCLE_START_DAY
        ): PayPeriodIdentifier {
            val safeDay = sanitizeStartDay(cycleStartDay)
            val ld = IstTime.localDate(nowMillis)
            return if (safeDay > 1 && ld.dayOfMonth >= safeDay) {
                val next = YearMonth.of(ld.year, ld.monthValue).plusMonths(1)
                PayPeriodIdentifier(
                    endYear = next.year,
                    endMonth = next.monthValue,
                    cycleStartDay = safeDay
                )
            } else {
                PayPeriodIdentifier(
                    endYear = ld.year,
                    endMonth = ld.monthValue,
                    cycleStartDay = safeDay
                )
            }
        }
    }
}

@Serializable
enum class PlannedDayOverride {
    NONE,
    PLANNED_FULL_LEAVE,
    PLANNED_HALF_LEAVE,
    FORCE_WORKING_THIRD_SATURDAY
}

sealed interface PayPeriodDayClassification {
    val isExcluded: Boolean

    data object Sunday : PayPeriodDayClassification {
        override val isExcluded: Boolean = true
    }

    data class Holiday(val name: String, val isGuaranteed: Boolean) : PayPeriodDayClassification {
        override val isExcluded: Boolean = true
    }

    data object ThirdSaturdayOff : PayPeriodDayClassification {
        override val isExcluded: Boolean = true
    }

    data class Present(
        val earnedWeight: Double,
        val fullWeight: Double,
        val isLiveToday: Boolean
    ) : PayPeriodDayClassification {
        override val isExcluded: Boolean = false
    }

    data class Absent(
        val missedWeight: Double,
        val fullWeight: Double
    ) : PayPeriodDayClassification {
        override val isExcluded: Boolean = false
    }

    data class UpcomingWorkday(
        val weight: Double,
        val plannedLeave: Double
    ) : PayPeriodDayClassification {
        override val isExcluded: Boolean = false
    }
}

data class PayPeriodDaySummary(
    val dateString: String,
    val dateMillis: Long,
    val isSaturday: Boolean,
    val isThirdSaturday: Boolean,
    val isFullDaySaturday: Boolean = false,
    val isFuture: Boolean,
    val isToday: Boolean,
    val portalRecord: AttendanceDay?,
    val classification: PayPeriodDayClassification
) {
    val scheduledWeight: Double
        get() = when (classification) {
            PayPeriodDayClassification.Sunday,
            is PayPeriodDayClassification.Holiday,
            PayPeriodDayClassification.ThirdSaturdayOff -> 0.0
            is PayPeriodDayClassification.Present -> classification.fullWeight
            is PayPeriodDayClassification.Absent -> classification.fullWeight
            is PayPeriodDayClassification.UpcomingWorkday -> classification.weight
        }

    val earnedSoFarWeight: Double
        get() = when (classification) {
            is PayPeriodDayClassification.Present -> classification.earnedWeight
            else -> 0.0
        }

    val projectedEarnedWeight: Double
        get() = when (classification) {
            is PayPeriodDayClassification.Present -> classification.earnedWeight
            is PayPeriodDayClassification.UpcomingWorkday ->
                maxOf(0.0, classification.weight - classification.plannedLeave)
            else -> 0.0
        }
}

data class PayPeriodEvaluation(
    val period: PayPeriodIdentifier,
    val targetPercentage: Double, // e.g. 0.85
    val days: List<PayPeriodDaySummary>,
    val totalScheduledWeight: Double,
    val elapsedScheduledWeight: Double,
    val upcomingScheduledWeight: Double,
    val earnedSoFarWeight: Double,
    val absenceUsedSoFarWeight: Double,
    val plannedFutureLeaveWeight: Double,
    val projectedEarnedWeight: Double,
    val requiredTotalEarnedWeight: Double,
    val maxTotalAbsenceWeight: Double,
    val remainingLeaveBudgetWeight: Double,
    val currentPercentage: Double?,
    val projectedPercentage: Double?,
    val excludedSundays: Int,
    val excludedHolidays: Int,
    val excludedThirdSaturdays: Int,
    val threeHalfDaysEqualOneFull: Boolean = false
) {
    val halfDayLeaveUnitWeight: Double
        get() = if (threeHalfDaysEqualOneFull) 1.0 / 3.0 else 0.5

    val maxRemainingFullWeekdays: Int
        get() = floor(remainingLeaveBudgetWeight + 1e-9).toInt()

    val maxRemainingHalfDays: Int
        get() = floor((remainingLeaveBudgetWeight / halfDayLeaveUnitWeight) + 1e-9).toInt()

    val isProjectedSafe: Boolean
        get() = projectedPercentage == null || (projectedPercentage + 1e-6 >= targetPercentage * 100.0)
}

object PayPeriodCalculator {
    fun evaluate(
        period: PayPeriodIdentifier,
        recordsByDate: Map<String, AttendanceDay>,
        holidaysByDate: Map<String, HolidayEntry>,
        overridesByDate: Map<String, PlannedDayOverride>,
        thirdSatOverrides: Map<String, Boolean> = emptyMap(),
        halfDayDates: Set<String> = emptySet(),
        fullDaySaturdayDates: Set<String> = emptySet(),
        targetPercentage: Double = 0.85,
        threeHalfDaysEqualOneFull: Boolean = false,
        referenceNowMillis: Long = IstTime.nowMillis()
    ): PayPeriodEvaluation {
        val todayDate = IstTime.localDate(referenceNowMillis)
        val start = period.startLocalDate
        val end = period.endLocalDate

        val summaries = mutableListOf<PayPeriodDaySummary>()
        var cursor = start
        while (!cursor.isAfter(end)) {
            val dayMillis = IstTime.startOfDayMillis(cursor)
            val dateStr = IstTime.formatDdMmYyyy(dayMillis)
            val dow = cursor.dayOfWeek
            val dom = cursor.dayOfMonth
            val isSunday = dow == DayOfWeek.SUNDAY
            val isSaturday = dow == DayOfWeek.SATURDAY
            val isThirdSaturday = isSaturday && dom in 15..21
            val isFullDaySat = isSaturday && dateStr in fullDaySaturdayDates
            val baseWeight = if (isSaturday && !isFullDaySat) 0.5 else 1.0
            val isFullDayWeightHalfCredit = (!isSaturday || isFullDaySat) && dateStr in halfDayDates
            val isToday = cursor == todayDate
            val isFuture = cursor.isAfter(todayDate)
            val portalRecord = recordsByDate[dateStr]
            val holiday = holidaysByDate[dateStr]
            val override = overridesByDate[dateStr] ?: PlannedDayOverride.NONE

            val classification: PayPeriodDayClassification = when {
                isSunday -> PayPeriodDayClassification.Sunday
                holiday != null && holiday.isEnabled && holiday.kind == HolidayKind.GAZETTED -> {
                    if (portalRecord != null &&
                        (portalRecord.status == AttendanceStatus.Present || portalRecord.status == AttendanceStatus.InProgress)
                    ) {
                        val earned = earnedUnit(baseWeight, isFullDayWeightHalfCredit)
                        PayPeriodDayClassification.Present(
                            earnedWeight = earned,
                            fullWeight = baseWeight,
                            isLiveToday = portalRecord.status == AttendanceStatus.InProgress
                        )
                    } else {
                        PayPeriodDayClassification.Holiday(name = holiday.name, isGuaranteed = true)
                    }
                }
                portalRecord?.status == AttendanceStatus.Holiday -> {
                    PayPeriodDayClassification.Holiday(
                        name = holiday?.name ?: "Portal Holiday",
                        isGuaranteed = false
                    )
                }
                holiday != null && holiday.isEnabled -> {
                    if (portalRecord != null &&
                        (portalRecord.status == AttendanceStatus.Present || portalRecord.status == AttendanceStatus.InProgress)
                    ) {
                        val earned = earnedUnit(baseWeight, isFullDayWeightHalfCredit)
                        PayPeriodDayClassification.Present(
                            earnedWeight = earned,
                            fullWeight = baseWeight,
                            isLiveToday = portalRecord.status == AttendanceStatus.InProgress
                        )
                    } else {
                        PayPeriodDayClassification.Holiday(name = holiday.name, isGuaranteed = false)
                    }
                }
                isThirdSaturday -> {
                    val serverWorkedOrMarked = if (portalRecord == null) {
                        false
                    } else {
                        when (portalRecord.status) {
                            AttendanceStatus.Present,
                            AttendanceStatus.InProgress,
                            AttendanceStatus.Partial,
                            AttendanceStatus.Absent -> true
                            AttendanceStatus.Sunday,
                            AttendanceStatus.Holiday,
                            is AttendanceStatus.Other -> portalRecord.inMillis != null
                        }
                    }
                    val explicitThirdSatWorking = thirdSatOverrides[dateStr]
                        ?: (if (override == PlannedDayOverride.FORCE_WORKING_THIRD_SATURDAY) true else null)
                        ?: (if (dateStr in HolidayCatalog.officialWorkingThirdSaturdays) true else null)
                        ?: (if (isFullDaySat) true else null)

                    if (!(serverWorkedOrMarked || explicitThirdSatWorking == true)) {
                        PayPeriodDayClassification.ThirdSaturdayOff
                    } else {
                        classifyWorkday(
                            baseWeight = baseWeight,
                            isFuture = isFuture,
                            isToday = isToday,
                            portalRecord = portalRecord,
                            override = override,
                            isHalfDayWeekday = isFullDayWeightHalfCredit
                        )
                    }
                }
                else -> classifyWorkday(
                    baseWeight = baseWeight,
                    isFuture = isFuture,
                    isToday = isToday,
                    portalRecord = portalRecord,
                    override = override,
                    isHalfDayWeekday = isFullDayWeightHalfCredit
                )
            }

            summaries += PayPeriodDaySummary(
                dateString = dateStr,
                dateMillis = dayMillis,
                isSaturday = isSaturday,
                isThirdSaturday = isThirdSaturday,
                isFullDaySaturday = isFullDaySat,
                isFuture = isFuture,
                isToday = isToday,
                portalRecord = portalRecord,
                classification = classification
            )
            cursor = cursor.plusDays(1)
        }

        var totalScheduled = 0.0
        var elapsedScheduled = 0.0
        var upcomingScheduled = 0.0
        var earnedSoFar = 0.0
        var plannedFutureLeave = 0.0
        var excludedSundays = 0
        var excludedHolidays = 0
        var excludedThirdSats = 0

        val halfLeaveUnitWeight = if (threeHalfDaysEqualOneFull) 1.0 / 3.0 else 0.5

        for (item in summaries) {
            when (val c = item.classification) {
                PayPeriodDayClassification.Sunday -> excludedSundays++
                is PayPeriodDayClassification.Holiday -> excludedHolidays++
                PayPeriodDayClassification.ThirdSaturdayOff -> excludedThirdSats++
                is PayPeriodDayClassification.Present -> {
                    totalScheduled += c.fullWeight
                    elapsedScheduled += c.fullWeight
                    val rawLoss = maxOf(0.0, c.fullWeight - c.earnedWeight)
                    earnedSoFar += if (threeHalfDaysEqualOneFull && kotlin.math.abs(rawLoss - 0.5) < 1e-6) {
                        maxOf(0.0, c.fullWeight - halfLeaveUnitWeight)
                    } else {
                        c.earnedWeight
                    }
                }
                is PayPeriodDayClassification.Absent -> {
                    totalScheduled += c.fullWeight
                    elapsedScheduled += c.fullWeight
                    if (threeHalfDaysEqualOneFull && kotlin.math.abs(c.fullWeight - 0.5) < 1e-6) {
                        earnedSoFar += maxOf(0.0, c.fullWeight - halfLeaveUnitWeight)
                    }
                }
                is PayPeriodDayClassification.UpcomingWorkday -> {
                    totalScheduled += c.weight
                    upcomingScheduled += c.weight
                    plannedFutureLeave += if (threeHalfDaysEqualOneFull && kotlin.math.abs(c.plannedLeave - 0.5) < 1e-6) {
                        halfLeaveUnitWeight
                    } else {
                        c.plannedLeave
                    }
                }
            }
        }

        val absenceUsedSoFar = maxOf(0.0, elapsedScheduled - earnedSoFar)
        val requiredEarned = targetPercentage * totalScheduled
        val maxTotalAbsence = maxOf(0.0, totalScheduled - requiredEarned)
        val remainingBudget = maxOf(0.0, maxTotalAbsence - absenceUsedSoFar)
        val projectedEarned = earnedSoFar + maxOf(0.0, upcomingScheduled - plannedFutureLeave)

        val currentPct = if (elapsedScheduled > 0.0) (earnedSoFar / elapsedScheduled) * 100.0 else null
        val projectedPct = if (totalScheduled > 0.0) (projectedEarned / totalScheduled) * 100.0 else null

        return PayPeriodEvaluation(
            period = period,
            targetPercentage = targetPercentage,
            days = summaries,
            totalScheduledWeight = totalScheduled,
            elapsedScheduledWeight = elapsedScheduled,
            upcomingScheduledWeight = upcomingScheduled,
            earnedSoFarWeight = earnedSoFar,
            absenceUsedSoFarWeight = absenceUsedSoFar,
            plannedFutureLeaveWeight = plannedFutureLeave,
            projectedEarnedWeight = projectedEarned,
            requiredTotalEarnedWeight = requiredEarned,
            maxTotalAbsenceWeight = maxTotalAbsence,
            remainingLeaveBudgetWeight = remainingBudget,
            currentPercentage = currentPct,
            projectedPercentage = projectedPct,
            excludedSundays = excludedSundays,
            excludedHolidays = excludedHolidays,
            excludedThirdSaturdays = excludedThirdSats,
            threeHalfDaysEqualOneFull = threeHalfDaysEqualOneFull
        )
    }

    private fun classifyWorkday(
        baseWeight: Double,
        isFuture: Boolean,
        isToday: Boolean,
        portalRecord: AttendanceDay?,
        override: PlannedDayOverride,
        isHalfDayWeekday: Boolean
    ): PayPeriodDayClassification {
        if (isFuture) {
            val plannedLeave = when (override) {
                PlannedDayOverride.PLANNED_FULL_LEAVE -> baseWeight
                PlannedDayOverride.PLANNED_HALF_LEAVE -> minOf(baseWeight, 0.5)
                PlannedDayOverride.NONE, PlannedDayOverride.FORCE_WORKING_THIRD_SATURDAY -> 0.0
            }
            return PayPeriodDayClassification.UpcomingWorkday(weight = baseWeight, plannedLeave = plannedLeave)
        }

        if (portalRecord != null) {
            return when (portalRecord.status) {
                AttendanceStatus.Present, AttendanceStatus.InProgress -> {
                    val earned = earnedUnit(baseWeight, isHalfDayWeekday)
                    PayPeriodDayClassification.Present(
                        earnedWeight = earned,
                        fullWeight = baseWeight,
                        isLiveToday = portalRecord.status == AttendanceStatus.InProgress
                    )
                }
                AttendanceStatus.Partial -> {
                    val worked = portalRecord.workedDurationSeconds()
                    when {
                        worked >= 4 * 3600.0 -> {
                            val earned = 0.5
                            val full = if (baseWeight <= 0.5) 0.5 else 1.0
                            PayPeriodDayClassification.Present(earnedWeight = earned, fullWeight = full, isLiveToday = false)
                        }
                        else ->
                            PayPeriodDayClassification.Absent(missedWeight = baseWeight, fullWeight = baseWeight)
                    }
                }
                AttendanceStatus.Absent ->
                    PayPeriodDayClassification.Absent(missedWeight = baseWeight, fullWeight = baseWeight)
                AttendanceStatus.Sunday, AttendanceStatus.Holiday ->
                    PayPeriodDayClassification.Holiday(name = portalRecord.status.label, isGuaranteed = false)
                is AttendanceStatus.Other -> {
                    if (portalRecord.inMillis != null) {
                        PayPeriodDayClassification.Present(
                            earnedWeight = baseWeight,
                            fullWeight = baseWeight,
                            isLiveToday = false
                        )
                    } else {
                        PayPeriodDayClassification.Absent(missedWeight = baseWeight, fullWeight = baseWeight)
                    }
                }
            }
        }

        if (isToday) {
            val plannedLeave = when (override) {
                PlannedDayOverride.PLANNED_FULL_LEAVE -> baseWeight
                PlannedDayOverride.PLANNED_HALF_LEAVE -> minOf(baseWeight, 0.5)
                PlannedDayOverride.NONE, PlannedDayOverride.FORCE_WORKING_THIRD_SATURDAY -> 0.0
            }
            return PayPeriodDayClassification.UpcomingWorkday(weight = baseWeight, plannedLeave = plannedLeave)
        }

        return PayPeriodDayClassification.Absent(missedWeight = baseWeight, fullWeight = baseWeight)
    }

    private fun earnedUnit(baseWeight: Double, isHalfDayWeekday: Boolean): Double =
        if (baseWeight == 0.5) 0.5 else if (isHalfDayWeekday) 0.5 else 1.0
}
