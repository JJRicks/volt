// Bluetooth state restoration's relaunch (RestorationHost over VoltKit's Relaunch), against a simulated scooter. Each
// "process" has its own ManualScheduler: ending one is simply never advancing it again, as iOS ending Volt runs nothing
// more; the next starts where the system's clock would be. Covered: a ride recorded across a termination and relaunch
// (one ride, its gap recorded as Android records a restart), a hold, a pending connect with nothing holding (the
// ten-second stop), nothing restored, another scooter's peripheral (let go, no key offered), a Keychain locked before
// the first unlock, two relaunches in a row (one ride, one session, one central). Synthetic data only.

import UIKit
import XCTest
import VoltKit
@testable import Volt

/// ProtocolTest's identity (tests/ProtocolTest.java); no other key material appears in these tests.
private let testKey = "860012345678"

private final class RelaunchTransport: ConnectionTransport {
    weak var events: TransportEvents?
    let scheduler: ManualScheduler
    var candidate: ScooterCandidate?
    var advertisedPid: String? = "25382"
    private(set) var scooter: SimulatedScooter?
    private(set) var opens = 0

    init(scheduler: ManualScheduler, candidate: ScooterCandidate?) { self.scheduler = scheduler; self.candidate = candidate }
    var link: ScooterLink { scooter! }
    var isSimulated: Bool { false }
    func open() {
        opens += 1
        scooter = SimulatedScooter(owner: testKey, style: .aes, serial: "N2538000US0000001", scheduler: scheduler)
        events?.transportConnecting()
        scheduler.after(100) { [weak self] in self?.events?.transportReady() }
    }
    func attach(_ session: Session) { scooter?.session = session }
    func shutdown() { scooter?.close() }

    func ride(speedTenths: Int, odometerTenths: Int) {
        var d = [UInt8](repeating: 0, count: 19)
        d[1] = 67
        d[2] = speedTenths > 0 ? 1 : 0
        d[3] = UInt8(speedTenths & 255); d[4] = UInt8((speedTenths >> 8) & 255)
        for i in 0..<4 { d[15 + i] = UInt8((UInt32(odometerTenths) >> (8 * UInt32(i))) & 255) }
        scooter?.push(0x92, d)
    }
}

/// A Keychain that refuses reads until unlocked (errSecInteractionNotAllowed before the first unlock).
private final class LockableSecrets: SecretBackend {
    var locked = false
    private var items: [String: Data] = [:]
    func read(account: String) throws -> Data? {
        if locked { throw SecretStoreError.keychain(-25308) }
        return items[account]
    }
    func write(_ data: Data, account: String) throws { items[account] = data }
    func delete(account: String) throws { items[account] = nil }
}

final class RelaunchTests: XCTestCase {
    /// One app process: its clock, model and transports.
    private final class Process {
        let clock: ManualScheduler
        let model: AppModel
        var transports: [RelaunchTransport] = []
        var released: [UUID] = []
        init(clock: ManualScheduler, model: AppModel) { self.clock = clock; self.model = model }
        var transport: RelaunchTransport? { transports.last }
    }

    private var suite: String!
    private var settings: UserDefaults!
    private var storage: InMemoryScooterListStorage!
    private var secrets: LockableSecrets!
    private var root: URL!
    private var scooter: SavedScooter!
    private var odometer = 12_000
    private let base: Int64 = 1_791_806_400_000

    override func setUp() {
        suite = "volt-relaunch-tests-\(UUID().uuidString)"
        settings = UserDefaults(suiteName: suite)!
        storage = InMemoryScooterListStorage()
        secrets = LockableSecrets()
        root = FileManager.default.temporaryDirectory.appendingPathComponent("volt-relaunch-tests-\(UUID().uuidString)", isDirectory: true)
        scooter = SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:01", advertisedPid: "25382")
    }

    override func tearDown() {
        settings.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
    }

