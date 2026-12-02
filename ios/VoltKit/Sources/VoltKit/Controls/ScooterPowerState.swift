// Whether a connected scooter is switched off but still answering. Ported from Volt's ScooterPowerState.java; the
// session feeds it. Parity: ios/Parity/controls-v1.json ("power").
//
// A switched-on scooter pushes 0x90/0x91/0x92 by itself about once a second. A switched-off one was seen answering
// polls and acknowledging writes while pushing nothing. The rule is conservative: no verdict in the first GRACE_MS,
// off only after SILENCE_MS without a push, only for armed scooters, never while charging, never with stale status,
// never in the simulator. Once off, only a push (or the link closing) ends it. Times are awake (monotonic) time.

public final class ScooterPowerState {
    public static let graceMs: Int64 = 10_000
    public static let silenceMs: Int64 = 10_000
    public static let chargingCurrentA = 0.2
    public static let pushes = [0x90, 0x91, 0x92]

    public enum State: String, Sendable { case live = "LIVE", waiting = "WAITING", off = "OFF", notJudged = "NOT_JUDGED" }
    public enum Why: String, Sendable {
        case pushing = "PUSHING", grace = "GRACE", silent = "SILENT", notReady = "NOT_READY", simulation = "SIMULATION", notArmed = "NOT_ARMED"
        case charging = "CHARGING", statusStale = "STATUS_STALE"
    }
    public struct Result: Equatable, Sendable, CustomStringConvertible {
        public let state: State
        public let why: Why
        public var off: Bool { state == .off }
        public var description: String { "\(state.rawValue)/\(why.rawValue)" }
    }

    /// Test-only (Java holds it false in the app): the simulator shows the off state only through this hook.
    var heldOff = false
    private var readyAt: Int64 = 0
    public private(set) var lastPush: Int64 = 0
    private var off = false
    private var chargingNow = false
    private var counts = [Int64](repeating: 0, count: 3)
    private var lastAt = [Int64](repeating: 0, count: 3)

    public init() {}

    /// The link became ready at this awake time: a new session.
    public func start(_ awakeMs: Int64) { reset(); readyAt = awakeMs }
    public func reset() {
        readyAt = 0; lastPush = 0; off = false
        for i in 0..<3 { counts[i] = 0; lastAt[i] = 0 }
    }
    /// A frame from the scooter while ready; only the pushes count. True when it was one.
    @discardableResult
    public func frame(_ cmd: Int, _ awakeMs: Int64) -> Bool {
        guard let i = ScooterPowerState.pushes.firstIndex(of: cmd), readyAt > 0 else { return false }
        counts[i] += 1; lastAt[i] = awakeMs; lastPush = max(lastPush, awakeMs); off = false
        return true
    }
    public var pushed: Bool { lastPush > 0 }

    /// This session's verdict. Once off, it stays off until a push or reset().
    public func verdict(_ nowAwake: Int64, simulation: Bool, ready: Bool, armed: Bool, statusFresh: Bool, charging: Bool) -> Result {
        chargingNow = charging
        if simulation { return heldOff && ready ? Result(state: .off, why: .simulation) : Result(state: .notJudged, why: .simulation) }
        if off && readyAt > 0 { return Result(state: .off, why: .silent) }
        if !ready || readyAt <= 0 { return Result(state: .notJudged, why: .notReady) }
        if lastPush > 0 && nowAwake - lastPush < ScooterPowerState.silenceMs { return Result(state: .live, why: .pushing) }
        if !armed { return Result(state: .notJudged, why: .notArmed) }
        if charging { return Result(state: .notJudged, why: .charging) }
        if !statusFresh { return Result(state: .notJudged, why: .statusStale) }
        if lastPush <= 0 && nowAwake - readyAt < ScooterPowerState.graceMs { return Result(state: .waiting, why: .grace) }
        off = true
        return Result(state: .off, why: .silent)
    }

    /// Connected, but not yet shown to be on.
    public func awaitingPush(_ verdict: Result?, armed: Bool) -> Bool {
        guard armed, lastPush <= 0, let verdict, !verdict.off else { return false }
        return verdict.why != .simulation && verdict.why != .charging && verdict.why != .pushing
    }

    public enum Logged: String, Sendable { case none = "NONE", switchedOff = "SWITCHED_OFF", switchedOn = "SWITCHED_ON", cleared = "CLEARED" }
    public static func logged(_ loggedOff: Bool, _ r: Result, pushedNow: Bool = false) -> Logged {
        if r.off { return loggedOff ? .none : .switchedOff }
        if !loggedOff { return .none }
        return pushedNow || r.state == .live ? .switchedOn : .cleared
    }

    /// Whether Volt says "Scooter off" for this verdict: off, and not charging now.
    public static func shownOff(_ verdict: Result?, _ chargingNow: Bool) -> Bool {
        guard let verdict, verdict.off else { return false }
        return verdict.why == .simulation || !chargingNow
    }
    public func shownOff(_ verdict: Result?) -> Bool { ScooterPowerState.shownOff(verdict, chargingNow) }

    /// Which scooters are judged: the UT5 MAX layer, or one that has pushed on an earlier connection.
    public static func armed(_ ut5Max: Bool, _ pushedBefore: Bool) -> Bool { ut5Max || pushedBefore }

    /// Charging: a charging state other than 0, or a current of at least 0.2 A, each read within the status window.
    public static func charging(_ chargingState: Double?, _ stateAgeMs: Int64, _ currentA: Double?, _ currentAgeMs: Int64) -> Bool {
        if let chargingState, fresh(stateAgeMs), chargingState != 0 { return true }
        guard let currentA, fresh(currentAgeMs) else { return false }
        return abs(currentA) >= chargingCurrentA
    }
    private static func fresh(_ ageMs: Int64) -> Bool { ageMs >= 0 && ageMs <= CapabilityResolver.statusMaxAgeMs }

    /// What stays usable while off: the charging settings and the clock their schedule runs on.
    public static func usableWhileOff(_ feature: String?) -> Bool {
        switch feature {
        case "charge_limit"?, "timed_charging"?, "charge_start"?, "clock_sync"?: return true
        default: return false
        }
    }
    /// Whether a change usable while off also goes without the parked rule then (ordinary changes only).
    public static func parkedWaivedWhileOff(_ feature: String?) -> Bool { waiveParkedWhileOff && usableWhileOff(feature) }
    static let waiveParkedWhileOff = true
}
