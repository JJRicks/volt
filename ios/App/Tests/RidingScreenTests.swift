// Riding mode's screen through its real view model (RidingModel) against a scooter double on a ManualScheduler: a scripted
// ride (pull away, cruise, a stop at a light, a Bluetooth gap, a reconnect, a charge plugged in), every visible reading
// against what RidingValues gives at each step, the refresh cadence and no timer after leaving, the chips' latched fit,
// night through the model, the record disc through Home's recorder path, every way out putting the phone back, and the
// list of everything the scooter double received. Synthetic data only.

import SwiftUI
import XCTest
import VoltKit
@testable import Volt

/// ProtocolTest's identity (tests/ProtocolTest.java); no other key material appears in these tests.
private let testKey = "860012345678"

private final class RidingScooterTransport: ConnectionTransport {
    weak var events: TransportEvents?
    let scheduler: ManualScheduler
    var candidate: ScooterCandidate?
    var advertisedPid: String? = "25382"
    private(set) var scooter: SimulatedScooter?
    /// Every scooter the double was, in order (a reconnect makes a new one): their changes are what "received" means.
    private(set) var all: [SimulatedScooter] = []

    init(scheduler: ManualScheduler, candidate: ScooterCandidate?) { self.scheduler = scheduler; self.candidate = candidate }
    var link: ScooterLink { scooter! }
    var isSimulated: Bool { false }

    func open() {
        let s = SimulatedScooter(owner: testKey, style: .aes, serial: "N2538000US0000001", scheduler: scheduler)
        scooter = s
        all.append(s)
        events?.transportConnecting()
        scheduler.after(100) { [weak self] in self?.events?.transportReady() }
    }

    func attach(_ session: Session) { scooter?.session = session }
    func shutdown() { scooter?.close() }

    /// A 0x92 ride report: speed (0.1 km/h).
    func ride(speedTenths: Int) {
        var d = [UInt8](repeating: 0, count: 19)
        d[1] = 67
        d[2] = speedTenths > 0 ? 1 : 0
        d[3] = UInt8(speedTenths & 255); d[4] = UInt8((speedTenths >> 8) & 255)
        scooter?.push(0x92, d)
    }

    func drop() { events?.transportLost() }
}

/// The phone, recorded.
private final class TestPhone: RidingPhoneControls, RidingPhoneMemory {
    var brightness = 0.5
    var idle = false
    var hold = false
    var savedBrightness: Double?
    func setIdleTimerDisabled(_ disabled: Bool) { idle = disabled }
    func holdOrientation(_ hold: Bool) { self.hold = hold }
}

final class RidingScreenTests: XCTestCase {
    private var suite: String!
    private var settings: UserDefaults!
    private var clock: ManualScheduler!
    private var transport: RidingScooterTransport!
    private var app: AppModel!
    private var scooter: SavedScooter!
    private var root: URL!
    private var phone: TestPhone!
    private var owner: RidingPhone!

