import SwiftUI
import AppKit
import UniformTypeIdentifiers
import KPAttendanceCore

enum DashboardTab: String, CaseIterable, Identifiable {
    case overview = "Overview"
    case log = "Attendance Log"
    case analytics = "Analytics"
    case payPeriod = "Pay Period (85%)"
    case settings = "Settings"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .overview: return "gauge.with.dots.needle.bottom.50percent"
        case .log: return "tablecells"
        case .analytics: return "chart.bar.xaxis"
        case .payPeriod: return "percent"
        case .settings: return "gearshape"
        }
    }
}

struct DashboardView: View {
    @Bindable var store: AttendanceStore
    @Bindable var payStore: PayPeriodStore
    @Bindable var widgetController: DesktopWidgetController
    @State private var selectedTab: DashboardTab = .overview
    @State private var showRulesSheet = false

    private static let monthSymbols = [
        "January", "February", "March", "April", "May", "June",
        "July", "August", "September", "October", "November", "December"
    ]

    private var selectedMonthTitle: String {
        let name = (1...12).contains(store.selectedMonthIndex)
            ? Self.monthSymbols[store.selectedMonthIndex - 1]
            : ""
        return "\(name) \(store.selectedYear)"
    }

    var body: some View {
        Group {
            if !store.hasSavedCredentials {
                SignInView(store: store)
            } else {
                NavigationSplitView {
                    sidebar
                } detail: {
                    detailContent
                }
                .toolbar {
                    toolbarContent
                }
                .sheet(isPresented: $showRulesSheet) {
                    AttendanceRulesSheet(policy: $store.policy)
                }
            }
        }
        .frame(minWidth: 940, minHeight: 600)
    }