    /// A process starting at `startMs` on the system's clock (sleep-inclusive, so it goes on across processes).
    private func process(startMs: Int64 = 1_000) -> Process {
        let clock = ManualScheduler(startMs: startMs)
        let m = AppModel(storage: storage, secrets: secrets, settings: settings, makeScheduler: { clock }, policyClock: clock, ridesRoot: root)
        let p = Process(clock: clock, model: m)
        m.rides.timerTicks = false
        m.rides.autoStartPolicy = AutoStartPolicy()
        m.rides.timeZone = { TimeZone(identifier: "UTC")! }
        m.rides.wallClock = { [base] in base + clock.nowMs }
        m.makeTransport = { [unowned self, unowned p] _, _ in
            let t = RelaunchTransport(scheduler: clock, candidate: ScooterCandidate(peripheralID: self.scooter.peripheralID!))
            p.transports.append(t)
            return t
        }
        m.restoration.isBackground = { true }
        m.restoration.backgroundTime = nil
        m.restoration.releaseRestored = { [unowned p] id in p.released.append(id) }
        if m.store.scooter(scooter.id) == nil {
            m.store.put(scooter)
            try? m.keys.save(testKey, for: scooter.id)
        }
        return p
    }

    /// Runs every block the main queue holds so far (it's FIFO: a marker queued now runs after them), then the recorder's.
    private func flushMain(_ p: Process) {
        var done = false
        DispatchQueue.main.async { done = true }
        let end = Date().addingTimeInterval(30)
        while !done && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        p.model.rides.drain()
    }

    private func settle(_ p: Process, _ until: () -> Bool = { true }) {
        let end = Date().addingTimeInterval(30)
        repeat {
            p.model.rides.drain()
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        } while !until() && Date() < end
        p.model.rides.drain()
        RunLoop.main.run(until: Date().addingTimeInterval(0.01))
    }

    private func ride(_ p: Process, seconds: Int) {
        for i in 0..<seconds {
            if i % 20 == 0 { odometer += 1 }
            p.transport?.ride(speedTenths: 180, odometerTenths: odometer)
            p.clock.advance(1_000)
            p.model.rides.tick()
        }
        settle(p)
    }

    /// Volt on screen, connected, a ride recording, then out of sight (the ride keeps the link).
    private func recordingProcess() throws -> Process {
        let p = process()
        p.model.appVisible(true)
        p.clock.advance(3_000)
        settle(p) { p.model.rides.storageReady }
        XCTAssertEqual(p.model.connection?.phase, .ready)
        XCTAssertEqual(p.model.rides.start(), .started)
        ride(p, seconds: 30)
        p.model.appVisible(false)
        return p
    }

    /// iOS ends `old` (it simply never runs again) and relaunches Volt `afterMs` later with these peripherals restored.
    private func relaunch(after old: Process, afterMs: Int64 = 20_000, restored: [UUID], linked: Set<UUID> = []) -> Process {
        let p = process(startMs: old.clock.nowMs + afterMs)
        p.model.restoration.relaunched(restored: restored, linked: linked)
        settle(p) { p.model.restoration.lastPlan != nil }
        // The reconnect that decide() started queued its link change on the main queue (AppModel.use: linkChanged, async).
        // It must run before the scripted clock moves, as it does on a phone, where the scooter takes real time to answer:
        // otherwise the first tick sees the link already back, and no GAP is recorded (a slow CI runner's order).
        flushMain(p)
        p.clock.advance(3_000)
        // The advance queues more link changes (the session, the owner check); their tick at +3 s is the first sample.
        // Run them all before ride() moves the clock again: a single settle pass can miss them on a slow runner, and
        // then the first sample lands at +4 s, more than RideStore.maxIntegrationIntervalMs after the GAP: an extra gap.
        flushMain(p)
        settle(p)
        return p
    }

    /// The journal's event rows (not its samples), as written (event, wall and monotonic clocks, details), joined by " | ".
    private func eventRows(_ id: String) -> String {
        let text = (try? String(contentsOf: root.appendingPathComponent("rides/\(id).csv"), encoding: .utf8)) ?? ""
        let events: Set<String> = ["START", "RECOVER", "GAP", "HEARTBEAT", "STOP"]
        return text.components(separatedBy: "\n").filter { line in
            let cols = line.split(separator: ",", omittingEmptySubsequences: false)
            return cols.count > 2 && events.contains(String(cols[1]))
        }.joined(separator: " | ")
    }

