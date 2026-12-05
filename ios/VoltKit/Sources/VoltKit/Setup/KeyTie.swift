// iPhone only: one identity check for a key's tie (#831 r2). A tie (NewOwnerKey's record: made, account or typed keys)
// names the scooter a key went to in one form: its advertised address, or "peripheral <id>" when none was advertised
// (CoreBluetooth exposes no MAC). The same scooter can be seen the other way later: tied by identifier, then its address
// is learned; tied by address, then a rescan or a relaunch reconnect hears no address. Compared as one string, that read
// as another scooter (ELSEWHERE) and refused the very scooter that may hold the key.
//
// The record keeps its one form, so backups and Android read it as before and every old record still reads. Beside it
// this phone keeps the scooter's identifier (PERIPHERALS, by profile ID; no backup carries it). Addresses decide
// whenever both sides have one: an address tie and a sighting with an address (advertised, or the saved profile's for
// this very identifier) match only by address, so a known identifier advertising another address is another scooter
// (#843 r1). Identifiers decide only where one side has no address: a "peripheral <id>" tie, or a sighting with none
// (then the identifier recorded beside the tie). A different peripheral with no address matches none. Beside the
// identifier this phone also keeps the address the tied scooter advertised, when one was heard (ADDRESSES): a
// "peripheral <id>" tie then refuses its identifier advertising another address, and follows the scooter to a new
// identifier advertising that address, without leaning on the profile, which Add and setup's reuse rewrite first
// (#843 r2). Both stores are written only when a connection's scooter is the tie's (and at the tie's first write), so
// they always describe the tied scooter: when it follows to a new identifier J, J and its address move beside the tie,
// and J is then the tie's scooter as much as the tie's own identifier I is. I advertising another address stays refused,
// and J seen again (with that address or none) still matches (#869 r1). Forget and a confirmed release clear both.
import Foundation

public enum KeyTie {
    /// This phone's peripheral identifier for each tied key's scooter, by profile ID (setup state, never backed up).
    public static let PERIPHERALS = "volt.app.keyTiePeripherals.v1"
    /// The address the tied scooter advertised with that identifier, by profile ID (setup state, never backed up).
    public static let ADDRESSES = "volt.app.keyTieAddresses.v1"

    /// A scooter as one sighting shows it.
    public struct Seen: Equatable, Sendable {
        public let address: String?
        public let peripheral: UUID?
        /// The address it advertised itself (nil with none), and the saved profile's identifier and address.
        public let advertised: String?
        public let savedPeripheral: UUID?
        public let savedAddress: String?

        /// Its advertised address; with none, the saved profile's address when the profile saved this very identifier
        /// (one sighting gave it both); and its identifier.
        public init(advertised: String?, peripheral: UUID?, savedPeripheral: UUID? = nil, savedAddress: String? = nil) {
            let saved = peripheral != nil && peripheral == savedPeripheral ? savedAddress : nil
            address = [advertised, saved].compactMap { $0 }.first { !$0.isEmpty }
            self.peripheral = peripheral
            self.advertised = advertised.flatMap { $0.isEmpty ? nil : $0 }
            self.savedPeripheral = savedPeripheral
            self.savedAddress = savedAddress.flatMap { $0.isEmpty ? nil : $0 }
        }

        /// Its own tie form: the address, else "peripheral <id>".
        public var tieForm: String? { address ?? peripheral.map { NewOwnerKey.peripheralAddress($0.uuidString) } }
    }

    /// Whether `tie` is the scooter `seen`. An address tie with an address seen: the addresses alone. An address tie
    /// with none seen: the identifier recorded beside the tie. A "peripheral <id>" tie: that identifier or the one
    /// recorded beside the tie, unless it advertises an address other than the one known for the tied scooter; or the
    /// same scooter under another new identifier advertising that address. `tiedAddress`: the address kept beside
    /// `tiedPeripheral` (ADDRESSES).
    public static func matches(_ tie: String, _ seen: Seen, tiedPeripheral: String?, tiedAddress: String? = nil) -> Bool {
        guard !tie.isEmpty else { return false }
        if let tied = identifier(tie) {
            let ids = [tied, tiedPeripheral].compactMap { $0 }
            let known = knownAddress(ids, seen, tiedAddress: tiedAddress)
            if let peripheral = seen.peripheral, ids.contains(where: { JavaText.equalsIgnoreCase($0, peripheral.uuidString) }) {
                // The tied scooter's identifier advertising another address than the one known for it is another
                // scooter (#843 r2), under the tie's own identifier and under the one it followed to (#869 r1).
                guard let advertised = seen.advertised, let known else { return true }
                return FindNearby.sameAddress(advertised, known)
            }
            // iOS gave the scooter a new identifier (a reset phone, restored settings): its own advertised address is
            // the one known for the tied scooter (#843 r1 P3, r2).
            guard let advertised = seen.advertised, let known else { return false }
            return FindNearby.sameAddress(advertised, known)
        }
        // Both sides have an address: they decide (a known identifier advertising another address is another scooter).
        if let address = seen.address { return FindNearby.sameAddress(tie, address) }
        guard let peripheral = seen.peripheral, let tiedPeripheral else { return false }
        return JavaText.equalsIgnoreCase(tiedPeripheral, peripheral.uuidString)
    }

