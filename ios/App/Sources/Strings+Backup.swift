// Back up & restore's words (BackupActivity, MainActivity.dataBackup, MoreScreen's row and Forget), from the catalog
// under Android's names.
import Foundation
import VoltKit

extension L {
    static var ridesBackups: String { TextCatalog.string("rides_backups") }
    static var backupAndRestore: String { TextCatalog.string("more_backup_restore") }
    static var importAllTitle: String { TextCatalog.string("main_import_all_title") }
    static var importAllSummary: String { TextCatalog.string("main_import_all_summary") }
    static var importRidesTitle: String { TextCatalog.string("main_import_rides_title") }
    static var importRidesSummary: String { TextCatalog.string("main_import_rides_summary") }
    static var importBackUp: String { TextCatalog.string("main_import_back_up") }
    static var importRestore: String { TextCatalog.string("main_import_restore") }
    static var importBackUpTitle: String { TextCatalog.string("main_import_back_up_title") }
    static var importRestoreTitle: String { TextCatalog.string("main_import_restore_title") }
    /// The confirmation's last line. Android's main_import_pause_body ("Volt pauses until you reopen it.") follows its
    /// process ending; the iPhone's Volt pauses while the page is open and picks up when it closes (AppSession), D11.
    static var importPauseBody: String { TextCatalog.string("ios_import_pause_body") }
    static var importRestoreBody: String { TextCatalog.string("ios_import_restore_body") }
    static var confirmContinue: String { TextCatalog.string("main_confirm_continue") }

