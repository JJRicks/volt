// "Keep the scooter on while charging": the decision logic, ported from Volt's KeepOnCharging.java without Android's
// timers, wake locks and preferences. Parity: ios/Parity/controls-v1.json ("keepOn").
//
// A locked scooter switches itself off when its lock duration (6, 12 or 24 h) runs out, ending the link and the charge
// recording although the charge goes on. With the switch on, Volt raises a locked, charging scooter's lock duration to
// 24 h once per charge and puts the rider's own value back when the charge ends. The caller feeds step() what it sees
// for the connected scooter and raised()/restored() with each write's outcome, and keeps the notes in a Store. Every
// write it asks for goes through MutationGate with origin AUTOMATIC_KEEP_ON, which admits only the lock duration on a
// model where that control is confirmed.

public final class KeepOnCharging {
    /// The lock duration control (status byte 34: 1 = 6 h, 2 = 12 h, 3 = 24 h).
    public static let feature = "lock_expiry"
    /// The value Volt sets while charging: 24 h.
    public static let raisedValue = 3
    /// ChargeAlertPolicy.STOP_MS: charging off this long in a row ends the charge.
    public static let endMs: Int64 = 3 * 60_000
    public static let sleepHoldMs: Int64 = 30_000
    public static let rearmMs: Int64 = 10 * 60_000
    public static let staleMs: Int64 = 12 * 60 * 60_000
    public static let seenStepMs: Int64 = 60_000
    /// ChargeLiveHold.FULL_FROM (ChargeAlertPolicy.FULL_FROM).
    static let fullFrom = 99

    public enum Phase: String, Sendable { case sent = "SENT", raised = "RAISED", done = "DONE" }
    public enum Action: String, Sendable { case none = "NONE", raise = "RAISE", restore = "RESTORE" }
    public enum Event: String, Sendable {
        case none = "NONE", raised = "RAISED", restored = "RESTORED", keptRider = "KEPT_RIDER", restoreFailed = "RESTORE_FAILED", gaveUp = "GAVE_UP"
    }

    public struct Note: Equatable, Sendable {
        public let phase: Phase
        public let rider, set, failures: Int
        public let wall, seen, off: Int64
        public init(_ phase: Phase, _ rider: Int, _ set: Int, _ wall: Int64, _ failures: Int, _ seen: Int64, _ off: Int64 = 0) {
            self.phase = phase; self.rider = rider; self.set = set; self.wall = wall; self.failures = failures; self.seen = seen; self.off = off
        }
        func with(phase next: Phase) -> Note { Note(next, rider, set, wall, failures, seen, off) }
        func failed() -> Note { Note(phase, rider, set, wall, failures + 1, seen, off) }
        func seen(_ at: Int64) -> Note { Note(phase, rider, set, wall, failures, at, off) }
        func off(_ at: Int64) -> Note { Note(phase, rider, set, wall, failures, seen, at) }

        /// The stored fields, in Java's order.
        public func encode() -> [String] {
            var out = ["phase" + phase.rawValue, "rider\(rider)", "set\(set)", "wall\(wall)", "failures\(failures)", "seen\(seen)"]
            if off > 0 { out.append("off\(off)") }
            return out
        }

