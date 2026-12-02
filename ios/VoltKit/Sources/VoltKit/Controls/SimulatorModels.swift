// Developer options › Simulated model: every model Volt knows by name, and one entry per region where the registry's
// rules for that model differ by region. Ported from Volt's SimulatorModels.java; every rule comes from the registry.
// Also the two small pure settings helpers, SettingsRows.java and SettingsChange.java.
// Parity: ios/Parity/controls-v1.json ("simulator", "simulatorFind", "settingsRows").

public enum SimulatorModels {
    public struct Entry: Equatable, Sendable, CustomStringConvertible {
        /// The advertised model ID ("" is the UT5 MAX simulator), its serial region (or nil) and its name.
        public let pid: String
        public let region: String?
        public let name: String
        /// True when another model ID has the same name: the line shows the ID.
        let shared: Bool
        public var label: String { name + (shared ? " " + pid : "") + (region.map { " (\($0))" } ?? "") }
        public var descriptor: DeviceDescriptor { DeviceDescriptor.simulated(pid, role: 0, region: region) }
        public var description: String { label }
    }

    /// The synthetic IDs kept from the first simulator: a mapped model Volt can't name, and an unknown one.
    static let mapped = "24431", unknown = "39991"
    private static let namingOrder = ["US", "EU", "UK", "DE", "FR", "IT", "ES", "NL", "CA", "AU", "JP", "CN"]

    /// UT5 MAX (one entry per region group), then the named models by name, then the mapped and unknown models.
    public static let entries: [Entry] = {
        var out: [Entry] = []
        let ut5 = regionGroups("")
        for region in ut5 { out.append(Entry(pid: "", region: ut5.count == 1 ? nil : region, name: "UT5 MAX", shared: false)) }
        let known = ModelRegistry.knownModels().sorted { a, b in
            let byName = compareIgnoringCase(a.name, b.name)
            return byName != 0 ? byName < 0 : DeviceDescriptor.compareOem(a.pid, b.pid) < 0
        }
        var named: [String: Int] = [:]
        for m in known { named[m.name, default: 0] += 1 }
        for m in known {
            let regions = regionGroups(m.pid)
            for region in regions {
                out.append(Entry(pid: m.pid, region: regions.count == 1 ? nil : region, name: m.name, shared: named[m.name]! > 1))
            }
        }
        out.append(Entry(pid: mapped, region: nil, name: "Mapped model (synthetic 24431)", shared: false))
        out.append(Entry(pid: unknown, region: nil, name: "Unknown model (synthetic 39991)", shared: false))
        return out
    }()

    /// Java's String.compareToIgnoreCase (ASCII names): per UTF-16 unit, upper- then lower-cased.
    private static func compareIgnoringCase(_ a: String, _ b: String) -> Int {
        let x = Array(a.utf16), y = Array(b.utf16)
        func fold(_ c: UInt16) -> Int { let u = c >= 97 && c <= 122 ? c - 32 : c; return Int(u >= 65 && u <= 90 ? u + 32 : u) }
        for i in 0..<min(x.count, y.count) where fold(x[i]) != fold(y[i]) { return fold(x[i]) - fold(y[i]) }
        return x.count - y.count
    }

    /// The entry for a simulated model and region: an exact match, else the entry whose rules match, else the model's first.
    public static func find(_ pid: String?, _ region: String?) -> Entry {
        let p = pid ?? ""
        var first: Entry?
        for e in entries where e.pid == p {
            if first == nil { first = e }
            if e.region == region { return e }
        }
        if let first {
            let wanted = signature(DeviceDescriptor.simulated(p, role: 0, region: region))
            for e in entries where e.pid == p && signature(e.descriptor) == wanted { return e }
            return first
        }
        return entries[0]
    }

    /// Advertised model IDs whose current is unsigned (the GT3 Max's capture).
    static let unsignedCurrent: Set<String> = ["24182"]

