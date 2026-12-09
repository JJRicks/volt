// The app's view models over a ManualScheduler session: the connection's phases, the key boundary, reconnects, the
// simulation, Add a scooter's save, the scooter list's rows and the owner-key entry.
import XCTest
import VoltKit
@testable import Volt

/// ProtocolTest's identity (tests/ProtocolTest.java); no other key material appears in these tests.
private let testKey = "860012345678"
private let testSerial = "N2538000US0000001"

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
    /// Adjusts each new scooter's replies.
    var configure: ((SimulatedScooter) -> Void)?

    init(scheduler: ManualScheduler, candidate: ScooterCandidate?) {
        self.scheduler = scheduler
        self.candidate = candidate
    }

    /// When set, the scooter never answers the owner check (its writes still complete); closing the link reports
    /// the drop as CoreBluetooth would.
    var dropOwnerCheck = false
    private(set) var mute: MuteLink?

    var link: ScooterLink { dropOwnerCheck ? mute! : scooter }
    var isSimulated: Bool { false }

    func open() {
        opens += 1
        scooter = SimulatedScooter(owner: scooterKey, style: .aes, serial: serial, scheduler: scheduler)
        scooters.append(scooter)
        configure?(scooter)
        if dropOwnerCheck { mute = MuteLink(scheduler: scheduler) { [weak self] in self?.events?.transportLost() } }
        events?.transportConnecting()
        scheduler.after(100) { [weak self] in self?.events?.transportReady() }
    }

    func attach(_ session: Session) { scooter.session = session; mute?.session = session }
    func shutdown() { shutdowns += 1; scooter?.close() }

    /// Every frame sent to any scooter of this transport.
    var written: [OutboundFrame] { scooters.flatMap(\.written) }
}

/// A link whose scooter takes every write and answers none.
private final class MuteLink: ScooterLink {
    weak var session: Session?
    private let scheduler: ManualScheduler
    private let onClose: () -> Void
    private(set) var writes = 0
    init(scheduler: ManualScheduler, onClose: @escaping () -> Void) { self.scheduler = scheduler; self.onClose = onClose }
    func write(_ frame: OutboundFrame) {
        writes += 1
        scheduler.after(5) { [weak self] in self?.session?.linkWriteFinished(success: true) }
    }
    func close() { scheduler.after(20) { [onClose] in onClose() } }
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
            switch frame.kind {
            case .ownerCheck, .challengeReply, .read: continue
            case .change, .pinRead: XCTFail("the app shell never sends a change: \(frame)")
            }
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

    // #727 F04: Add saves the scan's address before the owner check, so a made key's profile has an address before any
    // scooter accepted the key. That address counts as none: the first offer ties the key on disk, and a dropped first
    // link leaves the tie, so the key goes to no other scooter.
    func testAMadeKeyIsTiedEvenThoughAddSavedTheScanAddress() {
        let saved = SavedScooter(peripheralID: peripheral, hardwareAddress: address.text, advertisedPid: "25382")
        let records = NewOwnerKey.PrefRecords(Prefs(MemoryPrefStorage())), key = NewOwnerKey.key(saved.id.uuidString)
        XCTAssertTrue(NewOwnerKey.recordNew(records, profileId: saved.id.uuidString))
        let (c, transport, clock) = connection(saved: saved, candidate: ScooterCandidate(peripheralID: peripheral, hardwareAddress: address))
        c.madeKeys = records
        transport.dropOwnerCheck = true
        c.start()
        clock.advance(3_000)
        XCTAssertGreaterThan(transport.mute?.writes ?? 0, 0, "the owner check went out")
        XCTAssertEqual(records.get(key), address.text, "tied before the frame")
        c.close()
        // The same saved scooter with no advertised address (a reconnect by its saved identifier after a relaunch):
        // the profile saved this identifier with the tied address, so it is the tied scooter and the owner check goes
        // out (#831 r1 F03).
        let (c2, t2, clock2) = connection(saved: saved, candidate: ScooterCandidate(peripheralID: peripheral))
        c2.madeKeys = records
        c2.start()
        clock2.advance(3_000)
        XCTAssertNotEqual(c2.phase, .stopped(TextCatalog.string("ble_failed_new_key_elsewhere")))
        XCTAssertFalse(t2.written.isEmpty, "the owner check went out")
        XCTAssertEqual(records.get(key), address.text)
        c2.close()
        // Another peripheral with no advertised address: not the tied scooter (nor the saved one), so nothing is sent.
        let (c3, t3, clock3) = connection(saved: saved, candidate: ScooterCandidate(peripheralID: UUID()))
        c3.madeKeys = records
        c3.start()
        clock3.advance(3_000)
        guard case .stopped = c3.phase else { return XCTFail("stopped before any owner check") }
        XCTAssertTrue(t3.written.isEmpty)
        XCTAssertEqual(records.get(key), address.text)
    }

    // MARK: #881 r1

