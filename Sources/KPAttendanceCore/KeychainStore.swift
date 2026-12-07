import Foundation
import Security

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

/// Persists KnowledgePro portal credentials and secondary ESPro fallback session securely in Keychain.
public final class KeychainStore: @unchecked Sendable {
    private let service: String
    private let accountKey = "knowledgepro.portal.credentials"
    private let esproAccountKey = "espro.portal.session"

    public init(service: String = "com.angkit.KPAttendance") {
        self.service = service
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
    }

    private func loadItem<T: Decodable>(_ type: T.Type, account: String) throws -> T? {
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
    }

    private func clearItem(account: String) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainError.unexpectedStatus(status)
        }
    }
}
