// Whether a key setup gave a scooter went to one (#773 r2): any key that isn't a made one, typed, pasted, scanned, from a
// file or from an account number (#823 r1 F02: first only an account number's). An unowned scooter takes the first owner
// key it hears, so a mistyped key, or one from a mistyped number, may now be on one whose reply was lost: setup must keep
// that key, whole, with the scooter's identifier and address, so Volt can still reach it. A key no scooter was offered,
// or that every scooter it went to refused, holds nothing and is released as before.
//
// The record is NewOwnerKey's (made / tied to an address / offered and untied, NewOwnerKey.offerTo and refusedBy, which
// the connection runs just before the owner check and on its refusal). These keys are the rider's, never made ones, so
// they get no made-key popup and diagnostics never call them made. Since the 2.0.8 port (#989 F01), it lives where
// Android's SetupKeyOffers keeps it: app_settings under its own prefix, `setup_key_offer` + profile ID, registered as
// Scooters & setup keys per profile, so it travels in backups with its profile and restores by NewOwnerKey.merged
// (BackupPlanner), and a phone restored from a backup keeps the tie. Earlier iPhone builds kept the records in a
// device-only UserDefaults dictionary (STORE): it is folded in on first use and before each Back up (fold), never
// loosening a tie, and an entry is removed only once its record is stored. The type keeps its name from when it held
// account keys only.
import Foundation

public enum AccountKeyOffers {
    /// Android's SetupKeyOffers.PREFIX: the app_settings key prefix, PREFIX + profile ID → NewOwnerKey's record.
    public static let PREFIX = NewOwnerKeyRecord.SETUP_PREFIX
    /// Where earlier iPhone builds kept these records: a UserDefaults dictionary, NewOwnerKey.key(profile ID) to its
    /// record, on this phone only (never registered, never in a backup). Folded into app_settings (fold).
    public static let STORE = "setup_account_key_offers"

    /// The app_settings key holding this profile's record.
    public static func key(_ profileId: String) -> String { PREFIX + profileId }

    /// The app_settings key for one of NewOwnerKey's record keys (NewOwnerKey.key(profile ID)); nil for any other key.
    static func stored(_ recordKey: String) -> String? {
        let made = NewOwnerKey.PREFIX
        guard recordKey.hasPrefix(made), recordKey.count > made.count else { return nil }
        return key(String(recordKey.dropFirst(made.count)))
    }

    /// NewOwnerKey's records, read and written under NewOwnerKey.key(profile ID) and stored under `key(profile ID)` in
    /// app_settings, so the same offerTo, refusedBy and recordNew drive both stores (SetupKeyOffers.records). A record
    /// the legacy dictionary still holds (one fold couldn't store) is honoured on every read, merged with the stored one,
    /// so its tie still refuses another scooter (Android's F08); writes go to app_settings only.
    public final class Records: NewOwnerKey.Records {
        private let store: NewOwnerKey.Records
        private let unfolded: [String: String]
        /// This phone's store: the legacy dictionary is folded in first.
        public convenience init(_ defaults: UserDefaults) {
            let app = NewOwnerKey.PrefRecords(Prefs(UserDefaultsPrefStorage(defaults)))
            self.init(store: app, unfolded: AccountKeyOffers.fold(defaults, into: app))
        }
        /// `store` reads and writes app_settings keys (NewOwnerKey.PrefRecords); `unfolded` are legacy records not stored.
        public init(store: NewOwnerKey.Records, unfolded: [String: String] = [:]) {
            self.store = store
            self.unfolded = unfolded
        }
        public func get(_ key: String) -> String? {
            guard let k = AccountKeyOffers.stored(key) else { return nil }
            return NewOwnerKey.merged(store.get(k), unfolded[key])
        }
        public func write(_ key: String, _ value: String?) throws -> Bool {
            guard let k = AccountKeyOffers.stored(key) else { return false }
            return try store.write(k, value)
        }
    }

    /// Moves the legacy dictionary's records into `app` (app_settings keys): each profile's record becomes
    /// NewOwnerKey.merged of the one already stored and the dictionary's (a tie wins; nothing is loosened). An entry goes
    /// from the dictionary only once its record is stored; an entry that isn't a record (not NewOwnerKey.key(…) to a
    /// string) stays as it is; the dictionary goes once empty. A value that isn't a dictionary is left alone. Returns the
    /// records not stored, for Records to honour. Android's SetupKeyOffers.fold (#989 F05/F08).
    @discardableResult
    public static func fold(_ defaults: UserDefaults, into app: NewOwnerKey.Records) -> [String: String] {
        guard let object = defaults.object(forKey: STORE) else { return [:] }
        guard let legacy = object as? [String: Any] else { return [:] }
        var kept: [String: Any] = [:], left: [String: String] = [:]
        let records = Records(store: app)
        for (key, value) in legacy {
            guard let record = value as? String, stored(key) != nil else { kept[key] = value; continue }
            let here = records.get(key)
            let merged = NewOwnerKey.merged(here, record)
            let saved = merged == nil || merged == here || NewOwnerKey.save(records, key: key, before: here, value: merged)
            if !saved { left[key] = record; kept[key] = record }
        }
        if kept.count == legacy.count { return left }
        if kept.isEmpty { defaults.removeObject(forKey: STORE) } else { defaults.set(kept, forKey: STORE) }
        return left
    }

    /// Folds this phone's legacy dictionary into app_settings (fold): Back up runs it first, so a backup made right after
    /// the update carries those ties (Android's AppDataBackup.write, #989 F06).
    public static func fold(_ defaults: UserDefaults) {
        fold(defaults, into: NewOwnerKey.PrefRecords(Prefs(UserDefaultsPrefStorage(defaults))))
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

    /// Whether setup may release its unaccepted scooter with this typed-key record and this made-key record: a restore
    /// can merge both onto one profile (#989 F03), and then both must let it go: the typed key untied, and the made key
    /// never offered (NewOwnerKey.removable). Either one that says a scooter may hold the key keeps the profile whole.
    /// Android's mayRemoveCreated.
    public static func releasable(_ record: String?, made: String?) -> Bool {
        releasable(record) && (made == nil || NewOwnerKey.removable(offered: NewOwnerKey.offered(made), accepted: false))
    }

    /// Android's OnboardingScreen.tiedTypedKey (#989 F06): the attempt stopped while setup's own scooter, which no owner
    /// check accepted, holds a typed key tied to a scooter (its reply was lost, so that scooter may hold the key, and no
    /// other is sent it). Re-picking the same key reuses that profile and its tie, so "Set up another way" is the way on:
    /// it keeps that profile, key and tie, and a key typed after it gets a profile and a record of its own. Nothing is
    /// released or deleted, so no key a scooter may hold is ever dropped.
    public static func tiedTypedKey(stopped: Bool, unacceptedCreated: Bool, record: String?) -> Bool {
        stopped && unacceptedCreated && !NewOwnerKey.tie(record).isEmpty
    }
}
