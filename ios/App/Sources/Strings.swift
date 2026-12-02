// Every word the app shows, in one place, so the 10 languages can come later from Volt's one text catalog. English
// only for now; where Android shows the same thing, its English wording is kept (res/values/strings*.xml).
// Telemetry's catalogue labels and values (the "More readings" list) are English data from VoltKit, as on Android.

import Foundation
import VoltKit

enum L {
    // MARK: Scooters
    static let appName = "Volt"
    static let scooters = "My scooters"
    static let yourScooters = "Your scooters"
    static let noScooters = "No scooters yet."
    static let noScootersHint = "Add your scooter with its owner key, or try Volt without one."
    static let addScooter = "Add a scooter"
    static let trySimulation = "Try it without a scooter"
    static let trySimulationHint = "A simulated UT5 MAX on its charger. Nothing connects."
    static let forget = "Forget"
    static func forgetTitle(_ name: String) -> String { "Forget \(name)?" }
    static let forgetThis = "Forget this scooter"
    static let forgetMessage = "Removes its connection setup and owner key from this iPhone."
    static let forgetSaveKeyTitle = "Save the owner key first"
    static let forgetSaveKeyBody = "This iPhone holds the only copy Volt has of this scooter's owner key, and the scooter stays tied to it. Write it down or copy it somewhere safe before you forget the scooter."
    static let copyKey = "Copy key"
    static let copied = "Copied"
    static let savedKeyConfirm = "I've saved this key somewhere safe"
    static let savedKeysConfirm = "I've saved these keys somewhere safe"
    static let savedKeyLabel = "Saved key"
    static let pendingKeyLabel = "New key, not confirmed yet"
    static let cancel = "Cancel"
    static let replacePendingTitle = "Replace the waiting key?"
    static let replacePendingMessage = "A new key for this scooter is still waiting for its owner check. Adding another key replaces it."
    static let replacePendingSaveBody = "The scooter may already be tied to the waiting key. Write it down or copy it somewhere safe before you replace it."
    static let genericScooter = "NAVEE scooter"
    static let unknownModel = "Model not identified"
    static let simulatedScooter = "Simulated UT5 MAX"

    // MARK: Connection states
    static let notConnected = "Offline"
    static let currentScooter = "Current"
    static let simulationBanner = "Simulation · Exit"
    static let simulationBannerAccessibility = "Simulation, sample data. Tap to exit simulation."
    static let emptyScooters = "Your saved scooters will appear here."
    static let waitingForBluetooth = "Waiting for Bluetooth"
    static let bluetoothOff = "Bluetooth is off"
    static let bluetoothDenied = "Bluetooth access is off for Volt in Settings"
    static let bluetoothUnsupported = "Bluetooth isn't available on this device"
    static let searching = "Looking for the scooter"
    static let connecting = "Connecting"
    static let reconnecting = "Reconnecting"
    static let checkingOwner = "Checking the owner key"
    static let opening = "Reading the scooter"
    static let connected = "Connected"
    static let simulated = "Simulated"
    static let disconnected = "Disconnected"
    static let connect = "Connect"
    static let disconnect = "Disconnect"
    static let tryAgain = "Try again"

    static func failure(_ f: SessionFailure) -> String {
        switch f {
        case .ownerRejected: return "The scooter refused this owner key"
        case .ownerCheckFailed: return "The owner check didn't finish"
        case .unrecognisedScooter: return "This scooter's serial isn't one Volt recognises"
        case .notExpectedScooter: return "This isn't the saved scooter (its serial is different)"
        case .unsupportedFirmware: return "This scooter's firmware encrypts its replies, which Volt doesn't support yet"
        case .writeFailed: return "Sending to the scooter failed"
        case .writeTimedOut: return "The scooter stopped answering"
        case .signalLost: return "Signal lost"
        case .linkLost: return "Connection lost"
        case .changeNotConfirmed: return "The scooter didn't confirm a change in time"
        }
    }
    static let noKey = "No owner key is saved for this scooter"
    static let keptPreviousKey = "The scooter refused the new owner key. Volt kept the key that worked before."
    static let notThisScooter = "This isn't the saved scooter, so Volt didn't offer its key"

    static func ownerCheck(_ variant: String) -> String {
        switch variant {
        case "aes", "aes_extended": return "Owner check passed (challenge)"
        case "xor": return "Owner check passed (simple challenge)"
        case "challenge_free": return "Owner check passed (no challenge)"
        default: return "Owner check not done yet"
        }
    }

    // MARK: Add a scooter
    static let findTitle = "Find your scooter"
    static let found = "Found your scooter"
    static let nearby = "Scooters nearby"
    static let scanning = "Looking for your scooter"
    static let nothingNearby = "No scooters found yet. Switch the scooter on and keep this iPhone close to it."
    static let nameChanges = "A scooter's advertised name can change. Volt recognises yours by its Bluetooth address and serial number."
    static let alreadySaved = "Already saved"
    static let qrTitle = "Scan a QR code"
    static let qrComingLater = "Coming later: scan the key from Volt's pairing page."
    static let ownerKey = "Owner key"
    static let enterOwnerKey = "Enter owner key"
    static let notAPassword = "Not a password."
    static let hexOnly = "Only 0–9 and A–F."
    static let nameYourScooter = "Name your scooter"
    static let scooterName = "Scooter name"
    static let saveAndContinue = "Save and continue"
    static func keyBoxAccessibility(_ n: Int) -> String { "Owner key, \(n) of 12 characters entered" }
    static let ownerKeyPlaceholder = "12 characters"
    static let ownerKeyHint = "12 characters, 0–9 and A–F. Spaces, colons and dashes are fine."
    static func ownerKeyCount(_ n: Int) -> String { "\(n) of 12" }
    static let ownerKeyInvalid = "That isn't an owner key: it needs exactly 12 characters, 0–9 and A–F."
    static let ownerKeyStored = "Volt keeps the key in this iPhone's Keychain and sends it only to your scooter."
    static let showKey = "Show key"
    static let hideKey = "Hide key"
    static let nameOptional = "Name (optional)"
    static let save = "Save"
    static let saveFailed = "Volt couldn't save the key to the Keychain."
    static let pickedScooter = "Scooter"
    static func signal(_ rssi: Int) -> String { "\(rssi) dBm" }
    static func signalAccessibility(_ rssi: Int) -> String { "Signal \(rssi) dBm" }

