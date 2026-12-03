// MaintenanceStore.java: one scooter's maintenance document, as JSON in app_settings under maintenance_v1_<profileId>
// (PrefsRegistry.App.maintenanceV1), byte for byte as Android writes it. The decoder is tolerant as the Java's: unreadable
// text is "off" with no reminders, a malformed reminder or event is dropped, and fields a newer version added are kept
// and written back. MaintenanceNotify's device-only bookkeeping (maintenance_seen_<profileId>) is never backed up.
import Foundation

public enum MaintenanceStore {
    public static let prefix = "maintenance_v1_", seenPrefix = "maintenance_seen_"
    public static let version = 1, maxDepth = 8, maxLength = 256 * 1024

    public static func key(_ profileId: String) -> String { prefix + profileId }
    public static func seenKey(_ profileId: String) -> String { seenPrefix + profileId }

    /// A scooter's whole maintenance state. Off by default.
    public struct Settings: Equatable, Sendable {
        public var on = false
        public var distance = MaintenanceDistance()
        public var reminders: [MaintenancePolicy.Reminder] = []
        /// Fields a newer version wrote, at the top level and in "distance"; kept as they are.
        public var extra = OrderedMap<BackupJsonValue>(), distanceExtra = OrderedMap<BackupJsonValue>()

        public init() {}

        public func find(_ id: String) -> MaintenancePolicy.Reminder? { reminders.first { $0.id == id } }
        public func index(_ id: String) -> Int? { reminders.firstIndex { $0.id == id } }
    }

    static let top = ["v", "on", "distance", "reminders"]
    static let distanceKeys = ["lastRawKm", "lastWall", "bits", "accKm", "resetWall", "floorRawKm"]
    static let reminderKeys = ["id", "task", "name", "km", "days", "months", "notify", "baseAccKm", "baseWall", "snoozeUntil", "events"]
    static let eventKeys = ["t", "wall", "accKm"]

    // MARK: Decode

    /// Never throws. Absent or unreadable text gives off with no reminders.
    public static func decode(_ text: String?) -> Settings {
        var s = Settings()
        guard let text, text.utf16.count <= maxLength,
              let parsed = try? BackupJson.parse(text, maxDepth), case let .object(o) = parsed else { return s }
        if case .bool(true)? = o["on"] { s.on = true }
        if case let .object(d)? = o["distance"] {
            s.distance = distance(d)
            for entry in d.entries where !distanceKeys.contains(entry.key) { s.distanceExtra.put(entry.key, entry.value) }
        }
        if case let .array(list)? = o["reminders"] {
            for item in list {
                if s.reminders.count >= MaintenancePolicy.maxReminders { break }
                guard case let .object(m) = item, let r = reminder(m), s.find(r.id) == nil else { continue }
                s.reminders.append(r)
            }
        }
        for entry in o.entries where !top.contains(entry.key) { s.extra.put(entry.key, entry.value) }
        return s
    }

    private static func distance(_ o: OrderedMap<BackupJsonValue>) -> MaintenanceDistance {
        var d = MaintenanceDistance()
        let acc = number(o["accKm"], 0)
        d.accumulatedKm = acc >= 0 && !acc.isInfinite ? acc : 0
        let raw = number(o["lastRawKm"], .nan)
        d.lastRawKm = raw >= 0 && !raw.isInfinite ? raw : .nan
        d.lastWall = max(0, whole(o["lastWall"], 0))
        let bits = whole(o["bits"], 0)
        d.bits = bits == 8 || bits == 16 || bits == 32 ? Int(bits) : MaintenanceDistance.bitsUnknown
        d.resetWall = max(0, whole(o["resetWall"], 0))
        let floor = number(o["floorRawKm"], 0)
        d.floorRawKm = floor >= 0 && !floor.isInfinite ? floor : 0
        return d
    }

    private static func reminder(_ o: OrderedMap<BackupJsonValue>) -> MaintenancePolicy.Reminder? {
        var r = MaintenancePolicy.Reminder()
        guard let id = text(o["id"]), let task = text(o["task"]) else { return nil }
        r.id = id; r.task = task; r.name = text(o["name"]) ?? ""
        switch o["km"] {
        case let .long(v)?: r.km = Double(v)
        case let .double(v)?: r.km = v
        case nil, .null?: r.km = nil
        default: return nil
        }
        let days = whole(o["days"], 0), months = whole(o["months"], 0)
        if days < 0 || days > Int64(MaintenancePolicy.maxDays) || months < 0 || months > Int64(MaintenancePolicy.maxMonths) { return nil }
        r.days = Int(days); r.months = Int(months)
        if case .bool(true)? = o["notify"] { r.notify = true }
        r.baseAccKm = number(o["baseAccKm"], .nan)
        r.baseWall = whole(o["baseWall"], 0)
        r.snoozeUntil = whole(o["snoozeUntil"], 0)
        if !MaintenancePolicy.valid(r) { return nil }
        if case let .array(events)? = o["events"] {
            for item in events {
                guard case let .object(m) = item, let e = event(m) else { continue }
                MaintenancePolicy.record(&r, e)
            }
        }
        for entry in o.entries where !reminderKeys.contains(entry.key) { r.extra.put(entry.key, entry.value) }
        return r
    }

    private static func event(_ o: OrderedMap<BackupJsonValue>) -> MaintenancePolicy.Event? {
        guard let type = text(o["t"]) else { return nil }
        let wall = whole(o["wall"], 0)
        if type.isEmpty || type.utf16.count > 16 || wall <= 0 { return nil }
        let acc = number(o["accKm"], .nan)
        var extra = OrderedMap<BackupJsonValue>()
        for entry in o.entries where !eventKeys.contains(entry.key) { extra.put(entry.key, entry.value) }
        let kept: Double = abs(acc) <= MaintenancePolicy.maxOdometerKm ? acc : .nan
        return MaintenancePolicy.Event(type, wall, kept, extra: extra)
    }

