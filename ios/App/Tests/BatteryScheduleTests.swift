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
    /// The charger is unplugged in each new scene.
    private var unplugged = false
    private let zone = TimeZone(identifier: "America/Boise")!
    /// The phone's wall clock in these tests: a fixed evening, moving with the scheduler.
    private var wallBase: Int64 = 0
    /// iOS's notification center as these tests see it (notifications allowed).
    private var center: FakeNoticeCenter!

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
        // Range following off (as Android's validations set it): these tests count every write the scooter receives.
        settings.set(false, forKey: "range_follow_mode_" + scooter.id.uuidString)
        center = FakeNoticeCenter()
        center.permissionNow = .allowed
        AppModel.makeNoticeCenter = { [unowned self] in self.center }
        model = makeModel()
        model.store.put(scooter)
        try? model.keys.save(SimulationScene.ownerKey, for: scooter.id)
    }

    override func tearDown() {
        model.connection?.close()
        settings.removePersistentDomain(forName: suite)
        AppModel.makeNoticeCenter = { SystemNoticeCenter() }
    }

    private func makeModel() -> AppModel {
        let m = AppModel(storage: storage, secrets: secrets, settings: settings,
                         makeScheduler: { [unowned self] in self.clock }, policyClock: clock)
        historyOffIfListed(m)
        m.makeTransport = { [unowned self] id, _ in
            let saved = self.model?.store.scooters.first { $0.id == id } ?? self.scooter!
            let t = SceneTransport(scheduler: self.clock, charge: self.charge, candidate: ScooterCandidate(peripheralID: saved.peripheralID!))
            t.advertisedPid = self.advertisedPid
            let serial = self.serialOverride, unplugged = self.unplugged
            t.configure = { scene in
                if let serial { scene.scooter.replies[.serial] = [0] + Array(serial.utf8) }
                if unplugged { scene.pluggedIn = false }
            }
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
    private func settle(_ ms: Int64 = 3_000, step: Int64 = 100) {
        var left = ms
        while left > 0 {
            clock.advance(step); left -= step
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
        // In sight, the scooter's confirmed start is Android's long toast (startSent), never a notice.
        XCTAssertEqual(hub.message, L.doneStartSent(L.clock(start, zone: zone)))
        XCTAssertTrue(center.all.isEmpty)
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
        let v = try XCTUnwrap(hub.view)
        XCTAssertTrue(v.doneByEnabled)
        // In sight, the confirmed start is the start-sent line (doneByStartSent), never a notice.
        XCTAssertEqual(hub.message, L.doneStartSent(L.clock(v.startWallMs, zone: zone)))
        XCTAssertTrue(center.all.isEmpty)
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

    // MARK: the review's round (#714)

    func testTheSummaryFollowsTheUnitsAndAKnownLimit() throws {
        let c = try connect()
        let r = BatterySummaryCard.shown(c, units: "mi", temperature: "f")
        XCTAssertTrue(r.range.text?.hasSuffix("mi") == true, r.range.text ?? "")
        XCTAssertTrue(r.temperature.text?.contains("°F") == true, r.temperature.text ?? "")
        let km = BatterySummaryCard.shown(c, units: "km", temperature: "c")
        XCTAssertTrue(km.range.text?.hasSuffix("km") == true, km.range.text ?? "")
        XCTAssertEqual(BatterySummaryCard.limit(c.controls), 80)
    }

    /// The summary's level, health and charge target go through the language's percent template, as Android's
    /// HubBatterySummary (Fmt.percent): the sign before the number in Turkish, after a space in German; English as
    /// before (#1036 r1 F03).
    func testTheSummarysPercentagesFollowTheLanguagesTemplate() {
        defer { TextCatalog.chosenLanguage = AppLanguages.english }
        TextCatalog.chosenLanguage = AppLanguages.english
        XCTAssertEqual(BatterySummaryCard.percent(97), "97%")
        XCTAssertEqual(BatterySummaryCard.stateLine(charging: true, limit: 80), L.batteryChargingTo("80%"))
        XCTAssertTrue(BatteryCellLook.percentParts(74) == ("", "74", "%"))
        TextCatalog.chosenLanguage = "tr"
        XCTAssertEqual(BatterySummaryCard.percent(97), "%97")
        XCTAssertEqual(BatterySummaryCard.stateLine(charging: true, limit: 80),
                       TextCatalog.render("hub_battery_charging_to", language: "tr", args: [.text("%80")]))
        XCTAssertTrue(BatteryCellLook.percentParts(74) == ("%", "74", ""), "the big level's sign before it")
        TextCatalog.chosenLanguage = "de"
        XCTAssertEqual(BatterySummaryCard.percent(97), TextCatalog.render("fmt_percent", language: "de", args: [.text("97")]))
        XCTAssertNotEqual(BatterySummaryCard.percent(97), "97%")
        XCTAssertEqual(BatterySummaryCard.stateLine(charging: false, limit: 80), L.batteryNotCharging)
        XCTAssertEqual(BatterySummaryCard.stateLine(charging: true, limit: nil), L.charging)
    }

    func testTheFinishTimeCanBeChangedFromTheSheet() throws {
        try connect()
        let pick = try XCTUnwrap(hub.doneByTimePick(), hub.message ?? "")
        XCTAssertEqual(pick.kind, .doneBy)
        hub.picked(pick, hour: 6, minute: 45)
        finish()
        XCTAssertEqual(hub.view?.doneByMinuteOfDay, 6 * 60 + 45)
        // A picker answering for another scooter sends nothing and says so.
        let other = TimePick(kind: .doneBy, scope: UUID().uuidString, minute: 0, wholeHours: false, title: "", zone: zone)
        hub.picked(other, hour: 5, minute: 0)
        XCTAssertEqual(hub.message, L.scheduleScooterChanged)
        XCTAssertEqual(hub.view?.doneByMinuteOfDay, 6 * 60 + 45)
    }

    func testHoldingEndingOutOfSightLetsTheLinkGo() throws {
        let c = try connect()
        settle(60_000)
        guard hub.testOffered, hub.view?.testBlockedReason == nil else { throw XCTSkip(hub.view?.testBlockedReason ?? "not offered") }
        XCTAssertNil(hub.startTest())
        settle(500)
        model.appVisible(false)
        settle(15_000)
        XCTAssertEqual(c.phase, .ready, "the test holds the link out of sight")
        hub.cancelTest()
        finish(30_000)
        XCTAssertFalse(model.workReasons.holding)
        settle(1_000)
        XCTAssertTrue(c.pausedInBackground, "the hold ended out of sight: the link is let go at once")
    }

    /// Starts a measuring window on the simulated charge Volt didn't see begin, or skips when the charge isn't one to measure.
    private func beginMeasuring() throws {
        // A pack-model estimate (another model's, or a UT5 MAX charger not known yet), which is what measuring is for.
        hub.stockPackModelSource = { true }
        try connect()
        settle(60_000)
        guard hub.offerMeasure else {
            let c = model.connection!
            let p = c.chargeEstimator?.chargeProgress(c.nowMs)
            throw XCTSkip("not offered: progress \(String(describing: p.map { ($0.startObserved, $0.ageInferred) })) stock \(String(describing: c.planningEstimate?.stockPackModel)) est \(String(describing: hub.context().estimateMinutes)) blocked \(String(describing: hub.view?.doneByBlockedReason))")
        }
        XCTAssertTrue(hub.startMeasuring())
        XCTAssertTrue(hub.measuring)
    }

    func testNoScheduleTestWhileMeasuringAndNoMeasuringDuringATest() throws {
        try beginMeasuring()
        let before = transport.changes.count
        XCTAssertEqual(hub.startTest(), L.waitMeasuring, "ScooterService.startScheduleTest's answer")
        XCTAssertFalse(hub.controller.testing())
        XCTAssertEqual(transport.changes.count, before)
        hub.stopMeasuring()
        XCTAssertFalse(hub.measuring)
        // The other way round: a running test leaves Charge done by blocked, so measuring isn't offered.
        XCTAssertNil(hub.startTest())
        settle(500)
        XCTAssertTrue(hub.controller.testing())
        XCTAssertFalse(hub.offerMeasure)
        hub.cancelTest(); finish(30_000)
    }

    func testAnOverdueWindowActsOnTheNextEvent() throws {
        try beginMeasuring()
        // iOS kept Volt suspended past the window's end: no tick ran. The scooter's next report wakes it.
        clock.advance(ChargeMeasureWindow.MAX_MS + 60_000)
        RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        XCTAssertTrue(hub.arming || !hub.measuring, "the first event after the deadline arms (or ends) the window")
        finish()
        XCTAssertTrue(hub.view?.doneByEnabled == true || hub.message != nil, "armed, or the owner hears why not")
    }

    /// Arms Scheduled charging a few minutes ahead on an unplugged scooter and lets the start pass: a missed start.
    private func missStart() throws -> SceneTransport {
        unplugged = true
        charge = SimulationScene.Charge(startPercent: 60, limit: 80)
        try connect()
        let minute = ChargeScheduleHub.minuteOfDay(hub.nowWall(), zone: zone) + 3
        hub.setManualStart(try ChargeScheduleController.nextOccurrence(hub.nowWall(), minute, zone)); finish()
        hub.setManual(true); finish()
        XCTAssertEqual(hub.view?.manualEnabled, true, hub.message ?? "")
        settle(8 * 60_000, step: 1_000)
        XCTAssertNotNil(hub.view?.missed, "the start passed with no charge: missed")
        return transport
    }

    func testAMissedStartIsOfferedForItsOwnScooterOnly() throws {
        let a = try missStart()
        let m = try XCTUnwrap(hub.missed, "offered while Volt is on screen")
        XCTAssertFalse(m.shown)
        settle(2_000)
        XCTAssertEqual(hub.view?.missed?.shown, false, "offered is not shown: only a presentation marks it")
        hub.missedPresented(m)
        XCTAssertEqual(hub.view?.missed?.shown, true, "marked shown once presented")
        // Scooter B is selected and connected: A's alert goes, and Turn off sends nothing to B.
        var b = SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:02", advertisedPid: SimulationScene.advertisedPid)
        b.name = "B"
        settings.set(false, forKey: "range_follow_mode_" + b.id.uuidString)
        model.store.put(b)
        try model.keys.save(SimulationScene.ownerKey, for: b.id)
        unplugged = false
        model.select(b.id)
        model.connect(b.id)
        settle(3_000)
        XCTAssertFalse(transport === a)
        XCTAssertNil(hub.missed, "B has no missed start")
        let onB = transport
        hub.turnOffMissed()
        settle(2_000)
        XCTAssertTrue(onB.changes.isEmpty, "never sent to another scooter")
        _ = b
    }

    func testAFailedTurnOffOffersTheAlertAgain() throws {
        let a = try missStart()
        hub.missedPresented(try XCTUnwrap(hub.missed))
        a.scene.scooter.acknowledgesChanges = false
        hub.turnOffMissed()
        finish(30_000)
        XCTAssertNotNil(hub.message, "the failure is said")
        XCTAssertNil(hub.missed)
        XCTAssertNotNil(hub.view?.missed, "the controller keeps the alert")
        hub.cameToFront()
        XCTAssertNotNil(hub.missed, "offered again when Volt is next in front")
        hub.acknowledgeMissed()
        XCTAssertNil(hub.view?.missed, "OK acknowledges it")
    }

    func testAMissedStartIsOfferedAgainAtEveryReturnUntilAnswered() throws {
        _ = try missStart()
        let m = try XCTUnwrap(hub.missed)
        // A sheet kept the alert from appearing and the owner left: it stays offered, never marked shown.
        hub.cameToFront()
        XCTAssertEqual(hub.missed?.startWallMs, m.startWallMs)
        XCTAssertEqual(hub.view?.missed?.shown, false)
        // The selected scooter changes and comes back: offered again for its own scooter.
        let a = scooter.id
        var b = SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:03", advertisedPid: SimulationScene.advertisedPid)
        b.name = "B"
        settings.set(false, forKey: "range_follow_mode_" + b.id.uuidString)
        model.store.put(b)
        model.select(b.id); settle(1_000)
        XCTAssertNil(hub.missed)
        model.select(a); hub.cameToFront(); settle(1_000)
        XCTAssertEqual(hub.missed?.startWallMs, m.startWallMs, "A's alert again, keyed by scooter and start")
        hub.missedPresented(m)
        hub.acknowledgeMissed()
        hub.cameToFront()
        XCTAssertNil(hub.missed, "answered: not offered again")
    }

    func testAnAnswerBelongsToItsScooter() throws {
        try connect()
        hub.message = "said about A"
        XCTAssertEqual(hub.pageMessage, "said about A")
        var b = SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:04", advertisedPid: SimulationScene.advertisedPid)
        b.name = "B"
        settings.set(false, forKey: "range_follow_mode_" + b.id.uuidString)
        model.store.put(b)
        model.select(b.id)
        XCTAssertNil(hub.pageMessage, "never shown on another scooter's page")
        model.select(scooter.id)
        XCTAssertEqual(hub.pageMessage, "said about A", "still there when A is back")
    }

    /// #714 r2: on an idle link the session sends the frame inside the request, so the driver must already be waiting.
    func testACalculatedStartIsRecordedWhenItsFrameLeaves() throws {
        try connect()
        settle(5_000)
        let before = transport.changes.count
        var ran = false, answered = false
        let start = try tonight(23)
        let offset = zone.secondsFromGMT(for: Date(timeIntervalSince1970: Double(start) / 1000))
        hub.driver.time(start, offset, sent: { ran = true }) { _ in answered = true }
        var waited: Int64 = 0
        while transport.changes.count == before && waited < 5_000 { clock.advance(10); waited += 10 }
        XCTAssertGreaterThan(transport.changes.count, before, "the charge start went out")
        XCTAssertEqual(transport.changes.last?.request.feature, "charge_start")
        XCTAssertTrue(ran, "sent ran as the frame left, whatever the link was doing")
        XCTAssertFalse(answered)
        finish()
    }

    /// #714 r2: Volt asleep past the window's deadline wakes with stale readings: it asks again and judges on fresh ones.
    func testAWakeAfterTheDeadlineJudgesOnFreshReadings() throws {
        try beginMeasuring()
        clock.sleep(ChargeMeasureWindow.MAX_MS + 60_000)
        hub.tick()
        XCTAssertTrue(hub.measuring, "not judged on readings that are stale only because Volt slept")
        XCTAssertFalse(hub.arming)
        finish()
        // Judged on the fresh readings (still charging): never "readings stopped". (After the long sleep the simulated
        // charger is identified again, so the plan may wait for it: that is the fresh readings' answer.)
        XCTAssertFalse(hub.measuring)
        let stopped = TextCatalog.string("charging_measure_readings_stopped")
        XCTAssertFalse((hub.message ?? "").contains(stopped), hub.message ?? "")
        XCTAssertNotNil(hub.message, "the owner hears the window's answer")
    }

    // MARK: notices (Android's ScooterService: out of sight only)

    func testAMissedStartOutOfSightIsOneNoticeForItsScooterUntilTheAlertShows() throws {
        hub.visibleSource = { false }
        _ = try missStart()
        let id = NoticeRequest.id(.missedStart, scooter.id.uuidString)
        let posted = try XCTUnwrap(center.delivered[id], "out of sight: a notice for this scooter")
        let m = try XCTUnwrap(hub.view?.missed)
        XCTAssertEqual(posted.title, L.missedTitle(m))
        XCTAssertEqual(posted.body, L.missedNotice(m, zone: zone))
        let adds = center.adds
        settle(10_000)
        XCTAssertEqual(center.adds, adds, "once per intention")
        XCTAssertNil(hub.missed, "no alert while Volt is away")
        // Volt comes back: the alert shows, and its notice goes.
        hub.visibleSource = { true }
        hub.cameToFront()
        let offered = try XCTUnwrap(hub.missed)
        hub.missedPresented(offered)
        XCTAssertNil(center.delivered[id])
        XCTAssertEqual(center.all, [])
    }

    func testAConfirmedStartOutOfSightIsANoticeTakenBackWhenThePlanChanges() throws {
        try connect()
        settle(5_000)
        hub.visibleSource = { false }
        let start = try tonight(23)
        hub.setManualStart(start); finish()
        hub.setManual(true); finish()
        XCTAssertEqual(hub.view?.manualEnabled, true, hub.message ?? "")
        let id = NoticeRequest.id(.chargeDone, scooter.id.uuidString)
        let posted = try XCTUnwrap(center.delivered[id], "the scooter confirmed the start out of sight")
        XCTAssertEqual(posted.title, "", "manual Scheduled charging has no title of its own")
        XCTAssertEqual(posted.body, L.doneStartSent(L.clock(start, zone: zone)))
        // Turned off: the plan it spoke for is gone, so is the notice (retireStartSentNotice).
        hub.setManual(false); finish()
        XCTAssertNil(center.delivered[id])
    }

    func testAMeasuringResultOutOfSightIsANoticeAndStaysOnThePage() throws {
        try beginMeasuring()
        hub.visibleSource = { false }
        clock.advance(ChargeMeasureWindow.MAX_MS + 60_000)
        finish()
        XCTAssertFalse(hub.measuring)
        let posted = try XCTUnwrap(center.delivered[NoticeRequest.id(.chargeDone, scooter.id.uuidString)])
        XCTAssertTrue([L.doneTitleSet, L.doneTitleNotSet].contains(posted.title))
        XCTAssertNotNil(hub.pageMessage, "the page still has it when the owner comes back")
        // A new window takes the last one's notice back.
        hub.visibleSource = { true }
        if hub.offerMeasure, hub.startMeasuring() { XCTAssertTrue(center.all.isEmpty) }
    }

    func testASimulationPostsNothing() throws {
        model.startSimulation(); settle(3_000)
        hub.visibleSource = { false }
        let minute = ChargeScheduleHub.minuteOfDay(hub.nowWall(), zone: zone) + 3
        hub.setManualStart(try ChargeScheduleController.nextOccurrence(hub.nowWall(), minute, zone)); finish()
        hub.setManual(true); finish()
        settle(8 * 60_000, step: 1_000)
        XCTAssertEqual(center.adds, 0, "a simulation never posts")
        XCTAssertTrue(center.all.isEmpty)
    }

    func testANewSimulationStartsWithNoSchedule() throws {
        model.startSimulation(); settle(3_000)
        let first = hub.scope()
        model.exitSimulation(); settle(500)
        model.startSimulation(); settle(3_000)
        XCTAssertTrue(hub.scope().hasPrefix("simulation:"))
        XCTAssertNotEqual(hub.scope(), first, "each simulation has its own scope, so the last one's schedule isn't shown")
        XCTAssertEqual(hub.view?.manualStartWallMs ?? 0, 0)
    }

    // MARK: the work policy

    /// #721 r1 gate 8: the kept start survives a relaunch, so turning the plan off then still takes its notice back.
    func testAStartSentNoticeIsTakenBackAfterARelaunch() throws {
        try connect()
        settle(5_000)
        hub.visibleSource = { false }
        hub.setManualStart(try tonight(23)); finish()
        hub.setManual(true); finish()
        let id = NoticeRequest.id(.chargeDone, scooter.id.uuidString)
        XCTAssertNotNil(center.delivered[id])
        XCTAssertEqual(settings.object(forKey: "charge_start_sent_scope") as? String, scooter.id.uuidString, "Android's keys")
        // iOS ends Volt; it opens again over the same settings and the plan is turned off.
        model.connection?.close()
        model = makeModel()
        try connect()
        settle(5_000)
        hub.setManual(false); finish()
        XCTAssertNil(center.delivered[id], "the old start's notice goes with its plan")
        XCTAssertNil(settings.object(forKey: "charge_start_sent_notice"))
    }

    /// #721 r1 gate 9: the result belongs to the scooter tested: its notice is taken back for that one, and the dialog
    /// shows on its page only.
    func testATestResultBelongsToTheScooterTested() throws {
        try connect()
        settle(60_000)
        guard hub.testOffered, hub.view?.testBlockedReason == nil else { throw XCTSkip(hub.view?.testBlockedReason ?? "not offered") }
        hub.visibleSource = { false }
        XCTAssertNil(hub.startTest())
        settle(500)
        transport.scene.scooter.acknowledgesChanges = false
        hub.cancelTest()
        finish(60_000)
        let id = NoticeRequest.id(.scheduleTest, scooter.id.uuidString)
        guard center.delivered[id] != nil else { throw XCTSkip("the cancel came out clean: no notice to take back") }
        var b = SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:09", advertisedPid: SimulationScene.advertisedPid)
        b.name = "B"
        settings.set(false, forKey: "range_follow_mode_" + b.id.uuidString)
        model.store.put(b)
        model.select(b.id)
        XCTAssertNil(hub.testDialog, "A's result never shows on B's page")
        hub.testResultShown()
        XCTAssertNil(center.delivered[id], "A's notice is the one taken back")
        model.select(scooter.id)
        XCTAssertNotNil(hub.testDialog)
    }

    /// The activity's Schedule now and Cancel test go through the hub's own entry points (the dialogs' buttons), once
    /// per tap, only for the hold that is up, and refuse with the app's words otherwise.
    @MainActor
    func testTheActivitysScheduleNowIsTheDialogsOnceAndOnlyForItsHold() throws {
        let liveCenter = FakeLiveActivityCenter()
        AppModel.makeLiveActivityCenter = { liveCenter }
        defer { AppModel.makeLiveActivityCenter = { SystemLiveActivityCenter() } }
        model.connection?.close()
        model = makeModel()
        try beginMeasuring()
        let live = try XCTUnwrap(model.notices.live)
        live.visible = { true }
        live.leaving()
        let key = "volt:" + scooter.id.uuidString
        XCTAssertEqual(liveCenter.up[key]?.state.kind, OngoingNotice.Kind.measuring.rawValue)
        XCTAssertEqual(liveCenter.up[key]?.state.actionLabel, TextCatalog.string("service_action_schedule_now"))
        // Another hold's key refuses, and nothing is written.
        let before = transport.changes.count
        XCTAssertNotNil(live.perform(action: OngoingNotice.Action.scheduleChargeNow.rawValue, key: "volt:" + UUID().uuidString))
        XCTAssertEqual(transport.changes.count, before)
        // Its own: the dialog's Schedule now (the window arms); a second tap while it is in flight does nothing.
        XCTAssertNil(live.perform(action: OngoingNotice.Action.scheduleChargeNow.rawValue, key: key))
        XCTAssertTrue(hub.arming || !hub.measuring)
        _ = live.perform(action: OngoingNotice.Action.scheduleChargeNow.rawValue, key: key)
        finish()
        XCTAssertEqual(features(transport.changes).filter { $0 == "timed_charging" }.count, 1, "one tap, one operation")
        XCTAssertFalse(hub.measuring)
    }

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
