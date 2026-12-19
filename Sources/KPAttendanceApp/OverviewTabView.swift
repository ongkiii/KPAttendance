import SwiftUI
import AppKit
import Charts
import KPAttendanceCore

struct OverviewTabView: View {
    @Bindable var store: AttendanceStore
    @State private var showESProSheet = false

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                if store.isUsingFallbackData {
                    FallbackBannerView(
                        message: store.fallbackStatusMessage ?? "Showing secondary ESPro backup data.",
                        retryCountdownSeconds: store.retryCountdownSeconds,
                        retryKPAction: { Task { await store.refreshAll() } }
                    )
                }

                if let error = store.errorMessage {
                    let esproFailed = error.localizedCaseInsensitiveContains("espro")
                    let showESProButton = !store.hasESProBackupSession || store.esproNeedsReauthentication || esproFailed
                    ErrorBannerView(
                        message: error,
                        isSingleSessionConflict: store.isSingleSessionConflict,
                        retryCountdownSeconds: store.retryCountdownSeconds,
                        connectESProLabel: showESProButton
                            ? (store.hasESProBackupSession ? "Reconnect ESPro" : "Connect ESPro Backup")
                            : nil,
                        connectESProAction: showESProButton
                            ? { showESProSheet = true }
                            : nil,
                        retryAction: { Task { await store.refreshAll() } }
                    )
                }

                if store.isViewingCurrentMonth {
                    TodayHeroCard(store: store)
                }

                kpiGrid

                recentHoursChartCard

