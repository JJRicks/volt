// Widgets Home's fitting rules that need no window: the Trip card's columns (IconReadingStrip.STATS), the scooter
// card's arrangement, the card title's ladder and
// the age footer's ticks. What they draw is checked in ValueFitRenderTests.

import SwiftUI
import UIKit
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

    /// The footer's ticks: each minute of the reading's age from the latest at or before the first date, and the
    /// midnight between two of them (#884 r1).
    func testFooterTicksAtMidnight() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Boise")!
        let midnight = calendar.date(from: DateComponents(year: 2026, month: 12, day: 5))!
        let start = midnight.addingTimeInterval(-3 * 3600 - 25)  // the reading: 3 h 0 min 25 s before midnight
        let from = midnight.addingTimeInterval(-90)
        let ticks = Array(WidgetFooterSchedule(start: start, calendar: calendar).entries(from: from, mode: .normal).prefix(4))
        XCTAssertEqual(ticks, [midnight.addingTimeInterval(-145), midnight.addingTimeInterval(-85),
                               midnight.addingTimeInterval(-25), midnight], "the reading's minutes, then midnight between them")
    }

    /// #900 r1: a long custom title whose words fit a narrow card keeps two lines (ending in "…"), at the default size:
    /// on a note (no type icon to fall to) and on a card that has one. A 2-column card in a 5-column grid at 375 pt
    /// leaves about 104 pt for it.
    @MainActor
    func testALongTitleKeepsTwoLinesOnANarrowCard() {
        let title = "Weekly charging checklist for the commute"
        for icon in [nil, "list"] as [String?] {
            let host = UIHostingController(rootView: WidgetCardTitle(text: title, icon: icon).environment(\.dynamicTypeSize, .large))
            let size = host.sizeThatFits(in: CGSize(width: 104, height: 1_000))
            XCTAssertGreaterThan(size.height, 26, "two lines of 13 pt, not empty or the icon alone (icon \(icon ?? "none"))")
            XCTAssertLessThan(size.height, 50, "no third line")
        }
    }

    /// #900 r1: the range line's floor is 10 pt times the text size in absolute terms.
    func testRangeLineFloorIsAbsolute() {
        XCTAssertEqual(BatteryCellLook.rangeLineFloor(lineSize: 12, textScale: 1), 10.0 / 12, accuracy: 0.0001)
        XCTAssertEqual(BatteryCellLook.rangeLineFloor(lineSize: 10, textScale: 1), 1, "already fitted down to 10 pt: no smaller")
        XCTAssertEqual(BatteryCellLook.rangeLineFloor(lineSize: 30, textScale: 2.5), 25.0 / 30, accuracy: 0.0001)
    }

    /// The title's ladder is its words, then the type's icon (no smaller type): the icon is the palette's.
    func testTitleFallsToTheTypesIcon() {
        XCTAssertEqual(WidgetsPaletteSheet.icon("charging"), "bolt")
        XCTAssertEqual(WidgetsPaletteSheet.icon("trip"), "rides")
        XCTAssertEqual(WordWrapText.longestWord("Charging power"), "Charging")
    }
}
