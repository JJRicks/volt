// Ride auto-save's words (Android's MoreScreen more_auto_save_* and ScooterService's service_auto_save_* keys), kept
// apart from Strings.swift so the other lanes' edits there don't meet these.

import Foundation
import VoltKit

extension L {
    static var autoSaveHeading: String { TextCatalog.string("more_auto_save_heading") }
    static var autoSaveRides: String { TextCatalog.string("more_auto_save_json") }
    static var autoSaveRidesSub: String { TextCatalog.string("more_auto_save_json_sub") }
    static var autoSaveFolder: String { TextCatalog.string("more_auto_save_folder") }
    static var autoSaveNoFolder: String { TextCatalog.string("more_auto_save_no_folder") }
    static func autoSaveSavingTo(_ folder: String) -> String { TextCatalog.string("more_auto_save_saving_to", folder) }
    static var autoSaveSavingChosen: String { TextCatalog.string("more_auto_save_saving_chosen") }
    static var autoSaveChooseFolder: String { TextCatalog.string("more_auto_save_choose_folder") }
    static var autoSaveFolderProblem: String { TextCatalog.string("more_auto_save_folder_problem") }
    static var autoSaveSaveProblem: String { TextCatalog.string("more_auto_save_save_problem") }
    static var autoSaveFolderNote: String { TextCatalog.string("more_auto_save_folder_note") }
    static var autoSaveNotKept: String { TextCatalog.string("more_auto_save_not_kept") }
    // The notice (ScooterService.showAutoExportNotice).
    static var autoSaveFailed: String { TextCatalog.string("service_auto_save_failed") }
    static var autoSaveFolderNotice: String { TextCatalog.string("service_auto_save_folder") }
    static var autoSaveWriteNotice: String { TextCatalog.string("service_auto_save_write") }
}
