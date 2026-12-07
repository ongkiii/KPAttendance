import Foundation
#if os(macOS)
import Darwin
#endif
#if canImport(WidgetKit)
import WidgetKit
#endif

/// Lightweight snapshot shared between the main app, Home/Lock Screen widgets, and Live Activities.
public struct SharedPunchSnapshot: Codable, Equatable, Sendable {
    public let employeeName: String
    public let employeeId: String
    public let dateString: String
    public let statusLabel: String
    public let isActivePunch: Bool
    public let isOffDay: Bool
    public let isSaturday: Bool
    public let winterTimingsEnabled: Bool
    public let inDate: Date?
    public let effectiveStartDate: Date?
    public let outDate: Date?
    public let targetOutDate: Date?
    public let targetSeconds: TimeInterval
    public let completedDurationSeconds: TimeInterval?
    public let payPeriodCurrentPct: Double?
    public let payPeriodProjectedPct: Double?
    public let payPeriodLeaveBudgetDays: Double?
    public let payPeriodTitle: String?
    public let syncedAt: Date

    public init(
        employeeName: String,
        employeeId: String,
        dateString: String,
        statusLabel: String,
        isActivePunch: Bool,
        isOffDay: Bool,
        isSaturday: Bool,
        winterTimingsEnabled: Bool,
        inDate: Date?,
        effectiveStartDate: Date?,
        outDate: Date?,
        targetOutDate: Date?,
        targetSeconds: TimeInterval,
        completedDurationSeconds: TimeInterval?,
        payPeriodCurrentPct: Double?,
        payPeriodProjectedPct: Double?,
        payPeriodLeaveBudgetDays: Double?,
        payPeriodTitle: String?,
        syncedAt: Date = Date()
    ) {
        self.employeeName = employeeName
        self.employeeId = employeeId
        self.dateString = dateString
        self.statusLabel = statusLabel
        self.isActivePunch = isActivePunch
        self.isOffDay = isOffDay
        self.isSaturday = isSaturday
        self.winterTimingsEnabled = winterTimingsEnabled
        self.inDate = inDate
        self.effectiveStartDate = effectiveStartDate
        self.outDate = outDate
        self.targetOutDate = targetOutDate
        self.targetSeconds = targetSeconds
        self.completedDurationSeconds = completedDurationSeconds
        self.payPeriodCurrentPct = payPeriodCurrentPct
        self.payPeriodProjectedPct = payPeriodProjectedPct
        self.payPeriodLeaveBudgetDays = payPeriodLeaveBudgetDays
        self.payPeriodTitle = payPeriodTitle
        self.syncedAt = syncedAt
    }

    public func workedDuration(at now: Date = Date()) -> TimeInterval {
        if let completedDurationSeconds, !isActivePunch {
            return max(0, completedDurationSeconds)
        }
        guard let start = effectiveStartDate ?? inDate else {
            return max(0, completedDurationSeconds ?? 0)
        }
        let end = isActivePunch ? now : (outDate ?? now)
        return max(0, end.timeIntervalSince(start))
    }
}

public enum SharedWidgetStorage {
    public static let appGroupIdentifier = "group.com.angkit.KPAttendance"
    private static let snapshotKey = "kp.widget.sharedPunchSnapshot.v1"

    private static var defaults: UserDefaults {
        UserDefaults(suiteName: appGroupIdentifier) ?? .standard
    }

    private static var sharedContainerDirectoryURL: URL? {
        #if os(macOS)
        let realHome: URL = {
            if let pw = getpwuid(getuid()), let dir = pw.pointee.pw_dir {
                return URL(fileURLWithPath: String(cString: dir), isDirectory: true)
            }
            return FileManager.default.homeDirectoryForCurrentUser
        }()
        return realHome
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("Application Support", isDirectory: true)
            .appendingPathComponent("KPAttendance", isDirectory: true)
        #else
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupIdentifier)
        #endif
    }

    private static var sharedSnapshotFileURL: URL? {
        sharedContainerDirectoryURL?.appendingPathComponent("widget-snapshot.json")
    }

    public static func save(_ snapshot: SharedPunchSnapshot) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(snapshot) {
            defaults.set(data, forKey: snapshotKey)
            if let fileURL = sharedSnapshotFileURL {
                let dirURL = fileURL.deletingLastPathComponent()
                try? FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
                try? data.write(to: fileURL, options: .atomic)
            }
            #if canImport(WidgetKit)
            WidgetCenter.shared.reloadAllTimelines()
            #endif
        }
    }

    public static func load() -> SharedPunchSnapshot? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        if let fileURL = sharedSnapshotFileURL,
           let fileData = try? Data(contentsOf: fileURL),
           let decoded = try? decoder.decode(SharedPunchSnapshot.self, from: fileData) {
            return decoded
        }

        guard let data = defaults.data(forKey: snapshotKey) else { return nil }
        return try? decoder.decode(SharedPunchSnapshot.self, from: data)
    }

    public static func clear() {
        defaults.removeObject(forKey: snapshotKey)
        if let fileURL = sharedSnapshotFileURL {
            try? FileManager.default.removeItem(at: fileURL)
        }
        #if canImport(WidgetKit)
        WidgetCenter.shared.reloadAllTimelines()
        #endif
    }
}
