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

    // MARK: #1056 r1 F02: a refusal under a riding sheet waits for it

    /// The review's order: Lock tapped while still rolling, the tune menu's editor opened at once, the refusal comes under
    /// it. It buzzes then, waits while the sheet is up, and shows for its full long toast once the sheet closes.
    @MainActor func testARefusalUnderTheEditorWaitsForItToClose() throws {
        pick(RidingLayout.FOCUS)
        connect()
        let m = open()
        stop(m)
        let wasLocked = app.connection?.controls.lock.state == .locked
        transport.ride(speedTenths: 8); clock.advance(500); settle()
        m.lockTap(!wasLocked); settle()
        XCTAssertTrue(m.lockQueue.waiting)
        XCTAssertTrue(m.openPicker(), "the tune menu opens while the stopped controls show")
        VoltHaptics.played = []
        for _ in 0..<7 { transport.ride(speedTenths: 8); clock.advance(1_000); settle() }
        let moving = CapabilityResolver.text(.moving)
        XCTAssertEqual(m.lockNote, moving)
        XCTAssertEqual(VoltHaptics.played, ["reject"], "the buzz comes with the refusal")
        XCTAssertNotEqual(app.rides.message?.text, moving, "nothing floats under the sheet")
        XCTAssertEqual(m.heldWords, moving)
        m.pickerDismissed()
        let shown = try XCTUnwrap(app.rides.message, "the sheet closed: the words show")
        XCTAssertEqual(shown.text, moving)
        XCTAssertTrue(shown.long, "the whole 3.5 s from now")
        XCTAssertNil(m.heldWords)
        XCTAssertEqual(VoltHaptics.played, ["reject"], "no second buzz")
        m.close()
    }

    /// The other order: the words showing, then a sheet opens (the editor, or Range at this pace's): they come down at once
    /// and show again for a full long toast when it closes. Held words go with riding mode, and a message that isn't
    /// riding mode's own stays put.
    @MainActor func testARefusalShowingWhenASheetOpensShowsAgainAfter() throws {
        pick(RidingLayout.FOCUS)
        connect()
        let m = open()
        stop(m)
        let moving = CapabilityResolver.text(.moving)
        m.lockBarNote(moving)
        let first = try XCTUnwrap(app.rides.message)
        XCTAssertTrue(m.openPicker())
        XCTAssertNil(app.rides.message, "taken down under the sheet")
        XCTAssertEqual(m.heldWords, moving)
        m.pickerDismissed()
        let again = try XCTUnwrap(app.rides.message)
        XCTAssertEqual(again.text, moving)
        XCTAssertNotEqual(again.serial, first.serial, "shown afresh, for its full time")
        // Range at this pace's sheet holds the same way.
        m.learningSheet = RidingModel.LearningSheet(why: .LEARNING, title: "Range", lines: [])
        XCTAssertNil(app.rides.message)
        m.learningSheet = nil
        XCTAssertEqual(app.rides.message?.text, moving)
        // Another part of Volt's message is never taken down by a riding sheet.
        app.rides.notify("Elsewhere")
        XCTAssertTrue(m.openPicker())
        XCTAssertEqual(app.rides.message?.text, "Elsewhere")
        XCTAssertNil(m.heldWords)
        // Held when riding mode closes: dropped.
        m.lockBarNote("Lock not confirmed.")
        XCTAssertEqual(m.heldWords, "Lock not confirmed.")
        m.close()
        XCTAssertNil(m.heldWords)
        XCTAssertEqual(app.rides.message?.text, "Elsewhere", "nothing shows after closing")
    }

    // MARK: #1056 r1 F05: a cancelled drag never latches its notch

    /// Track.dragged as gesture state (cleared when the system cancels a touch), and a touch on a notch − or + has moved
    /// the level off picks it again even if the touch had picked it before.
    @MainActor func testTheTrackPicksANotchTheButtonsMovedOff() throws {
        XCTAssertTrue(RidingBrightnessTrack.picks(5, dragged: -1, shown: 6), "a new touch")
        XCTAssertFalse(RidingBrightnessTrack.picks(5, dragged: 5, shown: 5), "the same notch in one drag: once")
        XCTAssertTrue(RidingBrightnessTrack.picks(5, dragged: 5, shown: 6), "a latch left by a cancelled drag, then +: picks")
        pick(RidingLayout.FOCUS)
        connect()
        let m = open()
        m.brightnessTouch(5)
        let latched = m.snapshot.notch
        XCTAssertEqual(latched, 5)
        m.brightnessStep(1)
        XCTAssertEqual(m.snapshot.notch, 6)
        VoltHaptics.played = []
        if RidingBrightnessTrack.picks(5, dragged: latched, shown: m.snapshot.notch) { m.brightnessTouch(5) }
        XCTAssertEqual(m.snapshot.notch, 5, "the tap on the latched notch lands")
        XCTAssertEqual(VoltHaptics.played, ["tick"])
        m.close()
        let views = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../Sources/Views").standardized
        let source = try String(contentsOf: views.appendingPathComponent("Riding/RidingView.swift"), encoding: .utf8)
        XCTAssertTrue(source.contains("@GestureState private var dragged"), "cleared on a cancelled touch")
    }

    // MARK: #1056 r1 F01: unit-line chips clear a moved battery's strip

    /// ChipsHead.unitLinePlace measures the number view alone: the unit line's box is the number's box less the strip
    /// under it while the strip fits, else the whole box.
    func testTheUnitLineBoxLeavesTheStripOut() {
        let box = CGSize(width: 669, height: 400)
        let less = RidingFocusHead<EmptyView>.numberBox(box, gauge: .STRIP_BELOW, maxSize: 200, unitBelow: true)
        XCTAssertEqual(less.height, box.height - CGFloat(RidingFocus.belowDp(.STRIP_BELOW)))
        XCTAssertEqual(less.width, box.width)
        XCTAssertEqual(RidingFocusHead<EmptyView>.numberBox(box, gauge: nil, maxSize: 200, unitBelow: true), box)
        XCTAssertEqual(RidingFocusHead<EmptyView>.numberBox(box, gauge: .BESIDE, maxSize: 200, unitBelow: true), box)
        let tiny = CGSize(width: 669, height: 30)
        XCTAssertEqual(RidingFocusHead<EmptyView>.numberBox(tiny, gauge: .STRIP_BELOW, maxSize: 200, unitBelow: true), tiny,
                       "no strip where it doesn't fit")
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
                                prefix: String = "rb3",
                                sizes: [(DynamicTypeSize, String)] = [(.large, "default"), (.accessibility5, "largest")],
                                _ view: @escaping () -> V) throws {
        for (width, height) in windows {
            for style in [UIUserInterfaceStyle.dark, .light] {
                for (size, label) in sizes {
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
                    let file = "\(prefix)-\(name)-w\(Int(width))-\(style == .dark ? "dark" : "light")-\(label).png"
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

    // MARK: P54 R1b

    private static let r1bWindows: [(CGFloat, CGFloat)] = [(375, 667), (393, 852)]
    private static let r1bSizes: [(DynamicTypeSize, String)] = [(.large, "default"), (.xxxLarge, "xxxl"), (.accessibility5, "ax5")]

    /// B N2: Trace with the speed big. Riding (the "Last …" line's room kept, empty), then 8 s with no reading (the line
    /// shows and the number keeps its size).
    func testR1bTraceLastLineRender() throws {
        let dir = try renderDir
        pick(RidingLayout.TRACE)
        connect()
        let m = open()
        ride(m, tenths: 184)
        XCTAssertNil(m.snapshot.speedLast)
        try shoot("trace-riding", dir, windows: Self.r1bWindows, prefix: "r1b", sizes: Self.r1bSizes) { RidingView(model: m, leave: {}) }
        for _ in 0..<8 { clock.advance(1_000); settle() }
        XCTAssertNotNil(m.snapshot.speedLast, "fixture: no reading for 8 s, the last speed shows")
        try shoot("trace-last", dir, windows: Self.r1bWindows, prefix: "r1b", sizes: Self.r1bSizes) { RidingView(model: m, leave: {}) }
        m.close()
    }

    /// B N2: Trace with the battery moved to the big number: no "Last …" line at all, even with the speed gone.
    func testR1bTraceBatteryBigRender() throws {
        let dir = try renderDir
        pick(RidingLayout.TRACE, ["big": RidingLayout.BATTERY])
        connect()
        let m = open()
        ride(m, tenths: 184)
        for _ in 0..<8 { clock.advance(1_000); settle() }
        try shoot("trace-battery-big", dir, windows: Self.r1bWindows, prefix: "r1b", sizes: Self.r1bSizes) { RidingView(model: m, leave: {}) }
        m.close()
    }

    /// Ranks 4 and 12: Focus with the brightness row (Fixed) and its sun label, night vision off and on.
    func testR1bBrightnessSunAndNightVisionRender() throws {
        let dir = try renderDir
        pick(RidingLayout.FOCUS)
        connect()
        let m = open()
        ride(m, tenths: 184)
        try shoot("focus-sun-night-off", dir, windows: Self.r1bWindows, prefix: "r1b", sizes: Self.r1bSizes) { RidingView(model: m, leave: {}) }
        RidingModel.nightAmountOverride = 1
        defer { RidingModel.nightAmountOverride = nil }
        clock.advance(1_000); settle()
        XCTAssertTrue(m.snapshot.night)
        try shoot("focus-sun-night-on", dir, windows: Self.r1bWindows, prefix: "r1b", sizes: [(.large, "default")]) { RidingView(model: m, leave: {}) }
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

    /// B28 and #1056 r1 F04: a Lock refusal floats over riding mode's own cover, above the stopped controls (never over
    /// Lock: its foot at least 8 pt over the switch's top), in Focus, Halo and Trace, with the slider (Fixed) and without
    /// it (the phone's brightness), at 375, 393 and 440 pt and the default and largest text; and at the foot while moving.
    /// The layout is checked every run; the pictures are written with RENDER_DIR set (dark and light).
    func testLockRefusalClearsTheStoppedControlsRender() throws {
        let dir = ProcessInfo.processInfo.environment["RENDER_DIR"]
        let moving = CapabilityResolver.text(.moving)
        connect()
        for frame in [RidingLayout.FOCUS, RidingLayout.HALO, RidingLayout.TRACE] {
            for slider in [true, false] {
                settings.set(slider ? RidingBrightness.FIXED : RidingBrightness.PHONE, forKey: RidingBrightness.MODE_KEY)
                pick(frame)
                let m = open()
                XCTAssertEqual(m.snapshot.sliderShown, slider)
                stop(m)
                let name = "lock-refused-\(frame)-\(slider ? "slider" : "phone")"
                try placeRefusal(name, dir, model: m, styles: dir == nil ? [.dark] : [.dark, .light]) { lock, message in
                    let lock = try XCTUnwrap(lock, "\(name): the Lock switch shows")
                    let message = try XCTUnwrap(message, "\(name): the message shows")
                    let capsuleFoot = message.maxY - CGFloat(ShortRideUndoLayout.margin)
                    XCTAssertGreaterThan(message.height, CGFloat(ShortRideUndoLayout.margin) + 20, "\(name): words laid out")
                    XCTAssertLessThanOrEqual(capsuleFoot, lock.minY - RidingMessageFloor.clear + 0.5, "\(name): clear of Lock")
                } refuse: { m.lockBarNote(moving) }
                m.close()
            }
        }
        // Moving: no stopped controls, the words at the foot.
        settings.set(RidingBrightness.PHONE, forKey: RidingBrightness.MODE_KEY)
        pick(RidingLayout.FOCUS)
        let m = open()
        ride(m, tenths: 184)
        try placeRefusal("lock-refused-moving", dir, model: m, styles: dir == nil ? [.dark] : [.dark, .light]) { lock, message in
            XCTAssertNil(lock, "moving: no Lock")
            let message = try XCTUnwrap(message)
            XCTAssertGreaterThan(message.maxY, 600, "at the foot")
        } refuse: { m.lockBarNote(moving) }
        m.close()
    }

    /// Riding mode's cover with a freshly floated message (each shot floats it again: it lasts 3.5 s), the Lock switch's
    /// and the message's frames read back, and the picture written when `dir` is given.
    private func placeRefusal(_ name: String, _ dir: String?, model: RidingModel, styles: [UIUserInterfaceStyle],
                              check: (CGRect?, CGRect?) throws -> Void, refuse: () -> Void) throws {
        let app = self.app!
        for (width, height) in Self.windows {
            for style in styles {
                for (size, label) in [(DynamicTypeSize.large, "default"), (.accessibility5, "largest")] {
                    var lock: CGRect?, message: CGRect?
                    refuse()
                    let view = RidingScreenCover(model: model, leave: {})
                        .environment(\.ridingLockFrame) { lock = $0 }
                        .environment(\.ridingMessageFrame) { if $0.height > CGFloat(ShortRideUndoLayout.margin) + 1 { message = $0 } }
                        .environmentObject(app)
                        .environment(\.dynamicTypeSize, size)
                    let host = UIHostingController(rootView: view)
                    host.overrideUserInterfaceStyle = style
                    let bounds = CGRect(x: 0, y: 0, width: width, height: height)
                    let window = UIWindow(frame: bounds)
                    window.overrideUserInterfaceStyle = style
                    window.rootViewController = host
                    window.makeKeyAndVisible()
                    host.view.frame = bounds
                    host.view.layoutIfNeeded()
                    RunLoop.main.run(until: Date().addingTimeInterval(0.4))
                    if let dir {
                        let format = UIGraphicsImageRendererFormat()
                        format.scale = 2
                        let image = UIGraphicsImageRenderer(bounds: bounds, format: format).image { _ in
                            host.view.drawHierarchy(in: bounds, afterScreenUpdates: true)
                        }
                        let file = "rb3-\(name)-w\(Int(width))-\(style == .dark ? "dark" : "light")-\(label).png"
                        try XCTUnwrap(image.pngData()).write(to: URL(fileURLWithPath: dir).appendingPathComponent(file))
                    }
                    window.isHidden = true
                    window.rootViewController = nil
                    try check(lock, message)
                }
            }
        }
    }

    /// #1056 r1 F01: the iPhone Duo open, Battery as Focus's big reading with its strip, chips on the unit line clear of it.
    func testFocusDuoBatteryChipsRender() throws {
        let dir = try renderDir
        pick(RidingLayout.FOCUS, ["big": RidingLayout.BATTERY, "chip_1": RidingLayout.BATTERY_TEMPERATURE, "chip_2": RidingLayout.CLOCK])
        connect()
        let m = open()
        ride(m, tenths: 184)
        try shoot("focus-duo-battery-chips", dir, windows: [(669, 951), (951, 669)]) { RidingView(model: m, leave: {}) }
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
