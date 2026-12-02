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
}
