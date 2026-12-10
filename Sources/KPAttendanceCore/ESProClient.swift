import Foundation

public enum ESProDuration: String, CaseIterable, Sendable {
    case currentMonth = "CURRENTMONTH"
    case lastThirtyDays = "STARTTHIRTYDAYS"
    case previousSalaryMonth = "PREVIOUSSALARYMONTH"
}

public enum ESProError: Error, LocalizedError, Equatable {
    case notConfigured
    case sessionExpired
    case monthOutsideWindow(year: Int, monthIndex: Int)
    case networkFailure(String)
    case unexpectedResponse(String)

    public var errorDescription: String? {
        switch self {
        case .notConfigured:
            return "ESPro backup session is not connected yet."
        case .sessionExpired:
            return "ESPro backup session expired. Reconnect ESPro in Settings to refresh fallback access."
        case .monthOutsideWindow(let year, let monthIndex):
            return String(format: "ESPro backup only covers recent cycles (%02d/%04d is outside its reporting window).", monthIndex, year)
        case .networkFailure(let detail):
            return "ESPro network error: \(detail)"
        case .unexpectedResponse(let detail):
            return "Unexpected ESPro response: \(detail)"
        }
    }
}

public enum ESProAttendanceParser {
    private struct RawRow: Decodable {
        let attendanceDate: String?
        let inTime: String?
        let outTime: String?
        let totalHours: String?
        let statusName: String?
    }

    private struct Envelope: Decodable {
        let success: Bool?
        let status: String?
        let message: String?
        let errorMsg: String?
        let data: [RawRow]?
    }

    private struct RefreshResponse: Decodable {
        let token: String?
        let refreshToken: String?
        let success: Bool?
        let message: String?
        let data: RefreshNested?
    }

    private struct RefreshNested: Decodable {
        let token: String?
        let refreshToken: String?
    }

    private static let inputDateFormats = ["dd-MMM-yyyy", "dd-MM-yyyy", "yyyy-MM-dd"]

