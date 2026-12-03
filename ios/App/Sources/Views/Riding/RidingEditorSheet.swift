// The tune menu (RidingScreen.edit): the layout editor (RidingLayoutSheet over RidingEditor), then riding mode's own
// settings (MoreScreen.RidingSettingsMenu, also the Riding settings page: HubRidingSettings). Every change saves at once
// under Android's names with Android's bytes, and only below the menu's close speed (RidingFrames.PickerSheet.accept);
// real speed of 4 mph or more closes it.

import SwiftUI
import VoltKit

enum RidingNames {
    static func t(_ key: String, _ args: String...) -> String {
        TextCatalog.render(key, language: TextCatalog.language, args: args.map { $0.textArg })
    }

    static func frame(_ id: String) -> String { t("riding_frame_" + id) }
    static func frameSummary(_ id: String) -> String { t("riding_frame_" + id + "_summary") }

    static func content(_ id: String?) -> String {
        guard let id, id != RidingLayout.NONE else { return t("riding_content_none") }
        if TextCatalog.has("riding_label_" + id) { return t("riding_label_" + id) }
        if TextCatalog.has("riding_content_" + id) { return t("riding_content_" + id) }
        return id
    }

    static func spot(_ frame: String, _ spot: RidingLayout.Spot) -> String {
        let n = String(RidingEditor.number(frame, spot))
        switch spot.kind {
        case .BIG: return t("riding_spot_big")
        case .HIGHLIGHT: return t("riding_spot_highlight")
        case .RING: return t("riding_spot_ring")
        case .TRACE: return t("riding_spot_chart")
        case .CHIP: return t("riding_spot_chip", n)
        case .STRIP: return t("riding_spot_strip", n)
        default: return t("riding_spot_tile", n)
        }
    }

    static func switchName(_ id: String) -> String { t("riding_switch_" + id) }
    static func switchSummary(_ id: String) -> String { t("riding_switch_" + id + "_summary") }
}

struct RidingEditorSheet: View {
    @ObservedObject var model: RidingModel
    @Environment(\.dismiss) private var dismiss
    @State private var editor: RidingEditor?
    @State private var version = 0

