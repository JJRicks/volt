// The app's state: saved scooters (UserDefaults, no keys), owner keys (Keychain), the Bluetooth hub and the one active
// connection, real or simulated.

import Combine
import Foundation
import os
import VoltKit

final class AppModel: ObservableObject {
    @Published private(set) var saved: [SavedScooter] = []
    @Published private(set) var connection: ScooterConnection?

    let store: SavedScooterStore
    let keys: OwnerKeyStore
    let bluetooth: BluetoothHub
    private let makeScheduler: () -> SessionScheduler
    private var connectionWatch: AnyCancellable?
    private var refreshTimer: Timer?
    private let log = Logger(subsystem: "com.jjricks.volt", category: "app")

    init(storage: ScooterListStorage, secrets: SecretBackend, bluetooth: BluetoothHub = BluetoothHub(),
         makeScheduler: @escaping () -> SessionScheduler = { DispatchSessionScheduler() }) {
        store = SavedScooterStore(storage: storage)
        keys = OwnerKeyStore(backend: secrets)
        self.bluetooth = bluetooth
        self.makeScheduler = makeScheduler
        saved = store.scooters
        store.onChange = { [weak self] in self?.saved = self?.store.scooters ?? [] }
    }

    #if DEBUG
    /// DEBUG builds: the one-time key import for a real-iPhone test (VoltKit's DevKeyImport). Release has none.
    func runDevKeyImport(documents: URL) {
        DevKeyImport.run(documents: documents, scooters: store, keys: keys) { [log] line in log.notice("\(line, privacy: .public)") }
    }
    #endif

    // MARK: scooters

    func displayName(_ s: SavedScooter) -> String {
        if !s.name.isEmpty { return s.name }
        let model = s.modelName
        return model.isEmpty ? L.genericScooter : model
    }

    /// Add a scooter: saves the picked scooter (identifier, address, model ID) and its key, then connects to it.
    @discardableResult
    func add(_ sighting: ScanSighting, keyText: String, name: String) throws -> SavedScooter {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if let existing = ScooterMatcher.match(sighting.candidate, among: store.scooters)?.scooter {
            try keys.save(keyText, for: existing.id)
            store.record(existing.id, peripheralID: sighting.id, address: sighting.address, advertisedPid: sighting.advertisedPid)
            if !trimmedName.isEmpty, var s = store.scooter(existing.id) { s.name = trimmedName; store.put(s) }
            return store.scooter(existing.id) ?? existing
        }
        let scooter = SavedScooter(name: trimmedName, peripheralID: sighting.id, hardwareAddress: sighting.address?.text,
                                   advertisedPid: sighting.advertisedPid ?? "")
        try keys.save(keyText, for: scooter.id)
        store.put(scooter)
        return scooter
    }

    func forget(_ id: UUID) {
        if connection?.scooterID == id { disconnect() }
        try? keys.remove(for: id)
        store.remove(id)
    }

    // MARK: connections

    /// The connection for this saved scooter, starting one if needed.
    @discardableResult
    func connect(_ id: UUID, addPick: UUID? = nil) -> ScooterConnection? {
        if let connection, connection.scooterID == id {
            if connection.phase == .closed || isStopped(connection.phase) { connection.start() }
            return connection
        }
        guard let scooter = store.scooter(id) else { return nil }
        disconnect()
        let store = self.store, keys = self.keys
        let transport = BluetoothTransport(hub: bluetooth, saved: { store.scooter(id) }, allSaved: { store.scooters })
        let c = ScooterConnection(scooterID: id, title: displayName(scooter), transport: transport, scheduler: makeScheduler(),
                                  saved: { store.scooter(id) }, allSaved: { store.scooters },
                                  keyFor: { keys.ownerIdentity(for: id) }, addPick: addPick)
        c.onOpened = { serial, candidate, pid in
            store.record(id, peripheralID: candidate?.peripheralID, address: candidate?.hardwareAddress, advertisedPid: pid, serial: serial)
        }
        use(c)
        c.start()
        return c
    }

    @discardableResult
    func startSimulation() -> ScooterConnection {
        if let connection, connection.isSimulated, connection.phase != .closed { return connection }
        disconnect()
        let scheduler = makeScheduler()
        let c = ScooterConnection(scooterID: nil, title: L.simulatedScooter, transport: SimulatedTransport(scheduler: scheduler),
                                  scheduler: scheduler, saved: { nil },
                                  keyFor: { OwnerIdentity(hex: SimulationScene.ownerKey) })
        use(c)
        c.start()
        return c
    }

    func disconnect() {
        connection?.close()
        connection = nil
        connectionWatch = nil
        refreshTimer?.invalidate()
        refreshTimer = nil
    }

    private func use(_ c: ScooterConnection) {
        connection = c
        // The scooter list shows the connection's state.
        connectionWatch = c.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
        // The charging rule ages its readings: re-read them every few seconds even if nothing arrives.
        refreshTimer?.invalidate()
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak c] _ in c?.refresh() }
    }

    private func isStopped(_ p: ScooterConnection.Phase) -> Bool { if case .stopped = p { return true } else { return false } }

    // MARK: the scooter list

    func rows() -> [ScooterRow] {
        ScooterRow.rows(saved: saved, name: displayName, active: connection.flatMap { c in c.scooterID.map { ($0, c.phase) } })
    }
}

/// One line of the scooter list.
struct ScooterRow: Identifiable, Equatable {
    let id: UUID
    let title: String
    let model: String
    let status: String
    let live: Bool

    static func rows(saved: [SavedScooter], name: (SavedScooter) -> String,
                     active: (id: UUID, phase: ScooterConnection.Phase)?) -> [ScooterRow] {
        saved.map { s in
            let phase = active?.id == s.id ? active!.phase : nil
            let model = s.modelName
            return ScooterRow(id: s.id, title: name(s), model: model.isEmpty ? L.unknownModel : model,
                              status: phase.map(ScooterRow.status) ?? L.notConnected, live: phase == .ready)
        }
    }

    static func status(_ phase: ScooterConnection.Phase) -> String {
        switch phase {
        case .idle, .closed: return L.notConnected
        case .waitingForBluetooth(let why):
            switch why {
            case .off: return L.bluetoothOff
            case .unauthorized: return L.bluetoothDenied
            case .unsupported: return L.bluetoothUnsupported
            case .unknown, .ready: return L.waitingForBluetooth
            }
        case .searching: return L.searching
        case .connecting: return L.connecting
        case .reconnecting: return L.reconnecting
        case .checkingOwner: return L.checkingOwner
        case .opening: return L.opening
        case .ready: return L.connected
        case .stopped(let why): return why
        }
    }
}