                recentEntriesPreviewCard
            }
            .padding(22)
        }
        .sheet(isPresented: $showESProSheet) {
            ESProWebSignInSheet(store: store)
        }
    }

    private var kpiGrid: some View {
        let stats = store.stats
        let columns = [GridItem(.adaptive(minimum: 200, maximum: 320), spacing: 14)]

        return LazyVGrid(columns: columns, spacing: 14) {
            KPICard(
                title: "Total Worked",
                value: TimeFormatting.hoursMinutes(stats.totalWorkedSeconds),
                subtitle: stats.averageDailyWorkedSeconds.map {
                    "Avg \(TimeFormatting.hoursMinutes($0)) / workday"
                } ?? "No tracked workdays",
                icon: "clock.fill",
                tint: .accentColor
            )

            let net = stats.netBalanceSeconds
            KPICard(
                title: "Target Balance",
                value: TimeFormatting.signedHoursMinutes(net),
                subtitle: "Target \(TimeFormatting.hoursMinutes(stats.totalTargetSeconds)) (\(stats.targetMetDays)/\(stats.trackedWorkdays) met)",
                icon: net >= 0 ? "arrow.up.right.circle.fill" : "arrow.down.right.circle.fill",
                tint: net >= 0 ? AppTheme.metColor : AppTheme.deficitColor
            )

            KPICard(
                title: "Attendance",
                value: "\(stats.presentDays) Present",
                subtitle: "\(stats.absentDays) Absent • \(stats.holidaysAndSundays) Off days",
                icon: "checkmark.seal.fill",
                tint: AppTheme.metColor
            )

            let avgIn = stats.averageInSecondsFromMidnight.map { formatMidnightOffset($0) } ?? "—"
            let avgOut = stats.averageOutSecondsFromMidnight.map { formatMidnightOffset($0) } ?? "—"
            KPICard(
                title: "Typical Timings",
                value: avgIn,
                subtitle: "Avg punch-out: \(avgOut)",
                icon: "sun.horizon.fill",
                tint: AppTheme.activeColor
            )
        }
    }

    private var recentHoursChartCard: some View {
        let workdays = Array(
            store.activeDays
                .filter { $0.inDate != nil || $0.status == .absent }
                .prefix(14)
                .reversed()
        )

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Daily Hours vs Minimum Target")
                        .font(.headline)
                    Text("Weekdays require \(TimeFormatting.hoursMinutes(store.policy.weekdayTargetSeconds)) • Saturdays require \(TimeFormatting.hoursMinutes(store.policy.saturdayTargetSeconds))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                HStack(spacing: 12) {
                    LegendDot(color: AppTheme.metColor, label: "Target Met")
                    LegendDot(color: AppTheme.activeColor, label: "Active / Short")
                    LegendDot(color: AppTheme.deficitColor, label: "Absent / Partial")
                }
            }

            if workdays.isEmpty {
                ContentUnavailableView(
                    "No Workday Punches",
                    systemImage: "chart.bar",
                    description: Text("No punch records found for this month yet.")
                )
                .frame(height: 210)
            } else {
                Chart {
                    ForEach(workdays) { day in
                        let dayMode = store.mode(for: day)
                        let hours = day.workedDuration(at: store.now, policy: store.policy, mode: dayMode) / 3600.0
                        let targetHours = store.policy.targetSeconds(for: day.date, mode: dayMode) / 3600.0
                        let barColor = day.badgeColor(policy: store.policy, mode: dayMode, at: store.now)

                        BarMark(
                            x: .value("Date", TimeFormatting.shortDate(day.date)),
                            y: .value("Hours", hours)
                        )
                        .foregroundStyle(barColor.gradient)
                        .cornerRadius(5)
                        .annotation(position: .top, spacing: 4) {
                            if hours > 0 {
                                Text(String(format: "%.1fh", hours))
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }

                        if targetHours > 0 {
                            PointMark(
                                x: .value("Date", TimeFormatting.shortDate(day.date)),
                                y: .value("Target", targetHours)
                            )
                            .symbol(.diamond)
                            .foregroundStyle(.primary.opacity(0.65))
                            .symbolSize(42)
                        }
                    }

                    RuleMark(y: .value("Weekday Min", store.policy.weekdayTargetSeconds / 3600.0))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [5, 4]))
                        .foregroundStyle(Color.secondary.opacity(0.55))

                    RuleMark(y: .value("Saturday Min", store.policy.saturdayTargetSeconds / 3600.0))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 4]))
                        .foregroundStyle(AppTheme.offDayColor.opacity(0.6))
                }
                .chartYAxisLabel("Hours")
                .chartYAxis {
                    AxisMarks(position: .leading)
                }
                .frame(height: 230)
            }
        }
        .surfaceCard()
    }

    private var recentEntriesPreviewCard: some View {
        let previewDays = Array(store.activeDays.prefix(7))

        return VStack(alignment: .leading, spacing: 12) {
            Text("Latest Entries")
                .font(.headline)

            if previewDays.isEmpty {
                Text("No entries loaded for this period.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 8)
            } else {
                VStack(spacing: 6) {
                    ForEach(previewDays) { day in
                        DaySummaryRow(
                            day: day,
                            policy: store.policy,
                            mode: store.mode(for: day),
                            now: store.now
                        )
                    }
                }
            }
        }
        .surfaceCard()
    }

    private func formatMidnightOffset(_ seconds: TimeInterval) -> String {
        let start = Calendar.ist.startOfDay(for: store.now)
        return TimeFormatting.timeOfDay12h(start.addingTimeInterval(seconds))
    }
}

private struct TodayHeroCard: View {
    @Bindable var store: AttendanceStore

