// The notices' words (Android's ScooterService and MaintenanceNotices texts, RideAutoStopText) and the "Notifications are
// off" states, from the catalog. Rendered when posted, in the shown language, as Android's are.
import Foundation
import VoltKit

extension L {
    // MARK: "Notifications are off" (the battery alerts' row words: Android's main_alert_notifications_off and Allow)
    static var notificationsOff: String { TextCatalog.string("main_alert_notifications_off") }
    static var notificationsAllow: String { TextCatalog.string("main_alert_allow") }
    static var notificationsAllowDescription: String { TextCatalog.string("main_alert_allow_description") }

    // MARK: Charge done by and the schedule test (ScooterService.chargeDoneNotice, startSent, noticeMissedStart)
    static var doneTitleSet: String { TextCatalog.string("service_done_title_set") }
    static var doneTitleNotSet: String { TextCatalog.string("service_done_title_not_set") }
    /// missedStartText(missed, inApp: false).
    static func missedNotice(_ m: ChargeScheduleController.Missed, zone: TimeZone) -> String {
        let key = m.doneBy ? (m.test ? "service_missed_done_by_test_notice" : "service_missed_done_by_notice")
            : (m.test ? "service_missed_test_notice" : "service_missed_set_notice")
        return TextCatalog.string(key, clock(m.startWallMs, zone: zone), String(m.soc), String(m.armedSoc))
    }

    // MARK: Maintenance (MaintenanceNotices.post)
    static func maintenanceNoticeTitle(_ count: Int, name: String) -> String {
        name.isEmpty ? TextCatalog.plural("maintenance_notice_title_plain", count, count)
            : TextCatalog.plural("maintenance_notice_title", count, count, name)
    }
    static func maintenanceNoticeText(_ due: [MaintenancePolicy.Reminder]) -> String {
        guard let first = due.first.map(MaintenanceView.name) else { return "" }
        return due.count == 1 ? first : TextCatalog.plural("maintenance_notice_more", due.count - 1, due.count - 1, first)
    }
    /// A tap on another scooter's notice (MainActivity.maintenanceTapOther).
    static func maintenanceNoticeOther(_ name: String) -> String { TextCatalog.string("maintenance_notice_other", name) }

    // MARK: A ride that ended by itself (ScooterService.showAutoStopNotice, RideAutoStopText.notice)
    static var rideAutoStopTitle: String { TextCatalog.string("service_ride_saved_auto") }
    /// iPhone-only: the notice planned for a countdown's deadline while iOS suspends Volt. It says only that the ride
    /// ended (true whether the ride is then kept or too short to keep); the notice for the stop itself replaces it.
    static var rideEndedAutoTitle: String { TextCatalog.string("ios_ride_ended_auto_notice") }

    /// RideAutoStopText.notice: chosen from the stored stop, never from shown text. `shownEnd` is the ride's shown end as
    /// a clock time, or nil.
    static func rideAutoStopText(reason: String, ride: RideStore.Summary?, shownEnd: String?) -> String {
        let end = shownEnd ?? ""
        let still = ride?.noMotionStop ?? (reason == RideStore.stopAutoNoMotion)
        if still {
            guard let ride, !end.isEmpty else { return TextCatalog.string("service_ride_no_motion") }
            return ride.label.isEmpty ? TextCatalog.string("service_ride_no_motion_at", end)
                : TextCatalog.string("service_ride_no_motion_label_at", ride.label, end)
        }
        let quietReason = reason == RideStore.stopAutoQuiet || reason.hasPrefix(RideStore.stopAutoQuiet + ";")
        // With no ride read back, Android's RideStore.isSwitchedOffStop: a went-quiet reason with the switch-off's code (-2).
        let off = ride?.stopSwitchedOff ?? (quietReason && reason.contains(";code=-2"))
        if off {
            if let ride, !ride.stopEndsAtMotion {
                return ride.label.isEmpty ? TextCatalog.string("service_ride_switched_off") : TextCatalog.string("service_ride_switched_off_label", ride.label)
            }
            guard let ride, !end.isEmpty else { return TextCatalog.string("service_ride_switched_off") }
            return ride.label.isEmpty ? TextCatalog.string("service_ride_switched_off_at", end)
                : TextCatalog.string("service_ride_switched_off_label_at", ride.label, end)
        }
        let quiet = ride.map { $0.stopReason == RideStore.stopAutoQuiet } ?? quietReason
        if !quiet {
            return ride == nil || ride!.label.isEmpty ? TextCatalog.string("service_ride_bluetooth_lost")
                : TextCatalog.string("service_ride_bluetooth_lost_label", ride!.label)
        }
        let phone = ride?.stopPhoneBluetoothOff ?? false
        guard let ride, ride.stopLastReadingMonotonicMs >= 0, !end.isEmpty else {
            return TextCatalog.string(phone ? "service_ride_phone_bluetooth_off" : "service_ride_quiet_lost")
        }
        if ride.label.isEmpty {
            return TextCatalog.string(phone ? "service_ride_phone_bluetooth_off_at" : "service_ride_quiet_lost_at", end)
        }
        return TextCatalog.string(phone ? "service_ride_phone_bluetooth_off_label_at" : "service_ride_quiet_lost_label_at", ride.label, end)
    }
}
