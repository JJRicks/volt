// Keep the scooter on while charging (KeepOnHub) against the simulated UT5 MAX on its charger, as a saved scooter,
// behind a stand-in transport and a scripted clock: the one raise to 24 h of a locked, charging scooter whose lock
// duration is shorter, and the rider's value put back on every way the charge or the hold ends (unplugged, full, the
// switch off, Volt ended and opened again); the rider's own change winning; a forgotten scooter's note gone; the stop
// Volt makes on its own waiting for the restore after a full charge (keepOnHolds); Home's line and its one-time
// suggestion. The only writes are the lock duration's: every test checks the writes the scooter received.

import XCTest
import VoltKit
@testable import Volt

/// A saved UT5 MAX's transport answered by SimulationScene, rebuilt on each open with the lock duration the scooter held
/// (a scooter keeps its settings across a reconnect), its battery stepping once a second on the scripted clock.
private final class KeepOnTransport: ConnectionTransport {
    weak var events: TransportEvents?
    private(set) var scene: SimulationScene
    private let scheduler: SessionScheduler
    var charge: SimulationScene.Charge
    private var running = false, generation = 0
    let candidate: ScooterCandidate?
    var advertisedPid: String? = SimulationScene.advertisedPid
    var pluggedIn = true
    /// The lock duration the scooter holds (1 = 6 h, 2 = 12 h, 3 = 24 h) and whether it is locked.
    var lockExpiry: Int
    var locked = true
    /// All writes the scooter received, across reconnects.
    private var earlier: [MutationFrame] = []

    init(scheduler: SessionScheduler, charge: SimulationScene.Charge, candidate: ScooterCandidate?, lockExpiry: Int) {
        self.scheduler = scheduler; self.charge = charge; self.candidate = candidate; self.lockExpiry = lockExpiry
        scene = SimulationScene(scheduler: scheduler, charge: charge)
    }

    var link: ScooterLink { scene.scooter }
    var isSimulated: Bool { false }

    func open() {
        generation += 1; running = true
        earlier += scene.scooter.changes
        // A reopen: the scooter kept what it held (the first open starts from the scripted value).
        if generation > 1, let held = KeepOnTransport.lockExpiry(scene) { lockExpiry = held }
        scene = SimulationScene(scheduler: scheduler, charge: charge)
        scene.pluggedIn = pluggedIn
        scene.locked = locked
        KeepOnTransport.setLockExpiry(scene, lockExpiry)
        let g = generation
        events?.transportConnecting()
        scheduler.after(300) { [weak self] in
            guard let self, self.running, self.generation == g else { return }
            self.events?.transportReady()
            self.tick(g)
        }
    }

    func attach(_ session: Session) { scene.scooter.session = session }
    func shutdown() { running = false; generation += 1; scene.scooter.close() }
    var allChanges: [MutationFrame] { earlier + scene.scooter.changes }

    private func tick(_ g: Int) {
        scheduler.after(1_000) { [weak self] in
            guard let self, self.running, self.generation == g else { return }
            self.scene.pluggedIn = self.pluggedIn
            self.scene.step(); self.tick(g)
        }
    }

    /// The lock duration in the scene's status (the catalogue's readback bits).
    static func lockExpiry(_ scene: SimulationScene) -> Int? {
        guard let f = ScooterCommands.feature(KeepOnCharging.feature), let status = scene.scooter.replies[.vehicle],
              status.count > f.payloadOffset + 1 else { return nil }
        return (Int(status[f.payloadOffset + 1]) & f.readbackMask) >> f.readbackShift
    }
    static func setLockExpiry(_ scene: SimulationScene, _ value: Int) {
        guard let f = ScooterCommands.feature(KeepOnCharging.feature), var status = scene.scooter.replies[.vehicle],
              status.count > f.payloadOffset + 1 else { return }
        let at = f.payloadOffset + 1
        status[at] = UInt8((Int(status[at]) & ~f.readbackMask) | ((value << f.readbackShift) & f.readbackMask))
        scene.scooter.replies[.vehicle] = status
    }
}

final class KeepOnTests: XCTestCase {
    private var suite: String!
    private var settings: UserDefaults!
    private var clock: ManualScheduler!
    private var model: AppModel!
    private var scooter: SavedScooter!
    private var transports: [KeepOnTransport] = []
    private let storage = InMemoryScooterListStorage()
    private let secrets = InMemorySecretBackend()
    /// The real charger's pace, with no limit of its own below 100 unless a test sets one.
    private var charge = SimulationScene.Charge(startPercent: 60, limit: 100)
    private var lockExpiry = 1
    private let wallBase: Int64 = 1_796_000_000_000

