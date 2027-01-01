import SwiftUI
import UIKit
import KPAttendanceCore

struct iOSSettingsView: View {
    @Bindable var store: AttendanceStore
    @Bindable var payStore: PayPeriodStore
    @State private var weekdayMin = 420
    @State private var satMin = 240
    @State private var halfDayMin = 240
    @State private var copiedFeatherURL = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Seasonal & Duration Rules") {
                    Toggle("Winter Timings (+1 hr • Christ NCR only)", isOn: $store.policy.winterTimingsEnabled)
                    Text(store.policy.winterTimingsEnabled
                         ? "NCR Winter +1h active: Morning \(store.policy.morningStartDisplay) – \(store.policy.morningCutoffDisplay) • Afternoon: \(store.policy.afternoonStartDisplay)"
                         : "Christ NCR only. Active: Morning \(store.policy.morningStartDisplay) – \(store.policy.morningCutoffDisplay) • Afternoon: \(store.policy.afternoonStartDisplay)")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Toggle("Enforce morning start floor (\(store.policy.morningStartDisplay))", isOn: $store.policy.enforceMorningStartFloor)

                    Stepper("Weekday Min: \(TimeFormatting.hoursMinutes(TimeInterval(weekdayMin * 60)))", value: $weekdayMin, in: 60...720, step: 15)
                        .onChange(of: weekdayMin) { _, v in store.policy.weekdayTargetSeconds = TimeInterval(v * 60) }

                    Stepper("Saturday Min: \(TimeFormatting.hoursMinutes(TimeInterval(satMin * 60)))", value: $satMin, in: 60...720, step: 15)
                        .onChange(of: satMin) { _, v in store.policy.saturdayTargetSeconds = TimeInterval(v * 60) }

                    Stepper("Half-Day Min: \(TimeFormatting.hoursMinutes(TimeInterval(halfDayMin * 60)))", value: $halfDayMin, in: 60...480, step: 15)
                        .onChange(of: halfDayMin) { _, v in store.policy.halfDayTargetSeconds = TimeInterval(v * 60) }

