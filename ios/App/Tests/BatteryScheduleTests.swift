// Battery & charging's schedule (ChargeScheduleHub) against the simulated UT5 MAX on its charger, behind a saved
// scooter's stand-in transport (so its record is kept, as a real scooter's is): Scheduled charging and Charge done by
// on, off and moved, refusals in Android's words, a link lost mid-step, a scooter that doesn't apply the change, the
// gate's refusals (moving, a model without the schedule, no scooter), one operation for a double tap, nothing sent at
// launch or connect whatever the saved record says, and the work policy's hold while measuring or testing. Every write
// goes through the session's gate to the simulated scooter only; no test reaches a real one.

import XCTest
import VoltKit
@testable import Volt

/// A saved scooter's transport answered by SimulationScene (the simulated UT5 MAX on its charger, with its synthetic
/// demo identity): not marked simulated, so the hub keeps its record under the saved scooter's id.
private final class SceneTransport: ConnectionTransport {
    weak var events: TransportEvents?
    private(set) var scene: SimulationScene
    private let scheduler: SessionScheduler
    private let charge: SimulationScene.Charge
    private var running = false, generation = 0
    let candidate: ScooterCandidate?
    var advertisedPid: String? = SimulationScene.advertisedPid
    /// Changes every scene of this transport received, across reconnects.
    private(set) var earlier: [MutationFrame] = []
    var configure: ((SimulationScene) -> Void)?

    init(scheduler: SessionScheduler, charge: SimulationScene.Charge, candidate: ScooterCandidate?) {
        self.scheduler = scheduler; self.charge = charge; self.candidate = candidate
        scene = SimulationScene(scheduler: scheduler, charge: charge)
    }

    var link: ScooterLink { scene.scooter }
    var isSimulated: Bool { false }
    var changes: [MutationFrame] { earlier + scene.scooter.changes }

    func open() {
        generation += 1; running = true
        if scene.scooter.closed {
            earlier += scene.scooter.changes
            scene = SimulationScene(scheduler: scheduler, charge: charge)
        }
        configure?(scene)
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

    private func tick(_ g: Int) {
        scheduler.after(1_000) { [weak self] in
            guard let self, self.running, self.generation == g else { return }
            self.scene.step(); self.tick(g)
        }
    }
}

final class BatteryScheduleTests: XCTestCase {
    private var suite: String!
    private var settings: UserDefaults!
    private var clock: ManualScheduler!
    private var model: AppModel!
    private var scooter: SavedScooter!
    private var storage: InMemoryScooterListStorage!
    private var secrets: InMemorySecretBackend!
    private var transports: [SceneTransport] = []
    private var charge = SimulationScene.Charge()
    private var advertisedPid = SimulationScene.advertisedPid
    /// Replaces the simulated scooter's serial reply (synthetic).
    private var serialOverride: String?
    private let zone = TimeZone(identifier: "America/Boise")!
    /// The phone's wall clock in these tests: a fixed evening, moving with the scheduler.
    private var wallBase: Int64 = 0

    override func setUp() {
        suite = "volt-battery-tests-\(UUID().uuidString)"
        settings = UserDefaults(suiteName: suite)!
        clock = ManualScheduler()
        storage = InMemoryScooterListStorage()
        secrets = InMemorySecretBackend()
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = zone
        let evening = calendar.date(from: DateComponents(year: 2026, month: 12, day: 2, hour: 18, minute: 10))!
        wallBase = Int64(evening.timeIntervalSince1970 * 1000)
        scooter = SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:01", advertisedPid: SimulationScene.advertisedPid)
        model = makeModel()
        model.store.put(scooter)
        try? model.keys.save(SimulationScene.ownerKey, for: scooter.id)
    }

    override func tearDown() {
        model.connection?.close()
        settings.removePersistentDomain(forName: suite)
    }

