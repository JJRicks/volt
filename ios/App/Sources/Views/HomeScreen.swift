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

// Settings (HubPages.SETTINGS) is Views/Settings/SettingsView.swift.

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
    /// The orange LAB badge after the title (RidesScreen.labBadge), if any.
    var badge: String? = nil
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
            if let badge {
                HStack(spacing: 8) {
                    Text(title)
                        .font(VoltType.body.font)
                        .foregroundStyle(VoltPalette.text)
                        .fixedSize(horizontal: false, vertical: true)
                    LabBadge(text: badge)
                }
            } else {
                Text(title)
                    .font(VoltType.body.font)
                    .foregroundStyle(VoltPalette.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let subtitle {
                Text(subtitle)
                    .font(VoltType.caption.font)
                    .foregroundStyle(VoltPalette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}


/// RidesScreen.labBadge: the orange LAB tag (10.5 pt bold capitals, a little apart, in an orange outline).
struct LabBadge: View {
    let text: String
    @ScaledMetric(relativeTo: .caption2) private var size: CGFloat = 10.5

    var body: some View {
        Text(text)
            .font(.system(size: size, weight: .bold))
            .kerning(size * 0.08)
            .lineLimit(1)
            .fixedSize()
            .foregroundStyle(VoltPalette.lab)
            .padding(.horizontal, 7).padding(.vertical, 2)
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(VoltPalette.lab.opacity(0.47), lineWidth: 1))
            .accessibilityHidden(true)
    }
}
