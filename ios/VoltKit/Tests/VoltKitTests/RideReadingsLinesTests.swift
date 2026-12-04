// Ride details' two lines beyond build()'s eight (RideChartData.forRide, P4 row 11): GPS accuracy (GpsAccuracy's scale,
// whole numbers and "±12 ft") and the distance line's source rule. Their values against a real journal are held to the
// Java in PhoneJournalParityTests (phone-journal-v1.json's forRide).
import Foundation
import XCTest
@testable import VoltKit

final class RideReadingsLinesTests: XCTestCase {
    private func sample(_ i: Int, _ metres: Double, segment: Int = 0) -> PhoneTrack.AccuracySample {
        PhoneTrack.AccuracySample(monoMs: Int64(i) * 1000, wallMs: Int64(i) * 1000, elapsedMs: Int64(i) * 1000, metres: metres, segment: segment)
    }

    /// GpsAccuracy.scale: 0 at the bottom, the floor (10 m, 30 ft), the top by the 95th percentile when a few fixes are
    /// far worse, four even steps of 1, 2, 3 or 5 x 10^n.
    func testTheAccuracyScaleIsAndroids() {
        XCTAssertEqual(GpsAccuracy.scale([], feet: false), ChartScale.Range(0, 12), "the floor, 10 m x 1.05 to four steps of 3")
        XCTAssertEqual(GpsAccuracy.scale([3, 4, 5], feet: false), ChartScale.Range(0, 12))
        XCTAssertEqual(GpsAccuracy.scale([3, 4, 5], feet: true), ChartScale.Range(0, 40), "30 ft floor x 1.05 = 31.5 to 4 x 10")
        // Twenty good fixes and one awful one: the top follows the typical fix (95th percentile x 1.5), not the worst.
        let spiky = Array(repeating: 6.0, count: 20) + [200]
        XCTAssertEqual(GpsAccuracy.scale(spiky, feet: false), ChartScale.Range(0, 12))
        XCTAssertEqual(GpsAccuracy.scale([20, 22, 24, 26], feet: false), ChartScale.Range(0, 40), "the largest, 26 x 1.05 to 4 x 10")
        XCTAssertEqual(GpsAccuracy.niceTop(3), 4)
        XCTAssertEqual(GpsAccuracy.niceTop(41), 80, "steps of 10.25 round up to 20")
        XCTAssertEqual(GpsAccuracy.niceTop(1001), 1200)
        XCTAssertEqual(GpsAccuracy.whole(0.2), 1, "a real radius never reads ±0")
        XCTAssertEqual(GpsAccuracy.whole(0), 0)
        XCTAssertEqual(GpsAccuracy.whole(12.5), 13)
        XCTAssertEqual(GpsAccuracy.sampleText(12.4, unit: "ft"), "±12 ft")
    }

    /// AccuracySample.bounded: about 3000 at most; each run becomes its worst fix, and a run never spans a segment.
    func testTheAccuracyPreviewKeepsEachRunsWorst() {
        let all = (0..<9000).map { sample($0, $0 == 4500 ? 90 : 5, segment: $0 < 6000 ? 0 : 1) }
        let bounded = PhoneTrack.AccuracySample.bounded(all, limit: 3000)
        XCTAssertLessThanOrEqual(bounded.count, 3001)
        XCTAssertTrue(bounded.contains { $0.metres == 90 }, "a short spike of bad fixes still shows")
        XCTAssertEqual(PhoneTrack.AccuracySample.bounded(Array(all.prefix(10)), limit: 3000).count, 10, "under the limit: all")
        let mixed = [sample(0, 5), sample(1, 7), sample(2, 9, segment: 1)]
        XCTAssertEqual(PhoneTrack.AccuracySample.bounded(mixed, limit: 2).map(\.metres), [7, 9], "runs of two, broken at the segment")
    }

