// The app's one Bluetooth central (VoltBLE's BluetoothScooterLink): the Add screen's foreground scan and the one
// active scooter connection. Created at launch once Bluetooth is allowed (so iOS can restore it: state restoration),
// else on first use, so Bluetooth permission is asked only when the owner adds or opens a real scooter, never for the
// simulation. It carries a fixed restore identifier and is the only central the app ever makes.

import Combine
import CoreBluetooth
import Foundation
import VoltBLE
import VoltKit

/// A scooter seen in a scan, as the Add screen shows it. The hardware address is kept for matching, never shown.
struct ScanSighting: Identifiable, Equatable {
    let id: UUID
    let name: String
    let rssi: Int
    let advertisedPid: String?
    let address: HardwareAddress?
    /// The model ID's marker (AdvertisedIdentity: -1 a fallback ID), for Identify's capture rule.
    var advertisedMarker: Int = -1

    var modelName: String { ModelNames.modelName(DeviceIdentity(serial: nil, advertisedPid: advertisedPid)) }
    var candidate: ScooterCandidate { ScooterCandidate(peripheralID: id, hardwareAddress: address, advertisedPid: advertisedPid) }
}

final class BluetoothHub: ObservableObject {
    @Published private(set) var availability: BluetoothAvailability = .unknown
    @Published private(set) var sightings: [ScanSighting] = []
    @Published private(set) var scanning = false

    private var link: BluetoothScooterLink?
    private var peripherals: [UUID: CBPeripheral] = [:]
    /// What each peripheral last advertised (address, model ID), for the key boundary after connecting.
    private var seen: [UUID: ScanSighting] = [:]
    private var scanWanted = false
    private weak var active: BluetoothTransport?
    /// State restoration's identifier for the one central (CBCentralManagerOptionRestoreIdentifierKey).
    static let restoreIdentifier = "com.jjricks.volt.central"
    /// iOS relaunched Volt and restored these peripherals (their per-app identifiers), and which of them were still
    /// connected (not a pending connect): AppModel decides.
    var onRestored: ((_ restored: [UUID], _ linked: Set<UUID>) -> Void)?
    /// AppModel: whether a peripheral, or the address its packet carries, belongs to a saved scooter (Android's
    /// hardwareMatch): its packets reach the app whatever they carry.
    var isSaved: ((UUID, HardwareAddress?) -> Bool)?
    /// The scan running reports every packet (Identify's), until the search ends.
    private(set) var everyPacket = false
    #if DEBUG
    /// Every central this process made: one at most (tests and the relaunch proofs check it).
    private(set) static var centralsMade = 0
    #endif

    /// At launch: the central now, so iOS can hand back what it kept for Volt (willRestoreState), but only once
    /// Bluetooth is allowed (making it earlier would ask for permission at launch).
    func startAtLaunch() {
        guard CBManager.authorization == .allowedAlways else { return }
        start()
    }

    /// Creates the central (iOS asks for Bluetooth permission the first time). Once per process.
    func start() {
        guard link == nil else { return }
        let l = BluetoothScooterLink(queue: .main, restoreIdentifier: BluetoothHub.restoreIdentifier)
        #if DEBUG
        BluetoothHub.centralsMade += 1
        #endif
        link = l
        l.onRestore = { [weak self] restored in self?.restored(restored) }
        l.onBluetoothReady = { [weak self] in self?.bluetoothReady() }
        l.onBluetoothUnavailable = { [weak self] error in self?.bluetoothUnavailable(error) }
        l.onSighting = { [weak self] s in self?.sighted(s) }
        l.isKnown = { [weak self] id, manufacturer in
            let address = manufacturer.flatMap { AdvertisedIdentity.hardwareAddress(manufacturerData: $0) }.flatMap { HardwareAddress(bytes: $0) }
            return self?.isSaved?(id, address) ?? false
        }
        l.onConnected = { [weak self] in self?.active?.connected() }
        l.onReady = { [weak self] in self?.active?.ready() }
        l.onReceive = { [weak self] bytes in self?.active?.events?.transportReceived(bytes) }
        l.onWriteFinished = { [weak self] ok in self?.active?.events?.transportWriteFinished(ok) }
        l.onLost = { [weak self] error in self?.active?.lost(error) }
    }

