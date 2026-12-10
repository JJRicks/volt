// Every word the controls show, from the text catalog (Text/TextCatalog.swift) under the Android string names, or an
// iPhone-only key (ios_*) where Android has no such text; the tables in ScooterCommands and ModelRegistry keep their
// option labels as English data, as the Java does.

public enum ControlsText {
    // controls_reason_*
    public static var reasonNotConnected: String { TextCatalog.string("controls_reason_not_connected") }
    public static var reasonStatusStale: String { TextCatalog.string("controls_reason_status_stale") }
    /// common_not_reported
    public static var reasonFieldAbsent: String { TextCatalog.string("common_not_reported") }
    public static var reasonValueUnknown: String { TextCatalog.string("controls_reason_value_unknown") }
    public static var reasonNoChoices: String { TextCatalog.string("controls_reason_no_choices") }
    public static var reasonBusy: String { TextCatalog.string("controls_reason_busy") }
    public static var reasonMoving: String { TextCatalog.string("controls_reason_moving") }
    public static var reasonNoMotionReport: String { TextCatalog.string("controls_reason_no_motion_report") }
    /// controls_reason_scooter_off (ScooterOffWords.refusal)
    public static var reasonScooterOff: String { TextCatalog.string("controls_reason_scooter_off") }
    public static var reasonWarningActive: String { TextCatalog.string("controls_reason_warning_active") }
    public static var reasonLocked: String { TextCatalog.string("controls_reason_locked") }
    public static var reasonOwnerOnly: String { TextCatalog.string("controls_reason_owner_only") }
    public static var reasonNeedsBond: String { TextCatalog.string("controls_reason_needs_bond") }
    public static var reasonNeedsPin: String { TextCatalog.string("controls_reason_needs_pin") }
    public static var reasonFirmwareUnknown: String { TextCatalog.string("controls_reason_firmware_unknown") }
    public static var reasonFirmwareOld: String { TextCatalog.string("controls_reason_firmware_old") }
    public static var reasonIdentifyModel: String { TextCatalog.string("controls_reason_identify_model") }
    public static var reasonIdentityConflict: String { TextCatalog.string("controls_reason_identity_conflict") }
    public static var reasonModelNotMapped: String { TextCatalog.string("controls_reason_model_not_mapped") }
    public static var reasonModelExcluded: String { TextCatalog.string("controls_reason_model_excluded") }
    public static var reasonRegionRule: String { TextCatalog.string("controls_reason_region_rule") }
    public static var reasonUnsupported: String { TextCatalog.string("controls_reason_unsupported") }
    public static var reasonDiscoveryActive: String { TextCatalog.string("controls_reason_discovery_active") }
    public static var reasonTestActive: String { TextCatalog.string("controls_reason_test_active") }
    public static var reasonNotTestable: String { TextCatalog.string("controls_reason_not_testable") }
    public static var reasonRecording: String { TextCatalog.string("controls_reason_recording") }
    public static var reasonNeedsRealScooter: String { TextCatalog.string("controls_reason_needs_real_scooter") }
    public static var reasonParkedUnconfirmed: String { TextCatalog.string("controls_reason_parked_unconfirmed") }
    public static var reasonNoTest: String { TextCatalog.string("controls_reason_no_test") }

    // controls_refusal_*
    public static var refusalOutsideDomain: String { TextCatalog.string("controls_refusal_outside_domain") }
    public static var refusalSpeedLimitRange: String { TextCatalog.string("controls_refusal_speed_limit_range") }
    public static var refusalDriveSpeedLimitRange: String { TextCatalog.string("controls_refusal_drive_speed_limit_range") }
    public static var refusalNotAvailable: String { TextCatalog.string("controls_refusal_not_available") }
    /// BleController.WHOLE_HOUR: a charge start off the UT5 MAX must be a whole local hour within 48 hours.
    public static var refusalWholeHour: String { TextCatalog.string("ble_whole_hour") }