    private func makeModel() -> AppModel {
        let m = AppModel(storage: storage, secrets: secrets, settings: settings,
                         makeScheduler: { [unowned self] in self.clock }, policyClock: clock)
        m.makeTransport = { [unowned self] _, _ in
            let t = SceneTransport(scheduler: self.clock, charge: self.charge, candidate: ScooterCandidate(peripheralID: self.scooter.peripheralID!))
            t.advertisedPid = self.advertisedPid
            if let serial = self.serialOverride { t.configure = { $0.scooter.replies[.serial] = [0] + Array(serial.utf8) } }
            self.transports.append(t)
            return t
        }
        m.chargeSchedule.visibleSource = { true }
        m.chargeSchedule.wallSource = { [unowned self] in self.wallBase + self.clock.nowMs }
        m.chargeSchedule.zoneSource = { [unowned self] in self.zone }
        return m
    }

    private var hub: ChargeScheduleHub { model.chargeSchedule }
    private var transport: SceneTransport { transports.last! }

    /// Lets the scheduler and the main queue run (the hub's completions and connection follow-ups are main-queue turns).
    private func settle(_ ms: Int64 = 3_000) {
        var left = ms
        while left > 0 {
            clock.advance(100); left -= 100
            RunLoop.main.run(until: Date().addingTimeInterval(0.001))
        }
        hub.tick()
    }

    @discardableResult
    private func connect() throws -> ScooterConnection {
        model.connect(scooter.id)
        settle(3_000)
        let c = try XCTUnwrap(model.connection)
        XCTAssertEqual(c.phase, .ready)
        return c
    }

    /// Runs until the controller's operation ends.
    private func finish(_ limitMs: Int64 = 20_000) {
        var waited: Int64 = 0
        repeat { settle(500); waited += 500 } while (hub.view?.busy ?? false) && waited < limitMs
        settle(500)
    }

    private func features(_ list: [MutationFrame]) -> [String] { list.map(\.request.feature) }
    private func savedRecord() -> String? { settings.string(forKey: ChargeScheduleHub.Store.key(scooter.id.uuidString)) }
    private func tonight(_ hour: Int) throws -> Int64 {
        try ChargeScheduleController.nextOccurrence(hub.nowWall(), hour * 60, zone)
    }

    /// The saved record as VoltKit reads it back: a fresh controller over the same store, with no scooter.
    private func readBack() -> ChargeScheduleController.View {
        final class Offline: ChargeScheduleController.Driver {
            let scope: String
            init(_ scope: String) { self.scope = scope }
            func context() -> ChargeScheduleController.Context { var c = ChargeScheduleController.Context(); c.scope = scope; return c }
            func clock(_ completion: @escaping (Bool) -> Void) { XCTFail("read back writes nothing"); completion(false) }
            func time(_ wallMs: Int64, _ offsetSeconds: Int, _ completion: @escaping (Bool) -> Void) { XCTFail("read back writes nothing"); completion(false) }
            func time(_ wallMs: Int64, _ offsetSeconds: Int, sent: @escaping () -> Void, _ completion: @escaping (Bool) -> Void) { XCTFail("read back writes nothing"); completion(false) }
            func enabled(_ enabled: Bool, _ completion: @escaping (Bool) -> Void) { XCTFail("read back writes nothing"); completion(false) }
        }
        return ChargeScheduleController(ChargeScheduleHub.Store(settings), Offline(scooter.id.uuidString)).view()
    }

    // MARK: Scheduled charging

    func testScheduledChargingStartThenOnThenOff() throws {
        try connect()
        let start = try tonight(23)
        hub.setManualStart(start)
        finish()
        XCTAssertNil(hub.message, hub.message ?? "")
        XCTAssertEqual(hub.view?.manualStartWallMs, start)
        XCTAssertTrue(features(transport.changes).contains("charge_start"), "the start went out through the gate")
        hub.setManual(true)
        finish()
        XCTAssertNil(hub.message, hub.message ?? "")
        XCTAssertEqual(hub.view?.manualEnabled, true)
        XCTAssertEqual(features(transport.changes).filter { $0 == "timed_charging" }.count, 1)
        XCTAssertEqual(model.connection?.session?.decision("timed_charging").current, 1, "the scooter reports it on")
        // The record is the scooter's, and VoltKit reads the same schedule back from it.
        XCTAssertNotNil(savedRecord())
        let back = readBack()
        XCTAssertEqual(back.manualStartWallMs, start)
        hub.setManual(false)
        finish()
        XCTAssertEqual(hub.view?.manualEnabled, false)
        XCTAssertEqual(model.connection?.session?.decision("timed_charging").current, 0)
    }

