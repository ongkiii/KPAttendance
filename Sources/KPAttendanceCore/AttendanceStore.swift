import Foundation
import Observation
import Network

public enum MenuBarDisplayMode: String, CaseIterable, Codable, Identifiable, Sendable {
    case elapsedAndRemaining = "elapsedAndRemaining"
    case elapsedOnly = "elapsedOnly"
    case compact = "compact"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .elapsedAndRemaining: return "Elapsed & Remaining"
        case .elapsedOnly: return "Elapsed Only"
        case .compact: return "Compact (HH:MM)"
        }
    }
}

@MainActor
@Observable
public final class AttendanceStore {
    // MARK: - Observable State
    public private(set) var snapshot: AttendanceSnapshot?
    public private(set) var currentMonthSnapshot: AttendanceSnapshot?
    public private(set) var now: Date = Date()
    public private(set) var isLoading: Bool = false
    public private(set) var errorMessage: String?
    public private(set) var hasSavedCredentials: Bool = false
    public private(set) var savedUsername: String = ""

    public var selectedYear: Int
    public var selectedMonthIndex: Int

    public var policy: SchedulePolicy {
        didSet {
            persistSettings()
            publishWidgetSnapshot()
        }
    }
    public var autoRefreshMinutes: Int {
        didSet {
            persistSettings()
            restartAutoRefreshLoop()
        }
    }
    public var notificationsEnabled: Bool {
        didSet {
            persistSettings()
            if notificationsEnabled {
                Task { await notificationManager.requestAuthorizationIfNeeded() }
            }
        }
    }
    public var menuBarMode: MenuBarDisplayMode {
        didSet { persistSettings() }
    }
    public var releaseSessionAfterSync: Bool {
        didSet { persistSettings() }
    }
    public var esproFallbackEnabled: Bool {
        didSet { persistSettings() }
    }
    public private(set) var isSingleSessionConflict: Bool = false
    public private(set) var hasESProBackupSession: Bool = false
    public private(set) var esproUsername: String = ""
    public private(set) var isUsingFallbackData: Bool = false
    public private(set) var fallbackStatusMessage: String?
    public private(set) var esproNeedsReauthentication: Bool = false
    public private(set) var dayModeOverrides: [String: DayScheduleMode] = [:]
    public private(set) var nextRetryAt: Date?
    public private(set) var autoRetryAttempt: Int = 0

    public var retryCountdownSeconds: Int? {
        guard let nextRetryAt else { return nil }
        return max(0, Int(ceil(nextRetryAt.timeIntervalSince(now))))
    }

    // MARK: - Dependencies
    @ObservationIgnored public let client = KnowledgeProClient()
    @ObservationIgnored public let esproClient = ESProClient()
    @ObservationIgnored private let keychain = KeychainStore()
    @ObservationIgnored private let cache = AttendanceCache()
    @ObservationIgnored private let notificationManager = NotificationManager()
    @ObservationIgnored private let defaults = UserDefaults.standard

    @ObservationIgnored private var tickTask: Task<Void, Never>?
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var retryTask: Task<Void, Never>?
    @ObservationIgnored private var pathMonitor: NWPathMonitor?
    @ObservationIgnored private var wasNetworkAvailable: Bool?
    @ObservationIgnored private var authBlocked = false

    private static let retryDelaysSeconds = [5, 15, 30, 60]

    private enum Keys {
        static let weekdayTarget = "kp.policy.weekdayTargetSeconds"
        static let saturdayTarget = "kp.policy.saturdayTargetSeconds"
        static let halfDayTarget = "kp.policy.halfDayTargetSeconds"
        static let enforceMorningFloor = "kp.policy.enforceMorningStartFloor"
        static let winterTimings = "kp.policy.winterTimingsEnabled"
        static let morningStartMinutes = "kp.policy.morningStartMinutes"
        static let morningCutoffMinutes = "kp.policy.morningCutoffMinutes"
        static let afternoonStartMinutes = "kp.policy.afternoonStartMinutes"
        static let dayModeOverrides = "kp.policy.dayModeOverrides"
        static let refreshMinutes = "kp.settings.autoRefreshMinutes"
        static let notifications = "kp.settings.notificationsEnabled"
        static let menuBarMode = "kp.settings.menuBarMode"
        static let releaseAfterSync = "kp.settings.releaseSessionAfterSync"
        static let esproFallbackEnabled = "kp.settings.esproFallbackEnabled"
    }

