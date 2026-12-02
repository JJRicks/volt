// What the phase 1 dashboard shows, taken from a session's Telemetry: the headline readings, split into number and
// unit for the big tiles, plus the full catalogue by Telemetry's groups for "More readings". Read-only: no control
// lives here. The words (labels, lock and charging states) come from the app's string table, not from here.
//
// Each reading carries its own live flag, as Android's display readings do (ScooterService.displayReadings): live
// while the link is up and the reading is younger than its own freshness rule (ReadingFreshness). A reading that isn't
// live is still shown, dimmed, as the last known value; nothing is claimed from it (no "Charging", no lock state as
// current).

public struct ReadingValue: Equatable, Sendable {
    /// The number as shown, e.g. "52.3"; nil when the scooter hasn't supplied it.
    public let number: String?
    /// The unit, e.g. "V".
    public let unit: String
    public let raw: Double?
    /// Live by its own rule (link up, younger than ReadingFreshness.freshnessMs). False for a last-known value.
    public let live: Bool
    /// With both units, the metric reading under the imperial one ("25.0 km/h"); nil otherwise (ReadingUnits.gaugeParts).
    public let secondary: String?

    public var available: Bool { number != nil }

    public init(number: String?, unit: String, raw: Double?, live: Bool, secondary: String? = nil) {
        self.number = number
        self.unit = unit
        self.raw = raw
        self.live = live
        self.secondary = secondary
    }

    /// The whole value as one line: "15.5 mph / 25.0 km/h", "24 °C" (nil: no reading).
    public var text: String? {
        guard let number else { return nil }
        return ShownValue(number: number, unit: unit, secondary: secondary ?? "").text
    }
}

public enum LockReading: Equatable, Sendable { case locked, unlocked, unknown }

/// TelemetryHistory.freshnessMs (Android): how long a reading counts as current. Settings readings a minute; device
/// facts (firmware, serials, manufacture date, rated capacity, health, charge count) five minutes; everything else
/// 15 seconds. Volt's iPhone session always polls on the fast cadence, so StatusCadence.readingFreshMs is the base.
public enum ReadingFreshness {
    public static func freshnessMs(key: String, group: String?) -> Int64 {
        guard let group else { return 15_000 }
        if group == Telemetry.groupSettings { return 60_000 }
        if group == Telemetry.groupDevice || group == "Firmware" || key.contains("manufactured") || key.contains("rated_capacity")
            || key.contains("serial") || key == "battery_health_percent" || key == "health_adjusted_capacity_ah"
            || key == "charge_cycles" { return 300_000 }
        return 15_000
    }

    /// StatusCadence.live: read at readMs (session clock; 0 or less: never), live at nowMs within freshMs.
    public static func live(readMs: Int64, nowMs: Int64, freshMs: Int64) -> Bool {
        readMs > 0 && nowMs >= readMs && nowMs - readMs <= freshMs
    }

    /// Whether this metric is live: the link is up and the metric is fresh by its own rule.
    public static func live(_ m: Metric, linkUp: Bool, nowMs: Int64) -> Bool {
        linkUp && m.value != nil && live(readMs: m.updatedMs, nowMs: nowMs, freshMs: freshnessMs(key: m.key, group: m.group))
    }
}

public struct DashboardReadings: Equatable, Sendable {
    public var batteryPercent: Int?
    public var batteryLive: Bool
    public var voltage: ReadingValue
    public var current: ReadingValue
    public var power: ReadingValue
    public var speed: ReadingValue
    public var range: ReadingValue
    public var odometer: ReadingValue
    public var temperature: ReadingValue
    /// The last lock state the scooter reported; `lockLive` says whether it's current.
    public var lock: LockReading
    public var lockLive: Bool
    /// Telemetry.drivingModeLabel with the model's names ("SPORT"), or a raw code; nil before any mode arrived.
    public var driveMode: String?
    public var driveModeLive: Bool
    /// As Android's Home (DashboardScreen's battery card, ChargingEstimate): true only for a live charging_state of 1,
    /// false for a live other value, nil when there's no live charging state (no claim either way).
    public var charging: Bool?
    /// PowerSign.signedNow: false when this scooter's current carries no direction (a GT3 Max's sign state 254); then
    /// current and power are shown as magnitudes.
    public var currentSigned: Bool
    /// Telemetry's catalogue, grouped in its own order; readings not supplied yet are left out.
    public var groups: [(name: String, metrics: [Metric])]
    /// The keys of the catalogue readings that are live now.
    public var liveKeys: Set<String>

