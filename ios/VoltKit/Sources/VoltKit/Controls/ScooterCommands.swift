// Named, bounded scooter controls: no register or opcode console. Ported from Volt's ScooterCommands.java (the
// catalogue, the builders and validPayload). Parity: ios/Parity/controls-v1.json ("catalogue", "builders", "payloads").
//
// The catalogue's option domains and labels are Volt's UT5 MAX layer; other models get FeatureVariants from
// ModelRegistry. Sending a control is not confirmation: the session waits for its reply and a fresh readback.
//
// Not ported, deliberately: the PIN builders and parser (0x63, 0x7A), proximity unlock's builder, and the voice
// multi-field write. WireCommands can't build those opcodes at all.

public enum ScooterCommands {
    public enum FeatureType: String, Sendable { case toggle = "TOGGLE", choice = "CHOICE", slider = "SLIDER", time = "TIME", pin = "PIN" }

    /// A control's name or caption as Android's Msg: a catalog key (a light zone's pattern and colours: with the zone's
    /// own name key as the argument), worded when read in the language asked for. Never stored as text: the catalogue is
    /// made once, and a language switch must reach Controls, its search and the lock-duration warning (#1036 r1 F08).
    struct Words: Sendable {
        let key: String
        let zone: String?
        static let none = Words(key: "", zone: nil)

        func text(_ language: String = TextCatalog.language) -> String {
            guard !key.isEmpty else { return "" }
            guard let zone else { return TextCatalog.render(key, language: language) }
            return TextCatalog.render(key, language: language, args: [.text(TextCatalog.render(zone, language: language))])
        }
    }

    public final class Feature: Sendable {
        public let key, group, unit, readbackKey, capability, keywords: String
        public let type: FeatureType
        public let cmd, min, max, step, payloadOffset, readbackCmd, readbackMask, readbackShift: Int
        public let options: [String]
        public let optionValues: [Int]
        public let sensitive, requiresParked, experimental, requiresBond, requiresPin: Bool
        let prefix: [Int]
        let labelWords, aboutWords: Words

        fileprivate init(_ key: String, _ label: Words, _ group: String, _ description: Words, _ type: FeatureType, _ unit: String,
                         _ cmd: Int, _ min: Int, _ max: Int, _ step: Int, _ options: [String], _ optionValues: [Int], _ prefix: [Int],
                         _ readbackKey: String, _ payloadOffset: Int, _ mask: Int, _ shift: Int, _ capability: String,
                         _ sensitive: Bool, _ parked: Bool) {
            precondition(options.count == optionValues.count, "Option labels and values differ")
            self.key = key; self.labelWords = label; self.group = group; self.aboutWords = description; self.type = type; self.unit = unit
            self.cmd = cmd; self.min = min; self.max = max; self.step = step; self.options = options; self.optionValues = optionValues
            self.prefix = prefix; self.readbackKey = readbackKey; self.payloadOffset = payloadOffset; self.readbackCmd = sensitive ? 0x7a : 0x70
            self.readbackMask = mask; self.readbackShift = shift; self.capability = capability; self.sensitive = sensitive
            self.requiresParked = parked; self.requiresBond = key == "proximity_key"; self.requiresPin = requiresBond
            self.experimental = ["acceleration", "speed_limit", "dual_drive", "drive_speed_limit", "long_range_mode", "overspeed_control",
                                 "prompt_tone"].contains(key)
            self.keywords = ScooterCommands.keywords(key)
        }

        /// The name in the language shown now (Android's label()).
        public var label: String { labelWords.text() }
        /// The caption in the language shown now, "" when there is none (Android's description()).
        public var description: String { aboutWords.text() }

        /// Label, caption and search-only keywords in English, for settings search (Android's searchText: its label and
        /// description stay the English ids; the shown words are matched beside them).
        public var searchText: String {
            labelWords.text(AppLanguages.english) + " " + aboutWords.text(AppLanguages.english) + " " + keywords
        }

        /// The label inside a sentence ("Applying %1$s…"; Android's Feature.inSentence, #981): English keeps its
        /// lower-cased form; another language shows its own label as it is, since lower-casing is wrong where nouns keep
        /// a capital (German) or the name opens the sentence ("%1$s: wird übernommen…").
        public var inSentence: String { TextCatalog.language == AppLanguages.english ? label.lowercased() : label }