    private func savedRides() throws -> [RideStore.Summary] {
        try RideLibrary(directory: root.appendingPathComponent("rides"), heldDirectory: root.appendingPathComponent("rides-held")).list()
    }

    // MARK: a ride across a termination

    func testARideRecordedAcrossATerminationAndRelaunchIsOneRideWithOneGap() throws {
        let first = try recordingProcess()
        let id = try XCTUnwrap(first.model.rides.active?.id)
        let p = relaunch(after: first, restored: [scooter.peripheralID!])
        XCTAssertEqual(p.model.restoration.relaunches, 1)
        XCTAssertEqual(p.model.restoration.lastPlan, Relaunch.Plan(adopt: scooter.peripheralID!, release: [], connect: true))
        XCTAssertEqual(p.model.rides.active?.id, id, "the same ride goes on (RideController's recovery)")
        XCTAssertEqual(p.model.connection?.phase, .ready, "the scooter is taken back: owner check, then the session")
        XCTAssertTrue(p.model.workReasons.recording)
        ride(p, seconds: 30)
        p.clock.advance(15_000)
        XCTAssertEqual(p.model.connection?.phase, .ready, "a recording ride keeps the link out of sight")
        XCTAssertEqual(p.model.rides.stop(), .stopped)
        settle(p)
        let saved = try savedRides()
        XCTAssertEqual(saved.count, 1, "one ride")
        let s = try XCTUnwrap(saved.first)
        XCTAssertEqual(s.id, id)
        // One hole, recorded as Android's restarted service records it: RECOVER ("Recorder process restarted") where the
        // old process stopped, then a GAP ("Bluetooth disconnected") at the first tick while the scooter is being taken
        // back; the summary counts both rows (RideStore's gapCount, held to the Java by the replay kit's fixture).
        XCTAssertEqual(s.gapCount, 2)
        XCTAssertTrue(s.recovered)
        let events = try String(contentsOf: root.appendingPathComponent("rides/\(id).csv"), encoding: .utf8)
            .components(separatedBy: "\n").compactMap { line -> String? in
                let cols = line.split(separator: ",", omittingEmptySubsequences: false)
                guard cols.count > 2, ["RECOVER", "GAP", "STOP", "START"].contains(String(cols[1])) else { return nil }
                return String(cols[1])
            }
        XCTAssertEqual(events, ["START", "RECOVER", "GAP", "STOP"])
        XCTAssertGreaterThan(s.sampleCount, 55)
        let text = try String(contentsOf: root.appendingPathComponent("rides/\(id).csv"), encoding: .utf8)
        XCTAssertTrue(text.contains("Recorder process restarted"))
        XCTAssertEqual(text.components(separatedBy: "\n").filter { $0.contains(",STOP,") }.count, 1)
        // The replay kit's fixture (tests/fixtures/ios-app-relaunch-ride): Java must read this journal as the iPhone does.
        let keep = FileManager.default.temporaryDirectory.appendingPathComponent("volt-relaunch-ride-journal", isDirectory: true)
        try? FileManager.default.removeItem(at: keep)
        try FileManager.default.createDirectory(at: keep, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: root.appendingPathComponent("rides/\(id).csv"), to: keep.appendingPathComponent("\(id).csv"))
    }

    // MARK: holds and the ten-second stop

    func testAPendingConnectWithNothingHoldingReconnectsThenEndsAfterTenSeconds() throws {
        let first = process()
        first.model.appVisible(true)
        first.clock.advance(3_000)
        let p = relaunch(after: first, restored: [scooter.peripheralID!])
        XCTAssertEqual(p.model.connection?.phase, .ready, "the pending connect completes")
        XCTAssertFalse(p.model.workReasons.keepsWorking)
        XCTAssertFalse(p.model.chargeSchedule.holding, "a measuring window ends with its process, as Android's ends with its service")
        p.clock.advance(7_500) // ten seconds after the relaunch
        XCTAssertEqual(p.model.connection?.phase, .closed, "exactly as after leaving Volt")
        XCTAssertEqual(p.model.connection?.pausedInBackground, true)
        XCTAssertEqual(p.transports.count, 1)
    }

