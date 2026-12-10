// One Data chart's series (StatsCharts.Card with Ui.ChartView in history mode): the history's saved points joined with
// the live tail the page collects while the reading is live, cut to the window, in the rider's units, thinned to the
// chart's 1600 points with every skipped gap kept, then its relative scale (ChartScale.range), axis numbers and the
// touched point's tooltip. The drawing itself is the app's (DataCharts.swift).
import Foundation

public struct StatsChartPoint: Equatable, Sendable {
    public let wallMs: Int64
    public let value: Double
    public let gapBefore: Bool
    public init(wallMs: Int64, value: Double, gapBefore: Bool) { self.wallMs = wallMs; self.value = value; self.gapBefore = gapBefore }
}

/// The live tail one chart keeps between history answers (StatsCharts.Card's tail and wasLive).
public struct StatsChartTail: Equatable, Sendable {
    public private(set) var points: [HistoryPoint] = []
    public private(set) var wasLive = false
    public init() {}

    /// A shown chart's update (StatsCharts.Card.update): a live reading newer than the tail's last point is added (a
    /// gap before it when the reading wasn't live at the last update, or more than its freshness has passed), then the
    /// tail keeps at most 120 points from the last two minutes (or the window, if shorter).
    public mutating func update(key: String, reading: HistoryReading?, windowMs: Int64, wallNow: Int64) {
        let live = reading.map { $0.live && $0.number != nil } ?? false
        if live, let reading, let number = reading.number {
            let lastWall = points.last?.wallMs
            if lastWall == nil || reading.capturedWallMs > lastWall! {
                var gap = !wasLive
                if let lastWall, reading.capturedWallMs - lastWall > HistoryCatalog.freshnessMs(key) { gap = true }
                points.append(HistoryPoint(wallMs: reading.capturedWallMs, value: number, gapBefore: gap))
            }
        }
        wasLive = live
        let span: Int64 = windowMs == 0 ? StatsChartRules.tailSpanMs : Swift.min(windowMs, StatsChartRules.tailSpanMs)
        while let first = points.first, points.count > StatsChartRules.tailPoints || first.wallMs < wallNow - span {
            points.removeFirst()
        }
    }

    /// A new window or source: nothing kept (StatsCharts.Card.reset).
    public mutating func reset() { points = []; wasLive = false }
}

public struct StatsChartSeries: Equatable, Sendable {
    /// Ui.ChartView.MAX_POINTS.
    public static let maxPoints = 1600

    public let points: [StatsChartPoint]
    /// The stored unit code ("mph", "V"); "" for none.
    public let unit: String
    public let range: ChartScale.Range
    /// The time axis's ends (a single point spans a second).
    public let first: Int64, last: Int64

    /// StatsCharts.Card.draw: the saved points in the window, then the tail's points after the last saved one, each in
    /// the rider's units, through ChartView.set.
    public static func make(key: String, saved: [HistoryPoint], tail: [HistoryPoint], windowMs: Int64, wallNow: Int64,
                            units: String, temperature: String) -> StatsChartSeries {
        var joined: [StatsChartPoint] = []
        let lastSaved: Int64 = saved.last?.wallMs ?? Int64.min
        let from: Int64 = wallNow - windowMs
        for p in saved where windowMs == 0 || p.wallMs >= from {
            joined.append(StatsChartPoint(wallMs: p.wallMs, value: StatsChartRules.number(key, p.value, units: units, temperature: temperature), gapBefore: p.gapBefore))
        }
        for p in tail where p.wallMs > lastSaved && (windowMs == 0 || p.wallMs >= from) {
            joined.append(StatsChartPoint(wallMs: p.wallMs, value: StatsChartRules.number(key, p.value, units: units, temperature: temperature), gapBefore: p.gapBefore))
        }
        return StatsChartSeries(joined, unit: StatsChartRules.unit(key, units: units, temperature: temperature))
    }

    /// Ui.ChartView.set and updateScale: at most 1600 evenly picked points (a gap or a non-finite value among the skipped
    /// ones marks a gap before the next kept one), sorted by time, one point per time (the later kept), and the relative
    /// scale of their values.
    /// `metric` and `absolute`: ChartView.setAxis (a Home chart widget's Y axis choice); Data's charts leave them out.
    public init(_ source: [StatsChartPoint], unit: String, metric: String = "", absolute: Bool = false) {
        var kept: [StatsChartPoint] = []
        let count = Swift.min(StatsChartSeries.maxPoints, source.count)
        var previousIndex = -1
        for i in 0..<count {
            let index: Int = count <= 1 ? 0 : Int(Int64(i) * Int64(source.count - 1) / Int64(count - 1))
            let point = source[index]
            var gap = false
            if previousIndex + 1 <= index {
                for skipped in (previousIndex + 1)...index {
                    let candidate = source[skipped]
                    if candidate.gapBefore || !candidate.value.isFinite { gap = true }
                }
            }
            if point.value.isFinite {
                kept.append(StatsChartPoint(wallMs: point.wallMs, value: point.value, gapBefore: gap))
                previousIndex = index
            }
        }
        // Collections.sort is stable: equal times keep their order.
        let sorted: [StatsChartPoint] = kept.enumerated().sorted { a, b in
            a.element.wallMs != b.element.wallMs ? a.element.wallMs < b.element.wallMs : a.offset < b.offset
        }.map(\.element)
        var unique = sorted
        var i = unique.count - 2
        while i >= 0 {
            if unique[i].wallMs == unique[i + 1].wallMs { unique.remove(at: i) }
            i -= 1
        }
        points = unique
        self.unit = unit
        var start: Int64 = 0, end: Int64 = 1
        if let f = unique.first, let l = unique.last {
            start = f.wallMs
            end = l.wallMs == f.wallMs ? f.wallMs + 1000 : l.wallMs
        }
        first = start
        last = end
        var low = 0.0, high = 1.0
        if let f = unique.first {
            low = f.value; high = f.value
            for p in unique { low = Swift.min(low, p.value); high = Swift.max(high, p.value) }
        }
        range = ChartScale.range(metric: metric, unit: unit, absolute: absolute, low: low, high: high)
    }