        /// The setting whose option is Off, or nil where the control has no Off (a choice of levels, a number).
        public var offValue: Int? {
            for i in 0..<Swift.min(options.count, optionValues.count) where options[i] == "Off" { return optionValues[i] }
            return nil
        }

        /// Speed caps send 0 to disable themselves, so 0 reads as Off.
        public var zeroIsOff: Bool { key == "speed_limit" || key == "drive_speed_limit" }

        public func allows(_ value: Int) -> Bool {
            if value < min || value > max || (value - min) % step != 0 { return false }
            if key == "speed_limit" && value > 0 && value < 8 { return false }
            if key == "drive_speed_limit" && value > 0 && value < 5 { return false }
            if optionValues.isEmpty { return true }
            return optionValues.contains(value)
        }

        public func valueLabel(_ value: Int) -> String {
            if value == 0 && zeroIsOff { return "Off" }
            for i in optionValues.indices where optionValues[i] == value { return options[i] }
            return String(value) + (unit.isEmpty ? "" : " " + unit)
        }

        /// Extracts a field only from an accepted, long enough readback.
        public func readback(_ frame: Frame?) -> Int? {
            guard !sensitive, type != .time, let frame, frame.cmd == readbackCmd, !frame.data.isEmpty, frame.data[0] == 0,
                  payloadOffset >= 0, frame.data.count > payloadOffset + 1 else { return nil }
            let raw = Int(frame.data[payloadOffset + 1])
            if key == "speed_limit" || key == "drive_speed_limit" { return raw & 128 == 0 ? 0 : raw & 127 }
            return (raw & readbackMask) >> readbackShift
        }

        /// Wire selector bytes before the value (0x6e/0x6f/0x81 selector, 0x6d target and sub).
        var selector: [Int] { prefix }

        public func timeReadback(_ frame: Frame?) -> Int64? {
            guard type == .time, let frame, frame.cmd == readbackCmd, !frame.data.isEmpty, frame.data[0] == 0,
                  frame.data.count >= payloadOffset + 5 else { return nil }
            let o = payloadOffset + 1, d = frame.data
            return Int64(d[o]) << 24 | Int64(d[o + 1]) << 16 | Int64(d[o + 2]) << 8 | Int64(d[o + 3])
        }
    }

    static let groupSecurity = "Security", groupRide = "Ride", groupLights = "Lights & sound"
    static let groupPreferences = "Preferences", groupBattery = "Battery"

    /// Every read Volt sends (never 0x7A, the PIN).
    static let reads = [0x70, 0x71, 0x72, 0x73, 0x74, 0x75, 0x76, 0x79, 0x7b]

    private static func label(_ key: String) -> Words { Words(key: ControlsText.featureLabelKeys[key]!, zone: nil) }
    private static func about(_ key: String) -> Words { ControlsText.featureAboutKeys[key].map { Words(key: $0, zone: nil) } ?? .none }

