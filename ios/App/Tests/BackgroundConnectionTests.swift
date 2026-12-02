// Android's rule for keeping the connection out of sight (ScooterService.applyVisibility, backgroundStop and
// applyWorkPolicy, BleController.suspend), against a simulated scooter on a ManualScheduler: leaving with no reason
// and Background connection off ends the link after ten seconds; the setting or a reason keeps it; coming back
// reconnects with auto_connect on and not with it off. Then what Home keeps: the last readings through Cancel,
// Disconnect and the pause, the waiting connection when Connect is tapped with Bluetooth off, and a stop's note
// through the automatic reconnect until it is dismissed.

import XCTest
import VoltKit
@testable import Volt

/// ProtocolTest's identity (tests/ProtocolTest.java); no other key material appears in these tests.
private let testKey = "860012345678"

/// A saved scooter's Bluetooth stand-in: a SimulatedScooter answers each open, unless Bluetooth is off.
private final class SimScooterTransport: ConnectionTransport {
    weak var events: TransportEvents?
    let scheduler: ManualScheduler
    var candidate: ScooterCandidate?
    var advertisedPid: String? = "25382"
    var bluetoothOff = false
    private(set) var scooter: SimulatedScooter?
    private(set) var opens = 0
    private(set) var shutdowns = 0

    init(scheduler: ManualScheduler, candidate: ScooterCandidate?) {
        self.scheduler = scheduler
        self.candidate = candidate
    }

    var link: ScooterLink { scooter! }
    var isSimulated: Bool { false }

    func open() {
        opens += 1
        if bluetoothOff { events?.transportUnavailable(.off); return }
        scooter = SimulatedScooter(owner: testKey, style: .aes, serial: "N2538000US0000001", scheduler: scheduler)
        events?.transportConnecting()
        scheduler.after(100) { [weak self] in self?.events?.transportReady() }
    }

    func attach(_ session: Session) { scooter?.session = session }
    func shutdown() { shutdowns += 1; scooter?.close() }
}

final class BackgroundConnectionTests: XCTestCase {
    private var suite: String!
    private var settings: UserDefaults!
    private var clock: ManualScheduler!
    private var transport: SimScooterTransport!
    private var model: AppModel!
    private var scooter: SavedScooter!
    private var storage: InMemoryScooterListStorage!
    private var secrets: InMemorySecretBackend!

    override func setUp() {
        suite = "volt-background-tests-\(UUID().uuidString)"
        settings = UserDefaults(suiteName: suite)!
        clock = ManualScheduler()
        storage = InMemoryScooterListStorage()
        secrets = InMemorySecretBackend()
        model = makeModel()
        scooter = SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:01", advertisedPid: "25382")
        model.store.put(scooter)
        try? model.keys.save(testKey, for: scooter.id)
    }

    /// A model over this test's saved list, Keychain and settings (a relaunch reads the same ones).
    private func makeModel() -> AppModel {
        let m = AppModel(storage: storage, secrets: secrets, settings: settings,
                         makeScheduler: { [unowned self] in self.clock }, policyClock: clock)
        m.makeTransport = { [unowned self] _, _ in
            let t = SimScooterTransport(scheduler: self.clock, candidate: ScooterCandidate(peripheralID: self.scooter.peripheralID!))
            self.transport = t
            return t
        }
        return m
    }

    override func tearDown() { settings.removePersistentDomain(forName: suite) }

    /// Opens Volt (the scene becomes active) and lets the scooter answer.
    private func openAndConnect() throws -> ScooterConnection {
        model.appVisible(true)
        clock.advance(3_000)
        let c = try XCTUnwrap(model.connection)
        XCTAssertEqual(c.phase, .ready)
        XCTAssertEqual(c.readings.batteryPercent, 67)
        return c
    }

    func testTheSettingIsOffByDefaultUnderAndroidsName() {
        XCTAssertEqual(AppModel.backgroundConnectionKey, "background_connection")
        XCTAssertNil(settings.object(forKey: "background_connection"))
        XCTAssertFalse(model.backgroundConnection, "Android: settings.getBoolean(BACKGROUND_CONNECTION, false)")
        model.backgroundConnection = true
        XCTAssertEqual(settings.object(forKey: "background_connection") as? Bool, true)
    }

