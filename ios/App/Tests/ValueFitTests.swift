// Widgets Home's fitting rules that need no window: the Trip card's columns (IconReadingStrip.STATS) and the card
// title's size ladder. What they draw is checked in ValueFitRenderTests.

import XCTest
@testable import Volt

final class ValueFitTests: XCTestCase {
    /// IconReadingStrip.onMeasure (STATS): cells of 92 pt times the text size, at most three, never more than the
    /// readings, and four readings two by two rather than three over one.
    func testTripColumns() {
        XCTAssertEqual(TripWidget.columns(width: 343, textScale: 1, count: 5), 3, "a full-width card: three")
        XCTAssertEqual(TripWidget.columns(width: 276, textScale: 1, count: 5), 3, "exactly three cells")
        XCTAssertEqual(TripWidget.columns(width: 275, textScale: 1, count: 5), 2)
        XCTAssertEqual(TripWidget.columns(width: 165, textScale: 1, count: 5), 1, "a half card at 375 pt: one")
        XCTAssertEqual(TripWidget.columns(width: 184, textScale: 1, count: 5), 2)
        XCTAssertEqual(TripWidget.columns(width: 343, textScale: 2, count: 5), 1, "twice the text: cells twice as wide")
        XCTAssertEqual(TripWidget.columns(width: 404, textScale: 2, count: 5), 2)
        XCTAssertEqual(TripWidget.columns(width: 343, textScale: 1, count: 4), 2, "four readings: two by two")
        XCTAssertEqual(TripWidget.columns(width: 343, textScale: 1, count: 2), 2, "no more columns than readings")
        XCTAssertEqual(TripWidget.columns(width: 0, textScale: 1, count: 5), 1, "not yet measured: one")
    }

    /// The title steps down only where a word is wider than the card: 13, then 11.5, then 10 pt.
    func testTitleSizes() {
        XCTAssertEqual(WidgetCardTitle.sizes, [13, 11.5, 10])
        XCTAssertEqual(WordWrapText.longestWord("Charging power"), "Charging")
    }
}
