// Android's rule for keeping the connection out of sight (ScooterService.applyVisibility, backgroundStop and
// applyWorkPolicy, BleController.suspend), against a simulated scooter on a ManualScheduler: leaving with no reason
// and Background connection off ends the link after ten seconds; the setting or a reason keeps it; coming back
// reconnects with auto_connect on and not with it off. Then what Home keeps: the last readings through Cancel,
// Disconnect and the pause, the waiting connection when Connect is tapped with Bluetooth off, and a stop's note
// through the automatic reconnect until it is dismissed.

import XCTest
import VoltKit
@testable import Volt

/// ProtocolTest's identity (tests/ProtocolTest.java); no other key material appears in these tests.
private let testKey = "860012345678"

/// A saved scooter's Bluetooth stand-in: a SimulatedScooter answers each open, unless Bluetooth is off.
private final class SimScooterTransport: ConnectionTransport {
    weak var events: TransportEvents?
    let scheduler: ManualScheduler
    var candidate: ScooterCandidate?
    var advertisedPid: String? = "25382"
    var bluetoothOff = false
    var serial = "N2538000US0000001"
    /// Adjusts each new scooter's replies.
    var configure: ((SimulatedScooter) -> Void)?
    private(set) var scooter: SimulatedScooter?
    private(set) var opens = 0
    private(set) var shutdowns = 0

    init(scheduler: ManualScheduler, candidate: ScooterCandidate?) {
        self.scheduler = scheduler
        self.candidate = candidate
    }

    var link: ScooterLink { scooter! }
    var isSimulated: Bool { false }

    func open() {
        opens += 1
        if bluetoothOff { events?.transportUnavailable(.off); return }
        scooter = SimulatedScooter(owner: testKey, style: .aes, serial: serial, scheduler: scheduler)
        configure?(scooter!)
        events?.transportConnecting()
        scheduler.after(100) { [weak self] in self?.events?.transportReady() }
    }

    func attach(_ session: Session) { scooter?.session = session }
    func shutdown() { shutdowns += 1; scooter?.close() }
}

final class BackgroundConnectionTests: XCTestCase {
    private var suite: String!
    private var settings: UserDefaults!
    private var clock: ManualScheduler!
    private var transport: SimScooterTransport!
    private var model: AppModel!
    private var scooter: SavedScooter!
    private var storage: InMemoryScooterListStorage!
    private var secrets: InMemorySecretBackend!

    override func setUp() {
        suite = "volt-background-tests-\(UUID().uuidString)"
        settings = UserDefaults(suiteName: suite)!
        clock = ManualScheduler()
        storage = InMemoryScooterListStorage()
        secrets = InMemorySecretBackend()
        model = makeModel()
        scooter = SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:01", advertisedPid: "25382")
        model.store.put(scooter)
        try? model.keys.save(testKey, for: scooter.id)
    }

    /// A model over this test's saved list, Keychain and settings (a relaunch reads the same ones).
    private func makeModel() -> AppModel {
        let m = AppModel(storage: storage, secrets: secrets, settings: settings,
                         makeScheduler: { [unowned self] in self.clock }, policyClock: clock)
        historyOffIfListed(m)
        m.makeTransport = { [unowned self] _, _ in
            let t = SimScooterTransport(scheduler: self.clock, candidate: ScooterCandidate(peripheralID: self.scooter.peripheralID!))
            self.transport = t
            return t
        }
        return m
    }

    override func tearDown() { settings.removePersistentDomain(forName: suite) }

