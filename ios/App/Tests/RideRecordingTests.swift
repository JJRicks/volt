// Recording a ride in the app (ScooterService's ride paths through RideController) against a simulated scooter on a
// ManualScheduler: a whole ride with a Bluetooth gap, the short-ride rule and Undo, the automatic end, a charge
// ending the ride, recovery at launch, the recording reason, every refusal, the switches' names and defaults, and the
// Ride page's loading (placeholder, progress line, warm open, a failed load). Synthetic data only.

import XCTest
import VoltKit
@testable import Volt

/// ProtocolTest's identity (tests/ProtocolTest.java); no other key material appears in these tests.
private let testKey = "860012345678"

private final class RideScooterTransport: ConnectionTransport {
    weak var events: TransportEvents?
    let scheduler: ManualScheduler
    var candidate: ScooterCandidate?
    var advertisedPid: String? = "25382"
    var bluetoothOff = false
    var charging = false
    private(set) var scooter: SimulatedScooter?

    init(scheduler: ManualScheduler, candidate: ScooterCandidate?) {
        self.scheduler = scheduler
        self.candidate = candidate
    }

    var link: ScooterLink { scooter! }
    var isSimulated: Bool { false }

    func open() {
        if bluetoothOff { events?.transportUnavailable(.off); return }
        scooter = SimulatedScooter(owner: testKey, style: .aes, serial: "N2538000US0000001", scheduler: scheduler)
        applyCharging()
        events?.transportConnecting()
        scheduler.after(100) { [weak self] in self?.events?.transportReady() }
    }

    func attach(_ session: Session) { scooter?.session = session }
    func shutdown() { scooter?.close() }

    /// The battery read's charging state byte (data 12, after the status byte).
    func applyCharging() {
        guard let scooter, var battery = scooter.replies[.battery], battery.count > 13 else { return }
        battery[13] = charging ? 1 : 0
        scooter.replies[.battery] = battery
    }

    /// A 0x92 ride report: speed (0.1 km/h) and odometer (0.1 km).
    func ride(speedTenths: Int, odometerTenths: Int) {
        var d = [UInt8](repeating: 0, count: 19)
        d[1] = 67
        d[2] = speedTenths > 0 ? 1 : 0
        d[3] = UInt8(speedTenths & 255); d[4] = UInt8((speedTenths >> 8) & 255)
        d[13] = UInt8(odometerTenths & 255); d[14] = UInt8((odometerTenths >> 8) & 255)
        for i in 0..<4 { d[15 + i] = UInt8((UInt32(odometerTenths) >> (8 * UInt32(i))) & 255) }
        scooter?.push(0x92, d)
    }

    /// The link drops with the phone's Bluetooth off.
    func dropWithBluetoothOff() {
        bluetoothOff = true
        events?.transportLost()
    }
}

final class RideRecordingTests: XCTestCase {
    private var suite: String!
    private var settings: UserDefaults!
    private var clock: ManualScheduler!
    private var transport: RideScooterTransport!
    private var model: AppModel!
    private var scooter: SavedScooter!
    private var storage: InMemoryScooterListStorage!
    private var secrets: InMemorySecretBackend!
    private var root: URL!
    private var odometer = 12_000

    override func setUp() {
        suite = "volt-ride-tests-\(UUID().uuidString)"
        settings = UserDefaults(suiteName: suite)!
        clock = ManualScheduler()
        storage = InMemoryScooterListStorage()
        secrets = InMemorySecretBackend()
        root = FileManager.default.temporaryDirectory.appendingPathComponent("volt-ride-tests-\(UUID().uuidString)", isDirectory: true)
        model = makeModel()
        scooter = SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:01", advertisedPid: "25382")
        model.store.put(scooter)
        try? model.keys.save(testKey, for: scooter.id)
    }

    override func tearDown() {
        settings.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
    }

    private func makeModel() -> AppModel {
        let m = AppModel(storage: storage, secrets: secrets, settings: settings,
                         makeScheduler: { [unowned self] in self.clock }, policyClock: clock, ridesRoot: root)
        m.rides.timerTicks = false
        m.rides.autoStartPolicy = AutoStartPolicy()
        m.makeTransport = { [unowned self] _, _ in
            let t = RideScooterTransport(scheduler: self.clock, candidate: ScooterCandidate(peripheralID: self.scooter.peripheralID!))
            self.transport = t
            return t
        }
        return m
    }

    /// Lets the rides queue finish and the main thread take its hand-backs.
    /// Runs the rides queue dry, then the main queue up to everything the queue posted to it (a step's outcome, an
    /// automatic stop), however slowly the runner gets there. It once ran the main thread for a fixed 10 ms instead:
    /// eleven minutes of ticks post 660 card updates and the stop comes last, so a slow runner returned before the stop
    /// and `recording` was still true (testNoMotionForTenMinutesEndsTheRide on GitHub, Dec 2).
    private func settle(_ until: () -> Bool = { true }, timeout: TimeInterval = 30) {
        let end = Date().addingTimeInterval(timeout)
        repeat {
            model.rides.drain()
            runMainQueue(until: end)
        } while !until() && Date() < end
        model.rides.drain()
        runMainQueue(until: end)
    }

    /// Runs the main thread until a block posted to the main queue now has run: every block posted before it has run
    /// too (the main queue is first in, first out). The deadline is only a ceiling against a hang.
    private func runMainQueue(until end: Date) {
        var reached = false
        DispatchQueue.main.async { reached = true }
        while !reached && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    }

