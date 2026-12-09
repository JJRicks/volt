// DiagnosticsSettings.java: the Volt settings the report diagnostics file names: an allow-list, never a dump of the
// settings. Each listed key is a switch, a number or a fixed choice; a text value that is not one of those shapes shows
// only as "(set)", so a key that one day holds free text still can't carry it out. An absent key is null (never changed:
// Volt's default applies). The selected scooter's settings are named without the scooter's id.
import Foundation

public enum DiagnosticsSettings {
    /// The app's settings keys, as stored (Android's app_settings names, which the iPhone's preferences keep).
    public static let KEYS = [
        // Connection and background
        "background_connection", "auto_connect", "poll_interval_ms", "history_enabled",
        // Rides
        "auto_record_rides", "auto_record_background", "riding_auto_open",
        "ride_auto_stop", "phone_gps", "phone_motion", "ride_auto_export_json",
        // Charging
        "charge_live_enabled", "charge_live_lock_detail", "charge_live_chip", "charge_auto_record",
        // Look and units
        "home_style", "home_style_chosen", "home_moment_charging", "home_moment_ride", "home_moment_recording", "units", "temperature_unit",
        "time_format", "theme", "text_scale", "stats_density", "dashboard_columns", "app_language",
        "keep_screen_awake", "haptics_enabled", "map_basemap_enabled", "just_back_basemap", "map_style", "map_storage_limit_mb",
        // Riding mode
        "riding_night_vision", "riding_night_schedule", "riding_brightness", "riding_rotation",
        "riding_volume_keys",
        // Reports and updates
        "report_diagnostics", "update_auto_check"]
    /// The iPhone's own settings (AppleMaps' online map keys), listed after Android's only when set, so a file from a
    /// phone that never changed them is Android's byte for byte (an absent key is the default: off).
    public static let IPHONE_KEYS = [AppleMaps.enabledKey, AppleMaps.cardKey, AppleMaps.explainedKey]
    /// Per-scooter keys (prefix + profile id), shown for the selected scooter under the prefix's name.
    public static let SCOOTER_PREFIXES = ["charge_alerts_", "charge_charger_", "range_source_", "range_follow_mode_", "home_reading_1_v1_", "home_reading_2_v1_",
                                          // Faster live readings' automatic check (Android's FastVerify.Record): numbers only.
                                          "faster_verify_"]
    public static let SET = "(set)"
    static let CHOICE = "[A-Za-z0-9_.:-]{1,32}"
    static let ENCODED = "[a-z_]{1,16}=-?[0-9]{1,6}(;[a-z_]{1,16}=-?[0-9]{1,6}){0,11}"

    /// The settings section from the stored values; only listed keys are read.
    public static func section(_ stored: [String: Any]?, profileId: String?) -> DiagnosticsMap {
        var out = DiagnosticsMap()
        var app = DiagnosticsMap()
        for key in KEYS { app.put(key, value(stored?[key])) }
        for key in IPHONE_KEYS where stored?[key] != nil { app.put(key, value(stored?[key])) }
        out.put("app", .map(app))
        if let profileId, !profileId.isEmpty {
            var scooter = DiagnosticsMap()
            for prefix in SCOOTER_PREFIXES { scooter.put(String(prefix.dropLast()), value(stored?[prefix + profileId])) }
            out.put("selected_scooter", .map(scooter))
        } else {
            out.put("selected_scooter", .null)
        }
        return out
    }

    /// A switch or whole number as it is, a fraction to two places, a choice when it has a choice's shape, else "(set)".
    public static func value(_ v: Any?) -> DiagnosticsValue {
        guard let v else { return .null }
        // UserDefaults hands back NSNumber for switches and numbers alike: a switch is the boolean type. A Swift value
        // (tests, Linux) is taken by its own type.
        if type(of: v) is NSNumber.Type, let n = v as? NSNumber {
            if isBoolean(n) { return .bool(n.boolValue) }
            if !isFloat(n) { return .long(n.int64Value) }
            return fraction(n.doubleValue)
        }
        switch v {
        case let b as Bool: return .bool(b)
        case let i as Int: return .long(Int64(i))
        case let i as Int64: return .long(i)
        case let i as Int32: return .long(Int64(i))
        case let f as Float: return fraction(Double(f))
        case let d as Double: return fraction(d)
        default: break
        }
        if let s = v as? String {
            // A choice's shape, and nothing a key, serial or address could be: the bundle's own rules for a reading.
            let shaped = JavaRegex.matches(s, CHOICE) || JavaRegex.matches(s, ENCODED)
            return shaped && DiagnosticsBundle.reading(s) && !DiagnosticsBundle.privateShape(s) ? .string(s) : .string(SET)
        }
        return .string(SET)
    }

    static func fraction(_ d: Double) -> DiagnosticsValue {
        d.isFinite ? .string(String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), d)) : .string(SET)
    }

    #if canImport(Darwin)
    static func isBoolean(_ n: NSNumber) -> Bool { CFGetTypeID(n) == CFBooleanGetTypeID() }
    static func isFloat(_ n: NSNumber) -> Bool { CFNumberIsFloatType(n) }
    #else
    static func isBoolean(_ n: NSNumber) -> Bool { String(cString: n.objCType) == "c" }
    static func isFloat(_ n: NSNumber) -> Bool { ["f", "d"].contains(String(cString: n.objCType)) }
    #endif
}
