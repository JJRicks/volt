// iPhone only: one identity check for a key's tie (#831 r2). A tie (NewOwnerKey's record: made, account or typed keys)
// names the scooter a key went to in one form: its advertised address, or "peripheral <id>" when none was advertised
// (CoreBluetooth exposes no MAC). The same scooter can be seen the other way later: tied by identifier, then its address
// is learned; tied by address, then a rescan or a relaunch reconnect hears no address. Compared as one string, that read
// as another scooter (ELSEWHERE) and refused the very scooter that may hold the key.
//
// The record keeps its one form, so backups and Android read it as before and every old record still reads. Beside it
// this phone keeps the scooter's identifier (PERIPHERALS, by profile ID; no backup carries it), and a sighting is
// matched by either form: its address, its identifier, the identifier recorded with the tie, or the saved profile's
// address when the profile saved this very identifier with it. A different peripheral with no address matches none.
import Foundation

public enum KeyTie {
    /// This phone's peripheral identifier for each tied key's scooter, by profile ID (setup state, never backed up).
    public static let PERIPHERALS = "volt.app.keyTiePeripherals.v1"

    /// A scooter as one sighting shows it.
    public struct Seen: Equatable, Sendable {
        public let address: String?
        public let peripheral: UUID?

        /// Its advertised address; with none, the saved profile's address when the profile saved this very identifier
        /// (one sighting gave it both); and its identifier.
        public init(advertised: String?, peripheral: UUID?, savedPeripheral: UUID? = nil, savedAddress: String? = nil) {
            let saved = peripheral != nil && peripheral == savedPeripheral ? savedAddress : nil
            address = [advertised, saved].compactMap { $0 }.first { !$0.isEmpty }
            self.peripheral = peripheral
        }

        /// Its own tie form: the address, else "peripheral <id>".
        public var tieForm: String? { address ?? peripheral.map { NewOwnerKey.peripheralAddress($0.uuidString) } }
    }

    /// Whether `tie` is the scooter `seen`: by address, by identifier (a tie written as "peripheral <id>"), or by the
    /// identifier recorded beside the tie.
    public static func matches(_ tie: String, _ seen: Seen, tiedPeripheral: String?) -> Bool {
        guard !tie.isEmpty else { return false }
        if let address = seen.address, FindNearby.sameAddress(tie, address) { return true }
        guard let peripheral = seen.peripheral?.uuidString else { return false }
        if FindNearby.sameAddress(tie, NewOwnerKey.peripheralAddress(peripheral)) { return true }
        return tiedPeripheral.map { JavaText.equalsIgnoreCase($0, peripheral) } ?? false
    }

    /// The address an offer ties to or compares with (NewOwnerKey.offerTo, refusedBy): the tie itself when it is this
    /// scooter, so those string rules (Android's) see the same scooter; otherwise the sighting's own form.
    public static func offerAddress(record: String?, _ seen: Seen, tiedPeripheral: String?) -> String? {
        let tie = NewOwnerKey.tie(record)
        if matches(tie, seen, tiedPeripheral: tiedPeripheral) { return tie }
        return seen.tieForm
    }

    /// Whether a key tied by `record` would go to a scooter other than `seen` (setup's tiedElsewhere checks).
    public static func elsewhere(record: String?, _ seen: Seen, tiedPeripheral: String?) -> Bool {
        let tie = NewOwnerKey.tie(record)
        return !tie.isEmpty && !matches(tie, seen, tiedPeripheral: tiedPeripheral)
    }

    public static func tiedPeripheral(defaults: UserDefaults, _ profileId: String) -> String? {
        ((defaults.dictionary(forKey: PERIPHERALS) as? [String: String]) ?? [:])[profileId]
    }

    /// Keeps `peripheral` beside the profile's tie (nil forgets it).
    public static func setTiedPeripheral(defaults: UserDefaults, _ profileId: String, _ peripheral: UUID?) {
        var all = (defaults.dictionary(forKey: PERIPHERALS) as? [String: String]) ?? [:]
        all[profileId] = peripheral?.uuidString
        if all.isEmpty { defaults.removeObject(forKey: PERIPHERALS) } else { defaults.set(all, forKey: PERIPHERALS) }
    }
}
