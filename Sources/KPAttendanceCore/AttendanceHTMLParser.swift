import Foundation

public enum AttendanceParseError: Error, LocalizedError, Equatable {
    case invalidHTML
    case sessionExpired
    case attendanceTableNotFound

    public var errorDescription: String? {
        switch self {
        case .invalidHTML:
            return "Could not parse the KnowledgePro HTML response."
        case .sessionExpired:
            return "KnowledgePro session expired and requires authentication."
        case .attendanceTableNotFound:
            return "Could not locate the attendance table in the portal response."
        }
    }
}

public enum AttendanceHTMLParser {
    private static let dateParser: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .ist
        f.dateFormat = "dd-MM-yyyy"
        return f
    }()

    private static let dateTimeParserSeconds: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .ist
        f.dateFormat = "dd-MM-yyyy HH:mm:ss"
        return f
    }()

    private static let dateTimeParserMinutes: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .ist
        f.dateFormat = "dd-MM-yyyy HH:mm"
        return f
    }()

    private static let workDiaryDateTimeFormats: [DateFormatter] = [
        "dd-MM-yyyy hh:mm:ss a",
        "dd-MM-yyyy h:mm:ss a",
        "dd-MM-yyyy hh:mm a",
        "dd-MM-yyyy h:mm a",
        "dd-MM-yyyy HH:mm:ss",
        "dd-MM-yyyy HH:mm"
    ].map { format in
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .ist
        f.amSymbol = "AM"
        f.pmSymbol = "PM"
        f.dateFormat = format
        return f
    }

    public struct WorkDiaryPunchEntry: Equatable, Sendable {
        public let dateString: String // dd-MM-yyyy
        public let inDate: Date?
        public let outDate: Date?

        public init(dateString: String, inDate: Date?, outDate: Date?) {
            self.dateString = dateString
            self.inDate = inDate
            self.outDate = outDate
        }
    }

    /// Detects whether a 200 OK HTML payload is actually the KnowledgePro login screen.
    public static func isLoginPage(html: String) -> Bool {
        let lower = html.lowercased()
        let hasLoginForm = lower.contains("name=\"loginform\"") || lower.contains("name='loginform'")
        let hasSessionExpired = lower.contains("session has expired")
        let hasAjaxLogin = lower.contains("ajaxcallforlogin")
        return hasLoginForm || hasSessionExpired || hasAjaxLogin
    }

    /// Extracts hidden form values from HTML `<input>` tags in a cross-platform pure-Swift pass.
    public static func extractHiddenInputs(html: String) -> [String: String] {
        let cleaned = stripNoiseBlocks(html)
        var result: [String: String] = [:]
        for tag in extractInputTags(from: cleaned) {
            guard !tag.name.isEmpty else { continue }
            result[tag.name] = tag.value
        }
        return result
    }

    /// Parses either the current-month or previous-month attendance HTML page.
    public static func parseAttendancePage(
        html: String,
        year: Int,
        monthIndex: Int,
        referenceNow: Date = Date()
    ) throws -> AttendanceSnapshot {
        if isLoginPage(html: html) {
            throw AttendanceParseError.sessionExpired
        }

        let cleaned = stripNoiseBlocks(html)
        let inputs = extractInputTags(from: cleaned)
        let presentTimeMillis = inputs
            .first(where: { $0.id.caseInsensitiveCompare("presentTime") == .orderedSame })
            .flatMap { Int64($0.value.trimmingCharacters(in: .whitespacesAndNewlines)) }

        let punchInInputs: [Int64?] = inputs
            .filter { $0.name.caseInsensitiveCompare("punchInTimeMilliSec") == .orderedSame }
            .map { Int64($0.value.trimmingCharacters(in: .whitespacesAndNewlines)) }

        let tables = extractIsolatedTables(from: cleaned)
        guard !tables.isEmpty else {
            throw AttendanceParseError.attendanceTableNotFound
        }

        let profile = parseProfile(from: tables)
        let days = try parseAttendanceRows(
            from: tables,
            documentPunchInputs: punchInInputs,
            referenceNow: referenceNow
        )

        return AttendanceSnapshot(
            profile: profile,
            days: days,
            serverPresentTimeMillis: presentTimeMillis,
            fetchedAt: referenceNow,
            year: year,
            monthIndex: monthIndex
        )
    }

    /// Parses KnowledgePro `employeeWorkDiary.do` week grid cells (`dd/MM/yyyy`, `In : hh:mm AM`, `Out : hh:mm PM`).
    public static func parseWorkDiaryPunchTimes(html: String) throws -> [String: WorkDiaryPunchEntry] {
        if isLoginPage(html: html) {
            throw AttendanceParseError.sessionExpired
        }

        let cleaned = stripNoiseBlocks(html)
        let tables = extractIsolatedTables(from: cleaned)
        guard !tables.isEmpty else {
            return [:]
        }

        guard let dateRegex = try? NSRegularExpression(pattern: #"(?<!\d)(\d{2})/(\d{2})/(\d{4})(?!\d)"#, options: []),
              let inRegex = try? NSRegularExpression(pattern: #"\bIn\s*:\s*(\d{1,2}:\d{2}(?::\d{2})?\s*(?:AM|PM)|\d{1,2}:\d{2}(?::\d{2})?)"#, options: [.caseInsensitive]),
              let outRegex = try? NSRegularExpression(pattern: #"\bOut\s*:\s*(\d{1,2}:\d{2}(?::\d{2})?\s*(?:AM|PM)|\d{1,2}:\d{2}(?::\d{2})?)"#, options: [.caseInsensitive]) else {
            return [:]
        }

        var entries: [String: WorkDiaryPunchEntry] = [:]
        for tableHTML in tables {
            for row in extractRows(from: tableHTML) {
                for cell in row.cells {
                    let nsCell = cell as NSString
                    let fullRange = NSRange(location: 0, length: nsCell.length)
                    guard let dateMatch = dateRegex.firstMatch(in: cell, options: [], range: fullRange) else {
                        continue
                    }

                    let dd = nsCell.substring(with: dateMatch.range(at: 1))
                    let mm = nsCell.substring(with: dateMatch.range(at: 2))
                    let yyyy = nsCell.substring(with: dateMatch.range(at: 3))
                    let normalizedDate = "\(dd)-\(mm)-\(yyyy)"
                    guard dateParser.date(from: normalizedDate) != nil else {
                        continue
                    }

                    let inDate = inRegex.firstMatch(in: cell, options: [], range: fullRange).flatMap { m in
                        parseWorkDiaryDateTime(dateString: normalizedDate, timeText: nsCell.substring(with: m.range(at: 1)))
                    }
                    let outDate = outRegex.firstMatch(in: cell, options: [], range: fullRange).flatMap { m in
                        parseWorkDiaryDateTime(dateString: normalizedDate, timeText: nsCell.substring(with: m.range(at: 1)))
                    }

                    if inDate != nil || outDate != nil {
                        entries[normalizedDate] = WorkDiaryPunchEntry(
                            dateString: normalizedDate,
                            inDate: inDate,
                            outDate: outDate
                        )
                    }
                }
            }
        }
        return entries
    }

    /// True if any recent workday row has a punch-in without a punch-out yet (e.g., Saturday before next-day batch update).
    public static func needsWorkDiaryOutTimeBackfill(
        snapshot: AttendanceSnapshot,
        referenceNow: Date = Date()
    ) -> Bool {
        snapshot.days.contains { day in
            guard day.inDate != nil, day.outDate == nil else { return false }
            guard day.status == .inProgress || day.status == .partial else { return false }
            return abs(referenceNow.timeIntervalSince(day.date)) <= 7 * 86400
        }
    }

    /// Backfills missing punch-out times from KnowledgePro Work Diary into an attendance snapshot.
    public static func mergeWorkDiaryPunchTimes(
        snapshot: AttendanceSnapshot,
        diaryTimesByDate: [String: WorkDiaryPunchEntry]
    ) -> AttendanceSnapshot {
        guard !diaryTimesByDate.isEmpty else { return snapshot }

        var changed = false
        let updatedDays = snapshot.days.map { day -> AttendanceDay in
            guard day.outDate == nil,
                  let diary = diaryTimesByDate[day.dateString],
                  let diaryOut = diary.outDate,
                  let resolvedIn = day.inDate ?? diary.inDate else {
                return day
            }
            // Guard against corrupt timestamps earlier than punch-in (allow <=60s rounding between second vs minute precision).
            guard diaryOut.timeIntervalSince(resolvedIn) >= -60 else {
                return day
            }

            let finalOut = max(resolvedIn, diaryOut)
            let updatedOutText = TimeFormatting.timeOfDay24h(finalOut)
            let updatedTotalText = day.totalHoursText.isEmpty || day.totalHoursText == "-"
                ? TimeFormatting.hms(max(0, finalOut.timeIntervalSince(resolvedIn)))
                : day.totalHoursText
            let updatedStatus: AttendanceStatus = (day.status == .inProgress || day.status == .partial)
                ? .present
                : day.status
            let updatedRawStatus = (day.rawStatusText.isEmpty || day.rawStatusText == "-")
                ? "Present"
                : day.rawStatusText

            changed = true
            return AttendanceDay(
                dateString: day.dateString,
                date: day.date,
                inTimeText: day.inTimeText,
                outTimeText: updatedOutText,
                totalHoursText: updatedTotalText,
                rawStatusText: updatedRawStatus,
                inDate: resolvedIn,
                outDate: finalOut,
                reportedDuration: day.reportedDuration,
                punchInMillis: day.punchInMillis,
                status: updatedStatus
            )
        }

        guard changed else { return snapshot }
        return AttendanceSnapshot(
            profile: snapshot.profile,
            days: updatedDays,
            serverPresentTimeMillis: snapshot.serverPresentTimeMillis,
            fetchedAt: snapshot.fetchedAt,
            year: snapshot.year,
            monthIndex: snapshot.monthIndex,
            source: snapshot.source
        )
    }

    private static func parseWorkDiaryDateTime(dateString: String, timeText: String) -> Date? {
        let normalizedTime = clean(timeText).uppercased()
        guard !normalizedTime.isEmpty, normalizedTime != "-" else { return nil }
        let combined = "\(dateString) \(normalizedTime)"
        for formatter in workDiaryDateTimeFormats {
            if let dt = formatter.date(from: combined) {
                return dt
            }
        }
        return nil
    }

    // MARK: - Pure-Swift HTML Extraction

    private struct HTMLInputTag {
        let id: String
        let name: String
        let value: String
    }

    private struct HTMLTableRow {
        let cells: [String]
        let inlinePunchInMillis: Int64?
    }

    private static func stripNoiseBlocks(_ html: String) -> String {
        var output = html
        let patterns = [
            "<!--[\\s\\S]*?-->",
            "<script\\b[^>]*>[\\s\\S]*?</script>",
            "<style\\b[^>]*>[\\s\\S]*?</style>"
        ]
        for pattern in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) {
                let range = NSRange(output.startIndex..<output.endIndex, in: output)
                output = regex.stringByReplacingMatches(in: output, options: [], range: range, withTemplate: "")
            }
        }
        return output
    }

    /// Isolates inner tables from outer wrapper tables by collecting text only for the innermost open `<table>`.
    private static func extractIsolatedTables(from html: String) -> [String] {
        guard let tokenRegex = try? NSRegularExpression(
            pattern: "<table\\b[^>]*>|</table>",
            options: [.caseInsensitive]
        ) else {
            return []
        }

        let ns = html as NSString
        let matches = tokenRegex.matches(in: html, options: [], range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return [] }

        var stack: [String] = []
        var completed: [String] = []
        var cursor = 0

        for match in matches {
            let range = match.range
            if range.location > cursor, !stack.isEmpty {
                let chunk = ns.substring(with: NSRange(location: cursor, length: range.location - cursor))
                stack[stack.count - 1].append(chunk)
            }

            let tag = ns.substring(with: range)
            if tag.lowercased().hasPrefix("</table") {
                if !stack.isEmpty {
                    stack[stack.count - 1].append(tag)
                    let finished = stack.removeLast()
                    completed.append(finished)
                }
            } else {
                stack.append(tag)
            }
            cursor = range.location + range.length
        }

        // Flush any unclosed table gracefully.
        while !stack.isEmpty {
            completed.append(stack.removeLast())
        }
        return completed
    }

    private static func extractRows(from tableHTML: String) -> [HTMLTableRow] {
        guard let trRegex = try? NSRegularExpression(
            pattern: "<tr\\b[^>]*>",
            options: [.caseInsensitive]
        ) else {
            return []
        }
        let ns = tableHTML as NSString
        let trMatches = trRegex.matches(in: tableHTML, options: [], range: NSRange(location: 0, length: ns.length))
        guard !trMatches.isEmpty else { return [] }

        var rows: [HTMLTableRow] = []
        for idx in trMatches.indices {
            let start = trMatches[idx].range.location + trMatches[idx].range.length
            let end = (idx + 1 < trMatches.count) ? trMatches[idx + 1].range.location : ns.length
            guard end >= start else { continue }
            var body = ns.substring(with: NSRange(location: start, length: end - start))
            if let closeRange = body.range(of: "</tr>", options: [.caseInsensitive]) {
                body = String(body[..<closeRange.lowerBound])
            }

            let inlinePunch = extractInputTags(from: body)
                .first(where: { $0.name.caseInsensitiveCompare("punchInTimeMilliSec") == .orderedSame })
                .flatMap { Int64($0.value.trimmingCharacters(in: .whitespacesAndNewlines)) }

            let cells = extractCells(from: body)
            if !cells.isEmpty {
                rows.append(HTMLTableRow(cells: cells, inlinePunchInMillis: inlinePunch))
            }
        }
        return rows
    }

    private static func extractCells(from rowHTML: String) -> [String] {
        guard let cellRegex = try? NSRegularExpression(
            pattern: "<t[dh]\\b[^>]*>",
            options: [.caseInsensitive]
        ) else {
            return []
        }
        let ns = rowHTML as NSString
        let matches = cellRegex.matches(in: rowHTML, options: [], range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return [] }

        var cells: [String] = []
        for idx in matches.indices {
            let start = matches[idx].range.location + matches[idx].range.length
            let end = (idx + 1 < matches.count) ? matches[idx + 1].range.location : ns.length
            guard end >= start else { continue }
            var body = ns.substring(with: NSRange(location: start, length: end - start))
            if let closeRange = body.range(of: "</t[dh]>", options: [.regularExpression, .caseInsensitive]) {
                body = String(body[..<closeRange.lowerBound])
            }
            cells.append(stripTagsAndDecode(body))
        }
        return cells
    }

    private static func extractInputTags(from html: String) -> [HTMLInputTag] {
        guard let inputRegex = try? NSRegularExpression(
            pattern: "<input\\b([^>]*)>",
            options: [.caseInsensitive]
        ) else {
            return []
        }
        let ns = html as NSString
        let matches = inputRegex.matches(in: html, options: [], range: NSRange(location: 0, length: ns.length))
        return matches.map { match in
            let attrs = ns.substring(with: match.range(at: 1))
            let idVal = extractAttribute("id", from: attrs) ?? ""
            let nameVal = extractAttribute("name", from: attrs) ?? ""
            let val = extractAttribute("value", from: attrs) ?? ""
            return HTMLInputTag(id: idVal, name: nameVal, value: decodeEntities(val))
        }
    }

    private static func extractAttribute(_ name: String, from attributeString: String) -> String? {
        let pattern = "(?:^|\\s)\(NSRegularExpression.escapedPattern(for: name))\\s*=\\s*(?:\"([^\"]*)\"|'([^']*)'|([^\\s\"'>/]+))"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return nil
        }
        let ns = attributeString as NSString
        guard let match = regex.firstMatch(in: attributeString, options: [], range: NSRange(location: 0, length: ns.length)) else {
            return nil
        }
        for group in 1...3 {
            let r = match.range(at: group)
            if r.location != NSNotFound {
                return ns.substring(with: r)
            }
        }
        return nil
    }

    private static func stripTagsAndDecode(_ html: String) -> String {
        var text = html
        if let tagRegex = try? NSRegularExpression(pattern: "<[^>]+>", options: []) {
            let range = NSRange(text.startIndex..<text.endIndex, in: text)
            text = tagRegex.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: " ")
        }
        text = decodeEntities(text)
        return clean(text)
    }

    private static func decodeEntities(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&nbsp;", with: " ", options: .caseInsensitive)
            .replacingOccurrences(of: "&#160;", with: " ")
            .replacingOccurrences(of: "&amp;", with: "&", options: .caseInsensitive)
            .replacingOccurrences(of: "&lt;", with: "<", options: .caseInsensitive)
            .replacingOccurrences(of: "&gt;", with: ">", options: .caseInsensitive)
            .replacingOccurrences(of: "&quot;", with: "\"", options: .caseInsensitive)
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&apos;", with: "'", options: .caseInsensitive)
    }

    private static func clean(_ text: String?) -> String {
        guard let text else { return "" }
        return text
            .replacingOccurrences(of: "\u{00A0}", with: " ")
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    // MARK: - Domain Parsing

    private static func parseProfile(from tables: [String]) -> EmployeeProfile {
        var employeeId = ""
        var employeeName = ""
        var employeeCode = ""

        for tableHTML in tables {
            let rows = extractRows(from: tableHTML)
            for row in rows {
                let normalizedLabels = row.cells.map {
                    $0.trimmingCharacters(in: CharacterSet(charactersIn: ": ")).lowercased()
                }
                guard normalizedLabels.contains("employee id") else {
                    continue
                }

                for index in normalizedLabels.indices {
                    let label = normalizedLabels[index]
                    let nextValue = index + 1 < row.cells.count ? row.cells[index + 1] : ""
                    if label == "employee id" {
                        employeeId = nextValue
                    } else if label == "employee name" {
                        employeeName = nextValue
                    } else if label == "employee code" {
                        employeeCode = nextValue
                    }
                }
                return EmployeeProfile(
                    employeeId: employeeId,
                    employeeName: employeeName,
                    employeeCode: employeeCode
                )
            }
        }

        return EmployeeProfile(employeeId: "", employeeName: "", employeeCode: "")
    }

    private static func parseAttendanceRows(
        from tables: [String],
        documentPunchInputs: [Int64?],
        referenceNow: Date
    ) throws -> [AttendanceDay] {
        var targetRows: [HTMLTableRow]?
        for tableHTML in tables {
            let rows = extractRows(from: tableHTML)
            let hasHeader = rows.contains { row in
                guard row.cells.count >= 5 else { return false }
                let lower = row.cells.map { $0.lowercased() }
                return lower.contains(where: { $0.hasPrefix("attendance date") }) &&
                       lower.contains(where: { $0.hasPrefix("in time") }) &&
                       lower.contains(where: { $0.hasPrefix("out time") })
            }
            if hasHeader {
                targetRows = rows
                break
            }
        }

        guard let rows = targetRows else {
            throw AttendanceParseError.attendanceTableNotFound
        }

        let calendar = Calendar.ist
        let todayStart = calendar.startOfDay(for: referenceNow)

        var parsed: [AttendanceDay] = []
        var dataRowIndex = 0
        for row in rows {
            guard row.cells.count >= 5 else { continue }

            let dateText = row.cells[0]
            guard let dayDate = dateParser.date(from: dateText) else {
                continue
            }

            let inTimeText = row.cells[1]
            let outTimeText = row.cells[2]
            let totalHoursText = row.cells[3]
            let rawStatusText = row.cells[4]

            let fallbackMillis = dataRowIndex < documentPunchInputs.count ? documentPunchInputs[dataRowIndex] : nil
            let punchInMillis = row.inlinePunchInMillis ?? fallbackMillis
            dataRowIndex += 1

            let parsedInDate = parseDateTime(dateString: dateText, timeString: inTimeText)
                ?? punchInMillis.map { Date(timeIntervalSince1970: Double($0) / 1000.0) }
            let parsedOutDate = parseDateTime(dateString: dateText, timeString: outTimeText)
            let reportedDuration = TimeFormatting.parseHMSDuration(totalHoursText)

            let isToday = calendar.isDate(dayDate, inSameDayAs: todayStart)
            let status = classifyStatus(
                inTimeText: inTimeText,
                outTimeText: outTimeText,
                rawStatusText: rawStatusText,
                inDate: parsedInDate,
                outDate: parsedOutDate,
                punchInMillis: punchInMillis,
                isToday: isToday
            )

            parsed.append(
                AttendanceDay(
                    dateString: dateText,
                    date: dayDate,
                    inTimeText: inTimeText,
                    outTimeText: outTimeText,
                    totalHoursText: totalHoursText,
                    rawStatusText: rawStatusText,
                    inDate: parsedInDate,
                    outDate: parsedOutDate,
                    reportedDuration: reportedDuration,
                    punchInMillis: punchInMillis,
                    status: status
                )
            )
        }

        return parsed.sorted { $0.date > $1.date }
    }

    private static func parseDateTime(dateString: String, timeString: String) -> Date? {
        let trimmed = timeString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != "-",
              trimmed.range(of: #"^\d{1,2}:\d{2}(:\d{2})?$"#, options: .regularExpression) != nil else {
            return nil
        }
        let combined = "\(dateString) \(trimmed)"
        return dateTimeParserSeconds.date(from: combined) ?? dateTimeParserMinutes.date(from: combined)
    }

    private static func classifyStatus(
        inTimeText: String,
        outTimeText: String,
        rawStatusText: String,
        inDate: Date?,
        outDate: Date?,
        punchInMillis: Int64?,
        isToday: Bool
    ) -> AttendanceStatus {
        let inLower = inTimeText.lowercased()
        let outLower = outTimeText.lowercased()
        let statusLower = rawStatusText.lowercased()

        if inLower == "sunday" || statusLower == "sunday" {
            return .sunday
        }
        if inLower == "holiday" || statusLower == "holiday" {
            return .holiday
        }
        if statusLower == "present" {
            return .present
        }
        if statusLower == "absent" || (inLower == "absent" && outLower == "absent") {
            return .absent
        }
        if inLower == "absent" {
            return .absent
        }
        if inDate != nil && outDate == nil && (statusLower.isEmpty || statusLower == "-") {
            return isToday ? .inProgress : .partial
        }
        if inDate != nil && outDate != nil && (statusLower.isEmpty || statusLower == "-") {
            return .partial
        }
        if !rawStatusText.isEmpty && rawStatusText != "-" {
            return .other(rawStatusText)
        }
        return .partial
    }
}
