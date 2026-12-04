// Riding mode (MainActivity.openRiding's full-screen layer): over every page, from the root, with its phone settings and
// its life with the scene (RidingModeHost). Its own views and model are in Views/Riding/.

import SwiftUI
import VoltKit

extension Route {
    /// HubPages.RIDE_RIDING: Ride › Riding mode, riding mode's settings as a page (HubRidingSettings).
    static let ridingSettings = Route(HubPages.rideRiding)
}

final class RidingArea: VoltArea {
    override class func register(_ r: AreaRegistry) {
        r.root { content in content.ridingMode() }
        r.page(Route.ridingSettings.page) { _ in RidingSettingsPage() }
        #if DEBUG
        // Ride › Riding mode: the defaults; Scheduled from sunset on the time zone (Sunset from and the next switch);
        // Scheduled with custom times 22:00 to 06:00 (Starts and Ends).
        r.scene(["riding-settings", "riding-settings-sun", "riding-settings-custom"], savedScooters: true) { s, model, router in
            let d = model.settings
            if s != "riding-settings" {
                d.set(NightSchedule.SCHEDULED, forKey: NightSchedule.MODE_KEY)
                d.set(s == "riding-settings-sun" ? NightSchedule.SUN : NightSchedule.CUSTOM, forKey: NightSchedule.SCHEDULE_KEY)
                d.set(NightSchedule.AREA_DECLINE, forKey: NightSchedule.AREA_KEY)
                d.set(22 * 60, forKey: NightSchedule.START_KEY)
                d.set(6 * 60, forKey: NightSchedule.END_KEY)
            }
            router.path = [.ride, .ridingSettings]
        }
        #endif
    }
}
