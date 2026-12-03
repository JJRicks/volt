// Java's text conversions where a charge journal needs them byte for byte: Double.toString (every number a journal,
// its facts line and the export write), Double.parseDouble, Long.parseLong and Integer.parseInt (every number they
// read), String.matches for the journal's id and profile patterns, and BufferedReader.readLine. Internal to VoltKit.
import Foundation

public enum ChargeJava {
    /// Java's Double.toString: the shortest digits that read back to the same double (Swift computes those), laid out
    /// as Java does: plain decimal from 10^-3 up to 10^7 with at least one digit after the point, otherwise
    /// "d.dddE±n". (JDK 18 and older can print a longer digit string for a few doubles; Volt's journals hold readings
    /// with a few decimals and their products, which print the same either way: the parity cases check every one.)
    public static func double(_ x: Double) -> String {
        if x.isNaN { return "NaN" }
        if x.isInfinite { return x < 0 ? "-Infinity" : "Infinity" }
        if x == 0 { return x.sign == .minus ? "-0.0" : "0.0" }
        // Java's one documented exception to the shortest digits: Double.MIN_VALUE prints with two.
        if abs(x) == Double.leastNonzeroMagnitude { return x < 0 ? "-4.9E-324" : "4.9E-324" }
        let negative = x < 0
        // Swift's description: shortest round-trip digits, as "123.45", "1e-05" or "1.2345e+20".
        var text = "\(abs(x))"
        var exponent = 0
        if let e = text.firstIndex(where: { $0 == "e" || $0 == "E" }) {
            exponent = Int(text[text.index(after: e)...])!
            text = String(text[..<e])
        }
        var integer = text, fraction = ""
        if let dot = text.firstIndex(of: ".") { integer = String(text[..<dot]); fraction = String(text[text.index(after: dot)...]) }
        // value = 0.digits × 10^point
        var digits = integer + fraction
        var point = integer.count + exponent
        while digits.first == "0" { digits.removeFirst(); point -= 1 }
        while digits.last == "0" { digits.removeLast() }
        if digits.isEmpty { return negative ? "-0.0" : "0.0" }
        let magnitude = abs(x)
        var out: String
        if magnitude >= 1e-3 && magnitude < 1e7 {
            if point <= 0 {
                out = "0." + String(repeating: "0", count: -point) + digits
            } else if point >= digits.count {
                out = digits + String(repeating: "0", count: point - digits.count) + ".0"
            } else {
                let split = digits.index(digits.startIndex, offsetBy: point)
                out = String(digits[..<split]) + "." + String(digits[split...])
            }
        } else {
            let head = String(digits.first!), tail = String(digits.dropFirst())
            out = head + "." + (tail.isEmpty ? "0" : tail) + "E" + String(point - 1)
        }
        return negative ? "-" + out : out
    }

    /// Java's Double.parseDouble for decimal text (leading and trailing characters at or below a space trimmed, an
    /// optional sign, "NaN", "Infinity", digits with an optional exponent, an optional f/F/d/D suffix). Nil where Java
    /// throws. Hexadecimal floating-point text, which Volt never writes, is refused (Java would read it).
    static func parseDouble(_ raw: String) -> Double? {
        let scalars = Array(raw.unicodeScalars)
        var start = 0, end = scalars.count
        while start < end && scalars[start].value <= 0x20 { start += 1 }
        while end > start && scalars[end - 1].value <= 0x20 { end -= 1 }
        if start == end { return nil }
        var text = String(String.UnicodeScalarView(scalars[start..<end]))
        var sign = ""
        if text.first == "+" || text.first == "-" { sign = text.first == "-" ? "-" : ""; text.removeFirst() }
        if text == "NaN" { return .nan }
        if text == "Infinity" { return sign == "-" ? -.infinity : .infinity }
        if let last = text.last, "fFdD".contains(last) { text.removeLast() }
        // digits [. digits] [e [sign] digits], with at least one digit in the mantissa
        var sawDigit = false, sawDot = false, sawExponent = false, exponentDigits = false, index = text.startIndex
        while index < text.endIndex {
            let c = text[index]
            if c.isASCII && c.isNumber { if sawExponent { exponentDigits = true } else { sawDigit = true } }
            else if c == "." && !sawDot && !sawExponent { sawDot = true }
            else if (c == "e" || c == "E") && !sawExponent && sawDigit { sawExponent = true
                let next = text.index(after: index)
                if next < text.endIndex && (text[next] == "+" || text[next] == "-") { index = next }
            } else { return nil }
            index = text.index(after: index)
        }
        if !sawDigit || sawExponent && !exponentDigits { return nil }
        return Double(sign + text)
    }

    /// Java's Long.parseLong: an optional sign and decimal digits within the long range; nil where Java throws.
    static func parseLong(_ text: String) -> Int64? {
        var digits = Substring(text)
        if digits.first == "-" || digits.first == "+" { digits = digits.dropFirst() }
        guard !digits.isEmpty, digits.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return Int64(text.first == "+" ? String(text.dropFirst()) : text)
    }

    /// Java's Integer.parseInt.
    static func parseInt(_ text: String) -> Int? {
        guard let value = parseLong(text), value >= Int64(Int32.min), value <= Int64(Int32.max) else { return nil }
        return Int(value)
    }

    /// [A-Za-z0-9_-]{1,128}: a scooter ID the store records under.
    static func validProfile(_ profile: String?) -> Bool {
        guard let profile else { return false }
        let units = profile.utf16
        return (1...128).contains(units.count) && units.allSatisfy {
            ($0 >= 0x41 && $0 <= 0x5a) || ($0 >= 0x61 && $0 <= 0x7a) || ($0 >= 0x30 && $0 <= 0x39) || $0 == 0x5f || $0 == 0x2d
        }
    }

    /// [a-f0-9-]{36}: a recording's id.
    static func validId(_ id: String?) -> Bool {
        guard let id else { return false }
        let units = id.utf16
        return units.count == 36 && units.allSatisfy { ($0 >= 0x61 && $0 <= 0x66) || ($0 >= 0x30 && $0 <= 0x39) || $0 == 0x2d }
    }

    /// BufferedReader.readLine over UTF-8 text: lines end at \n, \r or \r\n; a final line without one still counts.
    static func lines(_ text: String) -> [String] {
        var result: [String] = []
        var current = String.UnicodeScalarView()
        var afterReturn = false
        var pending = false
        for scalar in text.unicodeScalars {
            if afterReturn && scalar == "\n" { afterReturn = false; continue }
            afterReturn = false
            if scalar == "\n" || scalar == "\r" {
                result.append(String(current)); current = String.UnicodeScalarView(); pending = false
                afterReturn = scalar == "\r"
            } else { current.append(scalar); pending = true }
        }
        if pending { result.append(String(current)) }
        return result
    }

    /// The text of a Java String: its length in UTF-16 units.
    static func length(_ text: String) -> Int { text.utf16.count }
}
