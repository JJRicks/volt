// The charts and charging gestures parity lane (RC1, Dec 9 2026), Android as the reference: the shared plot's gridlines,
// cursor dots and low-speed hatching (RideChartView.onDraw, drawHatches), the inline ride chart's span (C08, C18), the
// readout's cells (C17), the chips' height (C07), the charge chart's axes (C02), the time tile's switch sizes and
// timings (C09, DashboardScreen.ChargeTimeTile), Android's tooltip placement (TooltipPopup) and the estimate tip's pill
// (C10, EstimateTipSlot).

import SwiftUI
import XCTest
import VoltKit
@testable import Volt

final class ChartsGesturesParityTests: XCTestCase {
    private func line(_ key: String, _ unit: String, _ points: [(Int64, Double?)], scale: ChartScale.Range = ChartScale.Range(0, 10),
                      index: Int = 0) -> RideChartData.Series {
        RideChartData.Series(key: key, unit: unit, color: 0xffe69f00, index: index,
                             values: points.map { RideChartData.Value(time: $0.0, value: $0.1, segment: 0) }, scale: scale)
    }

    /// A line in watts.
    private func line(_ key: String, _ points: [(Int64, Double?)]) -> RideChartData.Series { line(key, "W", points) }

    // MARK: the plot (RideChartView.onDraw)

    func testFiveHorizontalGridlines() {
        XCTAssertEqual(RideChartPlot.gridlines(height: 200), [0, 50, 100, 150, 200])
    }

    func testCursorDotsSitOnEachLinesSampleAtOrBeforeTheCursor() {
        let power = line("power_w", [(0, 0), (1000, 5), (2000, 10), (3000, nil)])
        let speed = line("speed_kmh", "km/h", [(500, 2.5), (2500, 7.5)])
        let size = CGSize(width: 300, height: 100)
        let dots = RideChartPlot.cursorDots([power, speed], at: 1500, size: size, start: 0, end: 3000)
        XCTAssertEqual(dots.map { $0.key }, ["power_w", "speed_kmh"])
        // At the nearest real sample's own time (RideChartData.sampleAt), not the cursor's: power's 1000 ms sample (5 of
        // 0...10), speed's 500 ms one.
        XCTAssertEqual(dots[0].point, CGPoint(x: 100, y: 50))
        XCTAssertEqual(dots[1].point, CGPoint(x: 50, y: 75))
        // A missing reading under the cursor: no dot for that line; no cursor, no dots.
        XCTAssertEqual(RideChartPlot.cursorDots([power], at: 3200, size: size, start: 0, end: 3000).count, 0)
        XCTAssertTrue(RideChartPlot.cursorDots([power], at: .nan, size: size, start: 0, end: 3000).isEmpty)
    }

    func testLowSpeedHatchingOnlyWithEnergyPerDistanceChosen() {
        let speed = line("speed_kmh", "km/h", [(0, 1), (1000, 1), (2000, 1), (3000, 20), (4000, 20)])
        let energy = line("wh_per_distance", "Wh/km", [(0, nil), (3000, 12)])
        XCTAssertEqual(RideChartPlot.hatchSpans(chosen: ["power_w", "speed_kmh"], all: [speed, energy]), [])
        // From the wheel speed line whether it's chosen or not (RideChartView.set reads every series).
        XCTAssertEqual(RideChartPlot.hatchSpans(chosen: ["wh_per_distance"], all: [speed, energy]), RideChartData.lowSpeedSpans(speed))
        XCTAssertFalse(RideChartPlot.hatchSpans(chosen: ["wh_per_distance"], all: [speed, energy]).isEmpty)
    }

    func testHatchRangesClipToTheSpanAndSkipSlivers() {
        let spans: [Double] = [0, 2000, 5000, 5010, 8000, 12000]
        // 0...10 s across 1,000 pt: the first span whole, the 10 ms one (1 pt) skipped, the last cut at the span's end.
        let ranges = RideChartPlot.hatchRanges(spans, width: 1000, start: 0, end: 10000)
        XCTAssertEqual(ranges.map(\.lowerBound), [0, 800])
        XCTAssertEqual(ranges.map(\.upperBound), [200, 1000])
        XCTAssertTrue(RideChartPlot.hatchRanges(spans, width: 1000, start: 2500, end: 4500).isEmpty)
    }