    /// Runs the main thread until `until` holds, without waiting on the rides queue (which a test may hold at a read).
    /// Real time is only a generous upper bound here: every timing rule is asserted on the injected clock.
    private func spin(_ until: () -> Bool, timeout: TimeInterval = 30) {
        let end = Date().addingTimeInterval(timeout)
        while !until() && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    }

    private func openAndConnect() throws {
        model.appVisible(true)
        clock.advance(3_000)
        settle { self.model.rides.storageReady && self.model.rides.history == .loaded }
        XCTAssertEqual(model.connection?.phase, .ready)
        XCTAssertTrue(model.rides.storageReady)
    }

    /// One second of riding: the scooter pushes its speed and odometer, then the tick records.
    private func ride(seconds: Int, speedTenths: Int = 180, metresPerSecond: Int = 5) {
        for i in 0..<seconds {
            if speedTenths > 0 && i % 20 == 0 { odometer += 1 }
            transport.ride(speedTenths: speedTenths, odometerTenths: odometer)
            clock.advance(1_000)
            model.rides.tick()
        }
        settle()
    }

    private func savedRides() throws -> [RideStore.Summary] {
        try RideLibrary(directory: root.appendingPathComponent("rides"), heldDirectory: root.appendingPathComponent("rides-held")).list()
    }

    // MARK: a whole ride

    func testAWholeRideWithAGapLeavesAJournalTheLibraryLists() throws {
        // The journal is also the replay kit's fixture (tests/fixtures/ios-app-ride): a fixed zone in its START row.
        model.rides.timeZone = { TimeZone(identifier: "UTC")! }
        model.rides.wallClock = { [unowned self] in 1_791_806_400_000 + self.clock.nowMs }
        try openAndConnect()
        XCTAssertFalse(model.workReasons.recording)
        XCTAssertEqual(model.rides.start(), .started)
        XCTAssertTrue(model.rides.recording)
        XCTAssertTrue(model.workReasons.recording, "WorkReasons' recording reason while a ride records")
        ride(seconds: 25)
        // A Bluetooth gap: the phone's Bluetooth goes off, the tick writes one GAP and heartbeats.
        transport.dropWithBluetoothOff()
        for _ in 0..<5 { clock.advance(1_000); model.rides.tick() }
        settle()
        XCTAssertEqual(model.rides.active?.gapCount, 1)
        transport.bluetoothOff = false
        model.connection?.retryWaiting()
        clock.advance(3_000)
        settle()
        XCTAssertEqual(model.connection?.phase, .ready)
        ride(seconds: 10)
        XCTAssertEqual(model.rides.stop(), .stopped)
        XCTAssertEqual(model.rides.stop(), .notRecording, "Stop twice: one STOP, one outcome")
        settle { self.model.rides.history == .loaded && !self.model.rides.rides.isEmpty }
        XCTAssertFalse(model.rides.recording)
        XCTAssertFalse(model.workReasons.recording)
        let saved = try savedRides()
        XCTAssertEqual(saved.count, 1)
        let s = try XCTUnwrap(saved.first)
        XCTAssertFalse(s.active)
        XCTAssertEqual(s.scooterId, scooter.id.uuidString)
        XCTAssertEqual(s.gapCount, 1)
        XCTAssertGreaterThan(s.sampleCount, 30)
        XCTAssertEqual(s.stopReason, "", "the rider's stop")
        XCTAssertNotNil(s.distanceKm)
        XCTAssertFalse(s.label.isEmpty, "named as Android names a new ride")
        XCTAssertEqual(model.rides.rides.map(\.id), [s.id], "the Ride page's list")
        // Leave a copy for the replay kit's digests (tools/ios/replay-compare.sh rides), as the PR describes.
        let journal = root.appendingPathComponent("rides/\(s.id).csv")
        let keep = FileManager.default.temporaryDirectory.appendingPathComponent("volt-ride-screens-journal", isDirectory: true)
        try? FileManager.default.createDirectory(at: keep, withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: keep)
        try FileManager.default.createDirectory(at: keep, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: journal, to: keep.appendingPathComponent("\(s.id).csv"))
        // The journal's rows are Android's: START, samples, one GAP, heartbeats, STOP.
        let text = try String(contentsOf: journal, encoding: .utf8)
        XCTAssertEqual(text.components(separatedBy: "\n").filter { $0.contains(",GAP,") }.count, 1)
        XCTAssertTrue(text.contains("Bluetooth disconnected"))
        XCTAssertTrue(text.contains("time_zone=GMT"))
        // The saved summary goes in rides-index, kept out of device backups.
        let index = root.appendingPathComponent("rides-index")
        XCTAssertEqual(try index.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
    }

    // MARK: short ride and Undo

    func testAShortRideIsHeldAndUndoBringsItBack() throws {
        try openAndConnect()
        XCTAssertEqual(model.rides.start(), .started)
        ride(seconds: 5, speedTenths: 0)
        XCTAssertEqual(model.rides.stop(), .stopped)
        settle()
        let offer = try XCTUnwrap(model.rides.undoOffer, "too short to keep: held, with Undo")
        XCTAssertEqual(L.rideNotSavedShort, "Ride not saved, too short")
        XCTAssertEqual(L.undo, "Undo")
        XCTAssertTrue(try savedRides().isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("rides-held").path))
        model.rides.undo(offer.rideId)
        settle { !self.model.rides.rides.isEmpty }
        XCTAssertNil(model.rides.undoOffer)
        XCTAssertEqual(try savedRides().map(\.id), [offer.rideId])
        XCTAssertEqual(model.rides.rides.map(\.id), [offer.rideId])
    }

