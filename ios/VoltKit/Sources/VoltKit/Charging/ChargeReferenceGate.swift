// Port of ChargeReferenceGate.java: runtime-only tolerance for short power fluctuations in either UT5 MAX reference.
// Never caches readings or an ETA. The context names the charger family, so grace never crosses families.
import Foundation

public final class ChargeReferenceGate {
    private var scope: String?
    private var lastFrame: Int64 = 0, lastNow: Int64 = 0, outsideSince: Int64 = 0
    private var outsideFrames = 0
    private var applied = false

    public init() {}

    /// The standard charger's family (Java's five-argument accepts).
    public func accepts(_ context: String?, _ soc: Double, _ watts: Double, _ frameMs: Int64, _ nowMs: Int64) -> Bool {
        accepts(context, .stock, soc, watts, frameMs, nowMs)
    }

    /// Enter at the reference's 15% tolerance; once admitted, at most two distinct frames within 20%, under 15 s.
    public func accepts(_ context: String?, _ family: ChargeSessionStore.Charger, _ soc: Double, _ watts: Double,
                        _ frameMs: Int64, _ nowMs: Int64) -> Bool {
        guard let context, !context.isEmpty, frameMs > 0, nowMs > 0 else { reset(); return false }
        if context != scope || frameMs < lastFrame || nowMs < lastNow { reset() }
        let newFrame = frameMs != lastFrame
        scope = context; lastFrame = frameMs; lastNow = nowMs
        if Self.compatible(family, soc, watts, 0.15) {
            applied = true; outsideFrames = 0; outsideSince = 0; return true
        }
        if !applied || !Self.compatible(family, soc, watts, 0.20) {
            applied = false; outsideFrames = 0; outsideSince = 0; return false
        }
        if outsideFrames == 0 { outsideSince = nowMs; outsideFrames = 1 }
        else if newFrame { outsideFrames += 1 }
        if outsideFrames >= 3 || nowMs - outsideSince >= 15000 {
            applied = false; outsideFrames = 0; outsideSince = 0; return false
        }
        return true
    }

    static func compatible(_ family: ChargeSessionStore.Charger, _ soc: Double, _ watts: Double, _ tolerance: Double) -> Bool {
        family == .highSpeed
            ? Ut5MaxFastChargeReference.powerCompatible(soc, watts, tolerance)
            : Ut5MaxStockChargeReference.powerCompatible(soc, watts, tolerance)
    }

    public func reset() {
        scope = nil; lastFrame = 0; lastNow = 0; outsideSince = 0; outsideFrames = 0; applied = false
    }
}