    func testAHoldKeepsTheRestoredLinkOutOfSight() throws {
        let first = process()
        let p = process(startMs: first.clock.nowMs + 5_000)
        // A hold of WorkReasons' kind (a measuring window or a schedule test that the new process has, Live charging...).
        p.model.workReasonsSource = { WorkReasons(holding: true) }
        p.model.restoration.relaunched(restored: [scooter.peripheralID!])
        settle(p) { p.model.restoration.lastPlan != nil }
        p.clock.advance(30_000)
        XCTAssertEqual(p.model.connection?.phase, .ready)
        p.model.workReasonsSource = nil
        p.model.applyWorkPolicy()
        XCTAssertEqual(p.model.connection?.phase, .closed, "the hold ends: out of sight with nothing keeping it")
    }

    /// #742 F04: a charge ended the ride and iOS ended Volt inside ScooterService's CHARGE_END_KEEP_MS; the relaunch
    /// takes back what's left of the minute (here 40 s), not ten seconds, then the policy runs again.
    func testARelaunchKeepsWhatsLeftOfAChargeEndHold() throws {
        let first = process()
        first.model.appVisible(true)
        first.clock.advance(3_000)
        let relaunchAt = first.clock.nowMs + 20_000
        // What the ended process wrote when the charge ended its ride (RideController.holdAfterChargeEnd): 40 s left.
        settings.set(NSNumber(value: base + relaunchAt + 40_000), forKey: RideController.chargeEndKeepKey)
        let p = relaunch(after: first, restored: [scooter.peripheralID!])
        XCTAssertEqual(p.model.connection?.phase, .ready)
        XCTAssertTrue(p.model.workReasons.holding, "the charge-end hold, restored")
        p.clock.advance(30_000) // well past the ten seconds
        XCTAssertEqual(p.model.connection?.phase, .ready)
        p.clock.advance(8_000) // 41 s after the relaunch: the hold has ended and the policy runs again
        flushMain(p)
        XCTAssertFalse(p.model.workReasons.holding)
        XCTAssertEqual(p.model.connection?.phase, .closed)
    }

    func testAnExpiredChargeEndHoldIsNotRestored() throws {
        let first = process()
        first.model.appVisible(true)
        first.clock.advance(3_000)
        settings.set(NSNumber(value: base + first.clock.nowMs + 5_000), forKey: RideController.chargeEndKeepKey) // ends before the relaunch
        let p = relaunch(after: first, restored: [scooter.peripheralID!])
        XCTAssertFalse(p.model.workReasons.holding)
        p.clock.advance(7_500)
        XCTAssertEqual(p.model.connection?.phase, .closed, "the usual ten seconds")
        XCTAssertNil(settings.object(forKey: RideController.chargeEndKeepKey), "a spent hold is cleared")
    }

    func testTheBackgroundConnectionKeepsTheRestoredLink() throws {
        settings.set(true, forKey: AppModel.backgroundConnectionKey)
        let p = relaunch(after: process(), restored: [scooter.peripheralID!])
        p.clock.advance(30_000)
        XCTAssertEqual(p.model.connection?.phase, .ready)
    }

    func testNothingRestoredAndNothingHoldingConnectsNothing() throws {
        let p = relaunch(after: process(), restored: [])
        XCTAssertEqual(p.model.restoration.lastPlan, Relaunch.Plan(adopt: nil, release: [], connect: false))
        XCTAssertNil(p.model.connection)
        XCTAssertTrue(p.transports.isEmpty, "no Bluetooth at all")
    }

    // MARK: the key boundary

    func testAnotherScootersRestoredPeripheralIsLetGoAndOfferedNoKey() throws {
        let stranger = UUID()
        let p = relaunch(after: process(), restored: [stranger])
        XCTAssertEqual(p.released, [stranger])
        XCTAssertNil(p.model.connection)
        XCTAssertTrue(p.transports.isEmpty, "nothing connects, so no key is offered to anything")
    }