    /// A tie about to be written has its identifier and address beside it first (KeyTie's stores), so a stop between the
    /// two never leaves an older scooter's beside the new tie: here the stores held another scooter's I/A from an
    /// earlier refusal, and the record is written only after they name J.
    func testANewTiesStoresAreWrittenBeforeItsRecord() {
        let suite = "ConnectionTests-tie-order-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let saved = SavedScooter(peripheralID: peripheral, advertisedPid: "25382")
        let records = TieWriteSpy(), key = NewOwnerKey.key(saved.id.uuidString)
        XCTAssertTrue(NewOwnerKey.recordNew(records, profileId: saved.id.uuidString))
        KeyTie.setTiedPeripheral(defaults: defaults, saved.id.uuidString, UUID(), address: "02:00:00:00:00:31") // the older scooter's
        var storesAtTheTie: (String?, String?)?
        records.onWrite = { _, value in
            guard let value, !NewOwnerKey.tie(value).isEmpty, storesAtTheTie == nil else { return }
            storesAtTheTie = (KeyTie.tiedPeripheral(defaults: defaults, saved.id.uuidString), KeyTie.tiedAddress(defaults: defaults, saved.id.uuidString))
        }
        let (c, transport, clock) = connection(saved: saved, candidate: ScooterCandidate(peripheralID: peripheral))
        c.madeKeys = records
        c.tieDefaults = defaults
        transport.dropOwnerCheck = true
        c.start()
        clock.advance(3_000)
        XCTAssertEqual(records.get(key), NewOwnerKey.peripheralAddress(peripheral.uuidString), "tied by identifier")
        XCTAssertEqual(storesAtTheTie?.0, peripheral.uuidString, "the stores named J before the record was written")
        XCTAssertNil(storesAtTheTie?.1, "and the older scooter's address went with its identifier")
    }

    /// The made key's "peripheral I" tie on a profile restored from a backup (its address, no identifier). `kept`: what
    /// this phone kept beside the tie (KeyTie's stores). Returns the connection's end and whether anything was sent.
    private func restoredTie(address: String?, kept: (UUID, String?)?, candidate: ScooterCandidate,
                             tiedI: UUID) -> (ScooterConnection.Phase, Bool, String?) {
        let restored = SavedScooter(hardwareAddress: address, advertisedPid: "25382")
        let records = NewOwnerKey.PrefRecords(Prefs(MemoryPrefStorage())), key = NewOwnerKey.key(restored.id.uuidString)
        XCTAssertTrue(try records.write(key, NewOwnerKey.peripheralAddress(tiedI.uuidString)))
        let suite = "ConnectionTests-restored-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        if let kept { KeyTie.setTiedPeripheral(defaults: defaults, restored.id.uuidString, kept.0, address: kept.1) }
        let (c, transport, clock) = connection(saved: restored, candidate: candidate)
        c.madeKeys = records
        c.tieDefaults = defaults
        transport.dropOwnerCheck = true
        c.start()
        clock.advance(3_000)
        return (c.phase, (transport.mute?.writes ?? 0) > 0 || !transport.written.isEmpty, records.get(key))
    }

    /// #909 r1: on a profile restored from a backup (its address, no identifier), the address kept beside the tie still
    /// follows it to a new identifier J, while the profile's own address never stands in: with nothing kept (as after
    /// Forget), J advertising it is refused and nothing is sent. The key simply isn't offered then, which is safe.
    func testAKeptAddressFollowsTheTieAndARestoredProfilesAddressLendsNothing() {
        let tiedI = UUID()
        let j = ScooterCandidate(peripheralID: peripheral, hardwareAddress: address)
        let followed = restoredTie(address: address.text, kept: (tiedI, address.text), candidate: j, tiedI: tiedI)
        XCTAssertNotEqual(followed.0, .stopped(TextCatalog.string("ble_failed_new_key_elsewhere")))
        XCTAssertTrue(followed.1, "the kept address: the owner check went out")
        let lent = restoredTie(address: address.text, kept: nil, candidate: j, tiedI: tiedI)
        XCTAssertEqual(lent.0, .stopped(TextCatalog.string("ble_failed_new_key_elsewhere")), "the profile's address alone lends nothing")
        XCTAssertFalse(lent.1)
        XCTAssertEqual(lent.2, NewOwnerKey.peripheralAddress(tiedI.uuidString), "the tie stays")
    }

    /// #909 r1, Opus's trace: Y refused the made key; it was then tied to X, heard with no address, whose reply was lost
    /// (X kept, no address). A Y-era backup restored the profile with Y's address (the identifier dropped). Y in range is
    /// refused before anything is sent, and the tie to X stays.
    func testARestoredOlderAddressNeverReceivesTheKeyTiedToX() {
        let x = UUID()
        let yAddress = HardwareAddress(text: "02:00:00:00:00:51")!
        let result = restoredTie(address: yAddress.text, kept: (x, nil), candidate: ScooterCandidate(peripheralID: UUID(), hardwareAddress: yAddress),
                                 tiedI: x)
        XCTAssertEqual(result.0, .stopped(TextCatalog.string("ble_failed_new_key_elsewhere")))
        XCTAssertFalse(result.1, "nothing offered to Y")
        XCTAssertEqual(result.2, NewOwnerKey.peripheralAddress(x.uuidString), "still tied to X")
    }

    /// #909 r1, Terra's trace: B under I may hold the key (its reply lost; I kept, no address). An older backup of the
    /// profile restored A's address. A in range (refusing, or unowned) gets nothing: no offer, no untying of I.
    func testAnOlderBackupsAddressNeverReceivesTheKeyTiedToI() {
        let tiedI = UUID()
        let aAddress = HardwareAddress(text: "02:00:00:00:00:52")!
        let result = restoredTie(address: aAddress.text, kept: (tiedI, nil), candidate: ScooterCandidate(peripheralID: UUID(), hardwareAddress: aAddress),
                                 tiedI: tiedI)
        XCTAssertEqual(result.0, .stopped(TextCatalog.string("ble_failed_new_key_elsewhere")))
        XCTAssertFalse(result.1, "nothing offered to A")
        XCTAssertEqual(result.2, NewOwnerKey.peripheralAddress(tiedI.uuidString), "I stays tied: A can't untie it")
    }

