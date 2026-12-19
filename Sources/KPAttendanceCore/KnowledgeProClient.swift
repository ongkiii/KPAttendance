import Foundation
import os

public enum KnowledgeProError: Error, LocalizedError, Equatable {
    case invalidCredentials(String)
    case accountLocked(String)
    case cooldownActive
    case alreadyLoggedInElsewhere
    case surveyDialogRequired
    case networkFailure(String)
    case unexpectedResponse(String)
    case parseError(AttendanceParseError)

    public var errorDescription: String? {
        switch self {
        case .invalidCredentials(let message):
            return message
        case .accountLocked(let message):
            return message
        case .cooldownActive:
            return "Portal login cooldown is active. Please wait a moment before signing in again."
        case .alreadyLoggedInElsewhere:
            return "KnowledgePro reports another active session. Log out of other tabs/browsers or wait for the session to expire."
        case .surveyDialogRequired:
            return "KnowledgePro requires completing a mandatory portal dialog in a web browser before continuing."
        case .networkFailure(let detail):
            return "Network error: \(detail)"
        case .unexpectedResponse(let detail):
            return "Unexpected portal response: \(detail)"
        case .parseError(let parseError):
            return parseError.localizedDescription
        }
    }

    /// True if retrying automatically with the same credentials is unsafe (e.g., wrong password / lockout).
    public var isAuthBlocker: Bool {
        switch self {
        case .invalidCredentials, .accountLocked, .cooldownActive, .alreadyLoggedInElsewhere, .surveyDialogRequired:
            return true
        case .networkFailure, .unexpectedResponse, .parseError:
            return false
        }
    }

    /// True for transient transport/timeout errors that are safe to retry automatically with backoff.
    public var isRetryableNetworkError: Bool {
        switch self {
        case .networkFailure, .unexpectedResponse:
            return true
        case .parseError(let parseError):
            return parseError == .invalidHTML
        case .invalidCredentials, .accountLocked, .cooldownActive, .alreadyLoggedInElsewhere, .surveyDialogRequired:
            return false
        }
    }
}

