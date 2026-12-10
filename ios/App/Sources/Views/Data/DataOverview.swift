// Data › Overview (StatsScreen.refreshOverview): the battery ring beside the range headline and the electrical and pack
// lines (stacked under the ring when narrow or with large text), then Favorites: the starred readings and charts in the
// rider's order (stats_favourite_order), Reorder when there are two or more, or the dashed "☆ Star readings to pin
// here" that opens Readings.
import SwiftUI
import VoltKit

struct OverviewSection: View {
    @ObservedObject var connection: ScooterConnection
    @ObservedObject var choices: DataChoices
    @AppStorage(UnitPreferences.unitsKey) private var units = UnitPreferences.unitsDefault
    @AppStorage(UnitPreferences.temperatureKey) private var temperature = UnitPreferences.temperatureDefault
    @State private var reordering = false
    /// A favourite reading's details (StatsScreen.valueRow opens showMetricDetails).
    @State private var details: String?

    var body: some View {
        let readings = DataReadings(connection)
        let overview = OverviewSection.overview(readings, connection: connection, units: units, temperature: temperature)
        let order = choices.order(HistoryCatalog.metrics.map(\.key)).filter { readings[String($0.split(separator: ":", maxSplits: 1)[1])] != nil }
        VStack(alignment: .leading, spacing: VoltMetrics.cardGap) {
            BatteryOverviewCard(overview: overview)
            HStack {
                Text(L.statsFavouritesTitle)
                    .font(VoltTypeSpec(.bold, 19, .title3).font).foregroundStyle(VoltPalette.text)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                if order.count >= 2 {
                    Button { reordering = true } label: {
                        Image(systemName: "arrow.up.arrow.down").voltSymbol(18).foregroundStyle(VoltPalette.text)
                            .frame(width: 48, height: 48).contentShape(Rectangle())
                    }
                    .buttonStyle(.voltRow)
                    .accessibilityLabel(L.statsFavouritesReorderDescription)
                }
            }
            .padding(.horizontal, 4).padding(.top, 8)
            if order.isEmpty {
                Button { choices.section = "Readings" } label: {
                    Text(L.statsFavouritesEmptyHint)
                        .font(VoltType.body.font).foregroundStyle(VoltPalette.muted)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 20).padding(.vertical, 22)
                        .frame(maxWidth: .infinity, minHeight: 120)
                        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(VoltPalette.surface.opacity(0.55)))
                        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .strokeBorder(VoltPalette.stale, style: StrokeStyle(lineWidth: 1, dash: [6, 5])))
                }
                .buttonStyle(.voltRow)
                .accessibilityIdentifier("stats-empty-favourites")
            } else {
                VoltCard(padding: 0) {
                    VStack(spacing: 0) {
                        ForEach(Array(order.enumerated()), id: \.element) { index, id in
                            if index > 0 { Rectangle().fill(VoltPalette.raised).frame(height: 1) }
                            favourite(id, readings: readings)
                        }
                    }
                    .padding(.horizontal, 14)
                }
            }
        }
        .sheet(isPresented: $reordering) {
            FavouriteOrderSheet(choices: choices, readings: readings, signed: connection.readings.currentSigned,
                                driveModeProduct: connection.driveModeProduct)
        }
        .dataReadingDetails($details, connection: connection, choices: choices)
    }

    @ViewBuilder private func favourite(_ id: String, readings: DataReadings) -> some View {
        let key = String(id.split(separator: ":", maxSplits: 1)[1])
        if id.hasPrefix("chart:") {
            DataChartCard(key: key, connection: connection, choices: choices, favourite: true)
        } else if let r = readings[key] {
            let signed = connection.readings.currentSigned, product = connection.driveModeProduct
            Button { details = key } label: {
                FavouriteRow(reading: r, name: OverviewSection.name(r, signed: signed, driveModeProduct: product),
                             spokenName: OverviewSection.name(r, signed: signed, full: true, driveModeProduct: product),
                             value: OverviewSection.display(r, signed: signed, units: units, temperature: temperature, driveModeProduct: product),
                             cue: DataDriveMode.cue(r.key, number: r.number, value: r.value, product: product))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.voltRow)
        }
    }

    static func overview(_ readings: DataReadings, connection: ScooterConnection, units: String, temperature: String) -> StatsOverview {
        let signed = connection.readings.currentSigned
        return StatsOverview(readings: readings.dictionary, range: readings["remaining_range_km"], units: units,
                             display: { display($0, signed: signed, units: units, temperature: temperature) },
                             savedTime: { wall in StatsOverview.savedTime(wall) { DataTime.recent($0) } })
    }

    /// StatsScreen.display (with the iPhone's magnitude for a current that carries no direction, as Readings shows it); a
    /// known drive mode reads as its name ("ECO").
    static func display(_ r: HistoryReading, signed: Bool, units: String, temperature: String, driveModeProduct: Int = 0) -> String {
        if r.value != nil, let mode = DataDriveMode.name(r.key, number: r.number, product: driveModeProduct) { return mode }
        var value = r.value
        if !signed, r.key == "current_a" || r.key == "power_w", let v = value, v.hasPrefix("-") { value = String(v.dropFirst()) }
        let shown = HistoryReading(key: r.key, label: r.label, group: r.group, value: value, unit: r.unit, number: r.number,
                                   capturedWallMs: r.capturedWallMs, live: r.live)
        return StatsOverview.display(shown, units: units, temperature: temperature)
    }

    /// StatsScreen.readingLabel: a known drive mode is plainly "Drive mode"; `full` keeps the "(raw; unit unknown)"
    /// warning (VoiceOver's name).
    static func name(_ r: HistoryReading, signed: Bool, full: Bool = false, driveModeProduct: Int = 0) -> String {
        if !signed, r.key == "current_a" || r.key == "power_w" {
            return (r.key == "current_a" ? L.current : L.power) + " (" + L.directionUnknown + ")"
        }
        if r.key == "remaining_range_km" { return L.statsScooterRange }
        if DataDriveMode.known(r.key, product: driveModeProduct) { return L.statsDriveMode }
        return full ? ScooterReadingLabels.full(r.key, fallback: r.label) : ScooterReadingLabels.label(r.key, fallback: r.label)
    }
}

