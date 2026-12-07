import SwiftUI
import UIKit
import KPAttendanceCore

struct iOSSettingsView: View {
    @Bindable var store: AttendanceStore
    @State private var weekdayMin = 420
    @State private var satMin = 240
    @State private var halfDayMin = 240
    @State private var copiedFeatherURL = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Seasonal & Duration Rules") {
                    Toggle("Winter Timings (+1 hr)", isOn: $store.policy.winterTimingsEnabled)
                    Text(store.policy.winterTimingsEnabled
                         ? "Morning: 08:45 AM – 10:15 AM • Afternoon Half-Day: 1:15 PM"
                         : "Morning: 07:45 AM – 09:15 AM • Afternoon Half-Day: 12:15 PM")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Toggle("Enforce morning start floor (\(store.policy.morningStartDisplay))", isOn: $store.policy.enforceMorningStartFloor)

                    Stepper("Weekday Min: \(TimeFormatting.hoursMinutes(TimeInterval(weekdayMin * 60)))", value: $weekdayMin, in: 60...720, step: 15)
                        .onChange(of: weekdayMin) { _, v in store.policy.weekdayTargetSeconds = TimeInterval(v * 60) }

                    Stepper("Saturday Min: \(TimeFormatting.hoursMinutes(TimeInterval(satMin * 60)))", value: $satMin, in: 60...720, step: 15)
                        .onChange(of: satMin) { _, v in store.policy.saturdayTargetSeconds = TimeInterval(v * 60) }

                    Stepper("Half-Day Min: \(TimeFormatting.hoursMinutes(TimeInterval(halfDayMin * 60)))", value: $halfDayMin, in: 60...480, step: 15)
                        .onChange(of: halfDayMin) { _, v in store.policy.halfDayTargetSeconds = TimeInterval(v * 60) }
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
