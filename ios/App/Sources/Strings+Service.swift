// Service's and Maintenance's words (Android's HubSubjects.service rows and MaintenanceScreen), from the catalog. The
// texts built from a reminder (interval, what is left, history) are VoltKit's MaintenanceView, as Android's are.
import Foundation
import VoltKit

extension L {
    static var service: String { TextCatalog.string("hub_subject_service") }
    static var maintenanceTitle: String { TextCatalog.string("maintenance_title") }
    static var maintenanceSwitch: String { TextCatalog.string("maintenance_switch") }
    static var maintenanceSwitchDetail: String { TextCatalog.string("maintenance_switch_detail") }
    static var maintenanceOffExplain: String { TextCatalog.string("maintenance_off_explain") }
    static var maintenanceDisclaimer: String { TextCatalog.string("maintenance_disclaimer") }
    static var maintenanceDueNow: String { TextCatalog.string("maintenance_due_now") }
    static var maintenanceComingUp: String { TextCatalog.string("maintenance_coming_up") }
    static var maintenanceNone: String { TextCatalog.string("maintenance_none") }
    static var maintenanceAdd: String { TextCatalog.string("maintenance_add") }
    static func maintenanceManualTitle(_ model: String) -> String { TextCatalog.string("maintenance_manual_title", model) }
    static var maintenanceManualTitleUnknown: String { TextCatalog.string("maintenance_manual_title_unknown") }
    static var maintenanceManualNone: String { TextCatalog.string("maintenance_manual_none") }
    static var maintenanceManualListed: String { TextCatalog.string("maintenance_manual_listed") }
    static var maintenanceManualUnknown: String { TextCatalog.string("maintenance_manual_unknown") }
    static var maintenanceManualAdd: String { TextCatalog.string("maintenance_manual_add") }
    static var maintenanceManualAdded: String { TextCatalog.string("maintenance_manual_added") }
    static var maintenanceHistory: String { TextCatalog.string("maintenance_history") }
    static var maintenanceHistoryNone: String { TextCatalog.string("maintenance_history_none") }
    static func maintenanceHistoryDone(_ n: Int) -> String { TextCatalog.plural("maintenance_history_done", n, n) }
    static func maintenanceStale(_ date: String) -> String { TextCatalog.string("maintenance_stale", date) }
    static var maintenanceReset: String { TextCatalog.string("maintenance_reset") }
    static var maintenanceDistanceNext: String { TextCatalog.string("maintenance_distance_next") }
    static var maintenanceNeverRead: String { TextCatalog.string("maintenance_never_read") }
    static var maintenanceWholeKm: String { TextCatalog.string("maintenance_whole_km") }
    static var maintenanceBadgeDue: String { TextCatalog.string("maintenance_badge_due") }
    static var maintenanceBadgeSoon: String { TextCatalog.string("maintenance_badge_soon") }
    static var maintenanceBadgeSnoozed: String { TextCatalog.string("maintenance_badge_snoozed") }
    static func maintenancePair(_ a: String, _ b: String) -> String { TextCatalog.string("maintenance_pair", a, b) }
    static var maintenanceMarkDone: String { TextCatalog.string("maintenance_mark_done") }
    static var maintenanceMarkDoneShort: String { TextCatalog.string("maintenance_mark_done_short") }
    static var maintenanceSnooze: String { TextCatalog.string("maintenance_snooze") }
    static var maintenanceEdit: String { TextCatalog.string("maintenance_edit") }
    static var maintenanceDelete: String { TextCatalog.string("maintenance_delete") }
    static func maintenanceDeleteTitle(_ name: String) -> String { TextCatalog.string("maintenance_delete_title", name) }
    static var maintenanceDeleteBody: String { TextCatalog.string("maintenance_delete_body") }
    static var maintenanceDeleteAction: String { TextCatalog.string("maintenance_delete_action") }
    static var maintenanceSnoozeExplain: String { TextCatalog.string("maintenance_snooze_explain") }
    static func maintenanceDoneTodayAt(_ odometer: String) -> String { TextCatalog.string("maintenance_done_today_at", odometer) }
    static var maintenanceDoneToday: String { TextCatalog.string("maintenance_done_today") }
    static var maintenanceChange: String { TextCatalog.string("maintenance_change") }
    static var maintenanceWhenNow: String { TextCatalog.string("maintenance_when_now") }
    static var maintenanceWhenEarlier: String { TextCatalog.string("maintenance_when_earlier") }
    static var maintenanceDate: String { TextCatalog.string("maintenance_date") }
    static func maintenanceOdometerThen(_ unit: String) -> String { TextCatalog.string("maintenance_odometer_then", unit) }
    static var maintenanceOdometerThenNote: String { TextCatalog.string("maintenance_odometer_then_note") }
    static var maintenanceOdometerAhead: String { TextCatalog.string("maintenance_odometer_ahead") }
    static var maintenanceOdometerBeforeReset: String { TextCatalog.string("maintenance_odometer_before_reset") }
    static var maintenanceNumberInvalid: String { TextCatalog.string("maintenance_number_invalid") }
    static var maintenanceAddTitle: String { TextCatalog.string("maintenance_add_title") }
    static var maintenanceEditTitle: String { TextCatalog.string("maintenance_edit_title") }
    static var maintenanceWhat: String { TextCatalog.string("maintenance_what") }
    static var maintenanceNameHint: String { TextCatalog.string("maintenance_name_hint") }
    static var maintenanceNameEmpty: String { TextCatalog.string("maintenance_name_empty") }
    static var maintenanceRemindAfter: String { TextCatalog.string("maintenance_remind_after") }
    static var maintenanceByDistance: String { TextCatalog.string("maintenance_by_distance") }
    static var maintenanceByTime: String { TextCatalog.string("maintenance_by_time") }
    static var maintenanceByEither: String { TextCatalog.string("maintenance_by_either") }
    static var maintenanceEitherNote: String { TextCatalog.string("maintenance_either_note") }
    static func maintenanceDistanceField(_ unit: String) -> String { TextCatalog.string("maintenance_distance_field", unit) }
    static var maintenanceTimeField: String { TextCatalog.string("maintenance_time_field") }
    static var maintenanceUnitDays: String { TextCatalog.string("maintenance_unit_days") }
    static var maintenanceUnitWeeks: String { TextCatalog.string("maintenance_unit_weeks") }
    static var maintenanceUnitMonths: String { TextCatalog.string("maintenance_unit_months") }
    static var maintenanceCountingFrom: String { TextCatalog.string("maintenance_counting_from") }
    static var maintenanceSave: String { TextCatalog.string("maintenance_save") }
    static func maintenanceFull(_ n: Int) -> String { TextCatalog.string("maintenance_full", n) }
    static var maintenanceDetailInterval: String { TextCatalog.string("maintenance_detail_interval") }
    static var maintenanceDetailFrom: String { TextCatalog.string("maintenance_detail_from") }
    static var maintenanceDetailDue: String { TextCatalog.string("maintenance_detail_due") }
    static func maintenanceAtOdometer(_ odometer: String) -> String { TextCatalog.string("maintenance_at_odometer", odometer) }
    static func maintenanceEventAfter(_ distance: String) -> String { TextCatalog.string("maintenance_event_after", distance) }
    static var maintenanceNotify: String { TextCatalog.string("maintenance_notify") }
    static var maintenanceNotifyDetail: String { TextCatalog.string("maintenance_notify_detail") }
    static var commonOk: String { TextCatalog.string("common_ok") }
    static var commonCancel: String { TextCatalog.string("common_cancel") }
}
