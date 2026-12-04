// Port of ChargeProgressTracker.java: session-local charge age for one profile's charge, and for FinishAllowance the
// level clock, the held peak current and the time the current has stayed under the fade's start. Nothing is persisted.
import Foundation

public final class ChargeProgressTracker {
    public static let START_GRACE_MS: Int64 = 5 * 60_000, MAX_SILENCE_MS: Int64 = 30 * 60_000, SPACING_MS: Int64 = 30_000
    public static let FRAME_GAP_MS: Int64 = 60_000
    public static let RECONNECT_STRONGER = 1.10
    static let CAPACITY = 120

    /// Immutable view for one estimate.
    public struct Progress: Sendable {
        public let ageMinutes, startSoc: Double
        public let startObserved, ageInferred: Bool
        /// Minutes since this charge reached its highest level, while the percent reads that level; NaN below it.
        public let levelMinutes: Double
        /// The charge's held peak current in amperes, or NaN before three new frames.
        public let peakAmps: Double
        /// Minutes the current has stayed under FinishAllowance.FADE_START of the peak; NaN without a peak.
        public let lowMinutes: Double

        public init(_ ageMinutes: Double, _ startSoc: Double, _ startObserved: Bool, _ ageInferred: Bool,
                    _ levelMinutes: Double = .nan, _ peakAmps: Double = .nan, _ lowMinutes: Double = .nan) {
            self.ageMinutes = ageMinutes; self.startSoc = startSoc; self.startObserved = startObserved; self.ageInferred = ageInferred
            self.levelMinutes = levelMinutes; self.peakAmps = peakAmps; self.lowMinutes = lowMinutes
        }
    }

    private var profile: String?
    private var active = false, startObserved = false
    private var firstSeen: Int64 = 0, lastSeen: Int64 = 0, lastNotCharging: Int64 = 0, lastSample: Int64 = 0
    private var spacing: Int64 = ChargeProgressTracker.SPACING_MS
    private var startSoc = Double.nan, lastSoc = Double.nan
    private var topSoc = Double.nan
    private var topSince: Int64 = 0, lastFrame: Int64 = 0, lowMs: Int64 = 0
    private var reconnecting = false
    private var lastAmps = Double.nan, beforeAmps = Double.nan, peakAmps = Double.nan
    private var minutes = [Double](repeating: 0, count: ChargeProgressTracker.CAPACITY)
    private var amps = [Double](repeating: 0, count: ChargeProgressTracker.CAPACITY)
    private var count = 0 { didSet { inferred = nil } }
    /// inferStartAge over the samples as they stand: it reads only minutes, amps and count, and every estimate asks for
    /// it, so it's kept until a sample is added, thinned or cleared (each of those sets count). Dec 3 2026: 9% of the app
    /// tests' main thread.
    private var inferred: Double?

    public init() {}

    public func reset() { profile = nil; lastNotCharging = 0; clearSession() }

    /// Every call a new frame (frameMs = nowMs).
    public func observe(_ profile: String?, _ charging: Bool?, _ soc: Double?, _ amps: Double?, _ nowMs: Int64) {
        observe(profile, charging, soc, amps, nowMs, nowMs)
    }