    func testLeavingWithNoReasonEndsTheLinkAfterTenSeconds() throws {
        let c = try openAndConnect()
        model.appVisible(false)
        clock.advance(9_999)
        XCTAssertEqual(c.phase, .ready, "Android waits ten seconds (backgroundDeadlineMs)")
        clock.advance(1)
        XCTAssertEqual(c.phase, .closed, "BleController.suspend: the link ends")
        XCTAssertTrue(c.pausedInBackground)
        XCTAssertEqual(transport.shutdowns, 1)
        XCTAssertTrue(model.connection === c, "Home keeps the connection and its last readings")
        XCTAssertEqual(c.readings.batteryPercent, 67)
        XCTAssertFalse(c.readings.voltage.live, "dimmed as last known")
        let state = DashboardState(c)
        XCTAssertEqual(state.status, L.pausedInBackground)
        XCTAssertTrue(state.statusLine.hasPrefix("Paused in background · last seen "), state.statusLine)
        XCTAssertTrue(state.canConnect)
        // Nothing reconnects out of sight.
        clock.advance(60_000)
        XCTAssertEqual(c.phase, .closed)
        XCTAssertEqual(transport.opens, 1)
    }

    func testComingBackWithinTheTenSecondsKeepsTheSameLink() throws {
        let c = try openAndConnect()
        model.appVisible(false)
        clock.advance(9_000)
        model.appVisible(true)
        clock.advance(30_000)
        XCTAssertEqual(c.phase, .ready)
        XCTAssertEqual(transport.opens, 1)
        XCTAssertEqual(transport.shutdowns, 0)
    }

    func testLeavingWithTheSettingOnKeepsTheLink() throws {
        model.backgroundConnection = true
        let c = try openAndConnect()
        model.appVisible(false)
        clock.advance(120_000)
        XCTAssertEqual(c.phase, .ready)
        XCTAssertEqual(transport.shutdowns, 0)
    }

    func testTurningTheSettingOnWhileAStopIsPendingCancelsIt() throws {
        let c = try openAndConnect()
        model.appVisible(false)
        clock.advance(5_000)
        model.backgroundConnection = true
        clock.advance(60_000)
        XCTAssertEqual(c.phase, .ready)
    }

    func testLeavingWithAReasonKeepsTheLink() throws {
        for reasons in [WorkReasons(recording: true), WorkReasons(chargeRecording: true), WorkReasons(holding: true),
                        WorkReasons(chargeAlertHold: true), WorkReasons(chargeLiveHold: true), WorkReasons(phoneSaving: true)] {
            setUp()
            model.workReasonsSource = { reasons }
            let c = try openAndConnect()
            model.appVisible(false)
            clock.advance(120_000)
            XCTAssertEqual(c.phase, .ready, "\(reasons)")
            tearDown()
        }
    }

    func testAReasonEndingOutOfSightEndsTheLinkAtOnce() throws {
        var reasons = WorkReasons(recording: true)
        model.workReasonsSource = { reasons }
        let c = try openAndConnect()
        model.appVisible(false)
        clock.advance(60_000)
        XCTAssertEqual(c.phase, .ready)
        reasons = .none
        model.applyWorkPolicy()
        XCTAssertEqual(c.phase, .closed, "applyWorkPolicy: !workAllowed() → stopIdleWork()")
    }

    func testComingBackReconnectsWithAutoConnectOn() throws {
        let c = try openAndConnect()
        model.appVisible(false)
        clock.advance(10_000)
        XCTAssertEqual(c.phase, .closed)
        model.appVisible(true)
        XCTAssertEqual(c.phase, .connecting, "a fresh attempt, as connectLast's")
        XCTAssertFalse(c.pausedInBackground)
        XCTAssertEqual(c.readings.batteryPercent, 67, "the last readings stay until the new session opens")
        clock.advance(3_000)
        XCTAssertEqual(c.phase, .ready)
        XCTAssertTrue(model.connection === c)
        XCTAssertEqual(transport.opens, 2)
    }

