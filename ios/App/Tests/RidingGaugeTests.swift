// Riding mode's gauges against Android's RidingScreen (PowerBar, Ring, Segments, TraceView, divider, halo): the geometry
// each draws, pinned to Android's dp values, and how a gauge is fed its readings (PowerBar.set, Ring.show) through the
// GaugeSmoother glide, with Reduce Motion's instant change. Every time here is given; nothing waits on real time.

import SwiftUI
import UIKit
import XCTest
import VoltKit
@testable import Volt

final class RidingGaugeTests: XCTestCase {

    // MARK: the power bar (PowerBar.onDraw)

    func testPowerBarPillTicksZeroLineAndPeak() {
        let size = CGSize(width: 44, height: 400)
        let g = RidingPowerBar.geometry(size, zeroY: 300, present: true, value: 500, direction: .DRAW, drawW: 1000, regenW: 500, peakW: 800)
        XCTAssertEqual(g.radius, 22, "a pill: corners half the width")
        XCTAssertEqual(g.zero, 300, "the zero line where the watt number's digits are")
        XCTAssertEqual(g.ticks.count, 8, "7 ticks above the zero line and 1 below")
        for i in 1..<8 {
            let t = g.ticks[i - 1]
            XCTAssertEqual(t.midY, 300 - CGFloat(i) * (300 - 22) / 8, accuracy: 1e-9, "tick \(i) at an eighth of zero..radius")
            XCTAssertEqual(t.minX, 44 * 0.22, accuracy: 1e-9)
            XCTAssertEqual(t.maxX, 44 * 0.78, accuracy: 1e-9)
            XCTAssertEqual(t.height, 1.5, "1.5 dp")
        }
        XCTAssertEqual(g.ticks[7].midY, 350, "the tick below sits halfway from zero to the bottom")
        XCTAssertEqual(g.zeroLine, CGRect(x: 0, y: 299.25, width: 44, height: 1.5), "the zero line across the bar, 1.5 dp")
        XCTAssertEqual(g.fill, CGRect(x: 3, y: 151.5, width: 38, height: 148.5), "draw fills from zero up, 3 dp inset, to its share of zero..inset")
        XCTAssertEqual(g.fillRadius, 19, "the fill's corners: the pill's less the inset")
        XCTAssertNil(g.stale)
        let peak = try! XCTUnwrap(g.peak)
        XCTAssertEqual(peak.midY, 300 - 297 * 0.8, accuracy: 1e-9, "the peak-draw tick at the ride's highest draw")
        XCTAssertEqual(peak.height, 3, "3 dp")
        XCTAssertEqual(peak.minX, -1)
        XCTAssertEqual(peak.width, 46, "across the bar, 1 dp past each side")
    }

    func testPowerBarRegenStaleFallbackAndHairlineFill() {
        let size = CGSize(width: 44, height: 400)
        let regen = RidingPowerBar.geometry(size, zeroY: 300, present: true, value: -250, direction: .REGEN, drawW: 1000, regenW: 500, peakW: 0)
        XCTAssertEqual(regen.fill, CGRect(x: 3, y: 300, width: 38, height: 48.5), "regen fills down from zero to its share of zero..bottom inset")
        XCTAssertNil(regen.peak, "no peak tick before any draw")
        XCTAssertEqual(RidingPowerBar.fill(watts: -250, direction: .REGEN), .regen)
        XCTAssertEqual(RidingPowerBar.fill(watts: -250, direction: .REGEN_INFERRED), .unknown, "inferred regen keeps the side, not the colour")
        let stale = RidingPowerBar.geometry(size, zeroY: 300, present: false, value: 0, direction: .DRAW, drawW: 1000, regenW: 500, peakW: 640)
        XCTAssertEqual(stale.stale, CGRect(x: 3, y: 294, width: 38, height: 12), "no reading: an outline at zero")
        XCTAssertNil(stale.fill)
        XCTAssertNotNil(stale.peak, "the ride's peak stays marked")
        for zeroY: CGFloat? in [nil, 0, 400, 500] {
            let g = RidingPowerBar.geometry(size, zeroY: zeroY, present: true, value: 100, direction: .DRAW, drawW: 1000, regenW: 500, peakW: 0)
            XCTAssertEqual(g.zero, 356, "before the readout is laid out (or off the bar): h x .89, \(String(describing: zeroY))")
        }
        let hairline = RidingPowerBar.geometry(size, zeroY: 300, present: true, value: 2, direction: .DRAW, drawW: 1000, regenW: 500, peakW: 0)
        XCTAssertNil(hairline.fill, "under 1 pt of fill draws nothing")
        let over = RidingPowerBar.geometry(size, zeroY: 300, present: true, value: 5000, direction: .DRAW, drawW: 1000, regenW: 500, peakW: 9000)
        XCTAssertEqual(over.fill?.minY, 3, "past the scale the fill stops at the inset")
        XCTAssertEqual(over.peak?.midY, 3)
    }