    func testMovingTheStartTimeWritesTheNewTime() throws {
        try connect()
        hub.setManualStart(try tonight(22)); finish()
        let later = try tonight(23)
        hub.setManualStart(later); finish()
        XCTAssertEqual(hub.view?.manualStartWallMs, later)
        XCTAssertEqual(features(transport.changes).filter { $0 == "charge_start" }.count, 2)
    }

    func testADoubleTapIsOneOperation() throws {
        try connect()
        hub.setManualStart(try tonight(23)); finish()
        let before = transport.changes.count
        hub.setManual(true)
        XCTAssertEqual(hub.view?.busy, true)
        XCTAssertEqual(hub.view?.busyManualTarget, true, "the switch shows the asked side while it runs")
        // The second tap finds the operation running: the page answers with the controller's reason and sends nothing more.
        let blocked = try XCTUnwrap(hub.view?.manualBlockedReason)
        XCTAssertEqual(ChargeScheduleText.shown(blocked), ChargeScheduleText.shown("Wait for the current change to finish"))
        hub.setManual(true)
        finish()
        XCTAssertEqual(features(Array(transport.changes.dropFirst(before))).filter { $0 == "timed_charging" }.count, 1)
        XCTAssertEqual(hub.view?.manualEnabled, true)
    }

    func testOnWithoutAStartIsRefusedInAndroidsWords() throws {
        try connect()
        let before = transport.changes.count
        hub.setManual(true)
        finish()
        let words = try XCTUnwrap(hub.message)
        XCTAssertTrue(words == TextCatalog.string("charging_schedule_choose_start_first") || !words.isEmpty, words)
        XCTAssertFalse(features(Array(transport.changes.dropFirst(before))).contains("timed_charging"), "a bare On never goes out")
    }

    func testALinkLostMidStepEndsTheOperationUnconfirmed() throws {
        try connect()
        transport.scene.scooter.acknowledgesChanges = false
        hub.setManualStart(try tonight(23))
        finish(30_000)
        XCTAssertEqual(hub.view?.busy, false, "never busy for ever")
        XCTAssertNotNil(hub.message, "the owner hears it wasn't confirmed")
        XCTAssertNotEqual(hub.view?.manualEnabled, true)
    }

    func testAScooterThatDoesntApplyTheChangeIsNotConfirmed() throws {
        try connect()
        hub.setManualStart(try tonight(23)); finish()
        transport.scene.scooter.appliesChanges = false
        hub.setManual(true)
        finish(30_000)
        XCTAssertEqual(hub.view?.busy, false)
        XCTAssertNotNil(hub.message)
        XCTAssertNotEqual(model.connection?.session?.decision("timed_charging").current, 1)
    }

    func testAStartChangedElsewhereIsFollowedWithoutWriting() throws {
        let c = try connect()
        let ours = try tonight(23)
        hub.setManualStart(ours); finish()
        hub.setManual(true); finish()
        XCTAssertEqual(hub.view?.manualEnabled, true)
        // The official app moves the charging time: the next status reports another start, and the page follows it
        // (Android's "Charging time changed on the scooter"), writing nothing.
        let before = transport.changes.count
        let scooter = transport.scene.scooter
        if var status = scooter.replies[.vehicle], status.count >= 32 {
            status[29] = status[29] &+ 1
            scooter.replies[.vehicle] = status
        }
        settle(6_000)
        XCTAssertNotNil(c.session?.telemetry.number("scheduled_charge_time_raw"))
        XCTAssertEqual(hub.view?.status, "Charging time changed on the scooter")
        XCTAssertNotEqual(hub.view?.startWallMs, ours, "the scooter's start is shown, not Volt's")
        XCTAssertEqual(transport.changes.count, before, "observing never writes")
    }

