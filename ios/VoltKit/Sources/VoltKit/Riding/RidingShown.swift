// What each riding-mode reading shows, ported from RidingScreen.java's Shown and shown(content, now, units): the names
// (rungs), the number split from the text around it, its colour role, whether it is dimmed as stale or missing, and
// what VoiceOver says. Pure: the screen gives it the session, the rider's settings and the clock text, and draws what
// comes back. A missing reading is the no-value dash, never a zero; a stale one keeps its last value, dimmed.
import Foundation

public struct RidingShown: Equatable, Sendable {
    /// The colour a value draws in (Android's ui.text, muted, dim, orange, danger, ok).
    public enum Tone: String, Sendable { case text, muted, dim, orange, danger, ok }

    /// The name's ladder, widest first.
    public var rungs: [String] = []
    public var icon: String?
    public var prefix = "", main = "", fraction = "", suffix = ""
    public var tone: Tone = .text
    public var unitTone: Tone = .muted
    /// What a screen reader hears for the value (nil: no reading).
    public var spoken: String?
    /// Heard after the value only.
    public var spokenNote: String?
    /// The name heard, when it isn't the first rung.
    public var spokenName: String?
    /// An inferred regen reading's watts (the minus sign goes with its cue, RidingPowerCue).
    public var inferredWatts: Double?
    public var band: RidingValues.Band?
    public var percent = Double.nan
    /// The no-value dash (no reading at all).
    public var missing = false
    /// Why Range at this pace carries its "?" (RangeLearning); NONE for everything else.
    public var learning: RangeLearning.Why = .NONE

    public init() {}

    /// The name heard for this reading.
    public var name: String { spokenName ?? rungs.first ?? "" }
    /// The value and its note together (RidingPowerCue.spokenValue).
    public var spokenFull: String? { spoken.map { RidingPowerCue.spokenValue($0, note: spokenNote) } }
    /// Android's spokenReading: "Speed, 18 mph" or "Speed, no reading".
    public var spokenReading: String {
        guard let value = spokenFull else { return TextCatalog.string("riding_reading_spoken_none", name) }
        return TextCatalog.string("riding_reading_spoken", name, value)
    }
    /// Everything drawn, in order (for tests and for VoiceOver's value when there is no spoken form).
    public var text: String { prefix + main + fraction + suffix }
    /// Dimmed: stale or missing (Android's dim(s) and none(s)).
    public var dimmed: Bool { tone == .dim }
}

/// What the screen gives the formatter at one look.
public struct RidingShownContext {
    public var nowMs: Int64
    /// "mi" (Android's default), "km" or "dual" (riding mode shows miles for anything but "km").
    public var units: String
    /// The layout's tenths switch (RidingLayout.TENTHS).
    public var tenthsOn: Bool
    public var simulating: Bool
    /// "c" or "f" (nil reads as Celsius, as everywhere else).
    public var temperatureUnit: String?
    /// The drive mode's words (mode(ble)), or nil with none.
    public var driveMode: String?
    /// The clock as DisplayTime shows it now, with and without seconds (nil: seconds off).
    public var clock: String
    public var clockSeconds: String?
    /// The odometer as Home shows it (with any carry-over): km in, km out.
    public var odometerShown: (Double) -> Double

    public init(nowMs: Int64, units: String, tenthsOn: Bool, simulating: Bool, temperatureUnit: String?, driveMode: String?,
                clock: String, clockSeconds: String? = nil, odometerShown: @escaping (Double) -> Double = { $0 }) {
        self.nowMs = nowMs; self.units = units; self.tenthsOn = tenthsOn; self.simulating = simulating
        self.temperatureUnit = temperatureUnit; self.driveMode = driveMode; self.clock = clock; self.clockSeconds = clockSeconds
        self.odometerShown = odometerShown
    }
}

public enum RidingShownFormat {
    static func t(_ key: String, _ args: String...) -> String {
        TextCatalog.render(key, language: TextCatalog.language, args: args.map { $0.textArg })
    }

