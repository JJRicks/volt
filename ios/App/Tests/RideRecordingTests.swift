// Recording a ride in the app (ScooterService's ride paths through RideController) against a simulated scooter on a
// ManualScheduler: a whole ride with a Bluetooth gap, the short-ride rule and Undo, the automatic end, a charge
// ending the ride, recovery at launch, the recording reason, every refusal, the switches' names and defaults, and the
// Ride page's loading (placeholder, progress line, warm open, a failed load). Synthetic data only.

import Combine
import SwiftUI
import UIKit
import XCTest
import VoltKit
@testable import Volt

/// ProtocolTest's identity (tests/ProtocolTest.java); no other key material appears in these tests.
private let testKey = "860012345678"

final class RideScooterTransport: ConnectionTransport {
    weak var events: TransportEvents?
    let scheduler: ManualScheduler
    var candidate: ScooterCandidate?
    var advertisedPid: String? = "25382"
    var bluetoothOff = false
    var charging = false
    private(set) var scooter: SimulatedScooter?

    init(scheduler: ManualScheduler, candidate: ScooterCandidate?) {
        self.scheduler = scheduler
        self.candidate = candidate
    }

    var link: ScooterLink { scooter! }
    var isSimulated: Bool { false }

    func open() {
        if bluetoothOff { events?.transportUnavailable(.off); return }
        scooter = SimulatedScooter(owner: testKey, style: .aes, serial: "N2538000US0000001", scheduler: scheduler)
        applyCharging()
        events?.transportConnecting()
        scheduler.after(100) { [weak self] in self?.events?.transportReady() }
    }

    func attach(_ session: Session) { scooter?.session = session }
    func shutdown() { scooter?.close() }

    /// The battery read's charging state byte (data 12, after the status byte).
    func applyCharging() {
        guard let scooter, var battery = scooter.replies[.battery], battery.count > 13 else { return }
        battery[13] = charging ? 1 : 0
        scooter.replies[.battery] = battery
    }

    /// A 0x92 ride report: speed (0.1 km/h) and odometer (0.1 km).
    func ride(speedTenths: Int, odometerTenths: Int) {
        var d = [UInt8](repeating: 0, count: 19)
        d[1] = 67
        d[2] = speedTenths > 0 ? 1 : 0
        d[3] = UInt8(speedTenths & 255); d[4] = UInt8((speedTenths >> 8) & 255)
        d[13] = UInt8(odometerTenths & 255); d[14] = UInt8((odometerTenths >> 8) & 255)
        for i in 0..<4 { d[15 + i] = UInt8((UInt32(odometerTenths) >> (8 * UInt32(i))) & 255) }
        scooter?.push(0x92, d)
    }

    /// The link drops with the phone's Bluetooth off.
    func dropWithBluetoothOff() {
        bluetoothOff = true
        events?.transportLost()
    }
}

final class RideRecordingTests: XCTestCase {
    private var suite: String!
    private var settings: UserDefaults!
    private var clock: ManualScheduler!
    private var transport: RideScooterTransport!
    private var model: AppModel!
    private var scooter: SavedScooter!
    private var storage: InMemoryScooterListStorage!
    private var secrets: InMemorySecretBackend!
    private var root: URL!
    private var odometer = 12_000

    override func setUp() {
        suite = "volt-ride-tests-\(UUID().uuidString)"
        settings = UserDefaults(suiteName: suite)!
        clock = ManualScheduler()
        storage = InMemoryScooterListStorage()
        secrets = InMemorySecretBackend()
        root = FileManager.default.temporaryDirectory.appendingPathComponent("volt-ride-tests-\(UUID().uuidString)", isDirectory: true)
        model = makeModel()
        scooter = SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:01", advertisedPid: "25382")
        model.store.put(scooter)
        try? model.keys.save(testKey, for: scooter.id)
    }

    override func tearDown() {
        settings.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
    }

    fileprivate func makeModelForLive() -> AppModel { makeModel() }

    private func makeModel() -> AppModel {
        let m = AppModel(storage: storage, secrets: secrets, settings: settings,
                         makeScheduler: { [unowned self] in self.clock }, policyClock: clock, ridesRoot: root)
        historyOffIfListed(m)
        m.rides.timerTicks = false
        m.rides.autoStartPolicy = AutoStartPolicy()
        m.makeTransport = { [unowned self] _, _ in
            let t = RideScooterTransport(scheduler: self.clock, candidate: ScooterCandidate(peripheralID: self.scooter.peripheralID!))
            self.transport = t
            return t
        }
        return m
    }

    /// Lets the rides queue finish and the main thread take its hand-backs.
    /// Runs the rides queue dry, then the main queue up to everything the queue posted to it (a step's outcome, an
    /// automatic stop), however slowly the runner gets there. It once ran the main thread for a fixed 10 ms instead:
    /// eleven minutes of ticks post 660 card updates and the stop comes last, so a slow runner returned before the stop
    /// and `recording` was still true (testNoMotionForTenMinutesEndsTheRide on GitHub, Dec 2).
    private func settle(_ until: () -> Bool = { true }, timeout: TimeInterval = 30) {
        let end = Date().addingTimeInterval(timeout)
        repeat {
            model.rides.drain()
            runMainQueue(until: end)
        } while !until() && Date() < end
        model.rides.drain()
        runMainQueue(until: end)
    }

