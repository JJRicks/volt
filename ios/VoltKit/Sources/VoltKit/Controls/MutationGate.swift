// The single admission rule for every scooter write. Ported from Volt's MutationGate.java. The session asks check()
// before queueing a change and again just before sending it, and asks mayTransmit() for every frame at the transport
// boundary, so a path that skips check() fails closed. Pure; it builds no frames.
// Parity: ios/Parity/controls-v1.json ("gate", "transmit").
//
// Kinds ported: SET (the lock and settings), CHARGE_START and CLOCK. Not ported, deliberately: the PIN kinds (PIN_SET,
// PIN_ENABLE, PIN_READ), BOND, PROXIMITY and RELEASE. The iPhone has no path that could send those frames.

public enum MutationGate {
    public enum Kind: String, CaseIterable, Sendable { case set = "SET", chargeStart = "CHARGE_START", clock = "CLOCK" }
    /// EXPERIMENTAL: a change from Experimental controls, admitted only through the experimental rule (Lab variants).
    /// AUTOMATIC_KEEP_ON: "Keep the scooter on while charging" raising or restoring the lock duration.
    public enum Origin: String, CaseIterable, Sendable {
        case user = "USER", automaticRangeFollow = "AUTOMATIC_RANGE_FOLLOW", guidedTest = "GUIDED_TEST", guidedRestore = "GUIDED_RESTORE"
        case experimental = "EXPERIMENTAL", automaticKeepOn = "AUTOMATIC_KEEP_ON"
    }

    public struct Request: Equatable, Sendable, CustomStringConvertible {
        public let kind: Kind
        public let feature: String
        public let value: Int
        public let origin: Origin
        public init(_ kind: Kind, _ feature: String, _ value: Int, _ origin: Origin = .user) {
            self.kind = kind; self.origin = origin; self.value = value; self.feature = MutationGate.feature(kind, feature)
        }
        public var description: String { "\(kind.rawValue) \(feature)=\(value) \(origin.rawValue)" }
    }

    /// Kind → control: CHARGE_START "charge_start", CLOCK "clock_sync".
    static func feature(_ kind: Kind, _ key: String) -> String {
        switch kind {
        case .chargeStart: return "charge_start"
        case .clock: return "clock_sync"
        case .set: return key
        }
    }

    public static func check(_ r: Request, _ d: DeviceDescriptor?, _ s: StatusFields?, _ rt: CapabilityResolver.Runtime?) -> CapabilityResolver.Decision {
        if r.origin == .guidedTest || r.origin == .guidedRestore { return guided(r, d, s, rt) }
        if r.origin == .experimental { return experimental(r, d, s, rt) }
        var decision: CapabilityResolver.Decision
        switch r.kind {
        case .set:
            decision = CapabilityResolver.admit(r.feature, r.value, d, s, rt)
            // PIN, time, clock and proximity writes have dedicated kinds; a Lab row is written only from Experimental controls.
            let f = r.feature == "clock_sync" ? nil : ScooterCommands.find(r.feature)
            if decision.available && (f == nil || f!.sensitive || f!.type == .time || f!.requiresBond || decision.variant?.lab == true) {
                decision = CapabilityResolver.withReason(decision, .modelExcluded)
            }
        default: decision = CapabilityResolver.decide(r.feature, d, s, rt)
        }
        switch r.origin {
        case .automaticRangeFollow:
            // Range follow relies on UT5 MAX drive-mode codes, so it never writes to another layer.
            if decision.layer != .ut5Max || r.kind != .set || r.feature != "range_algorithm" { return CapabilityResolver.withReason(decision, .modelExcluded) }
            if rt?.discovery == true { return CapabilityResolver.withReason(decision, .discoveryActive) }
            if rt?.test == true { return CapabilityResolver.withReason(decision, .testActive) }
            return decision
        case .automaticKeepOn:
            // The lock duration only, and only where that control is confirmed for the model.
            if r.kind != .set || r.feature != KeepOnCharging.feature
                || !KeepOnCharging.confirmed(decision, ModelRegistry.unconfirmed(d, r.feature)) {
                return CapabilityResolver.withReason(decision, .modelExcluded)
            }
            if rt?.discovery == true { return CapabilityResolver.withReason(decision, .discoveryActive) }
            if rt?.test == true { return CapabilityResolver.withReason(decision, .testActive) }
            return decision
        default: return decision
        }
    }

    /// A plain Experimental controls change, on the simulator only (memory, no frames). On a scooter every try is a
    /// journalled guided write.
    private static func experimental(_ r: Request, _ d: DeviceDescriptor?, _ s: StatusFields?, _ rt: CapabilityResolver.Runtime?) -> CapabilityResolver.Decision {
        let decision = CapabilityResolver.admitTry(r.feature, r.value, d, s, rt)
        if rt == nil || !rt!.simulation || !plainTry(r, decision) { return CapabilityResolver.withReason(decision, .modelExcluded) }
        return decision
    }
    /// A SET of a readable try variant: never PIN, time, clock or proximity, whatever a rule says.
    private static func plainTry(_ r: Request, _ decision: CapabilityResolver.Decision) -> Bool {
        let f = r.feature == "clock_sync" ? nil : ScooterCommands.find(r.feature)
        guard r.kind == .set, let f, !f.sensitive, f.type != .time, !f.requiresBond, let v = decision.variant else { return false }
        return v.readable
    }

    /// A guided test writes one value of the control it is running, through the guided-test rule.
    private static func guided(_ r: Request, _ d: DeviceDescriptor?, _ s: StatusFields?, _ rt: CapabilityResolver.Runtime?) -> CapabilityResolver.Decision {
        let tried = rt?.testTry == true
        let decision = tried ? CapabilityResolver.admitTry(r.feature, r.value, d, s, rt) : CapabilityResolver.admitTest(r.feature, r.value, d, s, rt)
        if r.kind != .set || tried && !plainTry(r, decision) { return CapabilityResolver.withReason(decision, .modelExcluded) }
        guard let rt, rt.test else { return CapabilityResolver.withReason(decision, .noTest) }
        if r.feature != rt.testFeature { return CapabilityResolver.withReason(decision, .testActive) }
        return decision
    }

    /// Reads (7-byte frames without a length byte), 0x30 and 0x31 always pass; any other frame only if it is the admitted mutation.
    public static func mayTransmit(_ frame: [UInt8]?, _ admittedMutationBytes: [UInt8]?) -> Bool {
        guard let frame, frame.count >= 7 else { return false }
        let cmd = frame[3]
        if frame.count == 7 || cmd == 0x30 || cmd == 0x31 { return true }
        return admittedMutationBytes != nil && frame == admittedMutationBytes!
    }
}
