// Usable ride energy on Battery & charging (the hub layout plan): Clean Home has no widgets, so its owners find the
// estimate here. Battery & charging's row (MainActivity.usableEnergyRow, ControlsPages.USABLE_ENERGY) carries the
// Experimental tag after its name and opens Estimates & charger, where the panel (UsableEnergyPanel) is the widget
// dashboard's own capacity card under an Experimental label.

import SwiftUI
import VoltKit

/// The row: its name with the Experimental tag under it (SettingLine.tag puts the tag in the sub-line's place), and a
/// chevron to Estimates & charger.
struct UsableEnergyRow: View {
    @Environment(\.voltBareRows) private var bare

    var body: some View {
        let name = DashboardScreenText.usableEnergyTitle
        NavigationLink(value: Route(HubPages.batteryEstimates)) {
            HStack(spacing: VoltMetrics.rowIconGap) {
                if !bare { VoltIconSquare(symbol: "battery.100percent") }
                VStack(alignment: .leading, spacing: 3) {
                    Text(name).font(VoltType.rowTitle.font).foregroundStyle(VoltPalette.text)
                        .fixedSize(horizontal: false, vertical: true)
                    ExperimentalTag()
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right").voltSymbol(13, weight: .semibold).foregroundStyle(VoltPalette.muted)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 2)
            .padding(.vertical, VoltMetrics.rowPaddingVertical)
            .frame(minHeight: VoltMetrics.rowMinHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(TextCatalog.string("hub_experimental_row_description", name))
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("battery-usable-energy-row")
        .searchAnchor(HubSearchTables.rowUsableEnergy)
        #if DEBUG
        .background { if RenderSetup.current?.screen == "usable-energy-row" { RenderScrollIntoSight() } }
        #endif
    }
}

/// The Experimental tag (Ui.experimentalTag): amber capitals on an amber tint. Silent where its row's label already says
/// experimental; spoken where it is the only Experimental marking (the panel, #826 round 1 follow-up).
struct ExperimentalTag: View {
    var spoken = false

    var body: some View {
        Text(ControlsText.experimentalBadge.uppercased())
            .font(VoltType.tag.font)
            .tracking(0.04 * VoltType.tag.size)
            .foregroundStyle(VoltPalette.lab)
            .padding(.horizontal, VoltMetrics.tagPaddingHorizontal).padding(.vertical, VoltMetrics.tagPaddingVertical)
            .background(RoundedRectangle(cornerRadius: VoltMetrics.tagRadius, style: .continuous).fill(VoltPalette.lab.opacity(0.16)))
            .accessibilityLabel(ControlsText.experimentalBadge)
            .accessibilityHidden(!spoken)
    }
}

/// UsableEnergyPanel: the Experimental label, then the capacity card in panel mode (no Set reference) for the selected
/// scooter, with the default dashboard's 90-day window and the model's rating.
struct UsableEnergyPanel: View {
    @EnvironmentObject private var model: AppModel
    /// A capacity widget of no dashboard (EnergyPanel's transient Widget("capacity")).
    @State private var widget = DashboardConfig.Widget(id: "battery-usable-energy", type: "capacity")

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ExperimentalTag(spoken: true)
                .padding(.leading, 4).padding(.top, 14).padding(.bottom, 8)
                .accessibilityIdentifier("battery-usable-energy-label")
            VoltCard {
                CapacityWidget(widget: widget, panel: true)
                    // Another scooter: the card starts again for it (the page rebuilds on Android).
                    .id(model.activeScooter?.id)
            }
            .accessibilityIdentifier("battery-usable-energy")
        }
        .padding(.bottom, 16)
    }
}
