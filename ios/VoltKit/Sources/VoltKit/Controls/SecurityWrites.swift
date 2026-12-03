// The Security page's writes: the handlebar PIN (0x63 set and on/off, 0x7A read), proximity unlock (0x61) and Release
// this scooter (0x50). Ported from ScooterCommands.setPin, enablePin, readPin, setProximity and Protocol.ownerRelease,
// with the checks BleController makes before each: MutationGate's own kind for each (PIN_SET, PIN_ENABLE, PIN_READ,
// PROXIMITY, RELEASE), then the builder's preconditions (PinRules), then a seal that accepts only that kind's opcode and
// a payload validPayload accepts (the release: its one exact frame).
//
// These builders are separate from WireCommands.write on purpose: WriteOpcode still has no case for 0x50, 0x61, 0x63 or
// 0x7A, so no setting, variant, Lab try or the hardware sweep can reach them. Only Session's security functions call the
// admit functions below, and the session sends their frame only as its one admitted change (MutationGate.mayTransmit).
// Parity: ios/Parity/security-v1.json ("frames", "gate").

/// The Security page's opcodes, outside WriteOpcode.
enum SecurityOpcode: Int, CaseIterable, Sendable {
    case release = 0x50, proximity = 0x61, pin = 0x63, pinRead = 0x7a
}

extension WireCommands {
    /// ScooterCommands.setPin's frame: 0x63 [1, 1, d1, d2, d3, d4] (on, set, four digits 0-9).
    static func pinSet(_ fourDigits: String) throws -> [UInt8] {
        let u = Array(fourDigits.utf16)
        try refuse(u.count == 4 && u.allSatisfy { $0 >= 0x30 && $0 <= 0x39 }, TextCatalog.string(PinRules.Refusal.pinDigits.textKey))
        var data: [UInt8] = [1, 1, 0, 0, 0, 0]
        for i in 0..<4 { data[i + 2] = UInt8(u[i] - 0x30) }
        return try security(.pin, data)
    }

    /// ScooterCommands.enablePin's frame: 0x63 [e, 0, 0, 0, 0, 0].
    static func pinEnable(_ enabled: Bool) throws -> [UInt8] { try security(.pin, [enabled ? 1 : 0, 0, 0, 0, 0, 0]) }

    /// ScooterCommands.setProximity's frame (set("proximity_key", v)): 0x61 [v].
    static func proximity(_ enabled: Bool) throws -> [UInt8] { try security(.proximity, [enabled ? 1 : 0]) }

    /// Protocol.ownerRelease: 0x50 with one data byte, 1.
    static func ownerRelease() -> [UInt8] { Wire.encode(cmd: SecurityOpcode.release.rawValue, data: [1], lengthPresent: true, flag: 0) }

    /// ScooterCommands.readPin: 0x7A with no payload (a seven-byte read frame).
    static func pinRead() -> [UInt8] { Wire.encode(cmd: SecurityOpcode.pinRead.rawValue, data: [], lengthPresent: false, flag: 0) }

    /// The PIN and proximity frames: validPayload's own rule for 0x63 and 0x61.
    private static func security(_ opcode: SecurityOpcode, _ payload: [UInt8]) throws -> [UInt8] {
        try refuse(opcode == .pin || opcode == .proximity, "Command or payload is outside the offline control allowlist")
        try refuse(ScooterCommands.validPayload(cmd: opcode.rawValue, payload), "Command or payload is outside the offline control allowlist")
        return Wire.encode(cmd: opcode.rawValue, data: payload, lengthPresent: true, flag: 0)
    }
}

extension ControlWriter {
    /// setPin: PIN_SET through the gate, then an owner and four ASCII digits. Its readback is the next PIN read.
    static func admitPinSet(_ digits: String, descriptor d: DeviceDescriptor?, status s: StatusFields, runtime rt: CapabilityResolver.Runtime) -> Outcome {
        let request = MutationGate.Request(.pinSet, "pin", 1, .user)
        let decision = MutationGate.check(request, d, s, rt)
        guard decision.available else { return .refused(decision.reason, decision.reasonText) }
        if let refusal = PinRules.setPinRefusal(digits, ownerAuthenticated: rt.owner) { return .invalid(TextCatalog.string(refusal.textKey)) }
        do { return sealSecurity(request, try WireCommands.pinSet(digits), 1, nil) } catch { return .invalid(TextCatalog.string(PinRules.Refusal.pinDigits.textKey)) }
    }

