// Widgets Home's Charging card (ChargingTiles): DashboardScreen.buildCharging and refreshCharging. The words are
// res/values/strings_dashboard.xml's English.
import XCTest
@testable import VoltKit

final class ChargingTilesTests: XCTestCase {
    typealias R = ChargingEstimate.Result

    private func result(charging: Bool = true, minutesToFull: Double? = nil, minutesToLimit: Double? = nil, target: Double? = 100,
                        label: ChargeLabel? = nil, watts: Double? = 104.4, status: String? = "Status.") -> R {
        R(charging, watts, 2, minutesToLimit, minutesToFull, target, label, status, false, false, 0, false, false, nil, nil, nil, nil, false, nil,
          false, nil, false)
    }

    /// chargeTimeLabels(…, widget: true): the limit's own widget name; the uncapped and full names otherwise.
    func testWidgetLabels() {
        let limit = ChargingTiles.widgetLabels(80, noChargeLimit: false)
        XCTAssertEqual(limit[0], TextCatalog.string("dashboard_charge_to_limit", "80%"))
        XCTAssertEqual(limit[1], limit[0])
        XCTAssertEqual(limit[2], "To 80%")
        XCTAssertEqual(ChargingTiles.widgetLabels(100, noChargeLimit: false), ChargingDisplay.labels(100, noChargeLimit: false))
        XCTAssertEqual(ChargingTiles.widgetLabels(nil, noChargeLimit: false)[0], "Time to 100% if uncapped")
        XCTAssertEqual(ChargingTiles.widgetLabels(nil, noChargeLimit: true)[0], "Time to full (est.)", "no limit at all: full is 100%")
    }

    /// Charging to a limit: the time to the limit, the watts, and the status said after the time.
    func testChargingToALimit() {
        let card = ChargingTiles.make(result(minutesToFull: 300, minutesToLimit: 80, target: 80), noChargeLimit: false)
        XCTAssertEqual(card.watts, "104 W")
        XCTAssertEqual(card.timeText, "≈ 1h 20m")
        XCTAssertFalse(card.time.muted)
        XCTAssertNil(card.time.tag)
        XCTAssertEqual(card.time.labels[0], TextCatalog.string("dashboard_charge_to_limit", "80%"))
        XCTAssertEqual(card.powerSpoken, TextCatalog.string("dashboard_charging_description_detail", ChargingText.chargingPower, "104 W",
                                                            TextCatalog.string("dashboard_battery_side_power")))
        XCTAssertEqual(card.timeSpoken, TextCatalog.string("dashboard_charging_description_detail", card.time.labels[0], "≈ 1h 20m", "Status."))
    }

    /// No limit below 100%: the time to full; a model with no limit at all speaks its cutoff as known.
    func testChargingToFull() {
        let card = ChargingTiles.make(result(minutesToFull: 54, minutesToLimit: 20, target: 100), noChargeLimit: false)
        XCTAssertEqual(card.timeText, "≈ 54m")
        XCTAssertEqual(card.time.labels, ChargingDisplay.labels(100, noChargeLimit: false))
    }

    /// Low current: the dash with the tag beside it, said with the tag.
    func testLowCurrentTag() {
        let card = ChargingTiles.make(result(label: ChargeLabel(.lowCurrent), watts: nil), noChargeLimit: false)
        XCTAssertNil(card.watts)
        XCTAssertEqual(card.timeText, "—")
        XCTAssertTrue(card.time.muted)
        XCTAssertEqual(card.time.tag, ChargingText.lowCurrent)
        XCTAssertTrue(card.timeSpoken.hasPrefix(TextCatalog.string("dashboard_charging_time_tag", card.time.labels[0], ChargingText.lowCurrent)))
        XCTAssertEqual(card.powerSpoken, TextCatalog.string("dashboard_charging_description_detail", ChargingText.chargingPower, "—",
                                                            TextCatalog.string("dashboard_battery_side_power")))
    }

    /// Not charging, or no readings yet: muted dashes and the estimate's state, with no diagnostic (English) status.
    func testNotChargingShowsTheState() {
        let idle = ChargingTiles.make(result(charging: false, target: nil, label: ChargeLabel(.notCharging), watts: nil, status: "Not charging."),
                                     noChargeLimit: false)
        XCTAssertNil(idle.watts)
        XCTAssertTrue(idle.time.muted)
        XCTAssertEqual(idle.timeText, ChargeLabel(.notCharging).english)
        XCTAssertNil(idle.time.status, "the diagnostic status only while charging")
        XCTAssertEqual(idle.timeSpoken, TextCatalog.string("dashboard_charging_description", idle.time.labels[0], idle.timeText))
        let none = ChargingTiles.make(nil, noChargeLimit: false)
        XCTAssertNil(none.watts)
        XCTAssertTrue(none.time.muted)
        XCTAssertEqual(none.timeText, ChargeLabel(.waitingData).english)
        XCTAssertEqual(none.time.labels[0], "Time to 100% if uncapped")
    }
}