    func testPowerBarColoursAreAndroids() {
        XCTAssertEqual(RidingGaugeColors.lighter(0xE32B2F), 0xFF7175, "PowerBar.lighter(accent), Dark")
        XCTAssertEqual(RidingGaugeColors.lighter(0xD3252A), 0xFB6B70, "PowerBar.lighter(accent), Light")
        let dark = UITraitCollection(userInterfaceStyle: .dark), light = UITraitCollection(userInterfaceStyle: .light)
        func hex(_ c: Color, _ t: UITraitCollection) -> UInt32 {
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            UIColor(c).resolvedColor(with: t).getRed(&r, green: &g, blue: &b, alpha: &a)
            return UInt32((r * 255).rounded()) << 16 | UInt32((g * 255).rounded()) << 8 | UInt32((b * 255).rounded())
        }
        XCTAssertEqual(hex(RidingGaugeColors.barTrack, dark), 0x1F201E, "the pill: surface in Dark")
        XCTAssertEqual(hex(RidingGaugeColors.barTrack, light), 0xECECE8, "raised in Light")
        XCTAssertEqual(hex(RidingGaugeColors.accentDeep, dark), 0xB81B22)
        XCTAssertEqual(hex(RidingGaugeColors.accentDeep, light), 0xA8161C)
        XCTAssertEqual(hex(RidingGaugeColors.segmentOff, dark), 0x2A2B28, "an unlit segment: raised in Dark")
        XCTAssertEqual(hex(RidingGaugeColors.segmentOff, light), 0xDADAD5, "outline in Light")
    }

    /// The zero line sits on the watt number's digits: NumberView.baselineY, its baseline (cap + 2) less half its cap.
    func testTheZeroLineIsTheWattDigitsMiddle() {
        var shown = RidingShown()
        shown.main = "640"; shown.suffix = " W"
        let box = CGSize(width: 180, height: 90)
        let size = RidingNumberView.fit(shown, maxSize: 64, unitBelow: false, in: box)
        let cap = RidingNumberView.cap(RidingNumberView.fonts(size, unitBelow: false).big)
        XCTAssertEqual(RidingPowerBar.digitsMiddle(shown, maxSize: 64, box: box), 2 + cap / 2, accuracy: 1e-9)
        XCTAssertGreaterThan(cap, 30, "a 64 pt number's digits")
        XCTAssertEqual(RidingPowerBar.digitsMiddle(RidingShown(), maxSize: 64, box: box), 45, "nothing drawn: the box's middle")
    }

    // MARK: Halo's ring (Ring.onDraw)

