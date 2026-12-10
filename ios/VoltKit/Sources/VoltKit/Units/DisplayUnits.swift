// The rider's display units, ported from Android's DisplayUnits.java, DisplayTemperature.java, UnitCode.java and the
// unit rules of DashboardScreen.format, StatsScreen.display (Live Stats) and MainActivity's Maximum speed card.
//
// Display only. Every value written to the scooter keeps its catalogue (metric) value: nothing here is sent, stored,
// rounded back or re-derived from a shown number. The two settings are Android's preferences, under the same names and
// values ("units": "mi", "km" or "dual"; "temperature_unit": "c" or "f"), so a later backup restore maps one to one.
//
// Every word and template comes from `UnitWords`, which reads the text catalog. Numbers go through Fmt, as Java's do:
// half up, in the shown language's separators (Locale.US's while Volt is English).

import Foundation

/// The catalogue entries the units rules show, from the text catalog (Text/TextCatalog.swift) under the Android names.
public enum UnitWords {
    private static func t(_ key: String) -> String { TextCatalog.string(key) }
    /// units_km, units_mi, units_kmh, units_mph, units_celsius, units_fahrenheit.
    public static var km: String { t("units_km") }
    public static var mi: String { t("units_mi") }
    public static var kmh: String { t("units_kmh") }
    public static var mph: String { t("units_mph") }
    public static var celsius: String { t("units_celsius") }
    public static var fahrenheit: String { t("units_fahrenheit") }
    /// fmt_quantity "%1$s %2$s", fmt_range "%1$s–%2$s %3$s", fmt_dual "%1$s / %2$s".
    static func quantity(_ number: String, _ unit: String) -> String { TextCatalog.string("fmt_quantity", number, unit) }
    static func range(_ low: String, _ high: String, _ unit: String) -> String { TextCatalog.string("fmt_range", low, high, unit) }
    static func dual(_ imperial: String, _ metric: String) -> String { TextCatalog.string("fmt_dual", imperial, metric) }
    /// stats_value_dual: Live Stats' dual value, "12.00 km  /  7.46 mi".
    static func statsDual(_ value: String, _ converted: String) -> String { TextCatalog.string("stats_value_dual", value, converted) }
    /// main_speed_unit_dual: the Maximum speed card's unit line with both units, "mph · 25 km/h".
    static func speedUnitDual(_ kmh: String) -> String { TextCatalog.string("main_speed_unit_dual", kmh) }
    /// main_speed_spoken_km, main_speed_spoken_mi: VoiceOver's Maximum speed.
    static func spokenKm(_ kmh: String) -> String { TextCatalog.string("main_speed_spoken_km", kmh) }
    static func spokenMi(_ mph: String, _ kmh: String) -> String { TextCatalog.string("main_speed_spoken_mi", mph, kmh) }
    /// main_speed_set: a Maximum speed button, spoken.
    public static func speedSet(_ spoken: String) -> String { TextCatalog.string("main_speed_set", spoken) }
    /// main_value_standing_start: a kick-start speed of 0.
    public static var standingStart: String { t("main_value_standing_start") }
    /// dashboard_about, dashboard_range_left: the battery card's "about 22 mi left".
    public static func about(_ figure: String) -> String { TextCatalog.string("dashboard_about", figure) }
    public static func rangeLeft(_ distance: String) -> String { TextCatalog.string("dashboard_range_left", distance) }
    /// The em dash of a reading that isn't available.
    static let dash = "—"

    // The Units settings (MoreScreen.units, strings_more.xml).
    /// more_units_title.
    public static var title: String { t("more_units_title") }
    /// more_units_distance, more_units_miles, more_units_km, more_units_both.
    public static var distance: String { t("more_units_distance") }
    public static var miles: String { t("more_units_miles") }
    public static var kilometres: String { t("more_units_km") }
    public static var both: String { t("more_units_both") }
    /// more_units_temperature, more_units_celsius, more_units_fahrenheit.
    public static var temperature: String { t("more_units_temperature") }
    public static var celsiusOption: String { t("more_units_celsius") }
    public static var fahrenheitOption: String { t("more_units_fahrenheit") }
}

