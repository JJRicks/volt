// iPhone only: whether a key setup gave a scooter went to one (#773 r2): any key that isn't a made one, typed, pasted,
// scanned, from a file or from an account number (#823 r1 F02: first only an account number's). An unowned scooter takes
// the first owner key it hears, so a mistyped key, or one from a mistyped number, may now be on one whose reply was
// lost: setup must keep that key, whole, with the scooter's identifier and address, so Volt can still reach it. A key
// no scooter was offered, or that every scooter it went to refused, holds nothing and is released as before.
//
// The record is NewOwnerKey's (made / tied to an address / offered and untied, NewOwnerKey.offerTo and refusedBy, which
// the connection runs just before the owner check and on its refusal), kept in a store of its own: these keys are the
// rider's, never made ones, so they get no made-key popup and diagnostics never call them made. The store is this
// phone's setup state, as SetupAcceptance's is: no backup carries it (it isn't a registered preference). The store's
// name is kept from when it held account keys only.
import Foundation

public enum AccountKeyOffers {
    /// The UserDefaults entry: NewOwnerKey.key(profile ID) to its record.
    public static let STORE = "setup_account_key_offers"

    /// NewOwnerKey's records, in this store.
    public final class Records: NewOwnerKey.Records {
        private let defaults: UserDefaults
        public init(_ defaults: UserDefaults) { self.defaults = defaults }
        public func get(_ key: String) -> String? { all()[key] }
        public func write(_ key: String, _ value: String?) throws -> Bool {
            var records = all()
            records[key] = value
            defaults.set(records, forKey: AccountKeyOffers.STORE)
            return true
        }
        private func all() -> [String: String] { (defaults.dictionary(forKey: AccountKeyOffers.STORE) as? [String: String]) ?? [:] }
    }

    /// #773 r3 (6): an account key waiting for its owner check (a pending key) gets its route word only once it is the
    /// saved key, so a refused one never labels the earlier key. The entry holds the word and the key's fingerprint
    /// (KeyBackups'), never the key.
    public static let PENDING_ROUTES = "setup_pending_key_routes"

    public static func pendingRoute(defaults: UserDefaults, _ id: UUID, key: String, route: String) {
        var all = (defaults.dictionary(forKey: PENDING_ROUTES) as? [String: String]) ?? [:]
        all[id.uuidString] = route + " " + KeyBackups.fingerprint(id.uuidString, key)
        defaults.set(all, forKey: PENDING_ROUTES)
    }

    /// The pending key `key` became the saved one: its route word is saved if it was recorded for this very key. The
    /// entry goes either way.
    public static func promoted(defaults: UserDefaults, _ id: UUID, key: String) {
        var all = (defaults.dictionary(forKey: PENDING_ROUTES) as? [String: String]) ?? [:]
        guard let entry = all.removeValue(forKey: id.uuidString) else { return }
        defaults.set(all, forKey: PENDING_ROUTES)
        let parts = entry.split(separator: " ", maxSplits: 1).map(String.init)
        guard parts.count == 2, parts[1] == KeyBackups.fingerprint(id.uuidString, key) else { return }
        AppBackupStorage.keyRouteSaved(defaults: defaults, id, route: parts[0])
    }

    /// Whether setup may release (delete) its unaccepted scooter holding an account key with this record: never offered,
    /// or untied (every scooter it was offered to refused it). Never while it is tied: that scooter may hold it.
    public static func releasable(_ record: String?) -> Bool { NewOwnerKey.tie(record).isEmpty }
}