    public init() {
        let cal = Calendar.ist
        let initialNow = Date()
        self.selectedYear = cal.component(.year, from: initialNow)
        self.selectedMonthIndex = cal.component(.month, from: initialNow)

        let weekdaySec = defaults.object(forKey: Keys.weekdayTarget) as? TimeInterval ?? (7 * 3600)
        let saturdaySec = defaults.object(forKey: Keys.saturdayTarget) as? TimeInterval ?? (4 * 3600)
        let halfDaySec = defaults.object(forKey: Keys.halfDayTarget) as? TimeInterval ?? (4 * 3600)
        let enforceFloor = defaults.object(forKey: Keys.enforceMorningFloor) as? Bool ?? true
        let winterEnabled = defaults.object(forKey: Keys.winterTimings) as? Bool ?? false
        let morningStartMin = defaults.object(forKey: Keys.morningStartMinutes) as? Int ?? (7 * 60 + 45)
        let rawCutoffMin = defaults.object(forKey: Keys.morningCutoffMinutes) as? Int ?? (9 * 60 + 15)
        let morningCutoffMin = max(morningStartMin, rawCutoffMin)
        let afternoonStartMin = defaults.object(forKey: Keys.afternoonStartMinutes) as? Int ?? (12 * 60 + 15)
        self.policy = SchedulePolicy(
            weekdayTargetSeconds: weekdaySec,
            saturdayTargetSeconds: saturdaySec,
            halfDayTargetSeconds: halfDaySec,
            enforceMorningStartFloor: enforceFloor,
            winterTimingsEnabled: winterEnabled,
            morningStartMinutesFromMidnight: morningStartMin,
            morningCutoffMinutesFromMidnight: morningCutoffMin,
            afternoonStartMinutesFromMidnight: afternoonStartMin
        )

        if let data = defaults.data(forKey: Keys.dayModeOverrides),
           let decoded = try? JSONDecoder().decode([String: DayScheduleMode].self, from: data) {
            self.dayModeOverrides = decoded
        }

        let storedRefresh = defaults.object(forKey: Keys.refreshMinutes) as? Int ?? 10
        self.autoRefreshMinutes = storedRefresh
        self.notificationsEnabled = defaults.object(forKey: Keys.notifications) as? Bool ?? true
        self.releaseSessionAfterSync = defaults.object(forKey: Keys.releaseAfterSync) as? Bool ?? true
        self.esproFallbackEnabled = defaults.object(forKey: Keys.esproFallbackEnabled) as? Bool ?? true

        if let rawMode = defaults.string(forKey: Keys.menuBarMode),
           let mode = MenuBarDisplayMode(rawValue: rawMode) {
            self.menuBarMode = mode
        } else {
            self.menuBarMode = .elapsedAndRemaining
        }

        bootstrap()
    }

    // MARK: - Computed Helpers

    public var isViewingCurrentMonth: Bool {
        let cal = Calendar.ist
        return selectedYear == cal.component(.year, from: now)
            && selectedMonthIndex == cal.component(.month, from: now)
    }

    public var todayRecord: AttendanceDay? {
        let cal = Calendar.ist
        let source = currentMonthSnapshot ?? snapshot
        return source?.days.first { cal.isDate($0.date, inSameDayAs: now) }
    }

    public var activeDays: [AttendanceDay] {
        snapshot?.days ?? []
    }

    public func mode(for day: AttendanceDay) -> DayScheduleMode {
        policy.resolvedMode(dayModeOverrides[day.dateString], on: day.date)
    }

    public func setMode(_ mode: DayScheduleMode, for day: AttendanceDay) {
        let resolved = policy.resolvedMode(mode, on: day.date)
        if resolved == .standard {
            dayModeOverrides.removeValue(forKey: day.dateString)
        } else {
            dayModeOverrides[day.dateString] = resolved
        }
        if let encoded = try? JSONEncoder().encode(dayModeOverrides) {
            defaults.set(encoded, forKey: Keys.dayModeOverrides)
        }
        notificationManager.resetNotifiedIfTargetNotMet(for: day, policy: policy, mode: resolved, now: now)
        publishWidgetSnapshot()
    }

