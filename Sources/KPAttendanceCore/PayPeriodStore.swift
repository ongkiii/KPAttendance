import Foundation
import Observation

/// Isolated state & persistence for the Pay Period attendance (85% target) tracker.
/// Does not mutate `AttendanceStore`'s selected calendar month or dashboard views.
@MainActor
@Observable
public final class PayPeriodStore {
    public var selectedPeriod: PayPeriodIdentifier
    public private(set) var recordsByDate: [String: AttendanceDay] = [:]
    public private(set) var holidays: [HolidayEntry] = []
    public private(set) var plannedOverrides: [String: PlannedDayOverride] = [:]
    public private(set) var thirdSatOverrides: [String: Bool] = [:]
    public private(set) var halfDayDates: Set<String> = []
    public private(set) var fullDaySaturdayDates: Set<String> = []
    public var targetPercentage: Double = 85.0 {
        didSet { persistConfig() }
    }
    public private(set) var cycleStartDay: Int = PayPeriodIdentifier.defaultCycleStartDay
    public private(set) var threeHalfDaysEqualOneFull: Bool = false

    public private(set) var isSyncing: Bool = false
    public private(set) var lastSyncedAt: Date?
    public private(set) var errorMessage: String?
    public private(set) var nextRetryAt: Date?
    public private(set) var isUsingFallbackData: Bool = false
    public private(set) var fallbackStatusMessage: String?
    public private(set) var esproNeedsReauthentication: Bool = false

    @ObservationIgnored private let defaults = UserDefaults.standard
    @ObservationIgnored private let cache = AttendanceCache()
    @ObservationIgnored private let keychain = KeychainStore()
    @ObservationIgnored private var retryTask: Task<Void, Never>?
    @ObservationIgnored private var retryAttempt: Int = 0
    private static let retryDelaysSeconds = [5, 15, 30, 60]

    private enum Keys {
        static let customAndEditedHolidays = "kp.payperiod.holidays.v1"
        static let plannedOverrides = "kp.payperiod.plannedOverrides.v1"
        static let thirdSatOverrides = "kp.payperiod.thirdSatOverrides.v1"
        static let halfDayDates = "kp.payperiod.halfDayDates.v1"
        static let dayModeOverrides = "kp.policy.dayModeOverrides"
        static let targetPct = "kp.payperiod.targetPct.v1"
        static let cycleStartDay = "kp.payperiod.cycleStartDay.v1"
        static let threeHalfDaysEqualOneFull = "kp.payperiod.threeHalfDaysEqualOneFull.v1"
    }

    public init() {
        self.selectedPeriod = PayPeriodIdentifier.current()
        loadPersistedState()
        self.selectedPeriod = PayPeriodIdentifier.current(cycleStartDay: cycleStartDay)
        loadCachedSnapshotsForPeriod()
    }

    // MARK: - Computed Evaluation

    public var evaluation: PayPeriodEvaluation {
        PayPeriodCalculator.evaluate(
            period: selectedPeriod,
            recordsByDate: recordsByDate,
            holidaysByDate: Dictionary(uniqueKeysWithValues: holidays.map { ($0.dateString, $0) }),
            overridesByDate: plannedOverrides,
            thirdSatOverrides: thirdSatOverrides,
            halfDayDates: halfDayDates,
            fullDaySaturdayDates: fullDaySaturdayDates,
            targetPercentage: targetPercentage / 100.0,
            threeHalfDaysEqualOneFull: threeHalfDaysEqualOneFull,
            referenceNow: Date()
        )
    }

    public var holidaysInSelectedPeriod: [HolidayEntry] {
        let start = selectedPeriod.startDate
        let end = selectedPeriod.endDate
        return holidays.filter { entry in
            guard let d = HolidayCatalog.dateFormatter.date(from: entry.dateString) else { return false }
            return d >= start && d <= end
        }
    }

    // MARK: - Navigation & Sync

    public func stepPeriod(by delta: Int) {
        selectedPeriod = selectedPeriod.stepped(by: delta)
        loadCachedSnapshotsForPeriod()
    }

    public func jumpToCurrentPeriod() {
        selectedPeriod = PayPeriodIdentifier.current(cycleStartDay: cycleStartDay)
        loadCachedSnapshotsForPeriod()
    }

    public func setCycleStartDay(_ day: Int) {
        let safeDay = PayPeriodIdentifier.sanitizeStartDay(day)
        guard cycleStartDay != safeDay else { return }
        cycleStartDay = safeDay
        selectedPeriod = PayPeriodIdentifier.current(cycleStartDay: safeDay)
        persistConfig()
        loadCachedSnapshotsForPeriod()
    }