    private static let normalizedDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .ist
        f.dateFormat = "dd-MM-yyyy"
        return f
    }()

    private static func makeDateFormatter(_ format: String) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .ist
        f.dateFormat = format
        return f
    }

    private static func parseDate(_ raw: String) -> Date? {
        for format in inputDateFormats {
            if let d = makeDateFormatter(format).date(from: raw) {
                return d
            }
        }
        return nil
    }

    private static func parseTime(dateString: String, timeText: String) -> Date? {
        guard !timeText.isEmpty,
              timeText.range(of: #"^\d{1,2}:\d{2}(:\d{2})?$"#, options: .regularExpression) != nil else {
            return nil
        }
        let combined = "\(dateString) \(timeText)"
        for format in ["dd-MM-yyyy HH:mm:ss", "dd-MM-yyyy HH:mm"] {
            if let dt = makeDateFormatter(format).date(from: combined) {
                return dt
            }
        }
        return nil
    }

    /// Normalizes dash-only ESPro fields (`/^-+$/`) and surrounding whitespace into clean strings.
    private static func cleanField(_ raw: String?) -> String {
        guard let raw else { return "" }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == "—" || trimmed.range(of: #"^-+$"#, options: .regularExpression) != nil {
            return ""
        }
        return trimmed
    }

    /// Extracts an updated access token from `POST Public/Security/refresh`.
    public static func parseRefreshTokenResponse(data: Data) throws -> (token: String, refreshToken: String?) {
        let decoded: RefreshResponse
        do {
            decoded = try JSONDecoder().decode(RefreshResponse.self, from: data)
        } catch {
            throw ESProError.unexpectedResponse("Unable to decode ESPro token refresh response.")
        }

        if decoded.success == false {
            throw ESProError.sessionExpired
        }
        let newToken = cleanField(decoded.token ?? decoded.data?.token)
        guard !newToken.isEmpty else {
            throw ESProError.sessionExpired
        }
        let nextRefresh = cleanField(decoded.refreshToken ?? decoded.data?.refreshToken)
        return (newToken, nextRefresh.isEmpty ? nil : nextRefresh)
    }

    /// Parses ESPro `getEmpAttendance` JSON (`[...]` or `{ data: [...] }`) into `AttendanceDay` entries.
    public static func parseAttendanceRows(
        data: Data,
        referenceNow: Date = Date()
    ) throws -> [AttendanceDay] {
        let rows: [RawRow]
        let decoder = JSONDecoder()

        if let direct = try? decoder.decode([RawRow].self, from: data) {
            rows = direct
        } else if let envelope = try? decoder.decode(Envelope.self, from: data) {
            if envelope.success == false || envelope.status?.uppercased() == "ERROR" {
                let msg = cleanField(envelope.message ?? envelope.errorMsg)
                let lower = msg.lowercased()
                if lower.contains("token") || lower.contains("unauth") || lower.contains("expired") || lower.contains("denied") {
                    throw ESProError.sessionExpired
                }
                throw ESProError.unexpectedResponse(msg.isEmpty ? "ESPro returned an error response." : msg)
            }
            guard let unwrapped = envelope.data else {
                throw ESProError.unexpectedResponse("ESPro response did not include attendance rows.")
            }
            rows = unwrapped
        } else {
            throw ESProError.unexpectedResponse("Unrecognized JSON payload from ESPro attendance API.")
        }

        let cal = Calendar.ist
        let todayStart = cal.startOfDay(for: referenceNow)

        var dedupedByDate: [String: AttendanceDay] = [:]
        for row in rows {
            let rawDate = cleanField(row.attendanceDate)
            guard !rawDate.isEmpty, let dayDate = parseDate(rawDate) else {
                continue
            }
            let normalizedDateStr = normalizedDateFormatter.string(from: dayDate)

            let inText = cleanField(row.inTime)
            let outText = cleanField(row.outTime)
            let totalHoursRaw = cleanField(row.totalHours)
            let rawStatus = cleanField(row.statusName)

            let inDate = parseTime(dateString: normalizedDateStr, timeText: inText)
            let outDate = parseTime(dateString: normalizedDateStr, timeText: outText)
            let isToday = cal.isDate(dayDate, inSameDayAs: todayStart)
            let status = classifyStatus(
                inDate: inDate,
                outDate: outDate,
                rawStatus: rawStatus,
                isToday: isToday
            )

            let reportedDuration: TimeInterval? = {
                if status == .inProgress {
                    return nil
                }
                guard let parsed = TimeFormatting.parseHMSDuration(totalHoursRaw) else {
                    return nil
                }
                if parsed == 0 && outDate == nil {
                    return nil
                }
                return parsed
            }()

            let day = AttendanceDay(
                dateString: normalizedDateStr,
                date: dayDate,
                inTimeText: inText.isEmpty ? "-" : inText,
                outTimeText: outText.isEmpty ? "-" : outText,
                totalHoursText: totalHoursRaw.isEmpty ? "-" : totalHoursRaw,
                rawStatusText: rawStatus.isEmpty ? status.label : rawStatus,
                inDate: inDate,
                outDate: outDate,
                reportedDuration: reportedDuration,
                punchInMillis: nil,
                status: status
            )
            dedupedByDate[normalizedDateStr] = day
        }

        return dedupedByDate.values.sorted { $0.date > $1.date }
    }

    private static func classifyStatus(
        inDate: Date?,
        outDate: Date?,
        rawStatus: String,
        isToday: Bool
    ) -> AttendanceStatus {
        let lower = rawStatus.lowercased()
        if lower.contains("sunday") {
            return .sunday
        }
        if lower.contains("holiday") {
            return .holiday
        }
        if lower.contains("absent") {
            return .absent
        }
        if inDate != nil && outDate == nil {
            return isToday ? .inProgress : .partial
        }
        if lower.contains("present") || lower.contains("late") {
            return .present
        }
        if inDate != nil && outDate != nil {
            return .present
        }
        if !rawStatus.isEmpty {
            return .other(rawStatus)
        }
        return .absent
    }
}

