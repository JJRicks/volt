// Ported from Volt's Telemetry.displayValue and ScooterReadingLabels.shown: Live Stats' value column (Data's readings,
// a reading's details, Hub search's value). Display only: the stored value, history and exports keep Telemetry's own
// text. A value in exactly the form Telemetry writes it (a word with its code, a number with its unit, the unknown
// history format note) is worded from the catalog, and a number is written again through Fmt, so a shown language gets
// its own decimal separator ("36,5 V"); in English the number is the stored text byte for byte. Anything else keeps its
// text, less the code ("Locked (1)" reads "Locked") and the raw marker.

import Foundation

extension Telemetry {
    /// Telemetry.displayValue: short Live Stats wording for a stored value.
    public static func displayValue(_ key: String?, _ value: String?, _ number: Double?) -> String? {
        guard let key, var value else { return value }
        if let shown = ScooterReadingLabels.shown(key, value, number, legacy: .us) { return shown }
        switch key {
        case "remaining_range_km":
            value = value.replacingOccurrences(of: suffixRange, with: suffixKm)
        case "ride_read_raw":
            if ReadingValuePatterns.acknowledged.firstMatch(value) { return TextCatalog.string("readings_value_acknowledged") }
        case "ride_report_format":
            if value.hasPrefix("v1:") { return "v1" }
            if value.hasPrefix("v0:") { return "v0" }
        case "stored_trips":
            if value.hasPrefix(unknownFormat) {
                let rest = String(value.dropFirst(unknownFormat.count))
                guard let records = rest.range(of: " records") else { return value }
                return TextCatalog.string("readings_value_unknown_format",
                                          rest[..<records.lowerBound].replacingOccurrences(of: "; ", with: " · "))
            }
            if let number, number >= 1, ReadingValuePatterns.trip.firstMatch(value) {
                let trips: Int64 = RideHistoryText.javaRound(number)
                return TextCatalog.plural("readings_value_trips", Int(clamping: trips), trips)
            }
        case "display_units", "warning_code", "battery_status", "lock_status":
            // "Imperial (0)", "None (0)", "Locked (1)", "Abnormal; code 3": the word only.
            if !value.hasSuffix(rawSuffix) {
                value = ReadingValuePatterns.code.replace(ReadingValuePatterns.parenthesisedCode.replace(value))
            }
        default: break
        }
        return value.hasSuffix(rawSuffix) ? String(value.dropLast(rawSuffix.count)) : value
    }
}

extension ScooterReadingLabels {
    /// ScooterReadingLabels.shown: the catalog's wording of a value in exactly the form Telemetry writes it, or nil.
    /// `legacy` is the locale Fmt keeps while Volt is English (Locale.US, which Telemetry's numbers use).
    public static func shown(_ key: String, _ value: String, _ number: Double?, legacy: Fmt.Legacy) -> String? {
        func t(_ name: String, _ args: TextArgument...) -> String {
            TextCatalog.render(name, language: TextCatalog.language, args: args.map(\.textArg))
        }
        if value == Telemetry.noTrips { return t("readings_value_no_trips") }
        if value == Telemetry.emptyResponse { return t("readings_value_empty_response") }
        if value == Telemetry.missingStatus { return t("readings_value_missing_status") }
        if value == Telemetry.emptySerial { return t("readings_value_empty_serial") }
        // Telemetry writes codes, counts and percentages from an unsigned byte or word: never negative.
        let whole = whole(number)
        switch key {
        case "display_units":
            return value == Telemetry.imperial ? t("readings_value_imperial") : value == Telemetry.metric ? t("readings_value_metric") : nil
        case "warning_code":
            if value == Telemetry.noWarning { return t("readings_value_no_warning") }
            guard let whole, value == Telemetry.warningPrefix + String(whole) else { return nil }
            return t("readings_value_warning_code", Fmt.integer(whole))
        case "battery_status":
            if value == Telemetry.batteryNormal { return t("readings_value_battery_normal") }
            guard let whole, value == Telemetry.batteryAbnormalPrefix + String(whole) else { return nil }
            return t("readings_value_battery_abnormal")
        case "lock_status":
            return value == Telemetry.unlocked ? t("readings_value_unlocked") : value == Telemetry.locked ? t("readings_value_locked") : nil
        case "stored_trips":
            return unknownFormat(value)
        case "charge_cycles":
            guard let whole, value == String(whole) + Telemetry.suffixCharges else { return nil }
            return TextCatalog.plural("readings_value_charges", Int(clamping: whole), whole)
        case "battery_percent", "battery_health_percent", "charge_limit_percent":
            guard let whole, value == String(whole) + Telemetry.suffixPercent else { return nil }
            return t("readings_value_percent", Fmt.integer(whole))
        case "voltage_v": return quantity(value, number, Telemetry.suffixVolt, "units_volt", legacy)
        case "current_a": return quantity(value, number, Telemetry.suffixAmp, "units_amp", legacy)
        case "power_w": return quantity(value, number, Telemetry.suffixWatt, "units_watt", legacy)
        case "temperature_c": return quantity(value, number, Telemetry.suffixCelsius, "units_celsius", legacy)
        case "energy_throughput_wh": return quantity(value, number, Telemetry.suffixWattHour, "units_watt_hour", legacy)
        case "capacity_throughput_ah", "rated_capacity_ah", "health_adjusted_capacity_ah":
            return quantity(value, number, Telemetry.suffixAmpHour, "units_amp_hour", legacy)
        case "speed_kmh", "maximum_speed_kmh", "average_speed_kmh":
            return quantity(value, number, Telemetry.suffixKmh, "units_kmh", legacy)
        case "trip_km", "odometer_km": return quantity(value, number, Telemetry.suffixKm, "units_km", legacy)
        case "remaining_range_km": return quantity(value, number, Telemetry.suffixRange, "units_km", legacy)
        case "trip_minutes": return quantity(value, number, Telemetry.suffixMinute, "units_minute", legacy)
        default: return nil
        }
    }

