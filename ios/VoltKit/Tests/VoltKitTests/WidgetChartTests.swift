// Home's chart widgets' points (WidgetChart: DashboardScreen.Tile.refreshChart and drawChart).

import XCTest
@testable import VoltKit

final class WidgetChartTests: XCTestCase {
    private func reading(_ value: Double?, at wall: Int64, live: Bool = true) -> HistoryReading {
        HistoryReading(key: "power_w", label: "Battery power (signed)", group: "Battery", value: value.map { String($0) }, unit: "W",
                       number: value, capturedWallMs: wall, live: live)
    }

    /// livePoints: one point per newer live reading; a gap after a non-live look or more than 20 s; none older than the
    /// window.
    func testLiveTail() {
        var tail = WidgetChart.Tail()
        tail.update(reading(10, at: 1_000), windowMs: 60_000, wallNow: 1_000)
        tail.update(reading(10, at: 1_000), windowMs: 60_000, wallNow: 1_500)
        tail.update(reading(12, at: 2_000), windowMs: 60_000, wallNow: 2_000)
        XCTAssertEqual(tail.points.map(\.value), [10, 12], "the same capture once")
        XCTAssertEqual(tail.points.map(\.gapBefore), [true, false], "the first after a non-live look starts a run")
        tail.update(reading(13, at: 25_000), windowMs: 60_000, wallNow: 25_000)
        XCTAssertTrue(tail.points.last!.gapBefore, "more than 20 s apart")
        tail.update(reading(13, at: 25_000, live: false), windowMs: 60_000, wallNow: 26_000)
        XCTAssertFalse(tail.wasLive)
        tail.update(reading(14, at: 27_000), windowMs: 60_000, wallNow: 27_000)
        XCTAssertTrue(tail.points.last!.gapBefore, "after a non-live look")
        tail.update(reading(15, at: 80_000), windowMs: 60_000, wallNow: 80_000)
        XCTAssertEqual(tail.points.map(\.value), [13, 14, 15], "older than the window (before 20 s) go")
    }

    /// #819 r2 F01: after a clear, the reading captured before it never refills the tail; a newer one starts it.
    func testTailSkipsReadingsFromBeforeAClear() {
        var tail = WidgetChart.Tail()
        tail.update(reading(10, at: 1_000), windowMs: 60_000, wallNow: 2_000, clearedWall: 1_500)
        XCTAssertTrue(tail.points.isEmpty)
        XCTAssertFalse(tail.wasLive)
        tail.update(reading(11, at: 2_500), windowMs: 60_000, wallNow: 2_500, clearedWall: 1_500)
        XCTAssertEqual(tail.points.map(\.value), [11])
    }

    /// drawChart: saved points before the first live one, then the live ones; Live trend goes grey once not live.
    func testSeriesAndFrozen() {
        let saved = [HistoryPoint(wallMs: 1_000, value: 50, gapBefore: false), HistoryPoint(wallMs: 5_000, value: 60, gapBefore: false),
                     HistoryPoint(wallMs: 9_000, value: 70, gapBefore: false)]
        let live = [HistoryPoint(wallMs: 8_000, value: 65, gapBefore: true), HistoryPoint(wallMs: 9_500, value: 66, gapBefore: false)]
        let s = WidgetChart.series(key: "battery_health_percent", saved: saved, live: live, absolute: true, units: "km", temperature: "c")
        XCTAssertEqual(s.points.map(\.wallMs), [1_000, 5_000, 8_000, 9_500])
        XCTAssertEqual(s.range.min, 0, "a percentage on the absolute axis runs 0 to 100")
        XCTAssertEqual(s.range.max, 100)
        let speed = WidgetChart.series(key: "speed_kmh", saved: [HistoryPoint(wallMs: 1, value: 16.09344, gapBefore: false)], live: [],
                                       absolute: false, units: "mi", temperature: "c")
        XCTAssertEqual(speed.points.first!.value, 10, accuracy: 1e-9)
        XCTAssertEqual(speed.unit, "mph")
        XCTAssertTrue(WidgetChart.frozen(type: "live", wasLive: false, hasPoints: true))
        XCTAssertFalse(WidgetChart.frozen(type: "history", wasLive: false, hasPoints: true))
        XCTAssertFalse(WidgetChart.frozen(type: "live", wasLive: false, hasPoints: false))
        XCTAssertEqual(WidgetChart.windowName(30 * 60_000), "30 minutes")
        XCTAssertEqual(WidgetChart.windowName(3_600_000), "1 hour")
        XCTAssertEqual(WidgetChart.windowName(7 * 86_400_000), "7 days")
    }
}