    static let catalogue: [Feature] = {
        var out: [Feature] = []
        func add(_ key: String, _ label: Words, _ group: String, _ description: Words, _ type: FeatureType, _ unit: String, _ cmd: Int,
                 _ min: Int, _ max: Int, _ step: Int, _ options: [String], _ values: [Int], _ prefix: [Int], _ readback: String,
                 _ offset: Int, _ mask: Int, _ shift: Int, _ capability: String, _ sensitive: Bool, _ parked: Bool) {
            precondition(!out.contains { $0.key == key })
            out.append(Feature(key, label, group, description, type, unit, cmd, min, max, step, options, values, prefix, readback, offset,
                               mask, shift, capability, sensitive, parked))
        }
        func toggle(_ key: String, _ group: String, _ cmd: Int, _ offset: Int, _ readback: String, _ capability: String, _ parked: Bool) {
            add(key, label(key), group, about(key), .toggle, "", cmd, 0, 1, 1, ["Off", "On"], [0, 1], [], readback, offset, 255, 0,
                capability, false, parked)
        }
        func choice(_ key: String, _ group: String, _ cmd: Int, _ values: [Int], _ options: [String], _ offset: Int, _ readback: String,
                    _ capability: String, _ parked: Bool) {
            add(key, label(key), group, about(key), .choice, "", cmd, values.min()!, values.max()!, 1, options, values, [], readback, offset,
                255, 0, capability, false, parked)
        }
        func lights(_ key: String, _ target: Int, _ settingOffset: Int, _ colorOffset: Int, _ name: Words) {
            let readback = target == 4 ? "ambient_light" : "drive_light", colour = target == 4 ? "eco_light" : "sport_light"
            add(key + "_light", name, groupLights, .none, .toggle, "", 0x6d, 0, 1, 1, ["Off", "On"], [0, 1], [target, 0], readback,
                settingOffset, 128, 7, "ambientV3", false, false)
            add(key + "_pattern", Words(key: ControlsText.lightPatternKey, zone: name.key), groupLights, .none, .choice, "", 0x6d, 0, 2, 1,
                ["Always on", "Follow headlights", "Breathing"], [0, 1, 2], [target, 1], readback, settingOffset, 127, 0, "ambientV3", false, false)
            add(key + "_color", Words(key: ControlsText.lightColorKey, zone: name.key), groupLights, .none, .choice, "", 0x6d, 0, 1, 1, ["Ice blue", "Red"], [0, 1],
                [target, 2], colour, colorOffset, 15, 0, "ambientV3", false, false)
            add(key + "_boost_color", Words(key: ControlsText.lightBoostColorKey, zone: name.key), groupLights, .none, .choice, "", 0x6d, 0, 1, 1, ["Ice blue", "Red"],
                [0, 1], [target, 3], colour, colorOffset, 240, 4, "ambientV3", false, false)
        }
        toggle("lock", groupSecurity, 0x51, 2, "lock_status", "", true)
        toggle("cruise_control", groupRide, 0x52, 3, "cruise_control", "cruise", true)
        choice("energy_recovery", groupRide, 0x53, [0, 30, 60, 90], ["Off", "Low", "Medium", "High"], 5, "energy_recovery", "ers", true)
        choice("acceleration", groupRide, 0x58, [3, 5], ["Eco", "Turbo"], 1, "driving_mode", "acceleration", true)
        // The legacy key keeps saved control evidence. The official TailLight sends 0x54 and reads byte 4; not a headlight.
        toggle("headlight", groupLights, 0x54, 4, "tail_light", "", false)
        toggle("auto_sensor", groupLights, 0x57, 8, "auto_sensor", "autoSensor", false)
        toggle("traction_control", groupRide, 0x5f, 11, "traction_control", "tcs", true)
        toggle("turn_sound", groupLights, 0x60, 12, "turn_sound", "turnSound", false)
        add("display_units", label("display_units"), groupPreferences, .none, .choice, "", 0x55, 0, 1, 1, ["Miles / mph", "Kilometers / km/h"],
            [0, 1], [], "display_units", 7, 255, 0, "", false, false)
        choice("range_algorithm", groupPreferences, 0x56, [0, 1, 2, 3, 4],
               ["Theoretical", "Actual riding", "D-mode estimate", "Sport estimate", "Eco estimate"], 6, "range_algorithm", "mileageAlgorithm", false)
        add("start_speed", label("start_speed"), groupRide, .none, .slider, "km/h", 0x6a, 0, 5, 1, [], [], [], "start_speed", 19, 255, 0,
            "startSpeed", false, true)
        add("speed_limit", label("speed_limit"), groupRide, .none, .slider, "km/h", 0x6b, 0, 32, 1, [], [], [], "speed_limit", 20, 127, 0,
            "limitSpeed", false, true)
        add("maximum_speed", label("maximum_speed"), groupRide, about("maximum_speed"), .choice, "km/h", 0x6e, 25, 50, 1,
            ["25 km/h", "32 km/h", "40 km/h", "50 km/h"], [25, 32, 40, 50], [1], "maximum_speed_setting", 25, 255, 0, "maxSpeed", false, true)
        add("dual_drive", label("dual_drive"), groupRide, .none, .toggle, "", 0x6e, 0, 1, 1, ["Single motor", "Dual motor"], [0, 1], [2],
            "drive_mode_setting", 26, 255, 0, "dualDrive", false, true)
        add("drive_speed_limit", label("drive_speed_limit"), groupRide, .none, .slider, "km/h", 0x6e, 0, 20, 1, [], [], [3],
            "drive_speed_limit", 42, 127, 0, "multiSpeedLimit", false, true)
        add("charge_limit", label("charge_limit"), groupBattery, .none, .choice, "%", 0x6f, 80, 100, 5, ["80%", "85%", "90%", "95%", "100%"],
            [80, 85, 90, 95, 100], [4], "charge_limit_percent", 31, 255, 0, "chargeLimit", false, true)
        add("timed_charging", label("timed_charging"), groupBattery, .none, .toggle, "", 0x6f, 0, 1, 1, ["Off", "On"], [0, 1], [1],
            "timed_charging", 33, 255, 0, "timedCharge", false, true)
        add("charge_start", label("charge_start"), groupBattery, .none, .time, "", 0x6f, 0, Int(Int32.max), 1, [], [], [3],
            "scheduled_charge_time_raw", 27, 255, 0, "timedCharge", false, true)
        add("lock_expiry", label("lock_expiry"), groupSecurity, about("lock_expiry"), .choice, "", 0x6f, 1, 3, 1,
            ["6 hours", "12 hours", "24 hours"], [1, 2, 3], [2], "auto_lock_time", 34, 255, 0, "lockTime", false, true)
        add("low_power", label("low_power"), groupBattery, .none, .toggle, "", 0x6f, 0, 1, 1, ["Off", "On"], [0, 1], [5], "low_power", 32,
            255, 0, "lowPower", false, true)
        add("long_range_mode", label("long_range_mode"), groupBattery, .none, .toggle, "", 0x6f, 0, 1, 1, ["Off", "On"], [0, 1], [7],
            "long_range_mode", 38, 255, 0, "longRange", false, true)
        add("hill_start_assist", label("hill_start_assist"), groupRide, about("hill_start_assist"), .toggle, "", 0x81, 0, 1, 1,
            ["Off", "On"], [0, 1], [1], "slope_assist", 37, 1, 0, "slopeSup", false, true)
        add("parking_assist", label("parking_assist"), groupRide, about("parking_assist"), .toggle, "", 0x81, 0, 1, 1, ["Off", "On"],
            [0, 1], [2], "slope_assist", 37, 2, 1, "slopeSup", false, true)
        add("hill_descent_control", label("hill_descent_control"), groupRide, about("hill_descent_control"), .toggle, "", 0x81, 0, 1, 1,
            ["Off", "On"], [0, 1], [3], "slope_assist", 37, 4, 2, "slopeSup", false, true)
        toggle("overspeed_control", groupRide, 0x82, 39, "overspeed_control", "osc", true)
        choice("prompt_tone", groupLights, 0x6c, [0, 1, 2, 3, 4], ["Sound 1", "Sound 2", "Sound 3", "Sound 4", "Sound 5"], 21, "volume",
               "promptTone", false)
        lights("line", 4, 10, 16, label("line_lights"))
        lights("star", 5, 17, 18, label("star_lights"))
        add("proximity_key", label("proximity_key"), groupSecurity, .none, .toggle, "", 0x61, 0, 1, 1, ["Off", "On"], [0, 1], [],
            "proximity_key", 13, 1, 0, "proximityKey", false, true)
        // PIN bytes never enter diagnostics or exports. Listed for the catalogue's order and gating only: no PIN builder.
        add("pin", label("pin"), groupSecurity, .none, .pin, "", 0x63, 0, 0, 1, [], [], [], "", 0, 255, 0, "password", true, true)
        return out
    }()

