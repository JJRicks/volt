// A new owner key for a scooter that has no owner yet: NewOwnerKey.java and NewKeyGate.java. The key is NAVEE's
// ordinary account shape, 0x88 and five random bytes, so it can't be guessed from anything (never from a time, a
// serial or a name). Android draws the bytes from java.security.SecureRandom; the app passes
// SystemRandomNumberGenerator (the system's secure source), and tests a scripted source.
//
// The made key's record (app_settings "made_owner_key" + profile ID: "made", "offered" or the scooter address it is
// tied to) already lives in VoltKit as NewOwnerKeyRecord (Backup/BackupPlanner.swift, its restore merge); this file
// adds the rest of the Java class around it and reads the record through it. Parity: ios/Parity/setup-v1.json.

public enum NewOwnerKey {
    /// The top byte NAVEE's app puts on every ordinary account's key.
    public static let MARKER: UInt8 = 0x88
    public static let PREFIX = NewOwnerKeyRecord.PREFIX
    public static let MADE = NewOwnerKeyRecord.MADE, OFFERED = NewOwnerKeyRecord.OFFERED

    /// Twelve upper-case hex digits: 88 and five bytes from the system's secure random source.
    public static func generate() -> String {
        var system = SystemRandomNumberGenerator()
        return generate(using: &system)
    }

    /// Twelve upper-case hex digits: 88 and five bytes from `random` (Random.nextBytes(byte[5]) on Android).
    public static func generate<R: RandomNumberGenerator>(using random: inout R) -> String {
        var rest: [UInt8] = []
        for _ in 0..<5 { rest.append(UInt8.random(in: 0...255, using: &random)) }
        return generate(rest: rest)
    }

    /// The key for five given bytes (the scripted sources' cases). Exactly five, or a programming error.
    public static func generate(rest: [UInt8]) -> String {
        precondition(rest.count == 5)
        return JavaChars.hex([MARKER] + rest, upper: true)
    }

    /// Whether setup may delete the profile holding a key it made: never offered to any scooter, and accepted by none.
    public static func removable(offered: Bool, accepted: Bool) -> Bool { !offered && !accepted }

    public static func key(_ profileId: String) -> String { NewOwnerKeyRecord.key(profileId) }

    /// Whether the key with this record may be on a scooter (nil: not a made key).
    public static func offered(_ record: String?) -> Bool { NewOwnerKeyRecord.offered(record) }

    /// The scooter address a made key is tied to, or "".
    public static func tie(_ record: String?) -> String { NewOwnerKeyRecord.tie(record) }

    /// The record a restore keeps (NewOwnerKey.merged): this phone's record is never loosened.
    public static func merged(_ here: String?, _ incoming: String?) -> String? { NewOwnerKeyRecord.merged(here, incoming) }

    /// What the connection does with a made key's record just before an owner check to an address.
    public enum Offer: String, CaseIterable, Sendable {
        /// Send the owner check: not a made key, a saved scooter's key, or a made key already tied to this scooter.
        case SEND
        /// Commit the tie to this scooter in one write, then send; if the write fails, send nothing.
        case TIE
        /// Send nothing: the key is tied to another scooter, which may hold it. No reconnect.
        case ELSEWHERE
        /// Send nothing: the tie couldn't be saved. No reconnect.
        case UNSAVED
    }

    /// NewOwnerKey.offer: once offered to one address, a made key goes to no other until that scooter refuses it; with
    /// no address to tie to, nothing is sent; once a scooter accepted it (a saved address), the profile's address rules.
    public static func offer(_ record: String?, savedMac: String?, address: String?) -> Offer {
        if record == nil || !(savedMac ?? "").isEmpty { return .SEND }
        guard let address, !address.isEmpty else { return .ELSEWHERE }
        let t = tie(record)
        if t.isEmpty { return .TIE }
        return FindNearby.sameAddress(t, address) ? .SEND : .ELSEWHERE
    }

    /// The saved address `offer` may trust: only one an owner check has accepted (a serial is saved only then). The
    /// iPhone saves the scan's address when a scooter is added, before any owner check, so a made key's profile has an
    /// address before its scooter accepted the key; that address counts as none, so the first offer still ties the key.
    /// An accepted profile whose advertisement carried no address still counts as accepted (its serial stands in).
    public static func acceptedAddress(saved: String?, serial: String?) -> String? {
        guard let serial, !serial.isEmpty else { return nil }
        guard let saved, !saved.isEmpty else { return serial }
        return saved
    }

    /// The tie for a scooter whose advertisement carries no hardware address: this phone's identifier for it (iPhone
    /// only; CoreBluetooth exposes no MAC).
    public static func peripheralAddress(_ identifier: String) -> String { "peripheral " + identifier }

    /// The made keys' records in this phone's preferences (app_settings, as Android keeps them).
    public final class PrefRecords: Records {
        private let prefs: Prefs
        public init(_ prefs: Prefs) { self.prefs = prefs }
        public func get(_ key: String) -> String? {
            if case .string(let v)? = prefs.raw("app_settings", key) { return v }
            return nil
        }
        public func write(_ key: String, _ value: String?) throws -> Bool { prefs.setRaw(value.map { .string($0) }, "app_settings", key) }
    }