    override func setUp() {
        suite = "volt-keep-on-tests-\(UUID().uuidString)"
        settings = UserDefaults(suiteName: suite)!
        clock = ManualScheduler()
        AppModel.makeNoticeCenter = { FakeNoticeCenter() }
        AppModel.makeLiveActivityCenter = { FakeLiveActivityCenter() }
        scooter = SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:05", advertisedPid: SimulationScene.advertisedPid)
        // Range following off (as Android's GuidedTestValidation sets it): these tests count the lock duration's writes only.
        settings.set(false, forKey: "range_follow_mode_" + scooter.id.uuidString)
        makeModel()
    }

    /// The app as launched: a model on this test's settings and stores (a second call is Volt ended and opened again).
    private func makeModel() {
        model = AppModel(storage: storage, secrets: secrets, settings: settings,
                         makeScheduler: { [unowned self] in self.clock }, policyClock: clock)
        model.store.put(scooter)
        try? model.keys.save(SimulationScene.ownerKey, for: scooter.id)
        model.makeTransport = { [unowned self] _, _ in
            let t = KeepOnTransport(scheduler: self.clock, charge: self.charge,
                                    candidate: ScooterCandidate(peripheralID: self.scooter.peripheralID!), lockExpiry: self.lockExpiry)
            if let last = self.transports.last { t.lockExpiry = KeepOnTransport.lockExpiry(last.scene) ?? self.lockExpiry; t.pluggedIn = last.pluggedIn }
            self.transports.append(t)
            return t
        }
        hub.monoSource = { [unowned self] in self.clock.nowMs }
        hub.wallSource = { [unowned self] in self.wallBase + self.clock.nowMs }
    }

    override func tearDown() {
        model.connection?.close()
        settings.removePersistentDomain(forName: suite)
        AppModel.makeNoticeCenter = { SystemNoticeCenter() }
        AppModel.makeLiveActivityCenter = { SystemLiveActivityCenter() }
    }

    private var hub: KeepOnHub { model.keepOn }
    private var transport: KeepOnTransport { transports.last! }
    private var scope: String { scooter.id.uuidString }
    private var scooterValue: Int? { KeepOnTransport.lockExpiry(transport.scene) }
    /// The lock-duration values the scooter was sent, in order (every write must be one of these).
    private var writes: [Int] {
        transport.allChanges.map { change -> Int in
            XCTAssertEqual(change.request.feature, KeepOnCharging.feature, "keep-on writes only the lock duration")
            XCTAssertEqual(change.request.origin, .automaticKeepOn)
            return change.request.value
        }
    }

    private func drainMain() {
        var passes = 0
        while passes < 100, CFRunLoopRunInMode(.defaultMode, 0, true) == .handledSource { passes += 1 }
    }

    /// Runs the scripted clock (one simulated second per step), draining the main queue around each move.
    private func run(_ ms: Int64, step: Int64 = 1_000) {
        var left = ms
        while left > 0 {
            drainMain()
            clock.advance(step); left -= step
            drainMain()
            hub.observe()
        }
    }

    @discardableResult
    private func connect() throws -> ScooterConnection {
        _ = model.connect(scooter.id)
        run(3_000, step: 100)
        let c = try XCTUnwrap(model.connection)
        XCTAssertEqual(c.phase, .ready)
        return c
    }

    private var note: KeepOnCharging.Note? { hub.keepOn.note(scope) }

    // MARK: the raise and the restores

    func testOfferedOnTheUT5MaxAndOffByDefault() throws {
        XCTAssertTrue(hub.offered, "the UT5 MAX's lock duration is a confirmed control")
        XCTAssertFalse(hub.enabled)
        try connect()
        run(10_000)
        XCTAssertEqual(writes, [], "off by default: nothing written")
    }

    func testRaisedOnceThenPutBackWhenUnplugged() throws {
        hub.setEnabled(true)
        XCTAssertEqual(settings.object(forKey: "keep_on_charging") as? Bool, true, "Android's name, backed up")
        try connect()
        run(5_000)
        XCTAssertEqual(writes, [3], "a locked, charging scooter at 6 h: 24 h, once")
        XCTAssertEqual(scooterValue, 3)
        XCTAssertEqual(note?.phase, .raised)
        XCTAssertEqual(hub.backToHours, 6, "Home's line: back to 6 h after")
        run(60_000)
        XCTAssertEqual(writes, [3], "once per charge")
        transport.pluggedIn = false
        run(KeepOnCharging.endMs + 5_000)
        XCTAssertEqual(writes, [3, 1], "three minutes off the charger end the charge: the rider's 6 h back")
        XCTAssertEqual(scooterValue, 1)
        XCTAssertNil(note)
        XCTAssertNil(hub.backToHours)
    }

