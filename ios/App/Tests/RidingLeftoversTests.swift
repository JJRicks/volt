// The parity sweep's riding leftovers (lane RB3; B.md B21, B27-B32) as pure rules against Android: the brightness
// track's notch under a finger (RidingDisplay.Track), the card colour (RidingScreen.cardColor), the alert's fade
// (Motion.alertIn), the EU banner's tint and motion (MainActivity's euBanner, Motion.reveal), the sideways label cap
// (RidingFocus.labelCap) and a moved battery's gauge and the highlight's growth (Cell.fitGauge, RidingHighlightSize).
// Nothing here waits on real time.

import SwiftUI
import UIKit
import XCTest
import VoltKit
@testable import Volt

final class RidingLeftoversTests: XCTestCase {
    private func hex(_ c: Color, _ style: UIUserInterfaceStyle) -> UInt32 {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(c).resolvedColor(with: UITraitCollection(userInterfaceStyle: style)).getRed(&r, green: &g, blue: &b, alpha: &a)
        return UInt32((r * 255).rounded()) << 16 | UInt32((g * 255).rounded()) << 8 | UInt32((b * 255).rounded())
    }

    // MARK: B21 the brightness track

    /// Track.x and Track.onTouchEvent: notches spread between 14 pt from each end; a finger picks the nearest by Java's
    /// Math.round (a half rounds up), held to the ends however far past them it goes.
    func testTheTrackPicksTheNotchUnderTheFinger() {
        let width: CGFloat = 214 // 14 + 186 + 14: the notches 18.6 pt apart
        XCTAssertEqual(RidingBrightnessTrack.x(0, width: width), 14)
        XCTAssertEqual(RidingBrightnessTrack.x(BrightnessCurve.NOTCHES, width: width), 200)
        XCTAssertEqual(RidingBrightnessTrack.x(5, width: width), 107, accuracy: 1e-9)
        for n in 0...BrightnessCurve.NOTCHES {
            XCTAssertEqual(RidingBrightnessTrack.notch(at: RidingBrightnessTrack.x(n, width: width), width: width), n, "on notch \(n)")
        }
        XCTAssertEqual(RidingBrightnessTrack.notch(at: 14 + 18.6 * 0.49, width: width), 0, "under halfway: the lower")
        XCTAssertEqual(RidingBrightnessTrack.notch(at: 14 + 18.6 * 0.5, width: width), 1, "a half rounds up (Math.round)")
        XCTAssertEqual(RidingBrightnessTrack.notch(at: 0, width: width), 0, "left of the rail: the first")
        XCTAssertEqual(RidingBrightnessTrack.notch(at: 400, width: width), BrightnessCurve.NOTCHES, "right of it: the last")
        XCTAssertEqual(RidingBrightnessTrack.notch(at: -1e12, width: width), 0, "far past the end: held, no overflow")
        XCTAssertEqual(RidingBrightnessTrack.notch(at: 1e12, width: width), BrightnessCurve.NOTCHES)
        XCTAssertEqual(RidingBrightnessTrack.notch(at: .infinity, width: width), 0, "no finite place: the first, never a crash")
        XCTAssertEqual(RidingBrightnessTrack.notch(at: 10, width: 20), 0, "a track too narrow for its rail still answers")
        XCTAssertEqual(RidingBrightnessTrack.inset, 14)
        XCTAssertEqual(RidingBrightnessTrack.half, 4, "an 8 pt rail")
    }

    // MARK: B27 Light's cards

    /// RidingScreen.cardColor(): surface in Dark, raised (#ECECE8) in Light, for the cards, chips, pill, ring track and chart.
    func testRidingCardsAreRaisedInLight() {
        XCTAssertEqual(hex(RidingColors.card, .dark), 0x1F201E, "surface in Dark")
        XCTAssertEqual(hex(RidingColors.card, .light), 0xECECE8, "raised in Light")
        XCTAssertEqual(hex(RidingColors.card, .light), hex(VoltPalette.raised, .light))
        XCTAssertEqual(hex(RidingColors.card, .dark), hex(VoltPalette.surface, .dark))
    }

    /// The card colour is the one riding mode's surfaces use: no riding view fills with the plain surface any more, and a
    /// card's corners are 20 (Cell.card) while Halo's strip keeps 18.
    func testNoRidingSurfaceUsesThePlainSurface() throws {
        let riding = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../Sources/Views/Riding").standardized
        for name in ["RidingFrameViews.swift", "RidingChips.swift", "RidingGauges.swift"] {
            let text = try String(contentsOf: riding.appendingPathComponent(name), encoding: .utf8)
            XCTAssertFalse(text.contains("fill(VoltPalette.surface)") || text.contains(".color(VoltPalette.surface)")
                           || text.contains(": VoltPalette.surface)"), name)
        }
        let frames = try String(contentsOf: riding.appendingPathComponent("RidingFrameViews.swift"), encoding: .utf8)
        XCTAssertEqual(frames.components(separatedBy: "RoundedRectangle(cornerRadius: 20).fill(RidingColors.card)").count - 1, 2, "card and chart")
        XCTAssertEqual(frames.components(separatedBy: "RoundedRectangle(cornerRadius: 18).fill(RidingColors.card)").count - 1, 1, "the strip")
    }

