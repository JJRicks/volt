// Port of ChargeMeasureWindow.java (Charge done by's bounded measuring step before its one-shot arming) and of
// ChargeTimeReadings.java's reading choice (which time the charging tile shows). The tile's gestures and animation
// (ChargeTimeReadings.Switch, Touch, the fades) are UI and are not ported.
import Foundation

public final class ChargeMeasureWindow {
    /// Ten minutes of inference plus two 30 s samples of slack; shorter waits are not worth it.
    public static let MAX_MS: Int64 = 12 * 60_000, MIN_USEFUL_MS: Int64 = 3 * 60_000
    public enum Step: String, Sendable { case wait = "WAIT", arm = "ARM", notSet = "NOT_SET" }
    /// Why the window ended without arming (charging_measure_*).
    public enum Reason: String, Sendable {
        case scooterChanged = "charging_measure_scooter_changed", clockChanged = "charging_measure_clock_changed"
        case chargingStopped = "charging_measure_charging_stopped", readingsStopped = "charging_measure_readings_stopped"
        case disconnected = "charging_measure_disconnected"

        /// The Android app's English.
        public var english: String {
            switch self {
            case .scooterChanged: return "The selected scooter changed while measuring"
            case .clockChanged: return "The phone clock changed while measuring"
            case .chargingStopped: return "Charging stopped before the schedule was set"
            case .readingsStopped: return "Charging readings stopped while measuring"
            case .disconnected: return "The scooter disconnected while measuring"
            }
        }
    }
    public struct Decision: Equatable, Sendable {
        public let step: Step
        /// ARM: true when the charge's age is known; false for the cautious fresh-charge plan.
        public let measured: Bool
        /// Why nothing was armed (NOT_SET); nil otherwise.
        public let message: Reason?
        public var reason: String? { message?.english }
    }
    static let WAIT = Decision(step: .wait, measured: false, message: nil)

    public private(set) var profile = ""
    public private(set) var minute = 0
    private var startedMono: Int64 = 0, deadlineMono: Int64 = 0
    private var isActive = false, isArming = false

    public init() {}

    /// Measuring helps only when the cautious start leaves room for it.
    public static func useful(_ nowWall: Int64, _ cautiousStartWall: Int64) -> Bool { cautiousStartWall &- nowWall >= MIN_USEFUL_MS }

    public func active() -> Bool { isActive }
    /// Arming was requested and its scooter writes are still in flight.
    public func arming() -> Bool { isActive && isArming }
    public func remainingMs(_ nowMono: Int64) -> Int64 { isActive ? max(0, deadlineMono &- nowMono) : 0 }

    /// The deadline is the earlier of the bounded window and the cautious plan's own start. False where Java throws.
    @discardableResult
    public func start(_ profile: String?, _ minute: Int, _ nowMono: Int64, _ nowWall: Int64, _ cautiousStartWall: Int64) -> Bool {
        guard let profile, !profile.isEmpty, minute >= 0, minute < 1440, nowMono > 0, Self.useful(nowWall, cautiousStartWall) else { return false }
        self.profile = profile; self.minute = minute; startedMono = nowMono
        deadlineMono = nowMono &+ min(Self.MAX_MS, cautiousStartWall &- nowWall)
        isActive = true; isArming = false
        return true
    }

    public func evaluate(_ nowMono: Int64, _ selectedProfile: String?, _ ready: Bool, _ charging: Int?, _ ageKnown: Bool) -> Decision {
        evaluate(nowMono, selectedProfile, ready, ready, charging, ageKnown)
    }

