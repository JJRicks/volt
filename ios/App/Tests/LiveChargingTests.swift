// Live charging (ChargeLiveHub) as the Live Activity's charging form, against the simulated scooter on its charger
// (SimulationScene: a UT5 MAX charging from 74% to its 80% limit, about 1% in 200 s) behind a stand-in transport, a
// stand-in ActivityKit (FakeLiveActivityCenter) and a scripted clock: a whole charge through the hold (leaving Volt,
// updates paced, a Bluetooth gap and its reconnect, full, the done notice), an unplug, a scooter gone for good,
// Disconnect and its memory across a relaunch, the setting, Live Activities off, the lock screen choices, and the
// priority between the card, a ride and a charge watch. Nothing in this file sends anything to a scooter.

import XCTest
import VoltKit
@testable import Volt

private final class LiveChargeTransport: ConnectionTransport {
    weak var events: TransportEvents?
    private(set) var scene: SimulationScene
    private let scheduler: SessionScheduler
    var charge: SimulationScene.Charge
    private var running = false, generation = 0
    let candidate: ScooterCandidate?
    var advertisedPid: String?
    var pluggedIn = true
    /// The scooter is out of reach: an open never completes.
    var away = false
    let serial: String

    init(scheduler: SessionScheduler, charge: SimulationScene.Charge, candidate: ScooterCandidate?, pid: String) {
        self.scheduler = scheduler; self.charge = charge; self.candidate = candidate; advertisedPid = pid
        serial = "N" + pid.prefix(4) + "000US0000001"
        scene = SimulationScene(scheduler: scheduler, charge: charge, serial: serial)
    }

    var link: ScooterLink { scene.scooter }
    var isSimulated: Bool { false }
    private(set) var changes: [MutationFrame] = []

    func open() {
        generation += 1
        events?.transportConnecting()
        if away { return }
        running = true
        changes += scene.scooter.changes
        let level = scene.battery
        scene = SimulationScene(scheduler: scheduler, charge: SimulationScene.Charge(startPercent: level, limit: charge.limit), serial: serial)
        scene.pluggedIn = pluggedIn
        let g = generation
        scheduler.after(300) { [weak self] in
            guard let self, self.running, self.generation == g else { return }
            self.events?.transportReady()
            self.tick(g)
        }
    }

    /// The scooter back in reach: the pending connect completes.
    func comeBack() {
        away = false
        running = true
        let g = generation
        scheduler.after(300) { [weak self] in
            guard let self, self.running, self.generation == g else { return }
            self.events?.transportReady()
            self.tick(g)
        }
    }

    /// A new charge on the same scooter: the scene starts again from `start`.
    func recharge(from start: Double) {
        scene = SimulationScene(scheduler: scheduler, charge: SimulationScene.Charge(startPercent: start, limit: charge.limit), serial: serial)
        scene.pluggedIn = pluggedIn
    }

    func attach(_ session: Session) { scene.scooter.session = session }
    func shutdown() { running = false; generation += 1; scene.scooter.close() }
    func drop() { running = false; generation += 1; events?.transportLost() }
    var allChanges: [MutationFrame] { changes + scene.scooter.changes }

    private func tick(_ g: Int) {
        scheduler.after(1_000) { [weak self] in
            guard let self, self.running, self.generation == g else { return }
            self.scene.pluggedIn = self.pluggedIn
            self.scene.step(); self.tick(g)
        }
    }
}

final class LiveChargingTests: XCTestCase {
    private var suite: String!
    private var settings: UserDefaults!
    private var clock: ManualScheduler!
    private var model: AppModel!
    private var scooter: SavedScooter!
    private var notices: FakeNoticeCenter!
    private var activities: FakeLiveActivityCenter!
    private var transports: [LiveChargeTransport] = []
    private var charge = SimulationScene.Charge(startPercent: 74.2, limit: 80)
    private var pid = SimulationScene.advertisedPid
    private var inSight = true
    private var storage = InMemoryScooterListStorage()
    private var secrets = InMemorySecretBackend()
    private let wallBase: Int64 = 1_796_000_000_000