    public var stats: MonthStats {
        MonthStats.compute(
            from: activeDays,
            policy: policy,
            modeLookup: { [dayModeOverrides, policy] day in
                policy.resolvedMode(dayModeOverrides[day.dateString], on: day.date)
            },
            at: now
        )
    }

    public func setSaturdayFullDay(_ isFullDay: Bool, for dateString: String) {
        if let day = activeDays.first(where: { $0.dateString == dateString })
            ?? currentMonthSnapshot?.days.first(where: { $0.dateString == dateString }) {
            setMode(isFullDay ? .fullDay : .standard, for: day)
            return
        }
        if isFullDay {
            dayModeOverrides[dateString] = .fullDay
        } else if dayModeOverrides[dateString] == .fullDay {
            dayModeOverrides.removeValue(forKey: dateString)
        }
        if let encoded = try? JSONEncoder().encode(dayModeOverrides) {
            defaults.set(encoded, forKey: Keys.dayModeOverrides)
        }
        publishWidgetSnapshot()
    }

    public var menuBarLabelText: String {
        guard hasSavedCredentials else { return "Sign In" }
        guard let today = todayRecord else {
            return isLoading ? "Syncing…" : "KP"
        }

        switch today.status {
        case .sunday:
            return "Sunday"
        case .holiday:
            return "Holiday"
        case .absent:
            return "Absent"
        case .inProgress, .present, .partial, .other:
            let todayMode = mode(for: today)
            let worked = today.workedDuration(at: now, policy: policy, mode: todayMode)
            let target = policy.targetSeconds(for: today.date, mode: todayMode)
            let remaining = target - worked

            switch menuBarMode {
            case .compact:
                return TimeFormatting.hmColon(worked)
            case .elapsedOnly:
                return TimeFormatting.hms(worked)
            case .elapsedAndRemaining:
                if today.status == .present && today.outDate != nil {
                    return TimeFormatting.hmColon(worked)
                }
                if target <= 0 {
                    return TimeFormatting.hmColon(worked)
                }
                if remaining > 0 {
                    return "\(TimeFormatting.hmColon(worked)) · -\(TimeFormatting.hoursMinutes(remaining))"
                } else {
                    return "\(TimeFormatting.hmColon(worked)) ✓"
                }
            }
        }
    }

    public var menuBarIconName: String {
        if errorMessage != nil && todayRecord == nil {
            return "exclamationmark.triangle"
        }
        guard let today = todayRecord else {
            return "clock"
        }
        let todayMode = mode(for: today)
        switch today.status {
        case .sunday, .holiday:
            return "moon.stars"
        case .absent:
            return "person.crop.circle.badge.xmark"
        case .present:
            return today.meetsTarget(policy: policy, mode: todayMode, at: now) ? "checkmark.circle.fill" : "clock.badge.exclamationmark"
        case .inProgress:
            return today.meetsTarget(policy: policy, mode: todayMode, at: now) ? "checkmark.circle.fill" : "clock.fill"
        case .partial, .other:
            return "clock"
        }
    }

    // MARK: - Lifecycle

    private func bootstrap() {
        startTickLoop()
        startNetworkMonitor()

        if let creds = try? keychain.load() {
            hasSavedCredentials = true
            savedUsername = creds.username
        }

        if let esproSession = try? keychain.loadESProSession() {
            hasESProBackupSession = true
            esproUsername = esproSession.loginId.isEmpty ? esproSession.userName : esproSession.loginId
        }

        let cal = Calendar.ist
        let currentYear = cal.component(.year, from: now)
        let currentMonth = cal.component(.month, from: now)
        if let cachedCurrent = cache.load(year: currentYear, monthIndex: currentMonth) {
            currentMonthSnapshot = cachedCurrent
            snapshot = cachedCurrent
            isUsingFallbackData = (cachedCurrent.source == .esproFallback)
        }
        publishWidgetSnapshot()

        if hasSavedCredentials {
            if notificationsEnabled {
                Task { await notificationManager.requestAuthorizationIfNeeded() }
            }
            restartAutoRefreshLoop()
            Task { await refreshAll() }
        }
    }

