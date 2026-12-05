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
        // Generous (a busy runner is slow); it returns as soon as the report is in.
        let reported = Date().addingTimeInterval(30)
        repeat {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        } while (scooterRangeKm(c) == nil || batteryPercent(c) == nil) && Date() < reported
        c.refresh()
        return c
    }

    /// Runs the range estimate's replay, the main thread and the readings' refresh until `done` holds (checked after a
    /// refresh): generously, as a busy runner replays slowly, returning as soon as it holds.
    private func settle(_ c: ScooterConnection, until done: () -> Bool) {
        let end = Date().addingTimeInterval(30)
        repeat {
            model.rides.rangeQueue.sync {}
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
            c.refresh()
        } while !done() && Date() < end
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
        settle(c) { c.rangeLearned }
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
        // The replay Home's refresh asked for: a request now joins it (or is answered from what it kept).
        var replayed = false
        model.rides.learnedRange(profile: scooter.id.uuidString) { _, _ in replayed = true }
        settle(c) { replayed }
        XCTAssertTrue(replayed, "the replay answered")
        XCTAssertEqual(c.readings.range.raw, own, "no learned figure yet: the scooter's")
        var answer: LearnedRangeEstimate.Result?
        model.requestLearnedRange { answer = $0 }
        settle(c) { answer != nil }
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
    // MARK: #750 round 1 follow-ups

    /// F01: right after reconnecting, before the scooter reports its battery, the learned range reads the kept battery
    /// level Home shows; once the scooter reports, its own.
    func testTheLearnedRangeReadsTheKeptBatteryAfterAReconnect() {
        let kept = LastKnownReadings(capturedWallMs: 1_700_000_000_000, entries: [
            .init(key: "battery_percent", value: "67 %", number: 67, sourceCmd: 0x90),
            .init(key: "remaining_range_km", value: "40 km", number: 40, sourceCmd: 0x90)]).telemetry()
        let early = LastKnownReadings(capturedWallMs: 1_700_000_060_000, entries: [
            .init(key: "speed_kmh", value: "0 km/h", number: 0, sourceCmd: 0x92)]).telemetry()
        XCTAssertNil(early.number("battery_percent"), "the session has no battery report yet")
        XCTAssertEqual(ScooterConnection.shownBattery(early, kept: kept), 67, "the kept level, as Home shows it")
        let reported = LastKnownReadings(capturedWallMs: 1_700_000_060_000, entries: [
            .init(key: "battery_percent", value: "50 %", number: 50, sourceCmd: 0x90)]).telemetry()
        XCTAssertEqual(ScooterConnection.shownBattery(reported, kept: kept), 50, "the scooter's own once it reports")
        XCTAssertEqual(ScooterConnection.shownBattery(reported, kept: nil), 50)
    }

    /// F02: a request made after the rides changed never joins a replay of the old rides: each answer comes with the
    /// generation its replay read.
    func testARequestNeverJoinsAReplayOfOlderRides() throws {
        try seedRides()
        let rides = model.rides
        rides.rangeQueue.suspend()
        var first: Int?, second: Int?
        rides.learnedRange(profile: scooter.id.uuidString) { _, generation in first = generation }
        rides.rangeGeneration += 1
        rides.learnedRange(profile: scooter.id.uuidString) { _, generation in second = generation }
        rides.rangeQueue.resume()
        let end = Date().addingTimeInterval(20)
        while (first == nil || second == nil) && Date() < end {
            rides.rangeQueue.sync {}
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        XCTAssertEqual(first, rides.rangeGeneration - 1, "the first replay read the old rides")
        XCTAssertEqual(second, rides.rangeGeneration, "the later request got its own replay of the new rides")
    }

    /// Whether an answer came at once (kept) rather than from a replay.
    private func answersAtOnce(fresh: Bool = false) -> Bool {
        var now = false
        var done = false
        model.rides.learnedRange(profile: scooter.id.uuidString, fresh: fresh) { _, _ in done = true }
        now = done
        let end = Date().addingTimeInterval(20)
        while !done && Date() < end {
            model.rides.rangeQueue.sync {}
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        XCTAssertTrue(done)
        return now
    }

    /// F03: a kept estimate is good for the day it was read on; the next day it is read again (Android's daily cache).
    /// F05: Retry (fresh) reads the rides again even with an answer kept.
    func testTheKeptEstimateLastsADayAndRetryReadsAgain() throws {
        try seedRides()
        var wall = Int64(Date().timeIntervalSince1970 * 1000)
        model.rides.wallClock = { wall }
        XCTAssertFalse(answersAtOnce(), "the first read replays the rides")
        XCTAssertTrue(answersAtOnce(), "the same day: kept")
        XCTAssertFalse(answersAtOnce(fresh: true), "Retry: read again")
        wall += 86_400_000
        XCTAssertFalse(answersAtOnce(), "the next day: read again")
        XCTAssertTrue(answersAtOnce())
        XCTAssertNotEqual(RideController.rangeDay(wall), RideController.rangeDay(wall - 86_400_000))
        XCTAssertEqual(RideController.rangeDay(wall), RideController.rangeDay(wall + 1))
    }

    /// #779's note: rides changing while the sheet's read runs. The revision handler's request waits (one read at a time);
    /// the answer then records the revision it read, not the new one, so the sheet sees it moved and reads again instead
    /// of keeping "more rides needed" until it is reopened. A late answer to the older read is dropped.
    func testTheSheetReadsAgainWhenTheRidesChangedDuringARead() {
        var reads = RangeSourceReads()
        let first = reads.begin(revision: 3)
        XCTAssertNotNil(first)
        XCTAssertNil(reads.begin(revision: 4), "a ride saved mid-read: the revision handler waits")
        XCTAssertTrue(reads.finish(first!))
        XCTAssertEqual(reads.answered, 3, "the answer read revision 3")
        XCTAssertNotEqual(reads.answered, 4, "so the sheet sees the rides moved and reads again")
        let second = reads.begin(revision: 4)
        XCTAssertNotNil(second, "the read again starts")
        XCTAssertFalse(reads.finish(first!), "an older read's late answer is dropped")
        XCTAssertTrue(reads.pending)
        XCTAssertTrue(reads.finish(second!))
        XCTAssertEqual(reads.answered, 4)
        XCTAssertFalse(reads.pending)
    }

    /// F07: Home's Range shortcut says Learned or Scooter and opens the Range source sheet.
    func testTheRangeShortcutSaysTheSourceAndOpensTheSheet() throws {
        let c = try connect()
        let id = QuickAccessActions.featurePrefix + "range_algorithm"
        let entry = try XCTUnwrap(HomeQuickActions.entry(id))
        let scooterWords = CleanHomeQuickLogic.item(id, entry, connection: c, recording: false, learnedRange: false).spokenState
        XCTAssertEqual(scooterWords, TextCatalog.string("dashboard_model_tile_range_scooter"))
        let learnedWords = CleanHomeQuickLogic.item(id, entry, connection: c, recording: false, learnedRange: true).spokenState
        XCTAssertEqual(learnedWords, TextCatalog.string("dashboard_model_tile_range_learned"))
        // #786 P3: it opens a sheet, so its circle is the plain one, never the scooter's range_algorithm setting's look;
        // at 65% only with no scooter chosen (QuickAccessGrid).
        for learned in [false, true] {
            let item = CleanHomeQuickLogic.item(id, entry, connection: c, recording: false, learnedRange: learned)
            XCTAssertNil(item.state, "the plain circle")
            XCTAssertFalse(item.dimmed)
        }
        XCTAssertTrue(CleanHomeQuickLogic.item(id, entry, connection: c, recording: false, learnedRange: nil).dimmed, "no scooter chosen")
        var opened: [String] = [], sheet = 0
        CleanHomeQuickLogic.perform(id, connection: c, rides: model.rides, open: { opened.append($0) }, rangeSource: { sheet += 1 })
        XCTAssertEqual(sheet, 1, "the Range source sheet")
        XCTAssertTrue(opened.isEmpty, "not Battery & charging")
    }
}
