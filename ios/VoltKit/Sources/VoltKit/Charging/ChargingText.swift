// The words the charging estimate shows, in one place so the languages can come later (English only for now). Each
// key is the Android string's name; the English is the Android app's (res/values/strings_charging.xml,
// strings_charge_live.xml). The estimate's status sentences are not here: like Java's, they are fixed English
// diagnostic wording that code compares (ChargingEstimate.statusBesideLimit, knownFullCutoff).
import Foundation

/// The short state an estimate shows (Java's Result.labelMsg).
public struct ChargeLabel: Equatable, Sendable {
    public enum Key: String, Sendable {
        case waitingData = "charging_estimate_waiting_data"
        case notCharging = "charging_estimate_not_charging"
        case waitingReadings = "charging_estimate_waiting_readings"
        case outOfRange = "charging_estimate_out_of_range"
        case capacityUnknown = "charging_estimate_capacity_unknown"
        case waitingBattery = "charging_estimate_waiting_battery"
        case estimatingShort = "charging_estimate_estimating"
        case noEstimate = "charging_estimate_no_estimate"
        case currentRate = "charging_estimate_current_rate"
        case highSpeedReference = "charging_estimate_high_speed_reference"
        case stockReference = "charging_estimate_stock_reference"
        case pastCharges = "charging_estimate_past_charges"
        case chargerMismatch = "charging_estimate_charger_mismatch"
        case rateBased = "charging_estimate_rate_based"
        /// The plug-in hold's "Estimating time left" (charge_live_text_estimating).
        case estimating = "charge_live_text_estimating"
        /// ChargingEstimate.LOW_CURRENT: Java keeps this one as verbatim English, which code compares as an id.
        case lowCurrent = "verbatim:Low current"
    }

    public let key: Key
    /// The plural's count (pastCharges only).
    public let count: Int

    public init(_ key: Key, count: Int = 0) { self.key = key; self.count = count }

    /// The words in English, as the Android app renders them.
    public var english: String { ChargingText.english(self) }
}

public enum ChargingText {
    public static func english(_ label: ChargeLabel) -> String {
        switch label.key {
        case .waitingData: return "Waiting for data"
        case .notCharging: return "Not charging"
        case .waitingReadings: return "Waiting for readings"
        case .outOfRange: return "Readings out of range"
        case .capacityUnknown: return "Capacity unknown"
        case .waitingBattery: return "Waiting for battery %"
        case .estimatingShort: return "Estimating"
        case .noEstimate: return "No estimate"
        case .currentRate: return "Current rate"
        case .highSpeedReference: return "High-speed reference"
        case .stockReference: return "Stock reference"
        case .pastCharges: return label.count == 1 ? "From \(label.count) past charge" : "From \(label.count) past charges"
        case .chargerMismatch: return "Charger mismatch \u{00B7} rate estimate"
        case .rateBased: return "Rate-based estimate"
        case .estimating: return "Estimating time left"
        case .lowCurrent: return ChargingEstimate.LOW_CURRENT
        }
    }

    // Charge alerts (ChargeAlertPolicy): res/values/strings_charging.xml's charging_alert_*. Numbers as Fmt.integer.

    /// charging_alert_level_full, or fmt_percent.
    public static func alertLevel(_ level: Int) -> String { level >= 100 ? "Full" : "\(level)%" }
    /// charging_alert_watch_full, or charging_alert_watch_title.
    public static func alertWatchTitle(_ target: Int) -> String { target >= 100 ? "Charging to full" : "Charging to \(target)%" }
    /// The watch notification's line: Java builds it in English in ChargeAlertPolicy.watchText.
    public static func alertWatchText(_ percent: Int?, _ fresh: Bool, _ target: Int) -> String {
        let goal = target >= 100 ? "alert when full" : "alert at \(target)%"
        guard let percent else { return goal.prefix(1).uppercased() + goal.dropFirst() }
        return (fresh ? "\(percent)% now \u{00B7} " : "Last seen \(percent)% \u{00B7} ") + goal
    }
    /// charging_alert_title_full, _low, _charged, _paused.
    public static func alertTitle(_ event: ChargeAlertPolicy.Event, _ level: Int) -> String {
        switch event {
        case .full: return "Fully charged"
        case .low: return "Battery low"
        case .charge: return "Charged to \(level)%"
        default: return "Charge alert paused"
        }
    }
    /// charging_alert_text_paused, charging_alert_text_time_limit (plural), charging_alert_text_level.
    public static func alertText(_ event: ChargeAlertPolicy.Event, _ scooter: String, _ percent: Int, hours: Int) -> String {
        switch event {
        case .paused: return "Volt lost the connection to \(scooter). Open Volt to keep watching this charge."
        case .timeLimit:
            return "Volt stopped watching after \(hours) hour\(hours == 1 ? "" : "s"). Open Volt to keep watching this charge."
        default: return "\(scooter) is at \(percent)%."
        }
    }

