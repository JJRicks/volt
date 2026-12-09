// The app's saved scooters and how a scooter in range is recognised as one of them.
//
// Rules (iPhone phase 1):
// - Before connecting, a scooter is a saved one by its CBPeripheral identifier (this app's own name for it) or by the
//   hardware address its advertisement carries (HardwareAddress, either byte order). An address that disagrees with
//   the saved one rules the scooter out even when the identifier matches.
// - After the owner check the scooter's serial must match the saved serial (Session's expectedSerial).
// - An owner key is never offered to a scooter that matches neither, except during Add a scooter, to the one scooter
//   the owner picked (ScooterMatcher.keyOffer).
// - Owner keys live only in the Keychain (OwnerKeyStore), never in this record, UserDefaults, logs or files.

import Foundation

public struct SavedScooter: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    /// The owner's name for it; "" means the default (the model name).
    public var name: String
    /// CoreBluetooth's identifier for this scooter on this phone, once seen.
    public var peripheralID: UUID?
    /// The advertised hardware address (HardwareAddress.text), once seen. Never logged.
    public var hardwareAddress: String?
    /// The Model ID from the advertisement's manufacturer data, "" if none seen.
    public var advertisedPid: String
    /// The serial read after the owner check, once connected.
    public var serial: String?
    /// The owner's answer to "Which model is it?" (Android's ScooterProfiles.Profile.ownerModel, `owner_model` in the
    /// profiles JSON), "" for none. It names and pictures the scooter only until Volt can identify it itself
    /// (ModelRegistry.ownerModel), and travels in backups as Android's field.
    public var ownerModel: String

    public init(id: UUID = UUID(), name: String = "", peripheralID: UUID? = nil, hardwareAddress: String? = nil,
                advertisedPid: String = "", serial: String? = nil, ownerModel: String = "") {
        self.id = id
        self.name = name
        self.peripheralID = peripheralID
        self.hardwareAddress = hardwareAddress
        self.advertisedPid = advertisedPid
        self.serial = serial
        self.ownerModel = ownerModel
    }

    private enum CodingKeys: String, CodingKey { case id, name, peripheralID, hardwareAddress, advertisedPid, serial, ownerModel }

    /// A list saved before the owner's answer was kept decodes with none.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        peripheralID = try c.decodeIfPresent(UUID.self, forKey: .peripheralID)
        hardwareAddress = try c.decodeIfPresent(String.self, forKey: .hardwareAddress)
        advertisedPid = try c.decode(String.self, forKey: .advertisedPid)
        serial = try c.decodeIfPresent(String.self, forKey: .serial)
        ownerModel = try c.decodeIfPresent(String.self, forKey: .ownerModel) ?? ""
    }

    public var identity: DeviceIdentity { DeviceIdentity(serial: serial, advertisedPid: advertisedPid) }
    public var address: HardwareAddress? { hardwareAddress.flatMap { HardwareAddress(text: $0) } }
    /// Android's Profile.savedDescriptor(): the saved model evidence with the owner's answer, for names and pictures.
    public var descriptor: DeviceDescriptor {
        DeviceDescriptor.of(serial: serial, advertisedPid: advertisedPid, advertisedWallMs: advertisedPid.isEmpty ? 0 : 1)
            .withOwnerModel(ownerModel)
    }
    /// ModelNames' name for it, else the owner's answer while Volt can't name it itself (ModelRegistry.modelName), ""
    /// when neither.
    public var modelName: String {
        let named = ModelNames.modelName(identity)
        return named.isEmpty ? ModelRegistry.ownerModel(descriptor) : named
    }
}

/// A scooter in range: what a scan or a known peripheral says about it before connecting.
public struct ScooterCandidate: Equatable, Sendable {
    public let peripheralID: UUID
    public let hardwareAddress: HardwareAddress?
    public let advertisedPid: String?

    public init(peripheralID: UUID, hardwareAddress: HardwareAddress? = nil, advertisedPid: String? = nil) {
        self.peripheralID = peripheralID
        self.hardwareAddress = hardwareAddress
        self.advertisedPid = advertisedPid
    }
}

public enum ScooterMatcher {
    public enum Basis: Int, Comparable, Sendable {
        case identifier = 1, address = 2, identifierAndAddress = 3
        public static func < (a: Basis, b: Basis) -> Bool { a.rawValue < b.rawValue }
    }

    public enum KeyOffer: Equatable, Sendable {
        /// A saved scooter: offer its own key.
        case saved(SavedScooter, Basis)
        /// Add a scooter: the owner picked this one and typed its key.
        case addPick
        /// Nothing ties this scooter to a key: offer none.
        case refuse
    }

