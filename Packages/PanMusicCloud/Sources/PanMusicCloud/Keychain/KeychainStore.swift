import Foundation
import Security

/// Errors raised by keychain-backed secret storage.
public enum KeychainError: Error, Hashable, Sendable {
    case unexpectedStatus(OSStatus)
    case invalidUTF8
}

/// Named secret fields persisted per cloud account.
public enum KeychainField: String, CaseIterable, Hashable, Sendable {
    case password
    case accessToken
    case refreshToken
    case clientSecret
}

/// Low-level keychain surface; abstracted so secret storage can be faked in
/// unit tests without touching the system keychain.
public protocol KeychainStoring: Sendable {
    /// Stores `data` under `account`, replacing any existing value.
    func set(data: Data, account: String) throws
    /// Reads the value stored under `account`; `nil` when absent.
    func data(account: String) throws -> Data?
    /// Removes the value stored under `account`.
    func delete(account: String) throws
}

/// `KeychainStoring` implementation backed by the system keychain
/// (`kSecClassGenericPassword` items under one service name).
public struct SecItemKeychainStorage: KeychainStoring {
    let service: String

    /// Creates storage under `service` (e.g. the app bundle identifier).
    public init(service: String) {
        self.service = service
    }

    public func set(data: Data, account: String) throws {
        let query = baseQuery(account: account)
        let update: [String: Any] = [kSecValueData as String: data]
        let updateStatus = SecItemUpdate(query as CFDictionary, update as CFDictionary)
        switch updateStatus {
        case errSecSuccess:
            return
        case errSecItemNotFound:
            var addQuery = query
            addQuery[kSecValueData as String] = data
            addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
            guard addStatus == errSecSuccess else {
                throw KeychainError.unexpectedStatus(addStatus)
            }
        default:
            throw KeychainError.unexpectedStatus(updateStatus)
        }
    }

    public func data(account: String) throws -> Data? {
        var query = baseQuery(account: account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        switch status {
        case errSecSuccess:
            return result as? Data
        case errSecItemNotFound:
            return nil
        default:
            throw KeychainError.unexpectedStatus(status)
        }
    }

    public func delete(account: String) throws {
        let status = SecItemDelete(baseQuery(account: account) as CFDictionary)
        switch status {
        case errSecSuccess, errSecItemNotFound:
            return
        default:
            throw KeychainError.unexpectedStatus(status)
        }
    }

    private func baseQuery(account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }
}

/// In-memory `KeychainStoring` used by unit tests.
public final class InMemoryKeychainStorage: KeychainStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var items: [String: Data] = [:]

    public init() {}

    public func set(data: Data, account: String) throws {
        lock.lock()
        defer { lock.unlock() }
        items[account] = data
    }

    public func data(account: String) throws -> Data? {
        lock.lock()
        defer { lock.unlock() }
        return items[account]
    }

    public func delete(account: String) throws {
        lock.lock()
        defer { lock.unlock() }
        items.removeValue(forKey: account)
    }
}

/// Stores and retrieves secret strings per cloud account and field.
///
/// Keys are composed of the account UUID and `KeychainField`, e.g.
/// `"<uuid>.password"`. Secrets never leave the keychain into models.
public final class KeychainStore: Sendable {
    private let storage: any KeychainStoring

    /// Creates a store backed by `storage`.
    public init(storage: any KeychainStoring) {
        self.storage = storage
    }

    /// Creates a store backed by the system keychain under `service`.
    public convenience init(service: String) {
        self.init(storage: SecItemKeychainStorage(service: service))
    }

    /// Persists `secret` for `accountID` under `field`.
    public func save(_ secret: String, accountID: UUID, field: KeychainField) throws {
        guard let data = secret.data(using: .utf8) else {
            throw KeychainError.invalidUTF8
        }
        try storage.set(data: data, account: Self.accountKey(accountID: accountID, field: field))
    }

    /// Reads the secret for `accountID`/`field`; `nil` when not stored.
    public func read(accountID: UUID, field: KeychainField) throws -> String? {
        guard let data = try storage.data(account: Self.accountKey(accountID: accountID, field: field)) else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    /// Removes one secret.
    public func delete(accountID: UUID, field: KeychainField) throws {
        try storage.delete(account: Self.accountKey(accountID: accountID, field: field))
    }

    /// Removes every secret belonging to `accountID`.
    public func deleteAll(accountID: UUID) throws {
        for field in KeychainField.allCases {
            try storage.delete(account: Self.accountKey(accountID: accountID, field: field))
        }
    }

    private static func accountKey(accountID: UUID, field: KeychainField) -> String {
        "\(accountID.uuidString).\(field.rawValue)"
    }
}
