// The single admission rule for every scooter write. Ported from Volt's MutationGate.java. The session asks check()
// before queueing a change and again just before sending it, and asks mayTransmit() for every frame at the transport
// boundary, so a path that skips check() fails closed. Pure; it builds no frames.
// Parity: ios/Parity/controls-v1.json ("gate", "transmit").
//
// Every kind is ported. The PIN kinds (PIN_SET, PIN_ENABLE, PIN_READ), BOND, PROXIMITY and RELEASE are the Security
// page's (Session's security writes, ControlWriter's admit functions); Java's rules, order and refusals as they are.

public enum MutationGate {
    /// RELEASE: the owner's Release this scooter (OwnerRelease, feature OwnerRelease.KEY), only from the owner's tap.
    public enum Kind: String, CaseIterable, Sendable {
        case set = "SET", chargeStart = "CHARGE_START", clock = "CLOCK", pinSet = "PIN_SET", pinEnable = "PIN_ENABLE", pinRead = "PIN_READ"
        case bond = "BOND", proximity = "PROXIMITY", release = "RELEASE"
        /// The kinds a setting row, the charge start and the clock use (controls-v1.json's gate sweep).
        public static let plain: [Kind] = [.set, .chargeStart, .clock]
    }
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

    /// Kind → control: CHARGE_START "charge_start", CLOCK "clock_sync", PIN_* "pin", BOND/PROXIMITY "proximity_key".
    static func feature(_ kind: Kind, _ key: String) -> String {
        switch kind {
        case .chargeStart: return "charge_start"
        case .clock: return "clock_sync"
        case .pinSet, .pinEnable, .pinRead: return "pin"
        case .bond, .proximity: return "proximity_key"
        case .set, .release: return key
        }
    }

    public static func check(_ r: Request, _ d: DeviceDescriptor?, _ s: StatusFields?, _ rt: CapabilityResolver.Runtime?) -> CapabilityResolver.Decision {
        if r.kind == .release { return release(r, d, s, rt) }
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
        case .proximity: decision = CapabilityResolver.admit(r.feature, r.value, d, s, rt)
        case .pinRead:
            // A PIN read changes nothing on the scooter, so riding (or the scooter being switched off) does not block it.
            decision = CapabilityResolver.decide(r.feature, d, s, rt)
            if decision.reason == .moving || decision.reason == .noMotionReport || decision.reason == CapabilityResolver.offReason {
                decision = CapabilityResolver.withReason(decision, .none)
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

    /// Releasing the scooter has its own rule (CapabilityResolver.decideRelease), never a registry row: only the owner's
    /// own tap (origin USER) for the release feature with its one value, 1; anything else is refused.
    private static func release(_ r: Request, _ d: DeviceDescriptor?, _ s: StatusFields?, _ rt: CapabilityResolver.Runtime?) -> CapabilityResolver.Decision {
        let decision = CapabilityResolver.decideRelease(d, s, rt)
        if r.origin != .user || r.feature != OwnerRelease.KEY || r.value != 1 { return CapabilityResolver.withReason(decision, .modelExcluded) }
        return decision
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
