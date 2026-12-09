// Read-only scooter readings, ported from Volt's src/com/jjricks/volt/Telemetry.java (the data tier only: riding
// mode's speed follower and the diagnostics tally stay on Android for now). Offsets match the official app's payload
// AFTER the response-status byte. A short or rejected reply never invents zero readings or erases earlier data.
// Parity: ios/Parity/readings-v1.json, written by tests/ParityExport.java.

public struct Metric: Equatable, Sendable {
    public let group: String
    public let key: String
    public let label: String
    /// nil means this field has not been supplied successfully.
    public let value: String?
    /// Normalized SI/metric quantity where its unit is confirmed; otherwise nil.
    public let numericValue: Double?
    /// The read or report opcode, or -1 for unavailable data.
    public let sourceCmd: Int
    /// Monotonic timestamp (ms) of the underlying reading, or -1 if unavailable.
    public let updatedMs: Int64

    /// The same value with no read time, so no freshness rule counts it as live.
    var lastKnown: Metric {
        Metric(group: group, key: key, label: label, value: value, numericValue: numericValue, sourceCmd: sourceCmd, updatedMs: 0)
    }
}

public final class Telemetry {
    /// What this connection's readings showed, for the report diagnostics file (DiagnosticsTally): fed by every accepted
    /// reading, cleared with the readings.
    public let tally = DiagnosticsTally()
    public static let groupBattery = "Battery", groupRide = "Ride", groupSettings = "Settings"
    public static let groupDevice = "Device", groupDiagnostics = "Diagnostics"

    static let imperial = "Imperial (0)", metric = "Metric (1)", noWarning = "None (0)", warningPrefix = "Code "
    static let batteryNormal = "Normal (0)", batteryAbnormalPrefix = "Abnormal; code "
    static let unlocked = "Unlocked (0)", locked = "Locked (1)", noTrips = "No stored trips reported"
    static let emptyResponse = "Empty response", missingStatus = "Missing response status", emptySerial = "Empty serial value"
    static let unknownFormat = "Unknown history format ", unknownFormatSeparator = "; "
    static let unknownFormatRecords = " records (raw bytes available in export)"
    public static let rawSuffix = " (raw)"

    static let suffixVolt = " V", suffixAmp = " A", suffixWatt = " W", suffixCelsius = " °C", suffixWattHour = " Wh"
    static let suffixAmpHour = " Ah", suffixKmh = " km/h", suffixKm = " km", suffixMinute = " min"
    static let suffixRange = " km (estimate)", suffixCharges = " charges", suffixPercent = " %"

    /// The opcodes whose replies are readings. Owner-check and PIN replies are never retained.
    public static let readCommands: [Int] = [0x70, 0x71, 0x72, 0x73, 0x74, 0x75, 0x76, 0x79, 0x7b, 0x90, 0x91, 0x92]

    private static let settingsFields: [(String, String)] = [
        ("binding_status", "Account binding status (raw)"),
        ("driving_mode", "Driving mode (raw)"),
        ("lock_status", "Electronic lock"),
        ("cruise_control", "Cruise control (raw)"),
        ("tail_light", "Tail light setting (raw)"),
        ("energy_recovery", "Energy recovery setting (raw)"),
        ("range_algorithm", "Range algorithm (raw)"),
        ("display_units", "Dashboard units"),
        ("auto_sensor", "Automatic light sensor (raw)"),
        ("tyre_reminder", "Tyre reminder (raw)"),
        ("ambient_light", "Line lighting state / pattern (raw)"),
        ("traction_control", "Traction control (raw)"),
        ("turn_sound", "Turn signal sound (raw)"),
        ("proximity_key", "Proximity key setting (raw)"),
        ("night_mode", "Night mode (raw)"),
        ("range_algorithm_mode", "Range algorithm mode (raw)"),
        ("eco_light", "Line normal / Boost colors (packed raw)"),
        ("drive_light", "Star lighting state / pattern (raw)"),
        ("sport_light", "Star normal / Boost colors (packed raw)"),
        ("start_speed", "Start speed setting (raw)"),
        ("speed_limit", "Speed limit setting (raw)"),
        ("volume", "Audio setting (model-dependent raw)"),
        ("voice_language", "Voice language setting (raw)"),
        ("logo_light", "Logo light setting (raw)"),
        ("daytime_light", "Daytime running light (raw)"),
        ("maximum_speed_setting", "Maximum speed setting (raw)"),
        ("drive_mode_setting", "Drive mode setting (raw)"),
    ]

