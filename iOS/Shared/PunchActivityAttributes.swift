import Foundation
#if canImport(ActivityKit)
import ActivityKit

public struct PunchActivityAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable {
        public var statusLabel: String
        public var outTime: Date?
        public var winterTimingsEnabled: Bool
        public var payPeriodPct: Double?
        public var leaveBudgetDays: Double?

        public init(
            statusLabel: String,
            outTime: Date? = nil,
            winterTimingsEnabled: Bool = true,
            payPeriodPct: Double? = nil,
            leaveBudgetDays: Double? = nil
        ) {
            self.statusLabel = statusLabel
            self.outTime = outTime
            self.winterTimingsEnabled = winterTimingsEnabled
            self.payPeriodPct = payPeriodPct
            self.leaveBudgetDays = leaveBudgetDays
        }
    }

    public var employeeName: String
    public var dateString: String
    public var isSaturday: Bool
    public var inTimeDisplay: String
    public var effectiveStart: Date
    public var targetOut: Date
    public var targetDurationSeconds: TimeInterval

    public init(
        employeeName: String,
        dateString: String,
        isSaturday: Bool,
        inTimeDisplay: String,
        effectiveStart: Date,
        targetOut: Date,
        targetDurationSeconds: TimeInterval
    ) {
        self.employeeName = employeeName
        self.dateString = dateString
        self.isSaturday = isSaturday
        self.inTimeDisplay = inTimeDisplay
        self.effectiveStart = effectiveStart
        self.targetOut = targetOut
        self.targetDurationSeconds = targetDurationSeconds
    }
}
#endif