    // MARK: automatic ends

    func testNoMotionForTenMinutesEndsTheRide() throws {
        try openAndConnect()
        XCTAssertEqual(model.rides.start(), .started)
        ride(seconds: 60)
        ride(seconds: 11 * 60, speedTenths: 0)
        XCTAssertFalse(model.rides.recording, "RideAutoStopPolicy's rule 3")
        let s = try XCTUnwrap(try savedRides().first)
        XCTAssertEqual(s.stopReason, RideStore.stopAutoNoMotion)
    }

    func testTheSwitchOffKeepsTheRideRecording() throws {
        settings.set(false, forKey: "ride_auto_stop")
        try openAndConnect()
        XCTAssertEqual(model.rides.start(), .started)
        ride(seconds: 60)
        ride(seconds: 11 * 60, speedTenths: 0)
        XCTAssertTrue(model.rides.recording, "End rides automatically off")
        XCTAssertEqual(model.rides.stop(), .stopped)
    }

    func testChargingEndsTheRide() throws {
        try openAndConnect()
        XCTAssertEqual(model.rides.start(), .started)
        ride(seconds: 60)
        transport.charging = true
        transport.applyCharging()
        for _ in 0..<120 where model.rides.recording {
            transport.ride(speedTenths: 0, odometerTenths: odometer)
            clock.advance(1_000)
            model.rides.tick()
            model.rides.linkChanged()
            settle()
        }
        XCTAssertFalse(model.rides.recording, "RideChargeRule: a charge ends the ride")
        XCTAssertEqual(try XCTUnwrap(try savedRides().first).stopReason, RideStore.stopCharging)
    }

    // MARK: recovery

