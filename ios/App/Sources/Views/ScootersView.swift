// Scooters: the saved scooters with their model and connection state, Add a scooter, and the simulation.

import SwiftUI
import VoltKit

struct ScootersView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var router: Router
    @State private var forgetting: ScooterRow?

    var body: some View {
        List {
            Section(L.yourScooters) {
                let rows = model.rows()
                if rows.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(L.noScooters).font(.body)
                        Text(L.noScootersHint).font(.subheadline).foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 4)
                }
                ForEach(rows) { row in
                    Button {
                        model.connect(row.id)
                        router.path.append(.dashboard(row.id))
                    } label: {
                        ScooterRowView(row: row)
                    }
                    .foregroundStyle(.primary)
                    .swipeActions {
                        Button(L.forget, role: .destructive) { forgetting = row }
                    }
                }
            }
            Section {
                Button {
                    router.path.append(.add)
                } label: {
                    Label(L.addScooter, systemImage: "plus.circle.fill")
                }
            }
            Section {
                Button {
                    model.startSimulation()
                    router.path.append(.simulation)
                } label: {
                    Label(L.trySimulation, systemImage: "play.circle")
                }
            } footer: {
                Text(L.trySimulationHint)
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(L.scooters)
        .confirmationDialog(L.forgetTitle, isPresented: Binding(get: { forgetting != nil }, set: { if !$0 { forgetting = nil } }),
                            titleVisibility: .visible, presenting: forgetting) { row in
            Button(L.forget, role: .destructive) { model.forget(row.id) }
            Button(L.cancel, role: .cancel) {}
        } message: { _ in
            Text(L.forgetMessage)
        }
    }
}

struct ScooterRowView: View {
    let row: ScooterRow

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: "scooter")
                .font(.title3)
                .foregroundStyle(.tint)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(row.title).font(.headline)
                Text(row.model).font(.subheadline).foregroundStyle(.secondary)
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Circle()
                        .fill(row.live ? Color.green : Color.secondary.opacity(0.5))
                        .frame(width: 8, height: 8)
                        .accessibilityHidden(true)
                    Text(row.status).font(.footnote).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}
