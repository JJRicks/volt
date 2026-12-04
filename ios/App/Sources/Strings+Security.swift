// The Security page's words (Views/Security): Android's MoreScreen keys (PIN & proximity, Release this scooter), and the
// iPhone's own for what BleController writes in code and for pairing (ios/Text/strings_ios.xml).

import Foundation
import VoltKit

enum SecurityText {
    // The handlebar PIN (MoreScreen.security).
    static var pinHandlebar: String { TextCatalog.string("more_pin_handlebar") }
    static var pinFallback: String { TextCatalog.string("more_pin_fallback") }
    static var pinRead: String { TextCatalog.string("more_pin_read") }
    static var pinSetRow: String { TextCatalog.string("more_pin_set_row") }
    static var waitingConfirmation: String { TextCatalog.string("more_waiting_confirmation") }
    static var pinNotRead: String { TextCatalog.string("more_pin_not_read") }
    static var pinRejected: String { TextCatalog.string("more_pin_rejected") }
    static var pinNotSet: String { TextCatalog.string("more_pin_not_set") }
    static var pinDisabled: String { TextCatalog.string("more_pin_disabled") }
    static var pinEnabled: String { TextCatalog.string("more_pin_enabled") }

    // Set handlebar PIN (MoreScreen.setPin).
    static var pinTitle: String { TextCatalog.string("more_pin_title") }
    static var pinBody: String { TextCatalog.string("more_pin_body") }
    static var pinEnter: String { TextCatalog.string("more_pin_enter") }
    static var pinRepeat: String { TextCatalog.string("more_pin_repeat") }
    static var pinStepOne: String { TextCatalog.string("more_pin_step_one") }
    static var pinStepTwo: String { TextCatalog.string("more_pin_step_two") }
    static var pinEnterHint: String { TextCatalog.string("more_pin_enter_hint") }
    static var pinRepeatHint: String { TextCatalog.string("more_pin_repeat_hint") }
    static var next: String { TextCatalog.string("more_next") }
    static var pinSet: String { TextCatalog.string("more_pin_set") }
    static var pinDigits: String { TextCatalog.string("more_pin_digits") }
    static var pinMismatch: String { TextCatalog.string("more_pin_mismatch") }
    static var pinReconnect: String { TextCatalog.string("more_pin_reconnect") }
    static var pinWait: String { TextCatalog.string("more_pin_wait") }
    static var pinOwnerFirst: String { TextCatalog.string("more_pin_owner_first") }
    static func pinNotStarted(_ why: String) -> String { TextCatalog.string("more_pin_not_started", why) }
    static var cancel: String { TextCatalog.string("common_cancel") }

    // Unlock without phone (MoreScreen.pinGuide).
    static var guideRow: String { TextCatalog.string("more_pin_guide_row") }
    static var guideBody: String { TextCatalog.string("more_pin_guide_body") }
    static var guideSteps: [String] { ["more_pin_guide_signal", "more_pin_guide_digit", "more_pin_guide_power"].map { TextCatalog.string($0) } }
    static func guideStep(_ n: Int, _ words: String) -> String { TextCatalog.string("more_pin_guide_step", n, words) }
    static var guideNote: String { TextCatalog.string("more_pin_guide_note") }
    static var gotIt: String { TextCatalog.string("more_got_it") }
    static var diagram: String { TextCatalog.string("more_pin_diagram") }
    static var diagramLeftLever: String { TextCatalog.string("more_pin_diagram_left_lever") }