    /// How a candidate matches one saved scooter, if it does.
    public static func basis(_ candidate: ScooterCandidate, _ saved: SavedScooter) -> Basis? {
        let byIdentifier = saved.peripheralID == candidate.peripheralID
        var byAddress = false
        if let mine = saved.address, let seen = candidate.hardwareAddress {
            // A disagreeing address rules it out, whatever the identifier says.
            guard mine.matches(seen) else { return nil }
            byAddress = true
        }
        switch (byIdentifier, byAddress) {
        case (true, true): return .identifierAndAddress
        case (false, true): return .address
        case (true, false): return .identifier
        case (false, false): return nil
        }
    }

    /// The saved scooter this candidate is, by the strongest match. nil when nothing matches, or when two saved
    /// scooters match equally well (ambiguous: never guess whose key to offer).
    public static func match(_ candidate: ScooterCandidate, among saved: [SavedScooter]) -> (scooter: SavedScooter, basis: Basis)? {
        var best: (scooter: SavedScooter, basis: Basis)?
        var tied = false
        for scooter in saved {
            guard let b = basis(candidate, scooter) else { continue }
            if best == nil || b > best!.basis { best = (scooter, b); tied = false }
            else if b == best!.basis && scooter.id != best!.scooter.id { tied = true }
        }
        return tied ? nil : best
    }

    /// Whether more than one saved scooter matches this candidate at the strongest basis.
    public static func isAmbiguous(_ candidate: ScooterCandidate, among saved: [SavedScooter]) -> Bool {
        let bases = saved.compactMap { basis(candidate, $0) }
        guard let top = bases.max() else { return false }
        return bases.filter { $0 == top }.count > 1
    }

    /// Whether a key may go to this candidate, and whose. `addPick` is the peripheral the owner picked in Add a scooter
    /// (nil outside Add).
    public static func keyOffer(_ candidate: ScooterCandidate, saved: [SavedScooter], addPick: UUID?) -> KeyOffer {
        if isAmbiguous(candidate, among: saved) { return .refuse }
        if let found = match(candidate, among: saved) { return .saved(found.scooter, found.basis) }
        if let addPick, addPick == candidate.peripheralID { return .addPick }
        return .refuse
    }

    /// Whether this saved scooter may receive its key on this candidate: the connection's last check before the owner
    /// check is sent. The candidate must match it, and no other saved scooter as well or better.
    public static func mayOfferKey(of saved: SavedScooter, to candidate: ScooterCandidate, among all: [SavedScooter]) -> Bool {
        guard basis(candidate, saved) != nil else { return false }
        let list = all.contains { $0.id == saved.id } ? all : all + [saved]
        guard case .saved(let found, _) = keyOffer(candidate, saved: list, addPick: nil) else { return false }
        return found.id == saved.id
    }
}

/// Where the saved-scooter list lives: UserDefaults in the app, memory in tests. It holds no owner key.
public protocol ScooterListStorage: AnyObject {
    func load() -> Data?
    func save(_ data: Data)
}

public final class InMemoryScooterListStorage: ScooterListStorage {
    public private(set) var data: Data?
    public init(_ data: Data? = nil) { self.data = data }
    public func load() -> Data? { data }
    public func save(_ data: Data) { self.data = data }
}

public final class UserDefaultsScooterListStorage: ScooterListStorage {
    private let defaults: UserDefaults
    private let key: String
    public init(defaults: UserDefaults = .standard, key: String = "savedScooters.v1") {
        self.defaults = defaults
        self.key = key
    }
    /// The stored list's bytes. A value of another type (damage) reads as its text, so the list is held, never read as
    /// empty and written over (Android's wrong-typed items, #993 r1 P3).
    public func load() -> Data? {
        guard let object = defaults.object(forKey: key) else { return nil }
        if let data = object as? Data { return data }
        if let text = object as? String { return Data(text.utf8) }
        return Data(String(describing: object).utf8)
    }
    public func save(_ data: Data) { defaults.set(data, forKey: key) }
}

/// The saved scooters. A stored list that isn't clean is held (SavedScooterHold.swift): the scooters it can read work,
/// changes to them last this session only, nothing is added or removed, and the stored bytes are never written back until
/// the rider sets the rest aside (setAside). Android's ScooterProfiles, design A.
public final class SavedScooterStore {
    public private(set) var scooters: [SavedScooter]
    /// The stored list isn't clean: nothing is written to it (Android's ScooterProfiles.held).
    public private(set) var held: Bool
    public var onChange: (() -> Void)?
    private let storage: ScooterListStorage
    /// Where Set aside keeps the text it moves (the Keychain in the app).
    private let secrets: SecretBackend?
    /// The stored bytes the hold is over: while they stay the same, this session's changes stay.
    private var heldBytes: Data?