    private var order: [String] = []
    private var readings: [String: Metric] = [:]
    private var rawFrames: [Int: [UInt8]] = [:]
    private var statusOrder: [Int] = []
    private var responseStatuses: [Int: Int] = [:]
    private var homeMode = false
    private var settingsByteIsAcceleration = false
    private var rawVoltage: Int64?, rawCurrent: Int64?, rawTemperature: Int64?
    private var voltageCmd = -1, currentCmd = -1, temperatureCmd = -1
    private var voltageMs: Int64 = -1, currentMs: Int64 = -1, temperatureMs: Int64 = -1
    private var electricalBatch: Int64 = 0, voltageBatch: Int64 = -1, currentBatch: Int64 = -1
    /// The current's separate sign state (0x79: 0 or 1), or nil: FastPowerReads signs its 0x72 currents the same way.
    public private(set) var currentSignState: Int?
    private var temperatureSignState: Int?
    /// The odometer field the last ride report used: 8 (v0 whole km), 16 or 32 (v1 tenths), or 0.
    public private(set) var odometerBits = 0
    /// Whether the last ride report was v1 and carried the 32-bit odometer bytes, even at zero.
    public private(set) var odometerExtended = false

    public init() {
        let b = Telemetry.groupBattery
        define(b, "battery_percent", "Battery charge (%)")
        define(b, "voltage_v", "Battery voltage")
        define(b, "current_a", "Battery current (signed)")
        define(b, "power_w", "Battery power (signed)")
        define(b, "temperature_c", "Battery temperature")
        define(b, "battery_health_percent", "Reported battery health")
        define(b, "battery_status", "Battery status")
        define(b, "charging_state", "Charging state (raw)")
        define(b, "charge_cycles", "Reported charge count")
        define(b, "energy_throughput_wh", "Energy counter (unverified)")
        define(b, "capacity_throughput_ah", "Lifetime capacity throughput")
        define(b, "deep_discharge", "Deep discharge counter")
        define(b, "self_discharge_raw", "Self discharge rate (raw; unit unknown)")
        define(b, "rated_capacity_ah", "Rated battery capacity")
        define(b, "health_adjusted_capacity_ah", "Capacity estimate from reported health")
        define(b, "battery_manufactured", "Battery manufacturing date")
        define(b, "high_temperature_duration", "High temperature exposure")
        define(b, "extreme_temperature_charge_raw", "Extreme-temperature charging duration (raw; unit unknown)")
        define(b, "temperature_sign_state", "Temperature sign state (raw)")
        define(b, "current_sign_state", "Current sign state (raw)")

        let r = Telemetry.groupRide
        define(r, "speed_kmh", "Live speed")
        define(r, "remaining_range_km", "Scooter's estimated remaining range")
        define(r, "trip_km", "Scooter's current trip distance")
        define(r, "trip_minutes", "Scooter's current trip time")
        define(r, "maximum_speed_kmh", "Current trip maximum speed")
        define(r, "average_speed_kmh", "Current trip average speed")
        define(r, "odometer_km", "Total odometer")
        define(r, "driving_status", "Driving status (raw)")
        define(r, "stored_trips", "Stored trips")

        let s = Telemetry.groupSettings
        for (key, label) in Telemetry.settingsFields { define(s, key, label) }
        define(s, "settings_mode_raw", "Settings read mode byte (raw)")
        define(s, "scheduled_charge_time_raw", "Scheduled charge time (raw timestamp)")
        define(s, "charge_limit_percent", "Charge limit")
        define(s, "low_power", "Low Battery Mode (raw)")
        define(s, "timed_charging", "Timed charging setting (raw)")
        define(s, "auto_lock_time", "Lock duration setting (raw)")
        define(s, "speed_limit_eligibility", "Speed-limit eligibility flag (raw)")
        define(s, "weather", "Weather setting (raw)")
        define(s, "slope_assist", "Slope assistance setting (raw)")
        define(s, "long_range_mode", "Long range setting (raw)")
        define(s, "overspeed_control", "Overspeed control setting (raw)")
        define(s, "overspeed_alert", "Overspeed alert setting (raw)")
        define(s, "drive_speed_limit", "Drive speed limit setting (raw)")

        let d = Telemetry.groupDevice
        define(d, "meter_version", "Meter firmware")
        define(d, "controller_version", "Motor controller firmware")
        define(d, "battery_version", "Battery management firmware")
        define(d, "screen_version", "Screen firmware")
        define(d, "uwb_version", "Proximity firmware")
        define(d, "scooter_serial", "Scooter serial number")
        define(d, "battery_serial_raw", "Battery serial response (raw)")

        let g = Telemetry.groupDiagnostics
        define(g, "warning_code", "Active warning code")
        define(g, "lock_push_warning", "Locked movement warning (raw)")
        define(g, "hide_e9", "E9 display flag (raw)")
        define(g, "ride_report_format", "Ride report format")
        define(g, "ride_read_raw", "Ride read acknowledgment (raw)")
        define(g, "fault_history_raw", "Fault history response (raw)")
        for cmd in Telemetry.readCommands { define(g, Telemetry.statusKey(cmd), Telemetry.commandName(cmd)) }
    }

    private func define(_ group: String, _ key: String, _ label: String) {
        order.append(key)
        readings[key] = Metric(group: group, key: key, label: label, value: nil, numericValue: nil, sourceCmd: -1, updatedMs: -1)
    }

    /// Every reading in catalogue order, available or not.
    public var metrics: [Metric] { order.map { readings[$0]! } }