    override func setUp() {
        suite = "volt-livecharge-tests-\(UUID().uuidString)"
        settings = UserDefaults(suiteName: suite)!
        clock = ManualScheduler()
        notices = FakeNoticeCenter()
        notices.permissionNow = .allowed
        activities = FakeLiveActivityCenter()
        AppModel.makeNoticeCenter = { [unowned self] in self.notices }
        AppModel.makeLiveActivityCenter = { [unowned self] in self.activities }
        activities.sentAt = { [unowned self] in self.date(self.wall) }
        scooter = SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:05", advertisedPid: pid)
        // Range following off (as Android's validations set it): these tests count every write the scooter receives.
        settings.set(false, forKey: "range_follow_mode_" + scooter.id.uuidString)
        makeModel()
        model.store.put(scooter)
        try? model.keys.save(SimulationScene.ownerKey, for: scooter.id)
    }

    override func tearDown() {
        model.connection?.close()
        settings.removePersistentDomain(forName: suite)
        AppModel.makeNoticeCenter = { SystemNoticeCenter() }
        AppModel.makeLiveActivityCenter = { SystemLiveActivityCenter() }
    }

    /// The app as launched (a second call is Volt ended and launched again, in the background).
    private func makeModel() {
        model = AppModel(storage: storage, secrets: secrets, settings: settings,
                         makeScheduler: { [unowned self] in self.clock }, policyClock: clock)
        historyOffIfListed(model)
        model.makeTransport = { [unowned self] id, _ in
            let saved = self.model.store.scooters.first { $0.id == id } ?? self.scooter!
            let t = LiveChargeTransport(scheduler: self.clock, charge: self.charge,
                                        candidate: ScooterCandidate(peripheralID: saved.peripheralID!), pid: saved.advertisedPid ?? self.pid)
            self.transports.append(t)
            return t
        }
        let hub = model.chargeLive
        hub.visibleSource = { [unowned self] in self.inSight }
        hub.wallSource = { [unowned self] in self.wall }
        hub.monoSource = { [unowned self] in self.clock.nowMs }
        hub.after = { [unowned self] ms, work in self.clock.after(ms, work) }
        model.chargeAlerts.visibleSource = { [unowned self] in self.inSight }
        model.chargeAlerts.wallSource = { [unowned self] in self.wall }
        model.chargeAlerts.monoSource = { [unowned self] in self.clock.nowMs }
        model.chargeSchedule.visibleSource = { [unowned self] in self.inSight }
        model.notices.visibleSource = { [unowned self] in self.inSight }
        let live = model.notices.live!
        live.now = { [unowned self] in self.wall }
        live.visible = { [unowned self] in self.inSight }
    }

    private var wall: Int64 { wallBase + clock.nowMs }
    private func date(_ ms: Int64) -> Date { Date(timeIntervalSince1970: Double(ms) / 1000) }
    private var hub: ChargeLiveHub { model.chargeLive }
    private var live: LiveActivities { model.notices.live! }
    private var transport: LiveChargeTransport { transports.last! }
    private var key: String { "volt:" + scooter.id.uuidString }
    private var shown: VoltLiveAttributes.ContentState? { activities.up[key]?.state }
    private var percent: Int { transport.scene.batteryPercent }

