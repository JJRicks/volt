// The handlebar PIN and proximity unlock, as far as they are rules: ScooterCommands.parsePin, pinReadbackMatches and
// the preconditions setPin, enablePin and setProximity check before they build a frame. VoltKit still builds no 0x63,
// 0x7A or 0x61 frame (ios/README.md: no iPhone code can); these rules read a PIN reply and say whether a write would be
// refused, and why. A PIN reply's digits are never kept, formatted or described. Parity: ios/Parity/setup-v1.json
// ("pin").

public enum PinRules {
    /// What a 0x7A reply says, never its digits.
    public struct PinState: Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible {
        public let status: Int
        /// nil when the read was refused (status not 0).
        public let enabled: Bool?
        /// All four digit bytes are below 10.
        public let configured: Bool

        public var description: String { status == 0 ? (enabled == true ? "pin_enabled" : "pin_disabled") : "pin_read_rejected" }
        public var debugDescription: String { description }
    }

    /// Why a PIN or proximity write is refused before any frame exists. The catalog key is the refusal's text.
    public enum Refusal: String, Error, CaseIterable, Sendable, CustomStringConvertible {
        case pinOwner = "controls_refusal_pin_owner"
        case pinDigits = "controls_refusal_pin_digits"
        case pinNotConfigured = "controls_refusal_pin_not_configured"
        case proximityOwner = "controls_refusal_proximity_owner"
        case proximityBond = "controls_refusal_proximity_bond"
        case proximityPin = "controls_refusal_proximity_pin"
        /// Not a 0x7A reply, or a reply of the wrong shape (Java's untranslated IllegalArgumentException).
        case unexpectedReply = "unexpected_pin_reply"

        public var textKey: String { rawValue }
        public var description: String { rawValue }
    }

    /// ScooterCommands.parsePin: only an owner may read it; a refused read keeps its status; a good reply is six bytes
    /// (status, enabled 0 or 1, four digits) and says only whether it is on and whether a PIN is set.
    public static func parsePin(_ frame: Frame?, ownerAuthenticated: Bool) throws -> PinState {
        guard ownerAuthenticated else { throw Refusal.pinOwner }
        guard let frame, frame.cmd == 0x7A else { throw Refusal.unexpectedReply }
        if frame.error != 0 { return PinState(status: frame.error, enabled: nil, configured: false) }
        guard frame.data.count == 6, frame.data[1] <= 1 else { throw Refusal.unexpectedReply }
        var configured = true
        for i in 2..<6 where frame.data[i] >= 10 { configured = false }
        return PinState(status: 0, enabled: frame.data[1] == 1, configured: configured)
    }

    /// ScooterCommands.pinReadbackMatches: a PIN write's readback, compared without keeping the digits.
    public static func readbackMatches(_ frame: Frame?, expectedEnabled: Bool, expectedPin: [Character]?, ownerAuthenticated: Bool) throws -> Bool {
        guard ownerAuthenticated else { throw Refusal.pinOwner }
        guard let state = try? parsePin(frame, ownerAuthenticated: true), let frame else { return false }
        guard state.status == 0, let enabled = state.enabled, enabled == expectedEnabled else { return false }
        guard let expectedPin else { return !expectedEnabled || state.configured }
        if !expectedEnabled || !state.configured || expectedPin.count != 4 { return false }
        var difference = 0
        for i in 0..<4 {
            guard let ascii = expectedPin[i].asciiValue, ascii >= 0x30, ascii <= 0x39, expectedPin[i].unicodeScalars.count == 1 else {
                return false
            }
            difference |= Int(frame.data[i + 2]) ^ Int(ascii - 0x30)
        }
        return difference == 0
    }

    /// setPin's checks: an owner, and exactly four ASCII digits. nil when a frame could be built.
    public static func setPinRefusal(_ fourDigits: String?, ownerAuthenticated: Bool) -> Refusal? {
        guard ownerAuthenticated else { return .pinOwner }
        guard let fourDigits else { return .pinDigits }
        let u = Array(fourDigits.utf16)
        return u.count == 4 && u.allSatisfy({ $0 >= 0x30 && $0 <= 0x39 }) ? nil : .pinDigits
    }

    /// enablePin's checks: an owner, and turning it on needs a PIN already set.
    public static func enablePinRefusal(enabled: Bool, ownerAuthenticated: Bool, existingPinKnown: Bool) -> Refusal? {
        guard ownerAuthenticated else { return .pinOwner }
        return !enabled || existingPinKnown ? nil : .pinNotConfigured
    }

    /// setProximity's checks: an owner; turning it on needs this phone paired and a fresh PIN read that says the PIN is
    /// set and on. Turning it off needs neither.
    public static func setProximityRefusal(enabled: Bool, ownerAuthenticated: Bool, bonded: Bool, pin: PinState?) -> Refusal? {
        guard ownerAuthenticated else { return .proximityOwner }
        if enabled && !bonded { return .proximityBond }
        if enabled {
            guard let pin, pin.status == 0, pin.configured, pin.enabled == true else { return .proximityPin }
        }
        return nil
    }
}
