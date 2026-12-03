// Java's character rules for the setup parsers, over UTF-16 code units as Java's String holds them. Java's Pattern and
// Swift's Regex or NSRegularExpression disagree on \s, \w, case folding and line terminators, so the setup patterns are
// matched by hand (OwnerIdentityParser, KeyRoute) with exactly java.util.regex's meaning, proven on the golden grid
// (ios/Parity/setup-v1.json).

enum JavaChars {
    /// Java's \s without UNICODE_CHARACTER_CLASS: [ \t\n\x0B\f\r].
    static func isSpace(_ c: UInt16) -> Bool { c == 0x20 || (c >= 0x09 && c <= 0x0D) }

    /// Java's \w without UNICODE_CHARACTER_CLASS: [a-zA-Z_0-9].
    static func isWord(_ c: UInt16) -> Bool {
        if c == 0x5F { return true }
        if c >= 0x30 && c <= 0x39 { return true }
        return (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A)
    }

    /// [0-9a-f] under CASE_INSENSITIVE (ASCII only, as without UNICODE_CASE).
    static func isHex(_ c: UInt16) -> Bool {
        (c >= 0x30 && c <= 0x39) || (c >= 0x41 && c <= 0x46) || (c >= 0x61 && c <= 0x66)
    }

    static func hexValue(_ c: UInt16) -> Int {
        if c >= 0x30 && c <= 0x39 { return Int(c) - 0x30 }
        if c >= 0x41 && c <= 0x46 { return Int(c) - 0x41 + 10 }
        return Int(c) - 0x61 + 10
    }

    /// ASCII.toLower: only A-Z change.
    static func lower(_ c: UInt16) -> UInt16 { c >= 0x41 && c <= 0x5A ? c + 0x20 : c }

    /// A Java line terminator (not UNIX_LINES): \n, \r, U+0085, U+2028, U+2029.
    static func isTerminator(_ c: UInt16) -> Bool { c == 0x0A || c == 0x0D || c == 0x85 || c == 0x2028 || c == 0x2029 }

    /// `$` under MULTILINE at `i`: the end, or before a line terminator, but never between \r and \n.
    static func dollar(_ u: [UInt16], _ i: Int) -> Bool {
        if i >= u.count { return true }
        let c = u[i]
        if c == 0x0A { return !(i > 0 && u[i - 1] == 0x0D) }
        return c == 0x0D || c == 0x85 || c == 0x2028 || c == 0x2029
    }

    /// `^` under MULTILINE at `i`: never at the end; at the start, or after a line terminator but not inside \r\n.
    static func caret(_ u: [UInt16], _ i: Int) -> Bool {
        if i >= u.count { return false }
        if i == 0 { return true }
        let p = u[i - 1]
        guard isTerminator(p) else { return false }
        return !(p == 0x0D && u[i] == 0x0A)
    }

    /// The index after a run of \s from `i`.
    static func skipSpace(_ u: [UInt16], _ i: Int) -> Int {
        var p = i
        while p < u.count && isSpace(u[p]) { p += 1 }
        return p
    }

    /// Whether `literal` (ASCII, given in lower case) is at `i`, case-insensitively when `fold`.
    static func literal(_ u: [UInt16], _ i: Int, _ literal: [UInt16], fold: Bool) -> Bool {
        guard i >= 0, i + literal.count <= u.count else { return false }
        for k in 0..<literal.count {
            let c = fold ? lower(u[i + k]) : u[i + k]
            if c != literal[k] { return false }
        }
        return true
    }

    /// String.trim(): drops leading and trailing units at or below U+0020.
    static func trim(_ u: ArraySlice<UInt16>) -> [UInt16] {
        var start = u.startIndex, end = u.endIndex
        while start < end && u[start] <= 0x20 { start += 1 }
        while end > start && u[end - 1] <= 0x20 { end -= 1 }
        return Array(u[start..<end])
    }

    /// String.indexOf(String) over code units, from `from`.
    static func indexOf(_ u: [UInt16], _ needle: [UInt16], from: Int = 0) -> Int? {
        guard !needle.isEmpty, u.count >= needle.count, from <= u.count - needle.count else { return nil }
        var i = max(0, from)
        while i <= u.count - needle.count {
            if literal(u, i, needle, fold: false) { return i }
            i += 1
        }
        return nil
    }

    /// Matcher.find() over the whole input: `matchAt` tries one start and gives the match's end and its group (a
    /// range), or nil. Each search starts where the last match ended (one further after an empty match).
    static func findAll(_ u: [UInt16], _ matchAt: ([UInt16], Int) -> (end: Int, group: Range<Int>)?) -> [Range<Int>] {
        var result: [Range<Int>] = []
        var from = 0
        while from <= u.count {
            var found: (end: Int, group: Range<Int>)?
            var start = from
            while start <= u.count {
                if let m = matchAt(u, start) { found = m; break }
                start += 1
            }
            guard let m = found else { break }
            result.append(m.group)
            from = m.end > start ? m.end : start + 1
        }
        return result
    }

    static func units(_ text: String) -> [UInt16] { Array(text.utf16) }

    static func string(_ u: ArraySlice<UInt16>) -> String { String(decoding: u, as: UTF16.self) }

    /// Upper-case ASCII hex text from code units already checked to be hex.
    static func upperHex(_ u: ArraySlice<UInt16>) -> String {
        String(decoding: u.map { $0 >= 0x61 && $0 <= 0x7A ? $0 - 0x20 : $0 }, as: UTF16.self)
    }

    static func hex(_ bytes: [UInt8], upper: Bool) -> String {
        let digits: [UInt8] = upper ? Array("0123456789ABCDEF".utf8) : Array("0123456789abcdef".utf8)
        var out: [UInt8] = []
        out.reserveCapacity(bytes.count * 2)
        for b in bytes {
            out.append(digits[Int(b >> 4)])
            out.append(digits[Int(b & 15)])
        }
        return String(decoding: out, as: UTF8.self)
    }
}