    /// forRide: build()'s eight, then GPS accuracy (key, violet, dotted index 8) and distance (index 11). Without a phone
    /// track both have no data; the distance is the odometer's when it moved, labelled "distance".
    func testForRideAddsAccuracyAndDistance() {
        func point(_ i: Int, odometer: Double?) -> RideStore.Point {
            RideStore.Point(wallMs: Int64(i) * 1000, monotonicMs: Int64(i) * 1000, elapsedMs: Int64(i) * 1000, segment: 0, speedCoverageMs: 0,
                            voltageV: nil, powerW: nil, speedKmh: 18, batteryPercent: nil, odometerKm: odometer, chargingState: nil)
        }
        let still = (0..<5).map { point($0, odometer: 100) }
        let lines = RideChartData.forRide(still, phone: nil, miles: true)
        XCTAssertEqual(lines.map(\.key), RideChartData.keys + [GpsAccuracy.key, RideChartData.distanceKey])
        XCTAssertEqual(lines[8].unit, "ft")
        XCTAssertEqual(lines[8].index % 3, 2, "dotted")
        XCTAssertEqual(lines[8].color, 0xff9f7fe0)
        XCTAssertFalse(lines[8].available, "no phone track: no data")
        XCTAssertEqual(lines[9].label, RideChartData.gpsDistanceLabel, "an odometer that never moved: the GPS track's (none here)")
        XCTAssertFalse(lines[9].available)
        let moving = (0..<5).map { point($0, odometer: 100 + Double($0) * 0.1) }
        let distance = RideChartData.forRide(moving, phone: nil, miles: false)[9]
        XCTAssertEqual(distance.label, RideChartData.distanceKey, "the odometer moved: its line")
        XCTAssertEqual(distance.unit, "km")
        XCTAssertEqual(distance.values.last?.value ?? 0, 0.4, accuracy: 1e-9)
    }

    // MARK: #797 r1

    /// ClockIndex: clocks that can't be compared within Int64 (a damaged journal's extreme times) skip the row, never trap.
    func testAlignmentSkipsClocksThatOverflow() {
        func point(_ wall: Int64, _ mono: Int64, _ elapsed: Int64) -> RideStore.Point {
            RideStore.Point(wallMs: wall, monotonicMs: mono, elapsedMs: elapsed, segment: 0, speedCoverageMs: 0, voltageV: nil, powerW: nil,
                            speedKmh: nil, batteryPercent: nil, odometerKm: nil, chargingState: nil)
        }
        let clocks = RideChartData.ClockIndex([point(1_000_000, 50_000, 0), point(1_001_000, 51_000, 1000)])
        XCTAssertEqual(clocks.align(monoMs: 50_500, wallMs: 1_000_500, elapsedMs: 9), 500, "an ordinary fix")
        XCTAssertNil(clocks.align(monoMs: 50_500, wallMs: Int64.min, elapsedMs: 9), "a wall time of Int64.min: no row aligns")
        XCTAssertNil(clocks.align(monoMs: Int64.min, wallMs: 1_000_500, elapsedMs: 9), "a monotonic time of Int64.min")
        let extreme = RideChartData.ClockIndex([point(Int64.max, Int64.max, Int64.max), point(1_000_000, 50_000, 0)])
        XCTAssertEqual(extreme.align(monoMs: 50_500, wallMs: 1_000_500, elapsedMs: 9), 500, "the extreme row is skipped, the good one aligns")
        XCTAssertNil(extreme.align(monoMs: Int64.max - 10, wallMs: Int64.min, elapsedMs: 9))
        XCTAssertEqual(RideChartData.ClockIndex.distance(Int64.max, Int64.min), UInt64.max)
        XCTAssertEqual(RideChartData.ClockIndex.distance(5, 8), 3)
    }

    /// RideChartView.set: the full ride's longer timeline replaces the preview's; the span is kept and held inside it, so
    /// the ride's last samples can be reached; a viewport not yet sized takes the whole ride.
    func testTheViewportTakesTheFullRidesLength() {
        var whole = RideChartViewport(duration: 60_000)
        whole.setDuration(90_000)
        XCTAssertEqual([whole.from, whole.to], [0, 60_000], "the span kept")
        whole.pan(-10)
        XCTAssertEqual(whole.to, 90_000, "panned to the end: the last 30 s are reachable")
        var zoomed = RideChartViewport(duration: 60_000, from: 50_000, to: 60_000, inspectedTime: 59_000)
        zoomed.setDuration(90_000)
        XCTAssertEqual([zoomed.from, zoomed.to, zoomed.inspectedTime], [50_000, 60_000, 59_000])
        var shorter = RideChartViewport(duration: 60_000, from: 50_000, to: 60_000, inspectedTime: 59_000)
        shorter.setDuration(40_000)
        XCTAssertEqual([shorter.from, shorter.to, shorter.inspectedTime], [30_000, 40_000, 40_000], "held inside a shorter ride")
        var fresh = RideChartViewport(duration: 1)
        fresh.setDuration(90_000)
        XCTAssertEqual([fresh.from, fresh.to], [0, 90_000], "not yet sized: the whole ride")
    }
}
