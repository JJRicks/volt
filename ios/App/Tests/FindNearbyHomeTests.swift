// Home's Find it nearby (PHASE50 part 1, P1 docket row 21): the connection's attempts classified as Android's
// BleController classifies them, FindNearby.Timeouts fed with each stay on Home, and the card showing and clearing as
// DashboardScreen.refresh shows it (BleController.findNearbyOffered). Synthetic fixtures only: the simulated scooter's
// own test identity, a made-up address and the simulation's serial.

import Combine
import XCTest
import VoltKit
@testable import Volt

/// A Bluetooth transport stand-in whose scooter answers (a SimulationScene) or doesn't, as the test says.
/// A link whose scooter takes every write and answers none (an owner check that never comes back); closing it reports
/// the drop as CoreBluetooth would.
final class SilentLink: ScooterLink {
    weak var session: Session?
    private let scheduler: SessionScheduler
    private let onClose: () -> Void
    init(scheduler: SessionScheduler, onClose: @escaping () -> Void) { self.scheduler = scheduler; self.onClose = onClose }
    func write(_ frame: OutboundFrame) { scheduler.after(5) { [weak self] in self?.session?.linkWriteFinished(success: true) } }
    func close() { scheduler.after(20) { [onClose] in onClose() } }
}

final class ReachTransport: ConnectionTransport {
    /// answer: the scooter answers. pending: CoreBluetooth's connect stays pending. connectFails: didFailToConnect.
    /// dropsBeforeUp: lost before didConnect. linkedThenDrops: didConnect, then lost before notifications were on.
    /// upThenDrops: ready, then lost. silentOwnerCheck: ready, but the owner check is never answered.
    enum Mode { case answer, pending, connectFails, dropsBeforeUp, linkedThenDrops, upThenDrops, silentOwnerCheck }
    /// CoreBluetooth's code for the failed connects (synthetic: CBError.connectionFailed).
    static let failCode = 10
    private(set) var silent: SilentLink?
    var mtu: Int?
    weak var events: TransportEvents?
    private let scheduler: SessionScheduler
    private(set) var scene: SimulationScene
    private var generation = 0
    var mode: Mode
    let candidate: ScooterCandidate?
    var advertisedPid: String? = SimulationScene.advertisedPid
    private(set) var opens = 0

    init(scheduler: SessionScheduler, mode: Mode, candidate: ScooterCandidate?) {
        self.scheduler = scheduler; self.mode = mode; self.candidate = candidate
        scene = SimulationScene(scheduler: scheduler, charge: SimulationScene.Charge())
    }

    var link: ScooterLink { mode == .silentOwnerCheck ? silent! : scene.scooter }
    var isSimulated: Bool { false }

    func open() {
        opens += 1
        generation += 1
        let g = generation
        if scene.scooter.closed { scene = SimulationScene(scheduler: scheduler, charge: SimulationScene.Charge()) }
        silent = SilentLink(scheduler: scheduler) { [weak self] in
            guard let self, self.generation == g else { return }
            self.events?.transportLost(.NATIVE_DISCONNECT, code: -1)
        }
        events?.transportConnecting()
        scheduler.after(300) { [weak self] in
            guard let self, self.generation == g else { return }
            switch self.mode {
            case .pending: break // CoreBluetooth's connect: pending, never timing out
            case .connectFails: self.events?.transportLost(.CONNECT_FAILED, code: ReachTransport.failCode)
            case .dropsBeforeUp: self.events?.transportLost(.NATIVE_DISCONNECT)
            case .linkedThenDrops:
                self.mtu = 185
                self.events?.transportLinked()
                self.scheduler.after(200) { [weak self] in
                    guard let self, self.generation == g else { return }
                    self.events?.transportLost(.NATIVE_DISCONNECT, code: 7)
                }
            case .silentOwnerCheck:
                self.mtu = 185
                self.events?.transportLinked()
                self.events?.transportReady()
            case .upThenDrops:
                self.events?.transportReady()
                self.scheduler.after(200) { [weak self] in
                    guard let self, self.generation == g else { return }
                    self.scene.scooter.session = nil
                    self.events?.transportLost(.NATIVE_DISCONNECT)
                }
            case .answer:
                self.events?.transportReady()
                self.tick(g)
            }
        }
    }

    func attach(_ session: Session) {
        scene.scooter.session = mode == .answer ? session : nil
        silent?.session = mode == .silentOwnerCheck ? session : nil
    }