    public static func == (a: DashboardReadings, b: DashboardReadings) -> Bool {
        a.batteryPercent == b.batteryPercent && a.batteryLive == b.batteryLive && a.voltage == b.voltage
            && a.current == b.current && a.power == b.power && a.speed == b.speed && a.range == b.range
            && a.odometer == b.odometer && a.temperature == b.temperature && a.lock == b.lock && a.lockLive == b.lockLive
            && a.driveMode == b.driveMode && a.driveModeLive == b.driveModeLive && a.charging == b.charging
            && a.currentSigned == b.currentSigned && a.liveKeys == b.liveKeys
            && a.groups.map(\.name) == b.groups.map(\.name) && a.groups.map(\.metrics) == b.groups.map(\.metrics)
    }

    public static let empty = DashboardReadings(telemetry: Telemetry(), nowMs: 0, linkUp: false)

    /// The group order "More readings" uses (Telemetry's).
    public static let groupOrder = [Telemetry.groupBattery, Telemetry.groupRide, Telemetry.groupSettings,
                                    Telemetry.groupDevice, Telemetry.groupDiagnostics]

    /// - Parameters:
    ///   - linkUp: the session is open (ready); otherwise every reading is a last-known value.
    ///   - driveModeProduct: ModelNames.driveModeLabelProduct for the scooter (0: raw codes).
    ///   - currentSigned: PowerSign.signedNow for this session.
    public init(telemetry t: Telemetry, nowMs: Int64, linkUp: Bool, driveModeProduct: Int = 0, currentSigned: Bool = true) {
        var live = Set<String>()
        for m in t.metrics where ReadingFreshness.live(m, linkUp: linkUp, nowMs: nowMs) { live.insert(m.key) }
        func value(_ key: String, _ decimals: Int, _ unit: String, magnitude: Bool = false) -> ReadingValue {
            guard var n = t.number(key) else { return ReadingValue(number: nil, unit: unit, raw: nil, live: false) }
            if magnitude { n = abs(n) }
            return ReadingValue(number: JavaFormat.fixed(n, decimals), unit: unit, raw: n, live: live.contains(key))
        }
        // Never a trapping conversion: a value out of Int's range (only a damaged kept snapshot) reads as none.
        batteryPercent = t.number("battery_percent").flatMap { $0.isFinite && abs($0) < 1e15 ? Int($0) : nil }
        batteryLive = live.contains("battery_percent")
        voltage = value("voltage_v", 1, TextCatalog.string("units_volt"))
        current = value("current_a", 1, TextCatalog.string("units_amp"), magnitude: !currentSigned)
        power = value("power_w", 0, TextCatalog.string("units_watt"), magnitude: !currentSigned)
        speed = value("speed_kmh", 1, UnitWords.kmh)
        range = value("remaining_range_km", 0, UnitWords.km)
        odometer = value("odometer_km", 1, UnitWords.km)
        temperature = value("temperature_c", 0, UnitWords.celsius)
        self.currentSigned = currentSigned
        driveMode = t.number("driving_mode").map { Telemetry.drivingModeLabel(productId: driveModeProduct, code: $0) }
        driveModeLive = live.contains("driving_mode")
        switch t.number("lock_status") {
        case 1: lock = .locked
        case 0: lock = .unlocked
        default: lock = .unknown
        }
        lockLive = live.contains("lock_status")
        if live.contains("charging_state"), let state = t.number("charging_state") {
            charging = state == 1
        } else {
            charging = nil
        }
        var grouped: [(name: String, metrics: [Metric])] = []
        for name in DashboardReadings.groupOrder {
            let metrics = t.metrics.filter { $0.group == name && $0.value != nil }
            if !metrics.isEmpty { grouped.append((name, metrics)) }
        }
        groups = grouped
        liveKeys = live
    }
}
