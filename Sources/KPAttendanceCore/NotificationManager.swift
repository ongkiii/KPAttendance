import Foundation
import UserNotifications

@MainActor
public final class NotificationManager {
    private let defaults = UserDefaults.standard
    private let lastNotifiedDateKey = "kp.attendance.lastTargetNotifiedDate"
    private let scheduledIdentifierPrefix = "kp.target.scheduled."

    public init() {}

    private var canUseNotificationCenter: Bool {
        #if os(iOS)
        return true
        #else
        return Bundle.main.bundleURL.pathExtension == "app" && Bundle.main.bundleIdentifier != nil
        #endif
    }

    public func requestAuthorizationIfNeeded() async {
        guard canUseNotificationCenter else { return }
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        if settings.authorizationStatus == .notDetermined {
            _ = try? await center.requestAuthorization(options: [.alert, .sound])
        }
    }

    /// Clears today's already-notified marker if a schedule mode change raised the target above worked hours.
    public func resetNotifiedIfTargetNotMet(
        for day: AttendanceDay,
        policy: SchedulePolicy,
        mode: DayScheduleMode,
        now: Date
    ) {
        guard !day.meetsTarget(policy: policy, mode: mode, at: now) else { return }
        if defaults.string(forKey: lastNotifiedDateKey) == day.dateString {
            defaults.removeObject(forKey: lastNotifiedDateKey)
        }
    }

    /// Fires an immediate notification if the active punch already reached target (macOS live loop).
    public func notifyTargetReachedIfNeeded(
        for day: AttendanceDay,
        policy: SchedulePolicy,
        mode: DayScheduleMode = .standard,
        now: Date
    ) {
        guard canUseNotificationCenter else { return }
        guard day.status == .inProgress else { return }

        let target = policy.targetSeconds(for: day.date, mode: mode)
        guard target > 0 else { return }

        let worked = day.workedDuration(at: now, policy: policy, mode: mode)
        guard worked >= target else { return }

        guard defaults.string(forKey: lastNotifiedDateKey) != day.dateString else { return }
        defaults.set(day.dateString, forKey: lastNotifiedDateKey)

        let content = UNMutableNotificationContent()
        content.title = "Minimum Hours Reached"
        let targetFormatted = TimeFormatting.hoursMinutes(target)
        let effectiveIn = day.effectiveCountingStartDate(policy: policy, mode: mode) ?? day.inDate
        let inTime = effectiveIn.map { TimeFormatting.timeOfDay12h($0) } ?? day.inTimeText
        content.body = "You've completed \(targetFormatted) today (counting from \(inTime)). You're clear to punch out!"
        content.sound = .default

        let request = UNNotificationRequest(
            identifier: "kp.target.\(day.dateString)",
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request)
    }

    /// Schedules a local notification at the exact target punch-out timestamp (critical on iOS when suspended).
    public func scheduleTargetNotificationIfNeeded(
        for day: AttendanceDay,
        policy: SchedulePolicy,
        mode: DayScheduleMode = .standard,
        now: Date = Date()
    ) {
        guard canUseNotificationCenter else { return }
        let center = UNUserNotificationCenter.current()
        let identifier = scheduledIdentifierPrefix + day.dateString
        center.removePendingNotificationRequests(withIdentifiers: [identifier])

        guard day.status == .inProgress,
              let targetOut = day.targetPunchOutDate(policy: policy, mode: mode) else {
            return
        }

        let remaining = targetOut.timeIntervalSince(now)
        guard remaining > 5 else { return }

        let target = policy.targetSeconds(for: day.date, mode: mode)
        let content = UNMutableNotificationContent()
        content.title = "Minimum Hours Completed"
        content.body = "You've reached \(TimeFormatting.hoursMinutes(target)) for today (target \(TimeFormatting.timeOfDay12h(targetOut))). You can punch out now!"
        content.sound = .default

        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: remaining, repeats: false)
        let request = UNNotificationRequest(identifier: identifier, content: content, trigger: trigger)
        center.add(request)
    }
}
