// MaintenanceDefaults.java: the maintenance intervals NAVEE's manuals state, per model, with their sources, and what a
// manual prints for each task (its number and instruction line). The same table, line for line; MaintenanceParityTests
// fails when Android's table changes. Manual titles are the manuals' own (data, not app text).
import Foundation

public enum MaintenanceDefaults {
    public static let tirePressure = "tire_pressure", brakes = "brakes", boltsFolding = "bolts_folding", lights = "lights",
                      cleanDry = "clean_dry", batteryStorage = "battery_storage", tireTread = "tire_tread", steering = "steering"
    public static let tasks = [tirePressure, tireTread, brakes, boltsFolding, steering, lights, cleanDry, batteryStorage]

    public static func task(_ id: String) -> Bool { tasks.contains(id) }

    public struct Source: Equatable, Sendable { public let title: String, edition: String, page: String }

    public struct Interval: Equatable, Sendable {
        public let model: String, task: String
        public let km: Double?
        public let days: Int, months: Int
        public let source: Source
    }

    public enum Kind: String, Sendable { case listed = "LISTED", notListed = "NOT_LISTED", unknownModel = "UNKNOWN_MODEL" }
    public struct Result: Sendable { public let kind: Kind; public let intervals: [Interval] }

    static let online = "2026-03"
    static let printed = "\u{2014}"

    public static let table: [Interval] = build()

    private static func build() -> [Interval] {
        var t: [Interval] = []
        for m in ["GT3", "GT3 Pro", "GT3 Max"] { schedule(&t, m, "NAVEE Electric Scooter " + m + " User Manual", online, "09", "10", false, true) }
        for m in ["ST3", "ST3 Pro"] { schedule(&t, m, "NAVEE Electric Scooter " + m + " User Manual", online, "09", "10", false, true) }
        for m in ["V25i Pro II", "V40i Pro II", "V50i Pro II"] {
            schedule(&t, m, "NAVEE Electric Scooter V25i Pro II/V40i Pro II/V50i Pro II User Manual", online, "09", "10", false, true)
        }
        for m in ["K100", "K100 Pro", "K100 Max"] { schedule(&t, m, "NAVEE Kids Electric Scooter K100 Series User Manual", online, "08", "09", false, true) }
        for m in ["S40", "S60"] { schedule(&t, m, "NAVEE Electric Scooter " + m + " User Manual", online, "07", "08", true, false) }
        for m in ["V40i Pro", "V50i Pro"] { schedule(&t, m, "NAVEE Electric Scooter V40i Pro/V50i Pro User Manual", online, "07", "08", true, false) }
        schedule(&t, "V40i", "NAVEE Electric Scooter V40i User Manual", online, "07", "08", true, false)
        schedule(&t, "V40 Pro", "NAVEE Electric Scooter V40 Pro User Manual", online, "05", "06", true, false)
        schedule(&t, "V25", "NAVEE Electric Scooter V25 User Manual", online, "06", "07", true, false)
        schedule(&t, "V25i Pro", "NAVEE Electric Scooter V25i Pro User Manual", online, "06", "07", true, false)
        schedule(&t, "S65C", "NAVEE Electric Scooter User Manual, SPU: S65C", online, "05", "06", true, false)
        schedule(&t, "UT5 Max", "NAVEE UT5 Max printed manual", printed, "14", "15", false, false)
        return t
    }

    private static func schedule(_ t: inout [Interval], _ model: String, _ title: String, _ edition: String, _ first: String,
                                 _ second: String, _ pressure: Bool, _ battery: Bool) {
        let tires = Source(title: title, edition: edition, page: first), rest = Source(title: title, edition: edition, page: second)
        if pressure { t.append(Interval(model: model, task: tirePressure, km: nil, days: 0, months: 1, source: tires)) }
        t.append(Interval(model: model, task: tireTread, km: 500, days: 0, months: 6, source: tires))
        t.append(Interval(model: model, task: boltsFolding, km: nil, days: 0, months: 3, source: tires))
        t.append(Interval(model: model, task: brakes, km: 500, days: 0, months: 6, source: rest))
        t.append(Interval(model: model, task: steering, km: 1000, days: 0, months: 12, source: rest))
        if battery { t.append(Interval(model: model, task: batteryStorage, km: nil, days: 60, months: 0, source: rest)) }
    }

    // MARK: What a manual prints for a task

    public enum Instruction: String, Sendable { case inflate = "INFLATE", tread = "TREAD", stemScrew = "STEM_SCREW", brakeNut = "BRAKE_NUT",
                                                 brakeDisc = "BRAKE_DISC", brakeBoth = "BRAKE_BOTH", steering = "STEERING", battery = "BATTERY" }

