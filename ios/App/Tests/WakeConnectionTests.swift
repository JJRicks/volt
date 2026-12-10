// The wake case (owner's iPhone, Dec 3 2:11 AM): Volt opened with the scooter switched off shows "Connecting", leaves
// the screen, iOS suspends it, and the scooter is switched on later. Android decides what happens:
// - Background connection off and no work reason: MainActivity.onPause → ScooterService.applyVisibility arms the ten
//   seconds (WorkReasons.skipsTenSecondStop false), backgroundStop → stopIdleWork → BleController.suspend closes the gatt
//   (wanted=false, every callback removed): nothing reconnects out of sight, so the scooter coming on wakes nothing.
//   Opening Volt again connects (applyWorkPolicy(true) → connectLast).
// - The setting on, or a reason (a recording): no stop is armed and BleController keeps reconnecting out of sight
//   (failed → reconnect 1 … 60 s while wanted && workAllowed()). On the iPhone that is CoreBluetooth's pending connect,
//   which never times out and wakes a suspended Volt when the scooter appears.
// The transport here is a pending connect: it completes only while pending and only once the scooter is on, and a
// shutdown is its cancelPeripheralConnection. Suspension is the scripted clock moving with nothing run
// (ManualScheduler.suspend): timers due meanwhile run late, at the next wake.

import SwiftUI
import XCTest
import VoltKit
@testable import Volt

/// ProtocolTest's identity (tests/ProtocolTest.java); no other key material appears in these tests.
private let testKey = "860012345678"
private let testSerial = "N2538000US0000001"

/// CoreBluetooth's connect(peripheral) to the saved scooter, as BluetoothTransport makes it.
private final class PendingConnectTransport: ConnectionTransport {
    weak var events: TransportEvents?
    let scheduler: ManualScheduler
    let candidate: ScooterCandidate?
    var advertisedPid: String? = "25382"
    /// The scooter is switched on (it advertises and accepts a connection).
    private(set) var scooterOn = false
    /// A connect is pending in CoreBluetooth (made and not cancelled, not yet connected).
    private(set) var pending = false
    private(set) var connects = 0
    private(set) var cancels = 0
    private(set) var scooter: SimulatedScooter?

    init(scheduler: ManualScheduler, candidate: ScooterCandidate?) { self.scheduler = scheduler; self.candidate = candidate }

    var link: ScooterLink { scooter! }
    var isSimulated: Bool { false }

    func open() {
        connects += 1
        pending = true
        events?.transportConnecting()
        if scooterOn { completeSoon() }
    }

    /// The owner presses the scooter's power button. True when a pending connect completes, which is what makes iOS
    /// wake (or relaunch) Volt; false when nothing was pending, so iOS has nothing to deliver.
    @discardableResult
    func switchOn() -> Bool {
        scooterOn = true
        guard pending else { return false }
        completeSoon()
        return true
    }

    private func completeSoon() {
        scheduler.after(100) { [weak self] in
            guard let self, self.pending, self.scooterOn else { return }
            self.pending = false
            self.scooter = SimulatedScooter(owner: testKey, style: .aes, serial: testSerial, scheduler: self.scheduler)
            self.events?.transportReady()
        }
    }

    func attach(_ session: Session) { scooter?.session = session }

    func shutdown() {
        if pending { cancels += 1 }
        pending = false
        scooter?.close()
    }
}

final class WakeConnectionTests: XCTestCase {
    private var suite: String!
    private var settings: UserDefaults!
    private var clock: ManualScheduler!
    private var model: AppModel!
    private var scooter: SavedScooter!
    private var transport: PendingConnectTransport!