    /// Runs the main thread until a block posted to the main queue now has run: every block posted before it has run
    /// too (the main queue is first in, first out). The deadline is only a ceiling against a hang.
    /// Every wait in this class that polls a condition runs the main run loop once per turn (run(mode:before:), which
    /// returns as soon as it has handled something), never for a fixed slice (run(until:) always runs the whole slice):
    /// the condition is checked as soon as it can hold (Dec 3 2026).
    private func runMainQueue(until end: Date) {
        var reached = false
        DispatchQueue.main.async { reached = true }
        while !reached && Date() < end { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01)) }
    }

    /// Runs the main thread until `until` holds, without waiting on the rides queue (which a test may hold at a read).
    /// Real time is only a generous upper bound here: every timing rule is asserted on the injected clock.
    private func spin(_ until: () -> Bool, timeout: TimeInterval = 30) {
        let end = Date().addingTimeInterval(timeout)
        while !until() && Date() < end { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01)) }
    }

    private func openAndConnect() throws {
        model.appVisible(true)
        clock.advance(3_000)
        settle { self.model.rides.storageReady && self.model.rides.history == .loaded }
        XCTAssertEqual(model.connection?.phase, .ready)
        XCTAssertTrue(model.rides.storageReady)
    }

    /// One second of riding: the scooter pushes its speed and odometer, then the tick records.
    private func ride(seconds: Int, speedTenths: Int = 180, metresPerSecond: Int = 5) {
        for i in 0..<seconds {
            if speedTenths > 0 && i % 20 == 0 { odometer += 1 }
            transport.ride(speedTenths: speedTenths, odometerTenths: odometer)
            clock.advance(1_000)
            model.rides.tick()
        }
        settle()
    }

    private func savedRides() throws -> [RideStore.Summary] {
        try RideLibrary(directory: root.appendingPathComponent("rides"), heldDirectory: root.appendingPathComponent("rides-held")).list()
    }

    // MARK: a whole ride

    /// The report's ride ages count the ride recording now (RideStore.listCached keeps its live summary with the
    /// finished ones; #770 r2): with no earlier ride, its newest and oldest ages aren't empty.
    func testTheReportsRideAgesCountTheRideRecordingNow() throws {
        model.rides.wallClock = { [unowned self] in 1_791_806_400_000 + self.clock.nowMs }
        try openAndConnect()
        XCTAssertEqual(model.rides.start(), .started)
        ride(seconds: 20)
        let file = try XCTUnwrap(model.diagnosticsFile())
        let tree = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(file.utf8)) as? [String: Any])
        let rides = try XCTUnwrap((tree["recordings"] as? [String: Any])?["rides"] as? [String: Any], file)
        XCTAssertEqual(rides["recording_now"] as? Bool, true)
        XCTAssertEqual(rides["count"] as? Int, 1)
        XCTAssertNotNil(rides["newest_age_s"] as? Int, "the recording ride's age")
        XCTAssertNotNil(rides["oldest_age_s"] as? Int)
        XCTAssertTrue(rides["last"] is NSNull, "no finished ride yet")
        XCTAssertEqual(model.rides.stop(), .stopped)
    }

    /// A new ride's saved name is dated in Volt's language, not the phone's (DisplayTime.rideName's display locale, as
    /// RideFormat dates rides): German Volt on an English phone names an October ride "Okt."; English keeps the phone's
    /// own format (#1036 r1 F02).
    func testANewRidesNameIsDatedInVoltsLanguage() throws {
        model.rides.timeZone = { TimeZone(identifier: "UTC")! }
        model.rides.wallClock = { [unowned self] in 1_791_806_400_000 + self.clock.nowMs } // 12 Oct 2026, 12:00 UTC
        try openAndConnect()
        TextCatalog.chosenLanguage = "de"
        defer { TextCatalog.chosenLanguage = AppLanguages.english }
        XCTAssertEqual(model.rides.start(), .started)
        settle { self.model.rides.active != nil }
        let german = try XCTUnwrap(model.rides.active?.label)
        XCTAssertTrue(german.contains("Okt"), german)
        XCTAssertFalse(german.contains("Oct"), german)
        XCTAssertEqual(model.rides.stop(), .stopped)
    }

    /// While Volt shows English, a new ride's name is dated as the ride list dates rides (RideFormat's en_US_POSIX), never
    /// in the phone's language: Volt set to English on a German iPhone saves "Oct 12, 2026", not "12. Okt. 2026". An
    /// English iPhone's names are unchanged, byte for byte (#1036 r2 F02).
    func testWhileVoltIsEnglishANewRidesNameIsDatedInEnglish() {
        TextCatalog.chosenLanguage = AppLanguages.english
        XCTAssertEqual(RideController.nameLocale.identifier, "en_US_POSIX")
        let wall: Int64 = 1_791_806_400_000 // 12 Oct 2026, 12:00 UTC
        let utc = TimeZone(identifier: "UTC")!
        for use24 in [false, true] {
            let name = RideNames.defaultName(wallMs: wall, zone: utc, locale: RideController.nameLocale, use24Hour: use24, mode: "Sport")
            XCTAssertEqual(name, RideNames.defaultName(wallMs: wall, zone: utc, locale: Locale(identifier: "en_US"), use24Hour: use24, mode: "Sport"))
            XCTAssertTrue(name.hasPrefix("Oct 12, 2026 - "), name)
        }
        // Another language shown: its display locale, as before.
        TextCatalog.chosenLanguage = "de"
        defer { TextCatalog.chosenLanguage = AppLanguages.english }
        XCTAssertEqual(RideController.nameLocale, AppSettingsState.displayLocale)
    }

    func testAWholeRideWithAGapLeavesAJournalTheLibraryLists() throws {
        // The journal is also the replay kit's fixture (tests/fixtures/ios-app-ride): a fixed zone in its START row.
        model.rides.timeZone = { TimeZone(identifier: "UTC")! }
        model.rides.wallClock = { [unowned self] in 1_791_806_400_000 + self.clock.nowMs }
        try openAndConnect()
        XCTAssertFalse(model.workReasons.recording)
        XCTAssertEqual(model.rides.start(), .started)
        XCTAssertTrue(model.rides.recording)
        XCTAssertTrue(model.workReasons.recording, "WorkReasons' recording reason while a ride records")
        ride(seconds: 25)
        // A Bluetooth gap: the phone's Bluetooth goes off, the tick writes one GAP and heartbeats.
        transport.dropWithBluetoothOff()
        for _ in 0..<5 { clock.advance(1_000); model.rides.tick() }
        settle()
        XCTAssertEqual(model.rides.active?.gapCount, 1)
        transport.bluetoothOff = false
        model.connection?.retryWaiting()
        clock.advance(3_000)
        settle()
        XCTAssertEqual(model.connection?.phase, .ready)
        ride(seconds: 10)
        XCTAssertEqual(model.rides.stop(), .stopped)
        XCTAssertEqual(model.rides.stop(), .notRecording, "Stop twice: one STOP, one outcome")
        settle { self.model.rides.history == .loaded && !self.model.rides.rides.isEmpty }
        XCTAssertFalse(model.rides.recording)
        XCTAssertFalse(model.workReasons.recording)
        let saved = try savedRides()
        XCTAssertEqual(saved.count, 1)
        let s = try XCTUnwrap(saved.first)
        XCTAssertFalse(s.active)
        XCTAssertEqual(s.scooterId, scooter.id.uuidString)
        XCTAssertEqual(s.gapCount, 1)
        XCTAssertGreaterThan(s.sampleCount, 30)
        XCTAssertEqual(s.stopReason, "", "the rider's stop")
        XCTAssertNotNil(s.distanceKm)
        XCTAssertFalse(s.label.isEmpty, "named as Android names a new ride")
        XCTAssertEqual(model.rides.rides.map(\.id), [s.id], "the Ride page's list")
        // Leave a copy for the replay kit's digests (tools/ios/replay-compare.sh rides), as the PR describes.
        let journal = root.appendingPathComponent("rides/\(s.id).csv")
        let keep = FileManager.default.temporaryDirectory.appendingPathComponent("volt-ride-screens-journal", isDirectory: true)
        try? FileManager.default.createDirectory(at: keep, withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: keep)
        try FileManager.default.createDirectory(at: keep, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: journal, to: keep.appendingPathComponent("\(s.id).csv"))
        // The journal's rows are Android's: START, samples, one GAP, heartbeats, STOP.
        let text = try String(contentsOf: journal, encoding: .utf8)
        XCTAssertEqual(text.components(separatedBy: "\n").filter { $0.contains(",GAP,") }.count, 1)
        XCTAssertTrue(text.contains("Bluetooth disconnected"))
        XCTAssertTrue(text.contains("time_zone=GMT"))
        // The saved summary goes in rides-index, kept out of device backups.
        let index = root.appendingPathComponent("rides-index")
        XCTAssertEqual(try index.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
    }

    // MARK: short ride and Undo

    func testAShortRideIsHeldAndUndoBringsItBack() throws {
        try openAndConnect()
        XCTAssertEqual(model.rides.start(), .started)
        ride(seconds: 5, speedTenths: 0)
        XCTAssertEqual(model.rides.stop(), .stopped)
        settle()
        let offer = try XCTUnwrap(model.rides.undoOffer, "too short to keep: held, with Undo")
        XCTAssertEqual(L.rideNotSavedShort, "Ride not saved, too short")
        XCTAssertEqual(L.undo, "Undo")
        XCTAssertTrue(try savedRides().isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("rides-held").path))
        model.rides.undo(offer.rideId)
        settle { !self.model.rides.rides.isEmpty }
        XCTAssertNil(model.rides.undoOffer)
        XCTAssertEqual(try savedRides().map(\.id), [offer.rideId])
        XCTAssertEqual(model.rides.rides.map(\.id), [offer.rideId])
    }

    /// The tap guard (owner, Dec 10 2026): the bar slid in under rapid Lock taps and kept a 25 s ride. A tap inside 500 ms
    /// of the bar appearing is ignored (the bar and its offer stay, nothing is listed); a tap after it restores the ride
    /// and says "Ride kept"; each one is noted in the hold trace (ShortRideUndoGuard).
    func testTheUndoBarIgnoresTapsInsideTheGuardAndSaysRideKeptAfter() throws {
        try openAndConnect()
        XCTAssertEqual(model.rides.start(), .started)
        ride(seconds: 5, speedTenths: 0)
        XCTAssertEqual(model.rides.stop(), .stopped)
        settle()
        let offer = try XCTUnwrap(model.rides.undoOffer)
        let shown = clock.nowMs
        clock.advance(120)
        XCTAssertFalse(model.rides.undoTapped(offer.rideId, shownMs: shown), "a tap 120 ms after the bar appeared")
        XCTAssertEqual(model.rides.undoOffer, offer, "the bar and its offer stay")
        XCTAssertTrue(try savedRides().isEmpty, "nothing kept")
        XCTAssertNil(model.rides.message, "no Ride kept")
        XCTAssertTrue(model.rides.holdTrace.last.map { $0.hasPrefix("undo.bar.inside ") && $0.hasSuffix(" 120 ignored") } == true, "\(model.rides.holdTrace)")
        clock.advance(379)
        XCTAssertFalse(model.rides.undoTapped(offer.rideId, shownMs: shown), "499 ms: still inside")
        clock.advance(1)
        XCTAssertTrue(model.rides.undoTapped(offer.rideId, shownMs: shown), "500 ms: a deliberate Undo")
        XCTAssertEqual(model.rides.message?.text, L.rideKept)
        XCTAssertEqual(model.rides.message?.long, true, "Android's LENGTH_LONG toast")
        settle { !self.model.rides.rides.isEmpty }
        XCTAssertNil(model.rides.undoOffer)
        XCTAssertEqual(try savedRides().map(\.id), [offer.rideId])
        XCTAssertEqual(L.rideKept, "Ride kept")
        XCTAssertTrue(model.rides.holdTrace.last.map { $0.hasPrefix("undo.bar.outside ") && $0.hasSuffix(" 500 restored") } == true, "\(model.rides.holdTrace)")
        // The bar is gone: a late tap on it (leaving) takes nothing and notes nothing.
        let trace = model.rides.holdTrace
        XCTAssertFalse(model.rides.undoTapped(offer.rideId, shownMs: shown))
        XCTAssertEqual(model.rides.holdTrace, trace)
    }

    /// The guard counts from the later of the bar's appearance and its offer's start: a bar that appears again (riding
    /// mode opened over it) or an offer that starts again on return (out of sight, then back) gets a fresh guard.
    func testTheUndoGuardRestartsWhenTheBarAppearsAgainOrItsOfferRestarts() throws {
        try openAndConnect()
        XCTAssertEqual(model.rides.start(), .started)
        ride(seconds: 5, speedTenths: 0)
        XCTAssertEqual(model.rides.stop(), .stopped)
        settle()
        let offer = try XCTUnwrap(model.rides.undoOffer)
        clock.advance(3_000)
        XCTAssertFalse(model.rides.undoTapped(offer.rideId, shownMs: clock.nowMs - 100), "a bar that appeared again 100 ms ago")
        XCTAssertFalse(model.rides.undoTapped(offer.rideId, shownMs: .max), "a bar not yet stamped")
        model.appVisible(false)
        clock.advance(1_000)
        XCTAssertFalse(model.rides.undoTapped(offer.rideId, shownMs: 0), "out of sight: no bar to tap")
        model.appVisible(true)
        clock.advance(200)
        let back = try XCTUnwrap(model.rides.undoOffer)
        XCTAssertFalse(model.rides.undoTapped(back.rideId, shownMs: 0), "back on screen 200 ms ago: the offer restarted, so inside")
        XCTAssertTrue(try savedRides().isEmpty)
        clock.advance(300)
        XCTAssertTrue(model.rides.undoTapped(back.rideId, shownMs: 0))
        settle { !self.model.rides.rides.isEmpty }
        XCTAssertEqual(try savedRides().map(\.id), [offer.rideId])
    }

    /// A second short ride replacing the offer: the first ride's bar is gone, so a tap for it takes nothing; the new
    /// bar's guard starts with its offer.
    func testAReplacedUndoOfferTakesNoTapAndTheNewOneIsGuarded() throws {
        try openAndConnect()
        XCTAssertEqual(model.rides.start(), .started)
        ride(seconds: 5, speedTenths: 0)
        XCTAssertEqual(model.rides.stop(), .stopped)
        settle()
        let first = try XCTUnwrap(model.rides.undoOffer)
        // Start refuses while the last ride's phone files are still being written ("finishing"): wait for them.
        settle { !self.model.phone.isSaving }
        clock.advance(1_000)
        XCTAssertEqual(model.rides.start(), .started)
        ride(seconds: 5, speedTenths: 0)
        XCTAssertEqual(model.rides.stop(), .stopped)
        settle()
        let second = try XCTUnwrap(model.rides.undoOffer)
        XCTAssertNotEqual(second.rideId, first.rideId)
        XCTAssertFalse(model.rides.undoTapped(first.rideId, shownMs: 0), "the replaced bar takes nothing")
        XCTAssertFalse(model.rides.undoTapped(second.rideId, shownMs: 0), "the new bar: its offer just started")
        XCTAssertTrue(try savedRides().isEmpty, "neither ride kept")
        clock.advance(ShortRideUndoGuard.guardMs)
        XCTAssertTrue(model.rides.undoTapped(second.rideId, shownMs: 0))
        settle { !self.model.rides.rides.isEmpty }
        XCTAssertEqual(try savedRides().map(\.id), [second.rideId], "only the ride the rider chose")
    }

    /// #1080 F02: a bar shown again late in its 8 s (riding mode opened over it at 7.7 s) gets a fresh guard and stays
    /// until 1.5 s after it, so a tap 600 ms after it appears brings the ride back; the first bar's timer, at 8 s, doesn't
    /// take it away.
    func testABarShownAgainLateTakesATapAfterItsFreshGuard() throws {
        try openAndConnect()
        XCTAssertEqual(model.rides.start(), .started)
        ride(seconds: 5, speedTenths: 0)
        XCTAssertEqual(model.rides.stop(), .stopped)
        settle()
        let offer = try XCTUnwrap(model.rides.undoOffer)
        model.rides.undoBarAppeared(offer.rideId)
        XCTAssertEqual(model.rides.undoBarRemainingMs(), RideController.undoBarMs, "shown at once: its 8 s as they were")
        clock.advance(7_700)
        let shown = model.rides.undoBarAppeared(offer.rideId)
        XCTAssertEqual(shown, clock.nowMs)
        XCTAssertEqual(model.rides.undoBarRemainingMs(), ShortRideUndoGuard.guardMs + ShortRideUndoGuard.afterGuardMs, "500 ms guard + 1.5 s")
        clock.advance(300)
        model.rides.undoExpired(offer.rideId)
        XCTAssertEqual(model.rides.undoOffer, offer, "the first bar's 8 s are up, but the bar shown again stays")
        clock.advance(300)
        XCTAssertEqual(model.rides.undoBarRemainingMs(), 1_400)
        XCTAssertTrue(model.rides.undoTapped(offer.rideId, shownMs: shown), "a tap 600 ms after the late bar appeared")
        XCTAssertEqual(model.rides.message?.text, L.rideKept)
        settle { !self.model.rides.rides.isEmpty }
        XCTAssertEqual(try savedRides().map(\.id), [offer.rideId])
        XCTAssertTrue(model.rides.holdTrace.last.map { $0.hasPrefix("undo.bar.outside ") && $0.hasSuffix(" 600 restored") } == true, "\(model.rides.holdTrace)")
    }

    /// The moment a late bar is given ends too: then the bar goes and the ride stays held. A bar shown with 2 s or more
    /// left keeps its time, and one appearing after its time is up gets none; one shown again inside its moment gets
    /// another (the end only moves later).
    func testALateBarsMomentEndsAndOnlyLateBarsGetOne() throws {
        try openAndConnect()
        XCTAssertEqual(model.rides.start(), .started)
        ride(seconds: 5, speedTenths: 0)
        XCTAssertEqual(model.rides.stop(), .stopped)
        settle()
        let offer = try XCTUnwrap(model.rides.undoOffer)
        clock.advance(3_000)
        model.rides.undoBarAppeared(offer.rideId)
        XCTAssertEqual(model.rides.undoBarRemainingMs(), 5_000, "5 s left: nothing more")
        clock.advance(4_700)
        model.rides.undoBarAppeared(offer.rideId)
        XCTAssertEqual(model.rides.undoBarRemainingMs(), 2_000)
        clock.advance(1_300)
        model.rides.undoBarAppeared(offer.rideId)
        XCTAssertEqual(model.rides.undoBarRemainingMs(), 2_000, "shown again inside its moment (9.0 s): another one")
        clock.advance(1_999)
        model.rides.undoExpired(offer.rideId)
        XCTAssertNotNil(model.rides.undoOffer, "1 ms left")
        clock.advance(1)
        XCTAssertEqual(model.rides.undoBarRemainingMs(), 0)
        model.rides.undoBarAppeared(offer.rideId)
        XCTAssertEqual(model.rides.undoBarRemainingMs(), 0, "appearing when its time is up: nothing more")
        model.rides.undoExpired(offer.rideId)
        XCTAssertNil(model.rides.undoOffer, "the bar went")
        XCTAssertTrue(try savedRides().isEmpty, "the ride stays held")
    }

    /// #1080 F01: VoiceOver and Switch Control need the button focused first, so their activation is never the stray tap:
    /// it counts inside the guard (a touch or key there is still ignored).
    func testAnAssistiveUndoSkipsTheGuard() throws {
        try openAndConnect()
        XCTAssertEqual(model.rides.start(), .started)
        ride(seconds: 5, speedTenths: 0)
        XCTAssertEqual(model.rides.stop(), .stopped)
        settle()
        let offer = try XCTUnwrap(model.rides.undoOffer)
        let shown = model.rides.undoBarAppeared(offer.rideId)
        clock.advance(100)
        XCTAssertFalse(model.rides.undoTapped(offer.rideId, shownMs: shown), "a touch 100 ms in: ignored")
        XCTAssertTrue(model.rides.undoTapped(offer.rideId, shownMs: shown, assistive: true), "VoiceOver's activation 100 ms in")
        XCTAssertEqual(model.rides.message?.text, L.rideKept)
        settle { !self.model.rides.rides.isEmpty }
        XCTAssertEqual(try savedRides().map(\.id), [offer.rideId])
        XCTAssertTrue(model.rides.holdTrace.last.map { $0.hasPrefix("undo.bar.assist ") && $0.hasSuffix(" 100 restored") } == true, "\(model.rides.holdTrace)")
        XCTAssertFalse(model.rides.undoTapped(offer.rideId, shownMs: shown, assistive: true), "the bar is gone: nothing more")
    }

    /// ShortRideUndoGuard's notes, as ShortRideUndoGuardTest (Java) pins them.
    func testTheUndoNotesMatchAndroid() {
        XCTAssertEqual(ShortRideUndoGuard.guardMs, 500)
        XCTAssertFalse(ShortRideUndoGuard.accepts(499)); XCTAssertTrue(ShortRideUndoGuard.accepts(500)); XCTAssertFalse(ShortRideUndoGuard.accepts(-1))
        XCTAssertEqual(ShortRideUndoGuard.note(wallMs: 1765400000000, sinceShownMs: 120, outcome: .ignored),
                       "undo.bar.inside 1765400000000 120 ignored")
        XCTAssertEqual(ShortRideUndoGuard.note(wallMs: 1765400000000, sinceShownMs: 2300, outcome: .restored),
                       "undo.bar.outside 1765400000000 2300 restored")
        XCTAssertEqual(ShortRideUndoGuard.note(wallMs: 1765400000000, sinceShownMs: 500, outcome: .missing),
                       "undo.bar.outside 1765400000000 500 missing")
        XCTAssertEqual(ShortRideUndoGuard.note(wallMs: 1765400000000, sinceShownMs: 100, assistive: true, outcome: .restored),
                       "undo.bar.assist 1765400000000 100 restored")
        XCTAssertTrue(ShortRideUndoGuard.accepts(100, assistive: true)); XCTAssertFalse(ShortRideUndoGuard.accepts(100, assistive: false))
        XCTAssertEqual(ShortRideUndoGuard.afterGuardMs, 1_500)
        XCTAssertEqual(ShortRideUndoGuard.expiry(endMs: 8_000, shownMs: 7_700), 9_700)
        XCTAssertEqual(ShortRideUndoGuard.expiry(endMs: 8_000, shownMs: 6_000), 8_000)
        XCTAssertEqual(ShortRideUndoGuard.expiry(endMs: 8_000, shownMs: 6_001), 8_001)
        XCTAssertEqual(ShortRideUndoGuard.expiry(endMs: 8_000, shownMs: 9_000), 8_000)
        XCTAssertEqual(ShortRideUndoGuard.expiry(endMs: 9_700, shownMs: 9_000), 11_000)
    }

    // MARK: automatic ends

    func testNoMotionForTenMinutesEndsTheRide() throws {
        try openAndConnect()
        XCTAssertEqual(model.rides.start(), .started)
        ride(seconds: 60)
        ride(seconds: 11 * 60, speedTenths: 0)
        XCTAssertFalse(model.rides.recording, "RideAutoStopPolicy's rule 3")
        let s = try XCTUnwrap(try savedRides().first)
        XCTAssertEqual(s.stopReason, RideStore.stopAutoNoMotion)
    }

    func testTheSwitchOffKeepsTheRideRecording() throws {
        settings.set(false, forKey: "ride_auto_stop")
        try openAndConnect()
        XCTAssertEqual(model.rides.start(), .started)
        ride(seconds: 60)
        ride(seconds: 11 * 60, speedTenths: 0)
        XCTAssertTrue(model.rides.recording, "End rides automatically off")
        XCTAssertEqual(model.rides.stop(), .stopped)
    }

    func testChargingEndsTheRide() throws {
        try openAndConnect()
        XCTAssertEqual(model.rides.start(), .started)
        ride(seconds: 60)
        transport.charging = true
        transport.applyCharging()
        for _ in 0..<120 where model.rides.recording {
            transport.ride(speedTenths: 0, odometerTenths: odometer)
            clock.advance(1_000)
            model.rides.tick()
            model.rides.linkChanged()
            settle()
        }
        XCTAssertFalse(model.rides.recording, "RideChargeRule: a charge ends the ride")
        XCTAssertEqual(try XCTUnwrap(try savedRides().first).stopReason, RideStore.stopCharging)
    }

    /// ScooterService.chargeEndHolds (1433, 1440-1441, 3115): a charge that ended the ride out of sight keeps the link
    /// for CHARGE_END_KEEP_MS (60 s) so Record charges automatically can start, then the work policy runs again.
    func testAChargeThatEndsTheRideOutOfSightKeepsTheLinkForAMinute() throws {
        try openAndConnect()
        let c = try XCTUnwrap(model.connection)
        XCTAssertEqual(model.rides.start(), .started)
        ride(seconds: 60)
        model.appVisible(false) // a recording keeps the link: no ten seconds armed
        settle()
        transport.charging = true
        transport.applyCharging()
        for _ in 0..<120 where model.rides.recording {
            transport.ride(speedTenths: 0, odometerTenths: odometer)
            clock.advance(1_000)
            model.rides.tick()
            model.rides.linkChanged()
            settle()
        }
        XCTAssertFalse(model.rides.recording)
        // The wall clock as the hold was kept, read before the save's wait: a slow save mustn't move it (#890 r1 F02).
        let wall = model.rides.wallClock()
        // The stop's phone save holds the link too (#854's work reason): over before the hold's minute is timed.
        model.awaitPhoneSaved()
        XCTAssertEqual(try XCTUnwrap(try savedRides().first).stopReason, RideStore.stopCharging)
        XCTAssertTrue(model.workReasons.holding || model.charges.recording, "chargeEndHolds (or the charge recording it waits for)")
        let kept = (settings.object(forKey: RideController.chargeEndKeepKey) as? NSNumber)?.int64Value
        XCTAssertTrue((wall + RideController.chargeEndKeepMs - 2_000...wall + RideController.chargeEndKeepMs).contains(kept ?? 0),
                      "the hold's end kept for a relaunch (#742 F04)")
        XCTAssertEqual(c.phase, .ready, "the link stays after the ride's stop")
        clock.advance(59_000)
        settle()
        XCTAssertEqual(c.phase, .ready, "within CHARGE_END_KEEP_MS")
        clock.advance(1_500)
        settle()
        if model.charges.recording {
            XCTAssertEqual(c.phase, .ready, "the charge recording keeps it now")
        } else {
            XCTAssertFalse(model.workReasons.holding, "the hold ran out")
            XCTAssertEqual(c.phase, .closed, "then the policy runs again: no reason, out of sight → the link ends")
        }
    }

    // MARK: recovery

    func testAnUnfinishedRideIsRecoveredAtLaunch() throws {
        try openAndConnect()
        XCTAssertEqual(model.rides.start(), .started)
        ride(seconds: 30)
        let id = try XCTUnwrap(model.rides.active?.id)
        // Volt is ended mid-ride (no STOP written); the next launch opens the same folder.
        let relaunched = makeModel()
        relaunched.rides.open()
        let end = Date().addingTimeInterval(30)
        while !relaunched.rides.storageReady && Date() < end { relaunched.rides.drain(); RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01)) }
        XCTAssertEqual(relaunched.rides.active?.id, id, "the unfinished ride records again, as Android's RideStore recovers it")
        XCTAssertEqual(relaunched.rides.active?.recovered, true)
        XCTAssertTrue(relaunched.workReasons.recording)
        let text = try String(contentsOf: root.appendingPathComponent("rides/\(id).csv"), encoding: .utf8)
        XCTAssertTrue(text.contains("Recorder process restarted"))
    }

    // MARK: refusals

    func testEachRefusalSaysWhyInAndroidsWords() throws {
        XCTAssertEqual(model.rides.start(), .noStorage)
        XCTAssertEqual(model.rides.message?.text, "Ride storage is unavailable.")
        model.rides.open()
        settle { self.model.rides.storageReady }
        XCTAssertEqual(model.rides.start(), .notConnected)
        XCTAssertEqual(model.rides.message?.text, "Connect first")
        // The simulation records a simulated ride on the iPhone (SimulatedRideTests), under its own scooter id, and its
        // ride ends with it.
        model.startSimulation()
        clock.advance(3_000)
        settle()
        XCTAssertEqual(model.rides.start(), .started)
        XCTAssertEqual(model.rides.active?.scooterId, RideController.simulationScooterId)
        model.exitSimulation()
        settle()
        XCTAssertFalse(model.rides.recording, "the simulated ride ended with its simulation")
        clock.advance(3_000)
        settle()
        model.awaitPhoneSaved()
        XCTAssertEqual(model.rides.start(), .started)
        XCTAssertNotEqual(model.rides.active?.scooterId, RideController.simulationScooterId)
        XCTAssertEqual(model.rides.start(), .alreadyRecording, "one recording at a time")
        XCTAssertEqual(model.rides.stop(), .stopped)
        XCTAssertEqual(model.rides.stop(), .notRecording)
    }

    func testChangingScooterWhileRecordingIsRefused() throws {
        try openAndConnect()
        XCTAssertEqual(model.rides.start(), .started)
        let other = SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:02", advertisedPid: "25382")
        model.store.put(other)
        XCTAssertNil(model.connect(other.id))
        XCTAssertEqual(model.rides.message?.text, "Stop the current recording first")
        XCTAssertFalse(model.forgetAfterBackup(scooter.id))
        XCTAssertFalse(model.startSimulation().isSimulated)
        XCTAssertEqual(model.activeScooter?.id, scooter.id)
        XCTAssertEqual(model.rides.stop(), .stopped)
    }

    // MARK: the switches

    func testTheSwitchesUseAndroidsNamesAndDefaults() {
        XCTAssertEqual(PrefsRegistry.App.rideAutoStop.name, "ride_auto_stop")
        XCTAssertEqual(PrefsRegistry.App.rideAutoStop.defaultValue, true)
        XCTAssertEqual(PrefsRegistry.App.autoRecordRides.name, "auto_record_rides")
        XCTAssertEqual(PrefsRegistry.App.autoRecordRides.defaultValue, false)
        XCTAssertEqual(PrefsRegistry.App.autoRecordBackground.name, "auto_record_background")
        XCTAssertEqual(L.rideAutoStop, "End rides automatically")
        XCTAssertEqual(L.rideAutoRecord, "Record rides automatically")
    }

    func testRecordRidesAutomaticallyStartsARideWhenTheScooterMoves() throws {
        settings.set(true, forKey: "auto_record_rides")
        try openAndConnect()
        for _ in 0..<20 where !model.rides.recording {
            transport.ride(speedTenths: 150, odometerTenths: odometer)
            clock.advance(1_000)
            model.rides.linkChanged()
            settle()
        }
        XCTAssertTrue(model.rides.recording, "AutoStartPolicy: the connected scooter moves")
        XCTAssertEqual(model.rides.stop(), .stopped)
    }

    // MARK: the Ride page's loading

    /// A library of `count` finished synthetic rides in this test's folder.
    private func seedRides(_ count: Int) throws {
        let library = try RideLibrary(directory: root.appendingPathComponent("rides"), heldDirectory: root.appendingPathComponent("rides-held"))
        for i in 0..<count {
            let wall: Int64 = 1_791_806_400_000 + Int64(i) * 86_400_000
            _ = try library.start(scooterId: "UT5", label: "Ride \(i)", wallMs: wall, monoMs: 0)
            for s in 0..<60 {
                let ms = Int64(s) * 1000
                try library.sample(wallMs: wall + ms, monoMs: ms, readings: [
                    ("speed_kmh", RideJournal.Reading(number: 18, text: "18", unit: "", sourceCmd: 0x92, updatedMonoMs: ms)),
                    ("odometer_km", RideJournal.Reading(number: 100 + Double(s) * 0.01, text: "", unit: "", sourceCmd: 0x92, updatedMonoMs: ms))])
            }
            _ = try library.stop(wallMs: wall + 60_000, monoMs: 60_000)
        }
    }

    func testASlowLoadShowsThePlaceholderThenTheRows() throws {
        try seedRides(6)
        // Each read waits for the test, so the steps don't depend on the machine's speed.
        let gate = DispatchSemaphore(value: 0)
        model.rides.beforeEachRead = { gate.wait() }
        model.rides.open()
        // The page draws at once: the library opens and reads off the main thread.
        XCTAssertEqual(model.rides.history, .loading)
        spin { self.model.rides.loadProgress.total == 6 }
        XCTAssertEqual(model.rides.history, .loading)
        var seen: [Int] = [model.rides.loadProgress.read]
        for n in 1...6 {
            gate.signal()
            spin { self.model.rides.loadProgress.read >= n }
            seen.append(model.rides.loadProgress.read)
        }
        spin { self.model.rides.history != .loading }
        XCTAssertEqual(model.rides.history, .loaded)
        XCTAssertEqual(model.rides.rides.count, 6)
        XCTAssertEqual(seen, [0, 1, 2, 3, 4, 5, 6], "the count rises one ride at a time and never goes back")
        XCTAssertEqual(model.rides.loadStartedMs, -1, "the line goes with the placeholder")
        // A warm open (and a reload) keeps the rows: no placeholder.
        model.rides.beforeEachRead = nil
        model.rides.loadRecent()
        XCTAssertEqual(model.rides.history, .loaded)
        settle()
        XCTAssertEqual(model.rides.history, .loaded)
    }

    func testTheProgressLineWaitsOneAndAHalfSeconds() {
        let progress = RideController.LoadProgress(read: 42, total: 135)
        XCTAssertNil(RideLoadingLine.text(progress: progress, startedMs: 10_000, nowMs: 10_000))
        XCTAssertNil(RideLoadingLine.text(progress: progress, startedMs: 10_000, nowMs: 11_499), "a quick load never shows it")
        XCTAssertEqual(RideLoadingLine.text(progress: progress, startedMs: 10_000, nowMs: 11_500), "Reading rides… 42 of 135")
        XCTAssertNil(RideLoadingLine.text(progress: progress, startedMs: -1, nowMs: 20_000), "no load, no line")
        XCTAssertEqual(L.ridesLoadingProgress(1234, 5678), "Reading rides… 1234 of 5678", "whole numbers as Fmt.integer")
        XCTAssertEqual(L.ridesLoading, "Loading rides…")
    }

    /// The 1.5 s rule on the injected clock: the reads wait for the test, and only the ManualScheduler moves time.
    func testASlowLoadShowsTheLineAfterOneAndAHalfSeconds() throws {
        try seedRides(4)
        let gate = DispatchSemaphore(value: 0)
        model.rides.beforeEachRead = { gate.wait() }
        model.rides.open()
        spin { self.model.rides.loadProgress.total == 4 }
        XCTAssertEqual(model.rides.history, .loading)
        let started = model.rides.loadStartedMs
        XCTAssertGreaterThanOrEqual(started, 0)
        let line = { RideLoadingLine.text(progress: self.model.rides.loadProgress, startedMs: self.model.rides.loadStartedMs,
                                          nowMs: self.clock.nowMs) }
        XCTAssertNil(line())
        gate.signal()
        spin { self.model.rides.loadProgress.read >= 1 }
        clock.advance(1_499)
        XCTAssertNil(line(), "not before 1.5 s")
        clock.advance(1)
        XCTAssertEqual(line(), "Reading rides… 1 of 4")
        for _ in 0..<3 { gate.signal() }
        spin { self.model.rides.history == .loaded }
        XCTAssertNil(line(), "it goes with the placeholder rows")
    }

    func testAFailedLoadSaysWhatAndroidSays() throws {
        try openAndConnect()
        // The ride folder can't be listed any more (removed and replaced by a file).
        let rides = root.appendingPathComponent("rides")
        try FileManager.default.removeItem(at: rides)
        try Data([0]).write(to: rides)
        model.rides.loadRecent()
        settle { self.model.rides.history == .unreadable }
        XCTAssertEqual(model.rides.history, .unreadable)
        XCTAssertEqual(L.ridesUnreadable, "Could not read saved rides")
        XCTAssertNil(RideLoadingLine.text(progress: model.rides.loadProgress, startedMs: model.rides.loadStartedMs, nowMs: clock.nowMs + 10_000))
    }

    func testStorageThatWontOpenSaysSo() {
        let failing = RideController(root: root, settings: settings, clock: clock, makeLibrary: { _ in throw RideLibraryError.cannotList })
        failing.open()
        let end = Date().addingTimeInterval(30)
        while !failing.storageFailed && Date() < end { failing.drain(); RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01)) }
        XCTAssertTrue(failing.storageFailed)
        XCTAssertEqual(failing.history, .unreadable)
        XCTAssertEqual(failing.start(), .noStorage)
    }

    func testLoadingAgainMidLoadRunsOneLoadAtATime() throws {
        try seedRides(5)
        var reads = 0
        let gate = DispatchSemaphore(value: 0)
        model.rides.beforeEachRead = { reads += 1; gate.wait() }
        model.rides.open()
        spin { self.model.rides.loadProgress.total == 5 }
        // Leaving the page and opening it again mid-load (the first read is held): the running load takes the request.
        model.rides.loadRecent(); model.rides.loadRecent(); model.rides.loadRecent()
        for _ in 0..<20 { gate.signal() }
        spin { self.model.rides.history == .loaded && !self.model.rides.loading_ }
        settle()
        XCTAssertEqual(model.rides.rides.count, 5)
        XCTAssertEqual(reads, 10, "the running load and one more pass")
    }

    // MARK: review fixes

    /// F09: the phone's Bluetooth goes off mid-ride and iOS suspends Volt: no tick while the clock passes the went-quiet
    /// deadline. Bluetooth comes back and a reading arrives: the ride ends as of its deadline, and that reading doesn't
    /// lengthen it.
    func testAnOverdueAutomaticEndEndsTheRideAtItsDeadline() throws {
        let base: Int64 = 1_800_000_000_000
        model.rides.wallClock = { [unowned self] in base + self.clock.nowMs }
        try openAndConnect()
        XCTAssertEqual(model.rides.start(), .started)
        ride(seconds: 60)
        let lastFrame = clock.nowMs
        transport.dropWithBluetoothOff()
        for _ in 0..<2 { clock.advance(1_000); model.rides.tick() }
        settle()
        XCTAssertTrue(model.rides.recording)
        // Suspended: twenty minutes with no tick (the countdown is five).
        clock.advance(20 * 60_000)
        transport.bluetoothOff = false
        model.connection?.retryWaiting()
        clock.advance(3_000)
        settle()
        ride(seconds: 2)
        settle { !self.model.rides.recording }
        XCTAssertFalse(model.rides.recording, "the overdue end runs first, on the wake")
        let s = try XCTUnwrap(try savedRides().first)
        XCTAssertTrue(s.stopReason?.hasPrefix("AUTO_QUIET") == true, "the went-quiet countdown's end")
        XCTAssertLessThanOrEqual(s.endWallMs, base + lastFrame + RideAutoStopPolicy.quietLongMs + 2_000, "as of its deadline")
        XCTAssertGreaterThanOrEqual(s.endWallMs, base + lastFrame + RideAutoStopPolicy.quietLongMs - 2_000)
        XCTAssertLessThan(s.elapsedMs, 60_000 + RideAutoStopPolicy.quietLongMs + 5_000, "the late reading never lengthens it")
        // #766 r2 F02: Home's hand-off measures from the ride's own end (RideStore.lastStopWallMs), not the wake: long
        // past, so nothing is held as "Ride saved".
        XCTAssertEqual(model.rides.lastStopWallMs, s.endWallMs)
        XCTAssertFalse(model.rides.stopRecent)
    }

    // MARK: #721 r1 gates 6 and 7: the planned "Ride ended automatically" and the ride agree

    /// A countdown running out of sight with a stand-in notification center: returns its deadline (wall) and the center.
    private func countdownOutOfSight(base: Int64) throws -> (deadline: Int64, center: FakeNoticeCenter, id: String) {
        let center = FakeNoticeCenter()
        center.permissionNow = .allowed
        AppModel.makeNoticeCenter = { center }
        model = makeModel()
        model.rides.wallClock = { [unowned self] in base + self.clock.nowMs }
        model.notices.visibleSource = { false }
        try openAndConnect()
        XCTAssertEqual(model.rides.start(), .started)
        let id = try XCTUnwrap(model.rides.active?.id)
        ride(seconds: 60)
        transport.dropWithBluetoothOff()
        for _ in 0..<2 { clock.advance(1_000); model.rides.tick() }
        settle()
        XCTAssertTrue(model.rides.recording)
        let deadline = try XCTUnwrap(model.notices.rides?.deadlineWall, "a countdown runs")
        XCTAssertNotNil(center.pending[NoticeRequest.id(.autoStop, scooter.id.uuidString)], "planned out of sight")
        return (deadline, center, id)
    }

    private func relaunch(base: Int64) -> AppModel {
        let relaunched = makeModel()
        relaunched.rides.wallClock = { [unowned self] in base + self.clock.nowMs }
        relaunched.rides.open()
        let end = Date().addingTimeInterval(30)
        while !relaunched.rides.storageReady && Date() < end { relaunched.rides.drain(); RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01)) }
        relaunched.rides.drain(); RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        return relaunched
    }

    func testAnAnnouncedEndIsWhatRecoveryFindsAfterItsDeadline() throws {
        let base: Int64 = 1_800_000_000_000
        defer { AppModel.makeNoticeCenter = { SystemNoticeCenter() } }
        let (deadline, center, id) = try countdownOutOfSight(base: base)
        // iOS ends Volt before the deadline; the planned notice shows; Volt opens a second after it, when the journal's
        // last row is still inside recovery's own bound (which alone would resume the ride).
        center.fire(upTo: deadline, zone: .current)
        clock.advance(deadline - (base + clock.nowMs) + 1_000)
        let relaunched = relaunch(base: base)
        XCTAssertNil(relaunched.rides.active, "the ride the notice announced is ended, not resumed")
        let s = try XCTUnwrap(try savedRides().first { $0.id == id })
        XCTAssertTrue(s.stopReason?.hasPrefix("AUTO_QUIET") == true)
        XCTAssertLessThanOrEqual(s.endWallMs, deadline, "as of the deadline at the latest: the file bears the notice out")
        let notice = try XCTUnwrap(center.delivered[NoticeRequest.id(.autoStop, scooter.id.uuidString)])
        XCTAssertEqual(notice.title, L.rideAutoStopTitle, "the stop's own notice replaces the planned one")
        XCTAssertNil(settings.string(forKey: RideNotices.announcedKey))
    }

    func testARideRecoveredBeforeItsAnnouncedEndResumesAndTheNoticeIsTakenBack() throws {
        let base: Int64 = 1_800_000_000_000
        defer { AppModel.makeNoticeCenter = { SystemNoticeCenter() } }
        let (deadline, center, id) = try countdownOutOfSight(base: base)
        // A background launch (no recovery) leaves the plan alone (gate 5).
        let background = makeModel()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        _ = background
        XCTAssertNotNil(center.pending[NoticeRequest.id(.autoStop, scooter.id.uuidString)], "kept for recovery")
        clock.advance(deadline - (base + clock.nowMs) - 60_000)
        let relaunched = relaunch(base: base)
        XCTAssertEqual(relaunched.rides.active?.id, id, "before the deadline the ride resumes")
        XCTAssertTrue(center.all.isEmpty, "and the notice that would have said it ended is taken back")
        XCTAssertNil(settings.string(forKey: RideNotices.announcedKey))
    }

    func testAStepInFlightWhenTheRideStopsNeverPutsItsCountdownBack() throws {
        defer { AppModel.makeNoticeCenter = { SystemNoticeCenter() } }
        let base: Int64 = 1_800_000_000_000
        let (_, center, _) = try countdownOutOfSight(base: base)
        // One more step is queued; the rider ends the ride before its hand-back runs.
        clock.advance(1_000); model.rides.tick()
        XCTAssertEqual(model.rides.stop(), .stopped)
        var reported: [Int64?] = []
        let hook = model.rides.onCountdown
        model.rides.onCountdown = { reported.append($0); hook?($0, $1) }
        settle()
        XCTAssertTrue(reported.allSatisfy { $0 == nil }, "the stopped ride's step never reports its countdown")
        XCTAssertNil(model.notices.rides?.deadlineWall)
        model.notices.rides?.wentOffScreen()
        XCTAssertNil(center.pending[NoticeRequest.id(.autoStop, scooter.id.uuidString)], "nothing planned for a ride ended by hand")
    }

    /// #731 F09: a plan an earlier build made with no announced end kept is taken back when recovery resumes the ride.
    func testAPlanFromAnEarlierBuildIsTakenBackWhenTheRideResumes() throws {
        let base: Int64 = 1_800_000_000_000
        defer { AppModel.makeNoticeCenter = { SystemNoticeCenter() } }
        let (deadline, center, id) = try countdownOutOfSight(base: base)
        settings.removeObject(forKey: RideNotices.announcedKey)
        clock.advance(deadline - (base + clock.nowMs) - 60_000)
        let relaunched = relaunch(base: base)
        XCTAssertEqual(relaunched.rides.active?.id, id, "before the deadline the ride resumes")
        XCTAssertTrue(center.all.isEmpty, "the earlier build's 'Ride ended automatically' is taken back")
    }

    /// #731 F10: a recovery whose save fails (the disk full) keeps the announced deadline, so the launch after space is
    /// freed still ends the ride as of it rather than resuming it.
    func testAFailedSaveAtRecoveryKeepsTheAnnouncedDeadline() throws {
        let base: Int64 = 1_800_000_000_000
        defer { AppModel.makeNoticeCenter = { SystemNoticeCenter() } }
        let (deadline, center, id) = try countdownOutOfSight(base: base)
        center.fire(upTo: deadline, zone: .current)
        clock.advance(deadline - (base + clock.nowMs) + 1_000)
        let journal = root.appendingPathComponent("rides", isDirectory: true).appendingPathComponent(id + ".csv")
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: journal.path) }
        var waiterSawReady: Bool?
        func reopen(failing: Bool) -> (RideController, held: Bool?) {
            let notices = Notices(center: center, defaults: settings)
            let rideNotices = RideNotices(notices: notices, scope: { [unowned self] in self.scooter.id.uuidString }, visible: { false },
                                          zone: { .current }, defaults: settings)
            let rides = RideController(root: root, settings: settings, clock: clock, makeLibrary: { root in
                let lib = try RideLibrary(directory: root.appendingPathComponent("rides", isDirectory: true),
                                          heldDirectory: root.appendingPathComponent("rides-held", isDirectory: true))
                // The disk fills after the open: the recovery's save fails.
                if failing { try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: journal.path) }
                return lib
            })
            rides.timerTicks = false
            rides.wallClock = { [unowned self] in base + self.clock.nowMs }
            rides.announcedEnd = { rideNotices.announcedEnd($0) }
            var held: Bool?
            rides.onRecovered = { resumed, h in held = h; rideNotices.recovered(resumed, held: h) }
            rides.open()
            waiterSawReady = nil
            rides.open { waiterSawReady = rides.storageReady }
            let end = Date().addingTimeInterval(30)
            while held == nil && Date() < end { rides.drain(); RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01)) }
            return (rides, held)
        }
        let first = reopen(failing: true)
        XCTAssertEqual(waiterSawReady, true, "#731 r3 F05: an open asked for during one is answered when it completes")
        XCTAssertEqual(first.held, true, "the save failed: the ride is held for Retry save")
        XCTAssertNotNil(settings.string(forKey: RideNotices.announcedKey), "its announced deadline is kept")
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: journal.path)
        // r2 F11: Retry save (space freed) ends it at the announced deadline with the countdown's reason, not at the
        // last row; r3 F11: the stop clears the retry, so a later ride's stop is the rider's own.
        XCTAssertTrue(first.0.staleRetry)
        XCTAssertEqual(first.0.stop(), .stopped)
        XCTAssertFalse(first.0.staleRetry)
        first.0.drain()
        let retried = try XCTUnwrap(try savedRides().first { $0.id == id })
        XCTAssertGreaterThan(retried.endWallMs, deadline - 2_000, "at the announced deadline, not the last row")
        clock.advance(1_000)
        let second = reopen(failing: false)
        XCTAssertEqual(second.held, false)
        XCTAssertNil(second.0.active, "ended as of the deadline, not resumed")
        let saved = try XCTUnwrap(try savedRides().first { $0.id == id })
        XCTAssertTrue(saved.stopReason?.hasPrefix("AUTO_QUIET") == true)
        XCTAssertLessThanOrEqual(saved.endWallMs, deadline)
        XCTAssertNil(settings.string(forKey: RideNotices.announcedKey))
    }

    /// #731 F11: an announced no-motion end is saved as a no-motion end (its shown end the last motion), not a quiet one.
    func testAnAnnouncedNoMotionEndIsSavedWithItsOwnReason() throws {
        let base: Int64 = 1_800_000_000_000
        defer { AppModel.makeNoticeCenter = { SystemNoticeCenter() } }
        let center = FakeNoticeCenter()
        center.permissionNow = .allowed
        AppModel.makeNoticeCenter = { center }
        model = makeModel()
        model.rides.wallClock = { [unowned self] in base + self.clock.nowMs }
        model.notices.visibleSource = { false }
        try openAndConnect()
        XCTAssertEqual(model.rides.start(), .started)
        let id = try XCTUnwrap(model.rides.active?.id)
        ride(seconds: 60)
        // Standing still, linked, out of sight: the no-motion countdown runs; iOS ends Volt close to its deadline.
        ride(seconds: 9 * 60 + 30, speedTenths: 0)
        XCTAssertTrue(model.rides.recording)
        let deadline = try XCTUnwrap(model.notices.rides?.deadlineWall)
        XCTAssertTrue(settings.string(forKey: RideNotices.announcedKey)?.hasSuffix("|" + RideStore.stopAutoNoMotion) == true,
                      settings.string(forKey: RideNotices.announcedKey) ?? "none kept")
        clock.advance(deadline - (base + clock.nowMs) + 1_000)
        let relaunched = relaunch(base: base)
        XCTAssertNil(relaunched.rides.active, "ended as of the announced deadline")
        let s = try XCTUnwrap(try savedRides().first { $0.id == id })
        XCTAssertEqual(s.stopReason, RideStore.stopAutoNoMotion)
        XCTAssertLessThan(s.shownEndWallMs, deadline - 9 * 60_000, "shown as ending at the last motion")
    }

    /// F13: a ride too short to keep, ended out of sight, keeps its Undo until Volt is back; the bar's time starts then.
    func testAnUndoOfferMadeOutOfSightWaitsForVoltToComeBack() throws {
        try openAndConnect()
        XCTAssertEqual(model.rides.start(), .started)
        ride(seconds: 5, speedTenths: 0)
        model.appVisible(false)
        XCTAssertEqual(model.rides.stop(), .stopped)
        settle()
        let offer = try XCTUnwrap(model.rides.undoOffer)
        XCTAssertFalse(offer.onScreen, "out of sight: no bar yet")
        XCTAssertEqual(model.rides.undoBarRemainingMs(), 0)
        clock.advance(5 * 60_000)
        model.appVisible(true)
        let shown = try XCTUnwrap(model.rides.undoOffer)
        XCTAssertTrue(shown.onScreen)
        XCTAssertEqual(model.rides.undoBarRemainingMs(), RideController.undoBarMs, "the bar's 8 s start on return")
    }

    func testAnUndoOfferOutOfSightForTenMinutesGoes() throws {
        try openAndConnect()
        XCTAssertEqual(model.rides.start(), .started)
        ride(seconds: 5, speedTenths: 0)
        model.appVisible(false)
        XCTAssertEqual(model.rides.stop(), .stopped)
        settle()
        XCTAssertNotNil(model.rides.undoOffer)
        clock.advance(RideController.undoNoticeMs + 1)
        model.appVisible(true)
        XCTAssertNil(model.rides.undoOffer, "UNDO_NOTICE_MS")
    }

    /// F06: after a manual stop, riding off after Volt's own background pause releases the hold (ownPause).
    func testRidingOffAfterTheBackgroundPauseReleasesTheManualStopHold() throws {
        settings.set(true, forKey: "auto_record_rides")
        try openAndConnect()
        XCTAssertEqual(model.rides.start(), .started)
        ride(seconds: 120)
        XCTAssertEqual(model.rides.stop(), .stopped)
        settle()
        // The pause out of sight and the later automatic start both wait for the stop's phone save (#854, #866).
        model.awaitPhoneSaved()
        XCTAssertFalse(model.rides.recording)
        // Held: moving again on the same link doesn't start one.
        for _ in 0..<6 {
            transport.ride(speedTenths: 150, odometerTenths: odometer)
            clock.advance(1_000); model.rides.linkChanged(); settle()
        }
        XCTAssertFalse(model.rides.recording, "the rider's stop holds auto-record")
        model.appVisible(false)
        clock.advance(10_000)
        settle()
        XCTAssertTrue(try XCTUnwrap(model.connection).pausedInBackground)
        clock.advance(60_000)
        model.rides.linkChanged()
        model.appVisible(true)
        clock.advance(3_000)
        settle()
        XCTAssertEqual(model.connection?.phase, .ready)
        for _ in 0..<10 where !model.rides.recording {
            transport.ride(speedTenths: 150, odometerTenths: odometer)
            clock.advance(1_000); model.rides.linkChanged(); settle()
        }
        XCTAssertTrue(model.rides.recording, "riding off after Volt's own pause ends the hold")
        XCTAssertEqual(model.rides.stop(), .stopped)
    }

    /// F02: Add while recording is refused first, with Android's words, and the active scooter stays.
    func testAddingAScooterWhileRecordingIsRefusedFirst() throws {
        try openAndConnect()
        XCTAssertEqual(model.rides.start(), .started)
        let sighting = ScanSighting(id: UUID(), name: "NAVEE", rssi: -50, advertisedPid: "25382",
                                    address: HardwareAddress(text: "02:00:00:00:00:09"))
        XCTAssertThrowsError(try model.add(sighting, keyText: testKey, name: "Other")) { error in
            XCTAssertEqual(error as? AppModel.AddError, .changeUnavailable("Stop the current recording first"))
        }
        XCTAssertEqual(model.store.scooters.count, 1, "nothing saved")
        XCTAssertEqual(model.activeScooter?.id, scooter.id)
        XCTAssertEqual(model.rides.stop(), .stopped)
    }

    /// F01: once the ride library is asked to open, scooter changes wait until an open has succeeded (and recovered
    /// any ride); a failed open keeps them waiting until a later one succeeds.
    func testScooterChangesWaitForTheRideLibrary() throws {
        let gate = DispatchSemaphore(value: 0)
        let other = SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:02", advertisedPid: "25382")
        model.store.put(other)
        model.rides.beforeEachRead = { gate.wait() }
        try seedRides(1)
        model.rides.open()
        XCTAssertTrue(model.rides.awaitingLibrary)
        XCTAssertEqual(model.scooterChangeUnavailable(), L.serviceStarting)
        XCTAssertFalse(model.forgetAfterBackup(other.id))
        XCTAssertEqual(model.rides.message?.text, "Your local scooter service is starting.")
        spin { self.model.rides.storageReady }
        gate.signal()
        XCTAssertNil(model.scooterChangeUnavailable())
        XCTAssertTrue(model.forgetAfterBackup(other.id))
        // A failed open keeps refusing.
        let failing = RideController(root: root, settings: settings, clock: clock, makeLibrary: { _ in throw RideLibraryError.cannotList })
        failing.open()
        let end = Date().addingTimeInterval(30)
        while !failing.storageFailed && Date() < end { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01)) }
        XCTAssertTrue(failing.awaitingLibrary, "no open has succeeded")
    }

    /// F02: an offer on screen when Volt leaves becomes one made out of sight: its bar starts again on return.
    func testAnUndoOfferOnScreenWaitsAgainWhenVoltLeaves() throws {
        try openAndConnect()
        XCTAssertEqual(model.rides.start(), .started)
        ride(seconds: 5, speedTenths: 0)
        XCTAssertEqual(model.rides.stop(), .stopped)
        settle()
        XCTAssertEqual(model.rides.undoOffer?.onScreen, true)
        clock.advance(6_000)
        model.appVisible(false)
        XCTAssertEqual(model.rides.undoOffer?.onScreen, false)
        clock.advance(60_000)
        model.appVisible(true)
        XCTAssertEqual(model.rides.undoBarRemainingMs(), RideController.undoBarMs, "a full 8 s again")
    }

    // MARK: F06, a ride recovered long after Volt was ended

    func testARideRecoveredSecondsLaterResumes() throws {
        let base: Int64 = 1_800_000_000_000
        model.rides.wallClock = { [unowned self] in base + self.clock.nowMs }
        try openAndConnect()
        XCTAssertEqual(model.rides.start(), .started)
        ride(seconds: 30)
        let id = try XCTUnwrap(model.rides.active?.id)
        clock.advance(20_000)
        let again = makeModel()
        again.rides.wallClock = { [unowned self] in base + self.clock.nowMs }
        again.rides.open()
        let end = Date().addingTimeInterval(30)
        while !again.rides.storageReady && Date() < end { again.rides.drain(); RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01)) }
        XCTAssertEqual(again.rides.active?.id, id, "a recent last row resumes, as Android")
    }

    func testARideRecoveredHoursLaterEndsAtItsLastRow() throws {
        let base: Int64 = 1_800_000_000_000
        model.rides.wallClock = { [unowned self] in base + self.clock.nowMs }
        try openAndConnect()
        XCTAssertEqual(model.rides.start(), .started)
        ride(seconds: 120)
        let id = try XCTUnwrap(model.rides.active?.id)
        let lastRow = base + clock.nowMs
        // Volt is ended mid-ride and opened three hours later.
        let later = makeModel()
        later.rides.wallClock = { [unowned self] in base + self.clock.nowMs + 3 * 3_600_000 }
        later.rides.open()
        let end = Date().addingTimeInterval(30)
        while !(later.rides.storageReady && later.rides.history == .loaded && later.rides.rides.count == 1) && Date() < end {
            later.rides.drain(); RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01))
        }
        XCTAssertNil(later.rides.active, "not resumed")
        XCTAssertFalse(later.rides.recording)
        let s = try XCTUnwrap(try savedRides().first { $0.id == id })
        XCTAssertFalse(s.active)
        XCTAssertEqual(s.stopReason?.hasPrefix("AUTO_QUIET_DISCONNECT"), true, "Android's restart countdown's end")
        let text = try String(contentsOf: root.appendingPathComponent("rides/\(id).csv"), encoding: .utf8)
        XCTAssertEqual(text.components(separatedBy: "\n").filter { $0.contains(",STOP,") }.count, 1)
        XCTAssertLessThanOrEqual(s.endWallMs, lastRow, "as of its last row")
        XCTAssertGreaterThanOrEqual(s.endWallMs, lastRow - 2_000)
        // A scooter connecting now starts a new ride; the old one isn't extended.
        later.appVisible(true)
        clock.advance(3_000)
        spin { later.connection?.phase == .ready }
        XCTAssertEqual(later.rides.start(), .started)
        XCTAssertNotEqual(later.rides.active?.id, id)
        XCTAssertEqual(later.rides.stop(), .stopped)
    }

    func testAJournalWithNoRowsOpensWithNothingRecording() throws {
        let rides = root.appendingPathComponent("rides")
        try FileManager.default.createDirectory(at: rides, withIntermediateDirectories: true)
        try Data(RideJournal.header.utf8).write(to: rides.appendingPathComponent("0f0e0d0c-0b0a-4908-8706-050403020101.csv"))
        model.rides.wallClock = { 1_800_000_000_000 + 3 * 3_600_000 }
        model.rides.open()
        settle { self.model.rides.storageReady }
        XCTAssertTrue(model.rides.storageReady)
        XCTAssertFalse(model.rides.recording)
    }

    /// F10: one journal that can't be read makes the list unreadable, as RideStore.list throws and RidesScreen says
    /// "Could not read saved rides". Damaged as VoltKit's #702 F03 test damages one (a line too long to replay).
    func testAnUnreadableRideMakesTheListUnreadable() throws {
        try seedRides(2)
        model.rides.open()
        settle { self.model.rides.history == .loaded }
        XCTAssertEqual(model.rides.rides.count, 2)
        let bad = "0f0e0d0c-0b0a-4908-8706-050403020100"
        try Data((RideJournal.header + String(repeating: "x", count: 70_000) + "\n").utf8)
            .write(to: root.appendingPathComponent("rides/\(bad).csv"))
        model.rides.loadRecent()
        settle { self.model.rides.history == .unreadable }
        XCTAssertEqual(model.rides.history, .unreadable, "RidesScreen: Could not read saved rides")
        XCTAssertEqual(L.ridesUnreadable, "Could not read saved rides")
    }

    // MARK: #711 r3 follow-ups

    private func relaunched(after ms: Int64, base: Int64) -> AppModel {
        let later = makeModel()
        later.rides.wallClock = { [unowned self] in base + self.clock.nowMs + ms }
        later.rides.open()
        let end = Date().addingTimeInterval(30)
        while !(later.rides.storageReady && later.rides.history == .loaded) && Date() < end {
            later.rides.drain(); RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01))
        }
        return later
    }

    /// With End rides automatically off, Android resumes a recovered ride and leaves the end to the rider.
    func testARecoveredRideResumesWithTheAutomaticEndOff() throws {
        settings.set(false, forKey: "ride_auto_stop")
        let base: Int64 = 1_800_000_000_000
        model.rides.wallClock = { [unowned self] in base + self.clock.nowMs }
        try openAndConnect()
        XCTAssertEqual(model.rides.start(), .started)
        ride(seconds: 60)
        let id = try XCTUnwrap(model.rides.active?.id)
        let later = relaunched(after: 3 * 3_600_000, base: base)
        XCTAssertEqual(later.rides.active?.id, id)
    }

    /// The bound comes from the journal's tail: the link already down at riding speed means the five-minute countdown,
    /// so a relaunch six minutes later ends the ride where a link-up tail (ten minutes) would resume it.
    func testTheStaleBoundComesFromTheTail() throws {
        let base: Int64 = 1_800_000_000_000
        model.rides.wallClock = { [unowned self] in base + self.clock.nowMs }
        try openAndConnect()
        XCTAssertEqual(model.rides.start(), .started)
        ride(seconds: 60)
        transport.dropWithBluetoothOff()
        for _ in 0..<2 { clock.advance(1_000); model.rides.tick() }
        settle()
        let id = try XCTUnwrap(model.rides.active?.id)
        let later = relaunched(after: 6 * 60_000, base: base)
        XCTAssertNil(later.rides.active, "past the five minutes the tail allows")
        XCTAssertEqual(try savedRides().first { $0.id == id }?.active, false)
        XCTAssertEqual(RideAutoStopPolicy.recoveryBoundMs(linkDown: false, lastSpeedKmh: 18), 600_000)
        XCTAssertEqual(RideAutoStopPolicy.recoveryBoundMs(linkDown: true, lastSpeedKmh: 18), 300_000)
        XCTAssertEqual(RideAutoStopPolicy.recoveryBoundMs(linkDown: true, lastSpeedKmh: 0), 60_000)
        XCTAssertEqual(RideAutoStopPolicy.recoveryBoundMs(linkDown: true, lastSpeedKmh: nil), 300_000)
    }

    /// A nonsense clock never traps: it counts as stale.
    func testANonsenseTimeCountsAsStale() throws {
        let base: Int64 = 1_800_000_000_000
        model.rides.wallClock = { [unowned self] in base + self.clock.nowMs }
        try openAndConnect()
        XCTAssertEqual(model.rides.start(), .started)
        ride(seconds: 60)
        let later = makeModel()
        later.rides.wallClock = { Int64.min }
        later.rides.open()
        let end = Date().addingTimeInterval(30)
        while !(later.rides.storageReady && later.rides.history == .loaded) && Date() < end {
            later.rides.drain(); RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01))
        }
        XCTAssertNil(later.rides.active)
    }

    // MARK: #719 review gates (F01, F12, F14)

    /// F12: the phone's Bluetooth switched off at walking pace keeps the live rule's five minutes on a recovery (the
    /// kind of loss is kept beside the journal), so a relaunch two minutes later resumes the ride.
    func testABluetoothOffLossAtWalkingPaceKeepsFiveMinutesOnRecovery() throws {
        let base: Int64 = 1_800_000_000_000
        model.rides.wallClock = { [unowned self] in base + self.clock.nowMs }
        try openAndConnect()
        XCTAssertEqual(model.rides.start(), .started)
        ride(seconds: 60, speedTenths: 40)
        transport.dropWithBluetoothOff()
        for _ in 0..<2 { clock.advance(1_000); model.rides.tick() }
        settle()
        let id = try XCTUnwrap(model.rides.active?.id)
        let later = relaunched(after: 2 * 60_000, base: base)
        XCTAssertEqual(later.rides.active?.id, id, "the live rule's five minutes for Bluetooth off, not one")
        XCTAssertEqual(RideAutoStopPolicy.recoveryBoundMs(linkDown: true, lastSpeedKmh: 4, gapKind: "PHONE_BLUETOOTH_OFF"), 300_000)
        XCTAssertEqual(RideAutoStopPolicy.recoveryBoundMs(linkDown: true, lastSpeedKmh: 4, gapKind: "RECOVERABLE"), 60_000)
        XCTAssertEqual(RideAutoStopPolicy.recoveryBoundMs(linkDown: true, lastSpeedKmh: 4, gapKind: nil), 60_000, "an older journal: as before")
    }

    /// F14: Volt swiped away with the link up writes a "Service ended" gap, which a recovery bounds as a link that was up
    /// (no motion's ten minutes), not as a loss. The iPhone's own rule (Android's service restarts at once and has none):
    /// two minutes later the ride resumes; eleven minutes later it ends as of its last row.
    func testASwipedAwayRideKeepsTheLinkUpBoundOnRecovery() throws {
        let base: Int64 = 1_800_000_000_000
        model.rides.wallClock = { [unowned self] in base + self.clock.nowMs }
        try openAndConnect()
        XCTAssertEqual(model.rides.start(), .started)
        ride(seconds: 60, speedTenths: 0)
        model.rides.serviceEnded()
        let id = try XCTUnwrap(model.rides.active?.id)
        let text = try String(contentsOf: root.appendingPathComponent("rides/\(id).csv"), encoding: .utf8)
        XCTAssertTrue(text.contains(",GAP,"), "the Service ended gap is written")
        XCTAssertEqual(relaunched(after: 2 * 60_000, base: base).rides.active?.id, id, "ten minutes, not one")
        XCTAssertEqual(RideAutoStopPolicy.recoveryBoundMs(linkDown: true, lastSpeedKmh: 0, gapKind: RideLibrary.RecoveredTail.serviceEnded), 600_000)
    }

    /// F01: Retry save after a stale recovery's failed save ends the ride where the recovery would have (its last row,
    /// the automatic reason), never at the time of the retry.
    func testRetrySaveAfterAFailedStaleRecoveryEndsAtTheLastRow() throws {
        let base: Int64 = 1_800_000_000_000
        model.rides.wallClock = { [unowned self] in base + self.clock.nowMs }
        try openAndConnect()
        XCTAssertEqual(model.rides.start(), .started)
        ride(seconds: 120)
        let id = try XCTUnwrap(model.rides.active?.id)
        let lastRow = base + clock.nowMs
        let journal = root.appendingPathComponent("rides/\(id).csv")
        // Relaunched three hours later with the journal unwritable once the recovery's RECOVER row is in.
        let later = RideController(root: root, settings: settings, clock: clock, makeLibrary: { root in
            let library = try RideLibrary(directory: root.appendingPathComponent("rides", isDirectory: true))
            try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: journal.path)
            return library
        })
        later.timerTicks = false
        later.wallClock = { [unowned self] in base + self.clock.nowMs + 3 * 3_600_000 }
        later.open()
        let end = Date().addingTimeInterval(30)
        while !later.storageReady && Date() < end { later.drain(); RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01)) }
        XCTAssertEqual(later.pause, .saveFailed, "Retry save")
        XCTAssertTrue(later.recording)
        XCTAssertTrue(later.staleRetry)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: journal.path)
        clock.advance(60_000)
        XCTAssertEqual(later.stop(), .stopped)
        let s = try XCTUnwrap(try RideLibrary(directory: root.appendingPathComponent("rides", isDirectory: true)).get(id))
        XCTAssertLessThanOrEqual(s.endWallMs, lastRow, "as of its last row, not three hours on")
        XCTAssertGreaterThanOrEqual(s.endWallMs, lastRow - 2_000)
        XCTAssertEqual(s.stopReason?.hasPrefix("AUTO_QUIET_DISCONNECT"), true, "Saved automatically")
        XCTAssertFalse(later.staleRetry)
    }

    /// #1082 r1: while a failed Stop waits on Retry save the automatic ends rest (ScooterService.observeRideAutoStop resets
    /// its policy while recordingError is set), so ten still minutes and a suspension past them end nothing; Retry save is
    /// the rider's stop at the tap, after nothing more was written.
    func testAFailedStopRestsTheAutomaticEndsUntilRetrySave() throws {
        let base: Int64 = 1_800_000_000_000
        model.rides.wallClock = { [unowned self] in base + self.clock.nowMs }
        try openAndConnect()
        XCTAssertEqual(model.rides.start(), .started)
        ride(seconds: 120)
        let id = try XCTUnwrap(model.rides.active?.id)
        let journal = root.appendingPathComponent("rides/\(id).csv")
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: journal.path) }
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: journal.path)
        XCTAssertEqual(model.rides.stop(), .notStopped, "fixture: the stop can't be written")
        XCTAssertEqual(model.rides.pause, .saveFailed)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: journal.path)
        let held = try String(contentsOf: journal, encoding: .utf8)
        // Standing still, linked, past the no-motion rule's ten minutes; then suspended past any deadline it could have had.
        ride(seconds: 11 * 60, speedTenths: 0)
        XCTAssertTrue(model.rides.recording, "no automatic end while Retry save waits")
        clock.advance(15 * 60_000)
        model.rides.linkChanged()
        settle()
        XCTAssertTrue(model.rides.recording, "nor an overdue one on the next wake")
        XCTAssertEqual(try String(contentsOf: journal, encoding: .utf8), held, "nothing written meanwhile")
        let tap = base + clock.nowMs
        XCTAssertEqual(model.rides.stop(), .stopped, "Retry save")
        settle()
        let s = try XCTUnwrap(try savedRides().first { $0.id == id })
        XCTAssertEqual(s.stopReason ?? "", "", "the rider's own stop, not an automatic end")
        XCTAssertEqual(s.endWallMs, tap, "at the Retry save's tap, as Android's stopRide")
    }
}

