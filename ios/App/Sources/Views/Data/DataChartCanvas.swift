// A Data chart's drawing (Ui.ChartView in history mode): four grid lines with the relative axis's marks on the left
// (44 points), the unit above, the line broken at every gap with a soft fill under each run, a lone point as a dot, up
// to six time labels that fit (ChartScale.labelStarts), and a touched point's value and time in a tag at the top.
// Live mode (the Ride page's recording chart, ChartView without setHistoryMode): the line also breaks where two points
// are more than 3.5 s apart, two time labels at most, and every time to the second.
import SwiftUI
import UIKit
import VoltKit

struct DataChartCanvas: View {
    let series: StatsChartSeries
    let color: Color
    /// The empty chart's words ("" while the first history answer is awaited: a spinner then).
    let empty: String
    let loading: Bool
    /// ChartView's live mode (the 3.5 s gap rule, times to the second, two time labels at most).
    var live = false
    /// The chart's height: ChartView's 210 dp minimum, or the live card's 180 dp.
    var height: CGFloat = 210
    /// What the chart shows, said first (a Home chart's reading and window: "Battery power · 15 minutes").
    var name: String? = nil
    @State private var selected: Int?

    var body: some View {
        GeometryReader { g in
            let frame = PlotFrame(size: g.size)
            ZStack {
                Canvas { context, size in draw(&context, PlotFrame(size: size)) }
                if loading { ProgressView().accessibilityHidden(true) }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { value in select(at: value.location.x, frame) })
        }
        .frame(minHeight: live ? nil : height)
        .frame(height: live ? height : nil)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
        .onChange(of: series.points.count) { _, count in if let s = selected, s >= count { selected = count > 0 ? count - 1 : nil } }
    }

    private var spoken: String { [name, described].compactMap { $0 }.joined(separator: ", ") }

    private var described: String {
        if loading { return L.statsChartLoading }
        if let s = selected, s < series.points.count {
            let p = series.points[s]
            return L.chartPointDescription(StatsChartSeries.number(p.value), StatsChartRules.unitSymbol(series.unit), detailTime(p.wallMs))
        }
        if series.points.isEmpty { return empty.isEmpty ? L.chartEmpty : empty }
        return L.chartDescription(series.points.count, StatsChartRules.unitSymbol(series.unit),
                                  series.axisNumber(series.range.min), series.axisNumber(series.range.max))
    }

    /// The words as wide as fits, ending in "…" when cut (TextUtils.TruncateAt.END).
    static func ellipsized(_ words: String, width: CGFloat, _ context: GraphicsContext) -> GraphicsContext.ResolvedText {
        func resolved(_ s: String) -> GraphicsContext.ResolvedText {
            context.resolve(Text(s).font(.system(size: 13)).foregroundStyle(VoltPalette.muted))
        }
        let unbounded = CGSize(width: CGFloat.infinity, height: CGFloat.infinity)
        let whole = resolved(words)
        if whole.measure(in: unbounded).width <= width { return whole }
        var cut = words
        while !cut.isEmpty {
            cut.removeLast()
            let shown = resolved(cut.trimmingCharacters(in: .whitespaces) + "…")
            if shown.measure(in: unbounded).width <= width { return shown }
        }
        return resolved("…")
    }

    struct PlotFrame {
        let left: CGFloat, right: CGFloat, top: CGFloat, bottom: CGFloat
        init(size: CGSize) { left = 44; right = size.width - 14; top = 40; bottom = size.height - 35 }
        var valid: Bool { right > left && bottom > top }
    }

    private func x(_ wall: Int64, _ f: PlotFrame) -> CGFloat {
        let span = Double(series.last - series.first)
        return f.left + CGFloat(Double(wall - series.first) / span) * (f.right - f.left)
    }
    private func y(_ value: Double, _ f: PlotFrame) -> CGFloat { f.bottom - CGFloat(series.range.fraction(value)) * (f.bottom - f.top) }

    private func select(at location: CGFloat, _ f: PlotFrame) {
        guard !series.points.isEmpty, f.valid else { return }
        let xx = max(f.left, min(f.right, location))
        let span = Double(series.last - series.first)
        let requested = series.first + Int64(Double((xx - f.left) / max(1, f.right - f.left)) * span)
        selected = series.nearest(requested)
    }

