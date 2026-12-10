// Android's Hub on the iPhone (HubPages): Home is the root and shows the active scooter (ScooterProfiles.active), or
// the simulation while one runs; with no saved scooter, Android's first-run Welcome. Settings, its My scooters and
// Developer options pages hang off Home as HubPages.PARENTS has them. Pages the iPhone doesn't have yet are left out
// (work/ios-port/nav-STATE.md lists them in Android's Home order).

import SwiftUI
import VoltKit

struct HomeScreen: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        Group {
            // A simulation stays on Home until it's exited (its link may end by itself: last-known readings).
            if let c = model.connection, c.isSimulated {
                DashboardScreen(scooterID: nil)
            } else if let active = model.activeScooter {
                DashboardScreen(scooterID: active.id).id(active.id)
            } else {
                EmptyHome()
            }
        }
        // The charging view's tip sheets, on Home itself so they outlive the tip (KeepOnViews).
        .modifier(EstimateTipSheetHost())
    }
}

/// No saved scooter: Android opens on setup's Welcome (Views/Setup/SetupWelcome.swift): Get started opens setup's
/// "How would you like to set up?" with the iPhone's ways to an owner key. Settings stays reachable from its gear, for
/// Units and Developer options' Simulation, as Android's Skip leads to Home's gear.
struct EmptyHome: View {
    var body: some View { SetupWelcomeView() }
}

// Settings (HubPages.SETTINGS) is Views/Settings/SettingsView.swift.

/// Settings › Developer options (HubPages.SETTINGS_DEVELOPER), as MoreScreen.developerOptions lays it out: the
/// Compatibility check, then Android's "Simulate scooter as connected" switch and the simulation's Scene (Parked,
/// Riding, Charging), the simulating note in orange, and Test layouts › slot 3. Every row is MoreScreen.row's, with its
/// icon tile. Simulated model and Drive mode follow the Simulate switch (MoreScreen.developerOptions' order).
struct DeveloperOptionsView: View {
    @EnvironmentObject private var model: AppModel
    @State private var choosingScene = false
    @State private var choosingModel = false
    @State private var choosingDriveMode = false
    @State private var confirmingSlot = false

    var body: some View {
        let on = model.connection?.isSimulated == true && model.connection?.phase != .closed
        VoltPage(title: L.developerOptions) {
            SettingsGroup {
                // openCompatibility(false): Service › Compatibility check.
                SettingsLinkRow(title: TextCatalog.string("more_dev_compat"), subtitle: TextCatalog.string("more_dev_compat_sub"),
                                style: .more, icon: "check", route: .compatibility)
                    .accessibilityIdentifier("developer-compatibility-check")
            }
            SettingsGroup {
                SettingsToggleRow(title: L.simulateScooter, style: .more, icon: "scooter", isOn: Binding(
                    get: { on },
                    set: { if $0 { model.startSimulation(charge: .start) } else { model.exitSimulation() } }))
                SettingsDivider()
                // MoreScreen.refreshSimulation: the model's short label, chosen with or without a simulation running.
                SettingsActionRow(title: TextCatalog.string("more_dev_simulated_model"),
                                  value: SimulatorModels.shortLabel(model.simulatedModel ?? SimulatorModels.find(nil, nil)),
                                  style: .more, icon: "scooter", identifier: "developer-simulation-model") { choosingModel = true }
                SettingsDivider()
                // MoreScreen.simulatorRow: Parked while not simulating, and it changes only while simulating.
                SettingsActionRow(title: L.simulationScene,
                                  value: L.simulationSceneName(on ? model.connection?.simulatedScene ?? .parked : .parked),
                                  style: .more, icon: "scooter", identifier: "developer-simulation-scene", enabled: on) { choosingScene = true }
                SettingsDivider()
                // Sport (the model's) while not simulating; each simulation starts Parked in Sport.
                SettingsActionRow(title: TextCatalog.string("more_dev_simulation_drive_mode"),
                                  value: SimulatedModel.driveModeName(DeveloperOptionsView.modelDescriptor(model),
                                                                      on ? model.connection?.simulatedDriveMode ?? 3 : 3),
                                  style: .more, icon: "scooter", identifier: "developer-simulation-drive-mode", enabled: on) {
                    choosingDriveMode = true
                }
            }
            if on {
                // MoreScreen.developerOptions: the simulation's footnote in Ui's orange.
                Text(L.simulationActive)
                    .font(VoltType.caption.font)
                    .foregroundStyle(RidingColors.orange)
                    .padding(.horizontal, 4)
                    .accessibilityIdentifier("developer-simulation-status")
                    .voltRevealed()
            }
            VoltSectionLabel(text: TextCatalog.string("more_dev_test_layouts"))
            SettingsGroup {
                // Android's "grid" key draws no glyph in Ui.drawSymbol: the tile is empty there too.
                SettingsActionRow(title: TextCatalog.string("more_dev_slot3"), style: .more, icon: "grid",
                                  identifier: "developer-example-slot") {
                    if model.activeScooter == nil && !on { model.rides.notify(TextCatalog.string("more_history_choose_scooter")) }
                    else { confirmingSlot = true }
                }
            }
        }
        // MoreScreen (:3317): the simulation note fades in and out while the page glides (D5).
        .voltReveals(on)
        .navigationTitle("")
        .sheet(isPresented: $choosingScene) { SimulationSceneSheet() }
        .sheet(isPresented: $choosingModel) { SimulatedModelSheet() }
        .sheet(isPresented: $choosingDriveMode) { SimulationDriveModeSheet() }
        // MoreScreen.confirm: the title and body, Cancel and the action; then the saved or failed notice.
        .alert(TextCatalog.string("more_dev_slot3_title"), isPresented: $confirmingSlot) {
            Button(TextCatalog.string("common_cancel"), role: .cancel) {}
            Button(TextCatalog.string("more_dev_slot3_action")) {
                guard let saved = model.forceExampleSlot() else {
                    model.rides.notify(TextCatalog.string("more_history_choose_scooter")); return
                }
                model.rides.notify(TextCatalog.string(saved ? "more_dev_slot3_saved" : "more_dev_slot3_failed"))
            }
        } message: {
            Text(TextCatalog.string("more_dev_slot3_body"))
        }
    }
}

