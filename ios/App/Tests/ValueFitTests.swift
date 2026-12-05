// Widgets Home's fitting rules that need no window: the Trip card's columns (IconReadingStrip.STATS), the scooter
// card's arrangement and the card title's ladder. What they draw is checked in ValueFitRenderTests.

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

    /// DashboardScreen.arrangeScooter: no photo below 152 pt (times the text size); the photo at most 45% of the card
    /// and never below 36 pt; two columns of readings where more than two have 180 pt beside it.
    func testScooterArrangement() {
        let half = ScooterWidget.arrangement(width: 137, textScale: 1, count: 2)
        XCTAssertNil(half.photoWidth, "a half card at 375 pt: the readings take the card")
        XCTAssertEqual(half.columns, 1)
        XCTAssertEqual(ScooterWidget.arrangement(width: 152, textScale: 1, count: 2).photoWidth, 36)
        XCTAssertEqual(ScooterWidget.arrangement(width: 315, textScale: 1, count: 2).photoWidth, 142, "45% of the card")
        XCTAssertEqual(ScooterWidget.arrangement(width: 315, textScale: 1, count: 2).columns, 1, "two readings: one column")
        XCTAssertEqual(ScooterWidget.arrangement(width: 376, textScale: 1, count: 4).columns, 2, "180 pt beside the photo")
        XCTAssertEqual(ScooterWidget.arrangement(width: 315, textScale: 1, count: 4).columns, 1)
        XCTAssertNil(ScooterWidget.arrangement(width: 315, textScale: 2.1, count: 2).photoWidth, "largest text: no photo")
    }

    /// The title's ladder is its words, then the type's icon (no smaller type): the icon is the palette's.
    func testTitleFallsToTheTypesIcon() {
        XCTAssertEqual(WidgetsPaletteSheet.icon("charging"), "bolt")
        XCTAssertEqual(WidgetsPaletteSheet.icon("trip"), "rides")
        XCTAssertEqual(WordWrapText.longestWord("Charging power"), "Charging")
    }
}