    private var sidebar: some View {
        VStack(spacing: 0) {
            List(DashboardTab.allCases, selection: $selectedTab) { tab in
                Label(tab.rawValue, systemImage: tab.icon)
                    .tag(tab)
            }
            .listStyle(.sidebar)

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                if let profile = store.snapshot?.profile, !profile.employeeName.isEmpty {
                    HStack(spacing: 10) {
                        ZStack {
                            Circle()
                                .fill(AppTheme.accentGradient)
                                .frame(width: 32, height: 32)
                            Text(initials(for: profile.employeeName))
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.white)
                        }

                        VStack(alignment: .leading, spacing: 1) {
                            Text(profile.employeeName.capitalized)
                                .font(.caption.weight(.semibold))
                                .lineLimit(1)
                            Text("ID \(profile.employeeId)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                } else {
                    Text(store.savedUsername)
                        .font(.caption.weight(.semibold))
                }

                if let synced = store.snapshot?.fetchedAt {
                    Text("Synced \(TimeFormatting.timeOfDay12h(synced))")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
        }
        .navigationSplitViewColumnWidth(min: 195, ideal: 215, max: 245)
    }

    @ViewBuilder
    private var detailContent: some View {
        switch selectedTab {
        case .overview:
            OverviewTabView(store: store)
                .navigationTitle(selectedMonthTitle)
        case .log:
            AttendanceLogTabView(store: store)
                .navigationTitle("Attendance Log — \(selectedMonthTitle)")
        case .analytics:
            AnalyticsTabView(store: store)
                .navigationTitle("Analytics — \(selectedMonthTitle)")
        case .payPeriod:
            PayPeriodTabView(store: store, payStore: payStore)
                .navigationTitle("Pay Period (85% Target)")
        case .settings:
            ScrollView {
                SettingsView(
                    store: store,
                    widgetController: widgetController,
                    embeddedInDashboard: true
                )
                    .padding(12)
            }
            .navigationTitle("Settings")
        }
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItemGroup(placement: .principal) {
            if selectedTab != .payPeriod && selectedTab != .settings {
                HStack(spacing: 4) {
                    Button {
                        Task { await store.stepMonth(by: -1) }
                    } label: {
                        Image(systemName: "chevron.left")
                    }
                    .help("Previous Month")

                    Menu {
                        ForEach((2020...2027).reversed(), id: \.self) { year in
                            Menu(String(year)) {
                                ForEach(1...12, id: \.self) { month in
                                    Button(Self.monthSymbols[month - 1]) {
                                        Task { await store.selectMonth(year: year, monthIndex: month) }
                                    }
                                }
                            }
                        }
                    } label: {
                        Text(selectedMonthTitle)
                            .font(.subheadline.weight(.semibold))
                            .frame(minWidth: 122)
                    }
                    .menuStyle(.borderlessButton)

                    Button {
                        Task { await store.stepMonth(by: 1) }
                    } label: {
                        Image(systemName: "chevron.right")
                    }
                    .help("Next Month")

                    if !store.isViewingCurrentMonth {
                        Button("Today") {
                            let cal = Calendar.ist
                            let now = Date()
                            Task {
                                await store.selectMonth(
                                    year: cal.component(.year, from: now),
                                    monthIndex: cal.component(.month, from: now)
                                )
                            }
                        }
                        .controlSize(.small)
                    }
                }
            }
        }

        ToolbarItemGroup(placement: .primaryAction) {
            Button {
                showRulesSheet = true
            } label: {
                Label("Attendance Info", systemImage: "info.circle")
            }
            .help("View official Christ University timing rules")

            if selectedTab != .payPeriod && selectedTab != .settings {
                Button {
                    exportCSV()
                } label: {
                    Label("Export CSV", systemImage: "square.and.arrow.up")
                }
                .disabled(store.activeDays.isEmpty)
                .help("Export current month table as CSV")

                Button {
                    if let url = URL(string: "https://kp.christuniversity.in/KnowledgePro/empViewMyAttendance.do?method=viewMyAttendance&viewEmpAttendance=false&menuName=View%20My%20Attendance&menuId=502&flag=false&otpRequired=null&otpInstance=null") {
                        NSWorkspace.shared.open(url)
                    }
                } label: {
                    Label("Open Portal", systemImage: "safari")
                }
                .help("Open KnowledgePro in browser")

                Button {
                    Task { await store.refreshAll() }
                } label: {
                    if store.isLoading {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }
                }
                .disabled(store.isLoading)
                .keyboardShortcut("r", modifiers: .command)
                .help("Refresh attendance from KnowledgePro (⌘R)")
            }
        }
    }

    private func exportCSV() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = String(format: "kp-attendance-%04d-%02d.csv", store.selectedYear, store.selectedMonthIndex)
        if panel.runModal() == .OK, let url = panel.url {
            let csv = store.exportSelectedMonthCSV()
            try? csv.write(to: url, atomically: true, encoding: .utf8)
        }
    }

    private func initials(for name: String) -> String {
        let parts = name.split(separator: " ").prefix(2)
        return parts.compactMap { $0.first.map(String.init) }.joined().uppercased()
    }
}

private struct AttendanceRulesSheet: View {
    @Binding var policy: SchedulePolicy
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Label("Attendance Info", systemImage: "info.circle.fill")
                    .font(.title2.weight(.bold))
                Spacer()
                Toggle(isOn: $policy.winterTimingsEnabled) {
                    Label(
                        policy.winterTimingsEnabled ? "Winter (+1h)" : "Regular",
                        systemImage: policy.winterTimingsEnabled ? "snowflake" : "sun.max"
                    )
                    .font(.caption.weight(.semibold))
                }
                .toggleStyle(.button)
                .tint(policy.winterTimingsEnabled ? .cyan : .secondary)
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }

            Text(policy.winterTimingsEnabled
                 ? "Winter Timings Active (+1 hr, effective 01 Dec 2026 — Christ University Delhi NCR):"
                 : "Regular Timings Active (Christ University Faculty Attendance Rules):")
                .font(.caption)
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 12) {
                RuleRow(
                    title: "Full-Day Presence (Mon–Fri)",
                    detail: policy.winterTimingsEnabled
                        ? "07:00:00 hours on campus. Winter Sign-In: 08:45 AM – 10:15 AM, Sign-Out: 03:45 PM – 05:15 PM (counting starts at 08:45 AM)."
                        : "07:00:00 hours on campus. Regular Sign-In: 07:45 AM – 09:15 AM, Sign-Out: 02:45 PM – 04:15 PM (counting starts at 07:45 AM)."
                )
                RuleRow(
                    title: "Forenoon Present (Afternoon Leave / Half-Day)",
                    detail: policy.winterTimingsEnabled
                        ? "Sign-in window 08:45 AM – 10:15 AM (counting starts at 08:45 AM). Requires 04:00:00 hours on campus."
                        : "Sign-in window 07:45 AM – 09:15 AM (counting starts at 07:45 AM). Requires 04:00:00 hours on campus."
                )
                RuleRow(
                    title: "Afternoon Present (Forenoon Leave / Half-Day)",
                    detail: policy.winterTimingsEnabled
                        ? "Sign in before 13:15 (1:15 PM) and log 04:00:00 hours. Afternoon working hours begin counting at 1:15 PM."
                        : "Sign in before 12:15 PM and log 04:00:00 hours. Afternoon working hours begin counting at 12:15 PM."
                )
                RuleRow(
                    title: "Saturday (Half-Day Forenoon)",
                    detail: policy.winterTimingsEnabled
                        ? "Winter Sign-In: 08:45 AM – 10:15 AM (counting starts at 08:45 AM) and complete 04:00:00 hours."
                        : "Regular Sign-In before 09:15 AM (counting starts at 07:45 AM) and complete 04:00:00 hours."
                )
            }
            .surfaceCard(cornerRadius: 12, padding: 14)

            Text("Tip: Toggle Winter (+1h) anytime from Today's card, the Menu Bar popover, or Settings. Switch Weekday mode between Full Day, Forenoon (4h), and Afternoon (4h) when taking half-day leave.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(22)
        .frame(width: 530)
    }
}

private struct RuleRow: View {
    let title: String
    let detail: String

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.subheadline.weight(.semibold))
            Text(detail)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
