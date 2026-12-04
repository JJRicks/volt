// Whether a saved ride has phone files (RidesScreen.PhoneOverview: a ride without them never reserves the map's place).

import Foundation

extension RideController {
    /// The ride's phone journal or motion file is on the phone.
    func hasPhoneFiles(_ id: String) -> Bool {
        let manager = FileManager.default
        let journal = phoneDirectory.appendingPathComponent(id + "-phone.csv")
        let motion = phoneDirectory.appendingPathComponent(id + "-motion.csv")
        return manager.fileExists(atPath: journal.path) || manager.fileExists(atPath: motion.path)
    }

    /// The ride's phone journal is on the phone: a recording that then can't be read shows "Route unavailable".
    func hasPhoneJournal(_ id: String) -> Bool {
        FileManager.default.fileExists(atPath: phoneDirectory.appendingPathComponent(id + "-phone.csv").path)
    }
}
