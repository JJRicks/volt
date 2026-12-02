// A new ride's name (RidesScreen.defaultRideName and DisplayTime.rideName): the local date with its year, the clock in
// the rider's 12 or 24 hour choice, and the scooter's drive mode when a fresh reading names it ("Dec 2, 2026 - 10:00 AM
// - SPORT"). Android asks ICU for the locale's best patterns for "yMMMd" and "hm"/"Hm"; DateFormatter's templates are
// the same ICU skeletons. Java can't give golden cases for it (getBestDateTimePattern is Android-only).
import Foundation

public enum RideNames {
    /// The clock setting (DisplayTime.is24Hour): "system" (the phone's), "12h" or "24h".
    public static let timeFormatKey = "time_format"
    /// How old a drive-mode reading may be to name the ride (RidesScreen: 7 s).
    public static let modeFreshMs: Int64 = 7_000

    /// Whether clocks show 24 hours: the setting, or the phone's own choice for "system" (or anything else).
    public static func is24Hour(timeFormat: String?, phone24Hour: Bool) -> Bool {
        timeFormat == "24h" || (timeFormat != "12h" && phone24Hour)
    }

    /// The name. `mode` is modeLabel's answer ("" or nil for none).
    public static func defaultName(wallMs: Int64, zone: TimeZone, locale: Locale, use24Hour: Bool, mode: String?) -> String {
        let date = Date(timeIntervalSince1970: Double(wallMs) / 1000)
        let clock = wallMs <= 0 ? "" : format(use24Hour ? "Hm" : "hm", date, zone, locale)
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
        return label.hasSuffix(Telemetry.rawSuffix) ? "Mode " + label : label
    }

    private static func format(_ template: String, _ date: Date, _ zone: TimeZone, _ locale: Locale) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = zone
        formatter.dateFormat = DateFormatter.dateFormat(fromTemplate: template, options: 0, locale: locale)
        return formatter.string(from: date)
    }
}