    public func setThreeHalfDaysEqualOneFull(_ enabled: Bool) {
        guard threeHalfDaysEqualOneFull != enabled else { return }
        threeHalfDaysEqualOneFull = enabled
        persistConfig()
    }

    public var hasCachedBothMonths: Bool {
        let (sy, sm) = selectedPeriod.startYearMonth
        return cache.load(year: sy, monthIndex: sm) != nil
            && cache.load(year: selectedPeriod.endYear, monthIndex: selectedPeriod.endMonth) != nil
    }

    public func absorbCachedSnapshots() {
        loadCachedSnapshotsForPeriod()
    }

    /// Syncs calendar month(s) that overlap `selectedPeriod` (1 or 2 months depending on cycle start day)
    /// using the shared `KnowledgeProClient` actor so single-session locks are respected.
    /// Falls back strictly secondarily to `ESProClient` only when KnowledgePro fails.
    public func syncPeriod(
        using client: KnowledgeProClient,
        esproClient: ESProClient? = nil,
        existingProfile: EmployeeProfile? = nil,
        releaseSessionAfterSync: Bool,
        useESProFallback: Bool = true
    ) async {
        guard let creds = try? keychain.load() else {
            errorMessage = "Sign in first to sync KnowledgePro records."
            return
        }
        guard !isSyncing else { return }

        retryTask?.cancel()
        retryTask = nil
        nextRetryAt = nil
        isSyncing = true
        errorMessage = nil

        let (startYear, startMonth) = selectedPeriod.startYearMonth
        let endYear = selectedPeriod.endYear
        let endMonth = selectedPeriod.endMonth

        let cal = Calendar.ist
        let now = Date()
        let curYear = cal.component(.year, from: now)
        let curMonth = cal.component(.month, from: now)

        do {
            let currentSnap = try await client.fetchCurrentMonth(credentials: creds)
            try? cache.save(currentSnap)

            let startSnap: AttendanceSnapshot
            if startYear == curYear && startMonth == curMonth {
                startSnap = currentSnap
            } else {
                startSnap = try await client.fetchMonth(year: startYear, monthIndex: startMonth, credentials: creds)
                try? cache.save(startSnap)
            }

            let endSnap: AttendanceSnapshot
            if endYear == curYear && endMonth == curMonth {
                endSnap = currentSnap
            } else if endYear == startYear && endMonth == startMonth {
                endSnap = startSnap
            } else {
                endSnap = try await client.fetchMonth(year: endYear, monthIndex: endMonth, credentials: creds)
                try? cache.save(endSnap)
            }

            if releaseSessionAfterSync {
                await client.logoutFromServer()
            }

            mergeSnapshots([startSnap, endSnap])
            lastSyncedAt = Date()
            retryAttempt = 0
            nextRetryAt = nil
            isUsingFallbackData = false
            fallbackStatusMessage = nil
            errorMessage = nil
        } catch let kpError as KnowledgeProError {
            if releaseSessionAfterSync {
                await client.logoutFromServer()
            }
            await handlePeriodPrimaryFailure(
                reason: kpError.localizedDescription,
                retryable: kpError.isRetryableNetworkError,
                using: client,
                esproClient: esproClient,
                existingProfile: existingProfile,
                releaseSessionAfterSync: releaseSessionAfterSync,
                useESProFallback: useESProFallback
            )
        } catch {
            if releaseSessionAfterSync {
                await client.logoutFromServer()
            }
            await handlePeriodPrimaryFailure(
                reason: error.localizedDescription,
                retryable: true,
                using: client,
                esproClient: esproClient,
                existingProfile: existingProfile,
                releaseSessionAfterSync: releaseSessionAfterSync,
                useESProFallback: useESProFallback
            )
        }

        isSyncing = false
    }

