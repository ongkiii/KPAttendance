import Foundation
import Security
#if os(macOS)
import CryptoKit
#endif

public struct PortalCredentials: Codable, Equatable, Sendable {
    public let username: String
    public let password: String

    public init(username: String, password: String) {
        self.username = username
        self.password = password
    }
}

/// Authenticated ESPro ERP fallback session captured after interactive sign-in.
public struct ESProSession: Codable, Equatable, Sendable {
    public var token: String
    public var refreshToken: String
    public var campusIds: String
    public var loginId: String
    public var userName: String
    public var capturedAt: Date

    public init(
        token: String,
        refreshToken: String,
        campusIds: String = "2",
        loginId: String = "",
        userName: String = "",
        capturedAt: Date = Date()
    ) {
        self.token = token
        self.refreshToken = refreshToken
        self.campusIds = campusIds
        self.loginId = loginId
        self.userName = userName
        self.capturedAt = capturedAt
    }
}

public enum KeychainError: Error, LocalizedError, Equatable {
    case encodingFailed
    case unexpectedStatus(OSStatus)

    public var errorDescription: String? {
        switch self {
        case .encodingFailed:
            return "Failed to encode credentials for Keychain storage."
        case .unexpectedStatus(let status):
            if let msg = SecCopyErrorMessageString(status, nil) as String? {
                return "Keychain error (\(status)): \(msg)"
            }
            return "Keychain error (\(status))."
        }
    }
}

/// Persists KnowledgePro portal credentials and secondary ESPro fallback session.
/// - On macOS: uses an AES-GCM encrypted file in Application Support (POSIX 0600) with a shared
///   in-memory cache so ad-hoc signed updates never trigger repeated login Keychain password prompts.
/// - On iOS: uses the native iOS Keychain.
public final class KeychainStore: @unchecked Sendable {
    private let service: String
    private let accountKey = "knowledgepro.portal.credentials"
    private let esproAccountKey = "espro.portal.session"
    private let storageDirectory: URL?

    #if os(macOS)
    private static let lock = NSLock()
    nonisolated(unsafe) private static var memoryCache: [String: [String: Data]] = [:]
    #endif

    public init(service: String = "com.angkit.KPAttendance", storageDirectory: URL? = nil) {
        self.service = service
        #if os(macOS)
        if let storageDirectory {
            self.storageDirectory = storageDirectory
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSTemporaryDirectory())
            self.storageDirectory = appSupport.appendingPathComponent("KPAttendance", isDirectory: true)
        }
        #else
        self.storageDirectory = storageDirectory
        #endif
    }

    public func save(_ credentials: PortalCredentials) throws {
        try saveItem(credentials, account: accountKey)
    }

    public func load() throws -> PortalCredentials? {
        try loadItem(PortalCredentials.self, account: accountKey)
    }

    public func clear() throws {
        try clearItem(account: accountKey)
    }

    public func saveESProSession(_ session: ESProSession) throws {
        try saveItem(session, account: esproAccountKey)
    }

    public func loadESProSession() throws -> ESProSession? {
        try loadItem(ESProSession.self, account: esproAccountKey)
    }

    public func clearESProSession() throws {
        try clearItem(account: esproAccountKey)
    }

    private func saveItem<T: Encodable>(_ value: T, account: String) throws {
        let data = try JSONEncoder().encode(value)
        #if os(macOS)
        try saveToEncryptedFile(data, account: account)
        #else
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]

        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock
        ]

        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var newItem = query
            newItem[kSecValueData as String] = data
            newItem[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            let addStatus = SecItemAdd(newItem as CFDictionary, nil)
            guard addStatus == errSecSuccess else {
                throw KeychainError.unexpectedStatus(addStatus)
            }
        } else if status != errSecSuccess {
            throw KeychainError.unexpectedStatus(status)
        }
        #endif
    }

    private func loadItem<T: Decodable>(_ type: T.Type, account: String) throws -> T? {
        #if os(macOS)
        guard let data = loadFromEncryptedFile(account: account) else {
            return nil
        }
        return try JSONDecoder().decode(T.self, from: data)
        #else
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]

        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound {
            return nil
        }
        guard status == errSecSuccess else {
            throw KeychainError.unexpectedStatus(status)
        }
        guard let data = item as? Data else {
            return nil
        }
        return try JSONDecoder().decode(T.self, from: data)
        #endif
    }

    private func clearItem(account: String) throws {
        #if os(macOS)
        try removeFromEncryptedFile(account: account)
        #else
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainError.unexpectedStatus(status)
        }
        #endif
    }

    #if os(macOS)
    private var vaultURL: URL {
        storageDirectory!.appendingPathComponent("credentials.enc")
    }

    private var keyURL: URL {
        storageDirectory!.appendingPathComponent(".credentials.key")
    }

    private func ensureDirectory() throws {
        let dir = storageDirectory!
        if !FileManager.default.fileExists(atPath: dir.path) {
            try FileManager.default.createDirectory(
                at: dir,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
        }
    }

    private func loadOrCreateKey() throws -> SymmetricKey {
        try ensureDirectory()
        if let existing = try? Data(contentsOf: keyURL), existing.count == 32 {
            return SymmetricKey(data: existing)
        }
        let key = SymmetricKey(size: .bits256)
        let keyData = key.withUnsafeBytes { Data($0) }
        try keyData.write(to: keyURL, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: keyURL.path)
        return key
    }

    private func loadDictionaryLocked() -> [String: Data] {
        let cacheKey = vaultURL.path
        if let cached = Self.memoryCache[cacheKey] {
            return cached
        }
        guard let combined = try? Data(contentsOf: vaultURL),
              let keyData = try? Data(contentsOf: keyURL),
              keyData.count == 32,
              let sealedBox = try? AES.GCM.SealedBox(combined: combined),
              let decrypted = try? AES.GCM.open(sealedBox, using: SymmetricKey(data: keyData)),
              let dict = try? JSONDecoder().decode([String: Data].self, from: decrypted) else {
            Self.memoryCache[cacheKey] = [:]
            return [:]
        }
        Self.memoryCache[cacheKey] = dict
        return dict
    }

    private func saveDictionaryLocked(_ dict: [String: Data]) throws {
        let cacheKey = vaultURL.path
        if dict.isEmpty {
            try? FileManager.default.removeItem(at: vaultURL)
            Self.memoryCache[cacheKey] = [:]
            return
        }
        let key = try loadOrCreateKey()
        let encoded = try JSONEncoder().encode(dict)
        let sealed = try AES.GCM.seal(encoded, using: key)
        guard let combined = sealed.combined else {
            throw KeychainError.encodingFailed
        }
        try combined.write(to: vaultURL, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: vaultURL.path)
        Self.memoryCache[cacheKey] = dict
    }

    private func saveToEncryptedFile(_ data: Data, account: String) throws {
        Self.lock.lock()
        defer { Self.lock.unlock() }
        var dict = loadDictionaryLocked()
        dict[account] = data
        try saveDictionaryLocked(dict)
    }

    private func loadFromEncryptedFile(account: String) -> Data? {
        Self.lock.lock()
        defer { Self.lock.unlock() }
        return loadDictionaryLocked()[account]
    }

    private func removeFromEncryptedFile(account: String) throws {
        Self.lock.lock()
        defer { Self.lock.unlock() }
        var dict = loadDictionaryLocked()
        dict.removeValue(forKey: account)
        try saveDictionaryLocked(dict)
    }
    #endif
}
