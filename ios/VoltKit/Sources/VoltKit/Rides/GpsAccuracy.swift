// The ride graph's GPS accuracy line (Android's GpsAccuracy, its graph part, and GpsAccuracyText's graph text): each
// fix's reported accuracy in feet (miles and Both) or metres, on a scale whose top the typical fix decides, a violet
// dotted line, "±12 ft" at the cursor, whole-number axis marks with "≥40" on top when a few worse fixes draw at the edge.
import Foundation

public enum GpsAccuracy {
    /// The graph line's key, remembered in ride_chart_series like the other lines (off unless chosen).
    public static let key = "gps_accuracy"
    public static let feetPerMetre = 3.280839895
    /// The line's colour: a violet none of the eight ride lines use; dotted (chart index 8).
    public static let color: UInt32 = 0xff9f7fe0
    public static let chartIndex = 8
    /// The lowest top the scale uses (10 m, 30 ft), so a ride of good fixes doesn't look noisy.
    static let floorMetres = 10.0, floorFeet = 30.0

    public static func unit(_ feet: Bool) -> String { feet ? "ft" : "m" }
    /// A reported accuracy in the shown unit.
    public static func shown(_ metres: Double, _ feet: Bool) -> Double { feet ? metres * feetPerMetre : metres }

    /// The whole number shown after "±": rounded, never 0 for a fix that reported any radius (0 only for one that said 0).
    public static func whole(_ value: Double) -> Int64 {
        if !value.isFinite || value <= 0 { return 0 }
        return Swift.max(1, RideJava.round(value))
    }

    /// GpsAccuracy.scale: 0 at the bottom (lower reads as better), a top that covers the largest value unless that is
    /// more than half again the 95th percentile (then 1.5 x the 95th percentile; worse fixes draw at the top edge),
    /// never below the floor, rounded up to four even steps of 1, 2, 3 or 5 x 10^n.
    public static func scale(_ shownValues: [Double], feet: Bool) -> ChartScale.Range {
        let sorted = shownValues.filter { $0.isFinite && $0 >= 0 }.sorted()
        let floor = feet ? floorFeet : floorMetres
        var wanted = floor
        if let max = sorted.last {
            let p95 = sorted[Int((0.95 * Double(sorted.count - 1)).rounded(.down))]
            wanted = Swift.max(floor, Swift.min(max, Swift.max(floor, p95 * 1.5)))
        }
        return ChartScale.Range(0, niceTop(wanted * 1.05))
    }

    /// The smallest top of four whole, even steps (1, 2, 3 or 5 x 10^n each) that reaches value.
    static func niceTop(_ value: Double) -> Double {
        if !value.isFinite || value <= 4 { return 4 }
        let step = value / 4, magnitude = pow(10, (log10(step)).rounded(.down)), scaled = step / magnitude
        let nice: Double = scaled <= 1 ? 1 : scaled <= 2 ? 2 : scaled <= 3 ? 3 : scaled <= 5 ? 5 : 10
        let top = 4 * nice * magnitude
        return top.isFinite ? top : Double.greatestFiniteMagnitude
    }

    /// GpsAccuracyText.sample: the graph's sample text, "±12 ft".
    public static func sampleText(_ shown: Double, unit: String) -> String {
        TextCatalog.string("fmt_quantity", TextCatalog.string("readings_accuracy_value", String(whole(shown))), unit)
    }

    /// GpsAccuracyText.axis: a whole number; the top mark reads "≥40" when values above the scale draw at its edge.
    public static func axisText(_ series: RideChartData.Series, _ value: Double) -> String {
        let number = String(RideJava.round(Swift.max(0, value)))
        let top = value >= series.scale.max - abs(series.scale.max) * 1e-9
        return top && series.clipsAbove ? TextCatalog.string("readings_chart_axis_at_least", number) : number
    }
}