    func testAFullChargePutsItBackAtOnce() throws {
        charge = SimulationScene.Charge(startPercent: 79.97, limit: 80) // the UT5 MAX stops at its own limit
        hub.setEnabled(true)
        try connect()
        run(2_000)
        XCTAssertEqual(writes, [3])
        run(30_000)
        XCTAssertEqual(writes, [3, 1], "charging stopped at the limit: finished, restored without the three minutes")
        XCTAssertEqual(scooterValue, 1)
    }

    func testTheSwitchTurnedOffMidChargePutsItBack() throws {
        hub.setEnabled(true)
        try connect()
        run(3_000)
        hub.setEnabled(false)
        run(3_000)
        XCTAssertEqual(writes, [3, 1])
        XCTAssertEqual(scooterValue, 1)
        run(30_000)
        XCTAssertEqual(writes, [3, 1], "nothing more this charge")
    }

    func testVoltEndedMidChargePutsItBackAtTheNextConnection() throws {
        hub.setEnabled(true)
        try connect()
        run(3_000)
        XCTAssertEqual(writes, [3])
        // iOS ends Volt; the scooter is unplugged meanwhile; Volt opens again and connects.
        model.connection?.close()
        drainMain()
        transport.pluggedIn = false
        makeModel()
        XCTAssertEqual(note?.phase, .raised, "the restore owed is saved (keep_on_restore<id>, this phone only)")
        try connect()
        run(KeepOnCharging.endMs + 5_000)
        XCTAssertEqual(writes, [1], "the new connection's writes: the rider's 6 h back")
        XCTAssertEqual(scooterValue, 1)
        XCTAssertNil(note)
    }

    func testTheRidersOwnChangeWins() throws {
        hub.setEnabled(true)
        let c = try connect()
        run(3_000)
        XCTAssertEqual(writes, [3])
        // The rider picks 12 h on Controls during the charge.
        _ = c.change(KeepOnCharging.feature, to: 2)
        run(5_000)
        XCTAssertEqual(scooterValue, 2)
        XCTAssertEqual(note?.phase, .done, "no restore over the rider's choice")
        transport.pluggedIn = false
        run(KeepOnCharging.endMs + 5_000)
        XCTAssertEqual(transport.allChanges.map(\.request.value), [3, 2], "Volt's raise, then the rider's own change only")
        XCTAssertEqual(scooterValue, 2)
    }

    func testNoRaiseUnlockedOrAlreadyAt24Hours() throws {
        hub.setEnabled(true)
        lockExpiry = 3
        try connect()
        run(10_000)
        XCTAssertEqual(writes, [], "already 24 h")
        model.connection?.close()
        drainMain()
        transports.last?.locked = false
        lockExpiry = 1
        let unlocked = KeepOnTransport(scheduler: clock, charge: charge, candidate: nil, lockExpiry: 1)
        unlocked.locked = false
        model.makeTransport = { [unowned self] _, _ in self.transports.append(unlocked); return unlocked }
        try connect()
        run(10_000)
        XCTAssertEqual(unlocked.allChanges.count, 0, "unlocked: the scooter can't switch itself off")
    }

    func testAForgottenScootersNoteGoes() throws {
        hub.setEnabled(true)
        try connect()
        run(3_000)
        XCTAssertNotNil(note)
        try? model.keys.remove(for: scooter.id)
        XCTAssertTrue(model.forget(scooter.id))
        XCTAssertNil(note, "nothing is owed to a scooter Volt no longer knows")
        XCTAssertEqual(settings.object(forKey: "keep_on_restore" + scope) == nil, true)
    }

    func testASimulationKeepsItsOwnScope() {
        hub.keepOn.forget(KeepOnHub.simulationScope)
        settings.set(["phase=RAISED"], forKey: "keep_on_restore" + KeepOnHub.simulationScope)
        _ = model.startSimulation()
        drainMain()
        XCTAssertEqual(hub.scope(), KeepOnHub.simulationScope)
        XCTAssertNil(settings.object(forKey: "keep_on_restore" + KeepOnHub.simulationScope), "a simulation starts with no note")
    }

    // MARK: the background stop waits for the restore (keepOnHolds)

