// My scooters, as Android's (MoreScreen's scooter list): "Add a scooter" first, then a card per saved scooter with
// its name, the "Current" pill and connection state, the model, and a Connect or Disconnect button; then the
// simulation. Tapping a card opens its dashboard.

import SwiftUI
import VoltKit

struct ScootersView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var router: Router
    @State private var forgetting: ScooterRow?

    var body: some View {
        VoltPage(title: L.scooters) {
            Button { router.path.append(.add) } label: {
                VoltCard(padding: 14, outlined: true) {
                    HStack(spacing: 14) {
                        VoltIconSquare(symbol: "plus")
                        Text(L.addScooter)
                            .font(Saira.font(.bold, 20, relativeTo: .title3))
                            .foregroundStyle(VoltPalette.text)
                            .frame(maxWidth: .infinity)
                        // Balances the icon so the words sit in the middle, as on Android.
                        Color.clear.frame(width: 1, height: 1)
                    }
                }
            }
            .buttonStyle(.plain)

            let rows = model.rows()
            if rows.isEmpty {
                Text(L.emptyScooters)
                    .font(Saira.font(.regular, 17, relativeTo: .body))
                    .foregroundStyle(VoltPalette.muted)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 8)
            }
            ForEach(rows) { row in
                ScooterCard(row: row,
                            isCurrent: model.connection?.scooterID == row.id,
                            open: {
                                model.connect(row.id)
                                router.path.append(.dashboard(row.id))
                            },
                            toggle: {
                                if model.connection?.scooterID == row.id && model.connection?.phase != .closed {
                                    model.disconnect()
                                } else {
                                    model.connect(row.id)
                                }
                            },
                            forget: { forgetting = row })
            }

            Button {
                model.startSimulation()
                router.path.append(.simulation)
            } label: {
                VoltCard(padding: 14, outlined: true) {
                    HStack(spacing: 14) {
                        VoltIconSquare(symbol: "play.fill")
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L.trySimulation)
                                .font(Saira.font(.bold, 20, relativeTo: .title3))
                                .foregroundStyle(VoltPalette.text)
                            Text(L.trySimulationHint)
                                .font(Saira.font(.regular, 15, relativeTo: .subheadline))
                                .foregroundStyle(VoltPalette.muted)
                        }
                        Spacer(minLength: 0)
                    }
                }
            }
            .buttonStyle(.plain)
            .padding(.top, 8)
        }
        .navigationTitle("")
        .confirmationDialog(forgetting.map { L.forgetTitle($0.title) } ?? L.forgetThis,
                            isPresented: Binding(get: { forgetting != nil }, set: { if !$0 { forgetting = nil } }),
                            titleVisibility: .visible, presenting: forgetting) { row in
            Button(L.forget, role: .destructive) { model.forget(row.id) }
            Button(L.cancel, role: .cancel) {}
        } message: { _ in
            Text(L.forgetMessage)
        }
    }
}

struct ScooterCard: View {
    let row: ScooterRow
    let isCurrent: Bool
    let open: () -> Void
    let toggle: () -> Void
    let forget: () -> Void
    @ScaledMetric(relativeTo: .largeTitle) private var picture: CGFloat = 72

    var body: some View {
        VoltCard(padding: 18, outlined: true) {
            VStack(alignment: .leading, spacing: 12) {
                Button(action: open) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(alignment: .center, spacing: 14) {
                            // Android shows the model's photo; the iPhone app has no photos yet.
                            Image(systemName: "scooter")
                                .font(.system(size: picture * 0.5))
                                .foregroundStyle(VoltPalette.muted)
                                .frame(width: picture, height: picture)
                                .accessibilityHidden(true)
                            Text(row.title)
                                .font(Saira.font(.bold, 24, relativeTo: .title2))
                                .foregroundStyle(VoltPalette.text)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.trailing, 40)
                        }
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 10) { pill; status }
                            VStack(alignment: .leading, spacing: 6) { pill; status }
                        }
                        Text(row.model)
                            .font(Saira.font(.regular, 17, relativeTo: .body))
                            .foregroundStyle(VoltPalette.muted)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isButton)

                Button(isCurrent && row.status != L.notConnected ? L.disconnect : L.connect, action: toggle)
                    .buttonStyle(VoltPrimaryButtonStyle())
            }
            .overlay(alignment: .topTrailing) {
                Menu {
                    Button(L.forgetThis, systemImage: "trash", role: .destructive, action: forget)
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(VoltPalette.muted)
                        .frame(width: 44, height: 44)
                        .background(Circle().fill(VoltPalette.raised))
                }
                .accessibilityLabel(L.forgetThis)
            }
        }
        .contextMenu {
            Button(L.forgetThis, systemImage: "trash", role: .destructive, action: forget)
        }
    }

    @ViewBuilder private var pill: some View {
        if isCurrent { VoltPill(text: L.currentScooter) }
    }

    private var status: some View {
        HStack(spacing: 6) {
            Circle().fill(row.live ? VoltPalette.ok : VoltPalette.muted.opacity(0.6)).frame(width: 8, height: 8)
                .accessibilityHidden(true)
            Text(row.status)
                .font(Saira.font(.regular, 17, relativeTo: .body))
                .foregroundStyle(VoltPalette.muted)
        }
    }
}
