// Lane RB4: riding mode's lock never names a state before the scooter confirms it, and riding mode's message follow-ups
// (FOLLOWUPS.md "Riding follow-ups from #1052 r2" and "RB4 additions"). Renders are written only with RENDER_DIR set
// (remote-test.sh --renders).

import SwiftUI
import XCTest
import VoltKit
@testable import Volt

/// ProtocolTest's identity (tests/ProtocolTest.java); no other key material appears in these tests.
private let testKey = "860012345678"

private final class HonestyTransport: ConnectionTransport {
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

private final class HonestyPhone: RidingPhoneControls, RidingPhoneMemory {
    var brightness = 0.5
    var idle = false
    var hold = false
    var savedBrightness: Double?
    func setIdleTimerDisabled(_ disabled: Bool) { idle = disabled }
    func holdOrientation(_ hold: Bool) { self.hold = hold }
}

final class RidingHonestyTests: XCTestCase {
    private var suite: String!
    private var settings: UserDefaults!
    private var clock: ManualScheduler!
    private var transport: HonestyTransport!
    private var app: AppModel!
    private var scooter: SavedScooter!
    private var root: URL!
    private var phone: HonestyPhone!
    private var owner: RidingPhone!

    override func setUp() {
        suite = "volt-riding-honesty-\(UUID().uuidString)"
        settings = UserDefaults(suiteName: suite)!
        settings.set(false, forKey: PrefsRegistry.App.phoneGps.name)
        AppModel.makeNoticeCenter = { FakeNoticeCenter() }
        clock = ManualScheduler()
        root = FileManager.default.temporaryDirectory.appendingPathComponent(suite, isDirectory: true)
        app = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: settings,
                       makeScheduler: { [unowned self] in self.clock }, policyClock: clock, ridesRoot: root)
        historyOffIfListed(app)
        app.rides.timerTicks = false
        app.makeTransport = { [unowned self] _, _ in
            let t = HonestyTransport(scheduler: self.clock, candidate: ScooterCandidate(peripheralID: self.scooter.peripheralID!))
            self.transport = t
            return t
        }
        scooter = SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:01", advertisedPid: "25382")
        app.store.put(scooter)
        try? app.keys.save(testKey, for: scooter.id)
        phone = HonestyPhone()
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
        awaitPrior(m)
        return m
    }