    // MARK: the inline ride chart (C08, C18) and the readout (C17)

    func testInlineSpanFollowsRideChartViewport() {
        // No span yet: the whole ride, no cursor.
        let whole = RideChartPanel.span(nil, duration: 600_000)
        XCTAssertEqual(whole.from, 0); XCTAssertEqual(whole.to, 600_000); XCTAssertTrue(whole.inspectedTime.isNaN)
        // − / + about the plot's middle, down to one second (RideChartView.zoomBy), whatever the cursor.
        var v = whole
        v.inspect(at: 0.1)
        v.zoomBy(2)
        XCTAssertEqual(v.from, 150_000); XCTAssertEqual(v.to, 450_000)
        for _ in 0..<20 { v.zoomBy(2) }
        XCTAssertEqual(v.to - v.from, 1000)
        // A longer series held inside the new length, its span kept (RideChartView.set).
        let longer = RideChartPanel.span(v, duration: 900_000)
        XCTAssertEqual(longer.duration, 900_000); XCTAssertEqual(longer.to - longer.from, 1000)
    }

    func testReadoutCellsAndChipsKeepAndroidsSizes() {
        XCTAssertEqual(RideChartReadout.cellWidth, 124)
        XCTAssertEqual(ChartChip.minHeight, 48)
    }

    // MARK: the charge chart (C02)

    func testChargeAxisColumnsAndNumbers() {
        let utc = TimeZone(identifier: "UTC")!
        let day: Double = 1_795_000_000_000 - 1_795_000_000_000.truncatingRemainder(dividingBy: 86_400_000)
        let sameDay = line(ChargeChartData.FINISH, ChargeChartData.UNIT_TIME, [(0, day + 3_600_000)], scale: ChartScale.Range(day + 3_600_000, day + 7_200_000))
        let crossing = line(ChargeChartData.FINISH, ChargeChartData.UNIT_TIME, [(0, day)], scale: ChartScale.Range(day - 600_000, day + 600_000))
        let short = line(ChargeChartData.FINISH, ChargeChartData.UNIT_TIME, [(0, day)], scale: ChartScale.Range(day + 60_000, day + 180_000))
        let battery = line(ChargeChartData.BATTERY, "%", [(0, 50)], scale: ChartScale.Range(0, 100))
        XCTAssertEqual(ChargeAxisText.columns([sameDay, crossing, short, battery], zone: utc), [84, 96, 96, 48])
        // A quarter of 0...100 is 25: whole numbers, no unit (the unit sits above the column).
        XCTAssertEqual(ChargeAxisText.labels(battery).dropFirst(), ["100", "75", "50", "25", "0"])
        let volts = line(ChargeChartData.VOLTAGE, "V", [(0, 50)], scale: ChartScale.Range(50, 51))
        XCTAssertEqual(ChargeAxisText.label(volts, 50.5), "50.5")
        XCTAssertEqual(ChargeAxisText.labels(line(ChargeChartData.POWER, "W", [(0, nil)])).dropFirst(), ["—", "—", "—", "—", "—"])
    }

    /// #1043 r1 F03: a restored journal's absurd but finite estimate opens its chart's axis without trapping. Every path the
    /// axis takes (the column widths, the day check, each label) reads the time as ChargeChartMs.whole does, saturating
    /// past Int64's range (#730 r1 F12), on its own scale and on the one the line gives itself.
    func testChargeAxisOpensWithAnAbsurdFiniteEstimate() {
        let utc = TimeZone(identifier: "UTC")!
        let start: Double = 1_795_000_000_000
        for absurd in [1e300, -1e300, 9.3e18, -9.3e18] {
            let points: [(Int64, Double?)] = [(0, start), (60_000, absurd)]
            let own = RideChartData.Series(key: ChargeChartData.FINISH, unit: ChargeChartData.UNIT_TIME, color: 0xffe69f00, index: 0,
                                           values: points.map { RideChartData.Value(time: $0.0, value: $0.1, segment: 0) }, scale: nil)
            let given = line(ChargeChartData.FINISH, ChargeChartData.UNIT_TIME, points,
                             scale: ChartScale.Range(Swift.min(start, absurd), Swift.max(start, absurd)))
            for finish in [own, given] {
                let axes = ChargeChartData.axes([finish])
                XCTAssertEqual(ChargeAxisText.columns(axes, zone: utc), [96], "\(absurd): the ends fall on different days")
                XCTAssertTrue(ChargeAxisText.crossesDay(finish, zone: utc), "\(absurd)")
                let labels = ChargeAxisText.labels(finish)
                XCTAssertEqual(labels.count, 6, "\(absurd)")
                XCTAssertEqual(labels.first, ChargeStatsUnit.symbol(ChargeChartData.UNIT_TIME))
                _ = ChargeAxisText.label(finish, absurd, zone: utc)
            }
        }
    }