    // MARK: B29 the alert's fade

    /// Motion.alertIn: 150 ms on STANDARD as it arrives, nothing as it leaves; at once with Reduce Motion.
    func testTheAlertFadesUpBriefly() {
        XCTAssertEqual(RidingAlertFade.ms, 150, "Motion.ALERT_MS")
        XCTAssertNotNil(RidingAlertFade.animation(reduce: false))
        XCTAssertNil(RidingAlertFade.animation(reduce: true), "Reduce Motion: at once")
    }

    // MARK: B30 the EU banner

    /// MainActivity's euBanner: the accent at 36/255 with a 100/255 outline in Dark, 22/255 and 80/255 in Light; its glide
    /// and fade are Motion's CHANGE_MS and EXIT_MS.
    func testTheEuBannerTintAndMotionAreAndroids() {
        let dark = EuModelsBanner.tint(dark: true), light = EuModelsBanner.tint(dark: false)
        XCTAssertEqual(dark.fill, 36.0 / 255, accuracy: 1e-12)
        XCTAssertEqual(dark.outline, 100.0 / 255, accuracy: 1e-12)
        XCTAssertEqual(light.fill, 22.0 / 255, accuracy: 1e-12)
        XCTAssertEqual(light.outline, 80.0 / 255, accuracy: 1e-12)
        XCTAssertEqual(MotionTiming.CHANGE_MS, 220)
        XCTAssertEqual(MotionTiming.EXIT_MS, 150)
    }

    // MARK: B31 the sideways label cap

    /// RidingFocus.labelCap: 1.15 in a side-by-side window under 420 tall (a phone sideways), else 1.4.
    func testSidewaysLabelsCapAtOnePointOneFive() {
        XCTAssertEqual(RidingType.cap(side: true, window: CGSize(width: 852, height: 393)), CGFloat(Float(1.15)))
        XCTAssertEqual(RidingType.cap(side: true, window: CGSize(width: 956, height: 419.9)), CGFloat(Float(1.15)))
        XCTAssertEqual(RidingType.cap(side: true, window: CGSize(width: 1194, height: 420)), CGFloat(Float(1.4)), "420 tall is not short")
        XCTAssertEqual(RidingType.cap(side: false, window: CGSize(width: 393, height: 852)), CGFloat(Float(1.4)))
        XCTAssertEqual(RidingType.cap(side: false, window: CGSize(width: 852, height: 393)), CGFloat(Float(1.4)), "stacked: the usual cap")
        // At the largest text a label stops at its cap; at the default it is below both caps.
        let big = RidingType.size(15, .accessibility5, cap: 1.15)
        XCTAssertEqual(big, 15 * 1.15, accuracy: 1e-9)
        XCTAssertEqual(RidingType.size(15, .accessibility5), 15 * RidingType.LABEL_CAP, accuracy: 1e-9)
        XCTAssertEqual(RidingType.size(15, .large, cap: 1.15), RidingType.size(15, .large), "the default size is under either cap")
        XCTAssertEqual(RidingType.uiFont(.semibold, 15, .accessibility5, cap: 1.15).pointSize, 15 * 1.15, accuracy: 1e-6)
        // The chips measure with the same cap, so their fit matches what they draw.
        XCTAssertLessThan(RidingChipMeasure.height(.accessibility5, cap: 1.15), RidingChipMeasure.height(.accessibility5) + 0.001)
    }

    // MARK: B32 a moved battery's gauge and the highlight's growth

