// Android's RidingFramesTest menu-speed cases (tests/l10n/RidingFramesTest.java: menuSpeedAcrossConnections,
// menuSeesCrossingBetweenRefreshes, menuAgesThePeak), ported for the iPhone's Telemetry.takeSpeedPeak: riding mode's tune
// menu and Range at this pace's sheet close on the fastest fresh speed since the last refresh, so a burst past 4 mph
// between refreshes closes them too (council 2.0.8 P3, Android #986).
import XCTest
@testable import VoltKit

final class TelemetrySpeedPeakTests: XCTestCase {
    /// 0x91 with this whole-unit speed, on a scooter that reports km/h.
    private func rideReport(_ kmh: Int) -> [UInt8] { [0, 72, 1, UInt8(kmh), 38, 3, 12, 30, 15, 100] }
    private func menuKmh(_ t: Telemetry, _ connected: Bool, _ nowMs: Int64) -> Double? {
        RidingFrames.menuKmh(connected: connected, peakKmh: t.takeSpeedPeak(nowMs))
    }
    private func near(_ v: Double?, _ want: Double) -> Bool { v != nil && abs(v! - want) < 1e-9 }

    /// The close rule only hears this connection's own speeds; a new connection starts with none.
    func testMenuSpeedAcrossConnections() {
        let t = Telemetry(), menu = RidingFrames.PickerSheet()
        t.accept(cmd: 0x91, dataWithStatus: rideReport(12), elapsedMs: 1_000)
        _ = menu.open(allowed: true)
        XCTAssertTrue(!menu.update(speedKmh: menuKmh(t, false, 1_100)) && menu.isOpen, "the last connection's 12 km/h, disconnected: the menu stays")
        t.accept(cmd: 0x91, dataWithStatus: rideReport(12), elapsedMs: 2_000)
        t.clear()
        XCTAssertTrue(!menu.update(speedKmh: menuKmh(t, true, 2_100)) && menu.isOpen, "reconnected, no new speed: the previous 12 km/h isn't reused")
        t.accept(cmd: 0x91, dataWithStatus: rideReport(3), elapsedMs: 3_000)
        XCTAssertTrue(!menu.update(speedKmh: menuKmh(t, true, 3_100)) && menu.isOpen, "the first new sample below 4 mph: the menu stays")
        t.clear()
        XCTAssertTrue(!menu.update(speedKmh: menuKmh(t, true, 3_200)) && menu.isOpen, "another reconnect, still no speed: the menu stays")
        t.accept(cmd: 0x91, dataWithStatus: rideReport(12), elapsedMs: 4_000)
        XCTAssertTrue(menu.update(speedKmh: menuKmh(t, true, 4_100)) && !menu.isOpen, "the first new sample at 4 mph or more closes the menu")
    }

    /// A speed at 4 mph or more that a later sample replaced before the screen refreshed still counts, once.
    func testCrossingBetweenRefreshes() {
        let t = Telemetry(), menu = RidingFrames.PickerSheet()
        t.accept(cmd: 0x91, dataWithStatus: rideReport(0), elapsedMs: 1_000)
        _ = menu.open(allowed: true)
        t.accept(cmd: 0x91, dataWithStatus: rideReport(12), elapsedMs: 1_300)
        t.accept(cmd: 0x91, dataWithStatus: rideReport(0), elapsedMs: 1_600)
        XCTAssertTrue(menu.update(speedKmh: menuKmh(t, true, 1_700)) && !menu.isOpen, "0 then 12 then 0 km/h between refreshes closes the menu")
        XCTAssertNil(menuKmh(t, true, 1_700), "a peak counts once")
        t.accept(cmd: 0x91, dataWithStatus: rideReport(12), elapsedMs: 1_800)
        t.accept(cmd: 0x91, dataWithStatus: rideReport(0), elapsedMs: 1_900)
        XCTAssertTrue(RangeLearning.closes(kmh: menuKmh(t, true, 1_950)), "the same burst closes Range at this pace's sheet (#986 item 4)")
        let slow = RidingFrames.PickerSheet()
        _ = slow.open(allowed: true)
        t.accept(cmd: 0x91, dataWithStatus: rideReport(5), elapsedMs: 2_000)
        t.accept(cmd: 0x91, dataWithStatus: rideReport(0), elapsedMs: 2_300)
        XCTAssertTrue(!slow.update(speedKmh: menuKmh(t, true, 2_400)) && slow.isOpen, "walking pace between refreshes: the menu stays")
        t.accept(cmd: 0x91, dataWithStatus: rideReport(12), elapsedMs: 3_000)
        XCTAssertTrue(!slow.update(speedKmh: menuKmh(t, false, 3_100)) && slow.isOpen, "a peak unseen when the connection drops doesn't close the menu")
    }