                    Button("Reset to Defaults (7h / 4h, 7:45 AM Start)") {
                        weekdayMin = 420
                        satMin = 240
                        halfDayMin = 240
                        store.policy = .default
                    }
                }

                Section("Campus Punch-In Timings (Base)") {
                    DatePicker(
                        "Morning Start Floor",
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

                    Text("Adjust base timings for your campus. NCR Winter Timings adds +1 hr on top of these times.")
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
                        "Custom Start Day",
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
                    Text("Each half-day or working Saturday leave counts as 1/3 (0.33) of a full day instead of 0.5 (2 half-days ≈ 0.67, 3 half-days = 1.0).")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section("Portal Sync & Notifications") {
                    Toggle("Release portal session after each sync", isOn: $store.releaseSessionAfterSync)
                    Toggle("Notify when minimum daily hours complete", isOn: $store.notificationsEnabled)
                }

                Section("Account") {
                    if store.hasSavedCredentials {
                        LabeledContent("Username", value: store.savedUsername)
                        Button("Release Portal Session Now") {
                            Task { await store.endPortalSession() }
                        }
                        Button("Sign Out & Clear Keychain", role: .destructive) {
                            Task { await store.signOut() }
                        }
                    }
                }

                iOSESProBackupSection(store: store)

                iOSWidgetSyncStatusSection(store: store)

                iOSAboutUpdatesSection(
                    updater: ReleaseUpdater.shared,
                    copiedFeatherURL: $copiedFeatherURL
                )
            }
            .navigationTitle("Settings")
            .task {
                await ReleaseUpdater.shared.checkForUpdates()
            }
            .onAppear {
                weekdayMin = Int((store.policy.weekdayTargetSeconds / 60).rounded())
                satMin = Int((store.policy.saturdayTargetSeconds / 60).rounded())
                halfDayMin = Int((store.policy.halfDayTargetSeconds / 60).rounded())
            }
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

private struct iOSESProBackupSection: View {
    @Bindable var store: AttendanceStore
    @State private var showSignInSheet = false

    var body: some View {
        Section("ESPro Backup (Secondary Fallback)") {
            Toggle("Use ESPro when KnowledgePro fails", isOn: $store.esproFallbackEnabled)

            LabeledContent("Backup Status") {
                if store.hasESProBackupSession {
                    if store.esproNeedsReauthentication {
                        Text("Expired — Reconnect")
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

            Text("KnowledgePro stays primary. ESPro is queried only if KP fails due to login locks or timeouts.")
                .font(.caption)
                .foregroundStyle(.secondary)

            Button(store.hasESProBackupSession ? "Reconnect ESPro Session" : "Connect ESPro Backup") {
                showSignInSheet = true
            }

            if store.hasESProBackupSession {
                Button("Disconnect ESPro Backup", role: .destructive) {
                    store.clearESProSession()
                }
            }
        }
        .sheet(isPresented: $showSignInSheet) {
            iOSESProSignInSheet(store: store)
        }
    }
}

private struct iOSWidgetSyncStatusSection: View {
    @Bindable var store: AttendanceStore
    @State private var diag = SharedWidgetStorage.diagnostics()
    @State private var isSyncing = false

    var body: some View {
        Section("Widget & Live Sync") {
            LabeledContent("Shared Storage") {
                Text(diag.containerAccessible ? "Active" : "Blocked")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(diag.containerAccessible ? .green : .orange)
            }

            LabeledContent("App Group", value: diag.resolvedGroupIdentifier)

            if let syncedAt = diag.snapshotSyncedAt {
                LabeledContent("Last Widget Push") {
                    Text(syncedAt.formatted(date: .omitted, time: .shortened))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }

            Text(diag.detailMessage)
                .font(.caption)
                .foregroundStyle(.secondary)

            Button {
                Task {
                    isSyncing = true
                    await store.refreshAll()
                    try? await Task.sleep(for: .milliseconds(150))
                    diag = SharedWidgetStorage.diagnostics()
                    isSyncing = false
                }
            } label: {
                HStack {
                    Text("Sync Attendance & Push to Widget")
                    Spacer()
                    if isSyncing {
                        ProgressView()
                    }
                }
            }
            .disabled(isSyncing || !store.hasSavedCredentials)
        }
        .onAppear {
            diag = SharedWidgetStorage.diagnostics()
        }
    }
}

private struct iOSAboutUpdatesSection: View {
    @Bindable var updater: ReleaseUpdater
    @Binding var copiedFeatherURL: Bool

    var body: some View {
        Section("About & Updates") {
            LabeledContent("Installed Version", value: AppMetadata.versionDisplayString)

            if let latest = updater.latestRelease {
                LabeledContent("Latest Release") {
                    Text("\(latest.tagName) • \(updater.hasUpdateAvailable ? "Update Available" : "Up to date")")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(updater.hasUpdateAvailable ? .orange : .green)
                }

                if !latest.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    DisclosureGroup("Changelog (\(latest.tagName))") {
                        Text(latest.body)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(.top, 4)
                    }
                }
            } else if let error = updater.errorMessage {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Button {
                Task { await updater.checkForUpdates(force: true) }
            } label: {
                HStack {
                    Text("Check for Updates")
                    Spacer()
                    if updater.isChecking {
                        ProgressView()
                    }
                }
            }
            .disabled(updater.isChecking)

            if let ipaURL = updater.latestRelease?.ipaDownloadURL, updater.hasUpdateAvailable {
                Link("Download Latest IPA", destination: ipaURL)
            }

            Link("Open GitHub Releases", destination: AppMetadata.releasesURL)

            Button {
                UIPasteboard.general.string = AppMetadata.featherSourceURL.absoluteString
                copiedFeatherURL = true
            } label: {
                HStack {
                    Text(copiedFeatherURL ? "Copied Feather Repo URL" : "Copy Feather Repo URL")
                    Spacer()
                    Image(systemName: copiedFeatherURL ? "checkmark.circle.fill" : "doc.on.doc")
                        .foregroundStyle(copiedFeatherURL ? .green : .secondary)
                }
            }

            Link("Add Repo in Feather", destination: AppMetadata.featherInstallURL)
        }
    }
}
