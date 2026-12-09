// Riding mode's controls drawn for the parity sweep's lane RB2 (B.md rows 6, 14-24): Focus, Halo and Trace moving with
// chips, Focus stopped (Lock and Record), and the tune menu open, at 375, 393 and 440 pt, dark and light. Written only
// with RENDER_DIR set (remote-test.sh --renders).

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

final class RidingControlsRenderTests: XCTestCase {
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


    private func pick(_ frame: String, _ chips: [String: String] = [:]) {
        let config = RidingConfig(UserDefaultsPrefStorage(settings), profileId: scooter.id.uuidString)
        let layout = config.layout()
        _ = layout.setFrame(frame)
        for (spot, content) in chips { XCTAssertTrue(layout.setContent(frame, spot, content)) }
        config.save(layout)
    }

    /// A stop after a short roll: the speed push needs a reading before it (the scooter double's first 0 alone reads as none).
    private func stop(_ m: RidingModel) {
        ride(m, tenths: 60)
        standStill(m)
    }

    private func ride(_ m: RidingModel, tenths: Int) {
        for _ in 0..<4 { transport.ride(speedTenths: tenths); clock.advance(1_000); settle() }
        XCTAssertFalse(m.snapshot.stoppedShown, "moving: no stopped controls")
    }

    /// The three phones' windows (iPhone SE/mini class, 16, 16 Pro Max), each in dark and light.
    private static let windows: [(CGFloat, CGFloat)] = [(375, 667), (393, 852), (440, 956)]

    /// The iPhone Duo's inner display open, upright and sideways (smallest side 669: Focus's chips go on the unit line).
    private static let duo: [(CGFloat, CGFloat)] = [(669, 951), (951, 669)]

    private func shoot<V: View>(_ name: String, _ dir: String, windows: [(CGFloat, CGFloat)] = RidingControlsRenderTests.windows,
                                _ view: @escaping () -> V) throws {
        for (width, height) in windows {
            for style in [UIUserInterfaceStyle.dark, .light] {
                let host = UIHostingController(rootView: view())
                host.overrideUserInterfaceStyle = style
                let bounds = CGRect(x: 0, y: 0, width: width, height: height)
                let window = UIWindow(frame: bounds)
                window.overrideUserInterfaceStyle = style
                window.rootViewController = host
                window.makeKeyAndVisible()
                host.view.frame = bounds
                host.view.layoutIfNeeded()
                RunLoop.main.run(until: Date().addingTimeInterval(0.6))
                let format = UIGraphicsImageRendererFormat()
                format.scale = 2
                let image = UIGraphicsImageRenderer(bounds: bounds, format: format).image { _ in
                    host.view.drawHierarchy(in: bounds, afterScreenUpdates: true)
                }
                window.isHidden = true
                window.rootViewController = nil
                let file = "rb2-\(name)-w\(Int(width))-\(style == .dark ? "dark" : "light").png"
                try XCTUnwrap(image.pngData()).write(to: URL(fileURLWithPath: dir).appendingPathComponent(file))
            }
        }
    }

    private var renderDir: String {
        get throws {
            guard let dir = ProcessInfo.processInfo.environment["RENDER_DIR"] else { throw XCTSkip("RENDER_DIR not set") }
            return dir
        }
    }

    /// Focus moving with three chips under the speed: the temperature and the clock (they name themselves) and Average speed.
    func testFocusMovingWithChipsRender() throws {
        let dir = try renderDir
        pick(RidingLayout.FOCUS, ["chip_1": RidingLayout.BATTERY_TEMPERATURE, "chip_2": RidingLayout.CLOCK, "chip_3": RidingLayout.AVERAGE_SPEED])
        connect()
        let m = open()
        ride(m, tenths: 184)
        try shoot("focus-moving-chips", dir) { RidingView(model: m, leave: {}) }
        m.close()
    }

    /// Row 23 on the iPhone Duo open: Focus's chips on the unit line beside the unit (RidingChipPlace.wide), not in rows.
    func testFocusChipsOnTheUnitLineDuoRender() throws {
        let dir = try renderDir
        pick(RidingLayout.FOCUS, ["chip_1": RidingLayout.BATTERY_TEMPERATURE, "chip_2": RidingLayout.CLOCK, "chip_3": RidingLayout.AVERAGE_SPEED])
        connect()
        let m = open()
        ride(m, tenths: 184)
        try shoot("focus-duo-chips", dir, windows: Self.duo) { RidingView(model: m, leave: {}) }
        m.close()
    }

