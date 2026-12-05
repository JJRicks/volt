// The sheets parity pass's look (Dec 5 2026): sheets hug their content (G03), Android's header (G04: the title bold on the
// left, a round close in a 48 pt target, none on a dialog's sheet), and the footer that never covers the words (G12).
// The rules come from iPhone 16 renders on iOS 27: a short floating sheet loses its rounded foot (25 pt) from a height
// detent, a taller one keeps the whole height, and a keyboard's inset is far taller than either.
import SwiftUI
import UIKit
import XCTest
@testable import Volt

@MainActor
final class SheetLookTests: XCTestCase {
    override func tearDown() { VoltTextScale.contentSize = .large }

    // MARK: VoltSheetFit (the hugging height and the footer)

    /// Charge limit's sheet on the iPhone 16: asked 131, got 105 with a 25 pt foot. The shortfall goes into the detent,
    /// and the footer stays pinned meanwhile (no jump into the scroll while the detent catches up).
    func testShortFloatingSheetAddsItsFoot() {
        XCTAssertFalse(VoltSheetFit.flows(wanted: 131, available: 105, safeBottom: 25, pad: 0))
        let pad = VoltSheetFit.pad(wanted: 131, available: 105, safeBottom: 25, pad: 0)
        XCTAssertEqual(pad, 26)
        // With the foot added the sheet gets what it asked for: nothing more to add, nothing flows.
        XCTAssertEqual(VoltSheetFit.pad(wanted: 131, available: 131, safeBottom: 25, pad: pad), pad)
        XCTAssertFalse(VoltSheetFit.flows(wanted: 131, available: 131, safeBottom: 25, pad: pad))
    }

    /// Forget on the iPhone 16: asked 372 and got 372 with the home indicator's 34 pt below: nothing to add.
    func testSheetThatFitsAddsNothing() {
        XCTAssertEqual(VoltSheetFit.pad(wanted: 372, available: 372, safeBottom: 34, pad: 0), 0)
        XCTAssertFalse(VoltSheetFit.flows(wanted: 372, available: 372, safeBottom: 34, pad: 0))
        // Dragged up to the full height: more room than asked, still nothing.
        XCTAssertEqual(VoltSheetFit.pad(wanted: 372, available: 740, safeBottom: 34, pad: 0), 0)
        XCTAssertFalse(VoltSheetFit.flows(wanted: 372, available: 740, safeBottom: 34, pad: 0))
    }

    /// Forget at the largest text: twice the screen. The sheet is as tall as it gets, the footer follows the words (G12),
    /// and no foot is added for it (the shortfall isn't the foot's).
    func testTallerThanTheScreenFlows() {
        XCTAssertTrue(VoltSheetFit.flows(wanted: 1478, available: 759, safeBottom: 34, pad: 0))
        XCTAssertEqual(VoltSheetFit.pad(wanted: 1478, available: 759, safeBottom: 34, pad: 0), 0)
        // Short by a little more than a foot already added can explain: flows too.
        XCTAssertTrue(VoltSheetFit.flows(wanted: 800, available: 770, safeBottom: 34, pad: 10))
    }

    /// The foot only ever grows, and never past the sheet's own bottom inset, so two sheet shapes can't take turns and a
    /// screen-high sheet can't keep growing its detent.
    func testFootIsBoundedAndOnlyGrows() {
        var pad: CGFloat = 0
        for available: CGFloat in [105, 120, 125, 131, 100, 131] {
            let next = VoltSheetFit.pad(wanted: 131, available: available, safeBottom: 25, pad: pad)
            XCTAssertGreaterThanOrEqual(next, pad)
            XCTAssertLessThanOrEqual(next, VoltSheetFit.footRoom(25))
            pad = next
        }
        // Not yet measured: nothing.
        XCTAssertEqual(VoltSheetFit.pad(wanted: 131, available: 0, safeBottom: 25, pad: 0), 0)
        XCTAssertFalse(VoltSheetFit.flows(wanted: 131, available: 0, safeBottom: 25, pad: 0))
    }

    /// Set PIN with the number pad up (a 308 pt inset): the buttons stay pinned above the keys, at any text size, and the
    /// keyboard's inset is never taken for the sheet's foot.
    func testKeyboardKeepsTheButtonsPinned() {
        XCTAssertFalse(VoltSheetFit.flows(wanted: 862, available: 485, safeBottom: 308, pad: 0))
        XCTAssertEqual(VoltSheetFit.pad(wanted: 862, available: 485, safeBottom: 308, pad: 0), 0)
        XCTAssertEqual(VoltSheetFit.pad(wanted: 317, available: 300, safeBottom: 308, pad: 0), 0)
        XCTAssertTrue(VoltSheetFit.keyboardUp(308))
        XCTAssertFalse(VoltSheetFit.keyboardUp(34))
    }

    /// The title scrolls with the words whenever the sheet is short by more than its foot, keyboard or not (the iPhone
    /// SE at AX5: a five-line title was squeezed over the words); never while the sheet fits or is only waiting for its
    /// foot.
    func testTitleScrollsOnlyWhenTight() {
        XCTAssertTrue(VoltSheetFit.tight(wanted: 1478, available: 759, safeBottom: 34, pad: 0))
        XCTAssertTrue(VoltSheetFit.tight(wanted: 862, available: 350, safeBottom: 308, pad: 0), "number pad up, AX5")
        XCTAssertFalse(VoltSheetFit.tight(wanted: 317, available: 485, safeBottom: 308, pad: 0), "number pad up, fits")
        XCTAssertFalse(VoltSheetFit.tight(wanted: 131, available: 105, safeBottom: 25, pad: 0), "waiting for its foot")
        XCTAssertFalse(VoltSheetFit.tight(wanted: 372, available: 372, safeBottom: 34, pad: 0))
        XCTAssertFalse(VoltSheetFit.tight(wanted: 372, available: 0, safeBottom: 34, pad: 0), "not yet measured")
        // Every footer that flows has its title scrolling too.
        XCTAssertTrue(VoltSheetFit.flows(wanted: 1478, available: 759, safeBottom: 34, pad: 0))
    }

    // MARK: The header (G04)

    private func header(_ title: String, close: Bool, _ size: DynamicTypeSize, width: CGFloat = 393) -> CGSize {
        VoltTextScale.contentSize = UIContentSizeCategory(size)
        let host = UIHostingController(rootView: VoltSheetHeader(title: title, close: close ? {} : nil)
            .environment(\.dynamicTypeSize, size))
        return host.sizeThatFits(in: CGSize(width: width, height: 2000))
    }

    /// The round close keeps Android's 48 pt target at default text; the title grows with the text and wraps whole
    /// (never cut) at the largest size; a dialog's sheet has no close and gives the title the room.
    func testHeaderTargetAndTitleGrowth() {
        let plain = header("Charge limit", close: true, .large)
        // The row and its edges as a typed Int sum, then the half-point tolerance (quick for Swift 6.1's type checker).
        let edges: Int = 48 + 14 + 4
        let row = CGFloat(edges)
        XCTAssertGreaterThanOrEqual(plain.height, row - 0.5, "the 48 pt row with its 14/4 pt edges")
        let big = header("Commuter didn't confirm the release", close: true, .accessibility5)
        XCTAssertGreaterThan(big.height, plain.height * 1.8, "the title grows and wraps at AX5: \(big)")
        XCTAssertLessThanOrEqual(big.width, 393.5)
        let dialog = header("Commuter didn't confirm the release", close: false, .accessibility5)
        XCTAssertLessThanOrEqual(dialog.height, big.height + 0.5, "no close: as much room or more for the title")
    }
}
