// Data › Charts (StatsCharts): one Window picker for every chart (stats_chart_window), a search (stats_chart_query),
// the count, and every reading with retained history (or a number now) as a chart card in its Telemetry group (groups
// open and close, kept under stats_chart_group_<group>). A card shows its latest value, its star (stats_chart_favourites,
// one order with the favourite readings) and Expand. A shown card asks the history for its window at most every 5 s (on
// the history's own worker, never the main thread) and joins the live tail the page collects; cards off screen ask
// nothing. The simulation draws generated previews and never touches the history.
import SwiftUI
import VoltKit

/// What a chart card needs from the page: the reading now, whose history, and whether it's the simulation.
struct DataChartContext {
    let readings: DataReadings
    let profile: String?
    /// The simulation's chart shape for its scene (ScooterConnection.simulationHistoryValue).
    let simulationValue: ((String, Double, Double, Double) -> Double)?

    init(_ connection: ScooterConnection?, fallbackProfile: String?) {
        readings = DataReadings(connection)
        profile = connection == nil ? fallbackProfile : readings.profile
        simulationValue = connection.map { c in { c.simulationHistoryValue($0, $1, $2, $3) } }
    }

    /// StatsCharts.label: the short shared name ("(raw)" kept: a chart has no chip).
    static func label(_ key: String) -> String {
        if key == "remaining_range_km" { return L.statsScooterRange }
        return ScooterReadingLabels.label(key, fallback: HistoryCatalog.metric(key)?.label ?? key)
    }
}

struct DataChartsSection: View {
    let connection: ScooterConnection?
    @ObservedObject var choices: DataChoices
    @EnvironmentObject private var model: AppModel

    var body: some View {
        if let connection { ObservedCharts(connection: connection, choices: choices) }
        else { DataChartsBody(context: DataChartContext(nil, fallbackProfile: model.activeScooter?.id.uuidString), choices: choices) }
    }

    private struct ObservedCharts: View {
        @ObservedObject var connection: ScooterConnection
        @ObservedObject var choices: DataChoices
        var body: some View { DataChartsBody(context: DataChartContext(connection, fallbackProfile: nil), choices: choices) }
    }
}

private struct DataChartsBody: View {
    let context: DataChartContext
    @ObservedObject var choices: DataChoices
    @EnvironmentObject private var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var recorded: Set<String> = []
    @State private var discoveredFor: String?
    @State private var lastDiscovery: Int64 = -60_000
    @State private var discovering = false

    var body: some View {
        let keys = shownKeys
        let needle = choices.chartQuery.trimmingCharacters(in: .whitespaces).lowercased()
        let groups = DataChartsBody.grouped(keys).map { g in (name: g.name, keys: g.keys.filter { matches($0, needle) }) }
        let matchCount = groups.reduce(0) { $0 + $1.keys.count }
        VStack(alignment: .leading, spacing: VoltMetrics.cardGap) {
            DataWindowPicker(choices: choices)
                .padding(.bottom, 2)
            DataSearchField(text: $choices.chartQuery, description: L.statsChartsSearchDescription)
            Text(keys.isEmpty ? L.statsChartsEmpty : matchCount == 0 ? L.statsChartsNoMatches : L.statsChartsCount(matchCount))
                .font(VoltType.caption.font).foregroundStyle(VoltPalette.muted)
                .frame(maxWidth: .infinity, minHeight: 32, alignment: .trailing)
            ForEach(groups.filter { !$0.keys.isEmpty }, id: \.name) { group in
                groupCard(group.name, group.keys, searching: !needle.isEmpty)
            }
        }
        .onAppear(perform: discover)
        .onChange(of: context.profile) { _, _ in recorded = []; lastDiscovery = -60_000; discovering = false; discover() }
        .onChange(of: context.readings.keys) { _, _ in discover() }
    }

    /// StatsCharts.rebuild: the catalogue's readings in Telemetry's order that have retained history or a number now.
    private var shownKeys: [String] {
        var have = recorded
        for (key, r) in context.readings.map.entries where r.number != nil { have.insert(key) }
        return HistoryCatalog.metrics.map(\.key).filter { have.contains($0) }
    }

    static func grouped(_ keys: [String]) -> [(name: String, keys: [String])] {
        var out: [(name: String, keys: [String])] = []
        for key in keys {
            let group = HistoryCatalog.metric(key)?.group ?? ""
            if let at = out.firstIndex(where: { $0.name == group }) { out[at].keys.append(key) } else { out.append((group, [key])) }
        }
        return out
    }

    /// StatsCharts.filter: name, label, key and group, case folded.
    private func matches(_ key: String, _ needle: String) -> Bool {
        if needle.isEmpty { return true }
        let m = HistoryCatalog.metric(key)
        let text = DataChartContext.label(key) + " " + (m?.label ?? "") + " " + key + " " + (m?.group ?? "")
        return text.lowercased().contains(needle)
    }

