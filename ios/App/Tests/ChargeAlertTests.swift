// Battery alerts (ChargeAlertHub) against the simulated scooter on its charger, as a saved GT3 Max (no charge limit of
// its own, so Android offers the alerts), behind a stand-in transport and a scripted clock: the charge alert from 31%
// out of sight, with a Bluetooth gap, a reconnect and a reading that jumps past the level; an unplug before it; the
// alarm's repeats, its timeout and every way it stops; in sight the dialog instead of a notice; the paused notice; the
// work policy's hold; nothing for a simulation or a model with its own charge limit; Android's saved names. Nothing in
// this file sends anything to a scooter: the alerts never write.

import XCTest
import VoltKit
@testable import Volt

/// A saved scooter's transport answered by SimulationScene, rebuilt on each open (so a reconnect can start from another
/// level), its battery stepping once a second on the scripted clock.
private final class AlertSceneTransport: ConnectionTransport {
    weak var events: TransportEvents?
    private(set) var scene: SimulationScene
    private let scheduler: SessionScheduler
    var charge: SimulationScene.Charge
    private var running = false, generation = 0
    let candidate: ScooterCandidate?
    var advertisedPid: String?
    var pluggedIn = true
    /// The scooter stays out of reach: an open never becomes ready (the link's reconnect window runs out).
    var unreachable = false

    /// The serial the scooter reports: its model's four digits after the N (a GT3 Max's 2418 by default).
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
        generation += 1; running = true
        changes += scene.scooter.changes
        scene = SimulationScene(scheduler: scheduler, charge: charge, serial: serial)
        scene.pluggedIn = pluggedIn
        let g = generation
        events?.transportConnecting()
        scheduler.after(300) { [weak self] in
            guard let self, self.running, self.generation == g, !self.unreachable else { return }
            self.events?.transportReady()
            self.tick(g)
        }
    }

    func attach(_ session: Session) { scene.scooter.session = session }
    func shutdown() { running = false; generation += 1; scene.scooter.close() }
    /// The link drops without Volt asking (a Bluetooth gap).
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

final class ChargeAlertTests: XCTestCase {
    private var suite: String!
    private var settings: UserDefaults!
    private var clock: ManualScheduler!
    private var model: AppModel!
    private var scooter: SavedScooter!
    private var center: FakeNoticeCenter!
    private var transports: [AlertSceneTransport] = []
    /// The scene's charge rises ChargeAlertTests.pace times faster than the real charger (about 1% in 4 s instead of
    /// 200 s): every simulated second runs the whole reading pipeline, so the class steps as few of them as it can. Times
    /// the alerts themselves count (the alarm's minute and repeats, the three minutes off the charger, the reconnect
    /// window) are unchanged.
    static let pace = 50.0
    /// A charge from `percent`, at the class's pace, up to 100%.
    private static func charging(from percent: Double) -> SimulationScene.Charge {
        SimulationScene.Charge(startPercent: percent, limit: 100, pace: pace)
    }
    /// The scene's charge: from 76% (a few percent below 80%); the long test charges from 31%.
    private var charge = ChargeAlertTests.charging(from: 76)
    private var pid = "24182" // GT3 Max: no charge limit of its own
    private var inSight = false
    /// Whether a transport made from now on starts on the charger.
    private var plugged = true
    private let wallBase: Int64 = 1_796_000_000_000

    override func setUp() {
        suite = "volt-alert-tests-\(UUID().uuidString)"
        settings = UserDefaults(suiteName: suite)!
        clock = ManualScheduler()
        center = FakeNoticeCenter()
        center.permissionNow = .allowed
        AppModel.makeNoticeCenter = { [unowned self] in self.center }
        AppModel.makeLiveActivityCenter = { [unowned self] in self.liveCenter ?? FakeLiveActivityCenter() }
        scooter = SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:02", advertisedPid: pid)
        makeModel()
        model.store.put(scooter)
        try? model.keys.save(SimulationScene.ownerKey, for: scooter.id)
    }

    /// The app as launched: a model on this test's settings (a second call is Volt ended and opened again).
    private func makeModel(storage: InMemoryScooterListStorage = InMemoryScooterListStorage(),
                           secrets: InMemorySecretBackend = InMemorySecretBackend()) {
        model = AppModel(storage: storage, secrets: secrets, settings: settings,
                         makeScheduler: { [unowned self] in self.clock }, policyClock: clock)
        model.makeTransport = { [unowned self] id, _ in
            let saved = self.model.store.scooters.first { $0.id == id } ?? self.scooter!
            let t = AlertSceneTransport(scheduler: self.clock, charge: self.charge,
                                        candidate: ScooterCandidate(peripheralID: saved.peripheralID!), pid: saved.advertisedPid ?? self.pid)
            t.pluggedIn = self.plugged
            self.transports.append(t)
            return t
        }
        hub.visibleSource = { [unowned self] in self.inSight }
        hub.wallSource = { [unowned self] in self.wallBase + self.clock.nowMs }
        hub.monoSource = { [unowned self] in self.clock.nowMs }
        model.chargeSchedule.visibleSource = { [unowned self] in self.inSight }
    }

    override func tearDown() {
        model.connection?.close()
        settings.removePersistentDomain(forName: suite)
        AppModel.makeNoticeCenter = { SystemNoticeCenter() }
        AppModel.makeLiveActivityCenter = { SystemLiveActivityCenter() }
    }

    /// The Live Activity center of the model made next (nil: a fresh one each time).
    private var liveCenter: FakeLiveActivityCenter?

    private var hub: ChargeAlertHub { model.chargeAlerts }
    private var transport: AlertSceneTransport { transports.last! }
    private var scope: String { scooter.id.uuidString }
    private var alertId: String { NoticeRequest.id(.chargeAlert, scope) }
    private var pausedId: String { NoticeRequest.id(.alertPaused, scope) }

    /// Runs the scripted clock (one simulated second per step) and the main queue.
    private func run(_ ms: Int64, step: Int64 = 1_000) {
        var left = ms
        while left > 0 {
            drainMain()
            clock.advance(step); left -= step
            drainMain()
            hub.update()
        }
    }

    /// Runs what is queued on the main queue now (the hub's and the connection's `DispatchQueue.main.async` work, and
    /// whatever that queues in turn) without waiting on the wall clock: a run loop pass with no timeout returns at once
    /// when nothing is ready.
    private func drainMain() {
        var passes = 0
        while passes < 100, CFRunLoopRunInMode(.defaultMode, 0, true) == .handledSource { passes += 1 }
    }

