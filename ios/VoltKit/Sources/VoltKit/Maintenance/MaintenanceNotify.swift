// MaintenanceNotify.java's rules (which notice is owed when; no posting) and MaintenanceKeeper.java (each scooter's
// document, the odometer feed, the simulation's memory-only scope). The iPhone's notifications lane posts: it calls
// MaintenanceNotify.check with its Poster, as Android's ScooterService and daily job do.
import Foundation

public enum MaintenanceNotify {
    public static let periodMs: Int64 = 86_400_000, flexMs: Int64 = 6 * 3_600_000

    /// Posts and removes a scooter's notice (the notifications lane implements it).
    public protocol Poster: AnyObject {
        func post(_ scope: String, _ due: [MaintenancePolicy.Reminder])
        func cancel(_ scope: String)
    }

    /// One due cycle of a reminder.
    public struct Cycle: Equatable, Sendable {
        public let base: Int64, acc: Double, snooze: Int64
        public init(base: Int64, acc: Double, snooze: Int64) { self.base = base; self.acc = acc; self.snooze = snooze }
        /// Java's equals: Double.compare, so NaN equals NaN.
        public static func == (a: Cycle, b: Cycle) -> Bool {
            a.base == b.base && a.snooze == b.snooze && (a.acc.isNaN ? b.acc.isNaN : a.acc == b.acc && a.acc.sign == b.acc.sign)
        }
    }

    public struct Result: Sendable {
        public var due: [MaintenancePolicy.Reminder] = [], fresh: [MaintenancePolicy.Reminder] = []
        public var seen = OrderedCycles()
        public var post: Bool { !fresh.isEmpty }
    }

    /// The bookkeeping: reminder id → the cycle already notified, in insertion order (LinkedHashMap).
    public struct OrderedCycles: Equatable, Sendable {
        public private(set) var keys: [String] = []
        private var map: [String: Cycle] = [:]
        public init() {}
        public subscript(_ key: String) -> Cycle? { map[key] }
        public mutating func put(_ key: String, _ cycle: Cycle) { if map.updateValue(cycle, forKey: key) == nil { keys.append(key) } }
        public var count: Int { keys.count }
        public static func == (a: OrderedCycles, b: OrderedCycles) -> Bool { a.map == b.map }
    }

    public static func continues(_ was: Cycle?, _ current: Cycle) -> Bool {
        guard let was else { return false }
        if was == current { return true }
        return was.acc.isNaN && !current.acc.isNaN && was.base == current.base && was.snooze == current.snooze
    }

    public static func cycle(_ r: MaintenancePolicy.Reminder) -> Cycle { Cycle(base: r.baseWall, acc: r.baseAccKm, snooze: r.snoozeUntil) }

    public static func evaluate(_ s: MaintenanceStore.Settings, _ seen: OrderedCycles, _ nowWall: Int64, _ zone: TimeZone,
                                quiet: Bool) -> Result {
        var out = Result()
        if !s.on { out.seen = seen; return out }
        for r in s.reminders {
            let state = MaintenanceView.status(s, r, nowWall, zone).state
            let was = seen[r.id], current = cycle(r)
            if state == .due && r.notify {
                out.due.append(r)
                if !quiet && !continues(was, current) { out.fresh.append(r) }
                out.seen.put(r.id, current)
            } else if state == .snoozed && r.notify, let was {
                out.seen.put(r.id, was)
            }
        }
        return out
    }

    public static func needsJob(_ s: MaintenanceStore.Settings, _ nowWall: Int64) -> Bool {
        if !s.on { return false }
        return s.reminders.contains { $0.notify && ($0.byTime || $0.snoozeUntil > nowWall) }
    }

    public static func needsJob(_ scooters: [MaintenanceStore.Settings], _ nowWall: Int64) -> Bool {
        scooters.contains { needsJob($0, nowWall) }
    }

    public static func unchecked(_ s: MaintenanceStore.Settings, _ seen: OrderedCycles, _ nowWall: Int64) -> Bool {
        if !s.on { return false }
        for r in s.reminders {
            if !r.notify || r.snoozeUntil <= 0 || r.snoozeUntil > nowWall { continue }
            guard let was = seen[r.id], was.snooze == r.snoozeUntil else { return true }
        }
        return false
    }