/// ActivityKit as the tests see it: what is up, and every start, update and end.
final class FakeLiveActivityCenter: LiveActivityCenter {
    var enabled = true
    private(set) var up: [String: (state: VoltLiveAttributes.ContentState, stale: Date)] = [:]
    private(set) var starts = 0, updates = 0, ends = 0
    private(set) var staleDates: [(sent: Date, stale: Date)] = []
    var sentAt: () -> Date = { Date() }
    func start(key: String, state: VoltLiveAttributes.ContentState, staleDate: Date) -> Bool {
        guard enabled else { return false }
        if up[key] != nil { update(key: key, state: state, staleDate: staleDate); return true }
        starts += 1; up[key] = (state, staleDate); staleDates.append((sentAt(), staleDate)); return true
    }
    func update(key: String, state: VoltLiveAttributes.ContentState, staleDate: Date) {
        guard up[key] != nil else { return }
        updates += 1; up[key] = (state, staleDate); staleDates.append((sentAt(), staleDate))
    }
    func end(key: String) { if up.removeValue(forKey: key) != nil { ends += 1 } }
    func running() -> [String] { Array(up.keys) }
    func shown(key: String) -> VoltLiveAttributes.ContentState? { up[key]?.state }
    var onEnded: ((String) -> Void)?
    /// An earlier run's activity, left up when that process ended.
    func leave(_ key: String, _ state: VoltLiveAttributes.ContentState) { up[key] = (state, Date()) }
    /// iOS ends one (eight hours) or the rider dismisses it.
    func endOutside(_ key: String) { if up.removeValue(forKey: key) != nil { onEnded?(key) } }
}