    @discardableResult
    private func connect(_ id: UUID? = nil) throws -> ScooterConnection {
        _ = model.connect(id ?? scooter.id)
        run(3_000, step: 100)
        let c = try XCTUnwrap(model.connection)
        XCTAssertEqual(c.phase, .ready)
        return c
    }

    private var percent: Int { transport.scene.batteryPercent }

    /// Runs until the scene's battery reaches the level (or the time runs out), a simulated second at a time: the scene
    /// charges about 1% in 4 s, so it stops on the level's first reading, and an alert there has its alarm's minute
    /// still to run.
    private func charge(to level: Int, limitS: Int = 3_000) {
        var s = 0
        while percent < level && s < limitS { run(1_000); s += 1 }
    }

    private func alertsOn(notify: Bool = true, alarm: Bool = false, chargeAt: Int = 80, low: Bool = false) {
        XCTAssertTrue(hub.set(ChargeAlertPolicy.Settings(true, chargeAt, low, 20, notify, alarm)))
    }

    // MARK: offered, saved

    func testOfferedOnlyWithoutAChargeLimitOfItsOwn() throws {
        try connect()
        XCTAssertTrue(hub.offered, "GT3 Max: no charge limit, alerts offered")
        model.connection?.close()
        // A UT5 MAX, which has a charge limit of its own.
        let ut5 = SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:04", advertisedPid: SimulationScene.advertisedPid)
        model.store.put(ut5)
        model.select(ut5.id)
        try? model.keys.save(SimulationScene.ownerKey, for: ut5.id)
        try connect(ut5.id)
        XCTAssertEqual(hub.descriptor()?.serialPid, "2538")
        XCTAssertFalse(hub.offered)
    }

    func testTheAlertsShortcutOpensTheSheetOrSaysWhyNot() throws {
        // Home's Alerts quick action and the rows (MainActivity.chargeAlertsShortcut, showChargeAlerts).
        XCTAssertNil(hub.showSheet(), "a GT3 Max, saved: the sheet opens")
        XCTAssertTrue(hub.sheetShown)
        hub.sheetShown = false
        pid = SimulationScene.advertisedPid // a UT5 MAX: its own charge limit
        scooter.advertisedPid = pid
        model.store.put(scooter)
        XCTAssertEqual(hub.showSheet(), CapabilityResolver.text(.modelExcluded))
        XCTAssertFalse(hub.sheetShown)
        model.store.remove(scooter.id)
        model.select(UUID())
        XCTAssertEqual(hub.showSheet(), L.alertChooseScooter)
        XCTAssertFalse(hub.sheetShown)
    }

    func testHomesAlertsActionOpensTheSheet() throws {
        // Home's default Alerts quick action on a model without a charge limit (F15): the sheet, not the Battery page.
        let c = try connect()
        var opened: [String] = []
        CleanHomeQuickLogic.perform(QuickAccessActions.chargeAlertsId, connection: c, rides: model.rides,
                                    open: { opened.append($0) }, alerts: hub)
        XCTAssertTrue(hub.sheetShown)
        XCTAssertEqual(opened, [])
        XCTAssertTrue(transport.allChanges.isEmpty)
    }

    func testALevelChangedWithVoiceOverSavesAtOnceAndADragWhenItEnds() {
        var drag: Double?
        XCTAssertEqual(LevelCommit.changed(85, drag: &drag), 85, "VoiceOver's adjust: no drag running, saved now")
        XCTAssertNil(LevelCommit.editing(true, value: 85, drag: &drag), "a finger goes down")
        XCTAssertNil(LevelCommit.changed(90, drag: &drag))
        XCTAssertNil(LevelCommit.changed(95, drag: &drag), "held while the drag runs")
        XCTAssertEqual(LevelCommit.editing(false, value: 85, drag: &drag), 95, "saved when it lets go")
        XCTAssertNil(drag)
        XCTAssertEqual(LevelCommit.changed(70, drag: &drag), 70)
    }

    func testHomeCountsDownToTheAlertLevel() throws {
        // The real charger's pace: a few minutes from 76% to the level, as Home counts them down.
        charge = SimulationScene.Charge(startPercent: 76, limit: 100)
        alertsOn(chargeAt: 80)
        let c = try connect()
        run(30_000)
        let shown = try XCTUnwrap(c.charging, "charging at 76%")
        XCTAssertTrue(shown.two, "the time to the alert level beside the time to full, as Android's hero")
        XCTAssertTrue(hub.set(ChargeAlertPolicy.Settings(false, 80, false, 20, true, false)))
        run(5_000)
        XCTAssertFalse(c.charging?.two ?? true, "no countdown with the charge alert off")
    }

    @MainActor
    func testABackgroundWatchShowsInTheLiveActivityWithStopWatching() throws {
        alertsOn()
        try connect()
        let live = try XCTUnwrap(model.notices.live)
        let f = try XCTUnwrap(live.facts(), "a watched charge holds the scooter: the activity shows it")
        XCTAssertTrue(f.watching)
        XCTAssertEqual(f.watchTitle, ChargeAlertPolicy.watchTitle(80))
        let content = OngoingNotice.content(f)
        XCTAssertEqual(content.kind, .watching)
        XCTAssertEqual(content.action, .stopAlertWatch)
        let key = try XCTUnwrap(live.holdKey())
        XCTAssertNil(live.perform(action: OngoingNotice.Action.stopAlertWatch.rawValue, key: key))
        run(2_000)
        XCTAssertFalse(hub.watching, "Stop watching: no charge alert for the rest of this charge")
        charge(to: 81)
        XCTAssertNil(center.delivered[alertId])
        XCTAssertTrue(transport.allChanges.isEmpty)
    }

    @MainActor
    func testTheWatchKeepsStopWatchingWhileTheLinkIsDown() throws {
        alertsOn()
        try connect()
        let live = try XCTUnwrap(model.notices.live)
        var f = try XCTUnwrap(live.facts())
        f.linked = false // the reconnect window
        let state = live.state(f)
        XCTAssertTrue(state.staleKeeps, "the card keeps the watch, and its Stop watching, through a reconnect")
        XCTAssertEqual(state.action, OngoingNotice.Action.stopAlertWatch.rawValue)
        XCTAssertNotNil(state.actionLabel)
    }

