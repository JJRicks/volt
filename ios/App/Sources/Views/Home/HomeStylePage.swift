// Settings › Home style (HomeStyleScreen): Clean Home's own choices. The iPhone has Clean only, so the Widgets / Clean
// picker isn't here; the card has Quick actions (Edit Home), the two Overview readings the battery card shows
// (HomeReadingsEditor) and the moments' three switches, in the order the moments come (charging, recording, the last ride).

import SwiftUI
import VoltKit

struct HomeStylePage: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var router: Router
    @AppStorage(PrefsRegistry.App.homeMomentCharging.name) private var chargingMoment = true
    @AppStorage(PrefsRegistry.App.homeMomentRecording.name) private var recordingMoment = true
    @AppStorage(PrefsRegistry.App.homeMomentRide.name) private var rideMoment = true
    @State private var picking: ReadingSlot?

    var body: some View {
        VoltPage(title: TextCatalog.string("home_style_title")) {
            SettingsGroup {
                // With no scooter saved there is nowhere to keep the four or the two (HomeStyleScreen's quickNames and
                // readings are null then): only the moments' switches show.
                if HomeStylePage.showsScooterRows(model) {
                    SettingsActionRow(title: TextCatalog.string("home_edit_quick_actions"), value: quickNames, identifier: "home-style-quick") {
                        router.homeEdit = .slots
                    }
                    SettingsDivider()
                    ForEach(0..<HomeReadings.count, id: \.self) { slot in
                        if slot > 0 { SettingsDivider() }
                        let key = model.homeReadingKeys()[slot]
                        SettingsActionRow(title: TextCatalog.string(slot == 0 ? "dashboard_overview_reading_first" : "dashboard_overview_reading_second"),
                                          value: HomeStylePage.name(key), identifier: "home-style-reading-\(slot + 1)") { picking = ReadingSlot(id: slot) }
                    }
                    SettingsDivider()
                }
                SettingsToggleRow(title: TextCatalog.string("home_moment_charging"), isOn: $chargingMoment)
                SettingsDivider()
                SettingsToggleRow(title: TextCatalog.string("hub_moment_recording"), isOn: $recordingMoment)
                SettingsDivider()
                SettingsToggleRow(title: L.momentRide, isOn: $rideMoment)
            }
        }
        .sheet(item: $picking) { which in
            ReadingPicker(slot: which.id, current: model.homeReadingKeys()[which.id]) { key in
                model.chooseHomeReading(which.id, key)
                picking = nil
            }
        }
    }

    /// HomeStyleScreen: the Quick actions and Overview readings rows only with a scooter saved (an active profile).
    static func showsScooterRows(_ model: AppModel) -> Bool { model.activeScooter != nil }

    private var quickNames: String {
        model.homeQuickIDs().compactMap { HomeQuickActions.entry($0).map(EditHomeSheet.fullName) }.joined(separator: ", ")
    }

    /// A reading's name as the battery card labels it.
    static func name(_ key: String) -> String {
        if key == HomeReadings.driveMode { return L.driveMode }
        if key == HomeReadings.odometer { return L.odometer }
        let metric = Telemetry().metrics.first { $0.key == key }
        return ScooterReadingLabels.label(key, fallback: metric?.label ?? key)
    }
}

/// A slot being picked for (a sheet's item).
private struct ReadingSlot: Identifiable { let id: Int }

/// The picker for one slot: the catalogue's readings by group, the slot's own checked.
private struct ReadingPicker: View {
    let slot: Int
    let current: String
    let pick: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: VoltMetrics.cardGap) {
                    ForEach(groups, id: \.0) { group in
                        SettingsLabel(text: L.group(group.0))
                        SettingsGroup {
                            ForEach(Array(group.1.enumerated()), id: \.element) { index, key in
                                if index > 0 { SettingsDivider() }
                                Button { pick(key) } label: {
                                    HStack {
                                        Text(HomeStylePage.name(key)).font(VoltType.body.font).foregroundStyle(VoltPalette.text)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                        if key == current { Image(systemName: "checkmark").foregroundStyle(VoltPalette.accentText) }
                                    }
                                    .padding(.horizontal, VoltMetrics.groupCardPaddingHorizontal)
                                    .frame(minHeight: 48)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityAddTraits(key == current ? .isSelected : [])
                            }
                        }
                    }
                }
                .padding(.horizontal, VoltMetrics.pageSide)
                .padding(.bottom, 24)
            }
            .background(VoltPalette.background.ignoresSafeArea())
            .navigationTitle(TextCatalog.string(slot == 0 ? "dashboard_overview_reading_first" : "dashboard_overview_reading_second"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(TextCatalog.string("common_close")) { dismiss() } } }
        }
    }

    private var groups: [(String, [String])] {
        var out: [(String, [String])] = []
        for key in HomeReadings.catalog {
            let group = HomeReadings.group(key) ?? ""
            if let i = out.firstIndex(where: { $0.0 == group }) { out[i].1.append(key) } else { out.append((group, [key])) }
        }
        return out
    }
}
