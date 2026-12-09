// Clean Home's moments after a ride (CleanHomeScreen.refresh): the recording moment held a moment after its stop until
// Home finds the ride just saved, then Just back for it; closed by its X until the next ride; gone after an hour or with
// its switch off; the tiles' words. A simulated scooter on a ManualScheduler, the wall clock scripted. Synthetic only.

import Combine
import XCTest
import VoltKit
@testable import Volt

/// ProtocolTest's identity (tests/ProtocolTest.java); no other key material appears in these tests.
private let testKey = "860012345678"

final class JustBackTests: XCTestCase {
    private var suite: String!
    private var settings: UserDefaults!
    private var clock: ManualScheduler!
    private var transport: RideScooterTransport!
    private var model: AppModel!
    private var scooter: SavedScooter!
    private var root: URL!
    private var odometer = 12_000
    private let base: Int64 = 1_790_000_000_000
    /// The phone's clock set back (or forward) by this much: the scripted wall clock is base + the session clock + shift.
    private var shift: Int64 = 0

    override func setUp() {
        suite = "volt-just-back-tests-\(UUID().uuidString)"
        settings = UserDefaults(suiteName: suite)!
        clock = ManualScheduler()
        root = FileManager.default.temporaryDirectory.appendingPathComponent(suite, isDirectory: true)
        model = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: settings,
                         makeScheduler: { [unowned self] in self.clock }, policyClock: clock, ridesRoot: root)
        model.rides.timerTicks = false
        model.rides.autoStartPolicy = AutoStartPolicy()
        model.rides.wallClock = { [unowned self] in self.base + self.clock.nowMs + self.shift }
        scooter = SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:01", advertisedPid: "25382")
        model.makeTransport = { [unowned self] _, _ in
            let t = RideScooterTransport(scheduler: self.clock, candidate: ScooterCandidate(peripheralID: self.scooter.peripheralID!))
            self.transport = t
            return t
        }
        model.store.put(scooter)
        try? model.keys.save(testKey, for: scooter.id)
    }

    override func tearDown() {
        settings.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
    }

    private var wall: Int64 { base + clock.nowMs + shift }

    /// Runs the rides queue dry, then the main queue up to everything posted to it; real time only bounds a hang.
    private func settle(_ until: () -> Bool = { true }) {
        let end = Date().addingTimeInterval(30)
        repeat {
            model.rides.drain()
            var reached = false
            DispatchQueue.main.async { reached = true }
            while !reached && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        } while !until() && Date() < end
    }

    private func ride(seconds: Int) {
        for i in 0..<seconds {
            if i % 4 == 0 { odometer += 1 }
            transport.ride(speedTenths: 184, odometerTenths: odometer)
            clock.advance(1_000)
            model.rides.tick()
        }
        settle()
    }

    private func next(_ keeper: HomeMomentKeeper, rideOn: Bool = true, dismissed: String? = nil, at: Int64? = nil) -> (HomeMoment.Moment, RideStore.Summary?) {
        let n = keeper.next(chargingOn: true, charging: false, recordingOn: true, rideOn: rideOn, rides: model.rides, dismissed: dismissed, now: at ?? wall)
        return (n.moment, n.ride)
    }

    func testTheRecordingHandsOffToJustBackAndTheCardCloses() throws {
        model.appVisible(true)
        clock.advance(3_000)
        settle { self.model.rides.storageReady && self.model.rides.history == .loaded }
        let keeper = HomeMomentKeeper()
        XCTAssertEqual(next(keeper).0, .parked, "no ride yet: the battery card")
        XCTAssertEqual(model.rides.start(), .started)
        ride(seconds: 90)
        let id = try XCTUnwrap(model.rides.active?.id)
        XCTAssertEqual(next(keeper).0, .recording)
        // The stop: the saved ride isn't in Home's list yet, so the recording stays, held ("Ride saved").
        XCTAssertEqual(model.rides.stop(), .stopped)
        let held = next(keeper)
        XCTAssertEqual(held.0, .recording, "held for the hand-off, never the battery card between")
        XCTAssertTrue(keeper.held)
        let facts = RecordingMomentFacts(model: model, ride: try XCTUnwrap(model.rides.rides.first(where: { $0.id == id }) ?? lastActive(id)),
                                         nowWall: wall, units: "mi", saved: true)
        XCTAssertEqual(facts.look, .SAVED)
        XCTAssertNil(facts.speedNow)
        XCTAssertEqual(facts.spoken, "Ride saved. Opens the Ride page.")
        // The list reloads with the ride just saved: Just back for it at once.
        settle { self.model.rides.rides.contains { $0.id == id } }
        let back = next(keeper)
        XCTAssertEqual(back.0, .justBack)
        XCTAssertEqual(back.1?.id, id)
        XCTAssertFalse(keeper.held)
        // Its X: closed until the next ride.
        XCTAssertEqual(next(keeper, dismissed: id).0, .parked)
        // Its switch off: never shown.
        XCTAssertEqual(next(keeper, rideOn: false).0, .parked)
        // An hour after the ride's end: the battery card again.
        let end = try XCTUnwrap(back.1?.shownEndWallMs)
        XCTAssertEqual(next(keeper, at: end + HomeMoment.justBackMs - 1_000).0, .justBack, "just under the hour")
        XCTAssertEqual(next(keeper, at: end + HomeMoment.justBackMs + 1_000).0, .parked, "the hour is up")
    }

    /// #918 F01: the clock goes back during ride A (its start after its end), its Just back is closed, then the clock goes
    /// back again and ride B is recorded, ending 15 s before A's end (within the 60 s margin). B gets its Just back: the
    /// closed backwards ride no longer wins outright, the near-tie (the newest start) decides.
    func testASecondRollbackGivesTheNewRideItsJustBack() throws {
        model.appVisible(true)
        clock.advance(3_000)
        settle { self.model.rides.storageReady && self.model.rides.history == .loaded }
        let keeper = HomeMomentKeeper()
        XCTAssertEqual(model.rides.start(), .started)
        let a = try XCTUnwrap(model.rides.active?.id)
        ride(seconds: 45)
        shift -= 120_000
        ride(seconds: 45)
        XCTAssertEqual(model.rides.stop(), .stopped)
        settle { self.model.rides.rides.contains { $0.id == a } }
        let first = try XCTUnwrap(model.rides.rides.first { $0.id == a })
        XCTAssertGreaterThan(first.startWallMs, first.shownEndWallMs, "A's start is after its end")
        clock.advance(HomeMoment.handoffMs)
        XCTAssertEqual(next(keeper).1?.id, a, "A is Just back")
        XCTAssertEqual(next(keeper, dismissed: a).0, .parked, "and its X closes it")
        // The clock goes back again: B runs 90 s and ends 15 s before A's end.
        shift -= wall - (first.shownEndWallMs - 105_000)
        model.awaitPhoneSaved() // the stop's phone save is over before the next start (#866's gate)
        XCTAssertEqual(model.rides.start(), .started)
        let b = try XCTUnwrap(model.rides.active?.id)
        ride(seconds: 90)
        XCTAssertEqual(model.rides.stop(), .stopped)
        settle { self.model.rides.rides.contains { $0.id == b } }
        let second = try XCTUnwrap(model.rides.rides.first { $0.id == b })
        XCTAssertLessThan(second.startWallMs, second.shownEndWallMs)
        XCTAssertLessThan(second.shownEndWallMs, first.shownEndWallMs, "B ends before A")
        XCTAssertGreaterThanOrEqual(second.shownEndWallMs, first.shownEndWallMs - AppModel.futureEndMarginMs, "within the margin")
        XCTAssertLessThanOrEqual(first.shownEndWallMs, wall + AppModel.futureEndMarginMs, "A's end is still shown")
        let shown = next(keeper, dismissed: a)
        XCTAssertEqual(shown.0, .justBack)
        XCTAssertEqual(shown.1?.id, b, "B's Just back, not the closed A")
        // A not closed: it still stays (#904 r1).
        XCTAssertEqual(next(HomeMomentKeeper()).1?.id, a)
    }

    /// Back long after a stop (Home not looking meanwhile): nothing is held, past the hand-off's five seconds.
    func testNothingIsHeldLongAfterTheStop() throws {
        model.appVisible(true)
        clock.advance(3_000)
        settle { self.model.rides.storageReady && self.model.rides.history == .loaded }
        let keeper = HomeMomentKeeper()
        XCTAssertEqual(model.rides.start(), .started)
        ride(seconds: 90)
        XCTAssertEqual(next(keeper).0, .recording)
        XCTAssertEqual(model.rides.stop(), .stopped)
        clock.advance(HomeMoment.handoffMs)
        XCTAssertNotEqual(next(keeper).0, .recording, "the stop was five seconds ago: no hold")
        XCTAssertFalse(keeper.held)
        settle()
    }

    /// #766 r1 F02: a ride too short to keep (held for Undo) is never held as "Ride saved": Android's RideStore.stop leaves
    /// lastStopWallMs as it was for a discarded ride. A kept ride's stop sets it, and Home's clock looks every second for
    /// the hand-off's five seconds (r1 F06).
    func testATooShortRideIsNotHeldAsSaved() throws {
        model.appVisible(true)
        clock.advance(3_000)
        settle { self.model.rides.storageReady && self.model.rides.history == .loaded }
        let keeper = HomeMomentKeeper()
        XCTAssertEqual(model.rides.start(), .started)
        ride(seconds: 8)
        XCTAssertEqual(next(keeper).0, .recording)
        XCTAssertEqual(model.rides.stop(), .stopped)
        XCTAssertNotNil(model.rides.undoOffer, "too short: discarded, offered for Undo")
        XCTAssertEqual(model.rides.lastStopWallMs, -1, "a discarded ride's stop isn't a saved ride's")
        XCTAssertFalse(model.rides.stopRecent)
        XCTAssertNotEqual(next(keeper).0, .recording, "no 'Ride saved' hold")
        XCTAssertFalse(keeper.held)
        settle()
        model.awaitPhoneSaved() // the stop's phone save is over before the next start (#866's gate)
        // A kept ride: the stop is recorded, and the clock's one-second looks last the hand-off's five seconds.
        XCTAssertEqual(model.rides.start(), .started)
        ride(seconds: 90)
        let kept = try XCTUnwrap(model.rides.active?.id)
        XCTAssertEqual(model.rides.stop(), .stopped)
        XCTAssertNotEqual(model.rides.undoOffer?.rideId, kept, "kept: no Undo for it")
        XCTAssertEqual(model.rides.lastStopWallMs, wall)
        XCTAssertTrue(model.rides.stopRecent)
        // #766 r2 F03: the window's end publishes, so Home picks its slower clock again.
        var published = 0
        let watch = model.rides.objectWillChange.sink { _ in published += 1 }
        clock.advance(HomeMoment.handoffMs - 100)
        XCTAssertTrue(model.rides.stopRecent)
        XCTAssertEqual(published, 0)
        clock.advance(200)
        XCTAssertFalse(model.rides.stopRecent)
        XCTAssertGreaterThanOrEqual(published, 1, "the window's end redraws Home")
        watch.cancel()
        settle()
    }

    /// #776 r2: the hold follows the ride that stopped. A ride too short to keep, stopped within five seconds of a saved
    /// one's stop, is never held as "Ride saved".
    func testAShortRideRightAfterASavedOneIsNotHeld() throws {
        model.appVisible(true)
        clock.advance(3_000)
        settle { self.model.rides.storageReady && self.model.rides.history == .loaded }
        let keeper = HomeMomentKeeper()
        XCTAssertEqual(model.rides.start(), .started)
        ride(seconds: 90)
        XCTAssertEqual(model.rides.stop(), .stopped)
        XCTAssertTrue(model.rides.stopRecent)
        settle()
        model.awaitPhoneSaved() // the stop's phone save is over before the next start (#866's gate)
        XCTAssertEqual(model.rides.start(), .started)
        ride(seconds: 2)
        XCTAssertEqual(next(keeper).0, .recording)
        XCTAssertEqual(model.rides.stop(), .stopped)
        XCTAssertNotNil(model.rides.undoOffer, "too short: discarded, offered for Undo")
        XCTAssertFalse(model.rides.lastStopKept)
        XCTAssertFalse(model.rides.stopRecent, "the saved ride's stop was under five seconds ago, but this one wasn't kept")
        XCTAssertNotEqual(next(keeper).0, .recording, "no 'Ride saved' hold")
        XCTAssertFalse(keeper.held)
        settle()
    }

    /// #766 r1 F04: the distance fits the split's line box as well as the width (Android's uniform auto-size fits both),
    /// never under its floor.
    func testTheDistanceFitsTheSplitsHeight() {
        let top: CGFloat = 60, floor: CGFloat = 28
        let full = (top * CGFloat(JustBackFit.DISTANCE_LINE)).rounded()
        XCTAssertEqual(JustBackBody.distanceSize(top: top, floor: floor, widthAtTop: 200, width: 393, box: full), top, "its whole box: full size")
        XCTAssertEqual(JustBackBody.distanceSize(top: top, floor: floor, widthAtTop: 200, width: 393, box: 38), 32.75, "38 high: 38 / 1.16")
        XCTAssertEqual(JustBackBody.distanceSize(top: top, floor: floor, widthAtTop: 600, width: 300, box: full), 30, "too wide: the width's fit")
        XCTAssertEqual(JustBackBody.distanceSize(top: top, floor: floor, widthAtTop: 200, width: 393, box: 20), floor, "never under the floor")
    }

    /// #766 r1 F05: a dashed tile is read as its name and "no reading" (riding_reading_spoken_none).
    func testADashedTileIsReadAsNoReading() {
        let none = JustBackTiles.Cell(name: L.justBackBattery, full: nil, shorter: nil, spoken: nil)
        XCTAssertEqual(JustBackTiles.spoken(none, shown: false), "Battery, no reading")
        let some = JustBackTiles.Cell(name: L.justBackBattery, full: RideFormatted.whole("-4%"), shorter: nil, spoken: "-4%")
        XCTAssertEqual(JustBackTiles.spoken(some, shown: true), "Battery, -4%")
    }

    /// The tiles' words (HubText's Just back section).
    func testTheTilesWords() {
        XCTAssertEqual(L.justBackRideTimeValue(45_000), "45s")
        XCTAssertEqual(L.justBackRideTimeValue(24 * 60_000 + 59_000), "24m")
        XCTAssertEqual(L.justBackRideTimeValue(62 * 60_000), "1h 02m")
        XCTAssertEqual(L.justBackRideTimeValue(-5), "0s")
        XCTAssertEqual(L.justBackRideTimeSpoken(45_000), "45 seconds")
        XCTAssertEqual(L.justBackRideTimeSpoken(20 * 60_000), "20 minutes")
        XCTAssertEqual(L.justBackRideTimeSpoken(60 * 60_000), "1 hour")
        XCTAssertEqual(L.justBackRideTimeSpoken(62 * 60_000), "1 hour 2 minutes")
        XCTAssertEqual(L.justBackEnded(0), "Ride ended just now")
        XCTAssertEqual(L.justBackEnded(12), "Ride ended 12 minutes ago")
        XCTAssertEqual(L.justBackSpoken(12, distance: "6.2 mi"), "Ride ended 12 minutes ago, 6.2 mi. Opens the ride.")
        XCTAssertEqual(L.momentRide, "Show the last ride after riding")
    }

    /// The ride's summary as the library has it (the list may not have it yet).
    private func lastActive(_ id: String) -> RideStore.Summary? {
        var found: RideStore.Summary?
        var done = false
        model.rides.summary(id) { found = $0; done = true }
        settle { done }
        return found
    }
}
