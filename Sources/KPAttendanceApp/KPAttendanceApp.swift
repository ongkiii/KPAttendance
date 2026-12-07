import SwiftUI
import AppKit
import KPAttendanceCore

@MainActor
final class AppLifecycleDelegate: NSObject, NSApplicationDelegate {
    weak var store: AttendanceStore?

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        store?.prepareForQuitSynchronously()
        return .terminateNow
    }
}

@main
struct KPAttendanceApp: App {
    @NSApplicationDelegateAdaptor(AppLifecycleDelegate.self) private var appDelegate
    @State private var store = AttendanceStore()

    var body: some Scene {
        Window("KP Attendance", id: "dashboard") {
            DashboardView(store: store)
                .onAppear {
                    appDelegate.store = store
                    NSApp.setActivationPolicy(.regular)
                    NSApp.activate(ignoringOtherApps: true)
                }
        }
        .defaultSize(width: 1160, height: 760)
        .commands {
            CommandGroup(after: .newItem) {
                Button("Refresh Attendance") {
                    Task { await store.refreshAll() }
                }
                .keyboardShortcut("r", modifiers: .command)
            }
        }

        MenuBarExtra {
            MenuBarPopoverView(store: store)
                .onAppear {
                    appDelegate.store = store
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
            SettingsView(store: store, embeddedInDashboard: false)
        }
    }
}
