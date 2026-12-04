// DashboardScreen.options' rules, ported: the title and note a Save keeps (applyTitle, editText), the time-window
// choices and their labels (windowOptions, shortWindow), the capacity card's comparison (rating, ratingLabel,
// advertisedCapacity's field), the gauge's scale (scaleSummary, scale, GaugeScaleInput), and whether an overview card
// follows Settings › Home style's two readings (HomeReadings.followsHome, resetsHome).

import Foundation

public enum WidgetOptions {
    /// The title field's and a note's longest text (options' LengthFilter(80); editText's 1200 for a note).
    public static let titleLimit = 80, noteLimit = 1200

    /// applyTitle: the typed title, trimmed, when it is new; a title left as shown (a default in the current language)
    /// keeps its saved English, and an empty field keeps the title. nil saves nothing.
    public static func titleToSave(_ typed: String, saved: String, shown: String) -> String? {
        let value = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty || value == saved || value == shown ? nil : value
    }

    /// editText's Save for a note: left as shown (the shipped example's note in the current language), it keeps its
    /// saved text; else what was typed.
    public static func noteToSave(_ typed: String, saved: String, shown: String) -> String { typed == shown ? saved : typed }

    /// windowOptions: the capacity card's ride-data windows (7 days to 2 years), else the charts' (2 minutes to 2 years).
    public static func windowOptions(_ type: String) -> [Int64] {
        let day: Int64 = 86_400_000
        if type == "capacity" { return [7 * day, 30 * day, 90 * day, 180 * day, 365 * day, 730 * day] }
        return [2 * 60_000, 5 * 60_000, 15 * 60_000, 3_600_000, 6 * 3_600_000, day, 7 * day, 30 * day, 90 * day, 365 * day, 730 * day]
    }

    /// shortWindow: a window's chip label ("2 min", "1 h", "7 days", "1 year").
    public static func shortWindow(_ ms: Int64) -> String {
        if ms < 3_600_000 { return TextCatalog.string("dashboard_window_minutes", String(ms / 60_000)) }
        if ms < 86_400_000 { return TextCatalog.string("dashboard_window_hours", String(ms / 3_600_000)) }
        let days = ms / 86_400_000
        if days == 365 { return TextCatalog.string("dashboard_window_one_year") }
        if days == 730 { return TextCatalog.string("dashboard_window_two_years") }
        return days == 1 ? TextCatalog.string("dashboard_window_one_day") : TextCatalog.plural("dashboard_window_days", Int(days), Int(days))
    }

    /// rating: the advertised capacity typed for this card, else the model's rating where Volt knows it (the UT5 MAX).
    public static func rating(_ widget: DashboardConfig.Widget, _ d: DeviceDescriptor?) -> Double? {
        widget.advertisedWh > 0 ? widget.advertisedWh : ModelRegistry.ratedWh(d)
    }

    /// ratingLabel: "716.04 Wh · model", "650.00 Wh", or "Set comparison value".
    public static func ratingLabel(_ widget: DashboardConfig.Widget, _ d: DeviceDescriptor?) -> String {
        guard let value = rating(widget, d) else { return TextCatalog.string("dashboard_set_comparison") }
        return TextCatalog.string("dashboard_rating_value", JavaFormat.fixed(value, 2), TextCatalog.string("units_watt_hour"),
                                  widget.advertisedWh == 0 ? TextCatalog.string("dashboard_rating_model") : "")
    }

    /// advertisedCapacity's field as it opens: empty for none, a whole number without decimals, else as stored.
    public static func capacityText(_ stored: Double) -> String {
        if stored <= 0 { return "" }
        return stored == stored.rounded() ? JavaFormat.fixed(stored, 0) : String(stored)
    }

    /// advertisedCapacity's Save: empty is 0 (the model's rating), else a number from 0 to 10,000 Wh; nil is refused.
    /// A comma decimal (the decimal keypad's only separator in comma regions) reads as a point (#813 r1 F08).
    public static func capacity(_ typed: String) -> Double? {
        var text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.contains("."), text.filter({ $0 == "," }).count == 1 { text = text.replacingOccurrences(of: ",", with: ".") }
        if text.isEmpty { return 0 }
        guard let n = Double(text), n.isFinite, n >= 0, n <= 10_000 else { return nil }
        return n
    }

