import WidgetKit
import SwiftUI
import KPAttendanceCore

struct MacAttendanceEntry: TimelineEntry {
    let date: Date
    let snapshot: SharedPunchSnapshot?
}

struct MacAttendanceProvider: TimelineProvider {
    func placeholder(in context: Context) -> MacAttendanceEntry {
        let now = Date()
        let sample = SharedPunchSnapshot(
            employeeName: "DEMO FACULTY",
            employeeId: "1000001",
            dateString: "07-12-2026",
            statusLabel: "Active",
            isActivePunch: true,
            isOffDay: false,
            isSaturday: false,
            winterTimingsEnabled: true,
            inDate: now.addingTimeInterval(-3 * 3600),
            effectiveStartDate: now.addingTimeInterval(-3 * 3600),
            outDate: nil,
            targetOutDate: now.addingTimeInterval(4 * 3600),
            targetSeconds: 7 * 3600,
            completedDurationSeconds: nil,
            payPeriodCurrentPct: 95.2,
            payPeriodProjectedPct: 95.2,
            payPeriodLeaveBudgetDays: 3.1,
            payPeriodTitle: "28 Nov – 27 Dec 2026",
            syncedAt: now
        )
        return MacAttendanceEntry(date: now, snapshot: sample)
    }

    func getSnapshot(in context: Context, completion: @escaping (MacAttendanceEntry) -> Void) {
        if let snap = SharedWidgetStorage.load() {
            completion(MacAttendanceEntry(date: Date(), snapshot: snap))
        } else if context.isPreview {
            completion(placeholder(in: context))
        } else {
            completion(MacAttendanceEntry(date: Date(), snapshot: nil))
        }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<MacAttendanceEntry>) -> Void) {
        let now = Date()
        let snap = SharedWidgetStorage.load()
        var entries = [MacAttendanceEntry(date: now, snapshot: snap)]

        if let targetOut = snap?.targetOutDate, targetOut > now {
            entries.append(MacAttendanceEntry(date: targetOut, snapshot: snap))
        }
        let nextRefresh = Calendar.current.date(byAdding: .minute, value: 15, to: now) ?? now.addingTimeInterval(900)
        completion(Timeline(entries: entries, policy: .after(nextRefresh)))
    }
}

