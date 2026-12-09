// The live recording card's chart (RidesScreen.activeCard's chips and ChartView, refreshActive's liveChart.set): the
// four choices saved as ride_chart_key, the recording's preview points for the chosen reading (RidesScreen.points),
// and its unit (chartUnit). The drawing is the app's (DataChartCanvas in live mode).

public enum RideLiveChart {
    /// RidesScreen's liveKeys, in the chips' order: Power, Speed, Voltage, Battery %.
    public static let keys = ["power_w", "speed_kmh", "voltage_v", "battery_percent"]
    /// The chips' words.
    public static let labelKeys = ["rides_chart_power", "rides_chart_speed", "rides_chart_voltage", "rides_chart_battery"]

    /// The chip shown chosen for a saved key: an unknown key shows Power (liveChoice starts at 0).
    public static func choice(_ saved: String?) -> Int { saved.flatMap { keys.firstIndex(of: $0) } ?? 0 }

    /// The saved key as the chart reads it: what was saved, Power when nothing was (chartKey's default). An unknown saved
    /// key reads as power in points() and chartUnit (their last branch), as on Android.
    public static func key(_ saved: String?) -> String { saved ?? "power_w" }

    /// RidesScreen.points: each point with the chosen reading (speed in mph unless the units are km), in time order as
    /// stored; points without it are left out. The line breaks where the recording does (RideChartData.live: a new
    /// segment or a missing reading), marked as a gap before the point, and nowhere else: the live card's chart has no
    /// time rule (#969), since the preview's points grow 4 s or more apart on a long ride.
    public static func points(_ source: [RideStore.Point], key: String, units: String) -> [StatsChartPoint] {
        let imperial = units != "km"
        var result: [StatsChartPoint] = []
        for p in source {
            let value: Double? = key == "voltage_v" ? p.voltageV : key == "speed_kmh" ? p.speedKmh
                : key == "battery_percent" ? p.batteryPercent : p.powerW
            guard let value else { continue }
            let shown = key == "speed_kmh" && imperial ? value / RideStore.kmPerMile : value
            result.append(StatsChartPoint(wallMs: p.wallMs, value: shown, gapBefore: false))
        }
        // The same points, numbered by run: a recorded gap or a missing reading starts a new one.
        let runs = RideChartData.live(source, key: key, imperial: imperial)
        let count = Swift.min(result.count, runs.count)
        if count > 1 {
            for i in 1..<count where runs[i].segment != runs[i - 1].segment {
                result[i] = StatsChartPoint(wallMs: result[i].wallMs, value: result[i].value, gapBefore: true)
            }
        }
        return result
    }

    /// RidesScreen.chartUnit: V, %, mph or km/h, else W.
    public static func unit(_ key: String, units: String) -> String {
        key == "voltage_v" ? "V" : key == "battery_percent" ? "%" : key == "speed_kmh" ? (units != "km" ? "mph" : "km/h") : "W"
    }

    /// The chart's series: the points through ChartView.set (thinning, order, scale).
    public static func series(_ source: [RideStore.Point], key: String, units: String) -> StatsChartSeries {
        StatsChartSeries(points(source, key: key, units: units), unit: unit(key, units: units))
    }
}