    /// StatsCharts.refresh's discovery: the history's keys for this scooter, at most once a minute (never simulating).
    private func discover() {
        guard !context.readings.simulating, !discovering, let profile = context.profile else { return }
        let now = Int64(ProcessInfo.processInfo.systemUptime * 1000)
        guard now - lastDiscovery >= 60_000 else { return }
        discovering = true
        lastDiscovery = now
        model.history.recordedKeys(profile) { keys in
            discovering = false
            guard profile == context.profile else { return }
            recorded.formUnion(keys)
        }
    }

    private func groupCard(_ name: String, _ keys: [String], searching: Bool) -> some View {
        let open = choices.isOpen("c:" + name) || searching
        return VoltCard(padding: 0) {
            VStack(alignment: .leading, spacing: 0) {
                DataGroupHeader(title: L.group(name), open: open, spoken: L.statsChartGroupState(L.group(name), open: open)) {
                    VoltMotion.animate(reduce: reduceMotion) { choices.toggleOpen("c:" + name) }
                }
                if open {
                    LazyVStack(spacing: 0) {
                        ForEach(keys, id: \.self) { key in
                            DataChartCard(key: key, context: context, choices: choices, favourite: false)
                        }
                    }
                }
            }
            .padding(.horizontal, 14)
        }
    }
}

/// StatsWindowPicker: one button naming the window ("2 min ▾", clock icon) that opens the eight choices in two columns.
struct DataWindowPicker: View {
    @ObservedObject var choices: DataChoices
    @State private var open = false

    var body: some View {
        let labels = StatsChartRules.windowLabels()
        let label = labels[StatsChartRules.windowIndex(choices.window)]
        Button { open = true } label: {
            HStack(spacing: 8) {
                Image(systemName: "clock").voltSymbol(16).accessibilityHidden(true)
                Text(label + " ▾").font(VoltType.button.font)
            }
            .foregroundStyle(VoltPalette.text)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(RoundedRectangle(cornerRadius: VoltMetrics.buttonRadius, style: .continuous).fill(VoltPalette.raised))
            .contentShape(Rectangle())
        }
        .buttonStyle(.voltRow)
        .accessibilityLabel(L.statsWindowDescription(label))
        .accessibilityIdentifier("stats-chart-window")
        .sheet(isPresented: $open) { choicesSheet(labels) }
    }

    private func choicesSheet(_ labels: [String]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(L.statsWindowTitle).font(VoltTypeSpec(.bold, 20, .title3).font).foregroundStyle(VoltPalette.text)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button { open = false } label: {
                    Text("×").font(VoltTypeSpec(.regular, 26, .title).font).foregroundStyle(VoltPalette.text).frame(width: 48, height: 48)
                }
                .buttonStyle(.voltRow).accessibilityLabel(L.statsWindowClose)
            }
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                ForEach(Array(labels.enumerated()), id: \.offset) { index, label in
                    let chosen = index == StatsChartRules.windowIndex(choices.window)
                    Button { choices.window = index; open = false } label: {
                        Text(label).font(VoltTypeSpec(.bold, 14, .body).font)
                            .foregroundStyle(chosen ? Color.white : VoltPalette.text)
                            .frame(maxWidth: .infinity, minHeight: 48)
                            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(chosen ? VoltPalette.accent : VoltPalette.raised))
                            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(chosen ? .clear : VoltPalette.outline, lineWidth: 1))
                    }
                    .buttonStyle(.voltRow)
                    .accessibilityLabel(L.statsWindowChoice(label))
                    .accessibilityAddTraits(chosen ? .isSelected : [])
                }
            }
            Spacer(minLength: 0)
        }
        .padding(18)
        .presentationDetents([.medium, .large])
        .background(VoltPalette.surface.ignoresSafeArea())
    }
}

/// One chart card (StatsCharts.Card): title, star, Expand, the latest value line, and the chart.
struct DataChartCard: View {
    let key: String
    let context: DataChartContext
    @ObservedObject var choices: DataChoices
    let favourite: Bool
    var expanded = false
    @EnvironmentObject private var model: AppModel
    @AppStorage(UnitPreferences.unitsKey) private var units = UnitPreferences.unitsDefault
    @AppStorage(UnitPreferences.temperatureKey) private var temperature = UnitPreferences.temperatureDefault
    @StateObject private var data = DataChartState()
    @State private var showing = false
    @State private var expandOpen = false

    init(key: String, connection: ScooterConnection, choices: DataChoices, favourite: Bool) {
        self.init(key: key, context: DataChartContext(connection, fallbackProfile: nil), choices: choices, favourite: favourite)
    }

    init(key: String, context: DataChartContext, choices: DataChoices, favourite: Bool, expanded: Bool = false) {
        self.key = key; self.context = context; self.choices = choices; self.favourite = favourite; self.expanded = expanded
    }