        public static func decode(_ fields: [String]?) -> Note? {
            guard let fields, !fields.isEmpty else { return nil }
            var phase: Phase?
            var rider: Int?, set: Int?, failures: Int?
            var wall: Int64?, seen: Int64?, off: Int64?
            for field in fields {
                if field.hasPrefix("phase") {
                    guard let p = Phase(rawValue: String(field.dropFirst(5))) else { return nil }
                    phase = p
                } else if field.hasPrefix("rider") { guard let v = javaInt(field.dropFirst(5)) else { return nil }; rider = v }
                else if field.hasPrefix("set") { guard let v = javaInt(field.dropFirst(3)) else { return nil }; set = v }
                else if field.hasPrefix("wall") { guard let v = javaLong(field.dropFirst(4)) else { return nil }; wall = v }
                else if field.hasPrefix("failures") { guard let v = javaInt(field.dropFirst(8)) else { return nil }; failures = v }
                else if field.hasPrefix("seen") { guard let v = javaLong(field.dropFirst(4)) else { return nil }; seen = v }
                else if field.hasPrefix("off") { guard let v = javaLong(field.dropFirst(3)) else { return nil }; off = v }
            }
            guard let phase, let rider, let set, let wall else { return nil }
            // A note with values the lock duration doesn't have would restore something no rider chose.
            if phase != .done && (!lockValue(rider) || set != raisedValue || rider == set) { return nil }
            // iPhone only (#753 r1 F04): a time no clock gives (before 1970, past the year 9999) is a damaged note, read
            // as none; Java's longs wrap where Swift's arithmetic would stop the app (wall - seen at Int64.min).
            let at = seen ?? wall, since = max(0, off ?? 0)
            if !wallInRange(wall) || !wallInRange(at) || !wallInRange(since) { return nil }
            return Note(phase, rider, set, wall, max(0, failures ?? 0), at, since)
        }
        /// Wall times a note may hold: 0 to the end of the year 9999 (ms).
        static let maxWallMs: Int64 = 253_402_300_799_999
        static func wallInRange(_ ms: Int64) -> Bool { ms >= 0 && ms <= maxWallMs }
        private static func javaInt(_ s: Substring) -> Int? { javaLong(s).flatMap { $0 >= Int64(Int32.min) && $0 <= Int64(Int32.max) ? Int($0) : nil } }
        /// Long.parseLong: an optional sign, then ASCII digits only.
        private static func javaLong(_ s: Substring) -> Int64? {
            var body = s
            if body.first == "+" || body.first == "-" { body = body.dropFirst() }
            guard !body.isEmpty, body.utf8.allSatisfy({ $0 >= 48 && $0 <= 57 }) else { return nil }
            return Int64(s)
        }
    }

    public protocol Store: AnyObject {
        func read(_ profile: String) -> Note?
        func write(_ profile: String, _ note: Note?)
    }

    /// What the caller sees for the connected scooter at one step.
    public struct Facts: Sendable {
        public var profile: String?
        public var connected = false
        public var connection = 0
        public var enabled = false
        public var confirmed = false
        public var writable = false
        public var charging: Bool?, locked: Bool?
        public var value: Int?
        public var finished = false
        public init() {}
    }

    public struct Step: Equatable, Sendable {
        public static let none = Step(.none, 0, .none)
        public let action: Action
        public let target: Int
        public let event: Event
        init(_ action: Action, _ target: Int, _ event: Event) { self.action = action; self.target = target; self.event = event }
        static func log(_ event: Event) -> Step { event == .none ? .none : Step(.none, 0, event) }
    }

    private let store: Store
    private var offSince: [String: Int64] = [:], endedAt: [String: Int64] = [:], finishedAt: [String: Int64] = [:]
    private var failedOn: [String: Int] = [:]
    private var chargingSeen = Set<String>()
    private var flightProfile: String?
    private var flight = Action.none
    private var flightAtEnd = false
    private var flightConnection = 0

    public init(store: Store) { self.store = store }

    public static func lockValue(_ value: Int) -> Bool { value >= 1 && value <= raisedValue }

    /// A complete charge: charging reads off with a fresh level at its target (ChargeLiveHold.finishAt).
    public static func finished(_ charging: Bool?, _ percent: Int?, _ limit: Int?) -> Bool {
        guard charging == false, let percent else { return false }
        let finishAt = limit == nil || limit! >= 100 ? fullFrom : max(0, limit! - 1)
        return percent >= finishAt
    }

    public static func hours(_ value: Int) -> Int { value == 1 ? 6 : value == 2 ? 12 : value == 3 ? 24 : 0 }

    /// Whether the lock duration control is confirmed for this model: a known, readable, non-Lab encoding that allows
    /// 24 h, verified by Volt or mapped from the official app, refused (if at all) only for a passing reason.
    public static func confirmed(_ d: CapabilityResolver.Decision?, _ keptOldValue: Bool) -> Bool { confirmed(d, keptOldValue, false) }
    /// As confirmed, also before the firmware is read this session (the switch is offered then).
    public static func offered(_ d: CapabilityResolver.Decision?, _ keptOldValue: Bool) -> Bool { confirmed(d, keptOldValue, true) }

