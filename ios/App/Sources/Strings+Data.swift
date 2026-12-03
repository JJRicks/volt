// Data & history's words (MoreScreen.dataHistory, TelemetryHistory.statusMsg, HubText), under Android's keys.

import Foundation
import VoltKit

extension L {
    static var dataStorageTitle: String { TextCatalog.string("hub_page_data_storage") }
    static var statsDetail: String { TextCatalog.string("more_prefs_stats_detail") }
    static var statsComfortable: String { TextCatalog.string("more_prefs_comfortable") }
    static var statsDense: String { TextCatalog.string("more_prefs_dense") }
    static var historyHeading: String { TextCatalog.string("more_history_connected") }
    static var historySave: String { TextCatalog.string("more_history_save") }
    static var historyWhileConnected: String { TextCatalog.string("more_history_while_connected") }
    static var historyOffKept: String { TextCatalog.string("more_history_off_kept") }
    static var historyLocalStorage: String { TextCatalog.string("more_history_local_storage") }
    static var historyChecking: String { TextCatalog.string("more_history_checking") }
    static var historyDetailed: String { TextCatalog.string("more_history_detailed") }
    static var historyMinutes: String { TextCatalog.string("more_history_minutes") }
    static var historyDaily: String { TextCatalog.string("more_history_daily") }
    static var history7Days: String { TextCatalog.string("more_history_7_days") }
    static var history30Days: String { TextCatalog.string("more_history_30_days") }
    static var history2Years: String { TextCatalog.string("more_history_2_years") }
    static func historyUpTo(_ span: String) -> String { TextCatalog.string("more_history_up_to", span) }
    static func historyUsed(_ used: String, _ limit: String) -> String {
        TextCatalog.string("more_history_used", used, limit, TextCatalog.string("more_unit_mib"))
    }
    static func historySamplesSaved(_ count: Int64) -> String {
        TextCatalog.plural("more_history_samples_saved", Int(clamping: count), grouped(count))
    }
    /// Fmt.groupedInteger(Locale.US, …): "12,345".
    static func grouped(_ value: Int64) -> String {
        let digits = String(value.magnitude)
        var out = ""
        for (i, c) in digits.enumerated() {
            if i > 0 && (digits.count - i) % 3 == 0 { out += "," }
            out.append(c)
        }
        return value < 0 ? "-" + out : out
    }
    static var historyClearScooter: String { TextCatalog.string("more_history_clear_scooter") }
    static var historyClearAll: String { TextCatalog.string("more_history_clear_all") }
    static var historyClearTitle: String { TextCatalog.string("more_history_clear_title") }
    static var historyClearAllBody: String { TextCatalog.string("more_history_clear_all_body") }
    static func historyClearOneBody(_ name: String) -> String { TextCatalog.string("more_history_clear_one_body", name) }
    static var historyClear: String { TextCatalog.string("more_clear") }
    static var historyCleared: String { TextCatalog.string("more_history_cleared") }
    static var historyChooseScooter: String { TextCatalog.string("more_history_choose_scooter") }

    /// TelemetryHistory.statusMsg: the storage state's English id shown in the current language.
    static func historyStatus(_ id: String) -> String {
        switch id {
        case TelemetryHistory.STORED: return TextCatalog.string("readings_history_stored")
        case TelemetryHistory.UNAVAILABLE: return TextCatalog.string("readings_history_unavailable")
        case TelemetryHistory.UNAVAILABLE_LIVE: return TextCatalog.string("readings_history_unavailable_live")
        case TelemetryHistory.READ_FAILED: return TextCatalog.string("readings_history_read_failed")
        case TelemetryHistory.CLEARED: return TextCatalog.string("readings_history_cleared")
        case TelemetryHistory.CLEAR_FAILED: return TextCatalog.string("readings_history_clear_failed")
        default: return id
        }
    }
}
