// Riding mode, part 2 (#725's follow-ups and riding mode's settings, night vision's schedule and fade): through the real
// view model (RidingModel), its host and the settings' own rules, against a scooter double on a ManualScheduler. Every
// timed step moves the scripted clock; nothing waits on real time. Synthetic data only.

import XCTest
import SwiftUI
import UIKit
import VoltKit
@testable import Volt

/// ProtocolTest's identity (tests/ProtocolTest.java); no other key material appears in these tests.
private let testKey = "860012345678"

private final class TwoTransport: ConnectionTransport {
    weak var events: TransportEvents?
    let scheduler: ManualScheduler
    var candidate: ScooterCandidate?
    var advertisedPid: String? = "25382"
    private(set) var scooter: SimulatedScooter?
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

private final class LevelPhone: RidingPhoneControls, RidingPhoneMemory {
    var value = 0.5
    var levels: [Double] = []
    var brightness: Double {
        get { value }
        set { value = newValue; levels.append(newValue) }
    }
    var idle = false, hold = false
    /// Every keep-awake change, in order.
    var idles: [Bool] = []
    var savedBrightness: Double?
    func setIdleTimerDisabled(_ disabled: Bool) { idle = disabled; idles.append(disabled) }
    func holdOrientation(_ hold: Bool) { self.hold = hold }
}

final class RidingModeTwoTests: XCTestCase {
    private var suite: String!
    private var settings: UserDefaults!
    private var clock: ManualScheduler!
    private var transport: TwoTransport!
    private var app: AppModel!
    private var scooter: SavedScooter!
    private var root: URL!
    private var phone: LevelPhone!
    private var owner: RidingPhone!
    private var center: FakeNoticeCenter!

    override func setUp() {
        suite = "volt-riding2-tests-\(UUID().uuidString)"
        settings = UserDefaults(suiteName: suite)!
        // GPS route off: no location question on this simulator (the record disc asks it from a tap otherwise).
        settings.set(false, forKey: PrefsRegistry.App.phoneGps.name)
        // Faster live readings off: these rides are the scooter's pushes (FasterReadingsAppTests has the 0x71 reads). As in
        // RidingScreenTests, with them on this double's pushes never reached the speed and the stopped controls never showed.
        settings.set(false, forKey: PrefsRegistry.App.fasterLiveReadings.name)
        clock = ManualScheduler()
        root = FileManager.default.temporaryDirectory.appendingPathComponent(suite, isDirectory: true)
        center = FakeNoticeCenter()
        AppModel.makeNoticeCenter = { [center] in center! }
        app = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: settings,
                       makeScheduler: { [unowned self] in self.clock }, policyClock: clock, ridesRoot: root)
        app.rides.timerTicks = false
        app.makeTransport = { [unowned self] _, _ in
            let t = TwoTransport(scheduler: self.clock, candidate: ScooterCandidate(peripheralID: self.scooter.peripheralID!))
            self.transport = t
            return t
        }
        scooter = SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:01", advertisedPid: "25382")
        app.store.put(scooter)
        try? app.keys.save(testKey, for: scooter.id)
        phone = LevelPhone()
        owner = RidingPhone()
        owner.attach(phone, memory: phone)
        RidingModel.reduceMotionOverride = true
        RidingNightArea.reset()
    }

    override func tearDown() {
        settings.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
        RidingModel.reduceMotionOverride = nil
        AppModel.makeNoticeCenter = { SystemNoticeCenter() }
        RidingOrientation.allowed = RidingOrientation.app
        RidingNightArea.reset()
    }

