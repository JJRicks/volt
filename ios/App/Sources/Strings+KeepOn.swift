// Keep the scooter on while charging's words (Android's charging_keep_on_* and hub_keep_on_* / hub_estimate_tip_keep_on*
// keys), kept apart from the other Strings files so other lanes' edits there don't meet these.

import Foundation
import VoltKit

extension L {
    static var keepOnRow: String { TextCatalog.string("charging_keep_on_row") }
    static var keepOnRowDetail: String { TextCatalog.string("charging_keep_on_row_detail") }
    /// "24 h": MainActivity's main_value_hours_short, the number kept with its unit (a no-break space: never "6" at a
    /// line's end and "h" on the next).
    static func hoursShort(_ hours: Int) -> String {
        TextCatalog.string("main_value_hours_short", String(hours)).replacingOccurrences(of: " ", with: "\u{00A0}")
    }
    /// Home's line: "Lock duration 24 h while charging · back to 6 h after", and its short rung "Lock 24 h · then 6 h".
    static func keepOnLine(_ set: Int, _ back: Int) -> String { TextCatalog.string("charging_keep_on_line", hoursShort(set), hoursShort(back)) }
    static func keepOnLineShort(_ set: Int, _ back: Int) -> String {
        TextCatalog.string("charging_keep_on_line_short", hoursShort(set), hoursShort(back))
    }
    /// Home's suggestion button, full and short.
    static var keepOnTip: String { TextCatalog.string("hub_estimate_tip_keep_on") }
    static var keepOnTipShort: String { TextCatalog.string("hub_estimate_tip_keep_on_short") }
    static var keepOnTipTitle: String { TextCatalog.string("hub_keep_on_tip_title") }
    static func keepOnTipText(_ lock: String) -> String { TextCatalog.string("hub_keep_on_tip_text", lock) }
    static var keepOnTipTurnOn: String { TextCatalog.string("hub_keep_on_tip_turn_on") }
    static var keepOnTipNotNow: String { TextCatalog.string("main_report_not_now") }
}