    public func metric(_ key: String) -> Metric? { readings[key] }
    public func number(_ key: String) -> Double? { readings[key]?.numericValue }

    /// Each read's last response status (-1: a reply without one), in first-seen order.
    public var statuses: [(cmd: Int, status: Int)] { statusOrder.map { ($0, responseStatuses[$0]!) } }

    /// Telemetry.frames with Telemetry.statuses (Data's Diagnostics): each read's last payload, status byte first, in
    /// first-seen order. Only read commands are ever kept (accept), never credentials or PIN.
    public var diagnosticFrames: [StatsDiagnostics.Frame] {
        statusOrder.compactMap { cmd in rawFrames[cmd].map { StatsDiagnostics.Frame(cmd: cmd, status: responseStatuses[cmd], bytes: $0) } }
    }

    /// Whether the connected model's settings byte 1 is its acceleration setting (ModelRegistry.settingsByteIsAcceleration).
    public func setSettingsByteIsAcceleration(_ acceleration: Bool) { settingsByteIsAcceleration = acceleration }
    /// A simulated model with no charge limit of its own: its status's charge-limit byte is no reading (ScooterSimulation
    /// puts no charge_limit_percent sample), never a supplied 0%.
    private var noChargeLimitReading = false
    public func setNoChargeLimitReading(_ none: Bool) { noChargeLimitReading = none }

    /// Accepts the status byte followed by only this response's data, not a whole wire frame.
    public func accept(cmd: Int, dataWithStatus: [UInt8]?, elapsedMs: Int64) {
        guard Telemetry.readCommands.contains(cmd) else { return } // never retain credentials or PIN responses
        guard let dataWithStatus, !dataWithStatus.isEmpty else {
            setStatus(cmd, -1)
            put(Telemetry.statusKey(cmd), Telemetry.missingStatus, nil, cmd, elapsedMs)
            return
        }
        rawFrames[cmd] = dataWithStatus
        let status = Int(dataWithStatus[0])
        setStatus(cmd, status)
        let payloadLength = dataWithStatus.count - 1
        put(Telemetry.statusKey(cmd), status == 0 ? "OK; \(payloadLength) data bytes" : "Scooter returned status \(status)",
            nil, cmd, elapsedMs)
        if status != 0 { return }
        let data = Array(dataWithStatus.dropFirst())
        switch cmd {
        case 0x70: settings(data, cmd, elapsedMs)
        case 0x71: put("ride_read_raw", data.isEmpty ? "Acknowledged; ride data arrives separately" : Hex.string(data), nil, cmd, elapsedMs)
        case 0x72: battery(data, cmd, elapsedMs)
        case 0x73: firmware(data, cmd, elapsedMs)
        case 0x74: if !data.isEmpty { put("scooter_serial", Telemetry.text(data, 0, min(17, data.count)), nil, cmd, elapsedMs) }
        case 0x75: if !data.isEmpty { put("battery_serial_raw", Hex.string(data), nil, cmd, elapsedMs) }
        case 0x76: history(data, cmd, elapsedMs)
        case 0x79: signStates(data, cmd, elapsedMs)
        case 0x7b: put("fault_history_raw", data.isEmpty ? Telemetry.emptyResponse : Hex.string(data), nil, cmd, elapsedMs)
        case 0x90: home(data, cmd, elapsedMs)
        case 0x91: ride(data, false, cmd, elapsedMs)
        case 0x92: ride(data, true, cmd, elapsedMs)
        default: break
        }
    }

    /// A last-known value kept from an earlier session (LastKnownReadings), for display only: it carries no read time
    /// (updatedMs 0), so no freshness rule ever counts it as live, and any real reading replaces it.
    public func restoreLastKnown(_ key: String, value: String, numeric: Double?, sourceCmd: Int) {
        guard let previous = readings[key], previous.value == nil else { return }
        put(key, value, numeric.flatMap { $0.isFinite ? $0 : nil }, sourceCmd, 0)
    }

    /// For display: these readings, and for every reading this telemetry has no value for, the kept one as last known
    /// (never live: no read time), key by key, as Android's display cache merges a new session over the saved one.
    /// The session's own telemetry is never changed: no decision reads a kept value.
    public func displayMerging(_ kept: Telemetry?) -> Telemetry {
        guard let kept else { return self }
        let t = Telemetry()
        for key in order {
            if let m = readings[key], m.value != nil { t.readings[key] = m }
            else if let k = kept.readings[key], k.value != nil { t.readings[key] = k.lastKnown }
        }
        return t
    }

    /// A copy whose every value is last known (no read time): what a previous session leaves for the next one.
    public func lastKnownCopy() -> Telemetry {
        let t = Telemetry()
        for key in order { if let m = readings[key], m.value != nil { t.readings[key] = m.lastKnown } }
        return t
    }