    var body: some View {
        let reading = context.readings[key]
        let windowMs = StatsChartRules.windows[StatsChartRules.windowIndex(choices.window)]
        let wall = Int64(Date().timeIntervalSince1970 * 1000)
        let series = StatsChartSeries.make(key: key, saved: data.saved, tail: data.tail.points, windowMs: windowMs, wallNow: wall,
                                           units: units, temperature: temperature)
        let live = reading.map { $0.live && $0.number != nil } ?? false
        let loading = !data.loaded && series.points.isEmpty
        VStack(alignment: .leading, spacing: 2) {
            if !expanded { heading }
            Text(latest(reading)).font(VoltType.caption.font).foregroundStyle(live ? VoltPalette.text : VoltPalette.muted)
                .padding(.bottom, 4)
            DataChartCanvas(series: series, color: live ? VoltPalette.accent : VoltPalette.muted,
                            empty: loading ? "" : L.statsChartNoData, loading: loading)
                .frame(height: expanded ? nil : 220)
                .frame(maxHeight: expanded ? .infinity : 220)
        }
        .padding(.top, 8).padding(.bottom, 14)
        .accessibilityIdentifier("stats-chart-card:" + key)
        .onAppear { showing = true; update() }
        .onDisappear { showing = false }
        .onChange(of: reading) { _, _ in update() }
        .onChange(of: choices.window) { _, _ in data.reset(); update() }
        .onChange(of: context.profile) { _, _ in data.reset(); update() }
        .fullScreenCover(isPresented: $expandOpen) {
            DataChartExpanded(key: key, context: context, choices: choices)
        }
    }

    private var heading: some View {
        let name = DataChartContext.label(key)
        return HStack(spacing: 0) {
            Text(name).font(VoltTypeSpec(.bold, 15, .headline).font).foregroundStyle(VoltPalette.text)
                .frame(maxWidth: .infinity, alignment: .leading)
            DataStar(on: choices.chartFavourites.contains(key), name: name, chart: true) {
                choices.toggleChartFavourite(key, catalog: HistoryCatalog.metrics.map(\.key))
            }
            Button { expandOpen = true } label: {
                Image(systemName: "arrow.up.left.and.arrow.down.right").voltSymbol(18).foregroundStyle(VoltPalette.text)
                    .frame(width: 48, height: 48).contentShape(Rectangle())
            }
            .buttonStyle(.voltRow)
            .accessibilityLabel(L.statsChartExpand(name))
        }
    }

    private func latest(_ r: HistoryReading?) -> String {
        let live = r.map { $0.live && $0.number != nil } ?? false
        let when = r.map { DataTime.recent($0.capturedWallMs) } ?? ""
        return StatsChartRules.latest(key, number: r?.number, live: live, simulating: context.readings.simulating, when: when,
                                      units: units, temperature: temperature)
    }

    /// StatsCharts.Card.update.
    private func update() {
        guard showing || expanded else { return }
        let windowMs = StatsChartRules.windows[StatsChartRules.windowIndex(choices.window)]
        let wall = Int64(Date().timeIntervalSince1970 * 1000)
        let reading = context.readings[key]
        if context.readings.simulating {
            let span = windowMs == 0 ? StatsChartRules.simulationAllMs : windowMs
            data.saved = StatsChartRules.simulationHistory(key, base: reading?.number, from: wall - span, to: wall, value: context.simulationValue)
            data.tail.reset()
            data.loaded = true
            return
        }
        data.tail.update(key: key, reading: reading, windowMs: windowMs, wallNow: wall)
        guard let profile = context.profile else { data.loaded = true; return }
        let now = Int64(ProcessInfo.processInfo.systemUptime * 1000)
        guard !data.querying, now - data.queriedAt >= StatsChartRules.queryEveryMs else { return }
        data.querying = true
        data.queriedAt = now
        let generation = data.generation
        let state = data
        model.history.queryWindow(profile, key, windowMs: windowMs, to: wall) { points in
            guard state.generation == generation else { return }
            state.querying = false
            state.saved = points
            state.loaded = true
        }
    }
}

/// A card's history and live tail: a reference, so the history's answer lands in the card it was asked for.
final class DataChartState: ObservableObject {
    @Published var saved: [HistoryPoint] = []
    @Published var tail = StatsChartTail()
    @Published var loaded = false
    var queriedAt: Int64 = -10_000
    var querying = false
    private(set) var generation = 0

    /// A new window or scooter (StatsCharts.Card.reset): an answer already asked for is dropped.
    func reset() {
        generation += 1
        querying = false
        queriedAt = -10_000
        saved = []
        tail.reset()
        loaded = false
    }
}

/// Expand (StatsCharts.expand): the chart alone on a full page, with its title, × and the window picker.
private struct DataChartExpanded: View {
    let key: String
    let context: DataChartContext
    @ObservedObject var choices: DataChoices
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(DataChartContext.label(key)).font(VoltTypeSpec(.bold, 20, .title3).font).foregroundStyle(VoltPalette.text)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button { dismiss() } label: {
                    Text("×").font(VoltTypeSpec(.regular, 26, .title).font).foregroundStyle(VoltPalette.text).frame(width: 48, height: 48)
                }
                .buttonStyle(.voltRow).accessibilityLabel(L.statsChartClose)
            }
            DataWindowPicker(choices: choices)
            DataChartCard(key: key, context: context, choices: choices, favourite: false, expanded: true)
                .frame(maxHeight: .infinity)
        }
        .padding(18)
        .background(VoltPalette.background.ignoresSafeArea())
    }
}
