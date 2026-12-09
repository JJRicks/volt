// One value domain and readback decoder for one control on one model layer. Ported from Volt's FeatureVariant.java.
// The key stays the ScooterCommands key; a different domain for the same wire field is a different variant id.
// UT5_FEATURE variants delegate to the UT5 MAX catalogue, so their choices, readback and bytes are exactly its own.

public final class FeatureVariant: Sendable, CustomStringConvertible {
    public enum Decode: String, Sendable { case ut5Feature = "UT5_FEATURE", exact = "EXACT", masked = "MASKED", cap7 = "CAP7", be32 = "BE32" }

    /// Stable, e.g. "maximum_speed.ut5", "energy_recovery.levels_no_off".
    public let id: String
    /// The ScooterCommands key, or "clock_sync".
    public let feature: String
    public let cmd: Int
    public let selector: [Int]
    public let values: [Int]
    public let labels: [String]
    public let unit: String
    /// Slider bounds; values is empty for a slider.
    public let min, max, step: Int
    public let offset, mask, shift: Int
    public let decode: Decode
    public let parked, owner, lab, dynamicChoices: Bool
    /// False when there is no 0x70 readback (PIN, clock, a time value): read() is then always nil.
    public let readable: Bool
    /// A raw readback outside the domain with a known meaning (an unset charge limit), or -1; never offered or sent.
    public let sentinel: Int
    public let sentinelLabel: String
    /// Java's sentinelShort: the sentinel's short label for a narrow Quick access tile ("80%" for "Default (80%)"), the next
    /// rung of the narrow-label ladder; "" where there is none.
    public let sentinelShort: String
    /// Settings this field can hold that this model's official app doesn't offer here, shown but never offered or sent.
    let shown: [Int]
    let shownLabels: [String]

    init(_ id: String, _ feature: String, _ cmd: Int, _ selector: [Int], _ values: [Int], _ labels: [String], _ unit: String,
         _ min: Int, _ max: Int, _ step: Int, _ offset: Int, _ mask: Int, _ shift: Int, _ decode: Decode, _ parked: Bool, _ owner: Bool,
         _ lab: Bool, _ dynamicChoices: Bool, _ readable: Bool, sentinel: Int = -1, sentinelLabel: String = "", sentinelShort: String = "",
         shown: [Int] = [], shownLabels: [String] = []) {
        precondition(values.count == labels.count, "Variant domain is malformed")
        self.id = id; self.feature = feature; self.cmd = cmd; self.selector = selector; self.values = values; self.labels = labels
        self.unit = unit; self.min = min; self.max = max; self.step = Swift.max(1, step); self.offset = offset; self.mask = mask
        self.shift = shift; self.decode = decode; self.parked = parked; self.owner = owner; self.lab = lab
        self.dynamicChoices = dynamicChoices; self.readable = readable && offset >= 0 && decode != .be32
        precondition(sentinel < 0 || values.isEmpty || !values.contains(sentinel), "A sentinel is never an offered value")
        self.sentinel = sentinel; self.sentinelLabel = sentinelLabel; self.sentinelShort = sentinelShort
        precondition(shown.count == shownLabels.count && (shown.isEmpty || !values.isEmpty), "Shown values need labels and an explicit domain")
        for v in shown { precondition(!values.contains(v) && v != sentinel, "A shown value is never an offered value or the sentinel") }
        self.shown = shown; self.shownLabels = shownLabels
    }

    /// Exactly the UT5 MAX catalogue's options, values, readback, parked rule and Lab flag.
    static func ut5(_ f: ScooterCommands.Feature) -> FeatureVariant {
        FeatureVariant(f.key + ".ut5", f.key, f.cmd, f.selector, f.optionValues, f.options, f.unit, f.min, f.max, f.step, f.payloadOffset,
                       f.readbackMask, f.readbackShift, .ut5Feature, f.requiresParked, f.sensitive || f.requiresBond, f.experimental,
                       f.key == "range_algorithm", !f.sensitive && f.type != .time)
    }

    private func copy(id: String? = nil, values: [Int]? = nil, labels: [String]? = nil, parked: Bool? = nil, owner: Bool? = nil,
                      lab: Bool? = nil, sentinel: Int? = nil, sentinelLabel: String? = nil, sentinelShort: String? = nil,
                      shown: [Int]? = nil, shownLabels: [String]? = nil) -> FeatureVariant {
        FeatureVariant(id ?? self.id, feature, cmd, selector, values ?? self.values, labels ?? self.labels, unit, min, max, step, offset, mask,
                       shift, decode, parked ?? self.parked, owner ?? self.owner, lab ?? self.lab, dynamicChoices, readable,
                       sentinel: sentinel ?? self.sentinel, sentinelLabel: sentinelLabel ?? self.sentinelLabel,
                       sentinelShort: sentinelShort ?? self.sentinelShort, shown: shown ?? self.shown, shownLabels: shownLabels ?? self.shownLabels)
    }