/// The battery card: Ui.BatteryRing (120 × 136) and the words beside it, or under it when narrow.
private struct BatteryOverviewCard: View {
    let overview: StatsOverview

    var body: some View {
        VoltCard(padding: VoltMetrics.cardPadding) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: 10) { ring; words.frame(minWidth: 150, alignment: .leading) }
                VStack(alignment: .center, spacing: 8) { ring; words.frame(maxWidth: .infinity, alignment: .leading) }
            }
        }
    }

    private var ring: some View {
        BatteryRingView(percent: overview.ringPercent, caption: overview.ringCaption, live: overview.ringLive, spoken: overview.ringSpoken)
            .frame(width: 120, height: 136)
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(overview.headline)
                .font(VoltTypeSpec(.bold, 17, .headline).font)
                .foregroundStyle(overview.headlineLive ? VoltPalette.text : VoltPalette.muted)
                .fixedSize(horizontal: false, vertical: true)
            if !overview.lines.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(Array(overview.lines.enumerated()), id: \.offset) { _, line in detail(line) }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(overview.spokenDetails)
            }
        }
    }

    private func detail(_ line: StatsOverview.Line) -> some View {
        let font = VoltTypeSpec(.regular, 12.5, .subheadline).font
        let text = Text(line.text.trimmingCharacters(in: .whitespaces)).font(font).foregroundStyle(VoltPalette.muted)
        return HStack(alignment: .firstTextBaseline, spacing: 4) {
            text.fixedSize(horizontal: false, vertical: true)
            if line.chip {
                Text(L.statsHealthChip)
                    .font(VoltTypeSpec(.bold, 9, .caption2).font).foregroundStyle(VoltPalette.muted)
                    .padding(.horizontal, 5).padding(.vertical, 2)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(VoltPalette.raised))
            }
        }
    }
}

/// Ui.BatteryRing: a 270° track open at the bottom, the level in red, the percentage and its caption in the middle.
struct BatteryRingView: View {
    let percent: Double?
    let caption: String
    let live: Bool
    /// Ui.BatteryRing's description (StatsOverview.ringSpoken): the level, charging or last seen, and the caption.
    let spoken: String

    var body: some View {
        let level = max(0, min(100, percent ?? 0)) / 100
        ZStack {
            Circle().trim(from: 0, to: 0.75)
                .stroke(VoltPalette.raised, style: StrokeStyle(lineWidth: 13, lineCap: .round))
                .rotationEffect(.degrees(135))
            Circle().trim(from: 0, to: 0.75 * level)
                .stroke(live ? VoltPalette.accent : VoltPalette.stale, style: StrokeStyle(lineWidth: 13, lineCap: .round))
                .rotationEffect(.degrees(135))
            VStack(spacing: 0) {
                Text(percent.map { String(Int(($0).rounded())) } ?? "—")
                    .font(VoltTypeSpec(.bold, 34, .title).font)
                    .foregroundStyle(live ? VoltPalette.text : VoltPalette.muted)
                    .minimumScaleFactor(0.6).lineLimit(1)
                Text(caption.isEmpty ? "%" : caption)
                    .font(VoltTypeSpec(.regular, caption.isEmpty ? 15 : 11, .caption).font)
                    .foregroundStyle(VoltPalette.muted)
                    .multilineTextAlignment(.center)
                    .minimumScaleFactor(0.7).lineLimit(2)
            }
            .padding(.horizontal, 22)
            // Ui.BatteryRing draws its figure in the ring's own fixed size: larger text would run over the arc.
            .dynamicTypeSize(...DynamicTypeSize.large)
        }
        .padding(12)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }
}

