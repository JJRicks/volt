// Ride › Recording settings (HubPages.RIDE_RECORDING): Android's Phone sensors card (RidesScreen.phoneSensorsCard):
// GPS route (phone_gps, on by default, "Only while recording"), Barometer elevation (Auto with a barometer, else GPS
// altitude) and Motion sensors (phone_motion, on by default, LAB), under their heading, with the Next ride tag while a
// ride records (the changes apply to the next recording).
//
// iPhone: turning GPS route on asks for location (When In Use) when it was never asked, from that tap; while location
// isn't allowed (refused, or never asked: auto-record has no tap to ask from) the row says so in the live status's words
// (Location permission not granted) instead of its caption.
// Left out until the iPhone has them: the page's other cards (Start recording in the background, ride auto-export).

import SwiftUI
import VoltKit

struct RecordingSettingsView: View {
    @EnvironmentObject private var model: AppModel
    /// MoreScreen.recording's first row: Keep screen awake (keep_screen_awake, on by default), the screen kept on while a
    /// ride records and Volt is in front (RidingHost.keepAwakeForRecording).
    @AppStorage(KeepScreenOn.SETTING_KEY) private var keepAwake = true

    var body: some View {
        VoltPage(title: L.recordingSettings) {
            SettingsGroup {
                SettingsToggleRow(title: TextCatalog.string("more_prefs_awake"), subtitle: TextCatalog.string("more_prefs_awake_sub"), isOn: $keepAwake)
                    .accessibilityIdentifier("preference-keep-screen-awake")
            }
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
    /// Location not allowed, as last read (refused or never asked; it changes in iOS Settings: read again when the page
    /// shows).
    @State private var needsLocation = false
    @Environment(\.scenePhase) private var phase

    var body: some View {
        heading
        SettingsGroup {
            PhoneSensorRow(symbol: "mappin.and.ellipse", title: L.gpsRoute, subtitle: PhoneSensorsSection.gpsCaption(gps: gps, needsLocation: needsLocation)) {
                Toggle(L.gpsRoute, isOn: gpsBinding).labelsHidden()
            }
            .accessibilityIdentifier("phone-gps")
            SettingsDivider()
            PhoneSensorRow(symbol: "waveform.path.ecg", title: L.barometerElevation) {
                Text(phone.hardware.hasBarometer ? L.barometerAuto : L.barometerGps)
                    .font(VoltType.body.font).foregroundStyle(VoltPalette.muted)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("phone-barometer")
            SettingsDivider()
            PhoneSensorRow(symbol: "iphone.radiowaves.left.and.right", title: L.motionSensors, badge: L.labBadge) {
                Toggle(L.switchExperimental(L.motionSensors), isOn: $motion).labelsHidden()
            }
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

    /// Turning GPS route on asks for location from this tap, once.
    private var gpsBinding: Binding<Bool> {
        Binding(get: { gps }, set: { on in
            gps = on
            if on { phone.askLocationIfNeeded { readPermission() } }
        })
    }

    private func readPermission() { needsLocation = PhoneSensorsSection.needsLocation(phone.hardware) }

    /// Location not allowed: refused, or never asked.
    static func needsLocation(_ hardware: PhoneSensorHardware) -> Bool { !hardware.locationPermitted }

    /// The GPS route row's caption: Only while recording, or, with the switch on and location not allowed (never asked
    /// included: a ride auto-record starts can't ask), that it isn't.
    static func gpsCaption(gps: Bool, needsLocation: Bool) -> String {
        gps && needsLocation ? L.locationNotGranted : L.gpsRouteSub
    }
}

/// RidesScreen.switchRow and infoRow: the accent glyph in its square, the title (with the LAB badge after it) and its
/// caption, then the switch or the value; at the largest text sizes the trailing part goes under the words.
private struct PhoneSensorRow<Trailing: View>: View {
    let symbol: String
    let title: String
    var subtitle: String? = nil
    var badge: String? = nil
    @ViewBuilder let trailing: () -> Trailing
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Group {
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .top, spacing: VoltMetrics.rowIconGap) { VoltIconSquare(symbol: symbol); words }
                    trailing()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                HStack(spacing: VoltMetrics.rowIconGap) {
                    VoltIconSquare(symbol: symbol)
                    words.frame(maxWidth: .infinity, alignment: .leading)
                    trailing()
                }
            }
        }
        .tint(VoltPalette.accent)
        .padding(.horizontal, VoltMetrics.groupCardPaddingHorizontal)
        .padding(.vertical, VoltMetrics.rowPaddingVertical)
        .frame(minHeight: 60)
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                Text(title).font(VoltType.body.font).foregroundStyle(VoltPalette.text).fixedSize(horizontal: false, vertical: true)
                if let badge { LabBadge(text: badge) }
            }
            if let subtitle {
                Text(subtitle).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted).fixedSize(horizontal: false, vertical: true)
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