    /// The scooter's charge limit (status byte 31) set to its battery level now: charging stops there, finished.
    private func reachLimitNow() {
        let level = transport.scene.batteryPercent
        if var status = transport.scene.scooter.replies[.vehicle], status.count > 32 {
            status[32] = UInt8(level)
            transport.scene.scooter.replies[.vehicle] = status
        }
    }

    func testTheStopVoltMakesOnItsOwnWaitsForTheRestoreAfterAFullCharge() throws {
        hub.setEnabled(true)
        let c = try connect()
        run(2_000)
        XCTAssertEqual(writes, [3])
        // The scooter now takes its time to answer: a restore stays in flight until the change times out.
        transport.scene.scooter.acknowledgesChanges = false
        model.appVisible(false)
        let left = clock.nowMs
        run(4_000)
        reachLimitNow()
        // The next status read (every 2 s) shows the charge finished at its limit: the restore goes out.
        for _ in 0..<8 where writes.count < 2 { run(500, step: 500) }
        XCTAssertEqual(writes, [3, 1], "the restore went out at the charge's end")
        XCTAssertTrue(hub.holds, "the link is kept for it")
        run(left + BackgroundStop.delayMs + 1_000 - clock.nowMs, step: 500)
        XCTAssertEqual(model.keepOnDeferrals, 1, "the ten-second stop waited for keep-on")
        XCTAssertEqual(c.phase, .ready, "still linked while the restore is owed")
        run(KeepOnCharging.sleepHoldMs + 2_000)
        XCTAssertFalse(hub.holds)
        XCTAssertEqual(c.phase, .closed, "then the stop goes ahead (once the restore settles, at the hold's end at the latest)")
        XCTAssertTrue(c.pausedInBackground)
    }

    func testWithoutAHoldTheStopGoesAtTenSeconds() throws {
        hub.setEnabled(true)
        let c = try connect()
        run(2_000)
        model.appVisible(false)
        run(BackgroundStop.delayMs + 1_000)
        XCTAssertEqual(model.keepOnDeferrals, 0, "a raise mid-charge holds nothing: Android's holding() doesn't count keep-on")
        XCTAssertEqual(c.phase, .closed)
    }

    func testTheRidersDisconnectIsNotHeld() throws {
        hub.setEnabled(true)
        let c = try connect()
        run(2_000)
        transport.scene.scooter.acknowledgesChanges = false
        reachLimitNow()
        run(1_500)
        XCTAssertTrue(hub.holds)
        model.disconnect()
        drainMain()
        XCTAssertFalse(hub.holds, "the link closed first: nothing holds")
        XCTAssertEqual(c.phase, .closed)
    }

    // MARK: Home: the suggestion

    func testTheSuggestionShowsOnceAndTurnOnActsOnThisCharge() throws {
        try connect()
        run(3_000)
        XCTAssertFalse(hub.suggested(minutesLeft: 120), "6 h outlasts a 2 h charge")
        XCTAssertTrue(hub.suggested(minutesLeft: 600), "6 h ends before a 10 h charge does")
        hub.tipOnScreen()
        XCTAssertEqual(settings.string(forKey: "keep_on_tip"), KeepOnCharging.tipShown)
        XCTAssertTrue(hub.suggested(minutesLeft: 600), "it stays for this charge until answered")
        XCTAssertEqual(hub.lockHours, 6)
        hub.tipAnswered(turnOn: true)
        XCTAssertEqual(settings.string(forKey: "keep_on_tip"), KeepOnCharging.tipAnswered)
        XCTAssertTrue(hub.enabled)
        XCTAssertFalse(hub.suggested(minutesLeft: 600), "never again")
        run(3_000)
        XCTAssertEqual(writes, [3], "Turn on acts on this charge")
        // Each number is kept with its unit by a no-break space.
        let plain = { (text: String) in text.replacingOccurrences(of: "\u{00A0}", with: " ") }
        XCTAssertEqual(L.hoursShort(6), "6\u{00A0}h")
        XCTAssertEqual(plain(L.keepOnLine(24, 6)), "Lock duration 24 h while charging · back to 6 h after")
        XCTAssertEqual(plain(L.keepOnLineShort(24, 6)), "Lock 24 h · then 6 h")
        XCTAssertEqual(plain(L.keepOnTipText(L.hoursShort(6))),
                       "A locked scooter turns itself off when its lock duration runs out, here after 6 h, before this charge is done. Volt can set 24 h while it charges and put 6 h back after.")
    }

    // MARK: #753's follow-ups

