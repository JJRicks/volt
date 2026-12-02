// Owner keys, one per saved scooter, in the Keychain only (kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly: readable
// after the first unlock, so a locked phone can still reconnect; never in a backup or on another device). Never in
// UserDefaults, logs or files. Tests use InMemorySecretBackend.

import Foundation
#if canImport(Security)
import Security
#endif

public enum SecretStoreError: Error, Equatable {
    case invalidKey
    case keychain(Int32)
}

/// A place for small secrets by account name.
public protocol SecretBackend: AnyObject {
    func read(account: String) throws -> Data?
    func write(_ data: Data, account: String) throws
    func delete(account: String) throws
}

public final class InMemorySecretBackend: SecretBackend {
    private var items: [String: Data] = [:]
    public init() {}
    public var accounts: [String] { items.keys.sorted() }
    public func read(account: String) throws -> Data? { items[account] }
    public func write(_ data: Data, account: String) throws { items[account] = data }
    public func delete(account: String) throws { items[account] = nil }
}

#if canImport(Security)
public final class KeychainSecretBackend: SecretBackend {
    private let service: String

    public init(service: String = "com.jjricks.volt.owner-key") { self.service = service }

    private func query(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }

    public func read(account: String) throws -> Data? {
        var q = query(account)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw SecretStoreError.keychain(status) }
        return result as? Data
    }

    public func write(_ data: Data, account: String) throws {
        let attributes: [String: Any] = [kSecValueData as String: data,
                                         kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        var status = SecItemUpdate(query(account) as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var add = query(account)
            add.merge(attributes) { $1 }
            status = SecItemAdd(add as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw SecretStoreError.keychain(status) }
    }

    public func delete(account: String) throws {
        let status = SecItemDelete(query(account) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw SecretStoreError.keychain(status) }
    }
}
#endif

public final class OwnerKeyStore {
    private let backend: SecretBackend

    public init(backend: SecretBackend) { self.backend = backend }

    /// Saves a typed key (OwnerKeyText's shape) for a saved scooter. Throws invalidKey for anything else.
    public func save(_ keyText: String, for scooter: UUID) throws {
        guard let key = OwnerKeyText.normalize(keyText) else { throw SecretStoreError.invalidKey }
        try backend.write(Data(key.utf8), account: scooter.uuidString)
    }

    public func hasKey(for scooter: UUID) -> Bool { ((try? backend.read(account: scooter.uuidString)) ?? nil) != nil }

    /// The key for a session's owner check, or nil (none saved, or unreadable).
    public func ownerIdentity(for scooter: UUID) -> OwnerIdentity? {
        guard let data = (try? backend.read(account: scooter.uuidString)) ?? nil else { return nil }
        return OwnerIdentity(hex: String(decoding: data, as: UTF8.self))
    }

    public func remove(for scooter: UUID) throws { try backend.delete(account: scooter.uuidString) }
}
