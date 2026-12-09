// Volt's versioned, offline model rules: the rest of ModelRegistry.java (phase 0 ported resolve and the layers, in
// Models.swift). Each scooter resolves to one layer; each control then gets one rule (support, reason, evidence,
// variant, preconditions). The prefix tables record which model IDs the official app 2.1.9 treats alike; they are UI
// policy evidence, not proof of what a controller implements. Group rules test only an advertised model ID.
// Parity: ios/Parity/controls-v1.json ("models", "rules").
//
// An unknown model gets readings and lock only: every rule off the UT5 MAX and the official groups is refused
// (MODEL_NOT_IDENTIFIED, MODEL_NOT_MAPPED or IDENTITY_CONFLICT), except the shared lock.

extension ModelRegistry {
    /// Bump on ANY rule or table change (Java's ModelRegistry.VERSION).
    public static let version = 22

    public enum Tri: String, Sendable { case yes = "YES", no = "NO", unknown = "UNKNOWN" }

    /// One control's registry verdict; CapabilityResolver adds runtime state.
    public struct Rule: Sendable {
        public let support: CapabilityResolver.Support
        public let reason: CapabilityResolver.Reason
        public let evidence: CapabilityResolver.Evidence
        public let oemNote: String
        public let preconditions: Set<CapabilityResolver.Precondition>
        public let variant: FeatureVariant?

        init(_ support: CapabilityResolver.Support, _ reason: CapabilityResolver.Reason, _ evidence: CapabilityResolver.Evidence,
             _ oemNote: String?, _ preconditions: Set<CapabilityResolver.Precondition>, _ variant: FeatureVariant?) {
            self.support = support; self.reason = reason; self.evidence = evidence; self.oemNote = oemNote ?? ""
            self.preconditions = preconditions; self.variant = variant
        }
    }

    // Prefix groups as the official app tests them (startsWith on its advertised model ID).
    static let Q = ["2538", "2547", "2585"]
    static let O = ["2619", "2620", "2646"]
    static let P = ["2620"]
    static let G = ["2701", "2745"]
    static let H = ["2543", "2449", "2657", "2658", "2707", "2799", "2800"]
    static let K = ["2401", "2345", "2714"]
    static let C = ["2402", "2403", "2418", "2704"]
    static let B = ["2442", "2518", "2519"]
    static let L = ["2441", "2517"]
    static let S = ["2416", "2443", "2529"]
    static let D = ["2545", "2566", "2582", "2583", "2546", "2584"]
    static let E = ["2808", "2809", "2810", "2811"]
    static let R = ["2623", "2781", "2782"]
    static let M = ["2504", "2505", "2506"]
    static let legacyT = ["2213", "2305", "2306", "2315", "2322", "2326", "2327", "2328", "2329", "2332", "2333", "2334", "2353"]
    static let notIExtra = ["2314", "2417", "2422"]
    static let single = ["2314", "2417", "2422", "2436", "2437", "2438", "2509", "2548", "2549", "2573", "2611", "2612", "2634", "2643",
                         "2753", "2754"]

    struct Known: Sendable {
        let name, photo: String
        let features: Set<String>
        init(_ name: String, _ photo: String, _ features: String...) { self.name = name; self.photo = photo; self.features = Set(features) }
    }

    /// Models Volt names and pictures by exact advertised model ID, with any controls a Volt tester verified on them.
    static let knownTable: [(String, Known)] = [
        ("22131", Known("N65i", "n65i", "lock", "display_units", "headlight", "auto_sensor")),
        ("23452", Known("ST3 Pro", "st3pro", "display_units", "turn_sound", "range_algorithm", "traction_control")),
        ("25462", Known("GT5 Max", "gt5max", "cruise_control")),
        ("24182", Known("GT3 Max", "gt3max")),
        ("25852", Known("UT5 Ultra X", "ut5ultrax")),
        ("24162", Known("XT5 Pro", "xt5pro")),
        ("26202", Known("UT3 Max", "ut3max")), ("26192", Known("UT3 Pro", "ut3pro")), ("25472", Known("UT5 Ultra", "ut5ultra")),
        ("27452", Known("NT3 Max", "nt3max")), ("25431", Known("NT5 Max", "nt5max")), ("25432", Known("NT5 Max", "nt5max")),
        ("26572", Known("NT5 Max+", "nt5maxplus")), ("26582", Known("NT5 Ultra", "nt5ultra")), ("24492", Known("NT5 Ultra X", "nt5ultrax")),
        ("25292", Known("XT5 Max", "xt5max")), ("24432", Known("XT5 Ultra", "xt5ultra")), ("25092", Known("N65i II", "n65iii")),
        ("25093", Known("N65i II", "n65iii")), ("24012", Known("ST3", "st3")), ("24412", Known("ST5 Pro", "st5pro")),
        ("25172", Known("ST5 Max", "st5max")), ("24022", Known("GT3", "gt3")), ("24032", Known("GT3 Pro", "gt3pro")),
        ("25452", Known("GT5 Pro", "gt5pro")), ("25463", Known("GT5 Max", "gt5max")), ("24422", Known("G5", "g5")),
        ("25182", Known("G5 Pro", "g5pro")), ("25192", Known("G5 Max", "g5max")), ("25362", Known("S2", "s2")),
        ("26142", Known("S2", "s2_26142")), ("23221", Known("S40", "s40")), ("23222", Known("S40", "s40")), ("23341", Known("S60", "s60")),
        ("23342", Known("S60", "s60")), ("23263", Known("V3 Pro", "v3pro")), ("23141", Known("V25 Series", "v25series")),
        ("23142", Known("V25 Series", "v25series")), ("23271", Known("V25 Pro Series", "v25proseries")),
        ("23272", Known("V25 Pro Series", "v25proseries")), ("24362", Known("V25i Pro II", "v25iproii")),
        ("23281", Known("V40 Series", "v40series")), ("23282", Known("V40 Series", "v40series")), ("24372", Known("V40i Pro II", "v40iproii")),
        ("26232", Known("V45i", "v45i")), ("23291", Known("V50i Pro", "v50ipro")), ("23292", Known("V50i Pro", "v50ipro")),
        ("24382", Known("V50i Pro II", "v50iproii")), ("23261", Known("V60i Pro", "v60ipro")), ("23262", Known("V60i Pro", "v60ipro")),
        ("24172", Known("EasyRide 20", "easyride20")), ("24222", Known("EasyRide 25 Pro", "easyride25pro")),
        ("26342", Known("E20 Lite", "e20lite")), ("25732", Known("E25 Go", "e25go")), ("26112", Known("E45 Pro", "e45pro")),
        ("26122", Known("E60 Pro", "e60pro")), ("26432", Known("E60 Pro", "e60pro")),
        // The catalog has no picture of the P50: named only.
        ("23531", Known("P50", "")),
        ("25042", Known("K100", "k100")), ("25052", Known("K100 Pro", "k100pro")), ("25062", Known("K100 Max", "k100max")),
    ]
    static let known: [String: Known] = Dictionary(uniqueKeysWithValues: knownTable)

    /// Photos bundled before Volt knows their model's ID, by ScooterModels name; empty for now.
    static let waitingPhotos: [String: String] = [:]
    /// Listed models the catalog pictures under another name.
    static let seriesPhotos: [String: String] = [
        "V25": "v25series", "V25 Pro": "v25proseries", "V25i Pro": "v25proseries", "V40i": "v40series", "V40i Pro": "v40series",
        "E20 (EasyRide 20)": "easyride20", "E25 Pro (EasyRide 25 Pro)": "easyride25pro",
    ]

    /// The known models' names (UT5 MAX and each known line).
    static func knownNames() -> [String] { ["UT5 MAX"] + knownTable.map { $0.1.name } }
    /// Model ID → [name, photo], in table order.
    static func knownModels() -> [(pid: String, name: String, photo: String)] { knownTable.map { ($0.0, $0.1.name, $0.1.photo) } }

    /// A known model: the advertised ID must agree with the serial and resolve to a standard layer.
    static func knownModel(_ d: DeviceDescriptor?) -> Known? {
        guard let d, d.pidSource == .advertised else { return nil }
        let r = resolve(d)
        if r.conflict { return nil }
        return r.layer == .oemGroup || r.layer == .shared ? known[d.rulePid] : nil
    }