    private static func confirmed(_ d: CapabilityResolver.Decision?, _ keptOldValue: Bool, _ firmwareUnread: Bool) -> Bool {
        if let d, firmwareUnread, d.reason == .firmwareUnknown, d.variant != nil {
            return confirmed(CapabilityResolver.withReason(d, .notConnected), keptOldValue, false)
        }
        guard let d, !keptOldValue, d.support == .knownEncoding, let v = d.variant else { return false }
        if v.lab || !v.readable || !v.allows(raisedValue) || d.feature != feature { return false }
        if d.evidence != .voltVerified && d.evidence != .oemMapped { return false }
        switch d.reason {
        case .none, .notConnected, .statusStale, .fieldAbsent, .busy, .moving, .noMotionReport, .warningActive, .discoveryActive, .testActive,
             .recording, .parkedUnconfirmed:
            return true
        default: return false
        }
    }

    /// Whether to suggest the switch: a confirmed model, charging, locked, its duration shorter than the time left.
    public static func suggest(_ shownBefore: Bool, _ enabled: Bool, _ confirmed: Bool, _ charging: Bool?, _ locked: Bool?, _ value: Int?,
                               _ minutesLeft: Double?) -> Bool {
        if shownBefore || enabled || !confirmed || charging != true || locked != true { return false }
        guard let value, lockValue(value), value < raisedValue, let minutesLeft, !minutesLeft.isNaN else { return false }
        return Double(hours(value)) * 60.0 < minutesLeft
    }

    public static let tipShown = "shown", tipAnswered = "answered"
    public static func tipMayShow(_ stored: String?, _ showingNow: Bool) -> Bool { stored == nil || stored == tipShown && showingNow }

    public func riderValue(_ profile: String?) -> Int? {
        guard let note = read(profile), note.phase == .raised else { return nil }
        return note.rider
    }
    public func note(_ profile: String?) -> Note? { read(profile) }
    public var writing: Bool { flight != .none }

    public static func defersStop(_ holdsSleep: Bool, _ linkUp: Bool, _ bluetoothAllowed: Bool, _ maintenance: Bool) -> Bool {
        holdsSleep && linkUp && bluetoothAllowed && !maintenance
    }
    public static func bleDeadline(_ holds: Bool, _ holdEnd: Int64, _ deadline: Int64) -> Int64 { holds ? max(deadline, holdEnd) : deadline }

    public func holdEnd(_ profile: String?) -> Int64 {
        guard let profile, let at = finishedAt[profile] else { return 0 }
        return at + KeepOnCharging.sleepHoldMs
    }

    public func holdsSleep(_ profile: String?, _ connection: Int, _ mono: Int64) -> Bool {
        guard let profile, !profile.isEmpty, let at = finishedAt[profile], mono >= at, mono - at < KeepOnCharging.sleepHoldMs else { return false }
        if flight == .restore && profile == flightProfile { return true }
        if let failed = failedOn[profile], failed == connection { return false }
        guard let note = read(profile) else { return false }
        return note.phase == .raised || note.phase == .sent
    }

