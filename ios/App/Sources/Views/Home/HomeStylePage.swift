// Settings › Home style (HomeStyleScreen): the Clean / Widgets choice (HomeStylePicker), then Clean Home's own choices:
// Quick actions (Edit Home), the two Overview readings the battery card shows (HomeReadingsEditor) and the moments'
// three switches, in the order the moments come (charging, recording, the last ride).

import SwiftUI
import VoltKit

struct HomeStylePage: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var router: Router
    @AppStorage(PrefsRegistry.App.homeMomentCharging.name) private var chargingMoment = true
    @AppStorage(PrefsRegistry.App.homeMomentRecording.name) private var recordingMoment = true
    @AppStorage(PrefsRegistry.App.homeMomentRide.name) private var rideMoment = true
    @State private var picking: ReadingSlot?
    @State private var showingCarry = false

    var body: some View {
        VoltPage(title: TextCatalog.string("home_style_title")) {
            HomeStylePicker(widgets: model.widgetsHome) { model.setWidgetsHome($0) }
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
            if HomeStylePage.showsScooterRows(model), let line = HomeStylePage.carryLine(model.odometerRecord, odometer: HomeStylePage.odometerText) {
                SettingsGroup {
                    Button { showingCarry = true } label: {
                        HStack(spacing: 12) {
                            VoltLineIcon(key: "route", size: 20).foregroundStyle(VoltPalette.accentText)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(line.title).font(VoltType.body.font).foregroundStyle(VoltPalette.text)
                                Text(line.includes).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)
                            Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(VoltPalette.muted)
                        }
                        .padding(.horizontal, VoltMetrics.groupCardPaddingHorizontal).padding(.vertical, 8)
                        .frame(minHeight: 60)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(line.title + ", " + line.includes)
                    .accessibilityAddTraits(.isButton)
                    .accessibilityIdentifier("home-style-odometer-carry")
                }
                .padding(.top, 12)
            }
        }
        .sheet(isPresented: $showingCarry) { OdometerCarrySheet() }
        .sheet(item: $picking) { which in
            ReadingPicker(slot: which.id, current: model.homeReadingKeys()[which.id]) { key in
                model.chooseHomeReading(which.id, key)
                picking = nil
            }
        }
    }

    /// HomeStyleScreen: the Quick actions and Overview readings rows only with a scooter saved (an active profile).
    /// A running simulation keeps its own four and two in memory, so they show then too.
    static func showsScooterRows(_ model: AppModel) -> Bool {
        model.activeScooter != nil || model.homeConnection?.isSimulated == true
    }

    /// DashboardScreen.readingChooser's odometerCarry: while a carry-over exists, the way to its explanation and Remove
    /// below the Overview readings ("Odometer carried over" over what is carried), offered whichever two Home shows,
    /// so it's never stranded when the odometer isn't one of them. Nil without a carry-over.
    static func carryLine(_ record: OdometerCarry?, odometer: (Double) -> String) -> (title: String, includes: String)? {
        guard let record, let last = record.last, record.carriedKm > 0 else { return nil }
        let carried = odometer(record.carriedKm), day = OdometerCarrySheet.date(last.wall)
        let includes = record.carries.count == 1 ? TextCatalog.string("dashboard_odometer_carry_includes", carried, day)
            : TextCatalog.string("dashboard_odometer_carry_includes_many", carried, day)
        return (TextCatalog.string("dashboard_odometer_carry_title"), includes)
    }

    private var quickNames: String {
        model.homeQuickIDs().compactMap { HomeQuickActions.entry($0).map(EditHomeSheet.fullName) }.joined(separator: ", ")
    }

    /// An odometer distance as Home writes one, in the unit settings.
    static func odometerText(_ km: Double) -> String {
        ReadingText.dashboard(key: "odometer_km", number: km, units: UnitPreferences.units(), temperature: UnitPreferences.temperature())
            ?? JavaFormat.fixed(km, 1)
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

/// HomeStylePicker: Clean and Widgets side by side (stacked where they don't fit), each card its name with the radio at
/// its right, the chosen one outlined in red; under them the chosen style's line and that switching keeps the widget
/// layout. A pick is stored at once as the owner's choice. (Android's cards also hold a drawing of each Home.)
struct HomeStylePicker: View {
    let widgets: Bool
    let pick: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 10) { card(false); card(true) }
                VStack(spacing: 10) { card(false); card(true) }
            }
            Text(TextCatalog.string(widgets ? "home_style_widgets_sub" : "home_style_clean_sub") + " " + TextCatalog.string("home_style_keeps_layout"))
                .font(VoltTypeSpec(.regular, 13.5, .footnote).font)
                .foregroundStyle(VoltPalette.muted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 2)
        }
        .padding(.bottom, 12 - VoltMetrics.cardGap)
    }

    private func card(_ isWidgets: Bool) -> some View {
        let selected = isWidgets == widgets
        let name = TextCatalog.string(isWidgets ? "home_style_widgets" : "home_style_clean")
        return Button { if !selected { pick(isWidgets) } } label: {
            HStack(spacing: 8) {
                Text(name).font(VoltTypeSpec(.semibold, 15.5, .body).font).foregroundStyle(VoltPalette.text)
                    .lineLimit(1).fixedSize()
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                    .font(.system(size: 18)).foregroundStyle(selected ? VoltPalette.accent : VoltPalette.muted)
            }
            .padding(12)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(VoltPalette.surface))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(selected ? VoltPalette.accent : VoltPalette.outline, lineWidth: selected ? 2 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityValue(TextCatalog.string(isWidgets ? "home_style_widgets_sub" : "home_style_clean_sub"))
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier(isWidgets ? "home-style-widgets" : "home-style-clean")
    }
}