    private func handlePeriodPrimaryFailure(
        reason kpReason: String,
        retryable kpRetryable: Bool,
        using client: KnowledgeProClient,
        esproClient: ESProClient?,
        existingProfile: EmployeeProfile?,
        releaseSessionAfterSync: Bool,
        useESProFallback: Bool
    ) async {
        if useESProFallback, let esproClient, let esproSession = try? keychain.loadESProSession() {
            do {
                let res = try await esproClient.fetchRecentWindowSnapshots(
                    session: esproSession,
                    fallbackProfile: existingProfile
                )
                if res.updatedSession != esproSession {
                    try? keychain.saveESProSession(res.updatedSession)
                }
                for snap in res.snapshots {
                    try? cache.save(snap)
                }
                mergeSnapshots(res.snapshots)
                lastSyncedAt = Date()
                isUsingFallbackData = true
                esproNeedsReauthentication = false
                fallbackStatusMessage = "Pay period updated from ESPro backup (\(kpReason))."
                errorMessage = nil
                if kpRetryable {
                    scheduleAutoRetry(
                        using: client,
                        esproClient: esproClient,
                        existingProfile: existingProfile,
                        releaseSessionAfterSync: releaseSessionAfterSync,
                        useESProFallback: useESProFallback
                    )
                }
                return
            } catch let esproErr as ESProError {
                if esproErr == .sessionExpired {
                    esproNeedsReauthentication = true
                }
                errorMessage = "\(kpReason) (ESPro backup unavailable: \(esproErr.localizedDescription))"
            } catch {
                errorMessage = "\(kpReason) (ESPro backup unavailable: \(error.localizedDescription))"
            }
        } else {
            errorMessage = kpReason
        }

        if kpRetryable {
            scheduleAutoRetry(
                using: client,
                esproClient: esproClient,
                existingProfile: existingProfile,
                releaseSessionAfterSync: releaseSessionAfterSync,
                useESProFallback: useESProFallback
            )
        }
    }