    override func setUp() {
        suite = "volt-wake-connection-tests-\(UUID().uuidString)"
        settings = UserDefaults(suiteName: suite)!
        clock = ManualScheduler()
        transport = nil
        model = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: settings,
                         makeScheduler: { [unowned self] in self.clock }, policyClock: clock,
                         ridesRoot: FileManager.default.temporaryDirectory.appendingPathComponent("volt-wake-\(UUID().uuidString)"))
        scooter = SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:01", advertisedPid: "25382", serial: testSerial)
        model.store.put(scooter)
        try? model.keys.save(testKey, for: scooter.id)
        model.makeTransport = { [unowned self] _, _ in
            // One scooter, one CoreBluetooth: a later connection object reaches the same peripheral (switched on or not).
            if let t = self.transport { return t }
            let t = PendingConnectTransport(scheduler: self.clock, candidate: ScooterCandidate(peripheralID: self.scooter.peripheralID!))
            self.transport = t
            return t
        }
    }

    override func tearDown() {
        #if DEBUG
        ScooterConnection.debugSessionStarted = nil
        #endif
        settings.removePersistentDomain(forName: suite)
    }

    /// Runs what the app queued on the main queue (a connection change's bookkeeping), and the ride library's queue.
    private func flushMain() {
        var done = false
        DispatchQueue.main.async { done = true }
        let end = Date().addingTimeInterval(30)
        while !done && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        model.rides.drain()
    }

    private func ridesOpened() {
        let end = Date().addingTimeInterval(30)
        while model.rides.opening_ && Date() < end { model.rides.drain(); RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    }

    /// Volt opens with the scooter switched off: auto_connect makes the pending connect, which waits.
    private func openWithTheScooterOff() throws -> ScooterConnection {
        model.appVisible(true)
        ridesOpened()
        flushMain()
        clock.advance(2_000)
        flushMain()
        let c = try XCTUnwrap(model.connection)
        XCTAssertEqual(c.phase, .connecting)
        XCTAssertTrue(transport.pending, "connect(peripheral) is pending")
        return c
    }

    /// iOS suspends Volt and the owner switches the scooter on minutes later. Returns whether iOS had a pending connect
    /// to complete (a wake); then the woken app runs its due work, late timers first.
    private func suspendThenSwitchOn(afterMs: Int64 = 150_000) -> Bool {
        flushMain()
        clock.suspend(afterMs)
        let woke = transport.switchOn()
        flushMain()
        if woke { clock.advance(3_000); flushMain() }
        return woke
    }

    // MARK: Background connection off, no reason (the owner's case): Android doesn't reconnect, and neither does Volt

    func testTheTenSecondStopCancelsThePendingConnectAndTheScooterComingOnWakesNothing() throws {
        let c = try openWithTheScooterOff()
        model.appVisible(false)
        flushMain()
        clock.advance(9_999)
        flushMain()
        XCTAssertTrue(transport.pending, "within ScooterService's ten seconds the attempt goes on")
        clock.advance(1)
        flushMain()
        XCTAssertFalse(transport.pending, "BleController.suspend: the gatt closes, so no pending connect is left")
        XCTAssertEqual(transport.cancels, 1)
        XCTAssertEqual(c.phase, .closed)
        XCTAssertTrue(c.pausedInBackground, "Paused in background")
        XCTAssertEqual(c.closeCause, .backgroundStop)
        XCTAssertFalse(suspendThenSwitchOn(), "nothing pending: iOS has no event for Volt, as Android's stopped service")
        clock.advance(60_000)
        flushMain()
        XCTAssertEqual(c.phase, .closed)
        XCTAssertEqual(transport.connects, 1, "no attempt out of sight")
        // Opening Volt again: applyWorkPolicy(true) → connectLast, and the scooter (now on) answers.
        model.appVisible(true)
        flushMain()
        XCTAssertEqual(c.phase, .connecting)
        clock.advance(3_000)
        flushMain()
        XCTAssertEqual(c.phase, .ready)
        XCTAssertEqual(transport.connects, 2)
    }

    func testIOSEndingTheBackgroundTimeFirstCancelsThePendingConnectThen() throws {
        var expire: (() -> Void)?
        model.holdBackgroundTime = { expired in expire = expired; return {} }
        let c = try openWithTheScooterOff()
        model.appVisible(false)
        flushMain()
        clock.advance(7_000)
        XCTAssertTrue(transport.pending)
        expire?() // iOS is about to suspend Volt before the ten seconds are up
        flushMain()
        XCTAssertFalse(transport.pending, "ended early, never late: no connect left behind in a suspended Volt")
        XCTAssertEqual(c.phase, .closed)
        XCTAssertFalse(suspendThenSwitchOn())
        XCTAssertEqual(c.phase, .closed)
    }

    func testNoBackgroundTimeAtAllCancelsThePendingConnectOnLeaving() throws {
        model.holdBackgroundTime = { _ in nil }
        let c = try openWithTheScooterOff()
        model.appVisible(false)
        flushMain()
        XCTAssertFalse(transport.pending, "the ten-second timer couldn't run in a suspended Volt")
        XCTAssertEqual(c.phase, .closed)
        XCTAssertFalse(suspendThenSwitchOn())
    }

    func testComingBackWithinTheTenSecondsKeepsThePendingConnect() throws {
        let c = try openWithTheScooterOff()
        model.appVisible(false)
        flushMain()
        clock.advance(6_000)
        model.appVisible(true)
        flushMain()
        clock.advance(30_000)
        XCTAssertTrue(transport.pending)
        XCTAssertEqual(transport.connects, 1, "the same attempt, not a new one")
        XCTAssertEqual(transport.cancels, 0)
        transport.switchOn()
        clock.advance(3_000)
        flushMain()
        XCTAssertEqual(c.phase, .ready)
    }

    // MARK: where Android keeps reconnecting out of sight, the pending connect stays and wakes Volt

    func testWithTheSettingOnThePendingConnectSurvivesSuspensionAndOpensTheLinkInTheBackground() throws {
        model.backgroundConnection = true
        let c = try openWithTheScooterOff()
        model.appVisible(false)
        flushMain()
        clock.advance(5_000) // iOS suspends Volt a few seconds after it leaves the screen
        XCTAssertTrue(transport.pending)
        XCTAssertTrue(suspendThenSwitchOn(), "the pending connect completes: iOS wakes Volt")
        XCTAssertEqual(c.phase, .ready, "linked out of sight, as Android's reconnect is")
        XCTAssertEqual(transport.cancels, 0)
        XCTAssertEqual(transport.connects, 1, "one connect, never cancelled and remade")
        clock.advance(60_000)
        flushMain()
        XCTAssertEqual(c.phase, .ready, "the setting keeps it")
    }

    func testWithARecordingThePendingConnectSurvivesSuspensionAndOpensTheLinkInTheBackground() throws {
        model.workReasonsSource = { WorkReasons(recording: true) }
        let c = try openWithTheScooterOff()
        model.appVisible(false)
        flushMain()
        clock.advance(5_000)
        XCTAssertTrue(suspendThenSwitchOn())
        XCTAssertEqual(c.phase, .ready)
        XCTAssertEqual(transport.cancels, 0)
    }

    func testEveryReasonKeepsThePendingConnect() throws {
        for reasons in [WorkReasons(recording: true), WorkReasons(chargeRecording: true), WorkReasons(holding: true),
                        WorkReasons(chargeAlertHold: true), WorkReasons(chargeLiveHold: true), WorkReasons(phoneSaving: true)] {
            setUp()
            model.workReasonsSource = { reasons }
            _ = try openWithTheScooterOff()
            model.appVisible(false)
            flushMain()
            clock.advance(30_000)
            flushMain()
            XCTAssertTrue(transport.pending, "\(reasons)")
            XCTAssertEqual(transport.cancels, 0, "\(reasons)")
            tearDown()
        }
    }

    func testTheSettingTurnedOffOutOfSightCancelsThePendingConnectAtOnce() throws {
        model.backgroundConnection = true
        let c = try openWithTheScooterOff()
        model.appVisible(false)
        flushMain()
        clock.advance(30_000)
        XCTAssertTrue(transport.pending)
        model.backgroundConnection = false // applyWorkPolicy: !workAllowed() → stopIdleWork() at once
        flushMain()
        XCTAssertFalse(transport.pending)
        XCTAssertEqual(c.phase, .closed)
        XCTAssertFalse(suspendThenSwitchOn())
    }

    // MARK: the wake log names the pending connect and its cancel

    #if DEBUG
    private final class Lines: WakeLogSink {
        var lines: [String] = []
        func append(_ line: String) -> Bool { lines.append(line); return true }
    }

    func testTheWakeLogNamesThePendingConnectAndTheBackgroundStopThatCancelsIt() throws {
        let sink = Lines()
        let h = WakeLogHook(model: model, options: WakeLogOptions.parse(["Volt", "-VoltWakeLog"]), sink: sink,
                            monoMs: { [unowned self] in self.clock.nowMs }, wallMs: { [unowned self] in 1_764_720_000_000 + self.clock.nowMs },
                            backgroundLeft: { 29.5 })
        h.start(state: .active, notifications: false)
        _ = try openWithTheScooterOff()
        h.log.setState(.background)
        model.appVisible(false)
        flushMain()
        clock.advance(10_000)
        flushMain()
        let links = sink.lines.dropFirst(2).map { $0.split(separator: " ", maxSplits: 1).dropFirst().joined() }.filter { $0.contains(" link ") }
        XCTAssertEqual(links.map { String($0.split(separator: " ", maxSplits: 2)[2]) },
                       ["link connecting", "link cancelled: background-stop"], "\(sink.lines)")
        withExtendedLifetime(h) {}
    }

    func testTheWakeLogNamesAnOwnersCancelAndASearch() throws {
        let sink = Lines()
        let h = WakeLogHook(model: model, options: WakeLogOptions.parse(["Volt", "-VoltWakeLog"]), sink: sink,
                            monoMs: { [unowned self] in self.clock.nowMs }, wallMs: { [unowned self] in 1_764_720_000_000 + self.clock.nowMs },
                            backgroundLeft: { 29.5 })
        h.start(state: .active, notifications: false)
        _ = try openWithTheScooterOff()
        model.disconnect() // Cancel on Home
        h.phase(.searching)
        let links = sink.lines.dropFirst(2).map { String($0.split(separator: " ", maxSplits: 3)[3]) }.filter { $0.hasPrefix("link ") }
        XCTAssertEqual(links, ["link connecting", "link cancelled: owner", "link searching"], "\(sink.lines)")
        withExtendedLifetime(h) {}
    }
    #endif
}