/// Android's two unit preferences, by their exact names, values and defaults (PrefsRegistry's "units" and
/// "temperature_unit", read through Prefs).
public enum UnitPreferences {
    /// Distance and speed: "mi" (Android's default), "km" or "dual" (both, miles first).
    public static let unitsKey = PrefsRegistry.App.units.name
    public static let unitsDefault = PrefsRegistry.App.units.defaultValue!
    public static let unitsValues = PrefsRegistry.App.units.rule.choices
    /// Temperature: "c" (Android's default) or "f".
    public static let temperatureKey = PrefsRegistry.App.temperatureUnit.name
    public static let temperatureDefault = PrefsRegistry.App.temperatureUnit.defaultValue!
    public static let temperatureValues = PrefsRegistry.App.temperatureUnit.rule.choices

    /// The settings rows' options, as MoreScreen.units lists them: (label, stored value). Worded when read, so the
    /// choices follow a language switch (#1036 r2 F04).
    public static var unitsOptions: [(label: String, value: String)] {
        [(UnitWords.miles, "mi"), (UnitWords.kilometres, "km"), (UnitWords.both, "dual")]
    }
    public static var temperatureOptions: [(label: String, value: String)] {
        [(UnitWords.celsiusOption, "c"), (UnitWords.fahrenheitOption, "f")]
    }

    /// The stored distance setting, Android's default when there's none or it isn't one Android knows.
    public static func units(_ defaults: UserDefaults = .standard) -> String {
        Prefs(UserDefaultsPrefStorage(defaults)).valid(PrefsRegistry.App.units) ?? unitsDefault
    }

    /// The stored temperature setting, Android's default when there's none or it isn't one Android knows.
    public static func temperature(_ defaults: UserDefaults = .standard) -> String {
        Prefs(UserDefaultsPrefStorage(defaults)).valid(PrefsRegistry.App.temperatureUnit) ?? temperatureDefault
    }

    /// A stored value as one of Android's ("mi", "km", "dual"), else Android's default, so a choice always shows.
    public static func normalizedUnits(_ value: String?) -> String {
        value.flatMap { unitsValues.contains($0) ? $0 : nil } ?? unitsDefault
    }

    /// A stored value as one of Android's ("c", "f"), else Android's default.
    public static func normalizedTemperature(_ value: String?) -> String {
        value.flatMap { temperatureValues.contains($0) ? $0 : nil } ?? temperatureDefault
    }

    /// MoreScreen.unitsSummary's units part: "mi", "km" or "mi + km", then "°C" or "°F".
    public static func summary(units: String, temperature: String) -> String {
        (units == "km" ? "km" : units == "dual" ? "mi + km" : "mi") + " · " + (temperature == "f" ? "°F" : "°C")
    }
}

/// A shown value and where its unit sits, for the tiles: the number drawn large and the unit small, and with both
/// units the metric reading as a second line (ReadingUnits.gaugeParts: amount, unit, secondary).
public struct ShownValue: Equatable, Sendable {
    public let number: String
    public let unit: String
    /// With both units, the metric reading ("25.0 km/h"), else "".
    public let secondary: String

    public init(number: String, unit: String, secondary: String = "") {
        self.number = number; self.unit = unit; self.secondary = secondary
    }

    public var text: String {
        let first = unit.isEmpty ? number : UnitWords.quantity(number, unit)
        return secondary.isEmpty ? first : UnitWords.dual(first, secondary)
    }

    /// The spaces a language's fmt_quantity may put between a number and its unit: a space, a no-break space (U+00A0:
    /// de, es, fr, it, nl, pt, sv, tr) or a narrow one (U+202F), as ReadingUnits.firstSpace and lastSpace take.
    public static let unitSpaces: Set<Character> = [" ", "\u{00A0}", "\u{202F}"]

    /// ReadingUnits.gaugeParts (English: its Formatted and plain paths agree): split at the first space after a digit
    /// (any of unitSpaces, #1036 r1 F10); the unit, then a " / " starts the secondary reading. "15.5 mph / 25.0 km/h" is
    /// {"15.5", "mph", "25.0 km/h"}, "25.0 km/h" is {"25.0", "km/h", ""}; a value with no such space is its own amount.
    public static func gauge(_ text: String) -> ShownValue {
        guard let space = text.firstIndex(where: { unitSpaces.contains($0) }), space > text.startIndex,
              text[text.index(before: space)].isASCII, text[text.index(before: space)].isNumber else {
            return ShownValue(number: text, unit: "")
        }
        let amount = String(text[..<space])
        var unit = String(text[text.index(after: space)...]).trimmingCharacters(in: .whitespaces)
        var secondary = ""
        if let dual = unit.range(of: " / ") {
            secondary = String(unit[dual.upperBound...])
            unit = String(unit[..<dual.lowerBound])
        }
        return ShownValue(number: amount, unit: unit, secondary: secondary)
    }

