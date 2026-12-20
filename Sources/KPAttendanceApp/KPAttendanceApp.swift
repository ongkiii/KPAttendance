import SwiftUI
import AppKit
import KPAttendanceCore

@MainActor
final class AppLifecycleDelegate: NSObject, NSApplicationDelegate {
    weak var store: AttendanceStore?
    weak var widgetController: DesktopWidgetController?
    weak var dashboardWindow: NSWindow?
    var fallbackOpenDashboard: (() -> Void)?

    private var observers: [NSObjectProtocol] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        let nc = NotificationCenter.default
        observers.append(
            nc.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: .main) { [weak self] note in
                let closingObjectID = (note.object as? NSWindow).map(ObjectIdentifier.init)
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(40))
                    self?.syncActivationPolicy(excludingWindowID: closingObjectID)
                }
            }
        )
        observers.append(
            nc.addObserver(forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    self?.syncActivationPolicy()
                }
            }
        )
        observers.append(
            nc.addObserver(forName: NSWindow.didMiniaturizeNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    self?.syncActivationPolicy()
                }
            }
        )
        observers.append(
            nc.addObserver(forName: NSWindow.didDeminiaturizeNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    self?.syncActivationPolicy()
                }
            }
        )
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            openDashboard()
        }
        return true
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        openDashboard()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        widgetController?.closeAll()
        store?.prepareForQuitSynchronously()
        return .terminateNow
    }

    static func isDockManagedWindow(_ window: NSWindow) -> Bool {
        !(window is NSPanel) && window.styleMask.contains(.titled)
    }

    func syncActivationPolicy(excludingWindowID: ObjectIdentifier? = nil) {
        let hasManagedWindow = NSApp.windows.contains { window in
            if let excludingWindowID, ObjectIdentifier(window) == excludingWindowID {
                return false
            }
            guard Self.isDockManagedWindow(window) else { return false }
            return window.isVisible || window.isMiniaturized
        }
        let targetPolicy: NSApplication.ActivationPolicy = hasManagedWindow ? .regular : .accessory
        if NSApp.activationPolicy() != targetPolicy {
            NSApp.setActivationPolicy(targetPolicy)
        }
    }

    func openDashboard() {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        if let dashboardWindow {
            if dashboardWindow.isMiniaturized {
                dashboardWindow.deminiaturize(nil)
            }
            dashboardWindow.makeKeyAndOrderFront(nil)
        } else {
            fallbackOpenDashboard?()
        }
    }

    func terminateCompletely() {
        widgetController?.closeAll()
        store?.prepareForQuitSynchronously()
        NSApp.terminate(nil)
    }
}

private struct WindowCaptureBridge: NSViewRepresentable {
    let onWindowResolved: (NSWindow) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { [weak view] in
            if let window = view?.window {
                onWindowResolved(window)
            }
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async { [weak nsView] in
            if let window = nsView?.window {
                onWindowResolved(window)
            }
        }
    }
}

@main
struct KPAttendanceApp: App {
    @NSApplicationDelegateAdaptor(AppLifecycleDelegate.self) private var appDelegate
    @State private var store = AttendanceStore()
    @State private var payStore = PayPeriodStore()
    @State private var widgetController = DesktopWidgetController()

    var body: some Scene {
        Window("KP Attendance", id: "dashboard") {
            DashboardContainerView(
                store: store,
                payStore: payStore,
                widgetController: widgetController,
                appDelegate: appDelegate
            )
            .background(
                WindowCaptureBridge { window in
                    appDelegate.dashboardWindow = window
                    appDelegate.syncActivationPolicy()
                }
            )
        }
        .defaultSize(width: 1160, height: 760)
        .commands {
            CommandGroup(after: .newItem) {
                Button("Refresh Attendance") {
                    Task {
                        await store.refreshAll()
                        payStore.absorbCachedSnapshots()
                    }
                }
                .keyboardShortcut("r", modifiers: .command)
            }
        }

        MenuBarExtra {
            MenuBarPopoverView(
                store: store,
                payStore: payStore,
                widgetController: widgetController,
                onQuitApp: {
                    appDelegate.terminateCompletely()
                }
            )
            .onAppear {
                bindRuntimeReferences()
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: store.menuBarIconName)
                Text(store.menuBarLabelText)
                    .monospacedDigit()
            }
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView(
                store: store,
                payStore: payStore,
                widgetController: widgetController,
                embeddedInDashboard: false
            )
            .onAppear {
                bindRuntimeReferences()
                appDelegate.syncActivationPolicy()
            }
        }
    }

    private func bindRuntimeReferences() {
        appDelegate.store = store
        appDelegate.widgetController = widgetController
        widgetController.attach(
            store: store,
            payStore: payStore,
            openDashboard: { [appDelegate] in
                appDelegate.openDashboard()
            }
        )
    }
}

private struct DashboardContainerView: View {
    @Bindable var store: AttendanceStore
    @Bindable var payStore: PayPeriodStore
    @Bindable var widgetController: DesktopWidgetController
    let appDelegate: AppLifecycleDelegate

    @Environment(\.openWindow) private var openWindow

    var body: some View {
        DashboardView(
            store: store,
            payStore: payStore,
            widgetController: widgetController
        )
        .onAppear {
            appDelegate.store = store
            appDelegate.widgetController = widgetController
            appDelegate.fallbackOpenDashboard = {
                openWindow(id: "dashboard")
            }
            widgetController.attach(
                store: store,
                payStore: payStore,
                openDashboard: { [appDelegate] in
                    appDelegate.openDashboard()
                }
            )
            payStore.absorbCachedSnapshots()
            payStore.syncDayModeOverrides(store.dayModeOverrides)
            store.publishWidgetSnapshot(payPeriodEvaluation: payStore.evaluation)
            NSApp.setActivationPolicy(.regular)
            NSApp.activate(ignoringOtherApps: true)
        }
        .onChange(of: store.snapshot?.fetchedAt) { _, _ in
            payStore.absorbCachedSnapshots()
            payStore.syncDayModeOverrides(store.dayModeOverrides)
            store.publishWidgetSnapshot(payPeriodEvaluation: payStore.evaluation)
        }
        .onChange(of: payStore.evaluation) { _, newEval in
            store.publishWidgetSnapshot(payPeriodEvaluation: newEval)
        }
        .onChange(of: store.policy) { _, _ in
            store.publishWidgetSnapshot(payPeriodEvaluation: payStore.evaluation)
        }
        .onChange(of: store.dayModeOverrides) { _, newOverrides in
            payStore.syncDayModeOverrides(newOverrides)
            store.publishWidgetSnapshot(payPeriodEvaluation: payStore.evaluation)
        }
    }
}