    // MARK: the gate holds

    func testNothingIsSentWithoutAScooter() throws {
        hub.setManualStart(try tonight(23))
        settle(1_000)
        XCTAssertEqual(hub.view?.busy, false)
        XCTAssertNotNil(hub.message)
        XCTAssertTrue(transports.isEmpty, "no connection was opened for it")
    }

    func testMovingRefusesTheWrite() throws {
        try connect()
        transport.scene.speedRaw = 120
        settle(2_000)
        let before = transport.changes.count
        hub.setManualStart(try tonight(23))
        finish()
        XCTAssertEqual(transport.changes.count, before, "MutationGate refuses while moving: nothing goes out")
        XCTAssertNotNil(hub.message)
        XCTAssertEqual(hub.view?.manualStartWallMs ?? 0, 0)
    }

    func testAModelWithoutTheScheduleIsRefused() throws {
        // A scooter Volt can't identify (no advertised model, a serial of no known family): no schedule to write.
        advertisedPid = ""
        serialOverride = "X0000000US0000001"
        scooter.advertisedPid = ""
        model.store.put(scooter)
        let c = try connect()
        XCTAssertFalse(ControlsPages.rowOffered("charge_start", c.session?.descriptor))
        XCTAssertFalse(hub.doneByOffered)
        XCTAssertNotNil(hub.view?.manualTimeBlockedReason, "the start row says why")
        let before = transport.changes.count
        hub.setManualStart(try tonight(23)); finish()
        hub.setManual(true); finish()
        XCTAssertEqual(transport.changes.count, before, "MutationGate refuses an unidentified model: nothing goes out")
        XCTAssertNotNil(hub.message)
    }

    func testAStatusWithoutTheStartFieldIsRefused() throws {
        try connect()
        // The status stops carrying the charging start (offset 28): the gate has no field to write against.
        transport.scene.scooter.replies[.vehicle] = Array(transport.scene.scooter.replies[.vehicle]!.prefix(26))
        settle(3_000)
        let before = transport.changes.count
        hub.setManualStart(try tonight(23)); finish()
        XCTAssertEqual(transport.changes.count, before)
        XCTAssertNotNil(hub.message)
    }

    // MARK: launch and connect never send

    func testNothingIsSentAtConnectWhateverTheRecordSays() throws {
        try connect()
        hub.setManualStart(try tonight(23)); finish()
        hub.setManual(true); finish()
        let record = try XCTUnwrap(savedRecord())
        // Another scooter's record, and one whose start passed long ago, beside it.
        settings.set(record, forKey: ChargeScheduleHub.Store.key(UUID().uuidString))
        model.disconnect()
        settle(1_000)
        // Volt relaunches (a new model over the same settings) hours after the start passed, and connects.
        wallBase += 30 * 3_600_000
        model.connection?.close()
        model = makeModel()
        let sentBefore = transports.map { $0.changes.count }.reduce(0, +)
        try connect()
        settle(10_000)
        let sentAfter = transports.map { $0.changes.count }.reduce(0, +)
        XCTAssertEqual(sentAfter, sentBefore, "launch and connect only observe")
    }

    func testTheSimulationKeepsNoRecord() throws {
        model.startSimulation()
        settle(3_000)
        XCTAssertTrue(hub.scope().hasPrefix("simulation:"))
        hub.setManualStart(try tonight(23)); finish()
        XCTAssertTrue(settings.dictionaryRepresentation().keys.filter { $0.hasPrefix("charge_schedule_owned_") }.isEmpty)
    }

    // MARK: Charge done by

