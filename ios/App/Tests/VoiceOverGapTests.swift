// What VoiceOver hears where Android's TalkBack has its own words (setContentDescription / setStateDescription), for
// the screens added since the dashboard pass: riding mode's trace chart, the Single reading and Gauge cards, the Add a
// card list, the layout slots, the Widgets shortcut picker, the security switches, the charge-history cursor cells and
// the Scooter card's picture. Each sentence is Android's own catalog string. Synthetic data only.
import XCTest
import VoltKit
@testable import Volt

final class VoiceOverGapTests: XCTestCase {
    func testTheRidingTraceChartSaysWhatItShows() {
        XCTAssertEqual(RidingChart.spoken, "Speed and power over the last minute")
    }

    func testSingleReadingAndGaugeCardsUseAndroidsSentences() {
        let live = WidgetReadings.Value(shown: ShownValue(number: "12", unit: "mph"), text: "12 mph", live: true, has: true)
        let old = WidgetReadings.Value(shown: ShownValue(number: "12", unit: "mph"), text: "12 mph", live: false, has: true)
        let none = WidgetReadings.Value(shown: ShownValue(number: L.noReading, unit: ""), text: L.noReading, live: false, has: false)
        XCTAssertEqual(WidgetReadings.sentence("speed_mph", label: "Speed", value: live, seen: "9:41 AM"), "Speed, 12 mph",
                       "a live reading has no time")
        XCTAssertEqual(WidgetReadings.sentence("speed_mph", label: "Speed", value: old, seen: "9:41 AM"),
                       "Speed, 12 mph, last seen 9:41 AM")
        XCTAssertEqual(WidgetReadings.sentence("speed_mph", label: "Speed", value: old, seen: nil), "Speed, 12 mph, " + L.lastKnown,
                       "no time of its own: last known, as before")
        XCTAssertEqual(WidgetReadings.sentence("speed_mph", label: "Speed", value: none, seen: "9:41 AM"),
                       TextCatalog.string("dashboard_reading", "Speed", L.noReading), "nothing read yet: no time")
        let sport = WidgetReadings.Value(shown: ShownValue(number: "Sport", unit: ""), text: "Sport", live: true, has: true)
        let oldSport = WidgetReadings.Value(shown: ShownValue(number: "Sport", unit: ""), text: "Sport", live: false, has: true)
        XCTAssertEqual(WidgetReadings.sentence("driving_mode", label: "Drive mode", value: sport, seen: nil), "Drive mode, Sport")
        XCTAssertEqual(WidgetReadings.sentence("driving_mode", label: "ignored", value: oldSport, seen: "9:41 AM"),
                       "Drive mode, Sport, last seen 9:41 AM")
    }

    func testTheSeenTimeIsTheLastKnownReadingsOwn() {
        let at: Int64 = 1_764_800_000_000
        func reading(value: String?, live: Bool, at wallMs: Int64 = at) -> HistoryReading {
            HistoryReading(key: "power_w", label: "Power", group: "Battery", value: value, unit: "W", number: 1,
                           capturedWallMs: wallMs, live: live)
        }
        XCTAssertEqual(WidgetReadings.seenMs(reading(value: "15 W", live: false)), at)
        XCTAssertNil(WidgetReadings.seenMs(reading(value: "15 W", live: true)), "live")
        XCTAssertNil(WidgetReadings.seenMs(reading(value: nil, live: false)), "not reported")
        XCTAssertNil(WidgetReadings.seenMs(reading(value: "15 W", live: false, at: 0)), "undated")
        XCTAssertNil(WidgetReadings.seenMs(nil))
    }

    func testTheLockAlreadyOnHomeSaysSo() {
        XCTAssertEqual(WidgetsPaletteSheet.state(present: true), "Already on Home")
        XCTAssertEqual(WidgetsPaletteSheet.state(present: false), "")
    }

    func testRestoreNamesItsSlot() throws {
        let config = DashboardConfig(store: MemoryDashboardStore(), profileId: "voiceover")
        XCTAssertTrue(config.saveSlot(1, "Commute", 2))
        XCTAssertEqual(WidgetsLayoutSheet.restoreSpoken(0, config.slot(0)), "Restore slot 1")
        XCTAssertEqual(WidgetsLayoutSheet.restoreSpoken(1, try XCTUnwrap(config.slot(1))), "Restore slot 2, Commute")
    }

    func testWidgetsShortcutChoicesSayTheirGroupAndState() {
        XCTAssertEqual(QuickActionPicker.spoken("Lights", group: "Controls", selected: false, toggle: false), "Lights, Controls")
        XCTAssertEqual(QuickActionPicker.spoken("Lights", group: "Controls", selected: false, toggle: true), "Lights, Controls, toggle")
        XCTAssertEqual(QuickActionPicker.spoken("Lights", group: "Controls", selected: true, toggle: true), "Lights, Controls, selected",
                       "one already on the card")
    }

    func testASwitchWithNoReportedStateSaysSo() {
        XCTAssertEqual(SwitchStateNotReported.words, "Not reported")
    }

    func testChargeCursorCellsUseAndroidsSentence() {
        XCTAssertEqual(ReadingsAtCursor.cellSpoken("Voltage", reading: "41.2 V", stamp: TextCatalog.string("stats_charge_sample_at", "12:03")),
                       "Voltage: 41.2 V, At 12:03")
    }

    func testTheScooterCardsPictureIsNamed() {
        XCTAssertEqual(ScooterWidget.pictureSpoken(photo: false), "Scooter")
        XCTAssertEqual(ScooterWidget.pictureSpoken(photo: true), TextCatalog.string("ui_photo_scooter"))
    }
}