    public static var noValue: String { t("riding_no_value") }
    static func km(_ units: String) -> Bool { units == "km" }
    public static func speedUnit(_ units: String) -> String { km(units) ? UnitWords.kmh : UnitWords.mph }
    public static func distanceUnit(_ units: String) -> String { km(units) ? UnitWords.km : UnitWords.mi }
    /// Fmt.decimal(Locale.US, value, N): ASCII in English, the shown language's separator otherwise.
    public static func decimal(_ value: Double, _ decimals: Int) -> String { DisplayUnits.fixed(value, decimals) }
    /// Java's Math.round then Long.toString.
    public static func integer(_ value: Double) -> String { String(RidingValues.round(value)) }
    public static func quantity(_ number: String, _ unit: String) -> String { UnitWords.quantity(number, unit) }

    /// Android's DisplayTime.clockSeconds: the clock with seconds, on the rider's 12 or 24 hours ("" for no time).
    public static func clockSeconds(wallMs: Int64, use24Hour: Bool, zone: TimeZone, locale: Locale) -> String {
        guard DisplayTime.shows(wallMs) else { return "" }
        let hour: String = use24Hour ? "H" : "h"
        return RideNames.format(hour + "ms", Date(timeIntervalSince1970: Double(wallMs) / 1000), zone, locale,
                                hourCycle: use24Hour ? "h23" : "h12")
    }

    /// RidingFocus.clockText: "4:05" under an hour, "1:04:05" after.
    public static func clockText(_ ms: Int64) -> String {
        let c = RidingFocus.clock(ms)
        func two(_ n: Int64) -> String { n < 10 ? "0" + String(n) : String(n) }
        if c[0] > 0 { return t("riding_clock_hours", String(c[0]), two(c[1]), two(c[2])) }
        return t("riding_clock_minutes", String(c[1]), two(c[2]))
    }

    /// Android's split(s, f): the last number large, the text before and after it small.
    static func split(_ s: inout RidingShown, _ text: String, number: String) {
        guard let range = text.range(of: number, options: .backwards) else { s.main = text; s.spoken = text; return }
        s.prefix = String(text[..<range.lowerBound])
        s.main = number
        s.suffix = String(text[range.upperBound...])
        s.spoken = text
    }

    static func none(_ s: inout RidingShown) {
        s.prefix = ""; s.main = noValue; s.fraction = ""
        s.tone = .dim; s.unitTone = .dim
        s.spoken = nil
        s.missing = true
    }

    static func dim(_ s: inout RidingShown) { s.tone = .dim; s.unitTone = .dim }

    static func rangeNames(_ content: String) -> [String] {
        if content == RidingLayout.RANGE_SCOOTER { return [t("riding_label_range_scooter"), t("riding_label_range_scooter_short")] }
        if content == RidingLayout.RANGE_VOLT { return [t("riding_label_range_volt"), t("riding_label_range_volt_short")] }
        return [t("riding_label_range_at_pace"), t("riding_label_range_at_pace_short")]
    }

    public static func recordingRungs() -> [String] { [t("riding_label_recording_time"), t("riding_label_recording_time_short")] }

