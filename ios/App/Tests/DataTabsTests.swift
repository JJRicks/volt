// Data's tabs (StatsScreen: Overview, Readings, Charts, Diagnostics) and #738's review leftovers: Home's last readings
// from the history when the phone kept none (r1 F02), and every render keeping its files out of the install's (r2 F01).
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