    func testAKeychainLockedBeforeTheFirstUnlockWaitsAndNeverLooksLikeNoKey() throws {
        let first = process()
        secrets.locked = true
        let p = relaunch(after: first, restored: [scooter.peripheralID!])
        let c = try XCTUnwrap(p.model.connection, "a locked key still counts: connectLast isn't notConfigured")
        XCTAssertTrue(c.waitingForKey)
        XCTAssertNil(c.heldNote, "no 'no key' stop")
        XCTAssertNotEqual(c.phase, .ready)
        if case .stopped = c.phase { XCTFail("stopped while locked") }
        XCTAssertTrue(p.model.keys.hasKey(for: scooter.id), "nothing reads as forgotten")
        let sent = p.transport?.scooter?.written ?? []
        XCTAssertTrue(sent.isEmpty, "nothing is sent while the key can't be read")
        secrets.locked = false
        NotificationCenter.default.post(name: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil)
        p.clock.advance(3_000)
        XCTAssertEqual(c.phase, .ready, "the owner check goes out once the phone is unlocked")
    }

    // MARK: no duplicates

    func testTwoRelaunchesInARowKeepOneRideOneSessionAndOneCentral() throws {
        let first = try recordingProcess()
        let id = try XCTUnwrap(first.model.rides.active?.id)
        let second = relaunch(after: first, restored: [scooter.peripheralID!])
        ride(second, seconds: 10)
        let third = relaunch(after: second, afterMs: 5_000, restored: [scooter.peripheralID!])
        XCTAssertEqual(third.model.rides.active?.id, id)
        XCTAssertEqual(third.model.connection?.phase, .ready)
        XCTAssertEqual(third.transports.count, 1, "one connection, one session")
        ride(third, seconds: 10)
        XCTAssertEqual(third.model.rides.stop(), .stopped)
        settle(third)
        let saved = try savedRides()
        XCTAssertEqual(saved.map(\.id), [id], "one recording")
        // On a mismatch the message names every START/RECOVER/GAP/HEARTBEAT/STOP row with its clocks, so a rare extra
        // count says which row it was (or, with none extra, that RideStore counted a long interval or a clock step).
        XCTAssertEqual(saved.first?.gapCount, 4, "RECOVER and GAP for each restart; rows: " + eventRows(id))
        // A second relaunch call in the same process is the same plan, and still one connection.
        third.model.restoration.relaunched(restored: [scooter.peripheralID!])
        settle(third) { third.model.restoration.relaunches == 2 }
        third.clock.advance(1_000)
        XCTAssertEqual(third.transports.count, 1)
    }

    func testTheHubMakesOneCentralPerProcess() {
        let hub = BluetoothHub()
        let before = BluetoothHub.centralsMade
        hub.start()
        hub.start()
        hub.startAtLaunch()
        XCTAssertEqual(BluetoothHub.centralsMade - before, 1)
    }

    /// The launch order: VoltApp.init runs the backup restore's own recovery first (AppBackupHost.launch, before any
    /// store opens), then makes the model; only then does the app delegate make the one central, so a relaunch that
    /// arrives while a restore was mid-way meets the recovered data. With no model (recovery needs the owner), no
    /// central is made and nothing is restored.
    func testTheAppDelegateMakesNoCentralWithoutAModelOrARecoveredRestore() {
        let kept = VoltAppDelegate.model, keptRecovered = VoltAppDelegate.recovered
        defer { VoltAppDelegate.model = kept; VoltAppDelegate.recovered = keptRecovered }
        let before = BluetoothHub.centralsMade
        VoltAppDelegate.model = nil
        XCTAssertTrue(VoltAppDelegate().application(UIApplication.shared, didFinishLaunchingWithOptions: [.bluetoothCentrals: ["x"]]))
        // A restore interrupted mid-way whose recovery needs the owner: the stores stay closed, nothing is restored.
        let p = process()
        VoltAppDelegate.model = p.model
        VoltAppDelegate.recovered = { false }
        XCTAssertTrue(VoltAppDelegate().application(UIApplication.shared, didFinishLaunchingWithOptions: [.bluetoothCentrals: ["x"]]))
        XCTAssertEqual(BluetoothHub.centralsMade, before)
        XCTAssertNil(p.model.bluetooth.onRestored, "startAtLaunch never ran (it sets the relaunch handler)")
        // Recovered: the handler is set (the central itself waits for Bluetooth to be allowed).
        VoltAppDelegate.recovered = { true }
        XCTAssertTrue(VoltAppDelegate().application(UIApplication.shared, didFinishLaunchingWithOptions: nil))
        XCTAssertNotNil(p.model.bluetooth.onRestored)
    }