    /// The rides' work and the learned-range replay done, and their answers delivered on the main thread: riding
    /// mode asks for Range at this pace's starting point on rides.rangeQueue when it opens, and a slow runner could read
    /// the chip before that answer landed (#776's CI). As RangeSourceAppTests waits for it.
    private func settle() {
        for _ in 0..<5 {
            app.rides.drain()
            app.rides.rangeQueue.sync {}
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
    }

    private func connect() {
        app.appVisible(true)
        clock.advance(3_000)
        settle()
        XCTAssertEqual(app.connection?.phase, .ready)
    }

    /// Waits for the ride library's first open, which runs on the rides queue and lands on the main thread: a start
    /// before it says noStorage. settle() was too short on GitHub's slower runner (#807's app job, Dec 4), as it was
    /// for RidingScreenTests (#753). Real time only bounds a hang; nothing here is timed.
    private func awaitLibrary() {
        let deadline = Date().addingTimeInterval(30)
        while !app.rides.storageReady && Date() < deadline { app.rides.drain(); RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertTrue(app.rides.storageReady, "the ride library opened")
    }

    /// Waits for Keep screen awake to reach `expected` with the fake clock stopped, so nothing else of the app changes
    /// meanwhile: the host's switch and recording observers answer on the main queue, which a slow runner may not have
    /// reached within settle() (#796's app job, Dec 4). Real time only bounds a hang.
    private func awaitIdle(_ expected: Bool, _ message: String, file: StaticString = #filePath, line: UInt = #line) {
        // A main-queue hop takes milliseconds: about a second of real time is room for a slow runner, and a real-time
        // delay in the observer still fails (#814 review).
        let deadline = Date().addingTimeInterval(1)
        while phone.idle != expected && Date() < deadline { app.rides.drain(); RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertEqual(phone.idle, expected, message, file: file, line: line)
    }

    private func open(wall: Int64 = 1_783_000_000_000, zone: TimeZone = TimeZone(identifier: "America/Boise")!) -> RidingModel {
        let m = RidingModel(app: app, clock: clock, settings: settings, phone: owner, wall: { [unowned self] in wall + self.clock.nowMs },
                            zone: { zone })
        m.start()
        app.rides.drain(); settle()
        return m
    }

    private func standStill(_ m: RidingModel, file: StaticString = #filePath, line: UInt = #line) {
        transport.ride(speedTenths: 0)
        for _ in 0..<10 where !m.snapshot.stoppedShown { clock.advance(1_000); settle() }
        XCTAssertTrue(m.snapshot.stoppedShown, "the stopped controls show", file: file, line: line)
    }

    private func lockFrames() -> [MutationFrame] { transport.all.flatMap { $0.changes }.filter { $0.request.feature == "lock" } }

    /// A wall time in Boise for a day and clock time.
    private func boise(_ y: Int, _ mo: Int, _ d: Int, _ h: Int, _ mi: Int) -> Int64 {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Boise")!
        let date = c.date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: mi))!
        return Int64(date.timeIntervalSince1970 * 1000)
    }

    /// #947 F02: Halo's left column sideways (~170 pt) stacks Lock over Record, Lock the column's width (at most 320), so
    /// its Locked/Unlocked word keeps its room; side by side in that column it had ~98 pt (RidingScreen.stoppedOver).
    func testHalosNarrowColumnStacksTheLockFullWidth() {
        connect()
        let m = open()
        standStill(m)
        func lockWidth(stacked: Bool, column: CGFloat) -> CGFloat {
            final class Box { var width: CGFloat = -1 }
            let box = Box()
            let view = RidingStoppedOver(model: m, stacked: stacked, lockWidth: { box.width = $0 }) { Color.clear }
                .frame(width: column, height: 300)
            let w = UIWindow(frame: CGRect(x: 0, y: 0, width: 500, height: 400))
            w.rootViewController = UIHostingController(rootView: view)
            w.makeKeyAndVisible()
            for _ in 0..<50 where box.width < 0 { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
            for _ in 0..<5 { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
            w.isHidden = true
            return box.width
        }
        XCTAssertEqual(lockWidth(stacked: true, column: 170), 170, accuracy: 0.5, "stacked: the column's width")
        XCTAssertLessThan(lockWidth(stacked: false, column: 170), 110, "a row leaves it ~98 pt (what Halo had)")
        XCTAssertEqual(lockWidth(stacked: true, column: 420), 320, accuracy: 0.5, "STOPPED_CONTROLS_STACKED_MAX_DP")
        m.close()
    }

    // MARK: #725 r1 P3s

    /// F22: inferred regen keeps its side of the bar but not the green; confirmed regen is green; an unknown direction is
    /// muted on the draw side (PowerBar.onDraw).
    func testPowerBarGreenOnlyForConfirmedRegen() {
        XCTAssertEqual(RidingPowerBar.fill(watts: -300, direction: .REGEN), .regen)
        XCTAssertEqual(RidingPowerBar.fill(watts: -300, direction: .REGEN_INFERRED), .unknown)
        XCTAssertEqual(RidingPowerBar.fill(watts: 400, direction: .DRAW), .draw)
        XCTAssertEqual(RidingPowerBar.fill(watts: 400, direction: .DRAW_INFERRED), .draw)
        XCTAssertEqual(RidingPowerBar.fill(watts: 400, direction: .UNKNOWN), .unknown)
        XCTAssertEqual(RidingPowerBar.fill(watts: -300, direction: .UNKNOWN), .unknown)
        // The model hands the bar the direction itself, never a bare regen flag.
        connect()
        let m = open()
        clock.advance(1_000); settle()
        XCTAssertEqual(m.snapshot.barDirection, m.session.values.power(clock.nowMs).direction)
        m.close()
    }

    /// F20: Halo's ring follows its chosen reading: battery against 100 in its band's colour with its percentage as the
    /// caption, power against the scale; speed by default.
    func testHaloRingFollowsItsChosenReading() throws {
        connect()
        let m = open()
        clock.advance(2_000); settle()
        let now = clock.nowMs
        let context = RidingShownContext(nowMs: now, units: "mi", tenthsOn: true, simulating: false, temperatureUnit: "c", driveMode: nil, clock: "")
        var n = RidingSnapshot()
        n.ringTop = 20
        let battery = try XCTUnwrap(m.session.values.reading(RidingValues.BATTERY_KEY, now), "the double reports a battery")
        m.ring(&n, content: RidingLayout.BATTERY, now: now, units: "mi", context: context)
        XCTAssertEqual(n.ringShare, RidingFrames.share(battery.value, 100))
        XCTAssertEqual(n.ringTone, RidingModel.bandTone(RidingValues.band(battery.value), stale: battery.stale))
        XCTAssertEqual(n.ringMaxShare, -1, "no max tick on the battery")
        let caption = try XCTUnwrap(n.ringCaption)
        XCTAssertTrue(caption.contains("%"), caption)
        XCTAssertNotNil(n.ringCaptionSpoken, "a bare percentage is said with its name")
        m.ring(&n, content: RidingLayout.POWER, now: now, units: "mi", context: context)
        XCTAssertNil(n.ringCaption, "power has no caption")
        // Through the layout: Halo with its ring set to battery.
        let config = RidingConfig(UserDefaultsPrefStorage(settings), profileId: scooter.id.uuidString)
        let layout = config.layout()
        XCTAssertTrue(layout.setFrame(RidingLayout.HALO))
        XCTAssertTrue(layout.setContent(RidingLayout.HALO, "ring", RidingLayout.BATTERY))
        config.save(layout)
        let halo = open()
        clock.advance(1_000); settle()
        XCTAssertEqual(halo.snapshot.ringShare, RidingFrames.share(halo.session.values.reading(RidingValues.BATTERY_KEY, clock.nowMs)!.value, 100))
        halo.close()
        m.close()
    }

    /// F05: Focus's chips under the speed are editable in their own group (RidingEditor.besideChips), and a pick saves.
    func testFocusChipsAreInTheTuneSheet() {
        let editor = RidingEditor(RidingConfig(UserDefaultsPrefStorage(settings), profileId: scooter.id.uuidString).layout())
        editor.showFrame(RidingLayout.FOCUS)
        let groups = RidingLayoutSections.groups(editor)
        XCTAssertEqual(groups.beside.map(\.id), RidingFrames.FOCUS_CHIPS, "Focus's three chips, a group of their own")
        XCTAssertFalse(groups.spots.contains { $0.kind == .CHIP }, "not among the spots")
        editor.showFrame(RidingLayout.HALO)
        XCTAssertTrue(RidingLayoutSections.groups(editor).beside.isEmpty, "Halo's chips go with its Chips switch")
        // A pick saves through the model, stopped.
        connect()
        let m = open()
        standStill(m)
        XCTAssertTrue(m.openPicker())
        let working = RidingEditor(m.config.layout())
        working.showFrame(RidingLayout.FOCUS)
        working.choose("chip_1", RidingLayout.CLOCK)
        m.save(working.working)
        XCTAssertEqual(m.config.layout().content("chip_1"), RidingLayout.CLOCK)
        m.close()
    }

    /// F06: Custom times show Starts and Ends (and so does the sun where the zone has no place); the times are Android's
    /// minute keys and cross midnight.
    func testCustomNightTimesHaveTheirRows() {
        XCTAssertEqual(RidingSettingsContent.nightRows(scheduled: true, sun: false, source: .CUSTOM).times, true)
        XCTAssertEqual(RidingSettingsContent.nightRows(scheduled: true, sun: false, source: .CUSTOM).from, false)
        XCTAssertEqual(RidingSettingsContent.nightRows(scheduled: true, sun: true, source: .ZONE).from, true)
        XCTAssertEqual(RidingSettingsContent.nightRows(scheduled: true, sun: true, source: .ZONE).times, false)
        XCTAssertEqual(RidingSettingsContent.nightRows(scheduled: true, sun: true, source: NightSchedule.Source.NONE).times, true)
        XCTAssertEqual(RidingSettingsContent.nightRows(scheduled: false, sun: true, source: .ZONE).from, false)
        XCTAssertEqual(RidingSettingsContent.nightRows(scheduled: false, sun: false, source: .CUSTOM).times, false)
    }

    /// F16: a brightness mode changed while riding mode is open applies at the next look: Fixed shows its slider and sets
    /// its level; back to Phone puts the phone's own back.
    func testABrightnessModeChangeAppliesWithoutReopening() {
        connect()
        let m = open()
        XCTAssertFalse(m.snapshot.sliderShown)
        XCTAssertEqual(phone.brightness, 0.5)
        settings.set(RidingBrightness.FIXED, forKey: RidingBrightness.MODE_KEY)
        settings.set(Float(0.8), forKey: RidingBrightness.FIXED_KEY)
        clock.advance(1_000); settle()
        XCTAssertTrue(m.snapshot.sliderShown, "Fixed's slider without reopening")
        XCTAssertEqual(m.brightness.mode, RidingBrightness.FIXED)
        XCTAssertNotEqual(phone.brightness, 0.5, "the fixed level is on the screen")
        settings.set(RidingBrightness.PHONE, forKey: RidingBrightness.MODE_KEY)
        clock.advance(1_000); settle()
        XCTAssertFalse(m.snapshot.sliderShown)
        XCTAssertEqual(phone.brightness, 0.5, "the phone's own again")
        m.close()
    }

    /// F04: a setting changed in the second after moving off is refused (judged on the live speed now, not at the last
    /// refresh).
    func testASettingIsRefusedOnceMovingBeforeTheNextRefresh() {
        connect()
        let m = open()
        standStill(m)
        XCTAssertTrue(m.openPicker())
        XCTAssertTrue(m.settingsMayChange(), "stopped: allowed")
        transport.ride(speedTenths: 120)   // 12 km/h, over the menu's close speed
        clock.advance(200)
        RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        XCTAssertFalse(m.settingsMayChange(), "moving: refused before any refresh closed the menu")
        m.close()
    }

    /// F03, RB2 row 15: every reading's icon key is drawn as Android's line icon (Ui.drawSymbol through VoltLineIcon), never
    /// an SF Symbol, and no two keys share a drawing (average and max speed differ).
    func testEveryRidingIconIsItsOwnLineIcon() {
        let keys = Set(RidingLayout.CATALOG.compactMap { RidingLayout.icon($0.id) })
        XCTAssertGreaterThanOrEqual(keys.count, 18)
        var drawings: [String: String] = [:]
        for key in keys {
            XCTAssertTrue(RidingIcons.drawn(key), key)
            let (strokes, fills) = VoltLineIcon.paths(key)
            XCTAssertFalse(strokes.isEmpty && fills.isEmpty, "\(key) draws something")
            let drawing = strokes.description + "|" + fills.description
            XCTAssertNil(drawings[drawing], "\(key) draws as \(drawings[drawing] ?? "")")
            drawings[drawing] = key
        }
        XCTAssertTrue(RidingIcons.drawn("battery") && RidingIcons.drawn("close"), "the alert banner's battery and close")
    }

    /// F07: the label ladder ends with the reading's icon before nothing, so a name that doesn't fit becomes its icon.
    func testTheLabelLadderHasAnIconRung() {
        let rungs = RidingLadder.rungs(["Battery temperature", "Batt temp"], sizes: [15], icon: "temperature")
        XCTAssertEqual(rungs, [.text("Battery temperature", 15), .text("Batt temp", 15), .icon("temperature"), .nothing])
        XCTAssertEqual(RidingLadder.rungs(["Speed"], sizes: [15], icon: nil), [.text("Speed", 15), .nothing])
    }

    /// F09: VoiceOver reads Halo's caption (this ride's max, the last speed or the battery with its name) with the ring.
    func testHaloCaptionIsRead() {
        var big = RidingShown()
        big.rungs = ["Speed"]; big.main = "18"; big.suffix = " mph"
        var s = RidingSnapshot()
        s.ringCaption = "max 22.1 mph"
        XCTAssertTrue(RidingHalo.spoken(big, s).hasSuffix(", max 22.1 mph"), RidingHalo.spoken(big, s))
        s.ringCaptionSpoken = "Battery, 64%"
        XCTAssertTrue(RidingHalo.spoken(big, s).hasSuffix(", Battery, 64%"))
        s.ringCaption = nil; s.ringCaptionSpoken = nil
        XCTAssertEqual(RidingHalo.spoken(big, s), big.spokenReading)
    }

    /// F12 + F14: a scene torn down in riding mode puts the app back to portrait at once, and the next scene opens riding
    /// mode again with the kept session; nothing is kept after that.
    func testASceneRebuildComesBackToRidingModeAndNeverLeavesLandscapeBehind() {
        connect()
        let host = RidingHost()
        host.phone = owner
        host.makeControls = { nil }
        let m = host.open(app)!
        XCTAssertEqual(RidingOrientation.allowed, .allButUpsideDown)
        clock.advance(5_000); settle()
        let opened = m.session.openedMs
        host.sceneTornDown()
        XCTAssertNil(host.model)
        XCTAssertEqual(RidingOrientation.allowed, .allButUpsideDown, "no riding hold left behind: the app's own, as Android's")
        let again = host.sceneAttached(app, active: true)
        XCTAssertNotNil(again, "the new scene shows riding mode again")
        XCTAssertEqual(again?.session.openedMs, opened, "with the kept session")
        host.riderClosed()
        XCTAssertEqual(RidingOrientation.allowed, .allButUpsideDown, "closing riding mode leaves the app's own orientations (Duo P5)")
        XCTAssertNil(host.sceneAttached(app, active: true), "a later scene opens nothing: no stale resume")
        XCTAssertNil(host.model)
    }

    /// F19: a new connection resets the speed collector, so the gap across a quick reconnect is never moving time.
    func testAReconnectResetsTheSpeedCollector() {
        connect()
        let m = open()
        for _ in 0..<4 { transport.ride(speedTenths: 250); clock.advance(1_000); settle() }
        XCTAssertGreaterThan(m.session.speedCollector().state()[4], 0, "anchored on the last reading")
        let moving = m.session.speedCollector().state()[2]
        transport.drop()
        for _ in 0..<12 where app.connection?.phase != .ready { clock.advance(250); settle() }
        XCTAssertEqual(app.connection?.phase, .ready, "reconnected")
        clock.advance(1_000); settle()
        XCTAssertEqual(m.session.speedCollector().state()[4], -1, "unanchored: the next reading starts a new interval")
        transport.ride(speedTenths: 250); clock.advance(1_000); settle()
        XCTAssertEqual(m.session.speedCollector().state()[2], moving, "the gap added no moving time")
        m.close()
    }

    /// F21: switched off but answering, the pill says Scooter off (Off on its short rung) in orange, never Connected.
    func testASwitchedOffScooterReadsScooterOff() {
        connect()
        let m = open()
        var n = RidingSnapshot()
        m.status(&n, ready: true, linkUp: true, phase: .ready, mode: nil, recordingMs: nil, now: clock.nowMs, wallNow: 0, off: true)
        XCTAssertEqual(n.statusRungs, [TextCatalog.string("ble_status_scooter_off"), TextCatalog.string("common_off")])
        XCTAssertEqual(n.statusSpoken, TextCatalog.string("ble_status_scooter_off"))
        XCTAssertFalse(n.connectedTone, "orange")
        var on = RidingSnapshot()
        m.status(&on, ready: true, linkUp: true, phase: .ready, mode: nil, recordingMs: nil, now: clock.nowMs, wallNow: 0, off: false)
        XCTAssertEqual(on.statusRungs.first, TextCatalog.string("riding_status_connected_mode_short"))
        XCTAssertTrue(on.connectedTone)
        m.close()
    }

    /// F23: a ride started from the record disc asks for notifications from that tap, as the Ride page's Record does.
    func testTheRecordDiscAsksForNotifications() {
        connect()
        let m = open()
        standStill(m)
        XCTAssertEqual(center.prompts, 0)
        awaitLibrary()
        m.recordTap(); settle()
        XCTAssertTrue(app.rides.recording)
        XCTAssertEqual(center.prompts, 1, "iOS's prompt, from the tap")
        m.recordTap(); settle()
        XCTAssertFalse(app.rides.recording)
        m.close()
    }

    // MARK: #725 r3 P3s

    /// r3 F01: a replay that the rides outdated while it ran answers those who asked before; one who asked after gets a
    /// fresh replay, never the stale answer.
    func testALateAskAfterARideEndedGetsAFreshReplay() {
        app.rides.rangeQueue.suspend()
        var first = 0, late = 0
        let replays = app.rides.rangeReplays
        app.rides.learnedRangeEstimate(profile: "p") { _ in first += 1 }
        app.rides.rangeGeneration += 1   // a ride ended during the replay
        app.rides.learnedRangeEstimate(profile: "p") { _ in late += 1 }
        XCTAssertEqual(app.rides.rangeReplays, replays + 1, "one replay running")
        app.rides.rangeQueue.resume()
        for _ in 0..<20 where late == 0 { app.rides.rangeQueue.sync {}; RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertEqual(first, 1)
        XCTAssertEqual(late, 1)
        XCTAssertEqual(app.rides.rangeReplays, replays + 2, "the late ask had its own replay")
    }

    /// r3 F12: a lock tap while another setting's write waits for its readback is held behind it (gate WAIT), never
    /// refused as busy; it goes out once that write settles.
    func testALockTapBehindAnotherWriteWaits() throws {
        connect()
        let m = open()
        standStill(m)
        let c = try XCTUnwrap(app.connection)
        // Another setting's write in flight: the first available control with another value to go to.
        let s = try XCTUnwrap(c.session)
        let other = s.decisions().first { $0.feature != "lock" && $0.available && $0.values.count > 1 }
        let d = try XCTUnwrap(other, "a writable control on the double")
        var sent = false
        for value in d.values {
            if case .sent = c.change(d.feature, to: value) { sent = true; break }
        }
        XCTAssertTrue(sent, "the other write went out: \(d.feature)")
        XCTAssertEqual(m.lockGate(c.session).gate, .wait, "behind another write")
        XCTAssertTrue(m.lockGate(c.session).otherWrite)
        let wasLocked = c.controls.lock.state == .locked
        m.lockTap(!wasLocked)
        XCTAssertNil(m.lockNote, "not refused as busy")
        XCTAssertTrue(m.lockQueue.waiting, "held")
        for _ in 0..<5 { clock.advance(1_000); settle() }
        XCTAssertEqual(lockFrames().count, 1, "it went out once the other write settled")
        m.close()
    }

    /// r3 F07: the waiting look clears as soon as the readback confirms, not a refresh later.
    func testTheLockBarStopsWaitingAtTheReadback() throws {
        connect()
        let m = open()
        standStill(m)
        let c = try XCTUnwrap(app.connection)
        let wasLocked = c.controls.lock.state == .locked
        m.lockTap(!wasLocked); settle()
        XCTAssertEqual(lockFrames().count, 1, "sent at once while still")
        var steps = 0
        while c.controls.lock.pending && steps < 40 { clock.advance(50); settle(); steps += 1 }
        XCTAssertFalse(c.controls.lock.pending, "confirmed")
        XCTAssertLessThan(steps * 50, 1_000, "within the readback, not at the next refresh")
        // The queue lets go one main-queue hop after the readback clears pending (#812's app job, Dec 4): that hop runs
        // with the fake clock stopped, so the release comes with the readback, never a later refresh (#814 review).
        let deadline = Date().addingTimeInterval(1)
        while m.lockQueue.waiting && Date() < deadline { settle() }
        XCTAssertFalse(m.lockQueue.waiting, "the queue let go with the readback")
        m.close()
    }

    /// r3 F13: the clock chip's fit is worked out again when the 12/24-hour setting changes.
    func testTheClockChipFitFollowsTheHourFormat() {
        connect()
        let m = open()
        settings.set("12h", forKey: PrefsRegistry.App.timeFormat.name)
        _ = m.chipFit(key: "row|chip_1|300|large") { RidingChipFit.choose([[10]], gap: 8, room: 300) }
        let made = m.chipFitsMade
        _ = m.chipFit(key: "row|chip_1|300|large") { RidingChipFit.choose([[10]], gap: 8, room: 300) }
        XCTAssertEqual(m.chipFitsMade, made, "latched")
        settings.set("24h", forKey: PrefsRegistry.App.timeFormat.name)
        _ = m.chipFit(key: "row|chip_1|300|large") { RidingChipFit.choose([[10]], gap: 8, room: 300) }
        XCTAssertEqual(m.chipFitsMade, made + 1, "the hour format is in the key")
        m.close()
    }

    /// r3 F20: while a held tap waits, VoiceOver offers no action word (the bar says Updating; a double tap takes the held
    /// tap back, as Android's switch keeps its confirmed state for TalkBack).
    func testAHeldTapOffersNoActionToVoiceOver() throws {
        connect()
        let m = open()
        standStill(m)
        let c = try XCTUnwrap(app.connection)
        let wasLocked = c.controls.lock.state == .locked
        transport.ride(speedTenths: 8); clock.advance(500); settle()
        m.lockTap(!wasLocked); settle()
        let held = c.controls.lock.holding(m.lockQueue.requestedTarget)
        XCTAssertTrue(held.pending)
        XCTAssertNil(held.accessibilityHint, "no Lock or Unlock offered while it waits")
        XCTAssertNotNil(held.target, "a tap still takes it back")
        XCTAssertNotNil(c.controls.lock.accessibilityHint, "the confirmed bar keeps its action word")
        m.close()
    }

    // MARK: riding mode's settings: each one's effect, and the phone always put back

    private func fixed(_ level: Float) {
        settings.set(RidingBrightness.FIXED, forKey: RidingBrightness.MODE_KEY)
        settings.set(level, forKey: RidingBrightness.FIXED_KEY)
    }

    private func assertBack(_ label: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(phone.brightness, 0.5, "\(label): the phone's brightness", file: file, line: line)
        XCTAssertFalse(phone.idle, "\(label): auto-lock back", file: file, line: line)
        XCTAssertFalse(phone.hold, "\(label): rotation free", file: file, line: line)
        XCTAssertNil(phone.savedBrightness, "\(label): nothing left to restore", file: file, line: line)
    }

    /// Screen brightness: Phone leaves the screen alone; Fixed sets its level, − and + move it, and every way out puts the
    /// phone's own back (closing riding mode, Volt leaving the screen and coming back, Volt ended inside riding mode).
    func testBrightnessAppliesAndAlwaysComesBack() {
        connect()
        // Phone: never touched.
        var m = open()
        XCTAssertTrue(phone.levels.isEmpty, "Phone never sets the screen")
        m.close()
        assertBack("Phone, closed")
        // Fixed: its level, the slider's steps, back on close.
        fixed(0.9)
        m = open()
        XCTAssertEqual(phone.brightness, 0.9, accuracy: 0.0001)
        XCTAssertTrue(m.snapshot.sliderShown)
        let notch = m.snapshot.notch
        m.brightnessStep(-1)
        XCTAssertEqual(m.snapshot.notch, notch - 1)
        XCTAssertLessThan(phone.brightness, 0.9)
        m.close()
        assertBack("Fixed, closed")
        // Leaving Volt and coming back.
        m = open()
        m.setForeground(false)
        XCTAssertEqual(phone.brightness, 0.5, "out of sight: the phone's own")
        XCTAssertFalse(phone.idle)
        m.setForeground(true)
        XCTAssertNotEqual(phone.brightness, 0.5, "back in front: riding mode's again")
        m.close()
        assertBack("after the background")
        // Volt ended inside riding mode: the next launch's owner puts it back.
        _ = open()
        XCTAssertEqual(phone.savedBrightness, 0.5, "kept across a crash")
        let next = RidingPhone()
        next.attach(phone, memory: phone)
        XCTAssertEqual(phone.brightness, 0.5, "the relaunch put it back")
        XCTAssertNil(phone.savedBrightness)
    }

    /// Screen rotation: Lock on open holds the orientation (the default), Follow phone lets it turn; both let go on every
    /// way out.
    func testRotationLockAndFollowAndAlwaysLetGo() {
        connect()
        var m = open()
        XCTAssertTrue(phone.hold, "Lock on open is the default")
        m.setForeground(false)
        XCTAssertTrue(phone.hold, "held while riding mode is open, as Android's activity keeps its lock")
        m.setForeground(true)
        m.close()
        assertBack("Lock, closed")
        settings.set(RidingRotation.FOLLOW, forKey: RidingRotation.KEY)
        m = open()
        XCTAssertFalse(phone.hold, "Follow phone")
        settings.set(RidingRotation.LOCK, forKey: RidingRotation.KEY)
        clock.advance(1_000); settle()
        XCTAssertTrue(phone.hold, "a change applies at the next look")
        m.close()
        assertBack("Follow then Lock, closed")
    }

    /// Keep screen awake: riding mode keeps the screen on whatever the Recording settings switch says (KeepScreenOn:
    /// resumed and riding shown), and lets auto-lock back on leaving.
    func testRidingModeKeepsTheScreenAwakeWhateverTheSwitch() {
        settings.set(false, forKey: KeepScreenOn.SETTING_KEY)
        connect()
        let m = open()
        XCTAssertTrue(phone.idle, "riding mode is a handlebar display")
        m.setForeground(false)
        XCTAssertFalse(phone.idle)
        m.setForeground(true)
        XCTAssertTrue(phone.idle)
        m.close()
        XCTAssertFalse(phone.idle)
    }

    /// Hide status bar and Show seconds on clock: off unless stored true (a malformed value reads off), as Android's.
    func testStatusBarAndClockSecondsReadAndroidsValues() {
        XCTAssertFalse(RidingBars.hidesStatusBar(settings.object(forKey: RidingBars.HIDE_STATUS_BAR_KEY) as? Bool))
        settings.set(true, forKey: RidingBars.HIDE_STATUS_BAR_KEY)
        XCTAssertTrue(RidingBars.hidesStatusBar(settings.object(forKey: RidingBars.HIDE_STATUS_BAR_KEY) as? Bool))
        settings.set("yes", forKey: RidingClockSeconds.KEY)
        XCTAssertFalse(RidingClockSeconds.on(settings.object(forKey: RidingClockSeconds.KEY)))
        connect()
        settings.set(true, forKey: RidingClockSeconds.KEY)
        let m = open()
        let samples = m.chipSamples(RidingLayout.CLOCK)
        let times = samples.filter { $0 != RidingShownFormat.noValue }
        XCTAssertFalse(times.isEmpty)
        XCTAssertTrue(times.allSatisfy { $0.filter { $0 == ":" }.count == 2 }, "seconds in every clock sample: \(samples)")
        m.close()
    }

    // MARK: night vision

    /// The schedule across midnight on the scripted wall clock: custom 22:00 to 06:00 in Boise, on at 22:00 and through
    /// midnight, off at 06:00; the settings page's next-switch line says when.
    func testACustomScheduleAcrossMidnight() {
        settings.set(NightSchedule.SCHEDULED, forKey: NightSchedule.MODE_KEY)
        settings.set(NightSchedule.CUSTOM, forKey: NightSchedule.SCHEDULE_KEY)
        settings.set(22 * 60, forKey: NightSchedule.START_KEY)
        settings.set(6 * 60, forKey: NightSchedule.END_KEY)
        connect()
        var wall = boise(2026, 12, 3, 21, 59)
        let zone = TimeZone(identifier: "America/Boise")!
        let m = RidingModel(app: app, clock: clock, settings: settings, phone: owner, wall: { wall }, zone: { zone })
        m.start()
        let steps: [((Int, Int, Int, Int, Int), Bool)] = [
            ((2026, 12, 3, 21, 59), false), ((2026, 12, 3, 22, 0), true), ((2026, 12, 3, 23, 59), true),
            ((2026, 12, 4, 0, 0), true), ((2026, 12, 4, 5, 59), true), ((2026, 12, 4, 6, 0), false), ((2026, 12, 4, 21, 59), false)]
        for (t, night) in steps {
            wall = boise(t.0, t.1, t.2, t.3, t.4)
            clock.advance(1_000); settle()
            XCTAssertEqual(m.snapshot.night, night, "\(t)")
        }
        m.close()
        let state = RidingNightArea.state(settings, zone: zone, nowMs: boise(2026, 12, 3, 21, 0))
        XCTAssertEqual(state.nextMs, boise(2026, 12, 3, 22, 0))
        let line = RidingSettingsContent.nextText(scheduled: true, state: state, now: boise(2026, 12, 3, 21, 0), clock: { _ in "22:00" })
        XCTAssertEqual(line, TextCatalog.string("riding_night_next_on", "22:00"))
        XCTAssertNil(RidingSettingsContent.nextText(scheduled: false, state: state, now: 0, clock: { _ in "" }))
    }

    /// The fade: 450 ms eased in and out on the scripted clock, the filter and the dimmed brightness together; at once
    /// with reduce motion, and at once on opening.
    func testNightVisionFadesOverFourHundredFiftyMilliseconds() {
        RidingModel.reduceMotionOverride = false
        fixed(0.9)
        connect()
        let m = open()
        XCTAssertEqual(m.snapshot.nightAmount, 0, "opens as it is, no fade")
        let day = phone.brightness
        settings.set(NightSchedule.ON, forKey: NightSchedule.MODE_KEY)
        clock.advance(1_000); settle()
        XCTAssertTrue(m.snapshot.night)
        let start = m.snapshot.nightAmount
        XCTAssertLessThan(start, 0.05, "starts from the day look")
        clock.advance(224); settle()
        let half = m.snapshot.nightAmount
        XCTAssertGreaterThan(half, 0.3); XCTAssertLessThan(half, 0.7)
        XCTAssertLessThan(phone.brightness, day, "the brightness dims with it")
        XCTAssertGreaterThan(phone.brightness, Double(NightVision.level(Float(day))))
        clock.advance(240); settle()
        XCTAssertEqual(m.snapshot.nightAmount, 1, "done at 450 ms")
        XCTAssertEqual(phone.brightness, Double(NightVision.level(Float(day))), accuracy: 0.0001)
        // And back, at once with reduce motion.
        RidingModel.reduceMotionOverride = true
        settings.set(NightSchedule.OFF, forKey: NightSchedule.MODE_KEY)
        clock.advance(1_000); settle()
        XCTAssertEqual(m.snapshot.nightAmount, 0)
        XCTAssertEqual(phone.brightness, day, accuracy: 0.0001)
        XCTAssertEqual(RidingModel.eased(0), 0); XCTAssertEqual(RidingModel.eased(1), 1)
        XCTAssertEqual(RidingModel.eased(0.5), 0.5, accuracy: 0.0001)
        m.close()
    }

    /// Sunset from: the last recorded ride's area only once the rider agreed (riding_night_ride_area = allow), else the
    /// time zone's city; Volt never asks the phone for its location for this.
    func testSunsetFromTheRideAreaOnlyWithConsent() throws {
        let journals = app.rides.phoneDirectory
        let journal = try PhoneRideJournal(directory: journals)
        let wall = boise(2026, 12, 1, 12, 0)
        try journal.start("r1", wallMs: wall, monoMs: 0)
        try journal.appendBatch("r1", journal: PhoneRideJournal.row("GPS", wall + 1_000, 1_000,
                                                                    [.double(47.61), .double(-122.33), .double(10), .double(5), .double(0), .double(20), .double(3)]),
                                motion: "")
        try journal.stop("r1", wallMs: wall + 60_000, monoMs: 60_000)
        settings.set(NightSchedule.SCHEDULED, forKey: NightSchedule.MODE_KEY)
        settings.set(NightSchedule.SUN, forKey: NightSchedule.SCHEDULE_KEY)
        let zone = TimeZone(identifier: "America/Boise")!
        XCTAssertTrue(RidingSettingsSections.asksConsent(settings), "sunset with no answer yet asks")
        XCTAssertEqual(RidingNightArea.state(settings, zone: zone, nowMs: wall).source, .ZONE, "no answer: the zone")
        settings.set(NightSchedule.AREA_DECLINE, forKey: NightSchedule.AREA_KEY)
        XCTAssertFalse(RidingSettingsSections.asksConsent(settings))
        var read = false
        RidingNightArea.readRideArea(journals) { read = true }
        for _ in 0..<50 where !read { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertEqual(RidingNightArea.state(settings, zone: zone, nowMs: wall).source, .ZONE, "declined: the zone even with a ride")
        settings.set(NightSchedule.AREA_ALLOW, forKey: NightSchedule.AREA_KEY)
        let place = try XCTUnwrap(RidingNightArea.place(settings, zone: zone))
        XCTAssertEqual(place.latitude, 47.6, accuracy: 0.0001, "rounded to 0.1°")
        XCTAssertEqual(RidingNightArea.state(settings, zone: zone, nowMs: wall).source, .RIDE)
        // Riding mode reads it when it opens with the consent given.
        RidingNightArea.reset()
        connect()
        let m = open()
        for _ in 0..<50 where !RidingNightArea.rideAreaRead { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertEqual(RidingNightArea.place(settings, zone: zone)?.latitude ?? 0, 47.6, accuracy: 0.0001)
        m.close()
    }

    // MARK: riding alerts (the banner)

    /// An alert in sight while riding mode is open: the banner takes it, never the dialog.
    private func alertOpen() -> RidingModel {
        app.chargeAlerts.visibleSource = { true }
        app.chargeAlerts.ridingOpen = { true }
        connect()
        return open()
    }

    /// Each alert's words, as Android's banner shows them: the full title, the short rung, then the icon alone; VoiceOver
    /// reads the full title and the alert's sentence.
    func testEachAlertsBannerWords() {
        let low = RidingAlert(event: .low, level: 20, id: 1, seenMs: 0, sounded: false, text: "My scooter is at 19%.")
        XCTAssertEqual(low.titles, ["Battery below 20%", "Below 20%"])
        XCTAssertEqual(low.spoken, "Battery below 20%. My scooter is at 19%.")
        XCTAssertEqual(RidingAlert(event: .charge, level: 80, id: 1, seenMs: 0, sounded: false, text: "").titles, ["Charged to 80%", "Charged"])
        XCTAssertEqual(RidingAlert(event: .full, level: 100, id: 1, seenMs: 0, sounded: false, text: "").titles, ["Fully charged", "Full"])
        XCTAssertEqual(RidingAlert.stopLabels, ["Stop sound", "Stop"])
    }

    /// A silent alert: shown at once (the dialog never), for ten seconds in view on the scripted clock, then gone for good.
    func testASilentAlertShowsTenSecondsInViewThenGoes() throws {
        let m = alertOpen()
        app.chargeAlerts.renderRidingAlert(.low, level: 20, sounding: false)
        m.refresh()
        let look = try XCTUnwrap(m.snapshot.alert, "the banner")
        XCTAssertNil(app.chargeAlerts.pending, "no dialog over riding mode")
        XCTAssertEqual(look.titles.first, "Battery below 20%")
        XCTAssertFalse(look.sounding)
        clock.advance(9_000); settle()
        XCTAssertNotNil(m.snapshot.alert, "9 s in view")
        clock.advance(1_100); settle()
        XCTAssertNil(m.snapshot.alert, "gone after 10 s in view")
        clock.advance(5_000); settle()
        XCTAssertNil(m.snapshot.alert, "never again")
        m.close()
        XCTAssertNil(app.chargeAlerts.pending, "shown: nothing follows when riding mode closes")
    }

    /// Under the tune sheet a silent alert waits and its time stands still; it shows for its ten seconds once the sheet
    /// closes. Leaving riding mode before it was ever seen hands it back to Volt's dialog.
    func testASilentAlertWaitsUnderTheTuneSheetAndIsNeverLost() {
        let m = alertOpen()
        standStill(m)
        XCTAssertTrue(m.openPicker())
        app.chargeAlerts.renderRidingAlert(.charge, level: 80, sounding: false)
        clock.advance(1_000); settle()
        XCTAssertNil(m.snapshot.alert, "waits under the sheet")
        clock.advance(20_000); settle()
        XCTAssertNil(m.snapshot.alert)
        m.pickerDismissed()
        clock.advance(1_000); settle()
        XCTAssertNotNil(m.snapshot.alert, "its ten seconds start once the sheet closes")
        clock.advance(8_000); settle()
        XCTAssertNotNil(m.snapshot.alert)
        m.close()
        // Unseen case: a new alert under the sheet, then riding mode closes.
        let again = open()
        standStill(again)
        XCTAssertTrue(again.openPicker())
        app.chargeAlerts.renderRidingAlert(.low, level: 20, sounding: false)
        clock.advance(1_000); settle()
        XCTAssertNil(again.snapshot.alert)
        again.close()
        XCTAssertEqual(app.chargeAlerts.pending?.event, .low, "never seen: back to the dialog in view (RidingAlert.Leave.DIALOG)")
    }

    /// A sounding alert stays while the alarm sounds, with Stop sound; Stop ends the alarm and the banner. A newer alert
    /// replaces the one showing, and a close meant for the older one leaves it.
    func testASoundingAlertStaysUntilStopAndANewerOneReplaces() throws {
        let m = alertOpen()
        app.chargeAlerts.renderRidingAlert(.charge, level: 80, sounding: true)
        m.refresh()
        let first = try XCTUnwrap(m.snapshot.alert)
        XCTAssertTrue(first.sounding, "Stop sound")
        clock.advance(30_000); settle()
        XCTAssertEqual(m.snapshot.alert?.id, first.id, "stays while it sounds")
        app.chargeAlerts.renderRidingAlert(.full, level: 100, sounding: true)
        clock.advance(1_000); settle()
        let second = try XCTUnwrap(m.snapshot.alert)
        XCTAssertNotEqual(second.id, first.id, "the newer one replaces it: never stacked")
        app.chargeAlerts.closeRidingAlert(first.id)
        XCTAssertTrue(app.chargeAlerts.sounding, "an old close leaves the newer one")
        m.closeAlert()
        XCTAssertFalse(app.chargeAlerts.sounding, "Stop sound ends the alarm")
        XCTAssertNil(m.snapshot.alert)
        m.close()
        XCTAssertNil(app.chargeAlerts.pending)
    }

    /// Leaving riding mode while an alarm sounds keeps its timeout with Stop on the notice where notices are allowed,
    /// and stops it where they aren't (RidingAlert.leave).
    func testLeavingWithASoundingAlarm() {
        let m = alertOpen()
        app.chargeAlerts.renderRidingAlert(.charge, level: 80, sounding: true)
        m.refresh()
        XCTAssertNotNil(m.snapshot.alert)
        center.permissionNow = .denied
        app.notices.refresh()
        settle()
        m.close()
        XCTAssertFalse(app.chargeAlerts.sounding, "no notice to stop it: it stops now")
        XCTAssertNil(app.chargeAlerts.pending)
    }

    // MARK: Keep screen awake while recording (Recording settings)

    /// Keep screen awake (on by default) keeps the screen on while a ride records with Volt in front, outside riding mode
    /// too; off, only riding mode does; leaving riding mode never lets auto-lock back while the recording wants it.
    func testKeepScreenAwakeWhileRecording() {
        connect()
        let host = RidingHost()
        host.phone = owner
        host.makeControls = { nil }
        host.keepAwakeForRecording(app, active: true)
        XCTAssertFalse(phone.idle, "nothing recording")
        awaitLibrary()
        XCTAssertEqual(app.rides.start(), .started)
        settle()
        host.keepAwakeForRecording(app, active: true)
        XCTAssertTrue(phone.idle, "recording, in front, the default on")
        host.keepAwakeForRecording(app, active: false)
        XCTAssertFalse(phone.idle, "out of sight")
        host.keepAwakeForRecording(app, active: true)
        _ = host.open(app)
        host.riderClosed()
        XCTAssertTrue(phone.idle, "leaving riding mode keeps it while the ride records")
        settings.set(false, forKey: KeepScreenOn.SETTING_KEY)
        host.keepAwakeForRecording(app, active: true)
        XCTAssertFalse(phone.idle, "the switch off")
        _ = app.rides.stop()
        settle()
    }

    // MARK: #748 r1 P3s

    /// F01 + F07: the host re-judges Keep screen awake the moment its switch changes and the moment a recording starts,
    /// ends or is recovered (RideController's active ride), with no other change of the app.
    func testKeepScreenAwakeFollowsTheSwitchAndTheRecordingAtOnce() {
        connect()
        let host = RidingHost()
        host.phone = owner
        host.makeControls = { nil }
        host.watch(app)
        host.keepAwakeForRecording(app, active: true)
        XCTAssertFalse(phone.idle, "nothing recording")
        awaitLibrary()
        XCTAssertEqual(app.rides.start(), .started)
        XCTAssertTrue(phone.idle, "the recording's start, at once")
        settings.set(false, forKey: KeepScreenOn.SETTING_KEY)
        awaitIdle(false, "the switch off, at once (offline too: no connection change needed)")
        settings.set(true, forKey: KeepScreenOn.SETTING_KEY)
        awaitIdle(true, "and on again")
        settings.set("x", forKey: "unrelated_key")
        settle()
        XCTAssertTrue(phone.idle, "another setting changes nothing")
        _ = app.rides.stop()
        awaitIdle(false, "the recording's end")
        host.keepAwakeForRecording(app, active: false)
        app.awaitPhoneSaved() // the stop's phone save is over before the next start (#866's gate)
        XCTAssertEqual(app.rides.start(), .started, "a real recording, so the check below means something")
        settle()
        XCTAssertFalse(phone.idle, "out of sight: a recording keeps nothing awake")
        _ = app.rides.stop()
        settle()
    }

    /// F05: a scene rebuilt after the link was lost while Volt was away shows Home, as Android's restore does
    /// (RidingSession.Resume.restoresHome), judged on the host's process-wide link log.
    func testARebuiltSceneShowsHomeWhenTheLinkWasLostAway() {
        connect()
        let host = RidingHost()
        host.phone = owner
        host.makeControls = { nil }
        let m = host.open(app)!
        clock.advance(2_000); settle()
        XCTAssertTrue(m.linkLog === host.linkLog, "one log for the process")
        m.setForeground(false)
        transport.drop()
        settle()
        host.sceneTornDown()
        XCTAssertNil(host.sceneAttached(app, active: true), "Home, not riding mode")
        XCTAssertNil(host.model)
        XCTAssertNil(host.sceneAttached(app, active: true), "and nothing kept")
        XCTAssertFalse(phone.idle)
        XCTAssertEqual(phone.brightness, 0.5)
    }

    /// F06: a rebuilt scene's riding mode takes the scene's state: in front, its keep-awake and brightness apply at once;
    /// still away, they wait, and the leave it was torn down in still counts on return.
    func testARebuiltSceneTakesTheScenesState() {
        fixed(0.9)
        connect()
        let host = RidingHost()
        host.phone = owner
        host.makeControls = { nil }
        var m = host.open(app)!
        clock.advance(2_000); settle()
        m.setForeground(false)
        XCTAssertFalse(phone.idle)
        XCTAssertEqual(phone.brightness, 0.5)
        host.sceneTornDown()
        m = host.sceneAttached(app, active: true)!
        XCTAssertTrue(owner.foreground, "in front again")
        XCTAssertTrue(phone.idle, "awake at once")
        XCTAssertEqual(phone.brightness, 0.9, accuracy: 0.0001, "riding mode's brightness at once")
        // Rebuilt while still away: nothing applies until Volt is in front.
        m.setForeground(false)
        host.sceneTornDown()
        m = host.sceneAttached(app, active: false)!
        XCTAssertFalse(phone.idle)
        XCTAssertEqual(phone.brightness, 0.5)
        m.setForeground(true)
        XCTAssertTrue(phone.idle)
        host.riderClosed()
        assertBack("closed after the rebuilds")
    }

    /// #764 r1 F01: a rebuild in the background that goes Home (the link lost while away) leaves no background state
    /// behind: riding mode opened later applies its keep-awake and brightness at once.
    func testARidingModeAfterADiscardedBackgroundRestoreApplies() {
        fixed(0.9)
        connect()
        let host = RidingHost()
        host.phone = owner
        host.makeControls = { nil }
        let m = host.open(app, active: true)!
        clock.advance(2_000); settle()
        m.setForeground(false)
        transport.drop()
        settle()
        host.sceneTornDown()
        XCTAssertNil(host.sceneAttached(app, active: false), "restored Home in the background")
        XCTAssertTrue(owner.foreground, "leaving put the phone's state back")
        for _ in 0..<12 where app.connection?.phase != .ready { clock.advance(250); settle() }
        let later = host.open(app, active: true)!
        XCTAssertTrue(phone.idle, "keep-awake applies at once")
        XCTAssertEqual(phone.brightness, 0.9, accuracy: 0.0001, "and the brightness")
        later.setForeground(false)
        XCTAssertFalse(phone.idle)
        host.riderClosed()
        assertBack("closed")
        // Opened while Volt is away: nothing applies until it's in front.
        let away = host.open(app, active: false)!
        XCTAssertFalse(phone.idle)
        XCTAssertEqual(phone.brightness, 0.5)
        away.setForeground(true)
        XCTAssertTrue(phone.idle)
        host.riderClosed()
        assertBack("closed again")
    }

    /// #764 r2 P3: riding mode opened while Volt is away touches nothing on the phone: no brightness or keep-awake set
    /// and put back in the same turn. It applies both once Volt is in front.
    func testAnOpenWhileAwayTouchesNothing() {
        fixed(0.9)
        connect()
        let host = RidingHost()
        host.phone = owner
        host.makeControls = { nil }
        phone.levels = []
        phone.idles = []
        let m = host.open(app, active: false)!
        clock.advance(2_000); settle()
        XCTAssertEqual(phone.levels, [], "no brightness written")
        XCTAssertFalse(phone.idles.contains(true), "keep-awake never on")
        XCTAssertNil(phone.savedBrightness, "nothing to restore")
        m.setForeground(true)
        XCTAssertTrue(phone.idle, "awake once in front")
        XCTAssertEqual(phone.brightness, 0.9, accuracy: 0.0001, "riding mode's brightness once in front")
        host.riderClosed()
        assertBack("closed")
    }

    /// F08: a stopped-only tap whose frame is still queued behind a read when the scooter starts rolling is cancelled:
    /// nothing goes out and the bar goes back with the moving words (holdUnsent).
    func testAQueuedLockTapStaysHeldToTheStop() throws {
        connect()
        let m = open()
        standStill(m)
        let c = try XCTUnwrap(app.connection)
        let wasLocked = c.controls.lock.state == .locked
        let scooter = try XCTUnwrap(transport.scooter)
        // A read in flight for a second: the tap's frame queues behind it.
        scooter.writeDelayMs = 1_000
        let before = scooter.written.count
        for _ in 0..<400 where scooter.written.count == before { clock.advance(10) }
        XCTAssertGreaterThan(scooter.written.count, before, "a read went out")
        m.lockTap(!wasLocked)
        XCTAssertEqual(c.session?.pendingChange?.request.feature, "lock", "admitted, queued behind the read")
        XCTAssertTrue(lockFrames().isEmpty)
        transport.ride(speedTenths: 120)
        clock.advance(2_000); settle()
        XCTAssertTrue(lockFrames().isEmpty, "never sent once rolling")
        XCTAssertFalse(m.lockQueue.waiting)
        XCTAssertEqual(m.lockNote, CapabilityResolver.text(.moving))
        m.close()
    }

    /// F09: the lock gate asks about the direction tapped (decisionOnceIdle admits the value): with a warning showing,
    /// an unlock is open and a lock refused.
    func testTheLockGateAsksForTheDirectionTapped() throws {
        connect()
        let m = open()
        standStill(m)
        var warning = [UInt8](repeating: 0, count: 9)
        warning[1] = 5
        transport.scooter?.push(0x90, warning)
        clock.advance(100); settle()
        let s = try XCTUnwrap(app.connection?.session)
        XCTAssertTrue(s.runtime.warningActive)
        XCTAssertEqual(m.lockGate(s, target: true).gate, .refuse, "locking with a warning")
        XCTAssertEqual(m.lockGate(s, target: false).gate, .open, "unlocking is the recovery path")
        m.close()
    }

    /// F04: Halo's caption dims by its own reading: the battery's sample, or the speed ring with no live speed.
    func testTheRingCaptionDimsByItsOwnReading() throws {
        connect()
        let m = open()
        for _ in 0..<3 { transport.ride(speedTenths: 250); clock.advance(1_000); settle() }
        let now = clock.nowMs
        let context = RidingShownContext(nowMs: now, units: "mi", tenthsOn: true, simulating: false, temperatureUnit: "c", driveMode: nil, clock: "")
        var n = RidingSnapshot()
        n.ringTop = 20
        m.ring(&n, content: RidingLayout.RING_SPEED, now: now, units: "mi", context: context)
        XCTAssertNotNil(n.ringCaption, "this ride's max")
        XCTAssertFalse(n.ringCaptionDim, "a live speed")
        let battery = try XCTUnwrap(m.session.values.reading(RidingValues.BATTERY_KEY, now))
        m.ring(&n, content: RidingLayout.BATTERY, now: now, units: "mi", context: context)
        XCTAssertEqual(n.ringCaptionDim, battery.stale)
        // A minute on with no reports: the battery's sample is stale, the speed gone.
        let later = now + 60_000
        let old = try XCTUnwrap(m.session.values.reading(RidingValues.BATTERY_KEY, later))
        XCTAssertTrue(old.stale)
        m.ring(&n, content: RidingLayout.BATTERY, now: later, units: "mi", context: context)
        XCTAssertTrue(n.ringCaptionDim, "a stale battery dims its caption whatever the speed")
        m.ring(&n, content: RidingLayout.RING_SPEED, now: later, units: "mi", context: context)
        XCTAssertTrue(n.ringCaptionDim, "no live speed: the max caption dims")
        m.close()
    }

    /// F02 + F03: custom night times are clock times on every day, the two DST days included (22:00 stays 22:00), and the
    /// wheel follows Volt's 12/24-hour setting, not the phone's.
    func testNightTimesKeepTheirClockOnDSTDaysAndTheWheelFollowsVolt() {
        let zone = TimeZone(identifier: "America/Boise")!
        var c = Calendar(identifier: .gregorian)
        c.timeZone = zone
        for day in [(2026, 3, 8), (2026, 11, 1), (2026, 12, 3)] {
            let noon = Date(timeIntervalSince1970: Double(boise(day.0, day.1, day.2, 12, 0)) / 1000)
            let at = RidingNightTimes.date(minutes: 22 * 60, on: noon, zone: zone)
            XCTAssertEqual(c.component(.hour, from: at), 22, "\(day)")
            XCTAssertEqual(c.component(.minute, from: at), 0)
            XCTAssertEqual(RidingNightTimes.minutes(at, zone: zone), 22 * 60, "Done saves what it shows")
            XCTAssertEqual(RidingNightTimes.minutes(RidingNightTimes.date(minutes: 6 * 60 + 30, on: noon, zone: zone), zone: zone), 6 * 60 + 30)
        }
        // The old way (start of day + minutes) was an hour off on those days.
        let march = Date(timeIntervalSince1970: Double(boise(2026, 3, 8, 12, 0)) / 1000)
        XCTAssertEqual(c.component(.hour, from: c.startOfDay(for: march).addingTimeInterval(22 * 3600)), 23)
        let us = Locale(identifier: "en_US")
        settings.set("24h", forKey: PrefsRegistry.App.timeFormat.name)
        XCTAssertEqual(RidingNightTimes.pickerLocale(settings, base: us, phone24Hour: false).hourCycle, .zeroToTwentyThree)
        settings.set("12h", forKey: PrefsRegistry.App.timeFormat.name)
        XCTAssertEqual(RidingNightTimes.pickerLocale(settings, base: Locale(identifier: "de_DE"), phone24Hour: true).hourCycle, .oneToTwelve)
    }

    /// F10: switched off while recording, the pill names it (Scooter off, Off where it doesn't fit) taking turns with the
    /// time, held on the words with motion off; VoiceOver hears the time and Scooter off.
    func testAnOffScooterIsNamedWhileRecording() {
        connect()
        let m = open()
        let off = TextCatalog.string("ble_status_scooter_off")
        var n = RidingSnapshot()
        m.status(&n, ready: true, linkUp: true, phase: .ready, mode: nil, recordingMs: 65_000, now: 0, wallNow: 0, off: true)
        XCTAssertEqual(n.pillLook, .RECORDING_PROBLEM)
        XCTAssertEqual(n.statusRungs, [off, TextCatalog.string("common_off")], "motion off: held on the words")
        XCTAssertEqual(n.statusSpoken, TextCatalog.string("riding_reading_spoken",
                                                          TextCatalog.plural("riding_status_recording_spoken_minutes", 1, 1), off))
        RidingModel.reduceMotionOverride = false
        m.status(&n, ready: true, linkUp: true, phase: .ready, mode: nil, recordingMs: 65_000, now: 0, wallNow: 0, off: true)
        XCTAssertEqual(n.statusRungs, [TextCatalog.string("riding_status_recording", RidingShownFormat.clockText(65_000)), RidingShownFormat.clockText(65_000)], "the time's half")
        m.status(&n, ready: true, linkUp: true, phase: .ready, mode: nil, recordingMs: 65_000, now: RecordingPill.ALTERNATE_MS, wallNow: 0, off: true)
        XCTAssertEqual(n.statusRungs.first, off, "the words' half")
        m.status(&n, ready: true, linkUp: true, phase: .ready, mode: nil, recordingMs: 65_000, now: 0, wallNow: 0, off: false)
        XCTAssertEqual(n.pillLook, .RECORDING)
        XCTAssertEqual(n.statusRungs.first, TextCatalog.string("riding_status_recording", RidingShownFormat.clockText(65_000)))
        m.close()
    }

    /// F12: under an inline alert banner VoiceOver skips only what it covers; Back stays reachable.
    func testBackStaysReachableBesideAnInlineAlert() {
        XCTAssertEqual(RidingTopBar.hidden(alertOver: true), [.status, .warning, .tune, .moon])
        XCTAssertFalse(RidingTopBar.hidden(alertOver: true).contains(.back))
        XCTAssertTrue(RidingTopBar.hidden(alertOver: false).isEmpty)
    }
}
