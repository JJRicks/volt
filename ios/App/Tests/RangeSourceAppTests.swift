// Range source on the iPhone (AppModel+RangeSource, ScooterConnection.learnedRangeKm), against a simulated scooter
// answering a saved one on a ManualScheduler, with three synthetic recorded rides in the test's own folder: Home's range
// line for each choice, the fall-backs to the scooter's own (no estimate, simulation), and the choice kept under
// Android's key. Synthetic numbers only; no real time.

import XCTest
import VoltKit
@testable import Volt

final class RangeSourceAppTests: XCTestCase {
    private var suite: String!
    private var settings: UserDefaults!
    private var clock: ManualScheduler!
    private var model: AppModel!
    private var scooter: SavedScooter!
    private var root: URL!
    private var transport: RenderSimulatedTransport?

    override func setUp() {
        suite = "volt-range-source-tests-\(UUID().uuidString)"
        settings = UserDefaults(suiteName: suite)!
        clock = ManualScheduler()
        root = FileManager.default.temporaryDirectory.appendingPathComponent("range-source-\(UUID().uuidString)")
        model = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: settings,
                         makeScheduler: { [unowned self] in self.clock }, policyClock: clock, ridesRoot: root)
        model.makeTransport = { [unowned self] _, _ in
            let t = RenderSimulatedTransport(scheduler: self.clock, peripheral: self.scooter.peripheralID!)
            self.transport = t
            return t
        }
        scooter = SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:01", advertisedPid: "25382")
        model.store.put(scooter)
        try? model.keys.save(RenderSetup.demoKey, for: scooter.id)
    }

    override func tearDown() {
        settings.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
    }

    /// Three recorded rides of this scooter, each 2 km for 10 battery points: Volt learns 20 km per full battery.
    private func seedRides() throws {
        let library = try RideLibrary(directory: root.appendingPathComponent("rides"), heldDirectory: root.appendingPathComponent("rides-held"))
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        for i in 0..<3 {
            let wall = now - Int64(3 - i) * 86_400_000
            _ = try library.start(scooterId: scooter.id.uuidString, label: "Ride \(i)", wallMs: wall, monoMs: 0)
            for s in 0...600 {
                let ms = Int64(s) * 1000
                try library.sample(wallMs: wall + ms, monoMs: ms, readings: [
                    ("speed_kmh", RideJournal.Reading(number: 12, text: "12", unit: "", sourceCmd: 0x92, updatedMonoMs: ms)),
                    ("odometer_km", RideJournal.Reading(number: 100 + Double(i) * 2 + Double(s) / 300, text: "", unit: "", sourceCmd: 0x92, updatedMonoMs: ms)),
                    ("battery_percent", RideJournal.Reading(number: 80 - Double(s / 60), text: "", unit: "", sourceCmd: 0x90, updatedMonoMs: ms))])
            }
            _ = try library.stop(wallMs: wall + 600_000, monoMs: 600_000)
        }
    }

    /// Connected and reporting: the ride controller opened, the owner check passed, and a status report in: 50% and
    /// the scooter's own 40 km.
    private func connect() throws -> ScooterConnection {
        model.appVisible(true)
        let end = Date().addingTimeInterval(30)
        while model.rides.opening_ && Date() < end { model.rides.drain(); RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        clock.advance(3_000)
        let c = try XCTUnwrap(model.connection)
        XCTAssertEqual(c.phase, .ready)
        transport?.home(batteryPercent: 50, rangeKm: 40)
        clock.advance(500)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        c.refresh()
        return c
    }

    /// The range estimate's replay answered and its refresh run.
    private func settle(_ c: ScooterConnection) {
        for _ in 0..<5 {
            model.rides.rangeQueue.sync {}
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            c.refresh()
        }
    }

    private func scooterRangeKm(_ c: ScooterConnection) -> Double? { c.session?.telemetry.number("remaining_range_km") }
    private func batteryPercent(_ c: ScooterConnection) -> Double? { c.session?.telemetry.number("battery_percent") }

    func testHomesRangeLineFollowsTheChoice() throws {
        try seedRides()
        let c = try connect()
        let own = try XCTUnwrap(scooterRangeKm(c))
        // Scooter's estimate (the default): Home shows the scooter's own reading.
        XCTAssertFalse(model.usesLearnedRange)
        XCTAssertEqual(c.readings.range.raw, own)
        // Volt's estimate: the learned 20 km per full battery at this battery reading, as live as the battery reading.
        model.useLearnedRange(true)
        XCTAssertEqual(settings.string(forKey: "range_source_" + scooter.id.uuidString), "learned", "Android's key and value")
        settle(c)
        let percent = try XCTUnwrap(batteryPercent(c))
        let learned = try XCTUnwrap(c.readings.range.raw)
        XCTAssertNotEqual(learned, own)
        XCTAssertEqual(learned, 20 * percent / 100, accuracy: 0.5, "the learned figure at \(percent)%")
        XCTAssertEqual(c.readings.range.live, c.readings.batteryLive, "dated as the battery reading")
        let line = try XCTUnwrap(c.readings.shown(units: "km", temperature: "c").rangeLeftText)
        XCTAssertTrue(line.contains("\(Int((learned).rounded()))"), line)
        // The raw scooter reading stays as the scooter sent it (Data, charts, the riding screen).
        XCTAssertEqual(scooterRangeKm(c), own)
        // Back to the scooter's: the scooter's own again, and following the drive mode stays on.
        model.useLearnedRange(false)
        XCTAssertEqual(settings.string(forKey: "range_source_" + scooter.id.uuidString), "scooter")
        XCTAssertEqual(c.readings.range.raw, own)
        XCTAssertTrue(model.followsRidingMode)
    }

    func testLearnedFallsBackToTheScootersOwn() throws {
        // No recorded rides: nothing learned yet, so the scooter's own range stays.
        let c = try connect()
        let own = try XCTUnwrap(scooterRangeKm(c))
        model.useLearnedRange(true)
        settle(c)
        XCTAssertEqual(c.readings.range.raw, own, "no learned figure yet: the scooter's")
        var answer: LearnedRangeEstimate.Result?
        model.requestLearnedRange { answer = $0 }
        settle(c)
        XCTAssertEqual(answer?.status, .INSUFFICIENT)
    }

    func testNeverWhileSimulating() throws {
        try seedRides()
        model.useLearnedRange(true) // no connection yet: still stored for the saved scooter
        let sim = model.startSimulation()
        clock.advance(3_000)
        XCTAssertNil(sim.learnedRangeKm, "the simulation has no learned range")
        XCTAssertEqual(sim.readings.range.raw, sim.session?.telemetry.number("remaining_range_km"))
        var answer: LearnedRangeEstimate.Result?
        model.requestLearnedRange { answer = $0 }
        XCTAssertEqual(answer?.status, .UNAVAILABLE)
        XCTAssertEqual(answer?.reason, RangeSourceSheet.reasonSimulation, "Android's sample-data answer in simulation")
        XCTAssertEqual(RangeSourceSheet.status(learned: true, simulating: true, pending: false, status: answer?.status) { "" },
                       L.rangeExitSimulation)
    }

    /// The choice is per scooter: another saved scooter keeps the scooter's estimate.
    func testTheChoiceIsPerScooter() throws {
        model.useLearnedRange(true)
        XCTAssertTrue(model.usesLearnedRange)
        let other = SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:02", advertisedPid: "25382")
        model.store.put(other)
        XCTAssertEqual(RangeSource.learned(profileId: other.id.uuidString, stored: settings.string(forKey: RangeSource.key(other.id.uuidString))), false)
        XCTAssertEqual(PrefsRegistry.App.rangeSource(scooter.id.uuidString)?.name, "range_source_" + scooter.id.uuidString)
    }
}
