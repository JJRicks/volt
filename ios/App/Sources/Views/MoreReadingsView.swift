// "More readings": Telemetry's whole catalogue that the scooter has supplied, grouped like Telemetry's groups, in
// Volt's card-and-section look. Labels and values are VoltKit's English data, as Android's Live Stats shows them.
// As on Android, each value is live by its own freshness rule; when the link isn't up, the page says so ("Disconnected
// · last seen …", "Reconnecting") and every value is a muted last-known value, never shown as current.

import SwiftUI
import VoltKit

struct MoreReadingsView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var router: Router

    var body: some View {
        VoltPage(title: L.moreReadings) {
            if let c = model.connection {
                ReadingsList(connection: c, exitSimulation: { model.exitSimulation(); router.path = [] })
            } else {
                Text(L.noReadingsYet)
                    .font(Saira.font(.regular, 17, relativeTo: .body))
                    .foregroundStyle(VoltPalette.muted)
            }
        }
        .navigationTitle("")
    }
}

/// Android's section label: small, spaced capitals.
struct VoltSectionLabel: View {
    let text: String
    var body: some View {
        Text(text.uppercased())
            .font(Saira.font(.semibold, 15, relativeTo: .footnote))
            .tracking(1.6)
            .foregroundStyle(VoltPalette.muted)
            .padding(.horizontal, 8)
            .padding(.top, 12)
            .accessibilityAddTraits(.isHeader)
    }
}

private struct ReadingsList: View {
    @ObservedObject var connection: ScooterConnection
    let exitSimulation: () -> Void
    @AppStorage(UnitPreferences.unitsKey) private var units = UnitPreferences.unitsDefault
    @AppStorage(UnitPreferences.temperatureKey) private var temperature = UnitPreferences.temperatureDefault

    var body: some View {
        let state = DashboardState(connection, units: units, temperature: temperature)
        let groups = connection.readings.groups
        if state.isSimulated { SimulationBanner(exit: exitSimulation) }
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Circle().fill(state.live ? VoltPalette.ok : VoltPalette.muted).frame(width: 8, height: 8).accessibilityHidden(true)
            Text(state.live ? state.status : state.statusLine)
                .font(Saira.font(.regular, 15, relativeTo: .subheadline))
                .foregroundStyle(VoltPalette.muted)
        }
        .padding(.horizontal, 4)
        if groups.isEmpty {
            Text(L.noReadingsYet)
                .font(Saira.font(.regular, 17, relativeTo: .body))
                .foregroundStyle(VoltPalette.muted)
        }
        ForEach(groups, id: \.name) { group in
            VoltSectionLabel(text: L.group(group.name))
            VoltCard(padding: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(group.metrics.enumerated()), id: \.element.key) { index, metric in
                        if index > 0 { Rectangle().fill(VoltPalette.outline).frame(height: 1).padding(.leading, 18) }
                        row(metric, live: connection.readings.liveKeys.contains(metric.key),
                            signed: connection.readings.currentSigned, units: units, temperature: temperature)
                    }
                }
            }
        }
    }

    private func row(_ metric: Metric, live: Bool, signed: Bool, units: String, temperature: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(ReadingsList.label(metric, signed: signed))
                .font(Saira.font(.regular, 15, relativeTo: .subheadline))
                .foregroundStyle(VoltPalette.muted)
            Text(ReadingsList.value(metric, signed: signed, units: units, temperature: temperature))
                .font(Saira.font(.semibold, 18, relativeTo: .body))
                .foregroundStyle(live ? VoltPalette.text : VoltPalette.muted)
                .monospacedDigit()
                .textSelection(.enabled)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .accessibilityElement(children: .combine)
        .accessibilityValue(L.staleAccessibility(live: live, hasValue: metric.value != nil))
    }

    /// A scooter whose current carries no direction (PowerSign): current and power are magnitudes, so the "(signed)"
    /// label would be wrong; say the direction is unknown, as Android's live displays do.
    static func label(_ m: Metric, signed: Bool) -> String {
        guard !signed, m.key == "current_a" || m.key == "power_w" else { return ScooterReadingLabels.label(m.key, fallback: m.label) }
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
