// First-run setup's words (Views/Setup): Android's OnboardingScreen keys, and the iPhone's own for the QR code route
// (ios/Text/strings_ios.xml).

import Foundation
import VoltKit

enum SetupText {
    static func t(_ key: String) -> String { TextCatalog.string(key) }

    // The path page (choosePath).
    static var pathTitle: String { t("onboarding_path_title") }
    static var qrTitle: String { t("ios_qr_title") }
    static var qrDetail: String { t("ios_setup_qr_detail") }
    static var newKeyTitle: String { t("onboarding_path_new_key") }
    static var newKeyDetail: String { t("onboarding_path_new_key_detail") }
    static var identityTitle: String { t("onboarding_path_identity") }
    static var restoreTitle: String { t("onboarding_restore_backup") }
    static var restoreDetail: String { t("onboarding_path_restore_detail") }
    static var continueLabel: String { t("onboarding_continue") }
    static var back: String { t("onboarding_back") }

    // The QR code page.
    static var qrBody: String { t("ios_setup_qr_body") }
    static var qrAsk: String { t("ios_setup_qr_ask") }
    static var qrAllow: String { t("ios_setup_qr_allow") }
    static var qrDenied: String { t("ios_setup_qr_denied") }
    static var qrNoCamera: String { t("ios_setup_qr_no_camera") }
    static var qrNotKey: String { t("ios_setup_qr_not_key") }
    static var openAppSettings: String { t("onboarding_nearby_app_settings") }
    static var enterInstead: String { t("onboarding_import_enter_identity") }

    // The identity page (enterIdentity).
    static var enterTitle: String { t("onboarding_identity_title") }
    static var notPassword: String { t("onboarding_identity_not_password") }
    static var identityHint: String { t("onboarding_identity_hint") }
    static var hexOnly: String { t("onboarding_identity_hex_only") }
    static var backupOwner: String { t("onboarding_identity_backup_owner") }
    static var sharedUnsupported: String { t("ios_setup_shared_unsupported") }
    static var nameLabel: String { t("onboarding_name_label") }
    static var nameHint: String { t("onboarding_name_hint") }
    static var saveContinue: String { t("onboarding_save_continue") }

    // Make a new owner key (newKey, option C).
    static var newTitle: String { t("onboarding_new_title") }
    static var newBody: String { t("onboarding_new_body") }
    static var newUnowned: String { t("onboarding_new_unowned") }
    static var newUnownedDetail: String { t("onboarding_new_unowned_detail") }
    static var parked: String { t("onboarding_prepare_parked") }
    static var parkedDetail: String { t("onboarding_prepare_parked_detail") }
    static var newNaveeNote: String { t("onboarding_new_navee_note") }
    static var copyInstead: String { t("onboarding_new_copy_instead") }
    static var copyInsteadShort: String { t("onboarding_new_copy_instead_short") }
    static var newRefused: String { t("onboarding_new_refused") }
    static var otherWay: String { t("onboarding_new_other_way") }
    static var newSaveFailed: String { t("onboarding_new_save_failed") }
    static var ticked: String { t("onboarding_tick_checked") }
    static var notTicked: String { t("onboarding_tick_not_checked") }

    // Connect (connectScooter).
    static var connectTitle: String { t("onboarding_connect_title") }
    static var rowFound: String { t("onboarding_connect_found") }
    static var rowBluetooth: String { t("onboarding_connect_bluetooth") }
    static var rowChecking: String { t("onboarding_connect_checking") }
    static var rowSaving: String { t("onboarding_connect_saving") }
    static var looking: String { t("onboarding_connect_looking") }
    static var isItOn: String { t("onboarding_connect_is_it_on") }
    static var connect: String { t("onboarding_connect_button") }
    static func connecting(_ name: String) -> String { TextCatalog.string("onboarding_connect_connecting", name) }
    static func rowDone(_ row: String) -> String { TextCatalog.string("onboarding_connect_row_done", row) }
    static func rowInProgress(_ row: String) -> String { TextCatalog.string("onboarding_connect_row_in_progress", row) }
    static func rowNotYet(_ row: String) -> String { TextCatalog.string("onboarding_connect_row_not_yet", row) }
    static var pickSaved: String { t("ios_setup_pick_saved") }

    // Use your NAVEE account number (iPhone only: SetupAccountNumber.swift).
    static var accountTitle: String { t("ios_setup_account_title") }
    static var accountBody: String { t("ios_setup_account_body") }
    static var accountHow: String { t("ios_setup_account_how") }
    static var accountGuide: String { t("ios_setup_account_guide") }
    static var accountPrivacy: String { t("ios_setup_account_privacy") }
    static var accountLabel: String { t("ios_setup_account_label") }
    static var accountRefused: String { t("ios_setup_account_refused") }
    static func accountAlready(_ name: String) -> String { TextCatalog.string("ios_setup_account_already", name) }
    static func accountOtherKey(_ name: String) -> String { TextCatalog.string("ios_setup_account_other_key", name) }

    // Done.
    static var doneTitle: String { t("onboarding_done_title") }
    static var readyDefault: String { t("onboarding_done_ready_default") }
    static func ready(_ name: String) -> String { TextCatalog.string("onboarding_done_ready", name) }
    static var madeKeyNote: String { t("onboarding_done_new_key_note") }
    static var goHome: String { t("onboarding_done_home") }

    // The made-key popup (KeyPrompt).
    static var keyTitle: String { t("onboarding_key_title") }
    static var keyBody: String { t("onboarding_key_body") }
    static var keyWrite: String { t("onboarding_key_write") }
    static func keySpoken(_ key: String) -> String { TextCatalog.string("onboarding_key_spoken", key) }
    static var keySave: String { t("onboarding_key_save") }
    static var keySaved: String { t("onboarding_key_saved") }
    static var done: String { t("common_done") }
    static func doneWait(_ seconds: Int) -> String { TextCatalog.string("onboarding_key_done_wait", seconds) }
    static func doneWaitSpoken(_ seconds: Int) -> String { TextCatalog.plural("onboarding_key_done_wait_description", seconds, seconds) }
    static var cancel: String { t("common_cancel") }
}