    var body: some View {
        NavigationStack {
            Form {
                if let editor { layoutSections(editor) }
                RidingSettingsSections(settings: model.settings, allowed: { model.picker.accept(speedKmh: nil) })
            }
            .navigationTitle(TextCatalog.string("riding_layout_title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(TextCatalog.string("common_done")) { dismiss() } } }
        }
        .onAppear { if editor == nil { editor = RidingEditor(model.config.layout()) } }
        .id(version)
    }

    @ViewBuilder private func layoutSections(_ editor: RidingEditor) -> some View {
        Section {
            ForEach(RidingLayout.FRAMES, id: \.self) { frame in
                Button { apply(editor) { editor.showFrame(frame) } } label: {
                    HStack {
                        VStack(alignment: .leading) {
                            Text(RidingNames.frame(frame)).foregroundStyle(.primary)
                            Text(RidingNames.frameSummary(frame)).font(.footnote).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if editor.frame == frame { Image(systemName: "checkmark").foregroundStyle(VoltPalette.accent) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .frame(minHeight: 44)
            }
        }
        Section(TextCatalog.string("riding_editor_spots")) {
            ForEach(editor.spots(editor.frame), id: \.id) { spot in
                Picker(RidingNames.spot(editor.frame, spot), selection: Binding(
                    get: { editor.content(spot.id) ?? RidingLayout.NONE },
                    set: { value in apply(editor) { editor.choose(spot.id, value) } })) {
                    ForEach(RidingEditor.options(spot), id: \.self) { Text(RidingNames.content($0)).tag($0) }
                }
            }
        }
        Section(TextCatalog.string("riding_editor_options")) {
            ForEach(RidingEditor.switches(editor.frame), id: \.self) { id in
                Toggle(isOn: Binding(get: { editor.on(id) }, set: { value in apply(editor) { editor.set(id, value) } })) {
                    VStack(alignment: .leading) {
                        Text(RidingNames.switchName(id))
                        Text(RidingNames.switchSummary(id)).font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
            if editor.canReset {
                Button(TextCatalog.string("riding_editor_reset", RidingNames.frame(editor.frame))) { apply(editor) { editor.reset() } }
            }
        }
    }

    /// One edit: applied to the working copy, then saved for this scooter (RidingScreen.saveLayout's rule).
    private func apply(_ editor: RidingEditor, _ change: () -> Void) {
        change()
        model.save(editor.working)
        version += 1
    }
}

/// Riding mode's own settings (MoreScreen.RidingSettingsMenu, HubRidingSettings), saved under Android's keys.
struct RidingSettingsSections: View {
    let settings: UserDefaults
    var allowed: () -> Bool = { true }
    /// Ride › Riding mode leaves Record rides automatically to its one home (RidingSettingsMenu.withoutAutoRecord).
    var autoRecord = true
    @State private var tick = 0

    private func string(_ key: String, _ fallback: String) -> String { settings.string(forKey: key) ?? fallback }
    private func set(_ key: String, _ value: Any) { guard allowed() else { return }; settings.set(value, forKey: key); tick += 1 }

    var body: some View {
        Section(TextCatalog.string("riding_display_section")) {
            // The iPhone has no light sensor: Phone and Fixed. A saved "auto" shows as Phone and stays saved.
            Picker(TextCatalog.string("riding_display_brightness"), selection: Binding(
                get: { RidingBrightness.mode(settings.string(forKey: RidingBrightness.MODE_KEY), lightSensor: false) },
                set: { set(RidingBrightness.MODE_KEY, $0) })) {
                Text(TextCatalog.string("riding_display_phone")).tag(RidingBrightness.PHONE)
                Text(TextCatalog.string("riding_display_fixed")).tag(RidingBrightness.FIXED)
            }
            Picker(TextCatalog.string("riding_display_rotation"), selection: Binding(
                get: { RidingRotation.locks(settings.string(forKey: RidingRotation.KEY)) ? RidingRotation.LOCK : RidingRotation.FOLLOW },
                set: { set(RidingRotation.KEY, $0) })) {
                Text(TextCatalog.string("riding_display_rotation_lock")).tag(RidingRotation.LOCK)
                Text(TextCatalog.string("riding_display_rotation_follow")).tag(RidingRotation.FOLLOW)
            }
            Toggle(isOn: Binding(get: { RidingBars.hidesStatusBar(settings.object(forKey: RidingBars.HIDE_STATUS_BAR_KEY) as? Bool) },
                                 set: { set(RidingBars.HIDE_STATUS_BAR_KEY, $0) })) {
                VStack(alignment: .leading) {
                    Text(TextCatalog.string("riding_display_hide_status_bar"))
                    Text(TextCatalog.string("riding_display_hide_status_bar_sub")).font(.footnote).foregroundStyle(.secondary)
                }
            }
            Toggle(isOn: Binding(get: { RidingClockSeconds.on(settings.object(forKey: RidingClockSeconds.KEY)) },
                                 set: { set(RidingClockSeconds.KEY, $0) })) {
                VStack(alignment: .leading) {
                    Text(TextCatalog.string("riding_display_clock_seconds"))
                    Text(TextCatalog.string("riding_display_clock_seconds_sub")).font(.footnote).foregroundStyle(.secondary)
                }
            }
            Text(TextCatalog.string("riding_display_note_no_sensor")).font(.footnote).foregroundStyle(.secondary)
        }
        Section(TextCatalog.string("riding_night_vision")) {
            Picker(TextCatalog.string("riding_night_vision"), selection: Binding(
                get: { NightSchedule.mode(settings.string(forKey: NightSchedule.MODE_KEY)) },
                set: { set(NightSchedule.MODE_KEY, $0) })) {
                Text(TextCatalog.string("riding_night_off")).tag(NightSchedule.OFF)
                Text(TextCatalog.string("riding_night_on")).tag(NightSchedule.ON)
                Text(TextCatalog.string("riding_night_scheduled")).tag(NightSchedule.SCHEDULED)
            }
            if NightSchedule.mode(settings.string(forKey: NightSchedule.MODE_KEY)) == NightSchedule.SCHEDULED {
                Picker(TextCatalog.string("riding_night_schedule"), selection: Binding(
                    get: { NightSchedule.schedule(settings.string(forKey: NightSchedule.SCHEDULE_KEY)) },
                    set: { set(NightSchedule.SCHEDULE_KEY, $0) })) {
                    Text(TextCatalog.string("riding_night_sun")).tag(NightSchedule.SUN)
                    Text(TextCatalog.string("riding_night_custom")).tag(NightSchedule.CUSTOM)
                }
            }
            Text(TextCatalog.string("riding_night_note")).font(.footnote).foregroundStyle(.secondary)
        }
        Section {
            // Auto ride mode (MoreScreen.RidingSettingsMenu: AutoStartPolicy.AUTO_RIDE_MODE_KEY, off by default).
            Toggle(isOn: Binding(get: { settings.bool(forKey: AutoStartPolicy.autoRideModeKey) },
                                 set: { set(AutoStartPolicy.autoRideModeKey, $0) })) {
                VStack(alignment: .leading) {
                    Text(TextCatalog.string("riding_display_auto_open"))
                    Text(TextCatalog.string("riding_display_auto_open_sub")).font(.footnote).foregroundStyle(.secondary)
                }
            }
            // Record rides automatically, kept in riding mode's own menu as on Android (its home is the Ride page's settings).
            if autoRecord { Toggle(isOn: Binding(get: { settings.bool(forKey: AutoStartPolicy.autoRecordKey) },
                                 set: { set(AutoStartPolicy.autoRecordKey, $0) })) {
                VStack(alignment: .leading) {
                    Text(TextCatalog.string("more_prefs_auto_record"))
                    Text(TextCatalog.string("more_prefs_auto_record_sub")).font(.footnote).foregroundStyle(.secondary)
                }
            } }
        }
        .id(tick)
    }
}

/// Ride › Riding mode (HubRidingSettings): the tune menu's settings as a page outside riding mode, the same keys and
/// bytes; Record rides automatically left to its own home.
struct RidingSettingsPage: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            Form { RidingSettingsSections(settings: app.settings, autoRecord: false) }
                .navigationTitle(TextCatalog.string("hub_page_ride_riding"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button(TextCatalog.string("common_done")) { dismiss() } } }
        }
    }
}