    // controls_caution_*
    public static var cautionAsks: String { TextCatalog.string("controls_caution_asks") }
    public static var cautionUntested: String { TextCatalog.string("controls_caution_untested") }
    public static var cautionShows: String { TextCatalog.string("controls_caution_shows") }
    public static func cautionTractionControl(_ why: String) -> String { TextCatalog.string("controls_caution_traction_control", why) }
    public static func cautionLowPower(_ why: String) -> String { TextCatalog.string("controls_caution_low_power", why) }
    public static func cautionDualDrive(_ why: String) -> String { TextCatalog.string("controls_caution_dual_drive", why) }
    public static func cautionEnergyRecovery(_ why: String) -> String { TextCatalog.string("controls_caution_energy_recovery", why) }
    public static func cautionStartSpeed(_ why: String) -> String { TextCatalog.string("controls_caution_start_speed", why) }
    public static func cautionMaximumSpeed(_ why: String) -> String { TextCatalog.string("controls_caution_maximum_speed", why) }

    // controls_experimental_*
    public static var experimentalTractionControl: String { TextCatalog.string("controls_experimental_traction_control") }
    public static var experimentalStartSpeed: String { TextCatalog.string("controls_experimental_start_speed") }
    public static var experimentalStartSpeedRegion: String { TextCatalog.string("controls_experimental_start_speed_region") }
    public static var experimentalEnergyRecovery: String { TextCatalog.string("controls_experimental_energy_recovery") }
    public static var experimentalSpeedLimit: String { TextCatalog.string("controls_experimental_speed_limit") }

    // controls_model_line*
    public static func modelLine(_ pid: String) -> String { TextCatalog.string("controls_model_line", pid) }
    public static func modelLineUnconfirmed(_ pid: String) -> String { TextCatalog.string("controls_model_line_unconfirmed", pid) }

    // controls_feature_*: each control's name and caption key, by its catalogue key. ScooterCommands.Feature words them
    // when read (Android's Msg), never once at the catalogue's making (#1036 r1 F08).
    static let featureLabelKeys: [String: String] = [
        "lock": "controls_feature_lock", "cruise_control": "controls_feature_cruise_control", "energy_recovery": "controls_feature_energy_recovery",
        "acceleration": "controls_feature_acceleration", "headlight": "controls_feature_headlight", "auto_sensor": "controls_feature_auto_sensor",
        "traction_control": "controls_feature_traction_control", "turn_sound": "controls_feature_turn_sound", "display_units": "controls_feature_display_units",
        "range_algorithm": "controls_feature_range_algorithm", "start_speed": "controls_feature_start_speed", "speed_limit": "controls_feature_speed_limit",
        "maximum_speed": "controls_feature_maximum_speed", "dual_drive": "controls_feature_dual_drive", "drive_speed_limit": "controls_feature_drive_speed_limit",
        "charge_limit": "controls_feature_charge_limit", "timed_charging": "controls_feature_timed_charging", "charge_start": "controls_feature_charge_start",
        "lock_expiry": "controls_feature_lock_expiry", "low_power": "controls_feature_low_power", "long_range_mode": "controls_feature_long_range_mode",
        "hill_start_assist": "controls_feature_hill_start_assist", "parking_assist": "controls_feature_parking_assist", "hill_descent_control": "controls_feature_hill_descent_control",
        "overspeed_control": "controls_feature_overspeed_control", "prompt_tone": "controls_feature_prompt_tone", "proximity_key": "controls_feature_proximity_key",
        "pin": "controls_feature_pin", "ambient_light_mode": "controls_feature_ambient_light_mode", "logo_light": "controls_feature_logo_light",
        "daytime_light": "controls_feature_daytime_light", "line_lights": "controls_feature_line_lights", "star_lights": "controls_feature_star_lights",
    ]
    static var featureLabels: [String: String] { featureLabelKeys.mapValues { TextCatalog.string($0) } }
    /// A light zone's pattern, colour and boost colour names, the zone's own name inside.
    static let lightPatternKey = "controls_feature_light_pattern", lightColorKey = "controls_feature_light_color"
    static let lightBoostColorKey = "controls_feature_light_boost_color"
    static func lightPattern(_ lights: String) -> String { TextCatalog.string(lightPatternKey, lights) }
    static func lightColor(_ lights: String) -> String { TextCatalog.string(lightColorKey, lights) }
    static func lightBoostColor(_ lights: String) -> String { TextCatalog.string(lightBoostColorKey, lights) }
    static let featureAboutKeys: [String: String] = [
        "acceleration": "controls_feature_acceleration_about", "auto_sensor": "controls_feature_auto_sensor_about",
        "range_algorithm": "controls_feature_range_algorithm_about", "maximum_speed": "controls_feature_maximum_speed_about",
        "lock_expiry": "controls_feature_lock_expiry_about", "hill_start_assist": "controls_feature_hill_start_assist_about",
        "parking_assist": "controls_feature_parking_assist_about", "hill_descent_control": "controls_feature_hill_descent_control_about",
    ]
    static var featureAbout: [String: String] { featureAboutKeys.mapValues { TextCatalog.string($0) } }

