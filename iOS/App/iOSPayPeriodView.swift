import SwiftUI
import UIKit
import KPAttendanceCore

struct iOSPayPeriodView: View {
    @Bindable var store: AttendanceStore
    @Bindable var payStore: PayPeriodStore

    @State private var simFullLeaves = 0
    @State private var simHalfLeaves = 0
    @State private var showHolidaysSheet = false
    @State private var showESProSheet = false

    var body: some View {
        let eval = payStore.evaluation
        let extraSim = Double(simFullLeaves) + Double(simHalfLeaves) * eval.halfDayLeaveUnitWeight
        let projectedEarned = max(0, eval.projectedEarnedWeight - extraSim)
        let projectedPct = eval.totalScheduledWeight > 0 ? (projectedEarned / eval.totalScheduledWeight) * 100.0 : nil
        let remainingAfterSim = eval.remainingLeaveBudgetWeight - eval.plannedFutureLeaveWeight - extraSim
        let isSafe = (projectedPct ?? 100.0) + 1e-6 >= payStore.targetPercentage
        let tint: Color = isSafe ? .green : .red

        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    if payStore.isUsingFallbackData {
                        HStack(spacing: 8) {
                            Image(systemName: "arrow.triangle.branch")
                                .foregroundStyle(.blue)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("ESPro Secondary Backup Active")
                                    .font(.caption.weight(.semibold))
                                Text(payStore.fallbackStatusMessage ?? "Pay period synced from ESPro backup.")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Retry KP") {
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
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                        .padding(12)
                        .background(Color.blue.opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
                    }

                    if let error = payStore.errorMessage {
                        payPeriodErrorBanner(error)
                    }
                    periodSwitcher
                    complianceHero(eval: eval, projectedPct: projectedPct, tint: tint)
                    absenceCalculatorCard(eval: eval, remainingAfterSim: remainingAfterSim, extraSim: extraSim, tint: tint)
                    ledgerSection(eval: eval)
                }
                .padding(16)
            }
            .navigationTitle("85% Pay Period")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        showHolidaysSheet = true
                    } label: {
                        Label("Holidays", systemImage: "calendar")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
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
                        if payStore.isSyncing {
                            ProgressView()
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                    }
                    .disabled(payStore.isSyncing)
                }
            }
            .sheet(isPresented: $showHolidaysSheet) {
                iOSHolidaysSheet(payStore: payStore)
            }
            .sheet(isPresented: $showESProSheet) {
                iOSESProSignInSheet(store: store)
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
        }
    }

    @ViewBuilder
    private func payPeriodErrorBanner(_ error: String) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let countdown: Int? = payStore.nextRetryAt.map { max(0, Int(ceil($0.timeIntervalSince(context.date)))) }
            HStack(spacing: 8) {
                Image(systemName: countdown != nil ? "arrow.triangle.2.circlepath" : "exclamationmark.triangle.fill")
                    .foregroundStyle(countdown != nil ? .orange : .red)
                VStack(alignment: .leading, spacing: 4) {
                    Text(error)
                        .font(.caption)
                    if let countdown {
                        Text(countdown > 0 ? "Retrying automatically in \(countdown)s…" : "Retrying now…")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    if !store.hasESProBackupSession || payStore.esproNeedsReauthentication || error.localizedCaseInsensitiveContains("espro") {
                        Button(store.hasESProBackupSession ? "Reconnect ESPro Backup" : "Connect ESPro Backup") {
                            showESProSheet = true
                        }
                        .font(.caption2.weight(.semibold))
                    }
                }
                Spacer()
                Button(countdown != nil ? "Now" : "Retry") {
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
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            .padding(12)
            .background((countdown != nil ? Color.orange : Color.red).opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
        }
    }

    private var periodSwitcher: some View {
        HStack {
            Button {
                payStore.stepPeriod(by: -1)
            } label: {
                Image(systemName: "chevron.left")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            Spacer()
            VStack(spacing: 2) {
                Text(payStore.selectedPeriod.displayTitle)
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                Menu {
                    ForEach(PayPeriodCyclePreset.all) { preset in
                        Button {
                            payStore.setCycleStartDay(preset.startDay)
                            store.publishWidgetSnapshot(payPeriodEvaluation: payStore.evaluation)
                        } label: {
                            if payStore.cycleStartDay == preset.startDay {
                                Label("\(preset.title) • \(preset.subtitle)", systemImage: "checkmark")
                            } else {
                                Text("\(preset.title) • \(preset.subtitle)")
                            }
                        }
                    }
                    if payStore.selectedPeriod != PayPeriodIdentifier.current(cycleStartDay: payStore.cycleStartDay) {
                        Divider()
                        Button("Jump to Current Cycle") {
                            payStore.jumpToCurrentPeriod()
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text("\(payStore.selectedPeriod.cycleRangeDisplay) • Min \(Int(payStore.targetPercentage))%")
                        Image(systemName: "chevron.down")
                            .font(.system(size: 8, weight: .bold))
                    }
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                }
            }
            Spacer()

            Button {
                payStore.stepPeriod(by: 1)
            } label: {
                Image(systemName: "chevron.right")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(12)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
    }

    private func complianceHero(eval: PayPeriodEvaluation, projectedPct: Double?, tint: Color) -> some View {
        HStack(spacing: 16) {
            ZStack {
                let pct = eval.currentPercentage ?? (projectedPct ?? 100.0)
                Circle()
                    .stroke(Color.primary.opacity(0.08), lineWidth: 10)
                Circle()
                    .trim(from: 0, to: min(max(pct / 100.0, 0), 1))
                    .stroke(tint, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                VStack(spacing: 1) {
                    Text(eval.currentPercentage.map { String(format: "%.1f%%", $0) } ?? "—")
                        .font(.headline.weight(.bold).monospacedDigit())
                    Text("to date")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 82, height: 82)

            VStack(alignment: .leading, spacing: 4) {
                if let projectedPct {
                    Text("Projected: \(String(format: "%.1f%%", projectedPct))")
                        .font(.title3.weight(.bold).monospacedDigit())
                        .foregroundStyle(tint)
                }
                Text("Earned: \(fmt(eval.earnedSoFarWeight)) / \(fmt(eval.elapsedScheduledWeight)) days")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                Text("Period total: \(fmt(eval.totalScheduledWeight)) days (Sat = 0.5)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Text("Excluded: \(eval.excludedSundays) Sun • \(eval.excludedHolidays) Hol • \(eval.excludedThirdSaturdays) 3rd Sat")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            Spacer()
        }
        .padding(14)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
    }

    private func absenceCalculatorCard(eval: PayPeriodEvaluation, remainingAfterSim: Double, extraSim: Double, tint: Color) -> some View {
        let budget = max(0, remainingAfterSim)
        let fullLeft = Int(floor(budget + 1e-9))
        let halfLeft = Int(floor((budget / 0.5) + 1e-9))

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Absence Calculator", systemImage: "calendar.badge.minus")
                    .font(.headline)
                Spacer()
                if simFullLeaves > 0 || simHalfLeaves > 0 || !payStore.plannedOverrides.isEmpty {
                    Button("Reset") {
                        simFullLeaves = 0
                        simHalfLeaves = 0
                        payStore.clearPlannedLeaves()
                    }
                    .font(.caption)
                }
            }

            if remainingAfterSim >= 0 {
                Text("Leave buffer left: \(fmt(budget)) days (\(fullLeft) full weekday(s) or \(halfLeft) half/Sat)")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.green)
            } else {
                Text("Shortfall of \(fmt(-remainingAfterSim)) days below 85%")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.red)
            }

            Stepper("Simulate Full Leaves (1.0): \(simFullLeaves)", value: $simFullLeaves, in: 0...25)
                .font(.caption.monospacedDigit())
            Stepper("Simulate Half / Sat (\(payStore.threeHalfDaysEqualOneFull ? "0.33" : "0.5")): \(simHalfLeaves)", value: $simHalfLeaves, in: 0...25)
                .font(.caption.monospacedDigit())
        }
        .padding(14)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
    }

    private func ledgerSection(eval: PayPeriodEvaluation) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Period Days (\(payStore.selectedPeriod.cycleRangeDisplay))")
                .font(.headline)

            ForEach(eval.days) { day in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(TimeFormatting.shortDate(day.date))
                            .font(.subheadline.weight(day.isToday ? .bold : .medium))
                        Text(day.isSaturday
                             ? (day.isThirdSaturday
                                ? (day.isFullDaySaturday ? "3rd Sat (1.0)" : "3rd Sat (0.5)")
                                : (day.isFullDaySaturday ? "Saturday (1.0)" : "Saturday (0.5)"))
                             : (day.isToday ? "Today" : "Weekday"))
                            .font(.caption2)
                            .foregroundStyle(day.isFullDaySaturday ? AnyShapeStyle(Color.blue) : AnyShapeStyle(.secondary))
                    }
                    Spacer()
                    dayBadge(day)
                    Menu {
                        if day.isFuture || day.isToday {
                            Button("Clear Planned Leave") { payStore.setPlannedOverride(.none, for: day.dateString) }
                            Button("Plan Full Leave (-\((!day.isSaturday || day.isFullDaySaturday) ? "1.0" : "0.5"))") { payStore.setPlannedOverride(.plannedFullLeave, for: day.dateString) }
                            if !day.isSaturday || day.isFullDaySaturday {
                                Button("Plan Half-Day Leave (-0.5)") { payStore.setPlannedOverride(.plannedHalfLeave, for: day.dateString) }
                            }
                        }
                        if (!day.isSaturday || day.isFullDaySaturday) && !day.isFuture,
                           let rec = day.portalRecord, rec.status == .present {
                            let isHalf = payStore.halfDayDates.contains(day.dateString)
                            Button(isHalf ? "Credit as Full Day (1.0)" : "Credit as Half-Day (0.5)") {
                                payStore.toggleHalfDayCredit(dateString: day.dateString)
                            }
                        }
                        if day.isSaturday {
                            let nextFull = !day.isFullDaySaturday
                            Button(day.isFullDaySaturday ? "Revert Saturday to Half-Day (0.5)" : "Convert Saturday to Full Day (1.0)") {
                                store.setSaturdayFullDay(nextFull, for: day.dateString)
                                payStore.syncDayModeOverrides(store.dayModeOverrides)
                                payStore.markWorkingThirdSatForFullDay(nextFull, dateString: day.dateString)
                            }
                        }
                        if day.isThirdSaturday {
                            let isWorking = payStore.thirdSatOverrides[day.dateString] ?? HolidayCatalog.officialWorkingThirdSaturdays.contains(day.dateString)
                            Button(isWorking ? "Set 3rd Sat Off" : "Mark 3rd Sat Working (0.5)") {
                                payStore.toggleThirdSaturdayWorking(dateString: day.dateString)
                            }
                        }
                        if !Calendar.ist.isDateInWeekend(day.date) || day.isSaturday {
                            if let existing = payStore.holidays.first(where: { $0.dateString == day.dateString }) {
                                if !existing.kind.isGuaranteed {
                                    Button(existing.isEnabled ? "Remove Holiday" : "Mark as Holiday") {
                                        payStore.toggleHoliday(dateString: day.dateString)
                                    }
                                }
                            } else {
                                Button("Mark as Holiday") {
                                    payStore.addCustomHoliday(date: day.date, name: "Campus / Local Holiday")
                                }
                            }
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(10)
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 10))
            }
        }
    }

    @ViewBuilder
    private func dayBadge(_ day: PayPeriodDaySummary) -> some View {
        switch day.classification {
        case .sunday:
            Text("Sunday").font(.caption).foregroundStyle(.secondary)
        case .holiday(let name, let locked):
            Text(locked ? "\(name) 🔒" : name).font(.caption).foregroundStyle(.indigo)
        case .thirdSaturdayOff:
            Text("3rd Sat Off").font(.caption).foregroundStyle(.secondary)
        case .present(let earned, let full, _):
            Text("+\(fmt(earned))/\(fmt(full))").font(.caption.weight(.bold)).foregroundStyle(.green)
        case .absent(let missed, _):
            Text("Absent (-\(fmt(missed)))").font(.caption.weight(.bold)).foregroundStyle(.red)
        case .upcomingWorkday(let weight, let planned):
            Text(planned > 0 ? "Planned -\(fmt(planned))" : "Work (\(fmt(weight)))")
                .font(.caption)
                .foregroundStyle(planned > 0 ? .orange : .secondary)
        }
    }

    private func fmt(_ v: Double) -> String {
        if abs(v - v.rounded()) < 0.01 { return String(format: "%.0f", v) }
        if abs(v * 2 - (v * 2).rounded()) < 0.01 { return String(format: "%.1f", v) }
        return String(format: "%.2f", v)
    }
}

private struct iOSHolidaysSheet: View {
    @Bindable var payStore: PayPeriodStore
    @Environment(\.dismiss) private var dismiss
    @State private var newDate = Date()
    @State private var newName = ""

    var body: some View {
        NavigationStack {
            List {
                Section("Add Custom Holiday") {
                    DatePicker("Date", selection: $newDate, displayedComponents: .date)
                    TextField("Holiday Name (e.g. DM Holiday)", text: $newName)
                    Button("Add Holiday") {
                        payStore.addCustomHoliday(date: newDate, name: newName)
                        newName = ""
                    }
                    .disabled(newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                Section("Holidays in Pay Period") {
                    ForEach(payStore.holidaysInSelectedPeriod) { item in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(item.name).font(.subheadline)
                                Text("\(item.dateString) • \(item.kind.label)").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if item.kind.isGuaranteed {
                                Image(systemName: "lock.fill").foregroundStyle(.green)
                            } else {
                                Toggle("", isOn: Binding(
                                    get: { item.isEnabled },
                                    set: { _ in payStore.toggleHoliday(dateString: item.dateString) }
                                ))
                                .labelsHidden()
                            }
                        }
                    }
                }
            }
            .navigationTitle("Holidays")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