    /// enablePin: PIN_ENABLE through the gate, then an owner and, to turn it on, a PIN already set.
    static func admitPinEnable(_ enabled: Bool, existingPinKnown: Bool, descriptor d: DeviceDescriptor?, status s: StatusFields,
                               runtime rt: CapabilityResolver.Runtime) -> Outcome {
        let request = MutationGate.Request(.pinEnable, "pin", enabled ? 1 : 0, .user)
        let decision = MutationGate.check(request, d, s, rt)
        guard decision.available else { return .refused(decision.reason, decision.reasonText) }
        if let refusal = PinRules.enablePinRefusal(enabled: enabled, ownerAuthenticated: rt.owner, existingPinKnown: existingPinKnown) {
            return .invalid(TextCatalog.string(refusal.textKey))
        }
        do { return sealSecurity(request, try WireCommands.pinEnable(enabled), enabled ? 1 : 0, nil) } catch { return .invalid(ControlsText.refusalNotAvailable) }
    }

    /// setProximity: PROXIMITY through the gate (on needs this phone paired and a fresh PIN-on read), then an owner and,
    /// to turn it on, the bond and a PIN read saying set and on. Its readback is the status read's proximity bit.
    static func admitProximity(_ value: Int, bonded: Bool, pin: PinRules.PinState?, descriptor d: DeviceDescriptor?, status s: StatusFields,
                               runtime rt: CapabilityResolver.Runtime) -> Outcome {
        let request = MutationGate.Request(.proximity, "proximity_key", value, .user)
        let decision = MutationGate.check(request, d, s, rt)
        guard decision.available else { return .refused(decision.reason, decision.reasonText) }
        if let refusal = PinRules.setProximityRefusal(enabled: value == 1, ownerAuthenticated: rt.owner, bonded: bonded, pin: pin) {
            return .invalid(TextCatalog.string(refusal.textKey))
        }
        do { return sealSecurity(request, try WireCommands.proximity(value == 1), value, decision.variant) } catch { return .invalid(ControlsText.refusalNotAvailable) }
    }

    /// Release this scooter: RELEASE through its own rule (decideRelease), the owner's tap only. Confirmed only by the
    /// scooter's own 0x50 reply (or its quick drop of the link: OwnerRelease.afterDrop).
    static func admitRelease(descriptor d: DeviceDescriptor?, status s: StatusFields, runtime rt: CapabilityResolver.Runtime) -> Outcome {
        let request = MutationGate.Request(.release, OwnerRelease.KEY, 1, .user)
        let decision = MutationGate.check(request, d, s, rt)
        guard decision.available else { return .refused(decision.reason, decision.reasonText) }
        return sealSecurity(request, WireCommands.ownerRelease(), 1, nil)
    }

    /// The seal for the security kinds: each kind's own opcode only (the PIN kinds 0x63, PROXIMITY 0x61, RELEASE the one
    /// exact release frame), with validPayload's rule; never a WriteOpcode and never another kind's.
    static func sealSecurity(_ request: MutationGate.Request, _ bytes: [UInt8], _ target: Int, _ variant: FeatureVariant?) -> Outcome {
        let refused = Outcome.invalid("Command or payload is outside the offline control allowlist")
        switch request.kind {
        case .release:
            return bytes == WireCommands.ownerRelease() ? .admitted(MutationFrame(security: request, bytes: bytes, target: target, variant: nil)) : refused
        case .pinSet, .pinEnable, .proximity:
            let opcode = request.kind == .proximity ? SecurityOpcode.proximity : SecurityOpcode.pin
            guard bytes.count >= 9, Int(bytes[3]) == opcode.rawValue, Int(bytes[4]) == bytes.count - 8,
                  ScooterCommands.validPayload(cmd: opcode.rawValue, Array(bytes[5..<(bytes.count - 3)])) else { return refused }
            // PIN_SET writes a PIN (sel 1); PIN_ENABLE only switches it (sel 0, digits 0).
            if request.kind == .pinSet && bytes[6] != 1 { return refused }
            if request.kind == .pinEnable && bytes[6] != 0 { return refused }
            return .admitted(MutationFrame(security: request, bytes: bytes, target: target, variant: variant))
        default:
            return refused
        }
    }
}