    /// Start a fresh connection without applying sign-state flags from a previous scooter or session.
    public func clear() {
        tally.clear()
        for key in order {
            let old = readings[key]!
            readings[key] = Metric(group: old.group, key: key, label: old.label, value: nil, numericValue: nil, sourceCmd: -1, updatedMs: -1)
        }
        rawFrames.removeAll(); responseStatuses.removeAll(); statusOrder.removeAll()
        odometerBits = 0; odometerExtended = false; homeMode = false; settingsByteIsAcceleration = false; noChargeLimitReading = false
        rawVoltage = nil; rawCurrent = nil; rawTemperature = nil
        voltageCmd = -1; currentCmd = -1; temperatureCmd = -1
        voltageMs = -1; currentMs = -1; temperatureMs = -1
        electricalBatch = 0; voltageBatch = -1; currentBatch = -1
        currentSignState = nil; temperatureSignState = nil
        speedPeaks.removeAll()
    }

    /// Speeds that may still be the fastest fresh one when takeSpeedPeak next runs, oldest and fastest first; clear()
    /// empties it for a new connection.
    private var speedPeaks: [(kmh: Double, arrivedMs: Int64)] = []

    /// The fastest fresh speed reported since the last call, or nil if there is none, and starts over (Telemetry.
    /// takeSpeedPeak). Unlike a metric it doesn't lose a brief peak to the next sample; a reading older than
    /// AutoStartPolicy.speedFreshMs counts as no speed, so readings that piled up while away don't reach it. A new
    /// connection starts empty. Riding mode's tune menu and Range at this pace's sheet are its only readers.
    public func takeSpeedPeak(_ nowMs: Int64) -> Double? {
        dropExpiredSpeedPeaks(nowMs)
        let peak = speedPeaks.first
        speedPeaks.removeAll()
        return peak?.kmh
    }

    private func noteSpeedPeak(_ kmh: Double, _ time: Int64) {
        // A faster or equal reading that's also newer outlasts every slower one before it.
        while let last = speedPeaks.last, last.kmh <= kmh { speedPeaks.removeLast() }
        speedPeaks.append((kmh, time))
        dropExpiredSpeedPeaks(time)
    }

    private func dropExpiredSpeedPeaks(_ nowMs: Int64) {
        while let first = speedPeaks.first, nowMs < first.arrivedMs || nowMs - first.arrivedMs > AutoStartPolicy.speedFreshMs {
            speedPeaks.removeFirst()
        }
    }

    /// Display-only names observed per model. The parser keeps the original mode code: other models give these bytes
    /// other meanings, and these names must never be used to infer which command changes a riding mode.
    public static func drivingModeLabel(productId: Int, code: Double?) -> String {
        guard let code, code.isFinite else { return "—" }
        if productId == 2538 {
            if code == 11 { return "WALK" }; if code == 2 { return "ECO" }; if code == 3 { return "SPORT" }
        }
        if productId == 25462 {
            if code == 11 { return "WALK" }; if code == 2 { return "DRIVE" }; if code == 3 || code == 5 { return "SPORT" }
        }
        if productId == 23452 {
            if code == 11 { return "WALK" }; if code == 2 { return "DRIVE" }; if code == 3 { return "SPORT" }
        }
        let value = code == code.rounded(.toNearestOrEven) ? JavaFormat.fixed(code, 0) : JavaFormat.doubleToString(code)
        return value + Telemetry.rawSuffix
    }

    /// Telemetry.rawReading: a reading Volt couldn't decode, kept as its raw value (" (raw)" on the value, or "(raw" in
    /// its stored name). Display only: the readings' details mark it "(raw)" (StatsScreen.showMetricDetails).
    public static func rawReading(label: String?, value: String?) -> Bool {
        (value?.hasSuffix(rawSuffix) ?? false) || (label?.contains("(raw") ?? false)
    }

    // MARK: decoding

    private func settings(_ data: [UInt8], _ cmd: Int, _ time: Int64) {
        for i in 0..<Telemetry.settingsFields.count {
            guard Telemetry.has(data, i, 1) else { continue }
            let value = Int64(data[i])
            if i == 1 {
                raw("settings_mode_raw", value, cmd, time)
                if !homeMode && !settingsByteIsAcceleration { raw("driving_mode", value, cmd, time) }
            } else if i == 2 {
                lock(Int(value), cmd, time)
            } else if i == 7 {
                put("display_units", value == 0 ? Telemetry.imperial : value == 1 ? Telemetry.metric : "\(value) (raw)",
                    Double(value), cmd, time)
            } else {
                raw(Telemetry.settingsFields[i].0, value, cmd, time)
            }
        }
        if Telemetry.has(data, 27, 4) { raw("scheduled_charge_time_raw", Telemetry.unsigned(data, 27, 4, true), cmd, time) }
        if !noChargeLimitReading && Telemetry.has(data, 31, 1) { percent("charge_limit_percent", Int(data[31]), cmd, time) }
        let extra = ["low_power", "timed_charging", "auto_lock_time", "speed_limit_eligibility", "weather", "slope_assist",
                     "long_range_mode", "overspeed_control", "overspeed_alert"]
        for (i, key) in extra.enumerated() where Telemetry.has(data, 32 + i, 1) { raw(key, Int64(data[32 + i]), cmd, time) }
        // The official app deliberately does not decode byte 41.
        if Telemetry.has(data, 42, 1) { raw("drive_speed_limit", Int64(data[42]), cmd, time) }
    }

