// First-run setup's words (Views/Setup): Android's OnboardingScreen keys, and the iPhone's own for the QR code route
// (ios/Text/strings_ios.xml).

import Foundation
import VoltKit

enum SetupText {
    static func t(_ key: String) -> String { TextCatalog.string(key) }

    // Setup's questions and "Best ways for you" (#994).
    static var haveTitle: String { t("onboarding_have_title") }
    static var haveBody: String { t("onboarding_have_body") }
    static var haveYes: String { t("onboarding_have_yes") }
    static var haveYesDetail: String { t("onboarding_have_yes_detail") }
    static var haveNo: String { t("onboarding_have_no") }
    static var haveNoDetail: String { t("onboarding_have_no_detail") }
    static var naveeTitle: String { t("onboarding_navee_title") }
    static var naveeBody: String { t("onboarding_navee_body") }
    static var naveeKeep: String { t("onboarding_navee_keep") }
    static var naveeKeepDetail: String { t("onboarding_navee_keep_detail") }
    static var naveeVoltOnly: String { t("onboarding_navee_volt_only") }
    static var naveeVoltOnlyDetail: String { t("onboarding_navee_volt_only_detail") }
    static var naveeNotSure: String { t("onboarding_navee_not_sure") }
    static var waysTitle: String { t("onboarding_ways_title") }
    static var waysOther: String { t("onboarding_ways_other") }
    static var waysChange: String { t("onboarding_ways_change") }
    static var summaryKey: String { t("onboarding_ways_summary_key") }
    static var summaryVoltOnly: String { t("onboarding_ways_summary_volt_only") }
    static var summaryKit: String { t("onboarding_ways_summary_kit") }
    static var summaryPhone: String { t("onboarding_ways_summary_phone") }
    static var summaryKeep: String { t("onboarding_ways_summary_keep") }
    static var needsKit: String { t("onboarding_ways_needs_kit") }
    static var onlyWithoutNavee: String { t("onboarding_ways_only_without_navee") }
    static var keepsNavee: String { t("onboarding_ways_keeps_navee") }
    static var removeFirst: String { t("onboarding_ways_remove_first") }
    static var accountDetail: String { t("onboarding_ways_account_detail") }
    /// iPhone only: the account number as the iPhone's copy route (the owner's mockup's line).
    static var accountOnThisIPhone: String { t("ios_setup_way_account_detail") }
    static func optionSpoken(_ title: String, _ detail: String) -> String { TextCatalog.string("onboarding_option_spoken_detail", title, detail) }

    static var qrTitle: String { t("ios_qr_title") }
    static var qrDetail: String { t("ios_setup_qr_detail") }
    static var newKeyTitle: String { t("onboarding_path_new_key") }
    static var newKeyDetail: String { t("onboarding_path_new_key_detail") }
    static var identityTitle: String { t("onboarding_path_identity") }
    static var restoreTitle: String { t("onboarding_restore_backup") }
    static var restoreDetail: String { t("onboarding_path_restore_detail") }
    static var continueLabel: String { t("onboarding_continue") }
    static var back: String { t("onboarding_back") }

    static var recommended: String { t("onboarding_path_recommended") }
    static var ownerFileTitle: String { t("onboarding_path_owner_file") }
    static var ownerFileDetail: String { t("onboarding_path_owner_file_detail") }

    // The header (header(), Progress) and Skip.
    static func stepCounter(_ n: Int) -> String { TextCatalog.string("onboarding_step_counter", n) }
    static func progressStep(_ n: Int) -> String { TextCatalog.string("onboarding_progress_step", n) }
    static var progressChoose: String { t("onboarding_progress_choose") }
    static var skip: String { t("onboarding_skip") }
    static var skipDescription: String { t("onboarding_skip_description") }
    static var skipTitle: String { t("onboarding_skip_title") }
    static var skipMessage: String { t("onboarding_skip_message") }
    static var skipKeepGoing: String { t("onboarding_skip_keep_going") }
    static var cancelAdding: String { t("onboarding_cancel_adding") }

    // Welcome (welcome(), features(), Hero).
    static var welcomeTitle: String { t("onboarding_welcome_title") }
    static var getStarted: String { t("onboarding_welcome_get_started") }
    static var welcomeRestoreSpoken: String { t("onboarding_welcome_restore_description") }
    static var haveOwnerFile: String { t("onboarding_welcome_have_owner_file") }
    static var welcomeTilesSpoken: String { t("onboarding_welcome_tiles_description") }
    static var hero: String { t("onboarding_hero") }
    static var heroConnected: String { t("onboarding_hero_connected") }
    static func heroModelConnected(_ model: String) -> String { TextCatalog.string("onboarding_hero_model_connected", model) }

    // Import your owner file (importFile).
    static var importTitle: String { t("onboarding_import_title") }
    static var importPick: String { t("onboarding_import_pick") }
    static var importNoFile: String { t("onboarding_import_no_file") }
    static var importNotOwnerFile: String { t("onboarding_import_not_owner_file") }
    /// MainActivity.readLimited's refusal (a file over 1 MiB) and a file that couldn't be read at all.
    static var importTooBig: String { t("main_import_too_big") }
    static var importUnreadable: String { t("main_import_setup_unreadable") }
    static var importKeepPrivate: String { t("onboarding_import_keep_private") }
    static var importChoose: String { t("onboarding_import_choose") }
    static var importChooseDifferent: String { t("onboarding_import_choose_different") }
    static var importRestoreInstead: String { t("onboarding_import_restore_instead") }
    static var enterIdentityInstead: String { t("onboarding_import_enter_identity") }
    static var importFound: String { t("onboarding_import_found") }
    static func importSummary(_ name: String, _ role: String) -> String { TextCatalog.string("onboarding_import_summary", name, role) }
    static var roleOwner: String { t("onboarding_role_owner") }
    static var roleShared: String { t("onboarding_role_shared") }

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
    static var backupShared: String { t("onboarding_identity_backup_shared") }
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
    // Android's own words since #994 (the same English).
    static var accountTitle: String { t("onboarding_ways_account") }
    static var accountBody: String { t("onboarding_account_body") }
    static var accountHow: String { t("ios_setup_account_how") }
    static var accountGuide: String { t("ios_setup_account_guide") }
    static var accountPrivacy: String { t("ios_setup_account_privacy") }
    static var accountLabel: String { t("ios_setup_account_label") }
    static var accountRefused: String { t("onboarding_account_refused") }
    static func accountAlready(_ name: String) -> String { TextCatalog.string("ios_setup_account_already", name) }
    static func accountOtherKey(_ name: String) -> String { TextCatalog.string("ios_setup_account_other_key", name) }

    // Done.
    static var doneTitle: String { t("onboarding_done_title") }
    static var readyDefault: String { t("onboarding_done_ready_default") }
    static func ready(_ name: String) -> String { TextCatalog.string("onboarding_done_ready", name) }
    static var madeKeyNote: String { t("onboarding_done_new_key_note") }
    static var goHome: String { t("onboarding_done_home") }
    static var backupVolt: String { t("onboarding_done_backup") }
    static var backupVoltSpoken: String { t("onboarding_done_backup_description") }
    static var tryAgain: String { t("common_try_again") }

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
