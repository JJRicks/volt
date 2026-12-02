// Android's Hub on the iPhone (HubPages): Home is the root and shows the active scooter (ScooterProfiles.active), or
// the simulation while one runs; with no saved scooter, Android's first-run Welcome. Settings, its My scooters and
// Developer options pages hang off Home as HubPages.PARENTS has them. Pages the iPhone doesn't have yet are left out
// (work/ios-port/nav-STATE.md lists them in Android's Home order).

import SwiftUI
import VoltKit

struct HomeScreen: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        // A simulation stays on Home until it's exited (its link may end by itself: last-known readings).
        if let c = model.connection, c.isSimulated {
            DashboardScreen(scooterID: nil)
        } else if let active = model.activeScooter {
            DashboardScreen(scooterID: active.id).id(active.id)
        } else {
            EmptyHome()
        }
    }
}

/// No saved scooter: Android opens on setup's Welcome ("Your scooter, no cloud", Get started). Its paths to an owner key
/// are Android's own (USB, Shizuku, a backup); the iPhone's one path is Add a scooter, so Get started opens it.
/// Settings stays reachable for Units and Developer options' Simulation, as Android's Skip leads to Home's gear.
struct EmptyHome: View {
    @EnvironmentObject private var router: Router

    var body: some View {
        VoltPage(title: L.welcomeTitle, subtitle: L.emptyScooters) {
            EmptyView()
        } bottom: {
            Button(L.getStarted) { router.path = [.add] }
                .buttonStyle(VoltPrimaryButtonStyle())
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { router.path = [.settings] } label: { Image(systemName: "gearshape") }
                    .accessibilityLabel(L.settings)
                    .tint(VoltPalette.text)
            }
        }
    }
}

/// Settings (HubPages.SETTINGS), in Android's order with only the rows the iPhone has: Units; Scooters & data's My
/// scooters; About's Developer options.
struct SettingsView: View {
    @EnvironmentObject private var model: AppModel
    @AppStorage(UnitPreferences.unitsKey) private var units = UnitPreferences.unitsDefault
    @AppStorage(UnitPreferences.temperatureKey) private var temperature = UnitPreferences.temperatureDefault

    var body: some View {
        VoltPage(title: L.settings) {
            SettingsGroup {
                SettingsLinkRow(title: L.unitsTitle, value: UnitPreferences.summary(units: units, temperature: temperature), route: .units)
            }
            SettingsLabel(text: L.settingsSectionScooters)
            SettingsGroup {
                SettingsLinkRow(title: L.scooters, subtitle: scootersSubtitle, route: .scooters)
            }
            SettingsLabel(text: L.settingsSectionAbout)
            SettingsGroup {
                SettingsLinkRow(title: L.developerOptions, value: simulating ? L.simulating : nil, valueColor: VoltPalette.lab,
                                route: .developer)
            }
        }
        .navigationTitle("")
    }

    private var simulating: Bool { model.connection?.isSimulated == true && model.connection?.phase != .closed }

    /// Android's "UT5 MAX · connected": the active scooter and its state.
    private var scootersSubtitle: String? {
        guard let active = model.activeScooter, let row = model.rows().first(where: { $0.id == active.id }) else { return nil }
        return row.title + " · " + row.status.lowercased()
    }
}

/// Settings › Developer options (HubPages.SETTINGS_DEVELOPER): Android's "Simulate scooter as connected" switch.
struct DeveloperOptionsView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        let on = model.connection?.isSimulated == true && model.connection?.phase != .closed
        VoltPage(title: L.developerOptions) {
            SettingsGroup {
                SettingsToggleRow(title: L.simulateScooter, isOn: Binding(
                    get: { on },
                    set: { if $0 { model.startSimulation() } else { model.exitSimulation() } }))
            }
            if on {
                Text(L.simulationActive)
                    .font(VoltType.caption.font)
                    .foregroundStyle(VoltPalette.muted)
            }
        }
        .navigationTitle("")
    }
}

// MARK: Android's settings rows (MoreScreen's group, row and toggle row)

struct SettingsLabel: View {
    let text: String
    var body: some View {
        Text(text.uppercased())
            // Ui.sectionLabel (Ui.java:289-292): 11 sp semibold capitals, 0.08 em apart, 4 dp in, 14 dp above, 6 below.
            .font(VoltType.sectionLabel.font)
            .kerning(VoltType.sectionTracking)
            .foregroundStyle(VoltPalette.muted)
            .padding(.horizontal, 4)
            .padding(.top, 14 - VoltMetrics.cardGap)
            .padding(.bottom, 6 - VoltMetrics.cardGap)
            .accessibilityAddTraits(.isHeader)
    }
}

struct SettingsGroup<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        VoltCard(padding: 0) {
            VStack(spacing: 0) { content }
        }
    }
}

struct SettingsLinkRow: View {
    let title: String
    var subtitle: String? = nil
    var value: String? = nil
    var valueColor: Color = VoltPalette.muted
    let route: Route
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        NavigationLink(value: route) {
            HStack(spacing: VoltMetrics.rowIconGap) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(VoltType.body.font)
                        .foregroundStyle(VoltPalette.text)
                    if let subtitle {
                        Text(subtitle)
                            .font(VoltType.caption.font)
                            .foregroundStyle(VoltPalette.muted)
                    }
                    if let value, typeSize.isAccessibilitySize {
                        Text(value)
                            .font(VoltType.rowValue.font)
                            .foregroundStyle(valueColor)
                    }
                }
                Spacer(minLength: 8)
                if let value, !typeSize.isAccessibilitySize {
                    Text(value)
                        .font(VoltType.rowValue.font)
                        .foregroundStyle(valueColor)
                        .multilineTextAlignment(.trailing)
                }
                Image(systemName: "chevron.right")
                    .voltSymbol(13, weight: .semibold)
                    .foregroundStyle(VoltPalette.muted)
                    .accessibilityHidden(true)
            }
            // Ui.settingRow (Ui.java:666-667) in Ui.groupCard's 12 dp sides: 10 dp above and below, 56 dp at least.
            .padding(.horizontal, VoltMetrics.groupCardPaddingHorizontal)
            .padding(.vertical, VoltMetrics.rowPaddingVertical)
            .frame(minHeight: VoltMetrics.rowMinHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct SettingsToggleRow: View {
    let title: String
    /// Android's caption under the row's title (preferenceToggle's sub-line), if any.
    var subtitle: String? = nil
    @Binding var isOn: Bool
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Group {
            if typeSize.isAccessibilitySize {
                // The largest text: the words get the row's whole width (never a break mid-word), the switch under them.
                VStack(alignment: .leading, spacing: 8) {
                    label
                    Toggle(title, isOn: $isOn).labelsHidden()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
            } else {
                Toggle(isOn: $isOn) { label }
            }
        }
        .tint(VoltPalette.accent)
        .padding(.horizontal, VoltMetrics.groupCardPaddingHorizontal)
        .padding(.vertical, VoltMetrics.rowPaddingVertical)
        .frame(minHeight: VoltMetrics.rowMinHeight)
    }

    private var label: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(VoltType.body.font)
                .foregroundStyle(VoltPalette.text)
                .fixedSize(horizontal: false, vertical: true)
            if let subtitle {
                Text(subtitle)
                    .font(VoltType.caption.font)
                    .foregroundStyle(VoltPalette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