    private func battery(_ data: [UInt8], _ cmd: Int, _ time: Int64) {
        if Telemetry.has(data, 0, 1) { batteryStatus(Int(data[0]), cmd, time) }
        if Telemetry.has(data, 1, 1) { percent("battery_percent", Int(data[1]), cmd, time) }
        electrical(data, 2, 6, false, cmd, time)
        if Telemetry.has(data, 10, 1) { percent("battery_health_percent", Int(data[10]), cmd, time) }
        if Telemetry.has(data, 11, 1) && time >= temperatureMs {
            rawTemperature = Int64(data[11]); temperatureCmd = cmd; temperatureMs = time
            refreshSignedReadings()
        }
        if Telemetry.has(data, 12, 1) { raw("charging_state", Int64(data[12]), cmd, time) }
        measured(data, 13, 2, false, "charge_cycles", 1, Telemetry.suffixCharges, 0, cmd, time)
        measured(data, 15, 3, true, "energy_throughput_wh", 1, Telemetry.suffixWattHour, 0, cmd, time)
        measured(data, 18, 2, true, "capacity_throughput_ah", 1, Telemetry.suffixAmpHour, 0, cmd, time)
        measured(data, 20, 2, true, "deep_discharge", 1, "", 0, cmd, time)
        if Telemetry.has(data, 22, 1) { raw("self_discharge_raw", Int64(data[22]), cmd, time) }
        measured(data, 23, 2, true, "rated_capacity_ah", 100, Telemetry.suffixAmpHour, 2, cmd, time)
        if Telemetry.has(data, 23, 2) && Telemetry.has(data, 10, 1) && data[10] <= 100 {
            let capacity = Double(Telemetry.unsigned(data, 23, 2, true) * Int64(data[10])) / 10000.0
            quantity("health_adjusted_capacity_ah", capacity, Telemetry.suffixAmpHour, 2, cmd, time)
        }
        if Telemetry.has(data, 25, 3) {
            let year = Int(data[25]), month = Int(data[26]), day = Int(data[27])
            let date = year <= 99 && month >= 1 && month <= 12 && day >= 1 && day <= 31
                ? "20" + Telemetry.pad2(year) + "-" + Telemetry.pad2(month) + "-" + Telemetry.pad2(day)
                : "Year \(year), month \(month), day \(day) (raw)"
            put("battery_manufactured", date, nil, cmd, time)
        }
        if Telemetry.has(data, 28, 6) {
            put("high_temperature_duration",
                "\(data[28]) y \(data[29]) mo \(data[30]) d \(data[31]) h \(data[32]) min \(data[33]) s", nil, cmd, time)
        }
        if Telemetry.has(data, 34, 2) { raw("extreme_temperature_charge_raw", Telemetry.unsigned(data, 34, 2, true), cmd, time) }
    }

    private func electrical(_ data: [UInt8], _ voltageOffset: Int, _ currentOffset: Int, _ zeroMeansUnavailable: Bool,
                            _ cmd: Int, _ time: Int64) {
        electricalBatch += 1
        let batch = electricalBatch
        let suppliedVoltage = Telemetry.has(data, voltageOffset, 4) && Telemetry.unsigned(data, voltageOffset, 4, false) != 0
        if Telemetry.has(data, voltageOffset, 4) && time >= voltageMs
            && (!zeroMeansUnavailable || Telemetry.unsigned(data, voltageOffset, 4, false) != 0) {
            let value = Telemetry.unsigned(data, voltageOffset, 4, false)
            rawVoltage = value; voltageCmd = cmd; voltageMs = time; voltageBatch = batch
            quantity("voltage_v", Double(value) / 1000.0, Telemetry.suffixVolt, 3, cmd, time)
        }
        if Telemetry.has(data, currentOffset, 4) && time >= currentMs
            && (!zeroMeansUnavailable || suppliedVoltage || Telemetry.unsigned(data, currentOffset, 4, false) != 0) {
            rawCurrent = Telemetry.unsigned(data, currentOffset, 4, false); currentCmd = cmd; currentMs = time; currentBatch = batch
        }
        refreshSignedReadings()
    }

    private func refreshSignedReadings() {
        if let rawCurrent {
            let amps = Double(Telemetry.signedMagnitude(rawCurrent, 0x8000_0000, currentSignState)) / 1000.0
            quantity("current_a", amps, Telemetry.suffixAmp, 3, currentCmd, currentMs)
            // Never combine measurements from different reports into a new power reading.
            if let rawVoltage, voltageBatch == currentBatch {
                quantity("power_w", Double(rawVoltage) / 1000.0 * amps, Telemetry.suffixWatt, 1, currentCmd, currentMs)
            }
        }
        if let rawTemperature {
            quantity("temperature_c", Double(Telemetry.signedMagnitude(rawTemperature, 0x80, temperatureSignState)),
                     Telemetry.suffixCelsius, 0, temperatureCmd, temperatureMs)
        }
    }