    /// DEBUG: iOS relaunches with no arguments, so the wake log's own carry over to a background launch; the hold and the
    /// kill switch never do, and a foreground launch without them clears them.
    func testTheWakeLogArgumentsCarryIntoABackgroundRelaunchButNotTheHoldOrTheKill() {
        let given = ["Volt", "-VoltWakeLog", "-VoltWakeHold", "-VoltWakeQuiet", "40", "-VoltRestoreKill", "30"]
        XCTAssertEqual(RestorationDebug.wakeArguments(given, background: false, defaults: settings), given)
        let relaunch = RestorationDebug.wakeArguments(["Volt"], background: true, defaults: settings)
        XCTAssertEqual(relaunch, ["-VoltWakeLog", "-VoltWakeQuiet", "40"])
        XCTAssertFalse(WakeLogOptions.parse(relaunch).hold)
        XCTAssertEqual(RestorationDebug.wakeArguments(["Volt"], background: false, defaults: settings), ["Volt"])
        XCTAssertEqual(RestorationDebug.wakeArguments(["Volt"], background: true, defaults: settings), ["Volt"], "cleared by a plain launch")
    }

    // MARK: #732's review follow-ups

    /// Holds the rides queue (so the relaunch's library open waits) until the returned gate is opened.
    private func holdLibrary(_ p: Process) -> DispatchSemaphore {
        let gate = DispatchSemaphore(value: 0)
        p.model.rides.queue.async { gate.wait() }
        return gate
    }

    /// F01: Volt brought to the front while the library opens isn't then treated as out of sight: no ten-second stop.
    func testTheRiderOpeningVoltDuringTheOpenKeepsTheLinkOnScreen() throws {
        let first = process()
        let p = process(startMs: first.clock.nowMs + 20_000)
        let gate = holdLibrary(p)
        p.model.restoration.relaunched(restored: [scooter.peripheralID!])
        p.model.restoration.isBackground = { false } // the rider opens Volt now
        p.model.appVisible(true)
        gate.signal()
        settle(p) { p.model.restoration.lastPlan != nil }
        p.clock.advance(3_000)
        XCTAssertEqual(p.model.connection?.phase, .ready)
        p.clock.advance(15_000)
        XCTAssertEqual(p.model.connection?.phase, .ready, "on screen: no ten-second stop")
        XCTAssertNotEqual(p.model.connection?.pausedInBackground, true)
    }

    /// F03: the rider's Disconnect or Cancel while the library opens wins over the relaunch's connect.
    func testARiderDisconnectDuringTheOpenSkipsTheRelaunchsConnect() throws {
        let first = process()
        let p = process(startMs: first.clock.nowMs + 20_000)
        let gate = holdLibrary(p)
        p.model.restoration.relaunched(restored: [scooter.peripheralID!])
        p.model.restoration.isBackground = { false }
        p.model.appVisible(true) // auto_connect: the connection starts on screen
        let c = try XCTUnwrap(p.model.connection)
        p.model.disconnect() // ...and the rider cancels it
        XCTAssertEqual(c.phase, .closed)
        gate.signal()
        settle(p) { p.model.restoration.lastPlan != nil }
        p.clock.advance(3_000)
        XCTAssertEqual(p.model.restoration.lastPlan?.connect, true, "the plan would connect")
        XCTAssertEqual(c.phase, .closed, "the rider's cancel stands")
    }

    /// F05: a recent-rides load asked while the relaunch's library open runs (without one) happens when it's done.
    func testARecentRidesLoadAskedDuringTheOpenIsKept() throws {
        let p = process()
        let gate = holdLibrary(p)
        p.model.restoration.relaunched(restored: [])
        p.model.rides.open() // the Ride page appears
        XCTAssertEqual(p.model.rides.history, .loading)
        gate.signal()
        settle(p) { p.model.rides.history == .loaded }
        XCTAssertEqual(p.model.rides.history, .loaded)
    }

