// Data › Readings (StatsScreen's Readings section): a search over every reading the scooter has supplied, the count,
// each Telemetry group as a card that opens and closes (kept under stats_group_<group>; a search opens them all), and a
// row per reading: its name (a saved value's "Last seen" under it), its value, and its star (stats_favourites). A row
// opens its details with Add to / Remove from favorites. Density (stats_density) tightens the rows. As on Android, each
// value is live by its own freshness rule and a last-known value is muted, never shown as current.

import SwiftUI
import VoltKit

/// Android's section label: small, spaced capitals.
struct VoltSectionLabel: View {
    let text: String
    var body: some View {
        Text(text.uppercased(with: SearchFold.locale)) // toUpperCase(Fmt.locale(Locale.ROOT)): Turkish "İ"
            // Ui.sectionLabel (Ui.java:289-292): 11 sp semibold capitals, 0.08 em apart, 4 dp in, 14 dp above, 6 below.
            .font(VoltType.sectionLabel.font)
            .tracking(VoltType.sectionTracking)
            .foregroundStyle(VoltPalette.muted)
            .padding(.horizontal, 4)
            .padding(.top, 14 - VoltMetrics.cardGap)
            .padding(.bottom, 6 - VoltMetrics.cardGap)
            .accessibilityAddTraits(.isHeader)
    }
}

struct ReadingsSection: View {
    @ObservedObject var connection: ScooterConnection
    @ObservedObject var choices: DataChoices
    @AppStorage(UnitPreferences.unitsKey) private var units = UnitPreferences.unitsDefault
    @AppStorage(UnitPreferences.temperatureKey) private var temperature = UnitPreferences.temperatureDefault
    /// Data & history's Live Stats detail (StatsScreen.dense): dense rows are tighter, their text a size smaller.
    @AppStorage("stats_density") private var density = "comfortable"
    @State private var details: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var dense: Bool { density == "dense" }

    var body: some View {
        let groups = connection.readings.groups
        let pinned = choices.pinned
        let shown = groups.map { g in (name: g.name, metrics: g.metrics.filter { m in pinned.map { m.key == $0 } ?? matches(m) }) }
        let count = shown.reduce(0) { $0 + $1.metrics.count }
        VStack(alignment: .leading, spacing: VoltMetrics.cardGap) {
            // A pinned reading's name stands in the field until the owner types there (StatsScreen.pinned).
            DataSearchField(text: Binding(get: { pinnedName ?? choices.query }, set: { choices.pinned = nil; choices.query = $0 }),
                            description: L.statsReadingsSearchDescription)
            Text(count == 0 ? L.statsReadingsNoMatches : L.statsReadingsCount(count))
                .font(VoltType.caption.font).foregroundStyle(VoltPalette.muted)
                .frame(maxWidth: .infinity, minHeight: 32, alignment: .trailing)
            if groups.isEmpty {
                Text(L.noReadingsYet).font(VoltType.body.font).foregroundStyle(VoltPalette.muted)
            }
            ForEach(shown.filter { !$0.metrics.isEmpty }, id: \.name) { group in
                groupCard(group.name, group.metrics)
            }
        }
        .dataReadingDetails($details, connection: connection, choices: choices)
        #if DEBUG
        // data-readings-details: the first reading's details, as its row's tap opens them.
        .renderAsk("data-readings-details", after: 3) { details = connection.readings.groups.flatMap(\.metrics).first { $0.value != nil }?.key }
        #endif
    }

    private var catalog: [String] { HistoryCatalog.metrics.map(\.key) }

    private var pinnedName: String? {
        guard let key = choices.pinned, let m = connection.readings.groups.lazy.flatMap(\.metrics).first(where: { $0.key == key }) else { return nil }
        return ReadingsSection.label(m, signed: connection.readings.currentSigned, driveModeProduct: connection.driveModeProduct)
    }

