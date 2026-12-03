// Reading an owner key from text: OwnerIdentityParser.java, every rule. A typed key (twelve hex digits, or six byte
// pairs with one separator throughout, or MadeKeyPrompt's two rows), a setup file's fields (owner_identity or identity,
// role, "Shared-user option"), or checksum-verified owner-check frames on "Send authData:" lines. Anything else is
// refused. The patterns are matched by hand with java.util.regex's meaning (JavaChars). Parity: ios/Parity/setup-v1.json.
//
// Android has no QR route: its keys come typed or pasted on setup's identity step, from a picked file, from the official
// app (capture), made new or restored. On the iPhone a scanned QR code's text goes into the identity step's field and is
// read exactly as typed or pasted text is (identityStep, then KeyRoute.ofIdentityInput names the route). Nothing here
// throws, logs or describes itself with key bytes: a refusal is a kind, and a result's description is "hidden".

public enum OwnerIdentityParser {
    /// The longest input read (UTF-16 code units, as Java's String.length()).
    public static let maxInput = 1_048_576

    /// Why a text was refused. Java throws IllegalArgumentException with English ids; a screen shows the catalog text
    /// (SetupException.shown), `textKey` here.
    public enum Refusal: String, Error, CaseIterable, Sendable, CustomStringConvertible, CustomDebugStringConvertible {
        case emptyOrTooLarge = "EMPTY_OR_TOO_LARGE"
        case needHex = "NEED_HEX"
        case noIdentity = "NO_IDENTITY"
        case unsupportedRole = "UNSUPPORTED_ROLE"
        /// More than one identity or role (Java's ConflictingIdentityException).
        case conflicting = "CONFLICTING"

        /// The text catalog key a setup screen shows for it.
        public var textKey: String {
            switch self {
            case .emptyOrTooLarge: return "owner_setup_empty_or_large"
            case .needHex: return "owner_setup_need_hex"
            case .noIdentity: return "owner_setup_no_identity"
            case .unsupportedRole: return "owner_setup_unsupported_role"
            case .conflicting: return "owner_setup_conflicting"
            }
        }

        public var description: String { rawValue }
        public var debugDescription: String { rawValue }
    }

    /// An accepted key: 12 upper-case hex digits and the role (0 owner, 1 shared user). Never printed.
    public struct Result: Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible {
        public let identity: String
        public let role: Int

        public init(identity: String, role: Int) {
            self.identity = identity
            self.role = role
        }

        public var description: String { "hidden" }
        public var debugDescription: String { "hidden" }
    }

    /// OwnerIdentityParser.parse: the key and role in `input`, or the refusal Java throws.
    public static func parse(_ input: String?) throws -> Result {
        // The size check comes before any copy: an oversized paste is refused without converting it.
        guard let input, input.utf16.count <= maxInput else { throw Refusal.emptyOrTooLarge }
        let u = JavaChars.units(input)
        let trimmed = JavaChars.trim(u[...])
        if trimmed.isEmpty { throw Refusal.emptyOrTooLarge }
        if trimmed.count == 12 && trimmed.allSatisfy(JavaChars.isHex) {
            return Result(identity: JavaChars.upperHex(trimmed[...]), role: 0)
        }
        if let written = written(trimmed) { return Result(identity: written, role: 0) }

        var explicitId: String?
        let ids = JavaChars.findAll(u, idField)
        for group in ids {
            let value = JavaChars.upperHex(u[group])
            if let id = explicitId, id != value { throw Refusal.conflicting }
            explicitId = value
        }
        if JavaChars.findAll(u, idKey).count != ids.count { throw Refusal.needHex }
        if let explicitId { return Result(identity: explicitId, role: try explicitRole(u)) }

        var found: Result?
        for line in lines(u) {
            guard let captured = capture(line) else { continue }
            if let f = found, f.identity != captured.identity || f.role != captured.role { throw Refusal.conflicting }
            found = captured
        }
        guard let found else { throw Refusal.noIdentity }
        return found
    }

    /// The parse as an optional, for a screen's live check.
    public static func accepts(_ input: String?) -> Bool { (try? parse(input)) != nil }