    var scooterLink: BluetoothScooterLink? { link }

    // MARK: scanning

    func startScan() {
        start()
        scanWanted = true
        sightings = []
        if availability == .ready { link?.startScan(); scanning = true }
    }

    func stopScan() {
        scanWanted = false
        scanning = false
        // The active connection may still be searching for its scooter.
        if active?.isSearching != true { link?.stopScan() }
    }

    func peripheral(_ id: UUID) -> CBPeripheral? {
        if let p = peripherals[id] { return p }
        guard availability == .ready, let p = link?.known(id) else { return nil }
        peripherals[id] = p
        return p
    }

    func lastSighting(_ id: UUID) -> ScanSighting? { seen[id] }

    // MARK: the active connection

    func attach(_ transport: BluetoothTransport) {
        if let active, active !== transport { active.shutdown() }
        active = transport
    }

    func detach(_ transport: BluetoothTransport) { if active === transport { active = nil } }

    /// - Parameter everyPacket: Identify's search, which needs every packet (bounded by its timeout).
    func searchForActive(everyPacket: Bool = false) {
        self.everyPacket = everyPacket
        if availability == .ready { link?.startScan(everyPacket: everyPacket) }
    }

    func stopSearchUnlessScanning() {
        let wasEveryPacket = everyPacket
        everyPacket = false
        if !scanWanted { link?.stopScan() }
        // Add's scan goes on, one report per peripheral again.
        else if wasEveryPacket { link?.startScan() }
    }

    /// A restored peripheral that isn't the active scooter's: its connection is cancelled, nothing sent.
    func release(_ id: UUID) {
        link?.release(id)
        peripherals[id] = nil
    }

    // MARK: link callbacks

    private func restored(_ restored: [CBPeripheral]) {
        for p in restored { peripherals[p.identifier] = p }
        onRestored?(restored.map(\.identifier), Set(restored.filter { $0.state == .connected }.map(\.identifier)))
    }

    #if DEBUG
    /// Renders and tests: the state iOS would report (Bluetooth refused, off), with no central to say it.
    func standIn(_ value: BluetoothAvailability) { availability = value }
    #endif

    private func bluetoothReady() {
        availability = .ready
        if scanWanted { link?.startScan(); scanning = true }
        active?.bluetoothReady()
    }

    private func bluetoothUnavailable(_ error: BluetoothScooterLink.LinkError) {
        switch error {
        case .bluetoothOff: availability = .off
        case .bluetoothUnauthorized: availability = .unauthorized
        case .bluetoothUnsupported: availability = .unsupported
        default: return
        }
        scanning = false
        active?.events?.transportUnavailable(availability)
    }

    private func sighted(_ s: ScooterSighting) {
        let sighting = ScanSighting(id: s.identifier, name: s.name, rssi: s.rssi, advertisedPid: s.advertised?.pid,
                                    address: s.hardwareAddress.flatMap { HardwareAddress(bytes: $0) },
                                    advertisedMarker: s.advertised?.marker ?? -1)
        peripherals[s.identifier] = s.peripheral
        seen[s.identifier] = sighting
        if scanWanted {
            if let i = sightings.firstIndex(where: { $0.id == sighting.id }) { sightings[i] = sighting } else { sightings.append(sighting) }
            sightings.sort { $0.rssi > $1.rssi }
        }
        active?.sighted(sighting)
    }

    #if DEBUG
    /// Renders only: what CoreBluetooth would report (the Simulator has no Bluetooth), e.g. refused.
    func showAvailability(_ value: BluetoothAvailability) { availability = value }