    /// Controls an owner's scooter acknowledged and then read back unchanged, by exact model. Empty for now.
    static let notKept: [String: Set<String>] = [:]
    /// True when an owner saw this exact model acknowledge a change to this control and keep its old value.
    public static func unconfirmed(_ d: DeviceDescriptor?, _ feature: String?) -> Bool {
        guard knownModel(d) != nil, let d, let feature else { return false }
        return notKept[d.rulePid]?.contains(feature) ?? false
    }

    private static func verifiedOn(_ t: Known?, _ feature: String, _ rule: Rule) -> Rule {
        guard let t, t.features.contains(feature), rule.support == .knownEncoding, rule.evidence == .oemMapped else { return rule }
        return Rule(rule.support, rule.reason, .voltVerified, rule.oemNote, rule.preconditions, rule.variant)
    }

    /// UT5 MAX fields changed, read back and restored on the owner's parked scooter (FEATURES.txt).
    static let verified: Set<String> = ["lock", "cruise_control", "energy_recovery", "traction_control", "start_speed", "maximum_speed",
        "range_algorithm", "display_units", "charge_limit", "timed_charging", "charge_start", "low_power", "lock_expiry", "hill_start_assist",
        "parking_assist", "hill_descent_control", "headlight", "auto_sensor", "turn_sound", "line_light", "line_pattern", "line_color",
        "line_boost_color", "star_light", "star_pattern", "star_color", "star_boost_color"]

    static let offOn = ["Off", "On"]

    /// 0x6f sel 6, local seconds; no readback, so "Sent, unverified".
    static let clock = FeatureVariant("clock_sync.local_time", "clock_sync", 0x6f, [6], [], [], "", 0, 0, 1, -1, 255, 0, .be32, true, false,
                                      false, false, false)
    /// The official app sends 0x51 [1|0] from the home slider for every standard scooter; readback 0x70 offset 2.
    static let sharedLock = FeatureVariant("lock.shared", "lock", 0x51, [], [0, 1], offOn, "", 0, 1, 1, 2, 255, 0, .exact, true, false,
                                           false, false, true)

    static let oemUnits = oem("display_units.oem", "display_units", 0x55, [0, 1], ["Miles / mph", "Kilometers / km/h"], 7, false)
    static let oemRange = FeatureVariant("range_algorithm.oem", "range_algorithm", 0x56, [], [0, 2, 3, 4],
        ["Theoretical", "D-mode estimate", "Sport estimate", "Eco estimate"], "", 0, 4, 1, 6, 255, 0, .exact, false, false, false, true, true)
    static let oemRangePersonal = FeatureVariant("range_algorithm.oem_personal", "range_algorithm", 0x56, [], [0, 1, 2, 3, 4],
        ["Theoretical", "Actual riding", "D-mode estimate", "Sport estimate", "Eco estimate"], "", 0, 4, 1, 6, 255, 0, .exact, false, false,
        false, true, true)
    static let oemClock = FeatureVariant("clock_sync.oem", "clock_sync", 0x6f, [6], [], [], "", 0, 0, 1, -1, 255, 0, .be32, false, false,
                                         false, false, false)
    static let oemTail = oem("headlight.oem", "headlight", 0x54, [0, 1], offOn, 4, false)
    static let oemAuto = oem("auto_sensor.oem", "auto_sensor", 0x57, [0, 1], offOn, 8, false)
    static let oemTurn = oem("turn_sound.oem", "turn_sound", 0x60, [0, 1], offOn, 12, false)
    static let oemCruise = oem("cruise_control.oem", "cruise_control", 0x52, [0, 1], offOn, 3, true)
    static let oemEnergy = oem("energy_recovery.levels", "energy_recovery", 0x53, [0, 30, 60, 90], ["Off", "Low", "Medium", "High"], 5, true)
    /// Shows Off (0) without offering it (version 22): an Experimental try may leave it there, and the row still reads it.
    static let oemEnergyNoOff = oemEnergy.narrowed("energy_recovery.levels_no_off", [30, 60, 90], ["Low", "Medium", "High"])
        .withShown([0], [offOn[0]])
    static let energyOff = ["2538", "2585", "2611", "2753", "2417", "2634", "2573", "2612", "2643", "2754", "2509", "2545", "2623", "2782",
                            "2438"]
    static let energyNoHighNL = ["2714", "2704", "2345", "2403"]
    static let rangePersonal = ["2213", "2332"]
    static let noAutoLight = ["2332", "2417", "2422"]
    static let noCruise = ["2573", "2634"]
    static let noTurnSound = ["2573", "2634"]

    /// Guided tests: reversible, observable, non-riding settings with one byte of exact readback.
    static let testable = ["display_units", "headlight", "turn_sound", "auto_sensor", "range_algorithm"]
    static let sharedUnits = oem("display_units.shared", "display_units", 0x55, [0, 1], ["Miles / mph", "Kilometers / km/h"], 7, false)

    static let oemTcs = oem("traction_control.oem", "traction_control", 0x5f, [0, 1], offOn, 11, true)
    static let oemLowPower = oemAt("low_power.oem", "low_power", 0x6f, [5], [0, 1], offOn, 32, 255, 0, true)
    static let oemLongRange = oemAt("long_range_mode.oem", "long_range_mode", 0x6f, [7], [0, 1], offOn, 38, 255, 0, true)
    /// Raw 0 is the OEM's "not set" value (it shows 80%): shown but treated as unknown. A narrow tile shortens it to "80%".
    static let oemChargeLimit = oemAt("charge_limit.oem", "charge_limit", 0x6f, [4], [80, 85, 90, 95, 100],
                                      ["80%", "85%", "90%", "95%", "100%"], 31, 255, 0, true).withSentinel(0, "Default (80%)", "80%")
    static let oemTimedCharging = oemAt("timed_charging.oem", "timed_charging", 0x6f, [1], [0, 1], offOn, 33, 255, 0, true)
    static let oemChargeStart = FeatureVariant("charge_start.oem_hours", "charge_start", 0x6f, [3], [], [], "", 0, Int(Int32.max), 1, 27, 255,
                                               0, .be32, true, false, false, false, false)
    static let oemLockTime = oemAt("lock_expiry.oem", "lock_expiry", 0x6f, [2], [1, 2, 3], ["6 hours", "12 hours", "24 hours"], 34, 255, 0, true)
    static let oemWalkAssist = oemAt("hill_start_assist.oem", "hill_start_assist", 0x81, [1], [0, 1], offOn, 37, 1, 0, true)
    static let oemPowerAssist = oemAt("parking_assist.oem", "parking_assist", 0x81, [2], [0, 1], offOn, 37, 2, 1, true)
    static let oemDescent = oemAt("hill_descent_control.oem", "hill_descent_control", 0x81, [3], [0, 1], offOn, 37, 4, 2, true)
    static let oemOverspeed = oem("overspeed_control.oem", "overspeed_control", 0x82, [0, 1], offOn, 39, true)
    static let oemPromptTone = oem("prompt_tone.oem", "prompt_tone", 0x6c, [0, 1, 2, 3, 4], ["Sound 1", "Sound 2", "Sound 3", "Sound 4", "Sound 5"],
                                   21, true)
    static let oemDualDrive = oemAt("dual_drive.oem", "dual_drive", 0x6e, [2], [0, 1], ["Single motor", "Dual motor"], 26, 255, 0, true)
    static let oemAcceleration = oem("acceleration.oem", "acceleration", 0x58, [3, 5], ["Eco", "Turbo"], 1, true)
    static let oemPin = FeatureVariant("pin.oem", "pin", 0x63, [], [], [], "", 0, 0, 1, 0, 255, 0, .exact, true, true, false, false, false)
    static let oemProximity = FeatureVariant("proximity_key.oem", "proximity_key", 0x61, [], [0, 1], offOn, "", 0, 1, 1, 13, 1, 0, .masked,
                                             true, true, false, false, true)