    public func signIn(username: String, password: String) async -> Bool {
        let trimmedUser = username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedUser.isEmpty, !password.isEmpty else {
            errorMessage = "Please enter both your KnowledgePro username and password."
            return false
        }

        isLoading = true
        errorMessage = nil
        isSingleSessionConflict = false
        authBlocked = false

        let creds = PortalCredentials(username: trimmedUser, password: password)
        do {
            let bundle = try await client.fetchSyncBundle(
                selectedYear: selectedYear,
                selectedMonthIndex: selectedMonthIndex,
                credentials: creds,
                releaseSessionAfterSync: releaseSessionAfterSync
            )
            try keychain.save(creds)
            hasSavedCredentials = true
            savedUsername = trimmedUser
            snapshot = bundle.selected
            currentMonthSnapshot = bundle.current
            try? cache.save(bundle.selected)
            try? cache.save(bundle.current)
            isUsingFallbackData = false
            fallbackStatusMessage = nil
            publishWidgetSnapshot()

            if notificationsEnabled {
                await notificationManager.requestAuthorizationIfNeeded()
            }

            restartAutoRefreshLoop()
            isLoading = false
            return true
        } catch let kpError as KnowledgeProError {
            authBlocked = kpError.isAuthBlocker
            isSingleSessionConflict = (kpError == .alreadyLoggedInElsewhere)
            errorMessage = kpError.localizedDescription
            isLoading = false
            return false
        } catch {
            errorMessage = error.localizedDescription
            isLoading = false
            return false
        }
    }

    public func signOut() async {
        refreshTask?.cancel()
        refreshTask = nil
        retryTask?.cancel()
        retryTask = nil
        nextRetryAt = nil
        autoRetryAttempt = 0
        authBlocked = false
        isSingleSessionConflict = false
        await client.logoutFromServer()
        try? keychain.clear()
        try? keychain.clearESProSession()
        cache.clearAll()
        SharedWidgetStorage.clear()
        hasSavedCredentials = false
        savedUsername = ""
        hasESProBackupSession = false
        esproUsername = ""
        esproNeedsReauthentication = false
        isUsingFallbackData = false
        fallbackStatusMessage = nil
        snapshot = nil
        currentMonthSnapshot = nil
        errorMessage = nil
    }

    public func saveESProSession(_ session: ESProSession) async {
        try? keychain.saveESProSession(session)
        hasESProBackupSession = true
        esproUsername = session.loginId.isEmpty ? session.userName : session.loginId
        esproNeedsReauthentication = false
        if isUsingFallbackData || errorMessage != nil || snapshot == nil {
            await refreshAll()
        }
    }

    public func clearESProSession() {
        try? keychain.clearESProSession()
        hasESProBackupSession = false
        esproUsername = ""
        esproNeedsReauthentication = false
        if isUsingFallbackData {
            fallbackStatusMessage = nil
        }
    }

    public func endPortalSession() async {
        await client.logoutFromServer()
    }

    public func prepareForQuit() async {
        refreshTask?.cancel()
        await client.logoutFromServer()
    }

    public func prepareForQuitSynchronously() {
        refreshTask?.cancel()
        refreshTask = nil
        retryTask?.cancel()
        retryTask = nil
        tickTask?.cancel()
        tickTask = nil
        pathMonitor?.cancel()
        pathMonitor = nil
        client.logoutSynchronouslyOnQuit()
    }

    public func refreshAll() async {
        guard let creds = try? keychain.load() else {
            hasSavedCredentials = false
            return
        }
        guard !isLoading else { return }

        retryTask?.cancel()
        retryTask = nil
        nextRetryAt = nil
        isLoading = true
        errorMessage = nil
        isSingleSessionConflict = false
        authBlocked = false

        await syncBundle(year: selectedYear, monthIndex: selectedMonthIndex, credentials: creds)
        isLoading = false
    }

    public func selectMonth(year: Int, monthIndex: Int) async {
        selectedYear = year
        selectedMonthIndex = monthIndex

        if let cached = cache.load(year: year, monthIndex: monthIndex) {
            snapshot = cached
        }

        guard let creds = try? keychain.load() else { return }
        retryTask?.cancel()
        retryTask = nil
        nextRetryAt = nil
        isLoading = true
        errorMessage = nil
        isSingleSessionConflict = false
        await syncBundle(year: year, monthIndex: monthIndex, credentials: creds)
        isLoading = false
    }

