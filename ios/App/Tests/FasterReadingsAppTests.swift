// Faster live readings in the app (Android #996 r5, #997, #1006, #1008): the Lab's switch is offered where the 0x71 speed
// layout is known or the scooter can be checked (a simulated UT5 Ultra X shows it, the simulated UT5 MAX doesn't; a real
// UT5 MAX does), on by default and unsaved until chosen; and riding mode, on a real-path connection to a scooter double
// that answers like a UT5 Ultra X, asks for the reads unless switched off, shows the faster speed and power over the
// pushes without recording them, keeps Max at least the speed shown, and the stillness gates count it. Renders of the
// Lab row and of riding mode's speed, Max and power at 320 and 375 pt, default and largest text, written only when
// RENDER_DIR is set (remote-test.sh --renders). Synthetic data only.

import SwiftUI
import UIKit
import XCTest
import VoltKit
@testable import Volt

private let fasterKey = "860012345678"

/// A non-simulated connection to a SimulatedScooter answering as a UT5 Ultra X (25852): pushes and 0x71 answers on cue.
private final class UltraXTransport: ConnectionTransport {
    weak var events: TransportEvents?
    let scheduler: ManualScheduler
    var candidate: ScooterCandidate?
    var advertisedPid: String? = "25852"
    private(set) var scooter: SimulatedScooter?

    init(scheduler: ManualScheduler, candidate: ScooterCandidate?) { self.scheduler = scheduler; self.candidate = candidate }
    var link: ScooterLink { scooter! }
    var isSimulated: Bool { false }

    func open() {
        let s = SimulatedScooter(owner: fasterKey, style: .aes, serial: "N2585000US0000001", scheduler: scheduler)
        // One notification per frame: two replies due in the same millisecond would interleave their chunks.
        s.chunkSize = 256
        // It answers 0x71 from connect, as an Ultra X does (standing still until ride() says otherwise). Unanswered, the
        // connection's own 0x71 probe would hold the faster reads for its whole window (Android #1032, rule 2: another
        // sender's read out or within ANSWER_TIMEOUT_MS + LATE_MS of going).
        s.replies[.drive] = [0] + UltraXTransport.driveAnswer(0)
        scooter = s
        events?.transportConnecting()
        scheduler.after(100) { [weak self] in self?.events?.transportReady() }
    }
    func attach(_ session: Session) { scooter?.session = session }
    func shutdown() { scooter?.close() }

    /// The push (0x92) at `pushTenths`, and the 0x71 answer from now on at `readTenths` (byte 0 = tenths mod 256); with
    /// `power`, the home report (0x90) at volts/amps and the 0x72 answer from now on at volts/readAmps.
    func ride(pushTenths: Int, readTenths: Int, power: (volts: Double, amps: Double, readAmps: Double)? = nil) {
        if let power {
            scooter?.replies[.battery] = [0] + FastPowerReadsAppFixture.battery(power.volts, power.readAmps)
            scooter?.push(0x90, [0] + FastPowerReadsAppFixture.report(power.volts, power.amps))
        }
        var d = [UInt8](repeating: 0, count: 19)
        d[1] = 67
        d[2] = pushTenths > 0 ? 1 : 0
        d[3] = UInt8(pushTenths & 255); d[4] = UInt8((pushTenths >> 8) & 255)
        scooter?.replies[.drive] = [0] + UltraXTransport.driveAnswer(readTenths)
        scooter?.push(0x92, d)
    }
    /// The Ultra X's 14-byte 0x71 answer (after the status byte): byte 0 the speed in tenths mod 256.
    static func driveAnswer(_ tenths: Int) -> [UInt8] {
        (0..<14).map { $0 == 0 ? UInt8(tenths & 255) : $0 == 1 ? 0x2a : $0 == 9 ? 0x3f : 0 }
    }
    var driveReads: Int { scooter?.written.filter { $0.kind == .read(.drive) }.count ?? 0 }
    var batteryReads: Int { scooter?.written.filter { $0.kind == .read(.battery) }.count ?? 0 }
}