    static let speed25_32 = maxSpeed("25_32", [25, 32])
    static let speed25_50 = maxSpeed("25_50", [25, 32, 40, 50])
    static let speed25_50_45 = maxSpeed("25_50_45", [25, 32, 45, 50])
    static let speed25_60 = maxSpeed("25_60", [25, 32, 40, 50, 60])
    static let speed25_70 = maxSpeed("25_70", [25, 32, 40, 50, 70])
    static let speed25_40Step5 = maxSpeed("25_40_step5", [25, 30, 35, 40])
    static let speed25_50Step5 = maxSpeed("25_50_step5", [25, 30, 35, 40, 45, 50])
    static let speed25_65Step5 = maxSpeed("25_65_step5", [25, 30, 35, 40, 45, 50, 55, 60, 65])
    static let speed25_45 = maxSpeed("25_45", [25, 32, 40, 45])
    static let limit2782 = speedLimit("radio", [8, 15, 25, 32])
    static let limit8_16 = speedLimit("8_16", range(8, 16))
    static let limit8_20 = speedLimit("8_20", range(8, 20))
    static let limit8_32 = speedLimit("8_32", range(8, 32))
    static let start0_5 = startSpeed("0_5", range(0, 5))
    static let start3_5 = startSpeed("3_5", range(3, 5)).withShown(range(0, 2), kmhLabels(range(0, 2), false))
    static let oemEnergyBinary = oem("energy_recovery.binary", "energy_recovery", 0x53, [0, 1], offOn, 5, true)

    static let zonePatterns = ["Always on", "Follow headlights", "Breathing"]
    static let twoColours = ["Ice blue", "Red"]
    static let sixColours = ["Ice blue", "Red", "Blue", "Green", "Purple", "Rainbow"]
    static let lineLight = zone("line_light", 4, 0, [0, 1], offOn, 10, 128, 7)
    static let linePattern = zone("line_pattern", 4, 1, [0, 1, 2], zonePatterns, 10, 127, 0)
    static let lineColorTwo = zone("line_color", 4, 2, [0, 1], twoColours, 16, 15, 0)
    static let lineColorSix = zone("line_color", 4, 2, [0, 1, 2, 3, 4, 5], sixColours, 16, 15, 0)
    static let lineBoostTwo = zone("line_boost_color", 4, 3, [0, 1], twoColours, 16, 240, 4)
    static let lineBoostSix = zone("line_boost_color", 4, 3, [0, 1, 2, 3, 4, 5], sixColours, 16, 240, 4)
    static let starLight = zone("star_light", 5, 0, [0, 1], offOn, 17, 128, 7)
    static let starPattern = zone("star_pattern", 5, 1, [0, 1, 2], zonePatterns, 17, 127, 0)
    static let starColorTwo = zone("star_color", 5, 2, [0, 1], twoColours, 18, 15, 0)
    static let starColorSix = zone("star_color", 5, 2, [0, 1, 2, 3, 4, 5], sixColours, 18, 15, 0)
    static let starBoostTwo = zone("star_boost_color", 5, 3, [0, 1], twoColours, 18, 240, 4)
    static let starBoostSix = zone("star_boost_color", 5, 3, [0, 1, 2, 3, 4, 5], sixColours, 18, 240, 4)
    static let lightModes = ["Off", "On", "Follow headlight"]
    static let sAmbient = oemAt("ambient_light_mode.oem", "ambient_light_mode", 0x6d, [1], [0, 1, 2], lightModes, 10, 255, 0, false)
    static let sLogo = oemAt("logo_light.oem", "logo_light", 0x6d, [2], [0, 1, 2], lightModes, 23, 255, 0, false)
    static let sDaytime = oemAt("daytime_light.oem", "daytime_light", 0x6d, [3], [0, 1, 2], lightModes, 24, 255, 0, false)
    static let zoneLights = ["2547", "2585"]

    static let maxSpeedRowPrefixes = ["2509"]
    static let max25_32 = ["2611", "2753", "2612", "2643", "2754", "2701"]
    static let max25_40Step5 = ["2509", "2657", "2707", "2745"]
    static let maxFifthDigit = ["2543", "2799"]
    static let max25_65Step5 = ["2449", "2800"]
    static let speedLimitSeven = ["2573", "2634", "2611", "2753", "2612", "2643", "2754"]
    static let startSpeedPrefixes = ["2611", "2753", "2612", "2643", "2754", "2573", "2634", "2314", "2509", "2543", "2449", "2623", "2782"]
    static let startSpeedRegional = ["2657", "2658", "2707", "2799", "2800", "2781"]
    static let noTcs = ["2573", "2634", "2314", "2417", "2422"]
    static let longRangeFlaggedAreas = ["EU", "AT", "IT", "SE", "ME"]
    static let chargeFifthDigit = ["2543", "2799", "2657", "2707"]
    static let lockTimeDirect = ["2573", "2634", "2623"]
    static let noLockTime = ["2436", "2437", "2438", "2509"]
    static let overspeed = ["2611", "2753", "2417", "2634", "2573", "2612", "2643", "2754", "2509", "2545", "2438"]
    static let promptTone = ["2547", "2585"]
    static let dualDrive = ["2443", "2585"]
    static let acceleration = ["2345", "2714", "2509"]

    private static func zone(_ key: String, _ target: Int, _ sub: Int, _ values: [Int], _ labels: [String], _ offset: Int, _ mask: Int,
                             _ shift: Int) -> FeatureVariant {
        oemAt(key + (values.count == 6 ? ".oem_six" : ".oem"), key, 0x6d, [target, sub], values, labels, offset, mask, shift, false)
    }
    private static func maxSpeed(_ id: String, _ kmh: [Int]) -> FeatureVariant {
        oemAt("maximum_speed." + id, "maximum_speed", 0x6e, [1], kmh, kmhLabels(kmh, false), 25, 255, 0, true)
    }
    private static func speedLimit(_ id: String, _ kmh: [Int]) -> FeatureVariant {
        let values = [0] + kmh
        return FeatureVariant("speed_limit." + id, "speed_limit", 0x6b, [], values, kmhLabels(values, true), "km/h", 0, kmh.last!, 1, 20, 127,
                              0, .cap7, true, false, false, false, true)
    }
    static func startSpeed(_ id: String, _ kmh: [Int]) -> FeatureVariant {
        oemAt("start_speed." + id, "start_speed", 0x6a, [], kmh, kmhLabels(kmh, false), 19, 255, 0, true)
    }
    static func range(_ from: Int, _ to: Int) -> [Int] { Array(from...to) }
    static func kmhLabels(_ kmh: [Int], _ zeroOff: Bool) -> [String] { kmh.map { zeroOff && $0 == 0 ? "Off" : "\($0) km/h" } }
    private static func oem(_ id: String, _ feature: String, _ cmd: Int, _ values: [Int], _ labels: [String], _ offset: Int,
                            _ parked: Bool) -> FeatureVariant {
        oemAt(id, feature, cmd, [], values, labels, offset, 255, 0, parked)
    }
    private static func oemAt(_ id: String, _ feature: String, _ cmd: Int, _ selector: [Int], _ values: [Int], _ labels: [String],
                              _ offset: Int, _ mask: Int, _ shift: Int, _ parked: Bool) -> FeatureVariant {
        let decode: FeatureVariant.Decode = mask == 255 && shift == 0 ? .exact : .masked
        return FeatureVariant(id, feature, cmd, selector, values, labels, "", values.min()!, values.max()!, 1, offset, mask, shift, decode,
                              parked, false, false, false, true)
    }

    /// The UT5 MAX layer's variants: exactly the catalogue, plus the clock.
    enum Ut5 {
        static let variants: [String: FeatureVariant] = {
            var map: [String: FeatureVariant] = [:]
            for f in ScooterCommands.catalog() { map[f.key] = FeatureVariant.ut5(f) }
            map[clock.feature] = clock
            return map
        }()
        /// Kick-start on a UT5 MAX whose serial region is outside the official app's USA bucket (version 17).
        static let start3_5 = variants["start_speed"]!.narrowed("start_speed.ut5_3_5", range(3, 5), kmhLabels(range(3, 5), false))
            .withShown(range(0, 2), kmhLabels(range(0, 2), false))
    }

    /// Version 19's kick-start tries outside the official low-start region (KickStartTry.java).
    enum KickStartTry {
        /// An OEM-group model outside the low-start region (group M included).
        static let oem = startSpeed("0_3", range(0, 3)).withShown(range(4, 5), kmhLabels(range(4, 5), false)).labVariant()
        /// A UT5 MAX held to 3-5 km/h by its serial region.
        static let ut5 = Ut5.variants["start_speed"]!.narrowed("start_speed.ut5_0_3", range(0, 3), kmhLabels(range(0, 3), false))
            .withShown(range(4, 5), kmhLabels(range(4, 5), false)).labVariant()
    }

    // MARK: helpers the rules read

