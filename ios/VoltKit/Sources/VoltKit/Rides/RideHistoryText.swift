// What All rides & compare says about a saved ride: a ride's details (RidesScreen.buildOverview and detailSections),
// a comparison of two (showComparison), a history row (historyRow) and the list's count (updateHistoryCount), with
// every helper that words a figure (duration, percent, change, battery, efficiency, quantity, efficiencyReason,
// measured) and the Saved automatically pill (RideAutoStopText.pill, description). Plain values only: the views draw
// them. Golden cases: tests/ParityExportRideHistory.java (ios/Parity/ride-history-v1.json).

import Foundation

public enum RideHistoryText {
    // MARK: the helpers that word a figure

    /// RidesScreen.duration: "20m 00s", "1h 02m", "45s".
    public static func duration(_ millis: Int64) -> String {
        let seconds: Int64 = Swift.max(0, millis) / 1000
        if seconds >= 3600 { return String(seconds / 3600) + "h " + two(seconds % 3600 / 60) + "m" }
        if seconds >= 60 { return String(seconds / 60) + "m " + two(seconds % 60) + "s" }
        return String(seconds) + "s"
    }
    private static func two(_ value: Int64) -> String { value < 10 ? "0" + String(value) : String(value) }

    /// RidesScreen.percent: a coverage fraction as a whole percentage.
    public static func percent(_ coverage: Double) -> String {
        TextCatalog.string("fmt_percent", RideFormatted.decimal(coverage * 100, 0).text)
    }

    /// RidesScreen.change: the battery change in points, "−3%" used, "+2%" gained; nil when not measured.
    public static func change(_ drop: Double?) -> String? {
        guard let drop else { return nil }
        let points: Int64 = javaRound(Swift.abs(drop))
        let text: String = TextCatalog.string("fmt_percent", String(points))
        return points == 0 ? text : (drop >= 0 ? "−" : "+") + text
    }

    /// RidesScreen.battery: the Battery drop or gain tile's value.
    public static func battery(_ s: RideStore.Summary) -> String {
        guard let drop = s.batteryDropPercent, drop.isFinite else { return notMeasured }
        return TextCatalog.string("fmt_percent", String(javaRound(Swift.abs(drop))))
    }

    /// RidesScreen.distance / speed: nil reads "Not measured".
    public static func distance(_ km: Double?, units: String) -> String {
        km.map { RideText.distance($0, units: units).text } ?? notMeasured
    }
    public static func speed(_ kmh: Double?, units: String) -> String {
        kmh.map { RideText.speed($0, units: units).text } ?? notMeasured
    }

    /// RidesScreen.efficiency: net energy per distance, else throughput per distance; "—" without one.
    public static func efficiency(_ s: RideStore.Summary, units: String) -> String {
        efficiencyParts(s, units: units)?.text ?? "—"
    }
    public static func efficiencyParts(_ s: RideStore.Summary, units: String) -> RideFormatted? {
        guard let km = s.netWhPerKm ?? s.throughputWhPerKm, let mi = s.netWhPerMile ?? s.throughputWhPerMile else { return nil }
        return RideText.efficiency(perKm: km, perMile: mi, net: s.netWhPerKm != nil, units: units)
    }

    /// RidesScreen.quantity: a reading with its unit, nil when not measured.
    public static func quantity(_ value: Double?, _ unit: String, _ decimals: Int) -> String? {
        value.map { RideText.quantity($0, unit: unit, decimals: decimals).text }
    }

    /// RidesScreen.measured: nil reads "Not measured".
    public static func measured(_ value: String?) -> String { value ?? notMeasured }

    public static var notMeasured: String { TextCatalog.string("rides_not_measured") }

    /// RidesScreen.temperature: nil when not measured.
    public static func temperature(_ celsius: Double?, _ preference: String) -> String? {
        celsius.map { DisplayTemperature.format($0, preference, decimals: 0) }
    }