    // Proximity unlock.
    static var proximityLabel: String { TextCatalog.string("more_proximity_label") }
    static var proximityPair: String { TextCatalog.string("more_proximity_pair") }
    static var paired: String { TextCatalog.string("more_paired") }
    static var chipPinOnValue: String { TextCatalog.string("more_chip_pin_on_value") }
    static var chipPinOffValue: String { TextCatalog.string("more_chip_pin_off_value") }
    static var chipPinOn: String { TextCatalog.string("more_chip_pin_on") }
    static var chipPinOff: String { TextCatalog.string("more_chip_pin_off") }
    /// The PIN chip spoken before the PIN is read (Android says "PIN not enabled" then; the iPhone says what it knows).
    static var chipPinUnread: String { TextCatalog.string("ios_security_chip_pin_unread") }
    static var chipPairedValue: String { TextCatalog.string("more_chip_paired_value") }
    static var chipNotPairedValue: String { TextCatalog.string("more_chip_not_paired_value") }
    static var chipPaired: String { TextCatalog.string("more_chip_paired") }
    static var chipNotPaired: String { TextCatalog.string("more_chip_not_paired") }
    static var connectFirst: String { TextCatalog.string("more_proximity_connect_first") }
    static var proximityWaiting: String { TextCatalog.string("more_proximity_waiting") }
    static var notReported: String { TextCatalog.string("more_proximity_not_reported") }
    static var pinFirst: String { TextCatalog.string("more_proximity_pin_first") }
    static var pairFirst: String { TextCatalog.string("more_proximity_pair_first") }
    static var ut5Owner: String { TextCatalog.string("more_proximity_ut5_owner") }
    static var ownerOnly: String { TextCatalog.string("more_proximity_owner_only") }
    static func proximityDescription(_ title: String, _ reason: String) -> String { TextCatalog.string("more_proximity_description", title, reason) }
    static var securityNotice: String { TextCatalog.string("more_security_notice") }
    static var reconnectingNote: String { TextCatalog.string("ios_security_proximity_reconnecting") }
    static var unknownPairingNote: String { TextCatalog.string("ios_security_proximity_unknown_pairing") }
    static var pairTitle: String { TextCatalog.string("ios_security_pair_title") }
    static var pairBody: String { TextCatalog.string("ios_security_pair_body") }
    static var pairValue: String { TextCatalog.string("ios_security_pair_value") }
    static var unknownPairingChip: String { TextCatalog.string("ios_security_proximity_unknown_chip") }

    // Simulation (BleController.simulationUnavailable's English).
    static var pinReadSimulation: String { TextCatalog.string("ios_security_pin_read_simulation") }
    static var pinChangeSimulation: String { TextCatalog.string("ios_security_pin_change_simulation") }
    static var pairSimulation: String { TextCatalog.string("ios_security_pair_simulation") }
    static var proximitySimulation: String { TextCatalog.string("ios_security_proximity_simulation") }
    static var releaseSimulation: String { TextCatalog.string("ios_security_release_simulation") }

    // Release this scooter (MoreScreen.editScooter, releaseScooter, releaseEnded; MainActivity's held-release sheet).
    static var release: String { TextCatalog.string("more_scooters_release") }
    static func releaseNamed(_ name: String) -> String { TextCatalog.string("more_scooters_release_named", name) }
    static func releaseTitle(_ name: String) -> String { TextCatalog.string("more_scooters_release_title", name) }
    static var releaseBody: String { TextCatalog.string("more_scooters_release_body") }
    static var releaseAction: String { TextCatalog.string("more_scooters_release_action") }
    static var releaseConnectFirst: String { TextCatalog.string("more_scooters_release_connect_first") }
    static var released: String { TextCatalog.string("more_scooters_released") }
    static var releaseRefused: String { TextCatalog.string("more_scooters_release_refused") }
    static var releaseUnconfirmed: String { TextCatalog.string("more_scooters_release_unconfirmed") }
    static var releaseNotSent: String { TextCatalog.string("more_scooters_release_not_sent") }
    static func heldTitle(_ name: String) -> String { TextCatalog.string("more_scooters_release_held_title", name) }
    static var heldBody: String { TextCatalog.string("more_scooters_release_held_body") }
    static var heldReconnect: String { TextCatalog.string("more_scooters_release_held_reconnect") }
    static var heldReconnectNote: String { TextCatalog.string("more_scooters_release_held_reconnect_note") }
    static var heldRemove: String { TextCatalog.string("more_scooters_release_held_remove") }
    static var heldLine: String { TextCatalog.string("ble_release_held") }
    static var heldShort: String { TextCatalog.string("ble_release_held_short") }
    static var releasing: String { TextCatalog.string("ble_status_releasing") }
}