    private func signStates(_ data: [UInt8], _ cmd: Int, _ time: Int64) {
        // Only 0/1 have a known sign meaning; other bytes stay diagnostics.
        if Telemetry.has(data, 0, 1) && readings["temperature_sign_state"]!.updatedMs <= time {
            let state = Int(data[0])
            raw("temperature_sign_state", Int64(state), cmd, time)
            if state <= 1 { temperatureSignState = state }
        }
        if Telemetry.has(data, 1, 1) && readings["current_sign_state"]!.updatedMs <= time {
            let state = Int(data[1])
            raw("current_sign_state", Int64(state), cmd, time)
            if state <= 1 { currentSignState = state }
        }
        refreshSignedReadings()
    }

    private func home(_ data: [UInt8], _ cmd: Int, _ time: Int64) {
        if Telemetry.has(data, 0, 1) {
            let warning = Int(data[0])
            put("warning_code", warning == 0 ? Telemetry.noWarning : Telemetry.warningPrefix + "\(warning)", Double(warning), cmd, time)
        }
        if Telemetry.has(data, 1, 1) { homeMode = true; raw("driving_mode", Int64(data[1]), cmd, time) }
        if Telemetry.has(data, 2, 1) { percent("battery_percent", Int(data[2]), cmd, time) }
        if Telemetry.has(data, 3, 1) { batteryStatus(Int(data[3]), cmd, time) }
        if Telemetry.has(data, 4, 1) { raw("charging_state", Int64(data[4]), cmd, time) }
        if Telemetry.has(data, 5, 1) { raw("lock_push_warning", Int64(data[5]), cmd, time) }
        measured(data, 6, 1, false, "remaining_range_km", 1, Telemetry.suffixRange, 0, cmd, time)
        // 0 means 'not supplied'; 1/2 are unlocked/locked.
        if Telemetry.has(data, 7, 1) && data[7] > 0 { lock(Int(data[7]) - 1, cmd, time) }
        electrical(data, 8, 12, true, cmd, time)
        if Telemetry.has(data, 17, 1) { raw("hide_e9", Int64(data[17]), cmd, time) }
    }

    private func ride(_ data: [UInt8], _ expanded: Bool, _ cmd: Int, _ time: Int64) {
        put("ride_report_format", expanded ? "v1: tenths; optional 32-bit odometer" : "v0: whole units", expanded ? 1 : 0, cmd, time)
        if Telemetry.has(data, 0, 1) { percent("battery_percent", Int(data[0]), cmd, time) }
        if Telemetry.has(data, 1, 1) { raw("driving_status", Int64(data[1]), cmd, time) }
        if expanded {
            measured(data, 2, 2, false, "speed_kmh", 10, Telemetry.suffixKmh, 1, cmd, time)
            measured(data, 4, 1, false, "remaining_range_km", 1, Telemetry.suffixRange, 0, cmd, time)
            measured(data, 5, 2, false, "trip_km", 10, Telemetry.suffixKm, 1, cmd, time)
            measured(data, 7, 1, false, "trip_minutes", 1, Telemetry.suffixMinute, 0, cmd, time)
            measured(data, 8, 2, false, "maximum_speed_kmh", 10, Telemetry.suffixKmh, 1, cmd, time)
            measured(data, 10, 2, false, "average_speed_kmh", 10, Telemetry.suffixKmh, 1, cmd, time)
            // The official app selects the optional unsigned32 value when present AND nonzero.
            if Telemetry.has(data, 14, 4) && Telemetry.unsigned(data, 14, 4, false) > 0 {
                measured(data, 14, 4, false, "odometer_km", 10, Telemetry.suffixKm, 1, cmd, time)
            } else {
                measured(data, 12, 2, false, "odometer_km", 10, Telemetry.suffixKm, 1, cmd, time)
            }
        } else {
            measured(data, 2, 1, false, "speed_kmh", 1, Telemetry.suffixKmh, 0, cmd, time)
            measured(data, 3, 1, false, "remaining_range_km", 1, Telemetry.suffixRange, 0, cmd, time)
            measured(data, 4, 1, false, "trip_km", 1, Telemetry.suffixKm, 0, cmd, time)
            measured(data, 5, 1, false, "trip_minutes", 1, Telemetry.suffixMinute, 0, cmd, time)
            measured(data, 6, 1, false, "maximum_speed_kmh", 1, Telemetry.suffixKmh, 0, cmd, time)
            measured(data, 7, 1, false, "average_speed_kmh", 1, Telemetry.suffixKmh, 0, cmd, time)
            measured(data, 8, 1, false, "odometer_km", 1, Telemetry.suffixKm, 0, cmd, time)
        }
        odometerBits = !expanded ? 8
            : Telemetry.has(data, 14, 4) && Telemetry.unsigned(data, 14, 4, false) > 0 ? 32
            : Telemetry.has(data, 12, 2) ? 16 : 0
        odometerExtended = expanded && Telemetry.has(data, 14, 4)
    }

