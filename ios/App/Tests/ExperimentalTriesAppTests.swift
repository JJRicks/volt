// Experimental controls tries in the app, on a test transport (a SimulatedScooter answering as a real UT5 MAX: the
// connection isn't a simulation, so tries are journalled guided writes; no radio, no real scooter):
// - a try and a Set back are refused while a ride records, a charge records or a measuring hold runs (BleController's
//   recording flag, kept in step with the work reasons), and go through once none does;
// - the app's journal is the synced, renamed, backup-excluded file (TestJournal.file);
// - the Home lock stays a normal decision during a try (runtime(for: "lock")); a compatibility check waits for a try.
import XCTest
import VoltKit
@testable import Volt

/// ProtocolTest's identity (tests/ProtocolTest.java); no other key material appears in these tests.
private let testKey = "860012345678"
/// A synthetic UT5 MAX serial in the EU region: kick-start held to 3–5 km/h, so the try offers 0–3 km/h.
private let testSerial = "N2538000EU0000001"

private final class Ut5Transport: ConnectionTransport {
    weak var events: TransportEvents?
    let scheduler: ManualScheduler
    let candidate: ScooterCandidate?
    var advertisedPid: String? = "25382"
    private(set) var scooter: SimulatedScooter?
    init(scheduler: ManualScheduler, candidate: ScooterCandidate?) { self.scheduler = scheduler; self.candidate = candidate }
    var link: ScooterLink { scooter! }
    var isSimulated: Bool { false }
    func open() {
        let s = SimulatedScooter(owner: testKey, style: .aes, serial: testSerial, scheduler: scheduler)
        if var status = s.replies[.vehicle] {
            status[3] = 0 // unlocked
            status[ScooterCommands.feature("start_speed")!.payloadOffset + 1] = 3
            s.replies[.vehicle] = status
        }
        scooter = s
        events?.transportConnecting()
        scheduler.after(100) { [weak self] in self?.events?.transportReady() }
    }
    func attach(_ session: Session) { scooter?.session = session }
    func shutdown() { scooter?.close() }
}

@MainActor
final class ExperimentalTriesAppTests: XCTestCase {
    private var suite: String!
    private var settings: UserDefaults!
    private var folder: URL!
    private var clock: ManualScheduler!
    private var model: AppModel!
    private var scooter: SavedScooter!
    private var transport: Ut5Transport?