    /// Controls with no UT5 MAX counterpart: never in catalog(), offered only where ModelRegistry maps them.
    static let oemOnlyCatalogue: [Feature] = {
        func light(_ key: String, _ type: Int, _ offset: Int) -> Feature {
            Feature(key, label(key), groupLights, .none, .choice, "", 0x6d, 0, 2, 1, ["Off", "On", "Follow headlight"], [0, 1, 2], [type], "",
                    offset, 255, 0, "lights", false, false)
        }
        let out = [light("ambient_light_mode", 1, 10), light("logo_light", 2, 23), light("daytime_light", 3, 24)]
        for f in out { precondition(!catalogue.contains { $0.key == f.key }, "OEM-only key collides with the catalogue") }
        return out
    }()

    private static let byKey: [String: Feature] = {
        var map: [String: Feature] = [:]
        for f in catalogue + oemOnlyCatalogue { map[f.key] = f }
        return map
    }()

    /// Words removed from captions that people still search for. Never shown.
    static func keywords(_ key: String) -> String {
        switch key {
        case "lock": return "immobilize"
        case "energy_recovery": return "regen regeneration coasting"
        case "display_units": return "miles kilometers dashboard"
        case "start_speed": return "kickstart standing start"
        case "charge_limit": return "ceiling"
        case "timed_charging", "charge_start": return "schedule"
        case "hill_start_assist": return "walk push"
        case "parking_assist": return "boost uphill"
        case "hill_descent_control": return "hdc downhill"
        case "line_boost_color", "star_boost_color": return "boost"
        default: return ""
        }
    }