/// The ongoing notice as a Live Activity, on the stand-in center and the injected clocks (LiveActivities).
extension RideRecordingTests {
    private func liveModel(_ center: FakeLiveActivityCenter, base: Int64) -> AppModel {
        AppModel.makeLiveActivityCenter = { center }
        let m = makeModelForLive()
        m.rides.wallClock = { [unowned self] in base + self.clock.nowMs }
        m.notices.live?.now = { [unowned self] in base + self.clock.nowMs }
        m.notices.live?.visible = { true }
        center.sentAt = { [unowned self] in Date(timeIntervalSince1970: Double(base + self.clock.nowMs) / 1000) }
        return m
    }

    @MainActor
    func testARideStartedByHandHasOneActivityPacedThenEndedByTheActivitysStop() throws {
        defer { AppModel.makeLiveActivityCenter = { SystemLiveActivityCenter() } }
        let base: Int64 = 1_800_000_000_000
        let center = FakeLiveActivityCenter()
        model = liveModel(center, base: base)
        try openAndConnect()
        let live = try XCTUnwrap(model.notices.live)
        XCTAssertEqual(model.rides.start(), .started)
        live.riderStartedRecording()
        live.riderStartedRecording()
        let key = "volt:" + scooter.id.uuidString
        XCTAssertEqual(center.starts, 1, "one activity for one hold")
        XCTAssertEqual(center.up[key]?.state.kind, OngoingNotice.Kind.rideActive.rawValue)
        XCTAssertEqual(center.up[key]?.state.actionLabel, TextCatalog.string("service_action_stop_recording"))
        // Ten minutes with a reading every second: paced.
        for _ in 0..<600 {
            transport.ride(speedTenths: 180, odometerTenths: 12_000 + Int(clock.nowMs / 20_000))
            clock.advance(1_000)
            model.rides.tick()
            model.rides.drain()
            runMainQueue(until: Date().addingTimeInterval(30))
            live.refresh()
        }
        settle()
        XCTAssertLessThanOrEqual(center.updates, 600 / Int(LiveActivities.gapMs / 1_000) + 5, "at most one update per gap, plus changes")
        XCTAssertGreaterThanOrEqual(center.updates, 50, "kept fresh: the stale date moves on")
        XCTAssertTrue(center.staleDates.allSatisfy { $0.stale > $0.sent }, "every stale date is in the future when sent")
        let shown = try XCTUnwrap(center.up[key]?.state)
        let f = try XCTUnwrap(live.facts())
        XCTAssertEqual(shown.title, OngoingNotice.content(f).title)
        XCTAssertEqual(shown.clockStart, Date(timeIntervalSince1970: Double(try XCTUnwrap(model.rides.active).startWallMs) / 1000))
        // Stale with the link up (Volt asleep): the distance as last seen, never "Disconnected"; the ride keeps the rest.
        XCTAssertTrue(shown.staleText.hasPrefix(try XCTUnwrap(shown.text)), shown.staleText)
        XCTAssertNotEqual(shown.staleText, TextCatalog.string("ble_status_disconnected"))
        XCTAssertTrue(shown.staleKeeps)
        XCTAssertFalse(shown.bare(true), "a ride's stale form keeps its clock and Stop recording")
        // The link drops while Volt keeps running: the drop goes out at once, and nothing else renews the activity.
        // The ride is still being recorded, so its title, clock and Stop recording stay (Android's notice 71); only
        // the distance shows as last seen, at the link's last time.
        let heardAt = base + clock.nowMs
        let updatesBeforeDrop = center.updates
        transport.dropWithBluetoothOff()
        for _ in 0..<60 { clock.advance(1_000); model.rides.tick(); model.rides.drain(); runMainQueue(until: Date().addingTimeInterval(30)); live.refresh() }
        settle()
        XCTAssertTrue(model.rides.recording, "the ride goes on")
        XCTAssertGreaterThanOrEqual(center.updates - updatesBeforeDrop, 1, "the drop itself, at once")
        XCTAssertLessThanOrEqual(center.updates - updatesBeforeDrop, 2, "and its automatic end's countdown, and nothing after")
        let dropped = try XCTUnwrap(center.up[key]?.state)
        XCTAssertTrue(dropped.linkDown)
        XCTAssertEqual(dropped.staleTitle, TextCatalog.string("service_notice_ride_active"))
        XCTAssertEqual(dropped.actionLabel, TextCatalog.string("service_action_stop_recording"))
        XCTAssertEqual(dropped.clockStart, shown.clockStart)
        XCTAssertFalse(dropped.bare(false), "until its planned end the ride keeps its clock and Stop")
        let distance = try XCTUnwrap(dropped.text)
        XCTAssertTrue(stride(from: -3_000, through: 3_000, by: 1_000).contains { dropped.staleText == TextCatalog.string("main_status_last_seen", distance, L.clock(heardAt + $0)) },
                      dropped.staleText)
        // r2 F02: the automatic end counting down (the scooter left behind) is carried: the clock stops there and the
        // stale date is that end, so once it comes the card shows the ride ended, no Stop, whether or not Volt runs.
        let deadline = try XCTUnwrap(model.notices.rides?.deadlineWall, "a countdown runs")
        let end = try XCTUnwrap(dropped.plannedEnd)
        XCTAssertEqual(end.timeIntervalSince1970, Double(deadline) / 1000, accuracy: 1)
        XCTAssertEqual(dropped.endedTitle, L.rideEndedAutoTitle)
        XCTAssertEqual(dropped.clockRange?.upperBound, end, "the drawn clock stops at the planned end")
        let staleAt = try XCTUnwrap(center.up[key]?.stale)
        XCTAssertEqual(staleAt, end, "stale (shown ended) at the planned end")
        XCTAssertGreaterThan(staleAt, Date(timeIntervalSince1970: Double(base + clock.nowMs) / 1000), "not before it")
        XCTAssertFalse(dropped.ended(false, now: end))
        XCTAssertTrue(dropped.ended(true, now: end))
        XCTAssertTrue(dropped.bare(true, now: end), "ended: no Stop")
        XCTAssertEqual(dropped.lostTitle(true, now: end), L.rideEndedAutoTitle)
        // #731 r3 F01: stale before the end (a refusal re-stamps the stale date): the ride, not "ended".
        let before = end.addingTimeInterval(-60)
        XCTAssertFalse(dropped.ended(true, now: before))
        XCTAssertFalse(dropped.bare(true, now: before), "still the ride, with Stop")
        XCTAssertEqual(dropped.lostTitle(true, now: before), TextCatalog.string("service_notice_ride_active"))
        transport.bluetoothOff = false
        model.connection?.retryWaiting()
        clock.advance(3_000); settle()
        // Stop from the activity: the Ride page's own stop; the activity ends at once; a second tap refuses.
        let changesBefore = transport.scooter?.changes.count ?? 0
        let refused = live.perform(action: OngoingNotice.Action.stopRecording.rawValue, key: key)
        XCTAssertNil(refused)
        settle()
        XCTAssertFalse(model.rides.recording)
        XCTAssertEqual(try savedRides().count, 1, "saved as the app's End saves it")
        XCTAssertNil(center.up[key], "ended with its hold")
        XCTAssertNotNil(live.perform(action: OngoingNotice.Action.stopRecording.rawValue, key: key), "a ride already stopped: refused")
        XCTAssertEqual(transport.scooter?.changes.count ?? 0, changesBefore, "the scooter received no command from any of this")
        XCTAssertEqual(transport.scooter?.changes.count, 0)
    }

