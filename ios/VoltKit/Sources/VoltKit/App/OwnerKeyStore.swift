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

    /// Removes the key and any pending one. Callers check ForgetGate first: never drop the only copy unconfirmed.
    /// The pending slot goes first, so an interrupted Forget leaves the saved key (never a pending key on its own).
    public func remove(for scooter: UUID) throws {
        try backend.delete(account: OwnerKeyStore.pendingAccount(scooter))
        try backend.delete(account: scooter.uuidString)
    }

    /// The stored key as text (12 upper-case hex characters), for Forget's "save it first" step. Never logged.
    public func keyText(for scooter: UUID) -> String? {
        guard let data = (try? backend.read(account: scooter.uuidString)) ?? nil else { return nil }
        return OwnerKeyText.normalize(String(decoding: data, as: UTF8.self))
    }

    // MARK: a new key for a scooter that already has one

    // Re-adding a saved scooter with a new key must not lose the old key to a typo: the new key waits here until it
    // passes the owner check (promotePending), and a failure discards it (discardPending), so the old key stays.

    static func pendingAccount(_ scooter: UUID) -> String { scooter.uuidString + ".pending" }

    public func savePending(_ keyText: String, for scooter: UUID) throws {
        guard let key = OwnerKeyText.normalize(keyText) else { throw SecretStoreError.invalidKey }
        try backend.write(Data(key.utf8), account: OwnerKeyStore.pendingAccount(scooter))
    }

    /// The pending key as text, for Forget's "save it first" step (it would be deleted too). Never logged.
    public func pendingKeyText(for scooter: UUID) -> String? {
        guard let data = (try? backend.read(account: OwnerKeyStore.pendingAccount(scooter))) ?? nil else { return nil }
        return OwnerKeyText.normalize(String(decoding: data, as: UTF8.self))
    }

    /// Every key Forget would delete, saved first, then a pending one that differs; each must be shown before deleting.
    public func keysForForget(_ scooter: UUID) -> [String] {
        var keys: [String] = []
        if let saved = keyText(for: scooter) { keys.append(saved) }
        if let pending = pendingKeyText(for: scooter), !keys.contains(pending) { keys.append(pending) }
        return keys
    }

    public func hasPending(for scooter: UUID) -> Bool {
        ((try? backend.read(account: OwnerKeyStore.pendingAccount(scooter))) ?? nil) != nil
    }

    /// The key the next owner check should offer: a pending key first, else the saved one.
    public func keyForOwnerCheck(_ scooter: UUID) -> OwnerIdentity? {
        if let data = (try? backend.read(account: OwnerKeyStore.pendingAccount(scooter))) ?? nil {
            return OwnerIdentity(hex: String(decoding: data, as: UTF8.self))
        }
        return ownerIdentity(for: scooter)
    }

    /// The pending key passed the owner check: it becomes the saved key.
    public func promotePending(for scooter: UUID) {
        guard let data = (try? backend.read(account: OwnerKeyStore.pendingAccount(scooter))) ?? nil else { return }
        do {
            try backend.write(data, account: scooter.uuidString)
            try backend.delete(account: OwnerKeyStore.pendingAccount(scooter))
        } catch {
            // Leave both: the saved key is untouched and the pending one is tried again next time.
        }
    }

    /// The pending key failed (or was abandoned): drop it; the saved key was never touched.
    public func discardPending(for scooter: UUID) {
        try? backend.delete(account: OwnerKeyStore.pendingAccount(scooter))
    }
}

/// Forget never drops the only copy of an owner key unconfirmed (the owner's rule: no path drops an owner key without a
/// saved backup). Until key backups are ported, the owner must say they've saved the key Forget shows them.
public enum ForgetGate {
    public static func mayForget(hasKey: Bool, ownerConfirmedSaved: Bool) -> Bool { !hasKey || ownerConfirmedSaved }
}
