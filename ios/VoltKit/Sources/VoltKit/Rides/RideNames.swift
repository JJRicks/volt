// A new ride's name (RidesScreen.defaultRideName and DisplayTime.rideName): the local date with its year, the clock in
// the rider's 12 or 24 hour choice, and the scooter's drive mode when a fresh reading names it ("Dec 2, 2026 - 10:00 AM
// - SPORT"). Android asks ICU for the locale's best patterns for "yMMMd" and "hm"/"Hm"; DateFormatter's templates are
// the same ICU skeletons. Java can't give golden cases for it (getBestDateTimePattern is Android-only).
import Foundation

public enum RideNames {
    /// The clock setting (DisplayTime.is24Hour): "system" (the phone's), "12h" or "24h".
    public static let timeFormatKey = PrefsRegistry.App.timeFormat.name
    /// How old a drive-mode reading may be to name the ride (RidesScreen: 7 s).
    public static let modeFreshMs: Int64 = 7_000

    /// Whether clocks show 24 hours: the setting, or the phone's own choice for "system" (or anything else).
    public static func is24Hour(timeFormat: String?, phone24Hour: Bool) -> Bool {
        timeFormat == "24h" || (timeFormat != "12h" && phone24Hour)
    }

    /// The name. `mode` is modeLabel's answer ("" or nil for none).
    public static func defaultName(wallMs: Int64, zone: TimeZone, locale: Locale, use24Hour: Bool, mode: String?) -> String {
        let date = Date(timeIntervalSince1970: Double(wallMs) / 1000)
        let clock = wallMs <= 0 ? "" : format(use24Hour ? "Hm" : "hm", date, zone, locale, hourCycle: use24Hour ? "h23" : "h12")
        return format("yMMMd", date, zone, locale) + " - " + clock + (mode == nil || mode!.isEmpty ? "" : " - " + mode!)
    }

    /// The drive mode part: the scooter's fresh driving_mode reading (at most 7 s old, never from the future) as
    /// Telemetry names it for the model, "Mode <code> (raw)" for a code without a name, "" for none. The caller passes
    /// nil readings unless the link is ready to the selected scooter and not simulated, as Android does.
    public static func modeLabel(_ reading: Metric?, driveModeProduct: Int, nowMs: Int64) -> String {
        guard let reading, reading.key == "driving_mode", let code = reading.numericValue, reading.updatedMs > 0, reading.updatedMs <= nowMs,
              nowMs - reading.updatedMs <= modeFreshMs else { return "" }
        let label = Telemetry.drivingModeLabel(productId: driveModeProduct, code: code)
        if label == "—" { return "" }
        // RidesScreen builds "Mode " + label in English (its l10n baseline); the iPhone says it through ios_ride_mode_raw,
        // whose own words carry "(raw)": only the number is its argument (#1035 r1).
        guard label.hasSuffix(Telemetry.rawSuffix) else { return label }
        return TextCatalog.string("ios_ride_mode_raw", String(label.dropLast(Telemetry.rawSuffix.count)))
    }

    /// `hourCycle` (h12 or h23) forces Volt's clock choice: a template alone follows the iPhone's own 24-Hour Time switch,
    /// where Android's getBestDateTimePattern keeps the skeleton's hours. The locale's hc keyword asks ICU for it, and a
    /// pattern that still has the other hours is rewritten.
    static func format(_ template: String, _ date: Date, _ zone: TimeZone, _ locale: Locale, hourCycle: String? = nil) -> String {
        var patternLocale = locale
        if let hourCycle {
            var components = Locale.Components(locale: locale)
            components.hourCycle = hourCycle == "h12" ? .oneToTwelve : .zeroToTwentyThree
            patternLocale = Locale(components: components)
        }
        var pattern = DateFormatter.dateFormat(fromTemplate: template, options: 0, locale: patternLocale) ?? template
        if hourCycle == "h12" && !pattern.contains("h") && !pattern.contains("K") { pattern = "h:mm a" }
        if hourCycle == "h23" && !pattern.contains("H") && !pattern.contains("k") { pattern = "HH:mm" }
        let formatter = DateFormatter()
        // The printing locale carries the forced hour cycle too: with the phone's own locale, its 24-Hour Time setting
        // would otherwise rewrite the pattern's hours.
        formatter.locale = patternLocale
        formatter.timeZone = zone
        formatter.dateFormat = pattern
        return formatter.string(from: date)
    }
}