/// Secondary read-only client for Christ University's ESPro ERP attendance endpoint.
/// Always used strictly as a fallback when primary KnowledgePro requests fail.
public actor ESProClient {
    public static let portalURL = URL(string: "https://espro.christuniversity.in/ERP/")!
    public static let apiBaseURL = URL(string: "https://espro.christuniversity.in:81/")!
    private static let transientStatusCodes: Set<Int> = [502, 503, 504]

    private let session: URLSession
    private let retryDelaysNanoseconds: [UInt64]
    private var inFlightRefresh: [String: Task<ESProSession, Error>] = [:]
    private var lastRefreshed: (token: String, refreshToken: String, result: ESProSession, at: Date)?

    public init(
        configuration: URLSessionConfiguration? = nil,
        retryDelaysNanoseconds: [UInt64] = [400_000_000, 1_200_000_000]
    ) {
        let config = configuration ?? URLSessionConfiguration.ephemeral
        config.httpCookieAcceptPolicy = .always
        config.httpShouldSetCookies = true
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = 25
        config.timeoutIntervalForResource = 45
        self.session = URLSession(configuration: config)
        self.retryDelaysNanoseconds = retryDelaysNanoseconds
    }

    /// Refreshes a short-lived ESPro JWT using the saved `refreshToken`.
    /// Concurrent callers sharing the same stale tokens coalesce onto a single refresh request.
    public func refreshAccessToken(session esproSession: ESProSession) async throws -> ESProSession {
        let refreshToken = esproSession.refreshToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !refreshToken.isEmpty else {
            throw ESProError.sessionExpired
        }
        let accessToken = esproSession.token.trimmingCharacters(in: .whitespacesAndNewlines)

        if let last = lastRefreshed,
           last.token == accessToken,
           last.refreshToken == refreshToken,
           Date().timeIntervalSince(last.at) < 60 {
            return last.result
        }

        let coalesceKey = "\(accessToken)|\(refreshToken)"
        if let existing = inFlightRefresh[coalesceKey] {
            return try await existing.value
        }

        let task = Task<ESProSession, Error> { [session, retryDelaysNanoseconds] in
            var request = URLRequest(url: URL(string: "Public/Security/refresh", relativeTo: Self.apiBaseURL)!)
            request.httpMethod = "POST"
            Self.applyCommonAPIHeaders(
                to: &request,
                accessToken: accessToken,
                campusIds: esproSession.campusIds
            )
            request.httpBody = try JSONSerialization.data(withJSONObject: ["refreshToken": refreshToken])

            let (data, http) = try await Self.performRequest(
                request,
                using: session,
                retryDelaysNanoseconds: retryDelaysNanoseconds
            )
            if http.statusCode == 400 || http.statusCode == 401 || http.statusCode == 403 {
                throw ESProError.sessionExpired
            }
            if Self.transientStatusCodes.contains(http.statusCode) {
                throw ESProError.unexpectedResponse(
                    "ESPro server is temporarily unavailable (HTTP \(http.statusCode) gateway error while refreshing ESPro session)."
                )
            }
            guard (200...299).contains(http.statusCode) else {
                throw ESProError.unexpectedResponse("HTTP \(http.statusCode) while refreshing ESPro session.")
            }

            let parsed = try ESProAttendanceParser.parseRefreshTokenResponse(data: data)
            var updated = esproSession
            updated.token = parsed.token
            if let nextRefresh = parsed.refreshToken {
                updated.refreshToken = nextRefresh
            }
            updated.capturedAt = Date()
            return updated
        }

        inFlightRefresh[coalesceKey] = task
        defer { inFlightRefresh[coalesceKey] = nil }
        let refreshed = try await task.value
        lastRefreshed = (accessToken, refreshToken, refreshed, Date())
        return refreshed
    }

    /// Fetches one ESPro attendance window, transparently refreshing the JWT once on 401/403.
    public func fetchDuration(
        _ duration: ESProDuration,
        session esproSession: ESProSession,
        referenceNow: Date = Date()
    ) async throws -> (days: [AttendanceDay], updatedSession: ESProSession) {
        do {
            let days = try await fetchDurationOnce(duration, session: esproSession, referenceNow: referenceNow)
            return (days, esproSession)
        } catch ESProError.sessionExpired {
            let refreshed = try await refreshAccessToken(session: esproSession)
            let days = try await fetchDurationOnce(duration, session: refreshed, referenceNow: referenceNow)
            return (days, refreshed)
        }
    }

    /// Builds current-month and selected-month fallback snapshots from ESPro's rolling windows.
    public func fetchSyncBundle(
        selectedYear: Int,
        selectedMonthIndex: Int,
        session esproSession: ESProSession,
        fallbackProfile: EmployeeProfile? = nil,
        referenceNow: Date = Date()
    ) async throws -> (selected: AttendanceSnapshot, current: AttendanceSnapshot, updatedSession: ESProSession) {
        let cal = Calendar.ist
        let curYear = cal.component(.year, from: referenceNow)
        let curMonth = cal.component(.month, from: referenceNow)

        let recent = try await fetchMergedRecentDays(session: esproSession, referenceNow: referenceNow)
        let resolvedProfile = resolveProfile(session: recent.updatedSession, fallbackProfile: fallbackProfile)
        let allDays = Array(recent.byDate.values)

        let currentMonthDays = allDays
            .filter {
                cal.component(.year, from: $0.date) == curYear
                    && cal.component(.month, from: $0.date) == curMonth
            }
            .sorted { $0.date > $1.date }

        let currentSnap = AttendanceSnapshot(
            profile: resolvedProfile,
            days: currentMonthDays,
            serverPresentTimeMillis: nil,
            fetchedAt: referenceNow,
            year: curYear,
            monthIndex: curMonth,
            source: .esproFallback
        )

        if selectedYear == curYear && selectedMonthIndex == curMonth {
            return (currentSnap, currentSnap, recent.updatedSession)
        }

        let selectedDays = allDays
            .filter {
                cal.component(.year, from: $0.date) == selectedYear
                    && cal.component(.month, from: $0.date) == selectedMonthIndex
            }
            .sorted { $0.date > $1.date }

        guard !selectedDays.isEmpty else {
            throw ESProError.monthOutsideWindow(year: selectedYear, monthIndex: selectedMonthIndex)
        }

        let selectedSnap = AttendanceSnapshot(
            profile: resolvedProfile,
            days: selectedDays,
            serverPresentTimeMillis: nil,
            fetchedAt: referenceNow,
            year: selectedYear,
            monthIndex: selectedMonthIndex,
            source: .esproFallback
        )
        return (selectedSnap, currentSnap, recent.updatedSession)
    }

    /// Merges all available ESPro attendance rows across recent windows for PayPeriodStore fallback syncs.
    public func fetchRecentWindowSnapshots(
        session esproSession: ESProSession,
        fallbackProfile: EmployeeProfile? = nil,
        referenceNow: Date = Date()
    ) async throws -> (snapshots: [AttendanceSnapshot], updatedSession: ESProSession) {
        let cal = Calendar.ist
        let recent = try await fetchMergedRecentDays(session: esproSession, referenceNow: referenceNow)
        let resolvedProfile = resolveProfile(session: recent.updatedSession, fallbackProfile: fallbackProfile)

        var grouped: [String: (year: Int, month: Int, days: [AttendanceDay])] = [:]
        for day in recent.byDate.values {
            let y = cal.component(.year, from: day.date)
            let m = cal.component(.month, from: day.date)
            let key = "\(y)-\(m)"
            var entry = grouped[key] ?? (y, m, [])
            entry.days.append(day)
            grouped[key] = entry
        }

        let snapshots = grouped.values.map { item in
            AttendanceSnapshot(
                profile: resolvedProfile,
                days: item.days.sorted { $0.date > $1.date },
                serverPresentTimeMillis: nil,
                fetchedAt: referenceNow,
                year: item.year,
                monthIndex: item.month,
                source: .esproFallback
            )
        }
        return (snapshots, recent.updatedSession)
    }

    private func fetchMergedRecentDays(
        session esproSession: ESProSession,
        referenceNow: Date
    ) async throws -> (byDate: [String: AttendanceDay], updatedSession: ESProSession) {
        // Fetch CURRENTMONTH first so an expired token is refreshed once before parallel rolling windows.
        let currentRes = try await fetchDuration(.currentMonth, session: esproSession, referenceNow: referenceNow)
        let activeSession = currentRes.updatedSession

        async let thirtyRes = fetchDuration(.lastThirtyDays, session: activeSession, referenceNow: referenceNow)
        async let prevSalaryRes = fetchDuration(.previousSalaryMonth, session: activeSession, referenceNow: referenceNow)

        let thirtyDays = (try? await thirtyRes.days) ?? []
        let prevSalaryDays = (try? await prevSalaryRes.days) ?? []

        // Preference order: CURRENTMONTH > STARTTHIRTYDAYS > PREVIOUSSALARYMONTH
        var byDate: [String: AttendanceDay] = [:]
        for day in prevSalaryDays {
            byDate[day.dateString] = day
        }
        for day in thirtyDays {
            byDate[day.dateString] = day
        }
        for day in currentRes.days {
            byDate[day.dateString] = day
        }
        return (byDate, activeSession)
    }

    private func resolveProfile(session: ESProSession, fallbackProfile: EmployeeProfile?) -> EmployeeProfile {
        let name = !session.userName.isEmpty ? session.userName : (fallbackProfile?.employeeName ?? session.loginId)
        let id = fallbackProfile?.employeeId ?? ""
        let code = fallbackProfile?.employeeCode ?? ""
        return EmployeeProfile(employeeId: id, employeeName: name, employeeCode: code)
    }

    private func fetchDurationOnce(
        _ duration: ESProDuration,
        session esproSession: ESProSession,
        referenceNow: Date
    ) async throws -> [AttendanceDay] {
        let accessToken = esproSession.token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !accessToken.isEmpty else {
            throw ESProError.sessionExpired
        }

        let path = "Protected/KPServiceNew/rest/getEmpAttendance?duration=\(duration.rawValue)"
        let url = URL(string: path, relativeTo: Self.apiBaseURL)!
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        Self.applyCommonAPIHeaders(
            to: &request,
            accessToken: accessToken,
            campusIds: esproSession.campusIds
        )
        request.httpBody = Data("{}".utf8)

        let (data, http) = try await Self.performRequest(
            request,
            using: session,
            retryDelaysNanoseconds: retryDelaysNanoseconds
        )
        if http.statusCode == 401 || http.statusCode == 403 {
            throw ESProError.sessionExpired
        }
        if Self.transientStatusCodes.contains(http.statusCode) {
            throw ESProError.unexpectedResponse(
                "ESPro server is temporarily unavailable (HTTP \(http.statusCode) gateway error)."
            )
        }
        guard (200...299).contains(http.statusCode) else {
            throw ESProError.unexpectedResponse("HTTP \(http.statusCode) from ESPro attendance API.")
        }

        return try ESProAttendanceParser.parseAttendanceRows(data: data, referenceNow: referenceNow)
    }

    private static func applyCommonAPIHeaders(
        to request: inout URLRequest,
        accessToken: String,
        campusIds: String
    ) {
        if !accessToken.isEmpty {
            request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        }
        request.setValue("1", forHTTPHeaderField: "x_jwt_id")
        let cleanCampus = campusIds.trimmingCharacters(in: CharacterSet(charactersIn: ", \t\r\n"))
        request.setValue(cleanCampus.isEmpty ? "2" : cleanCampus, forHTTPHeaderField: "__campus_ids")
        request.setValue("EMP", forHTTPHeaderField: "x_jwt_type")
        request.setValue("application/json;charset=UTF-8", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
        request.setValue("https://espro.christuniversity.in", forHTTPHeaderField: "Origin")
        request.setValue("https://espro.christuniversity.in/ERP/", forHTTPHeaderField: "Referer")
    }

    private static func isRetryableTransportError(_ error: Error) -> Bool {
        guard let urlError = error as? URLError else { return false }
        return urlError.code == .timedOut
            || urlError.code == .networkConnectionLost
            || urlError.code == .cannotConnectToHost
            || urlError.code == .cannotFindHost
    }

    private static func performRequest(
        _ request: URLRequest,
        using session: URLSession,
        retryDelaysNanoseconds: [UInt64]
    ) async throws -> (Data, HTTPURLResponse) {
        let totalAttempts = 1 + retryDelaysNanoseconds.count
        for attempt in 0..<totalAttempts {
            do {
                let (data, response) = try await session.data(for: request)
                guard let http = response as? HTTPURLResponse else {
                    throw ESProError.unexpectedResponse("Invalid HTTP response from ESPro.")
                }
                if transientStatusCodes.contains(http.statusCode) && attempt < retryDelaysNanoseconds.count {
                    try? await Task.sleep(nanoseconds: retryDelaysNanoseconds[attempt])
                    continue
                }
                return (data, http)
            } catch let error as ESProError {
                throw error
            } catch {
                if isRetryableTransportError(error) && attempt < retryDelaysNanoseconds.count {
                    try? await Task.sleep(nanoseconds: retryDelaysNanoseconds[attempt])
                    continue
                }
                throw ESProError.networkFailure(error.localizedDescription)
            }
        }
        throw ESProError.networkFailure("Exhausted retries contacting ESPro.")
    }
}