    /// didConnect now, on whatever attempt is pending (CoreBluetooth's connect finally answering).
    func linkNow() {
        mtu = 185
        events?.transportLinked()
    }

    /// The link reaches ready now: the scooter starts answering (and reporting).
    func readyNow() {
        mode = .answer
        events?.transportReady()
        tick(generation)
    }

    /// The scooter goes away from a working link (switched off): the link drops with no error.
    func drop() {
        generation += 1
        scene.scooter.session = nil
        events?.transportLost(.NATIVE_DISCONNECT, code: -1)
    }
    func shutdown() { generation += 1; scene.scooter.close() }

    func tick(_ g: Int) {
        scheduler.after(1_000) { [weak self] in
            guard let self, self.generation == g else { return }
            self.scene.step(); self.tick(g)
        }
    }
}

final class FindNearbyHomeTests: XCTestCase {
    private let suite = "volt-find-nearby-home-tests"
    private var settings: UserDefaults!
    private var clock: ManualScheduler!
    private var model: AppModel!
    private var scooter: SavedScooter!
    private var transports: [ReachTransport] = []
    private var mode = ReachTransport.Mode.pending
    private let address = "02:00:00:00:00:51"

    override func setUp() {
        settings = UserDefaults(suiteName: suite)!
        settings.removePersistentDomain(forName: suite)
        clock = ManualScheduler()
        model = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: settings,
                         makeScheduler: { [unowned self] in self.clock }, policyClock: clock,
                         ridesRoot: FileManager.default.temporaryDirectory.appendingPathComponent(suite, isDirectory: true))
        scooter = SavedScooter(peripheralID: UUID(), hardwareAddress: address, advertisedPid: SimulationScene.advertisedPid,
                               serial: SimulationScene.serial)
        model.store.put(scooter)
        try? model.keys.save(SimulationScene.ownerKey, for: scooter.id)
        model.makeTransport = { [unowned self] _, scheduler in
            let t = ReachTransport(scheduler: scheduler, mode: self.mode,
                                   candidate: ScooterCandidate(peripheralID: self.scooter.peripheralID!,
                                                               hardwareAddress: HardwareAddress(text: self.address)))
            self.transports.append(t)
            return t
        }
    }

    override func tearDown() {
        model.connection?.close()
        settings.removePersistentDomain(forName: suite)
    }

    /// Lets the scheduler and the main queue run.
    private func settle(_ ms: Int64, step: Int64 = 100) {
        var left = ms
        while left > 0 {
            clock.advance(step); left -= step
            RunLoop.main.run(until: Date().addingTimeInterval(0.001))
        }
    }

    private var id: String { scooter.id.uuidString }
    private var transport: ReachTransport { transports.last! }

    /// The iPhone's connect never times out (CoreBluetooth keeps it pending), so the attempt is Android's 18 s window:
    /// after it, a CONNECT_TIMEOUT at the saved address; the next window opens after Android's 1 s retry delay. Two of
    /// them in one stay on Home offer Find it nearby. The pending connect itself is never restarted.
    func testAScooterThatNeverAnswersTimesOutTwiceAndHomeOffersTheFind() {
        model.homeShown(true)
        model.connect(scooter.id)
        settle(17_000)
        XCTAssertEqual(model.findTimeouts.count(id), 0, "inside the first window")
        settle(1_500)
        XCTAssertEqual(model.findTimeouts.count(id), 1, "the first window ended: a timeout")
        XCTAssertFalse(model.homeFindOffered(), "one isn't enough")
        settle(19_000)
        XCTAssertEqual(model.findTimeouts.count(id), 2)
        XCTAssertTrue(model.findTimeouts.stuckOnHome(id))
        XCTAssertTrue(model.homeFindOffered())
        XCTAssertEqual(transport.opens, 1, "the pending connect stays; only the attempt windows end")
        XCTAssertTrue(ScooterConnection.trying(model.connection!.phase), "still trying")
    }

    /// BleController.answeringAt: once the link is up at the saved address (didConnect), the card goes, while its
    /// services are still being discovered and before the owner check (#834 r1).
    func testALinkThatCameUpWithDiscoveryPendingTakesTheCardAway() {
        model.homeShown(true)
        model.connect(scooter.id)
        settle(37_500)
        XCTAssertTrue(model.findTimeouts.stuckOnHome(id))
        XCTAssertTrue(model.homeFindOffered())
        transport.linkNow()
        XCTAssertEqual(model.connection?.phase, .connecting, "linked, discovery pending: not checking the owner yet")
        XCTAssertFalse(model.homeFindOffered(), "a link at the saved address is answering")
        transport.drop()
        XCTAssertFalse(model.connection?.linkIsUp ?? true, "the link ended")
    }

    /// #863 r1: the link coming up is published, so Home redraws and the card goes at once rather than staying with a
    /// tap that does nothing.
    func testTheLinkComingUpRedrawsHome() throws {
        model.homeShown(true)
        model.connect(scooter.id)
        settle(37_500)
        XCTAssertTrue(model.homeFindOffered())
        let c = try XCTUnwrap(model.connection)
        var changes = 0
        let watch = c.objectWillChange.sink { changes += 1 }
        defer { watch.cancel() }
        transport.linkNow()
        XCTAssertTrue(c.linkIsUp)
        XCTAssertGreaterThan(changes, 0, "Home hears the link come up")
        XCTAssertFalse(model.homeFindOffered())
    }

    /// #863 r1, BleController.answeringAt(p.mac): only a link at the saved address answers; Find it nearby's pick at a
    /// new address doesn't.
    func testOnlyALinkAtTheSavedAddressAnswers() {
        for phase in [ScooterConnection.Phase.connecting, .checkingOwner] {
            XCTAssertTrue(AppModel.answeringAtSaved(linkIsUp: true, phase: phase, findPick: nil), "\(phase)")
            XCTAssertFalse(AppModel.answeringAtSaved(linkIsUp: true, phase: phase, findPick: UUID()), "\(phase): a find pick")
        }
        XCTAssertTrue(AppModel.answeringAtSaved(linkIsUp: false, phase: .checkingOwner, findPick: nil))
        XCTAssertFalse(AppModel.answeringAtSaved(linkIsUp: false, phase: .connecting, findPick: nil))
        XCTAssertFalse(AppModel.answeringAtSaved(linkIsUp: false, phase: .searching, findPick: nil))
    }

    /// #873 r1, BleController.connected() (gatt != null && authenticated, at any address): a find pick that passed the
    /// owner check (opening) or is ready counts as connected, so Home never offers Find again in that window; before
    /// the owner check, a pick's link still doesn't.
    func testAnAuthenticatedFindPickCountsAsConnected() {
        let pick = UUID()
        XCTAssertTrue(AppModel.connectedForFind(linkIsUp: true, phase: .opening, findPick: pick), "the pick's opening")
        XCTAssertTrue(AppModel.connectedForFind(linkIsUp: true, phase: .ready, findPick: pick))
        XCTAssertFalse(AppModel.connectedForFind(linkIsUp: true, phase: .checkingOwner, findPick: pick), "not yet authenticated")
        XCTAssertFalse(AppModel.connectedForFind(linkIsUp: true, phase: .connecting, findPick: pick))
        // At the saved address, as before.
        for phase in [ScooterConnection.Phase.connecting, .checkingOwner, .opening, .ready] {
            XCTAssertTrue(AppModel.connectedForFind(linkIsUp: true, phase: phase, findPick: nil), "\(phase)")
        }
        XCTAssertFalse(AppModel.connectedForFind(linkIsUp: false, phase: .connecting, findPick: nil))
    }

    /// Android's retry delay after each failed attempt: 1 s, doubling to 60 s.
    func testTheRetryDelayDoublesToAMinute() {
        XCTAssertEqual((0...7).map(ScooterConnection.retryDelayMs), [1_000, 2_000, 4_000, 8_000, 16_000, 32_000, 60_000, 60_000])
        XCTAssertEqual(ScooterConnection.attemptTimeoutMs, 18_000)
    }

    /// A failed connect counts (CONNECT_FAILED), as does a native disconnect before the link came up.
    func testAFailedConnectAndAnEarlyDropCount() {
        mode = .connectFails
        model.homeShown(true)
        model.connect(scooter.id)
        settle(400)
        XCTAssertEqual(model.findTimeouts.count(id), 1)
        XCTAssertFalse(model.homeFindOffered())
        settle(300)
        XCTAssertEqual(model.findTimeouts.count(id), 2, "the reconnect at once is the next attempt: it failed too")
        XCTAssertTrue(model.homeFindOffered())

        let (other, _) = freshModel(.dropsBeforeUp)
        other.homeShown(true)
        other.connect(scooter.id)
        settle(1_000)
        XCTAssertGreaterThanOrEqual(other.findTimeouts.count(id), 2, "dropped before the link came up, each time")
        other.connection?.close()
    }

    /// A link that came up at the saved address and then dropped is no failed attempt (the scooter answered), so the
    /// card never shows for it.
    func testADropAfterTheLinkCameUpDoesNotCount() {
        mode = .upThenDrops
        model.homeShown(true)
        model.connect(scooter.id)
        settle(20_000)
        XCTAssertGreaterThan(transport.opens, 2, "it dropped and reconnected a few times")
        XCTAssertEqual(model.findTimeouts.count(id), 0)
        XCTAssertFalse(model.homeFindOffered())
    }

    /// Reaching ready starts the tally again and hides the card; a link at the saved address that is up but not yet
    /// ready (the owner check) counts as connected for the card, so a card drawn before the scooter answered goes.
    func testReachingTheScooterClearsTheCard() {
        mode = .connectFails
        model.homeShown(true)
        model.connect(scooter.id)
        settle(4_000)
        XCTAssertTrue(model.homeFindOffered())
        transports.forEach { $0.mode = .answer }
        mode = .answer
        settle(8_000)
        XCTAssertEqual(model.connection?.phase, .ready)
        XCTAssertEqual(model.findTimeouts.count(id), 0, "the tally starts again")
        XCTAssertFalse(model.homeFindOffered())
    }

    /// Only failures in one stay on Home count for the card: leaving Home (a page over it, Volt in the background)
    /// starts a new stay, and an attempt begun in the earlier stay doesn't count in the new one.
    func testOnlyAttemptsInOneStayOnHomeCount() {
        mode = .connectFails
        model.homeShown(false)
        model.connect(scooter.id)
        settle(700)
        XCTAssertEqual(model.findTimeouts.count(id), 2, "counted for the scooter")
        XCTAssertFalse(model.findTimeouts.stuckOnHome(id), "but not on Home")
        XCTAssertFalse(model.homeFindOffered())
        model.homeShown(true)
        XCTAssertFalse(model.homeFindOffered(), "a new stay starts at none")
        settle(300)
        XCTAssertFalse(model.homeFindOffered(), "the attempt begun before this stay doesn't count in it")
        settle(600)
        XCTAssertTrue(model.homeFindOffered(), "two more failed while on Home")
        model.homeShown(false)
        model.homeShown(true)
        XCTAssertFalse(model.homeFindOffered(), "left and came back: a new stay")
    }

    /// Stopping, closing or Bluetooth going off ends an attempt without a failure (Android never counts those).
    func testAStopOrBluetoothOffIsNoFailedAttempt() {
        model.homeShown(true)
        model.connect(scooter.id)
        settle(5_000)
        model.connection?.transportUnavailable(.off)
        settle(30_000)
        XCTAssertEqual(model.findTimeouts.count(id), 0, "waiting for Bluetooth, no attempt")
        model.connection?.transportUnavailable(.ready)
        model.disconnect()
        settle(30_000)
        XCTAssertEqual(model.findTimeouts.count(id), 0, "disconnected by the rider")
    }

    /// The card needs a saved address and serial (FindNearby.eligible), and never shows while simulating, recording or
    /// with a change in flight.
    func testTheCardNeedsAnAddressAndSerialAndQuiet() {
        XCTAssertTrue(FindNearby.offerHome(savedMac: address, savedSerial: "S", wanted: true, stuck: true, connected: false,
                                           simulating: false, recording: false, pending: false))
        XCTAssertFalse(FindNearby.offerHome(savedMac: nil, savedSerial: "S", wanted: true, stuck: true, connected: false,
                                            simulating: false, recording: false, pending: false))
        XCTAssertFalse(FindNearby.offerHome(savedMac: address, savedSerial: nil, wanted: true, stuck: true, connected: false,
                                            simulating: false, recording: false, pending: false))
        // The simulation never feeds the tally.
        let c = model.startSimulation()
        model.homeShown(true)
        settle(4_000)
        c.close()
        settle(40_000)
        XCTAssertEqual(model.findTimeouts.count(id), 0)
        XCTAssertFalse(model.homeFindOffered())
    }

    /// #809 r1 F02: didConnect is the link coming up (Android's STATE_CONNECTED): a drop after it, before notifications
    /// were on, is no failed attempt, and the 18 s window ends there.
    func testADropAfterDidConnectIsNoFailedAttempt() {
        mode = .linkedThenDrops
        model.homeShown(true)
        model.connect(scooter.id)
        settle(40_000)
        XCTAssertGreaterThan(transport.opens, 2, "it linked and dropped a few times")
        XCTAssertEqual(model.findTimeouts.count(id), 0)
        XCTAssertFalse(model.connectJournal.records(id).contains { $0.reason == .CONNECT_TIMEOUT })
        XCTAssertEqual(model.connectJournal.records(id).first { $0.reason == .NATIVE_DISCONNECT }?.statusCode, 7, "CoreBluetooth's code")
    }

    /// #809 r1 F04: a working connection that drops (the scooter switched off) is no failed attempt; only the reconnect
    /// windows that follow count, so the card needs two of them.
    func testLosingAWorkingConnectionIsNoFailedAttempt() {
        mode = .answer
        model.homeShown(true)
        model.connect(scooter.id)
        settle(3_000)
        XCTAssertEqual(model.connection?.phase, .ready)
        transport.mode = .pending
        transport.drop()
        settle(500)
        XCTAssertEqual(model.findTimeouts.count(id), 0, "the drop itself isn't a failed attempt")
        settle(18_000)
        XCTAssertEqual(model.findTimeouts.count(id), 1, "the first reconnect window")
        XCTAssertFalse(model.homeFindOffered(), "one isn't enough")
    }

    /// #809 r1 F05, as corrected by #788's review: a silent owner check ends the attempt as Android's 18 s connect timer
    /// does (CONNECT_TIMEOUT: linkUp() needs READY and the owner check passed), once per attempt, never also as a second
    /// event; Find it nearby counts it (CONNECT_TIMEOUT counts whether or not the link came up).
    func testAnUnansweredOwnerCheckIsOneConnectTimeoutPerAttempt() {
        mode = .silentOwnerCheck
        model.homeShown(true)
        model.connect(scooter.id)
        settle(40_000)
        let reasons = model.connectJournal.records(id).map(\.reason)
        let timeouts = reasons.filter { $0 == .CONNECT_TIMEOUT }.count
        XCTAssertGreaterThanOrEqual(timeouts, 2, "\(reasons)")
        XCTAssertFalse(reasons.contains(.AUTHENTICATION_FAILED), "\(reasons)")
        XCTAssertFalse(reasons.contains(.NATIVE_DISCONNECT), "the drop the deadline caused isn't another event: \(reasons)")
        XCTAssertEqual(model.findTimeouts.count(id), timeouts, "each attempt counted once")
        XCTAssertTrue(model.findTimeouts.stuckOnHome(id))
    }

    /// #809 r2: a link that comes up during the retry delay is still up when the next window opens, so its drop
    /// before ready is no failed attempt (Android's mtuRequested stays set for that link).
    func testALinkThatCameUpDuringTheRetryDelayIsRemembered() {
        mode = .pending
        model.homeShown(true)
        model.connect(scooter.id)
        settle(18_200)
        XCTAssertEqual(model.findTimeouts.count(id), 1, "the first window timed out")
        transport.linkNow() // inside the 1 s retry delay
        settle(1_000)
        transport.drop()
        settle(300)
        XCTAssertEqual(model.findTimeouts.count(id), 1, "the drop of a link that came up isn't a failed attempt")
    }

    /// #809 r2: a window that times out over a link that came up records that attempt once; the link's later drop is
    /// not a second failure (the report would otherwise be due after a single link).
    func testATimeoutThenTheLinksDropIsOneFailure() {
        mode = .pending
        model.connect(scooter.id)
        settle(17_000)
        transport.linkNow()
        settle(1_500)
        let before = model.connectJournal.records(id).map(\.reason)
        XCTAssertEqual(before.filter { $0 == .CONNECT_TIMEOUT }.count, 1, "\(before)")
        transport.drop()
        settle(300)
        let after = model.connectJournal.records(id)
        XCTAssertEqual(ConnectionReport.failedAttempts(after), 1, "\(after.map(\.reason))")
    }

    /// #816 r1: Identify closes a working link and searches; the attempts that follow start with no link up, so their
    /// windows keep opening and timing out (Find it nearby keeps counting).
    func testIdentifysSearchStartsWithNoLinkUp() throws {
        mode = .answer
        model.homeShown(true)
        model.connect(scooter.id)
        settle(3_000)
        let c = try XCTUnwrap(model.connection)
        XCTAssertEqual(c.phase, .ready)
        transport.mode = .pending
        c.identify()
        settle(40_000)
        XCTAssertGreaterThanOrEqual(model.findTimeouts.count(id), 2, "the windows go on after Identify's search")
    }

    /// #816 r1: a link the 18 s window timed out over that then reaches ready has its later drop logged (the timeout's
    /// "already recorded" goes at ready).
    func testALinkReadyAfterItsTimeoutLogsItsDrop() throws {
        mode = .pending
        model.connect(scooter.id)
        settle(17_000)
        transport.linkNow()
        settle(1_500)
        XCTAssertEqual(model.connectJournal.records(id).filter { $0.reason == .CONNECT_TIMEOUT }.count, 1)
        transport.readyNow()
        settle(3_000)
        XCTAssertEqual(model.connection?.phase, .ready)
        transport.drop()
        settle(300)
        let reasons = model.connectJournal.records(id).map(\.reason)
        let afterReady = reasons.split(separator: .AUTHENTICATED_READY, omittingEmptySubsequences: false).last ?? []
        XCTAssertTrue(afterReady.contains(.NATIVE_DISCONNECT), "the drop after ready is logged: \(reasons)")
    }

    /// #809 r2: discovery failures carry CoreBluetooth's code into the event (status_code).
    func testDiscoveryFailuresKeepTheirCode() {
        XCTAssertEqual(BluetoothTransport.lossReason(.serviceMissing(3), wasReady: false), .SERVICE_DISCOVERY_FAILED)
        XCTAssertEqual(BluetoothTransport.lossCode(.serviceMissing(3)), 3)
        XCTAssertEqual(BluetoothTransport.lossCode(.serviceMissing(-1)), -1, "no error: no code")
        XCTAssertEqual(BluetoothTransport.lossCode(.notificationsFailed(14)), 14)
        XCTAssertEqual(BluetoothTransport.lossCode(nil), -1)
    }

    /// #809 r1 F01: the card's recording rule is BleController's flag: a charge recording hides it too.
    func testAChargeRecordingHidesTheCard() {
        mode = .connectFails
        model.homeShown(true)
        model.connect(scooter.id)
        settle(1_000)
        XCTAssertTrue(model.homeFindOffered())
        model.workReasonsSource = { WorkReasons(chargeRecording: true) }
        XCTAssertFalse(model.homeFindOffered(), "a charge recording")
        model.workReasonsSource = { WorkReasons(holding: true) }
        XCTAssertFalse(model.homeFindOffered(), "a measuring hold")
        model.workReasonsSource = nil
        XCTAssertTrue(model.homeFindOffered())
    }

    /// Home's stay: Home shown (nothing pushed over it, no riding mode) with Volt in front and a scooter to show.
    func testHomeStayRule() {
        XCTAssertTrue(HomeStayWatch.shown(path: [], active: true, riding: false, scooter: true))
        XCTAssertFalse(HomeStayWatch.shown(path: [.settings], active: true, riding: false, scooter: true))
        XCTAssertFalse(HomeStayWatch.shown(path: [], active: false, riding: false, scooter: true))
        XCTAssertFalse(HomeStayWatch.shown(path: [], active: true, riding: true, scooter: true))
        XCTAssertFalse(HomeStayWatch.shown(path: [], active: true, riding: false, scooter: false))
    }

    /// The card's words name the scooter (DashboardScreen: dashboardFindNearbyText).
    func testTheCardsWords() {
        XCTAssertEqual(L.findNearbyText("Commuter"),
                       "Commuter isn't answering. If it's on and close by, it may have a new Bluetooth address.")
        XCTAssertEqual(L.findNearbyButton, "Find it nearby")
    }

    private func freshModel(_ m: ReachTransport.Mode) -> (AppModel, ManualScheduler) {
        let other = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: settings,
                             makeScheduler: { [unowned self] in self.clock }, policyClock: clock,
                             ridesRoot: FileManager.default.temporaryDirectory.appendingPathComponent(suite + "-2", isDirectory: true))
        other.store.put(scooter)
        try? other.keys.save(SimulationScene.ownerKey, for: scooter.id)
        other.makeTransport = { [unowned self] _, scheduler in
            ReachTransport(scheduler: scheduler, mode: m,
                           candidate: ScooterCandidate(peripheralID: self.scooter.peripheralID!, hardwareAddress: HardwareAddress(text: self.address)))
        }
        return (other, clock)
    }
}