    private func scheduleAutoRetry(
        using client: KnowledgeProClient,
        esproClient: ESProClient? = nil,
        existingProfile: EmployeeProfile? = nil,
        releaseSessionAfterSync: Bool,
        useESProFallback: Bool = true
    ) {
        retryTask?.cancel()
        let delay = Self.retryDelaysSeconds[min(retryAttempt, Self.retryDelaysSeconds.count - 1)]
        retryAttempt += 1
        nextRetryAt = Date().addingTimeInterval(TimeInterval(delay))
        retryTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard let self, !Task.isCancelled else { return }
            self.nextRetryAt = nil
            await self.syncPeriod(
                using: client,
                esproClient: esproClient,
                existingProfile: existingProfile,
                releaseSessionAfterSync: releaseSessionAfterSync,
                useESProFallback: useESProFallback
            )
        }
    }

    // MARK: - Holiday Management

    public func toggleHoliday(dateString: String) {
        guard let idx = holidays.firstIndex(where: { $0.dateString == dateString }) else { return }
        guard !holidays[idx].kind.isGuaranteed else { return }
        holidays[idx].isEnabled.toggle()
        persistConfig()
    }

    public func addCustomHoliday(date: Date, name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let dateStr = HolidayCatalog.dateFormatter.string(from: date)

        if let idx = holidays.firstIndex(where: { $0.dateString == dateStr }) {
            guard !holidays[idx].kind.isGuaranteed else { return }
            holidays[idx] = HolidayEntry(dateString: dateStr, name: trimmed, kind: .custom, isEnabled: true)
        } else {
            holidays.append(HolidayEntry(dateString: dateStr, name: trimmed, kind: .custom, isEnabled: true))
            sortHolidays()
        }
        persistConfig()
    }

    public func removeCustomHoliday(dateString: String) {
        holidays.removeAll { $0.dateString == dateString && $0.kind == .custom }
        persistConfig()
    }

    public func resetHolidaysToGazettedOnly() {
        var base = HolidayCatalog.defaultEntries()
        for idx in base.indices where !base[idx].kind.isGuaranteed {
            base[idx].isEnabled = false
        }
        holidays = base
        persistConfig()
    }

    public func setPlannedOverride(_ override: PlannedDayOverride, for dateString: String) {
        if override == .none {
            plannedOverrides.removeValue(forKey: dateString)
        } else {
            plannedOverrides[dateString] = override
        }
        persistConfig()
    }

    public func toggleThirdSaturdayWorking(dateString: String) {
        let current = thirdSatOverrides[dateString] ?? HolidayCatalog.officialWorkingThirdSaturdays.contains(dateString)
        thirdSatOverrides[dateString] = !current
        persistConfig()
    }

    public func toggleHalfDayCredit(dateString: String) {
        if halfDayDates.contains(dateString) {
            halfDayDates.remove(dateString)
        } else {
            halfDayDates.insert(dateString)
        }
        persistConfig()
    }

    public func syncDayModeOverrides(_ overrides: [String: DayScheduleMode]) {
        let next = Set(overrides.compactMap { $0.value == .fullDay ? $0.key : nil })
        if next != fullDaySaturdayDates {
            fullDaySaturdayDates = next
        }
    }

    public func markWorkingThirdSatForFullDay(_ isFullDay: Bool, dateString: String) {
        if isFullDay, thirdSatOverrides[dateString] == false {
            thirdSatOverrides[dateString] = true
            persistConfig()
        } else if !isFullDay, halfDayDates.contains(dateString) {
            halfDayDates.remove(dateString)
            persistConfig()
        }
    }

    public func clearPlannedLeaves() {
        plannedOverrides.removeAll()
        persistConfig()
    }

    // MARK: - Private Helpers

    private func loadCachedSnapshotsForPeriod() {
        let (sy, sm) = selectedPeriod.startYearMonth
        let startSnap = cache.load(year: sy, monthIndex: sm)
        let endSnap = cache.load(year: selectedPeriod.endYear, monthIndex: selectedPeriod.endMonth)
        mergeSnapshots([startSnap, endSnap].compactMap { $0 })
    }

    private func mergeSnapshots(_ snapshots: [AttendanceSnapshot]) {
        var updated = recordsByDate
        for snap in snapshots {
            for day in snap.days {
                updated[day.dateString] = day
            }
        }
        recordsByDate = updated
    }

    private func sortHolidays() {
        holidays.sort { lhs, rhs in
            let l = HolidayCatalog.dateFormatter.date(from: lhs.dateString) ?? .distantFuture
            let r = HolidayCatalog.dateFormatter.date(from: rhs.dateString) ?? .distantFuture
            return l < r
        }
    }

    private func loadPersistedState() {
        let defaultsList = HolidayCatalog.defaultEntries()
        if let data = defaults.data(forKey: Keys.customAndEditedHolidays),
           let saved = try? JSONDecoder().decode([HolidayEntry].self, from: data) {
            var mergedByDate = Dictionary(uniqueKeysWithValues: defaultsList.map { ($0.dateString, $0) })
            for item in saved {
                if let existing = mergedByDate[item.dateString], existing.kind.isGuaranteed {
                    continue
                }
                mergedByDate[item.dateString] = item
            }
            holidays = Array(mergedByDate.values)
            sortHolidays()
        } else {
            holidays = defaultsList
        }

        if let data = defaults.data(forKey: Keys.plannedOverrides),
           let saved = try? JSONDecoder().decode([String: PlannedDayOverride].self, from: data) {
            plannedOverrides = saved
        }
        if let data = defaults.data(forKey: Keys.thirdSatOverrides),
           let saved = try? JSONDecoder().decode([String: Bool].self, from: data) {
            thirdSatOverrides = saved
        }
        if let data = defaults.data(forKey: Keys.halfDayDates),
           let saved = try? JSONDecoder().decode(Set<String>.self, from: data) {
            halfDayDates = saved
        }
        if let data = defaults.data(forKey: Keys.dayModeOverrides),
           let saved = try? JSONDecoder().decode([String: DayScheduleMode].self, from: data) {
            fullDaySaturdayDates = Set(saved.compactMap { $0.value == .fullDay ? $0.key : nil })
        }
        if let pct = defaults.object(forKey: Keys.targetPct) as? Double, pct >= 50 && pct <= 100 {
            targetPercentage = pct
        }
        if let savedDay = defaults.object(forKey: Keys.cycleStartDay) as? Int {
            cycleStartDay = PayPeriodIdentifier.sanitizeStartDay(savedDay)
        }
        threeHalfDaysEqualOneFull = defaults.bool(forKey: Keys.threeHalfDaysEqualOneFull)
    }

    private func persistConfig() {
        if let data = try? JSONEncoder().encode(holidays) {
            defaults.set(data, forKey: Keys.customAndEditedHolidays)
        }
        if let data = try? JSONEncoder().encode(plannedOverrides) {
            defaults.set(data, forKey: Keys.plannedOverrides)
        }
        if let data = try? JSONEncoder().encode(thirdSatOverrides) {
            defaults.set(data, forKey: Keys.thirdSatOverrides)
        }
        if let data = try? JSONEncoder().encode(halfDayDates) {
            defaults.set(data, forKey: Keys.halfDayDates)
        }
        defaults.set(targetPercentage, forKey: Keys.targetPct)
        defaults.set(cycleStartDay, forKey: Keys.cycleStartDay)
        defaults.set(threeHalfDaysEqualOneFull, forKey: Keys.threeHalfDaysEqualOneFull)
    }
}