extension DeveloperOptionsView {
    /// The simulated model's rules: the running simulation's model, else the one chosen for the next.
    static func modelDescriptor(_ model: AppModel) -> DeviceDescriptor {
        (model.simulatedModel ?? SimulatorModels.find(nil, nil)).descriptor
    }
}

/// Developer options › Simulated model (MoreScreen.chooseSimulationModel): every entry's line, the current one chosen; a
/// pick closes it and a running simulation starts again as that model. Nothing is saved.
struct SimulatedModelSheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let entries = SimulatorModels.entries
        let shown = model.simulatedModel ?? SimulatorModels.find(nil, nil)
        SettingsSheetFrame(title: TextCatalog.string("more_dev_simulated_model")) {
            ChoiceList(options: entries.enumerated().map { ($0.element.label, String($0.offset)) },
                       selected: String(entries.firstIndex(of: shown) ?? 0), identifier: "simulation-model") { picked in
                if let i = Int(picked), entries.indices.contains(i) { model.chooseSimulatedModel(entries[i]) }
                dismiss()
            }
        } actions: {
            ToolbarItem(placement: .cancellationAction) { Button(L.close) { dismiss() } }
        }
        .presentationDetents([.large])
    }
}

/// Developer options › Drive mode (MoreScreen.chooseSimulationDriveMode): the simulated model's own named codes, only
/// while simulating; a code it no longer offers is refused. Nothing is saved.
struct SimulationDriveModeSheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let modes = model.connection?.simulatedDriveModes ?? []
        let d = DeveloperOptionsView.modelDescriptor(model)
        SettingsSheetFrame(title: TextCatalog.string("more_dev_simulation_drive_mode")) {
            ChoiceList(options: modes.map { (SimulatedModel.driveModeName(d, $0), String($0)) },
                       selected: String(model.connection?.simulatedDriveMode ?? 3), identifier: "simulation-drive-mode") { picked in
                if let code = Int(picked), let c = model.connection, c.isSimulated, c.phase != .closed, c.simulatedDriveModes.contains(code) {
                    c.setSimulatedDriveMode(code)
                }
                dismiss()
            }
        } actions: {
            ToolbarItem(placement: .cancellationAction) { Button(L.close) { dismiss() } }
        }
        .presentationDetents([.medium, .large])
    }
}

/// Developer options › Scene (MoreScreen.chooseSimulationScene): Parked, Riding or Charging, at once and only while
/// simulating; nothing is saved. A pick closes it, as Android's single-choice dialog does.
struct SimulationSceneSheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let shown = model.connection?.simulatedScene ?? .parked
        SettingsSheetFrame(title: L.simulationScene) {
            ChoiceList(options: SimulationScene.Scene.allCases.map { (L.simulationSceneName($0), $0.rawValue) },
                       selected: shown.rawValue, identifier: "simulation-scene") { picked in
                if let scene = SimulationScene.Scene(rawValue: picked), let c = model.connection, c.isSimulated, c.phase != .closed {
                    c.setSimulatedScene(scene)
                }
                dismiss()
            }
        } actions: {
            ToolbarItem(placement: .cancellationAction) { Button(L.close) { dismiss() } }
        }
        .presentationDetents([.medium, .large])
    }
}

// MARK: Android's settings rows (MoreScreen's group, row and toggle row)

