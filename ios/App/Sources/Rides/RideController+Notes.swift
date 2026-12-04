// The live card's Notes (RidesScreen.recordingNotes's Save): the recording's notes, written on the rides queue
// (RideStore.setNotes: an appended NOTE row, at most 2,000 characters), only while the same ride still records.

import Foundation
import VoltKit

extension RideController {
    /// What Save did: written; the ride had ended (or another began), so nothing was written; or the write failed.
    enum NotesSave: Equatable { case saved, ended, failed }

    /// Saves `notes` for ride `id`. `done` runs on the main thread; the card's summary is read again on success.
    func saveNotes(_ notes: String, for id: String, done: @escaping (NotesSave) -> Void) {
        queue.async { [self] in
            let result: NotesSave
            if library?.activeId != id { result = .ended } else {
                do { try library?.setNotes(notes); result = .saved } catch { result = .failed }
            }
            let summary = result == .saved ? (try? library?.get(id)) ?? nil : nil
            DispatchQueue.main.async { [self] in
                if let summary, summary.active { activeRenamed(summary) }
                done(result)
            }
        }
    }
}
