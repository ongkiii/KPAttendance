import SwiftUI
import AppKit
import KPAttendanceCore

struct MenuBarPopoverView: View {
    @Bindable var store: AttendanceStore
    @Bindable var payStore: PayPeriodStore
    @Bindable var widgetController: DesktopWidgetController
    var onQuitApp: (() -> Void)? = nil
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 14) {
            headerSection

            if !store.hasSavedCredentials {
                unauthenticatedCard
            } else {
                todayCard
                recentDaysSection
            }

            if store.isUsingFallbackData {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.triangle.branch")
                        .foregroundStyle(.blue)
                    Text("ESPro Backup Active (KP unavailable)")
                        .font(.caption2)
                        .foregroundStyle(.blue)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(8)
                .background(Color.blue.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
            }

            if let error = store.errorMessage {
                let secs = store.retryCountdownSeconds
                HStack(spacing: 6) {
                    Image(systemName: secs != nil ? "arrow.triangle.2.circlepath" : "exclamationmark.circle.fill")
                        .foregroundStyle(secs != nil ? AppTheme.activeColor : AppTheme.deficitColor)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(error)
                            .font(.caption2)
                            .foregroundStyle(secs != nil ? AppTheme.activeColor : AppTheme.deficitColor)
                            .lineLimit(2)
                        if let secs {
                            Text(secs > 0 ? "Retrying automatically in \(secs)s…" : "Retrying now…")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(8)
                .background((secs != nil ? AppTheme.activeColor : AppTheme.deficitColor).opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
            }

            Divider()
            footerActions
        }
        .padding(14)
        .frame(width: 348)
    }

    private var headerSection: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("KP Attendance")
                    .font(.headline)
                if let profile = store.snapshot?.profile, !profile.employeeName.isEmpty {
                    Text("\(profile.employeeName.capitalized) • \(profile.employeeId)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                } else if !store.savedUsername.isEmpty {
                    Text(store.savedUsername)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer()

            if store.hasSavedCredentials {
                Button {
                    Task {
                        await store.refreshAll()
                        payStore.absorbCachedSnapshots()
                    }
                } label: {
                    if store.isLoading {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Image(systemName: "arrow.clockwise")
                            .font(.subheadline)
                    }
                }
                .buttonStyle(.borderless)
                .disabled(store.isLoading)
                .help("Sync with KnowledgePro")
            }
        }
    }

    private var unauthenticatedCard: some View {
        VStack(spacing: 10) {
            Image(systemName: "person.badge.key.fill")
                .font(.title2)
                .foregroundStyle(.secondary)
            Text("Sign in to track your live punch timings.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button("Open Sign In") {
                openDashboard()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 16)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12))
    }

    @ViewBuilder
    private var todayCard: some View {
        if let today = store.todayRecord {
            let todayMode = store.mode(for: today)
            let target = store.policy.targetSeconds(for: today.date, mode: todayMode)
            let worked = today.workedDuration(at: store.now, policy: store.policy, mode: todayMode)
            let progress = target > 0 ? worked / target : 1.0
            let tint = today.badgeColor(policy: store.policy, mode: todayMode, at: store.now)
            let isSaturday = store.policy.isSaturday(today.date)
            let isSunday = store.policy.isSunday(today.date)

            VStack(spacing: 10) {
                HStack(spacing: 14) {
                    ZStack {
                        CircularProgressRing(progress: progress, lineWidth: 7, tint: tint)
                            .frame(width: 66, height: 66)

                        if target > 0 {
                            Text("\(Int((min(progress, 1.0) * 100).rounded()))%")
                                .font(.caption.weight(.bold).monospacedDigit())
                        } else {
                            Image(systemName: "moon.stars.fill")
                                .foregroundStyle(tint)
                        }
                    }

                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text(isSaturday
                                 ? (todayMode == .fullDay
                                    ? "Saturday Full Day • Min \(TimeFormatting.hoursMinutes(target))"
                                    : "Saturday • Min \(TimeFormatting.hoursMinutes(target))")
                                 : (target > 0 ? "\(todayMode.shortLabel) • Min \(TimeFormatting.hoursMinutes(target))" : today.status.label))
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Spacer()
                            StatusPill(text: today.status.label, color: tint)
                        }

                        if today.inDate != nil {
                            Text(TimeFormatting.hms(worked))
                                .font(.system(size: 24, weight: .bold, design: .rounded).monospacedDigit())

                            HStack(spacing: 10) {
                                if let inDate = today.inDate {
                                    Label(TimeFormatting.timeOfDay12h(inDate), systemImage: "arrow.right.circle")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                if let outDate = today.outDate {
                                    Label(TimeFormatting.timeOfDay12h(outDate), systemImage: "arrow.left.circle")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                } else if let targetOut = today.targetPunchOutDate(policy: store.policy, mode: todayMode) {
                                    Label("Target \(TimeFormatting.timeOfDay12h(targetOut))", systemImage: "flag.checkered")
                                        .font(.caption2.weight(.medium))
                                        .foregroundStyle(tint)
                                }
                            }

                            if today.isClampedToCountingFloor(policy: store.policy, mode: todayMode),
                               let effectiveStart = today.effectiveCountingStartDate(policy: store.policy, mode: todayMode) {
                                Text("Counts from \(TimeFormatting.timeOfDay12h(effectiveStart))")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }

                            if target > 0 {
                                let delta = worked - target
                                Text(delta >= 0
                                     ? "Target reached (+\(TimeFormatting.hoursMinutes(delta)))"
                                     : "\(TimeFormatting.hoursMinutes(-delta)) remaining to minimum")
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(delta >= 0 ? AppTheme.metColor : tint)
                            }
                        } else {
                            Text(today.status.label)
                                .font(.title3.weight(.semibold))
                            Text(TimeFormatting.fullDate(today.date))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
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
                    .controlSize(.mini)
                    .labelsHidden()
                }

                HStack {
                    Toggle(isOn: $store.policy.winterTimingsEnabled) {
                        Label(
                            store.policy.winterTimingsEnabled
                                ? "Winter +1h (\(store.policy.morningStartDisplay)–\(store.policy.morningCutoffDisplay))"
                                : "Regular (\(store.policy.morningStartDisplay)–\(store.policy.morningCutoffDisplay))",
                            systemImage: store.policy.winterTimingsEnabled ? "snowflake" : "sun.max"
                        )
                        .font(.caption2.weight(.medium))
                    }
                    .toggleStyle(.button)
                    .controlSize(.mini)
                    .tint(store.policy.winterTimingsEnabled ? .cyan : .secondary)
                    Spacer()
                }
            }
            .padding(12)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12))
        } else {
            HStack {
                Image(systemName: "clock")
                    .foregroundStyle(.secondary)
                Text(store.isLoading ? "Fetching today's punch…" : "No record posted for today yet.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .padding(12)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12))
        }
    }

    @ViewBuilder
    private var recentDaysSection: some View {
        let recent = Array((store.currentMonthSnapshot?.days ?? store.activeDays).prefix(4))
        if !recent.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Recent Days")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    let net = store.stats.netBalanceSeconds
                    Text("Month Net: \(TimeFormatting.signedHoursMinutes(net))")
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(net >= 0 ? AppTheme.metColor : AppTheme.deficitColor)
                }

                VStack(spacing: 4) {
                    ForEach(recent) { day in
                        HStack(spacing: 8) {
                            Text(TimeFormatting.shortDate(day.date))
                                .font(.caption2.weight(.medium))
                                .frame(width: 78, alignment: .leading)

                            if let inD = day.inDate {
                                let outStr = day.outDate.map { TimeFormatting.timeOfDay12h($0) } ?? "Active"
                                Text("\(TimeFormatting.timeOfDay12h(inD)) – \(outStr)")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            } else {
                                Text(day.status.label)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }

                            Spacer()

                            if day.inDate != nil {
                                let dayMode = store.mode(for: day)
                                Text(TimeFormatting.hoursMinutes(day.workedDuration(at: store.now, policy: store.policy, mode: dayMode)))
                                    .font(.caption2.weight(.semibold).monospacedDigit())
                                    .foregroundStyle(day.badgeColor(policy: store.policy, mode: dayMode, at: store.now))
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 7))
                    }
                }
            }
        }
    }

    private var footerActions: some View {
        HStack {
            Button("Open Dashboard") {
                openDashboard()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)

            Spacer()

            Button {
                widgetController.isEnabled.toggle()
            } label: {
                Image(systemName: widgetController.isEnabled ? "square.grid.2x2.fill" : "square.grid.2x2")
                    .foregroundStyle(widgetController.isEnabled ? AppTheme.activeColor : .secondary)
            }
            .buttonStyle(.borderless)
            .help(widgetController.isEnabled ? "Hide Desktop Widget" : "Show Desktop Widget")

            Button {
                dismiss()
                NSApp.setActivationPolicy(.regular)
                NSApp.activate(ignoringOtherApps: true)
                openSettings()
            } label: {
                Image(systemName: "gearshape")
            }
            .buttonStyle(.borderless)
            .help("Settings")

            Button("Quit App") {
                dismiss()
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(60))
                    if let onQuitApp {
                        onQuitApp()
                    } else {
                        NSApp.terminate(nil)
                    }
                }
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .help("Quit KP Attendance completely (removes from Dock & Menu Bar)")
        }
    }

    private func openDashboard() {
        dismiss()
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        if let existing = NSApp.windows.first(where: { !($0 is NSPanel) && $0.styleMask.contains(.titled) && $0.title == "KP Attendance" }) {
            if existing.isMiniaturized {
                existing.deminiaturize(nil)
            }
            existing.makeKeyAndOrderFront(nil)
        } else {
            openWindow(id: "dashboard")
        }
    }
}
