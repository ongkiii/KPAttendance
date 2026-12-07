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
                await bgStore.refreshAll()
                bgStore.publishWidgetSnapshot()
                box.task.setTaskCompleted(success: true)
            }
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

                        iOSSettingsView(store: store)
                            .tabItem { Label("Settings", systemImage: "gearshape") }
                    }
                }
            }
            .onChange(of: scenePhase) { _, newPhase in
                if newPhase == .background {
                    store.publishWidgetSnapshot(payPeriodEvaluation: payStore.evaluation)
                    liveActivity.syncWidgets()
                    scheduleBackgroundRefresh()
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
