// Range follows the drive mode (RangeFollowHub: ScooterService.followRangeMode) against the simulated UT5 MAX, with a
// saved UT5 MAX chosen, on a scripted clock: the parked scooter's range estimate set once per drive mode (Sport → 3, Eco
// and Walk → the Eco estimate where offered, else D), through the Controls page's gated change with origin
// AUTOMATIC_RANGE_FOLLOW; nothing with the choice off, while riding, while another change waits, on stale readings or on
// another model; a try never repeated (a refused or unconfirmed one included) until the choice changes; and the
// simulator's tries forgotten when a simulation starts or ends (ScooterService.setSimulation). Every test checks the
// writes the simulated scooter received. Synthetic data only.

import XCTest
import VoltKit
@testable import Volt

final class RangeFollowTests: XCTestCase {
    private var suite: String!
    private var settings: UserDefaults!
    private var clock: ManualScheduler!
    private var model: AppModel!
    private var scooter: SavedScooter!

    override func setUp() {
        suite = "volt-range-follow-tests-\(UUID().uuidString)"
        settings = UserDefaults(suiteName: suite)!
        clock = ManualScheduler()
        AppModel.makeNoticeCenter = { FakeNoticeCenter() }
        AppModel.makeLiveActivityCenter = { FakeLiveActivityCenter() }
        model = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: settings,
                         makeScheduler: { [unowned self] in self.clock }, policyClock: clock)
        scooter = SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:07", advertisedPid: SimulationScene.advertisedPid)
        model.store.put(scooter)
        model.select(scooter.id)
    }

    override func tearDown() {
        model.connection?.close()
        settings.removePersistentDomain(forName: suite)
        AppModel.makeNoticeCenter = { SystemNoticeCenter() }
        AppModel.makeLiveActivityCenter = { SystemLiveActivityCenter() }
    }

    private var hub: RangeFollowHub { model.rangeFollow }
    private static let feature = RangeFollowHub.feature

    private func drainMain() {
        var passes = 0
        while passes < 100, CFRunLoopRunInMode(.defaultMode, 0, true) == .handledSource { passes += 1 }
    }

    /// Runs the scripted clock a step at a time, draining the main queue around each move.
    private func run(_ ms: Int64, step: Int64 = 500) {
        var left = ms
        while left > 0 {
            drainMain()
            clock.advance(step); left -= step
            drainMain()
            hub.observe()
        }
    }

    private func scene(_ c: ScooterConnection) throws -> SimulationScene {
        try XCTUnwrap((c.transport as? SimulatedTransport)?.scene)
    }

    /// The range estimate the scooter holds (its status reply, by the catalogue's readback bits).
    private func held(_ scene: SimulationScene) -> Int? {
        guard let f = ScooterCommands.feature(Self.feature), let status = scene.scooter.replies[.vehicle],
              status.count > f.payloadOffset + 1 else { return nil }
        return (Int(status[f.payloadOffset + 1]) & f.readbackMask) >> f.readbackShift
    }
    private func setHeld(_ scene: SimulationScene, _ value: Int) {
        guard let f = ScooterCommands.feature(Self.feature), var status = scene.scooter.replies[.vehicle],
              status.count > f.payloadOffset + 1 else { return }
        let at = f.payloadOffset + 1
        status[at] = UInt8((Int(status[at]) & ~f.readbackMask) | ((value << f.readbackShift) & f.readbackMask))
        scene.scooter.replies[.vehicle] = status
    }

    /// The values the scooter was sent: every one the range estimate's, from the follower.
    private func writes(_ scene: SimulationScene) -> [Int] {
        scene.scooter.changes.map { change -> Int in
            XCTAssertEqual(change.request.feature, Self.feature, "range follow writes only the range estimate")
            XCTAssertEqual(change.request.origin, .automaticRangeFollow)
            return change.request.value
        }
    }

    /// A simulation of the UT5 MAX, parked, holding the D estimate (2, the simulator's own), connected and reporting.
    private func simulate(holding value: Int = 2) throws -> (ScooterConnection, SimulationScene) {
        let c = model.startSimulation()
        let s = try scene(c)
        setHeld(s, value)
        run(4_000)
        XCTAssertEqual(c.phase, .ready)
        return (c, s)
    }

    /// The Eco estimate where the model offers it, else D (RangeFollowPolicy.target).
    private func eco(_ c: ScooterConnection) throws -> Int {
        let offered = try XCTUnwrap(c.session).decision(Self.feature).values
        return try XCTUnwrap(RangeFollowPolicy.target(pid: 2538, ridingMode: 2, offered: offered), "offered \(offered)")
    }

    // MARK: the writes

    func testSportFollowsOnceThroughTheGate() throws {
        XCTAssertTrue(model.followsRidingMode, "on unless turned off")
        let (c, s) = try simulate()
        XCTAssertEqual(c.session?.decision(Self.feature).values.sorted(), [2, 3, 4], "the simulator offers E/D/S, as Android's")
        XCTAssertEqual(s.driveMode, 3)
        XCTAssertEqual(writes(s), [3], "Sport: the Sport estimate, once")
        XCTAssertEqual(held(s), 3)
        XCTAssertEqual(hub.log, [3])
        run(20_000)
        XCTAssertEqual(writes(s), [3], "never again for the same mode")
        XCTAssertEqual(c.session?.decision(Self.feature).current, 3)
    }

    func testEachDriveModeOnceAndBack() throws {
        let (c, s) = try simulate()
        let ecoEstimate = try eco(c)
        c.setSimulatedDriveMode(2)
        run(4_000)
        XCTAssertEqual(writes(s), [3, ecoEstimate], "Eco: the Eco estimate (D where none)")
        XCTAssertEqual(held(s), ecoEstimate)
        if s.driveModes.contains(11) {
            c.setSimulatedDriveMode(11)
            run(4_000)
            XCTAssertEqual(writes(s), [3, ecoEstimate], "Walk wants what Eco set: nothing to write")
        }
        c.setSimulatedDriveMode(3)
        run(4_000)
        XCTAssertEqual(writes(s), [3, ecoEstimate, 3], "back to Sport")
    }

    func testAlreadyMatchingWritesNothing() throws {
        let (_, s) = try simulate(holding: 3)
        run(10_000)
        XCTAssertEqual(writes(s), [], "the scooter already holds Sport's estimate")
    }

    // MARK: the guards

    func testTheChoiceOffWritesNothingAndOnLooksAtOnce() throws {
        model.followRidingMode(false)
        XCTAssertEqual(settings.object(forKey: "range_follow_mode_" + scooter.id.uuidString) as? Bool, false, "Android's key")
        let (_, s) = try simulate()
        run(10_000)
        XCTAssertEqual(writes(s), [], "a fixed choice: nothing written")
        model.followRidingMode(true)
        drainMain()
        XCTAssertEqual(writes(s), [3], "turned on: the follower looks at once (changed())")
    }

    func testARideWaitsUntilParked() throws {
        let c = model.startSimulation()
        let s = try scene(c)
        setHeld(s, 2)
        s.locked = false
        s.scene = .riding
        run(15_000)
        XCTAssertEqual(writes(s), [], "moving: not parked, so nothing (the gate would refuse it too)")
        s.scene = .parked
        run(10_000)
        XCTAssertEqual(writes(s), [3], "stopped: caught up, once")
    }

    func testNothingWhileAnotherChangeWaits() throws {
        let (c, s) = try simulate(holding: 3)
        s.scooter.acknowledgesChanges = false
        // The rider's own change, left unanswered: pending.
        guard case .sent = c.change("lock_expiry", to: 2) else { return XCTFail("the rider's change goes out") }
        c.setSimulatedDriveMode(2)
        run(1_500)
        XCTAssertNotNil(c.session?.pendingChange)
        XCTAssertEqual(s.scooter.changes.filter { $0.request.feature == Self.feature }.count, 0, "another change in flight: the follower waits")
        XCTAssertEqual(hub.log, [])
    }

    func testAnUnconfirmedTryIsNeverRepeated() throws {
        let c = model.startSimulation()
        let s = try scene(c)
        setHeld(s, 2)
        s.scooter.appliesChanges = false // acknowledges, keeps its old value: never confirmed
        run(60_000)
        XCTAssertEqual(writes(s), [3], "one try for Sport, however long it reads back otherwise")
        XCTAssertEqual(held(s), 2)
        XCTAssertEqual(hub.log, [3])
        _ = c
    }

    /// A status over 7 s old is stale: a drive mode change waits for a fresh one. The silence stays under the session's
    /// 12 s silence limit (Session.silenceLimitMs), so the link stays up throughout.
    func testStaleReadingsWriteNothing() throws {
        let (c, s) = try simulate(holding: 3)
        XCTAssertEqual(writes(s), [], "Sport already: nothing")
        let ecoEstimate = try eco(c)
        s.scooter.silent = true // no status replies: the status goes stale; the pushes (the drive mode) go on
        run(7_500)
        c.setSimulatedDriveMode(2)
        run(1_500)
        XCTAssertEqual(c.phase, .ready, "the link is still up")
        XCTAssertEqual(writes(s), [], "Eco, but no status under 7 s old: not fresh, nothing")
        XCTAssertEqual(hub.log, [])
        s.scooter.silent = false
        run(4_000)
        XCTAssertEqual(writes(s), [ecoEstimate], "a fresh status again: one write")
    }

    func testAnotherModelIsNeverWritten() throws {
        let other = try XCTUnwrap(SimulatorModels.entries.first { ModelRegistry.rangeFollowProduct($0.descriptor) == 0 && $0.pid != "" })
        model.chooseSimulatedModel(other)
        let c = model.startSimulation()
        let s = try scene(c)
        run(15_000)
        XCTAssertEqual(c.phase, .ready)
        XCTAssertEqual(writes(s), [], "\(other.name): range follow is the UT5 MAX's only")
    }

    func testNoScooterChosenWritesNothing() throws {
        _ = model.forget(scooter.id)
        XCTAssertNil(model.activeScooter)
        let c = model.startSimulation()
        let s = try scene(c)
        setHeld(s, 2)
        run(10_000)
        XCTAssertEqual(writes(s), [], "Android's attempts key is \"\" without a profile: nothing")
    }

    // MARK: the simulator's own tries

    func testASimulationStartsWithNoTries() throws {
        let (c, s) = try simulate()
        XCTAssertEqual(writes(s), [3])
        model.exitSimulation()
        drainMain()
        let next = model.startSimulation()
        XCTAssertFalse(next === c)
        let fresh = try scene(next)
        setHeld(fresh, 0)
        run(4_000)
        XCTAssertEqual(writes(fresh), [3], "forgotten at the toggle (setSimulation): the new simulation tries again")
        XCTAssertEqual(hub.log, [3, 3])
    }

    func testTheSimulatorsTriesAreKeptApart() {
        let policy = RangeFollowPolicy()
        let real = scooter.id.uuidString, simulated = RangeFollowPolicy.simulationKey(real)
        func next(_ key: String) -> Int? {
            policy.next(profile: key, pid: 2538, mode: 3, offered: [2, 3, 4], current: 0, connected: true, ready: true, busy: false,
                        fresh: true, enabled: true)
        }
        XCTAssertEqual(next(real), 3)
        hub.simulationToggled()
        XCTAssertNotEqual(real, simulated)
        // The hub's own policy: the real scooter's try survives a toggle; the simulator's doesn't.
        XCTAssertEqual(hub.policy.next(profile: real, pid: 2538, mode: 3, offered: [2, 3, 4], current: 0, connected: true, ready: true,
                                       busy: false, fresh: true, enabled: true), 3)
        hub.simulationToggled()
        XCTAssertNil(hub.policy.next(profile: real, pid: 2538, mode: 3, offered: [2, 3, 4], current: 0, connected: true, ready: true,
                                     busy: false, fresh: true, enabled: true), "a real scooter's try is kept across a toggle")
        XCTAssertEqual(hub.policy.next(profile: simulated, pid: 2538, mode: 3, offered: [2, 3, 4], current: 0, connected: true, ready: true,
                                       busy: false, fresh: true, enabled: true), 3)
        hub.simulationToggled()
        XCTAssertEqual(hub.policy.next(profile: simulated, pid: 2538, mode: 3, offered: [2, 3, 4], current: 0, connected: true, ready: true,
                                       busy: false, fresh: true, enabled: true), 3, "the simulator's is forgotten")
    }

    // MARK: #878 r1 F05: the command log names the origin; #877: a guided test holds following

    /// This test's range-estimate events in the app's command log, from `since` on.
    private func rangeEvents(since: Int64) -> [CommandLog.Command] {
        model.commandLog.snapshot().compactMap { record -> CommandLog.Command? in
            guard case .command(let c) = record, c.key == Self.feature, c.wallMs >= since else { return nil }
            return c
        }
    }
    private func wallNow() -> Int64 { Int64(Date().timeIntervalSince1970 * 1000) }

    /// Every end of an automatic write is logged as AUTOMATIC_RANGE_FOLLOW (BleController.logMutation logs the request's
    /// origin): confirmed by readback, rejected by the scooter, acknowledged and never applied (the change timeout, which
    /// ends the link), and cut by the link closing. The rider's own change of the same control logs as USER.
    func testTheCommandLogNamesRangeFollowing() throws {
        let since = wallNow()
        func events(after count: Int) -> [CommandLog.Command] { Array(rangeEvents(since: since).dropFirst(count)) }
        // Confirmed.
        let (c, s) = try simulate()
        XCTAssertEqual(writes(s), [3])
        let confirmed = rangeEvents(since: since)
        XCTAssertEqual(confirmed.map(\.origin), [.automaticRangeFollow], "\(confirmed)")
        XCTAssertEqual(confirmed.first?.outcome, .READBACK_SAME)
        // Rejected by the scooter (Eco's estimate).
        s.scooter.refusesChanges = 3
        var count = rangeEvents(since: since).count
        c.setSimulatedDriveMode(2)
        run(3_000)
        let rejected = events(after: count)
        XCTAssertEqual(rejected.map(\.origin), [.automaticRangeFollow], "\(rejected)")
        XCTAssertEqual(rejected.first?.outcome, .REJECTED)
        // Acknowledged, never applied: the change timeout ends the link (Session.changeTimedOut).
        s.scooter.refusesChanges = nil
        s.scooter.appliesChanges = false
        XCTAssertTrue(s.driveModes.contains(11))
        count = rangeEvents(since: since).count
        c.setSimulatedDriveMode(11) // Walk wants the Eco estimate: a new try
        run(12_000)
        let timedOut = events(after: count)
        XCTAssertFalse(timedOut.isEmpty)
        XCTAssertEqual(timedOut.first?.origin, .automaticRangeFollow, "the timed-out end: \(timedOut)")
        XCTAssertNotEqual(timedOut.first?.outcome, .READBACK_SAME)
        XCTAssertEqual(timedOut.map(\.origin).filter { $0 != .automaticRangeFollow }, [], "every end since: \(timedOut)")
        // The link came back as a fresh simulated scooter (SimulatedTransport.open): its scene, not the retired one.
        let again = try XCTUnwrap(model.connection)
        XCTAssertEqual(again.phase, .ready)
        let fresh = try scene(again)
        XCTAssertFalse(fresh === s, "a fresh scene after the timeout")
        // Cut by the link closing: a write the scooter never answers, then the connection closes.
        fresh.scooter.acknowledgesChanges = false
        count = rangeEvents(since: since).count
        again.setSimulatedDriveMode(2)
        run(1_500)
        XCTAssertNotNil(again.session?.pendingChange, "the write is out, unanswered")
        again.close()
        drainMain()
        let cut = events(after: count)
        XCTAssertEqual(cut.map(\.origin), [.automaticRangeFollow], "the link's end: \(cut)")
        // The rider's own change of the same control still logs as USER.
        model.followRidingMode(false)
        _ = model.startSimulation()
        run(4_000)
        let mine = try XCTUnwrap(model.connection)
        count = rangeEvents(since: since).count
        guard case .sent = mine.change(Self.feature, to: 4) else { return XCTFail("the rider's change goes out") }
        run(3_000)
        XCTAssertEqual(events(after: count).map(\.origin), [.user])
    }

    /// A running Experimental controls try (Session.testing, Android's ble.testing()) holds following: nothing is asked
    /// for while it runs, and nothing counts as a try; once it ends, the change is followed.
    func testAGuidedTestHoldsFollowing() throws {
        var running = true
        hub.testingSource = { _ in running }
        let (c, s) = try simulate(holding: 2)
        run(6_000)
        XCTAssertEqual(hub.log, [], "Sport while a try runs: held")
        XCTAssertEqual(writes(s), [])
        running = false
        run(3_000)
        XCTAssertEqual(writes(s), [3], "the try over: followed, once")
        _ = c
    }
}