    /// Matches one of the 87 model-ID literals in the official app's code.
    public static func oemListed(_ pid: String) -> Bool { !longestPrefix(pid, listed).isEmpty }
    /// startsWith on rulePid only; false when there is no advertised model ID.
    static func any(_ d: DeviceDescriptor?, _ prefixes: [String]) -> Bool { d != nil && !longestPrefix(d!.rulePid, prefixes).isEmpty }
    static func any(_ d: DeviceDescriptor?, _ prefixes: String...) -> Bool { any(d, prefixes) }
    /// The official fifth-digit rules; UNKNOWN unless the full advertised model ID is known.
    static func endsWith(_ d: DeviceDescriptor?, _ digit: Character) -> Tri {
        guard let d, d.fullPid else { return .unknown }
        return Array(d.rulePid)[4] == digit ? .yes : .no
    }
    /// Firmware gates fail closed: UNKNOWN unless the meter version was read in this session.
    static func meterBelow(_ d: DeviceDescriptor?, _ version: String) -> Tri {
        guard let d, d.firmwareThisSession, let meter = d.firmware.meter else { return .unknown }
        return DeviceDescriptor.compareOem(meter, version) < 0 ? .yes : .no
    }
    static func meterAtMost(_ d: DeviceDescriptor?, _ version: String) -> Tri {
        guard let d, d.firmwareThisSession, let meter = d.firmware.meter else { return .unknown }
        return DeviceDescriptor.compareOem(meter, version) <= 0 ? .yes : .no
    }

    /// The variant for this control on this device, or nil; CapabilityResolver decides whether it applies.
    static func variant(_ feature: String, _ d: DeviceDescriptor?, _ r: Resolution?, _ s: StatusFields?) -> FeatureVariant? {
        rule(feature, d, r, s).variant
    }

    /// The model has no charge limit at all (the official app hides it: MODEL_EXCLUDED), so it charges to 100%.
    public static func noChargeLimit(_ d: DeviceDescriptor?) -> Bool {
        guard let d else { return false }
        let r = rule("charge_limit", d, resolve(d), StatusFields.empty)
        return r.support == .incompatible && r.reason == .modelExcluded
    }

    // MARK: the rules

    static func rule(_ feature: String, _ d: DeviceDescriptor?, _ resolution: Resolution?, _ s: StatusFields?) -> Rule {
        // Unknown keys are a programming error (other models' keys are known).
        if feature != "clock_sync" { _ = ScooterCommands.find(feature) }
        let r = resolution ?? resolve(d)
        switch r.layer {
        case .unsupportedProduct: return refused(.incompatible, .productUnsupported)
        case .unsupportedTransport: return refused(.incompatible, .transportUnsupported)
        case .ut5Max:
            guard var v = Ut5.variants[feature] else { return excluded() } // another model's light control
            // Version 17: a serial region outside the official app's USA bucket follows its Top speed and kick-start rules.
            if ut5OutsideUsa(d) {
                if feature == "maximum_speed" { return regionHidden() }
                if feature == "start_speed" { v = Ut5.start3_5 }
            }
            let evidence: CapabilityResolver.Evidence = v.lab ? .voltLab : verified.contains(feature) ? .voltVerified : .oemMapped
            return Rule(.knownEncoding, .none, evidence, ut5Note(feature, d), preconditions(v), v)
        default:
            let t = knownModel(d)
            if feature == "lock" {
                return Rule(.knownEncoding, .none, t != nil && t!.features.contains("lock") ? .voltVerified : .sharedContract, "",
                            preconditions(sharedLock), sharedLock)
            }
            if r.layer == .oemGroup, let d, let oem = oemRule(feature, d, s) { return verifiedOn(t, feature, oem) }
            let reason: CapabilityResolver.Reason = r.conflict ? .identityConflict
                : d == nil || d!.pidSource != .advertised ? .modelNotIdentified : .modelNotMapped
            return refused(.unknownMapping, reason)
        }
    }

    /// The official home-screen family for an advertised, listed model ID, or nil when not mapped yet.
    private static func oemRule(_ feature: String, _ d: DeviceDescriptor, _ s: StatusFields?) -> Rule? {
        let m = any(d, M)
        switch feature {
        case "display_units": return oemMapped(oemUnits, "", false)
        case "range_algorithm": return oemMapped(any(d, rangePersonal) || any(d, G) ? oemRangePersonal : oemRange, "", false)
        case "clock_sync": return oemMapped(oemClock, "", false)
        case "headlight": return m ? excluded() : oemMapped(oemTail, tailNote(d), true)
        case "auto_sensor": return m || any(d, noAutoLight) ? excluded() : oemMapped(oemAuto, "", true)
        case "turn_sound":
            return !turnSoundGroup(d) || any(d, noTurnSound) || any(d, R) ? excluded()
                : oemMapped(oemTurn, d.oemArea == nil || d.oemArea == "DE" ? "OEM 2.1.9 hides this in this region" : "", true)
        case "cruise_control":
            if m || any(d, noCruise) { return excluded() }
            let flag = s?.u8(35)
            let offered = d.sku == "USA" || d.region != nil && flag == 1
            return oemMapped(oemCruise, offered ? "" : "OEM 2.1.9 limits regional visibility using the scooter flag or server location; Volt defers this policy", true)
        case "energy_recovery":
            if m { return oemMapped(oemEnergyBinary, "", true) }
            let off = any(d, energyOff) || any(d, G) || any(d, H) || any(d, C) || any(d, B) || any(d, O) || any(d, K) || any(d, L)
            let note = any(d, energyNoHighNL) && (d.region == nil || d.oemArea == "NL")
                ? "OEM 2.1.9 hides High in NL or without a serial region; Volt defers this policy" : ""
            return oemMapped(off ? oemEnergy : oemEnergyNoOff, note, true)
        case "traction_control": return m || noMoreScreen(d) || any(d, noTcs) ? excluded() : oemMapped(oemTcs, "", false)
        case "low_power": return any(d, O) || any(d, S) || any(d, Q) || any(d, H) || any(d, G) ? oemMapped(oemLowPower, "", false) : excluded()
        case "long_range_mode":
            if !any(d, "2745") && !any(d, H) { return excluded() }
            let area = d.oemArea, flag = s?.u8(35)
            let offered = area == "RU" || area == "US" || area != nil && longRangeFlaggedAreas.contains(area!) && flag == 1
            return oemMapped(oemLongRange, offered ? "" : "OEM 2.1.9 limits regional visibility, sometimes using the scooter flag; Volt defers this policy", false)
        case "charge_limit": return chargeFamily(d, oemChargeLimit)
        case "timed_charging": return chargeFamily(d, oemTimedCharging)
        case "charge_start": return chargeFamily(d, oemChargeStart)
        case "lock_expiry":
            if any(d, lockTimeDirect) { return oemMapped(oemLockTime, "", false) }
            if m { return nil } // group M reaches its lock settings another way: not mapped
            if !bluetoothLockScreen(d) || any(d, noLockTime) || any(d, L) || any(d, S) { return excluded() }
            let rule = oemMapped(oemLockTime, "", false)
            if any(d, K) || any(d, C) { return firmware(rule, meterAtMost(d, "2.0.1.1")) }
            if any(d, B) { return firmware(rule, meterAtMost(d, "2.0.5.3")) }
            return rule
        case "hill_start_assist": return assist(d, oemWalkAssist)
        case "parking_assist": return assist(d, oemPowerAssist)
        case "hill_descent_control": return assist(d, oemDescent)
        case "overspeed_control":
            return any(d, overspeed) || any(d, H) || any(d, C) || any(d, B) || any(d, K) || any(d, L) || any(d, R) || any(d, G)
                ? oemMapped(oemOverspeed, "", false) : excluded()
        case "prompt_tone": return any(d, promptTone) ? oemMapped(oemPromptTone, "", false) : excluded()
        case "dual_drive": return any(d, dualDrive) ? oemMapped(oemDualDrive, "", false) : excluded()
        case "acceleration":
            if !any(d, acceleration) && !any(d, D) && !any(d, O) { return excluded() }
            let rule = oemMapped(oemAcceleration, "", false)
            return any(d, "2509") ? firmware(rule, meterBelow(d, "2.0.3.5")) : rule
        case "pin", "proximity_key":
            if m { return nil }
            if !bluetoothLockScreen(d) { return excluded() }
            let rule = oemMapped(feature == "pin" ? oemPin : oemProximity, "", false)
            return any(d, K) || any(d, C) ? firmware(rule, meterAtMost(d, "2.0.0.4")) : rule
        case "maximum_speed":
            if !maximumSpeedRow(d) { return excluded() }
            if !officialSpeedRegion(d) { return regionHidden() }
            guard let table = maxSpeedTable(d) else {
                return gated(oemMapped(speed25_40Step5, "", false), .fullPidNeeded, .fullPid)
            }
            let note = any(d, "2585") && d.oemArea == "US" ? speedPromptNote : ""
            var rule = oemMapped(table, note, false)
            if any(d, K) || any(d, C) {
                rule = firmware(rule, meterBelow(d, "2.0.1.2"))
                if rule.reason != .none { return rule }
            }
            return rule
        case "speed_limit":
            let area = d.oemArea
            if any(d, "2782") { return oemMapped(limit2782, "", false) }
            if any(d, "2506") {
                return oemMapped(limit8_20, area == "CN" || area == "US" || area == "RU" ? ""
                                 : "OEM 2.1.9 limits this region to 16 km/h; Volt uses this model's 20 km/h regional maximum", false)
            }
            if any(d, speedLimitSeven) {
                return oemMapped(limit8_32, area == "RU" ? "" : "OEM 2.1.9 varies this range by region; Volt uses this model's 32 km/h regional maximum", false)
            }
            return m ? oemMapped(limit8_16, "", false) : excluded()
        case "start_speed":
            let always = m || any(d, startSpeedPrefixes) || any(d, S) || any(d, Q) || any(d, K) || any(d, L) || any(d, B) || any(d, C)
                || any(d, D) || any(d, O)
            let regional = any(d, G) || any(d, startSpeedRegional)
            if !always && !regional { return excluded() }
            let area = d.oemArea
            let note = !always && (area == nil || area == "DE") ? "OEM 2.1.9 hides this without a serial region or in DE; Volt defers this policy" : ""
            let rule = oemMapped(officialLowStart(d) ? start0_5 : start3_5, note, false)
            if any(d, "2314") {
                let one = endsWith(d, "1")
                if one == .unknown { return gated(rule, .fullPidNeeded, .fullPid) }
                if one == .yes { return firmware(rule, meterBelow(d, "0.0.0.8")) }
                if endsWith(d, "2") == .yes { return firmware(rule, meterBelow(d, "2.0.0.9")) }
                return rule
            }
            if any(d, K) || any(d, C) { return firmware(rule, meterBelow(d, "2.0.1.2")) }
            return rule
        case "ambient_light_mode", "logo_light", "daytime_light":
            if !any(d, S) { return nil }
            let v = feature == "logo_light" ? sLogo : feature == "daytime_light" ? sDaytime : sAmbient
            return oemMapped(v, lightNote(d), false)
        default:
            if feature.hasPrefix("line_") || feature.hasPrefix("star_") { return zoneLight(feature, d) }
            return nil
        }
    }