    public func step(_ f: Facts?, _ mono: Int64, _ wall: Int64) -> Step {
        // A write from an earlier connection whose outcome never came: not a try, never in this connection's way.
        if let f, f.connected, writing, f.connection != flightConnection { dropped() }
        guard let f, let profile = f.profile, !profile.isEmpty, f.connected, !writing else { return .none }
        var note = read(profile)
        if let n = note, n.phase == .done, wall - n.seen > KeepOnCharging.staleMs { write(profile, nil); note = nil }
        var ended = false
        if f.charging == true {
            offSince[profile] = nil
            finishedAt[profile] = nil
            chargingSeen.insert(profile)
            if let n = note, wall - n.seen >= KeepOnCharging.seenStepMs || n.off != 0 { note = n.seen(wall).off(0); write(profile, note) }
        } else if f.charging == false {
            var since = offSince[profile]
            if since == nil {
                // After a restart, an off run the note saw begin goes on: the wait isn't started over.
                if let n = note, n.off > 0, wall >= n.off { since = mono - (wall - n.off) } else { since = mono }
                offSince[profile] = since
            }
            if let n = note, n.off == 0 { note = n.off(wall); write(profile, note) }
            if f.finished && finishedAt[profile] == nil { finishedAt[profile] = mono }
            ended = f.finished || mono - since! >= KeepOnCharging.endMs
        }
        var event = Event.none
        // A raise that went out unconfirmed: the first value read settles it.
        if let n = note, n.phase == .sent {
            guard let value = f.value else { return .none }
            if value == n.set { note = n.with(phase: .raised); event = .raised } else { note = KeepOnCharging.done(n, wall) }
            write(profile, note)
        }
        if let n = note, n.phase == .raised, ended || !f.enabled {
            guard let value = f.value else { return .log(event) }
            if value != n.set { finish(profile, n, ended, wall, mono); return .log(.keptRider) }
            if let failed = failedOn[profile], failed == f.connection { return .log(event) }
            if !f.writable { return .log(event) }
            flightProfile = profile; flight = .restore; flightAtEnd = ended; flightConnection = f.connection
            return Step(.restore, n.rider, event)
        }
        if ended {
            if note != nil { write(profile, nil) }
            if chargingSeen.remove(profile) != nil { endedAt[profile] = mono }
            return .log(event)
        }
        if note == nil, f.charging == true, f.enabled, f.confirmed, f.writable, f.locked == true, let value = f.value,
           KeepOnCharging.lockValue(value), value < KeepOnCharging.raisedValue {
            // The same charge resumed: done for all of it, however long it now runs.
            if let last = endedAt[profile], mono - last < KeepOnCharging.rearmMs {
                write(profile, Note(.done, 0, 0, wall, 0, wall))
                return .log(event)
            }
            write(profile, Note(.sent, value, KeepOnCharging.raisedValue, wall, 0, wall))
            flightProfile = profile; flight = .raise; flightConnection = f.connection
            return Step(.raise, KeepOnCharging.raisedValue, event)
        }
        return .log(event)
    }

    @discardableResult
    public func raised(_ confirmed: Bool) -> Event {
        guard flight == .raise else { return .none }
        let profile = flightProfile
        clearFlight()
        guard let note = read(profile), note.phase == .sent, confirmed else { return .none }
        write(profile!, note.with(phase: .raised))
        return .raised
    }

    @discardableResult
    public func restored(_ confirmed: Bool, _ connection: Int, _ mono: Int64, _ wall: Int64) -> Event {
        guard flight == .restore else { return .none }
        let profile = flightProfile, atEnd = flightAtEnd
        clearFlight()
        guard let note = read(profile), note.phase == .raised, let profile else { return .none }
        if confirmed { finish(profile, note, atEnd, wall, mono); return .restored }
        let failed = note.failed()
        if failed.failures >= 2 { finish(profile, failed, atEnd, wall, mono); return .gaveUp }
        write(profile, failed)
        failedOn[profile] = connection
        return .restoreFailed
    }

    /// The rider changed the lock duration during the charge: forget the restore, no raise for the rest of it.
    public func riderChanged(_ profile: String?, _ charging: Bool?, _ wall: Int64) {
        guard let profile, !profile.isEmpty else { return }
        let note = read(profile)
        if note == nil && charging != true { return }
        write(profile, note.map { KeepOnCharging.done($0, wall) } ?? Note(.done, 0, 0, wall, 0, wall))
    }

    public func forget(_ profile: String?) {
        guard let profile else { return }
        if profile == flightProfile { clearFlight() }
        write(profile, nil)
        offSince[profile] = nil; endedAt[profile] = nil; finishedAt[profile] = nil; failedOn[profile] = nil; chargingSeen.remove(profile)
    }

    public func dropped() {
        if flight == .raise { raised(false) } else if flight == .restore { clearFlight() }
    }

    private func finish(_ profile: String, _ note: Note, _ ended: Bool, _ wall: Int64, _ mono: Int64) {
        failedOn[profile] = nil
        if ended { write(profile, nil); endedAt[profile] = mono; chargingSeen.remove(profile) } else { write(profile, KeepOnCharging.done(note, wall)) }
    }
    private static func done(_ note: Note, _ wall: Int64) -> Note { Note(.done, note.rider, note.set, note.wall, note.failures, wall, note.off) }
    private func clearFlight() { flight = .none; flightProfile = nil; flightAtEnd = false }
    private func read(_ profile: String?) -> Note? { guard let profile, !profile.isEmpty else { return nil }; return store.read(profile) }
    private func write(_ profile: String, _ note: Note?) { store.write(profile, note) }
}
