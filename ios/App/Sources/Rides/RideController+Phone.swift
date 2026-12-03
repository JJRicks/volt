// A saved ride's phone recording for its details (RidesScreen's phoneStore.loadSnapshot): PhoneTrack read off the main
// thread, after any phone recorder still finishing that ride has written its last batch. nil without a phone journal
// (or one that can't be read: the details then show the scooter's readings alone, as Android's do).

import Foundation
import VoltKit

extension RideController {
    func loadPhoneTrack(_ id: String, done: @escaping (PhoneTrack?) -> Void) {
        let raw = phoneDirectory.appendingPathComponent(id + "-phone.csv")
        let phone = self.phone
        queue.async {
            phone?.drain()
            let track = FileManager.default.fileExists(atPath: raw.path) ? try? PhoneTrack.load(id: id, raw: raw) : nil
            DispatchQueue.main.async { done(track) }
        }
    }
}
