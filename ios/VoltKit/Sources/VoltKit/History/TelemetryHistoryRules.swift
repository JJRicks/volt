// TelemetryHistory's pure rules (src/com/jjricks/volt/TelemetryHistory.java): its value types, the catalog of keys it
// keeps (every Telemetry reading whose key names no credential), units by key suffix, which readings a chart averages
// and which it shows by their last value, and the "latest" snapshot's JSON as Android's org.json writes it. These run
// on Linux too; the database itself is TelemetryHistory.swift (Apple platforms).
import Foundation

/// TelemetryHistory.Reading: one reading as the history and Home's last-known cache hold it.
public struct HistoryReading: Equatable, Sendable {
    public let key: String, label: String, group: String
    public let value: String?
    public let unit: String
    /// nil unless finite.
    public let number: Double?
    public let capturedWallMs: Int64
    public let live: Bool

    public init(key: String, label: String, group: String, value: String?, unit: String, number: Double?, capturedWallMs: Int64, live: Bool) {
        self.key = key; self.label = label; self.group = group; self.value = value; self.unit = unit
        self.number = number.flatMap { $0.isFinite ? $0 : nil }
        self.capturedWallMs = capturedWallMs
        self.live = live
    }

    public func stale() -> HistoryReading {
        HistoryReading(key: key, label: label, group: group, value: value, unit: unit, number: number, capturedWallMs: capturedWallMs, live: false)
    }
}

/// A Java LinkedHashMap's behaviour: insertion order kept, and a key put again keeps its place with the new value.
public struct OrderedMap<Value: Equatable & Sendable>: Equatable, Sendable {
    public private(set) var keys: [String] = []
    private var storage: [String: Value] = [:]
    public init() {}
    public subscript(key: String) -> Value? {
        get { storage[key] }
        set {
            if let newValue {
                if storage[key] == nil { keys.append(key) }
                storage[key] = newValue
            } else if storage.removeValue(forKey: key) != nil {
                keys.removeAll { $0 == key }
            }
        }
    }
    public mutating func putAll(_ other: OrderedMap<Value>) { for k in other.keys { self[k] = other[k] } }
    public var values: [Value] { keys.map { storage[$0]! } }
    public var count: Int { keys.count }
    public var isEmpty: Bool { keys.isEmpty }
}

/// TelemetryHistory.Snapshot.
public struct HistorySnapshot: Equatable, Sendable {
    public var readings: OrderedMap<HistoryReading>
    public var features: OrderedMap<Int>
    public var capturedWallMs: Int64
    public init(readings: OrderedMap<HistoryReading>, features: OrderedMap<Int>, capturedWallMs: Int64) {
        self.readings = readings; self.features = features; self.capturedWallMs = capturedWallMs
    }
    public static let empty = HistorySnapshot(readings: OrderedMap(), features: OrderedMap(), capturedWallMs: 0)
}

/// TelemetryHistory.Point.
public struct HistoryPoint: Equatable, Sendable {
    public let wallMs: Int64
    public let value: Double
    public let gapBefore: Bool
    public init(wallMs: Int64, value: Double, gapBefore: Bool) { self.wallMs = wallMs; self.value = value; self.gapBefore = gapBefore }
}

public enum HistoryCatalog {
    /// CATALOG: every Telemetry metric whose key is safe, in Telemetry's order, with its label and group.
    public static let metrics: [Metric] = Telemetry().metrics.filter { safe($0.key) }
    static let byKey: [String: Metric] = Dictionary(uniqueKeysWithValues: metrics.map { ($0.key, $0) })

    /// No credential, identity or PIN key is ever kept.
    public static func safe(_ key: String?) -> Bool {
        guard let key else { return false }
        let k = key.lowercased()
        return !k.contains("identity") && !k.contains("password") && !k.contains("token") && !k.contains("secret")
            && !k.contains("pin") && !k.contains("auth")
    }
    public static func known(_ key: String) -> Bool { byKey[key] != nil }
    public static func metric(_ key: String) -> Metric? { byKey[key] }
    /// safeFeature: a safe key ScooterCommands knows.
    public static func safeFeature(_ key: String) -> Bool { safe(key) && ScooterCommands.known(key) }

    public static func unitFor(_ key: String?) -> String {
        guard let key else { return "" }
        if key.hasSuffix("_percent") { return "%" }
        if key.hasSuffix("_kmh") { return "km/h" }
        if key.hasSuffix("_km") { return "km" }
        if key.hasSuffix("_wh") { return "Wh" }
        if key.hasSuffix("_ah") { return "Ah" }
        if key.hasSuffix("_v") { return "V" }
        if key.hasSuffix("_a") { return "A" }
        if key.hasSuffix("_w") { return "W" }
        if key.hasSuffix("_c") { return "°C" }
        if key.hasSuffix("_minutes") { return "min" }
        return ""
    }