    /// StatsScreen.applyFilter: the row's name, Telemetry's label, the key and group, as typed (case folded); when that
    /// misses, the row's name, full name and group in the shown language, accents folded (StatsLabels.matchesShown).
    private func matches(_ m: Metric) -> Bool {
        let needle = choices.query.trimmingCharacters(in: .whitespaces).lowercased()
        if needle.isEmpty { return true }
        let signed = connection.readings.currentSigned, product = connection.driveModeProduct
        let name = ReadingsSection.label(m, signed: signed, driveModeProduct: product)
        let haystack = (name + " " + m.label + " " + m.key + " " + m.group).lowercased()
        if haystack.contains(needle) { return true }
        return StatsSearch.matchesShown(choices.query, [name, ScooterReadingLabels.full(m.key, fallback: m.label), ScooterReadingLabels.group(m.group)])
    }

    private func groupCard(_ name: String, _ metrics: [Metric]) -> some View {
        let open = choices.isOpen("r:" + name) || !choices.query.trimmingCharacters(in: .whitespaces).isEmpty || choices.pinned != nil
        return VoltCard(padding: 0) {
            VStack(alignment: .leading, spacing: 0) {
                DataGroupHeader(title: L.group(name), open: open,
                                spoken: L.statsGroupReadings(L.group(name))) { VoltMotion.animate(reduce: reduceMotion) { choices.toggleOpen("r:" + name) } }
                if open {
                    ForEach(Array(metrics.enumerated()), id: \.element.key) { index, metric in
                        if index > 0 { Rectangle().fill(VoltPalette.raised).frame(height: 1) }
                        row(metric)
                    }
                }
            }
            .padding(.horizontal, 14)
        }
    }

