// Night vision's place and schedule as riding mode and its settings read them (RidingNight.state, place, zone,
// readRideArea): the last ride's area once the rider agreed (riding_night_ride_area = allow) and a recorded ride has a
// GPS fix, else the time zone's reference city, else none (custom times). The ride's area is read in the background
// from the newest phone-ride journals each time riding mode or its settings open, so a newer or deleted ride counts at
// once; it's never stored. Volt never asks the phone for its location for this.

import Foundation
import VoltKit

enum RidingNightArea {
    /// The last ride's area as last read (main thread only), and whether it has been read since launch.
    private(set) static var rideArea: NightSchedule.Place?
    private(set) static var rideAreaRead = false
    private static let reader = DispatchQueue(label: "com.jjricks.volt.riding.night-area", qos: .utility)

    /// tz_coords.txt's table, read once.
    static let zoneTable: [String: [Double]] = NightPlaces.bundledText().map { NightPlaces.zones($0) } ?? [:]

    static func usesRideArea(_ settings: UserDefaults) -> Bool {
        RidingNight.usesRideArea(settings.string(forKey: NightSchedule.AREA_KEY))
    }

    /// Reads the last ride's area from the phone-ride journals off the main thread, then runs `done` on it.
    static func readRideArea(_ journals: URL, done: (() -> Void)? = nil) {
        reader.async {
            let place = NightPlaces.lastRide(journals)
            DispatchQueue.main.async {
                rideArea = place
                rideAreaRead = true
                done?()
            }
        }
    }

    /// Tests: forget what was read.
    static func reset() { rideArea = nil; rideAreaRead = false }

    /// The place the schedule uses now (RidingNight.place).
    static func place(_ settings: UserDefaults, zone: TimeZone) -> NightSchedule.Place? {
        RidingNight.place(rideArea: rideArea, areaSetting: settings.string(forKey: NightSchedule.AREA_KEY), zoneId: zone.identifier, table: zoneTable)
    }

    /// What the schedule says now with this phone's place and zone (RidingNight.state).
    static func state(_ settings: UserDefaults, zone: TimeZone, nowMs: Int64) -> NightSchedule.State {
        RidingNight.state(mode: settings.string(forKey: NightSchedule.MODE_KEY), schedule: settings.string(forKey: NightSchedule.SCHEDULE_KEY),
                          startMin: settings.object(forKey: NightSchedule.START_KEY) as? Int,
                          endMin: settings.object(forKey: NightSchedule.END_KEY) as? Int,
                          place: place(settings, zone: zone), zone: zone, nowMs: nowMs)
    }
}
