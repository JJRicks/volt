// Telemetry refresh (Android's poll_interval_ms, My scooters › Connection & recording): BleController.pollTick sends
// the status read (0x70) at every tick and the battery reads (ReadPolicy.periodicBattery) once
//   now() - lastBatteryPollMs >= (recording ? 2000 : Math.max(2000, Math.min(10000, getInt("poll_interval_ms", 2000))))
// reading the setting at every tick, so a change applies at the next one. MoreScreen.telemetryRate offers 2000, 5000 and
// 10000 (selected: the one equal to the stored value, else the first) and saves with putInt at once; the row shows
// Fmt.integer(stored / 1000) + " s". The setting is in BackupRegistry's app preferences.
import XCTest
@testable import VoltKit

final class TelemetryRefreshTests: XCTestCase {
    private var suite: String!
    private var defaults: UserDefaults!

    override func setUp() {
        suite = "volt-refresh-tests-" + UUID().uuidString
        defaults = UserDefaults(suiteName: suite)!
    }
    override func tearDown() { defaults.removePersistentDomain(forName: suite) }

    func testAndroidsKeyDefaultAndChoices() {
        XCTAssertEqual(PrefsRegistry.App.pollIntervalMs.name, "poll_interval_ms")
        XCTAssertEqual(ConnectionSettings.refreshMs(defaults), 2000, "getInt(\"poll_interval_ms\", 2000)")
        XCTAssertEqual(ConnectionSettings.refreshChoicesMs, [2000, 5000, 10000])
        ConnectionSettings.setRefreshMs(defaults, 5000)
        XCTAssertEqual(defaults.object(forKey: "poll_interval_ms") as? Int, 5000, "saved under Android's own key")
        XCTAssertEqual(ConnectionSettings.refreshMs(defaults), 5000)
        XCTAssertEqual(ConnectionSettings.refreshChoice(2000), 0)
        XCTAssertEqual(ConnectionSettings.refreshChoice(5000), 1)
        XCTAssertEqual(ConnectionSettings.refreshChoice(10000), 2)
        XCTAssertEqual(ConnectionSettings.refreshChoice(3000), 0, "no equal choice: the first is selected")
    }

    func testTheRowsValueAndTheDialogsWords() {
        XCTAssertEqual(ConnectionSettings.refreshValue(2000), "2 s")
        XCTAssertEqual(ConnectionSettings.refreshValue(5000), "5 s")
        XCTAssertEqual(ConnectionSettings.refreshValue(10000), "10 s")
        XCTAssertEqual(ConnectionSettings.refreshValue(2500), "2 s", "integer division, as Java's")
        XCTAssertEqual(ConnectionWords.refresh, "Telemetry refresh")
        XCTAssertEqual(ConnectionWords.refreshRides, "Rides always 2 s")
        XCTAssertEqual(ConnectionWords.refreshChoices, ["2 seconds", "5 seconds", "10 seconds"])
    }

    func testTheBatteryIntervalForEachChoiceAndWhileRecording() {
        for (stored, expected) in [(2000, 2000), (5000, 5000), (10000, 10000), (0, 2000), (1000, 2000), (3000, 3000), (60000, 10000)] {
            XCTAssertEqual(ConnectionSettings.batteryReadIntervalMs(storedMs: stored, recording: false), Int64(expected), "\(stored)")
            XCTAssertEqual(ConnectionSettings.batteryReadIntervalMs(storedMs: stored, recording: true), 2000, "recording: always 2 s")
        }
    }

    // MARK: the session's poll

    /// An open session on a simulated UT5 MAX whose battery reads wait `interval()`; returns each poll's second (since
    /// the session opened) with whether its battery reads went out.
    private func polls(seconds: Int, interval: @escaping () -> Int64, change: ((Int) -> Void)? = nil) -> [(Int, Bool)] {
        let clock = ManualScheduler()
        let scooter = SimulatedScooter(owner: testOwner, style: .aes, scheduler: clock)
        let session = Session(owner: OwnerIdentity(hex: testOwner)!, expectedSerial: nil, advertisedPid: "2538", link: scooter, scheduler: clock)
        session.batteryReadIntervalMs = interval
        scooter.session = session
        session.linkReady()
        clock.advance(1_500)
        XCTAssertEqual(session.state, .ready)
        var out: [(Int, Bool)] = []
        var seen = scooter.written.count
        for second in 1...seconds {
            change?(second)
            clock.advance(1_000)
            let fresh = scooter.written.dropFirst(seen).compactMap { f -> ReadCommand? in if case .read(let c) = f.kind { return c } else { return nil } }
            seen = scooter.written.count
            if fresh.contains(.vehicle) { out.append((second, fresh.contains(.battery))) }
        }
        return out
    }