    override func setUpWithError() throws {
        suite = "volt-tries-tests-\(UUID().uuidString)"
        settings = UserDefaults(suiteName: suite)!
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        clock = ManualScheduler(startMs: 0)
        scooter = SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:02", advertisedPid: "25382")
        scooter.serial = testSerial
        let m = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: settings,
                         makeScheduler: { [unowned self] in self.clock }, policyClock: clock, ridesRoot: folder)
        m.makeTransport = { [unowned self] _, _ in
            let t = Ut5Transport(scheduler: self.clock, candidate: ScooterCandidate(peripheralID: self.scooter.peripheralID!))
            self.transport = t
            return t
        }
        m.store.put(scooter)
        try? m.keys.save(testKey, for: scooter.id)
        model = m
    }

    override func tearDownWithError() throws {
        model.connection?.close()
        settings.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: folder)
    }

    private func flushMain() { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    private func connect() -> (ScooterConnection, Session, SimulatedScooter) {
        model.appVisible(true)
        flushMain(); clock.advance(3_000); flushMain()
        XCTAssertEqual(model.connection?.phase, .ready)
        let c = model.connection!, s = c.session!, scooter = transport!.scooter!
        scooter.push(0x92, [0, 0, 0, 0, 0]) // parked
        clock.advance(100)
        return (c, s, scooter)
    }
    private var changes: Int { transport?.scooter?.changes.count ?? 0 }

    /// Each of the three refuses a try and a Set back (Session.recording, the gate's RECORDING); with none, both go.
    func testATryAndSetBackAreRefusedWhileARideOrChargeRecordsOrAHoldRuns() throws {
        let (c, s, _) = connect()
        // A kept try first (nothing recording), so Set back has something to return to.
        XCTAssertFalse(s.recording)
        XCTAssertTrue(c.panel.tryValue("start_speed", to: 1, wallMs: 1_000_000))
        clock.advance(1_000)
        s.testEffect(true)
        s.closeTest()
        XCTAssertEqual(s.setBackValue("start_speed"), 3)
        let written = changes
        for reasons in [WorkReasons(recording: true), WorkReasons(chargeRecording: true), WorkReasons(holding: true)] {
            model.workReasonsSource = { reasons }
            model.applyWorkPolicy()
            XCTAssertTrue(s.recording, "\(reasons)")
            XCTAssertEqual(s.tryDecision("start_speed").reason, .recording)
            XCTAssertFalse(c.panel.tryValue("start_speed", to: 2, wallMs: 1_010_000), "\(reasons)")
            XCTAssertFalse(c.panel.setBack("start_speed", wallMs: 1_010_000), "\(reasons)")
            XCTAssertNil(s.test, "nothing started")
            clock.advance(1_000)
            XCTAssertEqual(changes, written, "nothing written while \(reasons)")
        }
        model.workReasonsSource = { .none }
        model.applyWorkPolicy()
        XCTAssertFalse(s.recording)
        XCTAssertTrue(c.panel.setBack("start_speed", wallMs: 1_020_000))
        clock.advance(1_000)
        XCTAssertEqual(changes, written + 1)
        XCTAssertEqual(s.tryDecision("start_speed").current, 3)
    }

    /// A ride the library's open recovers (no start, so no onRecordingChanged) refuses a try at once: the recording
    /// flag follows every recording that starts or ends, by any path.
    func testARecoveredRideRefusesATryAtOnce() throws {
        let rides = folder.appendingPathComponent("rides")
        try Data([0]).write(to: rides) // the first open fails, so the recovery lands after the session is made
        let (c, s, _) = connect()
        let deadline = Date().addingTimeInterval(60)
        while (!model.rides.storageFailed || model.rides.openingLibrary) && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertFalse(s.recording)
        // The folder comes back holding a ride that was recording when Volt last went away.
        try FileManager.default.removeItem(at: rides)
        do {
            let library = try RideLibrary(directory: rides, heldDirectory: folder.appendingPathComponent("rides-held"))
            _ = try library.start(scooterId: scooter.id.uuidString, label: "Ride", wallMs: Int64(Date().timeIntervalSince1970 * 1000), monoMs: 1_000)
        }
        model.rides.open()
        while !model.rides.storageReady && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertTrue(model.rides.recording, "the unfinished ride is recovered and resumed")
        XCTAssertTrue(s.recording, "the flag follows the recovery at once")
        let written = changes
        XCTAssertEqual(s.tryDecision("start_speed").reason, .recording)
        XCTAssertFalse(c.panel.tryValue("start_speed", to: 1, wallMs: 1_000_000))
        clock.advance(1_000)
        XCTAssertEqual(changes, written)
        model.rides.stop()
        while model.rides.recording && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertFalse(s.recording, "and follows its end")
    }

    /// Clear try results while simulating clears nothing: the simulation journals no tries and is no saved scooter, so
    /// the saved scooter's finished tries (and their Set back) survive (#887 r1 F07). Back on the scooter, they clear.
    func testClearingWhileSimulatingKeepsTheSavedScootersTries() throws {
        let (c, s, _) = connect()
        XCTAssertTrue(c.panel.tryValue("start_speed", to: 1, wallMs: 1_000_000))
        clock.advance(1_000)
        s.testEffect(true)
        s.closeTest()
        let profile = scooter.id.uuidString
        XCTAssertEqual(model.testJournal.latestTry(profile, "start_speed")?.resolution, "kept")
        // A scooter change waits for the ride library's first open (scooterChangeUnavailable): let it finish first.
        let deadline = Date().addingTimeInterval(60)
        while model.rides.awaitingLibrary && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        let sim = model.startSimulation()
        clock.advance(4_000)
        XCTAssertTrue(sim.isSimulated)
        XCTAssertEqual(model.clearTries(), 0)
        XCTAssertNotNil(model.testJournal.latestTry(profile, "start_speed"), "the saved scooter's try survives")
        model.exitSimulation()
        flushMain()
        XCTAssertEqual(model.clearTries(), 1, "the saved scooter's own Clear")
        XCTAssertNil(model.testJournal.latestTry(profile, "start_speed"))
    }

    /// A session opened while something records starts with the flag set.
    func testANewSessionStartsWithTheRecordingFlag() {
        model.workReasonsSource = { WorkReasons(chargeRecording: true) }
        let (_, s, _) = connect()
        XCTAssertTrue(s.recording)
    }

    /// The app's journal is TestJournal.file: written to a synced temporary sibling, renamed into place, kept out of
    /// device backups (Android's no-backup compat-tests).
    func testTheAppJournalIsTheSyncedBackupExcludedFile() throws {
        let (c, _, _) = connect()
        XCTAssertTrue(c.panel.tryValue("start_speed", to: 1, wallMs: 1_000_000))
        clock.advance(1_000)
        let url = AppModel.testJournalURL(folder)
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path + ".tmp"), "renamed into place")
        XCTAssertEqual(try url.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
        XCTAssertEqual(TestJournal(TestJournal.file(url)).latestTry(scooter.id.uuidString, "start_speed")?.target, 1)
    }

    /// The Home lock stays available during a try (Android's runtime: a guided test never holds the lock), and a
    /// compatibility check waits for the try to finish.
    func testTheHomeLockStaysAvailableDuringATryAndACheckWaitsForIt() {
        let (c, s, scooter) = connect()
        scooter.acknowledgesChanges = false
        XCTAssertTrue(c.panel.tryValue("start_speed", to: 1, wallMs: 1_000_000))
        clock.advance(300)
        XCTAssertTrue(s.testing)
        XCTAssertEqual(c.startCheck(recording: false), TextCatalog.string("ble_finish_guided_test"))
        XCTAssertFalse(s.discovering)
        c.homeLockTap(true)
        XCTAssertNotEqual(c.homeLockNote, CapabilityResolver.text(.testActive), "not refused for the try")
        XCTAssertTrue(c.homeLockQueue.waiting || c.controls.lock.pending, "held behind the try's write, or sent")
    }
}
