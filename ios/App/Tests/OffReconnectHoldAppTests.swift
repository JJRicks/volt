// The off-reconnect hold applied to the iPhone's connection (AppModel+OffHold), against a simulated scooter on a
// ManualScheduler, as OffReconnectHoldTest's timelines drive BleController: a ride that ended with the scooter seen off
// holds reconnects out of sight; in sight nothing changes; Volt opening, the rider's Connect and a push end it. No real
// scooter, no real time.

import XCTest
import VoltKit
@testable import Volt

private let testKey = "860012345678"

private final class HoldTransport: ConnectionTransport {
    weak var events: TransportEvents?
    let scheduler: ManualScheduler
    var candidate: ScooterCandidate?
    var advertisedPid: String? = "25382"
    private(set) var scooter: SimulatedScooter?
    private(set) var opens = 0

    init(scheduler: ManualScheduler, candidate: ScooterCandidate?) { self.scheduler = scheduler; self.candidate = candidate }
    var link: ScooterLink { scooter! }
    var isSimulated: Bool { false }
    func open() {
        opens += 1
        scooter = SimulatedScooter(owner: testKey, style: .aes, serial: "N2538000US0000001", scheduler: scheduler)
        events?.transportConnecting()
        scheduler.after(100) { [weak self] in self?.events?.transportReady() }
    }
    func attach(_ session: Session) { scooter?.session = session }
    func shutdown() { scooter?.close() }
}

final class OffReconnectHoldAppTests: XCTestCase {
    private var suite: String!
    private var settings: UserDefaults!
    private var clock: ManualScheduler!
    private var transport: HoldTransport!
    private var model: AppModel!
    private var scooter: SavedScooter!