    /// The axis's four marks, top to bottom (ChartView.onDraw: three intervals on a relative axis).
    public var marks: [String] { (0...3).map { axisNumber(range.at(1 - Double($0) / 3)) } }

    /// Ui.ChartView.axisNumber: thousands as "k" when either end reaches 1000, as many decimals as the mark step needs
    /// (up to 6), a value under half the last digit as 0. Uses log10 and pow.
    public func axisNumber(_ value: Double) -> String {
        let scale: Double = Swift.max(Swift.abs(range.min), Swift.abs(range.max)) >= 1000 ? 1000 : 1
        let half: Double = range.max / scale / 2 - range.min / scale / 2
        let step: Double = half * (2.0 / 3)
        let wanted: Double = (-log10(step)).rounded(.up)
        let decimals: Int = Swift.max(0, Swift.min(6, StatsChartSeries.javaInt(wanted)))
        var scaled = value / scale
        if Swift.abs(scaled) < pow(10, Double(-decimals)) / 2 { scaled = 0 }
        let suffix = scale == 1000 ? TextCatalog.string("ui_chart_thousands_suffix") : ""
        return Fmt.decimal(.us, scaled, decimals) + suffix
    }

    /// Ui.ChartView.number: the touched point's value ("12.3k", "450", "3.2").
    public static func number(_ value: Double) -> String {
        let absolute = Swift.abs(value)
        let suffix = TextCatalog.string("ui_chart_thousands_suffix")
        if absolute >= 10000 { return TextCatalog.string("ui_chart_thousands", Fmt.decimal(.us, value / 1000, 0), suffix) }
        if absolute >= 1000 { return TextCatalog.string("ui_chart_thousands", Fmt.decimal(.us, value / 1000, 1), suffix) }
        if absolute >= 100 { return Fmt.decimal(.us, value, 0) }
        return Fmt.decimal(.us, value == 0 ? 0 : value, 1)
    }

    /// The touched point's line (ui_chart_tooltip): value, unit symbol, and its time.
    public func tooltip(_ point: StatsChartPoint, time: String) -> String {
        let n = StatsChartSeries.number(point.value)
        if unit.isEmpty { return TextCatalog.string("ui_chart_tooltip_unitless", n, time) }
        return TextCatalog.string("ui_chart_tooltip", n, StatsChartRules.unitSymbol(unit), time)
    }

    /// The point nearest a time on the axis (ChartView.onTouchEvent: the earlier of two equally near).
    public func nearest(_ wallMs: Int64) -> Int? {
        guard !points.isEmpty else { return nil }
        var low = 0, high = points.count - 1
        while low < high {
            let mid = (low + high) / 2
            if points[mid].wallMs < wallMs { low = mid + 1 } else { high = mid }
        }
        if low > 0 && Swift.abs(points[low - 1].wallMs - wallMs) <= Swift.abs(points[low].wallMs - wallMs) { return low - 1 }
        return low
    }

    /// The time labels' format (ChartView.axisTime in history mode) for `count` labels across the axis.
    public enum TimeStyle: Equatable, Sendable { case seconds, clock, dateClock, date }
    public func timeStyle(labels count: Int) -> TimeStyle {
        let span = last - first
        if span / Int64(Swift.max(1, count - 1)) >= 86_400_000 { return .date }
        if span >= 86_400_000 { return .dateClock }
        return span < 120_000 ? .seconds : .clock
    }

    /// The label times for `count` labels (ChartView.drawTimeLabels: from first to last, evenly).
    public func labelTimes(_ count: Int) -> [Int64] {
        guard count >= 2 else { return [last] }
        let span = Double(last - first)
        return (0..<count).map { first + Int64(span * (Double($0) / Double(count - 1))) }
    }

    /// ChartScale.labelStarts: where 2 to 6 time labels start so each sits under its tick, inside the plot, with `gap`
    /// between neighbours; nil when they don't fit.
    public static func labelStarts(width: Double, widths: [Double], gap: Double) -> [Double]? {
        guard width.isFinite, width > 0, widths.count >= 2, widths.count <= 6 else { return nil }
        var starts: [Double] = []
        for (i, size) in widths.enumerated() {
            guard size.isFinite, size >= 0, size <= width else { return nil }
            let tick = width * Double(i) / Double(widths.count - 1)
            let start = Swift.max(0, Swift.min(width - size, tick - size / 2))
            if i > 0 && start < starts[i - 1] + widths[i - 1] + Swift.max(0, gap) { return nil }
            starts.append(start)
        }
        return starts
    }

    /// Java's (int) cast of a double: toward zero, NaN as 0, saturating.
    static func javaInt(_ x: Double) -> Int {
        if x.isNaN { return 0 }
        if x >= 2_147_483_647 { return 2_147_483_647 }
        if x <= -2_147_483_648 { return -2_147_483_648 }
        return Int(x.rounded(.towardZero))
    }
}
