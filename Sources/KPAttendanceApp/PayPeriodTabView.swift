import SwiftUI
import KPAttendanceCore

struct PayPeriodTabView: View {
    @Bindable var store: AttendanceStore
    @Bindable var payStore: PayPeriodStore

    // Quick what-if simulator counters (local to Pay Period UI)
    @State private var simFullLeaves: Int = 0
    @State private var simHalfLeaves: Int = 0

    // Custom holiday form state
    @State private var newHolidayDate: Date = Date()
    @State private var newHolidayName: String = ""
    @State private var showAllCatalogHolidays: Bool = false
    @State private var dayFilter: DayFilter = .all
    @State private var showESProSheet: Bool = false

    enum DayFilter: String, CaseIterable, Identifiable {
        case all = "All Days"
        case working = "Working Only"
        case absences = "Absences / Planned"
        case excluded = "Off / Holidays"

        var id: String { rawValue }
    }

    var body: some View {
        let eval = payStore.evaluation
        let extraSimWeight = Double(simFullLeaves) * 1.0 + Double(simHalfLeaves) * eval.halfDayLeaveUnitWeight

        ScrollView {
            VStack(spacing: 18) {
                headerControlsBar

                if payStore.isUsingFallbackData {
                    FallbackBannerView(
                        message: payStore.fallbackStatusMessage ?? "Pay period updated from ESPro backup.",
                        retryCountdownSeconds: payStore.nextRetryAt.map { max(0, Int(ceil($0.timeIntervalSince(store.now)))) },
                        retryKPAction: {
                            Task {
                                await payStore.syncPeriod(
                                    using: store.client,
                                    esproClient: store.esproClient,
                                    existingProfile: store.currentMonthSnapshot?.profile ?? store.snapshot?.profile,
                                    releaseSessionAfterSync: store.releaseSessionAfterSync,
                                    useESProFallback: store.esproFallbackEnabled
                                )
                                store.publishWidgetSnapshot(payPeriodEvaluation: payStore.evaluation)
                            }
                        }
                    )
                }

                if let error = payStore.errorMessage {
                    let countdown = payStore.nextRetryAt.map { max(0, Int(ceil($0.timeIntervalSince(store.now)))) }
                    let esproFailed = error.localizedCaseInsensitiveContains("espro")
                    let showESProButton = !store.hasESProBackupSession || payStore.esproNeedsReauthentication || esproFailed
                    ErrorBannerView(
                        message: error,
                        isSingleSessionConflict: error.lowercased().contains("another active session"),
                        retryCountdownSeconds: countdown,
                        connectESProLabel: showESProButton
                            ? (store.hasESProBackupSession ? "Reconnect ESPro" : "Connect ESPro Backup")
                            : nil,
                        connectESProAction: showESProButton
                            ? { showESProSheet = true }
                            : nil,
                        retryAction: {
                            Task {
                                await payStore.syncPeriod(
                                    using: store.client,
                                    esproClient: store.esproClient,
                                    existingProfile: store.currentMonthSnapshot?.profile ?? store.snapshot?.profile,
                                    releaseSessionAfterSync: store.releaseSessionAfterSync,
                                    useESProFallback: store.esproFallbackEnabled
                                )
                                store.publishWidgetSnapshot(payPeriodEvaluation: payStore.evaluation)
                            }
                        }
                    )
                }

                heroAndAbsenceCalculator(eval: eval, extraSimWeight: extraSimWeight)

                kpiStrip(eval: eval)

                HStack(alignment: .top, spacing: 18) {
                    periodLedgerCard(eval: eval)
                        .frame(maxWidth: .infinity)

                    holidaysManagementCard
                        .frame(width: 340)
                }
            }
            .padding(22)
        }
        .task {
            payStore.absorbCachedSnapshots()
            if !payStore.hasCachedBothMonths {
                await payStore.syncPeriod(
                    using: store.client,
                    esproClient: store.esproClient,
                    existingProfile: store.currentMonthSnapshot?.profile ?? store.snapshot?.profile,
                    releaseSessionAfterSync: store.releaseSessionAfterSync,
                    useESProFallback: store.esproFallbackEnabled
                )
                store.publishWidgetSnapshot(payPeriodEvaluation: payStore.evaluation)
            }
        }
        .onChange(of: store.snapshot?.fetchedAt) { _, _ in
            payStore.absorbCachedSnapshots()
        }
        .onChange(of: payStore.selectedPeriod) { _, _ in
            payStore.absorbCachedSnapshots()
            guard !payStore.hasCachedBothMonths, !payStore.isSyncing else { return }
            Task {
                await payStore.syncPeriod(
                    using: store.client,
                    esproClient: store.esproClient,
                    existingProfile: store.currentMonthSnapshot?.profile ?? store.snapshot?.profile,
                    releaseSessionAfterSync: store.releaseSessionAfterSync,
                    useESProFallback: store.esproFallbackEnabled
                )
                store.publishWidgetSnapshot(payPeriodEvaluation: payStore.evaluation)
            }
        }
        .sheet(isPresented: $showESProSheet) {
            ESProWebSignInSheet(store: store)
        }
    }