    var body: some View {
        Group {
            if let today = store.todayRecord {
                let todayMode = store.mode(for: today)
                let target = store.policy.targetSeconds(for: today.date, mode: todayMode)
                let worked = today.workedDuration(at: store.now, policy: store.policy, mode: todayMode)
                let progress = target > 0 ? worked / target : 1.0
                let tint = today.badgeColor(policy: store.policy, mode: todayMode, at: store.now)
                let isSaturday = store.policy.isSaturday(today.date)
                let isSunday = store.policy.isSunday(today.date)

                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 24) {
                        ZStack {
                            CircularProgressRing(progress: progress, lineWidth: 11, tint: tint)
                                .frame(width: 108, height: 108)

                            VStack(spacing: 2) {
                                if target > 0 {
                                    Text("\(Int((min(progress, 1.0) * 100).rounded()))%")
                                        .font(.title2.weight(.bold).monospacedDigit())
                                    Text("of \(TimeFormatting.hoursMinutes(target))")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                } else {
                                    Image(systemName: "moon.stars.fill")
                                        .font(.title2)
                                        .foregroundStyle(tint)
                                    Text(today.status.label)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }

                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 8) {
                                Text("Today — \(TimeFormatting.fullDate(today.date))")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                StatusPill(text: today.status.label, color: tint)
                                if target > 0 {
                                    StatusPill(
                                        text: isSaturday
                                            ? (todayMode == .fullDay
                                                ? "Saturday Full Day • \(TimeFormatting.hoursMinutes(target))"
                                                : "Saturday • \(TimeFormatting.hoursMinutes(target))")
                                            : "\(todayMode.shortLabel) • \(TimeFormatting.hoursMinutes(target))",
                                        color: isSaturday && todayMode == .fullDay ? .blue : .accentColor
                                    )
                                }
                                if today.isAfterMorningCutoff(policy: store.policy, mode: todayMode) {
                                    StatusPill(text: "After \(store.policy.morningCutoffDisplay)", color: .secondary)
                                }

                                Toggle(isOn: $store.policy.winterTimingsEnabled) {
                                    Label(
                                        store.policy.winterTimingsEnabled ? "Winter (+1h)" : "Regular",
                                        systemImage: store.policy.winterTimingsEnabled ? "snowflake" : "sun.max"
                                    )
                                    .font(.caption.weight(.semibold))
                                }
                                .toggleStyle(.button)
                                .controlSize(.small)
                                .tint(store.policy.winterTimingsEnabled ? .cyan : .secondary)
                                .help("Toggle Christ NCR Winter Timings (+1 hr: currently \(store.policy.morningStartDisplay)–\(store.policy.morningCutoffDisplay), Afternoon \(store.policy.afternoonStartDisplay))")
                            }

                            if today.inDate != nil {
                                Text(TimeFormatting.hms(worked))
                                    .font(.system(size: 38, weight: .bold, design: .rounded).monospacedDigit())

                                HStack(spacing: 18) {
                                    if let inDate = today.inDate {
                                        if today.isClampedToCountingFloor(policy: store.policy, mode: todayMode),
                                           let effectiveStart = today.effectiveCountingStartDate(policy: store.policy, mode: todayMode) {
                                            Label(
                                                "In: \(TimeFormatting.timeOfDay12h(inDate)) (counts \(TimeFormatting.timeOfDay12h(effectiveStart)))",
                                                systemImage: "arrow.right.circle.fill"
                                            )
                                            .font(.subheadline.weight(.medium))
                                        } else {
                                            Label("In: \(TimeFormatting.timeOfDay12h(inDate))", systemImage: "arrow.right.circle.fill")
                                                .font(.subheadline.weight(.medium))
                                        }
                                    }

                                    if let outDate = today.outDate {
                                        Label("Out: \(TimeFormatting.timeOfDay12h(outDate))", systemImage: "arrow.left.circle.fill")
                                            .font(.subheadline.weight(.medium))
                                    } else if let targetOut = today.targetPunchOutDate(policy: store.policy, mode: todayMode) {
                                        Label("Min Punch-Out: \(TimeFormatting.timeOfDay12h(targetOut))", systemImage: "flag.checkered")
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(tint)
                                    }
                                }
                            } else {
                                Text(today.status.label)
                                    .font(.title.weight(.bold))
                            }
                        }

                        Spacer()

                        if target > 0 && today.inDate != nil {
                            let delta = worked - target
                            VStack(alignment: .trailing, spacing: 6) {
                                Text(delta >= 0 ? "SURPLUS" : "REMAINING")
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(.secondary)
                                Text(delta >= 0 ? "+\(TimeFormatting.hms(delta))" : TimeFormatting.hms(-delta))
                                    .font(.title2.weight(.bold).monospacedDigit())
                                    .foregroundStyle(delta >= 0 ? AppTheme.metColor : tint)
                                Text(delta >= 0 ? "Minimum met!" : "Until \(TimeFormatting.hoursMinutes(target))")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .padding(14)
                            .background(tint.opacity(0.09), in: RoundedRectangle(cornerRadius: 12))
                        }
                    }

                    let selectableModes = store.policy.availableModes(for: today.date)
                    if !selectableModes.isEmpty && today.inDate != nil {
                        HStack(spacing: 12) {
                            Text("Day Type:")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                            Picker("Day Type", selection: Binding(
                                get: { todayMode },
                                set: { store.setMode($0, for: today) }
                            )) {
                                ForEach(selectableModes) { mode in
                                    Text(mode.label(for: today.date, policy: store.policy)).tag(mode)
                                }
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            .frame(maxWidth: selectableModes.count == 2 ? 250 : 340)

                            if todayMode == .afternoonHalfDay {
                                Text("Afternoon counting starts \(store.policy.afternoonStartDisplay)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            } else if isSaturday && todayMode == .fullDay {
                                Text("Saturday converted to \(TimeFormatting.compactHoursMinutes(store.policy.weekdayTargetSeconds)) working day")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                        }
                    }
                }
                .surfaceCard(cornerRadius: 18, padding: 20)
            } else {
                HStack(spacing: 14) {
                    Image(systemName: "clock.badge.questionmark")
                        .font(.title2)
                        .foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Today — \(TimeFormatting.fullDate(store.now))")
                            .font(.headline)
                        Text(store.isLoading ? "Syncing today's attendance from KnowledgePro…" : "No punch recorded for today yet.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .surfaceCard(cornerRadius: 18, padding: 18)
            }
        }
    }
}

private struct KPICard: View {
    let title: String
    let value: String
    let subtitle: String
    let icon: String
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Image(systemName: icon)
                    .foregroundStyle(tint)
            }

            Text(value)
                .font(.title2.weight(.bold).monospacedDigit())
                .lineLimit(1)

            Text(subtitle)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .surfaceCard(cornerRadius: 14, padding: 16)
    }
}

struct DaySummaryRow: View {
    let day: AttendanceDay
    let policy: SchedulePolicy
    var mode: DayScheduleMode = .standard
    let now: Date
    var onSelectMode: ((DayScheduleMode) -> Void)? = nil

    var body: some View {
        let tint = day.badgeColor(policy: policy, mode: mode, at: now)
        let target = policy.targetSeconds(for: day.date, mode: mode)
        let delta = day.deltaSeconds(policy: policy, mode: mode, at: now)
        let isSaturday = policy.isSaturday(day.date)
        let selectableModes = onSelectMode != nil ? policy.availableModes(for: day.date) : []

        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(TimeFormatting.shortDate(day.date))
                    .font(.subheadline.weight(.medium).monospacedDigit())
                if isSaturday && mode == .fullDay {
                    Text("Full Day")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.blue)
                } else if !isSaturday && mode != .standard {
                    Text(mode.shortLabel)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.blue)
                }
            }
            .frame(width: 96, alignment: .leading)

