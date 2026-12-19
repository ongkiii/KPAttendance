import SwiftUI
import UIKit
import Charts
import KPAttendanceCore

struct iOSLogView: View {
    @Bindable var store: AttendanceStore
    @State private var searchText = ""

    private static let months = [
        "Jan", "Feb", "Mar", "Apr", "May", "Jun",
        "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"
    ]

    private var filtered: [AttendanceDay] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return store.activeDays }
        return store.activeDays.filter {
            $0.dateString.lowercased().contains(q)
                || TimeFormatting.fullDate($0.date).lowercased().contains(q)
                || $0.status.label.lowercased().contains(q)
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        Button { Task { await store.stepMonth(by: -1) } } label: { Image(systemName: "chevron.left") }
                        Spacer()
                        Text("\(Self.months[max(0, min(11, store.selectedMonthIndex - 1))]) \(store.selectedYear)")
                            .font(.headline)
                        Spacer()
                        Button { Task { await store.stepMonth(by: 1) } } label: { Image(systemName: "chevron.right") }
                    }
                }

                ForEach(filtered) { day in
                    let mode = store.mode(for: day)
                    let target = store.policy.targetSeconds(for: day.date, mode: mode)
                    let worked = day.workedDuration(at: store.now, policy: store.policy, mode: mode)
                    let isSat = store.policy.isSaturday(day.date)
                    let selectableModes = store.policy.availableModes(for: day.date)
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(TimeFormatting.shortDate(day.date))
                                    .font(.subheadline.weight(.semibold))
                                if isSat {
                                    Text(mode == .fullDay
                                         ? "Full \(TimeFormatting.compactHoursMinutes(store.policy.weekdayTargetSeconds))"
                                         : "Sat \(TimeFormatting.compactHoursMinutes(store.policy.saturdayTargetSeconds))")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(mode == .fullDay ? .blue : .secondary)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(
                                            (mode == .fullDay ? Color.blue : Color.secondary).opacity(0.14),
                                            in: Capsule()
                                        )
                                } else if mode != .standard {
                                    Text(mode.shortLabel)
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(.blue)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Color.blue.opacity(0.14), in: Capsule())
                                }
                            }
                            if let inD = day.inDate {
                                let outStr = day.outDate.map { TimeFormatting.timeOfDay12h($0) } ?? "Active"
                                Text("\(TimeFormatting.timeOfDay12h(inD)) → \(outStr)")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            } else {
                                Text(day.status.label)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 3) {
                            if day.inDate != nil {
                                Text(TimeFormatting.hms(worked))
                                    .font(.subheadline.weight(.semibold).monospacedDigit())
                                    .foregroundStyle(day.meetsTarget(policy: store.policy, mode: mode, at: store.now) ? .green : .orange)
                            }
                            if target > 0 {
                                Text("Min \(TimeFormatting.hoursMinutes(target))")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        if !selectableModes.isEmpty {
                            Menu {
                                ForEach(selectableModes) { m in
                                    Button {
                                        store.setMode(m, for: day)
                                    } label: {
                                        if m == mode {
                                            Label(m.label(for: day.date, policy: store.policy), systemImage: "checkmark")
                                        } else {
                                            Text(m.label(for: day.date, policy: store.policy))
                                        }
                                    }
                                }
                            } label: {
                                Image(systemName: "ellipsis.circle")
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .swipeActions(edge: .trailing, allowsFullSwipe: isSat) {
                        if isSat {
                            Button {
                                store.setMode(mode == .fullDay ? .standard : .fullDay, for: day)
                            } label: {
                                Text(mode == .fullDay ? "Sat (4h)" : "Full Day (7h)")
                            }
                            .tint(mode == .fullDay ? .orange : .blue)
                        }
                    }
                }
            }
            .searchable(text: $searchText, prompt: "Search date or status")
            .refreshable {
                await store.refreshAll()
            }
            .navigationTitle("Attendance Log")
        }
    }
}

struct iOSAnalyticsView: View {
    @Bindable var store: AttendanceStore

    private var punchedDays: [AttendanceDay] {
        store.activeDays.filter { $0.inDate != nil }.sorted { $0.date < $1.date }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    let stats = store.stats
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Monthly Summary")
                            .font(.headline)
                        Text("Total Worked: \(TimeFormatting.hoursMinutes(stats.totalWorkedSeconds))")
                        Text("Target Balance: \(TimeFormatting.signedHoursMinutes(stats.netBalanceSeconds))")
                            .foregroundStyle(stats.netBalanceSeconds >= 0 ? .green : .red)
                        Text("\(stats.presentDays) Present • \(stats.absentDays) Absent • \(stats.holidaysAndSundays) Off")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
                    .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))

                    VStack(alignment: .leading, spacing: 10) {
                        Text("Daily Balance (+/- Target)")
                            .font(.headline)
                        if punchedDays.isEmpty {
                            Text("No punched days to chart for this month.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            Chart(punchedDays) { day in
                                let deltaH = (day.deltaSeconds(policy: store.policy, mode: store.mode(for: day), at: store.now) ?? 0) / 3600.0
                                BarMark(
                                    x: .value("Date", TimeFormatting.shortDate(day.date)),
                                    y: .value("Balance", deltaH)
                                )
                                .foregroundStyle(deltaH >= 0 ? Color.green : Color.red)
                            }
                            .frame(height: 220)
                        }
                    }
                    .padding(16)
                    .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
                }
                .padding(16)
            }
            .navigationTitle("Analytics")
        }
    }
}