/// Actor managing authenticated HTTP sessions with Christ University's KnowledgePro portal.
public actor KnowledgeProClient {
    public static let baseURL = URL(string: "https://kp.christuniversity.in/KnowledgePro/")!

    private static let monthNames = [
        "JANUARY", "FEBRUARY", "MARCH", "APRIL", "MAY", "JUNE",
        "JULY", "AUGUST", "SEPTEMBER", "OCTOBER", "NOVEMBER", "DECEMBER"
    ]

    private let session: URLSession
    private var isAuthenticated = false
    private var hasPrimedAttendanceSession = false
    private let activeSessionLock = OSAllocatedUnfairLock(initialState: false)

    public init(configuration: URLSessionConfiguration? = nil) {
        let config = configuration ?? URLSessionConfiguration.ephemeral
        config.httpCookieAcceptPolicy = .always
        config.httpShouldSetCookies = true
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = 35
        config.timeoutIntervalForResource = 65
        self.session = URLSession(configuration: config)
    }

    public func clearSession() {
        isAuthenticated = false
        hasPrimedAttendanceSession = false
        activeSessionLock.withLock { $0 = false }
        session.configuration.httpCookieStorage?.cookies?.forEach {
            session.configuration.httpCookieStorage?.deleteCookie($0)
        }
    }

    /// Explicitly logs out on the KnowledgePro server so another browser/device isn't blocked
    /// by KnowledgePro's single-active-session policy.
    public func logoutFromServer() async {
        defer { clearSession() }
        guard isAuthenticated else { return }
        let logoutURL = URL(string: "LogoutAction.do?method=logout", relativeTo: Self.baseURL)!
        _ = try? await performGET(url: logoutURL)
    }

    /// Bounded synchronous server logout used during app termination so AppKit never blocks
    /// on `.terminateLater` while closing a MenuBarExtra popover.
    public nonisolated func logoutSynchronouslyOnQuit(timeoutSeconds: TimeInterval = 0.8) {
        let shouldLogout = activeSessionLock.withLock { state -> Bool in
            let current = state
            state = false
            return current
        }
        guard shouldLogout else { return }

        let logoutURL = URL(string: "LogoutAction.do?method=logout", relativeTo: Self.baseURL)!
        var request = URLRequest(url: logoutURL)
        request.httpMethod = "GET"
        request.timeoutInterval = timeoutSeconds
        request.setValue(
            "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Safari/605.1.15",
            forHTTPHeaderField: "User-Agent"
        )

        let semaphore = DispatchSemaphore(value: 0)
        let task = session.dataTask(with: request) { _, _, _ in
            semaphore.signal()
        }
        task.resume()
        _ = semaphore.wait(timeout: .now() + timeoutSeconds)
        task.cancel()
        session.configuration.httpCookieStorage?.cookies?.forEach {
            session.configuration.httpCookieStorage?.deleteCookie($0)
        }
    }

    /// Executes KnowledgePro's 3-step login sequence observed in `loginPageNew.js`.
    public func login(credentials: PortalCredentials) async throws {
        clearSession()

        // Step 1: Prime JSESSIONID cookie by requesting the login page.
        let loginEntryURL = URL(string: "LoginAction.do?method=loginAction", relativeTo: Self.baseURL)!
        _ = try await performGET(url: loginEntryURL)

        // Step 2: AJAX credential validation.
        let ajaxLoginURL = URL(string: "LoginAction.do?method=ajaxCallForlogin", relativeTo: Self.baseURL)!
        let ajaxReply = try await performFormPOST(
            url: ajaxLoginURL,
            fields: [
                ("userName", credentials.username),
                ("password", credentials.password)
            ],
            isAjax: true
        ).trimmingCharacters(in: .whitespacesAndNewlines)

        try validateAjaxLoginReply(ajaxReply)

        // Step 3: Check optional data-collection prompt just as the web UI does.
        let dataCheckURL = URL(string: "LoginAction.do?method=checkDataCollectionOpen", relativeTo: Self.baseURL)!
        let dataCheckReply = try await performFormPOST(
            url: dataCheckURL,
            fields: [("userName", credentials.username)],
            isAjax: true
        )
        if let jsonData = dataCheckReply.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any],
           let key = obj["dataCollectionMapKey"] as? String,
           !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           key.lowercased() != "null" {
            // Only flag if non-empty; portal usually leaves it null/empty.
            // Note: we can still check if homePage works, so don't prematurely fail unless attendance fails.
        }

        // Step 4: Finalize home page session state.
        let homeURL = URL(string: "LoginAction.do?method=loginAction&homePage=yes", relativeTo: Self.baseURL)!
        let homeHTML = try await performGET(url: homeURL)
        if AttendanceHTMLParser.isLoginPage(html: homeHTML) {
            throw KnowledgeProError.unexpectedResponse("Portal redirected back to login after sign-in.")
        }

        isAuthenticated = true
        activeSessionLock.withLock { $0 = true }
    }

    /// Fetches the requested month (and current month if different) inside one session,
    /// optionally logging out immediately afterwards to respect single-session limits.
    public func fetchSyncBundle(
        selectedYear: Int,
        selectedMonthIndex: Int,
        credentials: PortalCredentials,
        releaseSessionAfterSync: Bool
    ) async throws -> (selected: AttendanceSnapshot, current: AttendanceSnapshot) {
        let cal = Calendar.ist
        let now = Date()
        let currentYear = cal.component(.year, from: now)
        let currentMonth = cal.component(.month, from: now)
        let isViewingCurrent = (selectedYear == currentYear && selectedMonthIndex == currentMonth)

        let selectedSnapshot: AttendanceSnapshot
        let currentSnapshot: AttendanceSnapshot

        do {
            // Always fetch current month first so KnowledgePro's Struts HttpSession initializes
            // the employee attendance context needed by getPreviousMonthsAttnDetails.
            currentSnapshot = try await fetchCurrentMonth(credentials: credentials)
            if isViewingCurrent {
                selectedSnapshot = currentSnapshot
            } else {
                selectedSnapshot = try await fetchMonth(
                    year: selectedYear,
                    monthIndex: selectedMonthIndex,
                    credentials: credentials
                )
            }
        } catch {
            if releaseSessionAfterSync {
                await logoutFromServer()
            }
            throw error
        }

        if releaseSessionAfterSync {
            await logoutFromServer()
        }

        return (selectedSnapshot, currentSnapshot)
    }

    /// Fetches the current month's live attendance page.
    public func fetchCurrentMonth(credentials: PortalCredentials) async throws -> AttendanceSnapshot {
        let now = Date()
        let cal = Calendar.ist
        let year = cal.component(.year, from: now)
        let monthIndex = cal.component(.month, from: now)

        return try await withAutoRelogin(credentials: credentials) {
            let url = URL(
                string: "empViewMyAttendance.do?method=viewMyAttendance&viewEmpAttendance=false&menuName=View%20My%20Attendance&menuId=502&flag=false&otpRequired=null&otpInstance=null",
                relativeTo: Self.baseURL
            )!
            let html = try await self.performGET(url: url)
            let snapshot = try AttendanceHTMLParser.parseAttendancePage(
                html: html,
                year: year,
                monthIndex: monthIndex,
                referenceNow: Date()
            )
            self.setAttendanceSessionPrimed()

            if AttendanceHTMLParser.needsWorkDiaryOutTimeBackfill(snapshot: snapshot, referenceNow: Date()) {
                do {
                    let wdURL = URL(
                        string: "employeeWorkDiary.do?method=initEmployeeWorkDiary&menuName=Work%20Diary&menuId=782&flag=false&otpRequired=null&otpInstance=null",
                        relativeTo: Self.baseURL
                    )!
                    let wdHTML = try await self.performGET(url: wdURL)
                    let diaryEntries = try AttendanceHTMLParser.parseWorkDiaryPunchTimes(html: wdHTML)
                    return AttendanceHTMLParser.mergeWorkDiaryPunchTimes(
                        snapshot: snapshot,
                        diaryTimesByDate: diaryEntries
                    )
                } catch AttendanceParseError.sessionExpired {
                    throw AttendanceParseError.sessionExpired
                } catch {
                    return snapshot
                }
            }
            return snapshot
        }
    }

    private func setAttendanceSessionPrimed() {
        hasPrimedAttendanceSession = true
    }

    /// Fetches any historical month (`monthIndex` in 1...12) via the Previous Months flow.
    public func fetchMonth(
        year: Int,
        monthIndex: Int,
        credentials: PortalCredentials
    ) async throws -> AttendanceSnapshot {
        guard (1...12).contains(monthIndex) else {
            throw KnowledgeProError.unexpectedResponse("Invalid month index: \(monthIndex)")
        }
        if !hasPrimedAttendanceSession {
            _ = try await fetchCurrentMonth(credentials: credentials)
        }
        let monthName = Self.monthNames[monthIndex - 1]

        return try await withAutoRelogin(credentials: credentials) {
            let initURL = URL(
                string: "empViewMyAttendance.do?method=getPreviousMonthsAttnDetails",
                relativeTo: Self.baseURL
            )!
            let initHTML = try await self.performGET(url: initURL)
            if AttendanceHTMLParser.isLoginPage(html: initHTML) {
                throw AttendanceParseError.sessionExpired
            }

            let hidden = AttendanceHTMLParser.extractHiddenInputs(html: initHTML)
            let formName = hidden["formName"] ?? "viewMyAttendanceForm"
            let tempyear = hidden["tempyear"] ?? ""

            let postURL = URL(string: "empViewMyAttendance.do", relativeTo: Self.baseURL)!
            let resultHTML = try await self.performFormPOST(
                url: postURL,
                fields: [
                    ("formName", formName),
                    ("method", "viewPreviousMonthAttendance"),
                    ("tempyear", tempyear),
                    ("year", String(year)),
                    ("months", monthName)
                ]
            )
            return try AttendanceHTMLParser.parseAttendancePage(
                html: resultHTML,
                year: year,
                monthIndex: monthIndex,
                referenceNow: Date()
            )
        }
    }

    // MARK: - Helpers

    private func withAutoRelogin<T>(
        credentials: PortalCredentials,
        operation: () async throws -> T
    ) async throws -> T {
        if !isAuthenticated {
            try await login(credentials: credentials)
        }
        do {
            return try await operation()
        } catch AttendanceParseError.sessionExpired {
            // Single transparent re-login when an authenticated session expires.
            try await login(credentials: credentials)
            do {
                return try await operation()
            } catch let parseErr as AttendanceParseError {
                throw KnowledgeProError.parseError(parseErr)
            }
        } catch let parseErr as AttendanceParseError {
            throw KnowledgeProError.parseError(parseErr)
        }
    }

    private func validateAjaxLoginReply(_ reply: String) throws {
        switch reply {
        case "true":
            throw KnowledgeProError.cooldownActive
        case "notAllowMultiple":
            throw KnowledgeProError.alreadyLoggedInElsewhere
        case "please Enter Valid", "attempt1":
            throw KnowledgeProError.invalidCredentials("Invalid username or password.")
        case "attempt2":
            throw KnowledgeProError.invalidCredentials("Invalid password (2 attempts left).")
        case "attempt3":
            throw KnowledgeProError.invalidCredentials("Invalid password (1 attempt left).")
        case "attempt4":
            throw KnowledgeProError.invalidCredentials("Invalid password (last attempt before lock).")
        case "userLocked", "userLocked1":
            throw KnowledgeProError.accountLocked("Your KnowledgePro account is locked. Please reset or unlock it on the portal.")
        default:
            break
        }
    }

    private func performGET(url: URL) async throws -> String {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue(
            "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Safari/605.1.15",
            forHTTPHeaderField: "User-Agent"
        )
        return try await executeStringRequest(request)
    }

    private func performFormPOST(url: URL, fields: [(String, String)], isAjax: Bool = false) async throws -> String {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded; charset=UTF-8", forHTTPHeaderField: "Content-Type")
        request.setValue(
            "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Safari/605.1.15",
            forHTTPHeaderField: "User-Agent"
        )
        if isAjax {
            request.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")
        }

        let body = Self.encodeFormURLEncoded(fields)
        request.httpBody = Data(body.utf8)

        return try await executeStringRequest(request)
    }

    /// Strict `application/x-www-form-urlencoded` encoding so `+`, `@`, `&`, and `=` are safely escaped.
    public static func encodeFormURLEncoded(_ fields: [(String, String)]) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._*")

        func escape(_ string: String) -> String {
            string.unicodeScalars.map { scalar in
                if scalar == " " {
                    return "+"
                }
                if allowed.contains(scalar) {
                    return String(scalar)
                }
                let bytes = String(scalar).utf8
                return bytes.map { String(format: "%%%02X", $0) }.joined()
            }.joined()
        }

        return fields
            .map { "\(escape($0.0))=\(escape($0.1))" }
            .joined(separator: "&")
    }

    private func executeStringRequest(_ request: URLRequest) async throws -> String {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw KnowledgeProError.networkFailure(error.localizedDescription)
        }

        if let http = response as? HTTPURLResponse, !(200..<400).contains(http.statusCode) {
            throw KnowledgeProError.networkFailure("HTTP \(http.statusCode)")
        }

        if let utf8 = String(data: data, encoding: .utf8) {
            return utf8
        }
        if let latin1 = String(data: data, encoding: .isoLatin1) {
            return latin1
        }
        throw KnowledgeProError.unexpectedResponse("Unable to decode response text.")
    }
}
