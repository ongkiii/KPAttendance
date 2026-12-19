package com.angkit.kpattendance.core.network

import com.angkit.kpattendance.core.model.AttendanceDay
import com.angkit.kpattendance.core.model.AttendanceSnapshot
import com.angkit.kpattendance.core.model.AttendanceStatus
import com.angkit.kpattendance.core.model.EmployeeProfile
import com.angkit.kpattendance.core.util.IstTime
import com.angkit.kpattendance.core.util.TimeFormatting
import java.time.LocalDate
import java.time.LocalDateTime
import java.time.format.DateTimeFormatter
import java.util.Locale

enum class AttendanceParseErrorType(val message: String) {
    INVALID_HTML("Could not parse the KnowledgePro HTML response."),
    SESSION_EXPIRED("KnowledgePro session expired and requires authentication."),
    ATTENDANCE_TABLE_NOT_FOUND("Could not locate the attendance table in the portal response.")
}

class AttendanceParseException(
    val errorType: AttendanceParseErrorType
) : Exception(errorType.message)

object AttendanceHtmlParser {
    private val dateFormatter = DateTimeFormatter.ofPattern("dd-MM-yyyy", Locale.US)
    private val dateTimeSecondsFormatter = DateTimeFormatter.ofPattern("dd-MM-yyyy HH:mm:ss", Locale.US)
    data class WorkDiaryPunchEntry(
        val dateString: String,
        val inMillis: Long?,
        val outMillis: Long?
    )

    private val dateTimeMinutesFormatter = DateTimeFormatter.ofPattern("dd-MM-yyyy HH:mm", Locale.US)
    private val workDiaryFormatters = listOf(
        DateTimeFormatter.ofPattern("dd-MM-yyyy hh:mm:ss a", Locale.US),
        DateTimeFormatter.ofPattern("dd-MM-yyyy h:mm:ss a", Locale.US),
        DateTimeFormatter.ofPattern("dd-MM-yyyy hh:mm a", Locale.US),
        DateTimeFormatter.ofPattern("dd-MM-yyyy h:mm a", Locale.US),
        DateTimeFormatter.ofPattern("dd-MM-yyyy HH:mm:ss", Locale.US),
        DateTimeFormatter.ofPattern("dd-MM-yyyy HH:mm", Locale.US)
    )
    private val workDiaryDateRegex = Regex("(?<!\\d)(\\d{2})/(\\d{2})/(\\d{4})(?!\\d)")
    private val workDiaryInRegex = Regex(
        "\\bIn\\s*:\\s*(\\d{1,2}:\\d{2}(?::\\d{2})?\\s*(?:AM|PM)|\\d{1,2}:\\d{2}(?::\\d{2})?)",
        RegexOption.IGNORE_CASE
    )
    private val workDiaryOutRegex = Regex(
        "\\bOut\\s*:\\s*(\\d{1,2}:\\d{2}(?::\\d{2})?\\s*(?:AM|PM)|\\d{1,2}:\\d{2}(?::\\d{2})?)",
        RegexOption.IGNORE_CASE
    )

    private val commentRegex = Regex("<!--[\\s\\S]*?-->")
    private val scriptRegex = Regex("<script\\b[^>]*>[\\s\\S]*?</script>", RegexOption.IGNORE_CASE)
    private val styleRegex = Regex("<style\\b[^>]*>[\\s\\S]*?</style>", RegexOption.IGNORE_CASE)
    private val tableTokenRegex = Regex("<table\\b[^>]*>|</table>", RegexOption.IGNORE_CASE)
    private val trOpenRegex = Regex("<tr\\b[^>]*>", RegexOption.IGNORE_CASE)
    private val trCloseRegex = Regex("</tr>", RegexOption.IGNORE_CASE)
    private val cellOpenRegex = Regex("<t[dh]\\b[^>]*>", RegexOption.IGNORE_CASE)
    private val cellCloseRegex = Regex("</t[dh]>", RegexOption.IGNORE_CASE)
    private val inputTagRegex = Regex("<input\\b([^>]*)>", RegexOption.IGNORE_CASE)
    private val anyTagRegex = Regex("<[^>]+>")
    private val timePatternRegex = Regex("^\\d{1,2}:\\d{2}(:\\d{2})?$")

