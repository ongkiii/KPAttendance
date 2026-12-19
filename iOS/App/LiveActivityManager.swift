import Foundation
import Observation
import KPAttendanceCore
#if canImport(ActivityKit)
import ActivityKit
#endif
#if canImport(WidgetKit)
import WidgetKit
#endif

@MainActor
@Observable
final class LiveActivityManager {
    private(set) var isActivityActive: Bool = false
    private(set) var statusMessage: String?

    init() {
        #if canImport(ActivityKit)
        if #available(iOS 16.2, *) {
            isActivityActive = !Activity<PunchActivityAttributes>.activities.isEmpty
        }
        #endif
    }

    func syncWidgets() {
        #if canImport(WidgetKit)
        WidgetCenter.shared.reloadAllTimelines()
        #endif
    }

    func startOrUpdate(
        for day: AttendanceDay,
        profile: EmployeeProfile?,
        policy: SchedulePolicy,
        mode: DayScheduleMode,
        payPeriodEval: PayPeriodEvaluation?
    ) async {
        #if canImport(ActivityKit)
        guard #available(iOS 16.2, *) else { return }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            statusMessage = "Live Activities are disabled in iOS Settings."
            return
        }
        guard let inDate = day.inDate,
              let effectiveStart = day.effectiveCountingStartDate(policy: policy, mode: mode),
              let targetOut = day.targetPunchOutDate(policy: policy, mode: mode) else {
            return
        }

        let targetSeconds = policy.targetSeconds(for: day.date, mode: mode)
        let state = PunchActivityAttributes.ContentState(
            statusLabel: day.status.label,
            outTime: day.outDate,
            winterTimingsEnabled: policy.winterTimingsEnabled,
            payPeriodPct: payPeriodEval?.currentPercentage,
            leaveBudgetDays: payPeriodEval?.remainingLeaveBudgetWeight
        )

        if let existing = Activity<PunchActivityAttributes>.activities.first(where: { $0.attributes.dateString == day.dateString }) {
            let attributesUnchanged = abs(existing.attributes.targetDurationSeconds - targetSeconds) < 1 &&
                abs(existing.attributes.targetOut.timeIntervalSince(targetOut)) < 1 &&
                abs(existing.attributes.effectiveStart.timeIntervalSince(effectiveStart)) < 1
            if attributesUnchanged {
                await existing.update(ActivityContent(state: state, staleDate: nil))
                isActivityActive = true
                statusMessage = nil
                return
            }
        }

        // End stale activities from earlier days before starting today's activity.
        for old in Activity<PunchActivityAttributes>.activities {
            await old.end(nil, dismissalPolicy: .immediate)
        }

        let attributes = PunchActivityAttributes(
            employeeName: profile?.employeeName ?? "",
            dateString: day.dateString,
            isSaturday: policy.isSaturday(day.date),
            inTimeDisplay: TimeFormatting.timeOfDay12h(inDate),
            effectiveStart: effectiveStart,
            targetOut: targetOut,
            targetDurationSeconds: targetSeconds
        )

        do {
            _ = try Activity.request(
                attributes: attributes,
                content: ActivityContent(state: state, staleDate: targetOut.addingTimeInterval(3600 * 4)),
                pushType: nil
            )
            isActivityActive = true
            statusMessage = nil
        } catch {
            statusMessage = "Unable to start Live Activity: \(error.localizedDescription)"
        }
        #endif
    }

    func endAll() async {
        #if canImport(ActivityKit)
        guard #available(iOS 16.2, *) else { return }
        for activity in Activity<PunchActivityAttributes>.activities {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
        isActivityActive = false
        #endif
    }
}
