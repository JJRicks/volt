// Data's tabs (StatsScreen: Overview, Readings, Charts, Diagnostics) and #738's review leftovers: Home's last readings
// from the history when the phone kept none (r1 F02), and every render keeping its files out of the install's (r2 F01).
import SwiftUI
import XCTest
import VoltKit
@testable import Volt

final class DataTabsTests: XCTestCase {
    private var suite: String!
    private var settings: UserDefaults!
    private var root: URL!

    override func setUp() {
        suite = "volt-data-tabs-tests-\(UUID().uuidString)"
        settings = UserDefaults(suiteName: suite)!
        root = FileManager.default.temporaryDirectory.appendingPathComponent("volt-data-tabs-tests-" + UUID().uuidString, isDirectory: true)
    }

    override func tearDown() {
        settings.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
    }

    private func makeModel(_ storage: InMemoryScooterListStorage) -> AppModel {
        AppModel(storage: storage, secrets: InMemorySecretBackend(), settings: settings, ridesRoot: root)
    }

    /// Runs the main queue until `done` holds (the history answers through it).
    private func runMain(until done: () -> Bool) {
        let limit = Date().addingTimeInterval(20)
        while !done() && Date() < limit { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    }

    private func snapshot(battery: Double, at wall: Int64) -> HistorySnapshot {
        var readings = OrderedMap<HistoryReading>()
        readings.put("battery_percent", HistoryReading(key: "battery_percent", label: "Battery", group: "Battery",
                                                       value: JavaFormat.fixed(battery, 0) + " %", unit: "%", number: battery,
                                                       capturedWallMs: wall, live: true))
        return HistorySnapshot(readings: readings, features: OrderedMap(), capturedWallMs: wall)
    }

    /// r1 F02: a restored phone (the history holds a latest snapshot, the settings no kept readings) shows them on Home.
    func testHomeSeedsItsLastReadingsFromTheHistory() throws {
        let storage = InMemoryScooterListStorage()
        let model = makeModel(storage)
        let scooter = SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:01", advertisedPid: "25382")
        model.store.put(scooter)
        let wall: Int64 = 1_764_700_000_000
        model.history.record(scooter.id.uuidString, snapshot(battery: 58, at: wall), session: 1, enabled: true)
        model.history.drain()
        XCTAssertNil(LastKnownStore(defaults: settings).load(scooter.id))
        model.showIdle(scooter.id)
        let c = try XCTUnwrap(model.connection)
        runMain { c.readings.batteryPercent != nil }
        XCTAssertEqual(c.readings.batteryPercent, 58)
        XCTAssertEqual(c.lastSeen.map { Int64(($0.timeIntervalSince1970 * 1000).rounded()) }, wall)
        XCTAssertEqual(c.phase, .idle, "nothing connects")
    }

    /// The phone's own kept readings win: the history isn't read over them.
    func testKeptReadingsWinOverTheHistory() throws {
        let storage = InMemoryScooterListStorage()
        let model = makeModel(storage)
        let scooter = SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:01", advertisedPid: "25382")
        model.store.put(scooter)
        model.history.record(scooter.id.uuidString, snapshot(battery: 58, at: 1_764_700_000_000), session: 1, enabled: true)
        model.history.drain()
        LastKnownStore(defaults: settings).save(LastKnownReadings(capturedWallMs: 1_764_800_000_000, entries: [
            .init(key: "battery_percent", value: "41 %", number: 41, sourceCmd: 0x72)]), for: scooter.id)
        model.showIdle(scooter.id)
        let c = try XCTUnwrap(model.connection)
        var answered = false
        model.history.load(scooter.id.uuidString) { _ in answered = true }
        runMain { answered }
        XCTAssertEqual(c.readings.batteryPercent, 41)
    }

    /// In German, Home's reading cards write a stored km/h speed and a km distance with a decimal comma, as Android's
    /// DashboardScreen.format (DisplayUnits.speed, metricText; #1036 r1 F06), and a current whose direction isn't known
    /// shows its magnitude in German separators in Data and on Home alike (#1036 r1 F04). English keeps the stored text.
    func testHomeAndDataReadingsInTheShownLanguagesSeparators() throws {
        let storage = InMemoryScooterListStorage()
        let model = makeModel(storage)
        let scooter = SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:02", advertisedPid: "25382")
        model.store.put(scooter)
        LastKnownStore(defaults: settings).save(LastKnownReadings(capturedWallMs: 1_764_800_000_000, entries: [
            .init(key: "speed_kmh", value: "25.0 km/h", number: 25, sourceCmd: 0x70),
            .init(key: "odometer_km", value: "707.1 km", number: 707.1, sourceCmd: 0x70),
            .init(key: "current_a", value: "-2.5 A", number: -2.5, sourceCmd: 0x70)]), for: scooter.id)
        model.showIdle(scooter.id)
        let c = try XCTUnwrap(model.connection)
        func metric(_ key: String) throws -> Metric { try XCTUnwrap(c.readings.groups.flatMap(\.metrics).first { $0.key == key }) }
        let speed = try metric("speed_kmh"), odometer = try metric("odometer_km"), current = try metric("current_a")
        let saved = UserDefaults.standard.object(forKey: UnitPreferences.unitsKey)
        UserDefaults.standard.set("km", forKey: UnitPreferences.unitsKey)
        defer {
            if let saved { UserDefaults.standard.set(saved, forKey: UnitPreferences.unitsKey) } else { UserDefaults.standard.removeObject(forKey: UnitPreferences.unitsKey) }
            TextCatalog.chosenLanguage = AppLanguages.english
        }
        TextCatalog.chosenLanguage = AppLanguages.english
        XCTAssertEqual(VoltDashboard.readingValue(speed, signed: true), "25.0 km/h")
        XCTAssertEqual(VoltDashboard.readingValue(odometer, signed: true), "707.1 km")
        XCTAssertEqual(VoltDashboard.readingValue(current, signed: false), "2.5 A")
        XCTAssertEqual(ReadingsSection.value(current, signed: false, units: "km", temperature: "c"), "2.5 A")
        TextCatalog.chosenLanguage = "de"
        func quantity(_ number: String, _ unit: String) -> String { TextCatalog.string("fmt_quantity", number, TextCatalog.string(unit)) }
        XCTAssertEqual(VoltDashboard.readingValue(speed, signed: true), quantity("25,0", "units_kmh"))
        XCTAssertEqual(VoltDashboard.readingValue(odometer, signed: true), quantity("707,1", "units_km"))
        XCTAssertEqual(ReadingsSection.value(current, signed: false, units: "km", temperature: "c"), quantity("2,5", "units_amp"))
        XCTAssertEqual(ReadingsSection.value(current, signed: true, units: "km", temperature: "c"), quantity("-2,5", "units_amp"))
    }

    /// #743 review: a known drive mode reads as its name on Data (StatsScreen.display and readingLabel): a UT5 MAX in
    /// code 2 is "Drive mode: ECO" in Readings, favourites and the details, never "2 (raw)"; a model whose names Volt
    /// doesn't know keeps the raw code under the reading's own name.
    func testAUt5MaxDriveModeReadsItsName() throws {
        let storage = InMemoryScooterListStorage()
        let model = makeModel(storage)
        let scooter = SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:01", advertisedPid: "25382")
        model.store.put(scooter)
        LastKnownStore(defaults: settings).save(LastKnownReadings(capturedWallMs: 1_764_800_000_000, entries: [
            .init(key: "driving_mode", value: "2 (raw)", number: 2, sourceCmd: 0x70)]), for: scooter.id)
        model.showIdle(scooter.id)
        let c = try XCTUnwrap(model.connection)
        XCTAssertEqual(c.driveModeProduct, 2538, "a UT5 MAX")
        let m = try XCTUnwrap(c.readings.groups.flatMap(\.metrics).first { $0.key == "driving_mode" })
        XCTAssertEqual(m.value, "2 (raw)", "Telemetry keeps the code")
        XCTAssertEqual(ReadingsSection.value(m, signed: true, units: "mi", temperature: "c", driveModeProduct: c.driveModeProduct), "ECO")
        XCTAssertEqual(ReadingsSection.label(m, signed: true, driveModeProduct: c.driveModeProduct), "Drive mode")
        XCTAssertEqual(ReadingsSection.label(m, signed: true, full: true, driveModeProduct: c.driveModeProduct), "Drive mode")
        let r = try XCTUnwrap(DataReadings(c)["driving_mode"])
        XCTAssertEqual(OverviewSection.display(r, signed: true, units: "mi", temperature: "c", driveModeProduct: c.driveModeProduct), "ECO")
        XCTAssertEqual(OverviewSection.name(r, signed: true, driveModeProduct: c.driveModeProduct), "Drive mode")
        // A code the UT5 MAX's names don't cover keeps its code; an unknown model keeps the reading's own name and value.
        XCTAssertEqual(DataDriveMode.name("driving_mode", number: 7, product: 2538), "7 (raw)")
        XCTAssertNotEqual(ReadingsSection.value(m, signed: true, units: "mi", temperature: "c", driveModeProduct: 0), "ECO")
        XCTAssertEqual(ReadingsSection.label(m, signed: true, driveModeProduct: 0), ScooterReadingLabels.label("driving_mode", fallback: m.label))
        XCTAssertEqual(ReadingsSection.label(m, signed: true, full: true, driveModeProduct: 0), ScooterReadingLabels.full("driving_mode", fallback: m.label))
        XCTAssertNil(DataDriveMode.name("speed_kmh", number: 2, product: 2538))
    }

    /// The tabs' choices are kept under Android's names and forms (StatsScreen, StatsCharts).
    func testChoicesAreKeptUnderAndroidsKeys() {
        let catalog = HistoryCatalog.metrics.map(\.key)
        let choices = DataChoices(settings: settings)
        XCTAssertEqual(choices.section, "Overview")
        choices.section = "Charts"
        choices.toggleFavourite("voltage_v", catalog: catalog)
        choices.toggleChartFavourite("battery_percent", catalog: catalog)
        choices.toggleFavourite("speed_kmh", catalog: catalog)
        choices.window = 5
        choices.toggleOpen("c:Battery")
        let prefs = Prefs(UserDefaultsPrefStorage(settings))
        XCTAssertEqual(prefs.get(PrefsRegistry.App.statsSection), "Charts")
        XCTAssertEqual(prefs.get(PrefsRegistry.App.statsFavourites), ["voltage_v", "speed_kmh"])
        XCTAssertEqual(prefs.get(PrefsRegistry.App.statsChartFavourites), ["battery_percent"])
        XCTAssertEqual(prefs.get(PrefsRegistry.App.statsFavouriteOrder), "reading:voltage_v\nchart:battery_percent\nreading:speed_kmh")
        XCTAssertEqual(prefs.get(PrefsRegistry.App.statsChartWindow), 5)
        XCTAssertEqual(prefs.get(PrefsRegistry.App.statsChartGroup("Battery")!), true)
        let again = DataChoices(settings: settings)
        XCTAssertEqual(again.section, "Charts")
        XCTAssertTrue(again.isOpen("c:Battery"))
        XCTAssertEqual(again.order(catalog), ["reading:voltage_v", "chart:battery_percent", "reading:speed_kmh"])
        again.saveOrder(["reading:speed_kmh", "reading:voltage_v", "chart:battery_percent"])
        again.toggleFavourite("voltage_v", catalog: catalog)
        XCTAssertEqual(DataChoices(settings: settings).order(catalog), ["reading:speed_kmh", "chart:battery_percent"])
        settings.set("Nonsense", forKey: "stats_section")
        XCTAssertEqual(DataChoices(settings: settings).section, "Overview")
    }

    /// Diagnostics from the simulation: the connection's events, the frames (no sensitive command), and Refresh asking
    /// the read bundle again until every diagnostic read has answered.
    func testDiagnosticsEventsFramesAndRefresh() throws {
        let clock = ManualScheduler()
        let model = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: settings,
                             makeScheduler: { clock }, policyClock: clock, ridesRoot: root)
        let c = model.startSimulation()
        clock.advance(3_000)
        runMain { c.phase == .ready }
        XCTAssertEqual(c.phase, .ready)
        XCTAssertTrue(c.events.lines.contains { $0.hasSuffix("  Connected") }, "\(c.events.lines)")
        XCTAssertFalse(c.events.lines.contains { $0.lowercased().contains("pin") })
        let frames = c.diagnosticFrames
        XCTAssertFalse(frames.isEmpty)
        XCTAssertFalse(frames.contains { ScooterCommands.sensitiveCommand($0.cmd) })
        let asked = try XCTUnwrap(c.refreshDiagnostics())
        XCTAssertTrue(StatsDiagnostics.refreshing(requestedMs: asked, nowMs: asked, answeredMs: c.diagnosticAnswers))
        clock.advance(2_000)
        runMain { (c.diagnosticAnswers["response_70"] ?? 0) >= asked }
        // The bundle went out again: the reads the simulated scooter answers have answered since the ask. (It doesn't
        // answer every diagnostic read, so its wait would run to 8 s: the page never spins for the simulation, as
        // Android's StatsScreen.refreshDiagnostics.)
        for key in ["response_70", "response_72", "response_79"] {
            XCTAssertGreaterThanOrEqual(c.diagnosticAnswers[key] ?? -1, asked, key)
        }
        XCTAssertFalse(StatsDiagnostics.refreshing(requestedMs: asked, nowMs: asked + 8_001, answeredMs: c.diagnosticAnswers), "8 s at most")
        let json = StatsDiagnosticsExport(appVersion: "t", capturedAtMs: 1, simulated: true, connected: true, connection: "READY",
                                          fields: StatsDiagnosticsExport.fields(c.diagnosticMetrics, nowMs: c.sessionNowMs),
                                          frames: c.diagnosticFrames).json()
        XCTAssertFalse(json.contains(SimulationScene.ownerKey.lowercased()), "the owner key never appears")
        XCTAssertFalse(json.contains(SimulationScene.ownerKey.uppercased()))
        c.close()
        XCTAssertNil(c.refreshDiagnostics(), "nothing is asked without an open session")
    }