    fun isLoginPage(html: String): Boolean {
        val lower = html.lowercase(Locale.US)
        return lower.contains("name=\"loginform\"") ||
            lower.contains("name='loginform'") ||
            lower.contains("session has expired") ||
            lower.contains("ajaxcallforlogin")
    }

    fun extractHiddenInputs(html: String): Map<String, String> {
        val cleaned = stripNoiseBlocks(html)
        val result = LinkedHashMap<String, String>()
        for (tag in extractInputTags(cleaned)) {
            if (tag.name.isNotEmpty()) {
                result[tag.name] = tag.value
            }
        }
        return result
    }

    fun parseAttendancePage(
        html: String,
        year: Int,
        monthIndex: Int,
        referenceNowMillis: Long = IstTime.nowMillis()
    ): AttendanceSnapshot {
        if (isLoginPage(html)) {
            throw AttendanceParseException(AttendanceParseErrorType.SESSION_EXPIRED)
        }

        val cleaned = stripNoiseBlocks(html)
        val inputs = extractInputTags(cleaned)
        val presentTimeMillis = inputs
            .firstOrNull { it.id.equals("presentTime", ignoreCase = true) }
            ?.value?.trim()?.toLongOrNull()

        val punchInInputs = inputs
            .filter { it.name.equals("punchInTimeMilliSec", ignoreCase = true) }
            .map { it.value.trim().toLongOrNull() }

        val tables = extractIsolatedTables(cleaned)
        if (tables.isEmpty()) {
            throw AttendanceParseException(AttendanceParseErrorType.ATTENDANCE_TABLE_NOT_FOUND)
        }

        val profile = parseProfile(tables)
        val days = parseAttendanceRows(
            tables = tables,
            documentPunchInputs = punchInInputs,
            referenceNowMillis = referenceNowMillis
        )

        return AttendanceSnapshot(
            profile = profile,
            days = days,
            serverPresentTimeMillis = presentTimeMillis,
            fetchedAtMillis = referenceNowMillis,
            year = year,
            monthIndex = monthIndex
        )
    }

    /** Parses KnowledgePro `employeeWorkDiary.do` week grid cells (`dd/MM/yyyy`, `In : hh:mm AM`, `Out : hh:mm PM`). */
    fun parseWorkDiaryPunchTimes(html: String): Map<String, WorkDiaryPunchEntry> {
        if (isLoginPage(html)) {
            throw AttendanceParseException(AttendanceParseErrorType.SESSION_EXPIRED)
        }

        val cleaned = stripNoiseBlocks(html)
        val tables = extractIsolatedTables(cleaned)
        if (tables.isEmpty()) return emptyMap()

        val entries = LinkedHashMap<String, WorkDiaryPunchEntry>()
        for (tableHtml in tables) {
            for (row in extractRows(tableHtml)) {
                for (cell in row.cells) {
                    val dateMatch = workDiaryDateRegex.find(cell) ?: continue
                    val normalizedDate = "${dateMatch.groupValues[1]}-${dateMatch.groupValues[2]}-${dateMatch.groupValues[3]}"
                    if (runCatching { LocalDate.parse(normalizedDate, dateFormatter) }.isFailure) continue

                    val inMillis = workDiaryInRegex.find(cell)?.groupValues?.getOrNull(1)?.let {
                        parseWorkDiaryDateTimeMillis(normalizedDate, it)
                    }
                    val outMillis = workDiaryOutRegex.find(cell)?.groupValues?.getOrNull(1)?.let {
                        parseWorkDiaryDateTimeMillis(normalizedDate, it)
                    }

                    if (inMillis != null || outMillis != null) {
                        entries[normalizedDate] = WorkDiaryPunchEntry(
                            dateString = normalizedDate,
                            inMillis = inMillis,
                            outMillis = outMillis
                        )
                    }
                }
            }
        }
        return entries
    }

    fun needsWorkDiaryOutTimeBackfill(
        snapshot: AttendanceSnapshot,
        referenceNowMillis: Long = IstTime.nowMillis()
    ): Boolean = snapshot.days.any { day ->
        day.inMillis != null &&
            day.outMillis == null &&
            (day.status == AttendanceStatus.InProgress || day.status == AttendanceStatus.Partial) &&
            kotlin.math.abs(referenceNowMillis - day.dateMillis) <= 7L * 86_400_000L
    }

