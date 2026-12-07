import SwiftUI
import UIKit
import KPAttendanceCore

struct iOSSignInView: View {
    @Bindable var store: AttendanceStore

    @State private var username: String = ""
    @State private var password: String = ""
    @State private var showPassword = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 24) {
                    VStack(spacing: 12) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 20, style: .continuous)
                                .fill(LinearGradient(
                                    colors: [Color.blue, Color.teal],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ))
                                .frame(width: 72, height: 72)

                            Image(systemName: "clock.badge.checkmark.fill")
                                .font(.system(size: 32, weight: .semibold))
                                .foregroundStyle(.white)
                        }

                        Text("KP Attendance")
                            .font(.largeTitle.weight(.bold))

                        Text("Track Christ University punch timings, widgets, Live Activities, and 85% pay-period compliance.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .padding(.top, 24)

                    VStack(spacing: 14) {
                        TextField("Portal Username", text: $username)
                            .textContentType(.username)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .padding(12)
                            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))

                        HStack {
                            Group {
                                if showPassword {
                                    TextField("Password", text: $password)
                                } else {
                                    SecureField("Password", text: $password)
                                }
                            }
                            .textContentType(.password)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()

                            Button {
                                showPassword.toggle()
                            } label: {
                                Image(systemName: showPassword ? "eye.slash" : "eye")
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(12)
                        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))

                        if let error = store.errorMessage {
                            VStack(alignment: .leading, spacing: 6) {
                                Label(error, systemImage: "exclamationmark.triangle.fill")
                                    .font(.caption)
                                    .foregroundStyle(.red)
                                if store.isSingleSessionConflict,
                                   let url = URL(string: "https://kp.christuniversity.in/KnowledgePro/LogoutAction.do?method=logout") {
                                    Link("End Browser Session", destination: url)
                                        .font(.caption.weight(.semibold))
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                            .background(Color.red.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
                        }

                        Button {
                            Task {
                                _ = await store.signIn(username: username, password: password)
                            }
                        } label: {
                            HStack {
                                if store.isLoading {
                                    ProgressView().tint(.white)
                                }
                                Text(store.isLoading ? "Connecting…" : "Sign In & Sync")
                                    .fontWeight(.semibold)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(store.isLoading || username.trimmingCharacters(in: .whitespaces).isEmpty || password.isEmpty)
                    }

                    Label("Credentials stay encrypted in iOS Keychain.", systemImage: "lock.shield")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(24)
            }
            .navigationBarTitleDisplayMode(.inline)
        }
        .onAppear {
            if username.isEmpty && !store.savedUsername.isEmpty {
                username = store.savedUsername
            }
        }
    }
}