    /// #862 round 1: with no connection (a simulation that ended, nothing connected yet), Diagnostics still has the app's
    /// recent events, as Android's StatsScreen reads BleController.events whatever the link.
    func testDiagnosticsShowsTheAppsEventsWithNoConnection() {
        let clock = ManualScheduler()
        let model = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: settings,
                             makeScheduler: { clock }, policyClock: clock, ridesRoot: root)
        _ = model.startSimulation()
        clock.advance(3_000)
        model.dropConnection()
        XCTAssertNil(model.connection)
        XCTAssertTrue(model.activity.events.lines.contains { $0.hasSuffix("  Simulation off") })
        XCTAssertFalse(StatsDiagnostics.shown(model.activity.events.lines).isEmpty, "what the card shows")
        let choices = DataChoices(settings: settings)
        choices.section = "Diagnostics"
        let host = UIHostingController(rootView: NavigationStack { MoreReadingsView() }.environmentObject(model).environmentObject(Router()))
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 375, height: 812))
        window.rootViewController = host
        window.makeKeyAndVisible()
        host.view.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        window.isHidden = true
        let card = UIHostingController(rootView: DiagnosticsEventsCard(lines: model.activity.events.lines))
        XCTAssertGreaterThan(card.sizeThatFits(in: CGSize(width: 375, height: 2_000)).height, 48 * 2, "a row per event, not None yet")
    }

    #if DEBUG
    /// r2 F01: a render whose scene names no folder (Home's, here) keeps its history, rides and charges in a temporary
    /// folder, never the app's real ones.
    func testEveryRenderKeepsItsFilesOutOfTheInstall() {
        let real = RideController.applicationSupport()
        for screen in ["home-paused", "home-note", "settings", "no-such-scene"] {
            let model = RenderSetup(screen: screen).makeModel()
            XCTAssertTrue(model.history.file.path.hasPrefix(FileManager.default.temporaryDirectory.path), screen)
            XCTAssertFalse(model.history.file.path.hasPrefix(real.path), screen)
            XCTAssertTrue(model.rides.root.path.hasPrefix(FileManager.default.temporaryDirectory.path), screen)
        }
    }
    #endif
}