    /// A peak older than the freshness limit is no speed, however it got there; a fresh crossing still counts.
    func testThePeakAges() {
        let limit = AutoStartPolicy.speedFreshMs
        let t = Telemetry(), menu = RidingFrames.PickerSheet()
        t.accept(cmd: 0x91, dataWithStatus: rideReport(0), elapsedMs: 500)
        _ = menu.open(allowed: true)
        _ = menuKmh(t, true, 600)
        t.accept(cmd: 0x91, dataWithStatus: rideReport(12), elapsedMs: 1_000)
        t.accept(cmd: 0x91, dataWithStatus: rideReport(0), elapsedMs: 9_000)
        XCTAssertTrue(!menu.update(speedKmh: menuKmh(t, true, 10_000)) && menu.isOpen, "a 9 second old 12 km/h doesn't close the menu")
        t.accept(cmd: 0x91, dataWithStatus: rideReport(12), elapsedMs: 20_000)
        t.accept(cmd: 0x91, dataWithStatus: rideReport(0), elapsedMs: 20_500)
        XCTAssertTrue(near(menuKmh(t, true, 20_000 + limit), 12), "a peak exactly at the limit is fresh")
        t.accept(cmd: 0x91, dataWithStatus: rideReport(12), elapsedMs: 30_000)
        XCTAssertNil(menuKmh(t, true, 30_001 + limit), "a peak just past the limit is no speed")
        t.accept(cmd: 0x91, dataWithStatus: rideReport(12), elapsedMs: 40_000)
        t.accept(cmd: 0x91, dataWithStatus: rideReport(8), elapsedMs: 42_900)
        t.accept(cmd: 0x91, dataWithStatus: rideReport(0), elapsedMs: 43_500)
        XCTAssertTrue(near(menuKmh(t, true, 44_000), 8), "the fastest fresh reading, once the older 12 km/h has expired")
        XCTAssertNil(menuKmh(t, true, 44_000), "taken once")
        t.accept(cmd: 0x91, dataWithStatus: rideReport(5), elapsedMs: 60_000)
        t.accept(cmd: 0x91, dataWithStatus: rideReport(12), elapsedMs: 61_000)
        t.accept(cmd: 0x91, dataWithStatus: rideReport(3), elapsedMs: 61_200)
        XCTAssertTrue(near(menuKmh(t, true, 61_500), 12), "the fastest of the fresh readings")
        t.accept(cmd: 0x91, dataWithStatus: rideReport(12), elapsedMs: 70_000)
        t.accept(cmd: 0x91, dataWithStatus: rideReport(20), elapsedMs: 65_000)
        XCTAssertTrue(near(menuKmh(t, true, 70_100), 12), "an out-of-order older reading isn't a new peak")
        t.accept(cmd: 0x91, dataWithStatus: rideReport(12), elapsedMs: 80_000)
        XCTAssertNil(menuKmh(t, true, 79_000), "a peak from the future isn't fresh")
        t.accept(cmd: 0x91, dataWithStatus: rideReport(12), elapsedMs: 90_000)
        t.clear()
        XCTAssertNil(menuKmh(t, true, 90_100), "a new connection starts with none")
    }
}