/// The Ultra X's 0x72 answer (36 bytes after the status: mV at 2-5, mA at 6-9, bit 31 regen) and 0x90 report (17 bytes:
/// mV at 8-11, mA at 12-15), as Android's FastPowerReadsTest builds them.
private enum FastPowerReadsAppFixture {
    static func put(_ p: inout [UInt8], _ at: Int, _ v: Int64) { for i in 0..<4 { p[at + i] = UInt8(truncatingIfNeeded: v >> (8 * Int64(i))) } }
    static func signed(_ a: Double) -> Int64 { let ma = Int64((Swift.abs(a) * 1000).rounded()); return a < 0 ? ma | 0x8000_0000 : ma }
    static func battery(_ v: Double, _ a: Double) -> [UInt8] {
        var p = [UInt8](repeating: 0, count: 36); p[1] = 87; p[10] = 97; p[11] = 21
        put(&p, 2, Int64((v * 1000).rounded())); put(&p, 6, signed(a)); return p
    }
    static func report(_ v: Double, _ a: Double) -> [UInt8] {
        var p = [UInt8](repeating: 0, count: 17); p[2] = 87
        put(&p, 8, Int64((v * 1000).rounded())); put(&p, 12, signed(a)); return p
    }
}

private final class FasterTestPhone: RidingPhoneControls, RidingPhoneMemory {
    var brightness = 0.5
    var savedBrightness: Double?
    func setIdleTimerDisabled(_ disabled: Bool) {}
    func holdOrientation(_ hold: Bool) {}
}

@MainActor
final class FasterReadingsAppTests: XCTestCase {
    private var suite: String!
    private var settings: UserDefaults!
    private var clock: ManualScheduler!
    private var transport: UltraXTransport!
    private var app: AppModel!
    private var scooter: SavedScooter!
    private var root: URL!
    private var owner: RidingPhone!

