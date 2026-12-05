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
// (then the identifier recorded beside the tie). A different peripheral with no address matches none.
import Foundation

public enum KeyTie {
    /// This phone's peripheral identifier for each tied key's scooter, by profile ID (setup state, never backed up).
    public static let PERIPHERALS = "volt.app.keyTiePeripherals.v1"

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
    /// with none seen: the identifier recorded beside the tie. A "peripheral <id>" tie: that identifier, or the same
    /// scooter under a new identifier advertising the address its saved profile kept with the tied one.
    public static func matches(_ tie: String, _ seen: Seen, tiedPeripheral: String?) -> Bool {
        guard !tie.isEmpty else { return false }
        if let tied = identifier(tie) {
            if let peripheral = seen.peripheral, JavaText.equalsIgnoreCase(tied, peripheral.uuidString) { return true }
            // iOS gave the scooter a new identifier (a reset phone, restored settings): its own advertised address is
            // the one its profile saved with the tied identifier (#843 r1 P3).
            guard let advertised = seen.advertised, let savedPeripheral = seen.savedPeripheral, let savedAddress = seen.savedAddress,
                  JavaText.equalsIgnoreCase(tied, savedPeripheral.uuidString) else { return false }
            return FindNearby.sameAddress(advertised, savedAddress)
        }
        // Both sides have an address: they decide (a known identifier advertising another address is another scooter).
        if let address = seen.address { return FindNearby.sameAddress(tie, address) }
        guard let peripheral = seen.peripheral, let tiedPeripheral else { return false }
        return JavaText.equalsIgnoreCase(tiedPeripheral, peripheral.uuidString)
    }

    /// The identifier a "peripheral <id>" tie names, nil for an address tie.
    static func identifier(_ tie: String) -> String? {
        let prefix = NewOwnerKey.peripheralAddress("")
        guard tie.count > prefix.count, JavaText.equalsIgnoreCase(String(tie.prefix(prefix.count)), prefix) else { return nil }
        return String(tie.dropFirst(prefix.count))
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