    fun mergeWorkDiaryPunchTimes(
        snapshot: AttendanceSnapshot,
        diaryTimesByDate: Map<String, WorkDiaryPunchEntry>
    ): AttendanceSnapshot {
        if (diaryTimesByDate.isEmpty()) return snapshot

        var changed = false
        val updatedDays = snapshot.days.map { day ->
            if (day.outMillis != null) return@map day
            val diary = diaryTimesByDate[day.dateString] ?: return@map day
            val diaryOut = diary.outMillis ?: return@map day
            val resolvedIn = day.inMillis ?: diary.inMillis ?: return@map day
            if (diaryOut - resolvedIn < -60_000L) return@map day

            val finalOut = maxOf(resolvedIn, diaryOut)
            val updatedOutText = TimeFormatting.timeOfDay24h(finalOut)
            val updatedTotalText = if (day.totalHoursText.isEmpty() || day.totalHoursText == "-") {
                TimeFormatting.hms(((finalOut - resolvedIn).coerceAtLeast(0L)) / 1000.0)
            } else {
                day.totalHoursText
            }
            val updatedStatus = if (day.status == AttendanceStatus.InProgress || day.status == AttendanceStatus.Partial) {
                AttendanceStatus.Present
            } else {
                day.status
            }
            val updatedRawStatus = if (day.rawStatusText.isEmpty() || day.rawStatusText == "-") "Present" else day.rawStatusText

            changed = true
            day.copy(
                outTimeText = updatedOutText,
                totalHoursText = updatedTotalText,
                rawStatusText = updatedRawStatus,
                inMillis = resolvedIn,
                outMillis = finalOut,
                status = updatedStatus
            )
        }

        return if (changed) snapshot.copy(days = updatedDays) else snapshot
    }

    private fun parseWorkDiaryDateTimeMillis(dateString: String, timeText: String): Long? {
        val normalized = cleanWhitespace(timeText).uppercase(Locale.US)
        if (normalized.isEmpty() || normalized == "-") return null
        val combined = "$dateString $normalized"
        for (formatter in workDiaryFormatters) {
            val parsed = runCatching { LocalDateTime.parse(combined, formatter) }.getOrNull()
            if (parsed != null) {
                return parsed.atZone(IstTime.zoneId).toInstant().toEpochMilli()
            }
        }
        return null
    }

    private data class HtmlInputTag(
        val id: String,
        val name: String,
        val value: String
    )

    private data class HtmlTableRow(
        val cells: List<String>,
        val inlinePunchInMillis: Long?
    )

    private fun stripNoiseBlocks(html: String): String =
        html
            .replace(commentRegex, "")
            .replace(scriptRegex, "")
            .replace(styleRegex, "")

    private fun extractIsolatedTables(html: String): List<String> {
        val matches = tableTokenRegex.findAll(html).toList()
        if (matches.isEmpty()) return emptyList()

        val stack = ArrayList<StringBuilder>()
        val completed = ArrayList<String>()
        var cursor = 0

        for (match in matches) {
            if (match.range.first > cursor && stack.isNotEmpty()) {
                stack.last().append(html, cursor, match.range.first)
            }
            val token = match.value
            if (token.lowercase(Locale.US).startsWith("</table")) {
                if (stack.isNotEmpty()) {
                    val finished = stack.removeAt(stack.lastIndex)
                    finished.append(token)
                    completed += finished.toString()
                }
            } else {
                stack += StringBuilder(token)
            }
            cursor = match.range.last + 1
        }

        while (stack.isNotEmpty()) {
            completed += stack.removeAt(stack.lastIndex).toString()
        }
        return completed
    }

    private fun extractRows(tableHtml: String): List<HtmlTableRow> {
        val trMatches = trOpenRegex.findAll(tableHtml).toList()
        if (trMatches.isEmpty()) return emptyList()

        val rows = ArrayList<HtmlTableRow>()
        for (idx in trMatches.indices) {
            val start = trMatches[idx].range.last + 1
            val end = if (idx + 1 < trMatches.size) trMatches[idx + 1].range.first else tableHtml.length
            if (end < start) continue

            var body = tableHtml.substring(start, end)
            val closeMatch = trCloseRegex.find(body)
            if (closeMatch != null) {
                body = body.substring(0, closeMatch.range.first)
            }

            val inlinePunch = extractInputTags(body)
                .firstOrNull { it.name.equals("punchInTimeMilliSec", ignoreCase = true) }
                ?.value?.trim()?.toLongOrNull()

            val cells = extractCells(body)
            if (cells.isNotEmpty()) {
                rows += HtmlTableRow(cells = cells, inlinePunchInMillis = inlinePunch)
            }
        }
        return rows
    }

