import SwiftUI
import UIKit
import WebKit
import KPAttendanceCore

struct iOSESProSignInSheet: View {
    @Bindable var store: AttendanceStore
    @Environment(\.dismiss) private var dismiss

    @State private var isLoading = true
    @State private var captured = false
    @State private var statusText = "Sign in directly to ESPro (complete reCAPTCHA if prompted). ESPro is kept strictly as secondary backup."

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: "shield.lefthalf.filled")
                        .foregroundStyle(.blue)
                    Text(statusText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    if isLoading {
                        ProgressView()
                            .controlSize(.small)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(Color(.secondarySystemBackground))

                iOSESProWebViewRepresentable(
                    isLoading: $isLoading,
                    onSessionCaptured: { session in
                        guard !captured else { return }
                        captured = true
                        statusText = "ESPro session captured. Saving…"
                        Task {
                            await store.saveESProSession(session)
                            dismiss()
                        }
                    }
                )
            }
            .navigationTitle("Connect ESPro Backup")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        dismiss()
                    }
                }
            }
        }
    }
}

private struct iOSESProWebViewRepresentable: UIViewRepresentable {
    @Binding var isLoading: Bool
    let onSessionCaptured: (ESProSession) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(isLoading: $isLoading, onSessionCaptured: onSessionCaptured)
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        context.coordinator.startPolling(webView: webView)
        webView.load(URLRequest(url: ESProClient.portalURL))
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    static func dismantleUIView(_ uiView: WKWebView, coordinator: Coordinator) {
        coordinator.stopPolling()
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate {
        @Binding var isLoading: Bool
        let onSessionCaptured: (ESProSession) -> Void
        private var pollTask: Task<Void, Never>?
        private var didCapture = false

        init(isLoading: Binding<Bool>, onSessionCaptured: @escaping (ESProSession) -> Void) {
            self._isLoading = isLoading
            self.onSessionCaptured = onSessionCaptured
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            isLoading = true
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            isLoading = false
        }

        func startPolling(webView: WKWebView) {
            pollTask?.cancel()
            pollTask = Task { @MainActor [weak webView, weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(700))
                    guard let self, !self.didCapture, let webView else { break }
                    if let session = await Self.inspectSession(in: webView) {
                        self.didCapture = true
                        self.onSessionCaptured(session)
                        break
                    }
                }
            }
        }

        func stopPolling() {
            pollTask?.cancel()
            pollTask = nil
        }

        private static let inspectionScript = """
        (() => {
          try {
            const clean = (v) => (!v || v === 'null' || v === 'undefined') ? '' : String(v).trim();
            const token = clean(localStorage.getItem('token') || sessionStorage.getItem('token'));
            const refreshToken = clean(localStorage.getItem('refreshToken') || sessionStorage.getItem('refreshToken'));
            const isLoggedIn = clean(sessionStorage.getItem('isLoggedIn')) === 'true';
            const campusIds = clean(localStorage.getItem('campusIds') || sessionStorage.getItem('campusIds')) || '2';
            const loginId = clean(localStorage.getItem('loginId') || sessionStorage.getItem('loginId'));
            const userName = clean(localStorage.getItem('userName'));
            if (token.length > 20 && refreshToken.length > 10 && (isLoggedIn || userName.length > 0 || loginId.length > 0)) {
              return { token, refreshToken, campusIds, loginId, userName };
            }
          } catch (e) {}
          return null;
        })();
        """

        private static func inspectSession(in webView: WKWebView) async -> ESProSession? {
            await withCheckedContinuation { continuation in
                webView.evaluateJavaScript(inspectionScript) { result, _ in
                    guard let dict = result as? [String: Any],
                          let token = dict["token"] as? String,
                          let refreshToken = dict["refreshToken"] as? String,
                          !token.isEmpty,
                          !refreshToken.isEmpty else {
                        continuation.resume(returning: nil)
                        return
                    }
                    let campusIds = (dict["campusIds"] as? String) ?? "2"
                    let loginId = (dict["loginId"] as? String) ?? ""
                    let userName = (dict["userName"] as? String) ?? ""
                    continuation.resume(
                        returning: ESProSession(
                            token: token,
                            refreshToken: refreshToken,
                            campusIds: campusIds,
                            loginId: loginId,
                            userName: userName,
                            capturedAt: Date()
                        )
                    )
                }
            }
        }
    }
}
