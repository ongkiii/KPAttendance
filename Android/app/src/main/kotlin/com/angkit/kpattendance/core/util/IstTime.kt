package com.angkit.kpattendance.core.util

import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.ZonedDateTime
import java.time.format.DateTimeFormatter
import java.util.Locale

/** KnowledgePro and ESPro at Christ University operate in India Standard Time (Asia/Kolkata). */
object IstTime {
    val zoneId: ZoneId = ZoneId.of("Asia/Kolkata")
    val ddMMyyyyFormatter: DateTimeFormatter =
        DateTimeFormatter.ofPattern("dd-MM-yyyy", Locale.US).withZone(zoneId)

    fun nowMillis(): Long = System.currentTimeMillis()

    fun zoned(epochMillis: Long): ZonedDateTime =
        Instant.ofEpochMilli(epochMillis).atZone(zoneId)

    fun localDate(epochMillis: Long): LocalDate =
        zoned(epochMillis).toLocalDate()

    fun startOfDayMillis(localDate: LocalDate): Long =
        localDate.atStartOfDay(zoneId).toInstant().toEpochMilli()

    fun startOfDayMillis(year: Int, month: Int, day: Int): Long =
        startOfDayMillis(LocalDate.of(year, month, day))

    fun startOfDayMillis(epochMillis: Long): Long =
        startOfDayMillis(localDate(epochMillis))

    fun isSameIstDay(aMillis: Long, bMillis: Long): Boolean =
        localDate(aMillis) == localDate(bMillis)

    fun parseDdMmYyyyStartOfDayMillis(raw: String): Long? =
        runCatching {
            val d = LocalDate.parse(raw.trim(), ddMMyyyyFormatter)
            startOfDayMillis(d)
        }.getOrNull()

    fun formatDdMmYyyy(epochMillis: Long): String =
        ddMMyyyyFormatter.format(Instant.ofEpochMilli(epochMillis))
}