    // controls_group_*
    static var groups: [String: String] { [
        "Security": TextCatalog.string("controls_group_security"), "Ride": TextCatalog.string("controls_group_ride"), "Lights & sound": TextCatalog.string("controls_group_lights"), "Preferences": TextCatalog.string("controls_group_preferences"), "Battery": TextCatalog.string("controls_group_battery"),
    ] }

    // The iPhone's lock bar and Controls page (ControlPanel). Android's words where Android shows the same thing.
    /// main_lock_title
    public static var lockTitle: String { TextCatalog.string("main_lock_title") }
    /// main_lock_locked, main_lock_unlocked, main_lock_state_unknown, main_lock_updating
    public static var lockLocked: String { TextCatalog.string("main_lock_locked") }
    public static var lockUnlocked: String { TextCatalog.string("main_lock_unlocked") }
    public static var lockStateUnknown: String { TextCatalog.string("main_lock_state_unknown") }
    public static var lockUpdating: String { TextCatalog.string("main_lock_updating") }
    /// main_lock_action_lock, main_lock_action_unlock: what a tap does.
    public static var lockActionLock: String { TextCatalog.string("main_lock_action_lock") }
    public static var lockActionUnlock: String { TextCatalog.string("main_lock_action_unlock") }
    /// main_lock_last_known_word_locked / _unlocked
    public static var lockLastKnownLocked: String { TextCatalog.string("main_lock_last_known_word_locked") }
    public static var lockLastKnownUnlocked: String { TextCatalog.string("main_lock_last_known_word_unlocked") }
    /// VoiceOver's value for a control the latest status doesn't report: its last known value, never read as current.
    public static func lastKnownValue(_ value: String) -> String { TextCatalog.string("main_lock_last_known_word", value) }
    /// VoiceOver's lock bar: its label is the state (main_lock_switch_*'s first part); the hint names the action
    /// (lockActionLock / lockActionUnlock), which a double-tap or the custom action does.
    public static var lockSwitchLocked: String { TextCatalog.string("ios_lock_switch_locked") }
    public static var lockSwitchUnlocked: String { TextCatalog.string("ios_lock_switch_unlocked") }
    public static var lockSwitchUnavailable: String { TextCatalog.string("main_lock_switch_unavailable") }
    /// While a change waits (LockWaitLook.Hint): main_lock_switch_{locked,unlocked}_cancel, "Electronic lock, locked.
    /// Double-tap to cancel unlocking" (an unsent tap), and _sent, "… Waiting for the scooter to unlock" (gone out).
    public static func lockSwitchCancel(confirmedLocked: Bool) -> String {
        TextCatalog.string(confirmedLocked ? "main_lock_switch_locked_cancel" : "main_lock_switch_unlocked_cancel")
    }
    public static func lockSwitchSent(confirmedLocked: Bool) -> String {
        TextCatalog.string(confirmedLocked ? "main_lock_switch_locked_sent" : "main_lock_switch_unlocked_sent")
    }
    /// MainActivity's lock description while not ready: a known state is the last known one, to verify by reconnecting
    /// (main_lock_last_known_full_*); none is "Lock state unknown" on Clean's compact row, else "Lock state unverified".
    public static var lockLastKnownFullLocked: String { TextCatalog.string("main_lock_last_known_full_locked") }
    public static var lockLastKnownFullUnlocked: String { TextCatalog.string("main_lock_last_known_full_unlocked") }
    public static var lockStateUnverified: String { TextCatalog.string("main_lock_state_unverified") }
    /// main_lock_connecting_to: "Connecting to <name>. <description>" (the name, or "your scooter" with none).
    public static func lockConnectingTo(_ name: String?, _ description: String) -> String {
        let shown = (name ?? "").isEmpty ? TextCatalog.string("main_lock_your_scooter") : name!
        return TextCatalog.string("main_lock_connecting_to", shown, description)
    }
    /// ble_lock_connection_lost: the change ended before it was sent.
    public static var lockConnectionLost: String { TextCatalog.string("ble_lock_connection_lost") }
    /// ble_lock_not_confirmed: sent, then no readback in time or the link dropped. Never says it didn't change.
    public static var lockNotConfirmed: String { TextCatalog.string("ble_lock_not_confirmed") }