    private func firmware(_ data: [UInt8], _ cmd: Int, _ time: Int64) {
        let names = ["meter_version", "controller_version", "battery_version", "screen_version", "uwb_version"]
        for (i, name) in names.enumerated() where Telemetry.has(data, i * 4, 4) {
            var value = ""
            var ascii = true
            for j in 0..<4 {
                let part = data[i * 4 + j]
                if part < 32 || part > 126 { ascii = false }
                if j > 0 { value.append(".") }
                value.unicodeScalars.append(Unicode.Scalar(part))
            }
            put(name, ascii ? value : Hex.string(Array(data[(i * 4)..<(i * 4 + 4)])) + Telemetry.rawSuffix, nil, cmd, time)
        }
    }

    private func history(_ data: [UInt8], _ cmd: Int, _ time: Int64) {
        let records = data.count / 8
        let valid = data.count % 8 == 0 || data.count % 8 == 1
        if !valid {
            put(Telemetry.statusKey(cmd), "OK; incomplete history record (\(data.count) data bytes)", nil, cmd, time)
            return
        }
        let version = data.count % 8 == 0 ? 0 : Int(data[data.count - 1])
        if version != 0 && version != 1 {
            put("stored_trips", Telemetry.unknownFormat + "\(version)" + Telemetry.unknownFormatSeparator + "\(records)"
                + Telemetry.unknownFormatRecords, nil, cmd, time)
            return
        }
        var result = ""
        var count = 0
        let scale = version == 1 ? 10.0 : 1.0, decimals = version == 1 ? 1 : 0
        for i in 0..<records {
            let offset = i * 8
            let mileage = Telemetry.unsigned(data, offset + 2, 2, false)
            if mileage == 0 { continue } // the official app leaves out unused records
            if count > 0 { result += "\n" }
            count += 1
            result += "Trip \(count): " + JavaFormat.fixed(Double(mileage) / scale, decimals) + " km; "
                + "\(Telemetry.unsigned(data, offset, 2, false)) min; avg "
                + JavaFormat.fixed(Double(Telemetry.unsigned(data, offset + 4, 2, false)) / scale, decimals) + " km/h; max "
                + JavaFormat.fixed(Double(Telemetry.unsigned(data, offset + 6, 2, false)) / scale, decimals) + " km/h"
        }
        put("stored_trips", count == 0 ? Telemetry.noTrips : result, Double(count), cmd, time)
    }

    private func batteryStatus(_ value: Int, _ cmd: Int, _ time: Int64) {
        put("battery_status", value == 0 ? Telemetry.batteryNormal : Telemetry.batteryAbnormalPrefix + "\(value)", Double(value), cmd, time)
    }

    private func lock(_ value: Int, _ cmd: Int, _ time: Int64) {
        put("lock_status", value == 0 ? Telemetry.unlocked : value == 1 ? Telemetry.locked : "\(value) (raw)", Double(value), cmd, time)
    }

    private func percent(_ key: String, _ value: Int, _ cmd: Int, _ time: Int64) {
        if value > 100 {
            let diagnostic = readings[Telemetry.statusKey(cmd)]!
            put(Telemetry.statusKey(cmd), (diagnostic.value ?? "null") + "; invalid \(key)=\(value)", nil, cmd, time)
            return
        }
        put(key, "\(value)" + Telemetry.suffixPercent, Double(value), cmd, time)
    }

    private func measured(_ data: [UInt8], _ offset: Int, _ length: Int, _ bigEndian: Bool, _ key: String,
                          _ divisor: Double, _ unit: String, _ decimals: Int, _ cmd: Int, _ time: Int64) {
        if Telemetry.has(data, offset, length) {
            quantity(key, Double(Telemetry.unsigned(data, offset, length, bigEndian)) / divisor, unit, decimals, cmd, time)
        }
    }

    private func quantity(_ key: String, _ value: Double, _ unit: String, _ decimals: Int, _ cmd: Int, _ time: Int64) {
        put(key, JavaFormat.fixed(value, decimals) + unit, value, cmd, time)
    }

    private func raw(_ key: String, _ value: Int64, _ cmd: Int, _ time: Int64) {
        put(key, "\(value)" + Telemetry.rawSuffix, Double(value), cmd, time)
    }

    private func put(_ key: String, _ value: String, _ numeric: Double?, _ cmd: Int, _ time: Int64) {
        guard let previous = readings[key], previous.updatedMs <= time else { return }
        if let numeric, key == "speed_kmh" { noteSpeedPeak(numeric, time) }
        readings[key] = Metric(group: previous.group, key: key, label: previous.label, value: value, numericValue: numeric,
                               sourceCmd: cmd, updatedMs: time)
        tally.note(key, numeric, cmd: cmd, time: time)
    }

    private func setStatus(_ cmd: Int, _ status: Int) {
        if responseStatuses[cmd] == nil { statusOrder.append(cmd) }
        responseStatuses[cmd] = status
    }

    // MARK: helpers

    static func has(_ data: [UInt8], _ offset: Int, _ length: Int) -> Bool {
        offset >= 0 && length >= 0 && offset <= data.count && length <= data.count - offset
    }