    /// freshnessMs: a reading the catalog doesn't know counts 15 seconds.
    public static func freshnessMs(_ key: String) -> Int64 {
        ReadingFreshness.freshnessMs(key: key, group: byKey[key]?.group)
    }

    /// Charts average these over a point's bucket; every other reading shows its last value.
    public static func averaged(_ key: String) -> Bool {
        ["battery_percent", "voltage_v", "current_a", "power_w", "temperature_c", "speed_kmh", "remaining_range_km",
         "average_speed_kmh"].contains(key)
    }
}

/// The "latest" row's JSON, as TelemetryHistory.encode/decode with Android's org.json: {"wall":…,"readings":{key:
/// {"wall","value","number"}},"features":{key:int}} in insertion order; a whole-number double printed as a long, any
/// other as Java's Double.toString; a value cut to 2048 UTF-16 units; "/" escaped as Android's JSONStringer does.
public enum HistoryJSON {
    public static func encode(_ snapshot: HistorySnapshot) -> String {
        var out = "{\"wall\":" + String(snapshot.capturedWallMs) + ",\"readings\":{"
        var first = true
        for r in snapshot.readings.values where HistoryCatalog.known(r.key) && r.capturedWallMs > 0 {
            if !first { out += "," }
            first = false
            out += quote(r.key) + ":{\"wall\":" + String(r.capturedWallMs) + ",\"value\":"
            if let value = r.value {
                let units = Array(value.utf16)
                out += quote(units.count > 2048 ? String(decoding: units[0..<2048], as: UTF16.self) : value)
            } else { out += "null" }
            out += ",\"number\":" + (r.number.map(number) ?? "null") + "}"
        }
        out += "},\"features\":{"
        first = true
        for key in snapshot.features.keys where HistoryCatalog.safeFeature(key) {
            if !first { out += "," }
            first = false
            out += quote(key) + ":" + String(snapshot.features[key]!)
        }
        return out + "}}"
    }

    /// JSONObject.numberToString.
    static func number(_ d: Double) -> String {
        if d == 0 && d.sign == .minus { return "-0" }
        if d >= -9.2e18 && d <= 9.2e18, d == d.rounded(.towardZero) { return String(Int64(d)) }
        return ChargeJava.double(d)
    }

    /// JSONStringer.string.
    static func quote(_ s: String) -> String {
        var out = "\""
        for c in s.unicodeScalars {
            switch c {
            case "\"", "\\", "/": out += "\\" + String(c)
            case "\t": out += "\\t"
            case "\u{8}": out += "\\b"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\u{c}": out += "\\f"
            default:
                if c.value <= 0x1f { out += String(format: "\\u%04x", c.value) } else { out.unicodeScalars.append(c) }
            }
        }
        return out + "\""
    }

    public enum Failure: Error { case notAnObject }

    /// decode: readings in the catalog's order (labels and groups from the catalog, never live), safe features only.
    public static func decode(_ source: String) throws -> HistorySnapshot {
        guard let root = try JSONSerialization.jsonObject(with: Data(source.utf8)) as? [String: Any] else { throw Failure.notAnObject }
        var readings = OrderedMap<HistoryReading>()
        var features = OrderedMap<Int>()
        if let r = root["readings"] as? [String: Any] {
            for m in HistoryCatalog.metrics {
                guard let item = r[m.key] as? [String: Any] else { continue }
                let number: Double? = (item["number"] as? NSNumber).map { $0.doubleValue } ?? (isNull(item["number"]) ? nil : Double.nan)
                let value: String? = isNull(item["value"]) ? nil : (item["value"] as? String) ?? (item["value"].map { "\($0)" })
                readings[m.key] = HistoryReading(key: m.key, label: m.label, group: m.group, value: value, unit: HistoryCatalog.unitFor(m.key),
                                                 number: number, capturedWallMs: (item["wall"] as? NSNumber)?.int64Value ?? 0, live: false)
            }
        }
        if let f = root["features"] as? [String: Any] {
            for key in f.keys.sorted() where HistoryCatalog.safeFeature(key) {
                features[key] = (f[key] as? NSNumber)?.intValue ?? 0
            }
        }
        return HistorySnapshot(readings: readings, features: features, capturedWallMs: (root["wall"] as? NSNumber)?.int64Value ?? 0)
    }

    /// JSONObject.isNull: absent or JSON null.
    static func isNull(_ v: Any?) -> Bool { v == nil || v is NSNull }
}
