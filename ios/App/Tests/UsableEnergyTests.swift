// Usable ride energy on the iPhone (UsableEnergyHub, ScooterService.requestCapacityEstimate): the selected scooter's
// recorded rides replayed off the main thread, the answer kept 10 s, shared by callers asking while it runs, made old by
// a ride deleted or started, and Android's reasons when it can't run. Synthetic rides in the test's own folder, a
// ManualScheduler and a hand-set monotonic clock; no real time decides anything (it only bounds a wait for an answer).

import XCTest
import VoltKit
@testable import Volt

final class UsableEnergyTests: XCTestCase {
    private var suite: String!
    private var settings: UserDefaults!
    private var clock: ManualScheduler!
    private var model: AppModel!
    private var scooter: SavedScooter!
    private var root: URL!
    private var mono: Int64 = 1_000_000
    private let rating = 716.04

    override func setUp() {
        suite = "volt-usable-energy-tests-\(UUID().uuidString)"
        settings = UserDefaults(suiteName: suite)!
        clock = ManualScheduler()
        root = FileManager.default.temporaryDirectory.appendingPathComponent("usable-energy-\(UUID().uuidString)")
        model = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: settings,
                         makeScheduler: { [unowned self] in self.clock }, policyClock: clock, ridesRoot: root)
        model.usableEnergy.monoSource = { [unowned self] in self.mono }
        scooter = SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:01", advertisedPid: "25382")
    }

    override func tearDown() {
        settings.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
    }

    /// Three recorded rides of this scooter in the last few days, each dropping 10 battery points.
    @discardableResult
    private func seedRides() throws -> [String] {
        let library = try RideLibrary(directory: root.appendingPathComponent("rides"), heldDirectory: root.appendingPathComponent("rides-held"))
        let now = RideController.wallMs()
        var ids: [String] = []
        for i in 0..<3 {
            let wall = now - Int64(3 - i) * 86_400_000
            ids.append(try library.start(scooterId: scooter.id.uuidString, label: "Ride \(i)", wallMs: wall, monoMs: 0))
            for s in stride(from: 0, through: 600, by: 5) {
                let ms = Int64(s) * 1000
                try library.sample(wallMs: wall + ms, monoMs: ms, readings: [
                    ("speed_kmh", RideJournal.Reading(number: 12, text: "12", unit: "", sourceCmd: 0x92, updatedMonoMs: ms)),
                    ("odometer_km", RideJournal.Reading(number: 100 + Double(i) * 2 + Double(s) / 300, text: "", unit: "", sourceCmd: 0x92, updatedMonoMs: ms)),
                    ("battery_percent", RideJournal.Reading(number: 80 - Double(s / 60), text: "", unit: "", sourceCmd: 0x90, updatedMonoMs: ms))])
            }
            _ = try library.stop(wallMs: wall + 600_000, monoMs: 600_000)
        }
        return ids
    }

    private func openRides() {
        model.rides.open()
        let end = Date().addingTimeInterval(30)
        while !model.rides.storageReady && Date() < end { model.rides.drain(); RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertTrue(model.rides.storageReady)
    }

    /// Lets what was started run a moment (the rides' queues, then the main thread): for checks that nothing more arrives.
    private func settle() {
        for _ in 0..<5 {
            model.rides.drain()
            model.rides.rangeQueue.sync {}
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
    }

    /// Lets the analyses run until `done` holds: the answer itself, not a guess at how long a slow runner takes (GitHub's
    /// app job answered after settle() had returned). Real time only bounds the wait; the scripted clocks never move.
    private func settle(until done: () -> Bool, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
        let end = Date().addingTimeInterval(60)
        while !done() && Date() < end {
            model.rides.drain()
            model.rides.rangeQueue.sync {}
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        XCTAssertTrue(done(), "no answer within 60 s: " + what, file: file, line: line)
    }

    private func ask() -> () -> BatteryCapacityEstimate.Result? {
        var answer: BatteryCapacityEstimate.Result?
        model.usableEnergy.request(advertisedWh: rating) { answer = $0 }
        return { answer }
    }

    func testTheRidesAreReadOnceAndKeptTenSeconds() throws {
        model.store.put(scooter)
        try seedRides()
        openRides()
        // Two callers while it runs share one analysis.
        model.rides.rangeQueue.suspend()
        let first = ask(), second = ask()
        model.rides.rangeQueue.resume()
        XCTAssertNil(first(), "answered off the main thread, not at once")
        settle(until: { first() != nil && second() != nil }, "both callers")
        let result = try XCTUnwrap(first())
        XCTAssertEqual(second()?.computedWallMs, result.computedWallMs)
        XCTAssertEqual(model.usableEnergy.analyses, 1)
        XCTAssertEqual(result.profileId, scooter.id.uuidString)
        XCTAssertEqual(result.windowDays, BatteryCapacityEstimate.DEFAULT_WINDOW_DAYS)
        XCTAssertEqual(result.advertisedWh, rating)
        XCTAssertNil(result.unavailableReason)
        XCTAssertEqual(result.qualifiedRides + result.proxyRides + result.rejectedRides, 3, "all three rides were read")
        XCTAssertFalse(result.includesActive)
        // Inside 10 s: the kept answer, at once.
        mono += 9_999
        XCTAssertEqual(ask()()?.computedWallMs, result.computedWallMs)
        XCTAssertEqual(model.usableEnergy.analyses, 1)
        // Another window or reference is its own answer.
        var unrated: BatteryCapacityEstimate.Result?
        model.usableEnergy.request(advertisedWh: nil) { unrated = $0 }
        XCTAssertEqual(model.usableEnergy.analyses, 2)
        settle(until: { unrated != nil }, "the unrated request")
        // After 10 s: read again.
        mono += 1
        let again = ask()
        XCTAssertEqual(model.usableEnergy.analyses, 3)
        settle(until: { again() != nil }, "the read after 10 s")
        XCTAssertEqual(model.usableEnergy.analyses, 3)
    }

    /// #1035 round 1: an answer is worded in the language it was asked in (the unreadable rides' reason), so a page
    /// rebuilt in another language inside the 10 s reads again rather than getting the kept answer's words.
    func testAnotherLanguageIsItsOwnAnswer() throws {
        model.store.put(scooter)
        try seedRides()
        openRides()
        let english = ask()
        settle(until: { english() != nil }, "the English answer")
        XCTAssertEqual(model.usableEnergy.analyses, 1)
        mono += 1_000
        model.usableEnergy.languageSource = { "de" }
        let german = ask()
        XCTAssertEqual(model.usableEnergy.analyses, 2, "not the English answer kept 10 s")
        settle(until: { german() != nil }, "the German answer")
        XCTAssertNotNil(ask()())
        XCTAssertEqual(model.usableEnergy.analyses, 2, "kept 10 s in its own language")
        // English keeps its own.
        model.usableEnergy.languageSource = { "en" }
        XCTAssertEqual(ask()()?.computedWallMs, english()?.computedWallMs)
        XCTAssertEqual(model.usableEnergy.analyses, 2)
    }

    func testADeletedRideMakesTheAnswerOld() throws {
        model.store.put(scooter)
        let ids = try seedRides()
        openRides()
        let first = ask()
        settle(until: { first() != nil }, "the first read")
        XCTAssertEqual(model.usableEnergy.analyses, 1)
        XCTAssertTrue(model.rides.deleteRide(ids[0]))
        let after = ask()
        settle(until: { after() != nil }, "the read after the delete")
        XCTAssertEqual(model.usableEnergy.analyses, 2, "the deleted ride's answer isn't kept")
        let result = try XCTUnwrap(after())
        XCTAssertEqual(result.qualifiedRides + result.proxyRides + result.rejectedRides, 2)
    }

    func testARideEndingWhileItRunsAsksAgain() throws {
        model.store.put(scooter)
        let ids = try seedRides()
        openRides()
        model.rides.rangeQueue.suspend()
        let answer = ask()
        XCTAssertTrue(model.rides.deleteRide(ids[1]))
        model.rides.rangeQueue.resume()
        settle(until: { answer() != nil }, "the fresh read")
        XCTAssertEqual(model.usableEnergy.analyses, 2, "the caller who asked before the change gets a fresh read")
        let result = try XCTUnwrap(answer())
        XCTAssertEqual(result.qualifiedRides + result.proxyRides + result.rejectedRides, 2)
    }

    /// #780 r2: an estimate asked for one scooter, which another replaced and the simulation then started on before it
    /// answered, is asked again: its caller gets the simulation's answer, never the first scooter's real rides.
    func testAnAnswerReadBeforeTheSimulationNeverReachesItsCaller() throws {
        model.store.put(scooter)
        try seedRides()
        openRides()
        model.rides.rangeQueue.suspend()
        let answer = ask()
        let other = SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:02", advertisedPid: "25382")
        model.store.put(other)
        model.select(other.id)
        _ = model.startSimulation()
        clock.advance(3_000)
        model.rides.rangeQueue.resume()
        // Waits on the answer itself, bounded (a slow runner answers after a fixed settle).
        let end = Date().addingTimeInterval(60)
        while answer() == nil && Date() < end { settle() }
        XCTAssertEqual(answer()?.unavailableReason, "Sample data")
    }

    func testAndroidsReasonsWhenItCantRun() throws {
        // No scooter saved.
        XCTAssertEqual(ask()()?.unavailableReason, "No scooter set up")
        // The rides not open yet.
        model.store.put(scooter)
        let closed = try XCTUnwrap(ask()())
        XCTAssertEqual(closed.unavailableReason, "Ride storage unavailable")
        // Simulation: sample data, never the saved scooter's rides.
        try seedRides()
        openRides()
        _ = model.startSimulation()
        clock.advance(3_000)
        XCTAssertEqual(ask()()?.unavailableReason, "Sample data")
        XCTAssertEqual(model.usableEnergy.analyses, 0)
    }

    /// The simulation starting drops what was kept (ScooterService.setSimulation's invalidateCapacityEstimate).
    func testTheSimulationStartingDropsTheKeptAnswer() throws {
        model.store.put(scooter)
        try seedRides()
        openRides()
        let first = ask()
        settle(until: { first() != nil }, "the first read")
        XCTAssertEqual(model.usableEnergy.analyses, 1)
        _ = model.startSimulation()
        clock.advance(3_000)
        model.exitSimulation()
        let after = ask()
        settle(until: { after() != nil }, "the read after the simulation")
        XCTAssertEqual(model.usableEnergy.analyses, 2, "read again, inside the 10 s the kept answer would have served")
    }

    // MARK: the capacity card (CapacityCard: refreshCapacity)

    /// One card: processing, then the estimate; asked again only after 10 s, keeping the last estimate meanwhile; the
    /// simulation's sample at once; no scooter says so.
    func testTheCapacityCardAsksAtMostEveryTenSeconds() throws {
        let widget = DashboardConfig.Widget(id: "capacity-test", type: "capacity")
        let card = CapacityCard(panel: false)
        card.refresh(model, widget)
        XCTAssertEqual(card.shown.value, TextCatalog.string("dashboard_no_scooter"), "no scooter set up")
        XCTAssertEqual(model.usableEnergy.analyses, 0)
        model.store.put(scooter)
        try seedRides()
        openRides()
        card.refresh(model, widget)
        XCTAssertEqual(card.shown, .processing, "answered off the main thread, not at once")
        XCTAssertEqual(model.usableEnergy.analyses, 1)
        settle(until: { card.result != nil }, "the card's estimate")
        let r = try XCTUnwrap(card.result)
        XCTAssertEqual(card.shown, CapacityShown.result(r, panel: false))
        XCTAssertNotEqual(card.shown.value, TextCatalog.string("dashboard_processing"))
        // Inside 10 s: nothing asked.
        mono += 9_999
        card.refresh(model, widget)
        XCTAssertEqual(model.usableEnergy.analyses, 1)
        // After 10 s: asked again. Three rides give no value yet, so it says processing while it reads (a genuine last
        // estimate would stay, "Updating recorded rides…" under it).
        XCTAssertNil(r.estimatedUsableWh ?? r.throughputEquivalentWh)
        mono += 1
        card.refresh(model, widget)
        XCTAssertEqual(model.usableEnergy.analyses, 2)
        XCTAssertEqual(card.shown, .processing)
        settle(until: { card.shown != .processing }, "the refreshed estimate")
        XCTAssertEqual(card.shown, CapacityShown.result(r, panel: false))
        // The simulation: its sample, nothing read.
        _ = model.startSimulation()
        clock.advance(3_000)
        card.refresh(model, widget)
        XCTAssertEqual(card.shown, CapacityShown.sample(advertised: CapacityCard.rating(widget, model.homeDescriptor)))
        XCTAssertEqual(model.usableEnergy.analyses, 2)
    }

    /// #826 round 1 follow-up: Set reference or another window asks at once, inside the 10 s, and the answer still coming
    /// for the old question never lands.
    func testANewReferenceOrWindowAsksAtOnceAndDropsTheOldAnswer() throws {
        var widget = DashboardConfig.Widget(id: "capacity-reference", type: "capacity")
        let card = CapacityCard(panel: false)
        model.store.put(scooter)
        try seedRides()
        openRides()
        card.refresh(model, widget)
        XCTAssertEqual(model.usableEnergy.analyses, 1)
        // A reference set while the first answer is still coming: asked again at once.
        widget.advertisedWh = 777
        card.refresh(model, widget)
        XCTAssertEqual(model.usableEnergy.analyses, 2, "a new reference doesn't wait")
        settle(until: { card.result != nil }, "the card's estimate")
        XCTAssertEqual(card.result?.advertisedWh, 777, "the answer for the reference set, not the old one")
        // Another window, inside the 10 s: asked at once too.
        mono += 1_000
        widget.windowMs = 30 * 86_400_000
        card.refresh(model, widget)
        XCTAssertEqual(model.usableEnergy.analyses, 3, "a new window doesn't wait")
        settle(until: { card.result?.windowDays == 30 }, "the 30-day estimate")
        // The same question again inside the 10 s: nothing asked.
        mono += 1_000
        card.refresh(model, widget)
        XCTAssertEqual(model.usableEnergy.analyses, 3)
    }

    /// What the card says for an estimate, the sample and a reference (refreshCapacity and showComparison).
    func testWhatTheCapacityCardSays() throws {
        let sample = CapacityShown.sample(advertised: 716.04)
        XCTAssertEqual(sample.value, "≈ 680 Wh")
        XCTAssertEqual(sample.chip, TextCatalog.string("dashboard_sample"))
        XCTAssertFalse(sample.chipWarning)
        XCTAssertEqual(sample.compare, "95% of 716 Wh")
        XCTAssertEqual(sample.bar, 95)
        XCTAssertFalse(sample.reference, "the sample never offers Set reference")
        XCTAssertEqual(sample.summary, "8 rides · 653–707 Wh")
        let bare = CapacityShown.sample(advertised: nil)
        XCTAssertEqual(bare.value, "≈ 610 Wh")
        XCTAssertNil(bare.compare)
        XCTAssertNil(bare.bar)
        // Not enough rides yet: the bar is progress toward one group's minimum, no comparison or pill.
        let few = BatteryCapacityEstimate.calculate(profileId: scooter.id.uuidString, rides: [], advertisedWh: nil, now: 1_800_000_000_000)
        let none = CapacityShown.result(few, panel: false)
        XCTAssertEqual(none.value, TextCatalog.string("dashboard_not_enough_data"))
        XCTAssertEqual(none.tone, .muted)
        XCTAssertNil(none.bar, "no rides: no progress bar")
        XCTAssertFalse(none.reference)
        XCTAssertEqual(none.summary, few.label)
        // The details before any answer, and the sample's.
        XCTAssertEqual(CapacityShown.details(nil, unavailable: nil, sample: false, windowMs: 90 * 86_400_000, temperature: "c").caveats,
                       [TextCatalog.string("dashboard_checking_rides")])
        let sampleRows = CapacityShown.details(nil, unavailable: nil, sample: true, windowMs: 90 * 86_400_000, temperature: "c").rows
        XCTAssertEqual(sampleRows.map(\.1), ["8", "72", "90 days"])
        let noneRows = CapacityShown.details(few, unavailable: nil, sample: false, windowMs: 90 * 86_400_000, temperature: "c")
        XCTAssertEqual(noneRows.rows.first?.0, TextCatalog.string("dashboard_rides"))
        XCTAssertEqual(noneRows.caveats.last, TextCatalog.string("dashboard_energy_caveat"))
        XCTAssertEqual(TextCatalog.plural("ios_dashboard_charging_check_value", 1, "4.9 Ah", "1"), "4.9 Ah · 1 charge")
        XCTAssertEqual(TextCatalog.plural("ios_dashboard_charging_check_value", 3, "4.9 Ah", "3"), "4.9 Ah · 3 charges")
    }
}
