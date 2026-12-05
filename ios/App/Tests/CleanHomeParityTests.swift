// Clean Home parity points from the route-map comparison renders (Dec 4, 2026), each checked against Android's Java:
// Home's last seen takes the profile's lastConnected (DashboardScreen.updateStatus), a control's circle with no live value
// is drawn at 65% (QuickAccessGrid: Cruise while disconnected), and Just back's Battery value sets its percent sign apart
// (JustBackView: Fmt.percent(Fmt.number(change))). Synthetic data only.

import XCTest
import VoltKit
@testable import Volt

final class CleanHomeParityTests: XCTestCase {
    private func makeModel(_ clock: ManualScheduler) -> AppModel {
        let settings = UserDefaults(suiteName: "volt-clean-home-parity-tests")!
        settings.removePersistentDomain(forName: "volt-clean-home-parity-tests")
        return AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: settings, makeScheduler: { clock },
                        ridesRoot: FileManager.default.temporaryDirectory.appendingPathComponent("volt-clean-home-parity-tests", isDirectory: true))
    }

    /// The newer of the readings' time and the profile's lastConnected; a lastConnected no phone could write is none.
    func testLastSeenIsTheNewerOfTheReadingsAndTheProfile() {
        let readings = Date(timeIntervalSince1970: 1_767_225_600)          // Jan 1 2026, 00:00 UTC
        let later: Int64 = 1_767_225_600_000 + 3_600_000, earlier: Int64 = 1_767_225_600_000 - 3_600_000
        XCTAssertEqual(DashboardState.newerSeen(readings, later), Date(timeIntervalSince1970: Double(later) / 1000))
        XCTAssertEqual(DashboardState.newerSeen(readings, earlier), readings)
        XCTAssertEqual(DashboardState.newerSeen(nil, later), Date(timeIntervalSince1970: Double(later) / 1000),
                       "no kept readings (Clear history, a restore): the profile's last connection")
        XCTAssertEqual(DashboardState.newerSeen(readings, 0), readings)
        XCTAssertNil(DashboardState.newerSeen(nil, 0))
        XCTAssertNil(DashboardState.newerSeen(nil, Int64.max), "a damaged lastConnected is no time")
    }

    /// Disconnected with only the profile's last connection, Home's line says "Disconnected · last seen …", as Android.
    func testTheStatusLineShowsTheProfilesLastConnection() {
        let clock = ManualScheduler()
        let model = makeModel(clock)
        let c = model.startSimulation()
        clock.advance(4_000)
        c.close()
        clock.advance(1_000)
        let profile = Int64(Date().timeIntervalSince1970 * 1000) + 60_000
        let state = DashboardState(c, profileLastConnectedMs: profile)
        let words = HomeStatusText.words(state)
        let expected = DashboardState.lastSeenText(Date(timeIntervalSince1970: Double(profile) / 1000))
        XCTAssertTrue(words.rungs.first?.contains(expected) == true, "\(words.rungs) has \(expected)")
        XCTAssertEqual(model.profileLastConnectedMs(c), 0, "a simulation has no profile")
    }

    /// Cruise's circle: full strength while its value is live, 65% once disconnected (QuickAccessGrid's alpha); Ride stays full.
    func testCruiseIsDimmedWhileItHasNoLiveValue() throws {
        let clock = ManualScheduler()
        let model = makeModel(clock)
        let c = model.startSimulation()
        clock.advance(6_000)
        let cruise = try XCTUnwrap(HomeQuickActions.entry("feature:cruise_control"))
        let live = CleanHomeQuickLogic.item("feature:cruise_control", cruise, connection: c, recording: false)
        XCTAssertFalse(live.dimmed || live.state?.dimmed == true, "connected and read: full strength")
        c.close()
        clock.advance(1_000)
        let off = CleanHomeQuickLogic.item("feature:cruise_control", cruise, connection: c, recording: false)
        XCTAssertTrue(off.dimmed || off.state?.dimmed == true, "disconnected: 65%")
        XCTAssertFalse(live.lastSeen)
        XCTAssertEqual(off.lastSeen, off.dimmed, "dimmed for want of a live value: VoiceOver hears \", last seen\" (#827 r1)")
        XCTAssertFalse(TextCatalog.string("dashboard_model_tile_desc_last_seen").isEmpty)
        if let ride = HomeQuickActions.entry(HomeQuickActions.riding) {
            XCTAssertFalse(CleanHomeQuickLogic.item(HomeQuickActions.riding, ride, connection: c, recording: false).dimmed, "Ride: Home's own")
        }
    }

    /// #827 r1: a ride's time so far saturates (a damaged start never crashes Home), and the Ride row's ride is the one that
    /// ended last (CleanSubjects.scanRides), not the one that started last.
    func testRideSummaryRules() {
        XCTAssertEqual(AppModel.elapsedMs(now: 10_000, start: 4_000), 6_000)
        XCTAssertEqual(AppModel.elapsedMs(now: 4_000, start: 10_000), 0, "a start in the future: 0")
        XCTAssertEqual(AppModel.elapsedMs(now: 1_767_225_600_000, start: Int64.min), Int64.max, "Int64.min: saturates")
        XCTAssertEqual(AppModel.elapsedMs(now: -5, start: Int64.max), 0)
        typealias R = (id: String, active: Bool, end: Int64)
        let rides: [R] = [("late start, early end", false, 2_000), ("early start, late end", false, 9_000),
                          ("recording", true, 99_000), ("tie", false, 9_000)]
        XCTAssertEqual(AppModel.endedLast(rides, active: { $0.active }, end: { $0.end })?.id, "early start, late end",
                       "the greatest end, the first of equals, never the active one")
        XCTAssertNil(AppModel.endedLast([R](), active: { $0.active }, end: { $0.end }))
        // #846 r1: an end no phone could have written counts as the earliest.
        let damaged: [R] = [("damaged", false, Int64.max), ("real", false, 1_767_225_600_000), ("negative", false, -5)]
        XCTAssertEqual(AppModel.endedLast(damaged, active: { $0.active }, end: { $0.end })?.id, "real")
        XCTAssertEqual(AppModel.endedLast([damaged[0]], active: { $0.active }, end: { $0.end })?.id, "damaged", "the only one still counts")
    }

    /// #846 r1: a ride's start or end no phone could have written is shown as unknown, never a made-up date.
    func testAnUnknownRideTimeShowsADash() {
        for wall in [Int64.min, -1, 0, DisplayTime.maxWallMs + 1, Int64.max] {
            XCTAssertEqual(RideFormat.longDate(wall, use24: true), "—", "\(wall)")
            XCTAssertEqual(RideFormat.shortDate(wall, use24: false), "—")
            XCTAssertEqual(RideFormat.monthDay(wall), "—")
            XCTAssertEqual(RideFormat.timeOfDay(wall, use24: true), "—")
        }
        XCTAssertNotEqual(RideFormat.longDate(1_767_225_600_000, use24: true), "—")
    }

    /// "−13%": the number with its sign large, the percent sign set apart (drawn at the units' ratio).
    func testTheBatteryChangesPercentSignIsSetApart() {
        let value = RideFormatted.percent("\u{2212}13")
        XCTAssertEqual(value.text, "\u{2212}13%")
        XCTAssertEqual(value.numberRanges, [0, 3])
        let pieces = JustBackMeasure.pieces(value)
        XCTAssertEqual(pieces.map(\.text), ["\u{2212}13", "%"])
        XCTAssertEqual(pieces.map(\.number), [true, false])
    }
}