    // MARK: - Top Controls Bar

    private var headerControlsBar: some View {
        HStack(spacing: 12) {
            HStack(spacing: 6) {
                Button {
                    payStore.stepPeriod(by: -1)
                } label: {
                    Image(systemName: "chevron.left")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Text(payStore.selectedPeriod.displayTitle)
                    .font(.headline.monospacedDigit())
                    .frame(minWidth: 180)

                Button {
                    payStore.stepPeriod(by: 1)
                } label: {
                    Image(systemName: "chevron.right")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                if payStore.selectedPeriod != PayPeriodIdentifier.current(cycleStartDay: payStore.cycleStartDay) {
                    Button("Current Cycle") {
                        payStore.jumpToCurrentPeriod()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }

            Menu {
                ForEach(PayPeriodCyclePreset.all) { preset in
                    Button {
                        payStore.setCycleStartDay(preset.startDay)
                        store.publishWidgetSnapshot(payPeriodEvaluation: payStore.evaluation)
                    } label: {
                        if payStore.cycleStartDay == preset.startDay {
                            Label("\(preset.title) (\(preset.subtitle))", systemImage: "checkmark")
                        } else {
                            Text("\(preset.title) (\(preset.subtitle))")
                        }
                    }
                }
            } label: {
                StatusPill(text: "Cycle: \(payStore.selectedPeriod.cycleRangeDisplay) • Target \(Int(payStore.targetPercentage))%", color: .accentColor)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("Quick-switch Pay Period cycle range (full day 1–28 selector in Settings)")

            Spacer()

            if let synced = payStore.lastSyncedAt {
                Text("Synced \(TimeFormatting.timeOfDay12h(synced))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Button {
                Task {
                    await payStore.syncPeriod(
                        using: store.client,
                        esproClient: store.esproClient,
                        existingProfile: store.currentMonthSnapshot?.profile ?? store.snapshot?.profile,
                        releaseSessionAfterSync: store.releaseSessionAfterSync,
                        useESProFallback: store.esproFallbackEnabled
                    )
                    store.publishWidgetSnapshot(payPeriodEvaluation: payStore.evaluation)
                }
            } label: {
                HStack(spacing: 6) {
                    if payStore.isSyncing {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                    Text(payStore.isSyncing ? "Syncing 2 Months…" : "Sync Pay Period")
                }
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.regular)
            .disabled(payStore.isSyncing)
        }
        .surfaceCard(cornerRadius: 14, padding: 14)
    }

    // MARK: - Hero Compliance + Absence Calculator

    private func heroAndAbsenceCalculator(eval: PayPeriodEvaluation, extraSimWeight: Double) -> some View {
        let projectedAfterSimEarned = max(0, eval.projectedEarnedWeight - extraSimWeight)
        let projectedAfterSimPct: Double? = eval.totalScheduledWeight > 0
            ? (projectedAfterSimEarned / eval.totalScheduledWeight) * 100.0
            : nil
        let remainingAfterSim = eval.remainingLeaveBudgetWeight - eval.plannedFutureLeaveWeight - extraSimWeight
        let isSafe = (projectedAfterSimPct ?? 100.0) + 1e-6 >= payStore.targetPercentage
        let ringTint = isSafe ? AppTheme.metColor : AppTheme.deficitColor

        return HStack(alignment: .top, spacing: 20) {
            // Left: 85% Compliance Ring
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 18) {
                    ZStack {
                        let pct = eval.currentPercentage ?? (projectedAfterSimPct ?? 100.0)
                        CircularProgressRing(progress: pct / 100.0, lineWidth: 11, tint: ringTint)
                            .frame(width: 108, height: 108)

                        VStack(spacing: 2) {
                            Text(eval.currentPercentage.map { String(format: "%.1f%%", $0) } ?? "—")
                                .font(.title3.weight(.bold).monospacedDigit())
                            Text("to date")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            Text("Pay Period Standing")
                                .font(.headline)
                            StatusPill(
                                text: isSafe ? "On Track (≥\(Int(payStore.targetPercentage))%)" : "Below \(Int(payStore.targetPercentage))% Risk",
                                color: ringTint
                            )
                        }

                        if let proj = projectedAfterSimPct {
                            Text("Projected End-of-Period: \(String(format: "%.1f%%", proj))")
                                .font(.title2.weight(.bold).monospacedDigit())
                                .foregroundStyle(ringTint)
                        }

                        Text("Earned so far: \(formatWeight(eval.earnedSoFarWeight)) / \(formatWeight(eval.elapsedScheduledWeight)) weighted days")
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(.secondary)

                        Text("Total period work weight: \(formatWeight(eval.totalScheduledWeight)) days (Weekdays = 1.0, Sat = 0.5)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .surfaceCard(cornerRadius: 16, padding: 18)

            // Right: Absence Calculator & What-If Simulator
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label("Absence Calculator", systemImage: "calendar.badge.minus")
                        .font(.headline)
                    Spacer()
                    if simFullLeaves > 0 || simHalfLeaves > 0 || !payStore.plannedOverrides.isEmpty {
                        Button("Reset Sim") {
                            simFullLeaves = 0
                            simHalfLeaves = 0
                            payStore.clearPlannedLeaves()
                        }
                        .buttonStyle(.borderless)
                        .font(.caption)
                    }
                }

                let rawBudget = eval.remainingLeaveBudgetWeight
                let effectiveBudget = max(0, remainingAfterSim)
                let fullDaysLeft = Int(floor(effectiveBudget + 1e-9))
                let halfDaysLeft = Int(floor((effectiveBudget / 0.5) + 1e-9))

                VStack(alignment: .leading, spacing: 4) {
                    if remainingAfterSim >= 0 {
                        Text("Leave buffer remaining: \(formatWeight(effectiveBudget)) weighted days")
                            .font(.subheadline.weight(.bold).monospacedDigit())
                            .foregroundStyle(AppTheme.metColor)
                        Text("You can take up to **\(fullDaysLeft) full weekday(s)** or **\(halfDaysLeft) half-day(s) / Saturdays** and still stay ≥ \(Int(payStore.targetPercentage))%.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("Deficit: \(formatWeight(-remainingAfterSim)) weighted days short of \(Int(payStore.targetPercentage))%")
                            .font(.subheadline.weight(.bold).monospacedDigit())
                            .foregroundStyle(AppTheme.deficitColor)
                        Text("With current absences/planned leaves, projected attendance drops below \(Int(payStore.targetPercentage))%. Reduce planned leaves or check holiday exclusions.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    if eval.plannedFutureLeaveWeight > 0 || extraSimWeight > 0 {
                        Text("Base allowance before planned/sim leaves: \(formatWeight(rawBudget)) days")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(ringTint.opacity(0.09), in: RoundedRectangle(cornerRadius: 10))

                HStack(spacing: 14) {
                    Stepper("Full Leaves (1.0): \(simFullLeaves)", value: $simFullLeaves, in: 0...25)
                        .font(.caption.monospacedDigit())
                    Stepper("Half / Sat (\(payStore.threeHalfDaysEqualOneFull ? "0.33" : "0.5")): \(simHalfLeaves)", value: $simHalfLeaves, in: 0...25)
                        .font(.caption.monospacedDigit())
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .surfaceCard(cornerRadius: 16, padding: 18)
        }
    }

    // MARK: - KPI Strip

    private func kpiStrip(eval: PayPeriodEvaluation) -> some View {
        let columns = [GridItem(.adaptive(minimum: 180, maximum: 280), spacing: 14)]
        return LazyVGrid(columns: columns, spacing: 14) {
            PayKPI(
                title: "Earned / Elapsed",
                value: "\(formatWeight(eval.earnedSoFarWeight)) / \(formatWeight(eval.elapsedScheduledWeight))",
                detail: eval.currentPercentage.map { String(format: "%.1f%% current", $0) } ?? "Period hasn't started",
                tint: .accentColor
            )
            PayKPI(
                title: "Required for \(Int(payStore.targetPercentage))%",
                value: "\(formatWeight(eval.requiredTotalEarnedWeight)) days",
                detail: "Out of \(formatWeight(eval.totalScheduledWeight)) scheduled",
                tint: AppTheme.metColor
            )
            PayKPI(
                title: "Absences Taken",
                value: "\(formatWeight(eval.absenceUsedSoFarWeight)) days",
                detail: "Max allowed: \(formatWeight(eval.maxTotalAbsenceWeight)) days",
                tint: eval.absenceUsedSoFarWeight <= eval.maxTotalAbsenceWeight ? AppTheme.activeColor : AppTheme.deficitColor
            )
            PayKPI(
                title: "Excluded Days",
                value: "\(eval.excludedSundays + eval.excludedHolidays + eval.excludedThirdSaturdays) days",
                detail: "\(eval.excludedSundays) Sun • \(eval.excludedHolidays) Hol • \(eval.excludedThirdSaturdays) 3rd Sat",
                tint: AppTheme.offDayColor
            )
        }
    }

    // MARK: - Daily Ledger

    private func periodLedgerCard(eval: PayPeriodEvaluation) -> some View {
        let filtered = eval.days.filter { day in
            switch dayFilter {
            case .all:
                return true
            case .working:
                return !day.classification.isExcluded
            case .absences:
                switch day.classification {
                case .absent: return true
                case .upcomingWorkday(_, let planned): return planned > 0
                case .present(let earned, let full, _): return earned < full
                default: return false
                }
            case .excluded:
                return day.classification.isExcluded
            }
        }

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Pay Period Daily Ledger")
                        .font(.headline)
                    Text("Click any future workday to plan leaves, toggle a 3rd Saturday, or mark a non-gazetted holiday.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Picker("Filter", selection: $dayFilter) {
                    ForEach(DayFilter.allCases) { item in
                        Text(item.rawValue).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: 360)
            }

            LazyVStack(spacing: 6) {
                ForEach(filtered) { day in
                    PayPeriodDayRow(day: day, store: store, payStore: payStore)
                }
            }
        }
        .surfaceCard(cornerRadius: 16, padding: 18)
    }

    // MARK: - Holidays Editor Card

    private var holidaysManagementCard: some View {
        let list = showAllCatalogHolidays ? payStore.holidays : payStore.holidaysInSelectedPeriod

        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Holidays & Breaks")
                        .font(.headline)
                    Text("Gazetted & Sundays are guaranteed; campus/restricted holidays are optional.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }

            Toggle("Show full 2026–2027 list", isOn: $showAllCatalogHolidays)
                .font(.caption)

            if list.isEmpty {
                Text("No holidays in this pay period yet. Add one below if declared.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 8)
            } else {
                VStack(spacing: 6) {
                    ForEach(list) { entry in
                        HStack(spacing: 8) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.name)
                                    .font(.caption.weight(.semibold))
                                    .lineLimit(2)
                                HStack(spacing: 6) {
                                    Text(entry.dateString)
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                    Text(entry.kind.label)
                                        .font(.caption2)
                                        .foregroundStyle(entry.kind.isGuaranteed ? AppTheme.metColor : .secondary)
                                }
                            }

                            Spacer()

                            if entry.kind.isGuaranteed {
                                Image(systemName: "lock.fill")
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.metColor)
                                    .help("Gazetted public holiday (guaranteed)")
                            } else {
                                if entry.kind == .custom {
                                    Button {
                                        payStore.removeCustomHoliday(dateString: entry.dateString)
                                    } label: {
                                        Image(systemName: "trash")
                                            .font(.caption)
                                            .foregroundStyle(AppTheme.deficitColor)
                                    }
                                    .buttonStyle(.borderless)
                                    .help("Remove custom holiday")
                                }

                                Toggle("", isOn: Binding(
                                    get: { entry.isEnabled },
                                    set: { _ in payStore.toggleHoliday(dateString: entry.dateString) }
                                ))
                                .labelsHidden()
                                .toggleStyle(.switch)
                                .controlSize(.mini)
                            }
                        }
                        .padding(8)
                        .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 8))
                    }
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                Text("Add / Declare Holiday")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                DatePicker(
                    "Date",
                    selection: $newHolidayDate,
                    in: payStore.selectedPeriod.startDate...payStore.selectedPeriod.endDate,
                    displayedComponents: .date
                )
                .font(.caption)

                HStack(spacing: 6) {
                    TextField("e.g. DM Local Holiday / Break", text: $newHolidayName)
                        .textFieldStyle(.roundedBorder)
                        .font(.caption)
                    Button("Add") {
                        payStore.addCustomHoliday(date: newHolidayDate, name: newHolidayName)
                        newHolidayName = ""
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(newHolidayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                Button("Reset to Gazetted Only") {
                    payStore.resetHolidaysToGazettedOnly()
                }
                .buttonStyle(.borderless)
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .surfaceCard(cornerRadius: 16, padding: 18)
        .onAppear {
            newHolidayDate = max(payStore.selectedPeriod.startDate, min(Date(), payStore.selectedPeriod.endDate))
        }
        .onChange(of: payStore.selectedPeriod) { _, period in
            newHolidayDate = max(period.startDate, min(Date(), period.endDate))
        }
    }

    private func formatWeight(_ value: Double) -> String {
        if abs(value - value.rounded()) < 0.01 {
            return String(format: "%.0f", value)
        }
        if abs((value * 2) - (value * 2).rounded()) < 0.01 {
            return String(format: "%.1f", value)
        }
        return String(format: "%.2f", value)
    }
}

private struct PayKPI: View {
    let title: String
    let value: String
    let detail: String
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.title3.weight(.bold).monospacedDigit())
                .foregroundStyle(tint)
            Text(detail)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .surfaceCard(cornerRadius: 12, padding: 14)
    }
}

private struct PayPeriodDayRow: View {
    let day: PayPeriodDaySummary
    @Bindable var store: AttendanceStore
    @Bindable var payStore: PayPeriodStore

    var body: some View {
        HStack(spacing: 10) {
            Text(TimeFormatting.shortDate(day.date))
                .font(.subheadline.weight(day.isToday ? .bold : .medium).monospacedDigit())
                .frame(width: 96, alignment: .leading)

            if day.isSaturday {
                let satWeightLabel = day.isFullDaySaturday ? "1.0" : "0.5"
                StatusPill(
                    text: day.isThirdSaturday ? "3rd Sat (\(satWeightLabel))" : "Sat (\(satWeightLabel))",
                    color: day.isFullDaySaturday ? .blue : AppTheme.offDayColor
                )
                    .frame(width: 86, alignment: .leading)
            } else {
                Text(day.isToday ? "Today" : " ")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 86, alignment: .leading)
            }

            statusView

            Spacer()

            rowActionsMenu
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            day.isToday ? Color.accentColor.opacity(0.08) : Color.primary.opacity(0.025),
            in: RoundedRectangle(cornerRadius: 8)
        )
    }

    @ViewBuilder
    private var statusView: some View {
        switch day.classification {
        case .sunday:
            StatusPill(text: "Sunday (Excluded)", color: AppTheme.offDayColor)
        case .holiday(let name, let isGuaranteed):
            StatusPill(text: isGuaranteed ? "\(name) (Gazetted)" : "\(name) (Holiday)", color: AppTheme.offDayColor)
        case .thirdSaturdayOff:
            StatusPill(text: "3rd Saturday Off (Excluded)", color: AppTheme.offDayColor)
        case .present(let earned, let full, let isLiveToday):
            HStack(spacing: 6) {
                StatusPill(
                    text: isLiveToday ? "Active (+\(weightText(earned)))" : "Present (+\(weightText(earned))/\(weightText(full)))",
                    color: earned < full ? AppTheme.activeColor : AppTheme.metColor
                )
                if let rec = day.portalRecord, rec.inDate != nil {
                    Text("\(rec.inTimeText) – \(rec.outTimeText)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
        case .absent(let missed, _):
            StatusPill(text: "Absent (-\(weightText(missed)))", color: AppTheme.deficitColor)
        case .upcomingWorkday(let weight, let plannedLeave):
            if plannedLeave > 0 {
                StatusPill(text: "Planned Leave (-\(weightText(plannedLeave)))", color: AppTheme.activeColor)
            } else {
                StatusPill(text: "Scheduled (\(weightText(weight)))", color: .secondary)
            }
        }
    }

    @ViewBuilder
    private var rowActionsMenu: some View {
        if case .sunday = day.classification {
            EmptyView()
        } else {
            Menu {
                if day.isFuture || day.isToday {
                    Button("Clear Planned Leave") {
                        payStore.setPlannedOverride(.none, for: day.dateString)
                    }
                    Button("Plan Full Leave (-\((!day.isSaturday || day.isFullDaySaturday) ? "1.0" : "0.5"))") {
                        payStore.setPlannedOverride(.plannedFullLeave, for: day.dateString)
                    }
                    if !day.isSaturday || day.isFullDaySaturday {
                        Button("Plan Half-Day Leave (-0.5)") {
                            payStore.setPlannedOverride(.plannedHalfLeave, for: day.dateString)
                        }
                    }
                    Divider()
                }

                if (!day.isSaturday || day.isFullDaySaturday) && !day.isFuture, let rec = day.portalRecord, rec.status == .present {
                    let isHalf = payStore.halfDayDates.contains(day.dateString)
                    Button(isHalf ? "Credit as Full Day (1.0)" : "Credit as Half-Day (0.5)") {
                        payStore.toggleHalfDayCredit(dateString: day.dateString)
                    }
                    Divider()
                }

                if day.isSaturday {
                    let nextFull = !day.isFullDaySaturday
                    Button(day.isFullDaySaturday ? "Revert Saturday to Half-Day (0.5)" : "Convert Saturday to Full Day (1.0)") {
                        store.setSaturdayFullDay(nextFull, for: day.dateString)
                        payStore.syncDayModeOverrides(store.dayModeOverrides)
                        payStore.markWorkingThirdSatForFullDay(nextFull, dateString: day.dateString)
                    }
                    Divider()
                }

                if day.isThirdSaturday {
                    let isWorking = payStore.thirdSatOverrides[day.dateString]
                        ?? HolidayCatalog.officialWorkingThirdSaturdays.contains(day.dateString)
                    Button(isWorking ? "Set 3rd Saturday as Off" : "Mark 3rd Saturday as Working (0.5)") {
                        payStore.toggleThirdSaturdayWorking(dateString: day.dateString)
                    }
                    Divider()
                }

                if let holiday = payStore.holidays.first(where: { $0.dateString == day.dateString }) {
                    if !holiday.kind.isGuaranteed {
                        Button(holiday.isEnabled ? "Remove Holiday" : "Mark as Holiday") {
                            payStore.toggleHoliday(dateString: day.dateString)
                        }
                    }
                } else {
                    Button("Mark as Campus / Local Holiday") {
                        payStore.addCustomHoliday(date: day.date, name: "Campus / Local Holiday")
                    }
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .foregroundStyle(.secondary)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
        }
    }

    private func weightText(_ value: Double) -> String {
        abs(value - value.rounded()) < 0.01 ? String(format: "%.0f", value) : String(format: "%.1f", value)
    }
}