/// A favourite reading's row (StatsScreen.valueRow with its icon square): name with a saved value's time under it,
/// bold value; muted unless live.
private struct FavouriteRow: View {
    let reading: HistoryReading
    let name: String
    let spokenName: String
    let value: String
    var cue: DataDriveMode.Cue = .other

    var body: some View {
        let fresh = reading.live && reading.value != nil
        let age = reading.value == nil ? L.statsAgeNotSupplied : fresh ? L.statsAgeLive
            : StatsOverview.savedTime(reading.capturedWallMs) { DataTime.recent($0) }
        HStack(spacing: 12) {
            VoltIconSquare(symbol: FavouriteRow.icon(reading.key), tint: fresh ? VoltPalette.accentText : VoltPalette.stale)
            DataReadingPair(value: value, font: VoltTypeSpec(.bold, 14.5, .body).font, color: fresh ? VoltPalette.text : VoltPalette.muted,
                            cue: cue, live: fresh) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).font(VoltTypeSpec(.regular, 14.5, .body).font).foregroundStyle(fresh ? VoltPalette.text : VoltPalette.muted)
                    if reading.value != nil && !fresh {
                        Text(age).font(VoltType.caption.font).foregroundStyle(VoltPalette.staleSmall)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.vertical, 8)
        .frame(minHeight: 56)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L.statsRowDescription(spokenName, value, age))
    }

    /// StatsScreen.readingIcon, in SF Symbols.
    static func icon(_ key: String) -> String {
        switch key {
        case "remaining_range_km": return "point.topleft.down.to.point.bottomright.curvepath"
        case "power_w": return "bolt"
        case "battery_health_percent": return "heart"
        case "temperature_c": return "thermometer.medium"
        default:
            if key.contains("battery") { return "battery.75percent" }
            if key.contains("speed") { return "gauge.with.dots.needle.33percent" }
            if key.contains("voltage") || key.contains("current") { return "bolt" }
            if key.contains("odometer") || key.hasSuffix("_km") { return "road.lanes" }
            return "chart.line.uptrend.xyaxis"
        }
    }
}

/// Reorder favorites (StatsScreen.showFavouriteOrder): the starred readings and charts in order, dragged into a new one
/// (iOS's own list reordering); each move is saved at once.
private struct FavouriteOrderSheet: View {
    @ObservedObject var choices: DataChoices
    let readings: DataReadings
    let signed: Bool
    let driveModeProduct: Int
    @Environment(\.dismiss) private var dismiss
    @State private var order: [String] = []

    var body: some View {
        NavigationStack {
            List {
                ForEach(order, id: \.self) { id in
                    let name = label(id)
                    Text(id.hasPrefix("chart:") ? L.statsOrderChart(name) : name)
                        .font(VoltType.body.font)
                        .accessibilityLabel(id.hasPrefix("chart:") ? L.statsOrderChartSaid(name) : L.statsOrderReadingSaid(name))
                }
                .onMove { from, to in
                    order.move(fromOffsets: from, toOffset: to)
                    choices.saveOrder(order)
                }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle(L.statsFavouritesReorder)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(L.commonDone) { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
        // Every favourite, reported now or not (StatsScreen.showFavouriteOrder lists favouriteOrder() whole): a move saves
        // the whole order, so one without a reading keeps its place (#743 r2 F03).
        .onAppear { order = choices.order(HistoryCatalog.metrics.map(\.key)) }
    }

    private func key(_ id: String) -> String { String(id.split(separator: ":", maxSplits: 1)[1]) }
    /// StatsScreen.readingLabel, of the catalogue's reading where this connection has none (named by its key only when
    /// the catalogue doesn't list it).
    private func label(_ id: String) -> String {
        let k = key(id)
        if let r = readings[k] { return OverviewSection.name(r, signed: signed, driveModeProduct: driveModeProduct) }
        guard let m = HistoryCatalog.metrics.first(where: { $0.key == k }) else { return k }
        let r = HistoryReading(key: m.key, label: m.label, group: m.group, value: nil, unit: HistoryCatalog.unitFor(m.key), number: nil,
                               capturedWallMs: 0, live: false)
        return OverviewSection.name(r, signed: signed, driveModeProduct: driveModeProduct)
    }
}