    /// RidesScreen.efficiencyReason: why per-distance energy shows "—", or nil when it has a value.
    public static func efficiencyReason(_ s: RideStore.Summary) -> String? {
        if (s.netWhPerKm ?? s.throughputWhPerKm) != nil { return nil }
        if s.odometerReset { return TextCatalog.string("rides_reason_odometer_reset") }
        guard let km = s.distanceKm else { return TextCatalog.string("rides_reason_no_odometer") }
        if km + 1e-9 < RideStore.minEfficiencyDistanceKm { return TextCatalog.string("rides_reason_too_short") }
        if s.electricalCoverage < RideStore.minEfficiencyCoverage { return TextCatalog.string("rides_reason_low_coverage") }
        return notMeasured
    }

    /// RidesScreen.nameOf: the owner's name, or the default name.
    public static func name(_ s: RideStore.Summary) -> String {
        s.label.isEmpty ? TextCatalog.string("rides_default_name") : s.label
    }

    /// String.format(Locale.US, "%,d", value).
    static func grouped(_ value: Int64) -> String {
        let digits = String(value.magnitude)
        var out = ""
        for (i, c) in digits.enumerated() {
            if i > 0 && (digits.count - i) % 3 == 0 { out += "," }
            out.append(c)
        }
        return value < 0 ? "-" + out : out
    }

    /// Math.round for the magnitudes shown here (half up).
    static func javaRound(_ value: Double) -> Int64 {
        guard value.isFinite else { return 0 }
        let r: Double = (value + 0.5).rounded(.down)
        if r >= 9.2e18 { return Int64.max }
        if r <= -9.2e18 { return Int64.min }
        return Int64(r)
    }

    // MARK: a ride's details

    public struct Tile: Equatable, Sendable {
        public let glyph, label, value: String
    }
    public struct Row: Equatable, Sendable {
        public let label, value: String
        /// The quiet style: the value wasn't measured (or is a bare dash).
        public let quiet: Bool
        /// A Draw / Input row covering only the confirmed-direction part: its spoken text (partialGlyph).
        public let partialSpoken: String?
        /// A reason given on tap (reasonOnTap), or nil.
        public let reason: String?
    }
    public struct Details: Equatable, Sendable {
        public let title: String
        public let journey: [Tile]
        /// The Distance tile's reason on tap (an odometer reset), or nil.
        public let journeyReason: String?
        public let energyTiles: [Tile]
        /// The Battery tile's spoken text, or nil when the change wasn't measured.
        public let batteryDescription: String?
        /// The Per distance tile's reason on tap, or nil.
        public let efficiencyReason: String?
        public let directionChip: String
        public let directionConfirmed: Bool
        public let directionReason: String
        public let energyRows: [Row]
        /// The direction split under Electrical energy: confirmed for, unconfirmed for, spoken; nil when not partial.
        public let split: [String]?
        public let splitMs: [Int64]?
        public let qualityRows: [Row]
        public let recoveredPill: String?
        public let automaticPill: String?
        public let automaticDescription: String?
        public let notes: String?
    }

