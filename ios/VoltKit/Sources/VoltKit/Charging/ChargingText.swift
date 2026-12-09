// The words the charging estimate shows, from the text catalog (Text/TextCatalog.swift) under the Android string names
// (res/values/strings_charging.xml, strings_charge_live.xml, strings_dashboard.xml). The estimate's status sentences are not here: like Java's, they are fixed English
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
        case .pastCharges: return TextCatalog.plural(label.key.rawValue, label.count, label.count)
        case .lowCurrent: return ChargingEstimate.LOW_CURRENT
        default: return TextCatalog.string(label.key.rawValue)
        }
    }

    // Charge alerts (ChargeAlertPolicy): res/values/strings_charging.xml's charging_alert_*. Numbers as Fmt.integer.

    /// charging_alert_level_full, or fmt_percent.
    public static func alertLevel(_ level: Int) -> String {
        level >= 100 ? TextCatalog.string("charging_alert_level_full") : TextCatalog.string("fmt_percent", level)
    }
    /// charging_alert_watch_full, or charging_alert_watch_title.
    public static func alertWatchTitle(_ target: Int) -> String {
        target >= 100 ? TextCatalog.string("charging_alert_watch_full") : TextCatalog.string("charging_alert_watch_title", target)
    }
    /// The watch notification's line. Java builds it in English in ChargeAlertPolicy.watchText (Android's l10n baseline);
    /// the iPhone says the same words through ios_charging_alert_watch_*, one whole line per case.
    public static func alertWatchText(_ percent: Int?, _ fresh: Bool, _ target: Int) -> String {
        let full = target >= 100
        guard let percent else {
            return full ? TextCatalog.string("ios_charging_alert_watch_full") : TextCatalog.string("ios_charging_alert_watch_at", target)
        }
        if fresh {
            return full ? TextCatalog.string("ios_charging_alert_watch_now_full", percent)
                : TextCatalog.string("ios_charging_alert_watch_now_at", percent, target)
        }
        return full ? TextCatalog.string("ios_charging_alert_watch_seen_full", percent)
            : TextCatalog.string("ios_charging_alert_watch_seen_at", percent, target)
    }
    /// charging_alert_title_full, _low, _charged, _paused.
    public static func alertTitle(_ event: ChargeAlertPolicy.Event, _ level: Int) -> String {
        switch event {
        case .full: return TextCatalog.string("charging_alert_title_full")
        case .low: return TextCatalog.string("charging_alert_title_low")
        case .charge: return TextCatalog.string("charging_alert_title_charged", level)
        default: return TextCatalog.string("charging_alert_title_paused")
        }
    }
    /// charging_alert_text_paused, charging_alert_text_time_limit (plural), charging_alert_text_level.
    public static func alertText(_ event: ChargeAlertPolicy.Event, _ scooter: String, _ percent: Int, hours: Int) -> String {
        switch event {
        case .paused: return TextCatalog.string("charging_alert_text_paused", scooter)
        case .timeLimit: return TextCatalog.plural("charging_alert_text_time_limit", hours, hours)
        default: return TextCatalog.string("charging_alert_text_level", scooter, percent)
        }
    }

    // The dashboard's charging view (res/values/strings_dashboard.xml, strings_fmt.xml, strings_units.xml): Android's
    // charging hero and its time tile. Numbers as Fmt (US digits) until the languages come.

    /// dashboard_charging, dashboard_charging_limit.
    public static var charging: String { TextCatalog.string("dashboard_charging") }
    public static func chargingLimit(_ percent: String) -> String { TextCatalog.string("dashboard_charging_limit", percent) }
    /// dashboard_charging_slowed and its ladder; _hot, _cold with and without the temperature.
    public static var slowed: String { TextCatalog.string("dashboard_charging_slowed") }
    public static var slowedShort: String { TextCatalog.string("dashboard_charging_slowed_short") }
    public static var hot: String { TextCatalog.string("dashboard_charging_hot") }
    public static var hotShort: String { TextCatalog.string("dashboard_charging_hot_short") }
    public static var hotCompact: String { TextCatalog.string("dashboard_charging_hot_compact") }
    public static var cold: String { TextCatalog.string("dashboard_charging_cold") }
    public static var coldShort: String { TextCatalog.string("dashboard_charging_cold_short") }
    public static var coldCompact: String { TextCatalog.string("dashboard_charging_cold_compact") }
    public static func slowedHot(_ d: String) -> String { TextCatalog.string("dashboard_charging_slowed_hot", d) }
    public static func slowedHotShort(_ d: String) -> String { TextCatalog.string("dashboard_charging_slowed_hot_short", d) }
    public static func slowedHotCompact(_ d: String) -> String { TextCatalog.string("dashboard_charging_slowed_hot_compact", d) }
    public static func slowedCold(_ d: String) -> String { TextCatalog.string("dashboard_charging_slowed_cold", d) }
    public static func slowedColdShort(_ d: String) -> String { TextCatalog.string("dashboard_charging_slowed_cold_short", d) }
    public static func slowedColdCompact(_ d: String) -> String { TextCatalog.string("dashboard_charging_slowed_cold_compact", d) }
    /// dashboard_charging_power, its compact rung.
    public static var chargingPower: String { TextCatalog.string("dashboard_charging_power") }
    public static var chargingPowerCompact: String { TextCatalog.string("dashboard_charging_power_compact") }
    /// fmt_quantity with units_watt.
    public static func watts(_ number: String) -> String { TextCatalog.string("fmt_quantity", number, TextCatalog.string("units_watt")) }
    /// fmt_percent.
    public static func percent(_ number: String) -> String { TextCatalog.string("fmt_percent", number) }
    /// dashboard_charge_time_to, _compact.
    public static func timeTo(_ target: String) -> String { TextCatalog.string("dashboard_charge_time_to", target) }
    public static func timeToCompact(_ target: String) -> String { TextCatalog.string("dashboard_charge_time_to_compact", target) }
    /// dashboard_charge_time_uncapped and its ladder.
    public static var timeUncapped: String { TextCatalog.string("dashboard_charge_time_uncapped") }
    public static var timeUncappedShort: String { TextCatalog.string("dashboard_charge_time_uncapped_short") }
    public static var timeUncappedCompact: String { TextCatalog.string("dashboard_charge_time_uncapped_compact") }
    /// dashboard_charge_time_full and its ladder.
    public static var timeFull: String { TextCatalog.string("dashboard_charge_time_full") }
    public static var timeFullShort: String { TextCatalog.string("dashboard_charge_time_full_short") }
    public static var timeFullCompact: String { TextCatalog.string("dashboard_charge_time_full_compact") }
    /// dashboard_low_current, dashboard_at_target.
    public static var lowCurrent: String { TextCatalog.string("dashboard_low_current") }
    public static var atTarget: String { TextCatalog.string("dashboard_at_target") }
    /// dashboard_duration_hours, _narrow, dashboard_duration_minutes.
    public static func durationHours(_ h: String, _ m: String) -> String { TextCatalog.string("dashboard_duration_hours", h, m) }
    public static func durationHoursNarrow(_ h: String, _ m: String) -> String { TextCatalog.string("dashboard_duration_hours_narrow", h, m) }
    public static func durationMinutes(_ m: String) -> String { TextCatalog.string("dashboard_duration_minutes", m) }
    /// dashboard_hero_time, _tag, _status, _tag_status: what VoiceOver reads for a time.
    public static func heroTime(_ name: String, _ value: String, tag: String?, status: String?) -> String {
        let status = status.flatMap { $0.isEmpty ? nil : $0 }
        switch (tag, status) {
        case let (tag?, status?): return TextCatalog.string("dashboard_hero_time_tag_status", name, value, tag, status)
        case let (tag?, nil): return TextCatalog.string("dashboard_hero_time_tag", name, value, tag)
        case let (nil, status?): return TextCatalog.string("dashboard_hero_time_status", name, value, status)
        default: return TextCatalog.string("dashboard_hero_time", name, value)
        }
    }
    /// dashboard_charge_time_other, dashboard_charge_time_switch.
    public static func timeOther(_ name: String) -> String { TextCatalog.string("dashboard_charge_time_other", name) }
    public static var timeSwitch: String { TextCatalog.string("dashboard_charge_time_switch") }
    /// dashboard_hero_charge, _limit, _not_reported, _not_reported_limit.
    public static func heroCharge(_ level: String?, limit: String?) -> String {
        switch (level, limit) {
        case let (l?, m?): return TextCatalog.string("dashboard_hero_charge_limit", l, m)
        case let (l?, nil): return TextCatalog.string("dashboard_hero_charge", l)
        case let (nil, m?): return TextCatalog.string("dashboard_hero_charge_not_reported_limit", m)
        default: return TextCatalog.string("dashboard_hero_charge_not_reported")
        }
    }
}
