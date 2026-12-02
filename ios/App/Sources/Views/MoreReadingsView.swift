// "More readings": Telemetry's whole catalogue that the scooter has supplied, grouped like Telemetry's groups.
// Labels and values are VoltKit's English data, as Android's Live Stats shows them.

import SwiftUI
import VoltKit

struct MoreReadingsView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        List {
            if let c = model.connection {
                ReadingsList(connection: c)
            } else {
                Text(L.noReadingsYet).foregroundStyle(.secondary)
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(L.moreReadings)
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct ReadingsList: View {
    @ObservedObject var connection: ScooterConnection

    var body: some View {
        let groups = connection.readings.groups
        if groups.isEmpty {
            Text(L.noReadingsYet).foregroundStyle(.secondary)
        }
        ForEach(groups, id: \.name) { group in
            Section(L.group(group.name)) {
                ForEach(group.metrics, id: \.key) { metric in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(metric.label).font(.subheadline).foregroundStyle(.secondary)
                        Text(metric.value ?? L.noReading).font(.body).monospacedDigit().textSelection(.enabled)
                    }
                    .padding(.vertical, 2)
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}
