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
    /// The link lost (Bluetooth's disconnect).
    func drop() { events?.transportLost() }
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

    private func make() -> RidingModel {
        RidingModel(app: app, clock: clock, settings: settings, phone: owner, wall: { [unowned self] in 1_783_000_000_000 + self.clock.nowMs },
                    zone: { TimeZone(identifier: "America/Boise")! })
    }

    private func open() -> RidingModel {
        let m = make()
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

    /// The compact switch's word (HomeLockDrawing draws the bar's word, Updating… while a change waits).
    private func word(_ bar: ControlPanel.LockBar) -> String { bar.word }

    private func looksLocked(_ bar: ControlPanel.LockBar) -> Bool {
        LockWaitLook.looksLocked(knobLocked: bar.pendingLocks ?? (bar.state != .unlocked), bar: bar)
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
    /// the readback brings the new word. Home's bar says the same for the same change (every lock bar is honest). Lock
    /// sends exactly one frame, as on main.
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
        XCTAssertEqual(word(c.homeLockBar), ControlsText.lockUpdating, "Home's bar says Updating… for the same change")
        XCTAssertEqual(looksLocked(c.homeLockBar), was == .locked, "in the confirmed state's colours too")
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
        XCTAssertNil(LockBarGesture.tap(unknown), "#1068: no confirmed state, so no take-back drawn (the queue refuses it)")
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
        XCTAssertNil(host.noticeRoute)
        XCTAssertNotNil(host.open(app))
        host.riderClosed()
        XCTAssertEqual(homes, 2)
    }

    /// #1063 P3 (2): the notice's page is kept as a route, not a flag, so a scene rebuilt while riding mode is open (a new
    /// page stack) still lands there: when riding mode comes back and the rider closes it, and when it doesn't come back
    /// (the link lost while away). A later close lands on Home.
    func testANoticesPageSurvivesASceneRebuild() throws {
        connect()
        app.select(scooter.id)
        let host = RidingHost()
        host.phone = owner
        host.makeControls = { nil }
        host.motionOn = { false }
        var homes = 0
        func scene(_ router: Router) {
            host.showHome = { [weak router] in homes += 1; router?.path = [] }
            host.showPage = { [weak router] in router?.path = $0 }
        }
        let tap = Notices.Opened(kind: .maintenance, scope: scooter.id.uuidString)

        // Riding mode comes back in the new scene, then the rider closes it.
        let first = Router()
        scene(first)
        XCTAssertNotNil(host.open(app))
        NoticeTaps.route(tap, model: app, router: first, riding: host)
        XCTAssertEqual(host.noticeRoute, [.service, .maintenance])
        host.sceneTornDown()
        let second = Router()
        scene(second)
        XCTAssertNotNil(host.sceneAttached(app, active: true), "riding mode again")
        XCTAssertEqual(second.path, [], "under riding mode until it closes")
        host.riderClosed()
        XCTAssertEqual(homes, 0)
        XCTAssertEqual(second.path, [.service, .maintenance], "the new stack gets the notice's page")
        XCTAssertNil(host.noticeRoute)
        XCTAssertNotNil(host.open(app))
        host.riderClosed()
        XCTAssertEqual(homes, 1, "a later close lands on Home")

        // Riding mode doesn't come back (the link lost while away): the new scene shows the page.
        let m = try XCTUnwrap(host.open(app))
        NoticeTaps.route(tap, model: app, router: second, riding: host)
        m.setForeground(false)
        transport.drop()
        settle()
        host.sceneTornDown()
        let third = Router()
        scene(third)
        XCTAssertNil(host.sceneAttached(app, active: true), "Home's scene, not riding mode")
        XCTAssertEqual(third.path, [.service, .maintenance], "the page, not Home")
        XCTAssertNil(host.noticeRoute)
        XCTAssertEqual(homes, 1)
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

    // MARK: #1063 follow-ups: Home's queue in riding mode (F1, F3, F4)

    /// Another setting's write in flight (its answer held back), so a Home tap waits behind it in Home's queue.
    private func otherWriteInFlight(_ c: ScooterConnection) throws {
        var why: [String] = []
        for (feature, value) in [("cruise_control", 1), ("energy_recovery", 60), ("traction_control", 1)] {
            let r = c.change(feature, to: value)
            if case .sent = r { return }
            why.append("\(feature): \(r)")
        }
        XCTFail("no other setting could be written: \(why)")
    }

    /// F1: a Home tap Home's queue still holds (behind another write) reads Updating… on riding mode's lock too, in the
    /// confirmed state's colours, with VoiceOver's confirmed state, and a tap here would ask for the confirmed side (it
    /// takes Home's tap back: #1066 F05). Left alone, Home's tap goes out once when the other write settles, and the
    /// readback brings the new word.
    func testAHomeTapStillHeldReadsUpdatingInRidingMode() throws {
        pick(RidingLayout.FOCUS)
        connect()
        let m = open()
        defer { m.close() }
        stop(m)
        let c = try XCTUnwrap(app.connection)
        let confirmed = c.controls.lock
        let was = confirmed.state
        XCTAssertTrue(was == .locked || was == .unlocked)
        try XCTUnwrap(transport.scooter).writeDelayMs = 1_000
        try otherWriteInFlight(c)
        c.homeLockTap(was != .locked)
        XCTAssertTrue(c.homeLockQueue.waiting, "held behind the other write")
        XCTAssertEqual(lockFrames().count, 0)
        let bar = RidingLock.bar(m, c)
        XCTAssertTrue(bar.pending, "riding mode shows Home's held tap as waiting")
        XCTAssertEqual(bar.pendingLocks, was != .locked, "the knob on the asked side")
        XCTAssertEqual(word(bar), ControlsText.lockUpdating)
        XCTAssertEqual(looksLocked(bar), was == .locked, "the confirmed state's colours")
        XCTAssertEqual(bar.accessibilityLabel, confirmed.accessibilityLabel, "VoiceOver keeps the confirmed state")
        XCTAssertEqual(bar.target, was == .locked, "a tap here asks for the confirmed side, as Home's bar does")
        XCTAssertFalse(m.lockQueue.waiting, "nothing put in riding mode's queue")
        for _ in 0..<40 where lockFrames().isEmpty || c.controls.lock.pending { clock.advance(250); settle() }
        XCTAssertEqual(lockFrames().count, 1, "Home's tap goes out once")
        let done = RidingLock.bar(m, c)
        XCTAssertFalse(done.pending)
        XCTAssertEqual(done.state, was == .locked ? .unlocked : .locked)
        XCTAssertEqual(word(done), was == .locked ? ControlsText.lockUnlocked : ControlsText.lockLocked, "the new word on its readback")
    }

    /// F1 (the notes): a Home tap put back while riding mode is up (its hold ran out behind another write) floats Home's
    /// words over riding mode, as the bar's own notes do.
    @MainActor func testAHomeTapPutBackWhileRidingFloatsItsWords() throws {
        pick(RidingLayout.FOCUS)
        connect()
        let m = open()
        defer { m.close() }
        stop(m)
        let c = try XCTUnwrap(app.connection)
        let host = UIHostingController(rootView: RidingLock(model: m, connection: c))
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 375, height: 120))
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true; window.rootViewController = nil }
        settle()
        try XCTUnwrap(transport.scooter).acknowledgesChanges = false
        try otherWriteInFlight(c)
        c.homeLockTap(c.controls.lock.state != .locked)
        settle()
        XCTAssertTrue(c.homeLockQueue.waiting)
        clock.advance(LockTapQueue.holdMs + 200)
        settle()
        let words = TextCatalog.string("ble_lock_not_ready")
        XCTAssertEqual(c.homeLockNote, words, "put back")
        let floated = try XCTUnwrap(app.rides.message)
        XCTAssertEqual(floated.text, words, "Home's words float over riding mode")
        settle()
        XCTAssertEqual(app.rides.message?.serial, floated.serial, "once, with riding mode's lock drawn too")
        XCTAssertFalse(RidingLock.bar(m, c).pending, "and the bar is the confirmed one again")
        XCTAssertEqual(lockFrames().count, 0, "nothing sent")
    }

    // MARK: #1066 follow-ups (F01, F04, F05)

    /// #1066 F05: while Home's queue holds a tap (Unlock or Lock, behind another write), riding mode's lock shows it
    /// waiting, and a tap there takes it back, as Home's own second tap does (Android's one queue): the bar is the
    /// confirmed one again at once, riding mode's queue holds nothing, and no lock frame goes out, then or after the other
    /// write settles and Home's hold would have run out.
    func testARidingTapTakesHomesHeldTapBack() throws {
        pick(RidingLayout.FOCUS)
        connect()
        let m = open()
        defer { m.close() }
        stop(m)
        let c = try XCTUnwrap(app.connection)
        let confirmed = c.controls.lock
        let was = confirmed.state
        XCTAssertTrue(was == .locked || was == .unlocked)
        try XCTUnwrap(transport.scooter).writeDelayMs = 1_000
        try otherWriteInFlight(c)
        c.homeLockTap(was != .locked)
        XCTAssertTrue(c.homeLockQueue.waiting, "Home's tap held behind the other write")
        let held = RidingLock.bar(m, c)
        XCTAssertTrue(held.pending, "riding mode shows it waiting")
        // The tap as riding mode's switch makes it (LockBarView.tapped: LockBarGesture.tap).
        m.lockTap(try XCTUnwrap(LockBarGesture.tap(held), "a tap here does something"))
        XCTAssertFalse(c.homeLockQueue.waiting, "Home's held tap is taken back")
        XCTAssertFalse(m.lockQueue.waiting, "and nothing waits in riding mode's queue")
        let back = RidingLock.bar(m, c)
        XCTAssertFalse(back.pending)
        XCTAssertEqual(back.state, was)
        XCTAssertEqual(word(back), was == .locked ? ControlsText.lockLocked : ControlsText.lockUnlocked, "the confirmed word at once")
        XCTAssertEqual(word(c.homeLockBar), word(back), "Home's bar too")
        for _ in 0..<32 { clock.advance(250); settle() }
        XCTAssertEqual(lockFrames().count, 0, "a take-back sends nothing")
        XCTAssertEqual(c.controls.lock.state, was)
        XCTAssertFalse(RidingLock.bar(m, c).pending)
    }

    /// #1068 P3: once Home's held tap has gone out, riding mode's bar offers no tap (Home's queue refuses one until the
    /// readback) and VoiceOver hears why: "Electronic lock, locked. Waiting for the scooter to unlock". Before it went out
    /// it offered the take-back ("… Double-tap to cancel unlocking"). Nothing more is sent.
    func testARidingTapAfterHomesHoldWentOutSaysItWaits() throws {
        pick(RidingLayout.FOCUS)
        connect()
        let m = open()
        defer { m.close() }
        stop(m)
        let c = try XCTUnwrap(app.connection)
        let was = c.controls.lock.state
        XCTAssertTrue(was == .locked || was == .unlocked)
        let locked = was == .locked
        try XCTUnwrap(transport.scooter).writeDelayMs = 2_000
        try otherWriteInFlight(c)
        c.homeLockTap(!locked)
        XCTAssertTrue(c.homeLockQueue.waiting)
        var bar = RidingLock.bar(m, c)
        XCTAssertEqual(bar.waitHint, .cancel)
        XCTAssertEqual(bar.spokenLabel(enabled: true), ControlsText.lockSwitchCancel(confirmedLocked: locked))
        for _ in 0..<40 where lockFrames().isEmpty { clock.advance(250); settle() }
        XCTAssertEqual(lockFrames().count, 1, "Home's tap went out")
        XCTAssertTrue(c.controls.lock.pending, "waiting for its readback")
        bar = RidingLock.bar(m, c)
        XCTAssertTrue(bar.pending)
        XCTAssertEqual(word(bar), ControlsText.lockUpdating)
        XCTAssertEqual(bar.waitHint, .sent)
        XCTAssertEqual(bar.spokenLabel(enabled: true), ControlsText.lockSwitchSent(confirmedLocked: locked))
        XCTAssertNil(LockBarGesture.tap(bar), "no tap offered while it's out")
        for _ in 0..<40 where c.controls.lock.pending { clock.advance(250); settle() }
        XCTAssertEqual(c.controls.lock.state, locked ? .unlocked : .locked, "confirmed")
        XCTAssertEqual(RidingLock.bar(m, c).waitHint, .none)
        XCTAssertEqual(lockFrames().count, 1, "nothing more sent")
    }

    /// #1066 F05's other row: with nothing held on Home, a riding tap is riding mode's own as on main: one lock frame, Home's
    /// queue untouched; and a Home tap with nothing held sends one frame at once, as on main.
    func testARidingTapWithNothingHeldSendsOneFrame() throws {
        pick(RidingLayout.FOCUS)
        connect()
        let m = open()
        defer { m.close() }
        stop(m)
        let c = try XCTUnwrap(app.connection)
        let was = c.controls.lock.state
        XCTAssertTrue(was == .locked || was == .unlocked)
        XCTAssertFalse(c.homeLockQueue.waiting)
        let bar = RidingLock.bar(m, c)
        XCTAssertFalse(bar.pending)
        m.lockTap(try XCTUnwrap(LockBarGesture.tap(bar)))
        XCTAssertFalse(c.homeLockQueue.waiting, "Home's queue untouched")
        for _ in 0..<40 where lockFrames().isEmpty || c.controls.lock.pending { clock.advance(250); settle() }
        XCTAssertEqual(lockFrames().count, 1, "one riding tap, one lock frame")
        XCTAssertEqual(c.controls.lock.state, was == .locked ? .unlocked : .locked, "confirmed")
        // From Home, nothing held: one frame.
        clock.advance(4_000)
        settle()
        c.homeLockTap(was == .locked)
        for _ in 0..<20 where lockFrames().count < 2 { clock.advance(100); settle() }
        XCTAssertEqual(lockFrames().count, 2, "one Home tap, one more frame")
        for _ in 0..<40 where c.controls.lock.pending { clock.advance(250); settle() }
        XCTAssertEqual(lockFrames().count, 2)
        XCTAssertEqual(c.controls.lock.state, was)
    }

    /// #1066 F04 and F01: a Home tap still held when riding mode opens (behind another write) floats no older note on
    /// entry (Home's bar shows none while it waits), and its put-back words float when its hold runs out, once, from the
    /// model alone: no riding lock view is in the tree (it waits for the first motion report on screen).
    @MainActor func testAHomeHoldPutBackWithNoLockViewStillFloats() throws {
        pick(RidingLayout.FOCUS)
        connect()
        let c = try XCTUnwrap(app.connection)
        transport.ride(speedTenths: 0) // a motion report: the scooter takes a write
        clock.advance(500)
        settle()
        try XCTUnwrap(transport.scooter).acknowledgesChanges = false
        try otherWriteInFlight(c)
        c.homeLockTap(c.controls.lock.state != .locked)
        XCTAssertTrue(c.homeLockQueue.waiting, "held behind the other write")
        XCTAssertNil(c.homeShownLockNote, "nothing to float while Home's tap waits")
        app.rides.withdrawMessage(app.rides.message?.text ?? "")
        // Read as start() returns: the messages' own expiry runs on real time.
        let m = make()
        defer { m.close() }
        m.start()
        XCTAssertNil(app.rides.message, "nothing floats on entry")
        awaitPrior(m)
        clock.advance(LockTapQueue.holdMs + 200)
        settle()
        let words = TextCatalog.string("ble_lock_not_ready")
        XCTAssertEqual(c.homeLockNote, words, "put back")
        let floated = try XCTUnwrap(app.rides.message, "its words float")
        XCTAssertEqual(floated.text, words)
        settle()
        XCTAssertEqual(app.rides.message?.serial, floated.serial, "once")
        XCTAssertEqual(lockFrames().count, 0, "nothing sent")
    }

    /// F4 and F3: riding mode opening floats the lock note Home shows, its queue's first (a Home tap put back), as Home
    /// shows it; never over a message said after that note appeared (newer); over one said before it, as before.
    @MainActor func testHomesLockNoteFloatsUnlessANewerMessageShows() throws {
        pick(RidingLayout.FOCUS)
        connect()
        let c = try XCTUnwrap(app.connection)
        transport.ride(speedTenths: 0) // a motion report: the scooter takes a write
        clock.advance(500)
        settle()
        app.rides.notifyLong("Older")
        try XCTUnwrap(transport.scooter).acknowledgesChanges = false
        try otherWriteInFlight(c)
        c.homeLockTap(c.controls.lock.state != .locked)
        clock.advance(LockTapQueue.holdMs + 200)
        settle()
        let words = TextCatalog.string("ble_lock_not_ready")
        XCTAssertEqual(c.homeLockNote, words)
        XCTAssertEqual(c.homeShownLockNote?.words, words, "Home's queue's note first, as Home shows it")
        XCTAssertEqual(app.rides.message?.text, "Older", "said before the note")
        // Read as start() returns: the messages' own expiry runs on real time.
        let first = make()
        first.start()
        XCTAssertEqual(app.rides.message?.text, words, "the note floats over the older message")
        awaitPrior(first)
        first.close()
        // A message said after the note (storage full) is showing when riding mode opens again: it stays.
        app.rides.notifyLong(L.ridePausedStorage)
        let newer = try XCTUnwrap(app.rides.message)
        let second = make()
        second.start()
        XCTAssertEqual(app.rides.message, newer, "the newer message isn't replaced by the older note")
        awaitPrior(second)
        second.close()
        XCTAssertEqual(lockFrames().count, 0, "nothing sent")
    }

    /// F3's rule: only a message said after the note's moment counts as newer.
    func testOnlyAMessageSaidAfterTheNoteIsNewer() {
        XCTAssertFalse(RidingModel.newerShowing(nil, than: 4), "nothing showing")
        XCTAssertFalse(RidingModel.newerShowing(4, than: 4), "the last message when the note appeared")
        XCTAssertFalse(RidingModel.newerShowing(3, than: 4))
        XCTAssertTrue(RidingModel.newerShowing(5, than: 4))
    }

    // MARK: renders

    private static let windows: [(CGFloat, CGFloat)] = [(375, 667), (393, 852), (440, 956)]

    private func shoot<V: View>(_ name: String, _ dir: String, windows: [(CGFloat, CGFloat)] = RidingHonestyTests.windows,
                                prefix: String = "rb4", _ view: @escaping () -> V) throws {
        for (width, height) in windows {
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
                    let file = "\(prefix)-\(name)-w\(Int(width))-\(style == .dark ? "dark" : "light")-\(tag).png"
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

    /// Every lock bar honest (home-lock lane): riding mode's lock waiting (Updating…), confirmed, refused (the confirmed word
    /// back at once, the words floating) and timed out (no readback: the confirmed word and Lock not confirmed), at 320,
    /// 375 and 440 pt. hl-riding-<state>-w<width>-<scheme>-<text>.png
    func testTheLockStatesRender() throws {
        let dir = try renderDir
        pick(RidingLayout.FOCUS)
        connect()
        let m = open()
        defer { m.close() }
        let windows: [(CGFloat, CGFloat)] = [(320, 568), (375, 667), (440, 956)]
        let (c, _) = try waitingTap(m)
        XCTAssertTrue(RidingLock.bar(m, c).pending)
        try shoot("waiting", dir, windows: windows, prefix: "hl-riding") { RidingView(model: m, leave: {}) }
        for _ in 0..<40 where c.controls.lock.pending { clock.advance(250); settle() }
        try shoot("confirmed", dir, windows: windows, prefix: "hl-riding") { RidingView(model: m, leave: {}) }
        let scooter = try XCTUnwrap(transport.scooter)
        scooter.writeDelayMs = 5
        scooter.refusesChanges = 1
        m.lockTap(c.controls.lock.state != .locked)
        for _ in 0..<40 where c.controls.lock.pending || m.lockQueue.waiting { clock.advance(250); settle() }
        XCTAssertFalse(RidingLock.bar(m, c).pending, "refused: the confirmed bar at once")
        try shoot("refused", dir, windows: windows, prefix: "hl-riding") { RidingView(model: m, leave: {}) }
        scooter.refusesChanges = nil
        scooter.acknowledgesChanges = false
        clock.advance(4_000)
        settle()
        m.lockTap(c.controls.lock.state != .locked)
        for _ in 0..<80 where c.controls.lock.pending || m.lockQueue.waiting { clock.advance(250); settle() }
        XCTAssertFalse(RidingLock.bar(m, c).pending, "timed out: the confirmed bar")
        try shoot("timedout", dir, windows: windows, prefix: "hl-riding") { RidingView(model: m, leave: {}) }
    }
}
