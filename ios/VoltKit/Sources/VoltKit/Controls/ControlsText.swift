// Every English word the controls show, in one place, so the languages can come later. Each value is the English of
// the Android string named beside it (res/values/strings_controls.xml, strings_common.xml); the tables in
// ScooterCommands and ModelRegistry keep their option labels as English data, as the Java does.

public enum ControlsText {
    // controls_reason_*
    public static let reasonNotConnected = "Connect first"
    public static let reasonStatusStale = "Waiting for fresh status"
    /// common_not_reported
    public static let reasonFieldAbsent = "Not reported"
    public static let reasonValueUnknown = "Unknown value · can't change safely"
    public static let reasonNoChoices = "No choices reported"
    public static let reasonBusy = "Wait for the current change"
    public static let reasonMoving = "Bring the scooter to a stop first"
    public static let reasonNoMotionReport = "No motion report yet"
    /// controls_reason_scooter_off (ScooterOffWords.refusal)
    public static let reasonScooterOff = "Turn the scooter on first"
    public static let reasonWarningActive = "Resolve scooter warning first"
    public static let reasonLocked = "Unlock first"
    public static let reasonOwnerOnly = "Owner only"
    public static let reasonNeedsBond = "Pair this phone first"
    public static let reasonNeedsPin = "Enable the handlebar PIN first"
    public static let reasonFirmwareUnknown = "Firmware not read yet"
    public static let reasonFirmwareOld = "Needs newer scooter firmware"
    public static let reasonIdentifyModel = "Identify model first"
    public static let reasonIdentityConflict = "Model ID mismatch"
    public static let reasonModelNotMapped = "Not mapped for this model"
    public static let reasonModelExcluded = "Not on this model"
    public static let reasonRegionRule = "Not offered for this region"
    public static let reasonUnsupported = "Not supported"
    public static let reasonDiscoveryActive = "Checking compatibility…"
    public static let reasonTestActive = "Test in progress"
    public static let reasonNotTestable = "Not offered as a test"
    public static let reasonRecording = "Stop recording first"
    public static let reasonNeedsRealScooter = "Needs a real scooter"
    public static let reasonParkedUnconfirmed = "Confirm the scooter is parked"
    public static let reasonNoTest = "No test running"

    // controls_refusal_*
    public static let refusalOutsideDomain = "The official app doesn't offer this value"
    public static let refusalSpeedLimitRange = "Off or 8–32 km/h"
    public static let refusalDriveSpeedLimitRange = "Off or 5–20 km/h"
    public static let refusalNotAvailable = "Not available now"
    /// BleController.WHOLE_HOUR: a charge start off the UT5 MAX must be a whole local hour within 48 hours.
    public static let refusalWholeHour = "Choose a whole hour within 48 hours"

    // controls_caution_*
    public static let cautionAsks = "The official app asks before this change."
    public static let cautionUntested = "Volt asks before this change."
    public static let cautionShows = "The official app shows a caution for this change."
    public static func cautionTractionControl(_ why: String) -> String { "Turn off traction control? \(why)" }
    public static func cautionLowPower(_ why: String) -> String { "Turn off Low Battery Mode? \(why)" }
    public static func cautionDualDrive(_ why: String) -> String { "Switch to single motor? \(why)" }
    public static func cautionEnergyRecovery(_ why: String) -> String { "Turn off energy recovery? \(why)" }
    public static func cautionStartSpeed(_ why: String) -> String { "Kick-start speed below 3 km/h. \(why)" }
    public static func cautionMaximumSpeed(_ why: String) -> String { "Above 32 km/h: check the rules where you ride. \(why)" }

    // controls_experimental_*
    public static let experimentalTractionControl =
        "Turns traction control off. Ride gently on wet or loose ground until you know how it behaves."
    public static let experimentalStartSpeed =
        "A kick-start speed below 3 km/h lets the motor pull from a standstill as soon as you use the throttle."
    public static let experimentalStartSpeedRegion =
        "Below the official range for this region. Some scooters wake up stuck in P after a lock or unlock until restarted. If yours does, set 3 km/h."
    public static let experimentalEnergyRecovery = "Turns energy recovery off, so your brakes do more of the stopping."
    public static let experimentalSpeedLimit =
        "Limits your speed while riding, below your Maximum speed setting. Set back restores your previous setting."

    // controls_model_line*
    public static func modelLine(_ pid: String) -> String { "Model \(pid)" }
    public static func modelLineUnconfirmed(_ pid: String) -> String { "Model \(pid) (unconfirmed)" }