    static func unsigned(_ data: [UInt8], _ offset: Int, _ length: Int, _ bigEndian: Bool) -> Int64 {
        var result: Int64 = 0
        for i in 0..<length {
            let index = bigEndian ? offset + i : offset + length - 1 - i
            result = (result << 8) | Int64(data[index])
        }
        return result
    }

    static func signedMagnitude(_ raw: Int64, _ signBit: Int64, _ separateSignState: Int?) -> Int64 {
        let magnitude = raw & (signBit - 1)
        return (raw & signBit) != 0 || separateSignState == 1 ? -magnitude : magnitude
    }

    static func text(_ data: [UInt8], _ offset: Int, _ length: Int) -> String {
        var end = offset + length
        while end > offset && data[end - 1] == 0 { end -= 1 }
        let decoded = String(decoding: data[offset..<end], as: UTF8.self)
        for scalar in decoded.unicodeScalars where scalar.value < 32 || scalar.value == 127 || scalar.value == 0xfffd {
            return Hex.string(Array(data[offset..<(offset + length)])) + rawSuffix
        }
        return decoded.isEmpty ? emptySerial : decoded
    }

    static func pad2(_ value: Int) -> String { value < 10 ? "0\(value)" : "\(value)" }

    static func statusKey(_ cmd: Int) -> String { "response_" + hex2(cmd) }

    static func hex2(_ value: Int) -> String {
        let digits = Array("0123456789abcdef")
        return String([digits[(value >> 4) & 15], digits[value & 15]])
    }

    static func commandName(_ cmd: Int) -> String {
        let name: String
        switch cmd {
        case 0x70: name = "Scooter settings read"
        case 0x71: name = "Ride read"
        case 0x72: name = "Battery diagnostics read"
        case 0x73: name = "Firmware versions read"
        case 0x74: name = "Scooter serial read"
        case 0x75: name = "Battery serial read"
        case 0x76: name = "Ride history read"
        case 0x79: name = "Battery sign states read"
        case 0x7b: name = "Fault history read"
        case 0x90: name = "Home telemetry report"
        case 0x91: name = "Ride telemetry report v0"
        case 0x92: name = "Ride telemetry report v1"
        default: name = "Read"
        }
        return name + " (0x" + hex2(cmd).uppercased() + ")"
    }
}

/// Java's number formatting, as Volt's stored readings use it (String.format(Locale.US, "%.nf")). Java rounds the
/// shortest decimal form of the double half-up, where C's printf rounds the exact binary value: 0.125 is "0.13" in
/// Java and "0.12" in C. The parity cases hold both kinds of tie.
public enum JavaFormat {
    public static func fixed(_ input: Double, _ decimals: Int) -> String {
        // String.format prints these as words, whatever the precision.
        if input.isNaN { return "NaN" }
        if input.isInfinite { return input < 0 ? "-Infinity" : "Infinity" }
        let value = input == 0 ? 0.0 : input
        let negative = value < 0
        var (digits, point) = shortestDigits(abs(value))
        if point < 0 { digits = [Int](repeating: 0, count: -point) + digits; point = 0 }
        let keep = point + decimals
        if keep < digits.count {
            let roundUp = digits[keep] >= 5
            digits = Array(digits[0..<keep])
            if roundUp {
                var i = keep - 1
                while i >= 0 {
                    digits[i] += 1
                    if digits[i] < 10 { break }
                    digits[i] = 0
                    i -= 1
                }
                if i < 0 { digits.insert(1, at: 0); point += 1 }
            }
        }
        while digits.count < point + decimals { digits.append(0) }
        var integer = digits[0..<point].map(String.init).joined()
        while integer.count > 1 && integer.hasPrefix("0") { integer.removeFirst() }
        if integer.isEmpty { integer = "0" }
        let fraction = digits[point..<(point + decimals)].map(String.init).joined()
        return (negative ? "-" : "") + integer + (decimals > 0 ? "." + fraction : "")
    }

    /// The shortest round-trip decimal digits of a finite, non-negative double, with the decimal point after `point`
    /// digits (point may be negative or exceed the digit count).
    static func shortestDigits(_ value: Double) -> (digits: [Int], point: Int) {
        let text = "\(value)" // Swift prints the shortest form that reads back as the same double
        var mantissa = Substring(text), exponent = 0
        if let e = text.firstIndex(where: { $0 == "e" || $0 == "E" }) {
            mantissa = text[..<e]
            exponent = Int(text[text.index(after: e)...])!
        }
        let parts = mantissa.split(separator: ".", omittingEmptySubsequences: false)
        let integer = parts[0], fraction = parts.count > 1 ? parts[1] : ""
        let digits = (integer + fraction).map { Int(String($0))! }
        return (digits, integer.count + exponent)
    }

    /// Java's Double.toString for the values Volt formats this way (non-integral raw codes, in practice).
    static func doubleToString(_ value: Double) -> String {
        let text = "\(value)"
        return text.contains("e") ? text.uppercased() : text
    }
}