    @MainActor
    func testAKeptConnectionAndASimulationAndActivitiesTurnedOff() throws {
        defer { AppModel.makeLiveActivityCenter = { SystemLiveActivityCenter() } }
        let base: Int64 = 1_800_000_000_000
        let center = FakeLiveActivityCenter()
        model = liveModel(center, base: base)
        try openAndConnect()
        let live = try XCTUnwrap(model.notices.live)
        let key = "volt:" + scooter.id.uuidString
        // No hold (background connection off): leaving starts nothing.
        live.leaving()
        XCTAssertEqual(center.starts, 0)
        // Background connection on: leaving starts "Scooter connected" with Disconnect.
        model.backgroundConnection = true
        live.leaving()
        XCTAssertEqual(center.up[key]?.state.title, TextCatalog.string("service_notice_connected"))
        XCTAssertEqual(center.up[key]?.state.actionLabel, TextCatalog.string("service_action_disconnect"))
        // The link goes: the hold ends, and so does the activity, at once.
        XCTAssertNil(live.perform(action: OngoingNotice.Action.disconnect.rawValue, key: key))
        settle()
        XCTAssertNil(center.up[key])
        XCTAssertEqual(transport.scooter?.changes.count ?? 0, 0)
        // Live Activities turned off in Settings: nothing starts and nothing else changes.
        center.enabled = false
        model.connect(scooter.id); clock.advance(3_000); settle()
        live.leaving()
        XCTAssertTrue(center.up.isEmpty)
        // A simulation never gets one.
        center.enabled = true
        model.startSimulation(); clock.advance(3_000); settle()
        live.leaving()
        XCTAssertTrue(center.up.isEmpty)
    }

