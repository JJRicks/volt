// Widgets Home's Charging card (DashboardScreen.buildCharging and refreshCharging): two InfoTiles, Charging power and
// the charge time, shown whether or not the scooter charges (muted dashes and the estimate's state when it doesn't).
// Pure logic, so it can be tested: the card draws what this says.

import Foundation

public struct ChargingTiles: Equatable, Sendable {
    /// "104 W", or nil for the muted dash (refreshCharging: green when known).
    public let watts: String?
    /// The time tile: chargeTimeLabels' widget names, the time to the limit (else to 100%) or the estimate's state,
    /// Low current's tag, and, while charging, the estimate's status for its description and tooltip.
    public let time: ChargeTimeReading

    /// refreshCharging for this estimate (nil: no readings yet, which the estimate calls waiting for data).
    public static func make(_ estimate: ChargingEstimate.Result?, noChargeLimit: Bool) -> ChargingTiles {
        let e = estimate ?? ChargingEstimate.calculate(nil, nil, nil, nil, nil, nil)
        let limit = e.targetPercent.map { $0 < 100 } ?? false
        // spokenStatus; only while charging. The status is diagnostic English, and the state shown (Not charging, Waiting
        // for data) already says the rest in the reader's language.
        let status = e.charging ? (noChargeLimit ? ChargingEstimate.knownFullCutoff(e.status) : e.status) : nil
        let time = ChargingDisplay.reading(widgetLabels(e.targetPercent, noChargeLimit: noChargeLimit), e,
                                           limit ? e.remainingMinutesToLimit : e.remainingMinutesToFull, status)
        return ChargingTiles(watts: e.inputWatts.map { ChargingText.watts(JavaFormat.fixed($0, 0)) }, time: time)
    }

    /// chargeTimeLabels(…, widget: true): full, short and compact. A limit below 100% is "To 80% limit"; otherwise the
    /// uncapped or the full names, as the charging view's.
    public static func widgetLabels(_ target: Double?, noChargeLimit: Bool) -> [String] {
        let named = ChargeTimeReadings.namedTarget(target, noChargeLimit)
        if let named, named < 100 {
            let percent = ChargingText.percent(JavaFormat.fixed(named, 0))
            let name = TextCatalog.string("dashboard_charge_to_limit", percent)
            return [name, name, ChargingText.timeToCompact(percent)]
        }
        return ChargingDisplay.labels(named, noChargeLimit: noChargeLimit)
    }

    /// The time as drawn and said: its first rung (FittedValue's full text).
    public var timeText: String { time.valueRungs.first ?? time.value }

    /// describeCharging for Charging power: its value and the battery side it's measured on.
    public var powerSpoken: String {
        TextCatalog.string("dashboard_charging_description_detail", ChargingText.chargingPower, watts ?? "—",
                           TextCatalog.string("dashboard_battery_side_power"))
    }

    /// describeCharging for the time: its name (with Low current's tag), the time or state, and the status.
    public var timeSpoken: String {
        let name = time.tag.map { TextCatalog.string("dashboard_charging_time_tag", time.labels[0], $0) } ?? time.labels[0]
        guard let status = time.status, !status.isEmpty else {
            return TextCatalog.string("dashboard_charging_description", name, timeText)
        }
        return TextCatalog.string("dashboard_charging_description_detail", name, timeText, status)
    }
}