struct AttendanceMacWidget: Widget {
    let kind = "AttendanceMacWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: MacAttendanceProvider()) { entry in
            MacAttendanceWidgetView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
                .widgetURL(URL(string: "kpattendance://dashboard"))
        }
        .configurationDisplayName("KP Attendance")
        .description("Live campus timer, target punch-out time, Winter Timings, and 85% cycle status.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

@main
struct KPAttendanceMacWidgetsBundle: WidgetBundle {
    var body: some Widget {
        AttendanceMacWidget()
    }
}

struct MacAttendanceWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: MacAttendanceEntry

    var body: some View {
        switch family {
        case .systemMedium:
            mediumView
        default:
            smallView
        }
    }

    // MARK: - Small Notification Center / Desktop Widget

    @ViewBuilder
    private var smallView: some View {
        if let snap = entry.snapshot {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 5) {
                    Image(systemName: snap.isActivePunch ? "clock.fill" : (snap.isOffDay ? "calendar" : "checkmark.circle.fill"))
                        .font(.caption2)
                        .foregroundStyle(statusColor(for: snap))
                    Text(snap.isSaturday ? "SAT" : "TODAY")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.secondary)
                    if snap.winterTimingsEnabled {
                        Image(systemName: "snowflake")
                            .font(.caption2)
                            .foregroundStyle(.cyan)
                    }
                    if snap.dataSource == .esproFallback {
                        Text("ESPro")
                            .font(.system(size: 8, weight: .bold))
                            .foregroundStyle(.blue)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(Color.blue.opacity(0.14), in: Capsule())
                    }
                    Spacer()
                }

                if snap.isActivePunch, let start = snap.effectiveStartDate ?? snap.inDate {
                    Text(start, style: .timer)
                        .font(.system(size: 24, weight: .bold, design: .rounded).monospacedDigit())
                        .minimumScaleFactor(0.75)

                    if let targetOut = snap.targetOutDate {
                        if entry.date < targetOut {
                            Text("Out \(TimeFormatting.timeOfDay12h(targetOut))")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.orange)
                        } else {
                            Text("Target Met ✓")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.green)
                        }
                    }
                } else if let dur = snap.completedDurationSeconds, snap.inDate != nil {
                    Text(TimeFormatting.hoursMinutes(dur))
                        .font(.system(size: 22, weight: .bold, design: .rounded).monospacedDigit())
                    Text(snap.statusLabel)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Text(snap.statusLabel)
                        .font(.title3.weight(.bold))
                    Text("No active punch")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 0)

                if let pct = snap.payPeriodCurrentPct {
                    HStack(spacing: 4) {
                        Text("85% Cycle")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(String(format: "%.1f%%", pct))
                            .font(.caption2.weight(.bold).monospacedDigit())
                            .foregroundStyle(pct + 1e-6 >= 85 ? .green : .red)
                    }
                }
            }
        } else {
            emptyStateView
        }
    }

    // MARK: - Medium Notification Center / Desktop Widget

    @ViewBuilder
    private var mediumView: some View {
        if let snap = entry.snapshot {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(statusColor(for: snap))
                            .frame(width: 7, height: 7)
                        Text(snap.isSaturday ? "Saturday • Min 4h" : "Weekday • Min 7h")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        if snap.winterTimingsEnabled {
                            Label("+1h", systemImage: "snowflake")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.cyan)
                        }
                    }

                    if snap.isActivePunch, let start = snap.effectiveStartDate ?? snap.inDate {
                        Text(start, style: .timer)
                            .font(.system(size: 28, weight: .bold, design: .rounded).monospacedDigit())
                            .minimumScaleFactor(0.75)

                        if let targetOut = snap.targetOutDate {
                            ProgressView(
                                timerInterval: start...max(start.addingTimeInterval(60), targetOut),
                                countsDown: false
                            )
                            .tint(entry.date < targetOut ? .orange : .green)
                        }
                    } else if let dur = snap.completedDurationSeconds, snap.inDate != nil {
                        Text(TimeFormatting.hoursMinutes(dur))
                            .font(.system(size: 26, weight: .bold, design: .rounded).monospacedDigit())
                        Text(snap.statusLabel)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Text(snap.statusLabel)
                            .font(.title2.weight(.bold))
                        Text("No active punch")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Spacer(minLength: 0)

                    HStack(spacing: 4) {
                        if let inD = snap.inDate {
                            Text("In \(TimeFormatting.timeOfDay12h(inD))")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        if snap.isActivePunch, let targetOut = snap.targetOutDate {
                            Text(entry.date < targetOut
                                 ? "• Out \(TimeFormatting.timeOfDay12h(targetOut))"
                                 : "• Target Met ✓")
                                .font(.caption2.weight(.semibold).monospacedDigit())
                                .foregroundStyle(entry.date < targetOut ? .orange : .green)
                        } else if let outD = snap.outDate {
                            Text("• Out \(TimeFormatting.timeOfDay12h(outD))")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                    .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Divider()

                VStack(alignment: .leading, spacing: 5) {
                    Text("85% CYCLE")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.secondary)

                    if let pct = snap.payPeriodCurrentPct {
                        Text(String(format: "%.1f%%", pct))
                            .font(.system(size: 24, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(pct + 1e-6 >= 85 ? .green : .red)
                    } else {
                        Text("—")
                            .font(.system(size: 24, weight: .bold, design: .rounded))
                            .foregroundStyle(.secondary)
                    }

                    if let budget = snap.payPeriodLeaveBudgetDays {
                        Text(budget >= 0
                             ? String(format: "%.1fd leave left", budget)
                             : String(format: "Over %.1fd", abs(budget)))
                            .font(.caption2.weight(.semibold).monospacedDigit())
                            .foregroundStyle(budget >= 0 ? Color.primary : Color.red)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 0)

                    if let title = snap.payPeriodTitle {
                        Text(title)
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                }
                .frame(width: 112, alignment: .leading)
            }
        } else {
            emptyStateView
        }
    }

    private var emptyStateView: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("KP Attendance", systemImage: "clock.badge.checkmark")
                .font(.caption.weight(.bold))
            Text("Open KP Attendance to sync your schedule and 85% cycle.")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func statusColor(for snap: SharedPunchSnapshot) -> Color {
        if snap.isActivePunch {
            if let targetOut = snap.targetOutDate, entry.date >= targetOut {
                return .green
            }
            return .orange
        }
        if snap.isOffDay { return .secondary }
        if snap.statusLabel.lowercased() == "absent" { return .red }
        return .green
    }
}
