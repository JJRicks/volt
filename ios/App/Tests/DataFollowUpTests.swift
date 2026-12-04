// #743 round 2's follow-ups on the app: kept readings arriving after a session opened go under it (F01), each reading's
// own last-seen time (F08), Export's kept readings (F10), Data's return to Overview (F04, MainActivity's Live Stats
// clock) and the drive mode's cue (F07, Ui.styleDriveMode).
import XCTest
import SwiftUI
import VoltKit
@testable import Volt

/// A saved scooter answered by SimulationScene.
private final class DataSceneTransport: ConnectionTransport {
    weak var events: TransportEvents?
    private let scene: SimulationScene
    private let scheduler: SessionScheduler
    private var running = false
    let candidate: ScooterCandidate?
    var advertisedPid: String? = SimulationScene.advertisedPid

    init(scheduler: SessionScheduler, candidate: ScooterCandidate?) {
        self.scheduler = scheduler; self.candidate = candidate
        scene = SimulationScene(scheduler: scheduler, charge: SimulationScene.Charge())
    }

    var link: ScooterLink { scene.scooter }
    var isSimulated: Bool { false }

    func open() {
        running = true
        events?.transportConnecting()
        scheduler.after(300) { [weak self] in
            guard let self, self.running else { return }
            self.events?.transportReady()
            self.tick()
        }
    }

    func attach(_ session: Session) { scene.scooter.session = session }
    func shutdown() { running = false; scene.scooter.close() }

    private func tick() {
        scheduler.after(1_000) { [weak self] in
            guard let self, self.running else { return }
            self.scene.step()
            self.tick()
        }
    }
}

final class DataFollowUpTests: XCTestCase {
    private var suite: String!
    private var settings: UserDefaults!
    private var clock: ManualScheduler!
    private var root: URL!
    private var model: AppModel!
    private var scooter: SavedScooter!

