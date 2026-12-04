// "More readings": Telemetry's whole catalogue that the scooter has supplied, grouped like Telemetry's groups, in
// Volt's card-and-section look. Labels and values are VoltKit's English data, as Android's Live Stats shows them.
// As on Android, each value is live by its own freshness rule; when the link isn't up, the page says so ("Disconnected
// · last seen …", "Reconnecting") and every value is a muted last-known value, never shown as current.

import SwiftUI
import VoltKit

struct MoreReadingsView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var router: Router

    @State private var storedSize: String?

    var body: some View {
        VoltPage(title: L.moreReadings, page: HubPages.data) {
            if let c = model.connection {
                ReadingsList(connection: c, exitSimulation: { model.exitSimulation(); router.path = [] })
            } else {
                Text(L.noReadingsYet)
                    .font(VoltType.body.font)
                    .foregroundStyle(VoltPalette.muted)
            }
            // Under every section: Data's link to Data & history, with the stored history's size (StatsScreen).
            SettingsGroup {
                SettingsLinkRow(title: L.dataStorageTitle, value: storedSize, route: .dataStorage)
            }
        }
        .navigationTitle("")
        .onAppear { model.history.storage { storedSize = $0.bytes > 0 ? DataStorageView.shownMib($0.bytes) : nil } }
    }
}

/// Android's section label: small, spaced capitals.
struct VoltSectionLabel: View {
    let text: String
    var body: some View {
        Text(text.uppercased())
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

struct ReadingsList: View {
    @ObservedObject var connection: ScooterConnection
    let exitSimulation: () -> Void
    @AppStorage(UnitPreferences.unitsKey) private var units = UnitPreferences.unitsDefault
    @AppStorage(UnitPreferences.temperatureKey) private var temperature = UnitPreferences.temperatureDefault
    /// Data & history's Live Stats detail (StatsScreen.dense): dense rows are tighter, their text a size smaller.
    @AppStorage("stats_density") private var density = "comfortable"
    private var dense: Bool { density == "dense" }
    /// StatsScreen's 14 sp row text becomes 13 sp when dense.
    private func sized(_ spec: VoltTypeSpec) -> VoltTypeSpec { dense ? VoltTypeSpec(spec.weight, spec.size * 13 / 14, spec.style) : spec }

    var body: some View {
        let state = DashboardState(connection, units: units, temperature: temperature)
        let groups = connection.readings.groups
        if state.isSimulated { SimulationBanner(exit: exitSimulation) }
        // Not connected, the header's connection line says so (HubPages.headerConnectionLine); connected, Live Stats' title
        // keeps its live dot.
        if state.live {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Circle().fill(VoltPalette.ok).frame(width: 8, height: 8).accessibilityHidden(true)
                Text(state.status)
                    .font(VoltType.homeStatus.font)
                    .foregroundStyle(VoltPalette.muted)
            }
        }
        if groups.isEmpty {
            Text(L.noReadingsYet)
                .font(VoltType.body.font)
                .foregroundStyle(VoltPalette.muted)
        }
        ForEach(groups, id: \.name) { group in
            VoltSectionLabel(text: L.group(group.name))
            VoltCard(padding: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(group.metrics.enumerated()), id: \.element.key) { index, metric in
                        if index > 0 { Rectangle().fill(VoltPalette.outline).frame(height: 1).padding(.leading, VoltMetrics.cardPadding) }
                        row(metric, live: connection.readings.liveKeys.contains(metric.key),
                            signed: connection.readings.currentSigned, units: units, temperature: temperature)
                            .searchAnchor(metric.key)
                    }
                }
            }
        }
    }

    private func row(_ metric: Metric, live: Bool, signed: Bool, units: String, temperature: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            // The full name where it fits on one line, else the short one (Android's ladder): the raw battery values
            // keep "unit unknown", which only their full names say. VoiceOver reads the full name.
            ViewThatFits(in: .horizontal) {
                Text(ReadingsList.label(metric, signed: signed, full: true)).lineLimit(1)
                Text(ReadingsList.label(metric, signed: signed))
            }
            .font(sized(VoltType.readingLabel).font)
            .foregroundStyle(VoltPalette.muted)
            .accessibilityLabel(ReadingsList.label(metric, signed: signed, full: true))
            Text(ReadingsList.value(metric, signed: signed, units: units, temperature: temperature))
                .font(sized(VoltType.body.weight(.semibold)).font)
                .foregroundStyle(live ? VoltPalette.text : VoltPalette.muted)
                .monospacedDigit()
                .textSelection(.enabled)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, VoltMetrics.cardPadding)
        // StatsScreen: 8 dp above and below, 4 when dense.
        .padding(.vertical, dense ? VoltMetrics.rowPaddingVertical / 2 : VoltMetrics.rowPaddingVertical)
        .accessibilityElement(children: .combine)
        .accessibilityValue(L.staleAccessibility(live: live, hasValue: metric.value != nil))
    }

    /// A scooter whose current carries no direction (PowerSign): current and power are magnitudes, so the "(signed)"
    /// label would be wrong; say the direction is unknown, as Android's live displays do.
    static func label(_ m: Metric, signed: Bool, full: Bool = false) -> String {
        guard !signed, m.key == "current_a" || m.key == "power_w" else {
            return full ? ScooterReadingLabels.full(m.key, fallback: m.label) : ScooterReadingLabels.label(m.key, fallback: m.label)
        }
        let base = m.key == "current_a" ? L.current : L.power
        return base + " (" + L.directionUnknown + ")"
    }

    /// The value as Android's Live Stats shows it: speeds, distances and temperatures in the unit settings
    /// (ReadingText.liveStats); a direction-less current or power as its magnitude.
    static func value(_ m: Metric, signed: Bool, units: String, temperature: String) -> String {
        ReadingText.liveStats(key: m.key, value: value(m, signed: signed), number: m.numericValue, units: units, temperature: temperature)
            ?? L.noReading
    }

    static func value(_ m: Metric, signed: Bool) -> String {
        guard !signed, m.key == "current_a" || m.key == "power_w", let v = m.value, v.hasPrefix("-") else { return m.value ?? L.noReading }
        return String(v.dropFirst())
    }
}