    func testHomesAlertsActionShowsTheSavedChoices() throws {
        let gt3 = ChargeAlertPolicy.Settings.OFF
        var (state, spoken) = CleanHomeQuickLogic.alertsState(offered: true, gt3)
        XCTAssertEqual(state.look, .off)
        XCTAssertFalse(state.dimmed)
        XCTAssertEqual(spoken, L.off)
        (state, spoken) = CleanHomeQuickLogic.alertsState(offered: true, ChargeAlertPolicy.Settings(true, 85, false, 20, true, false))
        XCTAssertEqual(state.look, .on)
        XCTAssertEqual(spoken, ChargeAlertPolicy.levelText(85))
        (state, spoken) = CleanHomeQuickLogic.alertsState(offered: true, ChargeAlertPolicy.Settings(false, 85, true, 20, true, false))
        XCTAssertEqual(state.look, .on, "the low alert alone")
        XCTAssertEqual(spoken, TextCatalog.string("dashboard_model_tile_low_at", L.percentText("20")))
        (state, spoken) = CleanHomeQuickLogic.alertsState(offered: true, ChargeAlertPolicy.Settings(true, 80, true, 20, true, false))
        XCTAssertEqual(state.look, .on, "both on: the charge alert's level")
        XCTAssertEqual(spoken, ChargeAlertPolicy.levelText(80))
        (state, spoken) = CleanHomeQuickLogic.alertsState(offered: false, ChargeAlertPolicy.Settings(true, 80, true, 20, true, false))
        XCTAssertTrue(state.dimmed, "a model with its own charge limit")
        XCTAssertNil(spoken)
        // Through the item Home draws, for the saved GT3 Max.
        alertsOn(chargeAt: 90)
        let c = try connect()
        let entry = try XCTUnwrap(HomeQuickActions.entry(QuickAccessActions.chargeAlertsId))
        let item = CleanHomeQuickLogic.item(QuickAccessActions.chargeAlertsId, entry, connection: c, recording: false, alerts: hub)
        XCTAssertEqual(item.state?.look, .on)
        XCTAssertEqual(item.spokenState, ChargeAlertPolicy.levelText(90))
    }

    /// #813 r2 F09: a Battery alerts Setting tile on Widgets Home follows the alerts as they change, as Clean Home's
    /// action does (an alert turned on from the tile's own sheet shows at once).
    @MainActor func testTheSettingTileFollowsTheAlerts() throws {
        let c = try connect()
        XCTAssertTrue(hub.offered)
        let entry = try XCTUnwrap(QuickAccessActions.find(QuickAccessActions.chargeAlertsId))
        SettingTile.drawn = [:]
        var first: String?
        WidgetsHomeTests.host(SettingTile(entry: entry, lead: false, connection: c, alerts: hub, tap: {}), model) {
            first = SettingTile.drawn[entry.id]
            alertsOn(chargeAt: 90)
        }
        XCTAssertEqual(first, L.off)
        XCTAssertEqual(SettingTile.drawn[entry.id], ChargeAlertPolicy.levelText(90), "redrawn on the change")
    }

    func testChoicesAreSavedUnderAndroidsNames() throws {
        alertsOn(notify: true, alarm: true, chargeAt: 85)
        XCTAssertEqual(settings.string(forKey: "charge_alerts_" + scope), "charge=1;at=85;low=0;below=20;notify=1;alarm=1")
        try connect()
        run(5_000)
        XCTAssertNotNil(settings.string(forKey: "charge_alert_state_" + scope), "the charge in progress is kept, as Android's")
        // A fresh hub (Volt ended and reopened) reads the same choices back.
        let again = ChargeAlertPolicy.Settings.decode(settings.string(forKey: "charge_alerts_" + scope))
        XCTAssertEqual(again, ChargeAlertPolicy.Settings(true, 85, false, 20, true, true))
    }

    func testNothingWithNoScooter() {
        model.store.remove(scooter.id)
        model.select(UUID())
        XCTAssertFalse(hub.set(ChargeAlertPolicy.Settings(true, 80, false, 20, true, false)))
    }

    // MARK: the charge alert out of sight

    func testChargeAlertAt80From31OutOfSightOnce() throws {
        charge = ChargeAlertTests.charging(from: 31)
        alertsOn()
        try connect()
        XCTAssertTrue(hub.watching, "a charge alert is armed for this charge")
        XCTAssertTrue(model.workReasons.chargeAlertHold, "a watched charge keeps the connection")
        charge(to: 79)
        XCTAssertNil(center.delivered[alertId], "nothing before the level")
        charge(to: 81)
        let notice = try XCTUnwrap(center.delivered[alertId])
        XCTAssertEqual(notice.title, ChargeAlertPolicy.alertTitle(.charge, 80))
        XCTAssertEqual(notice.body, ChargeAlertPolicy.alertText(.charge, model.displayName(scooter), 80))
        XCTAssertEqual(notice.level, .active)
        XCTAssertFalse(notice.sound)
        let adds = center.adds
        charge(to: 90)
        XCTAssertEqual(center.adds, adds, "one charge alerts once")
        XCTAssertTrue(transport.allChanges.isEmpty, "alerts never write to the scooter")
    }

    func testAGapAndAReconnectStillAlertOnce() throws {
        alertsOn()
        try connect()
        charge(to: 78)
        // The scooter keeps charging while the link is down: the reading after the reconnect is past the level.
        charge = ChargeAlertTests.charging(from: 84)
        transport.charge = charge
        transport.drop()
        XCTAssertNil(center.delivered[alertId])
        run(30_000)
        let notice = try XCTUnwrap(center.delivered[alertId], "a reading that jumped past the level alerts")
        XCTAssertEqual(notice.body, ChargeAlertPolicy.alertText(.charge, model.displayName(scooter), hub.shown?.percent ?? -1))
        XCTAssertGreaterThanOrEqual(hub.shown?.percent ?? 0, 84, "the level the scooter reported, never an inferred one")
        let adds = center.adds
        run(30_000)
        XCTAssertEqual(center.adds, adds)
    }

    func testUnpluggedBeforeTheLevelNeverAlerts() throws {
        alertsOn()
        try connect()
        charge(to: 78)
        transport.pluggedIn = false
        run(ChargeAlertPolicy.STOP_MS + 60_000)
        XCTAssertNil(center.delivered[alertId])
        XCTAssertFalse(hub.watching, "charging seen off for more than three minutes ends the charge")
    }