            Group {
                if let inDate = day.inDate {
                    let outText = day.outDate.map { TimeFormatting.timeOfDay12h($0) }
                        ?? (day.status == .inProgress ? "Active" : day.outTimeText)
                    Text("\(TimeFormatting.timeOfDay12h(inDate))  →  \(outText)")
                } else if day.status == .absent, let outDate = day.outDate {
                    Text("Missed In  →  \(TimeFormatting.timeOfDay12h(outDate))")
                } else {
                    Text(day.status.label)
                        .foregroundStyle(.secondary)
                }
            }
            .font(.subheadline.monospacedDigit())
            .frame(maxWidth: .infinity, alignment: .leading)

            if onSelectMode != nil && isSaturday {
                Button {
                    onSelectMode?(mode == .fullDay ? .standard : .fullDay)
                } label: {
                    Text(mode == .fullDay
                        ? "Full \(TimeFormatting.compactHoursMinutes(policy.weekdayTargetSeconds))"
                        : "Sat \(TimeFormatting.compactHoursMinutes(policy.saturdayTargetSeconds))")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(mode == .fullDay ? .blue : .secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(
                            (mode == .fullDay ? Color.blue.opacity(0.14) : Color.primary.opacity(0.06)),
                            in: Capsule()
                        )
                }
                .buttonStyle(.borderless)
                .help(mode == .fullDay ? "Revert Saturday back to default 4h" : "Convert Saturday to Full Day (7h)")
            }

            if target > 0 {
                Text("Min \(TimeFormatting.hoursMinutes(target))")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.tertiary)
                    .frame(width: 74, alignment: .trailing)
            } else {
                Spacer().frame(width: 74)
            }