    /// What one content shows now (RidingScreen.shown).
    public static func shown(_ content: String, session: RidingSession, _ c: RidingShownContext) -> RidingShown {
        var s = RidingShown()
        s.icon = RidingLayout.icon(content)
        let v = session.values
        let now = c.nowMs
        switch content {
        case RidingLayout.SPEED:
            s.rungs = [t("riding_label_speed")]
            // A newer faster speed (Faster live readings) while it runs, else the push (RidingValues.shownSpeed).
            let speed = v.shownSpeed(now)
            let unit = speedUnit(c.units)
            s.suffix = unit
            guard let kmh = speed.kmh else { none(&s); break }
            let value = RidingFocus.distance(kmh, c.units)
            // Tenths only where the scooter sends them (0x92) or the simulator does; never invented.
            let tenths = c.tenthsOn && (speed.tenths || c.simulating)
            if tenths {
                let parts = RidingFocus.tenths(value)
                s.main = String(parts[0])
                s.fraction = Fmt.symbols(.us).decimalSeparator + String(parts[1])
            } else {
                s.main = integer(value)
            }
            s.spoken = quantity(decimal(value, tenths ? 1 : 0), unit)
            if speed.stale { dim(&s) }
        case RidingLayout.RANGE_AT_PACE, RidingLayout.RANGE_SCOOTER, RidingLayout.RANGE_VOLT:
            let scooter = v.reading(RidingValues.SCOOTER_RANGE_KEY, now)
            let battery = v.reading(RidingValues.BATTERY_KEY, now)
            let percent = battery?.value
            // Range at this pace never stands in the scooter's range (owner, Dec 7 2026): while Volt is still learning
            // this scooter it keeps its name over a greyed dash, with a "?" that says what's missing.
            let range = RidingFocus.shown(content, session.range(), scooterKm: scooter?.value, scooterStale: scooter == nil || scooter!.stale,
                                          learnedKm: session.learnedKm(percent), batteryPercent: percent,
                                          batteryStale: battery == nil || battery!.stale, units: c.units)
            s.learning = RangeLearning.why(content, paceModel: session.paceModel, progress: session.learning,
                                           powerSeen: session.powerSeen, powerMissing: session.powerMissing(now))
            if range.kind == .SCOOTER || content == RidingLayout.RANGE_SCOOTER { s.rungs = rangeNames(RidingLayout.RANGE_SCOOTER) }
            else if range.kind == .VOLT || content == RidingLayout.RANGE_VOLT { s.rungs = rangeNames(RidingLayout.RANGE_VOLT) }
            else { s.rungs = rangeNames(RidingLayout.RANGE_AT_PACE) }
            if range.kind == .ALMOST_EMPTY {
                s.main = t("riding_range_almost_empty")
                s.tone = .orange
                s.spoken = s.main
                break
            }
            guard let value = range.value else { none(&s); break }
            let number = decimal(value, range.decimals)
            let figure = range.approx ? t("riding_approx", number) : number
            split(&s, quantity(figure, distanceUnit(c.units)), number: number)
            if range.amber { s.tone = .orange }
            if range.dim { dim(&s) }
        case RidingLayout.BATTERY:
            s.rungs = [t("riding_label_battery")]
            guard let r = v.reading(RidingValues.BATTERY_KEY, now) else { none(&s); break }
            let number = integer(r.value)
            split(&s, t("fmt_percent", number), number: number)
            s.percent = r.value
            let band = RidingValues.band(r.value)
            s.band = band
            if band == .AMBER { s.tone = .orange } else if band == .RED { s.tone = .danger }
            if r.stale { dim(&s) }
        case RidingLayout.TRIP:
            let trip = session.trip()
            s.rungs = [trip.fromRecording ? t("riding_label_ride_distance") : t("riding_label_trip")]
            guard let km = trip.km else { none(&s); break }
            let number = decimal(RidingFocus.distance(km, c.units), 1)
            split(&s, quantity(number, distanceUnit(c.units)), number: number)
            let r = v.reading("trip_km", now)
            if !trip.fromRecording && (r == nil || r!.stale) { dim(&s) }
        case RidingLayout.RIDE_TIME, RidingLayout.RECORDING_TIME:
            let ride = content == RidingLayout.RIDE_TIME
            s.rungs = ride ? [t("riding_label_ride_time"), t("riding_label_ride_time_short")] : recordingRungs()
            let ms: Int64? = ride ? session.rideTimeMs(now) : v.recordingTimeMs(now)
            guard let ms else { none(&s); break }
            s.main = clockText(ms)
            s.spoken = s.main
        case RidingLayout.AVERAGE_SPEED, RidingLayout.MAX_SPEED:
            let average = content == RidingLayout.AVERAGE_SPEED
            s.rungs = average ? [t("riding_label_average_speed"), t("riding_label_average_speed_short")]
                : [t("riding_label_max_speed"), t("riding_label_max_speed_short")]
            // Max is never below the faster speed on screen (RidingValues.shownMaxKmh); the average stays on the pushes.
            guard let kmh = average ? session.averageKmh() : v.shownMaxKmh(session.maxKmh(), now) else { none(&s); break }
            let number = decimal(RidingFocus.distance(kmh, c.units), 1)
            split(&s, quantity(number, speedUnit(c.units)), number: number)
        case RidingLayout.EFFICIENCY:
            let per = t("riding_unit_wh_per", distanceUnit(c.units))
            s.rungs = [t("riding_label_efficiency"), per]
            guard let whPerKm = v.efficiency(now).whPerKm else { none(&s); break }
            let value = km(c.units) ? whPerKm : whPerKm * RidingFocus.KM_PER_MI
            let number = integer(value)
            split(&s, quantity(number, per), number: number)
        case RidingLayout.RIDE_ENERGY:
            s.rungs = [t("riding_label_ride_energy"), t("riding_label_ride_energy_short")]
            let number = integer(v.rideEnergyWh())
            split(&s, quantity(number, "Wh"), number: number)
        case RidingLayout.VOLTAGE, RidingLayout.CURRENT, RidingLayout.ODOMETER:
            let volts = content == RidingLayout.VOLTAGE, odometer = content == RidingLayout.ODOMETER
            s.rungs = volts ? [t("riding_label_voltage")]
                : odometer ? [t("riding_label_odometer"), t("riding_label_odometer_short")] : [t("riding_label_current")]
            guard let r = v.reading(volts ? "voltage_v" : odometer ? "odometer_km" : "current_a", now) else { none(&s); break }
            let value = odometer ? RidingFocus.distance(c.odometerShown(r.value), c.units) : r.value
            let number = decimal(value, 1)
            split(&s, quantity(number, volts ? "V" : odometer ? distanceUnit(c.units) : "A"), number: number)
            if r.stale { dim(&s) }
        case RidingLayout.BATTERY_TEMPERATURE:
            s.rungs = [t("riding_label_battery_temperature"), t("riding_label_battery_temperature_short")]
            guard let r = v.reading("temperature_c", now) else { none(&s); break }
            let unit = c.temperatureUnit == "f" ? "f" : "c"
            let value = DisplayTemperature.fromCelsius(r.value, unit)
            guard value.isFinite else { none(&s); break }
            let number = decimal(value, 0)
            split(&s, quantity(number, DisplayTemperature.symbol(unit)), number: number)
            if r.stale { dim(&s) }
        case RidingLayout.DRIVE_MODE:
            s.rungs = [t("riding_label_drive_mode"), t("riding_label_drive_mode_short")]
            guard let mode = c.driveMode, !mode.isEmpty else { none(&s); break }
            s.main = mode
            s.spoken = mode
        case RidingLayout.CLOCK:
            s.rungs = [t("riding_label_clock")]
            s.main = c.clockSeconds ?? c.clock
            s.spoken = c.clock
        case RidingLayout.POWER:
            let name = t("riding_label_power")
            s.rungs = [name]
            // A newer faster power (Faster live readings) while it runs, else the push (RidingValues.shownPower).
            let p = v.shownPower(now)
            guard let watts = p.watts else { none(&s); break }
            let number = integer(watts)
            split(&s, quantity(number, "W"), number: number)
            if p.direction == .REGEN && watts < 0 { s.tone = .ok }
            if RidingPowerCue.applies(p.direction) {
                s.rungs = [t("riding_power_unknown"), t("rides_direction_chip_unconfirmed"), name]
                s.spokenName = name
                s.spokenNote = t("riding_power_unknown")
                s.inferredWatts = watts
                s.tone = .muted
            }
        case RidingLayout.GPS_ACCURACY:
            // The iPhone records no phone GPS yet: the reading is Android's no-fix state's dash, never a made-up accuracy.
            s.rungs = [t("riding_label_gps_accuracy"), t("riding_label_gps_accuracy_short")]
            none(&s)
        default:
            none(&s)
        }
        return s
    }
}