    private func row(_ metric: Metric) -> some View {
        let live = connection.readings.liveKeys.contains(metric.key)
        let signed = connection.readings.currentSigned
        let product = connection.driveModeProduct
        let name = ReadingsSection.label(metric, signed: signed, driveModeProduct: product)
        let value = ReadingsSection.value(metric, signed: signed, units: units, temperature: temperature, driveModeProduct: product)
        // VoiceOver hears the full name, with its "(raw; unit unknown)" warning where the row shows the short one.
        let spokenName = ReadingsSection.label(metric, signed: signed, full: true, driveModeProduct: product)
        let age = metric.value == nil ? L.statsAgeNotSupplied : live ? L.statsAgeLive : seen(metric)
        let size: CGFloat = dense ? 13 : 14
        return HStack(spacing: 12) {
            Button { details = metric.key } label: {
                DataReadingPair(value: value, font: VoltTypeSpec(.bold, size, .body).font, color: live ? VoltPalette.text : VoltPalette.muted,
                                cue: DataDriveMode.cue(metric.key, number: metric.numericValue, value: metric.value, product: product),
                                live: live && metric.value != nil) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(name).font(VoltTypeSpec(.regular, size, .body).font)
                            .foregroundStyle(live ? VoltPalette.text : VoltPalette.muted)
                        if metric.value != nil && !live {
                            Text(age).font(VoltType.caption.font).foregroundStyle(VoltPalette.staleSmall)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.voltRow)
            .accessibilityLabel(L.statsRowDescription(spokenName, value, age))
            DataStar(on: choices.favourites.contains(metric.key), name: name, chart: false) {
                choices.toggleFavourite(metric.key, catalog: catalog)
            }
        }
        // StatsScreen: 8 dp above and below (4 dense), at least 56 dp (48 dense).
        .padding(.vertical, dense ? 4 : 8)
        .frame(minHeight: dense ? 48 : 56)
        // A reading search result lands here (its key).
        .searchAnchor(metric.key)
    }

    /// StatsScreen.savedTime of the reading's own last arrival (#743 r2 F08), not the connection's last report.
    private func seen(_ metric: Metric) -> String {
        StatsOverview.savedTime(connection.readingWallMs(metric)) { DataTime.recent($0) }
    }

    /// A scooter whose current carries no direction (PowerSign): current and power are magnitudes, so the "(signed)"
    /// label would be wrong; say the direction is unknown, as Android's live displays do. A known drive mode (a model
    /// whose mode names Volt knows: driveModeProduct) is plainly "Drive mode", as StatsScreen.readingLabel.
    static func label(_ m: Metric, signed: Bool, full: Bool = false, driveModeProduct: Int = 0) -> String {
        guard !signed, m.key == "current_a" || m.key == "power_w" else {
            if m.key == "remaining_range_km" { return L.statsScooterRange }
            if DataDriveMode.known(m.key, product: driveModeProduct) { return L.statsDriveMode }
            return full ? ScooterReadingLabels.full(m.key, fallback: m.label) : ScooterReadingLabels.label(m.key, fallback: m.label)
        }
        let base = m.key == "current_a" ? L.current : L.power
        return base + " (" + L.directionUnknown + ")"
    }

    /// The value as Android's Live Stats shows it: speeds, distances and temperatures in the unit settings
    /// (ReadingText.liveStats); a direction-less current or power as its magnitude; a known drive mode as its name
    /// ("ECO"; StatsScreen.display: Telemetry.drivingModeLabel).
    static func value(_ m: Metric, signed: Bool, units: String, temperature: String, driveModeProduct: Int = 0) -> String {
        if m.value != nil, let mode = DataDriveMode.name(m.key, number: m.numericValue, product: driveModeProduct) { return mode }
        return ReadingText.liveStats(key: m.key, value: value(m, signed: signed), number: number(m, signed: signed), units: units,
                                     temperature: temperature) ?? L.noReading
    }

    static func value(_ m: Metric, signed: Bool) -> String {
        guard magnitude(m, signed: signed), let v = m.value else { return m.value ?? L.noReading }
        return String(v.dropFirst())
    }

    /// The number beside value's text: its magnitude where the text's sign was taken off, so the shown language's
    /// quantity match (Telemetry.displayValue) still finds the number in the text ("2,5 A" in German; #1036 r1 F04).
    static func number(_ m: Metric, signed: Bool) -> Double? {
        magnitude(m, signed: signed) ? m.numericValue.map { Swift.abs($0) } : m.numericValue
    }

    /// A direction-less current or power whose text carries a minus: shown as its magnitude.
    private static func magnitude(_ m: Metric, signed: Bool) -> Bool {
        !signed && (m.key == "current_a" || m.key == "power_w") && m.value?.hasPrefix("-") == true
    }
}

/// StatsScreen.showMetricDetails, from a Readings row, a favourite or a device row: the reading's name, "92 % · Live 14:02"
/// (or "Last seen"), the health and energy notes, Add to / Remove from favorites and Close.
private struct DataReadingDetails: ViewModifier {
    @Binding var key: String?
    @ObservedObject var connection: ScooterConnection
    @ObservedObject var choices: DataChoices
    @AppStorage(UnitPreferences.unitsKey) private var units = UnitPreferences.unitsDefault
    @AppStorage(UnitPreferences.temperatureKey) private var temperature = UnitPreferences.temperatureDefault

    func body(content: Content) -> some View {
        content.alert(key.map { title($0) } ?? "", isPresented: Binding(get: { key != nil }, set: { if !$0 { key = nil } }),
                      presenting: key) { key in
            Button(choices.favourites.contains(key) ? L.statsDetailRemoveFavourite : L.statsDetailAddFavourite) {
                choices.toggleFavourite(key, catalog: HistoryCatalog.metrics.map(\.key))
            }
            Button(L.commonClose, role: .cancel) {}
        } message: { key in
            Text(detailText(key))
        }
    }

    private func title(_ key: String) -> String {
        guard let m = connection.readings.groups.flatMap(\.metrics).first(where: { $0.key == key }) else { return key }
        return ReadingsSection.label(m, signed: connection.readings.currentSigned, driveModeProduct: connection.driveModeProduct)
    }