    /// scaleSummary: a scale end in the rider's units ("25.0 mph" as the field shows a speed, else two decimals).
    public static func scaleSummary(_ widget: DashboardConfig.Widget, _ value: Double, units: String, temperature: String) -> String {
        let displayed = StatsChartRules.number(widget.metric, value, units: units, temperature: temperature)
        let amount = widget.metric.hasSuffix("_kmh") ? GaugeScaleInput(value, displayed, decimals: 1).text : JavaFormat.fixed(displayed, 2)
        return TextCatalog.string("fmt_quantity", amount, StatsChartRules.unitSymbol(StatsChartRules.unit(widget.metric, units: units, temperature: temperature)))
    }

    /// scale's field as it opens: a speed in tenths, anything else to six decimals.
    public static func scaleInput(_ widget: DashboardConfig.Widget, maximum: Bool, units: String, temperature: String) -> GaugeScaleInput {
        let original = maximum ? widget.maximum : widget.minimum
        return GaugeScaleInput(original, StatsChartRules.number(widget.metric, original, units: units, temperature: temperature),
                               decimals: widget.metric.hasSuffix("_kmh") ? 1 : 6)
    }

    /// scale's Save: the typed end back in Celsius or kilometres, kept only above the minimum (a maximum) or below the
    /// maximum (a minimum); nil is refused.
    public static func scale(_ typed: String, _ input: GaugeScaleInput, _ widget: DashboardConfig.Widget, maximum: Bool,
                             units: String, temperature: String) -> Double? {
        guard let n = input.resolve(typed, { value in
            if DisplayTemperature.isTemperature(widget.metric) { return DisplayTemperature.toCelsius(value, temperature) }
            if units != "km" && (widget.metric.hasSuffix("_km") || widget.metric.hasSuffix("_kmh")) { return value * 1.609344 }
            return value
        }), n.isFinite, maximum ? n > widget.minimum : n < widget.maximum else { return nil }
        return n
    }
}

/// GaugeScaleInput.java: a scale end as its field shows it, rounded half up to `decimals` and without trailing zeros; a
/// very small generic bound that would round to 0 keeps its digits. Saved unchanged, the end keeps its exact stored value.
public struct GaugeScaleInput {
    private let original: Double
    public let text: String

    public init(_ canonical: Double, _ displayed: Double, decimals: Int = 6) {
        original = canonical
        let posix = Locale(identifier: "en_US_POSIX")
        // BigDecimal.valueOf: the double's shortest decimal form.
        var decimal = Decimal(string: String(displayed), locale: posix) ?? Decimal(displayed)
        var rounded = Decimal()
        NSDecimalRound(&rounded, &decimal, Swift.max(0, Swift.min(6, decimals)), .plain)
        if decimals > 1 && rounded.isZero && !decimal.isZero { rounded = decimal }
        text = GaugeScaleInput.plain(rounded)
    }

    /// stripTrailingZeros().toPlainString(), never "-0".
    static func plain(_ value: Decimal) -> String {
        if value.isZero { return "0" }
        var text = NSDecimalNumber(decimal: value).description(withLocale: Locale(identifier: "en_US_POSIX"))
        if text.contains(".") {
            while text.hasSuffix("0") { text.removeLast() }
            if text.hasSuffix(".") { text.removeLast() }
        }
        return text
    }

    /// resolve: the typed number in canonical units, or the stored value when the field was left as it opened; nil for
    /// text that isn't a finite number.
    public func resolve(_ entered: String, _ toCanonical: (Double) -> Double) -> Double? {
        guard let displayed = Double(entered.trimmingCharacters(in: .whitespacesAndNewlines)), displayed.isFinite else { return nil }
        let value = displayed == Double(text) ? original : toCanonical(displayed)
        return value.isFinite ? value : nil
    }
}

extension HomeReadings {
    /// followsHome: an overview card whose own list is the stock pair shows Settings › Home style's two instead.
    public static func followsHome(_ widgetKeys: [String]) -> Bool { widgetKeys == defaults }

    /// resetsHome: picking the stock pair in an overview card's own Readings sheet puts Home style's two back to the stock
    /// pair (so the card shows what was picked); any other card never touches them.
    public static func resetsHome(_ overviewCard: Bool, _ picked: [String], _ home: [String]) -> Bool {
        overviewCard && followsHome(picked) && home != defaults
    }
}