struct SettingsLabel: View {
    let text: String
    /// Wrap only between words, stepping a size down rather than breaking one (WholeWordText): for a label that shares
    /// its line, which may be stacked under it at the largest sizes (ride details' Electrical energy and its chip).
    var whole = false
    var body: some View {
        words
            // Ui.sectionLabel (Ui.java:289-292): 11 sp semibold capitals, 0.08 em apart, 4 dp in, 14 dp above, 6 below.
            .font(VoltType.sectionLabel.font)
            .kerning(VoltType.sectionTracking)
            .foregroundStyle(VoltPalette.muted)
            .padding(.horizontal, 4)
            .padding(.top, 14 - VoltMetrics.cardGap)
            .padding(.bottom, 6 - VoltMetrics.cardGap)
            .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder private var words: some View {
        if whole { WholeWordText(text: text.uppercased(with: SearchFold.locale)) } else { Text(text.uppercased(with: SearchFold.locale)) }
    }
}

struct SettingsGroup<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        VoltCard(padding: 0, clips: true) {
            VStack(spacing: 0) { content }
        }
    }
}

/// Which of Android's row sizes a settings row takes.
enum SettingsRowStyle {
    /// Ui.settingRow (Ui.java:666-667): 56 dp at least, 10 dp above and below.
    case setting
    /// A row of Settings' index (MoreScreen.indexRow: SettingsRows.MIN_HEIGHT_DP 48, PAD_DP 8).
    case index
    /// MoreScreen.row, the rows of Settings' own pages (About & permissions, My scooters' Connection & recording):
    /// 58 dp at least, 9 dp above and below, with a 34 dp icon tile when it names one.
    case more

    var minHeight: CGFloat {
        switch self {
        case .setting: return VoltMetrics.rowMinHeight
        case .index: return VoltMetrics.indexRowMinHeight
        case .more: return VoltMetrics.moreRowMinHeight
        }
    }

    var paddingVertical: CGFloat {
        switch self {
        case .setting: return VoltMetrics.rowPaddingVertical
        case .index: return VoltMetrics.indexRowPaddingVertical
        case .more: return VoltMetrics.moreRowPaddingVertical
        }
    }
}

/// MoreScreen.RowIcon: a row's glyph, Android's own line icon at 54% of a 34 dp square with 10 dp corners, in the
/// accent, on the page colour in dark mode and the raised colour in light.
struct MoreRowIcon: View {
    let key: String
    /// MoreScreen.Row.enabled: off, the glyph is Ui's dim (IconTile's !isEnabled()).
    var enabled = true
    /// MoreScreen.dangerRow: the glyph in the danger red (RowIcon.danger).
    var danger = false
    @Environment(\.colorScheme) private var scheme
    /// Ui.dim.
    static let dim = Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: 0x878982) : UIColor(hex: 0x7A7C76) })

    var body: some View {
        VoltLineIcon(key: key, size: VoltMetrics.moreRowIcon * 0.54)
            .foregroundStyle(!enabled ? MoreRowIcon.dim : danger ? VoltPalette.danger : VoltPalette.accent)
            .frame(width: VoltMetrics.moreRowIcon, height: VoltMetrics.moreRowIcon)
            .background(RoundedRectangle(cornerRadius: VoltMetrics.rowIconRadius, style: .continuous)
                .fill(scheme == .dark ? VoltPalette.background : VoltPalette.raised))
            .accessibilityHidden(true)
    }
}

struct SettingsLinkRow: View {
    let title: String
    var subtitle: String? = nil
    /// The part of the subtitle a one-line cut may shorten (WholeWordText.cuts).
    var subtitleCuts: String? = nil
    var value: String? = nil
    var valueColor: Color = VoltPalette.muted
    var style: SettingsRowStyle = .setting
    /// The row's icon tile (MoreScreen.row's iconKey), if it has one.
    var icon: String? = nil
    let route: Route
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        NavigationLink(value: route) {
            HStack(spacing: VoltMetrics.rowIconGap) {
                if let icon { MoreRowIcon(key: icon) }
                VStack(alignment: .leading, spacing: 2) {
                    // Never a word broken mid-way (Developer's "Compatibility checker" at the largest sizes).
                    WholeWordText(text: title)
                        .font(VoltType.body.font)
                        .foregroundStyle(VoltPalette.text)
                    if let subtitle {
                        WholeWordText(text: subtitle, cuts: subtitleCuts)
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
            // In Ui.groupCard's 12 dp sides, at the row style's height and padding.
            .padding(.horizontal, VoltMetrics.groupCardPaddingHorizontal)
            .padding(.vertical, style.paddingVertical)
            .frame(minHeight: style.minHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.voltRow)
    }
}

struct SettingsToggleRow: View {
    let title: String
    /// Android's caption under the row's title (preferenceToggle's sub-line), if any.
    var subtitle: String? = nil
    var style: SettingsRowStyle = .setting
    /// The row's icon tile (MoreScreen.toggleRow's iconKey), if it has one.
    var icon: String? = nil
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
        .padding(.vertical, style.paddingVertical)
        .frame(minHeight: style.minHeight)
        // MoreScreen.toggleRow: a tap anywhere on the row flips the switch (D3).
        .switchRowTap($isOn)
    }

    private var label: some View {
        HStack(spacing: VoltMetrics.rowIconGap) {
            if let icon { MoreRowIcon(key: icon) }
            words
        }
    }

    private var words: some View {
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
