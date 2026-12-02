// The app's view models over a ManualScheduler session: the connection's phases, the key boundary, reconnects, the
// simulation, Add a scooter's save, the scooter list's rows and the owner-key entry.
import XCTest
import VoltKit
@testable import Volt

/// ProtocolTest's identity (tests/ProtocolTest.java); no other key material appears in these tests.
private let testKey = "860012345678"
private let testSerial = "N25380000US000001"

/// A stand-in for the Bluetooth transport: a SimulatedScooter answers, and the test says what the scooter in range
/// looks like (identifier and address) before the key goes out.
private final class FakeTransport: ConnectionTransport {
    weak var events: TransportEvents?
    let scheduler: ManualScheduler
    var candidate: ScooterCandidate?
    var advertisedPid: String? = "25382"
    var serial = testSerial
    var scooterKey = testKey
    private(set) var scooter: SimulatedScooter!
    private(set) var opens = 0
    private(set) var shutdowns = 0
    /// Every scooter this transport made, one per open (a closed SimulatedScooter stays closed).
    private(set) var scooters: [SimulatedScooter] = []

    init(scheduler: ManualScheduler, candidate: ScooterCandidate?) {
        self.scheduler = scheduler
        self.candidate = candidate
    }

    var link: ScooterLink { scooter }
    var isSimulated: Bool { false }

    func open() {
        opens += 1
        scooter = SimulatedScooter(owner: scooterKey, style: .aes, serial: serial, scheduler: scheduler)
        scooters.append(scooter)
        events?.transportConnecting()
        scheduler.after(100) { [weak self] in self?.events?.transportReady() }
    }

    func attach(_ session: Session) { scooter.session = session }
    func shutdown() { shutdowns += 1; scooter?.close() }

    /// Every frame sent to any scooter of this transport.
    var written: [OutboundFrame] { scooters.flatMap(\.written) }
}

final class ScooterConnectionTests: XCTestCase {
    let peripheral = UUID()
    let address = HardwareAddress(text: "11:22:33:44:55:66")!

    private func connection(saved: SavedScooter?, candidate: ScooterCandidate?, key: String? = testKey, addPick: UUID? = nil,
                            others: [SavedScooter] = [])
        -> (ScooterConnection, FakeTransport, ManualScheduler) {
        let clock = ManualScheduler()
        let transport = FakeTransport(scheduler: clock, candidate: candidate)
        let all = (saved.map { [$0] } ?? []) + others
        let c = ScooterConnection(scooterID: saved?.id, title: "Test", transport: transport, scheduler: clock,
                                  saved: { saved }, allSaved: { all },
                                  keyFor: { key.flatMap { OwnerIdentity(hex: $0) } }, addPick: addPick)
        return (c, transport, clock)
    }

    func testOpensAndPublishesReadings() {
        let saved = SavedScooter(peripheralID: peripheral, advertisedPid: "25382", serial: testSerial)
        let (c, transport, clock) = connection(saved: saved, candidate: ScooterCandidate(peripheralID: peripheral))
        var opened: String?
        c.onOpened = { serial, _, _ in opened = serial }
        c.start()
        XCTAssertEqual(c.phase, .connecting)
        clock.advance(3_000)
        XCTAssertEqual(c.phase, .ready)
        XCTAssertEqual(c.ownerCheckVariant, "aes_extended")
        XCTAssertEqual(c.serial, testSerial)
        XCTAssertEqual(opened, testSerial)
        XCTAssertEqual(c.readings.batteryPercent, 67)
        XCTAssertEqual(c.readings.voltage.number, "52.3")
        XCTAssertEqual(c.readings.lock, .locked)
        XCTAssertEqual(transport.opens, 1)
        // Read-only: nothing but the owner check, its challenge reply and reads.
        for frame in transport.written {
            switch frame.kind { case .ownerCheck, .challengeReply, .read: continue }
        }
    }

    func testNeverOffersTheKeyToAnotherScooter() {
        let saved = SavedScooter(peripheralID: peripheral, hardwareAddress: address.text, advertisedPid: "25382")
        // Same identifier, but the advertisement carries a different address.
        let stranger = ScooterCandidate(peripheralID: peripheral, hardwareAddress: HardwareAddress(text: "99:99:99:99:99:99"))
        let (c, transport, clock) = connection(saved: saved, candidate: stranger)
        c.start()
        clock.advance(3_000)
        XCTAssertEqual(c.phase, .stopped(L.notThisScooter))
        XCTAssertTrue(transport.written.isEmpty, "no owner check was sent")
        XCTAssertEqual(transport.shutdowns, 1)
    }