    override func setUp() {
        suite = "volt-faster-readings-\(UUID().uuidString)"
        settings = UserDefaults(suiteName: suite)!
        settings.set(false, forKey: PrefsRegistry.App.phoneGps.name)
        settings.set("km", forKey: UnitPreferences.unitsKey)
        AppModel.makeNoticeCenter = { FakeNoticeCenter() }
        clock = ManualScheduler()
        root = FileManager.default.temporaryDirectory.appendingPathComponent(suite, isDirectory: true)
        app = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: settings,
                       makeScheduler: { [unowned self] in self.clock }, policyClock: clock, ridesRoot: root)
        historyOffIfListed(app)
        app.rides.timerTicks = false
        app.makeTransport = { [unowned self] _, _ in
            let t = UltraXTransport(scheduler: self.clock, candidate: ScooterCandidate(peripheralID: self.scooter.peripheralID!))
            self.transport = t
            return t
        }
        scooter = SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:01", advertisedPid: "25852")
        app.store.put(scooter)
        try? app.keys.save(fasterKey, for: scooter.id)
        owner = RidingPhone()
        let phone = FasterTestPhone()
        owner.attach(phone, memory: phone)
        RidingModel.reduceMotionOverride = true
    }

    override func tearDown() {
        app.connection?.close()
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
        app.connection?.fasterReadingsInFront = { true }
        app.appVisible(true)
        app.connection?.fasterReadingsInFront = { true }
        clock.advance(3_000)
        settle()
        XCTAssertEqual(app.connection?.phase, .ready)
    }

    private func open() -> RidingModel {
        let m = RidingModel(app: app, clock: clock, settings: settings, phone: owner, wall: { [unowned self] in 1_783_000_000_000 + self.clock.nowMs },
                            zone: { TimeZone(identifier: "America/Boise")! })
        m.start()
        let deadline = Date().addingTimeInterval(30)
        while !m.session.priorSet && Date() < deadline { app.rides.rangeQueue.sync {}; app.rides.drain(); RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        settle()
        return m
    }

    /// Pushes once a second at `push` km/h while the 0x71 answers say `read` km/h, for `seconds`.
    private func ride(push: Double, read: Double, seconds: Int) {
        for _ in 0..<seconds {
            transport.ride(pushTenths: Int(RidingValues.round(push * 10)), readTenths: Int(RidingValues.round(read * 10)))
            for _ in 0..<10 { clock.advance(100) }
            settle()
        }
    }

    private func shown(_ m: RidingModel, _ content: String) -> RidingShown {
        let c = RidingShownContext(nowMs: clock.nowMs, units: "km", tenthsOn: m.layout.on(RidingLayout.TENTHS), simulating: false,
                                   temperatureUnit: UnitPreferences.temperature(settings), driveMode: nil, clock: "")
        return RidingShownFormat.shown(content, session: m.session, c)
    }

    // MARK: the Lab's switch

    func testTheLabOffersTheSwitchOnlyWhereTheLayoutIsKnown() {
        let sim = ManualScheduler()
        let model = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: settings, makeScheduler: { sim },
                             ridesRoot: root.appendingPathComponent("sim", isDirectory: true))
        let ut5 = model.startSimulation()
        sim.advance(4_000)
        // As the Lab's row asks (ExperimentalView): the simulator is never checked, so only a family verified by hand shows there.
        XCTAssertFalse(Session.fasterReadingsOffered(experimentalInputs(ut5, model: model, units: "km").descriptor, simulated: ut5.isSimulated),
                       "the simulated UT5 MAX: hidden")
        model.chooseSimulatedModel(SimulatorModels.find("25852", nil))
        sim.advance(4_000)
        let ultraX = model.connection
        XCTAssertTrue(Session.fasterReadingsOffered(experimentalInputs(ultraX, model: model, units: "km").descriptor), "a simulated Ultra X: shown")
        XCTAssertNil(settings.object(forKey: PrefsRegistry.App.fasterLiveReadings.name), "on by default and nothing saved until chosen")
        // The simulator never reads, even with the switch on.
        settings.set(true, forKey: PrefsRegistry.App.fasterLiveReadings.name)
        ultraX?.session?.liveSpeedShown()
        sim.advance(2_000)
        XCTAssertNil(ultraX?.session?.fastSpeedKmh())
        ultraX?.close()
        // Offline, the saved scooter's model decides (BleController.descriptor offline).
        XCTAssertTrue(Session.fasterReadingsOffered(DeviceDescriptor.of(serial: "N2585000US0000001", advertisedPid: "25852", advertisedWallMs: 1)))
        XCTAssertTrue(Session.fasterReadingsOffered(DeviceDescriptor.of(serial: "N2538000US0000001", advertisedPid: "25382", advertisedWallMs: 1)),
                      "a real UT5 MAX: offered, checked per scooter (FastVerify)")
        XCTAssertFalse(Session.fasterReadingsOffered(DeviceDescriptor.of(serial: "", advertisedPid: "")), "an unidentified scooter: hidden")
    }

    /// The check's record is written by this build (round 2 F02): its version is the built CFBundleVersion, the rising
    /// build number (#1023, Config/build-number.sh), so a FAILED reading checks again after an update
    /// (FastVerify.Record.decode; FastVerifyTests.testRestartsAndUpdates).
    func testTheCheckIsWrittenByTheBuiltBuildNumber() throws {
        connect()
        let built = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String)
        let number = try XCTUnwrap(Int64(built), "numeric: \(built)")
        XCTAssertEqual(app.connection?.session?.fasterVerifyVersion, number, "the session's check version is the built number")
        if number != 1 {
            XCTAssertEqual(number / 100_000, Int64(AppBackup.ANDROID_VERSION_CODE), "\(number): the rising build number, not a constant")
        }
        let failed = "v=\(number - 1);s=6;sn=60;sh=60;sw=1;sk=0;sl=0;p=3;pn=60;ph=60;pw=1;pk=0"
        let next = FastVerify.Record.decode(failed, number)
        XCTAssertTrue(next.speed.open() && next.power.open(), "written by the build before: FAILED checks again: \(next.encode())")
        XCTAssertTrue(FastVerify.Record.decode(failed.replacingOccurrences(of: "v=\(number - 1)", with: "v=\(number)"), number).speed.failed(),
                      "by this build: stays FAILED")
    }

    // MARK: riding mode

    func testOnByDefaultRidingModeReadsUnlessSwitchedOff() {
        connect()
        let on = open()
        let first = transport.driveReads
        ride(push: 20.0, read: 21.4, seconds: 3)
        XCTAssertGreaterThan(transport.driveReads - first, 5, "nothing saved: on (FastSpeedReads.DEFAULT_ON), the reads run")
        on.close()
        for _ in 0..<40 { clock.advance(100) }
        settings.set(false, forKey: PrefsRegistry.App.fasterLiveReadings.name)
        let m = open()
        let before = transport.driveReads
        ride(push: 20.0, read: 21.4, seconds: 4)
        XCTAssertEqual(transport.driveReads, before, "switched off: no 0x71 beyond the session's own")
        XCTAssertEqual(shown(m, RidingLayout.SPEED).main, "20", "the push")
        m.close()
    }

    func testRidingModeShowsTheFasterSpeedWithoutRecordingIt() {
        settings.set(true, forKey: PrefsRegistry.App.fasterLiveReadings.name)
        connect()
        let m = open()
        let before = transport.driveReads
        ride(push: 20.0, read: 21.4, seconds: 4)
        XCTAssertGreaterThan(transport.driveReads - before, 8, "the reads run while riding mode shows")
        XCTAssertEqual(app.connection?.session?.fastSpeedKmh(), 21.4)
        let speed = shown(m, RidingLayout.SPEED)
        XCTAssertEqual(speed.main + speed.fraction, m.layout.on(RidingLayout.TENTHS) ? "21.4" : "21", "the newer faster speed: \(speed)")
        XCTAssertEqual(m.snapshot.readings[RidingLayout.SPEED]?.text, speed.text, "on screen")
        XCTAssertEqual(m.session.values.speed(clock.nowMs).kmh, 20.0, "speed() (the range estimate's input, the trace) stays on the push")
        XCTAssertGreaterThanOrEqual(m.session.values.shownMaxKmh(m.session.maxKmh(), clock.nowMs) ?? 0, 21.4, "Max is never below the speed shown")
        XCTAssertEqual(m.session.maxKmh(), 21.4, "agreed by the next push: Max's own")
        XCTAssertFalse(m.snapshot.stoppedShown, "moving")
        // A stop: the push and the reads both say 0.
        ride(push: 0, read: 0, seconds: 4)
        XCTAssertTrue(m.snapshot.stoppedShown, "the stopped controls show")
        // Riding mode closed: the reads stop on their own within 1.5 s.
        m.close()
        for _ in 0..<20 { clock.advance(100) }
        let stopped = transport.driveReads
        for _ in 0..<30 { clock.advance(100) }
        XCTAssertEqual(transport.driveReads, stopped, "no reads with riding mode closed")
    }

    func testTheStillnessGatesCountAFasterSpeedOverAZeroPush() throws {
        settings.set(true, forKey: PrefsRegistry.App.fasterLiveReadings.name)
        connect()
        let m = open()
        ride(push: 0, read: 0, seconds: 3)
        XCTAssertTrue(m.snapshot.stoppedShown, "fixture: stopped")
        // The pushes still say 0 while the 0x71 answers say 3.2 (rolling off): moving, as Android's gate, so the stopped
        // controls hide after their 2 s.
        ride(push: 0, read: 3.2, seconds: 4)
        let s = try XCTUnwrap(app.connection?.session)
        let gate = RidingValues.gateKmh(0.0, s.fastSpeedKmh(), s.fastSpeedMs(), s.fastMovingKmh(), s.fastMovingMs(), clock.nowMs)
        XCTAssertGreaterThanOrEqual(gate ?? 0, 3.2, "the gate counts the faster speed")
        XCTAssertFalse(m.snapshot.stoppedShown, "the stopped controls hide: moving")
        m.close()
    }

    /// Review of 3fda8f06, F01: the tune menu's close rule and its change gate take the shown speed (the faster one while
    /// fresh), not the pushes alone: pulling away at 7 km/h on the 0x71 answers closes it while the pushes still say 0.
    func testTheTuneMenuClosesOnTheFasterSpeed() throws {
        settings.set(true, forKey: PrefsRegistry.App.fasterLiveReadings.name)
        connect()
        let m = open()
        ride(push: 0, read: 0, seconds: 3)
        XCTAssertTrue(m.openPicker(), "fixture: the tune menu opens while stopped")
        XCTAssertTrue(m.settingsMayChange(), "fixture: stopped, a change may save")
        ride(push: 0, read: 7, seconds: 1)
        let s = try XCTUnwrap(app.connection?.session)
        XCTAssertEqual(s.fastSpeedKmh(), 7.0, "fixture: the faster speed shows 7 km/h over the zero pushes")
        XCTAssertFalse(m.settingsMayChange(), "no change saves past the close speed")
        XCTAssertFalse(m.picker.isOpen, "the menu closed on the faster speed")
        m.close()
    }

    /// Android #1027 rule 4 (review of #1022, F03): a tap on the still-learning cue while pulling away on the 0x71 answers
    /// (the pushes still 0) is refused on the close rule's fast-aware speed: no sheet, and the cue isn't retired.
    func testTheLearningTapCountsTheFasterSpeed() throws {
        settings.set(true, forKey: PrefsRegistry.App.fasterLiveReadings.name)
        settings.removeObject(forKey: RangeLearning.SEEN_KEY)
        connect()
        let m = open()
        ride(push: 0, read: 0, seconds: 3)
        XCTAssertTrue(m.snapshot.stoppedShown, "fixture: stopped")
        ride(push: 0, read: 7, seconds: 1)
        XCTAssertEqual(try XCTUnwrap(app.connection?.session).fastSpeedKmh(), 7.0, "fixture: a faster 7 km/h over the zero pushes")
        XCTAssertTrue(m.snapshot.stoppedShown, "fixture: still in the stopped controls' hold")
        m.learningTap(.LEARNING, title: nil)
        XCTAssertNil(m.learningSheet, "pulling away at 7 km/h: no sheet")
        XCTAssertFalse(settings.bool(forKey: RangeLearning.SEEN_KEY), "and the cue isn't retired")
        ride(push: 0, read: 0, seconds: 4)
        XCTAssertTrue(m.snapshot.stoppedShown, "fixture: stopped again")
        m.learningTap(.LEARNING, title: nil)
        XCTAssertNotNil(m.learningSheet, "stopped: it opens")
        m.close()
    }

    /// Android #1027 rule 5 (review of #1019, F02): Halo's ring top takes the faster speed on screen, not only the pushes and
    /// the trip max: pushes at 28 km/h with a faster 30.6 put the top at 35, not 30.
    func testTheRingTopTakesTheFasterSpeed() throws {
        settings.set(true, forKey: PrefsRegistry.App.fasterLiveReadings.name)
        connect()
        let m = open()
        ride(push: 28, read: 28, seconds: 2)
        XCTAssertEqual(m.snapshot.ringTop, RidingFrames.ringTop(28.0, "km"), "fixture: pushes at 28")
        ride(push: 28, read: 30.6, seconds: 1)
        XCTAssertEqual(try XCTUnwrap(app.connection?.session).fastSpeedKmh(), 30.6, "fixture: a faster 30.6 over the 28 pushes")
        XCTAssertEqual(m.snapshot.ringTop, RidingFrames.ringTop(30.6, "km"), "the ring's top covers the speed on screen")
        m.close()
    }

    /// Faster live power (Android #1006): riding mode's power reading shows the 0x72 power over the push's, and nothing else
    /// takes it (the push's power stays in power()).
    func testRidingModeShowsTheFasterPower() {
        connect()
        let m = open()
        let before = transport.batteryReads
        for _ in 0..<4 {
            transport.ride(pushTenths: 200, readTenths: 214, power: (62.0, 10.0, 25.0))
            for _ in 0..<10 { clock.advance(100) }
            settle()
        }
        XCTAssertGreaterThan(transport.batteryReads - before, 5, "the 0x72 reads run while riding mode shows")
        let s = app.connection?.session
        let sign: Double = s?.telemetry.currentSignState == 1 ? -1 : 1
        XCTAssertEqual(s?.fastPowerW() ?? 0, sign * 62.0 * 25.0, accuracy: 1e-6)
        XCTAssertEqual(m.session.values.shownPower(clock.nowMs).watts ?? 0, sign * 62.0 * 25.0, accuracy: 1e-6, "shown")
        // (power() itself takes the pushes and the battery poll's own 0x72, which this double answers alike.)
        m.close()
    }

    // MARK: renders

    func testRenders() throws {
        guard let dir = ProcessInfo.processInfo.environment["RENDER_DIR"] else { throw XCTSkip("RENDER_DIR not set") }
        let out = URL(fileURLWithPath: dir)
        // The Lab on a simulated Ultra X: nothing saved, so the switch shows on by default.
        settings.removeObject(forKey: PrefsRegistry.App.fasterLiveReadings.name)
        let sim = ManualScheduler()
        let model = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: settings, makeScheduler: { sim },
                             ridesRoot: root.appendingPathComponent("sim", isDirectory: true))
        model.chooseSimulatedModel(SimulatorModels.find("25852", nil))
        _ = model.startSimulation()
        sim.advance(4_000)
        for width in [CGFloat(320), 375] {
            for (label, type) in [("default", DynamicTypeSize.large), ("largest", .accessibility5)] {
                let page = NavigationStack { ExperimentalView() }.environmentObject(model).environmentObject(Router())
                // Tall enough for the whole page at each size, so the switch is in the picture without scrolling.
                let image = render(AnyView(page), width: width, height: type == .large ? 1500 : 4400, type: type, scheme: .dark, scroll: false)
                try XCTUnwrap(image.pngData()).write(to: out.appendingPathComponent("faster-readings-lab-w\(Int(width))-\(label).png"))
            }
        }
        model.connection?.close()
        // Riding mode with the faster speed over the push.
        settings.set(true, forKey: PrefsRegistry.App.fasterLiveReadings.name)
        connect()
        let m = open()
        for _ in 0..<4 {
            transport.ride(pushTenths: 280, readTenths: 306, power: (62.0, 10.0, 25.0))
            for _ in 0..<10 { clock.advance(100) }
            settle()
        }
        XCTAssertEqual(app.connection?.session?.fastSpeedKmh(), 30.6, "fixture: the wire's 5.0 at 30.6 km/h (one wrap)")
        XCTAssertNotNil(app.connection?.session?.fastPowerW(), "fixture: the faster power (62 V x 25 A over a 10 A push)")
        for width in [CGFloat(320), 375] {
            for (label, type) in [("default", DynamicTypeSize.large), ("largest", .accessibility5)] {
                let image = render(AnyView(RidingView(model: m, leave: {})), width: width, height: width == 320 ? 568 : 667, type: type, scheme: .dark, scroll: false)
                try XCTUnwrap(image.pngData()).write(to: out.appendingPathComponent("faster-readings-riding-w\(Int(width))-\(label).png"))
            }
        }
        m.close()
    }

    private func render(_ view: AnyView, width: CGFloat, height: CGFloat, type: DynamicTypeSize, scheme: ColorScheme, scroll: Bool) -> UIImage {
        let host = UIHostingController(rootView: AnyView(view.environment(\.dynamicTypeSize, type)))
        host.overrideUserInterfaceStyle = scheme == .dark ? .dark : .light
        host.traitOverrides.preferredContentSizeCategory = type == .large ? .large : .accessibilityExtraExtraExtraLarge
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        let window = UIWindow(frame: bounds)
        window.overrideUserInterfaceStyle = host.overrideUserInterfaceStyle
        window.rootViewController = host
        window.makeKeyAndVisible()
        host.view.frame = bounds
        host.view.layoutIfNeeded()
        let end = Date().addingTimeInterval(0.5)
        while Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        if scroll, let list = FasterReadingsAppTests.scrollView(in: host.view) {
            // The switch sits below the page's rows: scroll to the end so it is in the picture.
            list.setContentOffset(CGPoint(x: 0, y: max(0, list.contentSize.height - list.bounds.height + list.adjustedContentInset.bottom)), animated: false)
            let more = Date().addingTimeInterval(0.3)
            while Date() < more { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        let image = UIGraphicsImageRenderer(bounds: bounds, format: format).image { _ in host.view.drawHierarchy(in: bounds, afterScreenUpdates: true) }
        window.isHidden = true
        window.rootViewController = nil
        return image
    }

    private static func scrollView(in view: UIView) -> UIScrollView? {
        if let s = view as? UIScrollView, s.contentSize.height > s.bounds.height { return s }
        for sub in view.subviews { if let s = scrollView(in: sub) { return s } }
        return nil
    }
}