    func testRingTicksMaxTickAndAverageDot() {
        let g = RidingRing.geometry(CGSize(width: 300, height: 300), maxShare: 0.5, averageShare: 0.25)
        XCTAssertEqual(g.stroke, 19.5, accuracy: 1e-9, "the stroke .065 of the ring")
        XCTAssertEqual(g.radius, 130.5, accuracy: 1e-9)
        XCTAssertEqual(g.ticks.count, 7, "a tick at each sixth of the sweep, both ends included")
        let first = g.ticks[0]
        let r1 = 130.5 - 19.5 * 1.25, r2 = r1 - 19.5 * 0.55
        XCTAssertEqual(first.from.x, 150 + CGFloat(cos(135 * Double.pi / 180)) * r1, accuracy: 1e-9, "inside the track, from 1.25 strokes in")
        XCTAssertEqual(first.to.y, 150 + CGFloat(sin(135 * Double.pi / 180)) * r2, accuracy: 1e-9, ".55 of a stroke long")
        XCTAssertEqual(g.ticks[3].from.x, 150, accuracy: 1e-9, "the middle tick at the top")
        let max = try! XCTUnwrap(g.maxTick)
        XCTAssertEqual(max.from.x, 150, accuracy: 1e-9, "half the scale is the top of the ring")
        XCTAssertEqual(max.from.y, 150 - (130.5 + 19.5 * 0.85), accuracy: 1e-9, "the max tick across the track, .85 stroke each side")
        XCTAssertEqual(max.to.y, 150 - (130.5 - 19.5 * 0.85), accuracy: 1e-9)
        XCTAssertEqual(RidingRing.MAX_WIDTH, 3, "3 dp")
        XCTAssertEqual(RidingRing.TICK_WIDTH, 2, "2 dp")
        let dot = try! XCTUnwrap(g.averageDot)
        XCTAssertEqual(dot.width, 19.5 * 0.4, accuracy: 1e-9, "the average dot's radius .2 stroke")
        let a = Double(RidingFrames.ringAngle(0.25)) * .pi / 180
        XCTAssertEqual(dot.midX, 150 + CGFloat(cos(a)) * 130.5, accuracy: 1e-9, "on the track at the average's share")
        let none = RidingRing.geometry(CGSize(width: 300, height: 200), maxShare: -1, averageShare: -1)
        XCTAssertNil(none.maxTick); XCTAssertNil(none.averageDot)
        XCTAssertEqual(none.center, CGPoint(x: 150, y: 100), "centred in a wide box")
    }

    // MARK: Focus (Segments, Cell.addBeside, divider)

    func testSegmentsGapsAndCorners() {
        let wide = RidingSegments.layout(CGSize(width: 200, height: 34))
        XCTAssertEqual(wide.rects.count, 10)
        XCTAssertEqual(wide.rects[0].width, 15.5, accuracy: 1e-9, "ten segments 5 dp apart")
        XCTAssertEqual(wide.rects[1].minX - wide.rects[0].maxX, 5, accuracy: 1e-9)
        XCTAssertEqual(wide.rects[9].maxX, 200, accuracy: 1e-9)
        XCTAssertEqual(wide.radius, 6, "corners 6 dp")
        let narrow = RidingSegments.layout(CGSize(width: 80, height: 34))
        XCTAssertEqual(narrow.radius, 1.75, accuracy: 1e-9, "or half a narrow segment")
        XCTAssertTrue(RidingSegments.layout(CGSize(width: 40, height: 34)).rects.isEmpty, "no room: none")
    }

    func testSegmentsBesideTheNumberOnlyWhileItKeeps60() {
        XCTAssertEqual(RidingBesideCell.numberWidth(300), (300 - 14) / (1 + CGFloat(RidingFocus.SEGMENTS_WEIGHT)), accuracy: 1e-9, "the number weight 1, the segments 1.15, 14 apart")
        var battery = RidingShown()
        battery.main = "64"; battery.suffix = "%"; battery.percent = 64
        // Measured on "88%" (NumberView.referenceEms), never on the value on show (RB3).
        let ems = RidingBesideCell.referenceEms()
        XCTAssertGreaterThan(ems.width, 0.5); XCTAssertGreaterThan(ems.height, 0.4)
        // The narrowest line that keeps the number at 60 pt, by Android's rule, and either side of it.
        let edge = CGFloat(60 * ems.width * 2.15 + 14)
        XCTAssertTrue(RidingBesideCell.fits(battery, maxSize: 84, line: CGSize(width: edge + 1, height: 60)), "the number keeps 60: segments")
        XCTAssertFalse(RidingBesideCell.fits(battery, maxSize: 84, line: CGSize(width: edge - 1, height: 60)), "under 60: the segments go")
        XCTAssertFalse(RidingBesideCell.fits(battery, maxSize: 84, line: CGSize(width: 400, height: 25)), "a line under 26 tall: none")
        XCTAssertEqual(RidingFocus.SEGMENTS_HEIGHT_DP, 34)
        XCTAssertEqual(RidingFocus.BESIDE_GAP_DP, 14)
        XCTAssertEqual(RidingFocus.SEGMENTS_WEIGHT, 1.15, "Android's float weight")
    }