    func testARelaunchKeepsARecoveredRidesActivityAndEndsOneWithNothingGoing() throws {
        defer { AppModel.makeLiveActivityCenter = { SystemLiveActivityCenter() } }
        let base: Int64 = 1_800_000_000_000
        let center = FakeLiveActivityCenter()
        model = liveModel(center, base: base)
        try openAndConnect()
        XCTAssertEqual(model.rides.start(), .started)
        model.notices.live?.riderStartedRecording()
        ride(seconds: 20)
        let key = "volt:" + scooter.id.uuidString
        XCTAssertNotNil(center.up[key])
        // iOS ends Volt mid-ride; the next launch recovers the ride: the same activity, one, updated.
        let relaunched = liveModel(center, base: base)
        relaunched.rides.open()
        let end = Date().addingTimeInterval(30)
        while !relaunched.rides.storageReady && Date() < end { relaunched.rides.drain(); RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01)) }
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertTrue(relaunched.rides.recording)
        XCTAssertEqual(center.starts, 1)
        XCTAssertNotNil(center.up[key], "re-attached to the recovered ride")
        XCTAssertEqual(relaunched.notices.live?.current?.key, key)
        // A launch with nothing going: an earlier activity ends.
        center.leave("volt:" + UUID().uuidString, center.up[key]!.state)
        _ = relaunched.rides.stop()
        settle()
        relaunched.notices.live?.launched()
        XCTAssertTrue(center.up.isEmpty, "nothing left behind")
    }

    @MainActor
    func testACancelOrScheduleNowWithNoLinkRefusesAndWritesNothing() throws {
        defer { AppModel.makeLiveActivityCenter = { SystemLiveActivityCenter() } }
        let center = FakeLiveActivityCenter()
        model = liveModel(center, base: 1_800_000_000_000)
        model.select(scooter.id)
        let key = "volt:" + scooter.id.uuidString
        // A cold launch for the intent: no connection, no hold.
        let live = try XCTUnwrap(model.notices.live)
        for action in [OngoingNotice.Action.scheduleChargeNow, .cancelScheduleTest, .stopRecording, .disconnect] {
            XCTAssertNotNil(live.perform(action: action.rawValue, key: key), action.rawValue)
        }
        XCTAssertNil(model.connection, "nothing connected, nothing queued")
        XCTAssertTrue(center.up.isEmpty)
    }

    /// r2 F06: Stop recording on the card after iOS ended Volt: the background launch opens the ride library (recovering
    /// the ride), stops it as the Ride page's End does, with no link, and the activity ends.
    @MainActor
    func testStopRecordingAfterIOSEndedVoltStopsTheRecoveredRide() throws {
        defer { AppModel.makeLiveActivityCenter = { SystemLiveActivityCenter() } }
        let base: Int64 = 1_800_000_000_000
        let center = FakeLiveActivityCenter()
        model = liveModel(center, base: base)
        try openAndConnect()
        XCTAssertEqual(model.rides.start(), .started)
        model.notices.live?.riderStartedRecording()
        ride(seconds: 30)
        let key = "volt:" + scooter.id.uuidString
        XCTAssertNotNil(center.up[key])
        // iOS ends Volt; the rider taps Stop recording: a background launch, no library, no link.
        clock.advance(60_000)
        let cold = liveModel(center, base: base)
        cold.select(scooter.id)
        XCTAssertFalse(cold.rides.storageReady)
        let live = try XCTUnwrap(cold.notices.live)
        // The intent's async entry, as iOS runs it on the main actor.
        var answer: String??
        Task { @MainActor in answer = .some(await live.run(action: OngoingNotice.Action.stopRecording.rawValue, key: key)) }
        let end = Date().addingTimeInterval(30)
        while answer == nil && Date() < end { cold.rides.drain(); RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01)) }
        XCTAssertEqual(answer, .some(nil), "not refused")
        XCTAssertFalse(cold.rides.recording, "stopped")
        cold.rides.drain()
        let saved = try savedRides()
        XCTAssertEqual(saved.count, 1, "saved as the app's End saves it")
        XCTAssertEqual(saved.first?.stopReason ?? "", "", "the rider's own stop")
        XCTAssertNil(center.up[key], "the activity ends with its hold")
        XCTAssertNil(cold.connection, "no link was needed")
        XCTAssertEqual(transport.scooter?.changes.count ?? 0, 0)
    }

    /// F06: a tap on an earlier run's activity after a cold launch refuses, and the activity shows it (no button).
    @MainActor
    func testARefusedTapAfterAColdLaunchShowsTheRefusalOnTheActivity() throws {
        defer { AppModel.makeLiveActivityCenter = { SystemLiveActivityCenter() } }
        let base: Int64 = 1_800_000_000_000
        let center = FakeLiveActivityCenter()
        model = liveModel(center, base: base)
        model.select(scooter.id)
        let key = "volt:" + scooter.id.uuidString
        let live = try XCTUnwrap(model.notices.live)
        var f = OngoingNotice.Facts()
        f.recording = true; f.rideDistanceKm = 3; f.rideStartWallMs = base - 60_000; f.linked = true; f.scooterName = "UT5 MAX"
        center.leave(key, live.state(f))
        XCTAssertNil(live.current, "a cold launch: nothing of this process's own")
        let words = try XCTUnwrap(live.perform(action: OngoingNotice.Action.stopRecording.rawValue, key: key))
        let shown = try XCTUnwrap(center.up[key]?.state)
        XCTAssertEqual(shown.text, words)
        XCTAssertEqual(shown.staleText, words)
        XCTAssertNil(shown.actionLabel, "no button this process can't act for")
        XCTAssertTrue(shown.linkDown, "r2 F07: drawn lost at once")
        XCTAssertNil(shown.reading, "r2 F07: no old distance drawn as live in the island")
        XCTAssertTrue(shown.bare(true))
        XCTAssertEqual(center.updates, 1)
        XCTAssertNil(model.connection, "nothing connected, nothing queued")
    }

    /// F03: an activity iOS ended or the rider dismissed is forgotten, so the next hold gets a new one.
    @MainActor
    func testAnActivityEndedByIOSLetsTheNextHoldStartOne() throws {
        defer { AppModel.makeLiveActivityCenter = { SystemLiveActivityCenter() } }
        let center = FakeLiveActivityCenter()
        model = liveModel(center, base: 1_800_000_000_000)
        try openAndConnect()
        let live = try XCTUnwrap(model.notices.live)
        let key = "volt:" + scooter.id.uuidString
        model.backgroundConnection = true
        live.leaving()
        XCTAssertEqual(center.starts, 1)
        center.endOutside(key)
        XCTAssertNil(live.current)
        live.refresh()
        XCTAssertEqual(center.updates, 0, "nothing sent to an ended activity")
        XCTAssertEqual(model.rides.start(), .started)
        live.riderStartedRecording()
        XCTAssertEqual(center.starts, 2, "the next hold has its own")
        XCTAssertEqual(center.up[key]?.state.kind, OngoingNotice.Kind.rideActive.rawValue)
        // One Volt ended itself is never reported back.
        var reported = false
        let wired = center.onEnded
        center.onEnded = { reported = true; wired?($0) }
        model.backgroundConnection = false
        _ = model.rides.stop(); settle()
        XCTAssertNil(center.up[key])
        XCTAssertFalse(reported)
        XCTAssertEqual(transport.scooter?.changes.count ?? 0, 0)
    }

    /// #731 r2 F01, F03 and the narrow-label ladder: VoiceOver's time runs with the drawn clock (the spoken words are
    /// split around a timer text); a relaunch that recovers a ride with the link down says "last seen" at the ride's
    /// last row, not the relaunch; the stale words carry their short rung.
    func testTheSpokenTimeRunsAndLastSeenIsTheRidesLastRow() throws {
        let live = LiveActivities(center: FakeLiveActivityCenter(), model: makeModelForLive())
        let lastRow: Int64 = 1_800_000_000_000
        var t: Int64 = lastRow + 20 * 60_000
        live.now = { t }
        live.lastRideRowWall = { lastRow }
        var r = OngoingNotice.Facts()
        r.recording = true; r.linked = false; r.rideDistanceKm = 4.8; r.rideStartWallMs = lastRow - 720_000; r.scooterName = "UT5 MAX"
        // Relaunched twenty minutes after the last row, the scooter still away.
        let lost = live.state(r)
        let distance = try XCTUnwrap(lost.text)
        XCTAssertEqual(lost.staleText, TextCatalog.string("main_status_last_seen", distance, L.clock(lastRow)))
        XCTAssertEqual(lost.staleTextShort, TextCatalog.string("main_status_last_seen_short", distance, L.clock(lastRow)))
        XCTAssertNotEqual(L.clock(lastRow), L.clock(t))
        // The spoken words around the running time give the same reading as the words computed now.
        let before = try XCTUnwrap(lost.spokenBefore), after = try XCTUnwrap(lost.spokenAfter)
        let staleAfter = try XCTUnwrap(lost.staleSpokenAfter)
        let elapsed = RideFormat.duration(t - r.rideStartWallMs)
        XCTAssertEqual(before + elapsed + after, lost.accessibility)
        XCTAssertEqual(before + elapsed + staleAfter, lost.staleAccessibility)
        // The link back: "last seen" follows the link again.
        t += 60_000
        r.linked = true
        let back = live.state(r)
        XCTAssertEqual(back.staleText, TextCatalog.string("main_status_last_seen", try XCTUnwrap(back.text), L.clock(t)))
        // #731 r3 F04: a countdown that runs with the link up (no motion) is carried too: the clock stops at it; the
        // card is renewed as usual and turns at the end if that comes first.
        live.plannedEndWall = { t + 10_000 }
        let still = live.state(r)
        XCTAssertNotNil(still.plannedEnd)
        XCTAssertFalse(still.linkDown)
        XCTAssertEqual(still.clockRange?.upperBound, still.plannedEnd)
        XCTAssertEqual(LiveActivities.staleDate(still, t), still.plannedEnd, "the end comes before 30 s")
        live.plannedEndWall = { t + 600_000 }
        XCTAssertEqual(LiveActivities.staleDate(live.state(r), t), Date(timeIntervalSince1970: Double(t + LiveActivities.staleMs) / 1000))
        // No clock, no split.
        var kept = OngoingNotice.Facts()
        kept.linked = true; kept.scooterName = "UT5 MAX"
        XCTAssertNil(live.state(kept).spokenBefore)
    }

    /// F05, F04, F01: the stale form says what is known; the reading is the catalog's percent; VoiceOver hears the time.
    func testTheStaleFormSaysWhatIsKnownAndTheSpokenTextHasTheRidesTime() throws {
        let center = FakeLiveActivityCenter()
        let live = LiveActivities(center: center, model: makeModelForLive())
        var t: Int64 = 1_800_000_000_000
        live.now = { t }
        var f = OngoingNotice.Facts()
        f.linked = true; f.scooterName = "UT5 MAX"; f.battery = 82
        // A kept connection, link up: stale says last seen, never "Disconnected" under "Scooter connected".
        let kept = live.state(f)
        XCTAssertEqual(kept.reading, TextCatalog.string("fmt_percent", "82"))
        XCTAssertFalse(kept.linkDown)
        XCTAssertEqual(kept.staleText, TextCatalog.string("main_status_last_seen", try XCTUnwrap(kept.text), L.clock(t)))
        XCTAssertNotEqual(kept.staleText, TextCatalog.string("ble_status_disconnected"))
        XCTAssertTrue(kept.bare(true), "not a ride: the stale form has no button")
        // Measuring with the link really down: "Disconnected", drawn at once.
        var m = OngoingNotice.Facts()
        m.measureActive = true; m.measureMinutesLeft = 7; m.scooterName = "UT5 MAX"
        let measuring = live.state(m)
        XCTAssertTrue(measuring.linkDown)
        XCTAssertEqual(measuring.staleText, TextCatalog.string("ble_status_disconnected"))
        XCTAssertTrue(measuring.bare(false))
        // A ride: twelve minutes in, then the link drops for a minute: the time is spoken; the distance as last seen.
        var r = OngoingNotice.Facts()
        r.recording = true; r.linked = true; r.rideDistanceKm = 4.8; r.rideStartWallMs = t - 720_000; r.scooterName = "UT5 MAX"
        let heard = t
        let riding = live.state(r)
        let elapsed = L.rideElapsedSpoken(RideFormat.duration(720_000))
        XCTAssertEqual(riding.accessibility, [riding.title, elapsed, try XCTUnwrap(riding.text)].joined(separator: ", "))
        t += 60_000
        r.linked = false
        let lost = live.state(r)
        XCTAssertTrue(lost.linkDown)
        XCTAssertTrue(lost.staleKeeps)
        XCTAssertFalse(lost.bare(false))
        XCTAssertEqual(lost.staleText, TextCatalog.string("main_status_last_seen", try XCTUnwrap(lost.text), L.clock(heard)))
        XCTAssertTrue(lost.staleAccessibility.contains(L.rideElapsedSpoken(RideFormat.duration(780_000))), lost.staleAccessibility)
        XCTAssertTrue(lost.staleAccessibility.contains(lost.staleText))
    }
}