    /// {native charge limit, signed current, stock and high-speed chargers told apart}.
    public static func facts(_ d: DeviceDescriptor?) -> [Bool] {
        [!chargeAlertsOffered(d), d == nil || !unsignedCurrent.contains(d!.rulePid), ModelRegistry.chargeReferenceProduct(d) == 2538]
    }
    /// ChargeAlertPolicy.offered: a model Volt has evidence for whose charge limit isn't a known encoding.
    static func chargeAlertsOffered(_ d: DeviceDescriptor?) -> Bool {
        guard let d, d.simulated || d.pidSource != .none else { return false }
        return CapabilityResolver.decide("charge_limit", d, StatusFields.empty, nil).support != .knownEncoding
    }

    /// ScooterSimulation's generic Walk, low mode and Sport.
    static let walk = 11
    static let genericDriveModes = [11, 2, 3]

    /// The drive-mode codes the simulator offers for a model: exactly the codes Volt names for it, Walk first.
    public static func driveModes(_ d: DeviceDescriptor?) -> [Int] {
        let product = ModelRegistry.driveModeLabelProduct(d)
        if product == 0 { return genericDriveModes }
        var codes: [Int] = []
        if named(product, walk) { codes.append(walk) }
        for code in 0...255 where code != walk && named(product, code) { codes.append(code) }
        return codes.isEmpty ? genericDriveModes : codes
    }
    private static func named(_ product: Int, _ code: Int) -> Bool {
        let label = Telemetry.drivingModeLabel(productId: product, code: Double(code))
        return !label.hasSuffix(Telemetry.rawSuffix) && label != "—"
    }

    public static func shortLabel(_ e: Entry) -> String { e.pid == mapped ? "Mapped" : e.pid == unknown ? "Unknown" : e.label }

    /// One region per group of serial regions whose rules agree on every control.
    static func regionGroups(_ pid: String) -> [String] {
        var groups: [String] = [], seen = Set<String>()
        for area in namingOrder + DeviceDescriptor.oemAreas.filter({ !namingOrder.contains($0) }) {
            if seen.insert(signature(DeviceDescriptor.simulated(pid, role: 0, region: area))).inserted { groups.append(area) }
        }
        return groups
    }

    /// Everything a region can change for a model: each control's offered and Experimental verdicts.
    static func signature(_ d: DeviceDescriptor) -> String {
        var out = ""
        for f in ScooterCommands.catalog() + ScooterCommands.oemOnly() {
            out += f.key + "="
            verdict(&out, CapabilityResolver.decide(f.key, d, StatusFields.empty, nil))
            out += "/"
            verdict(&out, CapabilityResolver.decideExperimental(f.key, d, StatusFields.empty, nil))
            out += ";"
        }
        return out
    }
    private static func verdict(_ out: inout String, _ d: CapabilityResolver.Decision) {
        out += d.support.rawValue + "," + d.reason.rawValue
        if let v = d.variant { out += ",\(v.id)\(v.values)\(v.min)-\(v.max):\(v.step)" }
    }
}

/// Settings' index rows as the Layout Plan draws them (SettingsRows.java).
public enum SettingsRows {
    public static let minHeightDp = 48, padDp = 8, valueMaxDp = 140, valueGapDp = 10, chevronDp = 23

    /// Where the Language row goes in the first card: right above Haptic feedback (index before), else at the end.
    public static func languageIndex(_ before: Int, _ childCount: Int) -> Int {
        let count = max(0, childCount)
        return before < 0 || before > count ? count : before
    }
    /// The room a row has for its value beside its title. Never negative.
    public static func valueRoom(_ rowInner: Float, _ title: Float, _ gap: Float, _ chevron: Float) -> Float {
        max(0, rowInner - max(0, title) - max(0, gap) - max(0, chevron))
    }
    /// Whether a value this wide fits in the value column; otherwise it goes under the row's title.
    public static func valueBeside(_ width: Float, _ column: Float) -> Bool { width >= 0 && column > 0 && width <= column }
}

/// What the app does when an app setting changes (SettingsChange.java).
public enum SettingsChange {
    public static let redraw = 0, rebuild = 1, rebuildNow = 2
    /// nil is a cleared store (a restore): everything may have changed, so the page rebuilds.
    public static func of(_ key: String?) -> Int {
        guard let key else { return rebuild }
        if ["theme", "units", "temperature_unit", "stats_density", "home_style"].contains(key) { return rebuild }
        return key == "text_scale" ? rebuildNow : redraw
    }
}
