// The owner key from a NAVEE account's number (iPhone only). NAVEE's app sends its account's numeric user ID as the owner
// identity: six big-endian bytes, with the top byte set to 0x88 when the ID leaves it zero, which every ordinary account
// ID does (NewOwnerKey.java's class note, NewOwnerKey.MARKER; docs/validation/new-scooter-setup.md, "What was found").
// A rider who reads their own account number can type it here and get the key the NAVEE app itself sends, so the NAVEE
// app keeps working beside Volt. Pure: Volt makes no network call of any kind for this.
//
// The number is key material: it is never logged, never kept (only the key it makes is saved), and its descriptions
// print nothing of it. Tests, renders and docs use synthetic numbers only.

public enum AccountNumberKey {
    /// The guide to reading the account number (docs/iphone-account-number.md). One constant, so a release can point it
    /// at the homepage instead. GitHub's owner and repository names are case-insensitive.
    public static let guideURL = "https://github.com/jjricks/volt/blob/main/docs/iphone-account-number.md"

    /// The largest account number six bytes hold: 2^48 - 1.
    public static let maxNumber: UInt64 = 0xFFFF_FFFF_FFFF
    /// The smallest 13-digit number, 10^12: from here a typed number is refused as the NAVEE ID (Refusal.naveeID).
    /// key(number:) still follows NAVEE's rule for every six-byte number.
    public static let naveeIDFloor: UInt64 = 1_000_000_000_000

    /// Why a typed number makes no key.
    public enum Refusal: String, Error, CaseIterable, Sendable {
        /// Nothing typed (or only spaces).
        case empty
        /// Anything other than ASCII digits and spaces between them: a sign, a decimal point, a letter, another script's digits.
        case notANumber = "not_a_number"
        /// The number is zero (no account has it).
        case zero
        /// More than six bytes hold (2^48 or more).
        case tooLong = "too_long"
        /// 13 digits or more (10^12 up to 2^48 - 1): no account's user ID is that long (they're about 8 digits). The
        /// NAVEE app's Settings show a 13-digit "NAVEE ID" in plain view, with a Copy button, which isn't the account's
        /// user ID the key is made from (the owner's hardware test, Dec 4): every rider tries it first, so it gets its
        /// own words. 10^12, not 2^40, so every 13-digit number is refused (#823 r1 F01).
        case naveeID = "navee_id"

        /// The text catalog key a screen shows for it.
        public var textKey: String { "ios_setup_account_" + rawValue }
    }

    /// The result: the owner key (twelve upper-case hex digits), or why there is none. Its descriptions never print the
    /// key.
    public enum Result: Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible {
        case key(String)
        case refused(Refusal)

        public var key: String? { if case .key(let k) = self { return k } else { return nil } }
        public var refusal: Refusal? { if case .refused(let r) = self { return r } else { return nil } }
        public var description: String { refusal.map { "refused " + $0.rawValue } ?? "hidden" }
        public var debugDescription: String { description }
    }

    /// The typed text's owner key. Outer whitespace is trimmed; inside, only ASCII digits and spaces between digit groups
    /// are read. Leading zeros are allowed (the value counts, not the digits).
    public static func key(_ text: String) -> Result {
        let scalars = Array(text.unicodeScalars)
        var start = 0, end = scalars.count
        while start < end && isOuterSpace(scalars[start]) { start += 1 }
        while end > start && isOuterSpace(scalars[end - 1]) { end -= 1 }
        if start == end { return .refused(.empty) }
        var value: UInt64 = 0
        var tooLong = false
        for scalar in scalars[start..<end] {
            if scalar == " " { continue }
            guard scalar.value >= 0x30 && scalar.value <= 0x39 else { return .refused(.notANumber) }
            if tooLong { continue }
            let digit = UInt64(scalar.value - 0x30)
            let (times, over1) = value.multipliedReportingOverflow(by: 10)
            let (next, over2) = times.addingReportingOverflow(digit)
            if over1 || over2 || next > maxNumber { tooLong = true; continue }
            value = next
        }
        if tooLong { return .refused(.tooLong) }
        if value == 0 { return .refused(.zero) }
        if value >= naveeIDFloor { return .refused(.naveeID) }
        return .key(key(number: value))
    }

    /// The owner key for an account number from 1 to 2^48 - 1: six big-endian bytes, the top one set to 0x88 when the
    /// number leaves it zero, kept when the number fills it.
    public static func key(number: UInt64) -> String {
        precondition(number >= 1 && number <= maxNumber)
        var bytes: [UInt8] = []
        for shift in stride(from: 40, through: 0, by: -8) {
            let byte = UInt8(truncatingIfNeeded: number >> UInt64(shift))
            bytes.append(byte)
        }
        if bytes[0] == 0 { bytes[0] = NewOwnerKey.MARKER }
        return JavaChars.hex(bytes, upper: true)
    }

    /// Whitespace trimmed from the ends: Java's trim() set (every control character and the space) plus the
    /// non-breaking and other Unicode spaces a paste can bring.
    static func isOuterSpace(_ scalar: Unicode.Scalar) -> Bool {
        scalar.value <= 0x20 || scalar.properties.isWhitespace
    }
}
