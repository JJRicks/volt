// Ride › Recording settings (HubPages.RIDE_RECORDING): Android's Phone sensors card (RidesScreen.phoneSensorsCard):
// GPS route (phone_gps, on by default, "Only while recording"), Barometer elevation (Auto with a barometer, else GPS
// altitude) and Motion sensors (phone_motion, on by default, LAB), under their heading, with the Next ride tag while a
// ride records (the changes apply to the next recording).
//
// iPhone: turning GPS route on asks for location (When In Use) when it was never asked, from that tap; while location
// isn't allowed (refused, or never asked: auto-record has no tap to ask from) the row says so in the live status's words
// (Location permission not granted) instead of its caption.
// Above it, Android's first card (MoreScreen.recording): Keep screen awake (PHASE38), End rides automatically, Record rides automatically and Start
// recording in the background (moved here from My scooters' Connection & recording, as on Android), and Map settings
// with its summary (MapSettingsRow: Apple's map on the iPhone). Left out: Android's Battery use row (Android's battery
// optimisation, no iPhone equivalent). Under it, Android's Ride auto-save group (RideAutoSaveSection), then the Phone
// sensors card (MainActivity's RIDE_RECORDING page: MoreScreen's recording section, then RidesScreen's sensors).

import SwiftUI
import VoltKit

struct RecordingSettingsView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VoltPage(title: L.recordingSettings) {
            RecordingOptionsCard(model: model)
            RideAutoSaveSection(runner: model.rides.autoExport, rides: model.rides)
            PhoneSensorsSection(rides: model.rides, phone: model.phone)
        }
        .navigationTitle("")
    }
}

/// MoreScreen.recording's first card (preference-recording-options): Keep screen awake (keep_screen_awake, on by default:
/// the screen kept on while a ride records and Volt is in front, RidingHost.keepAwakeForRecording), End rides
/// automatically (ride_auto_stop, on by default), Record rides automatically (auto_record_rides, off; turning it on asks for location first, as
/// offerRideLocation, and either answer turns it on), and Start recording in the background (auto_record_background,
/// off; it counts only while Record rides automatically is on, so it waits greyed and drawn off until then, keeping its
/// stored value: AutoStartPolicy.backgroundSwitchDrawnOn).
struct RecordingOptionsCard: View {
    let model: AppModel
    @AppStorage(KeepScreenOn.SETTING_KEY) private var keepAwake = true
    @AppStorage(PrefsRegistry.App.rideAutoStop.name) private var autoStop = PrefsRegistry.App.rideAutoStop.defaultValue ?? true
    @AppStorage(PrefsRegistry.App.autoRecordRides.name) private var autoRecord = PrefsRegistry.App.autoRecordRides.defaultValue ?? false
    @AppStorage(PrefsRegistry.App.autoRecordBackground.name) private var background = PrefsRegistry.App.autoRecordBackground.defaultValue ?? false

    var body: some View {
        SettingsGroup {
            SettingsToggleRow(title: TextCatalog.string("more_prefs_awake"), subtitle: TextCatalog.string("more_prefs_awake_sub"), isOn: $keepAwake)
                .accessibilityIdentifier("preference-keep-screen-awake")
            SettingsDivider()
            SettingsToggleRow(title: L.rideAutoStop, subtitle: L.rideAutoStopSub, isOn: $autoStop)
                .accessibilityIdentifier("setting-ride-auto-stop")
                .searchAnchor(HubSearchTables.settingRideAutoStop)
            SettingsDivider()
            SettingsToggleRow(title: L.rideAutoRecord, subtitle: L.rideAutoRecordSub, isOn: autoRecordBinding)
                .accessibilityIdentifier("setting-riding-auto-record")
                .searchAnchor(HubSearchTables.settingRidingAutoRecord)
            SettingsDivider()
            RecordingDependentSwitch(title: L.recordInBackground, subtitle: L.recordInBackgroundNote,
                                     isOn: Binding(get: { AutoStartPolicy.backgroundSwitchDrawnOn(autoRecord: autoRecord, backgroundAllowed: background) },
                                                   set: { background = $0 }),
                                     enabled: autoRecord)
                .accessibilityIdentifier("setting-record-background")
                .searchAnchor(HubSearchTables.settingRecordBackground)
            SettingsDivider()
            MapSettingsRow(title: L.mapsRow, defaults: model.settings, identifier: "preference-map")
        }
        .accessibilityIdentifier("preference-recording-options")
    }

    /// MoreScreen's auto-record switch: turning it on offers the ride location prompt first (AutoStartPolicy
    /// .asksLocationFirst: GPS route on, not simulating, not riding); either answer turns it on.
    private var autoRecordBinding: Binding<Bool> {
        Binding(get: { autoRecord }, set: { on in
            autoRecord = on
            guard on else { return }
            let f = model.rideFacts()
            let gps = Prefs(UserDefaultsPrefStorage(model.settings)).get(PrefsRegistry.App.phoneGps) ?? true
            if AutoStartPolicy.asksLocationFirst(phoneGps: gps, simulating: f.simulating, riding: model.rides.recording) {
                model.phone.askLocationIfNeeded {}
            }
        })
    }
}

/// A switch that counts only while another is on (MoreScreen.refreshSwitch with enabled false): its title muted and the
/// switch greyed while it doesn't count.
private struct RecordingDependentSwitch: View {
    let title: String
    let subtitle: String
    @Binding var isOn: Bool
    let enabled: Bool
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Group {
            if typeSize.isAccessibilitySize {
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
        .disabled(!enabled)
        .tint(VoltPalette.accent)
        .padding(.horizontal, VoltMetrics.groupCardPaddingHorizontal)
        .padding(.vertical, VoltMetrics.rowPaddingVertical)
        .frame(minHeight: VoltMetrics.rowMinHeight)
        // Ui.toggleRow: a tap anywhere on the row flips the switch while it counts (D3).
        .switchRowTap($isOn, enabled: enabled)
    }

    private var label: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(VoltType.body.font).foregroundStyle(enabled ? VoltPalette.text : VoltPalette.muted)
                .fixedSize(horizontal: false, vertical: true)
            Text(subtitle).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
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