    // The dashboard's charging view (res/values/strings_dashboard.xml, strings_fmt.xml, strings_units.xml): Android's
    // charging hero and its time tile. Numbers as Fmt (US digits) until the languages come.

    /// dashboard_charging, dashboard_charging_limit.
    public static let charging = "Charging"
    public static func chargingLimit(_ percent: String) -> String { "Charging \u{00B7} limit \(percent)%" }
    /// dashboard_charging_slowed and its ladder; _hot, _cold with and without the temperature.
    public static let slowed = "Charging slowed", slowedShort = "Slowed"
    public static let hot = "Charging slowed \u{00B7} battery hot", hotShort = "Slowed \u{00B7} battery hot", hotCompact = "Battery hot"
    public static let cold = "Charging slowed \u{00B7} battery cold", coldShort = "Slowed \u{00B7} battery cold", coldCompact = "Battery cold"
    public static func slowedHot(_ d: String) -> String { "Charging slowed \u{00B7} battery hot (\(d)\u{00B0})" }
    public static func slowedHotShort(_ d: String) -> String { "Slowed \u{00B7} battery hot \(d)\u{00B0}" }
    public static func slowedHotCompact(_ d: String) -> String { "Battery hot \u{00B7} \(d)\u{00B0}" }
    public static func slowedCold(_ d: String) -> String { "Charging slowed \u{00B7} battery cold (\(d)\u{00B0})" }
    public static func slowedColdShort(_ d: String) -> String { "Slowed \u{00B7} battery cold \(d)\u{00B0}" }
    public static func slowedColdCompact(_ d: String) -> String { "Battery cold \u{00B7} \(d)\u{00B0}" }
    /// dashboard_charging_power, its compact rung.
    public static let chargingPower = "Charging power", chargingPowerCompact = "Power"
    /// fmt_quantity with units_watt.
    public static func watts(_ number: String) -> String { "\(number) W" }
    /// fmt_percent.
    public static func percent(_ number: String) -> String { "\(number)%" }
    /// dashboard_charge_time_to, _compact.
    public static func timeTo(_ target: String) -> String { "Time to \(target)" }
    public static func timeToCompact(_ target: String) -> String { "To \(target)" }
    /// dashboard_charge_time_uncapped and its ladder.
    public static let timeUncapped = "Time to 100% if uncapped", timeUncappedShort = "To 100% if uncapped", timeUncappedCompact = "100% if uncapped"
    /// dashboard_charge_time_full and its ladder.
    public static let timeFull = "Time to full (est.)", timeFullShort = "Time to full (est.)", timeFullCompact = "To full (est.)"
    /// dashboard_low_current, dashboard_at_target.
    public static let lowCurrent = "Low current", atTarget = "At target"
    /// dashboard_duration_hours, _narrow, dashboard_duration_minutes.
    public static func durationHours(_ h: String, _ m: String) -> String { "\u{2248} \(h)h \(m)m" }
    public static func durationHoursNarrow(_ h: String, _ m: String) -> String { "\u{2248}\(h)h \(m)m" }
    public static func durationMinutes(_ m: String) -> String { "\u{2248} \(m)m" }
    /// dashboard_hero_time, _tag, _status, _tag_status: what VoiceOver reads for a time.
    public static func heroTime(_ name: String, _ value: String, tag: String?, status: String?) -> String {
        var text = "\(name), \(value)"
        if let tag { text += ", \(tag)" }
        if let status, !status.isEmpty { text += ". \(status)" }
        return text
    }
    /// dashboard_charge_time_other, dashboard_charge_time_switch.
    public static func timeOther(_ name: String) -> String { "Other time: \(name)" }
    public static let timeSwitch = "Switch time"
    /// dashboard_hero_charge, _limit, _not_reported, _not_reported_limit (the plurals' "other" forms).
    public static func heroCharge(_ level: String?, limit: String?) -> String {
        switch (level, limit) {
        case let (l?, m?): return "Charge \(l) percent, charge limit \(m) percent"
        case let (l?, nil): return "Charge \(l) percent"
        case let (nil, m?): return "Charge not reported, charge limit \(m) percent"
        default: return "Charge not reported"
        }
    }
}