    /// frameMs is the current reading's own frame time (0 for none).
    public func observe(_ profile: String?, _ charging: Bool?, _ soc: Double?, _ amps: Double?, _ frameMs: Int64, _ nowMs: Int64) {
        guard let profile, !profile.isEmpty, nowMs > 0, let charging else { return }
        if profile != self.profile { reset(); self.profile = profile }
        if active && nowMs < lastSeen { clearSession() }
        if !charging { lastNotCharging = nowMs; clearSession(); return }
        if active && (nowMs - lastSeen > Self.MAX_SILENCE_MS || Self.valid(soc, 0, 100) && lastSoc.isFinite && soc! < lastSoc - 1) {
            clearSession()
        }
        if !active {
            active = true; firstSeen = nowMs; lastSample = 0
            startObserved = lastNotCharging > 0 && nowMs - lastNotCharging <= Self.START_GRACE_MS
        }
        lastSeen = nowMs
        if Self.valid(soc, 0, 100), let soc {
            if !startSoc.isFinite { startSoc = soc }
            if !topSoc.isFinite || soc > topSoc { topSince = nowMs; topSoc = soc }
            lastSoc = soc
        }
        if let amps, amps.isFinite, frameMs > 0, frameMs > lastFrame {
            let now = abs(amps)
            let gap = lastFrame > 0 ? frameMs - lastFrame : 0
            var covered = lastFrame > 0 && gap <= Self.FRAME_GAP_MS
            if reconnecting {
                reconnecting = false
                if peakAmps.isFinite && now > peakAmps * Self.RECONNECT_STRONGER { forgetPeak(); covered = false }
            }
            lastFrame = frameMs
            if beforeAmps.isFinite {
                let held = chMin(now, chMin(lastAmps, beforeAmps))
                if !peakAmps.isFinite || held > peakAmps { peakAmps = held; lowMs = 0 }
            }
            beforeAmps = lastAmps; lastAmps = now
            if peakAmps.isFinite {
                if now >= peakAmps * FinishAllowance.FADE_START { lowMs = 0 }
                else if covered { lowMs += gap }
            }
        }
        if !startObserved, let amps, amps.isFinite, abs(amps) > 0, count == 0 || nowMs - lastSample >= spacing {
            if count == Self.CAPACITY { compact() }
            minutes[count] = Double(nowMs - firstSeen) / 60000
            self.amps[count] = abs(amps)
            count += 1
            lastSample = nowMs
        }
    }

    /// Nil without an active charge for this profile.
    public func progress(_ profile: String?, _ nowMs: Int64) -> Progress? {
        guard active, let profile, profile == self.profile, nowMs >= firstSeen else { return nil }
        let watched = Double(nowMs - firstSeen) / 60000
        let level = topSince > 0 && lastSoc == topSoc && nowMs >= topSince ? Double(nowMs - topSince) / 60000 : Double.nan
        let sinceFull = !peakAmps.isFinite ? Double.nan : Double(lowMs) / 60000
        if startObserved { return Progress(watched, startSoc, true, false, level, peakAmps, sinceFull) }
        let infer = watched >= Ut5MaxStockPackModel.AGE_INFERENCE_MINUTES && count >= 2
        let before = infer ? inferredStartAge() : 0
        return Progress(before + watched, startSoc, false, infer, level, peakAmps, sinceFull)
    }

    private func inferredStartAge() -> Double {
        if let inferred { return inferred }
        let made = Ut5MaxStockPackModel.inferStartAge(minutes, amps, count)
        inferred = made
        return made
    }

    private func compact() {
        var kept = 0
        var i = 0
        while i < count { minutes[kept] = minutes[i]; amps[kept] = amps[i]; kept += 1; i += 2 }
        count = kept; spacing *= 2
    }

    private func clearSession() {
        active = false; startObserved = false; firstSeen = 0; lastSeen = 0; lastSample = 0; spacing = Self.SPACING_MS
        startSoc = .nan; lastSoc = .nan; count = 0
        topSince = 0; topSoc = .nan; forgetPeak()
    }

    /// The link was lost: everything is kept; the first current frame after it decides whether the peak starts again.
    public func linkLost() { if active { reconnecting = true } }

    /// This profile's charge was seen ending where observe is not called (a background status).
    public func chargeEnded(_ profile: String?, _ nowMs: Int64) {
        guard let profile, !profile.isEmpty, nowMs > 0 else { return }
        if profile != self.profile { reset(); self.profile = profile }
        lastNotCharging = nowMs; clearSession()
    }

    private func forgetPeak() {
        lastAmps = .nan; beforeAmps = .nan; peakAmps = .nan; lastFrame = 0; lowMs = 0; reconnecting = false
    }

    private static func valid(_ value: Double?, _ low: Double, _ high: Double) -> Bool {
        guard let value else { return false }
        return value.isFinite && value >= low && value <= high
    }
}