    /// Lets the ride library finish opening (scooter changes wait for it, as Android's wait for its service).
    private func ridesOpened() {
        let end = Date().addingTimeInterval(30)
        while model.rides.opening_ && Date() < end { model.rides.drain(); RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    }

    /// Opens Volt (the scene becomes active) and lets the scooter answer.
    private func openAndConnect() throws -> ScooterConnection {
        model.appVisible(true)
        ridesOpened()
        clock.advance(3_000)
        let c = try XCTUnwrap(model.connection)
        XCTAssertEqual(c.phase, .ready)
        XCTAssertEqual(c.readings.batteryPercent, 67)
        return c
    }

    func testTheSettingIsOffByDefaultUnderAndroidsName() {
        XCTAssertEqual(AppModel.backgroundConnectionKey, "background_connection")
        XCTAssertNil(settings.object(forKey: "background_connection"))
        XCTAssertFalse(model.backgroundConnection, "Android: settings.getBoolean(BACKGROUND_CONNECTION, false)")
        model.backgroundConnection = true
        XCTAssertEqual(settings.object(forKey: "background_connection") as? Bool, true)
    }

    func testLeavingWithNoReasonEndsTheLinkAfterTenSeconds() throws {
        let c = try openAndConnect()
        model.appVisible(false)
        clock.advance(9_999)
        XCTAssertEqual(c.phase, .ready, "Android waits ten seconds (backgroundDeadlineMs)")
        clock.advance(1)
        XCTAssertEqual(c.phase, .closed, "BleController.suspend: the link ends")
        XCTAssertTrue(c.pausedInBackground)
        XCTAssertEqual(transport.shutdowns, 1)
        XCTAssertTrue(model.connection === c, "Home keeps the connection and its last readings")
        XCTAssertEqual(c.readings.batteryPercent, 67)
        XCTAssertFalse(c.readings.voltage.live, "dimmed as last known")
        let state = DashboardState(c)
        XCTAssertEqual(state.status, L.pausedInBackground)
        XCTAssertTrue(state.statusLine.hasPrefix("Paused in background · last seen "), state.statusLine)
        XCTAssertTrue(state.canConnect)
        // Nothing reconnects out of sight.
        clock.advance(60_000)
        XCTAssertEqual(c.phase, .closed)
        XCTAssertEqual(transport.opens, 1)
    }

    func testComingBackWithinTheTenSecondsKeepsTheSameLink() throws {
        let c = try openAndConnect()
        model.appVisible(false)
        clock.advance(9_000)
        model.appVisible(true)
        clock.advance(30_000)
        XCTAssertEqual(c.phase, .ready)
        XCTAssertEqual(transport.opens, 1)
        XCTAssertEqual(transport.shutdowns, 0)
    }

    func testLeavingWithTheSettingOnKeepsTheLink() throws {
        model.backgroundConnection = true
        let c = try openAndConnect()
        model.appVisible(false)
        clock.advance(120_000)
        XCTAssertEqual(c.phase, .ready)
        XCTAssertEqual(transport.shutdowns, 0)
    }

    func testTurningTheSettingOnWhileAStopIsPendingCancelsIt() throws {
        let c = try openAndConnect()
        model.appVisible(false)
        clock.advance(5_000)
        model.backgroundConnection = true
        clock.advance(60_000)
        XCTAssertEqual(c.phase, .ready)
    }

    func testLeavingWithAReasonKeepsTheLink() throws {
        for reasons in [WorkReasons(recording: true), WorkReasons(chargeRecording: true), WorkReasons(holding: true),
                        WorkReasons(chargeAlertHold: true), WorkReasons(chargeLiveHold: true), WorkReasons(phoneSaving: true)] {
            setUp()
            model.workReasonsSource = { reasons }
            let c = try openAndConnect()
            model.appVisible(false)
            clock.advance(120_000)
            XCTAssertEqual(c.phase, .ready, "\(reasons)")
            tearDown()
        }
    }

    func testAReasonEndingOutOfSightEndsTheLinkAtOnce() throws {
        var reasons = WorkReasons(recording: true)
        model.workReasonsSource = { reasons }
        let c = try openAndConnect()
        model.appVisible(false)
        clock.advance(60_000)
        XCTAssertEqual(c.phase, .ready)
        reasons = .none
        model.applyWorkPolicy()
        XCTAssertEqual(c.phase, .closed, "applyWorkPolicy: !workAllowed() → stopIdleWork()")
    }

    func testComingBackReconnectsWithAutoConnectOn() throws {
        let c = try openAndConnect()
        model.appVisible(false)
        clock.advance(10_000)
        XCTAssertEqual(c.phase, .closed)
        model.appVisible(true)
        XCTAssertEqual(c.phase, .connecting, "a fresh attempt, as connectLast's")
        XCTAssertFalse(c.pausedInBackground)
        XCTAssertEqual(c.readings.batteryPercent, 67, "the last readings stay until the new session opens")
        clock.advance(3_000)
        XCTAssertEqual(c.phase, .ready)
        XCTAssertTrue(model.connection === c)
        XCTAssertEqual(transport.opens, 2)
    }

    func testComingBackDoesntReconnectWithAutoConnectOff() throws {
        let c = try openAndConnect()
        model.autoConnect = false
        model.appVisible(false)
        clock.advance(10_000)
        model.appVisible(true)
        clock.advance(3_000)
        XCTAssertEqual(c.phase, .closed)
        XCTAssertEqual(transport.opens, 1)
        XCTAssertEqual(DashboardState(c).status, L.pausedInBackground)
    }

    func testIOSEndingTheBackgroundTimeEarlyEndsTheLinkThen() throws {
        var expire: (() -> Void)?
        var released = 0
        model.holdBackgroundTime = { expired in expire = expired; return { released += 1 } }
        let c = try openAndConnect()
        model.appVisible(false)
        clock.advance(4_000)
        XCTAssertEqual(c.phase, .ready)
        expire?()
        XCTAssertEqual(c.phase, .closed, "not late: iOS is about to suspend Volt")
        XCTAssertEqual(released, 1)
        clock.advance(10_000)
        XCTAssertEqual(c.phase, .closed)
    }

    func testComingBackReleasesTheBackgroundTime() throws {
        var released = 0
        model.holdBackgroundTime = { _ in { released += 1 } }
        _ = try openAndConnect()
        model.appVisible(false)
        model.appVisible(true)
        XCTAssertEqual(released, 1)
    }

    func testTheSimulationIsLeftAlone() {
        model.appVisible(true)
        ridesOpened()
        let sim = model.startSimulation()
        clock.advance(3_000)
        model.appVisible(false)
        clock.advance(20_000)
        XCTAssertNotEqual(sim.phase, .closed, "Android's suspend leaves the simulation")
    }

    // MARK: what Home keeps

    func testDisconnectKeepsTheLastReadingsAndConnectReusesThem() throws {
        let c = try openAndConnect()
        model.disconnect()
        XCTAssertTrue(model.connection === c)
        XCTAssertEqual(c.phase, .closed)
        XCTAssertFalse(c.pausedInBackground)
        let state = DashboardState(c)
        XCTAssertEqual(state.r.lock, .locked, "the last lock state stays")
        XCTAssertEqual(state.r.batteryPercent, 67)
        XCTAssertTrue(state.statusLine.hasPrefix("Disconnected · last seen "), state.statusLine)
        XCTAssertTrue(state.canConnect)
        model.connect(scooter.id)
        XCTAssertEqual(c.phase, .connecting)
        clock.advance(3_000)
        XCTAssertEqual(c.phase, .ready)
    }

    func testCancelKeepsTheLastReadings() throws {
        let c = try openAndConnect()
        transport.scooter?.close() // the scooter goes away: Home reconnects
        clock.advance(500)
        model.disconnect() // Cancel
        XCTAssertEqual(c.phase, .closed)
        XCTAssertEqual(c.readings.batteryPercent, 67)
        XCTAssertEqual(c.readings.lock, .locked)
    }

    func testConnectWhileBluetoothIsOffKeepsTheWaitingConnection() throws {
        let c = try openAndConnect()
        transport.bluetoothOff = true
        c.transportUnavailable(.off)
        XCTAssertEqual(c.phase, .waitingForBluetooth(.off))
        let opens = transport.opens
        let state = DashboardState(c)
        XCTAssertTrue(state.canConnect)
        // Home's Connect (DashboardContent.retry): the same connection asks again.
        c.retryWaiting()
        XCTAssertTrue(model.connection === c)
        XCTAssertEqual(transport.opens, opens + 1)
        XCTAssertEqual(c.phase, .waitingForBluetooth(.off))
        XCTAssertEqual(c.readings.batteryPercent, 67, "the last readings stay")
        XCTAssertNotNil(c.lastSeen)
    }

    func testAStopsNoteStaysThroughTheAutomaticReconnectUntilDismissed() throws {
        // Another scooter answers at the saved one's place: no key, and a note.
        model.makeTransport = { [unowned self] _, _ in
            let t = SimScooterTransport(scheduler: self.clock, candidate: ScooterCandidate(peripheralID: UUID()))
            self.transport = t
            return t
        }
        model.appVisible(true)
        clock.advance(3_000)
        let c = try XCTUnwrap(model.connection)
        XCTAssertEqual(c.phase, .stopped(L.notThisScooter))
        // The right scooter comes back, and Volt is reopened: the automatic reconnect connects…
        transport.candidate = ScooterCandidate(peripheralID: scooter.peripheralID!)
        model.appVisible(false)
        model.appVisible(true)
        clock.advance(3_000)
        XCTAssertEqual(c.phase, .ready)
        // …and the note stays until the owner dismisses it.
        XCTAssertEqual(DashboardState(c).heldNote, L.notThisScooter)
        c.dismissNote()
        XCTAssertNil(DashboardState(c).heldNote)
    }

    func testTheNoteIsntShownTwiceWhileTheStopShows() throws {
        model.makeTransport = { [unowned self] _, _ in
            SimScooterTransport(scheduler: self.clock, candidate: ScooterCandidate(peripheralID: UUID()))
        }
        model.appVisible(true)
        clock.advance(3_000)
        let state = DashboardState(try XCTUnwrap(model.connection))
        XCTAssertEqual(state.stoppedReason, L.notThisScooter)
        XCTAssertNil(state.heldNote)
        XCTAssertEqual(state.homeNote?.text, L.notThisScooter, "Home says why it stopped (#767 r1 F02)")
    }

    // MARK: the readings history (Android's TelemetryHistory, fed as ScooterService.observeTelemetry feeds it)

    /// A connection's readings go into the history while connected, the latest snapshot at once and the timelines by
    /// key; the link's end writes what's pending. With Data & history's switch off, only the latest snapshot is kept.
    func testConnectedReadingsGoIntoTheHistory() throws {
        model.appVisible(true)
        clock.advance(3_000)
        XCTAssertEqual(model.connection?.phase, .ready)
        clock.advance(30_000)
        model.connection?.close()
        let id = scooter.id.uuidString
        let keys = expectation(description: "recorded keys")
        var recorded: [String] = []
        model.history.recordedKeys(id) { recorded = $0; keys.fulfill() }
        let latest = expectation(description: "latest")
        var snapshot = HistorySnapshot.empty
        model.history.load(id) { snapshot = $0; latest.fulfill() }
        wait(for: [keys, latest], timeout: 30)
        XCTAssertTrue(recorded.contains("battery_percent"), "timelines for the connection's numeric readings: \(recorded)")
        XCTAssertNotNil(snapshot.readings["battery_percent"]?.number)
        XCTAssertGreaterThan(snapshot.capturedWallMs, 0)

        // The switch off: a second scooter's connection keeps its latest snapshot and no timeline.
        Prefs(UserDefaultsPrefStorage(settings)).set(PrefsRegistry.App.historyEnabled, false)
        let other = SavedScooter(peripheralID: scooter.peripheralID, hardwareAddress: "02:00:00:00:00:01", advertisedPid: "25382")
        model.store.remove(scooter.id)
        model.store.put(other)
        try model.keys.save(testKey, for: other.id)
        // A change of scooter waits for the ride library's first open (real queues): on a slow machine it may not have
        // finished yet (seen on CI), and connect would refuse.
        let deadline = Date().addingTimeInterval(30)
        while model.rides.awaitingLibrary && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertNotNil(model.connect(other.id))
        clock.advance(3_000)
        XCTAssertEqual(model.connection?.phase, .ready)
        clock.advance(30_000)
        model.connection?.close()
        let off = expectation(description: "off")
        var offKeys: [String] = ["x"], offSnapshot = HistorySnapshot.empty
        model.history.recordedKeys(other.id.uuidString) { offKeys = $0 }
        model.history.load(other.id.uuidString) { offSnapshot = $0; off.fulfill() }
        wait(for: [off], timeout: 30)
        XCTAssertEqual(offKeys, [])
        XCTAssertNotNil(offSnapshot.readings["battery_percent"])
    }

    // MARK: Back up & restore stops the model under it (#724 review 2)

    /// Android stops its service for BackupActivity's whole life. While the page is up, locking and unlocking the phone
    /// or switching apps (during a restore, or after it and before Close Volt) connects to nothing and writes nothing.
    func testTheBackupPageStopsTheModelUntilItIsReplaced() throws {
        var transports = 0
        model.makeTransport = { [unowned self] _, _ in
            transports += 1
            let t = SimScooterTransport(scheduler: self.clock, candidate: ScooterCandidate(peripheralID: self.scooter.peripheralID!))
            self.transport = t
            return t
        }
        model.appVisible(true)
        clock.advance(3_000)
        XCTAssertEqual(model.connection?.phase, .ready)
        let opened = transports
        model.stopForBackup()
        XCTAssertNil(model.connection, "the page's opening ends the connection")
        let kept = NSDictionary(dictionary: settings.dictionaryRepresentation())
        let list = storage.load()
        for _ in 0..<2 {
            model.appVisible(false)
            clock.advance(30_000)
            model.appVisible(true)
            clock.advance(3_000)
        }
        XCTAssertNil(model.connection, "no reconnect while the page is up")
        XCTAssertNil(model.connect(scooter.id))
        XCTAssertNil(model.autoConnectOnOpen())
        XCTAssertEqual(transports, opened, "nothing sent")
        XCTAssertEqual(NSDictionary(dictionary: settings.dictionaryRepresentation()), kept, "no setting written")
        XCTAssertEqual(storage.load(), list, "the scooter list untouched")
        XCTAssertTrue(MaintenanceJob.paused, "no background maintenance check meanwhile")
        // #724 r2: no replan or reminder write on a clock or zone change (F01), no background refresh asked for or
        // cancelled under the next model (F03), and a tap waits for the next model (F04).
        XCTAssertTrue(model.notices.observers.isEmpty)
        XCTAssertNil(model.notices.maintenance?.jobNeeded)
        model.notices.tapped(.maintenance, "scope-x")
        XCTAssertNil(model.notices.opened)
        let next = Notices(center: AppModel.makeNoticeCenter(), defaults: settings)
        XCTAssertEqual(next.opened, Notices.Opened(kind: .maintenance, scope: "scope-x"))
        XCTAssertNil(Notices.carried)
        model.dropConnection()
        XCTAssertEqual(NSDictionary(dictionary: settings.dictionaryRepresentation()), kept, "closing the page writes nothing either")
        // The rebuilt model's check runs the next background refresh (#724 review 4).
        var checks: [String] = []
        MaintenanceJob.register { done in checks.append("first"); done() }
        MaintenanceJob.register { done in checks.append("rebuilt"); done() }
        MaintenanceJob.fire()
        XCTAssertEqual(checks, ["rebuilt"])
    }

    // MARK: last-known readings across a restart (Android's TelemetryHistory "latest")

    func testTheLastReadingsSurviveARestart() throws {
        let c = try openAndConnect()
        let seen = try XCTUnwrap(c.lastSeen)
        model.disconnect()
        let relaunched = makeModel()
        relaunched.showIdle(scooter.id)
        let idle = try XCTUnwrap(relaunched.connection)
        XCTAssertEqual(idle.phase, .idle, "nothing connects by itself")
        XCTAssertEqual(idle.readings.batteryPercent, 67)
        XCTAssertEqual(idle.readings.voltage.number, "52.3")
        XCTAssertFalse(idle.readings.voltage.live, "last known, never live")
        XCTAssertEqual(idle.readings.lock, .locked)
        XCTAssertEqual(idle.lastSeen.map { Int64(($0.timeIntervalSince1970 * 1000).rounded()) },
                       Int64((seen.timeIntervalSince1970 * 1000).rounded()))
        XCTAssertTrue(DashboardState(idle).statusLine.hasPrefix("Disconnected · last seen "))
        // Connecting replaces them with the new session's own once it opens.
        relaunched.connect(scooter.id)
        clock.advance(3_000)
        XCTAssertEqual(idle.phase, .ready)
        XCTAssertTrue(idle.readings.voltage.live)
    }

    func testTheyAreKeptWhileConnectedEveryFiveSeconds() throws {
        _ = try openAndConnect()
        let store = LastKnownStore(defaults: settings)
        XCTAssertNotNil(store.load(scooter.id), "kept from the first report")
        let first = try XCTUnwrap(store.load(scooter.id)?.capturedWallMs)
        // The next write waits five seconds (persistHistory), then carries the readings that arrived meanwhile.
        clock.advance(5_000)
        let later = try XCTUnwrap(store.load(scooter.id))
        XCTAssertGreaterThanOrEqual(later.capturedWallMs, first)
        XCTAssertTrue(later.entries.contains { $0.key == "battery_percent" })
    }

    /// #738 r1 F01: clearing readings history drops Home's last readings too (Android's clearHistory drops the display
    /// cache): the one on screen now, and the kept ones a relaunch would show. Clear this scooter's and Clear all alike.
    func testClearingHistoryDropsTheLastReadings() throws {
        let c = try openAndConnect()
        model.disconnect()
        XCTAssertEqual(c.readings.batteryPercent, 67)
        XCTAssertNotNil(LastKnownStore(defaults: settings).load(scooter.id))
        let cleared = expectation(description: "cleared")
        model.clearHistory(scooter.id.uuidString) { cleared.fulfill() }
        wait(for: [cleared], timeout: 30)
        XCTAssertNil(c.readings.batteryPercent)
        XCTAssertNil(c.lastSeen)
        XCTAssertNil(LastKnownStore(defaults: settings).load(scooter.id))
        let relaunched = makeModel()
        relaunched.showIdle(scooter.id)
        XCTAssertNil(try XCTUnwrap(relaunched.connection).readings.batteryPercent, "nothing kept for a relaunch")
        // Clear all: every scooter's kept readings, saved or not.
        let other = UUID()
        LastKnownStore(defaults: settings).save(LastKnownReadings(capturedWallMs: 1_700_000_000_000, entries: [.init(key: "battery_percent", value: "40 %", number: 40, sourceCmd: 0x72)]), for: other)
        XCTAssertNotNil(LastKnownStore(defaults: settings).load(other))
        let all = expectation(description: "all")
        model.clearHistory(nil) { all.fulfill() }
        wait(for: [all], timeout: 30)
        XCTAssertNil(LastKnownStore(defaults: settings).load(other))
    }

    #if DEBUG
    /// #738 r1 F04: Data & history's renders keep their history in a folder of their own; the app's real history file
    /// is untouched by their clear and their made-up rows.
    /// #742 follow-up: the real file's bytes are not the measure. Other models write it on their own queues (this
    /// class's models among them, with the app's default folder), and under load their queued writes land while this
    /// test runs (#742 and #747 at load 100 to 300: the file grew 4 to 8 KB). So: every render model's history is a file
    /// under the render folder (its clear and its rows go there), and the real file holds no row of any render scooter.
    /// A writer of the real file runs throughout, on purpose, so the test proves it doesn't depend on a quiet file.
    func testDataRendersLeaveTheRealHistoryAlone() throws {
        let real = RideController.applicationSupport().appendingPathComponent("databases/" + TelemetryHistory.NAME)
        // Another model's history writing the real file while the renders run (the forced form of the race).
        let other = TelemetryHistory(file: real)
        let otherProfile = "volt-test-other-writer-\(UUID().uuidString)"
        var stopWriting = false
        func keepWriting(_ i: Int) {
            guard !stopWriting else { return }
            var readings = OrderedMap<HistoryReading>()
            readings.put("battery_percent", HistoryReading(key: "battery_percent", label: "battery_percent", group: "Ride", value: "50",
                                                           unit: HistoryCatalog.unitFor("battery_percent"), number: 50,
                                                           capturedWallMs: 1_764_720_000_000 + Int64(i) * 5_000, live: true))
            other.record(otherProfile, HistorySnapshot(readings: readings, features: OrderedMap(), capturedWallMs: 1_764_720_000_000 + Int64(i) * 5_000),
                         session: 1, enabled: true)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) { keepWriting(i + 1) }
        }
        keepWriting(0)
        var renderProfiles: [String] = []
        for name in ["data-storage", "data-storage-empty", "data-storage-off"] {
            let scene = try XCTUnwrap(AreaRegistry.shared.scene(named: name))
            let root = try XCTUnwrap(scene.options(name).ridesRoot, name)
            XCTAssertEqual(root, DataArea.renderRoot)
            XCTAssertTrue(root.path.hasPrefix(FileManager.default.temporaryDirectory.path))
            let m = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: settings, ridesRoot: root)
            XCTAssertTrue(m.history.file.standardizedFileURL.path.hasPrefix(root.standardizedFileURL.path), "\(name): its own file")
            XCTAssertNotEqual(m.history.file.standardizedFileURL, real.standardizedFileURL, name)
            m.store.put(SavedScooter(name: "Render", peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:09"))
            renderProfiles += m.store.scooters.map(\.id.uuidString)
            scene.prepare(name, m, Router())
            let done = expectation(description: name)
            var stored: TelemetryHistory.Storage?
            m.history.storage { stored = $0; done.fulfill() }
            wait(for: [done], timeout: 60)
            if name != "data-storage-empty" { XCTAssertGreaterThan(stored?.detailedRows ?? 0, 0, "the render's own file has its rows") }
            m.history.close()
        }
        stopWriting = true
        // The real file: none of the renders' rows, latest or timeline.
        for profile in renderProfiles {
            let looked = expectation(description: profile)
            var keys: [String] = ["?"]
            var latest: HistorySnapshot?
            other.recordedKeys(profile) { found in
                keys = found
                other.load(profile) { latest = $0; looked.fulfill() }
            }
            wait(for: [looked], timeout: 60)
            XCTAssertEqual(keys, [], "no render timeline rows in the real file")
            XCTAssertEqual(latest?.readings.count ?? -1, 0, "no render snapshot in the real file")
        }
        let cleared = expectation(description: "other writer's rows go")
        other.clear(otherProfile) { cleared.fulfill() }
        wait(for: [cleared], timeout: 60)
        other.close()
        try? FileManager.default.removeItem(at: DataArea.renderRoot)
    }
    #endif

    func testForgetDropsThem() throws {
        _ = try openAndConnect()
        model.disconnect()
        XCTAssertNotNil(LastKnownStore(defaults: settings).load(scooter.id))
        XCTAssertTrue(model.forgetAfterBackup(scooter.id))
        XCTAssertNil(LastKnownStore(defaults: settings).load(scooter.id))
    }

    func testTheSimulationKeepsNone() {
        model.autoConnect = false
        model.appVisible(true)
        model.startSimulation()
        clock.advance(3_000)
        model.disconnect()
        XCTAssertTrue(settings.dictionaryRepresentation().keys.filter { $0.hasPrefix("last_known_") }.isEmpty)
    }

    // MARK: round 1 (#704 review)

    func testTheExpiryHandlerStopsTheLinkAfterTheInactiveThenBackgroundArms() throws {
        var expire: (() -> Void)?
        model.holdBackgroundTime = { expired in expire = expired; return {} }
        let c = try openAndConnect()
        model.appVisible(false) // inactive
        model.appVisible(false) // background: arms again
        clock.advance(2_000)
        expire?()
        XCTAssertEqual(c.phase, .closed, "whatever arm took the time")
        XCTAssertTrue(c.pausedInBackground)
    }

    func testNoBackgroundTimeEndsTheLinkAtOnce() throws {
        model.holdBackgroundTime = { _ in nil }
        let c = try openAndConnect()
        model.appVisible(false)
        XCTAssertEqual(c.phase, .closed)
        XCTAssertTrue(c.pausedInBackground)
    }

    func testNoBackgroundTimeWithTheSettingOnKeepsTheLink() throws {
        model.holdBackgroundTime = { _ in nil }
        model.backgroundConnection = true
        let c = try openAndConnect()
        model.appVisible(false)
        clock.advance(60_000)
        XCTAssertEqual(c.phase, .ready)
    }

    func testPauseDoesNothingWhenNothingIsConnectedOrConnecting() throws {
        model.autoConnect = false
        model.appVisible(true)
        model.showIdle(scooter.id)
        let idle = try XCTUnwrap(model.connection)
        model.appVisible(false)
        clock.advance(10_000)
        XCTAssertEqual(idle.phase, .idle)
        XCTAssertFalse(idle.pausedInBackground)
        XCTAssertEqual(DashboardState(idle).status, L.notConnected)
    }

    func testAStoppedAttemptKeepsItsMessageThroughThePause() throws {
        model.makeTransport = { [unowned self] _, _ in
            SimScooterTransport(scheduler: self.clock, candidate: ScooterCandidate(peripheralID: UUID()))
        }
        model.appVisible(true)
        clock.advance(3_000)
        let c = try XCTUnwrap(model.connection)
        XCTAssertEqual(c.phase, .stopped(L.notThisScooter))
        model.appVisible(false)
        clock.advance(10_000)
        XCTAssertEqual(c.phase, .stopped(L.notThisScooter), "its message and Try again stay")
        XCTAssertFalse(c.pausedInBackground)
    }

    func testAnEmptySnapshotNeverReplacesAFullerOne() throws {
        let store = LastKnownStore(defaults: settings)
        _ = try openAndConnect()
        clock.advance(6_000)
        let full = try XCTUnwrap(store.load(scooter.id))
        XCTAssertTrue(full.hasReadings)
        store.save(LastKnownReadings(capturedWallMs: full.capturedWallMs + 1, entries: []), for: scooter.id)
        XCTAssertEqual(store.load(scooter.id), full)
        // A later session's readings merge over the older ones key by key (TelemetryHistory's write).
        let one = LastKnownReadings.Entry(key: "voltage_v", value: "50.0 V", number: 50, sourceCmd: 0x72)
        store.save(LastKnownReadings(capturedWallMs: full.capturedWallMs + 2, entries: [one]), for: scooter.id)
        let merged = try XCTUnwrap(store.load(scooter.id))
        XCTAssertEqual(merged.entries.first { $0.key == "voltage_v" }?.number, 50)
        XCTAssertEqual(merged.entries.first { $0.key == "battery_percent" }?.number, 67)
    }

    func testADamagedSnapshotDoesntCrashHome() throws {
        let bad = LastKnownReadings(capturedWallMs: 1_700_000_000_000, entries: [
            .init(key: "battery_percent", value: "1e100 %", number: 1e100, sourceCmd: 0x72),
            .init(key: "voltage_v", value: "huge", number: 1e300, sourceCmd: 0x72),
            .init(key: "speed_kmh", value: "12.0 km/h", number: 12, sourceCmd: 0x70),
            .init(key: "no_such_key", value: "x", number: 1, sourceCmd: 0),
        ])
        settings.set(try JSONEncoder().encode(bad), forKey: LastKnownStore.key(scooter.id))
        model.showIdle(scooter.id)
        let c = try XCTUnwrap(model.connection)
        XCTAssertNil(c.readings.batteryPercent)
        XCTAssertNil(c.readings.voltage.number)
        XCTAssertEqual(c.readings.speed.number, "12.0")
        _ = DashboardState(c)
        XCTAssertNil(DashboardReadings(telemetry: { let t = Telemetry(); t.restoreLastKnown("battery_percent", value: "x", numeric: 1e100, sourceCmd: 0x72); return t }(),
                                       nowMs: 0, linkUp: false).batteryPercent, "no trapping conversion")
    }

    /// What Home shows from one connection, live flags aside.
    private struct Shown: Equatable {
        let battery: Int?, voltage: String?, current: String?, power: String?, speed: String?, temperature: String?
        let odometer: String?, range: String?, driveMode: String?, lock: LockReading, lockCard: ControlPanel.LockBar.State
        let direction: String?, lockText: String
        init(_ c: ScooterConnection) {
            let s = DashboardState(c, units: "km", temperature: "c")
            battery = s.r.batteryPercent; voltage = s.r.voltage.number; current = s.r.current.number; power = s.r.power.number
            speed = s.r.speed.number; temperature = s.r.temperature.number; odometer = s.r.odometer.number; range = s.r.range.number
            driveMode = s.r.driveMode; lock = s.r.lock; lockCard = s.controls.lock.state; direction = s.directionNote
            lockText = s.lockText
        }
    }

    private func restoredEqualsLive(serial: String, pid: String, configure: ((SimulatedScooter) -> Void)?,
                                    after: ((SimScooterTransport) -> Void)? = nil) throws -> (live: Shown, restored: Shown) {
        var s = try XCTUnwrap(model.store.scooter(scooter.id))
        s.advertisedPid = pid
        model.store.put(s)
        scooter = s
        model.makeTransport = { [unowned self] _, _ in
            let t = SimScooterTransport(scheduler: self.clock, candidate: ScooterCandidate(peripheralID: self.scooter.peripheralID!))
            t.advertisedPid = pid
            t.serial = serial
            t.configure = configure
            self.transport = t
            return t
        }
        let c = try openAndConnect()
        after?(transport)
        clock.advance(6_000)
        let live = Shown(c)
        model.disconnect()
        let relaunched = makeModel()
        relaunched.showIdle(scooter.id)
        let idle = try XCTUnwrap(relaunched.connection)
        XCTAssertFalse(idle.readings.voltage.live)
        XCTAssertFalse(idle.controls.lock.live, "last known: no tap, no write")
        XCTAssertNil(idle.controls.lock.target)
        return (live, Shown(idle))
    }

    func testARestoredHomeEqualsTheLiveOneForAUT5Max() throws {
        let (live, restored) = try restoredEqualsLive(serial: "N2538000US0000001", pid: "25382", configure: nil)
        XCTAssertEqual(live.driveMode, "SPORT")
        XCTAssertEqual(live.lockCard, .locked)
        XCTAssertEqual(restored, live)
    }

    func testARestoredHomeEqualsTheLiveOneForAGT3Max() throws {
        let (live, restored) = try restoredEqualsLive(serial: "N2418000US0000001", pid: "24182", configure: { scooter in
            // A GT3 Max answers 0x79 with 254 and reports an unsigned current (ConnectionTests' GT3 Max).
            scooter.replies[.batteryExtra] = [0, 0, 254]
            var battery = scooter.replies[.battery]!
            battery[10] = 0x00
            scooter.replies[.battery] = battery
        }, after: { t in
            var home = [UInt8](repeating: 0, count: 19)
            home[2] = 2
            home[3] = 70
            t.scooter?.push(0x90, home)
        })
        XCTAssertEqual(live.driveMode, "DRIVE")
        XCTAssertEqual(live.direction, L.directionUnknown)
        XCTAssertEqual(restored, live)
    }

    // MARK: round 2 (#704 review)

    func testANewSessionMergesOverTheRestoredReadingsKeyByKey() throws {
        // A kept odometer: the simulated scooter never reports one (no ride report), so it stays, as last known.
        let kept = LastKnownReadings(capturedWallMs: 1_700_000_000_000, entries: [
            .init(key: "odometer_km", value: "1234.5 km", number: 1234.5, sourceCmd: 0x91),
            .init(key: "battery_percent", value: "40 %", number: 40, sourceCmd: 0x72),
        ])
        settings.set(try JSONEncoder().encode(kept), forKey: LastKnownStore.key(scooter.id))
        let c = try openAndConnect()
        XCTAssertEqual(c.readings.batteryPercent, 67, "the session's own reading wins")
        XCTAssertTrue(c.readings.batteryLive)
        XCTAssertEqual(c.readings.odometer.number, "1234.5", "kept where the session hasn't reported")
        XCTAssertFalse(c.readings.odometer.live, "last known, never live")
        // A later session keeps what the earlier ones showed, too.
        model.disconnect()
        model.connect(scooter.id)
        clock.advance(3_000)
        XCTAssertEqual(c.readings.odometer.number, "1234.5")
        XCTAssertEqual(c.readings.batteryPercent, 67)
    }

    func testEachRestoredReadingIsBoundedByWhatItIs() throws {
        let kept = LastKnownReadings(capturedWallMs: 1_700_000_000_000, entries: [
            .init(key: "scheduled_charge_time_raw", value: "1800000000 (raw)", number: 1.8e9, sourceCmd: 0x70),
            .init(key: "charge_limit_percent", value: "120 %", number: 120, sourceCmd: 0x70),
            .init(key: "voltage_v", value: "huge", number: 1e12, sourceCmd: 0x72),
        ])
        let t = kept.telemetry()
        XCTAssertEqual(t.number("scheduled_charge_time_raw"), 1.8e9, "a Unix time fits a four-byte field")
        XCTAssertNil(t.number("charge_limit_percent"), "a percentage lies in 0...100")
        XCTAssertNil(t.number("voltage_v"), "beyond any four-byte field")
    }
}