    /// A guided test's rule: the normal rule on the UT5 MAX and the official groups, SHARED_UNITS for an unidentified
    /// standard scooter, NOT_TESTABLE outside the test table or for a Lab row.
    static func testRule(_ feature: String, _ d: DeviceDescriptor?, _ resolution: Resolution?, _ s: StatusFields?) -> Rule {
        let r = resolution ?? resolve(d)
        if !testable.contains(feature) { return refused(.incompatible, .notTestable) }
        switch r.layer {
        case .ut5Max, .oemGroup:
            let rule = rule(feature, d, r, s)
            if let v = rule.variant, v.lab || !v.readable { return refused(.incompatible, .notTestable) }
            return rule
        case .shared:
            if r.conflict { return refused(.unknownMapping, .identityConflict) }
            if feature != "display_units" { return rule(feature, d, r, s) }
            return Rule(.knownEncoding, .none, .oemMapped, "OEM 2.1.9 sends this for every standard scooter", preconditions(sharedUnits), sharedUnits)
        default: return rule(feature, d, r, s)
        }
    }

    /// Controls the official app hides for an identified group model that Experimental controls may try.
    static let experimentalKeys = ["cruise_control", "traction_control", "start_speed", "hill_start_assist", "parking_assist",
                                   "hill_descent_control", "headlight", "auto_sensor", "turn_sound", "prompt_tone", "speed_limit",
                                   "energy_recovery"]
    /// Never tried this way on any group model.
    static let neverExperimental = ["lock", "lock_expiry", "pin", "proximity_key", "maximum_speed", "drive_speed_limit", "overspeed_control",
        "acceleration", "dual_drive", "charge_limit", "timed_charging", "charge_start", "low_power", "long_range_mode", "clock_sync",
        "display_units", "range_algorithm", "ambient_light_mode", "logo_light", "daytime_light"]
    /// Lab copies of the variants the official app uses where it offers each experimental control.
    static let tryVariants: [String: FeatureVariant] = {
        var map: [String: FeatureVariant] = [:]
        for v in [oemCruise, oemTcs, start0_5, oemWalkAssist, oemPowerAssist, oemDescent, oemTail, oemAuto, oemTurn, oemPromptTone, limit8_32, oemEnergy] {
            map[v.feature] = v.labVariant()
        }
        precondition(Set(map.keys) == Set(experimentalKeys), "Experimental table mismatch")
        for f in neverExperimental { precondition(map[f] == nil, "Never experimental: " + f) }
        return map
    }()

    /// The rule for trying a control from Experimental controls, never the ordinary one.
    static func experimentalRule(_ feature: String, _ d: DeviceDescriptor?, _ resolution: Resolution?, _ s: StatusFields?) -> Rule {
        let r = resolution ?? resolve(d)
        let rule = rule(feature, d, r, s)
        if r.layer == .ut5Max {
            if feature == "start_speed" && rule.variant === Ut5.start3_5 && offered(rule) {
                return tryable(KickStartTry.ut5, .voltLab, rule.oemNote)
            }
            if let v = rule.variant, v.lab { return tryable(v, rule.evidence, rule.oemNote) }
            return rule
        }
        let hidden = rule.support == .incompatible && rule.reason == .modelExcluded
        // Not mapped: Volt can't tell whether the official app offers it here, so it is tried too.
        let unmapped = rule.support == .unknownMapping && rule.reason == .modelNotMapped
        var v = r.layer == .oemGroup && !r.conflict && (hidden || unmapped) ? tryVariants[feature] : nil
        if feature == "start_speed" && r.layer == .oemGroup && !r.conflict && !officialLowStart(d) {
            if v != nil { v = KickStartTry.oem } else if rule.variant === start3_5 && offered(rule) {
                return tryable(KickStartTry.oem, .voltLab, rule.oemNote)
            }
        }
        // Version 22: where the official app offers energy recovery without Off, Off is tried beside the ordinary row.
        if v == nil && energyOffBeside(feature, r, rule) { v = tryVariants[feature] }
        guard let v else { return rule }
        // Tried on this model and ignored by its firmware (triedIgnored): not offered again; the ordinary rule stays.
        if triedIgnored(feature, d) { return Rule(rule.support, rule.reason, rule.evidence, ignoredNote, rule.preconditions, rule.variant) }
        if !hidden && !unmapped { return tryable(v, .voltLab, rule.oemNote) }
        return tryable(v, .voltLab, hidden ? "OEM 2.1.9 hides this for this model" : "Volt hasn't mapped whether the official app offers this here")
    }
    /// Java's energyOffBeside (version 22): an identified group model whose offered energy recovery has no Off.
    private static func energyOffBeside(_ feature: String, _ r: Resolution, _ rule: Rule) -> Bool {
        feature == "energy_recovery" && r.layer == .oemGroup && !r.conflict && offered(rule) && rule.variant?.id == oemEnergyNoOff.id
    }
    /// Whether this model's energy recovery try sits beside an offered settings row without Off (version 22).
    public static func energyOffBesideOrdinary(_ d: DeviceDescriptor?) -> Bool {
        let r = resolve(d), rule = rule("energy_recovery", d, r, StatusFields.empty)
        guard energyOffBeside("energy_recovery", r, rule) else { return false }
        return experimentalRule("energy_recovery", d, r, StatusFields.empty).variant?.lab ?? false
    }
    /// Java's TRIED_IGNORED (version 21): Experimental tries a model's firmware acknowledged and then read back unchanged, by
    /// Model ID prefix. The XT5 Max (2529, a tester's diagnostics, December 4 2026): the speed cap, hill descent control,
    /// hill start assist and parking assist. Group S's other prefixes (2416, 2443) haven't been tried, so they keep the tries.
    static let triedIgnoredTries: [String: Set<String>] = ["2529": ["speed_limit", "hill_descent_control", "hill_start_assist", "parking_assist"]]
    /// Java's IGNORED_NOTE: why Experimental controls doesn't offer an ignored try here. Internal, like every oemNote: only
    /// tests and the parity fingerprint read it, and no screen shows it, so it has no string key.
    static let ignoredNote = "Tried on this model: the scooter acknowledged it and kept its setting"
    /// Java's triedIgnored: whether this model's firmware is known to ignore an Experimental try of this control.
    static func triedIgnored(_ feature: String, _ d: DeviceDescriptor?) -> Bool {
        guard let d else { return false }
        let prefix = longestPrefix(d.rulePid, Array(triedIgnoredTries.keys))
        return !prefix.isEmpty && triedIgnoredTries[prefix]?.contains(feature) == true
    }
    /// Java's retiredTry: the Lab variant a try of this control ran with on this model before triedIgnoredTries retired it
    /// there, or nil. GuidedTest.review reads an interrupted try's field by it, so it resolves instead of "rules changed".
    static func retiredTry(_ feature: String, _ d: DeviceDescriptor?) -> FeatureVariant? {
        guard triedIgnored(feature, d) else { return nil }
        let r = resolve(d)
        return r.layer == .oemGroup && !r.conflict ? tryVariants[feature] : nil
    }
    /// Java's limitedBanner: the scooter pages' "Limited controls on this model" banner and its Identify pill. A model Volt
    /// can't tell yet (the shared layer, no advertised Model ID) or one whose advertised Model ID conflicts with its serial
    /// (the shared layer, its controls hidden); never an identified model, nor a UT5 MAX an advertisement disagrees with.
    public static func limitedBanner(_ d: DeviceDescriptor?) -> Bool {
        guard let d else { return false }
        let r = resolve(d)
        return r.layer == .shared && (r.conflict || d.pidSource != .advertised)
    }
    /// Java's regionLimitedBanner (#1010): the scooter pages' "Limited features on EU models" note. An identified model (never
    /// where limitedBanner applies, which wins) whose serial region is known and makes at least one control region-ruled
    /// (today Top speed outside the official app's USA bucket: US, CN, RU never see it). A serial without a region never
    /// shows it, even though sku() counts no region as EUR.
    public static func regionLimitedBanner(_ d: DeviceDescriptor?) -> Bool {
        guard let d, d.region != nil, !limitedBanner(d) else { return false }
        let r = resolve(d)
        return ScooterCommands.catalog().contains { rule($0.key, d, r, StatusFields.empty).reason == .regionRule }
    }
    private static func offered(_ rule: Rule) -> Bool { rule.support == .knownEncoding && rule.reason == .none }