/// Telemetry refresh in the app (Android's poll_interval_ms): a saved scooter's session reads the battery at the chosen
/// interval, every 2 s while a ride or charge records or a measuring hold runs (BleController's recording flag), and a
/// change applies at the next poll tick, as BleController.pollTick reads the setting each time.
final class TelemetryRefreshAppTests: XCTestCase {
    private var suite: String!
    private var settings: UserDefaults!
    private var clock: ManualScheduler!
    private var model: AppModel!
    private var transport: PendingConnectTransport!
    private var reasons = WorkReasons.none

    override func setUp() {
        suite = "volt-refresh-app-tests-\(UUID().uuidString)"
        settings = UserDefaults(suiteName: suite)!
        clock = ManualScheduler()
        model = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: settings,
                         makeScheduler: { [unowned self] in self.clock }, policyClock: clock,
                         ridesRoot: FileManager.default.temporaryDirectory.appendingPathComponent("volt-wake-\(UUID().uuidString)"))
        let scooter = SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:01", advertisedPid: "25382", serial: testSerial)
        model.store.put(scooter)
        try? model.keys.save(testKey, for: scooter.id)
        transport = PendingConnectTransport(scheduler: clock, candidate: ScooterCandidate(peripheralID: scooter.peripheralID!))
        transport.switchOn()
        model.makeTransport = { [unowned self] _, _ in self.transport }
        model.workReasonsSource = { [unowned self] in self.reasons }
    }

    override func tearDown() { settings.removePersistentDomain(forName: suite) }

    private func flushMain() {
        var done = false
        DispatchQueue.main.async { done = true }
        let end = Date().addingTimeInterval(30)
        while !done && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        model.rides.drain()
    }

    /// Connected and open; returns the battery reads (0x72) the session sent in each of the next `seconds / 2` polls.
    private func batteryPolls(seconds: Int, change: ((Int) -> Void)? = nil) throws -> [Bool] {
        if model.connection?.phase != .ready {
            model.appVisible(true)
            let end = Date().addingTimeInterval(30)
            while model.rides.opening_ && Date() < end { model.rides.drain(); RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
            flushMain()
            clock.advance(1_500)
            flushMain()
        }
        let c = try XCTUnwrap(model.connection)
        XCTAssertEqual(c.phase, .ready)
        let scooter = try XCTUnwrap(transport.scooter)
        var out: [Bool] = []
        var seen = scooter.written.count
        for second in 1...seconds {
            change?(second)
            clock.advance(1_000)
            let fresh = scooter.written.dropFirst(seen).compactMap { f -> ReadCommand? in if case .read(let r) = f.kind { return r } else { return nil } }
            seen = scooter.written.count
            if fresh.contains(.vehicle) { out.append(fresh.contains(.battery)) }
        }
        return out
    }

    func testEachChoiceSetsTheSessionsBatteryInterval() throws {
        for (ms, every) in [(2000, 1), (5000, 3), (10000, 5)] {
            setUp()
            model.refreshMs = ms
            XCTAssertEqual(settings.object(forKey: "poll_interval_ms") as? Int, ms)
            let polls = try batteryPolls(seconds: 40)
            XCTAssertEqual(polls.count, 20, "status every 2 s (\(ms))")
            XCTAssertEqual(polls.filter { $0 }.count, (20 + every - 1) / every, "\(ms): \(polls)")
            tearDown()
        }
    }

    func testRecordingReadsEveryTwoSecondsWhateverTheChoice() throws {
        model.refreshMs = 10000
        for r in [WorkReasons(recording: true), WorkReasons(chargeRecording: true), WorkReasons(holding: true)] {
            reasons = r
            let polls = try batteryPolls(seconds: 20)
            XCTAssertTrue(polls.allSatisfy { $0 }, "\(r): \(polls)")
        }
        reasons = WorkReasons(chargeAlertHold: true) // not BleController's recording flag
        let polls = try batteryPolls(seconds: 20)
        XCTAssertLessThan(polls.filter { $0 }.count, polls.count, "a charge alert's hold keeps the chosen 10 s")
    }

    func testAChangeAppliesAtTheNextTickWithoutReconnecting() throws {
        model.refreshMs = 10000
        let polls = try batteryPolls(seconds: 40, change: { [unowned self] second in if second == 21 { self.model.refreshMs = 2000 } })
        XCTAssertEqual(polls.prefix(10).filter { $0 }.count, 2, "10 s at first: \(polls)")
        XCTAssertTrue(polls.suffix(8).allSatisfy { $0 }, "2 s from the next tick: \(polls)")
        XCTAssertEqual(transport.connects, 1, "the same connection: nothing reconnects")
    }
}