    /// Before the daily check is planned or dropped: scopes whose snooze ended unchecked get their check first.
    /// Returns whether a daily check is still needed.
    public static func replan(_ keeper: MaintenanceKeeper, _ scopes: [String], _ nowWall: Int64, _ zone: TimeZone,
                              live: () -> Bool, poster: Poster) -> Bool {
        var all: [MaintenanceStore.Settings] = []
        for scope in scopes where !scope.isEmpty {
            var s = keeper.load(scope)
            if live() && unchecked(s, decodeSeen(keeper.seen(scope)), nowWall) {
                check(keeper, scope, nowWall, zone, quiet: false, live: live, poster: poster)
                s = keeper.load(scope)
            }
            all.append(s)
        }
        return needsJob(all, nowWall)
    }

    public enum Route: String, Sendable { case none = "NONE", openPage = "OPEN_PAGE", other = "OTHER" }

    public static func route(_ noticeScope: String?, _ activeProfile: String?, _ savedProfiles: [String]) -> Route {
        guard let noticeScope, !noticeScope.isEmpty else { return .none }
        let id = MaintenanceKeeper.profileOf(noticeScope)
        if id.isEmpty || !savedProfiles.contains(id) { return .none }
        return id == activeProfile ? .openPage : .other
    }

    private static let lock = NSRecursiveLock()

    /// One check of a scope. `live` is asked before reading and again before posting; the latest document decides
    /// what posts. Returns whether a notice was posted.
    @discardableResult
    public static func check(_ keeper: MaintenanceKeeper, _ scope: String, _ nowWall: Int64, _ zone: TimeZone, quiet: Bool,
                             live: () -> Bool, poster: Poster) -> Bool {
        lock.lock(); defer { lock.unlock() }
        if scope.isEmpty || !live() { return false }
        let seen = decodeSeen(keeper.seen(scope))
        var result = evaluate(keeper.load(scope), seen, nowWall, zone, quiet: quiet)
        if result.post { result = evaluate(keeper.load(scope), seen, nowWall, zone, quiet: false) }
        if !live() { return false }
        if result.seen != seen { keeper.setSeen(scope, encodeSeen(result.seen)) }
        if result.post { poster.post(scope, result.due) }
        else if quiet || result.due.isEmpty { poster.cancel(scope) }
        return result.post
    }

    public static func decodeSeen(_ text: String?) -> OrderedCycles {
        var out = OrderedCycles()
        guard let text, !text.isEmpty, text.utf16.count <= MaintenanceStore.maxLength,
              let parsed = try? BackupJson.parse(text, MaintenanceStore.maxDepth), case let .object(o) = parsed else { return out }
        for entry in o.entries {
            guard case let .object(c) = entry.value, out.count < MaintenancePolicy.maxReminders else { continue }
            guard let base = longValue(c["base"]), let snooze = longValue(c["snooze"]) else { continue }
            let km: Double = c["acc"]?.number ?? .nan
            out.put(entry.key, Cycle(base: base, acc: km, snooze: snooze))
        }
        return out
    }

    /// Number.longValue(): a long as it is, a double truncated toward zero (saturating, as Java's cast).
    private static func longValue(_ v: BackupJsonValue?) -> Int64? {
        switch v {
        case let .long(x)?: return x
        case let .double(d)?:
            if d.isNaN { return 0 }
            if d >= 9.2233720368547758e18 { return Int64.max }
            if d <= -9.2233720368547758e18 { return Int64.min }
            return Int64(d.rounded(.towardZero))
        default: return nil
        }
    }

    public static func encodeSeen(_ seen: OrderedCycles) -> String {
        var o = OrderedMap<BackupJsonValue>()
        for key in seen.keys {
            guard let c = seen[key] else { continue }
            var m = OrderedMap<BackupJsonValue>()
            m.put("base", .long(c.base))
            if !c.acc.isNaN { m.put("acc", .double(c.acc)) }
            m.put("snooze", .long(c.snooze))
            o.put(key, .object(m))
        }
        return MaintenanceStore.json(.object(o))
    }
}

/// MaintenanceKeeper.java: each scooter's document over a key-value store, the odometer feed, and the simulation's
/// memory-only scope (the simulator's odometer never reaches a real scooter's reminders).
public final class MaintenanceKeeper {
    /// The preferences the documents live in.
    public protocol Storage: AnyObject {
        func read(_ key: String) -> String?
        func write(_ key: String, _ value: String)
        func remove(_ key: String)
    }

