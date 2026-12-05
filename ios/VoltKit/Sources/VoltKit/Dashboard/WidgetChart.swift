// Home's chart widgets (DashboardScreen.Tile.refreshChart, drawChart): Live trend, History chart and Reported health.
// The saved history of the widget's window, then (Live trend only) the points this screen saw live, each one live
// reading newer than the last: a gap before it when the reading wasn't live at the last look or more than 20 s passed,
// at most 900, none older than the window. The line goes grey when a Live trend's reading stops being live.

import Foundation

public enum WidgetChart {
    /// A Live trend's gap: more than this between two live readings (Android's 20000 ms).
    public static let liveGapMs: Int64 = 20_000
    /// The live points kept (livePoints' 900).
    public static let livePointsMax = 900
    /// How often the saved history is asked for again (refreshChart's 10 s).
    public static let queryEveryMs: Int64 = 10_000

    /// The reading a chart widget draws: Reported health's is the battery's health.
    public static func key(_ widget: DashboardConfig.Widget) -> String {
        widget.type == "health" ? "battery_health_percent" : widget.metric
    }

    /// Live trend's points from this screen: the live reading's value at its capture time.
    public struct Tail: Equatable, Sendable {
        public private(set) var points: [HistoryPoint] = []
        /// Whether the reading was live at the last look (wasLive).
        public private(set) var wasLive = false
        public init() {}

        /// `clearedWall`: when the scooter's history was last cleared; a reading captured then or before never joins the
        /// tail (#819 r2 F01).
        public mutating func update(_ reading: HistoryReading?, windowMs: Int64, wallNow: Int64, clearedWall: Int64 = 0) {
            let reading = reading.flatMap { $0.capturedWallMs > clearedWall ? $0 : nil }
            let live = reading.map { $0.live && $0.number != nil } ?? false
            if live, let r = reading, let number = r.number, points.last.map({ r.capturedWallMs > $0.wallMs }) ?? true {
                let gap = !wasLive || (points.last.map { r.capturedWallMs - $0.wallMs > WidgetChart.liveGapMs } ?? false)
                points.append(HistoryPoint(wallMs: r.capturedWallMs, value: number, gapBefore: gap))
            }
            wasLive = live
            while let first = points.first, first.wallMs < wallNow - windowMs || points.count > WidgetChart.livePointsMax {
                points.removeFirst()
            }
        }

        public mutating func reset() { points = []; wasLive = false }
    }

    /// drawChart: the saved points before the first live one, then the live ones, in the rider's units, on the widget's
    /// Y axis (relative or absolute).
    public static func series(key: String, saved: [HistoryPoint], live: [HistoryPoint], absolute: Bool,
                              units: String, temperature: String) -> StatsChartSeries {
        let tailStart = live.first?.wallMs ?? Int64.max
        var points: [StatsChartPoint] = []
        for p in saved where p.wallMs < tailStart {
            points.append(StatsChartPoint(wallMs: p.wallMs, value: StatsChartRules.number(key, p.value, units: units, temperature: temperature),
                                          gapBefore: p.gapBefore))
        }
        for p in live {
            points.append(StatsChartPoint(wallMs: p.wallMs, value: StatsChartRules.number(key, p.value, units: units, temperature: temperature),
                                          gapBefore: p.gapBefore))
        }
        return StatsChartSeries(points, unit: StatsChartRules.unit(key, units: units, temperature: temperature), metric: key, absolute: absolute)
    }

    /// After a disconnect a Live trend's line turns grey (no "Last seen" line).
    public static func frozen(type: String, wasLive: Bool, hasPoints: Bool) -> Bool { type == "live" && !wasLive && hasPoints }

    /// DashboardWords.windowName: "30 minutes", "24 hours", "7 days".
    public static func windowName(_ ms: Int64) -> String {
        let count = ms / (ms < 3_600_000 ? 60_000 : ms < 86_400_000 ? 3_600_000 : 86_400_000)
        let key = ms < 3_600_000 ? "dashboard_window_name_minutes" : ms < 86_400_000 ? "dashboard_window_name_hours" : "dashboard_window_name_days"
        return TextCatalog.plural(key, Int(count), Int(count))
    }
}