    func testAmbiguousMatchGetsNoKey() {
        // Two saved scooters fit the scooter in range equally (by address): never guess whose key to offer.
        let mine = SavedScooter(hardwareAddress: address.text)
        let twin = SavedScooter(hardwareAddress: address.text)
        let (c, transport, clock) = connection(saved: mine, candidate: ScooterCandidate(peripheralID: UUID(), hardwareAddress: address),
                                               others: [twin])
        c.start()
        clock.advance(3_000)
        XCTAssertEqual(c.phase, .stopped(L.notThisScooter))
        XCTAssertTrue(transport.written.isEmpty)
        // An Add pick that a saved scooter already claims is refused too.
        let pick = UUID()
        let claimed = SavedScooter(peripheralID: pick)
        let (c2, t2, clock2) = connection(saved: nil, candidate: ScooterCandidate(peripheralID: pick), addPick: pick, others: [claimed])
        c2.start()
        clock2.advance(3_000)
        XCTAssertEqual(c2.phase, .stopped(L.notThisScooter))
        XCTAssertTrue(t2.written.isEmpty)
    }

    func testMatchesByAddressAloneAfterTheDevImport() {
        let saved = SavedScooter(hardwareAddress: address.text)
        let (c, _, clock) = connection(saved: saved, candidate: ScooterCandidate(peripheralID: UUID(), hardwareAddress: address))
        c.start()
        clock.advance(3_000)
        XCTAssertEqual(c.phase, .ready)
    }

    func testUnknownScooterOnlyWhenPickedInAdd() {
        let pick = UUID()
        let (c1, t1, clock1) = connection(saved: nil, candidate: ScooterCandidate(peripheralID: pick))
        c1.start()
        clock1.advance(3_000)
        XCTAssertEqual(c1.phase, .stopped(L.notThisScooter))
        XCTAssertTrue(t1.written.isEmpty)

        let (c2, _, clock2) = connection(saved: nil, candidate: ScooterCandidate(peripheralID: pick), addPick: pick)
        c2.start()
        clock2.advance(3_000)
        XCTAssertEqual(c2.phase, .ready)
    }

    func testSerialMustMatchAfterTheOwnerCheck() {
        let saved = SavedScooter(peripheralID: peripheral, advertisedPid: "25382", serial: "N25380000US999999")
        let (c, transport, clock) = connection(saved: saved, candidate: ScooterCandidate(peripheralID: peripheral))
        c.start()
        clock.advance(3_000)
        XCTAssertEqual(c.phase, .stopped(L.failure(.notExpectedScooter)))
        clock.advance(10_000)
        XCTAssertEqual(transport.opens, 1, "no reconnect to the wrong scooter")
    }

    func testRefusedKeyStops() {
        let saved = SavedScooter(peripheralID: peripheral, advertisedPid: "25382")
        let (c, transport, clock) = connection(saved: saved, candidate: ScooterCandidate(peripheralID: peripheral), key: "AAAAAAAAAAAA")
        c.start()
        clock.advance(3_000)
        XCTAssertEqual(c.phase, .stopped(L.failure(.ownerRejected(1))))
        XCTAssertEqual(transport.opens, 1)
    }

    func testNoKeyStops() {
        let saved = SavedScooter(peripheralID: peripheral)
        let (c, transport, clock) = connection(saved: saved, candidate: ScooterCandidate(peripheralID: peripheral), key: nil)
        c.start()
        clock.advance(3_000)
        XCTAssertEqual(c.phase, .stopped(L.noKey))
        XCTAssertTrue(transport.written.isEmpty)
    }

    func testReconnectsAfterADropAndKeepsTheLastReadings() {
        let saved = SavedScooter(peripheralID: peripheral, advertisedPid: "25382", serial: testSerial)
        let (c, transport, clock) = connection(saved: saved, candidate: ScooterCandidate(peripheralID: peripheral))
        c.start()
        clock.advance(3_000)
        XCTAssertEqual(c.phase, .ready)
        c.transportLost()
        XCTAssertEqual(c.phase, .reconnecting)
        XCTAssertEqual(c.readings.batteryPercent, 67, "the last readings stay on screen")
        XCTAssertEqual(transport.opens, 2, "a pending connect is issued at once")
        clock.advance(3_000)
        XCTAssertEqual(c.phase, .ready)
    }