    static var backupBackUpTitle: String { TextCatalog.string("backup_back_up_title") }
    static var backupRestoreTitle: String { TextCatalog.string("backup_restore_title") }
    static var backupRestoreIntro: String { TextCatalog.string("backup_restore_intro") }
    static var backupNotIncluded: String { TextCatalog.string("backup_not_included") }
    static var backupNotIncludedPreferences: String { TextCatalog.string("backup_not_included_preferences") }
    static var backupChooseFile: String { TextCatalog.string("backup_choose_file") }
    static var backupChooseAnother: String { TextCatalog.string("backup_choose_another") }
    /// The confirmation's title: Android's "Close Volt?" (backup_close_title) is literal there, as its process ends; the
    /// iPhone closes only the page (and reads the app's data again), so it names the page (IOS-ANDROID-DIFFERENCES).
    static var backupCloseTitle: String { TextCatalog.string("ios_backup_close_title") }
    static var backupCloseNothingChanged: String { TextCatalog.string("backup_close_nothing_changed") }
    static var backupStayHere: String { TextCatalog.string("backup_stay_here") }
    static var backupCounting: String { TextCatalog.string("backup_counting") }
    static var backupInventoryUnreadable: String { TextCatalog.string("backup_inventory_unreadable") }
    static var backupSelectAll: String { TextCatalog.string("backup_select_all") }
    static var backupScopeFull: String { TextCatalog.string("backup_scope_full") }
    static func backupScopeSelected(_ missing: Int) -> String { TextCatalog.plural("backup_scope_selected", missing, Int64(missing)) }
    static func backupEstimate(_ size: String) -> String { TextCatalog.string("backup_estimate", size) }
    static var backupNewPassword: String { TextCatalog.string("backup_new_password") }
    static var backupRepeatPassword: String { TextCatalog.string("backup_repeat_password") }
    static var backupPasswordUnrecoverable: String { TextCatalog.string("backup_password_unrecoverable") }
    static var backupPasswordHint: String { TextCatalog.string("backup_password_hint") }
    static var backupPasswordShort: String { TextCatalog.string("backup_password_short") }
    static var backupPasswordsDiffer: String { TextCatalog.string("backup_passwords_differ") }
    static var backupCreate: String { TextCatalog.string("backup_create") }
    static var backupChooseWhat: String { TextCatalog.string("backup_choose_what") }
    static var backupEncrypting: String { TextCatalog.string("backup_encrypting") }
    static var backupFailed: String { TextCatalog.string("backup_failed") }
    static var backupSave: String { TextCatalog.string("backup_save") }
    static var backupSaving: String { TextCatalog.string("backup_saving") }
    static var backupSaved: String { TextCatalog.string("backup_saved") }
    static var backupUnavailable: String { TextCatalog.string("backup_unavailable") }
    static var backupNoFile: String { TextCatalog.string("backup_no_file") }
    static var backupCheckingFile: String { TextCatalog.string("backup_checking_file") }
    static var backupFileUnopenable: String { TextCatalog.string("backup_file_unopenable") }
    static var backupFileUnreadable: String { TextCatalog.string("backup_file_unreadable") }
    static var backupChooseVoltFile: String { TextCatalog.string("backup_choose_volt_file") }
    static var backupOpen: String { TextCatalog.string("backup_open") }
    static var backupCheckingBackup: String { TextCatalog.string("backup_checking_backup") }
    /// The saved file couldn't be read back, or wasn't the backup Volt wrote (#998): nothing counts as backed up.
    static var backupSaveUnchecked: String { TextCatalog.string("backup_save_unchecked") }
    /// The restore's own "Not enough free storage", which Back up's check also says when it has no room (#998).
    static var backupNotEnoughStorage: String { TextCatalog.string("backup_engine_not_enough_free_storage") }
    static var backupWrongPassword: String { TextCatalog.string("backup_wrong_password") }
    static var backupFileOwner: String { TextCatalog.string("backup_file_owner") }
    static var backupFileLayout: String { TextCatalog.string("backup_file_layout") }
    static var backupFileRides: String { TextCatalog.string("backup_file_rides") }
    static func backupFileRidesFrom(_ date: String) -> String { TextCatalog.string("backup_file_rides_from", date) }
    static var backupFileFull: String { TextCatalog.string("backup_file_full") }
    static func backupFileFullFrom(_ date: String) -> String { TextCatalog.string("backup_file_full_from", date) }
    static var backupFileSelected: String { TextCatalog.string("backup_file_selected") }
    static func backupFileSelectedFrom(_ date: String) -> String { TextCatalog.string("backup_file_selected_from", date) }
    static var backupOwnerOnlyDetail: String { TextCatalog.string("backup_owner_only_detail") }
    static var backupOwnerOnlyReview: String { TextCatalog.string("ios_backup_owner_only_review") }
    static var backupPartialFile: String { TextCatalog.string("backup_partial_file") }
    static var backupReplaceAll: String { TextCatalog.string("backup_replace_all") }
    static var backupNext: String { TextCatalog.string("backup_next") }
    static var backupChooseWhatRestore: String { TextCatalog.string("backup_choose_what_restore") }
    static var backupCheckingScooters: String { TextCatalog.string("backup_checking_scooters") }
    static var backupScootersTitle: String { TextCatalog.string("backup_scooters_title") }
    static var backupDestinationSetup: String { TextCatalog.string("backup_destination_setup") }
    static var backupDestinationLayout: String { TextCatalog.string("backup_destination_layout") }
    static func backupDestinationData(_ name: String) -> String { TextCatalog.string("backup_destination_data", name) }
    static var backupOwnerChoice: String { TextCatalog.string("backup_owner_choice") }
    static var backupChooseScooterItem: String { TextCatalog.string("backup_choose_scooter_item") }
    static var backupAddAnotherScooter: String { TextCatalog.string("backup_add_another_scooter") }
    static var backupAddFromBackup: String { TextCatalog.string("backup_add_from_backup") }
    static var backupDontRestore: String { TextCatalog.string("backup_dont_restore") }
    static func backupDestinationForChoice(_ name: String, _ choice: String) -> String { TextCatalog.string("backup_destination_for_choice", name, choice) }
    static var backupScooterFirst: String { TextCatalog.string("backup_scooter_first") }
    static var backupReviewButton: String { TextCatalog.string("backup_review_button") }
    static var backupChooseScooterFirst: String { TextCatalog.string("backup_choose_scooter_first") }
    static var backupComparing: String { TextCatalog.string("backup_comparing") }
    static var backupChangedReview: String { TextCatalog.string("backup_engine_saved_data_changed_review") }
    static var backupReviewTitle: String { TextCatalog.string("backup_review_title") }
    /// The restore review's last note. Android's backup_closes_when_done ("Volt closes when the restore is done.") is
    /// its process ending; the iPhone's Volt never closes, the page's Close reloads its data (AppSession.restart).
    static var backupReloadsWhenDone: String { TextCatalog.string("ios_backup_reloads_when_done") }
    static var backupReplaceEverything: String { TextCatalog.string("backup_replace_everything") }
    static var backupRestoreButton: String { TextCatalog.string("backup_restore_button") }
    static var backupRestoring: String { TextCatalog.string("backup_restoring") }
    /// A restore's end. Android's backup_restored ("Restored. Reopen Volt.") follows its process ending; on the iPhone
    /// the reload waits for the page's Close (BackupFlow.close → AppSession.restart), so it says that.
    static var backupRestored: String { TextCatalog.string("ios_backup_restored") }
    static var restoreFailed: String { TextCatalog.string("common_restore_failed") }
    static func backupCategorySpoken(_ label: String, _ detail: String) -> String { TextCatalog.string("backup_category_spoken", label, detail) }

    static func backupNoAddress(_ name: String) -> String { TextCatalog.string("ios_backup_no_address", name) }
    static var backupRecoveringTitle: String { TextCatalog.string("backup_recovering_title") }
    static var backupRecoveryFailed: String { TextCatalog.string("backup_recovery_failed") }
    static var forgetBody: String { TextCatalog.string("more_scooters_forget_body") }
    static var forgetOwnerWarning: String { TextCatalog.string("more_scooters_forget_owner_warning") }
    static func forgetBackedUp(_ date: String) -> String { TextCatalog.string("more_scooters_forget_backed_up", date) }
    static var forgetBackupNeeded: String { TextCatalog.string("more_scooters_forget_backup_needed") }
    static var saveBackupFirst: String { TextCatalog.string("more_scooters_save_backup") }
}
