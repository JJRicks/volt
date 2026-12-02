// What the phase 1 dashboard shows, taken from a session's Telemetry: the headline readings, split into number and
// unit for the big tiles, plus the full catalogue by Telemetry's groups for "More readings". Read-only: no control
// lives here. The words (labels, lock and charging states) come from the app's string table, not from here.

public struct ReadingValue: Equatable, Sendable {
    /// The number as shown, e.g. "52.3"; nil when the scooter hasn't supplied it.
    public let number: String?
    /// The unit, e.g. "V".
    public let unit: String
    public let raw: Double?

    public var available: Bool { number != nil }
}

public enum LockReading: Equatable, Sendable { case locked, unlocked, unknown }

public struct DashboardReadings: Equatable, Sendable {
    public var batteryPercent: Int?
    public var voltage: ReadingValue
    public var current: ReadingValue
    public var power: ReadingValue
    public var speed: ReadingValue
    public var range: ReadingValue
    public var odometer: ReadingValue
    public var temperature: ReadingValue
    public var lock: LockReading
    /// Telemetry.drivingModeLabel with the model's names ("SPORT"), or a raw code; nil before any mode arrived.
    public var driveMode: String?
    /// ChargingRule.charging (Java's ScooterPowerState.charging) over fresh readings; nil before any charging state or current arrived.
    public var charging: Bool?
    /// Telemetry's catalogue, grouped in its own order; readings not supplied yet are left out.
    public var groups: [(name: String, metrics: [Metric])]

    public static func == (a: DashboardReadings, b: DashboardReadings) -> Bool {
        a.batteryPercent == b.batteryPercent && a.voltage == b.voltage && a.current == b.current && a.power == b.power
            && a.speed == b.speed && a.range == b.range && a.odometer == b.odometer && a.temperature == b.temperature
            && a.lock == b.lock && a.driveMode == b.driveMode && a.charging == b.charging
            && a.groups.map(\.name) == b.groups.map(\.name) && a.groups.map(\.metrics) == b.groups.map(\.metrics)
    }

    public static let empty = DashboardReadings(telemetry: Telemetry(), nowMs: 0)

    /// The group order "More readings" uses (Telemetry's).
    public static let groupOrder = [Telemetry.groupBattery, Telemetry.groupRide, Telemetry.groupSettings,
                                    Telemetry.groupDevice, Telemetry.groupDiagnostics]

    /// - Parameter driveModeProduct: ModelNames.driveModeLabelProduct for the scooter (0: raw codes).
    public init(telemetry t: Telemetry, nowMs: Int64, driveModeProduct: Int = 0) {
        func value(_ key: String, _ decimals: Int, _ unit: String) -> ReadingValue {
            guard let n = t.number(key) else { return ReadingValue(number: nil, unit: unit, raw: nil) }
            return ReadingValue(number: JavaFormat.fixed(n, decimals), unit: unit, raw: n)
        }
        batteryPercent = t.number("battery_percent").map { Int($0) }
        voltage = value("voltage_v", 1, "V")
        current = value("current_a", 1, "A")
        power = value("power_w", 0, "W")
        speed = value("speed_kmh", 1, "km/h")
        range = value("remaining_range_km", 0, "km")
        odometer = value("odometer_km", 1, "km")
        temperature = value("temperature_c", 0, "°C")
        driveMode = t.number("driving_mode").map { Telemetry.drivingModeLabel(productId: driveModeProduct, code: $0) }
        switch t.number("lock_status") {
        case 1: lock = .locked
        case 0: lock = .unlocked
        default: lock = .unknown
        }
        let state = t.metric("charging_state"), current = t.metric("current_a")
        if state?.numericValue == nil && current?.numericValue == nil {
            charging = nil
        } else {
            func age(_ m: Metric?) -> Int64 { guard let m, m.updatedMs >= 0 else { return -1 }; return nowMs - m.updatedMs }
            charging = ChargingRule.charging(chargingState: state?.numericValue, stateAgeMs: age(state),
                                                  currentA: current?.numericValue, currentAgeMs: age(current))
        }
        var grouped: [(name: String, metrics: [Metric])] = []
        for name in DashboardReadings.groupOrder {
            let metrics = t.metrics.filter { $0.group == name && $0.value != nil }
            if !metrics.isEmpty { grouped.append((name, metrics)) }
        }
        groups = grouped
    }
}
