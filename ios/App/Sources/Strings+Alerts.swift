// Battery alerts' words (Android's MainActivity main_alert_* keys and ScooterService's service_* keys for notices 76 and
// 77), kept apart from the other Strings files so other lanes' edits there don't meet these.

import Foundation
import VoltKit

extension L {
    static var alarmStop: String { TextCatalog.string("service_action_stop") }
}