    /// The address known for the tied scooter: kept beside the tie on this phone (written only for the tied scooter),
    /// else the saved profile's when the profile holds one of the tied scooter's identifiers, or holds none at all (a
    /// profile restored from a backup, which carries its address but never an identifier, after Forget cleared this
    /// phone's stores: #881 r1). A profile that Add or setup's reuse rewrote holds the new sighting's identifier, so a
    /// stranger saved into it still never lends its own address. Nil when nothing knows one.
    static func knownAddress(_ ids: [String], _ seen: Seen, tiedAddress: String?) -> String? {
        if let tiedAddress, !tiedAddress.isEmpty { return tiedAddress }
        guard let savedAddress = seen.savedAddress else { return nil }
        guard let savedPeripheral = seen.savedPeripheral else { return savedAddress }
        return ids.contains(where: { JavaText.equalsIgnoreCase($0, savedPeripheral.uuidString) }) ? savedAddress : nil
    }

    /// The identifier a "peripheral <id>" tie names, nil for an address tie.
    static func identifier(_ tie: String) -> String? {
        let prefix = NewOwnerKey.peripheralAddress("")
        guard tie.count > prefix.count, JavaText.equalsIgnoreCase(String(tie.prefix(prefix.count)), prefix) else { return nil }
        return String(tie.dropFirst(prefix.count))
    }

    /// The address an offer ties to or compares with (NewOwnerKey.offerTo, refusedBy): the tie itself when it is this
    /// scooter, so those string rules (Android's) see the same scooter; otherwise the sighting's own form.
    public static func offerAddress(record: String?, _ seen: Seen, tiedPeripheral: String?, tiedAddress: String? = nil) -> String? {
        let tie = NewOwnerKey.tie(record)
        if matches(tie, seen, tiedPeripheral: tiedPeripheral, tiedAddress: tiedAddress) { return tie }
        return seen.tieForm
    }

    /// Whether a key tied by `record` would go to a scooter other than `seen` (setup's tiedElsewhere checks).
    public static func elsewhere(record: String?, _ seen: Seen, tiedPeripheral: String?, tiedAddress: String? = nil) -> Bool {
        let tie = NewOwnerKey.tie(record)
        return !tie.isEmpty && !matches(tie, seen, tiedPeripheral: tiedPeripheral, tiedAddress: tiedAddress)
    }

    public static func tiedPeripheral(defaults: UserDefaults, _ profileId: String) -> String? {
        ((defaults.dictionary(forKey: PERIPHERALS) as? [String: String]) ?? [:])[profileId]
    }

    public static func tiedAddress(defaults: UserDefaults, _ profileId: String) -> String? {
        ((defaults.dictionary(forKey: ADDRESSES) as? [String: String]) ?? [:])[profileId]
    }

    /// Keeps `peripheral` beside the profile's tie (nil forgets it, and its address), with the address it advertised:
    /// none heard keeps an address already known for the same identifier, a new identifier drops an old one's.
    public static func setTiedPeripheral(defaults: UserDefaults, _ profileId: String, _ peripheral: UUID?, address: String? = nil) {
        let before = tiedPeripheral(defaults: defaults, profileId)
        let same = peripheral.map { p in before.map { JavaText.equalsIgnoreCase($0, p.uuidString) } ?? false } ?? false
        let kept = address.flatMap { $0.isEmpty ? nil : $0 } ?? (same ? tiedAddress(defaults: defaults, profileId) : nil)
        put(defaults, PERIPHERALS, profileId, peripheral?.uuidString)
        put(defaults, ADDRESSES, profileId, peripheral == nil ? nil : kept)
    }

    /// Forgets what this phone kept beside the profile's tie (both stores): Forget and a confirmed release.
    public static func forget(defaults: UserDefaults, _ profileId: String) {
        put(defaults, PERIPHERALS, profileId, nil)
        put(defaults, ADDRESSES, profileId, nil)
    }

    private static func put(_ defaults: UserDefaults, _ key: String, _ profileId: String, _ value: String?) {
        var all = (defaults.dictionary(forKey: key) as? [String: String]) ?? [:]
        all[profileId] = value
        if all.isEmpty { defaults.removeObject(forKey: key) } else { defaults.set(all, forKey: key) }
    }
}