    func testADamagedNoteTimeIsReadAsNoNote() throws {
        // r1 F04: a seen time at Int64.min would stop the app at wall - seen; such a note is read as none.
        settings.set(["phaseRAISED", "rider1", "set3", "wall1796000000000", "failures0", "seen-9223372036854775808"],
                     forKey: "keep_on_restore" + scope)
        XCTAssertNil(note, "out of range: no note")
        XCTAssertNil(KeepOnCharging.Note.decode(["phaseDONE", "rider0", "set0", "wall-1"]))
        XCTAssertNil(KeepOnCharging.Note.decode(["phaseDONE", "rider0", "set0", "wall1", "seen253402300800000"]))
        XCTAssertNotNil(KeepOnCharging.Note.decode(["phaseDONE", "rider0", "set0", "wall0", "seen253402300799999", "off-3"]),
                        "the range's ends, and a negative off read as none (Java's max(0, off))")
        hub.setEnabled(true)
        try connect()
        run(5_000)
        XCTAssertEqual(writes, [3], "charging and locked: the raise, as with no note")
        XCTAssertEqual(note?.phase, .raised)
    }

    func testTheRaiseWaitsForTheNewestLockReport() throws {
        // r1 F05: the scooter's lock push (0x90) after the last status read (0x70) is the lock as it is now.
        let c = try connect()
        let session = try XCTUnwrap(c.session)
        // Right after a status read that says locked, the scooter is unlocked: its next push says so first.
        let statusAt = session.status.observedMs
        while session.status.observedMs == statusAt { run(100, step: 100) }
        transport.scene.locked = false
        let read = session.status.observedMs
        while session.telemetry.metric("lock_status").map({ $0.updatedMs <= read }) ?? true { run(100, step: 100) }
        XCTAssertEqual(session.status.observedMs, read, "no status read since")
        XCTAssertEqual(session.decision("lock").current, 1, "the status still says locked")
        hub.setEnabled(true)
        XCTAssertEqual(writes, [], "the push says unlocked: no raise")
        run(10_000)
        XCTAssertEqual(writes, [], "unlocked: the scooter can't switch itself off")
        transport.scene.locked = true
        run(5_000)
        XCTAssertEqual(writes, [3], "locked again: the raise")
    }

    func testAWriteCancelledInsideTheChangeCallIsSettled() throws {
        // r1 F06: the session's pump can cancel the write before change returns; keep-on hears it and isn't left waiting.
        try connect()
        hub.changeSource = { c, target in
            let request = c.change(KeepOnCharging.feature, to: target, origin: .automaticKeepOn)
            if let s = c.session { c.onKeepOnFinished?(s, .cancelled(feature: KeepOnCharging.feature, reason: .statusStale)) }
            return request
        }
        hub.setEnabled(true)
        XCTAssertEqual(hub.log, ["raise 3"])
        XCTAssertFalse(hub.keepOn.writing, "the cancel settled the raise: nothing left in flight")
        hub.changeSource = nil
    }

    func testTheSuggestionCountsAsShownOnlyInsideTheViewport() {
        // r1 F07: built below the fold (Home's eager page), or in the hidden measuring copy, it hasn't been seen.
        let size = CGSize(width: 200, height: 30)
        XCTAssertTrue(KeepOnHomeLines.onScreen(size, viewport: CGRect(x: 0, y: -100, width: 393, height: 700)), "inside")
        XCTAssertFalse(KeepOnHomeLines.onScreen(size, viewport: CGRect(x: 0, y: -900, width: 393, height: 700)), "below the fold")
        XCTAssertFalse(KeepOnHomeLines.onScreen(size, viewport: CGRect(x: 0, y: 20, width: 393, height: 700)), "a third showing")
        XCTAssertTrue(KeepOnHomeLines.onScreen(size, viewport: CGRect(x: 0, y: 15, width: 393, height: 700)), "half showing")
        XCTAssertTrue(KeepOnHomeLines.onScreen(size, viewport: nil), "outside a scroll view: as laid out")
        XCTAssertFalse(KeepOnHomeLines.onScreen(.zero, viewport: nil), "not laid out")
    }

    func testAShownSuggestionNotAnsweredNeverReturnsInALaterRun() throws {
        try connect()
        run(3_000)
        hub.tipOnScreen()
        model.connection?.close()
        drainMain()
        makeModel()
        try connect()
        run(3_000)
        XCTAssertFalse(hub.suggested(minutesLeft: 600), "shown once ever (keep_on_tip: shown)")
    }
}
