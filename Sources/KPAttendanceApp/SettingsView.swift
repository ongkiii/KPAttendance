import SwiftUI
import KPAttendanceCore

struct SettingsView: View {
    @Bindable var store: AttendanceStore
    @Bindable var payStore: PayPeriodStore
    var widgetController: DesktopWidgetController? = nil
    var embeddedInDashboard: Bool = false

    @State private var weekdayMinutes: Int = 420
    @State private var saturdayMinutes: Int = 240
    @State private var halfDayMinutes: Int = 240
    @State private var showESProSheet = false

    var body: some View {
        Form {
            Section("Workday Minimum Duration Rules") {
                Stepper(value: $weekdayMinutes, in: 60...720, step: 15) {
                    HStack {
                        Text("Monday – Friday Minimum")
                        Spacer()
                        Text(TimeFormatting.hoursMinutes(TimeInterval(weekdayMinutes * 60)))
                            .fontWeight(.semibold)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }
                .onChange(of: weekdayMinutes) { _, newValue in
                    store.policy.weekdayTargetSeconds = TimeInterval(newValue * 60)
                }

                Stepper(value: $saturdayMinutes, in: 60...720, step: 15) {
                    HStack {
                        Text("Saturday Minimum")
                        Spacer()
                        Text(TimeFormatting.hoursMinutes(TimeInterval(saturdayMinutes * 60)))
                            .fontWeight(.semibold)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }
                .onChange(of: saturdayMinutes) { _, newValue in
                    store.policy.saturdayTargetSeconds = TimeInterval(newValue * 60)
                }

                Stepper(value: $halfDayMinutes, in: 60...480, step: 15) {
                    HStack {
                        Text("Half-Day Minimum (Forenoon / Afternoon Leave)")
                        Spacer()
                        Text(TimeFormatting.hoursMinutes(TimeInterval(halfDayMinutes * 60)))
                            .fontWeight(.semibold)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }
                .onChange(of: halfDayMinutes) { _, newValue in
                    store.policy.halfDayTargetSeconds = TimeInterval(newValue * 60)
                }

                Toggle("Winter Timings (+1 hr • Christ NCR only)", isOn: $store.policy.winterTimingsEnabled)
                Text(store.policy.winterTimingsEnabled
                     ? "NCR Winter +1h active: Morning \(store.policy.morningStartDisplay) – \(store.policy.morningCutoffDisplay), full-day out \(store.policy.fullDayOutWindowDisplay), afternoon half-day \(store.policy.afternoonStartDisplay)."
                     : "Christ NCR campus only. Standard timings: Morning \(store.policy.morningStartDisplay) – \(store.policy.morningCutoffDisplay), full-day out \(store.policy.fullDayOutWindowDisplay), afternoon half-day \(store.policy.afternoonStartDisplay).")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Toggle("Enforce morning counting floor (\(store.policy.morningStartDisplay))", isOn: $store.policy.enforceMorningStartFloor)
                Text("Early punch-ins before \(store.policy.morningStartDisplay) begin counting at \(store.policy.morningStartDisplay) (afternoon half-day starts at \(store.policy.afternoonStartDisplay)).")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Button("Reset to Defaults (7h Mon–Fri, 4h Sat/Half-Day, 7:45 AM Start)") {
                    weekdayMinutes = 420
                    saturdayMinutes = 240
                    halfDayMinutes = 240
                    store.policy = .default
                }
            }

            Section("Campus Punch-In & Shift Timings (Base)") {
                DatePicker(
                    "Morning Punch-In Floor",
                    selection: baseTimeBinding(
                        get: { store.policy.morningStartMinutesFromMidnight },
                        set: { minutes in
                            let clamped = min(max(minutes, 300), 720)
                            store.policy.morningStartMinutesFromMidnight = clamped
                            if store.policy.morningCutoffMinutesFromMidnight < clamped {
                                store.policy.morningCutoffMinutesFromMidnight = clamped
                            }
                        }
                    ),
                    displayedComponents: .hourAndMinute
                )
                .environment(\.timeZone, .ist)

                DatePicker(
                    "Morning Flexi Cutoff",
                    selection: baseTimeBinding(
                        get: { store.policy.morningCutoffMinutesFromMidnight },
                        set: { minutes in
                            let minCutoff = store.policy.morningStartMinutesFromMidnight
                            store.policy.morningCutoffMinutesFromMidnight = min(max(minutes, minCutoff), 840)
                        }
                    ),
                    displayedComponents: .hourAndMinute
                )
                .environment(\.timeZone, .ist)

                DatePicker(
                    "Afternoon Half-Day Start",
                    selection: baseTimeBinding(
                        get: { store.policy.afternoonStartMinutesFromMidnight },
                        set: { minutes in
                            store.policy.afternoonStartMinutesFromMidnight = min(max(minutes, 600), 1080)
                        }
                    ),
                    displayedComponents: .hourAndMinute
                )
                .environment(\.timeZone, .ist)

                Text("Set your campus regular sign-in floor, flexi cutoff, and afternoon half-day start (IST). Enabling NCR Winter Timings adds +1 hr on top of these base times.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Pay Period Cycle Range (85% Target)") {
                Picker(
                    "Cycle Preset",
                    selection: Binding(
                        get: { payStore.cycleStartDay },
                        set: { newDay in
                            payStore.setCycleStartDay(newDay)
                            store.publishWidgetSnapshot(payPeriodEvaluation: payStore.evaluation)
                        }
                    )
                ) {
                    ForEach(PayPeriodCyclePreset.all) { preset in
                        Text("\(preset.title) • \(preset.subtitle)").tag(preset.startDay)
                    }
                    if !PayPeriodCyclePreset.all.contains(where: { $0.startDay == payStore.cycleStartDay }) {
                        Text("Custom: \(PayPeriodIdentifier.cycleRangeDisplay(forStartDay: payStore.cycleStartDay))")
                            .tag(payStore.cycleStartDay)
                    }
                }

                Picker(
                    "Custom Cycle Start Day",
                    selection: Binding(
                        get: { payStore.cycleStartDay },
                        set: { newDay in
                            payStore.setCycleStartDay(newDay)
                            store.publishWidgetSnapshot(payPeriodEvaluation: payStore.evaluation)
                        }
                    )
                ) {
                    ForEach(1...28, id: \.self) { day in
                        Text(PayPeriodIdentifier.cycleRangeDisplay(forStartDay: day)).tag(day)
                    }
                }

                Text("Active cycle: \(payStore.selectedPeriod.cycleRangeDisplay) (\(payStore.selectedPeriod.displayTitle)). Use 28th → 27th for Christ NCR or 21st → 20th for Bangalore (BGR).")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Toggle(
                    "Count 3 half-days as 1 full day",
                    isOn: Binding(
                        get: { payStore.threeHalfDaysEqualOneFull },
                        set: { enabled in
                            payStore.setThreeHalfDaysEqualOneFull(enabled)
                            store.publishWidgetSnapshot(payPeriodEvaluation: payStore.evaluation)
                        }
                    )
                )
                Text("When enabled, each half-day or working Saturday leave counts as 1/3 (0.33) of a full day instead of 0.5 (so 2 half-days ≈ 0.67, 3 half-days = 1.0).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Menu Bar & Sync") {
                Picker("Menu Bar Display", selection: $store.menuBarMode) {
                    ForEach(MenuBarDisplayMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }

                Picker("Auto-Refresh Interval", selection: $store.autoRefreshMinutes) {
                    Text("Every 5 minutes").tag(5)
                    Text("Every 10 minutes").tag(10)
                    Text("Every 15 minutes").tag(15)
                    Text("Every 30 minutes").tag(30)
                    Text("Manual only").tag(0)
                }

                Toggle("Notify when minimum daily hours are reached", isOn: $store.notificationsEnabled)

                Toggle("Release portal session after each sync", isOn: $store.releaseSessionAfterSync)
                Text("KnowledgePro allows only one login at a time. Keeping this enabled logs out immediately after fetching so your browser stays unblocked while the live timer keeps running.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if let widgetController {
                DesktopWidgetSettingsSection(widgetController: widgetController)
            }

            Section("KnowledgePro Account") {
                if store.hasSavedCredentials {
                    LabeledContent("Signed in as", value: store.savedUsername)
                    if let profile = store.snapshot?.profile, !profile.employeeId.isEmpty {
                        LabeledContent("Employee ID", value: profile.employeeId)
                    }
                    HStack {
                        Button("Release Portal Session Now") {
                            Task { await store.endPortalSession() }
                        }
                        Spacer()
                        Button("Sign Out & Clear Saved Login", role: .destructive) {
                            Task { await store.signOut() }
                        }
                    }
                } else {
                    Text("Not signed in. Open the dashboard to connect your KnowledgePro account.")
                        .foregroundStyle(.secondary)
                }
            }

            Section("ESPro Backup (Secondary Fallback)") {
                Toggle("Use ESPro automatically when KnowledgePro fails", isOn: $store.esproFallbackEnabled)

                LabeledContent("Status") {
                    if store.hasESProBackupSession {
                        if store.esproNeedsReauthentication {
                            Text("Session Expired — Reconnect")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.orange)
                        } else {
                            let label = store.esproUsername.isEmpty ? "Connected" : "Connected (\(store.esproUsername))"
                            Text(label)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.green)
                        }
                    } else {
                        Text("Not Connected")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Text("Strictly secondary: KnowledgePro always runs first and overwrites backup data whenever reachable. Uses encrypted local session tokens after interactive sign-in.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                HStack {
                    Button(store.hasESProBackupSession ? "Reconnect ESPro…" : "Connect ESPro Backup…") {
                        showESProSheet = true
                    }
                    Spacer()
                    if store.hasESProBackupSession {
                        Button("Disconnect ESPro", role: .destructive) {
                            store.clearESProSession()
                        }
                    }
                }
            }

            AboutUpdatesSection(updater: ReleaseUpdater.shared)
        }
        .formStyle(.grouped)
        .frame(maxWidth: embeddedInDashboard ? 720 : 520)
        .frame(minHeight: embeddedInDashboard ? nil : 460)
        .task {
            await ReleaseUpdater.shared.checkForUpdates()
        }
        .onAppear {
            weekdayMinutes = Int((store.policy.weekdayTargetSeconds / 60).rounded())
            saturdayMinutes = Int((store.policy.saturdayTargetSeconds / 60).rounded())
            halfDayMinutes = Int((store.policy.halfDayTargetSeconds / 60).rounded())
        }
        .sheet(isPresented: $showESProSheet) {
            ESProWebSignInSheet(store: store)
        }
    }

    private func baseTimeBinding(get: @escaping () -> Int, set: @escaping (Int) -> Void) -> Binding<Date> {
        Binding(
            get: {
                let total = get()
                let base = Calendar.ist.startOfDay(for: Date())
                return Calendar.ist.date(byAdding: .minute, value: total, to: base) ?? base
            },
            set: { date in
                let comps = Calendar.ist.dateComponents([.hour, .minute], from: date)
                let minutes = (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
                set(minutes)
            }
        )
    }
}

private struct AboutUpdatesSection: View {
    @Bindable var updater: ReleaseUpdater

    var body: some View {
        Section("About & Updates") {
            LabeledContent("Installed Version", value: AppMetadata.versionDisplayString)

            if let latest = updater.latestRelease {
                LabeledContent("Latest GitHub Release") {
                    HStack(spacing: 6) {
                        Text(latest.tagName)
                            .fontWeight(.semibold)
                            .foregroundStyle(updater.hasUpdateAvailable ? .orange : .green)
                        Text(updater.hasUpdateAvailable ? "• Update Available" : "• Up to date")
                            .font(.caption)
                            .foregroundStyle(updater.hasUpdateAvailable ? .orange : .secondary)
                    }
                }

                if !latest.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    DisclosureGroup("Release Changelog (\(latest.tagName))") {
                        Text(latest.body)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, 4)
                    }
                }
            } else if let error = updater.errorMessage {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 12) {
                Button {
                    Task { await updater.checkForUpdates(force: true) }
                } label: {
                    if updater.isChecking {
                        ProgressView().controlSize(.small)
                    } else {
                        Text("Check for Updates")
                    }
                }
                .disabled(updater.isChecking)

                if let macURL = updater.latestRelease?.macDownloadURL, updater.hasUpdateAvailable {
                    Link("Download macOS Build", destination: macURL)
                }

                Spacer()

                Link("Releases", destination: AppMetadata.releasesURL)
                Link("GitHub Repo", destination: AppMetadata.repoURL)
            }
        }
    }
}

private struct DesktopWidgetSettingsSection: View {
    @Bindable var widgetController: DesktopWidgetController

    var body: some View {
        Section("macOS Desktop Widget") {
            Toggle("Show Desktop Widget", isOn: $widgetController.isEnabled)

            if widgetController.isEnabled {
                Picker("Widget Size", selection: $widgetController.sizeMode) {
                    ForEach(DesktopWidgetSize.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)

                Picker("Window Layer", selection: $widgetController.layerMode) {
                    ForEach(DesktopWidgetLayer.allCases) { layer in
                        Text(layer.title).tag(layer)
                    }
                }

                HStack {
                    Text("Drag anywhere on your screen to reposition.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Reset Position") {
                        widgetController.resetPosition()
                    }
                    .controlSize(.small)
                }
            }
        }
    }
}
