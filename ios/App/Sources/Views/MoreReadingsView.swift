// "More readings": Telemetry's whole catalogue that the scooter has supplied, grouped like Telemetry's groups, in
// Volt's card-and-section look. Labels and values are VoltKit's English data, as Android's Live Stats shows them.

import SwiftUI
import VoltKit

struct MoreReadingsView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VoltPage(title: L.moreReadings) {
            if let c = model.connection {
                ReadingsList(connection: c)
            } else {
                empty
            }
        }
        .navigationTitle("")
    }

    private var empty: some View {
        Text(L.noReadingsYet)
            .font(Saira.font(.regular, 17, relativeTo: .body))
            .foregroundStyle(VoltPalette.muted)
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

    var body: some View {
        let groups = connection.readings.groups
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
                        VStack(alignment: .leading, spacing: 2) {
                            Text(metric.label)
                                .font(Saira.font(.regular, 15, relativeTo: .subheadline))
                                .foregroundStyle(VoltPalette.muted)
                            Text(metric.value ?? L.noReading)
                                .font(Saira.font(.semibold, 18, relativeTo: .body))
                                .foregroundStyle(VoltPalette.text)
                                .monospacedDigit()
                                .textSelection(.enabled)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 12)
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
    }
}
