// The range and rides display text (ports of RideText.java, RangeFigure.java's numeric path and the parts of Fmt.java
// they use). Every word and template the rides screens show comes from `RideWords`, which reads the text catalog
// (Text/TextCatalog.swift). Numbers round half up, as Java's String.format does (JavaFormat.fixed).

/// The catalog entries for range and rides, under the Android names. Templates come back in Java's form ("%1$s"),
/// as RideFormatted.compose (Fmt.compose's port) reads them.
public enum RideWords {
    /// fmt_quantity, fmt_dual: "12.5 km/h", "7.8 mph / 12.5 km/h".
    static var quantity: String { TextCatalog.template("fmt_quantity") }
    static var dual: String { TextCatalog.template("fmt_dual") }
    /// rides_efficiency_net, rides_efficiency_throughput: "54.3 Wh/mi · net".
    static var efficiencyNet: String { TextCatalog.template("rides_efficiency_net") }
    static var efficiencyThroughput: String { TextCatalog.template("rides_efficiency_throughput") }
    /// units_km, units_mi, units_kmh, units_mph.
    static var km: String { UnitWords.km }
    static var mi: String { UnitWords.mi }
    static var kmh: String { UnitWords.kmh }
    static var mph: String { UnitWords.mph }
    /// units_watt_hour; RidesScreen's own efficiency symbols are data symbols shown as they are (as in the Java).
    static var wattHour: String { TextCatalog.string("units_watt_hour") }
    static let whPerKm = "Wh/km", whPerMile = "Wh/mi"
}

/// Display text with where its numbers and unit symbols sit (Formatted.java): half-open UTF-16 offsets, in text order.
public struct RideFormatted: Equatable, Sendable, CustomStringConvertible {
    public let text: String
    public let numberRanges: [Int]
    public let unitRanges: [Int]
    public var description: String { text }

    static func number(_ digits: String) -> RideFormatted { RideFormatted(text: digits, numberRanges: [0, digits.utf16.count], unitRanges: []) }
    static func unit(_ symbol: String) -> RideFormatted { RideFormatted(text: symbol, numberRanges: [], unitRanges: [0, symbol.utf16.count]) }
    static func plain(_ text: String) -> RideFormatted { RideFormatted(text: text, numberRanges: [], unitRanges: []) }
    /// A value shown whole, with no unit to set apart ("73%": Fmt.percent's sign is part of its template).
    public static func whole(_ text: String) -> RideFormatted { plain(text) }
    /// Fmt.percent(Fmt.number(number)): the number (its sign included) marked, the percent sign set apart, as Just back's
    /// Battery tile draws it smaller ("−13" large, "%" small).
    public static func percent(_ number: String) -> RideFormatted { compose(TextCatalog.template("fmt_percent"), .number(number)) }

    /// Fmt.compose: a template's %N$s filled with structured parts, keeping every part's ranges; %% is a percent sign.
    static func compose(_ template: String, _ parts: RideFormatted...) -> RideFormatted {
        var text = "", length = 0, numbers: [Int] = [], units: [Int] = []
        let chars = Array(template)
        var i = 0
        while i < chars.count {
            if chars[i] == "%", i + 1 < chars.count, chars[i + 1] == "%" { text += "%"; length += 1; i += 2; continue }
            if chars[i] == "%", i + 3 < chars.count, let n = chars[i + 1].wholeNumberValue, chars[i + 2] == "$", chars[i + 3] == "s",
               n >= 1, n <= parts.count {
                let part = parts[n - 1]
                numbers += part.numberRanges.map { $0 + length }
                units += part.unitRanges.map { $0 + length }
                text += part.text; length += part.text.utf16.count
                i += 4; continue
            }
            text.append(chars[i]); length += String(chars[i]).utf16.count; i += 1
        }
        return RideFormatted(text: text, numberRanges: numbers, unitRanges: units)
    }

