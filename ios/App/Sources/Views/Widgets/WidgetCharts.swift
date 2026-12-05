// Home's chart widgets (DashboardScreen.Tile: Live trend, History chart, Reported health) on Data's chart drawing
// (DataChartCanvas, #743). Their points are VoltKit's WidgetChart: the window's saved history, asked for again every
// 10 s, then Live trend's own live points; the simulation's are its sample history. The line is the widget's colour,
// grey once a Live trend's reading stops being live. Live trend and History chart name their reading and window under
// the chart ("Battery power · 30 minutes", the reading left out when the title already says it; "Sample · …" in the
// simulation). Reported health shows the health percentage with the reported charges and rated capacity beside it (under
// it in a narrow card) over the chart.

import SwiftUI
import VoltKit

/// One chart widget's data: the saved points of its window and its live tail, and the history query under way.
final class WidgetChartState: ObservableObject {
    @Published var saved: [HistoryPoint] = []
    @Published var tail = WidgetChart.Tail()
    @Published var loaded = false
    var queriedAt: Int64 = -WidgetChart.queryEveryMs
    var querying = false
    private(set) var generation = 0
    /// The reading and window the points are for: a change starts again.
    var shape = ""

    func reset() {
        generation += 1
        querying = false
        queriedAt = -WidgetChart.queryEveryMs
        saved = []
        tail.reset()
        loaded = false
    }
}

struct WidgetChartWidget: View {
    let widget: DashboardConfig.Widget
    @ObservedObject var connection: ScooterConnection
    let readings: WidgetReadings
    @EnvironmentObject private var model: AppModel
    @AppStorage(UnitPreferences.unitsKey) private var units = UnitPreferences.unitsDefault
    @AppStorage(UnitPreferences.temperatureKey) private var temperature = UnitPreferences.temperatureDefault
    @StateObject private var data = WidgetChartState()

    var body: some View {
        let key: String = WidgetChart.key(widget)
        let context = DataChartContext(connection, fallbackProfile: nil)
        let simulating: Bool = context.readings.simulating
        // The simulation's sample history is drawn as the card is drawn (nothing to ask for); real history comes from
        // the query that update() makes.
        let saved: [HistoryPoint] = simulating ? WidgetChartWidget.sample(key, context, windowMs: widget.windowMs) : data.saved
        let tail: [HistoryPoint] = widget.type == "live" && !simulating ? data.tail.points : []
        let series: StatsChartSeries = WidgetChart.series(key: key, saved: saved, live: tail, absolute: widget.absoluteAxis,
                                                          units: units, temperature: temperature)
        let frozen: Bool = !simulating && WidgetChart.frozen(type: widget.type, wasLive: data.tail.wasLive, hasPoints: !series.points.isEmpty)
        let loading: Bool = !simulating && !data.loaded && series.points.isEmpty
        let rungs: [String] = WidgetChartWidget.caption(widget, key: key, simulating: simulating)
        let ink: Color = frozen ? VoltPalette.muted : WidgetCard.ink(widget)
        chart(series, ink: ink, loading: loading, rungs: rungs, key: key, context: context)
            .onAppear { update(context) }
            .onChange(of: context.readings[key]) { (_: HistoryReading?, _: HistoryReading?) in update(context) }
            .onChange(of: widget.windowMs) { (_: Int64, _: Int64) in update(context) }
            .onChange(of: widget.metric) { (_: String, _: String) in update(context) }
            // This scooter's history cleared: the live tail and the saved window go with it (#819 r1 F05).
            .onChange(of: connection.historyClears) { (_: Int, _: Int) in
                data.reset()
                update(context)
            }
            // While shown, the window moves on its own, as refreshChart's every-10-s ask does, so points age out even when
            // no reading arrives (a disconnect; #819 r1 F04).
            // Keyed on the reading and window too: a restored layout keeps a chart's id but may change its reading, and
            // the tick must ask for the chart now shown (#819 r2 F02).
            .task(id: WidgetChartWidget.tickKey(widget)) { await tick() }
    }

