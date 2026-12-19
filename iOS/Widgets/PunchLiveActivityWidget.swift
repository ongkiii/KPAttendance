import ActivityKit
import WidgetKit
import SwiftUI
import UIKit
import KPAttendanceCore

struct PunchLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: PunchActivityAttributes.self) { context in
            // Lock Screen / Banner Live Activity
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    let targetCompact = TimeFormatting.compactHoursMinutes(context.attributes.targetDurationSeconds)
                    Label(
                        context.attributes.isSaturday ? "Saturday Shift (\(targetCompact))" : "Campus Shift (\(targetCompact))",
                        systemImage: "clock.badge.checkmark.fill"
                    )
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                    Spacer()

                    if let pct = context.state.payPeriodPct {
                        Text(String(format: "85%% Cycle: %.1f%%", pct))
                            .font(.caption2.weight(.bold).monospacedDigit())
                            .foregroundStyle(pct >= 85 ? .green : .red)
                    }
                }

                HStack(alignment: .firstTextBaseline) {
                    Text(context.attributes.effectiveStart, style: .timer)
                        .font(.system(size: 30, weight: .bold, design: .rounded).monospacedDigit())

                    Spacer()

                    VStack(alignment: .trailing, spacing: 2) {
                        Text("In \(context.attributes.inTimeDisplay)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Text("Min Out \(TimeFormatting.timeOfDay12h(context.attributes.targetOut))")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.orange)
                    }
                }

                ProgressView(
                    timerInterval: context.attributes.effectiveStart...context.attributes.targetOut,
                    countsDown: false
                )
                .tint(.orange)
            }
            .padding(14)
            .activityBackgroundTint(Color(.systemBackground).opacity(0.9))
            .activitySystemActionForegroundColor(.primary)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Elapsed")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Text(context.attributes.effectiveStart, style: .timer)
                            .font(.headline.monospacedDigit())
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text("Min Out")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Text(TimeFormatting.timeOfDay12h(context.attributes.targetOut))
                            .font(.headline.monospacedDigit())
                            .foregroundStyle(.orange)
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 6) {
                        ProgressView(
                            timerInterval: context.attributes.effectiveStart...context.attributes.targetOut,
                            countsDown: false
                        )
                        .tint(.orange)
                        HStack {
                            Text("Punched in \(context.attributes.inTimeDisplay)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Spacer()
                            if let budget = context.state.leaveBudgetDays {
                                Text(String(format: "Leave left: %.1fd", budget))
                                    .font(.caption2.monospacedDigit())
                            }
                        }
                    }
                }
            } compactLeading: {
                Image(systemName: "clock.fill")
                    .foregroundStyle(.orange)
            } compactTrailing: {
                Text(context.attributes.effectiveStart, style: .timer)
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .frame(maxWidth: 52)
            } minimal: {
                Image(systemName: "clock.fill")
                    .foregroundStyle(.orange)
            }
        }
    }
}