    // MARK: Encode

    public static func encode(_ s: Settings) -> String {
        var o = OrderedMap<BackupJsonValue>()
        o.put("v", .long(Int64(version)))
        o.put("on", .bool(s.on))
        let d = s.distance
        var distance = OrderedMap<BackupJsonValue>()
        if d.hasBaseline { distance.put("lastRawKm", .double(d.lastRawKm)) }
        distance.put("lastWall", .long(d.lastWall)); distance.put("bits", .long(Int64(d.bits)))
        distance.put("accKm", .double(d.accumulatedKm)); distance.put("resetWall", .long(d.resetWall))
        distance.put("floorRawKm", .double(d.floorRawKm))
        for x in s.distanceExtra.entries where !distance.contains(x.key) { distance.put(x.key, x.value) }
        o.put("distance", .object(distance))
        var reminders: [BackupJsonValue] = []
        for r in s.reminders {
            if reminders.count >= MaintenancePolicy.maxReminders { break }
            reminders.append(.object(encode(r)))
        }
        o.put("reminders", .array(reminders))
        for x in s.extra.entries where !o.contains(x.key) { o.put(x.key, x.value) }
        return json(.object(o))
    }

    private static func encode(_ r: MaintenancePolicy.Reminder) -> OrderedMap<BackupJsonValue> {
        var m = OrderedMap<BackupJsonValue>()
        m.put("id", .string(r.id)); m.put("task", .string(r.task)); m.put("name", .string(r.name))
        m.put("km", r.km.map { BackupJsonValue.double($0) } ?? .null)
        m.put("days", .long(Int64(r.days))); m.put("months", .long(Int64(r.months))); m.put("notify", .bool(r.notify))
        if !r.baseAccKm.isNaN { m.put("baseAccKm", .double(r.baseAccKm)) }
        m.put("baseWall", .long(r.baseWall)); m.put("snoozeUntil", .long(r.snoozeUntil))
        var events: [BackupJsonValue] = []
        for e in r.events.suffix(MaintenancePolicy.maxEvents) {
            var em = OrderedMap<BackupJsonValue>()
            em.put("t", .string(e.type)); em.put("wall", .long(e.wall))
            if !e.accKm.isNaN { em.put("accKm", .double(e.accKm)) }
            for x in e.extra.entries where !em.contains(x.key) { em.put(x.key, x.value) }
            events.append(.object(em))
        }
        m.put("events", .array(events))
        for x in r.extra.entries where !m.contains(x.key) { m.put(x.key, x.value) }
        return m
    }

    /// MaintenanceStore.movedToAnotherScooter: a document moved onto another profile by a backup merge loses its raw
    /// odometer baseline (it belongs to the other scooter); anything else is returned unchanged.
    public static func movedToAnotherScooter(_ key: String, _ value: String) -> String {
        guard key.hasPrefix(prefix), value.utf16.count <= maxLength,
              let parsed = try? BackupJson.parse(value, maxDepth), case var .object(o) = parsed,
              case var .object(distance)? = o["distance"], distance.contains("lastRawKm") else { return value }
        distance = distance.removing("lastRawKm")
        o.put("distance", .object(distance))
        return json(.object(o))
    }

    // MARK: JSON helpers

    static func text(_ v: BackupJsonValue?) -> String? { if case let .string(s)? = v { return s }; return nil }

    static func number(_ v: BackupJsonValue?, _ fallback: Double) -> Double {
        switch v {
        case let .long(x)?: return Double(x)
        case let .double(x)?: return x.isNaN ? fallback : x
        default: return fallback
        }
    }

    /// A whole number (a long, or a double with no fraction under 9e15), else the fallback.
    static func whole(_ v: BackupJsonValue?, _ fallback: Int64) -> Int64 {
        switch v {
        case let .long(x)?: return x
        case let .double(d)?: return d == d.rounded() && abs(d) < 9e15 ? Int64(d) : fallback
        default: return fallback
        }
    }

    /// MaintenanceStore.write: the value as JSON. Non-finite numbers become null; a whole double under 1e15 is "n.0";
    /// other doubles are Java's Double.toString.
    public static func json(_ v: BackupJsonValue) -> String {
        var out = ""
        write(&out, v)
        return out
    }

    static func write(_ out: inout String, _ v: BackupJsonValue) {
        switch v {
        case .null: out += "null"
        case let .string(s): out += BackupJson.quote(s)
        case let .bool(b): out += b ? "true" : "false"
        case let .long(x): out += String(x)
        case let .double(d):
            if d.isNaN || d.isInfinite { out += "null" }
            else if d == d.rounded() && abs(d) < 1e15 { out += String(Int64(d)) + ".0" }
            else { out += ChargeJava.double(d) }
        case let .object(map):
            out += "{"
            var first = true
            for entry in map.entries {
                if !first { out += "," }
                first = false
                out += BackupJson.quote(entry.key) + ":"
                write(&out, entry.value)
            }
            out += "}"
        case let .array(items):
            out += "["
            for (i, item) in items.enumerated() {
                if i > 0 { out += "," }
                write(&out, item)
            }
            out += "]"
        }
    }
}

extension OrderedMap {
    /// A copy without the key (Map.remove), the rest in order.
    func removing(_ key: String) -> OrderedMap {
        var out = OrderedMap()
        for entry in entries where entry.key != key { out.put(entry.key, entry.value) }
        return out
    }
}
