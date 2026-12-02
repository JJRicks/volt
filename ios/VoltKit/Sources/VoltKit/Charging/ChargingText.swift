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
}