    func testTheStatusPollStaysEveryTwoSecondsAndTheBatteryReadsFollowTheChoice() {
        for (ms, every) in [(Int64(2000), 1), (5000, 3), (10000, 5)] {
            let ticks = polls(seconds: 40, interval: { ms })
            XCTAssertEqual(ticks.count, 20, "the status read goes out every 2 s whatever the choice (\(ms))")
            let battery = ticks.filter(\.1).count
            // A tick every 2 s: with 5 s the reads go at the first tick at least 5 s on (every third, 6 s), with 10 s
            // every fifth (10 s), as Android's tick-driven check.
            XCTAssertEqual(battery, (20 + every - 1) / every, "\(ms): \(ticks)")
            let gaps = zip(ticks.filter(\.1).dropFirst(), ticks.filter(\.1)).map { $0.0 - $1.0 }
            XCTAssertTrue(gaps.allSatisfy { $0 == 2 * every }, "\(ms): \(gaps)")
        }
    }

    func testAChangeAppliesAtTheNextTick() {
        var interval: Int64 = 10_000
        let ticks = polls(seconds: 40, interval: { interval }, change: { second in if second == 21 { interval = 2000 } })
        let before = ticks.filter { $0.0 <= 20 && $0.1 }.count, after = ticks.filter { $0.0 > 22 && $0.1 }.count
        XCTAssertEqual(before, 2, "10 s: two battery reads in the first 20 s")
        XCTAssertEqual(after, ticks.filter { $0.0 > 22 }.count, "2 s from the next tick on: every tick reads the battery")
    }

    /// #742 F07: BleController judges the interval on elapsedRealtime, which counts time asleep: after the phone sleeps
    /// past the interval, the first tick on waking reads the battery.
    func testTimeAsleepCountsTowardTheBatteryInterval() {
        let clock = ManualScheduler()
        let scooter = SimulatedScooter(owner: testOwner, style: .aes, scheduler: clock)
        let session = Session(owner: OwnerIdentity(hex: testOwner)!, expectedSerial: nil, advertisedPid: "2538", link: scooter, scheduler: clock)
        session.batteryReadIntervalMs = { 10_000 }
        scooter.session = session
        session.linkReady()
        clock.advance(4_500) // open, and the first poll tick (it reads the battery)
        XCTAssertEqual(session.state, .ready)
        func batteryReads() -> Int { scooter.written.filter { if case .read(.battery) = $0.kind { return true } else { return false } }.count }
        clock.advance(2_000) // a tick 2 s on: not yet due
        let before = batteryReads()
        clock.sleep(20_000) // the phone sleeps: the awake clock stands still
        clock.advance(1_000) // the overdue tick on waking
        XCTAssertEqual(batteryReads(), before + 1, "20 s asleep count toward the 10 s interval")
        XCTAssertEqual(session.state, .ready, "the silence watchdog still counts awake time only")
    }

    func testNoIntervalSetKeepsEveryTick() {
        let clock = ManualScheduler()
        let scooter = SimulatedScooter(owner: testOwner, style: .aes, scheduler: clock)
        let session = Session(owner: OwnerIdentity(hex: testOwner)!, expectedSerial: nil, advertisedPid: "2538", link: scooter, scheduler: clock)
        XCTAssertNil(session.batteryReadIntervalMs)
        scooter.session = session
        session.linkReady()
        clock.advance(21_500)
        let reads = scooter.written.compactMap { f -> ReadCommand? in if case .read(let c) = f.kind { return c } else { return nil } }
        XCTAssertGreaterThanOrEqual(reads.filter { $0 == .battery }.count, 10, "the simulation's session: every tick, as before")
    }
}

// MARK: a backup carries it (BackupRegistry: add(app, "poll_interval_ms", Integer.class, PREFERENCES))

extension AppBackupStoresTests {
    func testTelemetryRefreshRoundTripsThroughABackup() throws {
        try XCTSkipUnless(hasBackupCrypto, "The Linux test build has no backup encryption")
        let p = try phone("refresh-source")
        let prepared = try staged(p)
        try AppBackup.apply(p.storage, try AppBackup.plan(p.storage, prepared, BackupArchive.CATEGORIES, replace: false, chosen: try suggested(p, prepared)))
        ConnectionSettings.setRefreshMs(p.defaults, 10000)
        XCTAssertEqual(try p.storage.preferences()["app_settings"]?["poll_interval_ms"], .int(10000))
        let file = scratch.appendingPathComponent("refresh.voltbackup")
        try AppBackup.write(p.storage, to: file, password: "a long backup password", categories: BackupArchive.CATEGORIES,
                            now: Date(timeIntervalSince1970: 1_800_000_000))
        let q = try phone("refresh-second")
        XCTAssertEqual(ConnectionSettings.refreshMs(q.defaults), 2000)
        let again = try AppBackup.stage(q.storage, file: file, password: "a long backup password")
        try AppBackup.apply(q.storage, try AppBackup.plan(q.storage, again, BackupArchive.CATEGORIES, replace: false, chosen: try suggested(q, again)))
        XCTAssertEqual(ConnectionSettings.refreshMs(q.defaults), 10000, "restored under Android's key")
    }
}
