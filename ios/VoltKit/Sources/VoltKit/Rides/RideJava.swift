// Java's arithmetic where it differs from Swift's, for the range and ride ports: Math.round, Math.min and Math.max on
// doubles (signed zeros and NaN), and String's UTF-16 trimming. Internal to VoltKit.
import Foundation

enum RideJava {
    /// Java's Math.round(double): the closest long, ties toward positive infinity (floor(x + 1/2) computed exactly).
    /// NaN is 0; values past the long range saturate.
    static func round(_ x: Double) -> Int64 {
        if x.isNaN { return 0 }
        if x >= 9.223372036854775807e18 { return Int64.max }
        if x <= -9.223372036854775808e18 { return Int64.min }
        let floor = x.rounded(.down)
        return Int64(x - floor >= 0.5 ? floor + 1 : floor)
    }

    /// Java's (int) cast of a double: NaN is 0, out-of-range values saturate.
    static func intCast(_ x: Double) -> Int {
        if x.isNaN { return 0 }
        if x >= 2147483647 { return Int(Int32.max) }
        if x <= -2147483648 { return Int(Int32.min) }
        return Int(x.rounded(.towardZero))
    }

    /// Java's Math.min(double, double): NaN wins, and -0.0 is smaller than 0.0.
    static func min(_ a: Double, _ b: Double) -> Double {
        if a.isNaN || b.isNaN { return .nan }
        if a == 0 && b == 0 { return a.sign == .minus ? a : b }
        return a <= b ? a : b
    }

    /// Java's Math.max(double, double): NaN wins, and 0.0 is larger than -0.0.
    static func max(_ a: Double, _ b: Double) -> Double {
        if a.isNaN || b.isNaN { return .nan }
        if a == 0 && b == 0 { return a.sign == .plus ? a : b }
        return a >= b ? a : b
    }

    /// Java's Math.signum.
    static func signum(_ x: Double) -> Double { x.isNaN || x == 0 ? x : (x > 0 ? 1 : -1) }

    static func finite(_ value: Double?) -> Bool { value.map { $0.isFinite } ?? false }

    /// RideStore.trim: at most `max` UTF-16 units, never splitting a surrogate pair; nil is "".
    static func trim(_ s: String?, _ max: Int) -> String {
        guard let s else { return "" }
        let units = Array(s.utf16)
        if units.count <= max { return s }
        var end = max
        if end > 0 && UTF16.isLeadSurrogate(units[end - 1]) && UTF16.isTrailSurrogate(units[end]) { end -= 1 }
        return String(decoding: units[0..<end], as: UTF16.self)
    }

    /// Long.parseLong for a string that matches -?[0-9]{1,19} (RideStore.parseLong); nil otherwise.
    static func parseLong(_ value: String?) -> Int64? {
        guard let value, !value.isEmpty else { return nil }
        var digits = Substring(value)
        if digits.first == "-" { digits = digits.dropFirst() }
        guard (1...19).contains(digits.count), digits.allSatisfy({ $0 >= "0" && $0 <= "9" }) else { return nil }
        return Int64(value)
    }
}