    /// linked: the same live connection; ready: the scooter can take a write now (ready implies linked).
    public func evaluate(_ nowMono: Int64, _ selectedProfile: String?, _ linked: Bool, _ ready: Bool, _ charging: Int?, _ ageKnown: Bool) -> Decision {
        if !isActive || isArming { return Self.WAIT }
        let alive = linked || ready
        if profile != selectedProfile { return Decision(step: .notSet, measured: false, message: .scooterChanged) }
        if nowMono < startedMono { return Decision(step: .notSet, measured: false, message: .clockChanged) }
        if alive && charging == 0 { return Decision(step: .notSet, measured: false, message: .chargingStopped) }
        let charge = alive && charging == 1
        if charge && !ready { return Self.WAIT }
        if charge && ageKnown { return Decision(step: .arm, measured: true, message: nil) }
        if nowMono < deadlineMono { return Self.WAIT }
        return charge ? Decision(step: .arm, measured: false, message: nil)
            : Decision(step: .notSet, measured: false, message: alive ? .readingsStopped : .disconnected)
    }

    /// A new finish time: keep the bound, and end no later than the new cautious start.
    public func retarget(_ minute: Int, _ nowMono: Int64, _ nowWall: Int64, _ cautiousStartWall: Int64) {
        if !isActive || isArming || minute < 0 || minute >= 1440 { return }
        self.minute = minute
        deadlineMono = min(deadlineMono, nowMono &+ max(0, cautiousStartWall &- nowWall))
    }

    /// Owner's "Schedule now": arm at once with whatever the charge's age is known to be.
    public func arm() { if isActive { isArming = true } }
    public func finish() { isActive = false; isArming = false; profile = ""; startedMono = 0; deadlineMono = 0 }
}

/// ChargeTimeReadings.java's choice of reading for the charging view's one time tile (owner's design, Nov 12 2026).
public enum ChargeTimeReadings {
    public static let LIMIT = 0, FULL = 1
    public static let NO_LIMIT = 0, SCOOTER_LIMIT = 1, ALERT_LEVEL = 2
    public static let KEY = "charge_time_reading_"
    public static let FULL_CHOICE = "full", LIMIT_CHOICE = "limit"

    /// The scooter's own limit wins; the alert counts only while its countdown is live.
    public static func limitSource(_ scooterTarget: Double?, _ alertCountdown: Bool) -> Int {
        if let t = scooterTarget, !t.isNaN, t > 0, t < 100 { return SCOOTER_LIMIT }
        return alertCountdown ? ALERT_LEVEL : NO_LIMIT
    }
    /// The same, with the model's evidence: a model that offers charge alerts has no native charge limit.
    public static func limitSource(_ scooterTarget: Double?, _ alertsOffered: Bool, _ alertCountdown: Bool) -> Int {
        limitSource(alertsOffered ? nil : scooterTarget, alertCountdown)
    }
    public static func two(_ limitSource: Int) -> Bool { limitSource == SCOOTER_LIMIT || limitSource == ALERT_LEVEL }
    /// The cutoff the one reading is named for.
    public static func oneReadingTarget(_ estimateTarget: Double?, _ limitSource: Int) -> Double? {
        if limitSource == NO_LIMIT, let t = estimateTarget, !t.isNaN, t < 100 { return 100 }
        return estimateTarget
    }
    /// The cutoff a time is named for: a model with no charge limit at all charges to 100%.
    public static func namedTarget(_ estimateTarget: Double?, _ noChargeLimit: Bool) -> Double? {
        estimateTarget == nil && noChargeLimit ? 100 : estimateTarget
    }
    /// A missing, old or damaged value is the default: the limit reading.
    public static func preferred(_ stored: String?) -> Int { stored == FULL_CHOICE ? FULL : LIMIT }
    public static func encode(_ reading: Int) -> String { reading == FULL ? FULL_CHOICE : LIMIT_CHOICE }
    /// With one reading the tile shows the time to 100% and the choice waits.
    public static func shown(_ two: Bool, _ preferred: Int) -> Int { two && preferred == FULL ? FULL : two ? LIMIT : FULL }
    public static func other(_ reading: Int) -> Int { reading == FULL ? LIMIT : FULL }
    /// Profiles only: a dashboard with no scooter keeps its choice in memory.
    public static func key(_ profileId: String?) -> String? {
        guard let profileId, !profileId.isEmpty, profileId != "unconfigured" else { return nil }
        return KEY + profileId
    }
}
