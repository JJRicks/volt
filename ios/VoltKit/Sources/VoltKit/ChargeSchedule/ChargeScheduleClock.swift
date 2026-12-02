// The date and time rules ChargeScheduleController takes from Java's TimeZone, Calendar and java.time, done here with
// Foundation's TimeZone for the offsets and plain integer arithmetic for local dates (the proleptic Gregorian calendar
// java.time uses), so they agree on every system with the same zone rules.
//
// - offsetMs: TimeZone.getOffset(ms), the zone's whole offset (daylight time included) at an instant.
// - hour/minute/second of an instant: Calendar.getInstance(zone) with setTimeInMillis, which applies that offset.
// - validOffsets: ZoneRules.getValidOffsets(LocalDateTime): none in a spring gap, two in an autumn repeat.
// - gapInstant: LocalDateTime.atZone(id) in a gap, moved later by the gap's length (the offset from before it).
// - doubles saved in a record: Double.toString and Double.parseDouble.
import Foundation

enum ChargeScheduleClock {
    static func date(_ ms: Int64) -> Date { Date(timeIntervalSince1970: TimeInterval(JavaMath.floorDiv(ms, 1000))) }
    /// TimeZone.getOffset(ms), in milliseconds.
    static func offsetMs(_ zone: TimeZone, _ ms: Int64) -> Int64 { Int64(zone.secondsFromGMT(for: date(ms))) * 1000 }
    /// Milliseconds since the local epoch (the instant as the zone's wall clock reads it).
    static func local(_ zone: TimeZone, _ ms: Int64) -> Int64 { ms + offsetMs(zone, ms) }
    /// Calendar's HOUR_OF_DAY * 60 + MINUTE.
    static func minuteOfDay(_ zone: TimeZone, _ ms: Int64) -> Int { Int(JavaMath.floorMod(local(zone, ms), 86_400_000) / 60_000) }
    /// Calendar's MINUTE != 0 || SECOND != 0.
    static func offWholeHour(_ zone: TimeZone, _ ms: Int64) -> Bool { JavaMath.floorMod(local(zone, ms), 3_600_000) / 1000 != 0 }
    /// The local date of an instant, as days since 1970-01-01.
    static func epochDay(_ zone: TimeZone, _ ms: Int64) -> Int64 { JavaMath.floorDiv(local(zone, ms), 86_400_000) }

    /// The offsets (ms) a local wall time (ms since the local epoch) has in the zone, earliest instant first: one
    /// normally, none in a gap, two in a repeated hour. Offsets lie within ±18 h, so the instants lie within 18 h of the wall time.
    static func validOffsets(_ zone: TimeZone, _ wall: Int64) -> [Int64] {
        let span: Int64 = 18 * 3_600_000
        var candidates: [Int64] = []
        for probe in [wall - span, wall + span] {
            let o = offsetMs(zone, probe)
            if !candidates.contains(o) { candidates.append(o) }
        }
        // Earliest instant first: the larger offset is the earlier instant.
        return candidates.filter { offsetMs(zone, wall - $0) == $0 }.sorted(by: >)
    }
    /// LocalDateTime.atZone in a gap: the wall time pushed later by the gap, i.e. read with the offset from before it.
    static func gapInstant(_ zone: TimeZone, _ wall: Int64) -> Int64 {
        // The offset before the gap is the one in force 18 h before the wall time (one transition per window).
        wall - offsetMs(zone, wall - 18 * 3_600_000)
    }
}

