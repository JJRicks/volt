// Data's tabs (Android's StatsScreen, StatsCharts, StatsFavouriteOrder, StatsLabels): the rules the iPhone's pages
// follow, free of any screen. The favourites' order (readings and charts mixed, as the rider arranged them), the chart
// windows, the units a chart draws in, and the Overview card's words.
import Foundation

/// StatsFavouriteOrder.java: one order for starred readings ("reading:<key>") and starred charts ("chart:<key>"),
/// stored as one "\n"-joined string (stats_favourite_order). A favourite not in the saved order goes at the end, in the
/// catalogue's order; one the catalogue no longer lists is left out.
public enum StatsFavouriteOrder {
    public static func resolve(_ saved: String?, readings: Set<String>, charts: Set<String>, catalog: [String]) -> [String] {
        var available: [String] = []
        for key in catalog {
            if readings.contains(key) && !available.contains("reading:" + key) { available.append("reading:" + key) }
            if charts.contains(key) && !available.contains("chart:" + key) { available.append("chart:" + key) }
        }
        var result: [String] = []
        if let saved {
            for id in saved.components(separatedBy: "\n") {
                if let at = available.firstIndex(of: id) { available.remove(at: at); result.append(id) }
            }
        }
        return result + available
    }

    /// One step up (direction < 0) or down; false when it can't move.
    @discardableResult
    public static func move(_ order: inout [String], _ id: String, _ direction: Int) -> Bool {
        guard let index = order.firstIndex(of: id) else { return false }
        let target = index + direction.signum()
        if target < 0 || target >= order.count || index == target { return false }
        order.swapAt(index, target)
        return true
    }

    public static func encode(_ order: [String]) -> String { order.joined(separator: "\n") }
}

/// The Data page's stored choices, under Android's names (StatsScreen, StatsCharts).
public enum StatsKeys {
    public static let section = "stats_section", favourites = "stats_favourites", chartFavourites = "stats_chart_favourites"
    public static let favouriteOrder = "stats_favourite_order", chartWindow = "stats_chart_window", chartQuery = "stats_chart_query"
    public static let query = "stats_query", density = "stats_density"
    public static func group(_ name: String) -> String { "stats_group_" + name }
    public static func chartGroup(_ name: String) -> String { "stats_chart_group_" + name }
    /// StatsScreen.SECTIONS: the stored ids (English), in tab order.
    public static let sections = ["Overview", "Readings", "Charts", "Diagnostics"]
    /// The first section, where a fresh start or a long absence opens Data (MainActivity.expireStatsSection).
    public static var overview: String { sections[0] }
    /// The last section, where Service's Diagnostics & connection activity row opens Data (MainActivity.openDiagnostics).
    public static var diagnostics: String { sections[3] }
    /// StatsScreen.validSection.
    public static func validSection(_ section: String?) -> String { sections.contains(section ?? "") ? section! : "Overview" }
}

/// StatsCharts' windows and the units its charts draw in.
public enum StatsChartRules {
    /// StatsCharts.WINDOWS (0: all retained history); the stored choice is the index.
    public static let windows: [Int64] = [120_000, 600_000, 3_600_000, 21_600_000, 86_400_000, 604_800_000, 2_592_000_000, 0]
    /// StatsLabels.WINDOW_LABELS' catalog keys, in windows' order.
    public static let windowLabelKeys = ["stats_window_2_min", "stats_window_10_min", "stats_window_1_hour", "stats_window_6_hours",
                                         "stats_window_24_hours", "stats_window_7_days", "stats_window_30_days", "stats_window_all"]
    public static func windowLabels() -> [String] { windowLabelKeys.map { TextCatalog.string($0) } }
    /// The saved index, held to the list (StatsCharts: Math.max(0, Math.min(WINDOWS.length - 1, saved))).
    public static func windowIndex(_ saved: Int) -> Int { Swift.max(0, Swift.min(windows.count - 1, saved)) }

    /// The live tail's limits (StatsCharts.Card.update): at most 120 points, and no older than 2 minutes (or the window).
    public static let tailPoints = 120
    public static let tailSpanMs: Int64 = 120_000
    /// How often a shown chart asks the history again (StatsCharts.Card.update: 5 s).
    public static let queryEveryMs: Int64 = 5_000
    /// The simulation's span for "All" (StatsCharts: a day).
    public static let simulationAllMs: Int64 = 86_400_000

