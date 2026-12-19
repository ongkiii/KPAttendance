import SwiftUI
import UIKit
import Charts
import KPAttendanceCore

struct iOSTodayView: View {
    @Bindable var store: AttendanceStore
    @Bindable var payStore: PayPeriodStore
    @Bindable var liveActivity: LiveActivityManager

    @State private var showRulesSheet = false
    @State private var showESProSheet = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    if store.isUsingFallbackData {
                        HStack(spacing: 8) {
                            Image(systemName: "arrow.triangle.branch")
                                .foregroundStyle(.blue)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("ESPro Secondary Backup Active")
                                    .font(.caption.weight(.semibold))
                                Text(store.fallbackStatusMessage ?? "Showing ESPro backup while KnowledgePro is unavailable.")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                if let secs = store.retryCountdownSeconds {
                                    Text(secs > 0 ? "Retrying KP in \(secs)s…" : "Retrying KP now…")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .monospacedDigit()
                                }
                            }
                            Spacer()
                            Button("Retry KP") {
                                Task { await store.refreshAll() }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                        .padding(12)
                        .background(Color.blue.opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
                    }

                    if let error = store.errorMessage {
                        HStack(spacing: 8) {
                            Image(systemName: store.retryCountdownSeconds != nil ? "arrow.triangle.2.circlepath" : "exclamationmark.triangle.fill")
                                .foregroundStyle(store.retryCountdownSeconds != nil ? .orange : .red)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(error)
                                    .font(.caption)
                                if let secs = store.retryCountdownSeconds {
                                    Text(secs > 0 ? "Retrying automatically in \(secs)s…" : "Retrying now…")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .monospacedDigit()
                                }
                                if !store.hasESProBackupSession || store.esproNeedsReauthentication || error.localizedCaseInsensitiveContains("espro") {
                                    Button(store.hasESProBackupSession ? "Reconnect ESPro Backup" : "Connect ESPro Backup") {
                                        showESProSheet = true
                                    }
                                    .font(.caption2.weight(.semibold))
                                }
                            }
                            Spacer()
                            Button(store.retryCountdownSeconds != nil ? "Now" : "Retry") {
                                Task { await store.refreshAll() }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                        .padding(12)
                        .background((store.retryCountdownSeconds != nil ? Color.orange : Color.red).opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
                    }

                    todayCard
                    kpiGrid
                    weeklyHoursChart
                }
                .padding(16)
            }
            .refreshable {
                await store.refreshAll()
                await syncLiveActivityIfNeeded()
            }
            .navigationTitle("Today")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        showRulesSheet = true
                    } label: {
                        Image(systemName: "info.circle")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task {
                            await store.refreshAll()
                            await syncLiveActivityIfNeeded()
                        }
                    } label: {
                        if store.isLoading {
                            ProgressView()
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                    }
                    .disabled(store.isLoading)
                }
            }
            .sheet(isPresented: $showRulesSheet) {
                iOSRulesSheet(policy: $store.policy)
            }
            .sheet(isPresented: $showESProSheet) {
                iOSESProSignInSheet(store: store)
            }
        }
    }

    @ViewBuilder
    private var todayCard: some View {
        if let today = store.todayRecord {
            let todayMode = store.mode(for: today)
            let target = store.policy.targetSeconds(for: today.date, mode: todayMode)
            let worked = today.workedDuration(at: store.now, policy: store.policy, mode: todayMode)
            let progress = target > 0 ? min(max(worked / target, 0), 1) : 1.0
            let met = today.meetsTarget(policy: store.policy, mode: todayMode, at: store.now)
            let tint: Color = met ? .green : (today.status == .absent ? .red : .orange)
            let isSat = store.policy.isSaturday(today.date)
            let isSun = store.policy.isSunday(today.date)

            VStack(spacing: 14) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(TimeFormatting.fullDate(today.date))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Text(isSat
                             ? (todayMode == .fullDay
                                ? "Saturday Full Day • Min \(TimeFormatting.hoursMinutes(target))"
                                : "Saturday • Min \(TimeFormatting.hoursMinutes(target))")
                             : "\(todayMode.shortLabel) • Min \(TimeFormatting.hoursMinutes(target))")
                            .font(.subheadline.weight(.semibold))
                    }
                    Spacer()

                    Button {
                        store.policy.winterTimingsEnabled.toggle()
                    } label: {
                        Label(store.policy.winterTimingsEnabled ? "Winter +1h" : "Regular", systemImage: store.policy.winterTimingsEnabled ? "snowflake" : "sun.max")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .tint(store.policy.winterTimingsEnabled ? .cyan : .secondary)
                }

                HStack(spacing: 18) {
                    ZStack {
                        Circle()
                            .stroke(Color.primary.opacity(0.08), lineWidth: 10)
                        Circle()
                            .trim(from: 0, to: progress)
                            .stroke(tint, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                        Text("\(Int((progress * 100).rounded()))%")
                            .font(.headline.weight(.bold).monospacedDigit())
                    }
                    .frame(width: 84, height: 84)

                    VStack(alignment: .leading, spacing: 4) {
                        if today.inDate != nil {
                            Text(TimeFormatting.hms(worked))
                                .font(.system(size: 32, weight: .bold, design: .rounded).monospacedDigit())

                            if let inD = today.inDate {
                                if today.isClampedToCountingFloor(policy: store.policy, mode: todayMode),
                                   let eff = today.effectiveCountingStartDate(policy: store.policy, mode: todayMode) {
                                    Text("In: \(TimeFormatting.timeOfDay12h(inD)) (counts \(TimeFormatting.timeOfDay12h(eff)))")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                } else {
                                    Text("In: \(TimeFormatting.timeOfDay12h(inD))")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }

                            if let outD = today.outDate {
                                Text("Out: \(TimeFormatting.timeOfDay12h(outD))")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            } else if let targetOut = today.targetPunchOutDate(policy: store.policy, mode: todayMode) {
                                let delta = worked - target
                                Text(delta >= 0
                                     ? "Target met (+\(TimeFormatting.hoursMinutes(delta)))"
                                     : "Target Out: \(TimeFormatting.timeOfDay12h(targetOut)) (\(TimeFormatting.hoursMinutes(-delta)) left)")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(tint)
                            }
                        } else {
                            Text(today.status.label)
                                .font(.title2.weight(.bold))
                        }
                    }
                    Spacer()
                }

                let selectableModes = store.policy.availableModes(for: today.date)
                if !selectableModes.isEmpty && today.inDate != nil {
                    Picker("Day Mode", selection: Binding(
                        get: { todayMode },
                        set: { store.setMode($0, for: today) }
                    )) {
                        ForEach(selectableModes) { mode in
                            Text(mode.label(for: today.date, policy: store.policy)).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                if today.status == .inProgress && today.inDate != nil {
                    HStack {
                        Button {
                            Task {
                                if liveActivity.isActivityActive {
                                    await liveActivity.endAll()
                                } else {
                                    await liveActivity.startOrUpdate(
                                        for: today,
                                        profile: store.snapshot?.profile,
                                        policy: store.policy,
                                        mode: todayMode,
                                        payPeriodEval: payStore.evaluation
                                    )
                                }
                            }
                        } label: {
                            Label(
                                liveActivity.isActivityActive ? "Stop Live Activity" : "Start Live Activity",
                                systemImage: liveActivity.isActivityActive ? "stop.circle.fill" : "waveform.path.ecg"
                            )
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(liveActivity.isActivityActive ? .secondary : .blue)
                    }

                    if let msg = liveActivity.statusMessage {
                        Text(msg)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(16)
            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16))
        } else {
            VStack(spacing: 8) {
                Image(systemName: "clock")
                    .font(.title2)
                    .foregroundStyle(.secondary)
                Text(store.isLoading ? "Syncing today's attendance…" : "No punch posted for today yet.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(24)
            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16))
        }
    }

    private var kpiGrid: some View {
        let stats = store.stats
        let cols = [GridItem(.flexible()), GridItem(.flexible())]
        return LazyVGrid(columns: cols, spacing: 12) {
            iOSKPICard(
                title: "Month Worked",
                value: TimeFormatting.hoursMinutes(stats.totalWorkedSeconds),
                subtitle: "\(stats.presentDays) Present • \(stats.absentDays) Absent"
            )
            iOSKPICard(
                title: "Target Balance",
                value: TimeFormatting.signedHoursMinutes(stats.netBalanceSeconds),
                subtitle: "\(stats.targetMetDays)/\(stats.trackedWorkdays) target met"
            )
        }
    }

    private var weeklyHoursChart: some View {
        let recent = Array(
            store.activeDays
                .filter { $0.inDate != nil }
                .prefix(7)
                .reversed()
        )
        return VStack(alignment: .leading, spacing: 10) {
            Text("Recent Workdays")
                .font(.headline)
            if recent.isEmpty {
                Text("Pull down to refresh attendance data.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Chart(recent) { day in
                    let m = store.mode(for: day)
                    let hrs = day.workedDuration(at: store.now, policy: store.policy, mode: m) / 3600.0
                    let met = day.meetsTarget(policy: store.policy, mode: m, at: store.now)
                    BarMark(
                        x: .value("Date", TimeFormatting.shortDate(day.date)),
                        y: .value("Hours", hrs)
                    )
                    .foregroundStyle(met ? Color.green : Color.orange)
                    .cornerRadius(4)
                }
                .frame(height: 170)
            }
        }
        .padding(16)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16))
    }

    private func syncLiveActivityIfNeeded() async {
        store.publishWidgetSnapshot(payPeriodEvaluation: payStore.evaluation)
        liveActivity.syncWidgets()
        if let today = store.todayRecord, today.status == .inProgress {
            await liveActivity.startOrUpdate(
                for: today,
                profile: store.snapshot?.profile,
                policy: store.policy,
                mode: store.mode(for: today),
                payPeriodEval: payStore.evaluation
            )
        } else if liveActivity.isActivityActive {
            await liveActivity.endAll()
        }
    }
}

private struct iOSKPICard: View {
    let title: String
    let value: String
    let subtitle: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.title3.weight(.bold).monospacedDigit())
            Text(subtitle)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
    }
}

private struct iOSRulesSheet: View {
    @Binding var policy: SchedulePolicy
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Toggle("Winter Timings (+1 hr • Christ NCR only)", isOn: $policy.winterTimingsEnabled)
                Section("Weekday (Mon–Fri)") {
                    Text("Full Day: \(TimeFormatting.hms(policy.weekdayTargetSeconds)) hours. Sign-In: \(policy.morningStartDisplay) – \(policy.morningCutoffDisplay), Out: \(policy.fullDayOutWindowDisplay).")
                    Text("Forenoon Half-Day: \(TimeFormatting.hms(policy.halfDayTargetSeconds)) hours from \(policy.morningStartDisplay).")
                    Text("Afternoon Half-Day: \(TimeFormatting.hms(policy.halfDayTargetSeconds)) hours starting \(policy.afternoonStartDisplay).")
                }
                Section("Saturday") {
                    Text("Half-day forenoon: \(TimeFormatting.hms(policy.saturdayTargetSeconds)) hours, sign-in \(policy.morningStartDisplay) – \(policy.morningCutoffDisplay) (or switch to Full Day in Logs).")
                }
            }
            .navigationTitle("Attendance Rules")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