    /// RidesScreen.buildOverview's tiles and detailSections, for `units` ("mi", "km", "dual") and the temperature unit.
    public static func details(_ s: RideStore.Summary, units: String, temperature: String) -> Details {
        let average: Double? = RideAverages.speedKmh(s)
        let journey: [Tile] = [
            Tile(glyph: "route", label: TextCatalog.string("rides_tile_distance"), value: s.odometerReset ? "—" : distance(s.distanceKm, units: units)),
            Tile(glyph: "clock", label: TextCatalog.string("rides_tile_duration"), value: duration(s.shownElapsedMs)),
            Tile(glyph: "speed", label: TextCatalog.string("rides_tile_avg_speed"), value: speed(average, units: units)),
            Tile(glyph: "speed", label: TextCatalog.string("rides_tile_max_speed"), value: speed(s.maximumSpeedKmh, units: units)),
        ]
        let gain: Bool = (s.batteryDropPercent ?? 0) < 0
        let energyTiles: [Tile] = [
            Tile(glyph: "battery", label: TextCatalog.string(gain ? "rides_tile_battery_gain" : "rides_tile_battery_drop"), value: battery(s)),
            Tile(glyph: "route", label: TextCatalog.string("rides_tile_per_distance"), value: efficiency(s, units: units)),
            Tile(glyph: "bolt", label: TextCatalog.string("rides_tile_throughput"),
                 value: measured(quantity(s.measuredThroughputWh, TextCatalog.string("units_watt_hour"), 2))),
            Tile(glyph: "bolt", label: TextCatalog.string("rides_power_coverage"), value: percent(s.electricalCoverage)),
        ]
        var batteryDescription: String?
        if let drop = s.batteryDropPercent, drop.isFinite {
            let n: Int64 = javaRound(Swift.abs(drop))
            batteryDescription = TextCatalog.plural(gain ? "rides_battery_gain_description_count" : "rides_battery_drop_description_count",
                                                    Int(n), Int(n))
        }
        let confirmed = s.directionConfirmed
        let partial: Bool = s.confirmedDirectionCoverageMs > 0 && !confirmed
        var rows: [Row] = []
        let draw: String? = quantity(s.drawWh, "Wh", 2), input: String? = quantity(s.returnedWh, "Wh", 2)
        rows.append(row(TextCatalog.string(partial ? "rides_draw_short" : "rides_draw"), draw,
                        partial: partial ? TextCatalog.string("rides_draw_partial") : nil))
        rows.append(row(TextCatalog.string(partial ? "rides_input_short" : "rides_input"), input,
                        partial: partial ? TextCatalog.string("rides_input_partial") : nil))
        rows.append(row(TextCatalog.string("rides_net_energy"), quantity(s.netConsumptionWh, "Wh", 2)))
        rows.append(row(TextCatalog.string(s.netWhPerKm == nil ? "rides_throughput_per_distance" : "rides_net_per_distance"),
                        efficiency(s, units: units), reason: efficiencyReason(s)))
        var split: [String]?
        if partial {
            let a = duration(s.confirmedDirectionCoverageMs), b = duration(s.unconfirmedDirectionCoverageMs)
            split = [TextCatalog.string("rides_direction_confirmed_for", a), TextCatalog.string("rides_direction_unconfirmed_for", b),
                     TextCatalog.string("rides_direction_split_description", a, b)]
        }
        var quality: [Row] = []
        quality.append(row(TextCatalog.string("rides_power_coverage"), percent(s.electricalCoverage)))
        quality.append(row(TextCatalog.string("rides_observed_recorded"), duration(s.electricalCoverageMs) + " / " + duration(s.elapsedMs)))
        quality.append(row(TextCatalog.string("rides_unobserved_power"), duration(s.skippedElectricalMs)))
        quality.append(row(TextCatalog.string("rides_samples_gaps"), grouped(s.sampleCount) + " / " + grouped(s.gapCount)))
        quality.append(row(TextCatalog.string("rides_moving_stationary"), duration(s.movingMs) + " / " + duration(s.stationaryMs)))
        quality.append(row(TextCatalog.string("rides_moving_throughput"), quantity(s.movingThroughputWh, "Wh", 2)))
        quality.append(row(TextCatalog.string("rides_stationary_throughput"), quantity(s.stationaryThroughputWh, "Wh", 2)))
        quality.append(row(TextCatalog.string("rides_unknown_motion"), quantity(s.unknownMotionThroughputWh, "Wh", 2)))
        let volts: String = TextCatalog.string("fmt_dual", measured(quantity(s.minimumVoltageV, "V", 2)), measured(quantity(s.maximumVoltageV, "V", 2)))
        quality.append(Row(label: TextCatalog.string("rides_voltage_min_max"), value: volts, quiet: s.minimumVoltageV == nil,
                           partialSpoken: nil, reason: nil))
        quality.append(row(TextCatalog.string("rides_peak_power"), quantity(s.peakAbsolutePowerW, "W", 0)))
        let temps: String = TextCatalog.string("fmt_dual", measured(self.temperature(s.minimumTemperatureC, temperature)),
                                               measured(self.temperature(s.maximumTemperatureC, temperature)))
        quality.append(Row(label: TextCatalog.string("rides_temperature"), value: temps, quiet: s.minimumTemperatureC == nil,
                           partialSpoken: nil, reason: nil))
        let automatic: Bool = s.automaticStop || s.noMotionStop
        return Details(
            title: name(s), journey: journey,
            journeyReason: s.odometerReset ? TextCatalog.string("rides_reason_odometer_reset") : nil,
            energyTiles: energyTiles, batteryDescription: batteryDescription, efficiencyReason: efficiencyReason(s),
            directionChip: TextCatalog.string(confirmed ? "rides_direction_chip_confirmed" : "rides_direction_chip_unconfirmed"),
            directionConfirmed: confirmed,
            directionReason: TextCatalog.string(confirmed ? "rides_direction_confirmed" : "rides_direction_unconfirmed"),
            energyRows: rows, split: split,
            splitMs: partial ? [s.confirmedDirectionCoverageMs, s.unconfirmedDirectionCoverageMs] : nil,
            qualityRows: quality,
            recoveredPill: s.recovered ? TextCatalog.string("rides_recovered_gap") : nil,
            automaticPill: automatic ? automaticPill(s) : nil,
            automaticDescription: automatic ? automaticDescription(s) : nil,
            notes: s.notes.isEmpty ? nil : s.notes)
    }