    func testAChargeFirstSeenAboveTheLevelNeverAlerts() throws {
        charge = ChargeAlertTests.charging(from: 85)
        alertsOn()
        try connect()
        run(60_000)
        XCTAssertNil(center.delivered[alertId])
    }

    func testAnotherScooterSelectedGetsNothingForThisCharge() throws {
        alertsOn()
        try connect()
        charge(to: 78)
        let other = SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:03", advertisedPid: pid)
        model.store.put(other)
        model.connection?.close()
        model.select(other.id)
        run(5_000)
        XCTAssertEqual(hub.scope(), other.id.uuidString)
        XCTAssertFalse(hub.watching, "the other scooter has no alerts set")
        XCTAssertTrue(center.all.filter { $0.hasPrefix("volt.charge_alert.") }.isEmpty)
    }

    func testVoltEndedAndReopenedMidChargeAlertsOnceStill() throws {
        let storage = InMemoryScooterListStorage(), secrets = InMemorySecretBackend()
        model.connection?.close()
        makeModel(storage: storage, secrets: secrets)
        model.store.put(scooter)
        try? model.keys.save(SimulationScene.ownerKey, for: scooter.id)
        alertsOn()
        try connect()
        charge(to: 81)
        XCTAssertNotNil(center.delivered[alertId])
        let adds = center.adds
        // Volt ends (iOS ends it out of sight) and is opened again on the same charge.
        model.connection?.close()
        charge = ChargeAlertTests.charging(from: 83)
        makeModel(storage: storage, secrets: secrets)
        try connect()
        run(60_000)
        XCTAssertEqual(hub.settings, ChargeAlertPolicy.Settings(true, 80, false, 20, true, false), "the choices read back")
        XCTAssertEqual(center.adds, adds, "the saved charge already alerted")
    }

    // MARK: Low battery

    private func reconnect(at percent: Double, pluggedIn: Bool) throws {
        model.connection?.close()
        run(2_000)
        charge = ChargeAlertTests.charging(from: percent)
        plugged = pluggedIn
        if let t = transports.last { t.charge = charge; t.pluggedIn = pluggedIn }
        _ = model.connect(scooter.id)
        run(3_000, step: 100)
        transport.pluggedIn = pluggedIn
        run(5_000)
    }

    func testLowBatteryAlertsOnceBelowItsLevel() throws {
        XCTAssertTrue(hub.set(ChargeAlertPolicy.Settings(false, 80, true, 20, true, false)))
        try reconnect(at: 25, pluggedIn: false)
        XCTAssertNil(center.delivered[alertId], "25% is above the level")
        try reconnect(at: 18, pluggedIn: false)
        let notice = try XCTUnwrap(center.delivered[alertId], "below 20% off the charger")
        XCTAssertEqual(notice.title, ChargeAlertPolicy.alertTitle(.low, 20))
        let adds = center.adds
        try reconnect(at: 17, pluggedIn: false)
        XCTAssertEqual(center.adds, adds, "once until the battery is back above its level")
        XCTAssertFalse(hub.watching, "Low battery watches no charge, so it holds no connection")
        XCTAssertTrue(transport.allChanges.isEmpty)
    }

    func testLowBatteryWhileChargingSaysNothing() throws {
        XCTAssertTrue(hub.set(ChargeAlertPolicy.Settings(false, 80, true, 20, true, false)))
        try reconnect(at: 25, pluggedIn: false)
        try reconnect(at: 15, pluggedIn: true)
        XCTAssertNil(center.delivered[alertId])
    }

    // MARK: the alarm

    func testTheAlarmRepeatsThenEndsAfterAMinuteKeepingNotifyMe() throws {
        alertsOn(notify: true, alarm: true)
        try connect()
        charge(to: 80)
        XCTAssertTrue(hub.sounding)
        let sounding = try XCTUnwrap(center.delivered[alertId])
        XCTAssertEqual(sounding.level, .timeSensitive)
        XCTAssertTrue(sounding.sound)
        let firstAdds = center.adds
        run(10_000)
        XCTAssertGreaterThan(center.adds, firstAdds, "it sounds again while the alarm lasts")
        run(60_000)
        XCTAssertFalse(hub.sounding, "a minute at most")
        let kept = try XCTUnwrap(center.delivered[alertId], "Notify me keeps the notice")
        XCTAssertEqual(kept.level, .active)
        XCTAssertFalse(kept.sound)
        let adds = center.adds
        run(120_000)
        XCTAssertFalse(hub.sounding, "a stopped alarm never restarts for the same charge")
        XCTAssertEqual(center.adds, adds)
    }

    func testAlarmOnlyGoesWhenItEnds() throws {
        alertsOn(notify: false, alarm: true)
        try connect()
        charge(to: 80)
        XCTAssertNotNil(center.delivered[alertId])
        run(70_000)
        XCTAssertNil(center.delivered[alertId], "with Notify me off the notice was only the alarm's")
    }

    func testStopAndSwipeEndTheAlarm() throws {
        alertsOn(notify: true, alarm: true)
        try connect()
        charge(to: 80)
        center.tapped?(.chargeAlert, SystemNoticeCenter.stopPrefix + scope, "", "")
        XCTAssertFalse(hub.sounding)
        XCTAssertNil(model.notices.opened, "Stop opens nothing")
        XCTAssertEqual(center.delivered[alertId]?.sound, false, "Stop keeps the Notify me notice, silent")
        // Another charge, then the swipe: gone, kept or not.
        model.connection?.close(); run(4 * 60_000)
        charge = ChargeAlertTests.charging(from: 76); transport.charge = charge
        try connect()
        charge(to: 80)
        XCTAssertTrue(hub.sounding)
        center.tapped?(.chargeAlert, SystemNoticeCenter.dismissPrefix + scope, "", "")
        XCTAssertFalse(hub.sounding)
        XCTAssertNil(center.delivered[alertId])
    }

    func testComingToTheFrontStopsTheAlarm() throws {
        alertsOn(notify: true, alarm: true)
        try connect()
        charge(to: 80)
        XCTAssertTrue(hub.sounding)
        inSight = true
        hub.visibleChanged(true)
        XCTAssertFalse(hub.sounding)
    }

    func testTurningTheAlarmOffStopsIt() throws {
        alertsOn(notify: true, alarm: true)
        try connect()
        charge(to: 80)
        alertsOn(notify: true, alarm: false)
        XCTAssertFalse(hub.sounding)
    }

    // MARK: in sight

