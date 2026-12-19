import WidgetKit
import SwiftUI
import KPAttendanceCore

struct AttendanceWidgetEntry: TimelineEntry {
    let date: Date
    let snapshot: SharedPunchSnapshot?
}

struct AttendanceTimelineProvider: TimelineProvider {
    func placeholder(in context: Context) -> AttendanceWidgetEntry {
        let now = Date()
        let sample = SharedPunchSnapshot(
            employeeName: "DEMO FACULTY",
            employeeId: "1000001",
            dateString: "05-12-2026",
            statusLabel: "Active",
            isActivePunch: true,
            isOffDay: false,
            isSaturday: true,
            winterTimingsEnabled: true,
            inDate: now.addingTimeInterval(-2 * 3600),
            effectiveStartDate: now.addingTimeInterval(-2 * 3600),
            outDate: nil,
            targetOutDate: now.addingTimeInterval(2 * 3600),
            targetSeconds: 4 * 3600,
            completedDurationSeconds: nil,
            payPeriodCurrentPct: 100.0,
            payPeriodProjectedPct: 100.0,
            payPeriodLeaveBudgetDays: 3.15,
            payPeriodTitle: "28 Nov – 27 Dec 2026",
            syncedAt: now
        )
        return AttendanceWidgetEntry(date: now, snapshot: sample)
    }

    func getSnapshot(in context: Context, completion: @escaping (AttendanceWidgetEntry) -> Void) {
        completion(AttendanceWidgetEntry(date: Date(), snapshot: SharedWidgetStorage.load()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<AttendanceWidgetEntry>) -> Void) {
        let now = Date()
        let snap = SharedWidgetStorage.load()
        var entries: [AttendanceWidgetEntry] = [AttendanceWidgetEntry(date: now, snapshot: snap)]

        // Add timeline refreshes every 15 minutes and at the exact targetOut transition.
        if let targetOut = snap?.targetOutDate, targetOut > now {
            entries.append(AttendanceWidgetEntry(date: targetOut, snapshot: snap))
        }
        let nextRefresh = Calendar.current.date(byAdding: .minute, value: 15, to: now) ?? now.addingTimeInterval(900)
        completion(Timeline(entries: entries, policy: .after(nextRefresh)))
    }
}

struct AttendanceHomeAndLockWidget: Widget {
    let kind = "AttendanceHomeAndLockWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: AttendanceTimelineProvider()) { entry in
            AttendanceWidgetEntryView(entry: entry)
                .widgetURL(URL(string: "kpattendance://refresh"))
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("KP Attendance")
        .description("Live punch timer, target punch-out time, and 85% pay-period status.")
        .supportedFamilies([
            .systemSmall,
            .systemMedium,
            .accessoryCircular,
            .accessoryRectangular,
            .accessoryInline
        ])
    }
}

struct AttendanceWidgetEntryView: View {
    @Environment(\.widgetFamily) private var family
    let entry: AttendanceWidgetEntry

    var body: some View {
        switch family {
        case .systemSmall:
            smallHomeView
        case .systemMedium:
            mediumHomeView
        case .accessoryCircular:
            lockCircularView
        case .accessoryRectangular:
            lockRectangularView
        case .accessoryInline:
            lockInlineView
        default:
            smallHomeView
        }
    }

    // MARK: - Home Screen Small

    @ViewBuilder
    private var smallHomeView: some View {
        if let snap = entry.snapshot {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Image(systemName: snap.isActivePunch ? "clock.fill" : "checkmark.circle.fill")
                        .foregroundStyle(snap.isActivePunch ? .orange : .green)
                    Text(snap.isSaturday ? "SAT" : "TODAY")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.secondary)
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
                } else {
                    Text(snap.completedDurationSeconds.map { TimeFormatting.hoursMinutes($0) } ?? snap.statusLabel)
                        .font(.title3.weight(.bold).monospacedDigit())
                }

                Spacer()