    /// StatsScreen.showMetricDetails: "92 % · Live 14:02" or "… · Last seen 14:02", with the health and energy notes; a raw
    /// reading keeps its "(raw)" marker here ("0x1A2B (raw) · Live 14:02").
    private func detailText(_ key: String) -> String {
        guard let m = connection.readings.groups.flatMap(\.metrics).first(where: { $0.key == key }), m.value != nil else { return L.commonNotReported }
        let product = connection.driveModeProduct
        let value = ReadingsSection.value(m, signed: connection.readings.currentSigned, units: units, temperature: temperature, driveModeProduct: product)
        var text = DataReadingDetail.line(value: value, when: DataTime.recent(connection.readingWallMs(m)),
                                          live: connection.readings.liveKeys.contains(key), raw: DataReadingDetail.raw(m, driveModeProduct: product))
        if key == "battery_health_percent" { text += L.statsDetailHealthNote }
        if key == "energy_throughput_wh" { text += L.statsDetailEnergyNote }
        return text
    }
}

/// The details' first line (StatsScreen.showMetricDetails), apart from the view so it can be tested.
enum DataReadingDetail {
    /// StatsScreen.raw: a known drive mode is raw when its name is a raw code; anything else by Telemetry.rawReading.
    static func raw(_ m: Metric, driveModeProduct: Int) -> Bool {
        raw(key: m.key, label: m.label, value: m.value, number: m.numericValue, driveModeProduct: driveModeProduct)
    }

    static func raw(key: String, label: String, value: String?, number: Double?, driveModeProduct: Int) -> Bool {
        guard value != nil else { return false }
        if DataDriveMode.known(key, product: driveModeProduct), let number {
            return Telemetry.rawReading(label: nil, value: Telemetry.drivingModeLabel(productId: driveModeProduct, code: number))
        }
        return Telemetry.rawReading(label: label, value: value)
    }

    /// The line for a reading's shown value. A raw value's own " (raw)" goes (Telemetry.displayValue drops it), so the
    /// line's marker is the only one.
    static func line(value shownValue: String, when: String, live: Bool, raw: Bool) -> String {
        let value = raw && shownValue.hasSuffix(Telemetry.rawSuffix) ? String(shownValue.dropLast(Telemetry.rawSuffix.count)) : shownValue
        switch (raw, live, when.isEmpty) {
        case (true, true, true): return L.statsDetailRawLive(value)
        case (true, true, false): return L.statsDetailRawLiveWhen(value, when)
        case (true, false, true): return L.statsDetailRawSeen(value)
        case (true, false, false): return L.statsDetailRawSeenWhen(value, when)
        case (false, true, true): return L.statsDetailLive(value)
        case (false, true, false): return L.statsDetailLiveWhen(value, when)
        case (false, false, true): return L.statsDetailSeen(value)
        case (false, false, false): return L.statsDetailSeenWhen(value, when)
        }
    }
}

extension View {
    /// The reading's details (StatsScreen.showMetricDetails) while `key` names one.
    func dataReadingDetails(_ key: Binding<String?>, connection: ScooterConnection, choices: DataChoices) -> some View {
        modifier(DataReadingDetails(key: key, connection: connection, choices: choices))
    }
}

/// A known drive mode (StatsScreen.isKnownDriveMode): the driving_mode reading of a model whose mode names Volt knows.
enum DataDriveMode {
    static func known(_ key: String, product: Int) -> Bool { key == "driving_mode" && product != 0 }
    /// Its name ("ECO", "SPORT"), or a raw code for a code the model's names don't cover; nil for any other reading.
    static func name(_ key: String, number: Double?, product: Int) -> String? {
        guard known(key, product: product), let number else { return nil }
        return Telemetry.drivingModeLabel(productId: product, code: number)
    }

    /// Ui.DriveMode: the modes Volt gives a colour or a symbol, by Telemetry's English label.
    enum Cue { case sport, eco, walk, other }