    static func miles(_ units: String) -> Bool { units != "km" }

    /// StatsCharts.number: the value in the rider's units (temperatures, speeds and distances).
    public static func number(_ key: String, _ value: Double, units: String, temperature: String) -> Double {
        if DisplayTemperature.isTemperature(key) { return DisplayTemperature.fromCelsius(value, temperature) }
        if (key.hasSuffix("_kmh") || key.hasSuffix("_km")) && miles(units) { return value / RideStore.kmPerMile }
        return value
    }

    /// StatsCharts.unit: the stored unit code the chart is drawn in ("mph", "°F", "V").
    public static func unit(_ key: String, units: String, temperature: String) -> String {
        if DisplayTemperature.isTemperature(key) { return temperature == "f" ? "°F" : "°C" }
        if miles(units) {
            if key.hasSuffix("_kmh") { return "mph" }
            if key.hasSuffix("_km") { return "mi" }
        }
        return HistoryCatalog.unitFor(key)
    }

    /// StatsLabels.unitSymbol: a stored unit code's shown symbol (UnitCode); any other code as it is.
    public static func unitSymbol(_ code: String) -> String {
        let keys: [String: String] = ["km/h": "units_kmh", "mph": "units_mph", "km": "units_km", "mi": "units_mi", "V": "units_volt",
                                      "A": "units_amp", "W": "units_watt", "Wh": "units_watt_hour", "Ah": "units_amp_hour",
                                      "°C": "units_celsius", "°F": "units_fahrenheit", "Time": "readings_unit_time", "min": "units_minute"]
        guard let key = keys[code] else { return code }
        return TextCatalog.string(key)
    }

    /// StatsCharts.value: the latest value line's number ("%.0f" from 1000, else "%.1f") with its unit's symbol.
    public static func value(_ key: String, _ raw: Double, units: String, temperature: String) -> String {
        let n = number(key, raw, units: units, temperature: temperature)
        let digits = Swift.abs(n) >= 1000 ? 0 : 1
        let shown = JavaFormat.fixed(n, digits)
        let code = unit(key, units: units, temperature: temperature)
        return code.isEmpty ? shown : TextCatalog.string("fmt_quantity", shown, unitSymbol(code))
    }

    /// The chart's latest-value line (StatsCharts.Card.update): not reported, the sample's, live, or last seen at `when`.
    public static func latest(_ key: String, number: Double?, live: Bool, simulating: Bool, when: String,
                              units: String, temperature: String) -> String {
        guard let number else { return TextCatalog.string("common_not_reported") }
        let v = value(key, number, units: units, temperature: temperature)
        if simulating { return TextCatalog.string("stats_chart_sample", v) }
        if live { return TextCatalog.string("stats_chart_live", v) }
        return TextCatalog.string("stats_chart_last_seen", v, when)
    }

    /// ScooterSimulation.historyValue's parked shape (the simulation's chart preview, never stored): a gentle wave for
    /// power, voltage and temperature, battery and odometer counting back, anything else its current value.
    /// `fraction` runs 0...1 across the window. Uses sin: compare within 1e-9.
    public static func simulationValue(_ key: String, base: Double, fraction: Double) -> Double {
        switch key {
        case "power_w": return base + 5 * sin(fraction * 24)
        case "voltage_v": return base + 0.15 * sin(fraction * 18)
        case "temperature_c": return base + 0.6 * sin(fraction * 8)
        case "battery_health_percent": return Swift.min(100, base + 1 - fraction)
        case "battery_percent": return Swift.min(100, base + 8 * (1 - fraction))
        case "odometer_km": return Swift.max(0, base - 3 * (1 - fraction))
        default: return base
        }
    }

    /// ScooterService.simulationHistory: 120 generated points across [from, to], none stored. `value` is the scene's
    /// shape (SimulationScene.historyValue: key, base, fraction, seconds before the latest); Parked's by default.
    public static func simulationHistory(_ key: String, base: Double?, from: Int64, to: Int64,
                                         value: ((String, Double, Double, Double) -> Double)? = nil) -> [HistoryPoint] {
        guard let base, base.isFinite, to > from else { return [] }
        var points: [HistoryPoint] = []
        let span = Double(to) - Double(from)
        for i in 0..<120 {
            let fraction = Double(i) / 119
            let wall = from + Int64(span * fraction)
            let before = span * (1 - fraction) / 1000
            let v = value?(key, base, fraction, before) ?? simulationValue(key, base: base, fraction: fraction)
            points.append(HistoryPoint(wallMs: wall, value: v, gapBefore: false))
        }
        return points
    }
}

