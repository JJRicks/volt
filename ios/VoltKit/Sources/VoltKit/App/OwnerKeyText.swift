// Typed owner keys, as Volt's setup reads them (KeyRoute.ofIdentityInput's TYPED shape): twelve hex characters, with
// spaces, colons and dashes allowed between them. Parity: ios/Parity/app-v1.json ("typedKeys").

public enum OwnerKeyText {
    /// Java's `[\s:\-]`: \s is ASCII whitespace only (space, tab, newline, vertical tab, form feed, return).
    public static let separators: Set<Unicode.Scalar> = [" ", "\t", "\n", "\u{0B}", "\u{0C}", "\r", ":", "-"]

    /// The key as Volt stores it (12 upper-case hex characters), or nil when the text isn't one owner key.
    public static func normalize(_ text: String) -> String? {
        var hex = String.UnicodeScalarView()
        for scalar in text.unicodeScalars where !separators.contains(scalar) {
            let ascii = (scalar >= "0" && scalar <= "9") || (scalar >= "a" && scalar <= "f") || (scalar >= "A" && scalar <= "F")
            guard ascii else { return nil }
            hex.append(scalar)
            if hex.count > 12 { return nil }
        }
        return hex.count == 12 ? String(hex).uppercased() : nil
    }

    public static func isValid(_ text: String) -> Bool { normalize(text) != nil }

    /// How many hex digits the text holds so far (for the entry's "n of 12" hint); separators don't count.
    public static func digitCount(_ text: String) -> Int {
        text.unicodeScalars.filter { !separators.contains($0) }.count
    }
}