    func testSilenceEndsTheSessionThenReconnects() {
        let saved = SavedScooter(peripheralID: peripheral, advertisedPid: "25382", serial: testSerial)
        let (c, transport, clock) = connection(saved: saved, candidate: ScooterCandidate(peripheralID: peripheral))
        c.start()
        clock.advance(3_000)
        transport.scooter.silent = true
        clock.advance(15_000)
        XCTAssertEqual(c.phase, .reconnecting)
        // The real transport reports the disconnect that follows the session's close.
        c.transportLost()
        clock.advance(3_000)
        XCTAssertEqual(c.phase, .ready)
    }

    func testCloseIsFinal() {
        let saved = SavedScooter(peripheralID: peripheral, advertisedPid: "25382", serial: testSerial)
        let (c, transport, clock) = connection(saved: saved, candidate: ScooterCandidate(peripheralID: peripheral))
        c.start()
        clock.advance(3_000)
        c.close()
        XCTAssertEqual(c.phase, .closed)
        c.transportLost()
        clock.advance(5_000)
        XCTAssertEqual(c.phase, .closed)
        XCTAssertEqual(transport.opens, 1)
    }

    func testBluetoothOffWaits() {
        let saved = SavedScooter(peripheralID: peripheral)
        let (c, _, _) = connection(saved: saved, candidate: ScooterCandidate(peripheralID: peripheral))
        c.start()
        c.transportUnavailable(.off)
        XCTAssertEqual(c.phase, .waitingForBluetooth(.off))
        XCTAssertEqual(ScooterRow.status(c.phase), L.bluetoothOff)
    }

    func testSimulationRunsOnTheScheduler() {
        let clock = ManualScheduler()
        let c = ScooterConnection(scooterID: nil, title: L.simulatedScooter, transport: SimulatedTransport(scheduler: clock),
                                  scheduler: clock, saved: { nil }, keyFor: { OwnerIdentity(hex: SimulationScene.ownerKey) })
        c.start()
        clock.advance(8_000)
        XCTAssertEqual(c.phase, .ready)
        XCTAssertTrue(c.isSimulated)
        XCTAssertEqual(c.readings.batteryPercent, 74)
        XCTAssertEqual(c.readings.odometer.number, "707.1")
        XCTAssertEqual(c.readings.driveMode, "SPORT", "the UT5 MAX's drive-mode names")
        XCTAssertEqual(c.readings.charging, true)
        XCTAssertFalse(c.readings.groups.isEmpty)
        let state = DashboardState(c)
        XCTAssertEqual(state.status, L.simulated)
        XCTAssertEqual(state.lockText, L.locked)
        XCTAssertEqual(state.rangeLine, L.percentLeft("31"))
        XCTAssertTrue(state.live)
    }
}

final class AppModelTests: XCTestCase {
    func testAddSavesTheKeyInTheKeychainOnly() throws {
        let storage = InMemoryScooterListStorage(), secrets = InMemorySecretBackend()
        let model = AppModel(storage: storage, secrets: secrets, makeScheduler: { ManualScheduler() })
        let sighting = ScanSighting(id: UUID(), name: "NAVEE", rssi: -50, advertisedPid: "25382",
                                    address: HardwareAddress(text: "11:22:33:44:55:66"))
        let s = try model.add(sighting, keyText: "86 00 12 34 56 78", name: "  Commuter ")
        XCTAssertEqual(s.name, "Commuter")
        XCTAssertEqual(s.peripheralID, sighting.id)
        XCTAssertEqual(s.hardwareAddress, "11:22:33:44:55:66")
        XCTAssertEqual(model.saved.count, 1)
        XCTAssertEqual(secrets.accounts, [s.id.uuidString])
        XCTAssertFalse(String(decoding: storage.data ?? Data(), as: UTF8.self).contains("860012345678"))
        XCTAssertEqual(model.displayName(s), "Commuter")
        // Adding the same scooter again (same address) replaces its key, not the scooter.
        let again = try model.add(ScanSighting(id: UUID(), name: "NAVEE", rssi: -60, advertisedPid: "25382",
                                               address: HardwareAddress(text: "11:22:33:44:55:66")), keyText: "ABCDEF012345", name: "")
        XCTAssertEqual(again.id, s.id)
        XCTAssertEqual(model.saved.count, 1)
        XCTAssertThrowsError(try model.add(sighting, keyText: "12345", name: ""))
        model.forget(s.id)
        XCTAssertTrue(model.saved.isEmpty)
        XCTAssertTrue(secrets.accounts.isEmpty)
    }