    /// DashboardScreen: the chart 140 dp tall (Reported health's 190) in the card's scrolling body, never squeezed below
    /// its plot (#819 r1 F01); the caption under it, said with the chart.
    private func chart(_ series: StatsChartSeries, ink: Color, loading: Bool, rungs: [String], key: String,
                       context: DataChartContext) -> some View {
        let height: CGFloat = WidgetChartWidget.chartHeight(widget.type)
        let empty: String = loading ? "" : TextCatalog.string("dashboard_no_readings")
        return VStack(alignment: .leading, spacing: 4) {
            if widget.type == "health" { WidgetHealthTop(readings: readings, context: context) }
            DataChartCanvas(series: series, color: ink, empty: empty, loading: loading, height: height, name: rungs.first)
                .frame(height: height)
                // No tooltip on the chart itself (Reported health's caveat is on its title and value): Android's ChartView
                // shows none on touch, and a long press would end a held scrub (#921 r1 F02).
                .onGeometryChange(for: CGSize.self) { $0.size } action: { WidgetChartWidget.laidOut[widget.id] = $0 }
            if widget.type != "health" {
                WidgetLabel(rungs: rungs, glyph: WidgetReadings.glyph(key), glyphText: WidgetChart.windowName(widget.windowMs))
                    // The caption's full first rung ("Battery power · 30 minutes"), as setLabels' tooltip; its short form
                    // keeps the reading's name (#921 r1 F03).
                    .widgetTooltip(optional: rungs.first,
                                   short: WidgetChartWidget.tooltipShort(widget, key: key, simulating: context.readings.simulating))
            }
        }
    }

    /// Each chart's laid-out size by widget id, for the tests (as SettingTile.drawn).
    nonisolated(unsafe) static var laidOut: [String: CGSize] = [:]

    /// The refresh task's identity: the chart's id, reading and window, so a chart restored under the same id with
    /// another reading starts a new task for it (#819 r2 F02).
    static func tickKey(_ widget: DashboardConfig.Widget) -> String {
        widget.id + "|" + WidgetChart.key(widget) + "|" + String(widget.windowMs)
    }

    /// DashboardScreen's chart heights: Live trend and History chart 140 dp, Reported health 190.
    static func chartHeight(_ type: String) -> CGFloat { type == "health" ? 190 : 140 }

    private func tick() async {
        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: UInt64(WidgetChart.queryEveryMs) * 1_000_000)
            if Task.isCancelled { return }
            update(DataChartContext(connection, fallbackProfile: nil))
        }
    }

    /// service.simulationHistory: the simulation's sample points for the window, ending now.
    static func sample(_ key: String, _ context: DataChartContext, windowMs: Int64) -> [HistoryPoint] {
        let wall = Int64(Date().timeIntervalSince1970 * 1000)
        return StatsChartRules.simulationHistory(key, base: context.readings[key]?.number, from: wall - windowMs, to: wall,
                                                 value: context.simulationValue)
    }

    /// refreshChart: the simulation's sample history; else Live trend's live point, and the saved window every 10 s.
    private func update(_ context: DataChartContext) {
        let key = WidgetChart.key(widget)
        let shape = key + "|" + String(widget.windowMs) + "|" + (context.profile ?? "")
        if data.shape != shape { data.shape = shape; data.reset() }
        let wall = Int64(Date().timeIntervalSince1970 * 1000)
        let reading = context.readings[key]
        if context.readings.simulating { return }
        // A reading reported before this scooter's last history clear never joins the tail, as the history no longer
        // holds it (#819 r2 F01; the connection's own monotonic clear time, #841 r1).
        if widget.type == "live" {
            let since: HistoryReading? = connection.reportedSinceClear(key) ? reading : nil
            data.tail.update(since, windowMs: widget.windowMs, wallNow: wall)
        }
        guard let profile = context.profile else { data.loaded = true; return }
        let now = Int64(ProcessInfo.processInfo.systemUptime * 1000)
        guard !data.querying, now - data.queriedAt >= WidgetChart.queryEveryMs else { return }
        data.querying = true
        data.queriedAt = now
        let generation = data.generation
        let state = data
        model.history.queryWindow(profile, key, windowMs: widget.windowMs, to: wall) { points in
            guard state.generation == generation else { return }
            state.querying = false
            state.saved = points
            state.loaded = true
        }
    }

    /// drawChart's caption ladder: "Battery power · 30 minutes", the normal and compact names with the window, or the
    /// window alone when the title is the reading's own name; the scooter's reported range by its own words; in the
    /// simulation "Battery power · Sample · 30 minutes", then the sample line alone.
    static func caption(_ widget: DashboardConfig.Widget, key: String, simulating: Bool) -> [String] {
        let window = WidgetChart.windowName(widget.windowMs)
        if simulating {
            let sample = TextCatalog.string("dashboard_sample_window", window)
            return WidgetChartWidget.distinct([VoltDashboard.cardLabel(key) + " · " + sample, sample])
        }
        let reportedRange = key == "remaining_range_km"
        let metricLabel = reportedRange ? TextCatalog.string("dashboard_range_reported") : VoltDashboard.cardLabel(key)
        let named = !reportedRange && widget.title.caseInsensitiveCompare(englishLabel(key)) == .orderedSame
        let normal = (named ? "" : (reportedRange ? TextCatalog.string("dashboard_scooter_range")
                                    : ScooterReadingLabels.label(key, fallback: metricLabel)) + " · ") + window
        let compact = (named ? "" : (reportedRange ? TextCatalog.string("dashboard_scooter_range_compact")
                                     : ScooterReadingLabels.compact(key, fallback: metricLabel)) + " · ") + window
        // Where even the compact name doesn't fit, WidgetLabel's icon with the window, then the icon alone: the reading
        // stays named by its icon (#819 r1 F02, r2 F03).
        return WidgetChartWidget.distinct([metricLabel + " · " + window, normal, compact])
    }

    /// The chart tooltip's short form, for where a word of the full caption can't fit the popover (WidgetTooltip.rung):
    /// the reading's compact name with the window ("Batt. power · 30 minutes"; the simulation's "Sample · 30 minutes"
    /// after it), never the window alone, which the caption's last rung is under a title that names the reading and in the
    /// simulation (#921 r1 F03).
    static func tooltipShort(_ widget: DashboardConfig.Widget, key: String, simulating: Bool) -> String {
        let window = WidgetChart.windowName(widget.windowMs)
        let reportedRange = key == "remaining_range_km"
        let name = reportedRange ? TextCatalog.string("dashboard_scooter_range_compact")
            : ScooterReadingLabels.compact(key, fallback: VoltDashboard.cardLabel(key))
        return name + " · " + (simulating ? TextCatalog.string("dashboard_sample_window", window) : window)
    }

    /// DashboardScreen.englishLabel: the English of the reading's card name, which a saved title is compared with.
    static func englishLabel(_ key: String) -> String {
        if key == "remaining_range_km" { return TextCatalog.render("dashboard_estimated_range", language: "en") }
        if key == "driving_mode" { return TextCatalog.render("dashboard_drive_mode", language: "en") }
        guard let m = Telemetry().metrics.first(where: { $0.key == key }) else { return key }
        return m.label.replacingOccurrences(of: " (signed)", with: "")
    }

    private static func distinct(_ rungs: [String]) -> [String] {
        var out: [String] = []
        for r in rungs where !out.contains(r) { out.append(r) }
        return out
    }
}

