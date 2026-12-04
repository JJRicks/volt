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
        VStack(alignment: .leading, spacing: 4) {
            if widget.type == "health" { WidgetHealthTop(readings: readings, context: context) }
            DataChartCanvas(series: series, color: frozen ? VoltPalette.muted : WidgetChartWidget.color(widget),
                            empty: loading ? "" : TextCatalog.string("dashboard_no_readings"), loading: loading, height: 60)
                .frame(maxHeight: .infinity)
            if widget.type != "health" {
                WidgetLabel(rungs: WidgetChartWidget.caption(widget, key: key, simulating: context.readings.simulating), glyph: nil)
            }
        }
        .onAppear { update(context) }
        .onChange(of: context.readings[key]) { (_: HistoryReading?, _: HistoryReading?) in update(context) }
        .onChange(of: widget.windowMs) { (_: Int64, _: Int64) in update(context) }
        .onChange(of: widget.metric) { (_: String, _: String) in update(context) }
    }

    /// service.simulationHistory: the simulation's sample points for the window, ending now.
    static func sample(_ key: String, _ context: DataChartContext, windowMs: Int64) -> [HistoryPoint] {
        let wall = Int64(Date().timeIntervalSince1970 * 1000)
        return StatsChartRules.simulationHistory(key, base: context.readings[key]?.number, from: wall - windowMs, to: wall,
                                                 value: context.simulationValue)
    }

    /// DashboardScreen.color: the widget's swatch (red, blue, amber, rose).
    static func color(_ widget: DashboardConfig.Widget) -> Color {
        let i = Int(widget.color)
        return WidgetOptionsSheet.swatches[i >= 0 && i < WidgetOptionsSheet.swatches.count ? i : 0].color
    }

    /// refreshChart: the simulation's sample history; else Live trend's live point, and the saved window every 10 s.
    private func update(_ context: DataChartContext) {
        let key = WidgetChart.key(widget)
        let shape = key + "|" + String(widget.windowMs) + "|" + (context.profile ?? "")
        if data.shape != shape { data.shape = shape; data.reset() }
        let wall = Int64(Date().timeIntervalSince1970 * 1000)
        let reading = context.readings[key]
        if context.readings.simulating { return }
        if widget.type == "live" { data.tail.update(reading, windowMs: widget.windowMs, wallNow: wall) }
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
        return WidgetChartWidget.distinct([metricLabel + " · " + window, normal, compact])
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

/// Reported health's top line: the percentage, and the reported charges and rated capacity beside it (right-aligned,
/// never over half the card) or, in a narrow card or at large text, under it (layoutHealth).
private struct WidgetHealthTop: View {
    let readings: WidgetReadings
    let context: DataChartContext

    var body: some View {
        let value = readings.value("battery_health_percent")
        let detail = WidgetHealthTop.detail(context.readings["charge_cycles"], rated: readings.value("rated_capacity_ah"),
                                            ratedReported: context.readings["rated_capacity_ah"]?.value != nil)
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .bottom, spacing: 8) {
                WidgetValueText(value: value, size: 34, minimum: 14)
                if !detail.isEmpty {
                    Text(detail.joined(separator: "\n")).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted)
                        .multilineTextAlignment(.trailing).fixedSize().padding(.bottom, 4)
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                WidgetValueText(value: value, size: 34, minimum: 14)
                if !detail.isEmpty {
                    Text(detail.joined(separator: "\n")).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .accessibilityElement(children: .combine)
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