    // MARK: setup's identity step

    /// What setup's identity step makes of its field as the rider types, pastes or scans (OnboardingScreen's update and
    /// parseIdentity): `parsed` is what Save would keep (nil: Save disabled), `typing` while the field holds up to twelve
    /// hex digits with separators, `display` the digits the boxes show, `invalid` the "hex only" warning.
    public struct IdentityStep: Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible {
        public let parsed: Result?
        public let typing: Bool
        public let display: String
        public let invalid: Bool
        public var description: String { "hidden" }
        public var debugDescription: String { "hidden" }
    }

    /// OnboardingScreen.parseIdentity: blank is nothing; twelve hex digits once separators (Java's \s, colon, dash)
    /// are removed are a typed key, however they were spaced; only hex digits so far is still typing (nothing yet);
    /// anything else is read whole by parse, and a refusal is nothing.
    public static func identityStepParse(_ raw: String?) -> Result? {
        guard let raw else { return nil }
        let u = JavaChars.units(raw)
        if JavaChars.trim(u[...]).isEmpty { return nil }
        let compact = u.filter { !(JavaChars.isSpace($0) || $0 == 0x3A || $0 == 0x2D) }
        if compact.allSatisfy(JavaChars.isHex) {
            return compact.count == 12 ? try? parse(JavaChars.string(compact[...])) : nil
        }
        return try? parse(raw)
    }

    /// The identity step's whole state for the field's text.
    public static func identityStep(_ raw: String) -> IdentityStep {
        let u = JavaChars.units(raw)
        let compact = u.filter { !(JavaChars.isSpace($0) || $0 == 0x3A || $0 == 0x2D) }
        let parsed = identityStepParse(raw)
        let typing = compact.count <= 12 && compact.allSatisfy(JavaChars.isHex)
        let display = typing ? JavaChars.upperHex(compact[...]) : parsed?.identity ?? ""
        let invalid = !typing && parsed == nil && !JavaChars.trim(u[...]).isEmpty
        return IdentityStep(parsed: parsed, typing: typing, display: display, invalid: invalid)
    }

    // MARK: the written form

    /// OwnerIdentityParser.written: six byte pairs with one separator (space, colon or dash) throughout, the whole
    /// trimmed input; with spaces, also two rows of three bytes (one LF or CRLF in place of the fourth space).
    static func written(_ trimmed: [UInt16]) -> String? {
        var text = trimmed
        if text.count == 18 && text[8] == 0x0D && text[9] == 0x0A { text.remove(at: 8) }
        if text.count == 17 && text[8] == 0x0A && text[2] == 0x20 { text[8] = 0x20 }
        guard text.count == 17 else { return nil }
        let separator = text[2]
        guard separator == 0x20 || separator == 0x3A || separator == 0x2D else { return nil }
        var key: [UInt16] = []
        for i in 0..<17 {
            let c = text[i]
            if i % 3 == 2 {
                guard c == separator else { return nil }
                continue
            }
            guard JavaChars.isHex(c) else { return nil }
            key.append(c)
        }
        return JavaChars.upperHex(key[...])
    }

    // MARK: the setup file's fields

    private static let identityLabels: [[UInt16]] = [
        "\"owner_identity\"", "owner_identity", "owner" + " " + "identity", "\"identity\"", "identity"].map(JavaChars.units)
    private static let roleLabels: [[UInt16]] = ["\"role\"", "role"].map(JavaChars.units)
    private static let sharedLabel = JavaChars.units("shared-user" + " " + "option")

    /// `(?<![\w])(?:labels)\s*:` at `i`: the index after the colon.
    private static func labelColon(_ u: [UInt16], _ i: Int, _ labels: [[UInt16]], _ rest: ([UInt16], Int) -> Int?) -> Int? {
        if i > 0 && JavaChars.isWord(u[i - 1]) { return nil }
        for label in labels where JavaChars.literal(u, i, label, fold: true) {
            let p = JavaChars.skipSpace(u, i + label.count)
            guard p < u.count, u[p] == 0x3A else { continue }
            if let end = rest(u, p + 1) { return end }
        }
        return nil
    }