    override func setUp() {
        suite = "volt-data-followup-tests-\(UUID().uuidString)"
        settings = UserDefaults(suiteName: suite)!
        clock = ManualScheduler()
        root = FileManager.default.temporaryDirectory.appendingPathComponent("data-followup-tests-\(UUID().uuidString)", isDirectory: true)
        model = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: settings,
                         makeScheduler: { [unowned self] in self.clock }, policyClock: clock, ridesRoot: root)
        model.makeTransport = { [unowned self] _, _ in
            DataSceneTransport(scheduler: self.clock, candidate: ScooterCandidate(peripheralID: self.scooter.peripheralID!))
        }
        scooter = SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:01", advertisedPid: SimulationScene.advertisedPid)
        model.store.put(scooter)
        try? model.keys.save(SimulationScene.ownerKey, for: scooter.id)
    }

    override func tearDown() {
        model.connection?.close()
        settings.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
    }

    private func run(_ ms: Int64) {
        var left = ms
        while left > 0 {
            clock.advance(100); left -= 100
            RunLoop.main.run(until: Date().addingTimeInterval(0.001))
        }
    }

    /// F01 + F08 + F10: the history's latest snapshot answering after the session opened fills in what the session hasn't
    /// reported, last known and dated by when it was kept; the session's own readings stay its own. Before any session,
    /// the kept readings export with no age.
    func testKeptReadingsArrivingAfterASessionOpenedGoUnderIt() throws {
        let kept: Int64 = 1_764_800_000_000
        model.showIdle(scooter.id)
        let idle = try XCTUnwrap(model.connection)
        idle.restore(LastKnownReadings(capturedWallMs: kept, entries: [.init(key: "battery_percent", value: "41 %", number: 41, sourceCmd: 0x72)]))
        XCTAssertTrue(idle.diagnosticRestored, "kept readings only: Export gives them no age")
        XCTAssertEqual(StatsDiagnosticsExport.fields(idle.diagnosticMetrics, nowMs: idle.sessionNowMs, restored: idle.diagnosticRestored)
            .first { $0.key == "battery_percent" }?.ageMs, nil)
        model.dropConnection()

        _ = model.connect(scooter.id)
        run(5_000)
        let c = try XCTUnwrap(model.connection)
        XCTAssertEqual(c.phase, .ready)
        XCTAssertFalse(c.diagnosticRestored)
        let unreported = try XCTUnwrap(c.diagnosticMetrics.first { $0.value == nil && HistoryCatalog.metric($0.key) != nil }?.key,
                                       "a reading the simulation doesn't send")
        let battery = c.readings.batteryPercent
        XCTAssertNotNil(battery)
        c.restore(LastKnownReadings(capturedWallMs: kept, entries: [
            .init(key: "battery_percent", value: "12 %", number: 12, sourceCmd: 0x72),
            .init(key: unreported, value: "42", number: 42, sourceCmd: 0x70)]))
        let shown = try XCTUnwrap(c.readings.groups.flatMap(\.metrics).first { $0.key == unreported }, "filled in from the kept readings")
        XCTAssertEqual(shown.value, "42")
        XCTAssertFalse(c.readings.liveKeys.contains(unreported), "last known, never live")
        XCTAssertEqual(c.readingWallMs(shown), kept, "dated by when it was kept, not the session's last report")
        XCTAssertEqual(c.readings.batteryPercent, battery, "the session's own reading stays")
        let live = try XCTUnwrap(c.readings.groups.flatMap(\.metrics).first { $0.key == "battery_percent" })
        XCTAssertGreaterThan(c.readingWallMs(live), kept, "a session reading by its own arrival")
    }

    /// F04: MainActivity's Live Stats clock. Under ten seconds away keeps the section; ten seconds, another boot, or a
    /// fresh start of Volt with no clock running opens Overview; a page of Data's own never starts the clock.
    func testDataReturnsToOverviewAsAndroidsLiveStatsDoes() {
        let prefs = Prefs(UserDefaultsPrefStorage(settings))
        let choices = DataChoices(settings: settings)
        choices.section = "Charts"
        DataChoices.markAway(settings, nowMs: 1_000, boot: 7)
        DataChoices.markAway(settings, nowMs: 4_000, boot: 7)
        XCTAssertEqual(prefs.get(PrefsRegistry.App.statsAwayElapsed), 1_000, "the first leave starts the clock")
        choices.returned(nowMs: 10_999, boot: 7)
        XCTAssertEqual(choices.section, "Charts", "back within ten seconds")
        XCTAssertEqual(prefs.get(PrefsRegistry.App.statsAwayElapsed), -1, "the clock stops")
        DataChoices.markAway(settings, nowMs: 20_000, boot: 7)
        choices.returned(nowMs: 30_000, boot: 7)
        XCTAssertEqual(choices.section, "Overview", "ten seconds away")
        XCTAssertEqual(prefs.get(PrefsRegistry.App.statsSection), "Overview")
        choices.section = "Diagnostics"
        DataChoices.markAway(settings, nowMs: 40_000, boot: 7)
        choices.returned(nowMs: 41_000, boot: 8)
        XCTAssertEqual(choices.section, "Overview", "another boot")
        choices.returned(nowMs: 50_000, boot: 8)
        XCTAssertEqual(choices.section, "Overview", "no clock, Data open: nothing changes")

        // A fresh start of Volt (AppModel's launch): Overview, unless Data was left under ten seconds ago.
        choices.section = "Readings"
        _ = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: settings, ridesRoot: root)
        XCTAssertEqual(DataChoices(settings: settings).section, "Overview", "a fresh start with no clock running")
        _ = prefs.set(PrefsRegistry.App.statsSection, "Readings")
        DataChoices.markAway(settings)
        _ = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: settings, ridesRoot: root)
        XCTAssertEqual(DataChoices(settings: settings).section, "Readings", "left a moment ago")
    }

    /// F07: Ui.styleDriveMode's cue on a known drive mode: SPORT red, ECO green, WALK drawn as the walker, all grey
    /// when last known; an unknown model, another reading or another mode keeps the row's colour.
    func testTheDriveModeCueIsAndroids() {
        let ut5Max = 2538
        XCTAssertEqual(DataDriveMode.cue("driving_mode", number: 2, value: "2 (raw)", product: ut5Max), .eco)
        XCTAssertEqual(DataDriveMode.cue("driving_mode", number: 3, value: "3 (raw)", product: ut5Max), .sport)
        XCTAssertEqual(DataDriveMode.cue("driving_mode", number: 11, value: "11 (raw)", product: ut5Max), .walk)
        XCTAssertEqual(DataDriveMode.cue("driving_mode", number: 7, value: "7 (raw)", product: ut5Max), .other, "a code without a name")
        XCTAssertEqual(DataDriveMode.cue("driving_mode", number: 3, value: "3 (raw)", product: 0), .other, "names unknown")
        XCTAssertEqual(DataDriveMode.cue("driving_mode", number: 3, value: nil, product: ut5Max), .other, "no value")
        XCTAssertEqual(DataDriveMode.cue("speed_kmh", number: 3, value: "3", product: ut5Max), .other)
        XCTAssertEqual(DataDriveMode.color(.sport, live: true), VoltPalette.accent)
        XCTAssertEqual(DataDriveMode.color(.eco, live: true), VoltPalette.ok)
        XCTAssertEqual(DataDriveMode.color(.walk, live: true), VoltPalette.text)
        for cue in [DataDriveMode.Cue.sport, .eco, .walk] { XCTAssertEqual(DataDriveMode.color(cue, live: false), VoltPalette.muted) }
        XCTAssertNil(DataDriveMode.color(.other, live: true))
    }

    /// #779 r1 F04/F11: kept readings keep their own times through a restore and the next session's adopt; one the new
    /// session doesn't report still reads its own "Last seen", not one shared time.
    func testKeptReadingsKeepTheirOwnTimesThroughASession() throws {
        let snapshot: Int64 = 1_764_800_000_000, older: Int64 = 1_764_790_000_000
        model.showIdle(scooter.id)
        let idle = try XCTUnwrap(model.connection)
        idle.restore(LastKnownReadings(capturedWallMs: snapshot, entries: [
            .init(key: "battery_percent", value: "41 %", number: 41, sourceCmd: 0x72, capturedWallMs: snapshot),
            .init(key: "voltage_v", value: "50.1 V", number: 50.1, sourceCmd: 0x72, capturedWallMs: older)]))
        let volts = try XCTUnwrap(idle.readings.groups.flatMap(\.metrics).first { $0.key == "voltage_v" })
        XCTAssertEqual(idle.readingWallMs(volts), older, "its own time, not the snapshot's")
        XCTAssertEqual(DataReadings(idle)["voltage_v"]?.capturedWallMs, older)
        model.dropConnection()

        _ = model.connect(scooter.id)
        run(5_000)
        let c = try XCTUnwrap(model.connection)
        XCTAssertEqual(c.phase, .ready)
        let unreported = try XCTUnwrap(c.diagnosticMetrics.first { $0.value == nil && HistoryCatalog.metric($0.key) != nil }?.key)
        c.restore(LastKnownReadings(capturedWallMs: snapshot, entries: [
            .init(key: unreported, value: "42", number: 42, sourceCmd: 0x70, capturedWallMs: older)]))
        let shown = try XCTUnwrap(c.readings.groups.flatMap(\.metrics).first { $0.key == unreported })
        XCTAssertEqual(c.readingWallMs(shown), older, "a late kept reading keeps its own time under the session")
    }

    /// #779 r1 F07: Data & history is Data's own page; an absence judged there (Volt back in front after ten seconds)
    /// resets the stored section, and Data shows it on return.
    func testDataShowsASectionResetWhileOnDataAndHistory() {
        let choices = DataChoices(settings: settings)
        choices.section = "Charts"
        DataChoices.markAway(settings, nowMs: 1_000, boot: 7)
        DataChoices.expireSection(settings, retainActive: true, nowMs: 20_000, boot: 7)
        DataChoices.markActive(settings)
        XCTAssertEqual(choices.section, "Charts", "Data's page isn't showing yet")
        choices.returned(nowMs: 21_000, boot: 7)
        XCTAssertEqual(choices.section, "Overview", "back on Data: the reset section")
    }

    /// #791 follow-up: kept readings merged under a session that hasn't read a sign state bring their own (as a restore
    /// does), so a kept unsigned current shows its unknown direction instead of passing as signed.
    func testALateMergeBringsTheKeptSignState() throws {
        _ = model.connect(scooter.id)
        let c = try XCTUnwrap(model.connection)
        // The history answers once the session has its first readings and before it reads a sign state.
        var waited: Int64 = 0
        while waited < 5_000 && !(!c.diagnosticRestored && !c.diagnosticMetrics.isEmpty && c.diagnosticMetrics.contains { $0.value != nil }) {
            run(100); waited += 100
        }
        XCTAssertFalse(c.diagnosticRestored, "a session's readings")
        XCTAssertNil(c.diagnosticMetrics.first { $0.key == "current_sign_state" }?.value, "no sign state read yet")
        XCTAssertTrue(c.readings.currentSigned, "no sign state read: signed")
        c.restore(LastKnownReadings(capturedWallMs: 1_764_800_000_000, entries: [
            .init(key: "current_sign_state", value: "254 (raw)", number: 254, sourceCmd: 0x70),
            .init(key: "current_a", value: "3.2 A", number: 3.2, sourceCmd: 0x70)]))
        XCTAssertFalse(c.readings.currentSigned, "the kept unsigned state: the direction is unknown")
    }

    /// #799 r1 P3: a kept negative current under a kept sign state may have been decoded under an old 0/1 sign, so it
    /// isn't sign evidence, in a restore or a late merge; with no kept sign state it is.
    func testAKeptNegativeUnderAKeptSignStateIsNoEvidence() throws {
        let stale = LastKnownReadings(capturedWallMs: 1_764_800_000_000, entries: [
            .init(key: "current_sign_state", value: "254 (raw)", number: 254, sourceCmd: 0x70),
            .init(key: "current_a", value: "-3.2 A", number: -3.2, sourceCmd: 0x70)])
        model.showIdle(scooter.id)
        let idle = try XCTUnwrap(model.connection)
        idle.restore(stale)
        XCTAssertFalse(idle.readings.currentSigned, "restore: the kept 254 rules, its negative isn't evidence")
        model.dropConnection()
        model.showIdle(scooter.id)
        let bare = try XCTUnwrap(model.connection)
        bare.restore(LastKnownReadings(capturedWallMs: 1_764_800_000_000, entries: [
            .init(key: "current_a", value: "-3.2 A", number: -3.2, sourceCmd: 0x70)]))
        XCTAssertTrue(bare.readings.currentSigned, "restore with no kept sign state: the negative is its own sign bit")
        model.dropConnection()

        _ = model.connect(scooter.id)
        let c = try XCTUnwrap(model.connection)
        var waited: Int64 = 0
        while waited < 5_000 && !(!c.diagnosticRestored && !c.diagnosticMetrics.isEmpty && c.diagnosticMetrics.contains { $0.value != nil }) {
            run(100); waited += 100
        }
        XCTAssertNil(c.diagnosticMetrics.first { $0.key == "current_sign_state" }?.value, "no sign state read yet")
        c.restore(stale)
        XCTAssertFalse(c.readings.currentSigned, "late merge: the kept 254 rules, its negative isn't evidence")
    }
}
