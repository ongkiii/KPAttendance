import Foundation
import Observation

/// Canonical repository, versioning, and distribution metadata shared across macOS and iOS.
public enum AppMetadata {
    public static let githubOwner = "ongkiii"
    public static let githubRepo = "KPAttendance"
    public static let repoURL = URL(string: "https://github.com/ongkiii/KPAttendance")!
    public static let releasesURL = URL(string: "https://github.com/ongkiii/KPAttendance/releases")!
    public static let latestReleaseAPIURL = URL(string: "https://api.github.com/repos/ongkiii/KPAttendance/releases/latest")!
    public static let featherSourceURL = URL(string: "https://raw.githubusercontent.com/ongkiii/KPAttendance/feather-repo/feather-source.json")!
    public static let featherInstallURL = URL(string: "feather://source/https://raw.githubusercontent.com/ongkiii/KPAttendance/feather-repo/feather-source.json")!
    public static let defaultVersion = "1.1.11"

    public static var currentVersion: String {
        let raw = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if let raw, !raw.isEmpty {
            return raw
        }
        return defaultVersion
    }

    public static var currentBuild: String {
        let raw = (Bundle.main.infoDictionary?["CFBundleVersion"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if let raw, !raw.isEmpty {
            return raw
        }
        return "1"
    }

    public static var versionDisplayString: String {
        "v\(currentVersion) (build \(currentBuild))"
    }

    /// Compares semantic version tags such as "v1.1.1" and "1.1.0".
    public static func isNewerVersion(_ candidate: String, than current: String) -> Bool {
        let lhs = parseVersionComponents(candidate)
        let rhs = parseVersionComponents(current)
        let maxCount = max(lhs.count, rhs.count)
        guard maxCount > 0 else { return false }

        for index in 0..<maxCount {
            let l = index < lhs.count ? lhs[index] : 0
            let r = index < rhs.count ? rhs[index] : 0
            if l != r {
                return l > r
            }
        }
        return false
    }

    private static func parseVersionComponents(_ raw: String) -> [Int] {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.lowercased().hasPrefix("v") {
            cleaned.removeFirst()
        }
        if let dash = cleaned.firstIndex(of: "-") {
            cleaned = String(cleaned[..<dash])
        }
        if let plus = cleaned.firstIndex(of: "+") {
            cleaned = String(cleaned[..<plus])
        }
        return cleaned.split(separator: ".").map { Int($0) ?? 0 }
    }
}

public struct GitHubReleaseAsset: Codable, Sendable, Equatable, Identifiable {
    public let name: String
    public let size: Int
    public let browserDownloadUrl: URL

    public var id: String { name }

    enum CodingKeys: String, CodingKey {
        case name
        case size
        case browserDownloadUrl = "browser_download_url"
    }

    public init(name: String, size: Int, browserDownloadUrl: URL) {
        self.name = name
        self.size = size
        self.browserDownloadUrl = browserDownloadUrl
    }
}

public struct GitHubReleaseInfo: Codable, Sendable, Equatable {
    public let tagName: String
    public let name: String
    public let body: String
    public let htmlUrl: URL
    public let publishedAt: String?
    public let assets: [GitHubReleaseAsset]

    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case name
        case body
        case htmlUrl = "html_url"
        case publishedAt = "published_at"
        case assets
    }

    public init(
        tagName: String,
        name: String,
        body: String,
        htmlUrl: URL,
        publishedAt: String? = nil,
        assets: [GitHubReleaseAsset] = []
    ) {
        self.tagName = tagName
        self.name = name
        self.body = body
        self.htmlUrl = htmlUrl
        self.publishedAt = publishedAt
        self.assets = assets
    }

    public var macDownloadURL: URL? {
        assets.first(where: { $0.name.lowercased().hasSuffix(".zip") && $0.name.lowercased().contains("macos") })?.browserDownloadUrl
    }

    public var ipaDownloadURL: URL? {
        assets.first(where: { $0.name.lowercased().hasSuffix(".ipa") })?.browserDownloadUrl
    }

    public var apkDownloadURL: URL? {
        assets.first(where: { $0.name.lowercased().hasSuffix(".apk") })?.browserDownloadUrl
    }

    public var windowsDownloadURL: URL? {
        assets.first(where: {
            let lower = $0.name.lowercased()
            return lower.contains("windows") && (lower.hasSuffix(".exe") || lower.hasSuffix(".msi"))
        })?.browserDownloadUrl
    }
}

/// Shared release & changelog checker against public GitHub Releases for both macOS and iOS.
@MainActor
@Observable
public final class ReleaseUpdater {
    public static let shared = ReleaseUpdater()

    public private(set) var isChecking = false
    public private(set) var latestRelease: GitHubReleaseInfo?
    public private(set) var errorMessage: String?
    public private(set) var lastCheckedAt: Date?

    @ObservationIgnored private let session: URLSession

    public init(session: URLSession? = nil) {
        if let session {
            self.session = session
        } else {
            let config = URLSessionConfiguration.default
            config.timeoutIntervalForRequest = 15
            config.timeoutIntervalForResource = 25
            config.requestCachePolicy = .reloadIgnoringLocalCacheData
            self.session = URLSession(configuration: config)
        }
    }

    public var hasUpdateAvailable: Bool {
        guard let latestRelease else { return false }
        return AppMetadata.isNewerVersion(latestRelease.tagName, than: AppMetadata.currentVersion)
    }

    public func checkForUpdates(force: Bool = false) async {
        if isChecking { return }
        if !force, let lastCheckedAt, Date().timeIntervalSince(lastCheckedAt) < 1800, latestRelease != nil {
            return
        }

        isChecking = true
        errorMessage = nil
        defer { isChecking = false }

        var request = URLRequest(url: AppMetadata.latestReleaseAPIURL)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("KPAttendance/\(AppMetadata.currentVersion)", forHTTPHeaderField: "User-Agent")

        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                errorMessage = "Unexpected response checking GitHub Releases."
                return
            }

            if http.statusCode == 404 {
                errorMessage = "No published releases yet on GitHub."
                lastCheckedAt = Date()
                return
            }

            guard (200...299).contains(http.statusCode) else {
                errorMessage = "GitHub Releases returned HTTP \(http.statusCode)."
                return
            }

            let decoded = try JSONDecoder().decode(GitHubReleaseInfo.self, from: data)
            latestRelease = decoded
            lastCheckedAt = Date()
        } catch {
            errorMessage = "Unable to check updates: \(error.localizedDescription)"
        }
    }
}