    /// Whether this model's kick-start try sits beside an offered settings row held to 3-5 km/h by region (version 19).
    public static func lowStartBesideOrdinary(_ d: DeviceDescriptor?) -> Bool {
        let r = resolve(d), rule = rule("start_speed", d, r, StatusFields.empty)
        guard rule.variant === start3_5 || rule.variant === Ut5.start3_5, offered(rule) else { return false }
        return experimentalRule("start_speed", d, r, StatusFields.empty).variant?.lab ?? false
    }
    /// A key Experimental controls may try on some layer.
    static func experimentalKey(_ feature: String) -> Bool {
        if experimentalKeys.contains(feature) { return true }
        return ScooterCommands.catalog().first { $0.key == feature }?.experimental ?? false
    }

    /// Help verify: a guided-test control the official app offers for this model that Volt hasn't verified on it.
    static func verifyRule(_ feature: String, _ d: DeviceDescriptor?, _ resolution: Resolution?, _ s: StatusFields?) -> Rule {
        let r = resolution ?? resolve(d)
        if !testable.contains(feature) { return refused(.incompatible, .notTestable) }
        let rule = testRule(feature, d, r, s)
        if rule.support != .knownEncoding || rule.reason != .none { return rule }
        guard rule.evidence == .oemMapped, let v = rule.variant, !v.lab, v.readable else { return refused(.incompatible, .notTestable) }
        return tryable(v, rule.evidence, rule.oemNote)
    }
    /// The Help verify controls for this device, in the test table's order.
    public static func verifiable(_ d: DeviceDescriptor?) -> [String] {
        let r = resolve(d)
        return testable.filter { verifyRule($0, d, r, StatusFields.empty).support == .knownEncoding }
    }
    private static func tryable(_ v: FeatureVariant, _ evidence: CapabilityResolver.Evidence, _ note: String) -> Rule {
        var p = preconditions(v)
        p.formUnion([.stationary, .motionReport, .owner, .unlocked, .noWarning])
        return Rule(.knownEncoding, .none, evidence, note, p, v)
    }

    /// Owner value, most wanted first, used only after the likelihood counts.
    static let tryPriority = ["start_speed", "cruise_control", "energy_recovery", "traction_control", "acceleration", "turn_sound", "headlight",
        "auto_sensor", "display_units", "hill_start_assist", "parking_assist", "hill_descent_control", "prompt_tone", "dual_drive",
        "overspeed_control", "long_range_mode", "speed_limit", "drive_speed_limit"]
    /// The official prefix families, for "related models" (P is part of O; single literals have no family).
    static let families = [Q, O, G, H, K, C, B, L, S, D, E, R, M, legacyT]

    /// Where the official app offers this control instead: {related offering, related, others offering, others}.
    public static func offeredElsewhere(_ feature: String, _ d: DeviceDescriptor?) -> [Int] {
        let own = resolve(d).matchedPrefix
        var family: [String]?
        for f in families where f.contains(own) { family = f }
        var out = [0, 0, 0, 0]
        for pid in listed where pid != own {
            let other = DeviceDescriptor.of(serial: "", advertisedPid: pid, advertisedWallMs: 1, transport: .standard)
            let r = resolve(other)
            if r.layer != .oemGroup && r.layer != .ut5Max { continue }
            let rule = rule(feature, other, r, StatusFields.empty)
            // Version 22: energy recovery counts only where the official app offers Off, the value its try adds.
            let offered = rule.support == .knownEncoding && rule.variant != nil && !rule.variant!.lab
                && (feature != "energy_recovery" || rule.variant!.allows(0))
            if let family, family.contains(pid) { out[1] += 1; if offered { out[0] += 1 } }
            out[3] += 1; if offered { out[2] += 1 }
        }
        return out
    }

    /// The controls Experimental controls lists for this device, most likely to work first.
    public static func experimental(_ d: DeviceDescriptor?) -> [String] {
        let r = resolve(d)
        let catalogue = ScooterCommands.catalog().map { $0.key }.filter {
            experimentalRule($0, d, r, StatusFields.empty).variant?.lab ?? false
        }
        var counts: [String: [Int]] = [:]
        for key in catalogue { counts[key] = offeredElsewhere(key, d) }
        func priority(_ k: String) -> Int { tryPriority.firstIndex(of: k) ?? tryPriority.count }
        return catalogue.sorted { a, b in
            let x = counts[a]!, y = counts[b]!
            if x[0] != y[0] { return x[0] > y[0] }
            if x[2] != y[2] { return x[2] > y[2] }
            let pa = priority(a), pb = priority(b)
            return pa != pb ? pa < pb : catalogue.firstIndex(of: a)! < catalogue.firstIndex(of: b)!
        }
    }