/// A saved scooter of a model Volt can't tell from its serial: its advertisement carries `advertises` (the model ID,
/// nil for none) once the link is closed and a search runs, as a real scooter advertises only while unconnected.
private final class IdentifyTransport: ConnectionTransport {
    weak var events: TransportEvents?
    let scheduler: ManualScheduler
    let candidate: ScooterCandidate?
    let serial: String
    /// What the scooter's advertisement carries: the model ID and its marker.
    var advertises: (pid: String, marker: Int)?
    /// What this phone has read from an advertisement (BluetoothHub.lastSighting): nothing until a search sees one.
    private(set) var advertisedPid: String?
    private(set) var advertisedMarker = -1
    private(set) var searching = false
    private(set) var opens = 0, identifies = 0, closes = 0
    private(set) var scooters: [SimulatedScooter] = []
    private var scooter: SimulatedScooter?

    init(scheduler: ManualScheduler, candidate: ScooterCandidate?, serial: String) {
        self.scheduler = scheduler; self.candidate = candidate; self.serial = serial
    }

    var link: ScooterLink { scooter! }
    var isSimulated: Bool { false }

    func open() {
        opens += 1
        searching = false
        events?.transportConnecting()
        connectSoon()
    }

    private func connectSoon() {
        scheduler.after(100) { [weak self] in
            guard let self, !self.searching else { return }
            let s = SimulatedScooter(owner: testKey, style: .aes, serial: self.serial, scheduler: self.scheduler)
            self.scooter = s
            self.scooters.append(s)
            self.events?.transportReady()
        }
    }