    private fun extractCells(rowHtml: String): List<String> {
        val matches = cellOpenRegex.findAll(rowHtml).toList()
        if (matches.isEmpty()) return emptyList()

        val cells = ArrayList<String>(matches.size)
        for (idx in matches.indices) {
            val start = matches[idx].range.last + 1
            val end = if (idx + 1 < matches.size) matches[idx + 1].range.first else rowHtml.length
            if (end < start) continue

            var body = rowHtml.substring(start, end)
            val closeMatch = cellCloseRegex.find(body)
            if (closeMatch != null) {
                body = body.substring(0, closeMatch.range.first)
            }
            cells += stripTagsAndDecode(body)
        }
        return cells
    }

    private fun extractInputTags(html: String): List<HtmlInputTag> =
        inputTagRegex.findAll(html).map { match ->
            val attrs = match.groupValues[1]
            val idVal = extractAttribute("id", attrs).orEmpty()
            val nameVal = extractAttribute("name", attrs).orEmpty()
            val rawVal = extractAttribute("value", attrs).orEmpty()
            HtmlInputTag(id = idVal, name = nameVal, value = decodeEntities(rawVal))
        }.toList()

    private fun extractAttribute(name: String, attributeString: String): String? {
        val pattern = Regex(
            "(?:^|\\s)${Regex.escape(name)}\\s*=\\s*(?:\"([^\"]*)\"|'([^']*)'|([^\\s\"'>/]+))",
            RegexOption.IGNORE_CASE
        )
        val match = pattern.find(attributeString) ?: return null
        return match.groups[1]?.value
            ?: match.groups[2]?.value
            ?: match.groups[3]?.value
    }

    private fun stripTagsAndDecode(html: String): String {
        val noTags = html.replace(anyTagRegex, " ")
        return cleanWhitespace(decodeEntities(noTags))
    }

    private fun decodeEntities(text: String): String =
        text
            .replace("&nbsp;", " ", ignoreCase = true)
            .replace("&#160;", " ")
            .replace("&amp;", "&", ignoreCase = true)
            .replace("&lt;", "<", ignoreCase = true)
            .replace("&gt;", ">", ignoreCase = true)
            .replace("&quot;", "\"", ignoreCase = true)
            .replace("&#39;", "'")
            .replace("&apos;", "'", ignoreCase = true)

    private fun cleanWhitespace(text: String): String =
        text
            .replace('\u00A0', ' ')
            .trim()
            .split(Regex("\\s+"))
            .filter { it.isNotEmpty() }
            .joinToString(" ")

    private fun parseProfile(tables: List<String>): EmployeeProfile {
        var employeeId = ""
        var employeeName = ""
        var employeeCode = ""

        for (tableHtml in tables) {
            for (row in extractRows(tableHtml)) {
                val normalizedLabels = row.cells.map { it.trim(':', ' ').lowercase(Locale.US) }
                if ("employee id" !in normalizedLabels) continue

                for (index in normalizedLabels.indices) {
                    val label = normalizedLabels[index]
                    val nextValue = if (index + 1 < row.cells.size) row.cells[index + 1] else ""
                    when (label) {
                        "employee id" -> employeeId = nextValue
                        "employee name" -> employeeName = nextValue
                        "employee code" -> employeeCode = nextValue
                    }
                }
                return EmployeeProfile(
                    employeeId = employeeId,
                    employeeName = employeeName,
                    employeeCode = employeeCode
                )
            }
        }
        return EmployeeProfile()
    }