    /// Renders and UI checks in the Simulator (no Bluetooth there): made-up sightings, clearly not real scooters.
    func showDemoSightings() {
        availability = .ready
        scanning = true
        scanWanted = true
        sightings = [
            ScanSighting(id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!, name: "NAVEE", rssi: -52,
                         advertisedPid: "25382", address: HardwareAddress(text: "02:00:00:00:00:01")),
            ScanSighting(id: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!, name: "NAVEE ST3 Pro", rssi: -71,
                         advertisedPid: "23452", address: HardwareAddress(text: "02:00:00:00:00:02")),
            ScanSighting(id: UUID(uuidString: "00000000-0000-0000-0000-000000000003")!, name: "NAVEE", rssi: -88,
                         advertisedPid: "2547", address: HardwareAddress(text: "02:00:00:00:00:03")),
        ]
    }
    #endif
}

/// A Bluetooth connection to one saved scooter (or the one picked in Add): find its peripheral by identifier, or
/// search the foreground scan for its identifier or address, then connect with a pending connect.
final class BluetoothTransport: ConnectionTransport {
    weak var events: TransportEvents?
    private let hub: BluetoothHub
    private let saved: () -> SavedScooter?
    private let allSaved: () -> [SavedScooter]
    private var peripheral: CBPeripheral?
    private var wantOpen = false
    private(set) var isSearching = false
    /// Identify's search: only an advertisement carrying a model ID is connected to (BleController.scan(mac)).
    private var needsModelId = false

    /// Find it nearby: the confirmed peripheral to connect to instead of the saved scooter's own (ScooterConnection's
    /// findPick decides whether it gets the key).
    private var target: UUID?

    init(hub: BluetoothHub, saved: @escaping () -> SavedScooter?, allSaved: @escaping () -> [SavedScooter], target: UUID? = nil) {
        self.hub = hub
        self.saved = saved
        self.allSaved = allSaved
        self.target = target
    }

    var link: ScooterLink {
        // The hub creates its link in attach/open; a session exists only after ready(), which follows open().
        hub.scooterLink!
    }
    var isSimulated: Bool { false }
    var lastDrop: LinkDrop? { hub.scooterLink?.lastDrop }

    var candidate: ScooterCandidate? {
        guard let peripheral else { return nil }
        let s = hub.lastSighting(peripheral.identifier)
        return ScooterCandidate(peripheralID: peripheral.identifier, hardwareAddress: s?.address, advertisedPid: s?.advertisedPid)
    }

    var advertisedPid: String? {
        guard let peripheral, let pid = hub.lastSighting(peripheral.identifier)?.advertisedPid else { return nil }
        return pid
    }

    var advertisedMarker: Int {
        guard let peripheral else { return -1 }
        return hub.lastSighting(peripheral.identifier)?.advertisedMarker ?? -1
    }

    func open() {
        // Identify's search ends here when it runs out: the ordinary connect follows.
        needsModelId = false
        if isSearching { isSearching = false; hub.stopSearchUnlessScanning() }
        wantOpen = true
        hub.start()
        hub.attach(self)
        guard hub.availability == .ready else {
            if hub.availability != .unknown { events?.transportUnavailable(hub.availability) }
            return
        }
        if peripheral == nil, let target { peripheral = hub.peripheral(target) }
        if peripheral == nil, target == nil, let id = saved()?.peripheralID { peripheral = hub.peripheral(id) }
        if let peripheral {
            events?.transportConnecting()
            hub.scooterLink?.connect(peripheral)
        } else {
            isSearching = true
            events?.transportSearching()
            hub.searchForActive()
        }
    }

    func attach(_ session: Session) {}

