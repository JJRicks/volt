// Ride › Recording settings (HubPages.RIDE_RECORDING): Android's Phone sensors card (RidesScreen.phoneSensorsCard):
// GPS route (phone_gps, on by default, "Only while recording"), Barometer elevation (Auto with a barometer, else GPS
// altitude) and Motion sensors (phone_motion, on by default, LAB), under their heading, with the Next ride tag while a
// ride records (the changes apply to the next recording).
//
// iPhone: turning GPS route on asks for location (When In Use) when it was never asked, from that tap; while location
// is refused the row says so in the live status's words (Location permission not granted) instead of its caption.
// Left out until the iPhone has them: the page's other cards (Start recording in the background, ride auto-export).

import SwiftUI
import VoltKit

struct RecordingSettingsView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VoltPage(title: L.recordingSettings) {
            PhoneSensorsSection(rides: model.rides, phone: model.phone)
        }
        .navigationTitle("")
    }
}

struct PhoneSensorsSection: View {
    @ObservedObject var rides: RideController
    @ObservedObject var phone: PhoneSensors
    @AppStorage(PrefsRegistry.App.phoneGps.name) private var gps = PrefsRegistry.App.phoneGps.defaultValue ?? true
    @AppStorage(PrefsRegistry.App.phoneMotion.name) private var motion = PrefsRegistry.App.phoneMotion.defaultValue ?? true
    /// Location's answer as last read (it changes in iOS Settings; read again when the page shows).
    @State private var refused = false
    @Environment(\.scenePhase) private var phase

    var body: some View {
        heading
        SettingsGroup {
            SettingsToggleRow(title: L.gpsRoute, subtitle: refused && gps ? L.locationNotGranted : L.gpsRouteSub, isOn: gpsBinding)
                .accessibilityIdentifier("phone-gps")
            SettingsDivider()
            barometerRow
            SettingsDivider()
            SettingsToggleRow(title: L.motionSensors, badge: L.labBadge, isOn: $motion)
                .accessibilityLabel(L.switchExperimental(L.motionSensors))
                .accessibilityIdentifier("phone-motion")
        }
        .onAppear(perform: readPermission)
        .onChange(of: phase) { _, now in if now == .active { readPermission() } }
    }

    /// The heading, with the Next ride tag beside it while a ride records (under it when the two don't fit).
    private var heading: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) { SettingsLabel(text: L.phoneSensors); tag }
            VStack(alignment: .leading, spacing: 4) { SettingsLabel(text: L.phoneSensors); tag }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var tag: some View {
        if rides.recording {
            VoltPill(text: L.nextRide, tinted: true)
                .accessibilityLabel(L.changesNextRide)
                .padding(.top, 14 - VoltMetrics.cardGap)
                .padding(.bottom, 6 - VoltMetrics.cardGap)
        }
    }

    private var barometerRow: some View {
        let value = phone.hardware.hasBarometer ? L.barometerAuto : L.barometerGps
        return HStack(spacing: 12) {
            Text(L.barometerElevation).font(VoltType.body.font).foregroundStyle(VoltPalette.text)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            Text(value).font(VoltType.body.font).foregroundStyle(VoltPalette.muted)
        }
        .padding(.horizontal, VoltMetrics.groupCardPaddingHorizontal)
        .padding(.vertical, VoltMetrics.rowPaddingVertical)
        .frame(minHeight: VoltMetrics.rowMinHeight)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("phone-barometer")
    }

    /// Turning GPS route on asks for location from this tap, once.
    private var gpsBinding: Binding<Bool> {
        Binding(get: { gps }, set: { on in
            gps = on
            if on { phone.askLocationIfNeeded { readPermission() } }
        })
    }

    private func readPermission() {
        refused = !phone.hardware.locationPermitted && !phone.hardware.locationUndecided
    }
}