    func testChargeCursorStartsAtTheLastSampleEveryLineHas() {
        let power = line("power_w", [(0, 1), (60_000, 2), (120_000, 3)])
        let battery = line("battery_percent", "%", [(0, 40), (90_000, 41), (120_000, nil)])
        XCTAssertEqual(ChargePanel.cursorTime(nil, [power, battery]), 90_000)
        XCTAssertEqual(ChargePanel.cursorTime(5_000, [power, battery]), 5_000)
        XCTAssertNil(ChargePanel.cursorTime(nil, [line("power_w", [(0, nil)])]))
    }

    // MARK: the charging time tile (C09) and Android's tooltip

    func testTimeTileTravelsFlingsAndTimes() {
        typealias M = ChargeTimeTileMotion
        XCTAssertEqual(M.travel(300), 96); XCTAssertEqual(M.travel(100), 50); XCTAssertEqual(M.travel(20), 24)
        XCTAssertEqual(M.tapTravel(200), 30); XCTAssertEqual(M.tapTravel(80), 20); XCTAssertEqual(M.tapTravel(40), 16)
        XCTAssertEqual(M.fling(299), 0); XCTAssertEqual(M.fling(300), 1); XCTAssertEqual(M.fling(-450), -1)
        XCTAssertEqual(M.duration(from: 0, to: 1), 0.22, accuracy: 1e-12)
        XCTAssertEqual(M.duration(from: 0.8, to: 1), 0.22 * 0.45, accuracy: 1e-12)
        XCTAssertEqual(M.duration(from: 0.3, to: 0), 0.22 * 0.45, accuracy: 1e-12)
        XCTAssertEqual(M.duration(from: 0.7, to: 0), 0.22 * 0.7, accuracy: 1e-12)
    }

    func testTimeTileDragAndTapThroughTheSwitch() {
        var s = ChargeTimeReadings.Switch()
        s.rest(ChargeTimeReadings.LIMIT)
        // 40% of a 96 pt travel completes on the lift; a fling back returns.
        s.startDrag(); s.drag(Float(-39 / ChargeTimeTileMotion.travel(300)))
        XCTAssertEqual(s.release(0), ChargeTimeReadings.FULL)
        s.settle()
        s.startDrag(); s.drag(Float(60 / ChargeTimeTileMotion.travel(300)))
        XCTAssertEqual(s.release(ChargeTimeTileMotion.fling(-500)), ChargeTimeReadings.FULL, "flung back: it returns")
        XCTAssertEqual(s.release(ChargeTimeTileMotion.fling(-500)), ChargeTimeReadings.FULL)
    }

    func testAndroidTooltipPlacement() {
        typealias T = AndroidTooltip
        // Centred on the touch on a wide view, kept on the screen.
        XCTAssertEqual(T.left(touchX: 100, bubble: 120, anchorWidth: 200, anchorMinX: 20, visible: 0...375), 40)
        XCTAssertEqual(T.left(touchX: 190, bubble: 120, anchorWidth: 200, anchorMinX: 250, visible: 0...375), 5)
        XCTAssertEqual(T.left(touchX: 5, bubble: 120, anchorWidth: 200, anchorMinX: 10, visible: 0...375), -10)
        // A narrow view: centred on the view.
        XCTAssertEqual(T.left(touchX: 5, bubble: 60, anchorWidth: 80, anchorMinX: 100, visible: 0...375), 10)
        // Above a short view by 16 pt; below it with no room above; above the touch on a tall one.
        XCTAssertEqual(T.top(touchY: 20, bubble: 40, anchorHeight: 80, anchorMinY: 300), -56)
        XCTAssertEqual(T.top(touchY: 20, bubble: 40, anchorHeight: 80, anchorMinY: 30), 96)
        XCTAssertEqual(T.top(touchY: 60, bubble: 40, anchorHeight: 120, anchorMinY: 300), -4)
        XCTAssertEqual(T.hideAfter, 1.5)
        // The words wrap at the 256 pt message less its sides.
        XCTAssertEqual(T.textWidth(String(repeating: "Estimating ", count: 20)), 224)
    }

