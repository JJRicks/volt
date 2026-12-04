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

    func testRidingDiscGlyphSizes() {
        // RidingScreen: back 26 dp, tune 24 dp; RidingNight.Moon 26 dp; RidingDisplay.Sign 24 dp.
        XCTAssertEqual(RidingDiscGlyph.back.size, 26)
        XCTAssertEqual(RidingDiscGlyph.tune.size, 24)
        XCTAssertEqual(RidingDiscGlyph.moon(filled: true).size, 26)
        XCTAssertEqual(RidingDiscGlyph.sign(plus: false).size, 24)
    }
}