    // controls_feature_*
    static let featureLabels: [String: String] = [
        "lock": "Electronic lock", "cruise_control": "Cruise control", "energy_recovery": "Energy recovery",
        "acceleration": "Acceleration profile", "headlight": "Tail light", "auto_sensor": "Automatic lights",
        "traction_control": "Traction control", "turn_sound": "Turn signal sound", "display_units": "Scooter display units",
        "range_algorithm": "Range estimate", "start_speed": "Kick-start speed", "speed_limit": "Custom speed limit",
        "maximum_speed": "Maximum speed", "dual_drive": "Dual motor drive", "drive_speed_limit": "Drive mode speed limit",
        "charge_limit": "Charge limit", "timed_charging": "Scheduled charging", "charge_start": "Charging start time",
        "lock_expiry": "Lock duration", "low_power": "Low Battery Mode", "long_range_mode": "Long range mode",
        "hill_start_assist": "Walk Assist", "parking_assist": "Power Assist", "hill_descent_control": "Hill descent control",
        "overspeed_control": "Overspeed active control", "prompt_tone": "Prompt sound", "proximity_key": "Proximity unlock",
        "pin": "Handlebar PIN", "ambient_light_mode": "Ambient light", "logo_light": "Logo light",
        "daytime_light": "Daytime running light", "line_lights": "Line lights", "star_lights": "Star lights",
    ]
    static func lightPattern(_ lights: String) -> String { "\(lights) pattern" }
    static func lightColor(_ lights: String) -> String { "\(lights) color" }
    static func lightBoostColor(_ lights: String) -> String { "\(lights) Boost color" }
    static let featureAbout: [String: String] = [
        "acceleration": "Other models' Eco/Turbo.", "auto_sensor": "Power button pauses until restart.",
        "range_algorithm": "Changes the estimate only.", "maximum_speed": "Sport mode only.",
        "lock_expiry": "Stays locked when off; know PIN.", "hill_start_assist": "Follows your push; brake stops.",
        "parking_assist": "Sport: Boost + full throttle uphill.", "hill_descent_control": "Limits downhill speed.",
    ]

    // controls_group_*
    static let groups: [String: String] = [
        "Security": "Security", "Ride": "Ride", "Lights & sound": "Lights & sound", "Preferences": "Preferences", "Battery": "Battery",
    ]

    // The iPhone's lock bar and Controls page (ControlPanel). Android's words where Android shows the same thing.
    /// main_lock_title
    public static let lockTitle = "Lock"
    /// main_lock_locked, main_lock_unlocked, main_lock_state_unknown, main_lock_updating
    public static let lockLocked = "Locked"
    public static let lockUnlocked = "Unlocked"
    public static let lockStateUnknown = "Lock state unknown"
    public static let lockUpdating = "Updating…"
    /// main_lock_action_lock, main_lock_action_unlock: what a tap does.
    public static let lockActionLock = "Lock"
    public static let lockActionUnlock = "Unlock"
    /// main_lock_last_known_word_locked / _unlocked
    public static let lockLastKnownLocked = "Last known: locked"
    public static let lockLastKnownUnlocked = "Last known: unlocked"
    /// VoiceOver's value for a control the latest status doesn't report: its last known value, never read as current.
    public static func lastKnownValue(_ value: String) -> String { "Last known: " + value }
    /// VoiceOver's lock bar: its label is the state (main_lock_switch_*'s first part); the hint names the action
    /// (lockActionLock / lockActionUnlock), which a double-tap or the custom action does.
    public static let lockSwitchLocked = "Electronic lock, locked"
    public static let lockSwitchUnlocked = "Electronic lock, unlocked"
    public static let lockSwitchUnavailable = "Electronic lock state unavailable"
    /// ble_lock_connection_lost: the change ended before it was sent.
    public static let lockConnectionLost = "Connection lost before the lock changed"
    /// ble_lock_not_confirmed: sent, then no readback in time or the link dropped. Never says it didn't change.
    public static let lockNotConfirmed = "The scooter didn't confirm the lock change"

    /// ble_result_*: a control's latest result.
    public static let resultConfirmed = "Confirmed"
    public static let resultNotConfirmed = "Change not confirmed"
    public static func resultRejected(_ code: Int) -> String { "Rejected (\(code))" }
    public static let resultCancelled = "Cancelled before sending"
    public static let resultAcceptedUnreadable = "Accepted; state not exposed by firmware"
    /// main_chip_rejected, main_chip_not_confirmed: a failed change's note (Android's failureWords).
    public static let chipRejected = "Rejected"
    public static let chipNotConfirmed = "Not confirmed"
    /// VoiceOver's value while a change waits, after the last confirmed state.
    public static let updatingAccessibility = "Updating"
    /// main_speed_confirming_visible
    public static let confirming = "Confirming…"
    /// main_row_unconfirmed: an owner saw this model keep its old value after a change.
    public static let rowUnconfirmed = "Unconfirmed here"
    /// hub_experimental_badge
    public static let experimentalBadge = "Experimental"
    /// The iPhone has no Experimental controls yet (Android tries them as journalled guided tests).
    public static let experimentalNotOnPhone = "Tried from Experimental controls, which aren't on iPhone yet."
    /// The page for a model Volt can't map: readings and lock only.
    public static let noControlsForModel = "Volt doesn't know this model's controls yet. Readings and the lock work."
    public static let controlsNotConnected = "Connect to change these controls."
    /// main_join_note
    public static func joinNote(_ a: String, _ b: String) -> String { "\(a) · \(b)" }

    /// hub_subject_* and hub_page_*: the Controls page's sections, by ControlsPages page id.
    public static let pageTitles: [String: String] = [
        "controls": "Controls", "controls.assists": "Assists", "controls.limits": "Speed limits", "battery": "Battery & charging",
        "battery.modes": "Battery modes", "lights": "Lights & sound", "lights.line": "Line lights", "lights.star": "Star lights",
        "security": "Security",
    ]

    // controls_series_*
    static let seriesAbout: [String: String] = [
        "UT": "High performance", "NT": "All-terrain", "XT": "Off-road", "N": "SUV-style and older", "ST": "Premium commuting",
        "GT": "Commuting", "G": "Lightweight commuting", "S": "Suspension-focused", "V": "City and budget", "EasyRide": "Entry-level",
        "K": "Kids",
    ]
}
