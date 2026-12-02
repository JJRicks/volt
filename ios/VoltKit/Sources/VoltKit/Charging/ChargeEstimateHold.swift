// Port of ChargeEstimateHold.java: "Estimating time left" first. Right after plug-in a UT5 MAX charge's time is held
// until its charger is known and (on the fast charger) the bulk current has started, plus a settling minute on a charge
// Volt saw begin; never longer than MAX_HOLD_MS. Display and planning only; recordings keep the computed estimate.
import Foundation

public final class ChargeEstimateHold {
    public static let FAST_BULK_A = FastChargeTaper.MIN_BULK_AMPS
    static let CV_EDGE_V = ChargeSlowdown.CV_EDGE_V
    public static let SETTLE_MS: Int64 = 60_000
    public static let MAX_HOLD_MS: Int64 = 3 * 60_000
    static let START_GRACE_MS = ChargeProgressTracker.START_GRACE_MS
    static let MAX_SILENCE_MS = ChargeProgressTracker.MAX_SILENCE_MS

    private var profile: String?
    private var active = false, startObserved = false, released = false
    private var firstSeen: Int64 = 0, lastSeen: Int64 = 0, lastNotCharging: Int64 = 0, readyAt: Int64 = 0
    private var readyCharger: ChargeSessionStore.Charger?
    private var readyChosen = false

    public init() {}

    /// Whether this model's estimate is held at plug-in: the models whose charger Volt identifies.
    public static func applies(_ productId: Int) -> Bool { ChargerDetection.supports(productId) }

    /// Whether a fresh paired reading shows a charge whose time can be shown.
    public static func ready(_ charger: ChargeSessionStore.Charger?, _ volts: Double, _ amps: Double) -> Bool {
        guard let charger, volts.isFinite, amps.isFinite else { return false }
        if charger != .highSpeed { return true }
        let current = abs(amps)
        return current >= FAST_BULK_A || volts + FastChargeTaper.CV_DROP * current >= CV_EDGE_V
    }

    /// The charger the hold takes as in effect: a running recording's DETECTED label stands only while detection names one.
    public static func inEffect(_ charger: ChargeSessionStore.Charger?, _ recordingSource: ChargeSessionStore.LabelSource?,
                                _ detected: ChargeSessionStore.Charger?) -> ChargeSessionStore.Charger? {
        recordingSource == .detected ? detected : charger
    }

    /// Whether inEffect's charger is an explicit choice: a DETECTED recording label is detection's, not one.
    public static func chosen(_ chosen: Bool, _ recordingSource: ChargeSessionStore.LabelSource?) -> Bool {
        chosen && recordingSource != .detected
    }

    public func reset() { profile = nil; lastNotCharging = 0; clearCharge() }

    /// One reading whose electrical values (if any) were taken now.
    public func observe(_ profile: String?, _ productId: Int, _ charging: Bool?, _ charger: ChargeSessionStore.Charger?,
                        _ volts: Double?, _ amps: Double?, _ nowMs: Int64) {
        observe(profile, productId, charging, charger, false, volts, amps, nowMs, nowMs)
    }

    public func observe(_ profile: String?, _ productId: Int, _ charging: Bool?, _ charger: ChargeSessionStore.Charger?,
                        _ volts: Double?, _ amps: Double?, _ sampleMs: Int64, _ nowMs: Int64) {
        observe(profile, productId, charging, charger, false, volts, amps, sampleMs, nowMs)
    }

    /// One reading; chosen says the charger in effect is an explicit choice rather than detection's.
    public func observe(_ profile: String?, _ productId: Int, _ charging: Bool?, _ charger: ChargeSessionStore.Charger?, _ chosen: Bool,
                        _ volts: Double?, _ amps: Double?, _ sampleMs: Int64, _ nowMs: Int64) {
        guard let profile, !profile.isEmpty, let charging, nowMs > 0 else { return }
        if profile != self.profile { reset(); self.profile = profile }
        if !Self.applies(productId) { clearCharge(); return }
        if !charging { lastNotCharging = nowMs; clearCharge(); return }
        if active && (nowMs < lastSeen || nowMs - lastSeen > Self.MAX_SILENCE_MS) { clearCharge() }
        if !active {
            active = true; firstSeen = nowMs
            startObserved = lastNotCharging > 0 && nowMs - lastNotCharging <= Self.START_GRACE_MS
        }
        lastSeen = nowMs
        if let ready = readyCharger, charger != ready && (charger != nil || readyChosen) {
            readyAt = 0; readyCharger = nil; readyChosen = false; released = false
        }
        if released || readyAt > 0 { return }
        let thisCharge = lastNotCharging <= 0 || sampleMs > lastNotCharging
        if thisCharge, let volts, let amps, Self.ready(charger, volts, amps) { readyAt = nowMs; readyCharger = charger; readyChosen = chosen }
    }

    /// Whether this profile's charge shows "Estimating time left" now instead of a time.
    public func holding(_ profile: String?, _ nowMs: Int64) -> Bool {
        guard active, !released, let profile, profile == self.profile, nowMs >= firstSeen else { return false }
        if nowMs - firstSeen >= Self.MAX_HOLD_MS { released = true; return false }
        if readyAt <= 0 { return true }
        if !startObserved || nowMs - readyAt >= Self.SETTLE_MS { released = true; return false }
        return true
    }

    private func clearCharge() {
        active = false; startObserved = false; released = false; firstSeen = 0; lastSeen = 0; readyAt = 0; readyCharger = nil; readyChosen = false
    }
}
