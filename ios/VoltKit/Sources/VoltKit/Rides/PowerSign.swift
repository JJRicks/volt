// Port of PowerSign.java: whether a scooter's reported current really carries a direction.
//
// Most scooters sign their current (in the value's top bit, or through a 0x79 sign state of 0 or 1). A GT3 Max answers
// 0x79 with 254 and reports an unsigned magnitude. The UT5 MAX sends no sign state at all: signed, as recordings treat
// it. A live view asks `signedNow`, a whole recording `signedRide`.

public struct PowerSign: Equatable, Sendable {
    private static let present = 1, known = 2, latestKnown = 4, negative = 8
    public private(set) var state = 0

    public init() {}
    /// A summary's saved state.
    public init(state: Int) { self.state = state }

    /// A finite current_sign_state reading. A missing sign state (the UT5 MAX's empty row) is not one.
    public mutating func signState(_ value: Double) {
        let isKnown = value == 0 || value == 1
        state = (state | Self.present | (isKnown ? Self.known | Self.latestKnown : 0)) & (isKnown ? ~0 : ~Self.latestKnown)
    }
    /// A finite current or power reading. Only a negative one is evidence; -0.0 is not.
    public mutating func current(_ value: Double) { if value < 0 && !everKnown { state |= Self.negative } }

    /// Whether any sign state has been read at all.
    public var present: Bool { state & Self.present != 0 }
    /// Whether a sign state of 0 or 1 has ever been read.
    public var everKnown: Bool { state & Self.known != 0 }
    /// A sign state was read and the latest isn't 0 or 1.
    public var latestUnknown: Bool { present && state & Self.latestKnown == 0 }
    /// A negative current while no 0 or 1 had been read yet: the value's own sign bit.
    public var sawNegative: Bool { state & Self.negative != 0 }

    /// Whether a new live reading has a real sign.
    public var signedNow: Bool {
        if state & Self.latestKnown != 0 { return true }
        return state & Self.known == 0 && (state & Self.present == 0 || state & Self.negative != 0)
    }
    /// Whether a recording's still-unsettled time counts as signed.
    public var signedRide: Bool { state & Self.known != 0 || state & Self.negative != 0 || state & Self.present == 0 }
}