    /// The same wire field with fewer values (a regional ceiling). Values must already be allowed.
    func narrowed(_ id: String, _ values: [Int], _ labels: [String]) -> FeatureVariant {
        for v in values { precondition(allows(v), "Narrowed value is outside the variant domain") }
        return copy(id: id, values: values, labels: labels)
    }
    /// The same variant with a labelled out-of-domain readback; the value still reads as unknown and is never sent. The short
    /// label is the narrow tiles' rung for it ("80%" for "Default (80%)"), or "" for none.
    func withSentinel(_ raw: Int, _ label: String, _ shortLabel: String) -> FeatureVariant {
        copy(sentinel: raw, sentinelLabel: label, sentinelShort: shortLabel)
    }
    /// The same variant that also shows these settings, outside its offered values, as the current value.
    func withShown(_ raw: [Int], _ rawLabels: [String]) -> FeatureVariant { copy(shown: raw, shownLabels: rawLabels) }
    /// The same wire field and readback as an experimental (Lab) variant: parked and owner only, id + ".lab".
    func labVariant() -> FeatureVariant { copy(id: id + ".lab", parked: true, owner: true, lab: true) }

    /// A setting this field can hold that this variant shows but never offers or sends.
    public func shows(_ value: Int) -> Bool { shown.contains(value) }

    /// Current value from an accepted status, or nil when absent. Never 0-for-absent.
    public func read(_ s: StatusFields?) -> Int? {
        guard readable, let s, s.accepted else { return nil }
        if decode == .ut5Feature { return ScooterCommands.find(feature).readback(s.frame) }
        guard let raw = s.u8(offset) else { return nil }
        switch decode {
        case .masked: return (raw & mask) >> shift
        case .cap7: return raw & 128 == 0 ? 0 : raw & 127
        default: return raw
        }
    }

    /// BE32 local seconds (charging start), or nil when absent.
    public func readTime(_ s: StatusFields?) -> Int64? {
        guard let s, s.accepted, offset >= 0 else { return nil }
        if decode == .ut5Feature { return ScooterCommands.find(feature).timeReadback(s.frame) }
        return decode == .be32 ? s.be32(offset) : nil
    }

    /// The status bits this value occupies. A speed cap's bit 7 is its own enable flag, so the cap owns its byte.
    var valueMask: Int {
        let cap = decode == .cap7 || decode == .ut5Feature && ScooterCommands.find(feature).zeroIsOff
        return cap ? 255 : mask & 255
    }

    /// Values offered now: dynamic choices come from the status (range estimate sets), else the domain.
    public func choices(_ s: StatusFields?) -> [Int] {
        if !dynamicChoices { return values }
        let dynamic: [Int]
        if decode == .ut5Feature {
            dynamic = ScooterCommands.choiceValues(feature, s?.frame)
        } else {
            // The official app: offset 15 selects the range estimate set; an unknown set offers nothing.
            switch s?.u8(15) {
            case 0?: dynamic = [0, 1]
            case 1?: dynamic = [0, 2, 3]
            case 2?: dynamic = [4, 2, 3]
            default: dynamic = []
            }
        }
        if values.isEmpty { return dynamic }
        return dynamic.filter { values.contains($0) }
    }

    public func allows(_ value: Int) -> Bool {
        if !values.isEmpty && !values.contains(value) { return false }
        if decode == .ut5Feature { return ScooterCommands.find(feature).allows(value) }
        return !values.isEmpty || (value >= min && value <= max && (value - min) % step == 0)
    }

    public func label(_ value: Int) -> String {
        if decode == .ut5Feature && values.isEmpty { return ScooterCommands.find(feature).valueLabel(value) }
        for i in values.indices where values[i] == value { return labels[i] }
        for i in shown.indices where shown[i] == value { return shownLabels[i] }
        if sentinel >= 0 && value == sentinel { return sentinelLabel }
        if decode == .cap7 && value == 0 { return "Off" }
        return String(value) + (unit.isEmpty ? "" : " " + unit)
    }

    /// The frame for one allowed value. Time, clock and PIN writes keep their dedicated builders.
    func encode(_ value: Int) throws -> [UInt8] {
        try refuse(allows(value), ControlsText.refusalOutsideDomain)
        if decode == .ut5Feature { return try ScooterCommands.set(feature, value) }
        try refuse(decode != .be32, "Feature needs its dedicated builder")
        if decode == .cap7 { return try WireCommands.enabledCap(cmd, selector.isEmpty ? -1 : selector[0], value, value != 0) }
        if selector.isEmpty { return try WireCommands.scalar(cmd, value) }
        if selector.count == 1 { return try WireCommands.selector(cmd, selector[0], value) }
        try refuse(selector.count == 2 && cmd == 0x6d, "Feature has no wire encoder")
        return try WireCommands.light(selector[0], selector[1], value)
    }

    public var description: String { id }
}
