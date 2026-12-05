// The only way to a scooter write: a gated model, control and value. ControlWriter asks MutationGate (CapabilityResolver
// with the model's ModelRegistry rule, the runtime state and the value's domain) and, only when the change is admitted,
// builds its frame through ScooterCommands or the model's FeatureVariant, both of which go through WireCommands'
// structural allow-list. The result is a MutationFrame, whose initialiser is private to this file: app code can't
// make one from bytes, and the session transmits it only as its one admitted mutation (MutationGate.mayTransmit),
// then confirms it by reading the setting back, as BleController does.
//
// Never from admit, admitChargeStart or admitClock: releasing the scooter (0x50), the PIN (0x63, 0x7A), proximity unlock
// (0x61), firmware, unbind or reset. The Security page's writes have their own admit functions (SecurityWrites.swift),
// each through its own MutationGate kind and sealed to its own opcode; firmware, unbind and reset have none.

/// One admitted change's frame. Built only by ControlWriter.
public struct MutationFrame: Equatable, Sendable, CustomStringConvertible {
    public let request: MutationGate.Request
    /// The write's wire bytes (header, opcode, length, payload, checksum, footer).
    public let bytes: [UInt8]
    /// The value the readback must show (lock 1/0, a setting's value), or the local seconds a time write sets.
    public let target: Int
    public let time: Int64?
    let variant: FeatureVariant?

    fileprivate init(request: MutationGate.Request, bytes: [UInt8], target: Int, time: Int64?, variant: FeatureVariant?) {
        self.request = request; self.bytes = bytes; self.target = target; self.time = time; self.variant = variant
    }

    /// The security kinds' frame (ControlWriter.sealSecurity only).
    init(security request: MutationGate.Request, bytes: [UInt8], target: Int, variant: FeatureVariant?) {
        self.request = request; self.bytes = bytes; self.target = target; self.time = nil; self.variant = variant
    }

    public var cmd: Int { Int(bytes[3]) }
    public var description: String { String(format: "change %@ (0x%02X)", request.feature, cmd) }
    /// Whether this is one of the Security page's writes (PIN, proximity unlock, release).
    public var security: Bool { ![.set, .chargeStart, .clock].contains(request.kind) }

    public static func == (a: MutationFrame, b: MutationFrame) -> Bool { a.request == b.request && a.bytes == b.bytes && a.time == b.time }
}

public enum ControlWriter {
    /// The origins a plain change may carry (admit).
    static let plainOrigins: Set<MutationGate.Origin> = [.user, .automaticKeepOn, .automaticRangeFollow, .guidedTest, .guidedRestore,
                                                          .experimental]
    /// The origins of an Experimental controls try and its Set back.
    static let tryOrigins: Set<MutationGate.Origin> = [.guidedTest, .guidedRestore, .experimental]
    public enum Outcome: Equatable, Sendable {
        case admitted(MutationFrame)
        /// The gate's refusal: its reason, and the words a row shows for it.
        case refused(CapabilityResolver.Reason, String)
        /// The builder refused the value (its English refusal).
        case invalid(String)
    }

