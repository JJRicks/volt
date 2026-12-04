// Battery alerts' words (Android's MainActivity main_alert_* keys and ScooterService's service_* keys for notices 76 and
// 77), kept apart from the other Strings files so other lanes' edits there don't meet these. Two are the iPhone's own
// (ios_alert_*): Android's promise that the alarm plays through silent mode, and its connection notification, aren't
// true on the iPhone.

import Foundation
import VoltKit

extension L {
    static var alarmStop: String { TextCatalog.string("service_action_stop") }
    static var alertTitle: String { TextCatalog.string("main_alert_title") }
    static var alertIntro: String { TextCatalog.string("main_alert_intro") }
    static var alertCharge: String { TextCatalog.string("main_alert_charge") }
    static var alertLow: String { TextCatalog.string("main_alert_low") }
    static var alertChargeLevel: String { TextCatalog.string("main_alert_charge_level") }
    static var alertLowLevel: String { TextCatalog.string("main_alert_low_level") }
    static var alertFull: String { TextCatalog.string("main_alert_full") }
    static var alertWith: String { TextCatalog.string("main_alert_with") }
    static var alertNotify: String { TextCatalog.string("main_alert_notify") }
    static var alertAlarm: String { TextCatalog.string("main_alert_alarm") }
    static var alertAlarmDetail: String { TextCatalog.string("ios_alert_alarm_detail") }
    static var alertNeedDelivery: String { TextCatalog.string("main_alert_need_delivery") }
    static var alertBackground: String { TextCatalog.string("ios_alert_background") }
    static var alertPermApp: String { TextCatalog.string("main_alert_perm_app") }
    static var alertChooseDelivery: String { TextCatalog.string("main_alert_choose_delivery") }
    static var alertNotificationsOff: String { TextCatalog.string("main_alert_notifications_off") }
    static var alertSoundsOff: String { TextCatalog.string("ios_alert_sounds_off") }
    static var alertWatching: String { TextCatalog.string("main_alert_watching") }
    static var alertStopAlarm: String { TextCatalog.string("main_alert_stop_alarm") }
    static var alertChooseScooter: String { TextCatalog.string("main_alert_choose_scooter") }
    static func alertBelow(_ number: String) -> String { TextCatalog.string("main_alert_below", number) }
}