    /// valueRow: the value shown as measured(); a missing value or a bare dash reads quiet.
    private static func row(_ label: String, _ value: String?, partial: String? = nil, reason: String? = nil) -> Row {
        let shown = measured(value)
        return Row(label: label, value: shown, quiet: value == nil || value == "—",
                   partialSpoken: partial.map { $0 + ", " + shown }, reason: reason)
    }

    /// RideAutoStopText.pill: a switch-off names itself.
    public static func automaticPill(_ s: RideStore.Summary) -> String {
        let words = TextCatalog.string("rides_saved_automatically")
        return s.stopSwitchedOff ? TextCatalog.string("service_ride_switched_off_label", words) : words
    }
    /// RideAutoStopText.description.
    public static func automaticDescription(_ s: RideStore.Summary) -> String {
        if s.noMotionStop { return TextCatalog.string("rides_saved_automatically_no_motion_description") }
        if s.stopSwitchedOff { return TextCatalog.string("rides_saved_automatically_switched_off_description") }
        if s.stopReason != RideStore.stopAutoQuiet { return TextCatalog.string("rides_saved_automatically_description") }
        return TextCatalog.string(s.stopPhoneBluetoothOff ? "rides_saved_automatically_phone_bluetooth_description"
                                  : "rides_saved_automatically_quiet_description")
    }

    // MARK: comparison

    public struct CompareLine: Equatable, Sendable {
        public let title, first, second: String
        /// The words a tap gives (one reason, the same for both, or each), or nil.
        public let reason: String?
        public let spoken: String
    }

