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
}