    public static func catalog() -> [Feature] { catalogue }
    /// Controls other models may have and the UT5 MAX does not.
    public static func oemOnly() -> [Feature] { oemOnlyCatalogue }
    public static func oemOnly(_ key: String) -> Bool { oemOnlyCatalogue.contains { $0.key == key } }
    /// Whether find knows this key (the catalogue or another model's control).
    public static func known(_ key: String?) -> Bool { key.map { byKey[$0] != nil } ?? false }
    public static func feature(_ key: String) -> Feature? { byKey[key] }
    /// A key outside the catalogue is a programming error, as in Java.
    static func find(_ key: String) -> Feature {
        guard let f = byKey[key] else { preconditionFailure("Unknown scooter feature") }
        return f
    }

    /// The plain value builder: never the PIN, time or a multi-field write.
    static func set(_ key: String, _ value: Int) throws -> [UInt8] {
        guard let feature = byKey[key] else { throw ControlRefusal("Unknown scooter feature") }
        try refuse(!feature.sensitive && feature.type != .time, "Feature needs its dedicated builder")
        try refuse(feature.allows(value), ControlsText.refusalOutsideDomain)
        if key == "speed_limit" {
            try refuse(value == 0 || value >= 8, ControlsText.refusalSpeedLimitRange)
            return try WireCommands.enabledCap(feature.cmd, -1, value, value != 0)
        }
        if key == "drive_speed_limit" {
            try refuse(value == 0 || value >= 5, ControlsText.refusalDriveSpeedLimitRange)
            return try WireCommands.enabledCap(feature.cmd, 3, value, value != 0)
        }
        let selector = feature.prefix
        if selector.isEmpty { return try WireCommands.scalar(feature.cmd, value) }
        if selector.count == 1 { return try WireCommands.selector(feature.cmd, selector[0], value) }
        try refuse(selector.count == 2 && feature.cmd == 0x6d, "Feature has no wire encoder")
        return try WireCommands.light(selector[0], selector[1], value)
    }

    /// The runtime-gated builder: a field the firmware doesn't report can't be treated as a supported control.
    static func set(_ key: String, _ value: Int, vehicleStatus: Frame?) throws -> [UInt8] {
        let feature = find(key)
        try refuse(feature.readback(vehicleStatus) != nil, ControlsText.refusalNotAvailable)
        if key == "range_algorithm" {
            try refuse(choiceValues(key, vehicleStatus).contains(value), ControlsText.refusalNotAvailable)
        }
        return try set(key, value)
    }

    /// The UT5 MAX's range estimate choices follow the scooter's reported set.
    public static func choiceValues(_ key: String, _ vehicleStatus: Frame?) -> [Int] {
        let feature = find(key)
        if key != "range_algorithm" { return feature.optionValues }
        guard let s = vehicleStatus, s.cmd == 0x70, !s.data.isEmpty, s.data[0] == 0, s.data.count > 16 else { return [] }
        switch s.data[16] {
        case 0: return [0]
        case 1: return [0, 2, 3]
        case 2: return [4, 2, 3]
        default: return []
        }
    }

    public static func timeReadback(_ vehicleStatus: Frame?) -> Int64? { find("charge_start").timeReadback(vehicleStatus) }

    static func setChargeStart(_ unixSeconds: Int64, _ tzOffsetSeconds: Int) throws -> [UInt8] {
        try WireCommands.localTime(3, unixSeconds, tzOffsetSeconds)
    }