    func testDividersHalosGapsAndTracesChart() {
        XCTAssertEqual(RidingDivider.ABOVE, 6, "RidingScreen.divider: 6 dp above")
        XCTAssertEqual(RidingDivider.BELOW, 8, "and 8 below")
        XCTAssertEqual([RidingHalo.Gap.range, RidingHalo.Gap.tiles, RidingHalo.Gap.strip, RidingHalo.Gap.power, RidingHalo.Gap.chips], [0, 8, 10, 10, 8],
                       "Halo upright: ring→range 0, tiles 8, strip 10, power 10, chips 8")
        XCTAssertEqual([RidingHalo.Gap.middle, RidingHalo.Gap.readings], [12, 16], "Halo sideways: 12 and 16")
        XCTAssertTrue(RidingHalo.sideSizes(short: true) == (40, 64, 52), "a short sideways window: strip 40, range 64, tiles 52")
        XCTAssertTrue(RidingHalo.sideSizes(short: false) == (48, 96, 84))
        XCTAssertEqual(RidingChart.TEXT_SIZE, 14, "the key and time axis at 14")
        XCTAssertEqual(RidingChart.HEAD_GAP, 6, "the chart 6 under Trace's head")
        XCTAssertEqual(RidingChart.LONE_RADIUS, 2.5, "a lone point 5 dp across")
        XCTAssertEqual(RidingChart.NOW_RADIUS, 5, "the newest speed's dot, 5 dp radius")
    }

