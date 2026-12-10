// The parity sweep's riding leftovers (lane RB3; B.md B21, B27-B32) in riding mode's model, and drawn: a refused Lock's
// words floating at the foot with the reject buzz (B28), the brightness track's touches (B21) and the highlight's growth
// samples (B32), then renders of a battery moved to Focus's big, highlight and bottom spots, Halo's Light cards, the
// sideways label cap, the floating refusal and the EU banner, at 375, 393 and 440 pt, dark and light, at the default and
// the largest text. The renders are written only with RENDER_DIR set (remote-test.sh --renders).

import SwiftUI
import XCTest
import VoltKit
@testable import Volt

/// ProtocolTest's identity (tests/ProtocolTest.java); no other key material appears in these tests.
private let testKey = "860012345678"

private final class LeftoversTransport: ConnectionTransport {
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
}

private final class LeftoversPhone: RidingPhoneControls, RidingPhoneMemory {
    var brightness = 0.5
    var savedBrightness: Double?
    func setIdleTimerDisabled(_ disabled: Bool) {}
    func holdOrientation(_ hold: Bool) {}
}

final class RidingLeftoversRenderTests: XCTestCase {
    private var suite: String!
    private var settings: UserDefaults!
    private var clock: ManualScheduler!
    private var transport: LeftoversTransport!
    private var app: AppModel!
    private var scooter: SavedScooter!
    private var root: URL!
    private var phone: LeftoversPhone!
    private var owner: RidingPhone!

    override func setUp() {
        suite = "volt-riding-leftovers-\(UUID().uuidString)"
        settings = UserDefaults(suiteName: suite)!
        settings.set(false, forKey: PrefsRegistry.App.phoneGps.name)
        // The slider row shows outside Phone mode: Fixed, so the track draws.
        settings.set(RidingBrightness.FIXED, forKey: RidingBrightness.MODE_KEY)
        AppModel.makeNoticeCenter = { FakeNoticeCenter() }
        clock = ManualScheduler()
        root = FileManager.default.temporaryDirectory.appendingPathComponent(suite, isDirectory: true)
        app = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: settings,
                       makeScheduler: { [unowned self] in self.clock }, policyClock: clock, ridesRoot: root)
        historyOffIfListed(app)
        app.rides.timerTicks = false
        app.makeTransport = { [unowned self] _, _ in
            let t = LeftoversTransport(scheduler: self.clock, candidate: ScooterCandidate(peripheralID: self.scooter.peripheralID!))
            self.transport = t
            return t
        }
        scooter = SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:01", advertisedPid: "25382")
        app.store.put(scooter)
        try? app.keys.save(testKey, for: scooter.id)
        phone = LeftoversPhone()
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

