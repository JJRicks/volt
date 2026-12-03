// First-run setup (Views/Setup): the QR code's seam, the connect step's stage, a made key from pick to the popup over
// a simulated scooter, and the popup's shown record. Keys are made up (ProtocolTest's identity, or one Volt made here).
import XCTest
import VoltKit
@testable import Volt

/// A scooter in range answering as a SimulatedScooter with the given owner key.
private final class SetupTransport: ConnectionTransport {
    weak var events: TransportEvents?
    let scheduler: ManualScheduler
    let owner: String
    let peripheral: UUID
    let address: HardwareAddress?
    var serial = "N2538000US0000001"
    /// The link drops just after it came up, before any reply.
    var dropAfterReady = false
    private(set) var opens = 0
    private(set) var scooter: SimulatedScooter?
    init(scheduler: ManualScheduler, owner: String, peripheral: UUID, address: HardwareAddress?) {
        self.scheduler = scheduler; self.owner = owner; self.peripheral = peripheral; self.address = address
    }
    var written: Int { scooter?.written.count ?? 0 }
    var link: ScooterLink { scooter! }
    var isSimulated: Bool { false }
    var candidate: ScooterCandidate? { ScooterCandidate(peripheralID: peripheral, hardwareAddress: address, advertisedPid: "25382") }
    var advertisedPid: String? { "25382" }
    func open() {
        opens += 1
        scooter = SimulatedScooter(owner: owner, style: .aes, serial: serial, scheduler: scheduler)
        events?.transportConnecting()
        scheduler.after(100) { [weak self] in self?.events?.transportReady() }
        if dropAfterReady { scheduler.after(101) { [weak self] in self?.scooter?.close(); self?.events?.transportLost() } }
    }
    func attach(_ session: Session) { scooter?.session = session }
    func shutdown() { scooter?.close() }
}

final class SetupScreensTests: XCTestCase {
    private var settings: UserDefaults!
    private let suite = "volt-setup-screens-tests"

    override func setUp() {
        settings = UserDefaults(suiteName: suite)!
        settings.removePersistentDomain(forName: suite)
    }

    override func tearDown() { settings.removePersistentDomain(forName: suite) }