    public func stepMonth(by delta: Int) async {
        var comps = DateComponents()
        comps.year = selectedYear
        comps.month = selectedMonthIndex
        comps.day = 1
        let cal = Calendar.ist
        guard let current = cal.date(from: comps),
              let next = cal.date(byAdding: .month, value: delta, to: current) else {
            return
        }
        let nextYear = cal.component(.year, from: next)
        let nextMonth = cal.component(.month, from: next)
        await selectMonth(year: nextYear, monthIndex: nextMonth)
    }

    public func exportSelectedMonthCSV() -> String {
        var lines = ["Date,Day,In Time,Out Time,Total Hours,Target Hours,Status"]
        let dayFormatter = DateFormatter()
        dayFormatter.locale = Locale(identifier: "en_US_POSIX")
        dayFormatter.timeZone = .ist
        dayFormatter.dateFormat = "EEE"

        for day in activeDays {
            let weekday = dayFormatter.string(from: day.date)
            let dayMode = mode(for: day)
            let target = policy.targetSeconds(for: day.date, mode: dayMode)
            let workedStr = day.inDate != nil ? TimeFormatting.hms(day.workedDuration(at: now, policy: policy, mode: dayMode)) : ""
            let targetStr = target > 0 ? TimeFormatting.hoursMinutes(target) : "0m"
            let fields = [
                day.dateString,
                weekday,
                day.inTimeText,
                day.outTimeText,
                workedStr,
                targetStr,
                day.status.label
            ].map { "\"\($0.replacingOccurrences(of: "\"", with: "\"\""))\"" }
            lines.append(fields.joined(separator: ","))
        }
        return lines.joined(separator: "\n")
    }

    // MARK: - Private Async Workers

    private func syncBundle(year: Int, monthIndex: Int, credentials: PortalCredentials) async {
        // 1. Always attempt KnowledgePro as primary source first.
        do {
            let bundle = try await client.fetchSyncBundle(
                selectedYear: year,
                selectedMonthIndex: monthIndex,
                credentials: credentials,
                releaseSessionAfterSync: releaseSessionAfterSync
            )
            snapshot = bundle.selected
            currentMonthSnapshot = bundle.current
            try? cache.save(bundle.selected)
            try? cache.save(bundle.current)
            isUsingFallbackData = false
            fallbackStatusMessage = nil
            isSingleSessionConflict = false
            authBlocked = false
            autoRetryAttempt = 0
            nextRetryAt = nil
            errorMessage = nil
            publishWidgetSnapshot()
            return
        } catch let kpError as KnowledgeProError {
            authBlocked = kpError.isAuthBlocker
            isSingleSessionConflict = (kpError == .alreadyLoggedInElsewhere)
            let kpRetryable = kpError.isRetryableNetworkError
            await handlePrimaryFailure(
                reason: kpError.localizedDescription,
                retryable: kpRetryable,
                year: year,
                monthIndex: monthIndex
            )
        } catch {
            authBlocked = false
            isSingleSessionConflict = false
            await handlePrimaryFailure(
                reason: error.localizedDescription,
                retryable: true,
                year: year,
                monthIndex: monthIndex
            )
        }
    }

    private func handlePrimaryFailure(
        reason kpReason: String,
        retryable kpRetryable: Bool,
        year: Int,
        monthIndex: Int
    ) async {
        // 2. Only when KnowledgePro fails, consult secondary ESPro backup if connected & enabled.
        if esproFallbackEnabled, let esproSession = try? keychain.loadESProSession() {
            do {
                let fallbackProfile = currentMonthSnapshot?.profile ?? snapshot?.profile
                let esproBundle = try await esproClient.fetchSyncBundle(
                    selectedYear: year,
                    selectedMonthIndex: monthIndex,
                    session: esproSession,
                    fallbackProfile: fallbackProfile
                )
                if esproBundle.updatedSession != esproSession {
                    try? keychain.saveESProSession(esproBundle.updatedSession)
                    esproUsername = esproBundle.updatedSession.loginId.isEmpty
                        ? esproBundle.updatedSession.userName
                        : esproBundle.updatedSession.loginId
                }
                snapshot = esproBundle.selected
                currentMonthSnapshot = esproBundle.current
                try? cache.save(esproBundle.selected)
                try? cache.save(esproBundle.current)
                isUsingFallbackData = true
                esproNeedsReauthentication = false
                fallbackStatusMessage = "Showing ESPro backup (\(kpReason)). KnowledgePro remains primary and will retake control when available."
                errorMessage = nil
                publishWidgetSnapshot()

                if kpRetryable {
                    scheduleAutoRetry()
                } else {
                    retryTask?.cancel()
                    nextRetryAt = nil
                    autoRetryAttempt = 0
                }
                return
            } catch let esproErr as ESProError {
                if esproErr == .sessionExpired {
                    esproNeedsReauthentication = true
                }
                isUsingFallbackData = (snapshot?.source == .esproFallback)
                errorMessage = "\(kpReason) (ESPro backup unavailable: \(esproErr.localizedDescription))"
            } catch {
                isUsingFallbackData = (snapshot?.source == .esproFallback)
                errorMessage = "\(kpReason) (ESPro backup unavailable: \(error.localizedDescription))"
            }
        } else {
            isUsingFallbackData = (snapshot?.source == .esproFallback)
            errorMessage = kpReason
        }

        if kpRetryable {
            scheduleAutoRetry()
        } else {
            retryTask?.cancel()
            nextRetryAt = nil
            autoRetryAttempt = 0
        }
    }

    private func scheduleAutoRetry() {
        guard hasSavedCredentials, !authBlocked else { return }
        retryTask?.cancel()
        let index = min(autoRetryAttempt, Self.retryDelaysSeconds.count - 1)
        let delay = Self.retryDelaysSeconds[index]
        autoRetryAttempt += 1
        nextRetryAt = Date().addingTimeInterval(TimeInterval(delay))

        retryTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard let self, !Task.isCancelled, !self.authBlocked, self.hasSavedCredentials else { return }
            self.nextRetryAt = nil
            await self.refreshAll()
        }
    }

    private func startNetworkMonitor() {
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            let isSatisfied = (path.status == .satisfied)
            Task { @MainActor [weak self] in
                self?.handleNetworkStatusChange(isSatisfied: isSatisfied)
            }
        }
        monitor.start(queue: DispatchQueue(label: "com.angkit.KPAttendance.netmonitor"))
        pathMonitor = monitor
    }

    private func handleNetworkStatusChange(isSatisfied: Bool) {
        let previous = wasNetworkAvailable
        wasNetworkAvailable = isSatisfied
        if isSatisfied, previous == false, hasSavedCredentials, !authBlocked, nextRetryAt != nil || errorMessage != nil {
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(1))
                await self?.refreshAll()
            }
        }
    }

    private func startTickLoop() {
        tickTask?.cancel()
        tickTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self, !Task.isCancelled else { break }
                self.now = Date()
                if self.notificationsEnabled, let today = self.todayRecord {
                    self.notificationManager.notifyTargetReachedIfNeeded(
                        for: today,
                        policy: self.policy,
                        mode: self.mode(for: today),
                        now: self.now
                    )
                }
            }
        }
    }

    private func restartAutoRefreshLoop() {
        refreshTask?.cancel()
        refreshTask = nil
        guard hasSavedCredentials, autoRefreshMinutes > 0 else { return }

        let intervalSeconds = max(60, autoRefreshMinutes * 60)
        refreshTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(intervalSeconds))
                guard let self, !Task.isCancelled else { break }
                if !self.authBlocked {
                    await self.refreshAll()
                }
            }
        }
    }

    public func publishWidgetSnapshot(payPeriodEvaluation: PayPeriodEvaluation? = nil) {
        let profile = currentMonthSnapshot?.profile ?? snapshot?.profile
        if let today = todayRecord {
            let todayMode = mode(for: today)
            let target = policy.targetSeconds(for: today.date, mode: todayMode)
            let effStart = today.effectiveCountingStartDate(policy: policy, mode: todayMode)
            let targetOut = today.targetPunchOutDate(policy: policy, mode: todayMode)
            let isOff = (today.status == .sunday || today.status == .holiday)
            let completedDur: TimeInterval? = (today.status == .inProgress) ? nil : today.workedDuration(at: now, policy: policy, mode: todayMode)

            let shared = SharedPunchSnapshot(
                employeeName: profile?.employeeName ?? "",
                employeeId: profile?.employeeId ?? "",
                dateString: today.dateString,
                statusLabel: today.status.label,
                isActivePunch: today.status == .inProgress,
                isOffDay: isOff,
                isSaturday: policy.isSaturday(today.date),
                winterTimingsEnabled: policy.winterTimingsEnabled,
                inDate: today.inDate,
                effectiveStartDate: effStart,
                outDate: today.outDate,
                targetOutDate: targetOut,
                targetSeconds: target,
                completedDurationSeconds: completedDur,
                payPeriodCurrentPct: payPeriodEvaluation?.currentPercentage,
                payPeriodProjectedPct: payPeriodEvaluation?.projectedPercentage,
                payPeriodLeaveBudgetDays: payPeriodEvaluation?.remainingLeaveBudgetWeight,
                payPeriodTitle: payPeriodEvaluation?.period.displayTitle,
                dataSource: currentMonthSnapshot?.source ?? snapshot?.source,
                syncedAt: Date()
            )
            SharedWidgetStorage.save(shared)

            if notificationsEnabled {
                notificationManager.scheduleTargetNotificationIfNeeded(
                    for: today,
                    policy: policy,
                    mode: todayMode,
                    now: now
                )
            }
        } else if hasSavedCredentials || currentMonthSnapshot != nil || snapshot != nil {
            let fmt = DateFormatter()
            fmt.locale = Locale(identifier: "en_US_POSIX")
            fmt.timeZone = .ist
            fmt.dateFormat = "dd-MM-yyyy"
            let isSun = policy.isSunday(now)
            let shared = SharedPunchSnapshot(
                employeeName: profile?.employeeName ?? "",
                employeeId: profile?.employeeId ?? "",
                dateString: fmt.string(from: now),
                statusLabel: isSun ? "Sunday" : "No Punch Yet",
                isActivePunch: false,
                isOffDay: isSun,
                isSaturday: policy.isSaturday(now),
                winterTimingsEnabled: policy.winterTimingsEnabled,
                inDate: nil,
                effectiveStartDate: nil,
                outDate: nil,
                targetOutDate: nil,
                targetSeconds: policy.targetSeconds(for: now, mode: .standard),
                completedDurationSeconds: nil,
                payPeriodCurrentPct: payPeriodEvaluation?.currentPercentage,
                payPeriodProjectedPct: payPeriodEvaluation?.projectedPercentage,
                payPeriodLeaveBudgetDays: payPeriodEvaluation?.remainingLeaveBudgetWeight,
                payPeriodTitle: payPeriodEvaluation?.period.displayTitle,
                dataSource: currentMonthSnapshot?.source ?? snapshot?.source,
                syncedAt: Date()
            )
            SharedWidgetStorage.save(shared)
        }
    }

    private func persistSettings() {
        defaults.set(policy.weekdayTargetSeconds, forKey: Keys.weekdayTarget)
        defaults.set(policy.saturdayTargetSeconds, forKey: Keys.saturdayTarget)
        defaults.set(policy.halfDayTargetSeconds, forKey: Keys.halfDayTarget)
        defaults.set(policy.enforceMorningStartFloor, forKey: Keys.enforceMorningFloor)
        defaults.set(policy.winterTimingsEnabled, forKey: Keys.winterTimings)
        defaults.set(policy.morningStartMinutesFromMidnight, forKey: Keys.morningStartMinutes)
        defaults.set(policy.morningCutoffMinutesFromMidnight, forKey: Keys.morningCutoffMinutes)
        defaults.set(policy.afternoonStartMinutesFromMidnight, forKey: Keys.afternoonStartMinutes)
        defaults.set(autoRefreshMinutes, forKey: Keys.refreshMinutes)
        defaults.set(notificationsEnabled, forKey: Keys.notifications)
        defaults.set(menuBarMode.rawValue, forKey: Keys.menuBarMode)
        defaults.set(releaseSessionAfterSync, forKey: Keys.releaseAfterSync)
        defaults.set(esproFallbackEnabled, forKey: Keys.esproFallbackEnabled)
    }
}