    /// The record after an owner-check refusal from `address`: the tie goes (still offered); anything else unchanged.
    public static func afterRefusal(_ record: String?, address: String?) -> String? {
        let t = tie(record)
        guard let address else { return record }
        return !t.isEmpty && FindNearby.sameAddress(t, address) ? OFFERED : record
    }

    /// The made keys' records as Android's SharedPreferences holds them: an edit changes memory first, and the write
    /// reports whether it reached the disk (memory keeps the new value either way).
    public protocol Records: AnyObject {
        func get(_ key: String) -> String?
        /// Put (non-nil) or remove (nil), then commit: whether it reached the disk. Throwing counts as false.
        func write(_ key: String, _ value: String?) throws -> Bool
    }

    /// NewOwnerKey.save: writes `value`; on failure puts `before` back in memory with a second write whose result
    /// doesn't matter. Only ever writes `value` or `before`.
    @discardableResult
    public static func save(_ records: Records, key: String, before: String?, value: String?) -> Bool {
        let saved = (try? records.write(key, value)) ?? false
        if !saved { _ = try? records.write(key, before) }
        return saved
    }

    /// Just before an owner check: a TIE becomes SEND only once it is on disk, else UNSAVED with the old record back.
    public static func offerTo(_ records: Records, profileId: String, savedMac: String?, address: String?) -> Offer {
        let k = key(profileId), record = records.get(k)
        let o = offer(record, savedMac: savedMac, address: address)
        guard o == .TIE else { return o }
        return save(records, key: k, before: record, value: address) ? .SEND : .UNSAVED
    }

    /// NewOwnerKey.offerToAll: `offerTo` for one profile with a record in each of several stores (a made key's and a
    /// typed key's, which a restore can merge onto one profile, #989 F03): every record is read before any is written,
    /// and a tie in any of them decides. With no saved scooter address and at least one record: no address, or one no
    /// tie names while a tie stands, sends nothing (ELSEWHERE); otherwise each record not yet tied is tied to this
    /// address, all on disk or none (a write that fails puts back the ones already written: UNSAVED), then SEND. A
    /// scooter a tie already names may hold the key, so sending to it again adds no scooter that may; a record tied to
    /// another address stays tied (never loosened). With one store this is `offerTo`.
    public static func offerToAll(_ stores: [Records], profileId: String, savedMac: String?, address: String?) -> Offer {
        offerToAll(stores.map { (records: $0, address: address) }, profileId: profileId, savedMac: savedMac)
    }

    /// offerToAll with each store's own form of the scooter's address (iPhone: KeyTie.offerAddress gives the tie itself
    /// when it is this scooter by either form, so each store's tie is compared with, and an untied record tied to, the
    /// form that store's rules see). With one address for every store this is Android's offerToAll exactly.
    public static func offerToAll(_ stores: [(records: Records, address: String?)], profileId: String, savedMac: String?) -> Offer {
        let k = key(profileId)
        let records = stores.map { $0.records.get(k) }
        var any = false, named = false, tied = false, addressed = true
        for (i, record) in records.enumerated() {
            guard let record else { continue }
            any = true
            let address = stores[i].address ?? ""
            if address.isEmpty { addressed = false }
            let t = tie(record)
            if !t.isEmpty { tied = true; if !address.isEmpty && FindNearby.sameAddress(t, address) { named = true } }
        }
        if !any || !(savedMac ?? "").isEmpty { return .SEND }
        if !addressed || (tied && !named) { return .ELSEWHERE }
        for i in records.indices {
            guard let record = records[i], tie(record).isEmpty, let address = stores[i].address else { continue }
            if save(stores[i].records, key: k, before: record, value: address) { continue }
            for j in 0..<i {
                guard let earlier = records[j], tie(earlier).isEmpty, let written = stores[j].address else { continue }
                save(stores[j].records, key: k, before: written, value: earlier)
            }
            return .UNSAVED
        }
        return .SEND
    }

    /// The scooter at `address` refused the profile's owner check; false if that write failed.
    public static func refusedBy(_ records: Records, profileId: String, address: String?) -> Bool {
        let k = key(profileId), record = records.get(k), after = afterRefusal(record, address: address)
        return after == nil || after == record || save(records, key: k, before: record, value: after)
    }

    /// The record of a key about to be made under a new profile ID: MADE, on disk, or nothing at all. Setup writes
    /// this before the profile (and its key) exists, so a made key never exists without its record.
    public static func recordNew(_ records: Records, profileId: String) -> Bool {
        let k = key(profileId)
        return save(records, key: k, before: records.get(k), value: MADE)
    }
}

/// When the "Make a new owner key" page's Continue works: the scooter store is ready and "Scooter isn't in the NAVEE
/// app" is ticked. The parked reminder tick never gates.
public enum NewKeyGate {
    public static func continueEnabled(storeReady: Bool, notInNaveeTicked: Bool) -> Bool { storeReady && notInNaveeTicked }
}