    func testRowsShowModelAndState() {
        let a = SavedScooter(name: "", advertisedPid: "25382"), b = SavedScooter(name: "Spare", advertisedPid: "9999")
        let rows = ScooterRow.rows(saved: [a, b], name: { $0.name.isEmpty ? ($0.modelName.isEmpty ? L.genericScooter : $0.modelName) : $0.name },
                                   active: (a.id, .ready))
        XCTAssertEqual(rows.map(\.title), ["UT5 MAX", "Spare"])
        XCTAssertEqual(rows.map(\.model), ["UT5 MAX", L.unknownModel])
        XCTAssertEqual(rows.map(\.status), [L.connected, L.notConnected])
        XCTAssertEqual(rows.map(\.live), [true, false])
        XCTAssertEqual(ScooterRow.status(.reconnecting), L.reconnecting)
        XCTAssertEqual(ScooterRow.status(.stopped("x")), "x")
    }

    func testSimulationNeedsNoSavedScooterOrKeychain() {
        let secrets = InMemorySecretBackend()
        let model = AppModel(storage: InMemoryScooterListStorage(), secrets: secrets, makeScheduler: { ManualScheduler() })
        let c = model.startSimulation()
        XCTAssertTrue(c.isSimulated)
        XCTAssertTrue(model.saved.isEmpty)
        XCTAssertTrue(secrets.accounts.isEmpty)
        XCTAssertTrue(model.startSimulation() === c, "one simulation at a time")
        model.disconnect()
        XCTAssertNil(model.connection)
        XCTAssertEqual(c.phase, .closed)
    }
}

final class OwnerKeyEntryTests: XCTestCase {
    func testValidationStates() {
        let e = OwnerKeyEntry()
        XCTAssertFalse(e.canSave)
        XCTAssertFalse(e.showsInvalid)
        e.keyText = "8600 1234"
        XCTAssertEqual(e.countText, L.ownerKeyCount(8))
        XCTAssertFalse(e.showsInvalid, "not judged while typing")
        e.keyText = "8600 12X"
        XCTAssertTrue(e.showsInvalid, "a non-hex character shows at once")
        e.keyText = "8600 1234 5678 9"
        XCTAssertTrue(e.showsInvalid, "too long")
        e.keyText = "8600 1234 567X"
        XCTAssertTrue(e.showsInvalid)
        XCTAssertEqual(String(e.digits), "8600123456" + "7X")
        XCTAssertFalse(e.canSave)
        e.keyText = "8600 1234 5678"
        XCTAssertTrue(e.canSave)
        XCTAssertEqual(e.normalized, "860012345678")
    }
}

#if DEBUG
final class DevImportInAppTests: XCTestCase {
    func testAppModelRunsTheImport() throws {
        let documents = FileManager.default.temporaryDirectory.appendingPathComponent("volt-app-\(UUID().uuidString)")
        let folder = documents.appendingPathComponent("dev-import")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try testKey.write(to: folder.appendingPathComponent("key.txt"), atomically: true, encoding: .utf8)
        try "11:22:33:44:55:66".write(to: folder.appendingPathComponent("mac.txt"), atomically: true, encoding: .utf8)
        let secrets = InMemorySecretBackend()
        let model = AppModel(storage: InMemoryScooterListStorage(), secrets: secrets, makeScheduler: { ManualScheduler() })
        model.runDevKeyImport(documents: documents)
        XCTAssertEqual(model.saved.count, 1)
        XCTAssertEqual(secrets.accounts.count, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("key.txt").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("mac.txt").path))
        try? FileManager.default.removeItem(at: documents)
    }
}
#endif

final class KeychainBackendTests: XCTestCase {
    /// The real Keychain in the Simulator: write, read, overwrite, delete, under a test-only service name.
    func testRoundTrip() throws {
        let backend = KeychainSecretBackend(service: "com.jjricks.volt.tests.\(UUID().uuidString)")
        let account = UUID().uuidString
        XCTAssertNil(try backend.read(account: account))
        try backend.write(Data("860012345678".utf8), account: account)
        XCTAssertEqual(try backend.read(account: account), Data("860012345678".utf8))
        try backend.write(Data("ABCDEF012345".utf8), account: account)
        XCTAssertEqual(try backend.read(account: account), Data("ABCDEF012345".utf8))
        try backend.delete(account: account)
        XCTAssertNil(try backend.read(account: account))
    }
}