    /// A printed number kept exactly as printed: its unscaled digits and its decimals (4.8 is 48 with scale 1).
    public struct Printed: Equatable, Sendable {
        public let unscaled: Int64, scale: Int
        public var doubleValue: Double { Double(unscaled) / pow(10, Double(scale)) }
    }

    public enum ValueKind: String, Sendable { case psiRange = "PSI_RANGE", torqueNm = "TORQUE_NM" }
    public struct Value: Equatable, Sendable { public let kind: ValueKind; public let first: Printed, second: Printed }

    static func whole(_ v: Int64) -> Printed { Printed(unscaled: v, scale: 0) }
    static func tenths(_ v: Int64) -> Printed { Printed(unscaled: v, scale: 1) }

    /// psi × 0.0689475729, rounded half up to one decimal (BigDecimal arithmetic, in exact integers).
    public static func psiToBar(_ psi: Printed) -> Printed {
        // psi.unscaled × 689475729 at scale psi.scale + 10, set to scale 1 half up.
        let product: Int64 = psi.unscaled * 689_475_729
        let drop: Int = psi.scale + 10 - 1
        var divisor: Int64 = 1
        for _ in 0..<drop { divisor *= 10 }
        let quotient: Int64 = product / divisor
        let remainder: Int64 = product % divisor
        return Printed(unscaled: remainder * 2 >= divisor ? quotient + 1 : quotient, scale: 1)
    }

    public struct Spec: Sendable { public let value: Value?; public let instruction: Instruction; public let source: Source }

    struct Sheet { let pressure: Value?; let stemTorque: Value; let brake: Instruction }

    static let sheets: [String: Sheet] = {
        var s: [String: Sheet] = [:]
        func psi(_ a: Printed, _ b: Printed) -> Value { Value(kind: .psiRange, first: a, second: b) }
        func torque(_ a: Printed, _ b: Printed) -> Value { Value(kind: .torqueNm, first: a, second: b) }
        func sheet(_ value: Sheet, _ keys: String...) { for k in keys { s[k] = value } }
        sheet(Sheet(pressure: nil, stemTorque: torque(tenths(30), tenths(5)), brake: .brakeNut), "gt3", "gt3pro", "gt3max")
        sheet(Sheet(pressure: nil, stemTorque: torque(tenths(30), tenths(5)), brake: .brakeBoth), "st3", "st3pro")
        sheet(Sheet(pressure: nil, stemTorque: torque(tenths(30), tenths(5)), brake: .brakeNut), "v25iproii", "v40iproii", "v50iproii")
        sheet(Sheet(pressure: nil, stemTorque: torque(tenths(30), tenths(5)), brake: .brakeNut), "k100", "k100pro", "k100max")
        sheet(Sheet(pressure: psi(whole(45), whole(50)), stemTorque: torque(tenths(48), tenths(2)), brake: .brakeNut), "s40", "s60")
        sheet(Sheet(pressure: psi(whole(45), whole(50)), stemTorque: torque(tenths(48), tenths(2)), brake: .brakeDisc), "v40ipro", "v50ipro", "v40i")
        sheet(Sheet(pressure: psi(whole(45), whole(50)), stemTorque: torque(tenths(48), tenths(2)), brake: .brakeDisc), "v40pro")
        sheet(Sheet(pressure: psi(whole(45), whole(50)), stemTorque: torque(tenths(48), tenths(2)), brake: .brakeNut), "v25", "v25ipro")
        return s
    }()

    public static var sheetKeys: [String] { sheets.keys.sorted() }

    /// A model name as a sheet key: lower case, no white space.
    public static func sheetKey(_ model: String?) -> String {
        guard let model else { return "" }
        return String(model.filter { !$0.isWhitespace }).lowercased()
    }

    public static func spec(_ interval: Interval?) -> Spec? {
        guard let interval, let sheet = sheets[sheetKey(interval.model)] else { return nil }
        switch interval.task {
        case tirePressure: return sheet.pressure.map { Spec(value: $0, instruction: .inflate, source: interval.source) }
        case tireTread: return Spec(value: nil, instruction: .tread, source: interval.source)
        case boltsFolding: return Spec(value: sheet.stemTorque, instruction: .stemScrew, source: interval.source)
        case brakes: return Spec(value: nil, instruction: sheet.brake, source: interval.source)
        case steering: return Spec(value: nil, instruction: .steering, source: interval.source)
        case batteryStorage: return interval.days == 60 ? Spec(value: nil, instruction: .battery, source: interval.source) : nil
        default: return nil
        }
    }

    public static func forModel(_ model: String?) -> Result {
        let trimmed = model?.trimmingCharacters(in: MaintenancePolicy.javaTrimmed) ?? ""
        if trimmed.isEmpty { return Result(kind: .unknownModel, intervals: []) }
        let found = table.filter { $0.model.lowercased() == trimmed.lowercased() }
        return Result(kind: found.isEmpty ? .notListed : .listed, intervals: found)
    }
}