    private fun parseAttendanceRows(
        tables: List<String>,
        documentPunchInputs: List<Long?>,
        referenceNowMillis: Long
    ): List<AttendanceDay> {
        var targetRows: List<HtmlTableRow>? = null
        for (tableHtml in tables) {
            val rows = extractRows(tableHtml)
            val hasHeader = rows.any { row ->
                if (row.cells.size < 5) return@any false
                val lower = row.cells.map { it.lowercase(Locale.US) }
                lower.any { it.startsWith("attendance date") } &&
                    lower.any { it.startsWith("in time") } &&
                    lower.any { it.startsWith("out time") }
            }
            if (hasHeader) {
                targetRows = rows
                break
            }
        }

        val rows = targetRows
            ?: throw AttendanceParseException(AttendanceParseErrorType.ATTENDANCE_TABLE_NOT_FOUND)

        val todayDate = IstTime.localDate(referenceNowMillis)
        val parsed = ArrayList<AttendanceDay>()
        var dataRowIndex = 0

        for (row in rows) {
            if (row.cells.size < 5) continue

            val dateText = row.cells[0]
            val localDate = runCatching { LocalDate.parse(dateText, dateFormatter) }.getOrNull() ?: continue
            val dayDateMillis = IstTime.startOfDayMillis(localDate)

            val inTimeText = row.cells[1]
            val outTimeText = row.cells[2]
            val totalHoursText = row.cells[3]
            val rawStatusText = row.cells[4]

            val fallbackMillis = if (dataRowIndex < documentPunchInputs.size) documentPunchInputs[dataRowIndex] else null
            val punchInMillis = row.inlinePunchInMillis ?: fallbackMillis
            dataRowIndex++

            val parsedInMillis = parseDateTimeMillis(dateText, inTimeText) ?: punchInMillis
            val parsedOutMillis = parseDateTimeMillis(dateText, outTimeText)
            val reportedDuration = TimeFormatting.parseHMSDuration(totalHoursText)

            val isToday = (localDate == todayDate)
            val status = classifyStatus(
                inTimeText = inTimeText,
                outTimeText = outTimeText,
                rawStatusText = rawStatusText,
                inMillis = parsedInMillis,
                outMillis = parsedOutMillis,
                isToday = isToday
            )

            parsed += AttendanceDay(
                dateString = dateText,
                dateMillis = dayDateMillis,
                inTimeText = inTimeText,
                outTimeText = outTimeText,
                totalHoursText = totalHoursText,
                rawStatusText = rawStatusText,
                inMillis = parsedInMillis,
                outMillis = parsedOutMillis,
                reportedDurationSeconds = reportedDuration,
                punchInMillis = punchInMillis,
                status = status
            )
        }

        return parsed.sortedByDescending { it.dateMillis }
    }

    private fun parseDateTimeMillis(dateString: String, timeString: String): Long? {
        val trimmed = timeString.trim()
        if (trimmed.isEmpty() || trimmed == "-" || !timePatternRegex.matches(trimmed)) {
            return null
        }
        val combined = "$dateString $trimmed"
        val ldt = runCatching { LocalDateTime.parse(combined, dateTimeSecondsFormatter) }.getOrNull()
            ?: runCatching { LocalDateTime.parse(combined, dateTimeMinutesFormatter) }.getOrNull()
            ?: return null
        return ldt.atZone(IstTime.zoneId).toInstant().toEpochMilli()
    }

    private fun classifyStatus(
        inTimeText: String,
        outTimeText: String,
        rawStatusText: String,
        inMillis: Long?,
        outMillis: Long?,
        isToday: Boolean
    ): AttendanceStatus {
        val inLower = inTimeText.lowercase(Locale.US)
        val outLower = outTimeText.lowercase(Locale.US)
        val statusLower = rawStatusText.lowercase(Locale.US)

        if (inLower == "sunday" || statusLower == "sunday") return AttendanceStatus.Sunday
        if (inLower == "holiday" || statusLower == "holiday") return AttendanceStatus.Holiday
        if (statusLower == "present") return AttendanceStatus.Present
        if (statusLower == "absent" || (inLower == "absent" && outLower == "absent")) return AttendanceStatus.Absent
        if (inLower == "absent") return AttendanceStatus.Absent
        if (inMillis != null && outMillis == null && (statusLower.isEmpty() || statusLower == "-")) {
            return if (isToday) AttendanceStatus.InProgress else AttendanceStatus.Partial
        }
        if (inMillis != null && outMillis != null && (statusLower.isEmpty() || statusLower == "-")) {
            return AttendanceStatus.Partial
        }
        if (rawStatusText.isNotEmpty() && rawStatusText != "-") {
            return AttendanceStatus.Other(rawStatusText)
        }
        return AttendanceStatus.Partial
    }
}