    private func model(_ clock: ManualScheduler) -> AppModel {
        AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: settings,
                 makeScheduler: { clock }, policyClock: clock)
    }

    private let sighting = ScanSighting(id: UUID(), name: "NAVEE", rssi: -50, advertisedPid: "25382",
                                        address: HardwareAddress(text: "02:00:00:00:00:01"))

    func testQRCodeTextGoesThroughTheIdentityStep() {
        let session = SetupSession()
        session.makeKey()
        XCTAssertFalse(SetupQRFeed.scanned("https://example.com", session: session))
        XCTAssertEqual(session.error, SetupText.qrNotKey)
        XCTAssertTrue(session.made, "a refused code changes nothing")
        XCTAssertTrue(SetupQRFeed.scanned("8600 1234 5678", session: session))
        XCTAssertNil(session.error)
        XCTAssertFalse(session.made, "a scanned key replaces a made one")
        XCTAssertEqual(session.identityText, "8600 1234 5678")
        XCTAssertEqual(session.key, "860012345678")
    }

    func testConnectStageFollowsThePhase() {
        XCTAssertEqual(SetupConnectState.of(nil), .stage(.looking))
        XCTAssertEqual(SetupConnectState.of(.connecting), .stage(.connecting))
        XCTAssertEqual(SetupConnectState.of(.searching), .stage(.connecting))
        XCTAssertEqual(SetupConnectState.of(.checkingOwner), .stage(.checking))
        XCTAssertEqual(SetupConnectState.of(.opening), .stage(.opening))
        XCTAssertEqual(SetupConnectState.of(.ready), .stage(.ready))
        XCTAssertEqual(SetupConnectState.of(.stopped("x")), .stopped("x"))
        XCTAssertEqual(SetupConnectProgress.stoppedRow(.stopped("x"), .checking, .inProgress), .notYet)
    }

    /// Make a new owner key end to end: the record before the owner check, the tie on disk before the frame, the
    /// scooter accepts, its serial is saved, and only then is the popup due; Done records it shown.
    func testMadeKeyFromPickToThePopup() {
        let clock = ManualScheduler()
        let m = model(clock)
        let session = SetupSession()
        session.unownedTicked = true
        session.makeKey()
        let key = session.key!
        m.makeTransport = { [sighting] _, scheduler in
            SetupTransport(scheduler: scheduler as! ManualScheduler, owner: key, peripheral: sighting.id, address: sighting.address)
        }
        let scooter = SetupConnectView.add(sighting, model: m, session: session)!
        let records = NewOwnerKey.PrefRecords(Prefs(UserDefaultsPrefStorage(settings)))
        XCTAssertEqual(m.keys.keyText(for: scooter.id), key)
        XCTAssertFalse(MadeKeyPromptHost.due(m.store.scooter(scooter.id)!, key: key, settings: settings), "not before the scooter accepted")
        clock.advance(3_000)
        XCTAssertEqual(m.connection?.phase, .ready)
        XCTAssertEqual(records.get(NewOwnerKey.key(scooter.id.uuidString)), sighting.address!.text, "tied to the scooter offered it")
        let accepted = m.store.scooter(scooter.id)!
        XCTAssertEqual(accepted.serial, "N2538000US0000001")
        XCTAssertTrue(MadeKeyPromptHost.due(accepted, key: key, settings: settings))
        MadeKeyPromptHost.recordShown(scooter.id, settings: settings)
        XCTAssertFalse(MadeKeyPromptHost.due(accepted, key: key, settings: settings), "shown once")
    }

    /// A scooter that already has an owner refuses the made key: the connection stops, the tie is undone (offered),
    /// and the key stays saved (it may be needed: no lockout); no popup.
    func testARefusedMadeKeyKeepsTheKeyAndShowsNoPopup() {
        let clock = ManualScheduler()
        let m = model(clock)
        let session = SetupSession()
        session.unownedTicked = true
        session.makeKey()
        let key = session.key!
        m.makeTransport = { [sighting] _, scheduler in
            SetupTransport(scheduler: scheduler as! ManualScheduler, owner: "860012345678", peripheral: sighting.id, address: sighting.address)
        }
        let scooter = SetupConnectView.add(sighting, model: m, session: session)!
        clock.advance(3_000)
        XCTAssertEqual(m.connection?.phase, .stopped(L.failure(.ownerRejected(1))))
        let records = NewOwnerKey.PrefRecords(Prefs(UserDefaultsPrefStorage(settings)))
        XCTAssertEqual(records.get(NewOwnerKey.key(scooter.id.uuidString)), NewOwnerKey.OFFERED)
        XCTAssertEqual(m.keys.keyText(for: scooter.id), key)
        XCTAssertFalse(MadeKeyPromptHost.due(m.store.scooter(scooter.id)!, key: key, settings: settings))
    }

    /// A typed key: no made-key record, no popup.
    func testTypedKeyHasNoMadeKeyRecord() {
        let clock = ManualScheduler()
        let m = model(clock)
        let session = SetupSession()
        session.identityText = "8600 1234 5678"
        m.makeTransport = { [sighting] _, scheduler in
            SetupTransport(scheduler: scheduler as! ManualScheduler, owner: "860012345678", peripheral: sighting.id, address: sighting.address)
        }
        let scooter = SetupConnectView.add(sighting, model: m, session: session)!
        clock.advance(3_000)
        XCTAssertEqual(m.connection?.phase, .ready)
        let records = NewOwnerKey.PrefRecords(Prefs(UserDefaultsPrefStorage(settings)))
        XCTAssertNil(records.get(NewOwnerKey.key(scooter.id.uuidString)))
        XCTAssertFalse(MadeKeyPromptHost.due(m.store.scooter(scooter.id)!, key: "860012345678", settings: settings))
    }

    func testNoKeyNoPick() {
        let m = model(ManualScheduler())
        let session = SetupSession()
        session.identityText = "8600 12"
        XCTAssertNil(SetupConnectView.add(sighting, model: m, session: session))
        XCTAssertTrue(m.saved.isEmpty)
    }

    // MARK: Find it nearby

    private let oldAddress = HardwareAddress(text: "02:00:00:00:00:09")!
    private let newAddress = HardwareAddress(text: "02:00:00:00:00:01")!

    /// A saved, accepted scooter at its old address, with its key.
    private func savedScooter(_ m: AppModel) -> SavedScooter {
        let s = SavedScooter(name: "Commuter", peripheralID: UUID(), hardwareAddress: oldAddress.text, advertisedPid: "25382",
                             serial: "N2538000US0000001")
        m.store.put(s)
        try? m.keys.save("860012345678", for: s.id)
        return s
    }

    private func findTransport(_ m: AppModel, _ peripheral: UUID, configure: @escaping (SetupTransport) -> Void = { _ in }) -> () -> SetupTransport? {
        var made: SetupTransport?
        m.makeTransport = { [newAddress] _, scheduler in
            let t = SetupTransport(scheduler: scheduler as! ManualScheduler, owner: "860012345678", peripheral: peripheral, address: newAddress)
            configure(t)
            made = t
            return t
        }
        return { made }
    }

    func testFindSheetShowsTheSameModelClosestFirst() {
        let m = model(ManualScheduler())
        let s = savedScooter(m)
        let other = SavedScooter(name: "Other", peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:07", advertisedPid: "25382")
        m.store.put(other)
        let heard = [
            ScanSighting(id: UUID(), name: "NAVEE", rssi: -75, advertisedPid: "25382", address: newAddress),
            ScanSighting(id: UUID(), name: "NAVEE", rssi: -50, advertisedPid: "23452", address: HardwareAddress(text: "02:00:00:00:00:02")),
            ScanSighting(id: UUID(), name: "NAVEE", rssi: -55, advertisedPid: "25382", address: HardwareAddress(text: "02:00:00:00:00:07")),
            ScanSighting(id: UUID(), name: "NAVEE", rssi: -60, advertisedPid: "25382", address: oldAddress),
        ]
        let sheet = FindNearbyModel.sheet(heard, scooter: s, saved: m.saved)
        XCTAssertEqual(sheet.shown.map(\.mac), ["02:00:00:00:00:07", oldAddress.text, newAddress.text])
        XCTAssertEqual(sheet.hidden, 1, "the ST3 Pro is another model")
        XCTAssertEqual(sheet.preselected, oldAddress.text)
        XCTAssertEqual(sheet.shown.first?.savedElsewhere, true, "another saved scooter: shown, not pickable")
        XCTAssertEqual(FindNearbyModel.step(oldAddress.text, scooter: s, sightings: heard, saved: m.saved, confirmed: false), .CONNECT)
        XCTAssertEqual(FindNearbyModel.step(newAddress.text, scooter: s, sightings: heard, saved: m.saved, confirmed: false), .ASK)
        XCTAssertEqual(FindNearbyModel.step(newAddress.text, scooter: s, sightings: heard, saved: m.saved, confirmed: true), .FIND)
        XCTAssertEqual(FindNearbyModel.step("02:00:00:00:00:07", scooter: s, sightings: heard, saved: m.saved, confirmed: true), .REFUSE)
    }

    /// The confirmed find: the key goes to that scooter, its serial matches, the link is ready, and only then is the
    /// new address saved.
    func testAConfirmedFindSavesTheNewAddressAfterTheSerialMatches() {
        let clock = ManualScheduler()
        let m = model(clock)
        let s = savedScooter(m)
        let peripheral = UUID()
        _ = findTransport(m, peripheral)
        let c = m.connect(s.id, fresh: true, findAt: peripheral)!
        XCTAssertEqual(m.store.scooter(s.id)?.hardwareAddress, oldAddress.text, "nothing saved before the owner check")
        clock.advance(3_000)
        XCTAssertEqual(c.phase, .ready)
        XCTAssertEqual(m.store.scooter(s.id)?.hardwareAddress, newAddress.text)
        XCTAssertEqual(m.store.scooter(s.id)?.peripheralID, peripheral)
        XCTAssertEqual(c.findNotice, TextCatalog.string("ble_found_new_address", "Commuter"))
    }

    /// Another scooter's serial: refused, nothing saved, no retry.
    func testAFindWithAnotherSerialSavesNothing() {
        let clock = ManualScheduler()
        let m = model(clock)
        let s = savedScooter(m)
        let peripheral = UUID()
        let transport = findTransport(m, peripheral) { $0.serial = "N2538000US0000002" }
        let c = m.connect(s.id, fresh: true, findAt: peripheral)!
        clock.advance(10_000)
        XCTAssertEqual(c.phase, .stopped(TextCatalog.string("ble_failed_find_mismatch", "Commuter")))
        XCTAssertEqual(m.store.scooter(s.id)?.hardwareAddress, oldAddress.text)
        XCTAssertEqual(transport()?.opens, 1)
    }

    /// The link ends before the serial is compared: nothing saved, never retried at that address.
    func testAFindThatDropsFirstIsNotRetried() {
        let clock = ManualScheduler()
        let m = model(clock)
        let s = savedScooter(m)
        let peripheral = UUID()
        let transport = findTransport(m, peripheral) { $0.dropAfterReady = true }
        let c = m.connect(s.id, fresh: true, findAt: peripheral)!
        clock.advance(10_000)
        XCTAssertEqual(c.phase, .stopped(TextCatalog.string("ble_failed_find_unchecked", "Commuter")))
        XCTAssertEqual(m.store.scooter(s.id)?.hardwareAddress, oldAddress.text)
        XCTAssertEqual(transport()?.opens, 1)
    }

    /// Without the confirmed pick, a scooter at another address never gets the key.
    func testNoKeyToAnotherAddressWithoutAConfirmedFind() {
        let clock = ManualScheduler()
        let m = model(clock)
        let s = savedScooter(m)
        let transport = findTransport(m, UUID())
        let c = m.connect(s.id, fresh: true)!
        clock.advance(3_000)
        XCTAssertEqual(c.phase, .stopped(L.notThisScooter))
        XCTAssertEqual(transport()?.written, 0, "no owner check was sent")
        // A confirmed pick of another peripheral doesn't cover this one either.
        let c2 = m.connect(s.id, fresh: true, findAt: UUID())!
        clock.advance(3_000)
        XCTAssertEqual(c2.phase, .stopped(TextCatalog.string("ble_failed_find_unchecked", "Commuter")))
        XCTAssertEqual(transport()?.written, 0)
        XCTAssertEqual(m.store.scooter(s.id)?.hardwareAddress, oldAddress.text)
    }

    /// Another saved scooter's address is refused even when confirmed.
    func testAFindNeverTakesAnotherSavedScootersAddress() {
        let clock = ManualScheduler()
        let m = model(clock)
        let s = savedScooter(m)
        m.store.put(SavedScooter(name: "Other", peripheralID: UUID(), hardwareAddress: newAddress.text, advertisedPid: "25382"))
        let peripheral = UUID()
        let transport = findTransport(m, peripheral)
        let c = m.connect(s.id, fresh: true, findAt: peripheral)!
        clock.advance(3_000)
        XCTAssertEqual(c.phase, .stopped(TextCatalog.string("ble_failed_find_unchecked", "Commuter")))
        XCTAssertEqual(transport()?.written, 0)
    }
}