/// StatsLabels.matchesShown and NaveeModels.displayFold: Readings' second search, by a row's text in the shown language
/// (its name, full name and group), when the English match missed. In English the shown text is what the first search
/// already looked at, so nothing is added (Fmt.legacy).
public enum StatsSearch {
    public static func matchesShown(_ query: String, _ shown: [String], language: String = TextCatalog.language) -> Bool {
        language != "en" && folded(query, shown, language: language)
    }

    /// StatsLabels.folded: whether any of shown holds query, both folded; an empty query matches nothing.
    public static func folded(_ query: String, _ shown: [String], language: String = TextCatalog.language) -> Bool {
        let needle = displayFold(query.trimmingCharacters(in: .whitespaces), language: language)
        if needle.isEmpty { return false }
        return shown.contains { displayFold($0, language: language).contains(needle) }
    }

    /// NaveeModels.displayFold: lower case by the shown language's rules (Turkish İ is i), accents stripped, then
    /// ScooterModels.fold, so "ninos" finds "Niños". Only accents go: a non-spacing mark on a Latin, Greek or Cyrillic
    /// letter (NFD); every other mark stays (Devanagari vowel signs, Thai tones, Japanese dakuten), recomposed (NFC).
    public static func displayFold(_ text: String, language: String = TextCatalog.language) -> String {
        let split = text.lowercased(with: Locale(identifier: language)).decomposedStringWithCanonicalMapping
        var out = String.UnicodeScalarView()
        var accented = false
        for c in split.unicodeScalars {
            if c.properties.generalCategory == .nonspacingMark {
                if accented { continue }
            } else {
                accented = latinGreekOrCyrillic(c)
            }
            out.append(c)
        }
        return ScooterModels.fold(String(out).precomposedStringWithCanonicalMapping)
    }

    /// Character.UnicodeScript LATIN, GREEK or CYRILLIC, by the scripts' letter blocks (a digit or punctuation is
    /// COMMON: its mark stays).
    static func latinGreekOrCyrillic(_ c: Unicode.Scalar) -> Bool {
        let v = c.value
        let latin: [ClosedRange<UInt32>] = [0x41...0x5A, 0x61...0x7A, 0xAA...0xAA, 0xBA...0xBA, 0xC0...0xD6, 0xD8...0xF6,
                                            0xF8...0x24F, 0x250...0x2AF, 0x1D00...0x1D7F, 0x1E00...0x1EFF, 0x2C60...0x2C7F,
                                            0xA720...0xA7FF, 0xAB30...0xAB6F, 0xFF21...0xFF3A, 0xFF41...0xFF5A]
        let greek: [ClosedRange<UInt32>] = [0x370...0x373, 0x376...0x377, 0x37B...0x37D, 0x37F...0x3FF, 0x1F00...0x1FFF]
        let cyrillic: [ClosedRange<UInt32>] = [0x400...0x52F, 0x1C80...0x1C8F, 0x2DE0...0x2DFF, 0xA640...0xA69F]
        return (latin + greek + cyrillic).contains { $0.contains(v) }
    }
}

/// MainActivity's Live Stats return (expireStatsSection, markStatsAway, markStatsActive): a brief absence keeps Data's
/// section; ten seconds away, a restart of the phone or a fresh start of Volt opens it on Overview again.
public enum StatsSectionReturn {
    /// MainActivity.STATS_RETENTION_MS.
    public static let retentionMs: Int64 = 10_000

    /// expireStatsSection: with no away clock, only a fresh start (retainActive false) expires; with one, ten seconds
    /// (or a clock that went back) or another boot does.
    public static func expired(awayAtMs: Int64, awayBoot: Int, nowMs: Int64, boot: Int, retainActive: Bool) -> Bool {
        if awayAtMs < 0 { return !retainActive }
        return nowMs < awayAtMs || nowMs - awayAtMs >= retentionMs || awayBoot != boot
    }
}