    private func draw(_ context: inout GraphicsContext, _ f: PlotFrame) {
        guard f.valid else { return }
        let small = Font.system(size: 10)
        for i in 0...3 {
            let yy = f.top + (f.bottom - f.top) * CGFloat(i) / 3
            context.stroke(Path { p in p.move(to: CGPoint(x: f.left, y: yy)); p.addLine(to: CGPoint(x: f.right, y: yy)) },
                           with: .color(VoltPalette.raised), lineWidth: 1)
            if !series.points.isEmpty {
                let mark = series.marks[i]
                context.draw(Text(mark).font(small).foregroundStyle(VoltPalette.muted), at: CGPoint(x: f.left - 7, y: yy), anchor: .trailing)
            }
        }
        if series.points.isEmpty {
            if !empty.isEmpty {
                // Ellipsized to the plot's width (ChartView: TextUtils.ellipsize), so a narrow Home card never cuts it.
                context.draw(DataChartCanvas.ellipsized(empty, width: f.right - f.left, context),
                             at: CGPoint(x: (f.left + f.right) / 2, y: (f.top + f.bottom) / 2))
            }
            return
        }
        drawTimeLabels(&context, f)
        drawLine(&context, f)
        if let s = selected, s < series.points.count { drawSelection(&context, f, series.points[s]) }
        else {
            context.draw(Text(StatsChartRules.unitSymbol(series.unit)).font(.system(size: 11)).foregroundStyle(VoltPalette.muted),
                         at: CGPoint(x: f.left, y: 22), anchor: .leading)
        }
    }

    /// ChartView's gapThresholdMs: 3.5 s live, none in history mode (only explicit gaps break the line).
    static func gapMs(live: Bool) -> Int64 { live ? 3500 : Int64.max }
    /// ChartView.setGapThresholdMs: a chart whose breaks are all marked in its points (the Ride page's live card, #969:
    /// RideLiveChart.points) sets Int64.max; nil keeps the mode's own rule.
    var gapThresholdMs: Int64? = nil
    /// Whether the line starts afresh at point `i` (ChartView.onDraw): the first point, a marked gap, or more than the
    /// gap threshold since the point before.
    static func breaks(_ points: [StatsChartPoint], _ i: Int, live: Bool, thresholdMs: Int64? = nil) -> Bool {
        i == 0 || points[i].gapBefore || points[i].wallMs - points[i - 1].wallMs > (thresholdMs ?? gapMs(live: live))
    }
    private func breaks(_ i: Int) -> Bool { DataChartCanvas.breaks(series.points, i, live: live, thresholdMs: gapThresholdMs) }

    private func drawLine(_ context: inout GraphicsContext, _ f: PlotFrame) {
        let zero = max(f.top, min(f.bottom, y(0, f)))
        var line = Path(), fill = Path()
        var previous: StatsChartPoint?
        for (i, p) in series.points.enumerated() {
            let point = CGPoint(x: x(p.wallMs, f), y: y(p.value, f))
            if previous == nil || breaks(i) {
                if let prev = previous { fill.addLine(to: CGPoint(x: x(prev.wallMs, f), y: zero)); fill.closeSubpath() }
                line.move(to: point); fill.move(to: CGPoint(x: point.x, y: zero)); fill.addLine(to: point)
            } else { line.addLine(to: point); fill.addLine(to: point) }
            previous = p
        }
        if let prev = previous { fill.addLine(to: CGPoint(x: x(prev.wallMs, f), y: zero)); fill.closeSubpath() }
        let gradient = Gradient(colors: [color.opacity(42.0 / 255), color.opacity(4.0 / 255)])
        context.fill(fill, with: .linearGradient(gradient, startPoint: CGPoint(x: 0, y: f.top), endPoint: CGPoint(x: 0, y: f.bottom)))
        context.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
        let points = series.points
        if points.count == 1 {
            dot(&context, CGPoint(x: x(points[0].wallMs, f), y: y(points[0].value, f)), 4, color)
            return
        }
        for i in points.indices {
            let gapBefore = breaks(i)
            let gapAfter = i == points.count - 1 || breaks(i + 1)
            if gapBefore && gapAfter { dot(&context, CGPoint(x: x(points[i].wallMs, f), y: y(points[i].value, f)), 2.5, color) }
        }
    }