    /// ble_result_*: a control's latest result.
    public static var resultConfirmed: String { TextCatalog.string("ble_result_confirmed") }
    public static var resultNotConfirmed: String { TextCatalog.string("ble_result_not_confirmed") }
    public static func resultRejected(_ code: Int) -> String { TextCatalog.string("ble_result_rejected", code) }
    public static var resultCancelled: String { TextCatalog.string("ble_result_cancelled") }
    public static var resultAcceptedUnreadable: String { TextCatalog.string("ble_result_accepted_unreadable") }
    /// main_chip_rejected, main_chip_not_confirmed: a failed change's note (Android's failureWords).
    public static var chipRejected: String { TextCatalog.string("main_chip_rejected") }
    public static var chipNotConfirmed: String { TextCatalog.string("main_chip_not_confirmed") }
    /// VoiceOver's value while a change waits, after the last confirmed state.
    public static var updatingAccessibility: String { TextCatalog.string("ios_updating_accessibility") }
    /// main_speed_confirming_visible
    public static var confirming: String { TextCatalog.string("main_speed_confirming_visible") }
    /// main_row_unconfirmed: an owner saw this model keep its old value after a change.
    public static var rowUnconfirmed: String { TextCatalog.string("main_row_unconfirmed") }
    /// hub_experimental_badge
    public static var experimentalBadge: String { TextCatalog.string("hub_experimental_badge") }
    /// The page for a model Volt can't map: readings and lock only.
    public static var noControlsForModel: String { TextCatalog.string("ios_controls_unknown_model") }
    public static var controlsNotConnected: String { TextCatalog.string("ios_controls_not_connected") }
    /// main_join_note
    public static func joinNote(_ a: String, _ b: String) -> String { TextCatalog.string("main_join_note", a, b) }
    /// MainActivity.joinNote: a row's detail and note joined ("85% · Unconfirmed here"); either alone when the other is missing.
    public static func joinNote(_ text: String?, note: String?) -> String? {
        guard let note else { return text }
        guard let text, !text.isEmpty else { return note }
        return joinNote(text, note)
    }

