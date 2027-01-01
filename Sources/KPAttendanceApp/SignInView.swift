import SwiftUI
import AppKit
import KPAttendanceCore

struct SignInView: View {
    @Bindable var store: AttendanceStore

    @State private var username: String = ""
    @State private var password: String = ""
    @State private var showPassword = false

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color.accentColor.opacity(0.08),
                    Color(nsColor: .windowBackgroundColor)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()

            VStack(spacing: 22) {
                VStack(spacing: 10) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .fill(AppTheme.accentGradient)
                            .frame(width: 64, height: 64)
                            .shadow(color: Color.accentColor.opacity(0.25), radius: 12, y: 6)

                        Image(systemName: "clock.badge.checkmark.fill")
                            .font(.system(size: 30, weight: .semibold))
                            .foregroundStyle(.white)
                    }

                    Text("KP Attendance")
                        .font(.title.weight(.bold))

                    Text("Track your KnowledgePro punch-in & punch-out timings natively on macOS.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 340)
                }

                VStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Portal Username")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                        TextField("e.g. firstname.lastname", text: $username)
                            .textFieldStyle(.roundedBorder)
                            .textContentType(.username)
                            .disableAutocorrection(true)
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text("Password")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                        HStack(spacing: 6) {
                            Group {
                                if showPassword {
                                    TextField("Password", text: $password)
                                } else {
                                    SecureField("Password", text: $password)
                                }
                            }
                            .textFieldStyle(.roundedBorder)
                            .textContentType(.password)
                            .onSubmit {
                                submit()
                            }

                            Button {
                                showPassword.toggle()
                            } label: {
                                Image(systemName: showPassword ? "eye.slash" : "eye")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.borderless)
                            .help(showPassword ? "Hide password" : "Show password")
                        }
                    }

                    if let error = store.errorMessage {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(alignment: .top, spacing: 8) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundStyle(AppTheme.deficitColor)
                                Text(error)
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.deficitColor)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            if store.isSingleSessionConflict {
                                Button("Log Out Browser Session") {
                                    if let url = URL(string: "https://kp.christuniversity.in/KnowledgePro/LogoutAction.do?method=logout") {
                                        NSWorkspace.shared.open(url)
                                    }
                                }
                                .buttonStyle(.link)
                                .font(.caption)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                        .background(AppTheme.deficitColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
                    }

                    Button {
                        submit()
                    } label: {
                        HStack(spacing: 8) {
                            if store.isLoading {
                                ProgressView()
                                    .controlSize(.small)
                            }
                            Text(store.isLoading ? "Connecting to KnowledgePro…" : "Sign In & Sync")
                                .fontWeight(.semibold)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(store.isLoading || username.trimmingCharacters(in: .whitespaces).isEmpty || password.isEmpty)
                }
                .surfaceCard(cornerRadius: 16, padding: 22)
                .frame(maxWidth: 380)

                VStack(spacing: 4) {
                    Label("Credentials are stored encrypted locally (no Keychain prompt).", systemImage: "lock.shield")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("Weekday target: \(TimeFormatting.hoursMinutes(store.policy.weekdayTargetSeconds))  •  Saturday target: \(TimeFormatting.hoursMinutes(store.policy.saturdayTargetSeconds))")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(32)
        }
        .onAppear {
            if username.isEmpty && !store.savedUsername.isEmpty {
                username = store.savedUsername
            }
        }
    }

    private func submit() {
        guard !store.isLoading else { return }
        Task {
            _ = await store.signIn(username: username, password: password)
        }
    }
}
