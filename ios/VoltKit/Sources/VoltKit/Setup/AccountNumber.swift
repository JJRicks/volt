// Port of AccountNumber.java: the NAVEE account number behind a saved scooter's owner key, for My scooters' "NAVEE account
// number" row. NAVEE's app sends its account's numeric user ID as the owner key: six big-endian bytes, the top byte set
// to 0x88 when the ID leaves it zero (AccountNumberKey, which goes the other way, number to key). So a key starting 88 is
// that account's number in its other ten hex digits.
//
// There is a number only where the key is one an account could have sent, and the number is one an account has: never
// for a shared scooter (its key is the sharing owner's account), never for a key Volt made (its route word or its
// NewOwnerKey record says so, KeyRoute.reported), never for a key whose top byte isn't 88, nor for 88 and zeros, nor when
// the ten digits read 10^12 or more (AccountNumberKey.naveeIDFloor: AccountNumberKey refuses those as the NAVEE ID). So
// every number shown, typed into the account number route, gives back the same key.
//
// The number is key material: never stored, logged or reported. Shown's descriptions print "hidden"; only `digits` gives
// it, for the row's Show and Copy.

public enum AccountNumber {
    /// The account line's layout (Android #991, AccountNumber.buttonsBelow): the digits stay on one line, never broken
    /// (the narrow-label ladder), with Show/Hide and Copy beside them while everything fits in `width`; otherwise the
    /// buttons go on the line below. `value` is the digits' (or the dots') one-line width, `buttons` the shown buttons'
    /// widths, each with `gap` before it. Points; the sum never overflows.
    public static func buttonsBelow(width: Int, value: Int, buttons: [Int], gap: Int) -> Bool {
        var needed = Double(value)
        for b in buttons { needed += Double(gap) + Double(b) }
        return needed > Double(width)
    }

    /// The smallest 13-digit number, 10^12: no account's user ID is this long.
    public static let NAVEE_ID_FLOOR: UInt64 = AccountNumberKey.naveeIDFloor

    /// An account number to show on request. Its text forms never carry the number.
    public struct Shown: Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
        private let number: UInt64
        fileprivate init(_ number: UInt64) { self.number = number }
        /// The number in plain ASCII digits, for the row once the rider taps Show, and for Copy.
        public var digits: String { String(number) }
        public var description: String { "hidden" }
        public var debugDescription: String { "hidden" }
        /// dump() and Mirror see nothing of it either.
        public var customMirror: Mirror { Mirror(self, children: []) }
    }

    /// A saved scooter's account number: `identity` its key, `role` its role (0 owner, 1 shared rider), `keyRoute` its
    /// saved route word, `madeRecord` its NewOwnerKey record (nil for a key Volt didn't make). Nil when there's none to
    /// show. Owner scooters only: a shared scooter's key is the sharing owner's account, and the account number route
    /// would set that number up as an owner key.
    public static func of(_ identity: String?, role: Int, keyRoute: String?, madeRecord: String?) -> Shown? {
        if role != 0 { return nil }
        if KeyRoute.reported(keyRoute, madeRecord) == KeyRoute.MADE { return nil }
        return of(identity)
    }

    /// The account number an owner key carries by NAVEE's rule, or nil when it isn't an account's key (above).
    public static func of(_ identity: String?) -> Shown? {
        guard let identity else { return nil }
        let units = Array(identity.utf16)
        guard units.count == 12 else { return nil }
        var value: UInt64 = 0
        for u in units {
            guard let digit = hexDigit(u) else { return nil }
            value = value << 4 | UInt64(digit)
        }
        guard value >> 40 == UInt64(NewOwnerKey.MARKER) else { return nil }
        let number = value & 0xFF_FFFF_FFFF
        return number >= 1 && number < NAVEE_ID_FLOOR ? Shown(number) : nil
    }

    /// An ASCII hex digit's value (Character.digit(c, 16) for c ≤ 0x7F), else nil.
    private static func hexDigit(_ u: UInt16) -> UInt16? {
        switch u {
        case 0x30...0x39: return u - 0x30
        case 0x41...0x46: return u - 0x41 + 10
        case 0x61...0x66: return u - 0x61 + 10
        default: return nil
        }
    }
}