    /// #1043 r1 F01: the bubble is drawn inside Home's scroll view, which clips it, so it keeps to what that scroll view
    /// shows (within the window), not only to the window: below the tile when the scroll view's top leaves no room above,
    /// and inside a scroll view narrower than the window.
    func testAndroidTooltipKeepsToTheVisibleScrollFrame() {
        typealias T = AndroidTooltip
        let window = CGSize(width: 375, height: 812)
        // Home scrolled so the tile is 40 pt under the scroll view's top, which is 120 pt down the window. The scroll
        // view's bounds come in the tile's own space (GeometryProxy.bounds(of: .scrollView)).
        let tile = CGRect(x: 16, y: 160, width: 168, height: 80)
        let shown = T.visible(anchor: tile, window: window, viewport: CGRect(x: -16, y: -40, width: 375, height: 600))
        XCTAssertEqual(shown, CGRect(x: 0, y: 120, width: 375, height: 600))
        XCTAssertEqual(T.top(touchY: 20, bubble: 40, anchorHeight: 80, anchorMinY: tile.minY, visibleTop: shown.minY), 96,
                       "the window has room above, the scroll view hasn't: below")
        XCTAssertEqual(T.top(touchY: 20, bubble: 40, anchorHeight: 80, anchorMinY: 300, visibleTop: shown.minY), -56, "room above: above")
        // No scroll view, or one reaching past the window's edges: the window.
        XCTAssertEqual(T.visible(anchor: tile, window: window, viewport: nil), CGRect(origin: .zero, size: window))
        XCTAssertEqual(T.visible(anchor: CGRect(x: 16, y: 30, width: 168, height: 80), window: window,
                                 viewport: CGRect(x: -16, y: -100, width: 375, height: 900)), CGRect(origin: .zero, size: window))
        // A scroll view narrower than the window (a side pane from x 384): kept inside its sides.
        let pane = T.visible(anchor: CGRect(x: 400, y: 300, width: 200, height: 80), window: CGSize(width: 800, height: 600),
                             viewport: CGRect(x: -16, y: -300, width: 300, height: 600))
        XCTAssertEqual(pane, CGRect(x: 384, y: 0, width: 300, height: 600))
        XCTAssertEqual(T.left(touchX: 10, bubble: 120, anchorWidth: 200, anchorMinX: 400, visible: pane.minX...pane.maxX), -16)
        XCTAssertEqual(T.left(touchX: 190, bubble: 200, anchorWidth: 200, anchorMinX: 400, visible: pane.minX...pane.maxX), 84)
    }

    // MARK: the estimate tip (C10)

    func testEstimateTipLinesUpWithTheTimeTile() {
        // Beside the power tile: the right half, 8 pt gap between; stacked: the whole width (EstimateTipSlot's anchor).
        XCTAssertEqual(ChargingHero.timeColumn(width: 343, stacked: false), TimeTileColumn(leading: 175.5, width: 167.5))
        XCTAssertEqual(ChargingHero.timeColumn(width: 200, stacked: true), TimeTileColumn(leading: 0, width: 200))
    }

    func testEstimateTipPillSizes() {
        XCTAssertEqual(EstimateTipPill.target, 48)
        XCTAssertEqual(EstimateTipPill.inset, 8)
        XCTAssertEqual(EstimateTipPill.around, 14)
        XCTAssertEqual(EstimateTipPill.leading(words: true), 10)
        XCTAssertEqual(EstimateTipPill.leading(words: false), 12)
        XCTAssertEqual(EstimateTipPill.trailing, 12)
        XCTAssertEqual(EstimateTipPill.outlineAlpha(dark: true), 120)
        XCTAssertEqual(EstimateTipPill.outlineAlpha(dark: false), 110)
    }
}
