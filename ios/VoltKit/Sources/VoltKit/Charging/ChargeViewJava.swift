// Java's float and double arithmetic that the charging views' ports keep (ChargingFit, ChargePictureFit, ChargeBarDrag
// and the rest): Math.round, the (int) cast and Math.min/max, with Java's NaN and signed-zero rules. Swift's own
// rounding and min/max differ at exactly those edges, so the ports call these instead.
import Foundation

enum ChargeViewJava {
    /// Java's Math.round(float): the closest int, ties toward positive infinity; NaN is 0; saturates.
    static func round(_ x: Float) -> Int {
        if x.isNaN { return 0 }
        if x >= 2147483647 { return Int(Int32.max) }
        if x <= -2147483648 { return Int(Int32.min) }
        let floor = x.rounded(.down)
        return Int(x - floor >= 0.5 ? floor + 1 : floor)
    }

    /// Java's Math.round(double): the closest long, ties toward positive infinity; NaN is 0; saturates.
    static func round(_ x: Double) -> Int64 {
        if x.isNaN { return 0 }
        if x >= 9.223372036854775807e18 { return Int64.max }
        if x <= -9.223372036854775808e18 { return Int64.min }
        let floor = x.rounded(.down)
        return Int64(x - floor >= 0.5 ? floor + 1 : floor)
    }

    /// Java's (int) cast of a double (or a float widened to one): toward zero, NaN is 0, saturating.
    static func int(_ x: Double) -> Int {
        if x.isNaN { return 0 }
        if x >= 2147483647 { return Int(Int32.max) }
        if x <= -2147483648 { return Int(Int32.min) }
        return Int(x.rounded(.towardZero))
    }

    /// Java's Math.min / Math.max for floats: NaN wins, -0.0 is below +0.0.
    static func min(_ a: Float, _ b: Float) -> Float {
        if a.isNaN || b.isNaN { return .nan }
        if a == 0 && b == 0 { return a.sign == .minus ? a : b }
        return a <= b ? a : b
    }
    static func max(_ a: Float, _ b: Float) -> Float {
        if a.isNaN || b.isNaN { return .nan }
        if a == 0 && b == 0 { return a.sign == .minus ? b : a }
        return a >= b ? a : b
    }
    static func min(_ a: Double, _ b: Double) -> Double { chMin(a, b) }
    static func max(_ a: Double, _ b: Double) -> Double { chMax(a, b) }
}