    static func quantity(_ number: RideFormatted, _ unit: RideFormatted) -> RideFormatted { compose(RideWords.quantity, number, unit) }
    static func dual(_ imperial: RideFormatted, _ metric: RideFormatted) -> RideFormatted { compose(RideWords.dual, imperial, metric) }
    /// Fmt.decimalNumber(Locale.US, value, decimals). A value that isn't finite reads as Java's String.format writes it:
    /// "NaN", "Infinity" or "-Infinity" (never a trap: a corrupted ride can carry one).
    static func decimal(_ value: Double, _ decimals: Int) -> RideFormatted {
        if value.isNaN { return number("NaN") }
        if value.isInfinite { return number(value < 0 ? "-Infinity" : "Infinity") }
        return number(JavaFormat.fixed(value, Swift.max(0, Swift.min(6, decimals))))
    }
}

/// The Rides screen's measured values (RideText.java). `units` is the preference: "mi", "km" or "dual".
public enum RideText {
    /// A distance: "1.24 mi", "2.00 km" or "1.24 mi / 2.00 km" (2 decimals unless given).
    public static func distance(_ km: Double, units: String, decimals: Int = 2) -> RideFormatted {
        let metric = RideFormatted.quantity(.decimal(km, decimals), .unit(RideWords.km))
        let miles = RideFormatted.quantity(.decimal(km / RideStore.kmPerMile, decimals), .unit(RideWords.mi))
        return units == "dual" ? .dual(miles, metric) : units == "km" ? metric : miles
    }

    /// A speed: "15.5 mph", "25.0 km/h" or "15.5 mph / 25.0 km/h".
    public static func speed(_ kmh: Double, units: String) -> RideFormatted {
        let metric = RideFormatted.quantity(.decimal(kmh, 1), .unit(RideWords.kmh))
        let miles = RideFormatted.quantity(.decimal(kmh / RideStore.kmPerMile, 1), .unit(RideWords.mph))
        return units == "dual" ? .dual(miles, metric) : units == "km" ? metric : miles
    }

    /// A reading with a unit symbol the screen names ("Wh").
    public static func quantity(_ value: Double, unit: String, decimals: Int) -> RideFormatted {
        .quantity(.decimal(value, decimals), .unit(unit))
    }

    /// Energy per distance with the word for how it was worked out: "54.3 Wh/mi · net".
    public static func efficiency(perKm: Double, perMile: Double, net: Bool, units: String) -> RideFormatted {
        let metric = quantity(perKm, unit: RideWords.whPerKm, decimals: 1), miles = quantity(perMile, unit: RideWords.whPerMile, decimals: 1)
        let value = units == "dual" ? RideFormatted.dual(miles, metric) : units == "km" ? metric : miles
        return .compose(net ? RideWords.efficiencyNet : RideWords.efficiencyThroughput, value)
    }
}

/// The range figure every glanceable range shows (RangeFigure.java): whole numbers in the rider's units.
/// Not ported: a reading with text but no number (DisplayUnits.metricText).
public enum RangeFigure {
    /// A remaining range in km as the units show it, rounded to whole numbers, half up.
    public static func of(_ km: Double, units: String) -> RideFormatted {
        let metric = RideFormatted.quantity(.decimal(km, 0), .unit(RideWords.km))
        if units == "km" { return metric }
        let miles = RideFormatted.quantity(.decimal(km / RideStore.kmPerMile, 0), .unit(RideWords.mi))
        return units == "dual" ? .dual(miles, metric) : miles
    }

    /// The first unit alone, where both units do not fit.
    public static func primary(_ km: Double, units: String) -> RideFormatted { of(km, units: units == "dual" ? "mi" : units) }

    /// HubText.recordingRangeValue: the figure marked as an estimate as riding mode's range chips mark one (riding_approx):
    /// "≈ 23 mi", "≈ 23 mi / 37 km" with both units.
    public static func approx(_ km: Double, units: String) -> RideFormatted { .compose(TextCatalog.template("riding_approx"), of(km, units: units)) }

    /// HubText.recordingRangeShort: the first unit alone ("≈ 23 mi").
    public static func approxPrimary(_ km: Double, units: String) -> RideFormatted {
        .compose(TextCatalog.template("riding_approx"), primary(km, units: units))
    }
}
