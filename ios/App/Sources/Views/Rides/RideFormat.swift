// The ride screens' number and time formats, as RidesScreen.java writes them (duration, clock, change, longDate,
// distance) and the Ride page's loading line's timing.

import Foundation
import VoltKit

enum RideFormat {
    /// RidesScreen.duration: "1h 02m", "20m 00s", "45s".
    static func duration(_ ms: Int64) -> String {
        let s = max(0, ms) / 1000
        if s >= 3600 { return String(format: "%dh %02dm", s / 3600, s % 3600 / 60) }
        if s >= 60 { return String(format: "%dm %02ds", s / 60, s % 60) }
        return "\(s)s"
    }

    /// RidesScreen.clock (and RidingFocus.clockText): "12:48", "1:02:05".
    static func clock(_ ms: Int64) -> String {
        let s = max(0, ms) / 1000
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s % 3600 / 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }

    /// RidesScreen.change: the battery's drop as "−12%", a gain as "+3%", none as "0%"; nil when unmeasured.
    static func change(_ drop: Double?) -> String? {
        guard let drop, drop.isFinite else { return nil }
        let points = Int64(abs(drop).rounded())
        return points == 0 ? L.percentText(String(points)) : (drop >= 0 ? "−" : "+") + L.percentText(String(points))
    }

    /// RidesScreen.distance: the units' distance with two decimals, or "Not measured".
    static func distance(_ km: Double?, units: String) -> String {
        guard let km else { return L.rideNotMeasured }
        return RideText.distance(km, units: units).text
    }

    /// The units' word for a distance with no number yet (the live card's "—" stat).
    static func distanceUnit(_ units: String) -> String { units == "km" ? L.unitKm : L.unitMi }

    /// Volt's clock choice (time_format, else the phone's), as DisplayTime.is24Hour.
    static func uses24Hour(_ settings: UserDefaults = .standard) -> Bool {
        let phone = DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: .current)?.contains("H") ?? false
        return RideNames.is24Hour(timeFormat: settings.string(forKey: RideNames.timeFormatKey), phone24Hour: phone)
    }

    /// A ride time no phone could have written (a damaged START or end: before 1970, past year 9999) is unknown: "—"
    /// (#846 r1), as the header's last seen treats one.
    static let unknown = RecordingFit.DASH

    /// DisplayTime.clock: "9:41 AM" or "21:41"; outside English the display locale's clock (Fmt.locale).
    static func timeOfDay(_ wallMs: Int64, use24: Bool) -> String {
        guard DisplayTime.shows(wallMs) else { return unknown }
        if !Fmt.legacy { return DisplayTime.clock(wallMs: wallMs, use24Hour: use24, locale: AppSettingsState.displayLocale) }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = use24 ? "HH:mm" : "h:mm a"
        return f.string(from: Date(timeIntervalSince1970: Double(wallMs) / 1000))
    }

    /// RidesScreen.longDate: "Wed, Dec 2 · 9:41 AM" (RIDE_DAY_DATE, English's legacy pattern); "Mi., 2. Dez. · 09:41"
    /// in German (Fmt.datePattern).
    static func longDate(_ wallMs: Int64, use24: Bool) -> String {
        guard DisplayTime.shows(wallMs) else { return unknown }
        // RIDE_DAY_DATE, "EEE, MMM d": pattern letters, not words.
        let weekday = "EEE", month = "MMM"
        return date(wallMs, legacy: weekday + ", " + month + " d") + " · " + timeOfDay(wallMs, use24: use24)
    }

    /// RidesScreen.shortDate: "Dec 2 · 9:41 AM" (RIDE_DATE, "MMM d", English's legacy pattern).
    static func shortDate(_ wallMs: Int64, use24: Bool) -> String {
        guard DisplayTime.shows(wallMs) else { return unknown }
        return monthDay(wallMs) + " · " + timeOfDay(wallMs, use24: use24)
    }

    /// RIDE_DATE alone ("Dec 2"): the comparison's dates.
    static func monthDay(_ wallMs: Int64) -> String {
        guard DisplayTime.shows(wallMs) else { return unknown }
        let month = "MMM"
        return date(wallMs, legacy: month + " d")
    }

    /// Fmt.datePattern: English keeps the legacy pattern; another language takes the display locale's best pattern
    /// for the same fields (RidesScreen.skeleton: the pattern's letters).
    static func date(_ wallMs: Int64, legacy pattern: String) -> String {
        let f = DateFormatter()
        if Fmt.legacy {
            f.locale = Locale(identifier: "en_US_POSIX")
            f.dateFormat = pattern
        } else {
            let locale = AppSettingsState.displayLocale
            f.locale = locale
            f.dateFormat = DateFormatter.dateFormat(fromTemplate: pattern.filter(\.isLetter), options: 0, locale: locale) ?? pattern
        }
        return f.string(from: Date(timeIntervalSince1970: Double(wallMs) / 1000))
    }

    /// RideText.numberAndRest: "12.34 mi" as ("12.34", "mi"), split at a space or the no-break space a language's
    /// fmt_quantity puts there ("12,34 km" in German; ShownValue.unitSpaces, #1036 r1 F10).
    static func numberAndRest(_ text: String) -> (String, String) {
        guard let space = text.firstIndex(where: { ShownValue.unitSpaces.contains($0) }) else { return (text, "") }
        return (String(text[..<space]), String(text[text.index(after: space)...]))
    }

    /// PageRows.rideLine: the parts that are there, joined by " · ".
    static func rideLine(_ parts: [String?]) -> String {
        parts.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

/// The Ride page's loading line, Android's RideListProgress (#969): shown under the placeholder rows once the load has
/// run 1.5 s (DELAY_MS), never going backwards (RideController's count only rises) and changing at most four times a
/// second (RideSkeleton's 0.25 s TimelineView, TICK_MS).
enum RideLoadingLine {
    static let delayMs: Int64 = 1500
    /// The words, or nil while the load is younger than 1.5 s, not running, or has nothing counted yet.
    static func text(progress: RideController.LoadProgress, startedMs: Int64, nowMs: Int64) -> String? {
        guard startedMs >= 0, nowMs - startedMs >= delayMs, progress.total > 0 else { return nil }
        return L.ridesLoadingProgress(progress.read, progress.total)
    }
}
