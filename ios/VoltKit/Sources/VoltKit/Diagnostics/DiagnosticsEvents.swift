// What BleController records in the two logs, from the iPhone's session events: a session's end as a connection
// event's reason and code, a change's outcome as a command event, and a connection's session header.
import Foundation

public extension ConnectionEventLog {
    /// BleController.failed's reason and code for a session failure.
    static func reason(for failure: SessionFailure) -> (Reason, Int) {
        switch failure {
        case .ownerRejected(let code): return (.AUTHENTICATION_FAILED, code)
        case .ownerCheckFailed(let code): return (.AUTHENTICATION_FAILED, code ?? -1)
        case .unrecognisedScooter, .notExpectedScooter: return (.IDENTITY_REJECTED, -1)
        case .unsupportedFirmware: return (.UNSUPPORTED_RESPONSE, -1)
        case .writeFailed: return (.WRITE_FAILED, -1)
        case .writeTimedOut: return (.WRITE_TIMEOUT, -1)
        case .signalLost: return (.READ_TIMEOUT, -1)
        case .linkLost: return (.NATIVE_DISCONNECT, -1)
        case .changeNotConfirmed: return (.COMMAND_CONFIRMATION_TIMEOUT, -1)
        }
    }
}

public extension CommandLog {
    /// A finished change as its command event (an owner's change: SET by the user), or nil for one that can't be logged.
    static func command(for outcome: ChangeOutcome, wallMs: Int64, origin: MutationGate.Origin = .user) -> Command? {
        switch outcome {
        case .confirmed(let feature, let value):
            let v = loggable(feature, value)
            return Command(wallMs: wallMs, kind: .SET, origin: origin, key: feature, value: v, outcome: .READBACK_SAME, code: -1, reason: nil,
                           read: v, elapsedMs: -1)
        case .clockAccepted:
            return Command(wallMs: wallMs, kind: .SET, origin: origin, key: "clock_sync", value: nil, outcome: .ACK, code: -1, reason: nil,
                           read: nil, elapsedMs: -1)
        case .rejected(let feature, let status):
            return Command(wallMs: wallMs, kind: .SET, origin: origin, key: feature, value: nil, outcome: .REJECTED, code: max(0, min(255, status)),
                           reason: nil, read: nil, elapsedMs: -1)
        case .acceptedUnreadable(let feature):
            return Command(wallMs: wallMs, kind: .SET, origin: origin, key: feature, value: nil, outcome: .UNCONFIRMED, code: -1, reason: nil,
                           read: nil, elapsedMs: -1)
        case .notConfirmed(let feature, let lastRead, let logged):
            // The value it last read back goes with "read back another value" only.
            let read = logged == .READBACK_OTHER ? lastRead.flatMap { loggable(feature, $0) } : nil
            return Command(wallMs: wallMs, kind: .SET, origin: origin, key: feature, value: nil, outcome: logged,
                           code: -1, reason: nil, read: read, elapsedMs: -1)
        case .cancelled(let feature, let reason):
            if let reason, reason != .none {
                return Command(wallMs: wallMs, kind: .SET, origin: origin, key: feature, value: nil, outcome: .REFUSED, code: -1, reason: reason,
                               read: nil, elapsedMs: -1)
            }
            return Command(wallMs: wallMs, kind: .SET, origin: origin, key: feature, value: nil, outcome: .CANCELLED, code: -1, reason: nil,
                           read: nil, elapsedMs: -1)
        // Releasing the scooter (#744): not logged yet. Android logs it by OwnerRelease.KEY and its outcome only, never a
        // value or a frame (CommandLog.control); that mapping is a follow-up.
        case .release:
            return nil
        }
    }

    /// The gate refused a change before anything was sent.
    static func refused(_ feature: String, value: Int, reason: CapabilityResolver.Reason, wallMs: Int64, origin: MutationGate.Origin = .user) -> Command? {
        Command(wallMs: wallMs, kind: .SET, origin: origin, key: feature, value: loggable(feature, value), outcome: .REFUSED, code: -1,
                reason: reason == .none ? nil : reason, read: nil, elapsedMs: -1)
    }

    /// BleController's session header for this connection: the model ID (digits only), its layer and this session's
    /// firmware (checked as CompatibilityReport keeps it).
    static func session(_ d: DeviceDescriptor, appVersion: String, wallMs: Int64, simulated: Bool) -> Session? {
        let pid = d.rulePid
        func firmware(_ v: String?) -> String { v.flatMap { JavaRegex.matches($0, "[0-9A-Za-z.]{1,16}") ? $0 : nil } ?? "" }
        return Session(wallMs: wallMs, appVersion: journalVersion(appVersion), modelId: JavaRegex.matches(pid, "[0-9]{1,5}") ? pid : "",
                       layer: ModelRegistry.resolve(d).layer, meter: d.firmwareThisSession ? firmware(d.firmware.meter) : "",
                       controller: d.firmwareThisSession ? firmware(d.firmware.controller) : "", simulated: simulated)
    }
}
