// Ported from Volt's src/com/jjricks/volt/HubSummaries.java: the state behind each scooter subject's one-line summary
// on Clean Home, pure and text-free, and HubText's summary words (HubSummaryText). Every decision is nil when the state
// isn't known, and the row then shows no summary. Parity: ios/Parity/home-v1.json ("summaries").

import Foundation

public enum HubSummaries {
    /// Lights & sound: Automatic lights, else the Tail light setting.
    public enum Lights: String, Sendable { case auto = "AUTO", on = "ON", off = "OFF" }

    /// tailLight is feature key "headlight" (it drives the tail light); autoOffered: the model offers Automatic lights as
    /// an ordinary row. Automatic lights win; while offered and unread there is no summary.
    public static func lights(autoOffered: Bool, tailLight: Int?, autoSensor: Int?) -> Lights? {
        if autoOffered {
            guard let auto = toggle(autoSensor) else { return nil }
            if auto { return .auto }
        }
        guard let tail = toggle(tailLight) else { return nil }
        return tail ? .on : .off
    }

    /// A switch's value as its row reads it: 1 on, 0 off, nil for unread or any other value.
    public static func toggle(_ value: Int?) -> Bool? {
        guard let value, value == 0 || value == 1 else { return nil }
        return value == 1
    }

    /// A reading's number only while it is live, else nil.
    public static func live(_ number: Double?, _ live: Bool) -> Double? {
        guard live, let number, number.isFinite else { return nil }
        return number
    }

    /// Battery & charging: the charge limit where the model has one, else the battery level; and whether it charges.
    public struct Battery: Equatable, Sendable {
        public let percent: Int
        public let limit: Bool, charging: Bool
    }

    public static func battery(limitOffered: Bool, limit: Int?, level: Int?, charging: Bool?) -> Battery? {
        guard let charging else { return nil }
        guard let percent = limitOffered ? limit : level, percent >= 0, percent <= 100 else { return nil }
        return Battery(percent: percent, limit: limitOffered, charging: charging)
    }

    /// The second line of Battery & charging's summary card.
    public enum CardState: String, Sendable { case notCharging = "NOT_CHARGING", chargingToLimit = "CHARGING_TO_LIMIT", charging = "CHARGING" }

    public static func card(charging: Bool?, levelLive: Bool, limit: Int?) -> CardState? {
        guard let charging, levelLive else { return nil }
        if !charging { return .notCharging }
        if let limit, limit >= 0, limit <= 100 { return .chargingToLimit }
        return .charging
    }

    /// The reported battery health in whole percent, only from a live reading in 1-100 (Java's Math.round).
    public static func health(_ number: Double?, live isLive: Bool) -> Int? {
        guard let value = live(number, isLive), value > 0, value <= 100 else { return nil }
        return Int((value + 0.5).rounded(.down))
    }

    /// The pack temperature in °C, only from a live reading within -40 to 100.
    public static func packTemperature(_ celsius: Double?, live isLive: Bool) -> Double? {
        guard let value = live(celsius, isLive), value >= -40, value <= 100 else { return nil }
        return value
    }

    /// A setting's value as its row reads it, or nil when the row shows it as unknown (outside the variant's settings).
    public static func known(_ variant: FeatureVariant?, _ value: Int?) -> Int? {
        guard let value, let variant else { return value }
        return variant.allows(value) || variant.shows(value) ? value : nil
    }

    /// Controls: the drive mode's name as the riding screen shows it, or nil when unknown (no reading, a raw code).
    public static func driveMode(_ label: String?) -> String? {
        guard let label, !label.isEmpty else { return nil }
        if label.hasSuffix(Telemetry.rawSuffix) || label == Telemetry.drivingModeLabel(productId: 0, code: nil) { return nil }
        return label
    }

    public static func cruise(_ cruiseControl: Int?) -> Bool? { toggle(cruiseControl) }

    /// Security: both the handlebar PIN and proximity unlock must be known.
    public struct Security: Equatable, Sendable { public let pin: Bool, proximity: Bool }

    public static func security(pin: Bool?, proximity: Bool?) -> Security? {
        guard let pin, let proximity else { return nil }
        return Security(pin: pin, proximity: proximity)
    }

    public enum Service: String, Sendable { case due = "DUE", soon = "SOON", clear = "CLEAR", off = "OFF" }

    public static func service(on: Bool, due: Int, soon: Int) -> Service {
        if !on { return .off }
        return due > 0 ? .due : soon > 0 ? .soon : .clear
    }

    public enum RideLine: String, Sendable { case recording = "RECORDING", lastRide = "LAST_RIDE" }

    public static func rideLine(recording: Bool) -> RideLine { recording ? .recording : .lastRide }

    public static func rescanRides(recording: Bool, ended: Bool, known: Bool, sinceMs: Int64, everyMs: Int64) -> Bool {
        if recording { return false }
        return ended || !known || sinceMs >= everyMs
    }

    public static func takeFoundRide(recording: Bool, ownEndMs: Int64?, foundEndMs: Int64?) -> Bool {
        guard !recording, let foundEndMs else { return false }
        guard let ownEndMs else { return true }
        return foundEndMs > ownEndMs
    }
}

/// HubText's subject summaries (the words Clean Home's subjects show), from the catalog.
public enum HubSummaryText {
    /// Fmt.percent(Fmt.integerNumber(n)): "80%".
    public static func percent(_ n: Int) -> String { TextCatalog.string("fmt_percent", String(n)) }

    public static func battery(_ b: HubSummaries.Battery) -> String {
        let shown: String = percent(b.percent)
        if b.limit {
            return TextCatalog.string(b.charging ? "hub_summary_battery_limit_charging" : "hub_summary_battery_limit_idle", shown)
        }
        return TextCatalog.string(b.charging ? "hub_summary_battery_charging" : "hub_summary_battery_idle", shown)
    }

    public static func controls(mode: String, cruiseOn: Bool) -> String {
        TextCatalog.string(cruiseOn ? "hub_summary_controls_cruise_on" : "hub_summary_controls_cruise_off", mode)
    }

    public static func lights(_ l: HubSummaries.Lights) -> String {
        switch l {
        case .auto: return TextCatalog.string("hub_summary_lights_automatic")
        case .on: return TextCatalog.string("hub_summary_lights_tail_on")
        case .off: return TextCatalog.string("hub_summary_lights_tail_off")
        }
    }

    public static func security(_ s: HubSummaries.Security) -> String {
        let key: String
        if s.pin { key = s.proximity ? "hub_summary_security_pin_on_proximity_on" : "hub_summary_security_pin_on_proximity_off" }
        else { key = s.proximity ? "hub_summary_security_pin_off_proximity_on" : "hub_summary_security_pin_off_proximity_off" }
        return TextCatalog.string(key)
    }

    public static var serviceClear: String { TextCatalog.string("hub_summary_service_clear") }
    public static var data: String { TextCatalog.string("hub_summary_data") }
    public static var rideNone: String { TextCatalog.string("hub_summary_ride_none") }
    public static func rideRecording(_ elapsed: String) -> String { TextCatalog.string("hub_summary_ride_recording", elapsed) }
    public static func rideLastToday(_ distance: String) -> String { TextCatalog.string("hub_summary_ride_last_today", distance) }
    public static func rideLastYesterday(_ distance: String) -> String { TextCatalog.string("hub_summary_ride_last_yesterday", distance) }
    public static func rideLastOn(_ distance: String, _ date: String) -> String { TextCatalog.string("hub_summary_ride_last_date", distance, date) }
}
