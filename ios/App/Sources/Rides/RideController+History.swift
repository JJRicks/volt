// All rides & compare's actions on the ride library (RidesScreen's renameRide, confirmDelete, chooseComparison's saved
// choice and the details' chart preview), each on the rides queue so the main thread never waits for a journal.

import Foundation
import VoltKit

extension RideController {
    /// RideStore.rename (an appended RENAME row, as Android keeps a name, so a backup carries it): of a saved ride or
    /// the recording. `done` gets true once it's written, on the main thread; the list reloads.
    func rename(_ id: String, to name: String, done: @escaping (Bool) -> Void) {
        queue.async { [self] in
            var ok = false
            do { try library?.rename(id: id, name: name); ok = library != nil } catch { ok = false }
            let summary = ok ? (try? library?.get(id)) ?? nil : nil
            DispatchQueue.main.async { [self] in
                if ok, let summary, summary.active { activeRenamed(summary) }
                if ok { loadRecent() }
                done(ok)
            }
        }
    }

    /// RidesScreen.confirmDelete's action: the saved ride's phone files (its route and motion: phoneRides.delete,
    /// first), then its journal and saved summary; the recording is refused. Drops it from the comparison's choice. True
    /// when deleted.
    @discardableResult
    func deleteRide(_ id: String) -> Bool {
        rangeGeneration += 1
        let phone = self.phone, phoneDir = phoneDirectory
        let deleted: Bool = queue.sync { () -> Bool in
            guard let library, library.activeId != id else { return false }
            let phoneGone: Bool
            if let phone { phoneGone = phone.delete(id) }
            else { phoneGone = (try? PhoneRideJournal(directory: phoneDir).delete(id)) != nil }
            guard phoneGone else { return false }
            return (try? library.delete(id)) ?? false
        }
        if deleted {
            var chosen = comparisonChoice
            chosen.removeAll { $0 == id }
            comparisonChoice = chosen
            loadRecent()
        }
        return deleted
    }

    /// A ride's summary as the library has it now (nil when it's gone), read on the queue.
    func summary(_ id: String, done: @escaping (RideStore.Summary?) -> Void) {
        queue.async { [self] in
            let summary = (try? library?.get(id)) ?? nil
            DispatchQueue.main.async { done(summary) }
        }
    }

    /// The details' chart preview (RideStore.trend, up to 600 points), read on the queue. The returned token stops
    /// the answer being delivered once the page has gone (`cancel()`); a replay already running finishes on its own.
    func loadTrend(_ id: String, done: @escaping ([RideStore.Point]?) -> Void) -> TrendLoad {
        let load = TrendLoad()
        queue.async { [self] in
            guard !load.cancelled else { return }
            let points: [RideStore.Point]? = try? library?.trend(id)
            DispatchQueue.main.async { if !load.cancelled { done(points) } }
        }
        return load
    }

    /// RideStore.trendWithTemperatures: the Battery temperature line's points for the ride's chart (#969). Nil when it
    /// can't be read. As the full chart (loadFullChart), the journal's place is taken on the rides queue (quick) and a
    /// replay, for a ride whose saved preview has no temperatures, runs on the chart queue, so a recording's start or stop
    /// never waits behind it (#990 r1 F02); the replay is kept back on the rides queue (once per launch). Cancelled, it
    /// stops between the steps and answers nothing.
    func loadTemperatureTrend(_ id: String, done: @escaping ([RideStore.Point]?) -> Void) -> TrendLoad {
        let load = TrendLoad()
        queue.async { [self] in
            guard !load.cancelled else { return }
            let source: RideLibrary.TemperatureTrend?
            do { source = try library?.temperatureTrendSource(id) } catch { source = nil }
            guard case .replay(let url, let length, let modified, let fallback)? = source else {
                var points: [RideStore.Point]?
                if case .ready(let ready)? = source { points = ready }
                DispatchQueue.main.async { if !load.cancelled { done(points) } }
                return
            }
            RideController.chartQueue.async { [self] in
                guard !load.cancelled else { return }
                let parsed = try? RideLibrary.replayTrend(url, id: id)
                queue.async { [self] in
                    var points: [RideStore.Point]? = fallback
                    if let parsed, !load.cancelled { points = library?.keepReplayed(id, length: length, modified: modified, parsed) ?? fallback }
                    DispatchQueue.main.async { if !load.cancelled { done(points) } }
                }
            }
        }
        return load
    }

    final class TrendLoad {
        private let lock = NSLock()
        private var stopped = false
        var cancelled: Bool { lock.lock(); defer { lock.unlock() }; return stopped }
        func cancel() { lock.lock(); stopped = true; lock.unlock() }
    }

    /// RidesScreen's saved comparison choice (ride_comparison), in the order picked; the views keep only rides that
    /// still exist.
    var comparisonChoice: [String] {
        get { (settings.stringArray(forKey: Self.comparisonKey) ?? []) }
        set { settings.set(Array(newValue.prefix(2)), forKey: Self.comparisonKey) }
    }
    static let comparisonKey = "ride_comparison"
}