    /// StatsScreen.driveMode + Ui.DriveMode.of: a known drive mode's cue (#743 r2 F07); .other for any other reading.
    static func cue(_ key: String, number: Double?, value: String?, product: Int) -> Cue {
        guard known(key, product: product), value != nil else { return .other }
        switch number.map({ Telemetry.drivingModeLabel(productId: product, code: $0) }) ?? value {
        case "SPORT": return .sport
        case "ECO": return .eco
        case "WALK": return .walk
        default: return .other
        }
    }

    /// Ui.styleDriveMode: SPORT red, ECO green, WALK in the text colour (drawn as the walker); last-known modes grey;
    /// nil leaves the row's own colour.
    static func color(_ cue: Cue, live: Bool) -> Color? {
        switch cue {
        case .sport: return live ? VoltPalette.accent : VoltPalette.muted
        case .eco: return live ? VoltPalette.ok : VoltPalette.muted
        case .walk: return live ? VoltPalette.text : VoltPalette.muted
        case .other: return nil
        }
    }
}

/// The clock or date-and-clock of a recent time (DisplayTime.recent), in the rider's 12/24-hour choice.
enum DataTime {
    static func recent(_ wallMs: Int64) -> String {
        DisplayTime.recent(wallMs: wallMs, nowMs: Int64(Date().timeIntervalSince1970 * 1000), use24Hour: AppSettingsState.use24Hour,
                           locale: AppSettingsState.displayLocale)
    }
}

/// The search field above Readings and Charts (Ui.styleSearch): a rounded field with its magnifier.
struct DataSearchField: View {
    @Binding var text: String
    let description: String
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(VoltPalette.muted).accessibilityHidden(true)
            TextField(L.statsSearchHint, text: $text)
                .font(VoltType.body.font)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .accessibilityLabel(description)
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(VoltPalette.muted) }
                    .buttonStyle(.voltRow).accessibilityLabel(L.cancel)
            }
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 48)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(VoltPalette.surface))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(VoltPalette.outline, lineWidth: 1))
    }
}

/// A group card's heading (StatsScreen and StatsCharts): the group's name and its chevron, the whole row a button.
struct DataGroupHeader: View {
    let title: String
    let open: Bool
    let spoken: String
    let toggle: () -> Void
    var body: some View {
        Button(action: toggle) {
            HStack {
                Text(title).font(VoltTypeSpec(.bold, 17, .headline).font).foregroundStyle(VoltPalette.text)
                Spacer(minLength: 8)
                Image(systemName: open ? "chevron.down" : "chevron.right")
                    .voltSymbol(15, weight: .semibold).foregroundStyle(VoltPalette.text).accessibilityHidden(true)
            }
            .frame(minHeight: 60)
            .contentShape(Rectangle())
        }
        .buttonStyle(.voltRow)
        .accessibilityLabel(spoken)
        .accessibilityValue(open ? L.statsStateExpanded : L.statsStateCollapsed)
        .accessibilityAddTraits(.isHeader)
    }
}

/// A reading's or chart's star (☆ / ★ in Volt's orange), a 48-point target.
struct DataStar: View {
    let on: Bool
    let name: String
    let chart: Bool
    let toggle: () -> Void
    var body: some View {
        Button(action: toggle) {
            Text(on ? "★" : "☆")
                .font(VoltTypeSpec(.regular, chart ? 21 : 17, .body).font)
                .foregroundStyle(on ? VoltPalette.lab : VoltPalette.stale)
                .frame(width: 48, height: 48)
                .contentShape(Rectangle())
        }
        .buttonStyle(.voltRow)
        .sensoryFeedback(.selection, trigger: on)
        .accessibilityLabel(chart ? (on ? L.statsChartFavouriteRemove(name) : L.statsChartFavouriteAdd(name))
                            : (on ? L.statsFavouriteRemove(name) : L.statsFavouriteAdd(name)))
        .accessibilityValue(on ? L.statsFavouriteOn : L.statsFavouriteOff)
    }
}