    /// BleController.identifyModel → scan(mac): the link (or pending connect) closes, then a search for this scooter
    /// whose advertisement carries its model ID; ScooterConnection's timeout falls back to open().
    func identify() {
        hub.scooterLink?.close()
        wantOpen = true
        hub.start()
        hub.attach(self)
        guard hub.availability == .ready else {
            if hub.availability != .unknown { events?.transportUnavailable(hub.availability) }
            return
        }
        needsModelId = true
        isSearching = true
        events?.transportSearching()
        hub.searchForActive(everyPacket: true)
    }

    /// The find is over: the next open goes to the saved scooter (its identifier, or a scan for it), never the pick.
    func endFind(found: Bool) {
        guard target != nil else { return }
        target = nil
        if !found { peripheral = nil }
    }

    func shutdown() {
        wantOpen = false
        isSearching = false
        hub.stopSearchUnlessScanning()
        hub.scooterLink?.close()
        hub.detach(self)
    }

    // MARK: from the hub

    func bluetoothReady() { if wantOpen { open() } }

    func sighted(_ s: ScanSighting) {
        // Identify waits for a packet with the model ID (the timeout reconnects).
        guard isSearching, !needsModelId || s.advertisedPid != nil, target == nil || s.id == target, let mine = saved(),
              target != nil || ScooterMatcher.mayOfferKey(of: mine, to: s.candidate, among: allSaved()),
              let p = hub.peripheral(s.id) else { return }
        isSearching = false
        needsModelId = false
        hub.stopSearchUnlessScanning()
        peripheral = p
        events?.transportConnecting()
        hub.scooterLink?.connect(p)
    }

    /// didConnect: the link is up at the address tried (Android's STATE_CONNECTED), before services and notifications.
    func connected() { events?.transportLinked() }

    /// The last link's negotiated ATT MTU, nil before any link came up.
    var mtu: Int? { hub.scooterLink?.mtu }

    func ready() { linkReady = true; events?.transportReady() }

    /// Whether this link reached ready since it was last opened (a failure before that is the connect failing).
    private var linkReady = false

    func lost(_ error: BluetoothScooterLink.LinkError? = nil) {
        let wasReady = linkReady
        linkReady = false
        // While searching nothing is linked: a late disconnect of the link Identify closed is no drop.
        guard wantOpen, !isSearching else { return }
        // Not a NAVEE scooter's link (its service or characteristics missing after a clean discovery): Android stops with
        // "Unsupported scooter" and doesn't retry (BleController.onServicesDiscovered). The connection stops, which ends
        // this transport (shutdown), so nothing reconnects to it.
        if case .unsupported(let code)? = error { events?.transportUnsupported(code: code); return }
        events?.transportLost(BluetoothTransport.lossReason(error, wasReady: wasReady), code: BluetoothTransport.lossCode(error))
    }

    /// CoreBluetooth's error code for the ending, -1 without one (the connection log's status_code).
    static func lossCode(_ error: BluetoothScooterLink.LinkError?) -> Int {
        switch error {
        case .connectFailed(let code)?, .disconnected(let code)?, .serviceMissing(let code)?, .notificationsFailed(let code)?,
             .unsupported(let code)?: return code
        default: return -1
        }
    }

    /// BleController's reason for a link that ended (ConnectionReport counts all of these as failures): the connect
    /// failing before the link was ready, the scooter's service or notifications missing, a refused write, else a drop.
    static func lossReason(_ error: BluetoothScooterLink.LinkError?, wasReady: Bool) -> ConnectionEventLog.Reason {
        switch error {
        case .connectFailed?: return wasReady ? .NATIVE_DISCONNECT : .CONNECT_FAILED
        // A link that dropped after didConnect, even before notifications were on (Android's NATIVE_DISCONNECT).
        case .disconnected?: return .NATIVE_DISCONNECT
        case .serviceMissing?, .unsupported?: return .SERVICE_DISCOVERY_FAILED
        case .notificationsFailed?: return .NOTIFICATION_FAILED
        case .writeRefused?: return .WRITE_FAILED
        default: return .NATIVE_DISCONNECT
        }
    }
}
