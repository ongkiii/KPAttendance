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