    /// Splits "number unit" text at its last space (any of unitSpaces: ReadingUnits.lastSpace), as ReadingUnits.smallPart:
    /// no slash, a unit of at most five characters starting with a letter, % or °, and a digit before the space;
    /// otherwise the whole text is one size.
    public static func split(_ text: String) -> ShownValue {
        guard !text.contains("/"), let space = text.lastIndex(where: { unitSpaces.contains($0) }), space > text.startIndex else {
            return ShownValue(number: text, unit: "")
        }
        let unit = String(text[text.index(after: space)...]), number = String(text[..<space])
        guard let first = unit.first, !unit.isEmpty, unit.utf16.count <= 5, first.isLetter || first == "%" || first == "°",
              number.last?.isNumber == true else { return ShownValue(number: text, unit: "") }
        return ShownValue(number: number, unit: unit)
    }

    /// The secondary reading split for drawing: its number and its unit ("25.0", "km/h").
    public var secondaryParts: ShownValue { ShownValue.gauge(secondary) }
}

/// DisplayUnits.java: speeds and distances in the rider's units. `units` is the preference: "mi", "km" or "dual".
public enum DisplayUnits {
    /// DisplayUnits.KM_PER_MILE.
    public static let kmPerMile = 1.609344

    /// Fmt.decimal(Locale.US, value, decimals): "NaN" and "Infinity" as Java's String.format writes them.
    static func fixed(_ value: Double, _ decimals: Int) -> String { Fmt.decimal(.us, value, decimals) }

    static func choose(_ metric: String, _ imperial: String, _ units: String) -> String {
        if units == "km" { return metric }
        return units == "dual" ? UnitWords.dual(imperial, metric) : imperial
    }

    /// A speed at one decimal: "15.5 mph", "25.0 km/h" or "15.5 mph / 25.0 km/h".
    public static func speed(_ kmh: Double, units: String) -> String {
        choose(UnitWords.quantity(fixed(kmh, 1), UnitWords.kmh), UnitWords.quantity(fixed(kmh / kmPerMile, 1), UnitWords.mph), units)
    }

    /// A speed range: "8–20 km/h" or "5.0–12.4 mph".
    public static func speedRange(_ minimumKmh: Int, _ maximumKmh: Int, units: String) -> String {
        choose(UnitWords.range(String(minimumKmh), String(maximumKmh), UnitWords.kmh),
               UnitWords.range(fixed(Double(minimumKmh) / kmPerMile, 1), fixed(Double(maximumKmh) / kmPerMile, 1), UnitWords.mph), units)
    }

    /// featureValue: a speed setting's value in the rider's units ("25 km/h", "15.5 mph"); any other value, and a speed
    /// cap's 0 (Off), is the catalogue's label. Display only: the value sent stays `value`, in km/h.
    public static func featureValue(_ feature: ScooterCommands.Feature, _ value: Int, units: String) -> String {
        if feature.unit != UnitWords.kmh || (value == 0 && feature.zeroIsOff) { return feature.valueLabel(value) }
        return choose(UnitWords.quantity(String(value), UnitWords.kmh), UnitWords.quantity(fixed(Double(value) / kmPerMile, 1), UnitWords.mph), units)
    }

    /// featureValueText: the same in the shown language. Any value but a speed is the catalogue's label translated
    /// (Feature.valueText: OptionText.shown), as Android's feature.valueText; a speed is featureValue's, whose words
    /// (the units) are already the shown language's (#867 r2).
    public static func featureValueText(_ feature: ScooterCommands.Feature, _ value: Int, units: String) -> String {
        feature.unit != UnitWords.kmh || (value == 0 && feature.zeroIsOff) ? feature.valueText(value) : featureValue(feature, value, units: units)
    }

    /// sliderEnds: a slider's two range ends, {low, high}. A speed's low end is its number alone; Off stays Off.
    public static func sliderEnds(_ feature: ScooterCommands.Feature, units: String) -> [String] {
        let high = featureValueText(feature, feature.max, units: units)
        if feature.unit != UnitWords.kmh || (feature.min == 0 && feature.zeroIsOff) {
            return [featureValueText(feature, feature.min, units: units), high]
        }
        let metric = String(feature.min), imperial = fixed(Double(feature.min) / kmPerMile, 1)
        return [choose(metric, units == "dual" ? UnitWords.quantity(imperial, UnitWords.mph) : imperial, units), high]
    }