    private func dot(_ context: inout GraphicsContext, _ at: CGPoint, _ r: CGFloat, _ color: Color) {
        context.fill(Path(ellipseIn: CGRect(x: at.x - r, y: at.y - r, width: r * 2, height: r * 2)), with: .color(color))
    }

    private func drawSelection(_ context: inout GraphicsContext, _ f: PlotFrame, _ p: StatsChartPoint) {
        let at = CGPoint(x: x(p.wallMs, f), y: y(p.value, f))
        context.stroke(Path { path in path.move(to: CGPoint(x: at.x, y: f.top)); path.addLine(to: CGPoint(x: at.x, y: f.bottom)) },
                       with: .color(color.opacity(75.0 / 255)), lineWidth: 1)
        dot(&context, at, 6, VoltPalette.surface)
        dot(&context, at, 3.5, color)
        let tip = series.tooltip(p, time: detailTime(p.wallMs))
        let width = min(f.right - f.left, measure(tip, 12, .medium) + 20)
        let start = max(f.left, min(f.right - width, at.x - width / 2))
        let box = CGRect(x: start, y: 4, width: width, height: 26)
        context.fill(Path(roundedRect: box, cornerRadius: 10), with: .color(VoltPalette.raised))
        context.draw(Text(tip).font(.system(size: 12, weight: .medium)).foregroundStyle(VoltPalette.text),
                     in: box.insetBy(dx: 8, dy: 5))
    }

    /// ChartView.drawTimeLabels: as many labels (6 down to 2) as fit without repeating; else the last time alone.
    private func drawTimeLabels(_ context: inout GraphicsContext, _ f: PlotFrame) {
        let width = Double(f.right - f.left)
        var labels: [String] = []
        var starts: [Double] = []
        for count in stride(from: live ? 2 : 6, through: 2, by: -1) {
            let style = live ? .seconds : series.timeStyle(labels: count)
            let texts = series.labelTimes(count).map { DataChartCanvas.time($0, style) }
            if Set(texts).count != texts.count { continue }
            let widths = texts.map { Double(measure($0, 10, .regular)) }
            if let fit = StatsChartSeries.labelStarts(width: width, widths: widths, gap: 12) { labels = texts; starts = fit; break }
        }
        if labels.isEmpty {
            let last = DataChartCanvas.time(series.last, live ? .seconds : series.timeStyle(labels: 2))
            labels = [last]
            starts = [max(0, width - Double(measure(last, 10, .regular)))]
        }
        for (i, label) in labels.enumerated() {
            context.draw(Text(label).font(.system(size: 10)).foregroundStyle(VoltPalette.muted),
                         at: CGPoint(x: f.left + CGFloat(starts[i]), y: f.bottom + 21), anchor: .leading)
        }
    }

    private func measure(_ text: String, _ size: CGFloat, _ weight: UIFont.Weight) -> CGFloat {
        (text as NSString).size(withAttributes: [.font: UIFont.systemFont(ofSize: size, weight: weight)]).width
    }

    /// Ui's chart patterns (CHART_TIME, CHART_CLOCK, CHART_DATE, CHART_DATE_CLOCK) in the rider's 12/24-hour choice.
    static func time(_ wall: Int64, _ style: StatsChartSeries.TimeStyle) -> String {
        let use24 = AppSettingsState.use24Hour
        let pattern: String
        switch style {
        case .seconds: pattern = use24 ? "HH:mm:ss" : "h:mm:ss a"
        case .clock: pattern = use24 ? "HH:mm" : "h:mm a"
        case .date: pattern = "MMM d"
        case .dateClock: pattern = use24 ? "MMM d HH:mm" : "MMM d h:mm a"
        }
        return format(wall, pattern)
    }

    private func detailTime(_ wall: Int64) -> String {
        if live { return DataChartCanvas.time(wall, .seconds) }
        return DataChartCanvas.format(wall, AppSettingsState.use24Hour ? "MMM d, yyyy HH:mm:ss" : "MMM d, yyyy h:mm:ss a")
    }

    static func format(_ wall: Int64, _ pattern: String) -> String {
        let f = DateFormatter()
        f.locale = AppSettingsState.displayLocale
        f.dateFormat = pattern
        return f.string(from: Date(timeIntervalSince1970: Double(wall) / 1000))
    }
}