/// Reported health's top line (layoutHealth): side by side, the percentage takes the room and the reported charges and
/// rated capacity sit at the card's end, never over half its width; under 220 pt (times the text scale) they stack under
/// the percentage (#819 r1 F06).
struct WidgetHealthTop: View {
    let readings: WidgetReadings
    let context: DataChartContext
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var width: CGFloat = 0

    var body: some View {
        let value = readings.value("battery_health_percent")
        let detail = WidgetHealthTop.detail(context.readings["charge_cycles"], rated: readings.value("rated_capacity_ah"),
                                            ratedReported: context.readings["rated_capacity_ah"]?.value != nil)
        let stack: Bool = WidgetHealthTop.stacks(width: width, textScale: WidgetsGrid.textScale(typeSize))
        Group {
            if stack {
                VStack(alignment: .leading, spacing: 2) {
                    WidgetValueText(value: value, size: 34, minimum: 14).widgetTooltip(optional: WidgetCard.healthTooltip("health"))
                    if !detail.isEmpty { detailText(detail, .leading) }
                }
            } else {
                HStack(alignment: .bottom, spacing: 8) {
                    WidgetValueText(value: value, size: 34, minimum: 14).widgetTooltip(optional: WidgetCard.healthTooltip("health"))
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if !detail.isEmpty {
                        detailText(detail, .trailing).frame(maxWidth: max(48, width * 0.5), alignment: .trailing).padding(.bottom, 4)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .accessibilityElement(children: .combine)
    }

    /// layoutHealth's stack: narrower than 220 dp times the text scale (at least 1).
    static func stacks(width: CGFloat, textScale: CGFloat) -> Bool { width < 220 * max(1, textScale) }

    private func detailText(_ lines: [String], _ alignment: TextAlignment) -> some View {
        Text(lines.joined(separator: "\n")).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted)
            .multilineTextAlignment(alignment).fixedSize(horizontal: false, vertical: true)
    }

    /// The detail lines: "<n> reported charges" (whole, as the number reads) and "<capacity> rated", each when read.
    static func detail(_ cycles: HistoryReading?, rated: WidgetReadings.Value, ratedReported: Bool) -> [String] {
        var parts: [String] = []
        if let cycles, cycles.value != nil {
            parts.append(TextCatalog.string("dashboard_reported_charges", cycles.number.map { JavaFormat.fixed($0, 0) } ?? (cycles.value ?? "")))
        }
        if ratedReported { parts.append(TextCatalog.string("dashboard_rated", rated.text)) }
        return parts
    }
}