    func testARefusedMadeKeyIsUntied() {
        let saved = SavedScooter(peripheralID: peripheral, hardwareAddress: address.text, advertisedPid: "25382")
        let records = NewOwnerKey.PrefRecords(Prefs(MemoryPrefStorage())), key = NewOwnerKey.key(saved.id.uuidString)
        XCTAssertTrue(NewOwnerKey.recordNew(records, profileId: saved.id.uuidString))
        let (c, _, clock) = connection(saved: saved, candidate: ScooterCandidate(peripheralID: peripheral, hardwareAddress: address),
                                       key: "88AAAAAAAAAA")
        c.madeKeys = records
        c.start()
        clock.advance(3_000)
        XCTAssertEqual(c.phase, .stopped(L.failure(.ownerRejected(1))))
        XCTAssertEqual(records.get(key), NewOwnerKey.OFFERED)
    }

    func testAnAcceptedMadeKeyFollowsTheSavedScooter() {
        // Accepted once (a serial saved): the profile's own address rules, as for any key; the tie no longer matters.
        let saved = SavedScooter(peripheralID: peripheral, hardwareAddress: address.text, advertisedPid: "25382", serial: testSerial)
        let records = NewOwnerKey.PrefRecords(Prefs(MemoryPrefStorage())), key = NewOwnerKey.key(saved.id.uuidString)
        XCTAssertTrue(try records.write(key, "99:99:99:99:99:99"))
        let (c, _, clock) = connection(saved: saved, candidate: ScooterCandidate(peripheralID: peripheral, hardwareAddress: address))
        c.madeKeys = records
        c.start()
        clock.advance(3_000)
        XCTAssertEqual(c.phase, .ready)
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
        XCTAssertFalse(c.readings.lockLive, "but none of them is current: the lock state is a last-known value")
        XCTAssertFalse(c.readings.batteryLive)
        XCTAssertTrue(c.readings.liveKeys.isEmpty)
        XCTAssertNil(c.readings.charging, "no charging claim without a live link")
        XCTAssertNotNil(c.lastSeen)
        XCTAssertEqual(transport.opens, 2, "a pending connect is issued at once")
        // While the new attempt connects and checks the owner, the last readings stay (dimmed), not blank.
        clock.advance(150)
        XCTAssertNotEqual(c.phase, .ready)
        XCTAssertEqual(c.readings.batteryPercent, 67)
        XCTAssertEqual(c.readings.voltage.number, "52.3")
        XCTAssertFalse(c.readings.voltage.live)
        clock.advance(3_000)
        XCTAssertEqual(c.phase, .ready)
        XCTAssertTrue(c.readings.voltage.live)
    }

    func testAFailedRetryKeepsTheLastReadings() {
        let saved = SavedScooter(peripheralID: peripheral, advertisedPid: "25382", serial: testSerial)
        let (c, transport, clock) = connection(saved: saved, candidate: ScooterCandidate(peripheralID: peripheral))
        c.start()
        clock.advance(3_000)
        transport.dropOwnerCheck = true
        c.transportLost()
        clock.advance(ScooterConnection.ownerCheckDeadlineMs + 2_000)
        XCTAssertNotEqual(c.phase, .ready)
        XCTAssertEqual(c.readings.batteryPercent, 67, "a timed-out owner check doesn't blank the dashboard")
        XCTAssertEqual(c.readings.lock, .locked)
        XCTAssertFalse(c.readings.lockLive)
    }