/// Java's Double.toString and Double.parseDouble, Integer.parseInt, Long.parseLong and Boolean.parseBoolean, for the
/// saved record's text. JavaText itself (modified UTF-8, String.trim, compareTo) is in Backup/JavaData.swift.
extension JavaText {
    /// Double.toString: plain decimals from 10^-3 up to 10^7 (always one digit after the point), else d.dddE±n. The
    /// digits are the shortest that read back the same; JDK 19+ prints those, older JDKs and Android can print a longer
    /// form for a rare value, which reads back to the same double.
    static func double(_ d: Double) -> String {
        if d.isNaN { return "NaN" }
        if d.isInfinite { return d < 0 ? "-Infinity" : "Infinity" }
        if d == 0 { return d.sign == .minus ? "-0.0" : "0.0" }
        let sign = d < 0 ? "-" : ""
        var text = "\(abs(d))"
        var exponent = 0
        if let e = text.firstIndex(where: { $0 == "e" || $0 == "E" }) {
            exponent = Int(text[text.index(after: e)...].replacingOccurrences(of: "+", with: ""))!
            text = String(text[..<e])
        }
        let point = text.firstIndex(of: ".").map { text.distance(from: text.startIndex, to: $0) } ?? text.count
        var digits = Array(text.replacingOccurrences(of: ".", with: ""))
        // value = 0.digits × 10^(point + exponent)
        var decimalExponent = point + exponent
        while digits.first == "0" { digits.removeFirst(); decimalExponent -= 1 }
        while digits.count > 1 && digits.last == "0" { digits.removeLast() }
        let a = abs(d)
        if a >= 1e-3 && a < 1e7 {
            var whole: String, fraction: String
            if decimalExponent <= 0 {
                whole = "0"; fraction = String(repeating: "0", count: -decimalExponent) + String(digits)
            } else if decimalExponent >= digits.count {
                whole = String(digits) + String(repeating: "0", count: decimalExponent - digits.count); fraction = "0"
            } else {
                whole = String(digits[..<decimalExponent]); fraction = String(digits[decimalExponent...])
            }
            if fraction.isEmpty { fraction = "0" }
            return sign + whole + "." + fraction
        }
        let rest = digits.count > 1 ? String(digits[1...]) : "0"
        return sign + String(digits[0]) + "." + rest + "E" + String(decimalExponent - 1)
    }

    /// Double.parseDouble for decimal text: surrounding characters up to U+0020 trimmed, an optional sign, "NaN",
    /// "Infinity", digits with an optional point and exponent, and an optional f/F/d/D suffix. Nil where Java throws.
    /// Java's hexadecimal form is not read (no Volt record holds one).
    static func parseDouble(_ raw: String) -> Double? {
        let scalars = Array(raw.unicodeScalars)
        var lo = 0, hi = scalars.count
        while lo < hi && scalars[lo].value <= 0x20 { lo += 1 }
        while hi > lo && scalars[hi - 1].value <= 0x20 { hi -= 1 }
        var text = String(String.UnicodeScalarView(scalars[lo..<hi]))
        var sign = 1.0
        if text.hasPrefix("+") || text.hasPrefix("-") { if text.hasPrefix("-") { sign = -1 }; text.removeFirst() }
        if text == "NaN" { return .nan }
        if text == "Infinity" { return sign * .infinity }
        if let last = text.last, "fFdD".contains(last) { text.removeLast() }
        // digits [. digits] [e [sign] digits], at least one digit in the mantissa
        var i = text.startIndex, mantissaDigits = 0
        while i < text.endIndex, text[i].isASCII, text[i].isNumber { i = text.index(after: i); mantissaDigits += 1 }
        if i < text.endIndex, text[i] == "." { i = text.index(after: i); while i < text.endIndex, text[i].isASCII, text[i].isNumber { i = text.index(after: i); mantissaDigits += 1 } }
        if mantissaDigits == 0 { return nil }
        if i < text.endIndex, text[i] == "e" || text[i] == "E" {
            i = text.index(after: i)
            if i < text.endIndex, text[i] == "+" || text[i] == "-" { i = text.index(after: i) }
            var expDigits = 0
            while i < text.endIndex, text[i].isASCII, text[i].isNumber { i = text.index(after: i); expDigits += 1 }
            if expDigits == 0 { return nil }
        }
        if i != text.endIndex { return nil }
        guard let value = Double(text) else { return nil }
        return sign * value
    }
    /// Long.parseLong: an optional sign and ASCII digits, within 64 bits.
    static func parseLong(_ text: String) -> Int64? {
        var body = Substring(text)
        if body.first == "+" { body.removeFirst(); if body.first == "-" || body.first == "+" { return nil } }
        guard !body.isEmpty, body.allSatisfy({ $0.isASCII && ($0.isNumber || $0 == "-") }) else { return nil }
        return Int64(body)
    }
    /// Integer.parseInt: as parseLong, within 32 bits.
    static func parseInt(_ text: String) -> Int? {
        guard let v = parseLong(text), v >= Int64(Int32.min), v <= Int64(Int32.max) else { return nil }
        return Int(v)
    }
    /// Boolean.parseBoolean: "true" in any case, anything else false.
    static func parseBoolean(_ text: String) -> Bool { text.lowercased() == "true" }
}