    func testComingBackDoesntReconnectWithAutoConnectOff() throws {
        let c = try openAndConnect()
        model.autoConnect = false
        model.appVisible(false)
        clock.advance(10_000)
        model.appVisible(true)
        clock.advance(3_000)
        XCTAssertEqual(c.phase, .closed)
        XCTAssertEqual(transport.opens, 1)
        XCTAssertEqual(DashboardState(c).status, L.pausedInBackground)
    }

    func testIOSEndingTheBackgroundTimeEarlyEndsTheLinkThen() throws {
        var expire: (() -> Void)?
        var released = 0
        model.holdBackgroundTime = { expired in expire = expired; return { released += 1 } }
        let c = try openAndConnect()
        model.appVisible(false)
        clock.advance(4_000)
        XCTAssertEqual(c.phase, .ready)
        expire?()
        XCTAssertEqual(c.phase, .closed, "not late: iOS is about to suspend Volt")
        XCTAssertEqual(released, 1)
        clock.advance(10_000)
        XCTAssertEqual(c.phase, .closed)
    }

    func testComingBackReleasesTheBackgroundTime() throws {
        var released = 0
        model.holdBackgroundTime = { _ in { released += 1 } }
        _ = try openAndConnect()
        model.appVisible(false)
        model.appVisible(true)
        XCTAssertEqual(released, 1)
    }

    func testTheSimulationIsLeftAlone() {
        model.appVisible(true)
        let sim = model.startSimulation()
        clock.advance(3_000)
        model.appVisible(false)
        clock.advance(20_000)
        XCTAssertNotEqual(sim.phase, .closed, "Android's suspend leaves the simulation")
    }

    // MARK: what Home keeps

    func testDisconnectKeepsTheLastReadingsAndConnectReusesThem() throws {
        let c = try openAndConnect()
        model.disconnect()
        XCTAssertTrue(model.connection === c)
        XCTAssertEqual(c.phase, .closed)
        XCTAssertFalse(c.pausedInBackground)
        let state = DashboardState(c)
        XCTAssertEqual(state.r.lock, .locked, "the last lock state stays")
        XCTAssertEqual(state.r.batteryPercent, 67)
        XCTAssertTrue(state.statusLine.hasPrefix("Disconnected · last seen "), state.statusLine)
        XCTAssertTrue(state.canConnect)
        model.connect(scooter.id)
        XCTAssertEqual(c.phase, .connecting)
        clock.advance(3_000)
        XCTAssertEqual(c.phase, .ready)
    }

    func testCancelKeepsTheLastReadings() throws {
        let c = try openAndConnect()
        transport.scooter?.close() // the scooter goes away: Home reconnects
        clock.advance(500)
        model.disconnect() // Cancel
        XCTAssertEqual(c.phase, .closed)
        XCTAssertEqual(c.readings.batteryPercent, 67)
        XCTAssertEqual(c.readings.lock, .locked)
    }

    func testConnectWhileBluetoothIsOffKeepsTheWaitingConnection() throws {
        let c = try openAndConnect()
        transport.bluetoothOff = true
        c.transportUnavailable(.off)
        XCTAssertEqual(c.phase, .waitingForBluetooth(.off))
        let opens = transport.opens
        let state = DashboardState(c)
        XCTAssertTrue(state.canConnect)
        // Home's Connect (DashboardContent.retry): the same connection asks again.
        c.retryWaiting()
        XCTAssertTrue(model.connection === c)
        XCTAssertEqual(transport.opens, opens + 1)
        XCTAssertEqual(c.phase, .waitingForBluetooth(.off))
        XCTAssertEqual(c.readings.batteryPercent, 67, "the last readings stay")
        XCTAssertNotNil(c.lastSeen)
    }