    private static let metricPattern = try! NSRegularExpression(pattern: "([0-9]+(?:\\.[0-9]+)?) (km/h|km)\\b")

    /// metricText: every "N km" and "N km/h" in a reading's text in the rider's units ("12.50 km" → "7.77 mi"), two
    /// decimals; with both, "7.77 mi / 12.50 km". In km the text is returned as it is while Volt is English; in another
    /// language each metric quantity is written again in its separators (metricOnly).
    public static func metricText(_ text: String?, units: String) -> String? {
        if let text, units == "km", !Fmt.legacy { return metricOnly(text) }
        guard let text, units != "km" else { return text }
        let ns = text as NSString
        var out = "", last = 0
        for match in metricPattern.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            out += ns.substring(with: NSRange(location: last, length: match.range.location - last))
            let digits = ns.substring(with: match.range(at: 1)), unit = ns.substring(with: match.range(at: 2))
            let amount = Double(digits)! / kmPerMile
            let converted = UnitWords.quantity(fixed(amount, 2), unit == "km/h" ? UnitWords.mph : UnitWords.mi)
            out += choose(metric(digits, unit, matched: ns.substring(with: match.range)), converted, units)
            last = match.range.location + match.range.length
        }
        return out + ns.substring(from: last)
    }

    /// metricText in km for a shown language other than English: each metric quantity written again (metric).
    static func metricOnly(_ text: String) -> String {
        let ns = text as NSString
        var out = "", last = 0
        for match in metricPattern.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            out += ns.substring(with: NSRange(location: last, length: match.range.location - last))
            out += metric(ns.substring(with: match.range(at: 1)), ns.substring(with: match.range(at: 2)), matched: ns.substring(with: match.range))
            last = match.range.location + match.range.length
        }
        return out + ns.substring(from: last)
    }

    /// DisplayUnits.metric: a matched metric quantity ("12.5 km", "15.0 km/h") through Fmt, so a shown language writes
    /// it with its own separator. Only a number Telemetry wrote (that many decimals) is written again; anything else
    /// ("012.5") stays as matched. In English the result is the matched text.
    static func metric(_ digits: String, _ unit: String, matched: String) -> String {
        guard let amount = Double(digits) else { return matched }
        for decimals in 0...6 where JavaFormat.fixed(amount, decimals) == digits {
            return UnitWords.quantity(fixed(amount, decimals), unit == "km/h" ? UnitWords.kmh : UnitWords.km)
        }
        return matched
    }

    // MARK: the Maximum speed card (MainActivity's speed card)

    /// The card's number: whole km/h in km, else whole mph (half up, Math.round).
    public static func topSpeedNumber(_ kmh: Int, units: String) -> String {
        units == "km" ? String(kmh) : String(Int64((Double(kmh) / kmPerMile).rounded(.toNearestOrAwayFromZero)))
    }

    /// The card's unit line: "km/h", "mph", or with both units "mph · 25 km/h" (plain "mph" with no reading).
    public static func topSpeedUnit(_ kmh: Int?, units: String) -> String {
        if units == "km" { return UnitWords.kmh }
        if units == "dual", let kmh { return UnitWords.speedUnitDual(String(kmh)) }
        return UnitWords.mph
    }

    /// The card's speed for VoiceOver: "25 kilometers per hour", or "16 miles per hour, 25 kilometers per hour".
    public static func topSpeedSpoken(_ kmh: Int, units: String) -> String {
        units == "km" ? UnitWords.spokenKm(String(kmh)) : UnitWords.spokenMi(topSpeedNumber(kmh, units: units), String(kmh))
    }
}

/// DisplayTemperature.java: temperatures in the rider's unit. Telemetry, stored readings and commands stay in Celsius.
public enum DisplayTemperature {
    /// Temperature quantities only (temperature_c and *_temperature_c), never exposure durations or status fields.
    public static func isTemperature(_ key: String?) -> Bool {
        key == "temperature_c" || (key?.hasSuffix("_temperature_c") ?? false)
    }

    /// The unit symbol: "°F" for "f", else "°C".
    public static func symbol(_ preference: String) -> String { preference == "f" ? UnitWords.fahrenheit : UnitWords.celsius }