    /// The field's tail lookahead `(?="?(?:\s*(?:[,}\r\n]|$)))` at `i` (MULTILINE `$`).
    private static func fieldEnd(_ u: [UInt16], _ i: Int) -> Bool {
        var starts = [i]
        if i < u.count && u[i] == 0x22 { starts.insert(i + 1, at: 0) }
        for s in starts {
            let last = JavaChars.skipSpace(u, s)
            var p = last
            while p >= s {
                if p >= u.count { return true }
                let c = u[p]
                if c == 0x2C || c == 0x7D || c == 0x0D || c == 0x0A || JavaChars.dollar(u, p) { return true }
                p -= 1
            }
        }
        return false
    }

    /// `\s*"?(value)` then the tail, after a colon at `p`: the value's range, or nil.
    private static func fieldValue(_ u: [UInt16], _ p: Int, _ length: Int, _ valid: (UInt16) -> Bool) -> Range<Int>? {
        let q = JavaChars.skipSpace(u, p)
        var starts = [q]
        if q < u.count && u[q] == 0x22 { starts.insert(q + 1, at: 0) }
        for s in starts {
            guard s + length <= u.count, u[s..<(s + length)].allSatisfy(valid) else { continue }
            if fieldEnd(u, s + length) { return s..<(s + length) }
        }
        return nil
    }

    /// ID_FIELD: `(?im)(?<![\w])(?:labels)\s*:\s*"?([0-9a-f]{12})(?=…)`.
    private static func idField(_ u: [UInt16], _ i: Int) -> (end: Int, group: Range<Int>)? {
        var group: Range<Int>?
        let end = labelColon(u, i, identityLabels) { u, p in
            guard let g = fieldValue(u, p, 12, JavaChars.isHex) else { return nil }
            group = g
            return g.upperBound
        }
        guard let end, let group else { return nil }
        return (end, group)
    }

    /// ID_KEY: `(?i)(?<![\w])(?:labels)\s*:`.
    private static func idKey(_ u: [UInt16], _ i: Int) -> (end: Int, group: Range<Int>)? {
        guard let end = labelColon(u, i, identityLabels, { _, p in p }) else { return nil }
        return (end, i..<end)
    }

    /// ROLE_FIELD: `(?im)(?<![\w])(?:"role"|role)\s*:\s*"?([01])(?=…)`.
    private static func roleField(_ u: [UInt16], _ i: Int) -> (end: Int, group: Range<Int>)? {
        var group: Range<Int>?
        let end = labelColon(u, i, roleLabels) { u, p in
            guard let g = fieldValue(u, p, 1, { $0 == 0x30 || $0 == 0x31 }) else { return nil }
            group = g
            return g.upperBound
        }
        guard let end, let group else { return nil }
        return (end, group)
    }

    /// ROLE_KEY: `(?i)(?<![\w])(?:"role"|role)\s*:`.
    private static func roleKey(_ u: [UInt16], _ i: Int) -> (end: Int, group: Range<Int>)? {
        guard let end = labelColon(u, i, roleLabels, { _, p in p }) else { return nil }
        return (end, i..<end)
    }

    /// SHARED_FIELD: `(?im)^\s*Shared-user option\s*:\s*(ON|OFF)\s*$`; the group is ON or OFF.
    private static func sharedField(_ u: [UInt16], _ i: Int) -> (end: Int, group: Range<Int>)? {
        guard JavaChars.caret(u, i) else { return nil }
        let l = JavaChars.skipSpace(u, i)
        guard JavaChars.literal(u, l, sharedLabel, fold: true) else { return nil }
        let colon = JavaChars.skipSpace(u, l + sharedLabel.count)
        guard colon < u.count, u[colon] == 0x3A else { return nil }
        let v = JavaChars.skipSpace(u, colon + 1)
        for word in [JavaChars.units("on"), JavaChars.units("off")] where JavaChars.literal(u, v, word, fold: true) {
            let after = v + word.count
            var p = JavaChars.skipSpace(u, after)
            while p >= after {
                if JavaChars.dollar(u, p) { return (p, v..<after) }
                p -= 1
            }
        }
        return nil
    }

