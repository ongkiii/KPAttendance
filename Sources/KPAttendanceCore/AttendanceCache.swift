import Foundation

/// Caches fetched month snapshots locally in Application Support so the app opens instantaneously.
public final class AttendanceCache: @unchecked Sendable {
    private let directoryURL: URL
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    public init(directoryURL: URL? = nil) {
        if let directoryURL {
            self.directoryURL = directoryURL
        } else if let groupContainer = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: SharedWidgetStorage.appGroupIdentifier
        ) {
            self.directoryURL = groupContainer.appendingPathComponent("KPAttendance", isDirectory: true)
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSTemporaryDirectory())
            self.directoryURL = appSupport.appendingPathComponent("KPAttendance", isDirectory: true)
        }
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        self.encoder = enc

        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        self.decoder = dec
    }

    private func fileURL(year: Int, monthIndex: Int) -> URL {
        directoryURL.appendingPathComponent(String(format: "snapshot-%04d-%02d.json", year, monthIndex))
    }

    public func save(_ snapshot: AttendanceSnapshot) throws {
        try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        let data = try encoder.encode(snapshot)
        try data.write(to: fileURL(year: snapshot.year, monthIndex: snapshot.monthIndex), options: .atomic)
    }

    public func load(year: Int, monthIndex: Int) -> AttendanceSnapshot? {
        let url = fileURL(year: year, monthIndex: monthIndex)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? decoder.decode(AttendanceSnapshot.self, from: data)
    }

    public func clearAll() {
        try? FileManager.default.removeItem(at: directoryURL)
    }
}