    /// The official app sets this clock after the owner check; Volt only from the manual button.
    static func setClock(_ unixSeconds: Int64, _ tzOffsetSeconds: Int) throws -> [UInt8] {
        try WireCommands.localTime(6, unixSeconds, tzOffsetSeconds)
    }

    public static func diagnosticReads() -> [Int] { reads }

    /// The reads that confirm a change. The PIN is never polled here.
    public static func followUpReads(_ key: String) -> [Int] {
        let feature = find(key)
        if feature.sensitive { return [0x7a, 0x70] }
        if feature.group == groupBattery { return [0x70, 0x72] }
        return [0x70]
    }

    /// Owner traffic kept out of the event log and raw-frame views: the owner check, the PIN and releasing the scooter.
    public static func sensitiveCommand(_ cmd: Int) -> Bool { [0x30, 0x31, 0x63, 0x7a, 0x50].contains(cmd) }

    /// Java's defensive write allow-list, exactly (Protocol.frame applies it to every write). Swift adds WriteOpcode on
    /// top, which refuses 0x61 and 0x63 even where this predicate would accept them.
    public static func validPayload(cmd: Int, _ d: [UInt8]?) -> Bool {
        guard let d else { return false }
        let a = d.count > 0 ? Int(d[0]) : -1, b = d.count > 1 ? Int(d[1]) : -1
        func binary(_ v: Int) -> Bool { v == 0 || v == 1 }
        func between(_ v: Int, _ lo: Int, _ hi: Int) -> Bool { v >= lo && v <= hi }
        switch cmd {
        case 0x51, 0x52, 0x54, 0x55, 0x57, 0x5f, 0x60, 0x61, 0x82:
            return d.count == 1 && binary(a)
        // 1 is group M's on/off energy recovery; the UT5 MAX catalogue still offers only 0/30/60/90.
        case 0x53: return d.count == 1 && (a == 0 || a == 1 || a == 30 || a == 60 || a == 90)
        case 0x56: return d.count == 1 && between(a, 0, 4)
        case 0x58: return d.count == 1 && (a == 3 || a == 5)
        case 0x63:
            if d.count != 6 || !binary(a) || !binary(b) { return false }
            if b == 1 && a != 1 { return false }
            for i in 2..<6 where Int(d[i]) > 9 || (b == 0 && d[i] != 0) { return false }
            return true
        case 0x6a: return d.count == 1 && between(a, 0, 5)
        case 0x6b: return d.count == 1 && (a == 0 || (a >= 128 && between(a & 127, 8, 32)))
        case 0x6c:
            return (d.count == 1 && between(a, 0, 4)) || (d.count == 2 && (a == 0 || (a >= 128 && between(a & 127, 0, 100))) && binary(b))
        case 0x6d:
            if d.count == 2 { return between(a, 1, 3) && between(b, 0, 2) }
            if d.count != 3 || (a != 4 && a != 5) { return false }
            let c = Int(d[2])
            // Colours 0-5: the union of the official two-colour and six-colour tables (each model offers its own).
            return (b == 0 && binary(c)) || (b == 1 && between(c, 0, 2)) || ((b == 2 || b == 3) && between(c, 0, 5))
        case 0x6e:
            // Selector 1: the union of the official per-model maximum-speed tables; each model offers only its own.
            return d.count == 2 && ((a == 1 && [25, 30, 32, 35, 40, 45, 50, 55, 60, 65, 70].contains(b))
                || (a == 2 && binary(b)) || (a == 3 && (b == 0 || (b >= 128 && between(b & 127, 5, 20)))))
        case 0x6f:
            if d.count == 5 { return (a == 3 || a == 6) && (d[1] != 0 || d[2] != 0 || d[3] != 0 || d[4] != 0) }
            return d.count == 2 && (((a == 1 || a == 5 || a == 7) && binary(b)) || (a == 2 && between(b, 1, 3))
                || (a == 4 && between(b, 80, 100) && b % 5 == 0))
        case 0x81: return d.count == 2 && between(a, 1, 3) && binary(b)
        default: return false
        }
    }

    /// The group's name; the id as it is for a group the catalogue has no name for.
    public static func groupLabel(_ group: String) -> String { ControlsText.groups[group] ?? group }
}