    /// OwnerIdentityParser.explicitRole.
    private static func explicitRole(_ u: [UInt16]) throws -> Int {
        var role = -1
        let roles = JavaChars.findAll(u, roleField)
        for group in roles {
            let value = u[group.lowerBound] == 0x31 ? 1 : 0
            if role != -1 && role != value { throw Refusal.conflicting }
            role = value
        }
        if JavaChars.findAll(u, roleKey).count != roles.count { throw Refusal.unsupportedRole }
        // Java's ^\s* retries the same run of white space from every line start inside it (quadratic on a file of blank
        // lines); an attempt from inside a run that already failed fails the same way, so it is skipped (same answers).
        var failedFrom = -1, failedAt = -1
        let shared: ([UInt16], Int) -> (end: Int, group: Range<Int>)? = { u, i in
            if i >= failedFrom && i <= failedAt { return nil }
            if let m = sharedField(u, i) { return m }
            if JavaChars.caret(u, i) { failedFrom = i; failedAt = JavaChars.skipSpace(u, i) }
            return nil
        }
        for group in JavaChars.findAll(u, shared) {
            let value = group.count == 2 ? 1 : 0
            if role != -1 && role != value { throw Refusal.conflicting }
            role = value
        }
        return role == -1 ? 0 : role
    }

    // MARK: owner-check frames

    private static let authMarker = JavaChars.units("S" + "end" + " " + "authData:")

    /// input.split("\\r?\\n").
    private static func lines(_ u: [UInt16]) -> [[UInt16]] {
        var result: [[UInt16]] = []
        var start = 0
        for i in 0..<u.count where u[i] == 0x0A {
            let end = i > start && u[i - 1] == 0x0D ? i - 1 : i
            result.append(Array(u[start..<end]))
            start = i + 1
        }
        result.append(Array(u[start...]))
        return result
    }

    /// One line's owner-check frame, when it is a whole, checksum-verified owner check; nil to skip the line.
    private static func capture(_ line: [UInt16]) -> Result? {
        guard let at = JavaChars.indexOf(line, authMarker) else { return nil }
        var candidate = JavaChars.trim(line[(at + authMarker.count)...])
        if candidate.first == 0x5B {
            guard let end = JavaChars.indexOf(candidate, [0x5D]) else { return nil }
            candidate = JavaChars.trim(candidate[1..<end])
        }
        guard let p = frameBytes(candidate), p.count == 17 else { return nil }
        guard p[0] == 0x55, p[1] == 0xAA, p[2] == 0, p[3] == 0x30, p[4] == 9, p[5] <= 4, p[6] <= 1, p[13] == 0,
              p[15] == 0xFE, p[16] == 0xFD else { return nil }
        var sum = 0
        for i in 0..<14 { sum += Int(p[i]) }
        guard UInt8(sum & 255) == p[14] else { return nil }
        return Result(identity: JavaChars.hex(Array(p[7..<13]), upper: true), role: Int(p[6]))
    }

    /// `(?i)[0-9a-f]{2}(?:[\s:-]*[0-9a-f]{2}){16}` as a whole match, then Protocol.fromHex: 17 bytes, or nil.
    private static func frameBytes(_ c: [UInt16]) -> [UInt8]? {
        var bytes: [UInt8] = []
        var i = 0
        while i < c.count {
            if !bytes.isEmpty {
                while i < c.count && (JavaChars.isSpace(c[i]) || c[i] == 0x3A || c[i] == 0x2D) { i += 1 }
            }
            guard i + 1 < c.count, JavaChars.isHex(c[i]), JavaChars.isHex(c[i + 1]) else { return nil }
            bytes.append(UInt8(JavaChars.hexValue(c[i]) << 4 | JavaChars.hexValue(c[i + 1])))
            i += 2
            if bytes.count > 17 { return nil }
        }
        return bytes.count == 17 ? bytes : nil
    }
}