    private static func zoneLight(_ feature: String, _ d: DeviceDescriptor) -> Rule? {
        if !any(d, zoneLights) { return nil }
        let six = any(d, "2585")
        let v: FeatureVariant
        switch feature {
        case "line_light": v = lineLight
        case "line_pattern": v = linePattern
        case "line_color": v = six ? lineColorSix : lineColorTwo
        case "line_boost_color": v = six ? lineBoostSix : lineBoostTwo
        case "star_light": v = starLight
        case "star_pattern": v = starPattern
        case "star_color": v = six ? starColorSix : starColorTwo
        case "star_boost_color": v = six ? starBoostSix : starBoostTwo
        default: return nil
        }
        return oemMapped(v, lightNote(d), false)
    }
    private static func lightNote(_ d: DeviceDescriptor) -> String {
        let a = d.oemArea
        return a == nil || a == "DE" || a == "AT" ? "OEM 2.1.9 hides this in this region" : ""
    }
    /// The official region test for Top speed and kick-start's 0-2 km/h (version 17): the USA SKU bucket only.
    static func officialSpeedRegion(_ d: DeviceDescriptor?) -> Bool { d?.sku == "USA" }
    /// The official app shows kick-start 0, 1 and 2 km/h outside group M, in officialSpeedRegion.
    static func officialLowStart(_ d: DeviceDescriptor?) -> Bool { !any(d, M) && officialSpeedRegion(d) }
    static func maximumSpeedRow(_ d: DeviceDescriptor?) -> Bool {
        any(d, maxSpeedRowPrefixes) || any(d, S) || any(d, Q) || any(d, H) || any(d, K) || any(d, L) || any(d, B) || any(d, C) || any(d, D)
            || any(d, O) || any(d, G)
    }
    private static func ut5OutsideUsa(_ d: DeviceDescriptor?) -> Bool { d != nil && d!.region != nil && !officialSpeedRegion(d) }
    /// Before version 17 every region of these models got Top speed.
    static func topSpeedBeforeRegionRule(_ d: DeviceDescriptor?) -> Bool {
        let r = resolve(d)
        return r.layer == .ut5Max || r.layer == .oemGroup && maximumSpeedRow(d)
    }
    /// The official maximum-speed choices for this model ID, or nil when the fifth digit decides and is unknown.
    static func maxSpeedTable(_ d: DeviceDescriptor?) -> FeatureVariant? {
        if any(d, C) || any(d, B) || any(d, E) || any(d, max25_32) { return speed25_32 }
        if any(d, "2416") { return speed25_50 }
        if any(d, "2443", "2529") { return speed25_50_45 }
        if any(d, "2547") { return speed25_60 }
        if any(d, "2585") { return speed25_70 }
        if any(d, max25_40Step5) { return speed25_40Step5 }
        if any(d, maxFifthDigit) {
            let one = endsWith(d, "1")
            return one == .unknown ? nil : one == .yes ? speed25_50Step5 : speed25_40Step5
        }
        if any(d, "2658") { return speed25_50Step5 }
        if any(d, max25_65Step5) { return speed25_65Step5 }
        return speed25_45
    }
    private static func noMoreScreen(_ d: DeviceDescriptor) -> Bool { d.rulePid.isEmpty || any(d, legacyT) }
    static func bluetoothLockScreen(_ d: DeviceDescriptor) -> Bool {
        !noMoreScreen(d) && !any(d, M) && !any(d, notIExtra) && !any(d, lockTimeDirect)
    }
    private static func chargeFamily(_ d: DeviceDescriptor, _ v: FeatureVariant) -> Rule {
        if !any(d, S) && !any(d, Q) && !any(d, H) { return excluded() }
        let rule = oemMapped(v, "", false)
        if any(d, chargeFifthDigit) {
            let two = endsWith(d, "2")
            if two == .unknown { return gated(rule, .fullPidNeeded, .fullPid) }
            if two == .yes { return excluded() }
        }
        return rule
    }
    private static func assist(_ d: DeviceDescriptor, _ v: FeatureVariant) -> Rule { any(d, Q) || any(d, O) ? oemMapped(v, "", false) : excluded() }
    /// A firmware gate: YES = blocked (old firmware), UNKNOWN = not read this session. Both fail closed.
    private static func firmware(_ rule: Rule, _ blocked: Tri) -> Rule {
        if blocked == .no { return gated(rule, .none, .firmwareRead) }
        return gated(rule, blocked == .yes ? .firmwareOld : .firmwareUnknown, .firmwareRead)
    }
    private static func gated(_ rule: Rule, _ reason: CapabilityResolver.Reason, _ needs: CapabilityResolver.Precondition?) -> Rule {
        var p = rule.preconditions
        if let needs { p.insert(needs) }
        return Rule(rule.support, reason, rule.evidence, rule.oemNote, p, rule.variant)
    }
    /// The official turn-signal sound group: a known model ID outside the legacy, M and extra exclusions.
    static func turnSoundGroup(_ d: DeviceDescriptor?) -> Bool {
        guard let d else { return false }
        return !d.rulePid.isEmpty && !any(d, legacyT) && !any(d, notIExtra) && !any(d, M)
    }
    private static func tailNote(_ d: DeviceDescriptor) -> String {
        let area = d.oemArea, strictDe = turnSoundGroup(d) || any(d, "2417", "2422")
        return area == nil || (strictDe ? area == "DE" : d.sku == "ITA") ? "OEM 2.1.9 hides this in this region" : ""
    }
    private static func oemMapped(_ v: FeatureVariant, _ note: String, _ unlocked: Bool) -> Rule {
        var p = preconditions(v)
        if unlocked { p.insert(.unlocked) }
        return Rule(.knownEncoding, .none, .oemMapped, note, p, v)
    }
    private static func excluded() -> Rule { Rule(.incompatible, .modelExcluded, .none, "OEM 2.1.9 hides this for this model", [], nil) }
    private static func regionHidden() -> Rule {
        Rule(.incompatible, .regionRule, .none, "OEM 2.1.9 shows this only for US, CN and RU serial regions", [], nil)
    }
    private static func refused(_ support: CapabilityResolver.Support, _ reason: CapabilityResolver.Reason) -> Rule {
        Rule(support, reason, .none, "", [], nil)
    }
    static func preconditions(_ v: FeatureVariant) -> Set<CapabilityResolver.Precondition> {
        var p: Set<CapabilityResolver.Precondition> = [.freshStatus]
        if v.parked { p.formUnion([.stationary, .motionReport]) }
        if v.feature == "lock" { p.insert(.noWarning) }
        if v.owner { p.insert(.owner) }
        if v.feature == "proximity_key" { p.formUnion([.bonded, .pinEnabled]) }
        return p
    }
    private static func ut5Note(_ feature: String, _ d: DeviceDescriptor?) -> String {
        // A serial without a valid region is the official app's strictest case; no serial notes nothing.
        guard let d, d.region != nil || !d.serialPid.isEmpty else { return "" }
        let usa = d.sku == "USA", area = d.oemArea
        switch feature {
        case "maximum_speed": return usa ? "" : "OEM 2.1.9 hides this outside US-region models"
        case "start_speed": return usa || d.region != nil ? "" : "OEM 2.1.9 offers only 3–5 km/h in this region"
        case "cruise_control":
            return usa ? "" : area == nil ? "OEM 2.1.9 hides this without a serial region" : "OEM 2.1.9 shows this here only when the scooter flags it"
        case "headlight", "turn_sound": return area == nil || area == "DE" ? "OEM 2.1.9 hides this in this region" : ""
        default:
            if (feature.hasPrefix("line_") || feature.hasPrefix("star_")) && (area == "DE" || area == "AT") { return "OEM 2.1.9 hides this in this region" }
            return ""
        }
    }

    /// The charge start time domain: the UT5 MAX keeps any minute; other layers a whole local hour, after now, within 48 h.
    public static func chargeStartAllowed(_ layer: ModelLayer, _ unixSeconds: Int64, _ tzOffsetSeconds: Int, _ nowUnixSeconds: Int64) -> Bool {
        if layer == .ut5Max { return true }
        let local = unixSeconds + Int64(tzOffsetSeconds)
        return local > 0 && local % 3600 == 0 && unixSeconds > nowUnixSeconds && unixSeconds - nowUnixSeconds <= 48 * 3600
    }

    static let speedPromptNote = "OEM 2.1.9 asks before speeds above 32 km/h"

    /// The confirmation before sending this value, or nil: only for official-mapped variants off the UT5 MAX layer.
    public static func caution(_ d: CapabilityResolver.Decision?, _ value: Int) -> String? {
        guard let d, d.layer != .ut5Max, let v = d.variant, d.evidence == .oemMapped else { return nil }
        switch d.feature {
        case "traction_control": return value == 0 ? ControlsText.cautionTractionControl(ControlsText.cautionAsks) : nil
        case "low_power": return value == 0 ? ControlsText.cautionLowPower(ControlsText.cautionAsks) : nil
        case "dual_drive": return value == 0 ? ControlsText.cautionDualDrive(ControlsText.cautionAsks) : nil
        case "energy_recovery": return v === oemEnergyBinary && value == 0 ? ControlsText.cautionEnergyRecovery(ControlsText.cautionShows) : nil
        case "start_speed": return value < 3 ? ControlsText.cautionStartSpeed(ControlsText.cautionShows) : nil
        case "maximum_speed":
            return value > 32 && v === speed25_70
                ? ControlsText.cautionMaximumSpeed(d.oemNote == speedPromptNote ? ControlsText.cautionAsks : ControlsText.cautionUntested) : nil
        default: return nil
        }
    }

