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

    // controls_series_*
    static let seriesAbout: [String: String] = [
        "UT": "High performance", "NT": "All-terrain", "XT": "Off-road", "N": "SUV-style and older", "ST": "Premium commuting",
        "GT": "Commuting", "G": "Lightweight commuting", "S": "Suspension-focused", "V": "City and budget", "EasyRide": "Entry-level",
        "K": "Kids",
    ]
}
