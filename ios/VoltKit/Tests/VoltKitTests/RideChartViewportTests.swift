// The full chart's view state on scripted gestures, against RideChartView.java's arithmetic (zoom, clamp, pan, fit,
// inspect, step): the span never narrower than a second or wider than the ride, always inside it; the inspected sample
// a real one, never an interpolated time.
import XCTest
@testable import VoltKit

final class RideChartViewportTests: XCTestCase {
    func testPinchZoomAboutTheFocusWithAndroidsLimits() {
        var v = RideChartViewport(duration: 600_000)
        v.zoom(4, focus: 0.25)
        // Java: anchor = 0 + .25 * 600000 = 150000; range = max(min(600000, 1000), min(600000, 600000 / 4)) = 150000.
        XCTAssertEqual(v.from, 150_000 - 150_000 * 0.25)
        XCTAssertEqual(v.to, v.from + 150_000)
        // Zoomed in past a second: held at one second.
        for _ in 0..<40 { v.zoom(10, focus: 0.5) }
        XCTAssertEqual(v.to - v.from, 1000)
        // Zoomed out past the ride: the whole ride.
        for _ in 0..<40 { v.zoom(0.1, focus: 0.9) }
        XCTAssertEqual(v.from, 0); XCTAssertEqual(v.to, 600_000)
        // Not a zoom.
        let before = v
        v.zoom(0, focus: 0.5); v.zoom(-2, focus: 0.5); v.zoom(.nan, focus: 0.5); v.zoom(.infinity, focus: 0.5)
        XCTAssertEqual(v, before)
    }

    func testARideShorterThanASecondIsAllOneSpan() {
        var v = RideChartViewport(duration: 400)
        v.zoom(8, focus: 0.5)
        XCTAssertEqual(v.from, 0); XCTAssertEqual(v.to, 400)
    }

    func testPanStaysInsideTheRide() {
        var v = RideChartViewport(duration: 100_000)
        v.zoomBy(4)                          // 25 s about the middle: 37.5 s to 62.5 s
        XCTAssertEqual(v.from, 37_500); XCTAssertEqual(v.to, 62_500)
        v.pan(0.4)                           // finger moved right 40%: ten seconds earlier
        XCTAssertEqual(v.from, 27_500); XCTAssertEqual(v.to, 52_500)
        v.pan(10)                            // far right: held at the start
        XCTAssertEqual(v.from, 0); XCTAssertEqual(v.to, 25_000)
        v.pan(-10)                           // far left: held at the end
        XCTAssertEqual(v.from, 75_000); XCTAssertEqual(v.to, 100_000)
        v.reset()
        XCTAssertEqual(v.from, 0); XCTAssertEqual(v.to, 100_000)
    }

    func testARestoredStateIsClampedToTheRide() {
        let v = RideChartViewport(duration: 50_000, from: 45_000, to: 70_000, inspectedTime: 12_000)
        XCTAssertEqual(v.from, 25_000); XCTAssertEqual(v.to, 50_000); XCTAssertEqual(v.inspectedTime, 12_000)
    }

    func testInspectionStepsAcrossRealSamplesOnly() {
        let a = RideChartData.Series(index: 0, unit: "W", values: [
            .init(time: 0, value: 10, segment: 0), .init(time: 1000, value: nil, segment: 0), .init(time: 2000, value: .nan, segment: 0),
            .init(time: 3000, value: 30, segment: 0), .init(time: 3000, value: 31, segment: 0), .init(time: 9000, value: 90, segment: 1)])
        let b = RideChartData.Series(index: 1, unit: "km/h", values: [.init(time: 500, value: 5, segment: 0), .init(time: 7000, value: 70, segment: 1)])
        var v = RideChartViewport(duration: 10_000)
        var times: [Double] = []
        while v.step(forward: true, [a, b]) { times.append(v.inspectedTime) }
        XCTAssertEqual(times, [0, 500, 3000, 7000, 9000], "missing values, NaN and a repeated time never stop it")
        times = []
        while v.step(forward: false, [a, b]) { times.append(v.inspectedTime) }
        XCTAssertEqual(times, [7000, 3000, 500, 0])
        XCTAssertFalse(v.step(forward: false, [a, b]))
        XCTAssertFalse(v.step(forward: true, []))
    }

    func testSteppingOutOfViewMovesTheSpan() {
        let a = RideChartData.Series(index: 0, unit: "W", values: [.init(time: 1000, value: 1, segment: 0), .init(time: 90_000, value: 2, segment: 0)])
        var v = RideChartViewport(duration: 100_000)
        v.zoomBy(10)                         // 10 s about the middle: 45 s to 55 s
        v.inspect(at: 0)
        XCTAssertEqual(v.inspectedTime, 45_000)
        XCTAssertTrue(v.step(forward: true, [a]))
        XCTAssertEqual(v.inspectedTime, 90_000)
        XCTAssertEqual(v.from, 85_000); XCTAssertEqual(v.to, 95_000)
        v.inspect(at: 2)                     // past the plot's edge: its end
        XCTAssertEqual(v.inspectedTime, 95_000)
    }
}
