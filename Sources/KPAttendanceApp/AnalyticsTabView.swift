import SwiftUI
import Charts
import KPAttendanceCore

struct AnalyticsTabView: View {
    @Bindable var store: AttendanceStore

    private var punchedDays: [AttendanceDay] {
        store.activeDays
            .filter { $0.inDate != nil }
            .sorted { $0.date < $1.date }
    }

    private var weekdayPunches: [AttendanceDay] {
        punchedDays.filter { !store.policy.isSaturday($0.date) && !store.policy.isSunday($0.date) }
    }

    private var saturdayPunches: [AttendanceDay] {
        punchedDays.filter { store.policy.isSaturday($0.date) }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                summaryComparisonRow

                punchWindowChartCard

                monthlyHoursTrendCard
            }
            .padding(22)
        }
    }

    private var summaryComparisonRow: some View {
        let weekdayAvg = averageDuration(weekdayPunches)
        let saturdayAvg = averageDuration(saturdayPunches)
        let longestDay = punchedDays.max {
            $0.workedDuration(at: store.now, policy: store.policy, mode: store.mode(for: $0))
                < $1.workedDuration(at: store.now, policy: store.policy, mode: store.mode(for: $1))
        }
        let earliestIn = punchedDays.compactMap(\.inDate).min { hourOfDay($0) < hourOfDay($1) }
        let fullDaySats = saturdayPunches.filter { store.mode(for: $0) == .fullDay }.count

        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 200, maximum: 320), spacing: 14)], spacing: 14) {
            AnalyticsMetricCard(
                title: "Weekday Average",
                value: weekdayAvg.map { TimeFormatting.hoursMinutes($0) } ?? "—",
                detail: "Target \(TimeFormatting.hoursMinutes(store.policy.weekdayTargetSeconds)) across \(weekdayPunches.count) days",
                tint: .accentColor
            )
            AnalyticsMetricCard(
                title: "Saturday Average",
                value: saturdayAvg.map { TimeFormatting.hoursMinutes($0) } ?? "—",
                detail: fullDaySats > 0
                    ? "\(saturdayPunches.count) Saturdays (\(fullDaySats) Full Day)"
                    : "Target \(TimeFormatting.hoursMinutes(store.policy.saturdayTargetSeconds)) across \(saturdayPunches.count) Saturdays",
                tint: AppTheme.offDayColor
            )
            AnalyticsMetricCard(
                title: "Longest Day",
                value: longestDay.map { TimeFormatting.hoursMinutes($0.workedDuration(at: store.now, policy: store.policy, mode: store.mode(for: $0))) } ?? "—",
                detail: longestDay.map { TimeFormatting.shortDate($0.date) } ?? "No records",
                tint: AppTheme.metColor
            )
            AnalyticsMetricCard(
                title: "Earliest Punch-In",
                value: earliestIn.map { TimeFormatting.timeOfDay12h($0) } ?? "—",
                detail: earliestIn.map { TimeFormatting.shortDate($0) } ?? "No records",
                tint: AppTheme.activeColor
            )
        }
    }

    private var punchWindowChartCard: some View {
        let days = punchedDays.filter { $0.outDate != nil || $0.status == .inProgress }

        return VStack(alignment: .leading, spacing: 12) {
            Text("Daily In & Out Span")
                .font(.headline)
            Text("Visualizes arrival and departure hours across the month (24h clock)")
                .font(.caption)
                .foregroundStyle(.secondary)

            if days.isEmpty {
                ContentUnavailableView(
                    "Not Enough Data",
                    systemImage: "chart.xyaxis.line",
                    description: Text("Punch records will appear here once synced.")
                )
                .frame(height: 210)
            } else {
                Chart(days) { day in
                    if let inDate = day.inDate {
                        let dayMode = store.mode(for: day)
                        let startH = hourOfDay(inDate)
                        let endH = hourOfDay(day.outDate ?? store.now)
                        let tint = day.badgeColor(policy: store.policy, mode: dayMode, at: store.now)

                        BarMark(
                            x: .value("Date", TimeFormatting.shortDate(day.date)),
                            yStart: .value("In", startH),
                            yEnd: .value("Out", max(startH + 0.1, endH))
                        )
                        .foregroundStyle(tint.opacity(0.75))
                        .cornerRadius(4)
                    }
                }
                .chartYScale(domain: 6...22)
                .chartYAxis {
                    AxisMarks(values: [6, 8, 10, 12, 14, 16, 18, 20, 22]) { value in
                        AxisGridLine()
                        AxisValueLabel {
                            if let hr = value.as(Int.self) {
                                Text(String(format: "%02d:00", hr))
                                    .font(.caption2.monospacedDigit())
                            }
                        }
                    }
                }
                .frame(height: 230)
            }
        }
        .surfaceCard()
    }

    private var monthlyHoursTrendCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Daily Balance (+/- Target)")
                .font(.headline)
            Text("Bars above 0 show surplus hours; bars below 0 show shortfall relative to 7h (Mon–Fri) / 4h (Sat)")
                .font(.caption)
                .foregroundStyle(.secondary)

            if punchedDays.isEmpty {
                ContentUnavailableView(
                    "No Data",
                    systemImage: "chart.bar.xaxis",
                    description: Text("Select a month with attendance records.")
                )
                .frame(height: 200)
            } else {
                Chart(punchedDays) { day in
                    let dayMode = store.mode(for: day)
                    let deltaHours = (day.deltaSeconds(policy: store.policy, mode: dayMode, at: store.now) ?? 0) / 3600.0
                    BarMark(
                        x: .value("Date", TimeFormatting.shortDate(day.date)),
                        y: .value("Balance", deltaHours)
                    )
                    .foregroundStyle(deltaHours >= 0 ? AppTheme.metColor : AppTheme.deficitColor)
                    .cornerRadius(4)

                    RuleMark(y: .value("Zero", 0))
                        .foregroundStyle(Color.secondary.opacity(0.5))
                }
                .chartYAxisLabel("Hours (+/-)")
                .frame(height: 210)
            }
        }
        .surfaceCard()
    }

    private func averageDuration(_ days: [AttendanceDay]) -> TimeInterval? {
        guard !days.isEmpty else { return nil }
        let total = days.reduce(0.0) { $0 + $1.workedDuration(at: store.now, policy: store.policy, mode: store.mode(for: $1)) }
        return total / Double(days.count)
    }

    private func hourOfDay(_ date: Date) -> Double {
        let cal = Calendar.ist
        let h = cal.component(.hour, from: date)
        let m = cal.component(.minute, from: date)
        return Double(h) + Double(m) / 60.0
    }
}

private struct AnalyticsMetricCard: View {
    let title: String
    let value: String
    let detail: String
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.title2.weight(.bold).monospacedDigit())
                .foregroundStyle(tint)
            Text(detail)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .surfaceCard(cornerRadius: 14, padding: 16)
    }
}