    override func setUp() {
        suite = "volt-riding-tests-\(UUID().uuidString)"
        settings = UserDefaults(suiteName: suite)!
        // GPS route off: the record disc starts as Home's Record does (startFromTap), and this simulator's location
        // question would otherwise wait for an answer no test gives.
        settings.set(false, forKey: PrefsRegistry.App.phoneGps.name)
        // Faster live readings off: these rides are the scooter's pushes; FasterReadingsAppTests has the 0x71 reads, with a
        // double that answers them as an Ultra X. On (the default while Volt is in front), this double's pushes never
        // reached the speed, so the stopped controls never showed when this class ran on its own. The full suite passed
        // only because a NotificationsTests tap had sent Volt to the background, where these reads stop (TestRunGuard).
        settings.set(false, forKey: PrefsRegistry.App.fasterLiveReadings.name)
        // The record disc asks for notifications from its tap: a stand-in center, never the simulator's real prompt.
        AppModel.makeNoticeCenter = { FakeNoticeCenter() }
        clock = ManualScheduler()
        root = FileManager.default.temporaryDirectory.appendingPathComponent(suite, isDirectory: true)
        app = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: settings,
                       makeScheduler: { [unowned self] in self.clock }, policyClock: clock, ridesRoot: root)
        historyOffIfListed(app)
        app.rides.timerTicks = false
        app.makeTransport = { [unowned self] _, _ in
            let t = RidingScooterTransport(scheduler: self.clock, candidate: ScooterCandidate(peripheralID: self.scooter.peripheralID!))
            self.transport = t
            return t
        }
        scooter = SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:01", advertisedPid: "25382")
        app.store.put(scooter)
        try? app.keys.save(testKey, for: scooter.id)
        phone = TestPhone()
        owner = RidingPhone()
        owner.attach(phone, memory: phone)
        RidingModel.reduceMotionOverride = true
    }

    override func tearDown() {
        settings.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
        RidingModel.reduceMotionOverride = nil
        AppModel.makeNoticeCenter = { SystemNoticeCenter() }
    }

    /// Stands still until the stopped controls show (Android's stopped gate), at most ten scripted seconds.
    private func standStill(_ m: RidingModel, file: StaticString = #filePath, line: UInt = #line) {
        transport.ride(speedTenths: 0)
        for _ in 0..<10 where !m.snapshot.stoppedShown { clock.advance(1_000); settle() }
        XCTAssertTrue(m.snapshot.stoppedShown, "the stopped controls show", file: file, line: line)
    }

    /// The rides' work and the learned-range replay done, and their answers delivered on the main thread: riding
    /// mode asks for Range at this pace's starting point on rides.rangeQueue when it opens, and a slow runner could read
    /// the chip before that answer landed (#776's CI). As RangeSourceAppTests waits for it. `range: false` while a test
    /// holds the replay's queue (suspended), which a wait on it would never get past. Each turn ends with the main queue
    /// drained (everything the queues handed it has run), not only a 10 ms slice: on a loaded runner a slice could end
    /// before a hand-off ran (the slow suite, Dec 5 2026).
    private func settle(range: Bool = true) {
        for _ in 0..<5 {
            app.rides.drain()
            if range { app.rides.rangeQueue.sync {} }
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
            MainQueueWait.drain()
        }
    }

    private func connect() {
        app.appVisible(true)
        clock.advance(3_000)
        settle()
        XCTAssertEqual(app.connection?.phase, .ready)
    }

    /// Waits for the ride library's first open, which runs on the rides queue and lands on the main thread: a start
    /// before it says noStorage. A fixed settle() was too short on GitHub's slower runner (#753's app job, Dec 3).
    /// Real time only bounds a hang; nothing here is timed.
    private func awaitLibrary() {
        let deadline = Date().addingTimeInterval(30)
        while !app.rides.storageReady && Date() < deadline { app.rides.drain(); RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertTrue(app.rides.storageReady, "the ride library opened")
    }

    private func open(wall: Int64 = 1_783_000_000_000, zone: TimeZone = TimeZone(identifier: "America/Boise")!) -> RidingModel {
        let m = RidingModel(app: app, clock: clock, settings: settings, phone: owner, wall: { [unowned self] in wall + self.clock.nowMs },
                            zone: { zone })
        m.start()
        // Range at this pace's learned prior answers from the range replay's own queue (RideController.rangeQueue, #725 r2),
        // not the recorder's: wait, bounded, until it has landed, so it never lands between a snapshot and the reference
        // it's compared with (the #760 CI failure: range_at_pace "—" against "0 mi"). The same bounded wait as #753's
        // awaitLibrary, for the prior.
        awaitPrior(m)
        return m
    }

    private func awaitPrior(_ m: RidingModel, file: StaticString = #filePath, line: UInt = #line) {
        let deadline = Date().addingTimeInterval(30)
        while !m.session.priorSet && Date() < deadline {
            app.rides.rangeQueue.sync {}
            app.rides.drain()
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        XCTAssertTrue(m.session.priorSet, "the learned prior landed", file: file, line: line)
        settle()
    }


    /// What the formatter gives for this content now, from the model's own session (the reference the view must equal).
    private func expected(_ m: RidingModel, _ content: String) -> RidingShown {
        let units = UnitPreferences.units(settings)
        let c = RidingShownContext(nowMs: clock.nowMs, units: units, tenthsOn: m.layout.on(RidingLayout.TENTHS), simulating: false,
                                   temperatureUnit: UnitPreferences.temperature(settings), driveMode: nil, clock: "")
        return RidingShownFormat.shown(content, session: m.session, c)
    }

    // MARK: the scripted ride

    func testScriptedRideShowsWhatTheValuesGiveAndNeverInventsOrFreezes() {
        connect()
        let m = open()
        var refreshes: [Int64] = []
        m.onRefresh = { refreshes.append($0) }
        var last: String?
        func step(_ speedTenths: Int?, _ label: String) {
            if let speedTenths { transport.ride(speedTenths: speedTenths) }
            clock.advance(1_000)
            settle()
            let shown = m.snapshot.readings[RidingLayout.SPEED]!
            let want = expected(m, RidingLayout.SPEED)
            XCTAssertEqual(shown.text, want.text, label)
            XCTAssertEqual(shown.dimmed, want.dimmed, "\(label): the stale mark")
            let speed = m.session.values.speed(clock.nowMs)
            if speed.kmh == nil { XCTAssertEqual(shown.main, "—", "\(label): a missing speed is the dash, never a zero") }
            if let kmh = speed.kmh, !speed.stale {
                last = shown.main
                XCTAssertEqual(shown.main, String(RidingFocus.tenths(RidingFocus.distance(kmh, "mi"))[0]), label)
            }
            for content in m.snapshot.readings.keys where content != RidingLayout.CLOCK {
                let reading = m.snapshot.readings[content]!
                XCTAssertEqual(reading.text, expected(m, content).text, "\(label): \(content)")
            }
        }
        // Pull away and cruise.
        for v in [0, 40, 120, 200, 260, 290, 290, 290] { step(v, "pull away \(v)") }
        XCTAssertEqual(last, "18", "29.0 km/h is 18.0 mph")
        // A stop at a light: the stopped controls show once the speed is under 1 mph.
        for _ in 0..<4 { step(0, "stopped") }
        XCTAssertTrue(m.snapshot.stoppedShown)
        // Moving off: hidden after 2 s at 1 mph or more (on the scripted clock, including the hide's own look).
        for v in [80, 160, 220, 260] { step(v, "off again \(v)") }
        XCTAssertFalse(m.snapshot.stoppedShown)
        // A Bluetooth gap: no reading arrives; the speed dims, then goes, never a new value.
        transport.drop()
        for i in 0..<8 { step(nil, "gap \(i)") }
        XCTAssertEqual(m.snapshot.readings[RidingLayout.SPEED]!.main, "—")
        XCTAssertNotNil(m.snapshot.speedLast, "the last value as 'last 16.2 mph'")
        // Reconnect and ride on.
        clock.advance(5_000); settle()
        for v in [200, 220] { step(v, "reconnected \(v)") }
        XCTAssertFalse(m.snapshot.readings[RidingLayout.SPEED]!.dimmed)
        // Refresh cadence: once a second (Android's BODY_REFRESH_MS), plus a look when a hide is due.
        let gaps = zip(refreshes.dropFirst(), refreshes).map { $0 - $1 }
        XCTAssertTrue(gaps.allSatisfy { $0 >= 0 && $0 <= 1_000 }, "\(gaps)")
        // Leaving: nothing runs any more.
        m.close()
        let count = refreshes.count
        clock.advance(10_000); settle()
        XCTAssertEqual(refreshes.count, count, "no timer runs after leaving")
        // Over the whole ride the scooter double received no change at all (only the session's reads).
        XCTAssertTrue(transport.all.allSatisfy { $0.changes.isEmpty }, "\(transport.all.map(\.changes))")
    }

    func testRefreshIsOnceASecondWhileMovingAndStopped() {
        connect()
        let m = open()
        var times: [Int64] = []
        m.onRefresh = { times.append($0) }
        for _ in 0..<10 { transport.ride(speedTenths: 290); clock.advance(1_000) }
        for _ in 0..<10 { transport.ride(speedTenths: 0); clock.advance(1_000) }
        settle()
        let regular = zip(times.dropFirst(), times).map { $0 - $1 }.filter { $0 == 1_000 }.count
        XCTAssertGreaterThanOrEqual(regular, 18)
        XCTAssertLessThanOrEqual(times.count, 24)
        m.close()
    }

    // MARK: chips

    func testChipFitIsLatchedUntilTheLayoutChanges() {
        connect()
        let m = open()
        var made = 0
        let first = m.chipFit(key: "row|chip_1|390|large") { made += 1; return RidingChipFit.choose([[100, 100]], gap: 8, room: 390) }
        for speed in [0, 100, 290, 50] {
            transport.ride(speedTenths: speed); clock.advance(1_000); settle()
            let again = m.chipFit(key: "row|chip_1|390|large") { made += 1; return RidingChipFit.choose([[300, 300]], gap: 8, room: 390) }
            XCTAssertEqual(again, first, "the fit never changes while riding")
        }
        XCTAssertEqual(made, 1)
        // An edit (made stopped, where the tune menu opens) starts a new fit.
        standStill(m)
        XCTAssertTrue(m.openPicker())
        let edited = m.config.layout()
        _ = edited.setFrame(RidingLayout.HALO)
        m.save(edited)
        _ = m.chipFit(key: "row|chip_1|390|large") { made += 1; return first }
        XCTAssertEqual(made, 2)
        m.close()
    }

    // MARK: night

    func testNightOnOffAndTheMoonUntilTheNextSwitch() {
        settings.set(NightSchedule.SCHEDULED, forKey: NightSchedule.MODE_KEY)
        settings.set(NightSchedule.CUSTOM, forKey: NightSchedule.SCHEDULE_KEY)
        settings.set(20 * 60, forKey: NightSchedule.START_KEY)
        settings.set(7 * 60, forKey: NightSchedule.END_KEY)
        connect()
        // 2026-07-02 19:59:00 in Boise (MDT, UTC-6) = 01:59:00Z on the 3rd.
        let zone = TimeZone(identifier: "America/Boise")!
        let wallStart: Int64 = 1_783_043_940_000 - clock.nowMs
        let m = open(wall: wallStart, zone: zone)
        XCTAssertFalse(m.snapshot.night, "day at 19:59")
        clock.advance(61_000); settle()
        XCTAssertTrue(m.snapshot.night, "night from 20:00")
        m.toggleNight()
        XCTAssertFalse(m.snapshot.night, "the moon turns it off")
        clock.advance(3_600_000); settle()
        XCTAssertFalse(m.snapshot.night, "until the next switch")
        m.close()
    }

    func testNightFollowsAZoneChangeWhileOpen() {
        settings.set(NightSchedule.SCHEDULED, forKey: NightSchedule.MODE_KEY)
        settings.set(NightSchedule.CUSTOM, forKey: NightSchedule.SCHEDULE_KEY)
        settings.set(20 * 60, forKey: NightSchedule.START_KEY)
        settings.set(7 * 60, forKey: NightSchedule.END_KEY)
        connect()
        var zone = TimeZone(identifier: "America/Boise")!
        // 19:30 in Boise is 20:30 in Chicago.
        let wall: Int64 = 1_783_042_200_000 - clock.nowMs
        let m = RidingModel(app: app, clock: clock, settings: settings, phone: owner, wall: { [unowned self] in wall + self.clock.nowMs },
                            zone: { zone })
        m.start()
        XCTAssertFalse(m.snapshot.night)
        zone = TimeZone(identifier: "America/Chicago")!
        clock.advance(1_000); settle()
        XCTAssertTrue(m.snapshot.night, "the zone is read at every look")
        m.close()
    }

    // MARK: the record disc

    func testRecordDiscStartsAndStopsThroughHomesRecorder() {
        connect()
        settle()
        let m = open()
        transport.ride(speedTenths: 0)
        clock.advance(1_000); settle()
        XCTAssertTrue(m.snapshot.stoppedShown)
        XCTAssertTrue(m.snapshot.recordEnabled)
        m.recordTap(); settle()
        XCTAssertTrue(app.rides.recording, "the disc starts a ride through RideController.start")
        clock.advance(1_000); settle()
        XCTAssertEqual(m.snapshot.pillLook, .RECORDING)
        m.recordTap(); settle()
        XCTAssertFalse(app.rides.recording, "and stops it through RideController.stop")
        XCTAssertTrue(transport.all.allSatisfy { $0.changes.isEmpty }, "recording sends nothing to the scooter")
        m.close()
    }

    /// #854 r1: a phone save holds a new start (greyed, "Saving the last ride"), never the Stop of a ride recording.
    func testTheRecordDiscWaitsForAPhoneSaveButNeverHoldsStop() {
        connect()
        settle()
        let m = open()
        app.phone.rideStarted("riding-save-1", visible: true)
        var gate = DispatchSemaphore(value: 0)
        app.phone.queue.async { [gate] in gate.wait() }
        app.phone.rideStopped(discarded: nil)
        XCTAssertTrue(app.phone.isSaving)
        clock.advance(1_000); settle()
        XCTAssertFalse(m.snapshot.recordEnabled, "no new ride while the last one's files are written")
        XCTAssertEqual(m.snapshot.recordSpoken, "Record ride. Saving the last ride")
        gate.signal()
        waitForSave()
        clock.advance(1_000); settle()
        XCTAssertTrue(m.snapshot.recordEnabled)
        XCTAssertEqual(m.snapshot.recordSpoken, TextCatalog.string("dashboard_record_ride"))
        // Recording, with a save running beside it: Stop stays.
        standStill(m)
        m.recordTap(); settle()
        XCTAssertTrue(app.rides.recording)
        gate = DispatchSemaphore(value: 0)
        app.phone.queue.async { [gate] in gate.wait() }
        app.phone.rideStopped(discarded: nil)
        XCTAssertTrue(app.phone.isSaving)
        clock.advance(1_000); settle()
        XCTAssertTrue(m.snapshot.recordEnabled, "Stop is never held by a save")
        XCTAssertEqual(m.snapshot.recordSpoken, TextCatalog.string("rides_end_description"))
        gate.signal()
        waitForSave()
        m.recordTap(); settle()
        XCTAssertFalse(app.rides.recording)
        m.close()
    }

    private func waitForSave() {
        let end = Date().addingTimeInterval(10)
        while app.phone.isSaving && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertFalse(app.phone.isSaving)
    }

    // MARK: every way out puts the phone back

    private func fixedBrightness() {
        settings.set(RidingBrightness.FIXED, forKey: RidingBrightness.MODE_KEY)
        settings.set(Float(0.9), forKey: RidingBrightness.FIXED_KEY)
    }

    private func assertPhoneBack(_ label: String) {
        XCTAssertEqual(phone.brightness, 0.5, label)
        XCTAssertFalse(phone.idle, label)
        XCTAssertFalse(phone.hold, label)
        XCTAssertNil(phone.savedBrightness, label)
    }

    func testBackPutsThePhoneBack() {
        fixedBrightness()
        connect()
        let m = open()
        XCTAssertEqual(phone.brightness, 0.9, accuracy: 0.0001)
        XCTAssertTrue(phone.idle)
        XCTAssertTrue(phone.hold, "Android's rotation lock on open is the default")
        m.close()
        assertPhoneBack("after Back")
    }

    func testBackgroundPutsThePhoneBackAndReturnSetsItAgain() {
        fixedBrightness()
        connect()
        let m = open()
        m.setForeground(false)
        XCTAssertEqual(phone.brightness, 0.5)
        XCTAssertFalse(phone.idle)
        m.setForeground(true)
        XCTAssertEqual(phone.brightness, 0.9, accuracy: 0.0001)
        XCTAssertTrue(phone.idle)
        m.close()
        assertPhoneBack("after the background and Back")
    }

    func testTheLinkLostWhileAwayLeavesAndPutsThePhoneBack() {
        fixedBrightness()
        connect()
        let host = RidingHost()
        host.phone = owner
        host.makeControls = { nil }
        let m = host.open(app)!
        clock.advance(1_000); settle()
        m.setForeground(false)
        transport.drop()
        app.disconnect()
        clock.advance(RidingLink.PAUSE_GRACE_MS + 1_000); settle()
        m.setForeground(true)
        XCTAssertNil(host.model, "riding mode went Home: the link was lost while away")
        assertPhoneBack("after the link was lost")
    }

    func testASceneRebuildKeepsTheSessionAndPutsThePhoneBackInBetween() {
        fixedBrightness()
        connect()
        let host = RidingHost()
        host.phone = owner
        host.makeControls = { nil }
        let m = host.open(app)!
        clock.advance(5_000); settle()
        let opened = m.session.openedMs
        host.sceneTornDown()
        assertPhoneBack("the scene torn down")
        let again = host.open(app)!
        XCTAssertEqual(again.session.openedMs, opened, "the ride time carries on (Resume)")
        host.riderClosed()
        assertPhoneBack("after Back on the rebuilt scene")
    }

    func testACrashRelaunchPutsTheBrightnessBack() {
        fixedBrightness()
        connect()
        _ = open()
        XCTAssertEqual(phone.savedBrightness, 0.5)
        // The process ends here; the next launch's owner attaches to the same phone.
        let next = RidingPhone()
        next.attach(phone, memory: phone)
        XCTAssertEqual(phone.brightness, 0.5)
    }

    func testSavedAutoBrightnessActsAsPhoneAndStaysSaved() {
        settings.set(RidingBrightness.AUTO, forKey: RidingBrightness.MODE_KEY)
        connect()
        let m = open()
        XCTAssertEqual(m.brightness.mode, RidingBrightness.PHONE)
        XCTAssertEqual(phone.brightness, 0.5, "the phone's own")
        XCTAssertFalse(m.snapshot.sliderShown)
        m.close()
        XCTAssertEqual(settings.string(forKey: RidingBrightness.MODE_KEY), RidingBrightness.AUTO, "still saved for Android")
    }

    // MARK: settings and the editor

    func testEditsSaveAndriodsBytesAndKeepAContentTheIPhoneCannotShow() {
        let config = RidingConfig(UserDefaultsPrefStorage(settings), profileId: scooter.id.uuidString)
        let saved = "{\"v\":1,\"frame\":\"halo\",\"frames\":{\"halo\":{\"spots\":{\"chip_1\":\"gps_accuracy\"}}}}"
        settings.set(saved, forKey: RidingConfig.LAYOUT_PREFIX + scooter.id.uuidString)
        connect()
        let m = open()
        XCTAssertEqual(m.snapshot.readings[RidingLayout.GPS_ACCURACY]?.main, "—", "shown as Android's no-fix dash")
        standStill(m)
        XCTAssertTrue(m.openPicker())
        let editor = RidingEditor(config.layout())
        _ = editor.set(RidingLayout.TENTHS, false)
        m.save(editor.working)
        let bytes = settings.string(forKey: RidingConfig.LAYOUT_PREFIX + scooter.id.uuidString)!
        XCTAssertTrue(bytes.contains("\"chip_1\":\"gps_accuracy\""), bytes)
        XCTAssertEqual(bytes, editor.working.toJson(), "Android's bytes (RidingLayout.toJson)")
        m.close()
    }

    // MARK: auto ride mode

    /// MainActivity.maybeAutoOpenRiding through the host: the switch on, a real link moving, Volt in front with nothing
    /// over its page; once per connection; backing out holds it; covered, in the background or simulated it never opens.
    func testAutoRideModeOpensOnceAndBackingOutHoldsIt() {
        app.rides.autoStartPolicy = AutoStartPolicy()
        let host = RidingHost()
        host.phone = owner
        host.makeControls = { [unowned self] in self.phone }
        connect()
        transport.ride(speedTenths: 150); clock.advance(500); settle()
        XCTAssertFalse(host.maybeAutoOpen(app, active: true, covered: false), "off by default")
        settings.set(true, forKey: AutoStartPolicy.autoRideModeKey)
        XCTAssertFalse(host.maybeAutoOpen(app, active: true, covered: true), "never over a sheet, dialog or the keyboard")
        XCTAssertFalse(host.maybeAutoOpen(app, active: false, covered: false), "only while Volt is in front")
        transport.ride(speedTenths: 0); clock.advance(500); settle()
        XCTAssertFalse(host.maybeAutoOpen(app, active: true, covered: false), "only while moving")
        transport.ride(speedTenths: 150); clock.advance(500); settle()
        XCTAssertTrue(host.maybeAutoOpen(app, active: true, covered: false), "the switch on, moving, the page clear")
        XCTAssertNotNil(host.model)
        XCTAssertTrue(phone.idle, "riding mode as opened by hand")
        host.riderClosed()
        XCTAssertNil(host.model)
        XCTAssertFalse(phone.idle)
        clock.advance(1_000); transport.ride(speedTenths: 160); clock.advance(500); settle()
        XCTAssertFalse(host.maybeAutoOpen(app, active: true, covered: false), "backing out holds it")
        // A short Bluetooth gap and a reconnect: still the same riding session, still held.
        transport.drop(); clock.advance(5_000); settle()
        app.appVisible(true); clock.advance(3_000); settle()
        transport.ride(speedTenths: 160); clock.advance(500); settle()
        XCTAssertFalse(host.maybeAutoOpen(app, active: true, covered: false), "held across a short gap")
        XCTAssertTrue(transport.all.allSatisfy { $0.changes.isEmpty }, "auto ride mode sends nothing to the scooter")
    }

    func testAutoRideModeNeverOpensOnTheSimulation() {
        app.rides.autoStartPolicy = AutoStartPolicy()
        settings.set(true, forKey: AutoStartPolicy.autoRideModeKey)
        let host = RidingHost()
        host.phone = owner
        host.makeControls = { [unowned self] in self.phone }
        let c = app.startSimulation(charge: SimulationScene.Charge(startPercent: 64, limit: 50))
        c.simulationScene?.speedRaw = 290
        clock.advance(3_000); settle()
        XCTAssertFalse(host.maybeAutoOpen(app, active: true, covered: false), "as Android: never on the simulation")
        XCTAssertNil(host.model)
    }

    /// The pill after the rider's Disconnect: not connected, in words, with when the scooter was last seen.
    func testThePillSaysNotConnectedInWords() {
        connect()
        let m = open()
        transport.ride(speedTenths: 120); clock.advance(1_000); settle()
        XCTAssertTrue(m.snapshot.connectedTone)
        app.disconnect(); clock.advance(2_000); settle()
        XCTAssertFalse(m.snapshot.connectedTone)
        XCTAssertFalse(m.snapshot.statusRungs.first?.isEmpty ?? true, "\(m.snapshot.statusRungs)")
        print("pill after Disconnect: \(m.snapshot.statusRungs)")
        m.close()
    }

    // MARK: the review of #725 (r1)

    private func hostOnThisApp() -> RidingHost {
        let host = RidingHost()
        host.phone = owner
        host.makeControls = { [unowned self] in self.phone }
        return host
    }

    /// F17: a recording that ends by itself closes riding mode, and the phone's brightness and auto-lock come back
    /// (MainActivity.dropAutoEndedRiding); no auto-open hold, since the rider didn't back out.
    func testAnAutomaticEndClosesRidingModeAndPutsThePhoneBack() {
        settings.set(RidingBrightness.FIXED, forKey: RidingBrightness.MODE_KEY)
        app.rides.autoStartPolicy = AutoStartPolicy()
        connect()
        let host = hostOnThisApp()
        let m = host.open(app)!
        awaitLibrary()
        XCTAssertEqual(app.rides.start(), .started)
        settle()
        for i in 0..<60 { transport.ride(speedTenths: 150); clock.advance(1_000); app.rides.tick(); if i % 10 == 0 { settle() } }
        XCTAssertNotNil(host.model)
        XCTAssertTrue(phone.idle)
        XCTAssertNotEqual(phone.brightness, 0.5, "riding brightness")
        // Parked: no motion for ten minutes ends the ride by itself (RideAutoStopPolicy's rule 3).
        for i in 0..<(11 * 60) where host.model != nil {
            transport.ride(speedTenths: 0); clock.advance(1_000); app.rides.tick()
            if i % 30 == 0 { settle() }
        }
        // The end's own hand-offs (the rides' queue, the phone's save, riding mode closing, the phone put back), waited
        // for rather than given a fixed number of turns (the slow suite, Dec 5 2026: still recording after them on a
        // loaded runner). Real time only bounds a hang.
        settle(); clock.advance(1_000)
        MainQueueWait.until(step: { settle(); app.awaitPhoneSaved() }) {
            !app.rides.recording && host.model == nil && m.session.closed && !phone.idle && phone.brightness == 0.5
        }
        XCTAssertFalse(app.rides.recording, "ended by itself")
        XCTAssertNil(host.model, "riding mode closed with it")
        XCTAssertTrue(m.session.closed)
        XCTAssertFalse(phone.idle, "auto-lock back")
        XCTAssertEqual(phone.brightness, 0.5, "the phone's own brightness back")
        XCTAssertTrue(transport.all.allSatisfy { $0.changes.isEmpty })
    }

    /// F01: a chip is measured on its reading's widest values, so one that opens on a dash has the room its value needs.
    func testAChipOpeningOnADashIsMeasuredForItsWidestValues() {
        connect()
        let m = open()
        for content in [RidingLayout.DRIVE_MODE, RidingLayout.BATTERY_TEMPERATURE, RidingLayout.CLOCK] {
            var dash = RidingShown(); dash.main = RidingShownFormat.noValue; dash.rungs = ["M"]
            let samples = m.chipSamples(content)
            XCTAssertGreaterThan(samples.count, 1, content)
            var value = RidingShown(); value.rungs = ["M"]
            // The clock in the rider's own format (the samples' first is 10:58 in it).
            value.main = content == RidingLayout.DRIVE_MODE ? "SPORT" : content == RidingLayout.BATTERY_TEMPERATURE ? "23 °C" : samples[0]
            let open = RidingChipMeasure.widths([dash], .large, samples: [samples])
            let later = RidingChipMeasure.widths([value], .large, samples: [samples])
            XCTAssertEqual(open, later, "\(content): the same width before and after its value arrives")
            XCTAssertGreaterThan(open[0][0], RidingChipMeasure.widths([dash], .large)[0][0], "\(content): wider than the dash")
        }
        m.close()
    }

    /// F24: a too-short ride stopped from riding mode is held with Undo, and the pill doesn't say it was saved.
    func testATooShortRideIsNotCalledSaved() {
        connect()
        let m = open()
        standStill(m)
        m.recordTap(); settle()
        XCTAssertTrue(app.rides.recording)
        clock.advance(3_000); settle()
        m.recordTap(); settle()
        clock.advance(1_000); settle()
        XCTAssertFalse(app.rides.recording)
        XCTAssertNotNil(app.rides.undoOffer, "held, with Undo")
        XCTAssertNotEqual(m.snapshot.pillLook, .SAVED, "not called saved")
        m.close()
    }

    /// F15: Range at this pace gets its starting point: synthetic on the simulation, the learned estimate otherwise.
    func testRangeAtThisPaceGetsItsPrior() {
        connect()
        let real = open()
        settle()
        app.rides.drain(); settle()
        XCTAssertTrue(real.session.priorSet, "the learned estimate's answer landed (none yet: no rides)")
        real.close()
        app.disconnect(); settle()
        _ = app.startSimulation(charge: SimulationScene.Charge(startPercent: 64, limit: 50))
        clock.advance(3_000); settle()
        let sim = open()
        XCTAssertTrue(sim.session.priorSet)
        XCTAssertNotNil(sim.session.learnedKm(64), "the synthetic battery model")
        sim.close()
    }

    /// #968: with no recorded rides Range at this pace keeps its name over a dash with its "?" (never the scooter's own
    /// range); a tap opens the still-learning sheet only while stopped and under the close speed, marks the "?" seen
    /// (its rings stop for good), and riding off closes it. The tune menu open refuses it.
    func testRangeAtThisPaceStillLearningOpensItsSheetOnlyWhileStopped() {
        connect()
        let m = open()
        transport.ride(speedTenths: 200)
        clock.advance(1_000); settle()
        let pace = m.snapshot.readings[RidingLayout.RANGE_AT_PACE]
        XCTAssertNotNil(pace, "the default layout shows Range at this pace")
        XCTAssertFalse(m.session.paceModel, "no rides: no live energy model")
        XCTAssertNotEqual(pace?.learning, RangeLearning.Why.NONE, "the \"?\" shows")
        XCTAssertEqual(pace?.missing, true, "a dash, never the scooter's range")
        XCTAssertEqual(pace?.rungs.first, TextCatalog.string("riding_label_range_at_pace"))
        XCTAssertFalse(m.snapshot.learningSeen)
        m.learningTap(.LEARNING, title: pace?.rungs.first)
        XCTAssertNil(m.learningSheet, "moving: no sheet")
        XCTAssertFalse(settings.bool(forKey: RangeLearning.SEEN_KEY), "nor seen")
        standStill(m)
        m.learningTap(.LEARNING, title: pace?.rungs.first)
        let sheet = m.learningSheet
        XCTAssertEqual(sheet?.title, TextCatalog.string("riding_label_range_at_pace"))
        XCTAssertEqual(sheet?.lines, RangeLearning.lines(pace!.learning, m.session.learning, units: UnitPreferences.units(settings)))
        if pace?.learning == .LEARNING {
            XCTAssertEqual(sheet?.lines, [TextCatalog.string("riding_range_learning_body"), "Record 3 more rides, using about 23% more battery."],
                           "a new scooter's countdown")
        }
        XCTAssertTrue(settings.bool(forKey: RangeLearning.SEEN_KEY), "the first open marks it seen")
        XCTAssertTrue(m.snapshot.learningSeen, "so its rings stop")
        m.learningTap(.LEARNING, title: nil)
        XCTAssertEqual(m.learningSheet?.id, sheet?.id, "a second tap opens nothing more")
        transport.ride(speedTenths: 200)
        clock.advance(1_000); settle()
        XCTAssertNil(m.learningSheet, "riding off closes it")
        standStill(m)
        XCTAssertTrue(m.openPicker())
        m.learningTap(.LEARNING, title: nil)
        XCTAssertNil(m.learningSheet, "not over the tune menu")
        m.close()
    }

    /// #986 item 4: a burst past the close speed between two refreshes (newest speed 0 again by the refresh) still
    /// closes the still-learning sheet, on the tune menu's speed peak (Telemetry.takeSpeedPeak), taken once a refresh.
    func testABurstBetweenRefreshesClosesTheLearningSheet() throws {
        connect()
        let m = open()
        standStill(m)
        let pace = m.snapshot.readings[RidingLayout.RANGE_AT_PACE]
        XCTAssertNotEqual(pace?.learning, RangeLearning.Why.NONE, "the \"?\" shows")
        m.learningTap(pace!.learning, title: pace?.rungs.first)
        XCTAssertNotNil(m.learningSheet, "opened while stopped")
        let telemetry = try XCTUnwrap(app.connection?.session?.telemetry)
        let at = clock.nowMs
        telemetry.accept(cmd: 0x91, dataWithStatus: [0, 72, 1, 20, 38, 3, 12, 30, 15, 100], elapsedMs: at)
        telemetry.accept(cmd: 0x91, dataWithStatus: [0, 72, 1, 0, 38, 3, 12, 30, 15, 100], elapsedMs: at)
        m.refresh()
        XCTAssertNil(m.learningSheet, "the burst closed it though the newest speed is 0")
        XCTAssertNil(telemetry.takeSpeedPeak(at), "the refresh took the peak")
        m.close()
    }

    /// #986 item 8: a ride recorded and stopped while riding mode is open moves the ride history's revision; riding
    /// mode asks for the learned counts again, once per change, and never on the simulation.
    func testAStoppedRecordingAsksForTheLearnedCountsAgain() {
        connect()
        let m = open()
        settle()
        let before = app.rides.rangeReplays
        m.refresh(); settle()
        XCTAssertEqual(app.rides.rangeReplays, before, "nothing changed: no new request")
        app.rides.rangeGeneration += 1
        m.refresh(); settle()
        XCTAssertGreaterThan(app.rides.rangeReplays, before, "the history changed: asked again")
        let after = app.rides.rangeReplays
        m.refresh(); settle()
        XCTAssertEqual(app.rides.rangeReplays, after, "asked once per change")
        XCTAssertTrue(m.session.priorSet && m.session.learning != nil, "the counts are still there")
        m.close()
        app.rides.rangeGeneration += 1
        m.refresh(); settle()
        XCTAssertEqual(app.rides.rangeReplays, after, "closed: no request")
    }

    /// F10: auto ride mode opens only over the pages Android lists as clear (HubPages.CLEAR_FOR_RIDING).
    func testAutoRideModeOpensOnlyOverClearPages() {
        XCTAssertTrue(RidingHost.clearForRiding([]))
        for page in [Route.ride, .rides, .moreReadings, .controls, .battery] { XCTAssertTrue(RidingHost.clearForRiding([page]), "\(page)") }
        for page in [Route.settings, .scooters, .add, .units, .developer, .about, .rideDetail("x")] {
            XCTAssertFalse(RidingHost.clearForRiding([.ride, page]), "\(page)")
        }
        app.rides.autoStartPolicy = AutoStartPolicy()
        settings.set(true, forKey: AutoStartPolicy.autoRideModeKey)
        let host = hostOnThisApp()
        connect()
        transport.ride(speedTenths: 150); clock.advance(500); settle()
        XCTAssertFalse(host.maybeAutoOpen(app, active: true, covered: false, pageClear: RidingHost.clearForRiding([.settings])))
        XCTAssertTrue(host.maybeAutoOpen(app, active: true, covered: false, pageClear: RidingHost.clearForRiding([.controls])))
        host.drop()
    }

    /// #1039 r1 F01: Home's dock sheet (All) is drawn in Home's page, not presented, yet it covers the page while it shows
    /// (pulled, opening, open, closing, let go: anything but gone), so auto ride mode waits under it as Android's
    /// maybeAutoOpenRiding waits for !sheetShowing(); once it has gone, the next look may open riding mode.
    @MainActor
    func testAutoRideModeWaitsWhileHomesDockSheetShows() {
        app.rides.autoStartPolicy = AutoStartPolicy()
        settings.set(true, forKey: AutoStartPolicy.autoRideModeKey)
        let host = hostOnThisApp()
        connect()
        transport.ride(speedTenths: 150); clock.advance(500); settle()
        var now = 0.0
        let sheet = WidgetsDockSheet()
        sheet.drivesFrames = false
        sheet.clock = { now }
        sheet.reduceMotion = { false }
        sheet.layerMoved(CGRect(x: 0, y: 0, width: 375, height: 812), safe: EdgeInsets(top: 50, leading: 0, bottom: 34, trailing: 0))
        sheet.dockMoved(CGRect(x: 0, y: 812 - 34 - 96, width: 375, height: 96))
        sheet.bodyMeasured(560)
        func runSettle() { for _ in 0..<120 where sheet.motion?.settling == true { now += 1.0 / 60; sheet.tick() } }
        func look() -> Bool { host.maybeAutoOpen(app, active: true, covered: RidingHost.pageCovered(window: false)) }
        XCTAssertFalse(RidingHost.pageCovered(window: false), "no sheet yet: the page is clear")
        // The dock's pull.
        let t0 = Date(), start = CGPoint(x: 100, y: 740)
        sheet.dockChanged(DockTouch(start: start, at: start, time: t0))
        sheet.dockChanged(DockTouch(start: start, at: CGPoint(x: 100, y: 700), time: t0.addingTimeInterval(0.1)))
        XCTAssertEqual(sheet.motion?.state, .pulled)
        XCTAssertFalse(look(), "pulled: covered")
        sheet.dockEnded(DockTouch(start: start, at: CGPoint(x: 100, y: 500), time: t0.addingTimeInterval(0.5)))
        XCTAssertEqual(sheet.motion?.state, .opening)
        XCTAssertFalse(look(), "opening: covered")
        runSettle()
        XCTAssertEqual(sheet.motion?.state, .open)
        XCTAssertFalse(look(), "open: covered")
        sheet.tapDim()
        XCTAssertEqual(sheet.motion?.state, .closing)
        XCTAssertFalse(look(), "closing: covered")
        sheet.leave()
        XCTAssertEqual(sheet.motion?.letGo, true)
        XCTAssertFalse(look(), "let go, still closing: covered")
        XCTAssertTrue(RidingHost.pageCovered(window: true), "the window's own cover still counts")
        runSettle()
        XCTAssertFalse(sheet.handed)
        XCTAssertFalse(RidingHost.pageCovered(window: false), "gone: the page is clear again")
        XCTAssertTrue(look(), "the next look opens riding mode")
        host.drop()
    }

    // MARK: Lock on the stopped controls (Home's lock path, riding mode's stopped-only queue)

    private func lockFrames() -> [MutationFrame] { transport.all.flatMap { $0.changes } }

    /// A tap while still rolling waits for a complete stop, then goes out once, through Home's gated lock path.
    func testALockTapWhileRollingWaitsForAStopThenGoesOutOnce() {
        connect()
        let m = open()
        standStill(m)
        let wasLocked = app.connection?.controls.lock.state == .locked
        // Rolling under 1 mph: the stopped controls stay, but the scooter isn't still.
        transport.ride(speedTenths: 8); clock.advance(500); settle()
        m.lockTap(!wasLocked); settle()
        XCTAssertTrue(m.lockQueue.waiting, "held until a complete stop")
        XCTAssertTrue(lockFrames().isEmpty, "nothing while rolling")
        clock.advance(1_000); settle()
        XCTAssertTrue(lockFrames().isEmpty)
        // Stopped: it goes out, once.
        transport.ride(speedTenths: 0); clock.advance(1_000); settle()
        clock.advance(1_000); settle()
        XCTAssertEqual(lockFrames().count, 1, "\(lockFrames())")
        XCTAssertEqual(lockFrames().first?.target, wasLocked ? 0 : 1, "the side tapped")
        XCTAssertEqual(lockFrames().first?.request.feature, "lock")
        clock.advance(3_000); settle()
        XCTAssertEqual(lockFrames().count, 1, "never again")
        XCTAssertEqual(app.connection?.controls.lock.state, wasLocked ? .unlocked : .locked, "the readback decides, as on Home")
        m.close()
    }

    /// Rolling past LockTapQueue.holdMs: the tap is dropped with the moving words, and nothing goes out.
    func testALockTapStillRollingAfterTheHoldIsDropped() {
        connect()
        let m = open()
        standStill(m)
        let wasLocked = app.connection?.controls.lock.state == .locked
        transport.ride(speedTenths: 8); clock.advance(500); settle()
        m.lockTap(!wasLocked); settle()
        XCTAssertTrue(m.lockQueue.waiting)
        for _ in 0..<7 { transport.ride(speedTenths: 8); clock.advance(1_000); settle() }
        XCTAssertFalse(m.lockQueue.waiting)
        XCTAssertEqual(m.lockNote, CapabilityResolver.text(.moving), "Home's words for moving")
        transport.ride(speedTenths: 0); clock.advance(2_000); settle()
        XCTAssertTrue(lockFrames().isEmpty, "dropped as Android drops it: never sent late")
        m.close()
    }

    /// Leaving riding mode with a tap waiting: nothing goes out afterwards.
    func testNothingGoesOutAfterLeavingWithATapWaiting() {
        connect()
        let m = open()
        standStill(m)
        let before = app.connection?.controls.lock.state
        transport.ride(speedTenths: 8); clock.advance(500); settle()
        m.lockTap(before != .locked); settle()
        XCTAssertTrue(m.lockQueue.waiting)
        m.close()
        transport.ride(speedTenths: 0); for _ in 0..<5 { clock.advance(1_000); settle() }
        XCTAssertTrue(lockFrames().isEmpty)
        XCTAssertEqual(app.connection?.controls.lock.state, before)
    }

    // MARK: the review of #725 (r2)

    /// F01/F02: the learned range's replay runs on a queue of its own, so a start right after opening riding mode is
    /// never held behind a long history, and the main thread never waits on it.
    func testAStartIsNotHeldBehindTheRangeReplay() {
        connect()
        awaitLibrary()
        app.rides.rangeQueue.suspend()
        let m = RidingModel(app: app, clock: clock, settings: settings, phone: owner)
        m.start()
        XCTAssertFalse(m.session.priorSet, "the replay is held")
        let began = Date()
        XCTAssertEqual(app.rides.start(), .started, "the recorder's queue is free")
        settle(range: false)
        XCTAssertLessThan(Date().timeIntervalSince(began), 2, "no wait on the replay")
        XCTAssertTrue(app.rides.recording)
        app.rides.rangeQueue.resume()
        // The replay's answer reaches the session through the main queue: waited for (bounded), not a fixed settle(),
        // which a loaded runner outran (the slow suite, Dec 5 2026: :732 and then the cache check, whose answer is kept
        // in that same hand-off).
        awaitPrior(m)
        XCTAssertTrue(m.session.priorSet, "and its answer lands afterwards")
        // A second ask is answered from the cache without another replay.
        app.rides.rangeQueue.suspend()
        var answered = false
        app.rides.learnedRangeEstimate(profile: scooter.id.uuidString) { _ in answered = true }
        XCTAssertTrue(answered, "cached per scooter")
        app.rides.rangeQueue.resume()
        m.close()
    }

    /// F24: efficiency and ride energy have Android's samples (a sign and three figures; four figures).
    func testEfficiencyAndEnergyChipsHaveTheirSamples() {
        connect()
        let m = open()
        let efficiency = m.chipSamples(RidingLayout.EFFICIENCY)
        XCTAssertTrue(efficiency.contains { $0.hasPrefix("-888") }, "\(efficiency)")
        let energy = m.chipSamples(RidingLayout.RIDE_ENERGY)
        XCTAssertTrue(energy.contains { $0.hasPrefix("8888") }, "\(energy)")
        m.close()
    }

    /// F12/F11: a tap held for a full stop shows on the bar, and a second tap takes it back: nothing goes out.
    func testASecondTapTakesAHeldLockTapBack() {
        connect()
        let m = open()
        standStill(m)
        let wasLocked = app.connection?.controls.lock.state == .locked
        transport.ride(speedTenths: 8); clock.advance(500); settle()
        m.lockTap(!wasLocked); settle()
        let shown = app.connection!.controls.lock.holding(m.lockQueue.requestedTarget)
        XCTAssertTrue(shown.pending, "the bar shows the held tap, waiting")
        XCTAssertEqual(shown.pendingLocks, !wasLocked)
        XCTAssertEqual(shown.target, wasLocked, "its next tap goes back")
        m.lockTap(shown.target!); settle()
        XCTAssertFalse(m.lockQueue.waiting, "taken back")
        transport.ride(speedTenths: 0); for _ in 0..<4 { clock.advance(1_000); settle() }
        XCTAssertTrue(lockFrames().isEmpty, "nothing goes out")
        m.close()
    }

    // MARK: Trace's chip column

    /// Trace, with Range at this pace as its chip column's first chip (the temperature second, as shipped).
    private func tracePaceChip() {
        let config = RidingConfig(UserDefaultsPrefStorage(settings), profileId: scooter.id.uuidString)
        let layout = config.layout()
        _ = layout.setFrame(RidingLayout.TRACE)
        XCTAssertTrue(layout.setContent(RidingLayout.TRACE, "chip_1", RidingLayout.RANGE_AT_PACE))
        config.save(layout)
    }

    /// Trace with Range at this pace in its chip column (chip 1), still learning, as Android draws it: "Range —(?)" above
    /// the temperature (volt-2-0-8/renders/b3/range-followups-phone-dark-trace-chip-rings.png). The whole riding screen,
    /// dark, at 393 and 375 pt, written only with RENDER_DIR set (remote-test.sh --renders).
    func testTraceColumnRangeAtThisPaceRender() throws {
        guard let dir = ProcessInfo.processInfo.environment["RENDER_DIR"] else { throw XCTSkip("RENDER_DIR not set") }
        tracePaceChip()
        connect()
        let m = open()
        standStill(m)
        XCTAssertEqual(m.layout.frame, RidingLayout.TRACE)
        XCTAssertNotNil(m.snapshot.readings[RidingLayout.RANGE_AT_PACE])
        for (width, height) in [(CGFloat(393), CGFloat(852)), (375, 667)] {
            let host = UIHostingController(rootView: RidingView(model: m, leave: {}))
            host.overrideUserInterfaceStyle = .dark
            let bounds = CGRect(x: 0, y: 0, width: width, height: height)
            let window = UIWindow(frame: bounds)
            window.overrideUserInterfaceStyle = .dark
            window.rootViewController = host
            window.makeKeyAndVisible()
            host.view.frame = bounds
            host.view.layoutIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.5))
            let format = UIGraphicsImageRendererFormat()
            format.scale = 3
            let image = UIGraphicsImageRenderer(bounds: bounds, format: format).image { _ in
                host.view.drawHierarchy(in: bounds, afterScreenUpdates: true)
            }
            window.isHidden = true
            window.rootViewController = nil
            try image.pngData()?.write(to: URL(fileURLWithPath: dir).appendingPathComponent("trace-column-range-at-pace-w\(Int(width)).png"))
        }
        m.close()
    }

    /// Trace's column follows the value of a chip too wide to fit steadily (RidingScreen.fitColumn, Android a0acc718):
    /// Range at this pace's widest value ("Almost empty") can't fit the column even alone at the tightest rung, so it was
    /// never shown there; it now shows on the value it has (the dash and its "?" while learning, as Android's
    /// "Range —(?)"), hides on a value too wide, and the temperature beside it stays sized from its widest values.
    func testTraceColumnFollowsAChipTooWideToFitSteadily() throws {
        tracePaceChip()
        connect()
        let m = open()
        standStill(m)
        let pace = try XCTUnwrap(m.snapshot.readings[RidingLayout.RANGE_AT_PACE])
        let temperature = try XCTUnwrap(m.snapshot.readings[RidingLayout.BATTERY_TEMPERATURE])
        XCTAssertNotEqual(pace.learning, RangeLearning.Why.NONE, "still learning: the dash and its \"?\"")
        let samples = [m.chipSamples(RidingLayout.RANGE_AT_PACE), m.chipSamples(RidingLayout.BATTERY_TEMPERATURE)]
        // The room an iPhone 16's Trace head leaves its column (the speed beside it), and an SE's.
        for room in [144, 135] {
            let widest = RidingChipMeasure.widths([pace, temperature], .large, samples: samples)
            XCTAssertFalse(RidingChipFit.stack(widest, room: room).shown[0], "\(room): sized from its widest, it never showed")
            let follows = RidingChipColumn.follows([pace, temperature], .large, samples: samples, room: room)
            XCTAssertEqual(follows, [true, false], "\(room)")
            let fit = RidingChipColumn.fit([pace, temperature], .large, samples: samples, follows: follows, room: room)
            XCTAssertEqual(fit.shown, [true, true], "\(room): Range at this pace shows on its dash")
            var empty = pace
            empty.main = TextCatalog.string("riding_range_almost_empty"); empty.learning = .NONE
            let wide = RidingChipColumn.fit([empty, temperature], .large, samples: samples, follows: follows, room: room)
            XCTAssertEqual(wide.shown, [false, true], "\(room): a value too wide hides it, the temperature stays")
            XCTAssertNotEqual(RidingChipColumn.followKey([pace, temperature], follows), RidingChipColumn.followKey([empty, temperature], follows),
                              "a new value is fitted again")
        }
        XCTAssertEqual(RidingChipColumn.followKey([temperature], [false]), "", "nothing follows: the latch as before")
        m.close()
    }
}