    func identify() {
        identifies += 1
        scooter?.close()
        closes += 1
        searching = true
        events?.transportSearching()
        // The first packet carrying a model ID, 300 ms into the search; none at all if the scooter carries none.
        scheduler.after(300) { [weak self] in
            guard let self, self.searching, let ad = self.advertises else { return }
            self.searching = false
            self.advertisedPid = ad.pid
            self.advertisedMarker = ad.marker
            self.events?.transportConnecting()
            self.connectSoon()
        }
    }

    func attach(_ session: Session) { scooter?.session = session }
    func shutdown() { closes += 1; searching = false; scooter?.close() }
}

/// Android's Identify (BleController.identifyModel): offered on the Controls page's limited-model banner while the
/// model can't be told; refusals in Android's order; then an intentional disconnect, an 8 s search for the scooter's
/// advertised model ID, the ordinary keyed reconnect, and "Model ID captured" (or "not captured" when the search runs
/// out, which reconnects anyway). Identify writes nothing to the scooter: only the reconnect's owner check and reads.
final class IdentifyModelAppTests: XCTestCase {
    private let unknownSerial = "N3990000US0000001"
    private var suite: String!
    private var settings: UserDefaults!
    private var clock: ManualScheduler!
    private var model: AppModel!
    private var scooter: SavedScooter!
    private var transport: IdentifyTransport!

