package com.angkit.kpattendance.core.util

import java.time.Instant
import java.time.format.DateTimeFormatter
import java.util.Locale
import kotlin.math.abs
import kotlin.math.floor
import kotlin.math.roundToLong

object TimeFormatting {
    private val hmsFormatter = DateTimeFormatter.ofPattern("HH:mm:ss", Locale.US).withZone(IstTime.zoneId)
    private val shortTimeFormatter = DateTimeFormatter.ofPattern("h:mm a", Locale.US).withZone(IstTime.zoneId)
    private val shortDateFormatter = DateTimeFormatter.ofPattern("EEE, d MMM", Locale.US).withZone(IstTime.zoneId)
    private val fullDateFormatter = DateTimeFormatter.ofPattern("EEEE, d MMM yyyy", Locale.US).withZone(IstTime.zoneId)

    /** Formats seconds as `HH:mm:ss`, e.g. `03:17:56`. */
    fun hms(seconds: Double): String {
        val total = maxOf(0L, floor(seconds).toLong())
        val h = total / 3600
        val m = (total % 3600) / 60
        val s = total % 60
        return String.format(Locale.US, "%02d:%02d:%02d", h, m, s)
    }

    /** Formats seconds as `HH:mm`, e.g. `07:20`. */
    fun hmColon(seconds: Double): String {
        val total = maxOf(0L, seconds.roundToLong())
        val h = total / 3600
        val m = (total % 3600) / 60
        return String.format(Locale.US, "%02d:%02d", h, m)
    }

    /** Formats seconds as `7h 20m` or `45m`. */
    fun hoursMinutes(seconds: Double): String {
        val totalMinutes = maxOf(0L, (seconds / 60.0).roundToLong())
        val h = totalMinutes / 60
        val m = totalMinutes % 60
        return if (h == 0L) {
            "${m}m"
        } else {
            String.format(Locale.US, "%dh %02dm", h, m)
        }
    }

    /** Formats seconds compactly as `4h`, `7h`, or `4h 30m`. */
    fun compactHoursMinutes(seconds: Double): String {
        val totalMinutes = maxOf(0L, (seconds / 60.0).roundToLong())
        val h = totalMinutes / 60
        val m = totalMinutes % 60
        return when {
            h == 0L -> "${m}m"
            m == 0L -> "${h}h"
            else -> "${h}h ${m}m"
        }
    }

    /** Formats signed balance seconds as `+1h 24m` or `-0h 35m`. */
    fun signedHoursMinutes(seconds: Double): String {
        val sign = if (seconds >= 0) "+" else "-"
        val absMinutes = (abs(seconds) / 60.0).roundToLong()
        val h = absMinutes / 60
        val m = absMinutes % 60
        return String.format(Locale.US, "%s%dh %02dm", sign, h, m)
    }

    fun timeOfDay12h(epochMillis: Long): String =
        shortTimeFormatter.format(Instant.ofEpochMilli(epochMillis))

    fun timeOfDay24h(epochMillis: Long): String =
        hmsFormatter.format(Instant.ofEpochMilli(epochMillis))

    fun shortDate(epochMillis: Long): String =
        shortDateFormatter.format(Instant.ofEpochMilli(epochMillis))

    fun fullDate(epochMillis: Long): String =
        fullDateFormatter.format(Instant.ofEpochMilli(epochMillis))

    /** Parses `HH:mm:ss` or `HH:mm` into seconds. */
    fun parseHMSDuration(raw: String): Double? {
        val trimmed = raw.trim()
        val parts = trimmed.split(":").mapNotNull { it.toIntOrNull() }
        if (parts.size != 2 && parts.size != 3) return null
        val h = parts[0]
        val m = parts[1]
        val s = if (parts.size == 3) parts[2] else 0
        if (h < 0 || m < 0 || m >= 60 || s < 0 || s >= 60) return null
        return (h * 3600 + m * 60 + s).toDouble()
    }
}