    /// The scripted clock in steps, the main queue run after each (the hub and the activity follow on it).
    private func run(_ ms: Int64, step: Int64 = 1_000) {
        var left = ms
        while left > 0 {
            clock.advance(step); left -= step
            drain()
        }
    }
    private func drain() {
        var reached = false
        DispatchQueue.main.async { reached = true }
        let end = Date().addingTimeInterval(10)
        while !reached && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.001)) }
        hub.update()
        live.refresh()
    }

    /// The ride library's open has answered (its queue, then the main queue): bounded, no fixed sleep. A start before
    /// that is refused as noStorage (a busy runner reaches it on #758, run 47264241859).
    private func awaitLibrary() {
        let deadline = Date().addingTimeInterval(30)
        while !model.rides.storageReady && Date() < deadline {
            model.rides.drain(); RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        XCTAssertTrue(model.rides.storageReady, "the ride library opened")
    }

    @discardableResult
    private func connect() throws -> ScooterConnection {
        _ = model.connect(scooter.id)
        run(3_000, step: 100)
        let c = try XCTUnwrap(model.connection)
        XCTAssertEqual(c.phase, .ready)
        run(5_000)
        return c
    }

    /// The rider leaves Volt: willResignActive (the activity can still start), then out of sight.
    private func leave() {
        live.leaving()
        inSight = false
        model.appVisible(false)
        drain()
    }

    /// Volt opened again: in front, the hold over, and the link back (out of sight with no hold it was paused).
    private func reopen() {
        inSight = true
        model.appVisible(true)
        hub.opened()
        run(3_000, step: 100)
        run(3_000)
    }

    private var doneId: String { NoticeRequest.id(.chargeLive, scooter.id.uuidString) }

    // MARK: a whole charge

    @MainActor
    func testAChargeThroughTheHoldTheGapTheReconnectAndFull() throws {
        charge = SimulationScene.Charge(startPercent: 77.3, limit: 80)
        try connect()
        XCTAssertFalse(hub.hold.active, "nothing holds while Volt is in front")
        XCTAssertNil(live.facts())
        leave()
        XCTAssertTrue(hub.holding, "armed on leaving: on, connected and charging")
        XCTAssertTrue(model.workReasons.chargeLiveHold)
        XCTAssertEqual(model.backgroundStop.deadlineMs, 0, "no ten-second stop: the hold keeps the link")
        XCTAssertEqual(activities.starts, 1)
        var s = try XCTUnwrap(shown)
        let level = percent
        XCTAssertEqual(s.kind, LiveActivities.chargeKind)
        XCTAssertEqual(s.title, TextCatalog.string("charge_live_title_limit", "80", String(level)))
        XCTAssertEqual(s.actionLabel, TextCatalog.string("charge_live_action_disconnect"))
        XCTAssertEqual(s.action, ChargeLiveHub.stopAction)
        XCTAssertEqual(s.scooterName, model.displayName(scooter))
        XCTAssertEqual(s.dialPercent, level)
        XCTAssertEqual(s.dialText, TextCatalog.string("fmt_percent", String(level)))
        XCTAssertEqual(s.barLevel, level)
        XCTAssertEqual(s.barLimit, 80)
        XCTAssertEqual(s.barRole, "CHARGING")
        XCTAssertEqual(s.reading, TextCatalog.string("fmt_percent", String(level)), "the island's chip: the level")
        XCTAssertEqual(s.staleTitle, TextCatalog.string("charge_live_title_last_seen", String(level)))
        XCTAssertEqual(s.staleText, TextCatalog.string("dashboard_last_seen", L.clock(wall)))
        XCTAssertTrue(s.staleKeeps, "stale, Disconnect stays (it needs no link)")
        XCTAssertEqual(activities.up[key]?.stale, date(wall + LiveActivities.staleMs))
        // Two minutes charging: the title follows each whole percent at once; the rest renews it every 10 s.
        let before = activities.updates
        run(120_000)
        s = try XCTUnwrap(shown)
        XCTAssertEqual(s.title, TextCatalog.string("charge_live_title_limit", "80", String(percent)))
        XCTAssertNotNil(s.text?.range(of: TextCatalog.string("charge_live_text_eta", "").trimmingCharacters(in: .whitespaces)),
                        "a finish time once estimated: " + (s.text ?? "nil"))
        XCTAssertLessThanOrEqual(activities.updates - before, 120 / 10 + 5, "paced: one renewal per 10 s plus each change")
        XCTAssertGreaterThanOrEqual(activities.updates - before, 10, "renewed before it can turn stale")
        XCTAssertTrue(activities.staleDates.allSatisfy { $0.stale > $0.sent }, "every stale date ahead when sent")
        // A Bluetooth gap: the card says out of reach at once, the bar greyed, no dial; the hold waits 18 s.
        transport.away = true
        transport.drop()
        run(2_000)
        s = try XCTUnwrap(shown)
        XCTAssertEqual(s.text, TextCatalog.string("charge_live_text_reconnecting"))
        XCTAssertEqual(s.barRole, "STALE")
        XCTAssertNil(s.dialPercent)
        XCTAssertTrue(hub.holding, "inside the reconnect window")
        // The reconnect 12 s in: back to charging, the same activity.
        run(10_000)
        transport.comeBack()
        run(5_000)
        XCTAssertEqual(model.connection?.phase, .ready)
        s = try XCTUnwrap(shown)
        XCTAssertEqual(s.barRole, "CHARGING")
        XCTAssertEqual(activities.starts, 1)
        // To the limit: the charge stops at 80%; the hold ends FINISHED, one quiet notice, the activity ends.
        var waited = 0
        while hub.hold.active && waited < 3_000 { run(10_000, step: 10_000); waited += 10 }
        XCTAssertFalse(hub.hold.active)
        XCTAssertGreaterThanOrEqual(percent, 79)
        XCTAssertNil(shown, "the activity ended with the hold")
        XCTAssertFalse(model.workReasons.chargeLiveHold)
        let done = try XCTUnwrap(notices.delivered[doneId])
        XCTAssertEqual(done.title, TextCatalog.string("charging_alert_title_charged", "80"))
        XCTAssertEqual(done.body, model.displayName(scooter))
        XCTAssertEqual(done.level, .passive)
        XCTAssertTrue(transport.allChanges.isEmpty, "nothing was written to the scooter")
    }

    @MainActor
    func testAnUnplugEndsItAboutFiveSecondsAfterAnOffReadingAndALostScooterAfterEighteen() throws {
        try connect()
        leave()
        XCTAssertNotNil(shown)
        transport.pluggedIn = false
        var waited: Int64 = 0
        while hub.hold.active && waited < 60_000 { run(1_000); waited += 1_000 }
        XCTAssertFalse(hub.hold.active, "charger off: ended")
        XCTAssertLessThanOrEqual(waited, 20_000)
        XCTAssertNil(shown)
        XCTAssertNil(notices.delivered[doneId], "not a finish: no done notice")
        // A new charge after opening Volt again, then the scooter goes away for good.
        reopen()
        transport.pluggedIn = true
        run(5_000)
        leave()
        XCTAssertTrue(hub.holding)
        transport.away = true
        transport.drop()
        run(17_000)
        XCTAssertTrue(hub.hold.active, "17 s: still waiting")
        run(3_000)
        XCTAssertFalse(hub.hold.active, "past 18 s with no reconnect: ended")
        XCTAssertNil(shown)
    }

    // MARK: Disconnect, a relaunch

    @MainActor
    func testDisconnectEndsTheHoldAndIsRememberedAcrossARelaunchUntilVoltOpens() throws {
        try connect()
        leave()
        XCTAssertNil(live.perform(action: ChargeLiveHub.stopAction, key: key))
        XCTAssertFalse(hub.hold.active)
        XCTAssertNil(shown, "the card goes at once")
        XCTAssertNotNil(settings.string(forKey: PrefsRegistry.App.chargeLiveStopped.name), "kept on this phone")
        XCTAssertTrue(transport.allChanges.isEmpty, "Disconnect sends the scooter nothing")
        // Back in front and out again without opening (a scene change): this charge's Disconnect still counts.
        live.leaving()
        XCTAssertFalse(hub.hold.active)
        // Volt ended in the background with an earlier activity up, and launched again: the hold lived in memory, so
        // the activity goes; the stored Disconnect is read back, so leaving doesn't arm this charge again.
        activities.leave(key, VoltLiveAttributes.ContentState(
            kind: LiveActivities.chargeKind, symbol: "bolt.fill", title: "t", text: nil, clockStart: nil, saving: false, reading: nil,
            action: ChargeLiveHub.stopAction, actionLabel: nil, actionAccessibility: nil, staleTitle: "t", staleText: "", staleTextShort: nil,
            staleKeeps: true, linkDown: false, plannedEnd: nil, endedTitle: nil, scooterName: "", accessibility: "", staleAccessibility: ""))
        model.connection?.close()
        makeModel()
        live.launched()
        XCTAssertNil(shown, "the earlier run's card ended at launch")
        try connect()
        live.leaving()
        XCTAssertFalse(hub.hold.active, "the stored Disconnect counts in the new run")
        // Opening Volt ends that scooter's Disconnect: the next leave arms again.
        reopen()
        leave()
        XCTAssertTrue(hub.hold.active)
        XCTAssertNil(settings.string(forKey: PrefsRegistry.App.chargeLiveStopped.name))
    }

    /// A damaged stored Disconnect (a wall time at the far end of the range) is no Stop, and never traps as Volt opens.
    @MainActor
    func testADamagedStoredDisconnectIsIgnored() throws {
        let id = try XCTUnwrap(model.activeScooter?.id.uuidString)
        settings.set("{\"\(id)\":{\"best\":50,\"wall\":-9223372036854775808},\"other\":{\"best\":50,\"wall\":9223372036854775807}}",
                     forKey: PrefsRegistry.App.chargeLiveStopped.name)
        try connect()
        leave()
        XCTAssertTrue(hub.hold.active, "no Stop came back: the hold arms")
        XCTAssertNil(settings.string(forKey: PrefsRegistry.App.chargeLiveStopped.name), "nothing that counts is kept")
    }

    // MARK: the setting, Live Activities off, the lock screen choices

    @MainActor
    func testTheSettingAndLiveActivitiesOffAndTheLockScreenChoices() throws {
        XCTAssertTrue(hub.enabled, "on by default (charge_live_enabled)")
        hub.enabled = false
        XCTAssertEqual(settings.object(forKey: "charge_live_enabled") as? Bool, false, "Android's key")
        try connect()
        leave()
        XCTAssertFalse(hub.hold.active, "off: never arms")
        XCTAssertNil(shown)
        reopen()
        hub.enabled = true
        // Live Activities off for Volt: the hold doesn't keep the link (no card, no Disconnect).
        activities.enabled = false
        leave()
        XCTAssertFalse(hub.holding)
        XCTAssertFalse(model.workReasons.chargeLiveHold)
        XCTAssertEqual(ChargeLiveSub.of(on: true, allowed: hub.allowed, hiddenOnLock: false), .blocked)
        reopen()
        activities.enabled = true
        // Level: no name, no power.
        hub.detail = .level
        XCTAssertEqual(settings.string(forKey: "charge_live_lock_detail"), "level")
        leave()
        var s = try XCTUnwrap(shown)
        XCTAssertEqual(s.scooterName, "")
        run(60_000)
        s = try XCTUnwrap(shown)
        XCTAssertNil(s.text?.range(of: " W"), s.text ?? "")
        // Turned off while it shows: ended (End.OFF), the link no longer held.
        hub.enabled = false
        drain()
        XCTAssertNil(shown)
        XCTAssertFalse(model.workReasons.chargeLiveHold)
        // Hidden: Volt's name only.
        reopen()
        hub.enabled = true
        hub.detail = .hidden
        hub.chip = .finish
        XCTAssertEqual(settings.string(forKey: "charge_live_chip"), "finish")
        leave()
        s = try XCTUnwrap(shown)
        XCTAssertEqual(s.title, TextCatalog.string("app_name"))
        XCTAssertNil(s.text)
        XCTAssertNil(s.barLevel)
        XCTAssertNil(s.dialPercent)
        XCTAssertNil(s.reading)
        XCTAssertEqual(ChargeLiveSub.of(on: true, allowed: true, hiddenOnLock: true), .none)
    }

    // MARK: living with the other forms

    /// ChargeLiveHold.cardShown: a ride (or measuring, a test, an alarm, a watched alert) ranks above the card; one
    /// activity per scooter, its form changing.
    @MainActor
    func testARideStartingMidChargeTakesTheActivityAndTheCardComesBack() throws {
        try connect()
        leave()
        XCTAssertEqual(shown?.kind, LiveActivities.chargeKind)
        model.rides.open()
        run(2_000)
        awaitLibrary()
        XCTAssertEqual(model.rides.start(), .started)
        drain()
        XCTAssertEqual(shown?.kind, OngoingNotice.Kind.rideActive.rawValue, "the ride wins")
        XCTAssertTrue(hub.hold.active, "the hold itself goes on underneath")
        model.rides.stop()
        run(2_000)
        XCTAssertEqual(shown?.kind, LiveActivities.chargeKind, "the card again")
        XCTAssertEqual(activities.starts, 1, "one activity throughout")
    }

    /// A watched charge alert (a model without a charge limit) ranks above the card; a charge recording's card ranks
    /// above the watch.
    @MainActor
    func testAWatchedAlertRanksAboveTheCard() throws {
        pid = "24182" // GT3 Max: no charge limit of its own, alerts offered
        charge = SimulationScene.Charge(startPercent: 74.2, limit: 100)
        scooter.advertisedPid = pid
        model.store.put(scooter)
        XCTAssertTrue(model.chargeAlerts.set(ChargeAlertPolicy.Settings(true, 90, false, 20, true, false)))
        try connect()
        leave()
        XCTAssertTrue(hub.holding, "the live hold arms too")
        XCTAssertFalse(hub.cardShown())
        XCTAssertEqual(shown?.kind, OngoingNotice.Kind.watching.rawValue, "the watch's form")
        XCTAssertFalse(ChargeLiveHold.cardShown(chargeRecording: false, scheduleTest: false, rideOrSaving: false, measuring: false,
                                                alarm: false, alertWatch: true, hold: true))
        XCTAssertTrue(ChargeLiveHold.cardShown(chargeRecording: true, scheduleTest: false, rideOrSaving: false, measuring: false,
                                               alarm: false, alertWatch: true, hold: true), "a charge recording's card ranks above the watch")
        // Stop watching: the card takes the activity.
        XCTAssertNil(live.perform(action: OngoingNotice.Action.stopAlertWatch.rawValue, key: key))
        run(3_000)
        XCTAssertEqual(shown?.kind, LiveActivities.chargeKind)
        let s = try XCTUnwrap(shown)
        XCTAssertEqual(s.barAlert, 90, "the charge alert is still on (skipped for this charge only): its point on the bar")
        XCTAssertNil(s.barLimit, "no charge limit of its own")
    }

    // MARK: round 1

    /// F04: out of sight, the scooter switches itself off at full and the link drops: Volt is suspended (no ticks, no
    /// main-queue work) except inside the background time the hub takes for the 18 s window, where the check ends the
    /// hold, lets the link go and ends the card. Without background time nothing would run.
    @MainActor
    func testSuspendedTheLostScooterEndsTheCardInsideBackgroundTime() throws {
        var suspended = false, held = false, offered = true, missed = 0
        hub.backgroundTime = { offered ? { _ in held = true; return { held = false } } : nil }
        hub.after = { [unowned self] ms, work in
            self.clock.after(ms) { if suspended && !held { missed += 1; return }; work() }
        }
        try connect()
        leave()
        XCTAssertNotNil(shown)
        XCTAssertFalse(held, "no short end pending: no background time")
        // The scooter goes; the disconnect wakes Volt once, then iOS would suspend it.
        transport.away = true
        transport.drop()
        drain()
        XCTAssertTrue(hub.hold.reconnecting)
        XCTAssertTrue(held, "background time taken for the reconnect window")
        suspended = true
        for _ in 0..<20 { clock.advance(1_000) }
        XCTAssertFalse(hub.hold.active, "ended 18 s after the loss, while suspended")
        XCTAssertNil(shown, "the card ended")
        XCTAssertFalse(held, "background time let go")
        XCTAssertEqual(model.connection?.phase, .closed, "the pending connect let go")
        XCTAssertFalse(model.workReasons.chargeLiveHold)
        XCTAssertEqual(missed, 0)
    }

    /// The control for the test above: with no background time, a suspended Volt runs nothing, and the hold is still up
    /// 20 s after the loss (so the suspension the tests script is real).
    @MainActor
    func testSuspendedWithoutBackgroundTimeNothingRuns() throws {
        var suspended = false, missed = 0
        hub.backgroundTime = { nil }
        hub.after = { [unowned self] ms, work in
            self.clock.after(ms) { if suspended { missed += 1; return }; work() }
        }
        try connect()
        leave()
        transport.away = true
        transport.drop()
        drain()
        suspended = true
        for _ in 0..<20 { clock.advance(1_000) }
        XCTAssertTrue(hub.hold.active, "nothing ran")
        XCTAssertGreaterThan(missed, 0)
    }

    /// F06: each charge's "Charged to" notice posts, also while the last one still shows.
    @MainActor
    func testEachChargesDoneNoticePostsWhileTheLastStillShows() throws {
        charge = SimulationScene.Charge(startPercent: 79.4, limit: 80)
        try connect()
        func finish() {
            leave()
            var waited = 0
            while hub.hold.active && waited < 3_000 { run(10_000, step: 10_000); waited += 10 }
            XCTAssertFalse(hub.hold.active)
        }
        finish()
        XCTAssertNotNil(notices.delivered[doneId])
        let adds = notices.adds
        XCTAssertEqual(model.connection?.phase, .closed, "the hold's end let the link go out of sight")
        transport.recharge(from: 79.4)
        reopen()
        finish()
        XCTAssertEqual(notices.adds, adds + 1, "the second charge's notice posted")
        XCTAssertNotNil(notices.delivered[doneId])
    }

    /// F11: with Background connection on, the card's Disconnect drops the link too.
    @MainActor
    func testDisconnectWithBackgroundConnectionOnDropsTheLink() throws {
        model.backgroundConnection = true
        try connect()
        leave()
        XCTAssertTrue(hub.holding)
        XCTAssertNil(live.perform(action: ChargeLiveHub.stopAction, key: key))
        drain()
        XCTAssertFalse(hub.hold.active)
        XCTAssertEqual(model.connection?.phase, .closed, "disconnected, as Android's noticeDisconnect")
        XCTAssertTrue(transport.allChanges.isEmpty)
    }

    /// F09: a level no fresh reading confirms is drawn grey, with no dial.
    func testAStaleLevelIsGrey() {
        var input = ChargeLiveState.Input()
        input.percent = 62; input.limit = 80; input.percentStale = true; input.scooter = "UT5 MAX"; input.nowWall = wall
        let state = ChargeLiveState.of(input, clock: { L.clock($0) })
        let words = ChargeLiveUpdate.words(state, recordingStopped: false, recordingTitle: "", levelTitle: nil, recordingStatus: "")
        let card = ChargeLiveHub.Card(live: state, words: words, bar: ChargeLiveUpdate.of(state, alertAt: nil), recording: false)
        let s = live.chargeState(card)
        XCTAssertNil(s.dialPercent)
        XCTAssertEqual(s.barRole, "STALE")
        input.percentStale = false
        let fresh = ChargeLiveState.of(input, clock: { L.clock($0) })
        let freshCard = ChargeLiveHub.Card(live: fresh, words: words, bar: ChargeLiveUpdate.of(fresh, alertAt: nil), recording: false)
        XCTAssertEqual(live.chargeState(freshCard).barRole, "CHARGING")
    }

    /// F13: a charge recording's card left from a process iOS ended: Stop ends the card rather than refusing.
    @MainActor
    func testALeftoverChargeRecordingCardEndsOnStop() throws {
        activities.leave(key, VoltLiveAttributes.ContentState(
            kind: LiveActivities.chargeKind, symbol: "bolt.fill", title: "t", text: nil, clockStart: nil, saving: false, reading: nil,
            action: OngoingNotice.Action.stopChargeRecording.rawValue, actionLabel: "Stop", actionAccessibility: nil, staleTitle: "t",
            staleText: "", staleTextShort: nil, staleKeeps: true, linkDown: false, plannedEnd: nil, endedTitle: nil, scooterName: "",
            accessibility: "", staleAccessibility: ""))
        XCTAssertFalse(model.charges.recording)
        XCTAssertNil(live.perform(action: OngoingNotice.Action.stopChargeRecording.rawValue, key: key))
        XCTAssertNil(shown, "the leftover card ended, no refusal shown")
    }
}