    /// A plain change of one control to one value (lock 1/0 included). Origins: the owner's tap (USER), Keep the scooter
    /// on while charging (AUTOMATIC_KEEP_ON, the lock duration only), range following the drive mode
    /// (AUTOMATIC_RANGE_FOLLOW: BleController.set's origin, the UT5 MAX's range estimate only), an Experimental controls
    /// try (GUIDED_TEST, and GUIDED_RESTORE for its Set back; EXPERIMENTAL only while simulating). MutationGate decides
    /// each by its own rule and refuses anything else here.
    static func admit(_ feature: String, _ value: Int, origin: MutationGate.Origin = .user, descriptor d: DeviceDescriptor?,
                      status s: StatusFields, runtime rt: CapabilityResolver.Runtime) -> Outcome {
        guard ControlWriter.plainOrigins.contains(origin) else { return .refused(.modelExcluded, ControlsText.reasonModelExcluded) }
        // A try never writes top speed from the iPhone, nor the drive-mode limit or overspeed control outside the UT5 MAX
        // branch (CapabilityResolver.refusedOnPhone).
        if ControlWriter.tryOrigins.contains(origin) && CapabilityResolver.refusedOnPhone(feature, d) {
            return .refused(.modelExcluded, ControlsText.reasonModelExcluded)
        }
        guard ScooterCommands.known(feature) else { return .refused(.modelExcluded, ControlsText.reasonModelExcluded) }
        let request = MutationGate.Request(.set, feature, value, origin)
        let decision = MutationGate.check(request, d, s, rt)
        guard decision.available, let variant = decision.variant else { return .refused(decision.reason, decision.reasonText) }
        do {
            let bytes = variant.decode == .ut5Feature ? try ScooterCommands.set(feature, value, vehicleStatus: s.frame) : try variant.encode(value)
            return seal(request, bytes, value, nil, variant)
        } catch let refusal as ControlRefusal {
            return .invalid(refusal.message)
        } catch {
            return .invalid(ControlsText.refusalNotAvailable)
        }
    }

    /// The charging start time (0x6f selector 3): the model's rule, and its time domain (chargeStartAllowed).
    static func admitChargeStart(_ unixSeconds: Int64, tzOffsetSeconds: Int, nowUnixSeconds: Int64, descriptor d: DeviceDescriptor?,
                                 status s: StatusFields, runtime rt: CapabilityResolver.Runtime) -> Outcome {
        let request = MutationGate.Request(.chargeStart, "charge_start", 0, .user)
        let decision = MutationGate.check(request, d, s, rt)
        guard decision.available else { return .refused(decision.reason, decision.reasonText) }
        guard ModelRegistry.chargeStartAllowed(decision.layer, unixSeconds, tzOffsetSeconds, nowUnixSeconds) else {
            return .invalid(ControlsText.refusalWholeHour)
        }
        do {
            let bytes = try ScooterCommands.setChargeStart(unixSeconds, tzOffsetSeconds)
            return seal(request, bytes, 0, unixSeconds + Int64(tzOffsetSeconds), decision.variant)
        } catch let refusal as ControlRefusal { return .invalid(refusal.message) } catch { return .invalid(ControlsText.refusalNotAvailable) }
    }

    /// The scooter's clock (0x6f selector 6). No readback: the scooter's acknowledgement ends it.
    static func admitClock(_ unixSeconds: Int64, tzOffsetSeconds: Int, descriptor d: DeviceDescriptor?, status s: StatusFields,
                           runtime rt: CapabilityResolver.Runtime) -> Outcome {
        let request = MutationGate.Request(.clock, "clock_sync", 0, .user)
        let decision = MutationGate.check(request, d, s, rt)
        guard decision.available else { return .refused(decision.reason, decision.reasonText) }
        do {
            return seal(request, try ScooterCommands.setClock(unixSeconds, tzOffsetSeconds), 0, nil, decision.variant)
        } catch let refusal as ControlRefusal { return .invalid(refusal.message) } catch { return .invalid(ControlsText.refusalNotAvailable) }
    }

    /// The last check before a frame is sealed: a write opcode WriteOpcode names (so never 0x50, 0x61, 0x63, 0x7A) and
    /// a payload validPayload accepts. WireCommands already guarantees both; this keeps the guarantee at the seal.
    private static func seal(_ request: MutationGate.Request, _ bytes: [UInt8], _ target: Int, _ time: Int64?, _ variant: FeatureVariant?) -> Outcome {
        guard bytes.count >= 9, WriteOpcode(rawValue: Int(bytes[3])) != nil, Int(bytes[4]) == bytes.count - 8,
              ScooterCommands.validPayload(cmd: Int(bytes[3]), Array(bytes[5..<(bytes.count - 3)])) else {
            return .invalid("Command or payload is outside the offline control allowlist")
        }
        return .admitted(MutationFrame(request: request, bytes: bytes, target: target, time: time, variant: variant))
    }
}