    func testAStopsNoteStaysThroughTheAutomaticReconnectUntilDismissed() throws {
        // Another scooter answers at the saved one's place: no key, and a note.
        model.makeTransport = { [unowned self] _, _ in
            let t = SimScooterTransport(scheduler: self.clock, candidate: ScooterCandidate(peripheralID: UUID()))
            self.transport = t
            return t
        }
        model.appVisible(true)
        clock.advance(3_000)
        let c = try XCTUnwrap(model.connection)
        XCTAssertEqual(c.phase, .stopped(L.notThisScooter))
        // The right scooter comes back, and Volt is reopened: the automatic reconnect connects…
        transport.candidate = ScooterCandidate(peripheralID: scooter.peripheralID!)
        model.appVisible(false)
        model.appVisible(true)
        clock.advance(3_000)
        XCTAssertEqual(c.phase, .ready)
        // …and the note stays until the owner dismisses it.
        XCTAssertEqual(DashboardState(c).heldNote, L.notThisScooter)
        c.dismissNote()
        XCTAssertNil(DashboardState(c).heldNote)
    }

    func testTheNoteIsntShownTwiceWhileTheStopShows() throws {
        model.makeTransport = { [unowned self] _, _ in
            SimScooterTransport(scheduler: self.clock, candidate: ScooterCandidate(peripheralID: UUID()))
        }
        model.appVisible(true)
        clock.advance(3_000)
        let state = DashboardState(try XCTUnwrap(model.connection))
        XCTAssertEqual(state.stoppedReason, L.notThisScooter)
        XCTAssertNil(state.heldNote)
    }

    // MARK: last-known readings across a restart (Android's TelemetryHistory "latest")

    func testTheLastReadingsSurviveARestart() throws {
        let c = try openAndConnect()
        let seen = try XCTUnwrap(c.lastSeen)
        model.disconnect()
        let relaunched = makeModel()
        relaunched.showIdle(scooter.id)
        let idle = try XCTUnwrap(relaunched.connection)
        XCTAssertEqual(idle.phase, .idle, "nothing connects by itself")
        XCTAssertEqual(idle.readings.batteryPercent, 67)
        XCTAssertEqual(idle.readings.voltage.number, "52.3")
        XCTAssertFalse(idle.readings.voltage.live, "last known, never live")
        XCTAssertEqual(idle.readings.lock, .locked)
        XCTAssertEqual(idle.lastSeen.map { Int64(($0.timeIntervalSince1970 * 1000).rounded()) },
                       Int64((seen.timeIntervalSince1970 * 1000).rounded()))
        XCTAssertTrue(DashboardState(idle).statusLine.hasPrefix("Disconnected · last seen "))
        // Connecting replaces them with the new session's own once it opens.
        relaunched.connect(scooter.id)
        clock.advance(3_000)
        XCTAssertEqual(idle.phase, .ready)
        XCTAssertTrue(idle.readings.voltage.live)
    }

    func testTheyAreKeptWhileConnectedEveryFiveSeconds() throws {
        _ = try openAndConnect()
        let store = LastKnownStore(defaults: settings)
        XCTAssertNotNil(store.load(scooter.id), "kept from the first report")
        let first = try XCTUnwrap(store.load(scooter.id)?.capturedWallMs)
        // The next write waits five seconds (persistHistory), then carries the readings that arrived meanwhile.
        clock.advance(5_000)
        let later = try XCTUnwrap(store.load(scooter.id))
        XCTAssertGreaterThanOrEqual(later.capturedWallMs, first)
        XCTAssertTrue(later.entries.contains { $0.key == "battery_percent" })
    }

    func testForgetDropsThem() throws {
        _ = try openAndConnect()
        model.disconnect()
        XCTAssertNotNil(LastKnownStore(defaults: settings).load(scooter.id))
        XCTAssertTrue(model.forget(scooter.id, ownerConfirmedSaved: true))
        XCTAssertNil(LastKnownStore(defaults: settings).load(scooter.id))
    }

    func testTheSimulationKeepsNone() {
        model.autoConnect = false
        model.appVisible(true)
        model.startSimulation()
        clock.advance(3_000)
        model.disconnect()
        XCTAssertTrue(settings.dictionaryRepresentation().keys.filter { $0.hasPrefix("last_known_") }.isEmpty)
    }
}