    /// RidesScreen.showComparison's lines for two saved rides (without the phone's GPS lines).
    public static func comparison(_ a: RideStore.Summary, _ b: RideStore.Summary, units: String) -> [CompareLine] {
        var lines: [CompareLine] = []
        func add(_ key: String, _ x: String?, _ y: String?, _ xr: String? = nil, _ yr: String? = nil) {
            lines.append(line(TextCatalog.string(key), measured(x), measured(y), xr, yr))
        }
        add("rides_tile_distance", distance(a.distanceKm, units: units), distance(b.distanceKm, units: units))
        add("rides_tile_duration", duration(a.shownElapsedMs), duration(b.shownElapsedMs))
        add("rides_tile_avg_speed", speed(RideAverages.speedKmh(a), units: units), speed(RideAverages.speedKmh(b), units: units))
        add("rides_compare_battery_change", change(a.batteryDropPercent), change(b.batteryDropPercent))
        add("rides_compare_measured_throughput", quantity(a.measuredThroughputWh, "Wh", 2), quantity(b.measuredThroughputWh, "Wh", 2))
        add("rides_net_energy", quantity(a.netConsumptionWh, "Wh", 2), quantity(b.netConsumptionWh, "Wh", 2))
        add("rides_compare_energy_per_distance", efficiency(a, units: units), efficiency(b, units: units), efficiencyReason(a), efficiencyReason(b))
        add("rides_power_coverage", percent(a.electricalCoverage), percent(b.electricalCoverage))
        add("rides_compare_gaps", String(a.shownGapCount), String(b.shownGapCount))
        add("rides_compare_min_voltage", quantity(a.minimumVoltageV, "V", 2), quantity(b.minimumVoltageV, "V", 2))
        add("rides_stationary_throughput", quantity(a.stationaryThroughputWh, "Wh", 2), quantity(b.stationaryThroughputWh, "Wh", 2))
        return lines
    }

    /// RidesScreen.compareLine: the spoken line and the reason a tap gives.
    static func line(_ title: String, _ first: String, _ second: String, _ firstReason: String?, _ secondReason: String?) -> CompareLine {
        let spokenFirst = firstReason.map { first + " (" + $0 + ")" } ?? first
        let spokenSecond = secondReason.map { second + " (" + $0 + ")" } ?? second
        var reason: String?
        if firstReason != nil || secondReason != nil {
            if let f = firstReason, f == secondReason { reason = f }
            else if let s = secondReason, firstReason == nil { reason = TextCatalog.string("rides_compare_reason_second", s) }
            else if let f = firstReason, secondReason == nil { reason = TextCatalog.string("rides_compare_reason_first", f) }
            else { reason = TextCatalog.string("rides_compare_reason_both", firstReason ?? "", secondReason ?? "") }
        }
        return CompareLine(title: title, first: first, second: second, reason: reason,
                           spoken: TextCatalog.string("rides_compare_line_description", title, spokenFirst, spokenSecond))
    }

    // MARK: the list

    /// RidesScreen.historyRow's words beside the date: the name, the distance and the duration; `spoken` adds the
    /// long date given (historySpoken).
    public static func historyRow(_ s: RideStore.Summary, units: String, longDate: String) -> (name: String, distance: String, duration: String, spoken: String) {
        let label = name(s), d = distance(s.distanceKm, units: units), t = duration(s.shownElapsedMs)
        return (label, d, t, TextCatalog.string("rides_history_row", label + ", " + longDate + ", " + d + ", " + t))
    }

    /// RidesScreen.updateHistoryCount: the count, then " · " and the saved rides' size once it's known ("12 rides · 3.4 MB").
    public static func historyCount(_ saved: Int, storedBytes: Int64 = 0) -> String {
        let count = saved == 0 ? TextCatalog.string("rides_history_none") : TextCatalog.plural("rides_history_count", saved, saved)
        let size = storageSize(storedBytes)
        return size.isEmpty ? count : count + " · " + size
    }

    /// RidesScreen.storageSize: the saved rides' size ("640 KB", "3.4 MB"; at least 1 KB), or nothing when none are
    /// saved. Decimal kilobytes and megabytes, digits as Locale.US writes them.
    public static func storageSize(_ bytes: Int64) -> String {
        if bytes <= 0 { return "" }
        if bytes < 1_000_000 {
            return TextCatalog.string("fmt_quantity", JavaFormat.fixed(Swift.max(1, Double(bytes) / 1000.0), 0), TextCatalog.string("rides_unit_kilobyte"))
        }
        return TextCatalog.string("fmt_quantity", JavaFormat.fixed(Double(bytes) / 1e6, 1), TextCatalog.string("rides_unit_megabyte"))
    }
}
