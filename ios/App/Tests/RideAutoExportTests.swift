// Automatic copies against the app's own storage (RideAutoExportRunner): a finished ride copied once into the chosen
// folder (a temporary folder stands in for the picker's), never twice; a ride finished while the folder is gone waits
// and is copied at the next pass; off drops the waiting rides and the folder (Android's set(false)); a bookmark that
// no longer resolves asks for the folder again; a start during a pass runs one more. Passes are started explicitly and
// awaited through their completion, never by elapsed time. Synthetic data only.

import XCTest
import VoltKit
@testable import Volt

final class RideAutoExportTests: XCTestCase {
    private var suite: String!
    private var settings: UserDefaults!
    private var clock: ManualScheduler!
    private var root: URL!
    private var rides: RideController!
    private var runner: RideAutoExportRunner { rides.autoExport }
    private var passes: [(RideAutoExport.Problem, RideAutoExport.Problem, Bool)] = []

    override func setUp() {
        suite = "volt-ride-auto-export-tests-\(UUID().uuidString)"
        settings = UserDefaults(suiteName: suite)!
        clock = ManualScheduler()
        root = FileManager.default.temporaryDirectory.appendingPathComponent("volt-auto-export-\(UUID().uuidString)", isDirectory: true)
        rides = RideController(root: root, settings: settings, clock: clock)
        rides.timerTicks = false
        rides.autoStartPolicy = AutoStartPolicy()
        let cache = root.appendingPathComponent("cache", isDirectory: true)
        try? FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        runner.source = rides.autoExportSource(cache: cache, zone: { TimeZone(identifier: "America/Denver")! })
        runner.done = { [unowned self] in passes.append(($0, $1, $2)) }
        runner.enabled = true
    }

    override func tearDown() {
        settings.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
    }

    private func spin(_ until: () -> Bool, timeout: TimeInterval = 60) {
        let end = Date().addingTimeInterval(timeout)
        while !until() && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    }

    /// One finished synthetic ride; returns its id.
    private func seed(_ n: Int = 0) throws -> String {
        let library = try RideLibrary(directory: root.appendingPathComponent("rides"), heldDirectory: root.appendingPathComponent("rides-held"))
        let wall: Int64 = 1_791_806_400_000 + Int64(n) * 86_400_000
        let id = try library.start(scooterId: "UT5", label: "Ride \(n)", wallMs: wall, monoMs: 0)
        for s in 0..<60 {
            let ms = Int64(s) * 1000
            try library.sample(wallMs: wall + ms, monoMs: ms, readings: [
                ("speed_kmh", RideJournal.Reading(number: 18, text: "18", unit: "", sourceCmd: 0x92, updatedMonoMs: ms)),
                ("odometer_km", RideJournal.Reading(number: 100 + Double(s) * 0.01, text: "", unit: "", sourceCmd: 0x92, updatedMonoMs: ms))])
        }
        _ = try library.stop(wallMs: wall + 60_000, monoMs: 60_000)
        return id
    }

