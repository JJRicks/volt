// Port of ChargerDetection.java: the UT5 MAX's two chargers inferred from battery-side power, bounded by what each can
// physically deliver (fast: over 150 W and at least 2.8 A; stock: 65-135 W, 1.4-2.5 A, at most 85%), each sustained
// for three frames over four seconds. Not a decoded charger ID. Session-local; nothing is persisted.
import Foundation

public final class ChargerDetection {
    public static let MAX_CONTINUITY_GAP_MS: Int64 = 15000, RETAIN_MS: Int64 = 120000
    public static let MIN_EVIDENCE_MS: Int64 = 4000
    public static let MIN_EVIDENCE_FRAMES = 3
    static let OVERLAP_SOC = 96.0

    private var profile: String?
    private var selected: ChargeSessionStore.Charger?, candidate: ChargeSessionStore.Charger?
    private var lastFrame: Int64 = 0, lastNow: Int64 = 0, lastValid: Int64 = 0, candidateStarted: Int64 = 0, contraryStarted: Int64 = 0
    private var candidateFrames = 0, contraryFrames = 0
    private var relinked = false
    private var lastSoc = Double.nan

    public init() {}

    /// Whether detection knows this model's chargers (the UT5 MAX's two); on any other model it never settles.
    public static func supports(_ productId: Int) -> Bool { productId == Ut5MaxStockChargeReference.PRODUCT_ID }

    public func reset() {
        profile = nil; selected = nil
        lastFrame = 0; lastNow = 0; lastValid = 0
        lastSoc = .nan; relinked = false
        clearCandidate(); clearContrary()
    }

    /// The link dropped; the charger may have been swapped before the next usable frame.
    public func disconnected() { relinked = true }

    /// Nil unless this profile's charge produced confident evidence within RETAIN_MS.
    public func selected(_ profile: String?, _ nowMs: Int64) -> ChargeSessionStore.Charger? {
        guard let selected, let profile, profile == self.profile, nowMs >= lastValid, nowMs - lastValid <= Self.RETAIN_MS else { return nil }
        return selected
    }

    /// One reading (see the Java). Nil readings mark an unusable frame.
    @discardableResult
    public func observe(_ profile: String?, _ productId: Int, _ charging: Bool, _ soc: Double?, _ volts: Double?, _ amps: Double?,
                        _ frameMs: Int64, _ nowMs: Int64) -> ChargeSessionStore.Charger? {
        guard let profile, !profile.isEmpty, nowMs > 0 else { return nil }
        let supported = Self.supports(productId)
        if !supported || !charging || profile != self.profile || nowMs < lastNow
            || lastValid > 0 && nowMs - lastValid > Self.RETAIN_MS
            || Self.between(soc, 0, 100) && soc! <= lastSoc - 1 { reset() }
        if !supported || !charging { return nil }
        self.profile = profile
        lastNow = nowMs
        guard Self.between(soc, 0, 100), Self.between(volts, 35, 60), let amps, amps.isFinite,
              abs(amps) > 0, abs(amps) <= 12, volts! * abs(amps) <= 650,
              frameMs > 0, frameMs <= nowMs, frameMs >= lastFrame else {
            clearCandidate(); clearContrary(); return selected
        }
        let soc = soc!, volts = volts!
        if frameMs == lastFrame { return selected }
        if lastFrame > 0 && frameMs - lastFrame > Self.MAX_CONTINUITY_GAP_MS { clearCandidate(); clearContrary() }
        lastFrame = frameMs
        lastValid = nowMs
        lastSoc = soc

        let current = abs(amps), watts = volts * current
        let evidence = Self.evidence(soc, current, watts)
        if evidence == nil || evidence == selected { clearCandidate() }
        else if candidate != evidence { candidate = evidence; candidateStarted = frameMs; candidateFrames = 1 }
        else { candidateFrames = min(Self.MIN_EVIDENCE_FRAMES, candidateFrames + 1) }
        if relinked {
            relinked = false
            if soc >= Self.OVERLAP_SOC ? evidence != selected
                : soc > 85 && selected == .highSpeed && !Self.incompatible(.stock, soc, current, watts) { selected = nil; clearContrary() }
        }
        if let family = selected {
            if !Self.incompatible(family, soc, current, watts) { clearContrary(); return selected }
            if contraryFrames == 0 { contraryStarted = frameMs }
            contraryFrames = min(Self.MIN_EVIDENCE_FRAMES, contraryFrames + 1)
            if contraryFrames < Self.MIN_EVIDENCE_FRAMES || frameMs - contraryStarted < Self.MIN_EVIDENCE_MS { return selected }
            selected = nil
            clearContrary()
        }
        if candidate != nil && candidateFrames >= Self.MIN_EVIDENCE_FRAMES && frameMs - candidateStarted >= Self.MIN_EVIDENCE_MS {
            selected = candidate
            clearCandidate()
        }
        return selected
    }

    static func evidence(_ soc: Double, _ current: Double, _ watts: Double) -> ChargeSessionStore.Charger? {
        if watts > 150 && current >= 2.8 { return .highSpeed }
        if soc <= 85 && watts >= 65 && watts <= 135 && current >= 1.4 && current <= 2.5 { return .stock }
        return nil
    }

    /// A stock charger cannot reach fast power; a fast one is not in low bulk before its taper.
    static func incompatible(_ family: ChargeSessionStore.Charger, _ soc: Double, _ current: Double, _ watts: Double) -> Bool {
        family == .stock ? watts > 135 || current > 2.5 : soc <= 85 && (watts <= 150 || current < 2.8)
    }

    private func clearCandidate() { candidate = nil; candidateStarted = 0; candidateFrames = 0 }
    private func clearContrary() { contraryStarted = 0; contraryFrames = 0 }
    static func between(_ value: Double?, _ low: Double, _ high: Double) -> Bool {
        guard let value else { return false }
        return value.isFinite && value >= low && value <= high
    }
}