                if let pct = snap.payPeriodCurrentPct {
                    HStack(spacing: 4) {
                        Text("85% Cycle:")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Text(String(format: "%.0f%%", pct))
                            .font(.caption2.weight(.bold).monospacedDigit())
                            .foregroundStyle(pct >= 85 ? .green : .red)
                    }
                }
            }
        } else {
            let diag = SharedWidgetStorage.diagnostics()
            VStack(alignment: .leading, spacing: 6) {
                Image(systemName: diag.containerAccessible ? "arrow.triangle.2.circlepath" : "exclamationmark.triangle")
                    .foregroundStyle(diag.containerAccessible ? Color.accentColor : Color.orange)
                Text("KP Attendance")
                    .font(.caption.weight(.bold))
                Text(diag.containerAccessible
                     ? "Tap widget to sync."
                     : "App Group missing in signing cert.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
            }
        }
    }

    // MARK: - Home Screen Medium

    @ViewBuilder
    private var mediumHomeView: some View {
        if let snap = entry.snapshot {
            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    let targetLabel = snap.targetSeconds > 0
                        ? TimeFormatting.compactHoursMinutes(snap.targetSeconds)
                        : (snap.isSaturday ? "4h" : "7h")
                    Text(snap.isSaturday ? "Saturday • Min \(targetLabel)" : "Weekday • Min \(targetLabel)")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)

                    if snap.isActivePunch, let start = snap.effectiveStartDate ?? snap.inDate {
                        Text(start, style: .timer)
                            .font(.system(size: 28, weight: .bold, design: .rounded).monospacedDigit())
                        if let inD = snap.inDate {
                            Text("In \(TimeFormatting.timeOfDay12h(inD))")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        if let targetOut = snap.targetOutDate {
                            Text(entry.date < targetOut
                                 ? "Target Out: \(TimeFormatting.timeOfDay12h(targetOut))"
                                 : "Minimum Reached ✓")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(entry.date < targetOut ? .orange : .green)
                        }
                    } else {
                        Text(snap.completedDurationSeconds.map { TimeFormatting.hms($0) } ?? snap.statusLabel)
                            .font(.title2.weight(.bold).monospacedDigit())
                        Text(snap.statusLabel)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Divider()

                VStack(alignment: .leading, spacing: 6) {
                    Text("85% PAY PERIOD")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.secondary)

                    if let pct = snap.payPeriodCurrentPct {
                        Text(String(format: "%.1f%%", pct))
                            .font(.title2.weight(.bold).monospacedDigit())
                            .foregroundStyle(pct >= 85 ? .green : .red)
                    } else {
                        Text("—")
                            .font(.title2.weight(.bold))
                    }

                    if let budget = snap.payPeriodLeaveBudgetDays {
                        Text(String(format: "Leave left: %.1fd", budget))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }

                    if let title = snap.payPeriodTitle {
                        Text(title)
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                }
                Spacer()
            }
        } else {
            let diag = SharedWidgetStorage.diagnostics()
            HStack {
                Image(systemName: diag.containerAccessible ? "clock.badge.checkmark" : "exclamationmark.triangle")
                    .font(.title2)
                    .foregroundStyle(diag.containerAccessible ? Color.accentColor : Color.orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text("KP Attendance")
                        .font(.headline)
                    Text(diag.containerAccessible
                         ? "Tap to open & sync live punch data."
                         : "App Group missing in signing profile. Check Settings in app.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
        }
    }

    // MARK: - Lock Screen Widgets

    @ViewBuilder
    private var lockCircularView: some View {
        if let snap = entry.snapshot, snap.targetSeconds > 0 {
            let worked = snap.workedDuration(at: entry.date)
            let progress = min(max(worked / snap.targetSeconds, 0), 1)
            Gauge(value: progress) {
                Image(systemName: progress >= 1 ? "checkmark" : "clock")
            } currentValueLabel: {
                Text("\(Int((progress * 100).rounded()))%")
                    .font(.caption2.monospacedDigit())
            }
            .gaugeStyle(.accessoryCircular)
        } else {
            ZStack {
                AccessoryWidgetBackground()
                Image(systemName: "clock")
            }
        }
    }

    @ViewBuilder
    private var lockRectangularView: some View {
        if let snap = entry.snapshot {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    let targetLabel = snap.targetSeconds > 0
                        ? TimeFormatting.compactHoursMinutes(snap.targetSeconds)
                        : (snap.isSaturday ? "4h" : "7h")
                    Image(systemName: "clock.fill")
                    Text(snap.isSaturday ? "SAT \(targetLabel)" : "DAY \(targetLabel)")
                        .font(.caption2.weight(.bold))
                    if let pct = snap.payPeriodCurrentPct {
                        Text("• \(Int(pct.rounded()))%")
                            .font(.caption2.monospacedDigit())
                    }
                }

                if snap.isActivePunch, let start = snap.effectiveStartDate ?? snap.inDate {
                    Text(start, style: .timer)
                        .font(.headline.monospacedDigit())
                    if let targetOut = snap.targetOutDate {
                        Text(entry.date < targetOut
                             ? "Out \(TimeFormatting.timeOfDay12h(targetOut))"
                             : "Minimum Met ✓")
                            .font(.caption2)
                    }
                } else {
                    Text(snap.completedDurationSeconds.map { TimeFormatting.hoursMinutes($0) } ?? snap.statusLabel)
                        .font(.headline)
                }
            }
        } else {
            Text("KP Attendance: Sync")
                .font(.caption)
        }
    }

    @ViewBuilder
    private var lockInlineView: some View {
        if let snap = entry.snapshot, snap.isActivePunch, let targetOut = snap.targetOutDate {
            if entry.date < targetOut {
                Text("⏱ Out \(TimeFormatting.timeOfDay12h(targetOut))")
            } else {
                Text("✓ Target hours met")
            }
        } else if let pct = entry.snapshot?.payPeriodCurrentPct {
            Text("KP \(String(format: "%.0f%%", pct))")
        } else {
            Text("KP Attendance")
        }
    }
}