    override func setUp() {
        suite = "volt-identify-tests-\(UUID().uuidString)"
        settings = UserDefaults(suiteName: suite)!
        clock = ManualScheduler()
        model = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: settings,
                         makeScheduler: { [unowned self] in self.clock }, policyClock: clock,
                         ridesRoot: FileManager.default.temporaryDirectory.appendingPathComponent("volt-wake-\(UUID().uuidString)"))
        scooter = SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:01", advertisedPid: "", serial: unknownSerial)
        model.store.put(scooter)
        try? model.keys.save(testKey, for: scooter.id)
        transport = IdentifyTransport(scheduler: clock, candidate: ScooterCandidate(peripheralID: scooter.peripheralID!), serial: unknownSerial)
        model.makeTransport = { [unowned self] _, _ in self.transport }
    }

    override func tearDown() { settings.removePersistentDomain(forName: suite) }

    private func flushMain() {
        var done = false
        DispatchQueue.main.async { done = true }
        let end = Date().addingTimeInterval(30)
        while !done && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        model.rides.drain()
    }

    private func connected() throws -> ScooterConnection {
        model.appVisible(true)
        let end = Date().addingTimeInterval(30)
        while model.rides.opening_ && Date() < end { model.rides.drain(); RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        flushMain()
        clock.advance(2_000)
        flushMain()
        let c = try XCTUnwrap(model.connection)
        XCTAssertEqual(c.phase, .ready)
        return c
    }

    /// Every frame the scooters were sent: owner checks and reads only, never a change or a lock.
    private func assertNothingWritten(file: StaticString = #filePath, line: UInt = #line) {
        for s in transport.scooters {
            for f in s.written {
                switch f.kind {
                case .ownerCheck, .challengeReply, .read: continue
                default: XCTFail("written: \(f)", file: file, line: line)
                }
            }
        }
    }

    func testTheBannerAndItsPillForAModelVoltCantTell() throws {
        let c = try connected()
        XCTAssertTrue(model.limitedModel(c), "limitedBanner: ready, and the model can't be told yet")
        XCTAssertTrue(model.identifyOffered(c), "modelUnidentified: shared layer, no conflict, no advertised ID")
        XCTAssertEqual(IdentifyModel.bannerWords, "Limited controls on this model")
        XCTAssertEqual(IdentifyModel.pillWords, "Identify")
        XCTAssertEqual(IdentifyModel.pillDescription, "Identify scooter model")
    }

    func testIdentifyReadsTheModelIdAndReconnects() throws {
        transport.advertises = ("39901", 1)
        let c = try connected()
        let opensBefore = transport.opens
        XCTAssertNil(model.identifyModel())
        XCTAssertEqual(c.phase, .searching, "the intentional disconnect, then the scan")
        XCTAssertTrue(c.identifying)
        XCTAssertEqual(transport.identifies, 1)
        XCTAssertEqual(model.riderDisconnects, 1, "intentionalDisconnectSequence++")
        clock.advance(300)
        XCTAssertEqual(c.phase, .connecting, "a packet with the model ID: connect")
        clock.advance(2_000)
        flushMain()
        XCTAssertEqual(c.phase, .ready)
        XCTAssertFalse(c.identifying)
        XCTAssertEqual(model.rides.message?.text, "Model ID captured")
        XCTAssertEqual(c.session?.descriptor.advertisedPid, "39901", "the session goes by the model ID read")
        XCTAssertEqual(model.store.scooter(scooter.id)?.advertisedPid, "39901", "saved with the serial check passed")
        XCTAssertFalse(model.identifyOffered(c), "identified: the pill goes")
        XCTAssertEqual(transport.opens, opensBefore, "connected from the search, not the timeout's open")
        assertNothingWritten()
    }

    func testNoModelIdInEightSecondsReconnectsAndSaysNotCaptured() throws {
        transport.advertises = nil
        let c = try connected()
        model.identifyModel()
        clock.advance(7_999)
        XCTAssertEqual(c.phase, .searching, "BleController.scan(mac): 8 s")
        clock.advance(1)
        XCTAssertEqual(c.phase, .connecting, "the timeout: connectLast")
        XCTAssertEqual(model.rides.message?.text, "Model ID not captured")
        clock.advance(2_000)
        flushMain()
        XCTAssertEqual(c.phase, .ready)
        XCTAssertTrue(model.identifyOffered(c), "still unknown: Identify stays offered")
        assertNothingWritten()
    }

    func testAFallbackIdThatDisagreesWithTheSerialIsNotCaptured() throws {
        transport.advertises = ("25382", -1) // a fallback ID (marker -1) another family than the serial's 3990
        let c = try connected()
        model.identifyModel()
        clock.advance(3_000)
        flushMain()
        XCTAssertEqual(c.phase, .ready)
        XCTAssertEqual(model.rides.message?.text, "Model ID not captured", "FindNearby.captureModelId")
        XCTAssertEqual(model.store.scooter(scooter.id)?.advertisedPid, "", "a stray ID is never saved (remember())")
        // #742 F03: nor does it drive the session (BleController.transportDescriptor's FindNearby.liveModelId), so the
        // model stays unknown and Identify stays offered.
        XCTAssertEqual(c.session?.descriptor.advertisedPid, "")
        XCTAssertTrue(model.identifyOffered(c))
    }

    func testRefusalsInAndroidsOrder() throws {
        let c = try connected()
        model.workReasonsSource = { WorkReasons(recording: true) }
        XCTAssertEqual(model.identifyModel(), .recording)
        XCTAssertEqual(model.rides.message?.text, "Stop recording first")
        model.workReasonsSource = { WorkReasons(holding: true) }
        XCTAssertEqual(model.identifyModel(), .recording, "BleController's recording flag counts a measuring hold")
        model.workReasonsSource = nil
        XCTAssertEqual(c.phase, .ready, "a refusal leaves the link alone")
        XCTAssertEqual(transport.identifies, 0)
        XCTAssertEqual(IdentifyModel.refusal(simulating: false, recording: false, changing: true, configured: true, known: true), .changeInProgress)
        XCTAssertEqual(IdentifyModel.Refusal.changeInProgress.words, "Wait for the current change to finish.")
        XCTAssertEqual(IdentifyModel.refusal(simulating: false, recording: false, changing: false, configured: false, known: true), .noScooter)
        XCTAssertEqual(IdentifyModel.Refusal.noScooter.words, "No scooter set up")
        XCTAssertEqual(IdentifyModel.refusal(simulating: false, recording: false, changing: false, configured: true, known: false), .connectFirst)
        XCTAssertEqual(IdentifyModel.Refusal.connectFirst.words, "Connect first")
        XCTAssertEqual(IdentifyModel.refusal(simulating: true, recording: true, changing: true, configured: false, known: false), .simulation)
    }

    func testTheSimulationIsNeverOffered() {
        model.appVisible(true)
        let end = Date().addingTimeInterval(30)
        while model.rides.opening_ && Date() < end { model.rides.drain(); RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        let sim = model.startSimulation()
        clock.advance(3_000)
        XCTAssertFalse(model.limitedModel(sim))
        XCTAssertFalse(model.identifyOffered(sim))
        XCTAssertEqual(model.identifyModel(), .simulation)
    }

    @MainActor func testAUT5MaxIsNeitherLimitedNorOffered() throws {
        let ut5 = SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:02", advertisedPid: "25382", serial: testSerial)
        model.store.put(ut5)
        try? model.keys.save(testKey, for: ut5.id)
        transport = IdentifyTransport(scheduler: clock, candidate: ScooterCandidate(peripheralID: ut5.peripheralID!), serial: testSerial)
        model.select(ut5.id)
        let c = try connected()
        XCTAssertEqual(c.scooterID, ut5.id)
        XCTAssertFalse(model.limitedModel(c))
        XCTAssertFalse(model.identifyOffered(c))
        XCTAssertTrue(bannerPages().isEmpty, "the UT5 MAX layer: no banner on any scooter page")
    }

    /// #965 (#9, owner Dec 7 2026): an identified model outside the UT5 MAX layer (group S's 24431, its serial agreeing)
    /// has no banner on any scooter page, and no Identify; before 2.0.8 it showed the banner without the pill.
    @MainActor func testAnIdentifiedModelHasNoBanner() throws {
        let serial = "N2443000US0000001"
        let gs = SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:03", advertisedPid: "24431", serial: serial)
        model.store.put(gs)
        try? model.keys.save(testKey, for: gs.id)
        transport = IdentifyTransport(scheduler: clock, candidate: ScooterCandidate(peripheralID: gs.peripheralID!), serial: serial)
        model.select(gs.id)
        let c = try connected()
        XCTAssertEqual(c.scooterID, gs.id)
        let resolved = ModelRegistry.resolve(c.session?.descriptor)
        XCTAssertNotEqual(resolved.layer, .ut5Max, "a model outside the UT5 MAX layer")
        XCTAssertFalse(resolved.conflict, "identified, not a conflict")
        XCTAssertFalse(model.limitedModel(c))
        XCTAssertFalse(model.identifyOffered(c))
        XCTAssertTrue(bannerPages().isEmpty, "an identified model: no banner on any scooter page")
        assertNothingWritten()
    }

    /// The scooter pages hosted as the app hosts them, and the ones that drew the banner.
    @MainActor private func bannerPages() -> [String] {
        let pages = [HubPages.controls, HubPages.controlsAssists, HubPages.controlsLimits, HubPages.battery,
                     HubPages.batteryModes, HubPages.batteryEstimates, HubPages.lights, HubPages.security]
        var shown: [String] = []
        for page in pages {
            XCTAssertTrue(AreaRegistry.shared.hasPage(page), page)
            LimitedModelBanner.appearances = 0
            let host = UIHostingController(rootView: NavigationStack { AreaRegistry.shared.view(for: Route(page)) }
                .environmentObject(model).environmentObject(Router()))
            let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 4000))
            window.rootViewController = host
            window.makeKeyAndVisible()
            host.view.layoutIfNeeded()
            let end = Date().addingTimeInterval(0.6)
            while Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
            if LimitedModelBanner.appearances > 0 { shown.append(page) }
            window.isHidden = true
            window.rootViewController = nil
        }
        return shown
    }

    /// Android's ControlsScreen holds every scooter page's rows, and its readOnlyBanner with them: Controls and its
    /// sub-pages, Lights, Security, Battery & charging under its summary (HubBatterySummary over ControlsScreen), and
    /// Battery's own ControlsScreen sub-pages (Battery modes, Estimates & charger).
    @MainActor func testTheBannerIsOnEveryScooterPage() throws {
        _ = try connected()
        XCTAssertEqual(bannerPages(), [HubPages.controls, HubPages.controlsAssists, HubPages.controlsLimits,
                                       HubPages.battery, HubPages.batteryModes, HubPages.batteryEstimates,
                                       HubPages.lights, HubPages.security])
        assertNothingWritten()
    }
}

