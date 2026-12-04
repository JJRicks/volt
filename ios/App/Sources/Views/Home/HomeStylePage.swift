// Settings › Home style (HomeStyleScreen): Clean Home's own choices. The iPhone has Clean only, so the Widgets / Clean
// picker isn't here; the card has Quick actions (Edit Home), Overview readings (the battery card's two, one row opening
// their sheet: HomeReadingsSheet) and the moments' three switches, in the order the moments come (charging, recording,
// the last ride).

import SwiftUI
import VoltKit

struct HomeStylePage: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var router: Router
    @AppStorage(PrefsRegistry.App.homeMomentCharging.name) private var chargingMoment = true
    @AppStorage(PrefsRegistry.App.homeMomentRecording.name) private var recordingMoment = true
    @AppStorage(PrefsRegistry.App.homeMomentRide.name) private var rideMoment = true
    @State private var readingsOpen = false
    @State private var carryOpen = false
    @State private var carryAfterSheet = false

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
                    // One row for the two (HomeReadingsEditor.Row): its title over their names, opening their sheet.
                    SettingsActionRow(title: HomeReadingsText.title, subtitle: HomeReadingsText.summary(model.homeReadingKeys()),
                                      identifier: "home-style-overview-readings") { readingsOpen = true }
                    SettingsDivider()
                }
                SettingsToggleRow(title: TextCatalog.string("home_moment_charging"), isOn: $chargingMoment)
                SettingsDivider()
                SettingsToggleRow(title: TextCatalog.string("hub_moment_recording"), isOn: $recordingMoment)
                SettingsDivider()
                SettingsToggleRow(title: L.momentRide, isOn: $rideMoment)
            }
        }
        .sheet(isPresented: $readingsOpen, onDismiss: {
            if carryAfterSheet { carryAfterSheet = false; carryOpen = true }
        }) {
            HomeReadingsSheet(openCarry: { carryAfterSheet = true })
        }
        .sheet(isPresented: $carryOpen) { OdometerCarrySheet() }
        #if DEBUG
        .onAppear {
            if let screen = RenderSetup.current?.screen, screen.hasPrefix("home-readings-") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { readingsOpen = true }
            }
        }
        #endif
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
