// A saved ride's phone recording for its details (RidesScreen's phoneStore.loadSnapshot): PhoneTrack read off the main
// thread, after any phone recorder still finishing that ride has written its last batch. nil without a phone journal
// (or one that can't be read: the details then show the scooter's readings alone, as Android's do). Compare two rides
// reads both rides' recordings for its GPS lines. The recorder drains on the rides queue (quick); the journals, which
// can be long, are read on their own queue, as the export's are, so a Stop's queue.sync never waits behind a replay
// (#1024 r1).

import Foundation
import VoltKit

extension RideController {
    func loadPhoneTrack(_ id: String, done: @escaping (PhoneTrack?) -> Void) {
        let raw = phoneDirectory.appendingPathComponent(id + "-phone.csv")
        let phone = self.phone
        let before = beforePhoneRead
        queue.async {
            phone?.drain()
            RideController.phoneReadQueue.async {
                before?()
                let track = FileManager.default.fileExists(atPath: raw.path) ? try? PhoneTrack.load(id: id, raw: raw) : nil
                DispatchQueue.main.async { done(track) }
            }
        }
    }

    /// Compare two rides' phone recordings (RidesScreen.showComparison's phoneLoader): both read off the main thread
    /// after any phone recorder still finishing has written its last batch. A ride without a phone journal reads as no
    /// track (Android's load of a missing file: an empty track); a journal that can't be read answers nil, and the
    /// comparison then leaves its GPS lines out, as Android's IOException does.
    func loadComparisonTracks(_ a: String, _ b: String, done: @escaping ((PhoneTrack?, PhoneTrack?)?) -> Void) {
        let folder = phoneDirectory
        let phone = self.phone
        let before = beforePhoneRead
        queue.async {
            phone?.drain()
            RideController.phoneReadQueue.async {
                before?()
                func read(_ id: String) throws -> PhoneTrack? {
                    let raw = folder.appendingPathComponent(id + "-phone.csv")
                    return FileManager.default.fileExists(atPath: raw.path) ? try PhoneTrack.load(id: id, raw: raw) : nil
                }
                let tracks: (PhoneTrack?, PhoneTrack?)?
                do { tracks = (try read(a), try read(b)) } catch { tracks = nil }
                DispatchQueue.main.async { done(tracks) }
            }
        }
    }

    /// The phone recordings' own queue (RidesScreen's phone loader): never the rides queue the recorder and a Stop use.
    static let phoneReadQueue = DispatchQueue(label: "volt.ride-phone-read", qos: .userInitiated)
}