    public static func fromCelsius(_ celsius: Double, _ preference: String) -> Double {
        preference == "f" ? celsius * 1.8 + 32 : celsius
    }

    public static func toCelsius(_ displayed: Double, _ preference: String) -> Double {
        preference == "f" ? (displayed - 32) / 1.8 : displayed
    }

    /// A reading's number as Fmt writes it (Locale.US in English), never a visually negative zero.
    static func number(_ value: Double, _ decimals: Int) -> String {
        let precision = Swift.max(0, Swift.min(6, decimals))
        // Math.pow(10, -precision) for 0...6: exact powers, written out so no libm difference can arise.
        let half = 0.5 * [1.0, 0.1, 0.01, 0.001, 0.0001, 0.00001, 0.000001][precision]
        return Fmt.decimal(.us, abs(value) < half ? 0 : value, precision)
    }

    /// A value and its unit ("24 °C", "75 °F"), or an em dash when no finite reading is available.
    public static func format(_ celsius: Double?, _ preference: String, decimals: Int) -> String {
        guard let celsius else { return UnitWords.dash }
        let shown = fromCelsius(celsius, preference)
        guard shown.isFinite else { return UnitWords.dash }
        return UnitWords.quantity(number(shown, decimals), symbol(preference))
    }

    /// A range sharing one unit ("20–24 °C"); a missing endpoint leaves it unavailable.
    public static func range(_ low: Double?, _ high: Double?, _ preference: String, decimals: Int) -> String {
        guard let low, let high else { return UnitWords.dash }
        let a = fromCelsius(low, preference), b = fromCelsius(high, preference)
        guard a.isFinite, b.isFinite else { return UnitWords.dash }
        return UnitWords.range(number(a, decimals), number(b, decimals), symbol(preference))
    }
}

/// How each screen shows a reading in the rider's units, as Android's screens do.
public enum ReadingText {
    /// DashboardScreen.format for a reading with a number: temperatures in whole degrees, speeds at one decimal, a
    /// *_km distance at two ("100.00 mi"); anything else is its text (metricText). nil: not a unit reading.
    public static func dashboard(key: String, number: Double, units: String, temperature: String) -> String? {
        if DisplayTemperature.isTemperature(key) { return DisplayTemperature.format(number, temperature, decimals: 0) }
        if key.hasSuffix("_kmh") { return DisplayUnits.speed(number, units: units) }
        // String.format(Locale.US, "%.2f km", number): metricText writes it again in the rider's units and language.
        if key.hasSuffix("_km") { return DisplayUnits.metricText(JavaFormat.fixed(number, 2) + " km", units: units) }
        return nil
    }

    /// StatsScreen.display's unit rules (Live Stats, the iPhone's More readings): temperatures in the unit setting;
    /// the stored text worded as Live Stats words it (Telemetry.displayValue: "Locked", "36,5 V" in German); a speed or
    /// distance reading in mi as its miles at two decimals, with both units as "value  /  miles"; the stored trips' text
    /// through metricText. `value` is the reading's text, `number` its metric number. `worded` false keeps the stored
    /// text as Home's reading cards show it (DashboardScreen.format has no displayValue: "Locked (1)", "36.5 V"), its
    /// metric speeds and distances written in the shown language's separators as DashboardScreen.format's metricText
    /// and DisplayUnits.speed write them ("25,0 km/h" in German; the same text in English, #1036 r1 F06).
    public static func liveStats(key: String, value stored: String?, number: Double?, units: String, temperature: String,
                                 worded: Bool = true) -> String? {
        guard let stored else { return nil }
        if DisplayTemperature.isTemperature(key), let number { return DisplayTemperature.format(number, temperature, decimals: 0) }
        let value: String = worded ? Telemetry.displayValue(key, stored, number) ?? stored : stored
        if key == "stored_trips" { return DisplayUnits.metricText(value, units: units) }
        // Home's stored text, its km and km/h quantities in the shown language (DisplayUnits.metricOnly).
        let metric = worded ? value : DisplayUnits.metricText(value, units: "km") ?? value
        guard let number, units != "km" else { return metric }
        let speed = key.hasSuffix("_kmh"), distance = key.hasSuffix("_km")
        if !speed && !distance { return value }
        let converted = UnitWords.quantity(DisplayUnits.fixed(number / DisplayUnits.kmPerMile, 2), speed ? UnitWords.mph : UnitWords.mi)
        return units == "dual" ? UnitWords.statsDual(metric, converted) : converted
    }
}