    /// The number written again with its unit, when value is exactly Telemetry.format(number, decimals) + suffix.
    static func quantity(_ value: String, _ number: Double?, _ suffix: String, _ unit: String, _ legacy: Fmt.Legacy) -> String? {
        guard let number, number.isFinite else { return nil }
        let plain = number == 0 ? 0.0 : number
        for decimals in 0...3 where value == JavaFormat.fixed(plain, decimals) + suffix {
            return UnitWords.quantity(Fmt.decimal(legacy, plain, decimals), TextCatalog.string(unit))
        }
        return nil
    }

    /// The unknown history format note from its format byte and record count, when value is exactly the note Telemetry
    /// writes for them, or nil: the two numbers are the note's only digit runs, and the note built again from them must
    /// equal value.
    static func unknownFormat(_ value: String) -> String? {
        guard value.hasPrefix(Telemetry.unknownFormat) else { return nil }
        var numbers: [Int] = []
        var run = ""
        for character in value + " " {
            if character.isASCII, let digit = character.wholeNumberValue {
                run.append(String(digit))
                continue
            }
            if run.isEmpty { continue }
            if numbers.count == 2 || run.count > 9 { return nil }
            numbers.append(Int(run)!)
            run = ""
        }
        guard numbers.count == 2 else { return nil }
        let note = Telemetry.unknownFormat + String(numbers[0]) + Telemetry.unknownFormatSeparator + String(numbers[1])
            + Telemetry.unknownFormatRecords
        guard note == value else { return nil }
        return TextCatalog.plural("readings_value_unknown_format_records", numbers[1], Fmt.integer(Int64(numbers[0])), numbers[1])
    }

    /// A whole number Telemetry stores (codes, counts, percentages), never negative, or nil.
    static func whole(_ number: Double?) -> Int64? {
        guard let number, number.isFinite, number == number.rounded(.toNearestOrEven), number >= 0, number < 1e15 else { return nil }
        return Int64(number)
    }
}

/// The stored texts Telemetry.displayValue recognises by pattern (data, never shown).
enum ReadingValuePatterns {
    static let acknowledged = Pattern("^Acknowledged;")
    static let trip = Pattern("^Trip ")
    static let parenthesisedCode = Pattern(" \\([0-9]+\\)$")
    static let code = Pattern(";\\x20code\\x20[0-9]+$") // "; code 3"

    struct Pattern {
        let regex: NSRegularExpression
        init(_ pattern: String) { regex = try! NSRegularExpression(pattern: pattern) }
        func firstMatch(_ text: String) -> Bool {
            regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
        }
        func replace(_ text: String) -> String {
            regex.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "")
        }
    }
}
