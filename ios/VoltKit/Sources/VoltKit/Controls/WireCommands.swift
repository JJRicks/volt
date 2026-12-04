// The setting writes' wire encoders, and the structural write allow-list they all go through. Ported from Volt's
// WireCommands.java and Protocol.frame's write branch (which applies ScooterCommands.validPayload).
//
// Every builder here is internal: app code can't reach a raw frame constructor. The only public way to a write is
// ControlWriter (a gated model, control and value), which hands the session a MutationFrame.
//
// Refused structurally: a write frame needs a WriteOpcode, and WriteOpcode has no case for releasing the scooter
// (0x50), the PIN (0x63 set, 0x7A read), proximity unlock (0x61, which needs Android's pairing and the PIN read), or
// any firmware, unbind or reset opcode. Java's Protocol.frame refuses 0x50 and the firmware, unbind and reset opcodes
// through validPayload; Swift can't even name them.

/// The opcodes a setting or the lock may write, and nothing else.
enum WriteOpcode: Int, CaseIterable, Sendable {
    case lock = 0x51, cruise = 0x52, energyRecovery = 0x53, tailLight = 0x54, displayUnits = 0x55, rangeEstimate = 0x56
    case automaticLights = 0x57, acceleration = 0x58, tractionControl = 0x5f, turnSound = 0x60
    case kickStart = 0x6a, speedCap = 0x6b, promptTone = 0x6c, lights = 0x6d, speedAndMotor = 0x6e, batteryBlock = 0x6f
    case assists = 0x81, overspeed = 0x82
}

/// A builder's refusal; `message` is English a person may see (ControlsText) or a developer error.
public struct ControlRefusal: Error, Equatable, CustomStringConvertible {
    public let message: String
    init(_ message: String) { self.message = message }
    public var description: String { message }
}

@inline(__always) func refuse(_ condition: Bool, _ message: String) throws {
    if !condition { throw ControlRefusal(message) }
}

enum WireCommands {
    /// Java's refusal for a frame outside the write allow-list (Protocol.frame), shared by every builder here.
    static let outsideAllowList = "Command or payload is outside the offline control allowlist"

    /// The one place a write frame's bytes are made: an opcode WriteOpcode names, a payload validPayload accepts.
    static func write(_ cmd: Int, _ payload: [UInt8]) throws -> [UInt8] {
        guard let opcode = WriteOpcode(rawValue: cmd) else { throw ControlRefusal(outsideAllowList) }
        try refuse(ScooterCommands.validPayload(cmd: opcode.rawValue, payload), outsideAllowList)
        return Wire.encode(cmd: opcode.rawValue, data: payload, lengthPresent: true, flag: 0)
    }

    /// [v]: 0x51-0x58, 0x5f, 0x60, 0x6a, 0x6c (one byte), 0x82.
    static func scalar(_ cmd: Int, _ value: Int) throws -> [UInt8] { try write(cmd, [UInt8(truncatingIfNeeded: value)]) }

    /// [selector, v]: 0x6e sel 1/2, 0x6f sel 1/2/4/5/7, 0x81.
    static func selector(_ cmd: Int, _ selector: Int, _ value: Int) throws -> [UInt8] {
        try write(cmd, [UInt8(truncatingIfNeeded: selector), UInt8(truncatingIfNeeded: value)])
    }

    /// km/h with the official enable bit 7. selector < 0 is the one-byte 0x6b form; Off sends 0.
    static func enabledCap(_ cmd: Int, _ selector: Int, _ kmh: Int, _ enabled: Bool) throws -> [UInt8] {
        let value = UInt8(truncatingIfNeeded: enabled ? kmh | 128 : 0)
        return selector < 0 ? try write(cmd, [value]) : try write(cmd, [UInt8(truncatingIfNeeded: selector), value])
    }

    /// 0x6d [target 4 line | 5 star, sub, v].
    static func light(_ target: Int, _ sub: Int, _ value: Int) throws -> [UInt8] {
        try write(0x6d, [UInt8(truncatingIfNeeded: target), UInt8(truncatingIfNeeded: sub), UInt8(truncatingIfNeeded: value)])
    }

    /// 0x6f [selector 3 charge start | 6 clock, BE32 local seconds].
    static func localTime(_ selector: Int, _ unixSeconds: Int64, _ tzOffsetSeconds: Int) throws -> [UInt8] {
        try refuse(tzOffsetSeconds >= -18 * 3600 && tzOffsetSeconds <= 18 * 3600, "Timezone offset is invalid")
        let (local, overflow) = unixSeconds.addingReportingOverflow(Int64(tzOffsetSeconds))
        try refuse(!overflow && unixSeconds > 0 && local > 0 && local <= 0xffff_ffff, "Timestamp must fit OEM's four-byte clock")
        return try write(0x6f, [UInt8(selector), UInt8(truncatingIfNeeded: local >> 24), UInt8(truncatingIfNeeded: local >> 16),
                                UInt8(truncatingIfNeeded: local >> 8), UInt8(truncatingIfNeeded: local)])
    }
}