    func testInSightADialogNotANotice() throws {
        inSight = true
        alertsOn(notify: true, alarm: false)
        try connect()
        charge(to: 81)
        let pending = try XCTUnwrap(hub.pending)
        XCTAssertEqual(pending.title, ChargeAlertPolicy.alertTitle(.charge, 80))
        XCTAssertNil(center.delivered[alertId], "in sight it is Volt's dialog")
        hub.dialogClosed()
        XCTAssertNil(hub.pending)
    }

    func testClosingAnOldDialogKeepsANewerAlert() throws {
        inSight = true
        alertsOn(notify: true, alarm: false)
        try connect()
        charge(to: 80)
        let first = try XCTUnwrap(hub.pending)
        hub.renderAlert(name: "Newer") // a newer alert queued behind the open dialog
        let newer = try XCTUnwrap(hub.pending)
        XCTAssertNotEqual(first, newer)
        hub.dialogClosed(first)
        XCTAssertEqual(hub.pending, newer, "the old dialog's OK leaves the newer alert for its own dialog")
        hub.dialogClosed(newer)
        XCTAssertNil(hub.pending)
    }

    func testInSightTheAlarmIsTheSoundOnlyUntilTheDialogCloses() throws {
        inSight = true
        alertsOn(notify: true, alarm: true)
        try connect()
        charge(to: 80)
        XCTAssertNotNil(hub.pending)
        XCTAssertTrue(hub.sounding)
        XCTAssertEqual(center.delivered[alertId]?.sound, true, "the alarm's sound")
        run(10_000)
        hub.dialogClosed()
        XCTAssertFalse(hub.sounding, "closing the dialog stops the alarm")
        XCTAssertNil(center.delivered[alertId], "and its sound's notice goes")
    }

    // MARK: the watch lost

    func testALostWatchPostsThePausedNoticeOnce() throws {
        alertsOn()
        try connect()
        charge(to: 78)
        model.connection?.close()
        run(5 * 60_000)
        let paused = try XCTUnwrap(center.delivered[pausedId])
        XCTAssertEqual(paused.level, .passive)
        XCTAssertNil(center.delivered[alertId])
        let adds = center.adds
        run(5 * 60_000)
        XCTAssertEqual(center.adds, adds, "once per lost watch")
        inSight = true
        hub.visibleChanged(true)
        XCTAssertNil(center.delivered[pausedId], "opening Volt takes it back")
    }

    func testNoNotificationsNoHold() throws {
        center.permissionNow = .denied
        model.notices.refresh()
        alertsOn()
        try connect()
        XCTAssertFalse(hub.watching, "out of sight an alert that can't notify doesn't watch (alertWatchAllowed)")
        XCTAssertFalse(model.workReasons.chargeAlertHold, "without notifications nothing holds the connection")
        inSight = true
        run(2_000)
        XCTAssertTrue(hub.watching, "in sight it watches: Volt's dialog needs no permission")
        XCTAssertFalse(model.workReasons.chargeAlertHold)
    }

    // MARK: simulation

    func testASimulationNeverAlertsOrSaves() {
        alertsOn()
        let before = settings.string(forKey: "charge_alert_state_" + scope)
        _ = model.startSimulation(charge: SimulationScene.Charge(startPercent: 78, limit: 100))
        run(5 * 60_000)
        XCTAssertFalse(hub.watching)
        XCTAssertTrue(center.all.isEmpty)
        XCTAssertEqual(settings.string(forKey: "charge_alert_state_" + scope), before)
    }

    // MARK: the notice layer seam

    func testAnExistingNoticesRequestIsUnchanged() {
        let r = NoticeRequest(kind: .maintenance, scope: "x", title: "t", body: "b")
        XCTAssertEqual(r.level, .passive)
        XCTAssertFalse(r.sound)
        XCTAssertEqual(r.id, "volt.maintenance.x")
        XCTAssertEqual(NoticeRequest.id(.chargeAlert, "x"), "volt.charge_alert.x")
        XCTAssertEqual(NoticeRequest.id(.alertPaused, "x"), "volt.alert_paused.x")
    }

    // MARK: #734's follow-ups

    /// Volt ended by iOS mid-charge and launched again (nothing ran in between): a model on the same settings, with the
    /// choices and the charge in progress as the last run saved them, and the watch's start if one was saved.
    /// The saved watch start and its charge's start level, if any.
    private var savedWatch: (since: Int64, start: Int)? { ChargeAlertHub.savedWatch(settings.string(forKey: ChargeAlertHub.watchKey(scope))) }