    /// F02: the rider's manual stop holds auto-record; a relaunch that takes back that scooter's connection keeps the
    /// hold, a relaunch without it (or a plain launch) doesn't.
    func testTheRidersAutoRecordHoldSurvivesARelaunchOnItsConnection() throws {
        let first = try recordingProcess()
        XCTAssertEqual(first.model.rides.stop(), .stopped)
        settle(first)
        XCTAssertTrue(first.model.rides.autoStartPolicy.recordHeld)
        XCTAssertEqual(settings.string(forKey: RideController.riderHoldKey), scooter.id.uuidString,
                       "kept with its scooter (trace: \(first.model.rides.holdTrace))")
        let id = scooter.peripheralID!
        let p = relaunch(after: first, restored: [id], linked: [id])
        XCTAssertTrue(p.model.rides.autoStartPolicy.recordHeld, "the same connection, still linked: still held")
        // Nothing restored (a policy connect): a new connection, no hold, and the kept one is gone.
        let q = relaunch(after: p, restored: [])
        XCTAssertFalse(q.model.rides.autoStartPolicy.recordHeld)
        XCTAssertNil(settings.string(forKey: RideController.riderHoldKey))
    }

    /// The rider's stop keys its hold with the scooter even when no link change has been seen since the library opened
    /// (a recovered ride stopped at once, before the scooter connects): the key once came from the last link change only.
    func testAStopBeforeAnyLinkChangeStillKeysTheHold() throws {
        let first = try recordingProcess()
        let id = try XCTUnwrap(first.model.rides.active?.id)
        // Volt opened again by the rider (not for Bluetooth): the ride is recovered, the scooter not connected yet.
        let p = process(startMs: first.clock.nowMs + 5_000)
        p.model.rides.open()
        settle(p) { p.model.rides.storageReady }
        XCTAssertEqual(p.model.rides.active?.id, id, "recovered")
        XCTAssertNil(p.model.connection, "no link change yet")
        XCTAssertEqual(p.model.rides.stop(), .stopped)
        settle(p)
        XCTAssertEqual(settings.string(forKey: RideController.riderHoldKey), scooter.id.uuidString,
                       "kept with its scooter (trace: \(p.model.rides.holdTrace))")
    }

    /// #733 F01: a relaunch for a pending connect (restored, not linked) is a new connection: the next ride auto-records.
    func testAPendingConnectRelaunchDoesNotRestoreTheRidersHold() throws {
        let first = try recordingProcess()
        XCTAssertEqual(first.model.rides.stop(), .stopped)
        settle(first)
        // The hold and its key are written inside stop() (RideRecorder.stop -> riderStoppedRecording -> recordHoldChanged),
        // so no wait helps them. A CI run once saw the key missing here (run 47315185698): recordHeld tells which way.
        // The trace names each change of the rider's hold, the scooter its key was written for and how many link
        // looks the queue had seen ("held:no-profile pubs:0" was a stop before any link look: testAStopBeforeAny...).
        // recordHeld alone doesn't tell: a failed automatic start holds too.
        XCTAssertTrue(first.model.rides.autoStartPolicy.recordHeld, "the rider's stop holds auto-record")
        XCTAssertEqual(settings.string(forKey: RideController.riderHoldKey), scooter.id.uuidString,
                       "kept with its scooter (held: \(first.model.rides.autoStartPolicy.recordHeld), trace: \(first.model.rides.holdTrace))")
        let p = relaunch(after: first, restored: [scooter.peripheralID!], linked: [])
        XCTAssertEqual(p.model.restoration.lastPlan?.adopt, scooter.peripheralID, "taken back as a pending connect")
        XCTAssertFalse(p.model.rides.autoStartPolicy.recordHeld, "a pending connect is a new connection")
        XCTAssertNil(settings.string(forKey: RideController.riderHoldKey), "forgotten, not kept for a later relaunch")
    }
}