    private func open() {
        rides.open()
        spin { rides.storageReady }
    }
    private func folder(_ name: String = "picked") throws -> URL {
        let url = root.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
    private func pass() {
        let before = passes.count
        runner.start()
        spin { passes.count > before && !runner.busy }
    }
    private func names(_ url: URL) -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []).sorted() }

    func testAFinishedRideIsCopiedOnceIntoTheFolder() throws {
        let id = try seed()
        open()
        let picked = try folder()
        try runner.keep(picked, turnOn: true)
        XCTAssertEqual(runner.rowState, .SAVING)
        runner.queue(id)
        pass()
        let name = RideAutoExport.everythingName(id, 1_791_806_400_000, zone: TimeZone(identifier: "America/Denver")!)
        XCTAssertEqual(names(picked), [name])
        XCTAssertEqual(runner.pending, [])
        XCTAssertEqual(passes.last?.1, .NONE)
        let first = try Data(contentsOf: picked.appendingPathComponent(name))
        XCTAssertNotNil(try JSONSerialization.jsonObject(with: first))
        // Queued again (a second stop of the same id): the same bytes are left alone, never a "name (1)".
        let modified = try FileManager.default.attributesOfItem(atPath: picked.appendingPathComponent(name).path)[.modificationDate] as? Date
        runner.queue(id)
        pass()
        XCTAssertEqual(names(picked), [name])
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: picked.appendingPathComponent(name).path)[.modificationDate] as? Date, modified)
        XCTAssertEqual(names(root.appendingPathComponent("cache")), [], "every staging folder removed")
    }

    func testARideFinishedWhileTheFolderIsGoneWaitsForTheNextPass() throws {
        let a = try seed(0), b = try seed(1)
        open()
        let picked = try folder()
        try runner.keep(picked, turnOn: true)
        try FileManager.default.removeItem(at: picked)
        runner.queue(a); runner.queue(b)
        pass()
        XCTAssertEqual(runner.pending, [a, b], "both wait")
        XCTAssertEqual(runner.problem, .FOLDER)
        XCTAssertEqual(runner.rowState, .FOLDER_PROBLEM)
        _ = try folder()
        try runner.keep(picked, turnOn: false)
        XCTAssertEqual(runner.problem, .NONE, "a folder chosen again clears the problem")
        pass()
        XCTAssertEqual(runner.pending, [])
        XCTAssertEqual(names(picked).count, 2)
    }

    func testOffDropsTheWaitingRidesAndTheFolder() throws {
        let id = try seed()
        open()
        try runner.keep(try folder(), turnOn: true)
        runner.queue(id)
        runner.set(on: false)
        XCTAssertEqual(runner.rowState, .OFF)
        XCTAssertEqual(runner.pending, [])
        XCTAssertNil(settings.data(forKey: RideAutoExport.folder))
        XCTAssertFalse(runner.waiting)
        runner.queue(id)
        XCTAssertEqual(runner.pending, [], "off: a finished ride doesn't wait")
        let count = passes.count
        runner.start()
        XCTAssertFalse(runner.busy)
        XCTAssertEqual(passes.count, count, "no pass while off")
    }

    func testABookmarkThatNoLongerResolvesAsksAgain() throws {
        let id = try seed()
        open()
        settings.set(true, forKey: RideAutoExport.on)
        settings.set(Data("not a bookmark".utf8), forKey: RideAutoExport.folder)
        XCTAssertEqual(runner.rowState, .FOLDER_PROBLEM)
        runner.queue(id)
        pass()
        XCTAssertEqual(runner.problem, .FOLDER)
        XCTAssertEqual(runner.pending, [id])
        settings.removeObject(forKey: RideAutoExport.folder)
        XCTAssertEqual(runner.rowState, .CHOOSE_FOLDER, "on with no folder on this phone (a restored setting)")
    }

    func testTheRetiredRouteCsvSwitchTurnsItOn() {
        settings.set(true, forKey: RideAutoExport.legacyRouteCsv)
        let fresh = RideAutoExportRunner(settings: settings, source: { _ in nil })
        XCTAssertTrue(fresh.isOn)
        XCTAssertTrue(settings.bool(forKey: RideAutoExport.on))
        XCTAssertFalse(settings.bool(forKey: RideAutoExport.legacyRouteCsv))
    }

    /// Until the settings row and folder picker ship, a restored "on" (an Android backup) queues and runs nothing.
    func testARestoredOnRunsNothingBeforeTheSettingsRowShips() {
        XCTAssertFalse(RideAutoExportRunner.settingsRowShipped)
        settings.set(true, forKey: RideAutoExport.on)
        let fresh = RideAutoExportRunner(settings: settings, source: { _ in XCTFail("no pass may run"); return nil })
        XCTAssertFalse(fresh.enabled)
        fresh.queue("00000000-0000-4000-8000-000000000000")
        XCTAssertNil(settings.string(forKey: RideAutoExport.pending), "nothing queued")
        settings.set("00000000-0000-4000-8000-000000000001", forKey: RideAutoExport.pending)
        fresh.start()
        XCTAssertFalse(fresh.busy, "no pass started")
        XCTAssertTrue(settings.bool(forKey: RideAutoExport.on), "the stored switch is left as restored")
    }

    /// A deleted ride has nothing to write: it finishes quietly and needs no folder.
    func testADeletedRideFinishesQuietly() throws {
        open()
        let picked = try folder()
        try runner.keep(picked, turnOn: true)
        runner.queue("00000000-0000-4000-8000-000000000000")
        pass()
        XCTAssertEqual(runner.pending, [])
        XCTAssertEqual(runner.problem, .NONE)
        XCTAssertEqual(names(picked), [])
    }
}