    private func awaitPrior(_ m: RidingModel) {
        let deadline = Date().addingTimeInterval(30)
        while !m.session.priorSet && Date() < deadline {
            app.rides.rangeQueue.sync {}
            app.rides.drain()
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        XCTAssertTrue(m.session.priorSet, "the learned prior landed")
        settle()
    }

    private func pick(_ frame: String) {
        let config = RidingConfig(UserDefaultsPrefStorage(settings), profileId: scooter.id.uuidString)
        let layout = config.layout()
        _ = layout.setFrame(frame)
        config.save(layout)
    }

    /// A short roll, then standing still until the stopped controls show.
    private func stop(_ m: RidingModel) {
        for _ in 0..<4 { transport.ride(speedTenths: 60); clock.advance(1_000); settle() }
        transport.ride(speedTenths: 0)
        for _ in 0..<10 where !m.snapshot.stoppedShown { clock.advance(1_000); settle() }
        XCTAssertTrue(m.snapshot.stoppedShown, "the stopped controls show")
    }

    private func lockFrames() -> [MutationFrame] { transport.all.flatMap { $0.changes }.filter { $0.request.feature == "lock" } }

    private func word(_ bar: ControlPanel.LockBar, riding: Bool = true) -> String {
        LockWaitLook.shownWord(knobLocked: bar.pendingLocks ?? (bar.state != .unlocked), bar: bar, waitSaysUpdating: riding)
    }

    private func looksLocked(_ bar: ControlPanel.LockBar, riding: Bool = true) -> Bool {
        LockWaitLook.looksLocked(knobLocked: bar.pendingLocks ?? (bar.state != .unlocked), bar: bar, waitSaysUpdating: riding)
    }

    /// Riding mode stopped with a Lock tap sent and its readback held back (the scooter answers after a second): the
    /// waiting state, then the readback.
    private func waitingTap(_ m: RidingModel) throws -> (c: ScooterConnection, was: ControlPanel.LockBar.State) {
        stop(m)
        let c = try XCTUnwrap(app.connection)
        let was = c.controls.lock.state
        XCTAssertTrue(was == .locked || was == .unlocked, "the lock's side is known: \(was)")
        try XCTUnwrap(transport.scooter).writeDelayMs = 1_000
        m.lockTap(was != .locked)
        settle()
        return (c, was)
    }

    // MARK: (a) the lock's honesty

    /// (a) The decision table's waiting rows: a sent tap waiting for its readback, and a tap the queue holds for a full
    /// stop, say Updating… in the confirmed state's colours, and VoiceOver says the confirmed state and Updating; only
    /// the readback brings the new word. Clean Home's compact bar keeps Android's asked-side word. Lock sends exactly one
    /// frame, as on main.
    func testTheRidingLockSaysUpdatingUntilTheScooterConfirms() throws {
        pick(RidingLayout.FOCUS)
        connect()
        let m = open()
        defer { m.close() }
        let (c, was) = try waitingTap(m)
        let bar = RidingLock.bar(m, c)
        XCTAssertTrue(bar.pending, "the change waits for its readback")
        XCTAssertEqual(bar.state, was, "nothing confirmed yet")
        XCTAssertEqual(word(bar), ControlsText.lockUpdating, "riding mode never reads Locked or Unlocked before the readback")
        XCTAssertNotEqual(word(bar), ControlsText.lockLocked)
        XCTAssertNotEqual(word(bar), ControlsText.lockUnlocked)
        XCTAssertEqual(looksLocked(bar), was == .locked, "the colours stay the confirmed state's")
        XCTAssertEqual(bar.pendingLocks, was != .locked, "the knob goes to the asked side")
        XCTAssertEqual(bar.accessibilityLabel, was == .locked ? ControlsText.lockSwitchLocked : ControlsText.lockSwitchUnlocked,
                       "VoiceOver: the confirmed state")
        XCTAssertNil(bar.accessibilityHint, "and no action while it waits")
        XCTAssertEqual(word(bar, riding: false), was == .locked ? ControlsText.lockUnlocked : ControlsText.lockLocked,
                       "Clean Home's switch keeps Android's asked-side word")
        // The readback.
        for _ in 0..<40 where c.controls.lock.pending { clock.advance(250); settle() }
        let done = RidingLock.bar(m, c)
        XCTAssertFalse(done.pending)
        XCTAssertEqual(done.state, was == .locked ? .unlocked : .locked, "confirmed")
        XCTAssertEqual(word(done), was == .locked ? ControlsText.lockUnlocked : ControlsText.lockLocked, "the new word, on its readback")
        XCTAssertEqual(looksLocked(done), done.state == .locked)
        XCTAssertEqual(lockFrames().count, 1, "exactly one lock frame, as main sends")
    }

    /// (a) A tap the queue holds for a full stop (LockBar.holding) reads Updating… too, and taken back (or timed out,
    /// refused, or dropped with the controls) the bar is the confirmed one again: its word, its colours.
    func testAHeldTapReadsUpdatingAndGoesBackToTheConfirmedWord() throws {
        pick(RidingLayout.FOCUS)
        connect()
        let m = open()
        defer { m.close() }
        stop(m)
        let c = try XCTUnwrap(app.connection)
        let confirmed = c.controls.lock
        XCTAssertFalse(confirmed.pending)
        let held = confirmed.holding(confirmed.state != .locked)
        XCTAssertTrue(held.pending)
        XCTAssertEqual(word(held), ControlsText.lockUpdating)
        XCTAssertEqual(looksLocked(held), confirmed.state == .locked)
        XCTAssertEqual(held.accessibilityLabel, confirmed.accessibilityLabel, "VoiceOver keeps the confirmed state")
        let back = confirmed.holding(nil)
        XCTAssertEqual(word(back), confirmed.state == .locked ? ControlsText.lockLocked : ControlsText.lockUnlocked)
        XCTAssertEqual(looksLocked(back), confirmed.state == .locked)
        // No scooter state at all (unknown) while something waits: Updating…, the neutral look.
        let unknown = ControlPanel.Snapshot.empty.lock.holding(true)
        XCTAssertEqual(word(unknown), ControlsText.lockUpdating)
        XCTAssertTrue(looksLocked(unknown))
        // Disconnected: the last-known words, never a bare Locked or Unlocked.
        let offline = ControlPanel.Snapshot.empty.lock
        XCTAssertFalse(offline.live)
        XCTAssertNotEqual(offline.word, ControlsText.lockLocked)
        XCTAssertNotEqual(offline.word, ControlsText.lockUnlocked)
    }

    // MARK: (b) a notice's page kept

    /// (b) A maintenance notice tapped while riding mode is up opens its page under it, and leaving riding mode (the
    /// rider's close or an automatic end) lands there, not on Home, once; a later close lands on Home again. A tap with
    /// riding mode closed changes nothing about the next close.
    func testANoticeOpenedWhileRidingIsWhereLeavingLands() throws {
        connect()
        app.select(scooter.id)
        let host = RidingHost()
        host.phone = owner
        host.makeControls = { nil }
        host.motionOn = { false }
        let router = Router()
        var homes = 0
        host.showHome = { [weak router] in homes += 1; router?.path = [] }
        let tap = Notices.Opened(kind: .maintenance, scope: scooter.id.uuidString)

        XCTAssertNotNil(host.open(app))
        NoticeTaps.route(tap, model: app, router: router, riding: host)
        XCTAssertEqual(router.path, [.service, .maintenance], "the page opens under riding mode")
        host.riderClosed()
        XCTAssertEqual(homes, 0, "the rider's close keeps it")
        XCTAssertEqual(router.path, [.service, .maintenance])

        XCTAssertNotNil(host.open(app))
        host.riderClosed()
        XCTAssertEqual(homes, 1, "a later close lands on Home")
        XCTAssertEqual(router.path, [])

        XCTAssertNotNil(host.open(app))
        NoticeTaps.route(tap, model: app, router: router, riding: host)
        host.drop()
        XCTAssertEqual(homes, 1, "an automatic end keeps it too")
        XCTAssertEqual(router.path, [.service, .maintenance])

        // Riding mode closed: the page opens as before, and the next close is Home's.
        router.path = []
        NoticeTaps.route(tap, model: app, router: router, riding: host)
        XCTAssertEqual(router.path, [.service, .maintenance])
        XCTAssertFalse(host.noticeRouted)
        XCTAssertNotNil(host.open(app))
        host.riderClosed()
        XCTAssertEqual(homes, 2)
    }

    // MARK: (d) held words never replace a newer message; (e) a note from before riding mode floats

    /// (d) Words held under the tune menu (a lock note that came while it was up) never replace a message said after them
    /// ("Paused: storage full", said meanwhile): the newer one stays when the sheet closes and the held words go. With
    /// nothing newer showing (the newer one already gone, or only an older one up), they show as before.
    @MainActor func testHeldWordsNeverReplaceANewerMessage() throws {
        pick(RidingLayout.FOCUS)
        connect()
        let m = open()
        defer { m.close() }
        stop(m)
        XCTAssertTrue(m.openPicker())
        m.lockBarNote("Lock not confirmed.")
        XCTAssertEqual(m.heldWords, "Lock not confirmed.", "held under the sheet")
        app.rides.notifyLong(L.ridePausedStorage)
        let newer = try XCTUnwrap(app.rides.message)
        m.pickerDismissed()
        XCTAssertEqual(app.rides.message, newer, "the newer message stays")
        XCTAssertNil(m.heldWords, "and the older held words go")
        // The newer one gone by the time the sheet closes: nothing to replace, the held words show.
        XCTAssertTrue(m.openPicker())
        m.lockBarNote("Not this time.")
        app.rides.notifyLong(L.ridePausedStorage)
        app.rides.withdrawMessage(L.ridePausedStorage)
        m.pickerDismissed()
        XCTAssertEqual(app.rides.message?.text, "Not this time.")
        // An older message up when the words were held: they are the newer, and replace it as before.
        app.rides.notify("Older")
        XCTAssertTrue(m.openPicker())
        m.lockBarNote("Newest.")
        m.pickerDismissed()
        XCTAssertEqual(app.rides.message?.text, "Newest.")
        // Riding mode's own words showing when a sheet opens, and nothing said meanwhile: they come back, as before.
        XCTAssertTrue(m.openPicker())
        XCTAssertEqual(m.heldWords, "Newest.")
        m.pickerDismissed()
        XCTAssertEqual(app.rides.message?.text, "Newest.")
    }

    /// (e) A lock note Home's bar already shows when riding mode opens (a Home-started change the scooter refused) floats
    /// as riding mode appears, once; riding mode opened with no note floats nothing.
    @MainActor func testALockNoteFromBeforeRidingModeFloatsWhenItAppears() throws {
        pick(RidingLayout.FOCUS)
        connect()
        let quiet = open()
        XCTAssertNil(app.rides.message, "no note, nothing floats")
        quiet.close()
        let c = try XCTUnwrap(app.connection)
        let side = c.controls.lock.state
        try XCTUnwrap(transport.scooter).refusesChanges = 1
        c.lock(side != .locked)
        for _ in 0..<40 where c.controls.lock.note == nil { clock.advance(250); settle() }
        let note = try XCTUnwrap(c.controls.lock.note, "Home's bar has a note")
        app.rides.withdrawMessage(app.rides.message?.text ?? "")
        let m = open()
        defer { m.close() }
        let floated = try XCTUnwrap(app.rides.message, "the note floats as riding mode appears")
        XCTAssertEqual(floated.text, note)
        XCTAssertTrue(floated.long)
        settle()
        XCTAssertEqual(app.rides.message?.serial, floated.serial, "once")
    }

    // MARK: renders

    private static let windows: [(CGFloat, CGFloat)] = [(375, 667), (393, 852), (440, 956)]

    private func shoot<V: View>(_ name: String, _ dir: String, _ view: @escaping () -> V) throws {
        for (width, height) in Self.windows {
            for style in [UIUserInterfaceStyle.dark, .light] {
                for (size, tag) in [(DynamicTypeSize.large, "default"), (.accessibility5, "largest")] {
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
                    let file = "rb4-\(name)-w\(Int(width))-\(style == .dark ? "dark" : "light")-\(tag).png"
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

    /// (a) Focus stopped with a Lock tap waiting for its readback (Updating…, the confirmed colours, the spinner on the
    /// asked side), then the readback (the new word).
    func testTheWaitingLockRender() throws {
        let dir = try renderDir
        pick(RidingLayout.FOCUS)
        connect()
        let m = open()
        defer { m.close() }
        let (c, _) = try waitingTap(m)
        XCTAssertTrue(RidingLock.bar(m, c).pending)
        try shoot("lock-waiting", dir) { RidingView(model: m, leave: {}) }
        for _ in 0..<40 where c.controls.lock.pending { clock.advance(250); settle() }
        XCTAssertFalse(c.controls.lock.pending)
        try shoot("lock-confirmed", dir) { RidingView(model: m, leave: {}) }
    }
}
