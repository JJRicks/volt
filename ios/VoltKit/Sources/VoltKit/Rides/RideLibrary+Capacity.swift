// The rides Usable ride energy reads (RideStore.analysisSnapshots): the recording's own snapshot first, then each saved
// journal of the scooter, replayed with its 600-point trend, that ended inside the window. A journal still being written
// by another run (no STOP) isn't a finished ride and is left out; one that can't be read makes the whole analysis
// unavailable, as Java's IOException does.
import Foundation

extension RideLibrary {
    /// The recording as the estimate reads it (Java's AnalysisSnapshot of the active ride), from this library's own
    /// memory, never its file while it's being written; nil when nothing records. Call it on the library's queue.
    public var activeCapacityRide: BatteryCapacityEstimate.Ride? {
        guard let active else { return nil }
        return BatteryCapacityEstimate.Ride(summary: RideStore.Summary(active), points: RideLibrary.trendPoints(active, RideStore.maxTrendPoints))
    }

    /// The rides for `profile` that ended at or after `sinceWallMs`: `active` first when it's this scooter's and inside
    /// the window, then the folder's finished journals (any other copy of the recording's id skipped). Throws when the
    /// folder can't be listed or a journal can't be read.
    public static func capacityRides(directory: URL, active: BatteryCapacityEstimate.Ride?, profile: String,
                                     sinceWallMs: Int64) throws -> [BatteryCapacityEstimate.Ride] {
        var result: [BatteryCapacityEstimate.Ride] = []
        // The iPhone's simulated rides are never read into an estimate.
        if RideStore.simulated(profile) { return result }
        if let active, active.summary.scooterId == profile, active.summary.endWallMs >= sinceWallMs { result.append(active) }
        let entries: [URL]
        do { entries = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) }
        catch { throw RideLibraryError.cannotList }
        let found: [(String, URL)] = entries.compactMap { url in
            let name = url.lastPathComponent
            guard name.hasSuffix(".csv") else { return nil }
            let id = String(name.dropLast(4))
            return RideLibrary.validId(id) ? (id, url) : nil
        }.sorted { $0.0 < $1.0 }
        for (id, url) in found where id != active?.summary.id {
            let parsed: RideStore.Accumulator?
            do { parsed = try RideJournal.replay(file: url, id: id) }
            catch {
                // Deleted meanwhile: not a ride any more.
                if !FileManager.default.fileExists(atPath: url.path) { continue }
                throw error
            }
            // A new active journal or an incomplete tail is not a completed snapshot.
            guard let parsed, parsed.stopped else { continue }
            let summary = RideStore.Summary(parsed)
            guard summary.scooterId == profile, summary.endWallMs >= sinceWallMs else { continue }
            result.append(BatteryCapacityEstimate.Ride(summary: summary, points: RideLibrary.trendPoints(parsed, RideStore.maxTrendPoints)))
        }
        return result
    }
}