/// #739 r1's P3s (the Live Activity's leftovers): the card's planned end, 'last seen' after a relaunch, and recovery.
extension RideRecordingTests {
    /// F09: a recovery held by a failed save isn't ended by the overdue automatic end on a later link change; Retry
    /// save ends it at the announced deadline.
    func testAHeldRecoveryEndsOnlyThroughRetrySave() throws {
        let base: Int64 = 1_800_000_000_000
        defer { AppModel.makeNoticeCenter = { SystemNoticeCenter() } }
        let (deadline, center, id) = try countdownOutOfSight(base: base)
        center.fire(upTo: deadline, zone: .current)
        clock.advance(deadline - (base + clock.nowMs) + 1_000)
        let journal = root.appendingPathComponent("rides", isDirectory: true).appendingPathComponent(id + ".csv")
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: journal.path) }
        let notices = Notices(center: center, defaults: settings)
        let rideNotices = RideNotices(notices: notices, scope: { [unowned self] in self.scooter.id.uuidString }, visible: { false },
                                      zone: { .current }, defaults: settings)
        let rides = RideController(root: root, settings: settings, clock: clock, makeLibrary: { root in
            let lib = try RideLibrary(directory: root.appendingPathComponent("rides", isDirectory: true),
                                      heldDirectory: root.appendingPathComponent("rides-held", isDirectory: true))
            try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: journal.path)
            return lib
        })
        rides.timerTicks = false
        rides.wallClock = { [unowned self] in base + self.clock.nowMs }
        rides.announcedEnd = { rideNotices.announcedEnd($0) }
        // The recorded scooter, its link down: the automatic end's policy can arm for the held ride.
        let profile = scooter.id.uuidString
        rides.facts = { var f = RideController.Facts(); f.profile = profile; f.serial = "N2538000US0000001"; return f }
        var held: Bool?
        rides.onRecovered = { _, h in held = h }
        rides.open()
        spin({ held != nil })
        XCTAssertEqual(held, true)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: journal.path)
        // Space freed; the link changes twice, six minutes apart (the restart countdown would have run out).
        rides.linkChanged(); rides.drain(); runMainQueue(until: Date().addingTimeInterval(30))
        clock.advance(6 * 60_000)
        rides.linkChanged(); rides.drain(); runMainQueue(until: Date().addingTimeInterval(30))
        XCTAssertTrue(rides.recording, "still held for Retry save")
        XCTAssertTrue(rides.staleRetry)
        XCTAssertEqual(rides.stop(), .stopped)
        rides.drain()
        let saved = try XCTUnwrap(try savedRides().first { $0.id == id })
        XCTAssertGreaterThan(saved.endWallMs, deadline - 2_000, "at the announced deadline")
        XCTAssertLessThan(saved.endWallMs, deadline + 60_000, "not at the overdue restart countdown")
    }

    /// F03: after the link drops, heartbeat rows move the journal's end but not the last reading: 'last seen' after a
    /// relaunch is the last reading.
    func testLastSeenAfterARelaunchIsTheLastReadingNotAHeartbeat() throws {
        let base: Int64 = 1_800_000_000_000
        model.rides.wallClock = { [unowned self] in base + self.clock.nowMs }
        model.settings.set(false, forKey: RideRecorder.autoStopKey)
        try openAndConnect()
        XCTAssertEqual(model.rides.start(), .started)
        ride(seconds: 30)
        let heard = try XCTUnwrap(model.rides.active).lastReadingWallMs
        transport.dropWithBluetoothOff()
        for _ in 0..<240 { clock.advance(1_000); model.rides.tick() }
        settle()
        let active = try XCTUnwrap(model.rides.active)
        XCTAssertGreaterThan(active.endWallMs, heard + 200_000, "heartbeats moved the journal's end")
        XCTAssertLessThanOrEqual(active.lastReadingWallMs, heard + 2_000, "the last reading stays")
        let live = LiveActivities(center: FakeLiveActivityCenter(), model: model)
        XCTAssertEqual(live.lastRideRowWall(), active.lastReadingWallMs)
    }

    /// F06: a deadline already past (held by a reconnect's carry) isn't drawn as an end; one ahead is, its stale date
    /// the sooner of 30 s and the end.
    func testAPastLinkedDeadlineIsNoEnd() throws {
        let live = LiveActivities(center: FakeLiveActivityCenter(), model: makeModelForLive())
        let t: Int64 = 1_800_000_000_000
        live.now = { t }
        var r = OngoingNotice.Facts()
        r.recording = true; r.linked = true; r.rideDistanceKm = 4.8; r.rideStartWallMs = t - 720_000; r.scooterName = "UT5 MAX"
        live.plannedEndWall = { t + 10_000 }
        let soon = live.state(r)
        XCTAssertEqual(LiveActivities.staleDate(soon, t), soon.plannedEnd)
        XCTAssertTrue(soon.ended(true, now: try XCTUnwrap(soon.plannedEnd)))
        live.plannedEndWall = { t - 1_000 }
        let held = live.state(r)
        XCTAssertNil(held.plannedEnd, "a past deadline not acted on is no end")
        XCTAssertEqual(LiveActivities.staleDate(held, t), Date(timeIntervalSince1970: Double(t + LiveActivities.staleMs) / 1000))
        XCTAssertFalse(held.ended(true, now: Date(timeIntervalSince1970: Double(t) / 1000 + 3_600)))
    }

    /// F01 (+F05): a card that went stale before its ride's linked deadline still shows Stop past the end (iOS draws it
    /// again only at a stale date); a Stop tapped then ends the ride as the overdue countdown would have, at its deadline
    /// with its own reason, not as the rider's stop at the tap.
    func testAStopPastAnOverdueCountdownSavesTheAutomaticEnd() throws {
        let base: Int64 = 1_800_000_000_000
        defer { AppModel.makeNoticeCenter = { SystemNoticeCenter() } }
        let center = FakeNoticeCenter()
        center.permissionNow = .allowed
        AppModel.makeNoticeCenter = { center }
        model = makeModel()
        model.rides.wallClock = { [unowned self] in base + self.clock.nowMs }
        model.notices.visibleSource = { false }
        try openAndConnect()
        XCTAssertEqual(model.rides.start(), .started)
        let id = try XCTUnwrap(model.rides.active?.id)
        ride(seconds: 60)
        ride(seconds: 9 * 60 + 30, speedTenths: 0)
        XCTAssertTrue(model.rides.recording)
        let deadline = try XCTUnwrap(model.notices.rides?.deadlineWall, "the no-motion countdown runs")
        // Still linked and standing still until ten seconds before the deadline (the scooter's frames recent), then
        // Volt suspended past it: no tick runs; the Stop's tap is the first thing it does.
        ride(seconds: Int((deadline - (base + clock.nowMs)) / 1_000) - 10, speedTenths: 0)
        XCTAssertTrue(model.rides.recording)
        clock.advance(deadline - (base + clock.nowMs) + 60_000)
        XCTAssertEqual(model.rides.stop(), .stopped)
        model.rides.drain()
        let s = try XCTUnwrap(try savedRides().first { $0.id == id })
        XCTAssertEqual(s.stopReason, RideStore.stopAutoNoMotion, "the countdown's end, not the rider's")
        XCTAssertLessThanOrEqual(s.endWallMs, deadline + 1_000, "at the deadline, not the tap")
    }

    /// F04: with the link up, a planned end that moves later reaches the card at once, not at the next 10 s update.
    @MainActor
    func testALaterPlannedEndGoesOutAtOnceWithTheLinkUp() throws {
        defer { AppModel.makeLiveActivityCenter = { SystemLiveActivityCenter() } }
        let base: Int64 = 1_800_000_000_000
        let center = FakeLiveActivityCenter()
        AppModel.makeLiveActivityCenter = { center }
        model = makeModelForLive()
        model.rides.wallClock = { [unowned self] in base + self.clock.nowMs }
        let live = try XCTUnwrap(model.notices.live)
        live.now = { [unowned self] in base + self.clock.nowMs }
        live.visible = { true }
        try openAndConnect()
        XCTAssertEqual(model.rides.start(), .started)
        live.riderStartedRecording()
        let key = "volt:" + scooter.id.uuidString
        var deadline: Int64? = base + clock.nowMs + 20_000
        live.plannedEndWall = { deadline }
        live.refresh()
        XCTAssertNotNil(center.up[key]?.state.plannedEnd)
        let sent = center.updates
        clock.advance(1_000)
        deadline = base + clock.nowMs + 600_000
        live.refresh()
        XCTAssertEqual(center.updates, sent + 1, "sent at once")
        XCTAssertEqual(center.up[key]?.state.plannedEnd, Date(timeIntervalSince1970: Double(deadline!) / 1000))
        XCTAssertEqual(center.up[key]?.stale, Date(timeIntervalSince1970: Double(base + clock.nowMs + LiveActivities.staleMs) / 1000))
    }
}