    private func settle() {
        for _ in 0..<5 {
            app.rides.drain()
            app.rides.rangeQueue.sync {}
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

    private func open() -> RidingModel {
        let m = RidingModel(app: app, clock: clock, settings: settings, phone: owner, wall: { [unowned self] in 1_783_000_000_000 + self.clock.nowMs },
                            zone: { TimeZone(identifier: "America/Boise")! })
        m.start()
        let deadline = Date().addingTimeInterval(30)
        while !m.session.priorSet && Date() < deadline {
            app.rides.rangeQueue.sync {}
            app.rides.drain()
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        XCTAssertTrue(m.session.priorSet, "the learned prior landed")
        settle()
        return m
    }

    private func pick(_ frame: String, _ spots: [String: String] = [:]) {
        let config = RidingConfig(UserDefaultsPrefStorage(settings), profileId: scooter.id.uuidString)
        let layout = config.layout()
        _ = layout.setFrame(frame)
        for (spot, content) in spots { XCTAssertTrue(layout.setContent(frame, spot, content), spot + " takes " + content) }
        config.save(layout)
    }

    private func ride(_ m: RidingModel, tenths: Int) {
        for _ in 0..<4 { transport.ride(speedTenths: tenths); clock.advance(1_000); settle() }
        XCTAssertFalse(m.snapshot.stoppedShown, "moving: no stopped controls")
    }

    /// Stops after a roll, as RidingControlsRenderTests.stop: the stopped controls show.
    private func stop(_ m: RidingModel) {
        ride(m, tenths: 60)
        transport.ride(speedTenths: 0)
        for _ in 0..<10 where !m.snapshot.stoppedShown { clock.advance(1_000); settle() }
        XCTAssertTrue(m.snapshot.stoppedShown, "the stopped controls show")
    }

    // MARK: B28 a refused Lock floats its words

    /// MainActivity.pumpLockQueue: a refused stopped-only tap buzzes (Haptics.reject) and toasts its words for a long
    /// toast's time. Here they float at the foot as Volt's own message (RideOverlay), never inside the stopped controls, and
    /// the refused tap sends nothing. A note the lock bar gets floats too, once: not the words a refusal just floated, and
    /// nothing after riding mode closes.
    @MainActor func testARefusedLockFloatsItsWordsAndBuzzes() throws {
        pick(RidingLayout.FOCUS)
        connect()
        let m = open()
        stop(m)
        ride(m, tenths: 184)
        let side = try XCTUnwrap(app.connection?.controls.lock.state)
        let frames = transport.all.flatMap { $0.changes }.filter { $0.request.feature == "lock" }.count
        VoltHaptics.played = []
        m.lockTap(side != .locked)
        settle()
        let moving = CapabilityResolver.text(.moving)
        XCTAssertEqual(VoltHaptics.played, ["reject"], "the reject buzz")
        let message = try XCTUnwrap(app.rides.message, "the words float at the foot")
        XCTAssertEqual(message.text, moving, "Home's words for moving")
        XCTAssertTrue(message.long, "Android's long toast: 3.5 s")
        XCTAssertEqual(m.lockNote, moving)
        XCTAssertEqual(transport.all.flatMap { $0.changes }.filter { $0.request.feature == "lock" }.count, frames, "nothing sent")
        // The bar's note with the same words floats nothing more; other words float once.
        m.lockBarNote(moving)
        XCTAssertEqual(app.rides.message?.serial, message.serial, "the same refusal isn't floated twice")
        m.lockBarNote(nil)
        XCTAssertEqual(app.rides.message?.serial, message.serial)
        m.lockBarNote("Lock not confirmed.")
        XCTAssertEqual(app.rides.message?.text, "Lock not confirmed.")
        let last = app.rides.message?.serial
        m.close()
        m.lockBarNote("After closing.")
        XCTAssertEqual(app.rides.message?.serial, last, "nothing floats once riding mode has closed")
    }

    /// The stopped controls hold no words of their own any more (the row never moves), and riding mode's lock bar has no
    /// note line under it.
    func testTheStoppedControlsHoldNoNote() throws {
        let views = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../Sources/Views").standardized
        let frames = try String(contentsOf: views.appendingPathComponent("Riding/RidingFrameViews.swift"), encoding: .utf8)
        XCTAssertFalse(frames.contains("model.lockNote"), "no inline note in the stopped controls")
        XCTAssertTrue(frames.contains("noteBelow: false"), "riding mode's lock bar shows no note line")
    }

    // MARK: B21 the track's touches

    /// RidingDisplay.Track: a touch on another notch chooses it and ticks; the notch already shown does nothing; nothing
    /// after riding mode closes.
    @MainActor func testTheTrackChoosesTheNotchUnderTheFinger() {
        pick(RidingLayout.FOCUS)
        connect()
        let m = open()
        XCTAssertTrue(m.snapshot.sliderShown, "Fixed: the slider row shows")
        let start = m.snapshot.notch
        XCTAssertGreaterThanOrEqual(start, 0)
        VoltHaptics.played = []
        m.brightnessTouch(start)
        XCTAssertEqual(VoltHaptics.played, [], "the notch shown: no tick, no change")
        let other = start == 3 ? 7 : 3
        m.brightnessTouch(other)
        XCTAssertEqual(m.snapshot.notch, other)
        XCTAssertEqual(VoltHaptics.played, ["tick"], "a new notch ticks")
        m.brightnessTouch(other)
        XCTAssertEqual(VoltHaptics.played, ["tick"])
        m.brightnessTouch(BrightnessCurve.NOTCHES)
        XCTAssertEqual(m.snapshot.notch, BrightnessCurve.NOTCHES)
        m.close()
        VoltHaptics.played = []
        m.brightnessTouch(0)
        m.brightnessStep(-1)
        XCTAssertEqual(VoltHaptics.played, [], "closed: nothing, from the track or from − and +")
    }

    // MARK: B32 the highlight's samples

    /// Cell.grows with widest(content): the readings whose widest values are known grow, from those values in the rider's
    /// units and clock; any other keeps its size.
    func testTheHighlightGrowsFromItsReadingsWidestValues() throws {
        pick(RidingLayout.FOCUS)
        connect()
        let m = open()
        let speed = try XCTUnwrap(m.highlightGrow(RidingLayout.SPEED, cap: 200))
        XCTAssertEqual(speed.cap, 200)
        XCTAssertEqual(speed.samples.map(\.main), ["888"])
        XCTAssertEqual(try XCTUnwrap(m.highlightGrow(RidingLayout.BATTERY, cap: 150)).samples.map(\.main), ["888"])
        XCTAssertEqual(try XCTUnwrap(m.highlightGrow(RidingLayout.MAX_SPEED, cap: 150)).samples.map { $0.main + $0.fraction }.first?.hasPrefix("888"), true)
        XCTAssertEqual(try XCTUnwrap(m.highlightGrow(RidingLayout.CLOCK, cap: 200)).samples.count, 2, "10:58:58 and 22:58:58")
        XCTAssertEqual(try XCTUnwrap(m.highlightGrow(RidingLayout.RIDE_TIME, cap: 200)).samples.count, 1)
        XCTAssertNil(m.highlightGrow(RidingLayout.RANGE_AT_PACE, cap: 200), "no known widest: keeps its size")
        XCTAssertNil(m.highlightGrow(RidingLayout.TRIP, cap: 200))
        XCTAssertNil(m.highlightGrow(nil, cap: 200))
        m.close()
    }

    // MARK: renders

    private static let windows: [(CGFloat, CGFloat)] = [(375, 667), (393, 852), (440, 956)]
    private static let sideways: [(CGFloat, CGFloat)] = [(667, 375), (852, 393), (956, 440)]

    private func shoot<V: View>(_ name: String, _ dir: String, windows: [(CGFloat, CGFloat)] = RidingLeftoversRenderTests.windows,
                                _ view: @escaping () -> V) throws {
        for (width, height) in windows {
            for style in [UIUserInterfaceStyle.dark, .light] {
                for (size, label) in [(DynamicTypeSize.large, "default"), (.accessibility5, "largest")] {
                    let host = UIHostingController(rootView: view().environment(\.dynamicTypeSize, size))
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
                    let file = "rb3-\(name)-w\(Int(width))-\(style == .dark ? "dark" : "light")-\(label).png"
                    try XCTUnwrap(image.pngData()).write(to: URL(fileURLWithPath: dir).appendingPathComponent(file))
                }
            }
        }
    }

    private var renderDir: String {
        get throws {
            guard let dir = ProcessInfo.processInfo.environment["RENDER_DIR"] else { throw XCTSkip("RENDER_DIR not set") }
            return dir
        }
    }

    /// B32 and B21: the battery moved to Focus's big number (its strip under it), highlight (segments beside) and a bottom
    /// tile (its bar), with the brightness track under the readings.
    func testFocusMovedBatteryRender() throws {
        let dir = try renderDir
        pick(RidingLayout.FOCUS, ["big": RidingLayout.BATTERY, "highlight": RidingLayout.BATTERY, "tile_2": RidingLayout.BATTERY])
        connect()
        let m = open()
        ride(m, tenths: 184)
        try shoot("focus-moved-battery", dir) { RidingView(model: m, leave: {}) }
        m.close()
    }

    /// B32: Focus's highlight showing the clock grows into its spare room (figures of one width).
    func testFocusHighlightGrowsRender() throws {
        let dir = try renderDir
        pick(RidingLayout.FOCUS, ["highlight": RidingLayout.CLOCK])
        connect()
        let m = open()
        ride(m, tenths: 184)
        try shoot("focus-highlight-grows", dir) { RidingView(model: m, leave: {}) }
        m.close()
    }

    /// B27 and B32: Halo's cards, chips, pill and ring track in the card colour (raised in Light), the battery moved to the
    /// range with its bar under the number.
    func testHaloCardsAndMovedBatteryRender() throws {
        let dir = try renderDir
        pick(RidingLayout.HALO, ["highlight": RidingLayout.BATTERY])
        connect()
        let m = open()
        ride(m, tenths: 184)
        try shoot("halo-cards-battery", dir) { RidingView(model: m, leave: {}) }
        m.close()
    }

    /// B31: sideways (under 420 tall) the labels stop at 1.15 times their size, at the largest text too.
    func testFocusSidewaysLabelCapRender() throws {
        let dir = try renderDir
        pick(RidingLayout.FOCUS, ["chip_1": RidingLayout.BATTERY_TEMPERATURE, "chip_2": RidingLayout.CLOCK])
        connect()
        let m = open()
        ride(m, tenths: 184)
        try shoot("focus-sideways-cap", dir, windows: Self.sideways) { RidingView(model: m, leave: {}) }
        m.close()
    }

    /// B28: a refused stopped-only Lock tap while moving: its words float at the foot (riding mode's message overlay).
    func testLockRefusalFloatsRender() throws {
        let dir = try renderDir
        pick(RidingLayout.FOCUS)
        connect()
        let m = open()
        stop(m)
        ride(m, tenths: 184)
        m.lockTap(app.connection?.controls.lock.state != .locked)
        settle()
        XCTAssertNotNil(app.rides.message)
        let app = self.app!
        try shoot("lock-refused", dir) {
            RidingView(model: m, leave: {})
                .overlay(alignment: .bottom) { RideOverlay(parts: .messages).padding(.bottom, 8) }
                .environmentObject(app)
        }
        m.close()
    }

    /// B30: the EU banner with Volt's line icons and Android's tint, on the page's background.
    func testEuBannerRender() throws {
        let dir = try renderDir
        try shoot("eu-banner", dir) {
            VStack(spacing: 16) {
                EuModelsBanner(dismiss: {})
                Spacer()
            }
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(VoltPalette.background)
        }
    }
}