    /// Cell.onMeasure for a gauge under the number: a strip (18 + 6) or a bar (8 + 6) only where the number keeps 90% of its
    /// size alone, and never under 48 wide.
    func testAGaugeUnderTheNumberOnlyWhileTheNumberKeepsItsSize() {
        XCTAssertTrue(RidingGaugedNumber.fits(.STRIP_BELOW, maxSize: 200, unitBelow: true, box: CGSize(width: 300, height: 400)),
                      "a tall big spot: the strip")
        XCTAssertFalse(RidingGaugedNumber.fits(.STRIP_BELOW, maxSize: 200, unitBelow: true, box: CGSize(width: 600, height: 60)),
                       "a short one: the number would lose more than 10%")
        XCTAssertTrue(RidingGaugedNumber.fits(.BAR_BELOW, maxSize: 60, unitBelow: false, box: CGSize(width: 100, height: 120)))
        XCTAssertFalse(RidingGaugedNumber.fits(.BAR_BELOW, maxSize: 60, unitBelow: false, box: CGSize(width: 47, height: 400)),
                       "under 48 wide: no bar")
        XCTAssertFalse(RidingGaugedNumber.fits(.BAR_BELOW, maxSize: 60, unitBelow: false, box: CGSize(width: 100, height: 14)),
                       "no taller than the bar and its gap: none")
        XCTAssertEqual(RidingFocus.belowDp(.STRIP_BELOW), 24)
        XCTAssertEqual(RidingFocus.belowDp(.BAR_BELOW), 14)
        XCTAssertEqual(RidingFocus.gaugeFor("big"), .STRIP_BELOW)
        XCTAssertEqual(RidingFocus.gaugeFor("highlight"), .BESIDE)
        XCTAssertEqual(RidingFocus.gaugeFor(RidingFocus.BATTERY_ROW), .BESIDE)
        for spot in RidingFocus.BOTTOM_ROW { XCTAssertEqual(RidingFocus.gaugeFor(spot), .BAR_BELOW, spot) }
        // The rule reads "88%" (NumberView.referenceEms), the unit under the number adding its line.
        let beside = RidingBesideCell.referenceEms(), under = RidingBesideCell.referenceEms(unitBelow: true)
        XCTAssertGreaterThan(under.height, beside.height, "the unit's line under the number")
        XCTAssertLessThan(under.width, beside.width, "the unit no longer beside it")
    }

    /// Meter: its share of 100, none for no reading.
    func testTheMeterFillsToItsShare() {
        XCTAssertEqual(RidingMeter.share(64), 0.64, accuracy: 1e-6)
        XCTAssertEqual(RidingMeter.share(.nan), 0)
        XCTAssertEqual(RidingMeter.share(140), 1, accuracy: 1e-6)
        XCTAssertEqual(RidingFocus.BAR_HEIGHT_DP, 8)
    }

    /// NumberView.top: the highlight grows into spare room up to the size its widest sample fits, never past 1.3 times its
    /// own nor the big number's; with no samples, or no spare room, it keeps its own size.
    func testTheHighlightGrowsIntoSpareRoom() {
        var speed = RidingShown()
        speed.main = "888"; speed.fraction = ".8"; speed.suffix = "mph"
        let grow = RidingGrow(samples: [speed], cap: 200)
        XCTAssertEqual(RidingNumberView.top(nil, maxSize: 84, unitBelow: false, box: CGSize(width: 900, height: 900)), 84, "no growth")
        XCTAssertEqual(RidingNumberView.top(RidingGrow(samples: [], cap: 200), maxSize: 84, unitBelow: false, box: CGSize(width: 900, height: 900)), 84)
        XCTAssertEqual(RidingNumberView.top(grow, maxSize: 84, unitBelow: false, box: CGSize(width: 900, height: 900)), 84 * 1.3, accuracy: 1e-3,
                       "all the room it likes: 1.3 times")
        XCTAssertEqual(RidingNumberView.top(RidingGrow(samples: [speed], cap: 90), maxSize: 84, unitBelow: false,
                                            box: CGSize(width: 900, height: 900)), 90, accuracy: 1e-3, "never past the big number")
        XCTAssertEqual(RidingNumberView.top(grow, maxSize: 84, unitBelow: false, box: CGSize(width: 200, height: 60)), 84, "no spare room")
        let per = RidingNumberView.perPoint([speed], unitBelow: false)
        let room = CGFloat(Float(84 * 1.15) * Float(per.width)) + 2
        let grown = RidingNumberView.top(grow, maxSize: 84, unitBelow: false, box: CGSize(width: room, height: 900))
        XCTAssertGreaterThan(grown, 84)
        XCTAssertLessThan(grown, 84 * 1.3, "as far as the widest sample fits")
        // A grown number is measured with figures of one width asked of its font (the "tnum" feature), the unit as it is.
        let tabular = RidingNumberView.fonts(100, unitBelow: false, tabular: true)
        let features = tabular.big.fontDescriptor.object(forKey: .featureSettings) as? [[UIFontDescriptor.FeatureKey: Int]]
        XCTAssertEqual(features?.first?[.type], kNumberSpacingType)
        XCTAssertEqual(features?.first?[.selector], kMonospacedNumbersSelector)
        XCTAssertNil(tabular.small.fontDescriptor.object(forKey: .featureSettings))
    }
}
