// Maintenance on the iPhone against the simulated scooter and the app's own storage: the odometer feeds the scooter
// being shown (once per new reading; the simulation in memory only, never written), Android's reset handling and its
// note, the distance written when the connection ends or the app hides, two scooters kept apart, Forget dropping a
// scooter's reminders, Android's key names, and the open sheet held by the Router (Mark done always asks first).

import SwiftUI
import XCTest
import VoltKit
@testable import Volt

final class MaintenanceTests: XCTestCase {
    private var suite: String!
    private var settings: UserDefaults!

    override func setUp() {
        suite = "volt-maintenance-tests-\(UUID().uuidString)"
        settings = UserDefaults(suiteName: suite)!
    }

    override func tearDown() { settings.removePersistentDomain(forName: suite) }

    private func makeModel(_ clock: ManualScheduler) -> AppModel {
        AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: settings, makeScheduler: { clock })
    }

    @discardableResult
    private func save(_ model: AppModel, _ address: String) -> SavedScooter {
        let s = SavedScooter(peripheralID: UUID(), hardwareAddress: address, advertisedPid: "25382")
        model.store.put(s)
        return s
    }

    /// The simulated scooter's ride counts on the active scooter's simulation scope, in memory: nothing is written, and
    /// the scooter's own document never moves.
    func testSimulationCountsInMemoryOnly() throws {
        let clock = ManualScheduler()
        let model = makeModel(clock)
        let scooter = save(model, "02:00:00:00:00:01")
        model.select(scooter.id)
        let real = scooter.id.uuidString
        model.maintenance.change(real) { $0.on = true }
        let stored = settings.string(forKey: MaintenanceStore.key(real))
        XCTAssertNotNil(stored, "the real scooter's document is under Android's key")
        model.startSimulation()
        let scope = model.maintenanceScope
        XCTAssertEqual(scope, "simulation" + real, "Android's simulation scope")
        model.maintenance.change(scope) { $0.on = true }
        clock.advance(3_000)
        clock.advance(3_000)
        let sim = try XCTUnwrap(model.maintenance.load(scope))
        XCTAssertTrue(sim.distance.everRead, "the simulated odometer was read")
        XCTAssertEqual(sim.distance.bits, MaintenanceDistance.bits32, "the simulation counts as a 32-bit field")
        XCTAssertNil(settings.string(forKey: MaintenanceStore.key(scope)), "a simulation is never written")
        XCTAssertEqual(settings.string(forKey: MaintenanceStore.key(real)), stored, "the scooter's own document didn't move")
        model.exitSimulation()
        XCTAssertNil(settings.string(forKey: MaintenanceStore.key(scope)), "nor when it ends")
    }

    /// A simulation with no saved scooter counts on Android's bare simulation scope, in memory (#715 review).
    func testSimulationWithNoSavedScooterCountsInMemory() throws {
        let clock = ManualScheduler()
        let model = makeModel(clock)
        XCTAssertNil(model.activeScooter)
        XCTAssertEqual(model.maintenanceScope, "", "no scooter and no simulation: no document")
        model.startSimulation()
        let scope = model.maintenanceScope
        XCTAssertEqual(scope, MaintenanceKeeper.simulationScope(nil))
        model.maintenance.change(scope) { $0.on = true }
        clock.advance(3_000)
        clock.advance(3_000)
        XCTAssertTrue(try XCTUnwrap(model.maintenance.load(scope)).distance.everRead, "the simulated ride counts")
        XCTAssertNil(settings.string(forKey: MaintenanceStore.key(scope)), "and is never written")
    }

    /// The odometer feed and Android's reset handling, through the app's store: a reading counts, a backwards jump is a
    /// reset (nothing added, the note until OK), small steps wait in memory until the connection ends or the app hides.
    func testOdometerResetAndWrites() throws {
        let book = MaintenanceBook(storage: UserDefaultsMaintenanceStorage(settings))
        var now: Int64 = 1_800_000_000_000
        book.now = { now }
        book.zone = { TimeZone(identifier: "America/Boise")! }
        let a = "scooter-a", b = "scooter-b"
        book.change(a) { x in
            x.on = true
            _ = MaintenancePolicy.add(&x.reminders, MaintenancePolicy.create(id: "brakes", task: MaintenanceDefaults.brakes, name: "", km: 100,
                                                                             days: 0, months: 0, notify: true, baseWall: now, baseAccKm: .nan, nowWall: now)!)
        }
        XCTAssertTrue(MaintenancePolicy.pending(try XCTUnwrap(book.load(a)?.find("brakes"))), "added before any reading: waiting")
        XCTAssertEqual(book.observe(a, km: 1000, bits: 32)?.kind, .first)
        XCTAssertFalse(MaintenancePolicy.pending(try XCTUnwrap(book.load(a)?.find("brakes"))), "the first reading starts its count")
        now += 60_000
        XCTAssertEqual(book.observe(a, km: 1080, bits: 32)?.kind, .forward)
        var s = try XCTUnwrap(book.load(a))
        XCTAssertEqual(MaintenanceView.status(s, s.find("brakes")!, now, book.zone()).state, .soon, "80 km of 100: Soon")
        // A small step is held in memory (Android's write throttle) and written when the app hides.
        let before = settings.string(forKey: MaintenanceStore.key(a))
        now += 1_000
        _ = book.observe(a, km: 1080.05, bits: 32)
        XCTAssertEqual(settings.string(forKey: MaintenanceStore.key(a)), before, "under 0.1 km: not written yet")
        XCTAssertTrue(book.keeper.unwritten(a))
        book.writeOut()
        XCTAssertFalse(book.keeper.unwritten(a), "written when the app hides")
        XCTAssertNotEqual(settings.string(forKey: MaintenanceStore.key(a)), before)
        // The odometer goes backwards (a new dashboard): nothing added, the reset kept, the note until OK.
        now += 1_000
        XCTAssertEqual(book.observe(a, km: 12, bits: 32)?.kind, .reset)
        s = try XCTUnwrap(book.load(a))
        XCTAssertEqual(s.distance.resetWall, now)
        XCTAssertEqual(s.distance.accumulatedKm, 80.05, accuracy: 1e-9, "the count is kept")
        book.change(a) { $0.extra.put(MaintenancePage.resetSeenKey, .long(now)) }
        XCTAssertEqual(MaintenanceStore.decode(settings.string(forKey: MaintenanceStore.key(a))).extra[MaintenancePage.resetSeenKey], .long(now),
                       "the note's OK is Android's reset_seen")
        now += 1_000
        XCTAssertEqual(book.observe(a, km: 40, bits: 32)?.kind, .forward)
        s = try XCTUnwrap(book.load(a))
        XCTAssertEqual(MaintenanceView.status(s, s.find("brakes")!, now, book.zone()).state, .due, "counting goes on from the new reading")
        // A second scooter's reading writes out the first's and never touches it.
        let aBefore = settings.string(forKey: MaintenanceStore.key(a))
        book.change(b) { $0.on = true }
        XCTAssertEqual(book.observe(b, km: 500, bits: 16)?.kind, .first)
        XCTAssertEqual(book.fed, b)
        XCTAssertEqual(settings.string(forKey: MaintenanceStore.key(a)), aBefore, "the other scooter's document is untouched")
        XCTAssertEqual(book.load(b)?.distance.accumulatedKm, 0)
        // Reminders off: readings don't count.
        book.change(b) { $0.on = false }
        XCTAssertNil(book.observe(b, km: 600, bits: 16))
        book.flush()
        XCTAssertEqual(book.fed, "")
    }

    func testForgetDropsTheScootersReminders() {
        let model = makeModel(ManualScheduler())
        let scooter = save(model, "02:00:00:00:00:01")
        let id = scooter.id.uuidString
        model.maintenance.change(id) { $0.on = true }
        settings.set("{}", forKey: MaintenanceStore.seenKey(id))
        XCTAssertTrue(model.forgetAfterBackup(scooter.id))
        XCTAssertNil(settings.string(forKey: MaintenanceStore.key(id)))
        XCTAssertNil(settings.string(forKey: MaintenanceStore.seenKey(id)))
    }

    /// Android's Service row value and Home's summary line.
    func testServiceSummaries() {
        let book = MaintenanceBook(storage: MemoryMaintenanceStorage())
        XCTAssertEqual(book.summary("x").map { MaintenanceView.rowValue($0) }, TextCatalog.string("common_off"), "off: Off")
        book.change("x") { $0.on = true }
        let clear = book.summary("x")!
        XCTAssertEqual(ServiceHomeTileSummary.line(clear), TextCatalog.string("hub_summary_service_clear"))
        XCTAssertFalse(clear.dot)
        XCTAssertNil(book.summary(""), "no active scooter: nothing")
    }

    /// Mark done and Delete always open their confirmation first; the open sheet is the Router's, so a rebuilt page
    /// stack (text size, language) keeps it.
    func testSheetsAreTheRoutersAndConfirm() {
        let router = Router()
        router.path = [.service, .maintenance]
        router.maintenanceSheet = .markDone("brakes")
        router.path = [.service, .maintenance]
        XCTAssertEqual(router.maintenanceSheet, .markDone("brakes"))
        XCTAssertNotEqual(MaintenanceSheet.markDone("a").id, MaintenanceSheet.detail("a").id)
        XCTAssertNotEqual(MaintenanceSheet.delete("a").id, MaintenanceSheet.detail("a").id)
    }

    /// Android's number parsing in the sheets: the app language's decimal mark, never a negative.
    func testNumbersTypedInTheSheets() {
        XCTAssertEqual(MaintenanceBackdate.parse("12.5"), 12.5)
        XCTAssertEqual(MaintenanceBackdate.parse(" 300 "), 300)
        XCTAssertTrue(MaintenanceBackdate.parse("-4").isNaN)
        XCTAssertTrue(MaintenanceBackdate.parse("abc").isNaN)
        XCTAssertTrue(MaintenanceBackdate.parse("").isNaN)
        XCTAssertEqual(ReminderForm.grouped(1000), "1,000")
    }

    /// #967: a distance field is filled in the locale Save parses it in, so a comma region reads the prefill back as
    /// itself (Android: "310.7" read back as 3107).
    func testAPrefilledDistanceReadsBackInACommaRegion() {
        for id in ["de_DE", "en_DE", "fr_FR", "en_US"] {
            let locale = Locale(identifier: id)
            let text = MaintenanceBackdate.editNumber(310.66, locale: locale)
            XCTAssertEqual(MaintenanceBackdate.parse(text, locale: locale), 310.7, "\(id): \(text)")
            XCTAssertEqual(MaintenanceBackdate.parse(MaintenanceBackdate.editNumber(500, locale: locale), locale: locale), 500, id)
        }
        let de = Locale(identifier: "de_DE")
        XCTAssertEqual(MaintenanceBackdate.editNumber(310.66, locale: de), "310,7")
        XCTAssertNotEqual(MaintenanceBackdate.parse("310.7", locale: de), 310.7, "the old Locale.US prefill didn't read back in German")
    }

    /// #981: "Applying <control>…" names the control as a sentence holds it (lower-cased in English; other languages keep
    /// the label's own case: Feature.inSentence, VoltKit's ControlNameInSentenceTests).
    func testApplyingNamesTheControlAsASentenceHoldsIt() {
        XCTAssertEqual(ScooterConnection.applying("cruise_control"), "Applying cruise control…")
        XCTAssertEqual(ScooterConnection.applying("cruise_control"),
                       TextCatalog.string("ble_applying", ScooterCommands.feature("cruise_control")!.inSentence))
    }
}
