// The full chart's axis and timeline labels (RideChartView.axisNumber, number, time, tickTime): each series' own axis
// numbers (speed to one place, others by size: none from 100, one from 10, two below; near-zero shown as 0), and the
// timeline's "m:ss" ticks, "m:ss.t" when ticks are under a second apart. Axis numbers in the shown language
// (Fmt.locale(Locale.US): ASCII in English); the timeline keeps Locale.US.
import Foundation

public enum RideChartLabels {
    /// An axis number for the series (RideChartView.axisNumber).
    public static func axisNumber(unit: String, _ value: Double) -> String {
        if unit == "mph" || unit == "km/h" { return Fmt.decimal(.us, abs(value) < 0.05 ? 0 : value, 1) }
        return number(value)
    }
    /// RideChartView.number.
    public static func number(_ value: Double) -> String {
        let v = abs(value) < 0.005 ? 0 : value
        return Fmt.decimal(.us, v, abs(v) >= 100 ? 0 : abs(v) >= 10 ? 1 : 2)
    }
    /// "m:ss" from the ride's start (RideChartView.time): whole seconds, never below 0.
    public static func time(_ ms: Double) -> String {
        let seconds = Swift.max(0, javaLong(ms / 1000))
        return String(seconds / 60) + ":" + (seconds % 60 < 10 ? "0" : "") + String(seconds % 60)
    }
    /// A timeline tick (RideChartView.tickTime): tenths when ticks are under a second apart.
    public static func tickTime(_ ms: Double, spacingMs: Double) -> String {
        if spacingMs >= 1000 { return time(ms) }
        let tenths = Swift.max(0, javaLong((ms / 100 + 0.5).rounded(.down)))
        let seconds = tenths / 10 % 60
        return String(tenths / 600) + ":" + (seconds < 10 ? "0" : "") + String(seconds) + "." + String(tenths % 10)
    }
    /// Java's (long) cast: toward zero, NaN as 0, saturating at Long's ends.
    static func javaLong(_ x: Double) -> Int64 {
        if x.isNaN { return 0 }
        if x >= 9_223_372_036_854_775_807 { return .max }
        if x <= -9_223_372_036_854_775_808 { return .min }
        return Int64(x.rounded(.towardZero))
    }
}