    // The rows' own words (MainActivity.ControlRow, TopSpeedCard, ChoiceSheet, editFeature, the Last seen banner).
    /// main_detail_parking, main_detail_low_power: the only rows with a sub-line (rowDetail).
    public static var detailParking: String { TextCatalog.string("main_detail_parking") }
    public static var detailLowPower: String { TextCatalog.string("main_detail_low_power") }
    /// main_speed_title: "Maximum speed · Sport", how the card says the cap is Sport only.
    public static var speedTitle: String { TextCatalog.string("main_speed_title") }
    /// main_row_stop_to_change: a parked-only row's tap while the scooter moves (quickRefusal PARKED).
    public static var stopToChange: String { TextCatalog.string("main_row_stop_to_change") }
    /// main_row_stop_part: the same row's spoken state (", stop to change").
    public static var stopPart: String { TextCatalog.string("main_row_stop_part") }
    /// main_row_confirming_part: a waiting row's spoken state.
    public static var confirmingPart: String { TextCatalog.string("main_row_confirming_part") }
    /// main_row_state_note: a row's note in its spoken state.
    public static func stateNote(_ note: String) -> String { TextCatalog.string("main_row_state_note", note) }
    /// MainActivity.rowStateNote (and the chip's spoken part): the row's note or chip after its value, lower-cased in
    /// English (MainActivity.lowerInEnglish: ", stale" rather than ", Stale"); other languages keep its case (P4, #1018).
    public static func rowStateNote(_ note: String) -> String {
        stateNote(SearchFold.legacy ? note.lowercased(with: SearchFold.root) : note)
    }
    /// ble_wait_current_change: BleController.refused's words for a change refused while another waits.
    public static var waitCurrentChange: String { TextCatalog.string("ble_wait_current_change") }
    /// main_controls_last_seen, ble_status_connecting: the disconnected banner's words.
    public static var lastSeenBanner: String { TextCatalog.string("main_controls_last_seen") }
    public static var connectingBanner: String { TextCatalog.string("ble_status_connecting") }
    /// main_action_connect and its spoken form.
    public static var connectAction: String { TextCatalog.string("main_action_connect") }
    public static var connectActionSpoken: String { TextCatalog.string("main_action_connect_description") }
    /// The slider sheet: main_edit_apply, main_edit_not_connected, main_edit_updated.
    public static var editApply: String { TextCatalog.string("main_edit_apply") }
    public static var editNotConnected: String { TextCatalog.string("main_edit_not_connected") }
    public static var editUpdated: String { TextCatalog.string("main_edit_updated") }
    /// common_selected, main_edit_not_selected: a choice's spoken state in the radio list.
    public static var selected: String { TextCatalog.string("common_selected") }
    public static var notSelected: String { TextCatalog.string("main_edit_not_selected") }
    /// main_confirm_continue: the official app's caution's go-ahead (confirmChange).
    public static var confirmContinue: String { TextCatalog.string("main_confirm_continue") }
    /// common_not_reported: a switch the scooter doesn't report.
    public static var notReported: String { TextCatalog.string("common_not_reported") }

    /// hub_subject_* and hub_page_*: the Controls page's sections, by ControlsPages page id.
    public static var pageTitles: [String: String] { [
        "controls": TextCatalog.string("hub_subject_controls"), "controls.assists": TextCatalog.string("hub_page_controls_assists"), "controls.limits": TextCatalog.string("hub_page_controls_limits"), "battery": TextCatalog.string("hub_subject_battery"),
        "battery.modes": TextCatalog.string("hub_page_battery_modes"), "lights": TextCatalog.string("hub_subject_lights"), "lights.line": TextCatalog.string("hub_page_lights_line"), "lights.star": TextCatalog.string("hub_page_lights_star"),
        "security": TextCatalog.string("hub_subject_security"),
    ] }

    // controls_series_*
    static var seriesAbout: [String: String] { [
        "UT": TextCatalog.string("controls_series_ut"), "NT": TextCatalog.string("controls_series_nt"), "XT": TextCatalog.string("controls_series_xt"), "N": TextCatalog.string("controls_series_n"), "ST": TextCatalog.string("controls_series_st"),
        "GT": TextCatalog.string("controls_series_gt"), "G": TextCatalog.string("controls_series_g"), "S": TextCatalog.string("controls_series_s"), "V": TextCatalog.string("controls_series_v"), "EasyRide": TextCatalog.string("controls_series_easy_ride"),
        "K": TextCatalog.string("controls_series_k"),
    ] }
}