    private func relaunchMidCharge(session: Bool = true, watchSinceWall: Int64? = nil, watchStart: Int = 76, legacyWatch: Int64? = nil) {
        model.connection?.close()
        drainMain()
        let wall = wallBase + clock.nowMs
        settings.set("charge=1;at=80;low=0;below=20;notify=1;alarm=0", forKey: "charge_alerts_" + scope)
        if session { settings.set("session=1;start=76;best=76;fired=0;seen=\(wall);low=0", forKey: "charge_alert_state_" + scope) }
        else { settings.removeObject(forKey: "charge_alert_state_" + scope) }
        if let watchSinceWall { settings.set("\(watchSinceWall);\(watchStart)", forKey: ChargeAlertHub.watchKey(scope)) }
        // An earlier build's form: the start alone, as a number.
        if let legacyWatch { settings.set(legacyWatch, forKey: ChargeAlertHub.watchKey(scope)) }
        makeModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend())
        model.store.put(scooter)
        try? model.keys.save(SimulationScene.ownerKey, for: scooter.id)
        drainMain()
    }

    func testInactiveCountsAsInSight() {
        // r1 F10: Control Center or a call banner over Volt leaves it in sight (Android's activity stays started), so an
        // alert reached then is Volt's dialog, and the alarm stops with it.
        XCTAssertTrue(ChargeAlertHub.inSight(.active))
        XCTAssertTrue(ChargeAlertHub.inSight(.inactive))
        XCTAssertFalse(ChargeAlertHub.inSight(.background))
    }

    func testAlarmOnlyWithNotificationsOffWaitsForTheNextVisit() throws {
        // r1 F09: out of sight with notifications off, the alarm (a notification here) can't sound: the alert is kept for
        // Volt's next visit as its dialog, not spent.
        center.permissionNow = .denied
        model.notices.refresh()
        alertsOn(notify: false, alarm: true)
        try connect()
        charge(to: 81)
        let waiting = try XCTUnwrap(hub.pending, "kept for the next visit")
        XCTAssertEqual(waiting.title, ChargeAlertPolicy.alertTitle(.charge, 80))
        XCTAssertFalse(hub.sounding, "no alarm that nothing can play")
        XCTAssertTrue(center.all.isEmpty)
        inSight = true
        hub.visibleChanged(true)
        XCTAssertEqual(hub.pending, waiting, "the dialog shows when Volt is opened")
        hub.dialogClosed(waiting)
        XCTAssertNil(hub.pending)
        XCTAssertTrue(transport.allChanges.isEmpty)
    }

    func testThePausedNoticeIsPlannedForTheReconnectDeadline() throws {
        // r1 F07: a suspended Volt can't post notice 77 when the reconnect window runs out, so it is planned with iOS for
        // that moment, and taken back when the link returns. (At 95%: the charge goes on through the reconnects.)
        alertsOn(chargeAt: 95)
        try connect()
        charge(to: 78)
        XCTAssertTrue(hub.watching)
        transport.drop()
        run(100, step: 100) // the reconnect is ready 300 ms after the drop
        XCTAssertNotEqual(model.connection?.phase, .ready)
        let lostAt = wallBase + clock.nowMs
        let planned = try XCTUnwrap(center.pending[pausedId], "planned while the link is retried")
        XCTAssertEqual(planned.title, ChargeAlertPolicy.alertTitle(.paused, 0))
        XCTAssertEqual(planned.body, ChargeAlertPolicy.alertText(.paused, model.displayName(scooter), 0))
        let at = try XCTUnwrap(planned.at.flatMap { Calendar(identifier: .gregorian).date(from: $0) })
        XCTAssertEqual(Double(Int64(at.timeIntervalSince1970 * 1000) - lostAt), Double(ChargeAlertPolicy.RECONNECT_MS), accuracy: 3_000)
        run(30_000)
        XCTAssertEqual(model.connection?.phase, .ready, "the link came back")
        XCTAssertNil(center.pending[pausedId], "taken back with the link")
        XCTAssertNil(center.delivered[pausedId])
        // Out of reach this time: iOS shows the planned notice at the deadline, and Volt posts no second one.
        transport.unreachable = true
        transport.drop()
        run(1_000)
        XCTAssertNotNil(center.pending[pausedId])
        run(ChargeAlertPolicy.RECONNECT_MS + 10_000)
        XCTAssertFalse(hub.watching, "the watch paused")
        XCTAssertNil(center.delivered[pausedId], "Volt left it to iOS")
        XCTAssertNotNil(center.pending[pausedId], "still planned: iOS shows it at its time")
        center.fire(upTo: wallBase + clock.nowMs, zone: TimeZone.current)
        XCTAssertNotNil(center.delivered[pausedId])
        XCTAssertEqual(model.notices.log.filter { $0 == "post " + pausedId }, [])
        XCTAssertNil(center.delivered[alertId])
    }

    func testARelaunchKeepsTheWatchsTwelveHours() throws {
        // r1 F08: the watch's start is saved beside Android's state, so a relaunch mid-watch keeps its 12-hour limit.
        charge = SimulationScene.Charge(startPercent: 76, limit: 100) // the real charger: 80% is minutes away
        alertsOn()
        try connect()
        run(2_000)
        let started = savedWatch?.since ?? 0
        XCTAssertGreaterThan(started, 0, "saved when the watch began")
        XCTAssertLessThanOrEqual(started, wallBase + clock.nowMs)
        // iOS ends Volt; it is launched again for the scooter with the watch begun nearly 12 hours ago.
        let since = wallBase + clock.nowMs - ChargeAlertPolicy.HOLD_MS + 90_000
        relaunchMidCharge(watchSinceWall: since)
        try connect()
        XCTAssertTrue(hub.watching, "the watch comes back with the link")
        XCTAssertEqual(savedWatch?.since, since, "its saved start kept")
        run(120_000)
        XCTAssertFalse(hub.watching, "12 hours from the first start, not from the relaunch")
        let ended = try XCTUnwrap(center.delivered[pausedId])
        XCTAssertEqual(ended.title, ChargeAlertPolicy.alertTitle(.timeLimit, 0))
        XCTAssertEqual(settings.object(forKey: ChargeAlertHub.watchKey(scope)) == nil, true, "the ended watch forgets it")
        XCTAssertNil(center.delivered[alertId])
        XCTAssertTrue(transport.allChanges.isEmpty)
    }

    @MainActor
    func testStopWatchingOnAStaleCardAfterIOSEndedVoltSkipsTheSavedCharge() throws {
        // r3 F04: the tap launches Volt cold, before the watch reattaches: the skip goes on the saved charge.
        relaunchMidCharge()
        let live = try XCTUnwrap(model.notices.live)
        let key = try XCTUnwrap(live.holdKey())
        XCTAssertNil(live.facts(), "nothing holds yet: no link")
        XCTAssertNil(live.perform(action: OngoingNotice.Action.stopAlertWatch.rawValue, key: key), "recorded, not refused")
        XCTAssertTrue(settings.string(forKey: "charge_alert_state_" + scope)?.contains("fired=100") ?? false)
        XCTAssertTrue(live.log.contains("skipped " + key))
        try connect()
        charge(to: 82)
        XCTAssertFalse(hub.watching)
        XCTAssertNil(center.delivered[alertId], "no charge alert for the rest of this charge")
        // With no charge saved there is nothing to skip: the app's own words, as before.
        relaunchMidCharge(session: false)
        let again = try XCTUnwrap(model.notices.live)
        XCTAssertEqual(again.perform(action: OngoingNotice.Action.stopAlertWatch.rawValue, key: key), L.scheduleConnectYourScooter)
    }

    @MainActor
    func testAWatchsStaleCardSaysLastSeenAndKeepsStopWatching() throws {
        // r3 F05: a watched charge's stale form gives its reading as last seen, never as current.
        alertsOn()
        try connect()
        let live = try XCTUnwrap(model.notices.live)
        let heard: Int64 = 1_796_000_100_000
        live.now = { heard }
        var f = try XCTUnwrap(live.facts())
        XCTAssertTrue(f.watching)
        XCTAssertTrue(try XCTUnwrap(OngoingNotice.content(f).text).contains("now"), "the live form says now")
        let lastSeen = ChargeAlertPolicy.watchText(hub.watchPercent.percent, false, 80)
        XCTAssertTrue(lastSeen.hasPrefix("Last seen "))
        let asleep = live.state(f)
        XCTAssertEqual(asleep.staleText, lastSeen, "Volt asleep, link up: the watch's own last-seen words")
        f.linked = false
        live.now = { heard + 60_000 }
        let down = live.state(f)
        // #751 F02: one "Last seen", never "now".
        XCTAssertEqual(down.staleText, lastSeen, "the reconnect window")
        XCTAssertEqual(down.staleText.components(separatedBy: "ast seen").count, 2)
        XCTAssertFalse(down.staleText.contains("now"))
        XCTAssertTrue(down.staleKeeps)
        XCTAssertEqual(down.action, OngoingNotice.Action.stopAlertWatch.rawValue)
    }

    @MainActor
    func testABackgroundRelaunchTakesUpTheWatchsActivity() throws {
        // r2 F01: the earlier run's card is kept at launch while the watch may come back, and taken up when it does.
        // The card the earlier run left: a watch's.
        alertsOn()
        try connect()
        let first = try XCTUnwrap(model.notices.live)
        let card = first.state(try XCTUnwrap(first.facts()))
        let fake = FakeLiveActivityCenter()
        liveCenter = fake
        let key = "volt:" + scope
        fake.leave(key, card)
        relaunchMidCharge()
        let live = try XCTUnwrap(model.notices.live)
        live.launched()
        XCTAssertEqual(fake.running(), [key], "kept: the watch may reattach")
        XCTAssertEqual(live.awaitingWatch, key)
        try connect()
        run(2_000)
        XCTAssertNil(live.awaitingWatch)
        XCTAssertEqual(live.current?.key, key, "taken up with the watch")
        XCTAssertEqual(live.current?.state.kind, OngoingNotice.Kind.watching.rawValue)
        XCTAssertTrue(live.log.contains("resume " + key))
        XCTAssertEqual(fake.starts, 0, "the same activity, not a new one")
        // A launch with no charge alert due: the card ends at once.
        model.connection?.close()
        fake.leave(key, card)
        relaunchMidCharge(session: false)
        model.notices.live?.launched()
        XCTAssertEqual(fake.running(), [])
    }

    func testTheAlarmRowSaysWhenSoundsAreOff() {
        // r2 F03: an install that answered the old alert-only prompt (or Settings) has Volt's Sounds off: the alarm row
        // says so, as it says notifications are off.
        center.soundsOnNow = false
        model.notices.refresh()
        drainMain()
        XCTAssertTrue(model.notices.soundsOff)
        let alarm = ChargeAlertPolicy.Settings(true, 80, false, 20, true, true)
        XCTAssertEqual(ChargeAlertRowsContent.blocked(alarm, allowed: true, soundsOff: model.notices.soundsOff), L.alertSoundsOff)
        XCTAssertEqual(L.alertSoundsOff, "Sounds are off for Volt in Settings")
        XCTAssertNil(ChargeAlertRowsContent.blocked(alarm.delivery(true, false), allowed: true, soundsOff: true), "no alarm chosen")
        XCTAssertEqual(ChargeAlertRowsContent.blocked(alarm, allowed: false, soundsOff: true), L.alertNotificationsOff)
        center.soundsOnNow = true
        model.notices.refresh()
        drainMain()
        XCTAssertFalse(model.notices.soundsOff)
    }

    // MARK: #751's follow-ups

    func testTheSavedWatchStartBelongsToItsChargeAndGoesWhenItsWatchEnds() throws {
        // #751 F04: saved with its charge (start level); another charge's start is dropped; Stop watching removes it.
        charge = SimulationScene.Charge(startPercent: 76, limit: 100)
        relaunchMidCharge(watchSinceWall: wallBase + clock.nowMs - ChargeAlertPolicy.HOLD_MS + 60_000, watchStart: 50)
        try connect()
        XCTAssertTrue(hub.watching)
        let fresh = try XCTUnwrap(savedWatch)
        XCTAssertGreaterThan(fresh.since, wallBase + clock.nowMs - 10_000, "another charge's start: counted from now")
        XCTAssertEqual(fresh.start, 76)
        relaunchMidCharge(watchSinceWall: fresh.since)
        XCTAssertTrue(hub.skipSaved(), "Stop watching after a relaunch")
        XCTAssertNil(savedWatch, "the skipped watch's start goes")
    }

    func testTurningTheAlertOffForgetsTheSavedStart() throws {
        // #751 F10.
        relaunchMidCharge(watchSinceWall: wallBase + clock.nowMs - 60_000)
        XCTAssertNotNil(savedWatch)
        XCTAssertTrue(hub.set(ChargeAlertPolicy.Settings(false, 80, false, 20, true, false)))
        XCTAssertNil(savedWatch)
    }

    func testARestoredWatchPastTwelveHoursCanHoldAgainWhenVoltOpens() throws {
        // #751 F11: capped at once after the relaunch; the saved start goes, so opening Volt lets the watch hold again.
        charge = SimulationScene.Charge(startPercent: 76, limit: 100)
        relaunchMidCharge(watchSinceWall: wallBase + clock.nowMs - ChargeAlertPolicy.HOLD_MS - 60_000)
        try connect()
        XCTAssertFalse(hub.watching, "12 hours from the first start: capped")
        XCTAssertNil(savedWatch)
        inSight = true
        hub.visibleChanged(true)
        run(2_000)
        XCTAssertTrue(hub.watching, "opening Volt: the watch holds again")
    }

    func testStopWatchingAfterARelaunchTakesBackThePausedNoticeAnEarlierRunPlanned() throws {
        // #751 F07: the new process doesn't know of it; Stop watching withdraws it anyway.
        relaunchMidCharge()
        var planned = NoticeRequest(kind: .alertPaused, scope: scope, title: ChargeAlertPolicy.alertTitle(.paused, 0),
                                    body: ChargeAlertPolicy.alertText(.paused, model.displayName(scooter), 0))
        planned.at = MaintenanceNotices.fields(wallBase + clock.nowMs + 60_000, zone: TimeZone.current)
        center.add(planned)
        XCTAssertNotNil(center.pending[pausedId])
        XCTAssertTrue(hub.skipSaved())
        XCTAssertNil(center.pending[pausedId])
    }

    func testADefiniteLossPostsThePausedNoticeAtOnce() throws {
        // #751 F05: planned for the reconnect deadline, then the link is lost for good: posted now, the planned one gone.
        alertsOn(chargeAt: 95)
        try connect()
        charge(to: 78)
        transport.drop()
        run(100, step: 100)
        XCTAssertNotNil(center.pending[pausedId])
        model.connection?.close()
        run(1_000)
        XCTAssertNotNil(center.delivered[pausedId], "at once")
        XCTAssertNil(center.pending[pausedId])
    }

    func testAPausedNoticeIOSShowedGoesWhenTheLinkComesBackLate() throws {
        // #751 F08: iOS showed the planned notice while Volt was suspended; the link returns and the watch goes on.
        alertsOn(chargeAt: 95)
        try connect()
        charge(to: 78)
        transport.unreachable = true
        transport.drop()
        run(100, step: 100)
        center.fire(upTo: wallBase + clock.nowMs + ChargeAlertPolicy.RECONNECT_MS + 1_000, zone: TimeZone.current)
        XCTAssertNotNil(center.delivered[pausedId], "shown by iOS")
        transport.unreachable = false
        run(30_000)
        XCTAssertEqual(model.connection?.phase, .ready)
        XCTAssertTrue(hub.watching)
        XCTAssertNil(center.delivered[pausedId], "taken back with the link")
    }

    // MARK: #753's follow-ups

    func testAnOldBuildsWatchStartIsKept() throws {
        // r1 F02: an earlier build saved the start as a bare number; it's read as the charge in progress's, then saved in
        // today's form.
        charge = SimulationScene.Charge(startPercent: 76, limit: 100)
        let since = wallBase + clock.nowMs - ChargeAlertPolicy.HOLD_MS + 90_000
        relaunchMidCharge(legacyWatch: since)
        XCTAssertTrue(settings.object(forKey: ChargeAlertHub.watchKey(scope)) is NSNumber)
        try connect()
        XCTAssertTrue(hub.watching)
        XCTAssertEqual(savedWatch?.since, since, "the old start kept")
        XCTAssertEqual(savedWatch?.start, 76, "now saved with its charge")
        run(120_000)
        XCTAssertFalse(hub.watching, "12 hours from the old start")
        XCTAssertNil(ChargeAlertHub.savedWatch("x", legacyStart: 76))
        XCTAssertNil(ChargeAlertHub.savedWatch(NSNumber(value: since), legacyStart: nil), "no charge saved: nothing to belong to")
        XCTAssertNil(ChargeAlertHub.savedWatch(NSNumber(value: true), legacyStart: 76))
        XCTAssertEqual(ChargeAlertHub.savedWatch("\(since)", legacyStart: 76)?.since, since)
    }

    func testATimeLimitInTheReconnectWindowStaysPosted() throws {
        // r1 F03: the time-limit notice shares the paused notice's id; the paused plan's withdraw mustn't take it back.
        charge = SimulationScene.Charge(startPercent: 76, limit: 100)
        relaunchMidCharge(watchSinceWall: wallBase + clock.nowMs - ChargeAlertPolicy.HOLD_MS + 30_000)
        try connect()
        XCTAssertTrue(hub.watching)
        transport.unreachable = true
        transport.drop()
        run(1_000)
        XCTAssertNotNil(center.pending[pausedId], "the paused notice planned for the reconnect window's end")
        run(40_000)
        XCTAssertFalse(hub.watching, "the 12 hours ran out inside the window")
        let ended = try XCTUnwrap(center.delivered[pausedId], "the time-limit notice stays")
        XCTAssertEqual(ended.title, ChargeAlertPolicy.alertTitle(.timeLimit, 0))
        XCTAssertNil(center.pending[pausedId], "the planned paused notice gone")
    }

    func testAnAlertKeptForTheNextVisitSurvivesARelaunch() throws {
        // #751 F06: saved until its dialog closes.
        center.permissionNow = .denied
        model.notices.refresh()
        alertsOn(notify: false, alarm: true)
        try connect()
        charge(to: 81)
        let waiting = try XCTUnwrap(hub.pending)
        relaunchMidCharge()
        _ = hub.descriptor()
        hub.update()
        let kept = try XCTUnwrap(hub.pending, "read back after iOS ended Volt")
        XCTAssertEqual(kept.title, waiting.title)
        XCTAssertEqual(kept.text, waiting.text)
        hub.dialogClosed(kept)
        XCTAssertNil(settings.string(forKey: ChargeAlertHub.pendingKey(scope)))
    }

    @MainActor
    func testADismissedKeptCardIsNeverTakenUp() throws {
        // #751 F01: the card kept at launch, dismissed before the watch comes back: no phantom.
        alertsOn()
        try connect()
        let first = try XCTUnwrap(model.notices.live)
        let card = first.state(try XCTUnwrap(first.facts()))
        let fake = FakeLiveActivityCenter()
        liveCenter = fake
        let key = "volt:" + scope
        fake.leave(key, card)
        relaunchMidCharge()
        let live = try XCTUnwrap(model.notices.live)
        live.launched()
        XCTAssertEqual(live.awaitingWatch, key)
        fake.endOutside(key)
        XCTAssertNil(live.awaitingWatch)
        try connect()
        run(2_000)
        XCTAssertNil(live.current)
        XCTAssertFalse(live.log.contains("resume " + key))
    }

    @MainActor
    func testColdStopWatchingRefreshesTheKeptCard() throws {
        // #751 F03: as the warm path, the card follows what still holds; with nothing else, it ends.
        alertsOn()
        try connect()
        let first = try XCTUnwrap(model.notices.live)
        let card = first.state(try XCTUnwrap(first.facts()))
        let fake = FakeLiveActivityCenter()
        liveCenter = fake
        let key = "volt:" + scope
        fake.leave(key, card)
        relaunchMidCharge()
        let live = try XCTUnwrap(model.notices.live)
        XCTAssertNil(live.perform(action: OngoingNotice.Action.stopAlertWatch.rawValue, key: key))
        XCTAssertTrue(live.log.contains("skipped " + key))
        XCTAssertEqual(live.log.last, "end " + key, "ended through refresh: no ride holds it")
        XCTAssertEqual(fake.running(), [])
    }

    func testTheSheetSaysWhenSoundsAreOff() {
        // #751 F09.
        let alarm = ChargeAlertPolicy.Settings(true, 80, false, 20, true, true)
        XCTAssertEqual(ChargeAlertSheet.alarmNote(alarm, soundsOff: true), L.alertSoundsOff)
        XCTAssertNil(ChargeAlertSheet.alarmNote(alarm, soundsOff: false))
        XCTAssertNil(ChargeAlertSheet.alarmNote(alarm.delivery(true, false), soundsOff: true))
    }
}