    // MARK: Units (VoltKit's UnitWords: Android's More › Units wording)
    static let unitsTitle = UnitWords.title
    static let unitsDistance = UnitWords.distance
    static let unitsTemperature = UnitWords.temperature

    // MARK: Dashboard
    static let battery = "Battery"
    static let voltage = "Battery voltage"
    static let voltageShort = "Voltage"
    static let current = "Battery current"
    static let currentShort = "Current"
    static let power = "Battery power"
    static let powerShort = "Power"
    static let speed = "Speed"
    static let range = "Est. range"
    static let odometer = "Odometer"
    static let driveMode = "Drive mode"
    static let temperature = "Battery temp."
    static let lock = "Electronic lock"
    static let locked = "Locked"
    static let unlocked = "Unlocked"
    static let lockUnknown = "Lock state unknown"
    static let charging = "Charging"
    static let notCharging = "Not charging"
    static let chargingUnknown = "Charging state unknown"
    static let noReading = "—"
    static let moreReadings = "More readings"
    static let connection = "Connection"
    static let status = "Status"
    static let ride = "Ride"
    static func lastSeen(_ state: String, _ time: String) -> String { "\(state) · last seen \(time)" }
    static let disconnectedWord = "Disconnected"
    /// VoiceOver's word for a muted (not live) reading.
    static let lastKnown = "last known"
    /// VoiceOver's value for a reading: "last known" only for a value that's no longer live. A live value, or no value
    /// at all (the dash), adds nothing.
    static func staleAccessibility(live: Bool, hasValue: Bool) -> String { live || !hasValue ? "" : lastKnown }
    static let directionUnknown = "direction unknown"
    /// The dashboard's way to the Controls page (Android's dock "Controls") and the page's title (hub_subject_controls).
    static let controlsTitle = "Controls"
    static let continueWord = "Continue"
    static let look = "Look"
    static let lookVolt = "Volt"
    static let lookIOS = "iOS"
    static let noReadingsYet = "No readings yet."

    // MARK: Home and navigation (Android's Hub: HubPages, CleanHomeScreen's header, Settings, My scooters)
    /// home_settings_description, hub_page_settings.
    static let settings = "Settings"
    /// home_switch_scooter_description: the Home header's name, which opens My scooters.
    static func switchScooterDescription(_ name: String) -> String { "\(name). Switch scooter" }
    /// hub_settings_section_scooters, hub_settings_section_about.
    static let settingsSectionScooters = "Scooters & data"
    static let settingsSectionAbout = "About"
    /// more_section_developer, more_dev_simulate, more_dev_simulating, more_dev_simulation_active.
    static let developerOptions = "Developer options"
    static let simulateScooter = "Simulate scooter as connected"
    static let simulating = "Simulating"
    static let simulationActive = "Simulation active · sample data"
    /// more_prefs_connection, more_prefs_auto_connect (My scooters' Connection section).
    static let connectionSection = "Connection & recording"
    static let autoConnect = "Connect automatically"
    /// more_prefs_background, more_prefs_background_sub (the row after it), ble_status_paused (ConnectionWords).
    static let backgroundConnection = ConnectionWords.background
    static let backgroundConnectionSub = ConnectionWords.backgroundSub
    static let pausedInBackground = ConnectionWords.paused
    /// compat_dismiss: closes a held note (a refused key's) on Home.
    static let dismiss = "Dismiss"
    /// main_action_cancel_description, main_action_connect_description (Home's lock card).
    static let cancelConnection = "Cancel connection"
    static let connectScooter = "Connect scooter"
    /// onboarding_welcome_title, onboarding_welcome_get_started: Android's first-run Welcome.
    static let welcomeTitle = "Your scooter, no cloud"
    static let getStarted = "Get started"
    /// Home while Bluetooth keeps it from connecting, in Android's words (ble_bluetooth_off, ble_nearby_needed with
    /// iOS's name for the permission, main_action_allow_nearby likewise, main_scan_no_bluetooth).
    static let homeBluetoothOff = "Bluetooth off"
    static let homeBluetoothNeeded = "Bluetooth permission needed"
    static let allowBluetooth = "Allow Bluetooth"
    /// The lock card's action when even a word a line doesn't fit (the largest text): Allow Bluetooth's short form
    /// ("Allow"; the card's words above say it's Bluetooth), Connect unchanged.
    static func shortConnectTitle(_ full: String) -> String { full == allowBluetooth ? "Allow" : full }
    static let homeNoBluetooth = "This phone does not support Bluetooth."

    /// Telemetry's group names are English data; these are the words shown for them.
    static func group(_ name: String) -> String {
        switch name {
        case Telemetry.groupBattery: return "Battery"
        case Telemetry.groupRide: return "Ride"
        case Telemetry.groupSettings: return "Settings"
        case Telemetry.groupDevice: return "Device"
        case Telemetry.groupDiagnostics: return "Diagnostics"
        default: return name
        }
    }
}