    /// RidingWeights' gaps are LinearLayout margins: outside the weights, a child's own gap in place of the spacing.
    @MainActor
    func testWeightsTakeEachChildsGapOutsideTheWeights() {
        final class Frames { var y: [Int: CGRect] = [:] }
        let frames = Frames()
        func probe(_ i: Int) -> some View {
            Color.clear.onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { frames.y[i] = $0 }
        }
        let stack = RidingWeights(spacing: 8) {
            probe(0).ridingWeight(1)
            probe(1).ridingWeight(1).ridingGap(0)
            probe(2).ridingWeight(2).ridingGap(10)
        }
        .frame(width: 100, height: 410)
        let host = UIHostingController(rootView: stack)
        host.safeAreaRegions = []
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 100, height: 410))
        window.rootViewController = host
        window.makeKeyAndVisible()
        host.view.frame = window.bounds
        host.view.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        XCTAssertEqual(frames.y[0]?.height ?? 0, 100, accuracy: 0.5, "400 after the gaps, shared 1:1:2")
        XCTAssertEqual((frames.y[1]?.minY ?? 0) - (frames.y[0]?.maxY ?? 0), 0, accuracy: 0.5, "a gap of 0")
        XCTAssertEqual((frames.y[2]?.minY ?? 0) - (frames.y[1]?.maxY ?? 0), 10, accuracy: 0.5, "a gap of 10")
        XCTAssertEqual(frames.y[2]?.height ?? 0, 200, accuracy: 0.5)
        window.isHidden = true
    }

    // MARK: the glide (PowerBar.set, Ring.show)

    private func power(_ watts: Double?, at sample: Int64?, interval: Int64 = 2000) -> GaugeInput {
        GaugeInput(present: watts != nil, value: watts ?? 0, sampleMs: sample, intervalMs: interval, follows: true)
    }

    func testTheBarSnapsToItsFirstReadingThenGlidesNeverPastTheLatest() {
        let glide = GaugeGlide(tolerance: 1)
        glide.feed(power(400, at: 1000), now: 1010, reduceMotion: false)
        XCTAssertEqual(glide.value(1010), 400, "the first reading snaps")
        XCTAssertTrue(glide.settled(1010))
        glide.feed(power(800, at: 3000), now: 3010, reduceMotion: false)
        XCTAssertEqual(glide.value(3010), 400, "a new reading glides from where the bar was")
        XCTAssertFalse(glide.settled(3010), "and the frames run")
        var previous = 400.0
        for t in stride(from: Int64(3010), through: 6000, by: 16) {
            let v = glide.value(t)
            XCTAssertTrue(v >= previous - 1e-9 && v <= 800 + 1e-9, "never ahead of the latest reading, at \(t): \(v)")
            previous = v
        }
        XCTAssertGreaterThan(glide.value(3010 + 1200), 0.95 * 400 + 400 - 1, "95 % of the step by 0.6 x the 2 s interval")
        XCTAssertTrue(glide.settled(7000), "then it stops")
    }

    func testTheBarFollowsASignCorrectionAndARepeatChangesNothing() {
        let glide = GaugeGlide(tolerance: 1)
        glide.feed(power(600, at: 2000), now: 2010, reduceMotion: false)
        glide.feed(power(600, at: 2000), now: 2050, reduceMotion: false)
        XCTAssertEqual(glide.value(2050), 600, "the same reading again changes nothing")
        glide.feed(power(-600, at: 2000), now: 2080, reduceMotion: false)
        XCTAssertEqual(glide.smoother.target, -600, "a 0x79 correction of the same sample moves the bar")
        XCTAssertEqual(glide.value(2080), 0, "from the zero line: never draw while the reading is regen")
        XCTAssertLessThan(glide.value(2100), 0)
        glide.feed(power(nil, at: nil), now: 2200, reduceMotion: false)
        XCTAssertEqual(glide.value(2200), 0, "no reading: empty at once")
        XCTAssertTrue(glide.settled(2200), "with nothing to animate")
    }

    func testReduceMotionShowsEachReadingAtOnce() {
        let glide = GaugeGlide(tolerance: 1)
        glide.feed(power(400, at: 1000), now: 1010, reduceMotion: true)
        glide.feed(power(900, at: 3000), now: 3010, reduceMotion: true)
        XCTAssertEqual(glide.value(3010), 900, "Reduce Motion: the reading at once, as Android's gauges with animations off")
        XCTAssertTrue(glide.settled(3010))
        glide.feed(power(-200, at: 5000), now: 5010, reduceMotion: true)
        XCTAssertEqual(glide.value(5010), -200)
    }

    func testTheRingRetargetsOnlyOnANewSample() {
        let glide = GaugeGlide(tolerance: 0.002)
        func speed(_ share: Double, _ sample: Int64?) -> GaugeInput {
            GaugeInput(present: true, value: share, sampleMs: sample, intervalMs: 1000, follows: false)
        }
        glide.feed(speed(0.5, 1000), now: 1000, reduceMotion: false)
        XCTAssertEqual(glide.value(1000), 0.5, "the first reading snaps")
        glide.feed(speed(0.4, 1000), now: 1300, reduceMotion: false)
        XCTAssertEqual(glide.smoother.target, 0.5, "the scale grew under the same sample: the target waits for the next one (Ring.show)")
        glide.feed(speed(0.7, 2000), now: 2000, reduceMotion: false)
        XCTAssertEqual(glide.smoother.target, 0.7, "a new sample glides there")
        XCTAssertLessThan(glide.value(2100), 0.7)
        XCTAssertEqual(glide.value(4000), 0.7, accuracy: 0.002)
        let none = GaugeGlide(tolerance: 0.002)
        none.feed(speed(0.3, nil), now: 0, reduceMotion: false)
        XCTAssertEqual(none.value(0), 0.3, "no sample: the share at once")
        none.feed(GaugeInput(present: false, value: 0, sampleMs: nil, intervalMs: 1000, follows: false), now: 10, reduceMotion: false)
        XCTAssertEqual(none.value(10), 0, "the speed gone: empty")
        // Regen power on the ring: followed as a negative share, so a change of sign restarts from empty.
        let ring = GaugeGlide(tolerance: 0.002)
        ring.feed(GaugeInput(present: true, value: 0.6, sampleMs: 1000, intervalMs: 2000, follows: true), now: 1000, reduceMotion: false)
        ring.feed(GaugeInput(present: true, value: -0.3, sampleMs: 3000, intervalMs: 2000, follows: true), now: 3000, reduceMotion: false)
        XCTAssertEqual(ring.value(3000), 0, "a brake empties the ring first")
        XCTAssertLessThan(ring.value(3100), 0)
        XCTAssertGreaterThanOrEqual(ring.value(3100), -0.3)
    }
}
