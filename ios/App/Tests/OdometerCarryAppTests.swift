// The odometer carry-over on the iPhone (AppModel+OdometerCarry), against a simulated scooter answering a saved one on a
// ManualScheduler: a record that last read more than the scooter now reads carries the difference over after two
// readings from separate frames; Home's odometer shows the total, everything else the raw reading; seen and Remove;
// the simulation never touches it. Synthetic numbers only; no real time.

import XCTest
import VoltKit
@testable import Volt

final class OdometerCarryAppTests: XCTestCase {
    private var suite: String!
    private var settings: UserDefaults!
    private var clock: ManualScheduler!
    private var model: AppModel!
    private var scooter: SavedScooter!
    private var transport: RenderSimulatedTransport?

    override func setUp() {
        suite = "volt-odometer-carry-tests-\(UUID().uuidString)"
        settings = UserDefaults(suiteName: suite)!
        clock = ManualScheduler()
        model = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: settings,
                         makeScheduler: { [unowned self] in self.clock }, policyClock: clock)
        model.makeTransport = { [unowned self] _, _ in
            let t = RenderSimulatedTransport(scheduler: self.clock, peripheral: self.scooter.peripheralID!)
            self.transport = t
            return t
        }
        scooter = SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:01", advertisedPid: "25382")
        model.store.put(scooter)
        try? model.keys.save(RenderSetup.demoKey, for: scooter.id)
    }

    override func tearDown() { settings.removePersistentDomain(forName: suite) }

    func testAResetIsCarriedOverAndHomeShowsTheTotal() throws {
        let profile = scooter.id.uuidString
        model.odometerCarry.observe(profile, 90_000, bits: MaintenanceDistance.bits32, frame: 1, wall: 1_000)
        XCTAssertNotNil(settings.string(forKey: OdometerCarry.key(profile)), "the record is in Volt's settings")
        model.appVisible(true)
        let end = Date().addingTimeInterval(30)
        while model.rides.opening_ && Date() < end { model.rides.drain(); RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        clock.advance(3_000)
        let c = try XCTUnwrap(model.connection)
        XCTAssertEqual(c.phase, .ready)
        // Two ride reports from separate frames, both well below the record's 90,000 km.
        transport?.ride(speedTenths: 0, odometerTenths: 12_340)
        clock.advance(1_000)
        transport?.ride(speedTenths: 0, odometerTenths: 12_341)
        clock.advance(1_000)
        let record = try XCTUnwrap(model.odometerRecord)
        XCTAssertEqual(record.carries.count, 1, "two low readings from separate frames carry the drop over")
        XCTAssertTrue(record.unacknowledged)
        let raw = try XCTUnwrap(c.session?.telemetry.number("odometer_km"))
        XCTAssertLessThan(raw, 90_000)
        XCTAssertEqual(c.readings.odometer.raw ?? 0, record.displayKm(raw), accuracy: 0.001, "Home shows the total")
        XCTAssertEqual(c.session?.telemetry.number("odometer_km"), raw, "the raw reading stays as the scooter sent it")
        model.acknowledgeOdometerCarry()
        XCTAssertFalse(try XCTUnwrap(model.odometerRecord).unacknowledged, "opening the explanation counts as seen")
        XCTAssertTrue(model.undoOdometerCarry())
        XCTAssertEqual(try XCTUnwrap(model.odometerRecord).carries.count, 0, "Remove: the latest carry-over goes")
        XCTAssertEqual(c.readings.odometer.raw ?? 0, raw, accuracy: 0.001)
    }

    func testTheSimulationNeverTouchesIt() {
        let c = model.startSimulation()
        clock.advance(10_000)
        XCTAssertNil(model.odometerRecord)
        XCTAssertNil(c.odometerShown)
        XCTAssertTrue(settings.dictionaryRepresentation().keys.filter { $0.hasPrefix("odometer_record") }.isEmpty)
    }

    func testForgetKeepsTheRecordBySerial() {
        let profile = scooter.id.uuidString
        var withSerial = scooter!
        withSerial.serial = "N2538000US0000001"
        model.store.put(withSerial)
        try? model.keys.remove(for: scooter.id) // no owner key to keep: Forget goes ahead (AppBackup.mayForget)
        model.odometerCarry.observe(profile, 1_234, bits: MaintenanceDistance.bits32, frame: 1, wall: 1_000)
        _ = model.forget(scooter.id)
        XCTAssertNil(settings.string(forKey: OdometerCarry.key(profile)))
        XCTAssertNotNil(settings.string(forKey: OdometerCarry.keptKey("N2538000US0000001")))
    }

    // FOLLOWUPS #740 r1 F01 and F05: Home's first frame after a launch draws the kept odometer with its carry-over, and a
    // kept reading is judged by its own capture time.
    private func recordWithCarry(base: Int64) -> String {
        let profile = scooter.id.uuidString
        model.odometerCarry.observe(profile, 90_000, bits: MaintenanceDistance.bits32, frame: 1, wall: base)
        model.odometerCarry.observe(profile, 100, bits: MaintenanceDistance.bits32, frame: 2, wall: base + 1_000)
        model.odometerCarry.observe(profile, 100.1, bits: MaintenanceDistance.bits32, frame: 3, wall: base + 2_000)
        return profile
    }

    private func keep(odometer: Double, at wall: Int64) {
        LastKnownStore(defaults: settings).save(LastKnownReadings(capturedWallMs: wall, entries: [
            .init(key: "odometer_km", value: JavaFormat.fixed(odometer, 1) + " km", number: odometer, sourceCmd: 0x72)]), for: scooter.id)
    }

    func testTheKeptOdometerIsDrawnWithItsCarryFromTheFirstFrame() throws {
        let base: Int64 = 1_760_000_000_000
        let profile = recordWithCarry(base: base)
        let record = model.odometerCarry.load(profile)
        XCTAssertEqual(record.carries.count, 1)
        keep(odometer: 120, at: base + 60_000)
        model.showIdle(scooter.id)
        let c = try XCTUnwrap(model.connection)
        XCTAssertEqual(c.shownOdometerWallMs, base + 60_000, "a kept reading is dated by its own capture")
        XCTAssertEqual(c.readings.odometer.raw ?? 0, record.displayKm(120), accuracy: 0.001,
                       "the first readings Home draws already hold the carry-over")
    }

    func testAKeptReadingFromBeforeTheResetIsNeverGivenTheCarry() throws {
        let base: Int64 = 1_760_000_000_000
        let profile = recordWithCarry(base: base)
        let record = model.odometerCarry.load(profile)
        keep(odometer: 89_000, at: base - 60_000)
        model.showIdle(scooter.id)
        let c = try XCTUnwrap(model.connection)
        XCTAssertEqual(c.shownOdometerWallMs, base - 60_000)
        XCTAssertEqual(c.readings.odometer.raw ?? 0, record.displayKm(record.lastRawKm), accuracy: 0.001,
                       "older than the record's last reading: the record's own number, no carry added to 89,000")
        c.refresh()
        XCTAssertEqual(c.shownOdometerWallMs, base - 60_000, "a refresh doesn't re-date the kept reading")
    }
}
