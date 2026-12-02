// Port of LearnedChargerMatch.java (match-v1): Automatic's charger family from this scooter's own learned curves, for
// charges ChargerDetection cannot place. Remembered with ChargerDetection's rules; nothing is persisted. Uses log
// (closer's power ratios).
import Foundation

public final class LearnedChargerMatch {
    public static let SETTLE_SOC = 90.0
    public static let CLEAR_BAND = 0.15
    static let CLOSER_FACTOR = 0.5
    static let DISTINCT_CURVES = 1.25

    private var profile: String?
    private var selected: ChargeSessionStore.Charger?, candidate: ChargeSessionStore.Charger?
    private var lastFrame: Int64 = 0, lastNow: Int64 = 0, lastValid: Int64 = 0, candidateStarted: Int64 = 0, contraryStarted: Int64 = 0
    private var candidateFrames = 0, contraryFrames = 0
    private var relinked = false
    private var lastSoc = Double.nan

    public init() {}

    public func reset() {
        profile = nil; selected = nil
        lastFrame = 0; lastNow = 0; lastValid = 0
        lastSoc = .nan; relinked = false
        clearCandidate(); clearContrary()
    }

    public func disconnected() { relinked = true }

    public func selected(_ profile: String?, _ nowMs: Int64) -> ChargeSessionStore.Charger? {
        guard let selected, let profile, profile == self.profile, nowMs >= lastValid, nowMs - lastValid <= ChargerDetection.RETAIN_MS else { return nil }
        return selected
    }

    /// One reading against this profile's learned curves (nil: none saved). Returns the settled family or nil.
    @discardableResult
    public func observe(_ profile: String?, _ charging: Bool, _ soc: Double?, _ volts: Double?, _ amps: Double?,
                        _ frameMs: Int64, _ nowMs: Int64, _ stock: ChargeSessionStore.Curve?, _ fast: ChargeSessionStore.Curve?) -> ChargeSessionStore.Charger? {
        guard let profile, !profile.isEmpty, nowMs > 0 else { return nil }
        if !charging || profile != self.profile || nowMs < lastNow
            || lastValid > 0 && nowMs - lastValid > ChargerDetection.RETAIN_MS
            || ChargerDetection.between(soc, 0, 100) && soc! <= lastSoc - 1 { reset() }
        if !charging { return nil }
        self.profile = profile
        lastNow = nowMs
        guard ChargerDetection.between(soc, 0, 100), ChargerDetection.between(volts, 10, 120), let amps, amps.isFinite,
              abs(amps) > 0, abs(amps) <= 40, frameMs > 0, frameMs <= nowMs, frameMs >= lastFrame else {
            clearCandidate(); clearContrary(); return selected
        }
        let soc = soc!, volts = volts!
        if frameMs == lastFrame { return selected }
        if lastFrame > 0 && frameMs - lastFrame > ChargerDetection.MAX_CONTINUITY_GAP_MS { clearCandidate(); clearContrary() }
        lastFrame = frameMs
        lastValid = nowMs
        lastSoc = soc

        let watts = volts * abs(amps)
        let evidence = Self.evidence(soc, watts, stock, fast)
        if evidence == nil || evidence == selected { clearCandidate() }
        else if candidate != evidence { candidate = evidence; candidateStarted = frameMs; candidateFrames = 1 }
        else { candidateFrames = min(ChargerDetection.MIN_EVIDENCE_FRAMES, candidateFrames + 1) }
        let own = selected == .stock ? stock : fast
        let differs = selected != nil && (own == nil || own!.familyPowerMatch(soc, watts) == .different)
        if relinked && selected != nil && (differs || soc >= Self.SETTLE_SOC && evidence != selected) { selected = nil; clearContrary() }
        relinked = false
        if selected != nil {
            let contrary = soc < Self.SETTLE_SOC && (differs || evidence != nil && evidence != selected)
            if !contrary { clearContrary(); return selected }
            if contraryFrames == 0 { contraryStarted = frameMs }
            contraryFrames = min(ChargerDetection.MIN_EVIDENCE_FRAMES, contraryFrames + 1)
            if contraryFrames < ChargerDetection.MIN_EVIDENCE_FRAMES || frameMs - contraryStarted < ChargerDetection.MIN_EVIDENCE_MS { return selected }
            selected = nil
            clearContrary()
        }
        if candidate != nil && candidateFrames >= ChargerDetection.MIN_EVIDENCE_FRAMES
            && frameMs - candidateStarted >= ChargerDetection.MIN_EVIDENCE_MS {
            selected = candidate
            clearCandidate()
        }
        return selected
    }

    /// The family one frame names, or nil (see the Java's class comment).
    static func evidence(_ soc: Double, _ watts: Double, _ stock: ChargeSessionStore.Curve?, _ fast: ChargeSessionStore.Curve?) -> ChargeSessionStore.Charger? {
        let s = stock?.familyWatts(soc), f = fast?.familyWatts(soc)
        let stockMatch = s != nil && stock!.familyPowerMatch(soc, watts) == .match
        let fastMatch = f != nil && fast!.familyPowerMatch(soc, watts) == .match
        if soc >= SETTLE_SOC {
            if stockMatch && !fastMatch && f != nil && within(watts, s!, CLEAR_BAND) { return .stock }
            if fastMatch && !stockMatch && s != nil && within(watts, f!, CLEAR_BAND) { return .highSpeed }
            return nil
        }
        if stockMatch && fastMatch { return closer(watts, s!, f!) }
        return stockMatch ? .stock : fastMatch ? .highSpeed : nil
    }

    /// Both curves match: the clearly closer family, or nil when the curves are too alike or the power sits between.
    static func closer(_ watts: Double, _ stockWatts: Double, _ fastWatts: Double) -> ChargeSessionStore.Charger? {
        if chMax(stockWatts, fastWatts) < chMin(stockWatts, fastWatts) * DISTINCT_CURVES { return nil }
        let toStock = abs(log(watts / stockWatts)), toFast = abs(log(watts / fastWatts))
        if toStock <= toFast * CLOSER_FACTOR { return .stock }
        if toFast <= toStock * CLOSER_FACTOR { return .highSpeed }
        return nil
    }

    private static func within(_ watts: Double, _ saved: Double, _ band: Double) -> Bool {
        watts >= saved * (1 - band) && watts <= saved * (1 + band)
    }
    private func clearCandidate() { candidate = nil; candidateStarted = 0; candidateFrames = 0 }
    private func clearContrary() { contraryStarted = 0; contraryFrames = 0 }
}