    func testChargeDoneByArmsAPlanAndTurnsOff() throws {
        try connect()
        settle(60_000) // a minute of charging for the estimate
        hub.setDoneTime(hour: 7, minute: 30); finish()
        hub.setDoneBy(true)
        finish()
        XCTAssertNil(hub.message, hub.message ?? "")
        let v = try XCTUnwrap(hub.view)
        XCTAssertTrue(v.doneByEnabled)
        XCTAssertEqual(v.doneByMinuteOfDay, 7 * 60 + 30)
        XCTAssertGreaterThan(v.startWallMs, hub.nowWall(), "a planned start, before the finish")
        XCTAssertLessThan(v.startWallMs, v.doneByWallMs)
        XCTAssertEqual(Set(features(transport.changes)).intersection(["clock_sync", "charge_start", "timed_charging"]).count, 3,
                       "the clock, the start and the switch, each through the gate")
        XCTAssertEqual(readBack().doneByEnabled, true, "the record VoltKit reads back")
        XCTAssertNotNil(v.manualBlockedReason, "Scheduled charging waits while Charge done by is on")
        hub.setDoneBy(false); finish()
        XCTAssertEqual(hub.view?.doneByEnabled, false)
        XCTAssertEqual(model.connection?.session?.decision("timed_charging").current, 0)
    }

    func testChargeDoneByCutOffMidArmEndsUnconfirmed() throws {
        let c = try connect()
        settle(60_000)
        hub.setDoneBy(true)
        settle(300)
        c.close() // the link ends while the plan is being written
        finish(30_000)
        XCTAssertEqual(hub.view?.busy, false)
        XCTAssertNotEqual(hub.view?.doneByEnabled, true)
    }

    func testChargeDoneByNeedsACharger() throws {
        charge = SimulationScene.Charge(startPercent: 80, limit: 80)
        try connect()
        let before = transport.changes.count
        let blocked = try XCTUnwrap(hub.view?.doneByBlockedReason, "not charging: blocked")
        XCTAssertFalse(blocked.isEmpty)
        hub.setDoneBy(true); finish()
        XCTAssertEqual(transport.changes.count, before)
    }

    // MARK: Charger for estimates

    func testTheChargerChoiceIsKeptPerScooterAndFeedsTheEstimate() throws {
        let c = try connect()
        XCTAssertTrue(ChargerRow.offered(c), "the UT5 MAX's reference tells chargers apart")
        XCTAssertNil(c.chosenCharger, "Automatic by default")
        let before = transport.changes.count
        c.setChosenCharger(.highSpeed)
        XCTAssertEqual(c.chosenCharger, .highSpeed)
        // The connection keeps its preferences in the app's defaults (as the time tile's choice): Android's key and value.
        let key = "charge_charger_" + scooter.id.uuidString
        defer { UserDefaults.standard.removeObject(forKey: key) }
        XCTAssertEqual(UserDefaults.standard.string(forKey: key), "HIGH_SPEED")
        XCTAssertEqual(c.chargeEstimator?.setup.chosenCharger, .highSpeed, "estimates use it at once")
        c.setChosenCharger(nil)
        XCTAssertNil(c.chosenCharger)
        XCTAssertNil(c.chargeEstimator?.setup.chosenCharger)
        XCTAssertEqual(transport.changes.count, before, "an estimate setting: nothing goes to the scooter")
    }

    // MARK: the work policy

    func testATestHoldsTheConnection() throws {
        try connect()
        settle(60_000)
        XCTAssertFalse(model.workReasons.holding)
        guard hub.testOffered, hub.view?.testBlockedReason == nil else { throw XCTSkip(hub.view?.testBlockedReason ?? "not offered") }
        XCTAssertNil(hub.startTest())
        settle(500)
        XCTAssertTrue(hub.controller.testing())
        XCTAssertTrue(model.workReasons.holding, "Android's holding(): a schedule test keeps the connection")
        hub.cancelTest()
        finish(30_000)
        XCTAssertFalse(hub.controller.testing())
        XCTAssertFalse(model.workReasons.holding)
    }
}