    func testAnUnfinishedRideIsRecoveredAtLaunch() throws {
        try openAndConnect()
        XCTAssertEqual(model.rides.start(), .started)
        ride(seconds: 30)
        let id = try XCTUnwrap(model.rides.active?.id)
        // Volt is ended mid-ride (no STOP written); the next launch opens the same folder.
        let relaunched = makeModel()
        relaunched.rides.open()
        let end = Date().addingTimeInterval(30)
        while !relaunched.rides.storageReady && Date() < end { relaunched.rides.drain(); RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertEqual(relaunched.rides.active?.id, id, "the unfinished ride records again, as Android's RideStore recovers it")
        XCTAssertEqual(relaunched.rides.active?.recovered, true)
        XCTAssertTrue(relaunched.workReasons.recording)
        let text = try String(contentsOf: root.appendingPathComponent("rides/\(id).csv"), encoding: .utf8)
        XCTAssertTrue(text.contains("Recorder process restarted"))
    }

    // MARK: refusals

    func testEachRefusalSaysWhyInAndroidsWords() throws {
        XCTAssertEqual(model.rides.start(), .noStorage)
        XCTAssertEqual(model.rides.message?.text, "Ride storage is unavailable.")
        model.rides.open()
        settle { self.model.rides.storageReady }
        XCTAssertEqual(model.rides.start(), .notConnected)
        XCTAssertEqual(model.rides.message?.text, "Connect first")
        model.startSimulation()
        XCTAssertEqual(model.rides.start(), .simulating)
        XCTAssertEqual(model.rides.message?.text, "Exit simulation first")
        XCTAssertFalse(model.rides.recording, "a simulated ride is never written")
        model.exitSimulation()
        clock.advance(3_000)
        settle()
        XCTAssertEqual(model.rides.start(), .started)
        XCTAssertEqual(model.rides.start(), .alreadyRecording, "one recording at a time")
        XCTAssertEqual(model.rides.stop(), .stopped)
        XCTAssertEqual(model.rides.stop(), .notRecording)
    }

    func testChangingScooterWhileRecordingIsRefused() throws {
        try openAndConnect()
        XCTAssertEqual(model.rides.start(), .started)
        let other = SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:02", advertisedPid: "25382")
        model.store.put(other)
        XCTAssertNil(model.connect(other.id))
        XCTAssertEqual(model.rides.message?.text, "Stop the current recording first")
        XCTAssertFalse(model.forget(scooter.id, ownerConfirmedSaved: true))
        XCTAssertFalse(model.startSimulation().isSimulated)
        XCTAssertEqual(model.activeScooter?.id, scooter.id)
        XCTAssertEqual(model.rides.stop(), .stopped)
    }

    // MARK: the switches

    func testTheSwitchesUseAndroidsNamesAndDefaults() {
        XCTAssertEqual(PrefsRegistry.App.rideAutoStop.name, "ride_auto_stop")
        XCTAssertEqual(PrefsRegistry.App.rideAutoStop.defaultValue, true)
        XCTAssertEqual(PrefsRegistry.App.autoRecordRides.name, "auto_record_rides")
        XCTAssertEqual(PrefsRegistry.App.autoRecordRides.defaultValue, false)
        XCTAssertEqual(PrefsRegistry.App.autoRecordBackground.name, "auto_record_background")
        XCTAssertEqual(L.rideAutoStop, "End rides automatically")
        XCTAssertEqual(L.rideAutoRecord, "Record rides automatically")
    }

    func testRecordRidesAutomaticallyStartsARideWhenTheScooterMoves() throws {
        settings.set(true, forKey: "auto_record_rides")
        try openAndConnect()
        for _ in 0..<20 where !model.rides.recording {
            transport.ride(speedTenths: 150, odometerTenths: odometer)
            clock.advance(1_000)
            model.rides.linkChanged()
            settle()
        }
        XCTAssertTrue(model.rides.recording, "AutoStartPolicy: the connected scooter moves")
        XCTAssertEqual(model.rides.stop(), .stopped)
    }

    // MARK: the Ride page's loading

    /// A library of `count` finished synthetic rides in this test's folder.
    private func seedRides(_ count: Int) throws {
        let library = try RideLibrary(directory: root.appendingPathComponent("rides"), heldDirectory: root.appendingPathComponent("rides-held"))
        for i in 0..<count {
            let wall: Int64 = 1_791_806_400_000 + Int64(i) * 86_400_000
            _ = try library.start(scooterId: "UT5", label: "Ride \(i)", wallMs: wall, monoMs: 0)
            for s in 0..<60 {
                let ms = Int64(s) * 1000
                try library.sample(wallMs: wall + ms, monoMs: ms, readings: [
                    ("speed_kmh", RideJournal.Reading(number: 18, text: "18", unit: "", sourceCmd: 0x92, updatedMonoMs: ms)),
                    ("odometer_km", RideJournal.Reading(number: 100 + Double(s) * 0.01, text: "", unit: "", sourceCmd: 0x92, updatedMonoMs: ms))])
            }
            _ = try library.stop(wallMs: wall + 60_000, monoMs: 60_000)
        }
    }

    func testASlowLoadShowsThePlaceholderThenTheRows() throws {
        try seedRides(6)
        // Each read waits for the test, so the steps don't depend on the machine's speed.
        let gate = DispatchSemaphore(value: 0)
        model.rides.beforeEachRead = { gate.wait() }
        model.rides.open()
        // The page draws at once: the library opens and reads off the main thread.
        XCTAssertEqual(model.rides.history, .loading)
        spin { self.model.rides.loadProgress.total == 6 }
        XCTAssertEqual(model.rides.history, .loading)
        var seen: [Int] = [model.rides.loadProgress.read]
        for n in 1...6 {
            gate.signal()
            spin { self.model.rides.loadProgress.read >= n }
            seen.append(model.rides.loadProgress.read)
        }
        spin { self.model.rides.history != .loading }
        XCTAssertEqual(model.rides.history, .loaded)
        XCTAssertEqual(model.rides.rides.count, 6)
        XCTAssertEqual(seen, [0, 1, 2, 3, 4, 5, 6], "the count rises one ride at a time and never goes back")
        XCTAssertEqual(model.rides.loadStartedMs, -1, "the line goes with the placeholder")
        // A warm open (and a reload) keeps the rows: no placeholder.
        model.rides.beforeEachRead = nil
        model.rides.loadRecent()
        XCTAssertEqual(model.rides.history, .loaded)
        settle()
        XCTAssertEqual(model.rides.history, .loaded)
    }

    func testTheProgressLineWaitsOneAndAHalfSeconds() {
        let progress = RideController.LoadProgress(read: 42, total: 135)
        XCTAssertNil(RideLoadingLine.text(progress: progress, startedMs: 10_000, nowMs: 10_000))
        XCTAssertNil(RideLoadingLine.text(progress: progress, startedMs: 10_000, nowMs: 11_499), "a quick load never shows it")
        XCTAssertEqual(RideLoadingLine.text(progress: progress, startedMs: 10_000, nowMs: 11_500), "Reading rides… 42 of 135")
        XCTAssertNil(RideLoadingLine.text(progress: progress, startedMs: -1, nowMs: 20_000), "no load, no line")
        XCTAssertEqual(L.ridesLoadingProgress(1234, 5678), "Reading rides… 1234 of 5678", "whole numbers as Fmt.integer")
        XCTAssertEqual(L.ridesLoading, "Loading rides…")
    }

    /// The 1.5 s rule on the injected clock: the reads wait for the test, and only the ManualScheduler moves time.
    func testASlowLoadShowsTheLineAfterOneAndAHalfSeconds() throws {
        try seedRides(4)
        let gate = DispatchSemaphore(value: 0)
        model.rides.beforeEachRead = { gate.wait() }
        model.rides.open()
        spin { self.model.rides.loadProgress.total == 4 }
        XCTAssertEqual(model.rides.history, .loading)
        let started = model.rides.loadStartedMs
        XCTAssertGreaterThanOrEqual(started, 0)
        let line = { RideLoadingLine.text(progress: self.model.rides.loadProgress, startedMs: self.model.rides.loadStartedMs,
                                          nowMs: self.clock.nowMs) }
        XCTAssertNil(line())
        gate.signal()
        spin { self.model.rides.loadProgress.read >= 1 }
        clock.advance(1_499)
        XCTAssertNil(line(), "not before 1.5 s")
        clock.advance(1)
        XCTAssertEqual(line(), "Reading rides… 1 of 4")
        for _ in 0..<3 { gate.signal() }
        spin { self.model.rides.history == .loaded }
        XCTAssertNil(line(), "it goes with the placeholder rows")
    }

    func testAFailedLoadSaysWhatAndroidSays() throws {
        try openAndConnect()
        // The ride folder can't be listed any more (removed and replaced by a file).
        let rides = root.appendingPathComponent("rides")
        try FileManager.default.removeItem(at: rides)
        try Data([0]).write(to: rides)
        model.rides.loadRecent()
        settle { self.model.rides.history == .unreadable }
        XCTAssertEqual(model.rides.history, .unreadable)
        XCTAssertEqual(L.ridesUnreadable, "Could not read saved rides")
        XCTAssertNil(RideLoadingLine.text(progress: model.rides.loadProgress, startedMs: model.rides.loadStartedMs, nowMs: clock.nowMs + 10_000))
    }

    func testStorageThatWontOpenSaysSo() {
        let failing = RideController(root: root, settings: settings, clock: clock, makeLibrary: { _ in throw RideLibraryError.cannotList })
        failing.open()
        let end = Date().addingTimeInterval(30)
        while !failing.storageFailed && Date() < end { failing.drain(); RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertTrue(failing.storageFailed)
        XCTAssertEqual(failing.history, .unreadable)
        XCTAssertEqual(failing.start(), .noStorage)
    }

    func testLoadingAgainMidLoadRunsOneLoadAtATime() throws {
        try seedRides(5)
        var reads = 0
        let gate = DispatchSemaphore(value: 0)
        model.rides.beforeEachRead = { reads += 1; gate.wait() }
        model.rides.open()
        spin { self.model.rides.loadProgress.total == 5 }
        // Leaving the page and opening it again mid-load (the first read is held): the running load takes the request.
        model.rides.loadRecent(); model.rides.loadRecent(); model.rides.loadRecent()
        for _ in 0..<20 { gate.signal() }
        spin { self.model.rides.history == .loaded && !self.model.rides.loading_ }
        settle()
        XCTAssertEqual(model.rides.rides.count, 5)
        XCTAssertEqual(reads, 10, "the running load and one more pass")
    }

    // MARK: review fixes

    /// F09: the phone's Bluetooth goes off mid-ride and iOS suspends Volt: no tick while the clock passes the went-quiet
    /// deadline. Bluetooth comes back and a reading arrives: the ride ends as of its deadline, and that reading doesn't
    /// lengthen it.
    func testAnOverdueAutomaticEndEndsTheRideAtItsDeadline() throws {
        let base: Int64 = 1_800_000_000_000
        model.rides.wallClock = { [unowned self] in base + self.clock.nowMs }
        try openAndConnect()
        XCTAssertEqual(model.rides.start(), .started)
        ride(seconds: 60)
        let lastFrame = clock.nowMs
        transport.dropWithBluetoothOff()
        for _ in 0..<2 { clock.advance(1_000); model.rides.tick() }
        settle()
        XCTAssertTrue(model.rides.recording)
        // Suspended: twenty minutes with no tick (the countdown is five).
        clock.advance(20 * 60_000)
        transport.bluetoothOff = false
        model.connection?.retryWaiting()
        clock.advance(3_000)
        settle()
        ride(seconds: 2)
        settle { !self.model.rides.recording }
        XCTAssertFalse(model.rides.recording, "the overdue end runs first, on the wake")
        let s = try XCTUnwrap(try savedRides().first)
        XCTAssertTrue(s.stopReason?.hasPrefix("AUTO_QUIET") == true, "the went-quiet countdown's end")
        XCTAssertLessThanOrEqual(s.endWallMs, base + lastFrame + RideAutoStopPolicy.quietLongMs + 2_000, "as of its deadline")
        XCTAssertGreaterThanOrEqual(s.endWallMs, base + lastFrame + RideAutoStopPolicy.quietLongMs - 2_000)
        XCTAssertLessThan(s.elapsedMs, 60_000 + RideAutoStopPolicy.quietLongMs + 5_000, "the late reading never lengthens it")
    }

    /// F13: a ride too short to keep, ended out of sight, keeps its Undo until Volt is back; the bar's time starts then.
    func testAnUndoOfferMadeOutOfSightWaitsForVoltToComeBack() throws {
        try openAndConnect()
        XCTAssertEqual(model.rides.start(), .started)
        ride(seconds: 5, speedTenths: 0)
        model.appVisible(false)
        XCTAssertEqual(model.rides.stop(), .stopped)
        settle()
        let offer = try XCTUnwrap(model.rides.undoOffer)
        XCTAssertFalse(offer.onScreen, "out of sight: no bar yet")
        XCTAssertEqual(model.rides.undoBarRemainingMs(), 0)
        clock.advance(5 * 60_000)
        model.appVisible(true)
        let shown = try XCTUnwrap(model.rides.undoOffer)
        XCTAssertTrue(shown.onScreen)
        XCTAssertEqual(model.rides.undoBarRemainingMs(), RideController.undoBarMs, "the bar's 8 s start on return")
    }

    func testAnUndoOfferOutOfSightForTenMinutesGoes() throws {
        try openAndConnect()
        XCTAssertEqual(model.rides.start(), .started)
        ride(seconds: 5, speedTenths: 0)
        model.appVisible(false)
        XCTAssertEqual(model.rides.stop(), .stopped)
        settle()
        XCTAssertNotNil(model.rides.undoOffer)
        clock.advance(RideController.undoNoticeMs + 1)
        model.appVisible(true)
        XCTAssertNil(model.rides.undoOffer, "UNDO_NOTICE_MS")
    }

    /// F06: after a manual stop, riding off after Volt's own background pause releases the hold (ownPause).
    func testRidingOffAfterTheBackgroundPauseReleasesTheManualStopHold() throws {
        settings.set(true, forKey: "auto_record_rides")
        try openAndConnect()
        XCTAssertEqual(model.rides.start(), .started)
        ride(seconds: 120)
        XCTAssertEqual(model.rides.stop(), .stopped)
        settle()
        XCTAssertFalse(model.rides.recording)
        // Held: moving again on the same link doesn't start one.
        for _ in 0..<6 {
            transport.ride(speedTenths: 150, odometerTenths: odometer)
            clock.advance(1_000); model.rides.linkChanged(); settle()
        }
        XCTAssertFalse(model.rides.recording, "the rider's stop holds auto-record")
        model.appVisible(false)
        clock.advance(10_000)
        settle()
        XCTAssertTrue(try XCTUnwrap(model.connection).pausedInBackground)
        clock.advance(60_000)
        model.rides.linkChanged()
        model.appVisible(true)
        clock.advance(3_000)
        settle()
        XCTAssertEqual(model.connection?.phase, .ready)
        for _ in 0..<10 where !model.rides.recording {
            transport.ride(speedTenths: 150, odometerTenths: odometer)
            clock.advance(1_000); model.rides.linkChanged(); settle()
        }
        XCTAssertTrue(model.rides.recording, "riding off after Volt's own pause ends the hold")
        XCTAssertEqual(model.rides.stop(), .stopped)
    }

    /// F02: Add while recording is refused first, with Android's words, and the active scooter stays.
    func testAddingAScooterWhileRecordingIsRefusedFirst() throws {
        try openAndConnect()
        XCTAssertEqual(model.rides.start(), .started)
        let sighting = ScanSighting(id: UUID(), name: "NAVEE", rssi: -50, advertisedPid: "25382",
                                    address: HardwareAddress(text: "02:00:00:00:00:09"))
        XCTAssertThrowsError(try model.add(sighting, keyText: testKey, name: "Other")) { error in
            XCTAssertEqual(error as? AppModel.AddError, .changeUnavailable("Stop the current recording first"))
        }
        XCTAssertEqual(model.store.scooters.count, 1, "nothing saved")
        XCTAssertEqual(model.activeScooter?.id, scooter.id)
        XCTAssertEqual(model.rides.stop(), .stopped)
    }

    /// F01: once the ride library is asked to open, scooter changes wait until an open has succeeded (and recovered
    /// any ride); a failed open keeps them waiting until a later one succeeds.
    func testScooterChangesWaitForTheRideLibrary() throws {
        let gate = DispatchSemaphore(value: 0)
        let other = SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:02", advertisedPid: "25382")
        model.store.put(other)
        model.rides.beforeEachRead = { gate.wait() }
        try seedRides(1)
        model.rides.open()
        XCTAssertTrue(model.rides.awaitingLibrary)
        XCTAssertEqual(model.scooterChangeUnavailable(), L.serviceStarting)
        XCTAssertFalse(model.forget(other.id, ownerConfirmedSaved: true))
        XCTAssertEqual(model.rides.message?.text, "Your local scooter service is starting.")
        spin { self.model.rides.storageReady }
        gate.signal()
        XCTAssertNil(model.scooterChangeUnavailable())
        XCTAssertTrue(model.forget(other.id, ownerConfirmedSaved: true))
        // A failed open keeps refusing.
        let failing = RideController(root: root, settings: settings, clock: clock, makeLibrary: { _ in throw RideLibraryError.cannotList })
        failing.open()
        let end = Date().addingTimeInterval(30)
        while !failing.storageFailed && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertTrue(failing.awaitingLibrary, "no open has succeeded")
    }

    /// F02: an offer on screen when Volt leaves becomes one made out of sight: its bar starts again on return.
    func testAnUndoOfferOnScreenWaitsAgainWhenVoltLeaves() throws {
        try openAndConnect()
        XCTAssertEqual(model.rides.start(), .started)
        ride(seconds: 5, speedTenths: 0)
        XCTAssertEqual(model.rides.stop(), .stopped)
        settle()
        XCTAssertEqual(model.rides.undoOffer?.onScreen, true)
        clock.advance(6_000)
        model.appVisible(false)
        XCTAssertEqual(model.rides.undoOffer?.onScreen, false)
        clock.advance(60_000)
        model.appVisible(true)
        XCTAssertEqual(model.rides.undoBarRemainingMs(), RideController.undoBarMs, "a full 8 s again")
    }

    // MARK: F06, a ride recovered long after Volt was ended

    func testARideRecoveredSecondsLaterResumes() throws {
        let base: Int64 = 1_800_000_000_000
        model.rides.wallClock = { [unowned self] in base + self.clock.nowMs }
        try openAndConnect()
        XCTAssertEqual(model.rides.start(), .started)
        ride(seconds: 30)
        let id = try XCTUnwrap(model.rides.active?.id)
        clock.advance(20_000)
        let again = makeModel()
        again.rides.wallClock = { [unowned self] in base + self.clock.nowMs }
        again.rides.open()
        let end = Date().addingTimeInterval(30)
        while !again.rides.storageReady && Date() < end { again.rides.drain(); RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertEqual(again.rides.active?.id, id, "a recent last row resumes, as Android")
    }

    func testARideRecoveredHoursLaterEndsAtItsLastRow() throws {
        let base: Int64 = 1_800_000_000_000
        model.rides.wallClock = { [unowned self] in base + self.clock.nowMs }
        try openAndConnect()
        XCTAssertEqual(model.rides.start(), .started)
        ride(seconds: 120)
        let id = try XCTUnwrap(model.rides.active?.id)
        let lastRow = base + clock.nowMs
        // Volt is ended mid-ride and opened three hours later.
        let later = makeModel()
        later.rides.wallClock = { [unowned self] in base + self.clock.nowMs + 3 * 3_600_000 }
        later.rides.open()
        let end = Date().addingTimeInterval(30)
        while !(later.rides.storageReady && later.rides.history == .loaded && later.rides.rides.count == 1) && Date() < end {
            later.rides.drain(); RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        XCTAssertNil(later.rides.active, "not resumed")
        XCTAssertFalse(later.rides.recording)
        let s = try XCTUnwrap(try savedRides().first { $0.id == id })
        XCTAssertFalse(s.active)
        XCTAssertEqual(s.stopReason?.hasPrefix("AUTO_QUIET_DISCONNECT"), true, "Android's restart countdown's end")
        let text = try String(contentsOf: root.appendingPathComponent("rides/\(id).csv"), encoding: .utf8)
        XCTAssertEqual(text.components(separatedBy: "\n").filter { $0.contains(",STOP,") }.count, 1)
        XCTAssertLessThanOrEqual(s.endWallMs, lastRow, "as of its last row")
        XCTAssertGreaterThanOrEqual(s.endWallMs, lastRow - 2_000)
        // A scooter connecting now starts a new ride; the old one isn't extended.
        later.appVisible(true)
        clock.advance(3_000)
        spin { later.connection?.phase == .ready }
        XCTAssertEqual(later.rides.start(), .started)
        XCTAssertNotEqual(later.rides.active?.id, id)
        XCTAssertEqual(later.rides.stop(), .stopped)
    }

    func testAJournalWithNoRowsOpensWithNothingRecording() throws {
        let rides = root.appendingPathComponent("rides")
        try FileManager.default.createDirectory(at: rides, withIntermediateDirectories: true)
        try Data(RideJournal.header.utf8).write(to: rides.appendingPathComponent("0f0e0d0c-0b0a-4908-8706-050403020101.csv"))
        model.rides.wallClock = { 1_800_000_000_000 + 3 * 3_600_000 }
        model.rides.open()
        settle { self.model.rides.storageReady }
        XCTAssertTrue(model.rides.storageReady)
        XCTAssertFalse(model.rides.recording)
    }

    /// F10: one journal that can't be read makes the list unreadable, as RideStore.list throws and RidesScreen says
    /// "Could not read saved rides". Damaged as VoltKit's #702 F03 test damages one (a line too long to replay).
    func testAnUnreadableRideMakesTheListUnreadable() throws {
        try seedRides(2)
        model.rides.open()
        settle { self.model.rides.history == .loaded }
        XCTAssertEqual(model.rides.rides.count, 2)
        let bad = "0f0e0d0c-0b0a-4908-8706-050403020100"
        try Data((RideJournal.header + String(repeating: "x", count: 70_000) + "\n").utf8)
            .write(to: root.appendingPathComponent("rides/\(bad).csv"))
        model.rides.loadRecent()
        settle { self.model.rides.history == .unreadable }
        XCTAssertEqual(model.rides.history, .unreadable, "RidesScreen: Could not read saved rides")
        XCTAssertEqual(L.ridesUnreadable, "Could not read saved rides")
    }

    // MARK: #711 r3 follow-ups

    private func relaunched(after ms: Int64, base: Int64) -> AppModel {
        let later = makeModel()
        later.rides.wallClock = { [unowned self] in base + self.clock.nowMs + ms }
        later.rides.open()
        let end = Date().addingTimeInterval(30)
        while !(later.rides.storageReady && later.rides.history == .loaded) && Date() < end {
            later.rides.drain(); RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        return later
    }

    /// With End rides automatically off, Android resumes a recovered ride and leaves the end to the rider.
    func testARecoveredRideResumesWithTheAutomaticEndOff() throws {
        settings.set(false, forKey: "ride_auto_stop")
        let base: Int64 = 1_800_000_000_000
        model.rides.wallClock = { [unowned self] in base + self.clock.nowMs }
        try openAndConnect()
        XCTAssertEqual(model.rides.start(), .started)
        ride(seconds: 60)
        let id = try XCTUnwrap(model.rides.active?.id)
        let later = relaunched(after: 3 * 3_600_000, base: base)
        XCTAssertEqual(later.rides.active?.id, id)
    }

    /// The bound comes from the journal's tail: the link already down at riding speed means the five-minute countdown,
    /// so a relaunch six minutes later ends the ride where a link-up tail (ten minutes) would resume it.
    func testTheStaleBoundComesFromTheTail() throws {
        let base: Int64 = 1_800_000_000_000
        model.rides.wallClock = { [unowned self] in base + self.clock.nowMs }
        try openAndConnect()
        XCTAssertEqual(model.rides.start(), .started)
        ride(seconds: 60)
        transport.dropWithBluetoothOff()
        for _ in 0..<2 { clock.advance(1_000); model.rides.tick() }
        settle()
        let id = try XCTUnwrap(model.rides.active?.id)
        let later = relaunched(after: 6 * 60_000, base: base)
        XCTAssertNil(later.rides.active, "past the five minutes the tail allows")
        XCTAssertEqual(try savedRides().first { $0.id == id }?.active, false)
        XCTAssertEqual(RideAutoStopPolicy.recoveryBoundMs(linkDown: false, lastSpeedKmh: 18), 600_000)
        XCTAssertEqual(RideAutoStopPolicy.recoveryBoundMs(linkDown: true, lastSpeedKmh: 18), 300_000)
        XCTAssertEqual(RideAutoStopPolicy.recoveryBoundMs(linkDown: true, lastSpeedKmh: 0), 60_000)
        XCTAssertEqual(RideAutoStopPolicy.recoveryBoundMs(linkDown: true, lastSpeedKmh: nil), 300_000)
    }

    /// A nonsense clock never traps: it counts as stale.
    func testANonsenseTimeCountsAsStale() throws {
        let base: Int64 = 1_800_000_000_000
        model.rides.wallClock = { [unowned self] in base + self.clock.nowMs }
        try openAndConnect()
        XCTAssertEqual(model.rides.start(), .started)
        ride(seconds: 60)
        let later = makeModel()
        later.rides.wallClock = { Int64.min }
        later.rides.open()
        let end = Date().addingTimeInterval(30)
        while !(later.rides.storageReady && later.rides.history == .loaded) && Date() < end {
            later.rides.drain(); RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        XCTAssertNil(later.rides.active)
    }

    // MARK: #719 review gates (F01, F12, F14)

    /// F12: the phone's Bluetooth switched off at walking pace keeps the live rule's five minutes on a recovery (the
    /// kind of loss is kept beside the journal), so a relaunch two minutes later resumes the ride.
    func testABluetoothOffLossAtWalkingPaceKeepsFiveMinutesOnRecovery() throws {
        let base: Int64 = 1_800_000_000_000
        model.rides.wallClock = { [unowned self] in base + self.clock.nowMs }
        try openAndConnect()
        XCTAssertEqual(model.rides.start(), .started)
        ride(seconds: 60, speedTenths: 40)
        transport.dropWithBluetoothOff()
        for _ in 0..<2 { clock.advance(1_000); model.rides.tick() }
        settle()
        let id = try XCTUnwrap(model.rides.active?.id)
        let later = relaunched(after: 2 * 60_000, base: base)
        XCTAssertEqual(later.rides.active?.id, id, "the live rule's five minutes for Bluetooth off, not one")
        XCTAssertEqual(RideAutoStopPolicy.recoveryBoundMs(linkDown: true, lastSpeedKmh: 4, gapKind: "PHONE_BLUETOOTH_OFF"), 300_000)
        XCTAssertEqual(RideAutoStopPolicy.recoveryBoundMs(linkDown: true, lastSpeedKmh: 4, gapKind: "RECOVERABLE"), 60_000)
        XCTAssertEqual(RideAutoStopPolicy.recoveryBoundMs(linkDown: true, lastSpeedKmh: 4, gapKind: nil), 60_000, "an older journal: as before")
    }

    /// F14: Volt swiped away with the link up writes a "Service ended" gap, which a recovery bounds as a link that was up
    /// (no motion's ten minutes), not as a loss. The iPhone's own rule (Android's service restarts at once and has none):
    /// two minutes later the ride resumes; eleven minutes later it ends as of its last row.
    func testASwipedAwayRideKeepsTheLinkUpBoundOnRecovery() throws {
        let base: Int64 = 1_800_000_000_000
        model.rides.wallClock = { [unowned self] in base + self.clock.nowMs }
        try openAndConnect()
        XCTAssertEqual(model.rides.start(), .started)
        ride(seconds: 60, speedTenths: 0)
        model.rides.serviceEnded()
        let id = try XCTUnwrap(model.rides.active?.id)
        let text = try String(contentsOf: root.appendingPathComponent("rides/\(id).csv"), encoding: .utf8)
        XCTAssertTrue(text.contains(",GAP,"), "the Service ended gap is written")
        XCTAssertEqual(relaunched(after: 2 * 60_000, base: base).rides.active?.id, id, "ten minutes, not one")
        XCTAssertEqual(RideAutoStopPolicy.recoveryBoundMs(linkDown: true, lastSpeedKmh: 0, gapKind: RideLibrary.RecoveredTail.serviceEnded), 600_000)
    }

    /// F01: Retry save after a stale recovery's failed save ends the ride where the recovery would have (its last row,
    /// the automatic reason), never at the time of the retry.
    func testRetrySaveAfterAFailedStaleRecoveryEndsAtTheLastRow() throws {
        let base: Int64 = 1_800_000_000_000
        model.rides.wallClock = { [unowned self] in base + self.clock.nowMs }
        try openAndConnect()
        XCTAssertEqual(model.rides.start(), .started)
        ride(seconds: 120)
        let id = try XCTUnwrap(model.rides.active?.id)
        let lastRow = base + clock.nowMs
        let journal = root.appendingPathComponent("rides/\(id).csv")
        // Relaunched three hours later with the journal unwritable once the recovery's RECOVER row is in.
        let later = RideController(root: root, settings: settings, clock: clock, makeLibrary: { root in
            let library = try RideLibrary(directory: root.appendingPathComponent("rides", isDirectory: true))
            try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: journal.path)
            return library
        })
        later.timerTicks = false
        later.wallClock = { [unowned self] in base + self.clock.nowMs + 3 * 3_600_000 }
        later.open()
        let end = Date().addingTimeInterval(30)
        while !later.storageReady && Date() < end { later.drain(); RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertEqual(later.pause, .saveFailed, "Retry save")
        XCTAssertTrue(later.recording)
        XCTAssertTrue(later.staleRetry)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: journal.path)
        clock.advance(60_000)
        XCTAssertEqual(later.stop(), .stopped)
        let s = try XCTUnwrap(try RideLibrary(directory: root.appendingPathComponent("rides", isDirectory: true)).get(id))
        XCTAssertLessThanOrEqual(s.endWallMs, lastRow, "as of its last row, not three hours on")
        XCTAssertGreaterThanOrEqual(s.endWallMs, lastRow - 2_000)
        XCTAssertEqual(s.stopReason?.hasPrefix("AUTO_QUIET_DISCONNECT"), true, "Saved automatically")
        XCTAssertFalse(later.staleRetry)
    }
}