    /// Halo moving with its default chips.
    func testHaloMovingRender() throws {
        let dir = try renderDir
        pick(RidingLayout.HALO)
        connect()
        let m = open()
        ride(m, tenths: 184)
        try shoot("halo-moving", dir) { RidingView(model: m, leave: {}) }
        m.close()
    }

    /// Trace moving with its default chip column.
    func testTraceMovingRender() throws {
        let dir = try renderDir
        pick(RidingLayout.TRACE)
        connect()
        let m = open()
        ride(m, tenths: 184)
        try shoot("trace-moving", dir) { RidingView(model: m, leave: {}) }
        m.close()
    }

    /// Focus stopped: Lock and Record over the power readout, the tune disc in the top bar.
    func testFocusStoppedControlsRender() throws {
        let dir = try renderDir
        pick(RidingLayout.FOCUS, ["chip_1": RidingLayout.BATTERY_TEMPERATURE, "chip_2": RidingLayout.CLOCK])
        connect()
        let m = open()
        stop(m)
        try shoot("focus-stopped", dir) { RidingView(model: m, leave: {}) }
        m.close()
    }

    /// The tune menu open on Halo.
    func testTuneMenuRender() throws {
        let dir = try renderDir
        pick(RidingLayout.HALO)
        connect()
        let m = open()
        stop(m)
        try shoot("tune-menu", dir) { RidingEditorSheet(model: m) }
        m.close()
    }
}

extension RidingControlsRenderTests {
    /// Row 26: Android's riding haptics: the moon, each brightness step and Record's start tick; a refused stopped Lock
    /// buzzes (Haptics.reject). Nothing else changes: the refused tap sends nothing.
    @MainActor func testRidingHaptics() {
        pick(RidingLayout.FOCUS)
        connect()
        let m = open()
        stop(m)
        VoltHaptics.played = []
        m.toggleNight()
        XCTAssertEqual(VoltHaptics.played, ["tick"], "the moon")
        m.brightnessStep(1)
        XCTAssertEqual(VoltHaptics.played, ["tick", "tick"], "a brightness step")
        m.recordTap()
        settle()
        XCTAssertEqual(VoltHaptics.played.first(where: { $0 != "tick" }), nil)
        XCTAssertEqual(VoltHaptics.played.count, 3, "Record's start")
        ride(m, tenths: 184)
        // Toward the other side from the confirmed one, as the bar taps (a tap toward the side already confirmed is no tap).
        let side = app.connection?.controls.lock.state
        XCTAssertTrue(side == .locked || side == .unlocked, "the lock's side is known: \(String(describing: side))")
        let wasLocked = side == .locked
        VoltHaptics.played = []
        m.lockTap(!wasLocked)
        settle()
        XCTAssertEqual(VoltHaptics.played, ["reject"], "a stopped-only Lock tap while moving is refused with a buzz")
        XCTAssertNotNil(m.lockNote)
        m.close()
    }

    /// Rows 7 and 13: every way out lands on Home, riding mode fading out over it for 220 ms (none with Reduce Motion); a
    /// reopen mid-fade takes the cover back at once.
    func testLeavingLandsOnHomeAndFadesOut() {
        connect()
        let host = RidingHost()
        host.phone = owner
        host.makeControls = { nil }
        var homes = 0
        host.showHome = { homes += 1 }
        host.motionOn = { true }
        var fadeEnds: [(TimeInterval, () -> Void)] = []
        host.afterFade = { fadeEnds.append(($0, $1)) }
        let first = host.open(app)
        XCTAssertNotNil(first)
        host.riderClosed()
        XCTAssertEqual(homes, 1)
        XCTAssertNil(host.model)
        XCTAssertTrue(host.fading === first, "drawn while it fades")
        let again = host.open(app)
        XCTAssertNil(host.fading, "a reopen takes the cover back")
        host.drop()
        XCTAssertEqual(homes, 2, "an automatic end lands on Home too")
        XCTAssertTrue(host.fading === again)
        XCTAssertEqual(fadeEnds.map(\.0), [RidingCrossfade.seconds, RidingCrossfade.seconds], "each fade ends after 220 ms")
        fadeEnds[0].1()
        XCTAssertTrue(host.fading === again, "the first fade's end leaves a later fade alone")
        fadeEnds[1].1()
        XCTAssertNil(host.fading, "gone after the crossfade")
        host.motionOn = { false }
        host.open(app)
        host.riderClosed()
        XCTAssertNil(host.fading, "Reduce Motion: no fade")
        XCTAssertEqual(homes, 3)
    }
}
