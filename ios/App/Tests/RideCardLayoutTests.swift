// Lane P3's sizes and colours against Android's: the Ride page's tiles (RidesScreen.rideTile: 80 dp at least, 24 dp
// glyph, 12 / 14 dp inside, the name 10 dp below), the live card's gradient tint (styleActiveCard's blend), Android's
// orange on the ride pages, and riding mode's disc glyph sizes; measured as laid out where it is a size.

import SwiftUI
import XCTest
import VoltKit
@testable import Volt

@MainActor
final class RideCardLayoutTests: XCTestCase {
    private func height<V: View>(_ view: V, width: CGFloat) -> CGFloat {
        let host = UIHostingController(rootView: view.fixedSize(horizontal: false, vertical: true))
        return host.sizeThatFits(in: CGSize(width: width, height: 1000)).height
    }

    func testRecordTileAsLaidOut() {
        // A half-width tile on a 375, 393 and 440 pt phone (18 dp page sides, 8 dp between the tiles): 14 + 24 + 10 +
        // one 15 sp line + 14, so a little over Android's 80 dp minimum, as Android's is.
        for phone: CGFloat in [375, 393, 440] {
            let half = (phone - 36 - 8) / 2
            let tile = height(RecordTile(look: .start, storage: true, ready: true, tap: {}), width: half)
            XCTAssertGreaterThanOrEqual(tile, 80, "at \(phone)")
            XCTAssertLessThanOrEqual(tile, 92, "one line of name at \(phone)")
        }
        XCTAssertEqual(RideTile<EmptyView>.padDp, 12, "RideRecordTile.PAD_DP")
    }

    /// #885 r1 F04: the Record tile's name follows the narrow label ladder. A word wider than the tile ("Telefonsensoren",
    /// German's saving label at 140% on a 344 pt phone) is never broken inside: the tile falls to its glyph alone (the
    /// spoken label keeps the words). Words that fit wrap between them.
    func testATileNameNeverBreaksInsideAWord() {
        let room: CGFloat = 90
        let ink = Color.primary
        let longWord = RideTileNames(names: ["Telefonsensoren werden gespeichert"], ink: ink)
        XCTAssertEqual(height(longWord, width: room), 0, accuracy: 0.5, "glyph alone: no line breaks inside the word")
        let shortWords = RideTileNames(names: ["Saving phone sensors"], ink: ink)
        XCTAssertGreaterThan(height(shortWords, width: room), height(RideTileNames(names: ["Saving"], ink: ink), width: room),
                             "wrapped between words, on more than one line")
        XCTAssertGreaterThan(height(RideTileNames(names: ["Record ride", "Record"], ink: ink), width: 160), 0)
    }

    func testLiveCardTintIsAndroidsBlend() {
        // blend(surface, accent, .14) in dark and .07 in light, each channel truncated as Java's (int) cast does.
        XCTAssertEqual(LiveCardBackground.blend(0x1F201E, 0xE32B2F, 0.14), 0x3A2120)
        XCTAssertEqual(LiveCardBackground.blend(0xFFFFFF, 0xD3252A, 0.07), 0xFBEFF0)
        XCTAssertEqual(LiveCardBackground.blend(0x123456, 0xABCDEF, 0), 0x123456)
        XCTAssertEqual(LiveCardBackground.blend(0x123456, 0xABCDEF, 1), 0xABCDEF)
    }

    func testRidePagesUseAndroidsOrange() {
        for (style, hex) in [(UIUserInterfaceStyle.light, 0xA8650F), (.dark, 0xE8A23A)] {
            let traits = UITraitCollection(userInterfaceStyle: style)
            let ride = UIColor(RideColors.orange).resolvedColor(with: traits)
            XCTAssertEqual(ride, UIColor(hex: UInt32(hex)).resolvedColor(with: traits), "\(style.rawValue)")
        }
    }

    func testLiveChartBreaksAfterThreeAndAHalfSeconds() {
        // ChartView: live mode breaks the line where two points are more than 3.5 s apart; history mode only at marked gaps.
        let points = [StatsChartPoint(wallMs: 0, value: 1, gapBefore: false), StatsChartPoint(wallMs: 3500, value: 2, gapBefore: false),
                      StatsChartPoint(wallMs: 7001, value: 3, gapBefore: false), StatsChartPoint(wallMs: 8000, value: 4, gapBefore: true)]
        XCTAssertEqual(points.indices.map { DataChartCanvas.breaks(points, $0, live: true) }, [true, false, true, true])
        XCTAssertEqual(points.indices.map { DataChartCanvas.breaks(points, $0, live: false) }, [true, false, false, true])
    }

    func testLiveChartAsLaidOut() {
        // The chips (48 dp choices in a 4 dp track: 56) over ChartView's 180 dp, at every width.
        for phone: CGFloat in [375, 393, 440] {
            let chart = height(RideLiveChartView(trend: [], units: "mi"), width: phone - 36 - 32)
            XCTAssertEqual(chart, 56 + 180, accuracy: 1, "at \(phone)")
        }
        XCTAssertEqual(RideLiveChartView.color("voltage_v"), RideColors.blue)
        XCTAssertEqual(RideLiveChartView.color("speed_kmh"), RideColors.orange)
        XCTAssertEqual(RideLiveChartView.color("power_w"), VoltPalette.accent)
        XCTAssertEqual(RideLiveChartView.color("battery_percent"), VoltPalette.accent)
    }

    func testRidingDiscGlyphSizes() {
        // RidingScreen: back 26 dp, tune 24 dp; RidingNight.Moon 26 dp; RidingDisplay.Sign 24 dp.
        XCTAssertEqual(RidingDiscGlyph.back.size, 26)
        XCTAssertEqual(RidingDiscGlyph.tune.size, 24)
        XCTAssertEqual(RidingDiscGlyph.moon(filled: true).size, 26)
        XCTAssertEqual(RidingDiscGlyph.sign(plus: false).size, 24)
    }
}