    static let simulationPrefix = "simulation"
    private let storage: Storage
    private var memory: [String: String] = [:]
    private var pending: [String: MaintenanceDistance] = [:]
    private var pendingOn: [String: String?] = [:]
    private var memorySeen: [String: String] = [:]
    /// Told after the page changed a scope's document, or a scooter was forgotten.
    public var listener: ((_ scope: String, _ forgotten: Bool) -> Void)?

    public init(_ storage: Storage) { self.storage = storage }

    public static func profileOf(_ scope: String) -> String {
        simulation(scope) ? String(scope.dropFirst(simulationPrefix.count)) : scope
    }
    public static func simulationScope(_ profileId: String?) -> String { simulationPrefix + (profileId ?? "") }
    public static func simulation(_ scope: String) -> Bool { scope.hasPrefix(simulationPrefix) }

    public func seen(_ scope: String) -> String? {
        Self.simulation(scope) ? memorySeen[scope] : storage.read(MaintenanceStore.seenKey(scope))
    }

    public func setSeen(_ scope: String, _ text: String) {
        if Self.simulation(scope) { memorySeen[scope] = text } else { storage.write(MaintenanceStore.seenKey(scope), text) }
    }

    /// The stored text (the simulation's in memory).
    public func stored(_ scope: String) -> String? {
        Self.simulation(scope) ? memory[scope] : storage.read(MaintenanceStore.key(scope))
    }

    private func store(_ scope: String, _ text: String) {
        if Self.simulation(scope) { memory[scope] = text } else { storage.write(MaintenanceStore.key(scope), text) }
    }

    /// The latest document, with any distance counted since the last write.
    public func load(_ scope: String) -> MaintenanceStore.Settings {
        let text = stored(scope)
        var s = MaintenanceStore.decode(text)
        if let counted = pending[scope], let on = pendingOn[scope], on == text { s.distance = counted } else { forgetPending(scope) }
        return s
    }

    /// Applies a change to the latest document and writes it at once.
    public func update(_ scope: String, _ change: (inout MaintenanceStore.Settings) -> Void) {
        var s = load(scope)
        change(&s)
        store(scope, MaintenanceStore.encode(s))
        forgetPending(scope)
        listener?(scope, false)
    }

    /// One odometer reading; nil while reminders are off.
    @discardableResult
    public func observe(_ scope: String, _ rawKm: Double, _ bits: Int, _ wall: Int64) -> MaintenanceDistance.Outcome? {
        let text = stored(scope)
        var s = load(scope)
        if !s.on { return nil }
        let saved = MaintenanceStore.decode(text).distance
        let outcome = s.distance.observe(rawKm, bits, wall)
        let settled = s.distance.everRead && MaintenancePolicy.settle(&s.reminders, s.distance.accumulatedKm)
        if settled || s.distance.worthSaving(saved) { store(scope, MaintenanceStore.encode(s)); forgetPending(scope) }
        else { pending[scope] = s.distance; pendingOn[scope] = .some(text) }
        return outcome
    }

    public func flush(_ scope: String) {
        guard pending[scope] != nil else { return }
        let s = load(scope)
        if pending[scope] != nil { store(scope, MaintenanceStore.encode(s)) }
        forgetPending(scope)
    }

    public func unwritten(_ scope: String) -> Bool { pending[scope] != nil }

    public func forget(_ profileId: String) {
        if profileId.isEmpty { return }
        forgetPending(profileId)
        storage.remove(MaintenanceStore.key(profileId))
        storage.remove(MaintenanceStore.seenKey(profileId))
        memorySeen[Self.simulationScope(profileId)] = nil
        listener?(profileId, true)
    }

    public func summary(_ scope: String, _ nowWall: Int64, _ zone: TimeZone) -> MaintenanceView.Summary {
        MaintenanceView.summary(load(scope), nowWall, zone)
    }

    private func forgetPending(_ scope: String) { pending[scope] = nil; pendingOn[scope] = nil }
}

/// A Keeper storage in memory (tests and previews).
public final class MemoryMaintenanceStorage: MaintenanceKeeper.Storage {
    public private(set) var values: [String: String] = [:]
    public init() {}
    public func read(_ key: String) -> String? { values[key] }
    public func write(_ key: String, _ value: String) { values[key] = value }
    public func remove(_ key: String) { values[key] = nil }
}