    override func setUp() {
        suite = "volt-offhold-tests-\(UUID().uuidString)"
        settings = UserDefaults(suiteName: suite)!
        clock = ManualScheduler()
        model = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: settings,
                         makeScheduler: { [unowned self] in self.clock }, policyClock: clock)
        model.makeTransport = { [unowned self] _, _ in
            let t = HoldTransport(scheduler: self.clock, candidate: ScooterCandidate(peripheralID: self.scooter.peripheralID!))
            self.transport = t
            return t
        }
        scooter = SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:01", advertisedPid: "25382")
        model.store.put(scooter)
        try? model.keys.save(testKey, for: scooter.id)
        // Background connection on: only the hold ends a link out of sight here.
        model.backgroundConnection = true
    }

    override func tearDown() { settings.removePersistentDomain(forName: suite) }

    private func openAndConnect() throws -> ScooterConnection {
        model.appVisible(true)
        let end = Date().addingTimeInterval(30)
        while model.rides.opening_ && Date() < end { model.rides.drain(); RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        clock.advance(3_000)
        let c = try XCTUnwrap(model.connection)
        XCTAssertEqual(c.phase, .ready)
        return c
    }

    private func autoEnd(seenOff: Bool, reason: String = RideStore.quietStopReason(disconnectCode: 8, phoneBluetoothOff: false)) {
        model.rideEndedAutomatically(RideRecorder.StopOutcome(rideId: "r1", reason: reason, summary: nil, discarded: false,
                                                              profile: scooter.id.uuidString, seenOffWhileLinked: seenOff))
    }

    /// G: the ride ends in sight while the link waits to reconnect; leaving sight stops the wait; reopening reconnects.
    func testInSightNothingChangesLeavingSightStopsTheWaitOpeningReconnects() throws {
        let c = try openAndConnect()
        c.powerJudged = true
        transport.events?.transportLost()
        XCTAssertEqual(c.phase, .reconnecting, "In sight the dropped link reopens")
        autoEnd(seenOff: true)
        XCTAssertTrue(model.offHold.held(scooter.id.uuidString))
        XCTAssertEqual(c.phase, .reconnecting, "Recorded in sight, the reconnect untouched")
        XCTAssertFalse(model.reconnectPaused)
        model.appVisible(false)
        XCTAssertEqual(c.phase, .closed, "Leaving sight: the waiting reconnect stops")
        XCTAssertTrue(model.reconnectPaused)
        let opens = transport.opens
        clock.advance(60_000)
        XCTAssertEqual(transport.opens, opens, "Nothing reconnects while held and out of sight")
        model.appVisible(true)
        clock.advance(3_000)
        XCTAssertFalse(model.offHold.held(scooter.id.uuidString), "Volt opened: the hold ends")
        XCTAssertEqual(model.connection?.phase, .ready, "auto_connect reconnects")
    }

    /// The link drops out of sight with the hold active: no reconnect.
    func testADropOutOfSightUnderTheHoldDoesNotReconnect() throws {
        let c = try openAndConnect()
        c.powerJudged = true
        model.appVisible(false)
        autoEnd(seenOff: true)
        XCTAssertEqual(c.phase, .ready, "An authenticated link is never closed by a hold")
        let opens = transport.opens
        transport.events?.transportLost()
        XCTAssertEqual(c.phase, .closed)
        clock.advance(60_000)
        XCTAssertEqual(transport.opens, opens)
        // The rider's Connect ends the hold and connects.
        model.connect(scooter.id)
        XCTAssertFalse(model.offHold.held(scooter.id.uuidString))
        clock.advance(3_000)
        XCTAssertEqual(model.connection?.phase, .ready)
    }

    /// C: a walk-away (not seen off), a scooter never judged, or the rider's stop sets no hold.
    func testNoHoldWithoutTheOffVerdictOrJudgement() throws {
        let c = try openAndConnect()
        model.appVisible(false)
        c.powerJudged = true
        autoEnd(seenOff: false)
        autoEnd(seenOff: true, reason: RideStore.stopAutoNoMotion)
        XCTAssertFalse(model.offHold.held(scooter.id.uuidString))
        c.powerJudged = false
        autoEnd(seenOff: true)
        XCTAssertFalse(model.offHold.held(scooter.id.uuidString), "Never judged: no hold")
        transport.events?.transportLost()
        XCTAssertEqual(c.phase, .reconnecting, "The background reconnect carries on")
    }

    /// A push seen on the link ends the hold (BleController.pushed).
    func testAPushEndsTheHold() throws {
        let c = try openAndConnect()
        model.offHold.hold(scooter.id.uuidString)
        c.onPush?()
        XCTAssertFalse(model.offHold.held(scooter.id.uuidString))
    }

    /// The ride controller hands only automatic ends to the hold.
    func testOnlyAutomaticEndsReachTheHold() {
        XCTAssertNotNil(model.rides.onAutoEnded)
        XCTAssertTrue(AppModel.waitingToReconnect(.reconnecting) && AppModel.waitingToReconnect(.searching))
        XCTAssertTrue(AppModel.attemptOpen(.checkingOwner) && AppModel.attemptOpen(.ready))
        XCTAssertFalse(AppModel.attemptOpen(.closed) || AppModel.waitingToReconnect(.ready))
    }

    // FOLLOWUPS #740 r1 F03 (+F02): a link that passed the owner check (opening its readings) counts as authenticated, so
    // the hold never closes it.
    func testALinkPastTheOwnerCheckCountsAsAuthenticated() {
        XCTAssertTrue(AppModel.passedOwnerCheck(.opening))
        XCTAssertTrue(AppModel.passedOwnerCheck(.ready))
        for phase: ScooterConnection.Phase in [.connecting, .checkingOwner, .reconnecting, .searching, .closed, .idle] {
            XCTAssertFalse(AppModel.passedOwnerCheck(phase), "\(phase)")
        }
        XCTAssertEqual(OffReconnectHold.drop(gattOpen: true, authenticated: AppModel.passedOwnerCheck(.opening), waiting: false), .none)
    }

    // FOLLOWUPS #740 r1 F04: Bluetooth switched off under the hold, out of sight, ends the connection instead of waiting,
    // so Bluetooth coming back doesn't reopen it; in sight it waits as before.
    func testBluetoothOffUnderTheHoldDoesNotWaitToReopen() throws {
        let c = try openAndConnect()
        c.powerJudged = true
        model.appVisible(false)
        autoEnd(seenOff: true)
        XCTAssertEqual(c.phase, .ready)
        transport.events?.transportUnavailable(.off)
        XCTAssertEqual(c.phase, .closed, "held out of sight: no wait for Bluetooth")
        XCTAssertEqual(c.closeCause, .offHold, "#745 review: the wake log names the hold, not the owner")
        model.appVisible(true)
        clock.advance(3_000)
        XCTAssertFalse(model.offHold.held(scooter.id.uuidString), "Volt opened: the hold ends")
        let shown = try XCTUnwrap(model.connection)
        shown.transportUnavailable(.off)
        XCTAssertEqual(shown.phase, .waitingForBluetooth(.off), "in sight, a Bluetooth wait as before")
    }
}
