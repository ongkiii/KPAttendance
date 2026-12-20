import SwiftUI
import BackgroundTasks
import KPAttendanceCore

private final class SendableBGTaskBox: @unchecked Sendable {
    let task: BGAppRefreshTask
    init(_ task: BGAppRefreshTask) { self.task = task }
}

@main
struct KPAttendanceiOSApp: App {
    @State private var store = AttendanceStore()
    @State private var payStore = PayPeriodStore()
    @State private var liveActivity = LiveActivityManager()
    @Environment(\.scenePhase) private var scenePhase

    private static let bgRefreshIdentifier = "com.angkit.KPAttendance.refresh"

    init() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.bgRefreshIdentifier, using: nil) { task in
            guard let refreshTask = task as? BGAppRefreshTask else {
                task.setTaskCompleted(success: false)
                return
            }
            let box = SendableBGTaskBox(refreshTask)
            Task { @MainActor in
                let bgStore = AttendanceStore()
                let bgPayStore = PayPeriodStore()
                await bgStore.refreshAll()
                bgPayStore.absorbCachedSnapshots()
                bgStore.publishWidgetSnapshot(payPeriodEvaluation: bgPayStore.evaluation)
                box.task.setTaskCompleted(success: true)
            }
        }
    }

    @MainActor
    private enum ForegroundSyncGate {
        private static var inFlightTask: Task<Void, Never>?
        private static var lastStartedAt: Date = .distantPast

        static func run(
            force: Bool = false,
            action: @escaping @MainActor () async -> Void
        ) async {
            if let existing = inFlightTask {
                await existing.value
                return
            }
            let elapsed = Date().timeIntervalSince(lastStartedAt)
            if !force, elapsed < 3.0 {
                return
            }
            if force, elapsed < 1.5 {
                return
            }
            lastStartedAt = Date()
            let task = Task { @MainActor in
                defer { inFlightTask = nil }
                await action()
            }
            inFlightTask = task
            await task.value
        }
    }

    @MainActor
    private func syncSharedWidgetsAndLiveActivity() {
        guard store.hasSavedCredentials else {
            SharedWidgetStorage.clear()
            liveActivity.syncWidgets()
            Task { await liveActivity.endAll() }
            return
        }
        payStore.absorbCachedSnapshots()
        payStore.syncDayModeOverrides(store.dayModeOverrides)
        store.publishWidgetSnapshot(payPeriodEvaluation: payStore.evaluation)
        liveActivity.syncWidgets()
        let currentStore = store
        let currentPayEval = payStore.evaluation
        let currentActivity = liveActivity
        Task { @MainActor in
            if let today = currentStore.todayRecord, today.status == .inProgress {
                await currentActivity.startOrUpdate(
                    for: today,
                    profile: currentStore.snapshot?.profile,
                    policy: currentStore.policy,
                    mode: currentStore.mode(for: today),
                    payPeriodEval: currentPayEval
                )
            } else if currentActivity.isActivityActive {
                await currentActivity.endAll()
            }
        }
    }

    @MainActor
    private func performForegroundSync(forceRefresh: Bool = false) async {
        syncSharedWidgetsAndLiveActivity()
        guard store.hasSavedCredentials else { return }
        await ForegroundSyncGate.run(force: forceRefresh) {
            await store.refreshAll()
            syncSharedWidgetsAndLiveActivity()
        }
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if !store.hasSavedCredentials {
                    iOSSignInView(store: store)
                } else {
                    TabView {
                        iOSTodayView(store: store, payStore: payStore, liveActivity: liveActivity)
                            .tabItem { Label("Today", systemImage: "clock.fill") }

                        iOSPayPeriodView(store: store, payStore: payStore)
                            .tabItem { Label("85% Cycle", systemImage: "percent") }

                        iOSLogView(store: store)
                            .tabItem { Label("Log", systemImage: "list.bullet.rectangle") }

                        iOSAnalyticsView(store: store)
                            .tabItem { Label("Analytics", systemImage: "chart.bar.xaxis") }

                        iOSSettingsView(store: store, payStore: payStore)
                            .tabItem { Label("Settings", systemImage: "gearshape") }
                    }
                }
            }
            .task {
                await performForegroundSync()
            }
            .onOpenURL { url in
                guard url.scheme?.lowercased() == "kpattendance" else { return }
                Task {
                    await performForegroundSync(forceRefresh: true)
                }
            }
            .onChange(of: store.hasSavedCredentials) { _, signedIn in
                if signedIn {
                    Task { await performForegroundSync(forceRefresh: true) }
                } else {
                    syncSharedWidgetsAndLiveActivity()
                }
            }
            .onChange(of: store.snapshot?.fetchedAt) { _, _ in
                syncSharedWidgetsAndLiveActivity()
            }
            .onChange(of: store.policy) { _, _ in
                syncSharedWidgetsAndLiveActivity()
            }
            .onChange(of: store.dayModeOverrides) { _, _ in
                syncSharedWidgetsAndLiveActivity()
            }
            .onChange(of: payStore.evaluation) { _, _ in
                syncSharedWidgetsAndLiveActivity()
            }
            .onChange(of: scenePhase) { _, newPhase in
                switch newPhase {
                case .active:
                    Task {
                        await performForegroundSync()
                    }
                case .background:
                    syncSharedWidgetsAndLiveActivity()
                    scheduleBackgroundRefresh()
                default:
                    break
                }
            }
        }
    }

    private func scheduleBackgroundRefresh() {
        let request = BGAppRefreshTaskRequest(identifier: Self.bgRefreshIdentifier)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }
}