/// The widest values a chip's reading can show, as `shown` would show them, with 8 for figures (RidingScreen.samples
/// with chip: true). A chip is measured on these, never on the value on show, so a chip that opens on a dash keeps the
/// room its reading needs when it arrives (the review of #725, F01). The names are the rider's units, temperature unit,
/// clock and language; `driveModeProduct` the scooter's drive-mode labels (ModelRegistry.driveModeLabelProduct); `clocks` the clock samples formatted
/// (RidingHighlightSize.CLOCK_SAMPLES).
public enum RidingChipSamples {
    public static func samples(_ content: String, units: String, tenths: Bool, temperatureUnit: String?, driveModeProduct: Int,
                               clocks: [String]) -> [String] {
        let f = RidingShownFormat.self
        let distance = f.distanceUnit(units), speed = f.speedUnit(units)
        var out: [String] = []
        switch content {
        case RidingLayout.SPEED:
            out.append(f.quantity(tenths ? f.decimal(888.8, 1) : "888", speed))
        case RidingLayout.RANGE_AT_PACE, RidingLayout.RANGE_SCOOTER, RidingLayout.RANGE_VOLT:
            out.append(f.quantity("888", distance))
            out.append(f.quantity(f.t("riding_approx", "888"), distance))
            out.append(f.quantity(f.t("riding_approx", f.decimal(88.8, 1)), distance))
            if content != RidingLayout.RANGE_SCOOTER { out.append(f.t("riding_range_almost_empty")) }
        case RidingLayout.BATTERY:
            out.append("888%")
        case RidingLayout.TRIP:
            out.append(f.quantity(f.decimal(888.8, 1), distance))
        case RidingLayout.RIDE_TIME, RidingLayout.RECORDING_TIME:
            out.append(f.clockText(RidingHighlightSize.STOPWATCH_SAMPLE_MS))
        case RidingLayout.AVERAGE_SPEED, RidingLayout.MAX_SPEED:
            out.append(f.quantity(f.decimal(88.8, 1), speed))
        case RidingLayout.BATTERY_TEMPERATURE:
            let unit = temperatureUnit == "f" ? "f" : "c"
            for celsius in [-88.0, 88.0] {
                let v = DisplayTemperature.fromCelsius(celsius, unit)
                if v.isFinite { out.append(f.quantity(f.decimal(v, 0), DisplayTemperature.symbol(unit))) }
            }
        case RidingLayout.DRIVE_MODE:
            // The words this scooter's modes can show (raw codes never show).
            for code in [2.0, 3, 5, 11] {
                let label = Telemetry.drivingModeLabel(productId: driveModeProduct, code: code)
                if !label.hasSuffix(Telemetry.rawSuffix) { out.append(label) }
            }
        case RidingLayout.CLOCK:
            out.append(contentsOf: clocks)
        case RidingLayout.EFFICIENCY:
            // A sign and three figures (RidingScreen.samples: Volt's own gates allow more, nothing justifies fewer).
            out.append(f.quantity("-888", f.t("riding_unit_wh_per", distance)))
        case RidingLayout.RIDE_ENERGY:
            // Four figures: every Wh since riding mode opened.
            out.append(f.quantity("8888", "Wh"))
        case RidingLayout.POWER:
            out.append("-8888 W")
        case RidingLayout.VOLTAGE:
            out.append(f.decimal(88.8, 1) + " V")
        case RidingLayout.CURRENT:
            out.append(f.decimal(-88.8, 1) + " A")
        case RidingLayout.ODOMETER:
            out.append(f.quantity(f.decimal(88888.8, 1), distance))
        default:
            break
        }
        out.append(f.noValue)
        return out
    }
}