    public init(storage: ScooterListStorage, secrets: SecretBackend? = nil) {
        self.storage = storage
        self.secrets = secrets
        let data = storage.load()
        let stored = SavedScooterList.read(data)
        scooters = stored.scooters
        held = stored.held
        heldBytes = stored.held ? data : nil
    }

    public func scooter(_ id: UUID) -> SavedScooter? { scooters.first { $0.id == id } }

    /// The list's stored bytes, as they are (Back up's view of a held list).
    public func storedList() -> Data? { storage.load() }

    /// The list as stored now (another store on the same list, a restore, may have written it). A held list that is
    /// still the same keeps this session's changes.
    public func reload() {
        let data = storage.load()
        if held && data == heldBytes { return }
        let stored = SavedScooterList.read(data)
        scooters = stored.scooters
        held = stored.held
        heldBytes = stored.held ? data : nil
    }

    /// Adds or replaces (by id), on the list as stored now: a store never writes an old copy of the list back. While the
    /// list is held a saved scooter changes for this session only, and a new one is refused (false): Android's create*
    /// throws ScooterProfiles.Held.
    @discardableResult
    public func put(_ scooter: SavedScooter) -> Bool {
        reload()
        if let i = scooters.firstIndex(where: { $0.id == scooter.id }) { scooters[i] = scooter }
        else if held { return false }
        else { scooters.append(scooter) }
        persist()
        return true
    }

    /// Removes a scooter. Refused (false), nothing changed, while the list is held.
    @discardableResult
    public func remove(_ id: UUID) -> Bool {
        reload()
        if held { return false }
        scooters.removeAll { $0.id == id }
        persist()
        return true
    }

    /// The first saved scooter at this address (either byte order).
    public func scooter(at address: HardwareAddress) -> SavedScooter? {
        scooters.first { $0.address.map { $0.matches(address) } ?? false }
    }

    /// Fills in what a connection learned (identifier, address, model ID, serial) without overwriting a known value
    /// with nothing.
    public func record(_ id: UUID, peripheralID: UUID? = nil, address: HardwareAddress? = nil, advertisedPid: String? = nil,
                       serial: String? = nil) {
        reload()
        guard var s = scooter(id) else { return }
        if let peripheralID { s.peripheralID = peripheralID }
        if let address, s.hardwareAddress == nil { s.hardwareAddress = address.text }
        if let advertisedPid, !advertisedPid.isEmpty { s.advertisedPid = advertisedPid }
        if let serial, !serial.isEmpty { s.serial = serial }
        put(s)
    }

    /// Find it nearby (FindNearby's MATCH): the scooter answered with the saved serial at a new address, so that
    /// address replaces the saved one. Only after the serial check: never from a scan alone.
    public func found(_ id: UUID, at address: HardwareAddress) {
        reload()
        guard var s = scooter(id) else { return }
        s.hardwareAddress = address.text
        put(s)
    }

    /// Set it aside (Android's ScooterProfiles.setAside()): every stored entry this list can't keep moves, byte for byte,
    /// into the set-aside text in the Keychain, then the list is written with the scooters read (this session's changes
    /// included) and works normally. The Keychain first: a stop between the two leaves the text in both places, never in
    /// neither, and doing it again adds nothing twice. False, with nothing changed, when the Keychain refuses (or there is
    /// none); true at once for a clean list.
    @discardableResult
    public func setAside(_ backend: SecretBackend? = nil) -> Bool {
        let data = storage.load()
        guard SavedScooterList.read(data).held else { reload(); return true }
        guard let keychain = backend ?? secrets else { return false }
        let earlier: [String]
        do { earlier = SavedScooterList.texts(try SavedScooterList.stored(keychain)) } catch { return false }
        guard let result = SavedScooterList.setAside(data, earlier: earlier) else { return false }
        if result.aside != earlier {
            do { try keychain.write(Data(SavedScooterList.text(result.aside).utf8), account: SavedScooterList.UNREADABLE_ACCOUNT) }
            catch { return false }
        }
        let session = held && data == heldBytes ? scooters : SavedScooterList.read(data).scooters
        storage.save(result.items)
        guard !SavedScooterList.read(storage.load()).held else { reload(); return false }
        held = false
        heldBytes = nil
        let kept = Set(SavedScooterList.read(result.items).scooters.map(\.id))
        scooters = session.filter { kept.contains($0.id) }
        persist()
        return true
    }

    /// Writes the list, only while the stored list is clean; a held list's changes stay in this session.
    private func persist() {
        if !held, let data = try? JSONEncoder().encode(scooters) { storage.save(data) }
        onChange?()
    }
}
