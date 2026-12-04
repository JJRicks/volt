// How a saved scooter's owner key reached Volt: KeyRoute.java. A fixed word per setup route, saved with the profile
// ("key_route") and reported in diagnostics; never the key itself. The typed shape is OwnerKeyText's (the same rule,
// already in VoltKit: KeyRoute.ofIdentityInput's TYPED check), so it is used here, not repeated.
// Parity: ios/Parity/setup-v1.json ("keyRoute").

public enum KeyRoute {
    public static let MADE = "made", TYPED = "typed", SHIZUKU = "shizuku", CHROME_USB = "chrome_usb"
    public static let DESKTOP_HELPER = "desktop_helper", HELPER_FILE = "helper_file", SETUP_FILE = "setup_file"
    public static let UNKNOWN = "unknown"
    /// iPhone only: the key made from the NAVEE account's number (AccountNumberKey). Android's KeyRoute doesn't list it;
    /// Android keeps it through a profile and a backup as any newer Volt's word (kept, SHAPE) and reports it as unknown.
    public static let ACCOUNT_ID = "account_id"
    public static let ROUTES = [MADE, TYPED, SHIZUKU, CHROME_USB, DESKTOP_HELPER, HELPER_FILE, SETUP_FILE, UNKNOWN, ACCOUNT_ID]

    /// A made key's state (madeKey).
    public static let MADE_NONE = "none", MADE_NOT_OFFERED = "not_offered", MADE_TIED = "offered_tied"
    public static let MADE_REFUSED = "refused_untied", MADE_ACCEPTED = "accepted", MADE_NO_RECORD = "no_record"

    /// The route of what was entered on setup's identity step (typed, pasted or scanned from a QR code): twelve hex
    /// characters with spaces, colons and dashes allowed are TYPED; anything else reads as a picked file would.
    public static func ofIdentityInput(_ raw: String?) -> String {
        if let raw, OwnerKeyText.normalize(raw) != nil { return TYPED }
        return ofFile(nil, raw)
    }

    /// A saved word as it is when Volt knows it, else unknown.
    public static func known(_ stored: String?) -> String {
        guard let stored, ROUTES.contains(stored) else { return UNKNOWN }
        return stored
    }

    /// A saved word as a profile keeps it when read back: any word of the shape `[a-z_]{1,32}`, else "".
    public static func kept(_ stored: String?) -> String {
        guard let stored else { return "" }
        let u = Array(stored.utf16)
        guard u.count >= 1, u.count <= 32, u.allSatisfy({ ($0 >= 0x61 && $0 <= 0x7A) || $0 == 0x5F }) else { return "" }
        return stored
    }

    /// The word a profile saves: nothing for unknown.
    public static func saved(_ route: String?) -> String {
        let r = known(route)
        return r == UNKNOWN ? "" : r
    }

    /// The route of a picked owner file: a helper's capture (the owner-file format and a capture time) takes the helper
    /// route it was picked on (CHROME_USB, DESKTOP_HELPER), else HELPER_FILE; any other text is SETUP_FILE.
    public static func ofFile(_ helper: String?, _ text: String?) -> String {
        guard let text else { return SETUP_FILE }
        let u = Array(text.utf16)
        let captured = jsonField(u, formatKey, formatValue) && jsonField(u, capturedKey, [0x22])
        if !captured { return SETUP_FILE }
        return helper == CHROME_USB || helper == DESKTOP_HELPER ? helper! : HELPER_FILE
    }

    /// The route reported: MADE for any key with a made key's record, else the saved word.
    public static func reported(_ stored: String?, _ madeRecord: String?) -> String {
        madeRecord != nil ? MADE : known(stored)
    }

    /// A made key's state from its record and whether the profile has a saved scooter address.
    public static func madeKey(_ stored: String?, _ madeRecord: String?, _ addressSaved: Bool) -> String {
        guard let madeRecord else { return known(stored) == MADE ? MADE_NO_RECORD : MADE_NONE }
        if addressSaved { return MADE_ACCEPTED }
        if !NewOwnerKey.offered(madeRecord) { return MADE_NOT_OFFERED }
        return NewOwnerKey.tie(madeRecord).isEmpty ? MADE_REFUSED : MADE_TIED
    }

    private static let formatKey = Array("\"format\"".utf16), formatValue = Array("\"navee-offline-owner-v1\"".utf16)
    private static let capturedKey = Array("\"captured_at_utc\"".utf16)

    /// Java's find() of `key\s*:\s*value` anywhere (case-sensitive).
    private static func jsonField(_ u: [UInt16], _ key: [UInt16], _ value: [UInt16]) -> Bool {
        var from = 0
        while let at = JavaChars.indexOf(u, key, from: from) {
            let colon = JavaChars.skipSpace(u, at + key.count)
            if colon < u.count && u[colon] == 0x3A {
                let v = JavaChars.skipSpace(u, colon + 1)
                if JavaChars.literal(u, v, value, fold: false) { return true }
            }
            from = at + 1
        }
        return false
    }
}