/// StatsScreen.ReadingRow: the name and the value side by side, the value at most 45% of the row (40 to 150 points),
/// stacked (name over value) before a value's longest word would have to break. Subviews: the name's words, the value,
/// and the value's longest word alone (hidden, measured only).
struct DataReadingRowLayout: Layout {
    var gap: CGFloat = 12

    private func cap(_ width: CGFloat) -> CGFloat { min(150, max(40, (width.isFinite ? width : 300) * 0.45)) }

    private func stacked(_ width: CGFloat, _ subviews: Subviews) -> Bool {
        guard subviews.count == 3 else { return false }
        return subviews[2].sizeThatFits(.unspecified).width > cap(width)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 320
        if stacked(width, subviews) {
            let words = subviews[0].sizeThatFits(ProposedViewSize(width: width, height: nil))
            let value = subviews[1].sizeThatFits(ProposedViewSize(width: width, height: nil))
            return CGSize(width: width, height: words.height + 6 + value.height)
        }
        let value = subviews[1].sizeThatFits(ProposedViewSize(width: cap(width), height: nil))
        let words = subviews[0].sizeThatFits(ProposedViewSize(width: max(0, width - value.width - gap), height: nil))
        return CGSize(width: width, height: max(words.height, value.height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let width = bounds.width
        subviews[2].place(at: bounds.origin, proposal: .zero)
        if stacked(width, subviews) {
            let words = subviews[0].sizeThatFits(ProposedViewSize(width: width, height: nil))
            subviews[0].place(at: bounds.origin, proposal: ProposedViewSize(width: width, height: words.height))
            subviews[1].place(at: CGPoint(x: bounds.minX, y: bounds.minY + words.height + 6), proposal: ProposedViewSize(width: width, height: nil))
            return
        }
        let value = subviews[1].sizeThatFits(ProposedViewSize(width: cap(width), height: nil))
        let wordsWidth = max(0, width - value.width - gap)
        let words = subviews[0].sizeThatFits(ProposedViewSize(width: wordsWidth, height: nil))
        subviews[0].place(at: CGPoint(x: bounds.minX, y: bounds.midY - words.height / 2), proposal: ProposedViewSize(width: wordsWidth, height: words.height))
        subviews[1].place(at: CGPoint(x: bounds.maxX - value.width, y: bounds.midY - value.height / 2),
                          proposal: ProposedViewSize(width: value.width, height: value.height))
    }

    /// The value's longest word (split at white space), for the third subview.
    static func longestWord(_ value: String) -> String {
        value.split(whereSeparator: { $0 == " " || $0 == "\u{00A0}" }).map(String.init).max { $0.count < $1.count } ?? value
    }
}

/// A row's name and value in DataReadingRowLayout.
struct DataReadingPair<Words: View>: View {
    let value: String
    let font: Font
    let color: Color
    /// A known drive mode's cue (Ui.styleDriveMode), and whether the reading is live (its colour).
    let cue: DataDriveMode.Cue
    let live: Bool
    let words: Words
    /// Ui.styleDriveMode's walker: 24 dp at the default size, growing with the text to at most 36.
    @ScaledMetric(relativeTo: .body) private var walker: CGFloat = 24

    init(value: String, font: Font, color: Color, cue: DataDriveMode.Cue = .other, live: Bool = true, @ViewBuilder words: () -> Words) {
        self.value = value; self.font = font; self.color = color; self.cue = cue; self.live = live; self.words = words()
    }

    var body: some View {
        let shown = DataDriveMode.color(cue, live: live) ?? color
        DataReadingRowLayout {
            words
            if cue == .walk {
                // The word's place: the row's spoken name keeps "WALK" (its accessibility label is the whole row's).
                VoltLineIcon(key: "walk", size: min(36, max(24, walker))).foregroundStyle(shown)
            } else {
                Text(value).font(font).foregroundStyle(shown).multilineTextAlignment(.leading).monospacedDigit()
            }
            Text(DataReadingRowLayout.longestWord(value)).font(font).monospacedDigit().fixedSize().hidden().accessibilityHidden(true)
        }
    }
}