    /// The same changes an Experimental controls try cautions about.
    public static func experimentalCaution(_ feature: String, _ value: Int, _ d: DeviceDescriptor?) -> String? {
        if feature == "start_speed" && value < 3 && !officialLowStart(d) { return ControlsText.experimentalStartSpeedRegion }
        return experimentalCaution(feature, value)
    }
    public static func experimentalCaution(_ feature: String, _ value: Int) -> String? {
        switch feature {
        case "traction_control": return value == 0 ? ControlsText.experimentalTractionControl : nil
        case "start_speed": return value < 3 ? ControlsText.experimentalStartSpeed : nil
        case "energy_recovery": return value == 0 ? ControlsText.experimentalEnergyRecovery : nil
        case "speed_limit": return value != 0 ? ControlsText.experimentalSpeedLimit : nil
        default: return nil
        }
    }

    // MARK: per-model facts

    /// Model assumptions kept out of readings: true only for the exact UT5 MAX layer.
    public static func ut5Max(_ d: DeviceDescriptor?) -> Bool { d != nil && resolve(d).layer == .ut5Max }

    /// Unlock without phone's handlebar drawings: one per set of manual-unlock pictures the official app shows.
    public enum Handlebar: String, Sendable { case ut5 = "UT5", st5 = "ST5", nt5ms = "NT5MS", ecross = "ECROSS", nt3 = "NT3", standard = "STANDARD" }
    static let ecrossBar = ["2416", "2443", "2529"], st5Bar = ["2441", "2517", "2619", "2620", "2646"], nt3Bar = ["2701", "2745"]
    static let st5TipOnly = ["2781", "2782"], nt5msBar = ["2799"]
    public static func twoBrakeLevers(_ h: Handlebar?) -> Bool { h == .nt3 }
    public static func unlockHandlebar(_ d: DeviceDescriptor?) -> Handlebar? {
        guard let d else { return nil }
        let r = resolve(d)
        if r.conflict || r.layer == .unsupportedProduct || r.layer == .unsupportedTransport { return nil }
        if r.layer == .ut5Max { return .ut5 }
        let pid = d.rulePid
        if pid.isEmpty { return nil }
        if !longestPrefix(pid, ecrossBar).isEmpty { return .ecross }
        if !longestPrefix(pid, st5Bar).isEmpty { return .st5 }
        if !longestPrefix(pid, Q).isEmpty { return .ut5 }
        if !longestPrefix(pid, nt3Bar).isEmpty { return .nt3 }
        if !longestPrefix(pid, st5TipOnly).isEmpty { return nil }
        if !longestPrefix(pid, nt5msBar).isEmpty { return .nt5ms }
        return .standard
    }
    public static func ratedWh(_ d: DeviceDescriptor?) -> Double? { ut5Max(d) ? 716.04 : nil }
    public static func showsPhoto(_ d: DeviceDescriptor?) -> Bool { !photo(d).isEmpty }
    /// Exact advertised model IDs Volt already has a compatibility report for.
    static let reportedIds: Set<String> = ["22131", "23452", "24162", "24182", "25292", "25462", "25852"]
    public static func reported(_ d: DeviceDescriptor?) -> Bool { ut5Max(d) || d != nil && reportedIds.contains(d!.rulePid) }
    /// The bundled photo key ("ut5max", "n65i") for this model, or "" for none.
    public static func photo(_ d: DeviceDescriptor?) -> String {
        if ut5Max(d) { return "ut5max" }
        if let t = knownModel(d) { return t.photo }
        return ownerPhoto(ownerModel(d))
    }
    public static func chargeReferenceProduct(_ d: DeviceDescriptor?) -> Int { ut5Max(d) ? 2538 : -1 }
    /// FinishAllowance.GT3_MAX.
    static let gt3MaxFinish = 24182
    public static func chargeFinishProduct(_ d: DeviceDescriptor?) -> Int {
        if ut5Max(d) { return 2538 }
        return knownModel(d) != nil && d!.rulePid == "24182" ? gt3MaxFinish : 0
    }
    /// The model whose drive-mode names Volt shows (Telemetry.drivingModeLabel), or 0 for raw codes.
    public static func driveModeLabelProduct(_ d: DeviceDescriptor?) -> Int {
        if ut5Max(d) { return 2538 }
        guard knownModel(d) != nil, let pid = d?.rulePid else { return 0 }
        if pid == "23452" { return 23452 }
        if pid == "25852" { return 2538 }
        // The XT5 Max (25292): its tester answered 11 = Walk, 2 = Drive, 3 = Sport (December 4 2026). The GT5 Max's table,
        // whose 5 also reads as Sport; the XT5 Max has no acceleration setting, so 5 can't mean anything else there.
        if pid == "25292" { return 25462 }
        return ["25462", "22131", "24162", "24182"].contains(pid) ? 25462 : 0
    }
    /// True when the settings read's byte 1 (0x70) is not this model's drive mode.
    public static func settingsByteIsAcceleration(_ d: DeviceDescriptor?) -> Bool {
        d != nil && !ut5Max(d) && (any(d, acceleration) || any(d, D) || any(d, O) || d!.rulePid == "24182")
    }
    public static func rangeFollowProduct(_ d: DeviceDescriptor?) -> Int { ut5Max(d) ? 2538 : 0 }
    public static func modelName(_ d: DeviceDescriptor?) -> String {
        if ut5Max(d) { return "UT5 MAX" }
        if let t = knownModel(d) { return t.name }
        return ownerModel(d)
    }
    /// The owner's answer, when it names a listed model and Volt can't name this scooter itself; "" otherwise.
    public static func ownerModel(_ d: DeviceDescriptor?) -> String {
        guard let d, !d.simulated, !d.ownerModel.isEmpty, !ut5Max(d), knownModel(d) == nil else { return "" }
        return d.ownerModel == ScooterModels.exact(d.ownerModel) ? d.ownerModel : ""
    }
    /// The bundled photo for a listed model's name, whether Volt knows its model ID yet or not; "" when none.
    static func ownerPhoto(_ model: String) -> String {
        if model.isEmpty { return "" }
        if model == "UT5 Max" { return "ut5max" }
        for (_, k) in knownTable where k.name == model { return k.photo }
        if let series = seriesPhotos[model] { return series }
        return waitingPhotos[model] ?? ""
    }
    /// The model line: "UT5 MAX", a known name, "Model 24431", "Model 2443 (unconfirmed)" or "". Always in English,
    /// whatever language is shown (Android's modelLine): Report an issue and the compatibility reports keep it for support.
    public static func modelLine(_ d: DeviceDescriptor?) -> String {
        guard let d else { return "" }
        if ut5Max(d) { return "UT5 MAX" }
        if let t = knownModel(d) { return t.name }
        if !d.rulePid.isEmpty { return TextCatalog.render("controls_model_line", language: "en", args: [.text(d.rulePid)]) }
        return d.serialPid.isEmpty ? "" : TextCatalog.render("controls_model_line_unconfirmed", language: "en", args: [.text(d.serialPid)])
    }
    /// modelLine in the shown language (Android's modelLineText): Edit scooter's model note.
    public static func modelLineText(_ d: DeviceDescriptor?) -> String {
        guard let d else { return "" }
        // A model's name is the same in every language.
        if ut5Max(d) || knownModel(d) != nil { return modelLine(d) }
        if !d.rulePid.isEmpty { return ControlsText.modelLine(d.rulePid) }
        return d.serialPid.isEmpty ? "" : ControlsText.modelLineUnconfirmed(d.serialPid)
    }
    /// The exact model ID Volt names this scooter by from its known table, or "".
    static func namedPid(_ d: DeviceDescriptor?) -> String { knownModel(d) != nil ? d!.rulePid : "" }
    /// modelLine with the named model ID beside the name ("NT5 Max · 25431"), for report drafts.
    public static func modelLineWithId(_ d: DeviceDescriptor?) -> String {
        let line = modelLine(d), pid = namedPid(d)
        return pid.isEmpty ? line : line + " \u{00b7} " + pid
    }
}