    func testGt3MaxDriveModeWaitsForTheHomeReportAndItsCurrentHasNoDirection() {
        let saved = SavedScooter(peripheralID: peripheral, advertisedPid: "24182")
        let (c, transport, clock) = connection(saved: saved, candidate: ScooterCandidate(peripheralID: peripheral, advertisedPid: "24182"))
        transport.advertisedPid = "24182"
        transport.serial = "N2418000US0000001"
        transport.configure = { scooter in
            // A GT3 Max answers 0x79 with 254 and reports an unsigned current.
            scooter.replies[.batteryExtra] = [0, 0, 254]
            var battery = scooter.replies[.battery]!
            battery[10] = 0x00
            scooter.replies[.battery] = battery
        }
        c.start()
        clock.advance(3_000)
        XCTAssertEqual(c.phase, .ready)
        XCTAssertNil(c.readings.driveMode, "the settings byte isn't a GT3 Max's drive mode")
        XCTAssertFalse(c.readings.currentSigned)
        XCTAssertEqual(DashboardState(c).directionNote, L.directionUnknown)
        // The home report brings the mode: 2 is Drive on the GT5 Max's table, which the GT3 Max uses.
        var home = [UInt8](repeating: 0, count: 19)
        home[2] = 2
        home[3] = 70
        transport.scooter.push(0x90, home)
        clock.advance(100)
        XCTAssertEqual(c.readings.driveMode, "DRIVE")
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

    func testOwnerCheckWithNoAnswerFailsAndRetries() {
        let saved = SavedScooter(peripheralID: peripheral, advertisedPid: "25382", serial: testSerial)
        let (c, transport, clock) = connection(saved: saved, candidate: ScooterCandidate(peripheralID: peripheral))
        transport.dropOwnerCheck = true
        var events: [(ConnectionEventLog.Reason, ConnectionEventLog.Phase)] = []
        // Every event but the connection attempts (one per open).
        c.onDiagnostic = { reason, _, phase in if reason != .CONNECT_ATTEMPT { events.append((reason, phase)) } }
        c.start()
        clock.advance(1_000)
        XCTAssertEqual(c.phase, .checkingOwner)
        clock.advance(ScooterConnection.ownerCheckDeadlineMs - 1_000)
        XCTAssertEqual(c.phase, .checkingOwner, "not yet: the deadline runs from the write")
        XCTAssertTrue(events.isEmpty)
        clock.advance(1_000)
        XCTAssertEqual(c.phase, .checkingOwner, "the retry is checking again")
        XCTAssertGreaterThanOrEqual(transport.opens, 2, "the attempt failed and reconnected")
        // The report's log records it once, in the owner check, as Android's 18 s connect timer ends a silent scooter
        // (CONNECT_TIMEOUT: BleController :741, linkUp() :204), never as a Bluetooth drop. Both the connection report and
        // Find it nearby count it.
        XCTAssertEqual(events.map(\.0), [.CONNECT_TIMEOUT])
        XCTAssertEqual(events.first?.1, .AUTHENTICATING)
        XCTAssertTrue(ConnectionReport.failure(.CONNECT_TIMEOUT), "a failed attempt for the connection report")
        XCTAssertTrue(FindNearby.counts(.CONNECT_TIMEOUT, neverConnected: false), "and for Find it nearby, link up or not")
        // Once the scooter answers again, the session opens.
        transport.dropOwnerCheck = false
        clock.advance(ScooterConnection.ownerCheckDeadlineMs + 1_000)
        XCTAssertEqual(c.phase, .ready)
    }

    func testSimulationRecoversAfterASilence() {
        let clock = ManualScheduler()
        let transport = SimulatedTransport(scheduler: clock)
        let c = ScooterConnection(scooterID: nil, title: L.simulatedScooter, transport: transport,
                                  scheduler: clock, saved: { nil }, keyFor: { OwnerIdentity(hex: SimulationScene.ownerKey) })
        c.start()
        clock.advance(3_000)
        XCTAssertEqual(c.phase, .ready)
        let first = transport.scene
        first.scooter.silent = true
        clock.advance(20_000)
        XCTAssertTrue(transport.scene !== first, "a fresh scene, not the one the failure closed")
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
        let state = DashboardState(c, units: "km", temperature: "c")
        XCTAssertEqual(state.status, L.simulated)
        XCTAssertEqual(state.lockText, L.locked)
        // Charging: the card's slot says so (OverviewCard); the range figure is still read in the units.
        XCTAssertEqual(state.rangeLine, L.charging)
        XCTAssertEqual(state.r.rangeLeftText, "about 31 km left")
        // Android's defaults, miles and Celsius: the same readings, shown in miles.
        let miles = DashboardState(c, units: "mi", temperature: "c")
        XCTAssertEqual(miles.r.rangeLeftText, "about 19 mi left")
        XCTAssertEqual(miles.r.odometer.number, "439.37")
        XCTAssertEqual(miles.r.odometer.unit, "mi")
        XCTAssertEqual(DashboardState(c, units: "dual", temperature: "f").r.rangeLeftText, "about 19 mi / 31 km left")
        // Both units: the tiles get the imperial reading with its small unit and the metric one as a second line.
        let both = DashboardState(c, units: "dual", temperature: "f")
        XCTAssertEqual(both.r.speed.unit, "mph")
        XCTAssertEqual(both.r.speed.secondary?.hasSuffix(" km/h"), true)
        XCTAssertEqual(ValueText(both.r.odometer).joined, "439.37 mi / 707.10 km")
        XCTAssertEqual(ValueText(both.r.odometer).secondary, ShownValue(number: "707.10", unit: "km"))
        // km: the unit is drawn small again, km/h included.
        XCTAssertEqual(DashboardState(c, units: "km", temperature: "c").r.speed.unit, "km/h")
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
        // Forget never drops the only copy of a key unconfirmed.
        XCTAssertFalse(model.forget(s.id))
        XCTAssertEqual(model.saved.count, 1)
        XCTAssertEqual(model.keysToSaveBeforeForgetting(s.id).map(\.key), ["860012345678", "ABCDEF012345"], "every key Forget would delete: saved and pending")
        XCTAssertFalse(model.forgetAfterBackup(s.id), "no backup holds the pending key")
        XCTAssertTrue(model.forgetAfterBackup(s.id, pendingKeySaved: true))
        XCTAssertTrue(model.saved.isEmpty)
        XCTAssertTrue(secrets.accounts.isEmpty)
    }

    /// #851 round 1: About › Connection activity outlives a fresh connect. The events are one list for the app's life
    /// (BleController.events); the results are kept for the same scooter (Find it nearby, setup, a restore all make a new
    /// connection) and cleared for another scooter or by simulation starting or stopping (loadResults, setSimulation).
    func testConnectionActivityOutlivesAFreshConnect() throws {
        let clock = ManualScheduler()
        let model = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), makeScheduler: { clock })
        let a = SavedScooter(hardwareAddress: "11:22:33:44:55:66"), b = SavedScooter(hardwareAddress: "11:22:33:44:55:77")
        model.store.put(a)
        model.store.put(b)
        model.makeTransport = { _, scheduler in FakeTransport(scheduler: scheduler as! ManualScheduler, candidate: nil) }
        let first = model.makeConnection(a.id, addPick: nil)
        model.use(first)
        first.noteEvent("first connection's line")
        first.panel.recordResult("cruise_control", CommandEvidence.confirmed)
        // A fresh connection to the same scooter (Find it nearby, a key flow, a restore): both stay.
        let again = model.makeConnection(a.id, addPick: nil, findAt: UUID())
        model.use(again)
        XCTAssertFalse(again === first)
        XCTAssertEqual(again.panel.commandResults.map(\.key), ["cruise_control"])
        XCTAssertTrue(again.events.lines.contains { $0.hasSuffix("  first connection's line") })
        XCTAssertEqual(model.activity.results.map(\.token), [CommandEvidence.confirmed], "what About shows")
        // Another scooter: its results start clean, the events stay.
        let other = model.makeConnection(b.id, addPick: nil)
        model.use(other)
        XCTAssertTrue(model.activity.results.isEmpty)
        XCTAssertTrue(model.activity.events.lines.contains { $0.hasSuffix("  first connection's line") })
        other.panel.recordResult("lock", CommandEvidence.confirmed)
        // Simulation starting, then stopping, clears the results (setSimulation); the events still stay.
        let sim = model.startSimulation()
        XCTAssertTrue(model.activity.results.isEmpty, "simulation starts with no results")
        sim.panel.recordResult("lock", CommandEvidence.confirmed)
        XCTAssertEqual(model.activity.results.count, 1)
        model.dropConnection()
        XCTAssertTrue(model.activity.results.isEmpty, "the simulation's results go with it")
        XCTAssertTrue(model.activity.events.lines.contains { $0.hasSuffix("  first connection's line") })
        XCTAssertNil(model.connection)
        // #862 round 1: the simulation's lines are bracketed by Android's notices (setSimulation), in English, once each.
        // Each line is "HH:mm:ss  text" (DiagnosticsEventLog): the text after the time and its two spaces.
        let lines = model.activity.events.lines.map { String($0.dropFirst("HH:mm:ss  ".count)) }
        XCTAssertEqual(lines.filter { $0 == "Simulation on" }.count, 1, "\(lines)")
        XCTAssertEqual(lines.last, "Simulation off")
        // #864 round 1: "Simulation on" comes before the simulation's own "Connecting".
        let on = try XCTUnwrap(lines.lastIndex(of: "Simulation on"))
        XCTAssertTrue(lines[(on + 1)...].contains("Connecting"), "\(lines)")
        model.dropConnection()
        XCTAssertEqual(model.activity.events.lines.filter { $0.hasSuffix("  Simulation off") }.count, 1, "no second off")
    }

    func testForgetWithoutAKeyNeedsNoConfirmation() {
        let model = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), makeScheduler: { ManualScheduler() })
        let s = SavedScooter(hardwareAddress: "11:22:33:44:55:66")
        model.store.put(s)
        XCTAssertTrue(model.keysToSaveBeforeForgetting(s.id).isEmpty)
        XCTAssertTrue(model.forget(s.id))
        XCTAssertTrue(model.saved.isEmpty)
    }

    /// #869 r1: Forget clears the identifier and address this phone kept beside the scooter's key tie (KeyTie), and
    /// only that scooter's.
    func testForgetClearsWhatWasKeptBesideTheKeyTie() {
        let suite = "ConnectionTests-tie-\(UUID().uuidString)"
        let settings = UserDefaults(suiteName: suite)!
        defer { settings.removePersistentDomain(forName: suite) }
        let model = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: settings,
                             makeScheduler: { ManualScheduler() })
        let s = SavedScooter(hardwareAddress: "02:00:00:00:00:11"), other = SavedScooter(hardwareAddress: "02:00:00:00:00:12")
        model.store.put(s)
        model.store.put(other)
        KeyTie.setTiedPeripheral(defaults: settings, s.id.uuidString, UUID(), address: "02:00:00:00:00:11")
        KeyTie.setTiedPeripheral(defaults: settings, other.id.uuidString, UUID(), address: "02:00:00:00:00:12")
        XCTAssertTrue(model.forget(s.id))
        XCTAssertNil(KeyTie.tiedPeripheral(defaults: settings, s.id.uuidString))
        XCTAssertNil(KeyTie.tiedAddress(defaults: settings, s.id.uuidString))
        XCTAssertNotNil(KeyTie.tiedPeripheral(defaults: settings, other.id.uuidString))
        XCTAssertEqual(KeyTie.tiedAddress(defaults: settings, other.id.uuidString), "02:00:00:00:00:12")
    }

    /// Re-adding a saved scooter: the new key waits until the owner check, and a refused one leaves the old key.
    private func readd(newKey: String, scooterKey: String) throws -> (AppModel, SavedScooter, ScooterConnection, ManualScheduler) {
        let secrets = InMemorySecretBackend()
        let clock = ManualScheduler()
        let model = AppModel(storage: InMemoryScooterListStorage(), secrets: secrets, makeScheduler: { clock })
        let peripheral = UUID()
        let sighting = ScanSighting(id: peripheral, name: "NAVEE", rssi: -50, advertisedPid: "25382",
                                    address: HardwareAddress(text: "11:22:33:44:55:66"))
        let s = try model.add(sighting, keyText: testKey, name: "")
        SetupAcceptance.record(s.id, settings: model.settings) // a saved scooter whose key worked before
        model.makeTransport = { _, scheduler in
            let t = FakeTransport(scheduler: scheduler as! ManualScheduler,
                                  candidate: ScooterCandidate(peripheralID: peripheral, hardwareAddress: sighting.address))
            t.scooterKey = scooterKey
            return t
        }
        _ = try model.add(sighting, keyText: newKey, name: "")
        XCTAssertEqual(model.keys.keyText(for: s.id), testKey, "nothing replaced before the owner check")
        let c = try XCTUnwrap(model.connect(s.id, addPick: peripheral, fresh: true))
        clock.advance(3_000)
        return (model, s, c, clock)
    }

    func testReAddWithAWrongKeyKeepsTheOldOne() throws {
        let (model, s, c, _) = try readd(newKey: "AAAAAAAAAAAA", scooterKey: testKey)
        XCTAssertEqual(c.phase, .stopped(L.keptPreviousKey))
        XCTAssertEqual(model.keys.keyText(for: s.id), testKey, "the key that worked is still saved")
        XCTAssertFalse(model.keys.hasPending(for: s.id))
        // Trying again uses the kept key and connects.
        model.connect(s.id)
    }

    func testForgetShowsThePendingKeyItWouldDeleteToo() throws {
        let model = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), makeScheduler: { ManualScheduler() })
        let sighting = ScanSighting(id: UUID(), name: "NAVEE", rssi: -50, advertisedPid: "25382",
                                    address: HardwareAddress(text: "11:22:33:44:55:66"))
        let s = try model.add(sighting, keyText: testKey, name: "")
        _ = try model.add(sighting, keyText: "ABCDEF012345", name: "") // pending, the owner left before the check
        let shown = model.keysToSaveBeforeForgetting(s.id)
        XCTAssertEqual(shown.map(\.key), [testKey, "ABCDEF012345"], "both keys it would delete are shown")
        XCTAssertEqual(shown.map(\.pending), [false, true])
        XCTAssertFalse(model.forget(s.id))
        XCTAssertTrue(model.keys.hasPending(for: s.id))
        XCTAssertFalse(model.forgetAfterBackup(s.id), "a backup of the saved key doesn't cover the pending one (#724 review 1)")
        XCTAssertTrue(model.keys.hasPending(for: s.id))
        XCTAssertTrue(model.forgetAfterBackup(s.id, pendingKeySaved: true))
        XCTAssertFalse(model.keys.hasPending(for: s.id))
        // A pending key alone (no owner key saved): no backup holds it either, so Forget's sheet shows it to copy and
        // waits for the owner's word that it's saved.
        let t = SavedScooter(hardwareAddress: "22:22:33:44:55:66")
        model.store.put(t)
        try model.keys.savePending("ABCDEF012345", for: t.id)
        XCTAssertEqual(model.keysToSaveBeforeForgetting(t.id).map(\.key), ["ABCDEF012345"])
        XCTAssertFalse(model.forget(t.id))
        XCTAssertTrue(model.forget(t.id, pendingKeySaved: true))
    }

    func testAPendingKeySurvivesStopsThatArentARefusal() throws {
        // The new key is right, but the scooter in range turns out to be another one (its serial differs).
        let secrets = InMemorySecretBackend()
        let clock = ManualScheduler()
        let model = AppModel(storage: InMemoryScooterListStorage(), secrets: secrets, makeScheduler: { clock })
        let peripheral = UUID()
        let sighting = ScanSighting(id: peripheral, name: "NAVEE", rssi: -50, advertisedPid: "25382",
                                    address: HardwareAddress(text: "11:22:33:44:55:66"))
        let s = try model.add(sighting, keyText: testKey, name: "")
        model.store.record(s.id, serial: "N2538000US0000009")
        model.makeTransport = { _, scheduler in
            let t = FakeTransport(scheduler: scheduler as! ManualScheduler,
                                  candidate: ScooterCandidate(peripheralID: peripheral, hardwareAddress: sighting.address))
            t.scooterKey = "ABCDEF012345"
            return t
        }
        _ = try model.add(sighting, keyText: "ABCDEF012345", name: "")
        let c = try XCTUnwrap(model.connect(s.id, addPick: peripheral, fresh: true))
        clock.advance(3_000)
        XCTAssertEqual(c.phase, .stopped(L.failure(.notExpectedScooter)), "the real failure, not 'refused'")
        XCTAssertTrue(model.keys.hasPending(for: s.id), "kept for the next attempt")
        XCTAssertEqual(model.keys.keyText(for: s.id), testKey)
    }

    func testReAddWithTheRightNewKeyReplacesTheOldOne() throws {
        let (model, s, c, _) = try readd(newKey: "ABCDEF012345", scooterKey: "ABCDEF012345")
        XCTAssertEqual(c.phase, .ready)
        XCTAssertEqual(model.keys.keyText(for: s.id), "ABCDEF012345")
        XCTAssertFalse(model.keys.hasPending(for: s.id))
    }

    /// A saved scooter with a key waiting for its owner check (the link dropped before the check finished; a reset
    /// scooter may already hold that key). Adding it again never drops or replaces the waiting key unseen.
    private func waitingKey() throws -> (AppModel, SavedScooter, ScanSighting) {
        let model = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), makeScheduler: { ManualScheduler() })
        let sighting = ScanSighting(id: UUID(), name: "NAVEE", rssi: -50, advertisedPid: "25382",
                                    address: HardwareAddress(text: "11:22:33:44:55:66"))
        let s = try model.add(sighting, keyText: testKey, name: "")
        _ = try model.add(sighting, keyText: "ABCDEF012345", name: "")
        XCTAssertEqual(model.keys.pendingKeyText(for: s.id), "ABCDEF012345")
        return (model, s, sighting)
    }

    func testReAddWithAnotherKeyShowsTheWaitingKeyFirst() throws {
        let (model, s, sighting) = try waitingKey()
        XCTAssertEqual(model.pendingKeyAtRisk(sighting, keyText: "111111111111"), "ABCDEF012345", "shown before it's replaced")
        XCTAssertThrowsError(try model.add(sighting, keyText: "111111111111", name: "")) {
            XCTAssertEqual($0 as? AppModel.AddError, .pendingKeyNotSaved)
        }
        XCTAssertEqual(model.keys.pendingKeyText(for: s.id), "ABCDEF012345", "unconfirmed: the waiting key stays")
        XCTAssertEqual(model.keys.keyText(for: s.id), testKey)
        _ = try model.add(sighting, keyText: "111111111111", name: "", pendingKeySaved: true)
        XCTAssertEqual(model.keys.pendingKeyText(for: s.id), "111111111111", "confirmed: replaced")
        XCTAssertEqual(model.keys.keyText(for: s.id), testKey)
    }

    func testReAddWithTheSavedKeyShowsTheWaitingKeyBeforeDroppingIt() throws {
        let (model, s, sighting) = try waitingKey()
        XCTAssertEqual(model.pendingKeyAtRisk(sighting, keyText: testKey), "ABCDEF012345")
        XCTAssertThrowsError(try model.add(sighting, keyText: testKey, name: ""))
        XCTAssertEqual(model.keys.pendingKeyText(for: s.id), "ABCDEF012345", "unconfirmed: not dropped")
        _ = try model.add(sighting, keyText: testKey, name: "", pendingKeySaved: true)
        XCTAssertFalse(model.keys.hasPending(for: s.id), "confirmed: dropped")
        XCTAssertEqual(model.keys.keyText(for: s.id), testKey)
    }

    func testAddAfterAnInterruptedForgetWithOnlyAPendingKey() throws {
        let (model, s, sighting) = try waitingKey()
        try model.keys.remove(for: s.id) // the store as an interrupted Forget of an older build could leave it:
        try model.keys.savePending("ABCDEF012345", for: s.id) // a pending key and no saved one
        XCTAssertFalse(model.keys.hasKey(for: s.id))
        // Another key: the pending one is shown first, then the typed key becomes the saved key.
        XCTAssertEqual(model.pendingKeyAtRisk(sighting, keyText: "111111111111"), "ABCDEF012345")
        XCTAssertThrowsError(try model.add(sighting, keyText: "111111111111", name: ""))
        _ = try model.add(sighting, keyText: "111111111111", name: "", pendingKeySaved: true)
        XCTAssertEqual(model.keys.keyText(for: s.id), "111111111111")
        XCTAssertFalse(model.keys.hasPending(for: s.id))
        // The same key as the pending one: it becomes the saved key with nothing to confirm.
        try model.keys.remove(for: s.id)
        try model.keys.savePending("ABCDEF012345", for: s.id)
        XCTAssertNil(model.pendingKeyAtRisk(sighting, keyText: "abcdef012345"))
        _ = try model.add(sighting, keyText: "abcdef012345", name: "")
        XCTAssertEqual(model.keys.keyText(for: s.id), "ABCDEF012345")
        XCTAssertFalse(model.keys.hasPending(for: s.id))
    }

    func testReAddWithTheWaitingKeyKeepsIt() throws {
        let (model, s, sighting) = try waitingKey()
        XCTAssertNil(model.pendingKeyAtRisk(sighting, keyText: "abcdef 012345"), "the same key typed again: nothing at risk")
        _ = try model.add(sighting, keyText: "abcdef 012345", name: "")
        XCTAssertEqual(model.keys.pendingKeyText(for: s.id), "ABCDEF012345")
        XCTAssertEqual(model.keys.keyText(for: s.id), testKey)
        // Nothing at risk without a waiting key, or for a scooter that isn't saved.
        let other = ScanSighting(id: UUID(), name: "NAVEE", rssi: -50, advertisedPid: "25382",
                                 address: HardwareAddress(text: "22:22:33:44:55:66"))
        XCTAssertNil(model.pendingKeyAtRisk(other, keyText: "111111111111"))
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

final class DashboardWordsTests: XCTestCase {
    func testLastSeenHasADateWhenItIsntToday() {
        let zone = TimeZone(identifier: "America/Boise")!
        let us = Locale(identifier: "en_US")
        let now = Date(timeIntervalSince1970: 1_796_198_400) // 2026-12-02 01:00 in Boise
        let earlier = now.addingTimeInterval(-60)
        let yesterday = now.addingTimeInterval(-86_400)
        func clean(_ s: String) -> String { s.replacingOccurrences(of: "\u{202F}", with: " ") }
        // Android's DisplayTime.recent, in the 12- or 24-hour clock Settings gives.
        XCTAssertEqual(clean(DashboardState.lastSeenText(earlier, now: now, zone: zone, use24Hour: false, locale: us)), "12:59 AM")
        XCTAssertEqual(DashboardState.lastSeenText(earlier, now: now, zone: zone, use24Hour: true, locale: us), "00:59")
        XCTAssertEqual(DashboardState.lastSeenText(yesterday, now: now, zone: zone, use24Hour: true, locale: us), "01 DEC · 01:00")
    }

    func testStaleValuesReadAsLastKnown() {
        XCTAssertNil(ValueText(text: "52.0", live: true).accessibilityValue)
        XCTAssertEqual(ValueText(text: "52.0", live: false).accessibilityValue, L.lastKnown)
        XCTAssertEqual(ValueText(ReadingValue(number: "1.0", unit: "A", raw: 1, live: false)).accessibilityValue, L.lastKnown)
    }

    func testNoValueIsNeverLastKnown() {
        // The dash (a GT3 Max's drive mode before its home report, no charging state yet) has nothing last known.
        XCTAssertNil(ValueText(text: L.noReading, live: false).accessibilityValue)
        XCTAssertNil(ValueText(ReadingValue(number: nil, unit: "A", raw: nil, live: false)).accessibilityValue)
        XCTAssertEqual(L.staleAccessibility(live: false, hasValue: false), "")
        XCTAssertEqual(L.staleAccessibility(live: true, hasValue: true), "")
        XCTAssertEqual(L.staleAccessibility(live: false, hasValue: true), L.lastKnown)
    }

    func testStaleTextContrastOnTheCard() {
        // WCAG: the range line is 20 pt regular (large text), so at least 3:1 against the card in both themes, and
        // still fainter than the muted colour so it reads as no longer current.
        let light: (stale: UInt32, card: UInt32, muted: UInt32) = (VoltPalette.staleHex.light, VoltPalette.surfaceHex.light, 0x62645E)
        let dark: (stale: UInt32, card: UInt32, muted: UInt32) = (VoltPalette.staleHex.dark, VoltPalette.surfaceHex.dark, 0x9A9C95)
        for (stale, card, muted) in [light, dark] {
            let ratio: Double = contrastRatio(stale, card)
            XCTAssertGreaterThanOrEqual(ratio, 3.0, String(format: "%06X on %06X: %.2f:1", stale, card, ratio))
            XCTAssertLessThan(ratio, contrastRatio(muted, card))
        }
        XCTAssertEqual(contrastRatio(0x000000, 0xFFFFFF), 21, accuracy: 0.001)
        // Below the default Dynamic Type size the line is no longer large text: 4.5:1, still fainter than muted.
        for (stale, card, muted) in [(VoltPalette.staleSmallHex.light, VoltPalette.surfaceHex.light, UInt32(0x62645E)),
                                     (VoltPalette.staleSmallHex.dark, VoltPalette.surfaceHex.dark, UInt32(0x9A9C95))] {
            let ratio: Double = contrastRatio(stale, card)
            XCTAssertGreaterThanOrEqual(ratio, 4.5, String(format: "%06X on %06X: %.2f:1", stale, card, ratio))
            XCTAssertLessThan(ratio, contrastRatio(muted, card))
        }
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
        // Pasting characters that aren't ASCII hex never traps (ß upper-cases to two letters).
        e.keyText = "ßßßß 1234 5678"
        XCTAssertEqual(String(e.digits), "????12345678")
        XCTAssertTrue(e.showsInvalid)
        e.keyText = "ﬀ86001234567８"
        XCTAssertFalse(e.canSave)
        _ = e.digits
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

    /// Every account under the service, sorted (Back up's owner keys no readable record names, #1004 r1 F05); none for
    /// an empty service; another service's items aren't listed.
    func testListsItsAccounts() throws {
        let backend = KeychainSecretBackend(service: "com.jjricks.volt.tests.\(UUID().uuidString)")
        let other = KeychainSecretBackend(service: "com.jjricks.volt.tests.\(UUID().uuidString)")
        XCTAssertEqual(try backend.allAccounts(), [])
        let a = UUID().uuidString, b = UUID().uuidString
        try backend.write(Data("860012345678".utf8), account: a)
        try backend.write(Data("ABCDEF012345".utf8), account: b)
        try other.write(Data("0123456789AB".utf8), account: UUID().uuidString)
        XCTAssertEqual(try backend.allAccounts(), [a, b].sorted())
        for (store, account) in [(backend, a), (backend, b)] { try store.delete(account: account) }
        for account in try other.allAccounts() { try other.delete(account: account) }
        XCTAssertEqual(try backend.allAccounts(), [])
    }
}

/// Made-key records that report each write before it lands (#881 r1: the order of the record and KeyTie's stores).
private final class TieWriteSpy: NewOwnerKey.Records {
    private let inner = NewOwnerKey.PrefRecords(Prefs(MemoryPrefStorage()))
    var onWrite: ((String, String?) -> Void)?
    func get(_ key: String) -> String? { inner.get(key) }
    func write(_ key: String, _ value: String?) throws -> Bool { onWrite?(key, value); return try inner.write(key, value) }
}
