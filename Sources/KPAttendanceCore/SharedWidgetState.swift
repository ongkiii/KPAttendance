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
    public let dataSource: AttendanceDataSource?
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
        dataSource: AttendanceDataSource? = nil,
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
        self.dataSource = dataSource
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

public struct WidgetSharingStatus: Sendable, Equatable {
    public let defaultGroupIdentifier: String
    public let resolvedGroupIdentifier: String
    public let provisionedGroupIdentifiers: [String]
    public let containerAccessible: Bool
    public let hasSnapshotFile: Bool
    public let hasDefaultsData: Bool
    public let snapshotSyncedAt: Date?

    public var isHealthy: Bool {
        containerAccessible && (hasSnapshotFile || hasDefaultsData)
    }

    public var detailMessage: String {
        #if os(macOS)
        if hasSnapshotFile || hasDefaultsData {
            return "macOS shared App Support sync is active."
        }
        return "Waiting for first attendance sync."
        #else
        if !containerAccessible {
            if provisionedGroupIdentifiers.isEmpty {
                return "App Group missing from signing profile. Sideloading with a cert that has no App Groups blocks app-to-widget sharing."
            }
            return "App Group container unavailable (\(resolvedGroupIdentifier))."
        }
        if hasSnapshotFile || hasDefaultsData {
            return "Shared container active (\(resolvedGroupIdentifier))."
        }
        return "Shared container ready (\(resolvedGroupIdentifier)); open Today tab to sync."
        #endif
    }
}

public enum SharedWidgetStorage {
    public static let appGroupIdentifier = "group.com.angkit.KPAttendance"
    private static let snapshotKey = "kp.widget.sharedPunchSnapshot.v1"

    private struct ResolvedGroupConfig: Sendable {
        let primaryIdentifier: String
        let provisionedIdentifiers: [String]
        let candidateIdentifiers: [String]
    }

    private static let resolvedConfig: ResolvedGroupConfig = resolveGroupConfiguration()

    public static var resolvedAppGroupIdentifier: String {
        resolvedConfig.primaryIdentifier
    }

    /// Extracts provisioned App Group identifiers from an `embedded.mobileprovision` CMS/PKCS#7 blob.
    public static func parseAppGroups(fromProvisioningData data: Data) -> [String] {
        let startMarker = Data("<plist".utf8)
        let endMarker = Data("</plist>".utf8)
        guard let startRange = data.range(of: startMarker),
              let endRange = data.range(of: endMarker, in: startRange.lowerBound..<data.endIndex) else {
            return []
        }

        let plistData = data[startRange.lowerBound..<endRange.upperBound]
        guard let plist = try? PropertyListSerialization.propertyList(
            from: Data(plistData),
            options: [],
            format: nil
        ) as? [String: Any],
        let entitlements = plist["Entitlements"] as? [String: Any] else {
            return []
        }

        if let groups = entitlements["com.apple.security.application-groups"] as? [String] {
            return groups
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
        }
        if let single = entitlements["com.apple.security.application-groups"] as? String {
            let trimmed = single.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? [] : [trimmed]
        }
        return []
    }

    private static func resolveGroupConfiguration() -> ResolvedGroupConfig {
        #if os(macOS)
        return ResolvedGroupConfig(
            primaryIdentifier: appGroupIdentifier,
            provisionedIdentifiers: [appGroupIdentifier],
            candidateIdentifiers: [appGroupIdentifier]
        )
        #else
        var provisioned: [String] = []
        let candidateProvisionURLs: [URL?] = [
            Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
            // Extensions inside `PlugIns/*.appex` fall back to the host `.app` bundle if needed.
            Bundle.main.bundleURL
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .appendingPathComponent("embedded.mobileprovision")
        ]
        for case let url? in candidateProvisionURLs {
            if let data = try? Data(contentsOf: url) {
                let parsed = parseAppGroups(fromProvisioningData: data)
                if !parsed.isEmpty {
                    provisioned = parsed
                    break
                }
            }
        }

        var orderedCandidates: [String] = []
        func appendUnique(_ id: String) {
            if !orderedCandidates.contains(id) {
                orderedCandidates.append(id)
            }
        }

        if provisioned.contains(appGroupIdentifier) {
            appendUnique(appGroupIdentifier)
        }
        for id in provisioned where id.localizedCaseInsensitiveContains("KPAttendance") {
            appendUnique(id)
        }
        for id in provisioned {
            appendUnique(id)
        }
        appendUnique(appGroupIdentifier)

        let working = orderedCandidates.first {
            FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: $0) != nil
        }
        let primary = working ?? orderedCandidates.first ?? appGroupIdentifier

        return ResolvedGroupConfig(
            primaryIdentifier: primary,
            provisionedIdentifiers: provisioned,
            candidateIdentifiers: orderedCandidates
        )
        #endif
    }

    private static var defaults: UserDefaults {
        UserDefaults(suiteName: resolvedAppGroupIdentifier) ?? .standard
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
        for identifier in resolvedConfig.candidateIdentifiers {
            if let url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: identifier) {
                return url
            }
        }
        return nil
        #endif
    }

    private static var sharedSnapshotFileURL: URL? {
        sharedContainerDirectoryURL?.appendingPathComponent("widget-snapshot.json")
    }

    public static func diagnostics() -> WidgetSharingStatus {
        let dirURL = sharedContainerDirectoryURL
        let fileURL = sharedSnapshotFileURL
        let hasFile = fileURL.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
        let hasDefaults = defaults.data(forKey: snapshotKey) != nil
        let loaded = load()
        return WidgetSharingStatus(
            defaultGroupIdentifier: appGroupIdentifier,
            resolvedGroupIdentifier: resolvedAppGroupIdentifier,
            provisionedGroupIdentifiers: resolvedConfig.provisionedIdentifiers,
            containerAccessible: dirURL != nil,
            hasSnapshotFile: hasFile,
            hasDefaultsData: hasDefaults,
            snapshotSyncedAt: loaded?.syncedAt
        )
    }

    public static func save(_ snapshot: SharedPunchSnapshot) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(snapshot) {
            let suite = defaults
            suite.set(data, forKey: snapshotKey)
            suite.synchronize()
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
        let suite = defaults
        suite.removeObject(forKey: snapshotKey)
        suite.synchronize()
        if let fileURL = sharedSnapshotFileURL {
            try? FileManager.default.removeItem(at: fileURL)
        }
        #if canImport(WidgetKit)
        WidgetCenter.shared.reloadAllTimelines()
        #endif
    }
}
