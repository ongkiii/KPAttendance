import SwiftUI
import KPAttendanceCore

struct SettingsView: View {
    @Bindable var store: AttendanceStore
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

                Toggle("Winter Timings (+1 hr operational shift)", isOn: $store.policy.winterTimingsEnabled)
                Text(store.policy.winterTimingsEnabled
                     ? "Active: Morning sign-in \(store.policy.morningStartDisplay) – \(store.policy.morningCutoffDisplay), full-day out 3:45 PM – 5:15 PM, afternoon half-day starts \(store.policy.afternoonStartDisplay)."
                     : "Regular: Morning sign-in \(store.policy.morningStartDisplay) – \(store.policy.morningCutoffDisplay), afternoon half-day starts \(store.policy.afternoonStartDisplay).")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Toggle("Enforce morning counting floor (\(store.policy.morningStartDisplay))", isOn: $store.policy.enforceMorningStartFloor)
                Text("Early punch-ins before \(store.policy.morningStartDisplay) begin counting at \(store.policy.morningStartDisplay) (afternoon half-day starts at \(store.policy.afternoonStartDisplay)).")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Button("Reset to Defaults (7h Mon–Fri, 4h Sat/Half-Day, Winter +1h)") {
                    weekdayMinutes = 420
                    saturdayMinutes = 240
                    halfDayMinutes = 240
                    store.policy = .default
                }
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
                        Button("Sign Out & Clear Keychain", role: .destructive) {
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

                Text("Strictly secondary: KnowledgePro always runs first and overwrites backup data whenever reachable. Uses Keychain-stored session tokens after interactive sign-in.")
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