// MARK: #1082 r2 P3: an overdue end's failed save shows Retry save only when the ride's last stop failed too

extension RideRecordingTests {
    /// A no-motion countdown that ran out while Volt was suspended: the clock is a minute past its deadline and no step
    /// has run since. Every message said from here on is collected in `said`.
    private func pastAnOverdueCountdown(base: Int64, said: @escaping (String) -> Void) throws -> (id: String, sub: AnyObject) {
        let center = FakeNoticeCenter()
        center.permissionNow = .allowed
        AppModel.makeNoticeCenter = { center }
        model = makeModel()
        model.rides.wallClock = { [unowned self] in base + self.clock.nowMs }
        model.notices.visibleSource = { false }
        try openAndConnect()
        XCTAssertEqual(model.rides.start(), .started)
        let id = try XCTUnwrap(model.rides.active?.id)
        ride(seconds: 60)
        ride(seconds: 9 * 60 + 30, speedTenths: 0)
        let deadline = try XCTUnwrap(model.notices.rides?.deadlineWall, "the no-motion countdown runs")
        ride(seconds: Int((deadline - (base + clock.nowMs)) / 1_000) - 10, speedTenths: 0)
        settle()
        XCTAssertTrue(model.rides.recording)
        clock.advance(deadline - (base + clock.nowMs) + 60_000)
        let sub = model.rides.$message.sink { if let m = $0 { said(m.text) } }
        return (id, sub)
    }

    /// The overdue end's write fails once; the next try works.
    private func failTheOverdueSaveOnce() {
        var thrown = false
        model.rides.overdueSaveFault = {
            guard !thrown else { return }
            thrown = true
            throw CocoaError(.fileWriteNoPermission)
        }
    }

    /// Stop tapped past the deadline: the overdue end's save fails, the rider's own stop then saves the ride. Only that
    /// outcome shows: no "could not be saved" and no Retry save once the main thread has run everything posted.
    func testAFailedOverdueEndInsideASavedStopShowsNoRetrySave() throws {
        defer { AppModel.makeNoticeCenter = { SystemNoticeCenter() } }
        var said: [String] = []
        let (id, sub) = try pastAnOverdueCountdown(base: 1_800_000_000_000) { said.append($0) }
        defer { withExtendedLifetime(sub) {} }
        failTheOverdueSaveOnce()
        XCTAssertEqual(model.rides.stop(), .stopped)
        settle()
        XCTAssertFalse(model.rides.recording)
        XCTAssertEqual(model.rides.pause, .none)
        XCTAssertNil(model.rides.recordingError)
        XCTAssertFalse(said.contains(L.rideSaveFailed), "said: \(said)")
        XCTAssertNotNil(try savedRides().first { $0.id == id }, "the rider's stop saved it")
    }

    /// A step's overdue end fails on the queue while the rider's Stop waits behind it, and that Stop saves: the step's
    /// posted failure lands after stopped() and is dropped (its ride is over).
    func testAStepsFailedOverdueEndThenASavedStopShowsNoRetrySave() throws {
        defer { AppModel.makeNoticeCenter = { SystemNoticeCenter() } }
        var said: [String] = []
        let (id, sub) = try pastAnOverdueCountdown(base: 1_800_000_000_000) { said.append($0) }
        defer { withExtendedLifetime(sub) {} }
        failTheOverdueSaveOnce()
        model.rides.tick()
        XCTAssertEqual(model.rides.stop(), .stopped, "the rider's stop, queued behind the failed step")
        settle()
        XCTAssertFalse(model.rides.recording)
        XCTAssertEqual(model.rides.pause, .none, "no Retry save with no ride")
        XCTAssertNil(model.rides.recordingError)
        XCTAssertFalse(said.contains(L.rideSaveFailed), "said: \(said)")
        XCTAssertNotNil(try savedRides().first { $0.id == id })
    }

    /// The same failed step with no Stop after it: Retry save shows, as before; Retry save then saves the ride.
    func testAStepsFailedOverdueEndShowsRetrySave() throws {
        defer { AppModel.makeNoticeCenter = { SystemNoticeCenter() } }
        var said: [String] = []
        let (id, sub) = try pastAnOverdueCountdown(base: 1_800_000_000_000) { said.append($0) }
        defer { withExtendedLifetime(sub) {} }
        failTheOverdueSaveOnce()
        model.rides.tick()
        settle()
        XCTAssertTrue(model.rides.recording, "the ride stays for Retry save")
        XCTAssertEqual(model.rides.pause, .saveFailed)
        XCTAssertEqual(model.rides.recordingError, L.rideSaveFailed)
        XCTAssertEqual(said.filter { $0 == L.rideSaveFailed }.count, 1, "said: \(said)")
        XCTAssertEqual(model.rides.stop(), .stopped, "Retry save")
        settle()
        XCTAssertEqual(model.rides.pause, .none)
        XCTAssertNotNil(try savedRides().first { $0.id == id })
    }

    /// Stop tapped past the deadline when neither save can be written: Retry save, said once (the overdue end's failure
    /// is no longer posted on top of the Stop's own).
    func testAFailedOverdueEndInsideAFailedStopShowsRetrySaveOnce() throws {
        defer { AppModel.makeNoticeCenter = { SystemNoticeCenter() } }
        var said: [String] = []
        let (id, sub) = try pastAnOverdueCountdown(base: 1_800_000_000_000) { said.append($0) }
        defer { withExtendedLifetime(sub) {} }
        let journal = root.appendingPathComponent("rides/\(id).csv")
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: journal.path) }
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: journal.path)
        failTheOverdueSaveOnce()
        XCTAssertEqual(model.rides.stop(), .notStopped)
        settle()
        XCTAssertTrue(model.rides.recording)
        XCTAssertEqual(model.rides.pause, .saveFailed)
        XCTAssertEqual(said.filter { $0 == L.rideSaveFailed }.count, 1, "said: \(said)")
        XCTAssertTrue(said.contains(L.rideCouldNotStop))
    }
}

// MARK: #1080 r2 F01 and F02: the Undo bar hosted, activated the way VoiceOver does

extension RideRecordingTests {
    /// A ride too short to keep, stopped: its Undo offer.
    private func shortRideOffer() throws -> RideController.UndoOffer {
        XCTAssertEqual(model.rides.start(), .started)
        ride(seconds: 5, speedTenths: 0)
        XCTAssertEqual(model.rides.stop(), .stopped)
        settle()
        return try XCTUnwrap(model.rides.undoOffer, "too short to keep: held, with Undo")
    }

    /// The app's ride overlay in a window of the test host's scene (a frame-only window never draws a change).
    @MainActor
    private func hostOverlay() throws -> (window: UIWindow, view: UIView) {
        func scene() -> UIWindowScene? { UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first }
        spin({ scene() != nil }, timeout: 10)
        let host = UIHostingController(rootView: RideOverlay().environmentObject(model))
        let window = UIWindow(windowScene: try XCTUnwrap(scene(), "the test host's scene"))
        window.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
        window.rootViewController = host
        window.makeKeyAndVisible()
        host.view.frame = window.bounds
        host.view.layoutIfNeeded()
        spin({ false }, timeout: 0.8)
        return (window, host.view)
    }

    @MainActor
    private func undoElements(in view: UIView) -> [NSObject] {
        // The bar's identifier (short_ride_undo) is the one VoiceOver's elements carry; Undo is the one with its name.
        TestAccessibility.elements(in: view).filter {
            TestAccessibility.identifier($0)?.hasPrefix("short_ride_undo") == true && $0.accessibilityLabel == L.undo
        }
    }

    /// F01: VoiceOver's double-tap (accessibilityActivate) on Undo takes the bar's accessibility action, which counts as
    /// assistive: an Undo the instant the bar appeared, inside the 500 ms guard, keeps the ride and is traced as one.
    @MainActor
    func testVoiceOversUndoInsideTheGuardKeepsTheRide() throws {
        let was = TestAccessibility.turnOn()
        defer { TestAccessibility.restore(was) }
        let assistive = UndoBar.assistive
        defer { UndoBar.assistive = assistive }
        UndoBar.assistive = { true }
        try openAndConnect()
        let offer = try shortRideOffer()
        let hosted = try hostOverlay()
        defer { hosted.window.isHidden = true; hosted.window.rootViewController = nil }
        let all = TestAccessibility.elements(in: hosted.view)
        let undo = try XCTUnwrap(undoElements(in: hosted.view).first, "the Undo button is a VoiceOver element: \(all.count) " +
            all.map { "\(type(of: $0)) id=\(TestAccessibility.identifier($0) ?? "-") label=\($0.accessibilityLabel ?? "-")" }.joined(separator: "; "))
        // No time has passed on the rides' clock since the bar appeared: inside the guard.
        XCTAssertTrue(undo.accessibilityActivate())
        settle { !self.model.rides.rides.isEmpty }
        XCTAssertNil(model.rides.undoOffer)
        XCTAssertEqual(try savedRides().map(\.id), [offer.rideId], "kept: the guard doesn't apply to VoiceOver")
        XCTAssertTrue(model.rides.holdTrace.last.map { $0.hasPrefix("undo.bar.assist ") && $0.hasSuffix(" 0 restored") } == true,
                      "\(model.rides.holdTrace)")
    }

    /// The same activation with neither VoiceOver nor Switch Control running (Full Keyboard Access, Voice Control) keeps
    /// the guard: inside it the Undo is ignored and the bar stays. Together with the test above, the activation reaches
    /// the bar's accessibility action, not the Button's own closure (which never counts as assistive).
    @MainActor
    func testAnAccessibilityActivationWithoutAScreenReaderKeepsTheGuard() throws {
        let was = TestAccessibility.turnOn()
        defer { TestAccessibility.restore(was) }
        let assistive = UndoBar.assistive
        defer { UndoBar.assistive = assistive }
        UndoBar.assistive = { false }
        try openAndConnect()
        let offer = try shortRideOffer()
        let hosted = try hostOverlay()
        defer { hosted.window.isHidden = true; hosted.window.rootViewController = nil }
        let undo = try XCTUnwrap(undoElements(in: hosted.view).first)
        _ = undo.accessibilityActivate()
        settle()
        XCTAssertEqual(model.rides.undoOffer, offer, "ignored inside the guard: the bar and its offer stay")
        XCTAssertTrue(try savedRides().isEmpty)
        XCTAssertTrue(model.rides.holdTrace.last.map { $0.hasPrefix("undo.bar.inside ") && $0.hasSuffix(" 0 ignored") } == true,
                      "\(model.rides.holdTrace)")
    }

    /// F02: a second short ride's bar is a new element (the bar is keyed to its ride), so a VoiceOver focus kept on the
    /// first ride's Undo can't bring back the second ride.
    @MainActor
    func testASecondShortRidesBarIsItsOwnElement() throws {
        let was = TestAccessibility.turnOn()
        defer { TestAccessibility.restore(was) }
        let assistive = UndoBar.assistive
        defer { UndoBar.assistive = assistive }
        UndoBar.assistive = { true }
        try openAndConnect()
        let first = try shortRideOffer()
        let hosted = try hostOverlay()
        defer { hosted.window.isHidden = true; hosted.window.rootViewController = nil }
        let kept = try XCTUnwrap(undoElements(in: hosted.view).first, "ride A's Undo")
        let second = try shortRideOffer()
        XCTAssertNotEqual(second.rideId, first.rideId)
        spin({ false }, timeout: 0.8)
        let now = undoElements(in: hosted.view)
        XCTAssertEqual(now.count, 1, "one bar")
        XCTAssertFalse(now.contains { $0 === kept }, "ride B's bar is not ride A's element")
        // The focus kept on ride A's Undo: activating it doesn't bring ride B back.
        _ = kept.accessibilityActivate()
        settle()
        XCTAssertEqual(model.rides.undoOffer?.rideId, second.rideId, "ride B still offered")
        XCTAssertTrue(try savedRides().isEmpty, "nothing kept")
    }
}