/// #742's round-1 follow-ups on Identify's scan and the refresh dialog.
final class WakeFollowupTests: XCTestCase {
    /// F01: BleController.scan lets every packet from a saved scooter's MAC through (`known`), whatever it carries; the
    /// iPhone matches a saved scooter by its peripheral or the address in its packet.
    func testASavedScootersPacketsReachTheScanWhateverTheyCarry() {
        XCTAssertFalse(ScooterAdvertisement.reported(name: "Commuter", advertisesService: false, manufacturerData: nil, known: false),
                       "an unknown device without the name, service or a listed ID stays out")
        XCTAssertTrue(ScooterAdvertisement.reported(name: "Commuter", advertisesService: false, manufacturerData: nil, known: true))
        XCTAssertTrue(ScooterAdvertisement.reported(name: "NAVEE", advertisesService: false, manufacturerData: nil, known: false))
        let peripheral = UUID()
        let saved = [SavedScooter(peripheralID: peripheral, hardwareAddress: "02:00:00:00:00:01", advertisedPid: "", serial: nil)]
        XCTAssertTrue(AppModel.savedMatch(peripheral, nil, among: saved), "by its peripheral")
        XCTAssertTrue(AppModel.savedMatch(UUID(), HardwareAddress(text: "02:00:00:00:00:01"), among: saved), "by the address its packet carries")
        XCTAssertFalse(AppModel.savedMatch(UUID(), HardwareAddress(text: "02:00:00:00:00:09"), among: saved))
        XCTAssertFalse(AppModel.savedMatch(UUID(), nil, among: saved))
        let model = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(),
                             settings: UserDefaults(suiteName: "volt-wake-followups-\(UUID().uuidString)")!)
        model.store.put(saved[0])
        XCTAssertEqual(model.bluetooth.isSaved?(peripheral, nil), true, "the hub asks the saved list")
    }

    #if DEBUG
    /// F02: Identify's search asks for every packet (Android's scan sees them all), and only until the search ends.
    func testIdentifysSearchReportsEveryPacketUntilItEnds() {
        let hub = BluetoothHub()
        hub.showDemoSightings() // Bluetooth ready, as in renders (no radio in the Simulator)
        let scooter = SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:01", advertisedPid: "", serial: nil)
        let transport = BluetoothTransport(hub: hub, saved: { scooter }, allSaved: { [scooter] })
        XCTAssertFalse(hub.everyPacket)
        transport.identify()
        XCTAssertTrue(hub.everyPacket, "every packet while Identify searches")
        transport.open() // the 8 s ran out: the ordinary connect follows
        XCTAssertFalse(hub.everyPacket, "back to one report per peripheral")
        transport.shutdown()
    }
    #endif

    /// F06: the refresh choices are drawn in Volt's type (Volt's selector since RX1), and wrap into rows when Volt's own
    /// text size alone won't fit them side by side (the iPhone's text size unchanged).
    func testTheRefreshChoicesFollowVoltsTextSize() {
        let saved = VoltTextScale.factor
        defer { VoltTextScale.factor = saved }
        func height(_ factor: CGFloat) -> CGFloat {
            VoltTextScale.factor = factor
            let host = UIHostingController(rootView: TelemetryRefreshChoices(selection: .constant(0)))
            return host.sizeThatFits(in: CGSize(width: 343, height: 2_000)).height
        }
        let normal = height(1), large = height(2)
        XCTAssertLessThan(normal, 70, "side by side at 100%")
        XCTAssertGreaterThan(large, normal * 1.8, "wrapped into rows at Volt's 200% with the iPhone at its default size")
    }
}
