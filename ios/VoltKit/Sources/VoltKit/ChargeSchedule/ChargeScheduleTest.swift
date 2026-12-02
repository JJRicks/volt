// Port of ChargeScheduleTest.java: the owner's "Test scheduled charging". A start about two minutes ahead, armed through
// ChargeScheduleController's usual transaction, then judged only from fresh charging_state readings. Neither Volt nor the
// official app can read the scooter's clock back, so the pause and the resume are the evidence. This class never sends a
// command; the controller acts on its verdict.
import Foundation

public final class ChargeScheduleTest {
    /// Persisted by ordinal (the declaration order is Java's): append only. RUNNING found on load means the process ended mid-test.
    public enum Outcome: String, CaseIterable, Sendable {
        case none = "NONE", running = "RUNNING", passed = "PASSED", resumedEarly = "RESUMED_EARLY", resumedLate = "RESUMED_LATE"
        case noPause = "NO_PAUSE", noResume = "NO_RESUME", limitReached = "LIMIT_REACHED", cancelled = "CANCELLED"
        case interrupted = "INTERRUPTED", notStarted = "NOT_STARTED"
        /// Java's ordinal, the saved number.
        public var ordinal: Int { Self.allCases.firstIndex(of: self)! }
        public init?(ordinal: Int) { guard ordinal >= 0, ordinal < Self.allCases.count else { return nil }; self = Self.allCases[ordinal] }
    }
    public enum Phase: String, CaseIterable, Sendable { case arming = "ARMING", pausing = "PAUSING", waiting = "WAITING", ending = "ENDING" }
    static let LEAD_MS: Int64 = 120_000, PAUSE_MS: Int64 = 60_000, EARLY_MS: Int64 = 30_000, LATE_MS: Int64 = 90_000
    static let GIVE_UP_MS: Int64 = 5 * 60_000, STALE_MS: Int64 = 30_000, CLOCK_SLIP_MS: Int64 = 5_000
    public let beganWallMs: Int64, startWallMs: Int64
    private var onMs: Int64 = 0, lastReadingMs: Int64 = 0, resumeMs: Int64 = 0, lastNow: Int64 = 0, baseWall: Int64 = 0, baseMono: Int64 = 0
    private var pausedSeen = false, cancelRequestedFlag = false, endingFlag = false
    private var verdict: Outcome = .none
    /// What ended this test INTERRUPTED from its own readings, for report diagnostics; nil otherwise.
    private(set) var interruption: ChargeScheduleController.Interruption?

    /// The start is now + 2 min rounded up to a whole minute: enough lead for the arming writes and a pause.
    public static func start(_ now: Int64) -> Int64 { JavaMath.floorDiv(now + LEAD_MS + 59_999, 60_000) * 60_000 }
    public init(_ now: Int64) { beganWallMs = now; startWallMs = Self.start(now) }

    public func phase() -> Phase { endingFlag ? .ending : onMs == 0 ? .arming : pausedSeen ? .waiting : .pausing }
    public func paused() -> Bool { pausedSeen }
    public func outcome() -> Outcome { verdict }
    /// Resume minus start, whole seconds; nil until charging resumed.
    public func offsetSeconds() -> Int? { resumeMs == 0 ? nil : JavaMath.round(Double(resumeMs - startWallMs) / 1000) }
    func resumeWallMs() -> Int64 { resumeMs }
    func cancelRequested() -> Bool { cancelRequestedFlag }
    /// ON was confirmed: the pause window opens now.
    func armed(_ now: Int64) { if onMs == 0 { onMs = now; lastReadingMs = now } }
    func requestCancel() { cancelRequestedFlag = true }
    /// The verdict is in and its schedule-off cleanup is running.
    func ending() { endingFlag = true }

    /// One observation from the current connection; charging is nil without a fresh reading. mono is elapsed realtime (0
    /// when unknown); wall time drifting from it means the phone's clock changed.
    @discardableResult
    func observe(_ now: Int64, _ charging: Int?, _ soc: Double?, _ target: Double?) -> Outcome { observe(now, 0, charging, soc, target) }
    @discardableResult
    func observe(_ now: Int64, _ mono: Int64, _ charging: Int?, _ soc: Double?, _ target: Double?) -> Outcome {
        if verdict != .none || onMs == 0 { return verdict }
        // A phone clock changed mid-test would be blamed on the scooter's clock: end without a timing verdict.
        if now < beganWallMs || now < lastNow { return cut(.phoneClockChanged) }
        if mono > 0 {
            if baseMono == 0 { baseMono = mono; baseWall = now }
            else if abs(now - baseWall - (mono - baseMono)) > Self.CLOCK_SLIP_MS { return cut(.phoneClockChanged) }
        }
        lastNow = now
        if charging != nil { lastReadingMs = now }
        // The charger stops by itself at the limit, which would look like a pause that never resumes.
        if let soc, let target, soc.isFinite, target.isFinite, soc >= target { return end(.limitReached) }
        if !pausedSeen {
            if charging == 0 { pausedSeen = true }
            // A late first 0 still counts as a pause; only charging seen after the window proves there was none.
            else if charging == 1 && now >= onMs + Self.PAUSE_MS { return end(.noPause) }
        } else if charging == 1 {
            resumeMs = now
            return end(now < startWallMs - Self.EARLY_MS ? .resumedEarly : now <= startWallMs + Self.LATE_MS ? .passed : .resumedLate)
        }
        if now >= startWallMs + Self.GIVE_UP_MS { return pausedSeen ? end(.noResume) : cut(.readingsMissing) }
        if now - lastReadingMs > Self.STALE_MS { return cut(.readingsStale) }
        return .none
    }
    /// Ends without a verdict (cancel, interruption or an arming that failed); a verdict already in stays.
    @discardableResult
    func stop(_ reason: Outcome) -> Outcome { verdict != .none ? verdict : end(reason) }
    private func end(_ result: Outcome) -> Outcome { verdict = result; return result }
    private func cut(_ reason: ChargeScheduleController.Interruption) -> Outcome { interruption = reason; return end(.interrupted) }
}

/// Java's integer and rounding rules where Swift's differ.
enum JavaMath {
    static func floorDiv(_ a: Int64, _ b: Int64) -> Int64 { let q = a / b; return (a % b != 0 && ((a < 0) != (b < 0))) ? q - 1 : q }
    static func floorMod(_ a: Int64, _ b: Int64) -> Int64 { a - floorDiv(a, b) * b }
    /// Math.round (half up, toward positive infinity), as an int; finite input only.
    static func round(_ x: Double) -> Int { var f = x.rounded(.down); if x - f >= 0.5 { f += 1 }; return Int(f) }
    /// Double.equals: NaN equals NaN, and 0.0 differs from -0.0.
    static func boxedEquals(_ a: Double, _ b: Double?) -> Bool {
        guard let b else { return false }
        if a.isNaN && b.isNaN { return true }
        return a.bitPattern == b.bitPattern
    }
}