            if day.inDate != nil {
                Text(TimeFormatting.hms(day.workedDuration(at: now, policy: policy, mode: mode)))
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .frame(width: 76, alignment: .trailing)
            } else {
                Text("—")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(width: 76, alignment: .trailing)
            }

            if let delta {
                Text(TimeFormatting.signedHoursMinutes(delta))
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(delta >= 0 ? AppTheme.metColor : AppTheme.deficitColor)
                    .frame(width: 70, alignment: .trailing)
            } else {
                Spacer().frame(width: 70)
            }

            StatusPill(text: day.status.label, color: tint)
                .frame(width: 80, alignment: .trailing)

            if onSelectMode != nil {
                if !selectableModes.isEmpty {
                    Menu {
                        ForEach(selectableModes) { m in
                            Button {
                                onSelectMode?(m)
                            } label: {
                                if m == mode {
                                    Label(m.label(for: day.date, policy: policy), systemImage: "checkmark")
                                } else {
                                    Text(m.label(for: day.date, policy: policy))
                                }
                            }
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .foregroundStyle(.secondary)
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .frame(width: 24, alignment: .trailing)
                } else {
                    Spacer().frame(width: 24)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 10))
        .contextMenu {
            if !selectableModes.isEmpty, let onSelectMode {
                ForEach(selectableModes) { m in
                    Button {
                        onSelectMode(m)
                    } label: {
                        if m == mode {
                            Label(m.label(for: day.date, policy: policy), systemImage: "checkmark")
                        } else {
                            Text(m.label(for: day.date, policy: policy))
                        }
                    }
                }
            }
        }
    }
}

struct LegendDot: View {
    let color: Color
    let label: String

    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(color)
                .frame(width: 8, height: 8)
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

struct FallbackBannerView: View {
    let message: String
    var retryCountdownSeconds: Int? = nil
    let retryKPAction: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "arrow.triangle.branch")
                .foregroundStyle(.blue)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text("ESPro Secondary Backup")
                        .font(.subheadline.weight(.semibold))
                    if let secs = retryCountdownSeconds {
                        Text(secs > 0 ? "• Retrying KP in \(secs)s" : "• Retrying KP now")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Retry KP", action: retryKPAction)
                .buttonStyle(.bordered)
                .controlSize(.small)
        }
        .padding(12)
        .background(Color.blue.opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
    }
}

struct ErrorBannerView: View {
    let message: String
    var isSingleSessionConflict: Bool = false
    var retryCountdownSeconds: Int? = nil
    var connectESProLabel: String? = nil
    var connectESProAction: (() -> Void)? = nil
    let retryAction: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: retryCountdownSeconds != nil ? "arrow.triangle.2.circlepath" : "exclamationmark.triangle.fill")
                .foregroundStyle(retryCountdownSeconds != nil ? AppTheme.activeColor : AppTheme.deficitColor)
            VStack(alignment: .leading, spacing: 2) {
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(.primary)
                if let secs = retryCountdownSeconds {
                    Text(secs > 0 ? "Retrying automatically in \(secs)s…" : "Retrying automatically now…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
            Spacer()
            if let connectESProAction, let connectESProLabel {
                Button(connectESProLabel, action: connectESProAction)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            }
            if isSingleSessionConflict {
                Button("End Browser Session") {
                    if let url = URL(string: "https://kp.christuniversity.in/KnowledgePro/LogoutAction.do?method=logout") {
                        NSWorkspace.shared.open(url)
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            Button(retryCountdownSeconds != nil ? "Retry Now" : "Retry", action: retryAction)
                .buttonStyle(.bordered)
                .controlSize(.small)
        }
        .padding(12)
        .background((retryCountdownSeconds != nil ? AppTheme.activeColor : AppTheme.deficitColor).opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
    }
}
