// Usable ride energy for the selected scooter (ScooterService.requestCapacityEstimate): display-only analysis that never
// starts a recording, connects or asks for sensors. The rides are replayed off the main thread on the rides' range queue
// (Android's capacityWorker), the recording's own snapshot read on the recorder's queue, the charges' gauge evidence
// beside it (never mixed in). Answers are kept 10 s per scooter, window, reference and language (an unreadable folder's
// reason is worded when asked); callers asking while one runs share it; a ride starting or ending (kept, held or
// removed) makes them old, and a caller who asked meanwhile gets a fresh one.
// The simulation answers "Sample data", as Android's does.
//
// Widgets Home's capacity widget and Battery & charging's Usable ride energy panel both read it (the widget's rating,
// ModelRules.ratedWh, is the reference they pass).

import Combine
import Foundation
import VoltKit

final class UsableEnergyHub {
    private weak var model: AppModel?
    private struct Cached { let mono: Int64; let generation: Int; let result: BatteryCapacityEstimate.Result }
    private var cache: [String: Cached] = [:]
    private var cacheOrder: [String] = []
    private var pending: [String: [(BatteryCapacityEstimate.Result) -> Void]] = [:]
    /// invalidateCapacityEstimate's count beside the rides' own (a ride starting, which the learned range ignores).
    private var epoch = 0
    private var started, simulation: AnyCancellable?
    /// Tests: the cache's monotonic clock (the window's wall time is the rides' own clock), and how many analyses ran.
    var monoSource: (() -> Int64)?
    /// Tests: the language an answer is worded in (TextCatalog.language).
    var languageSource: (() -> String)?
    private(set) var analyses = 0

    init(model: AppModel) {
        self.model = model
        // Android invalidates when a recording starts: the new ride joins the estimate.
        started = model.rides.$active.map { $0?.id }.removeDuplicates().dropFirst().sink { [weak self] id in
            if id != nil { self?.invalidate() }
        }
        // Android invalidates when the simulation starts or ends (ScooterService.setSimulation).
        simulation = model.$connection.map { $0?.isSimulated == true }.removeDuplicates().dropFirst().sink { [weak self] _ in
            self?.invalidate()
        }
    }

    private func nowMono() -> Int64 { monoSource?() ?? SessionClock.continuousMs() }
    /// The monotonic clock the cache keeps its 10 s by (the capacity card's own 10 s between asks reads it too).
    func nowMs() -> Int64 { nowMono() }
    private func nowWall() -> Int64 { model?.rides.wallClock() ?? RideController.wallMs() }
    /// Both counts only grow, so their sum changes whenever either does.
    private var generation: Int { (model?.rides.rangeGeneration ?? 0) &+ epoch }

    /// The estimate for the selected scooter over `windowDays`, with `advertisedWh` as its reference; answered on the
    /// main thread (at once from the cache or for a reason it can't run).
    func request(advertisedWh: Double?, windowDays: Int = BatteryCapacityEstimate.DEFAULT_WINDOW_DAYS,
                 _ done: @escaping (BatteryCapacityEstimate.Result) -> Void) {
        guard let model else { return }
        let profile = model.activeScooter?.id.uuidString ?? ""
        if model.connection?.isSimulated == true {
            done(BatteryCapacityEstimate.unavailable(profileId: profile, advertisedWh: advertisedWh, windowDays: windowDays,
                                                     reason: TextCatalog.string("ios_dashboard_capacity_sample_data"), now: nowWall()))
            return
        }
        let days = Swift.max(1, Swift.min(3650, windowDays))
        let reference: Double? = advertisedWh.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        let rides = model.rides
        if profile.isEmpty || !rides.storageReady {
            done(BatteryCapacityEstimate.unavailable(profileId: profile, advertisedWh: reference, windowDays: days,
                                                     reason: TextCatalog.string(profile.isEmpty ? "dashboard_no_scooter" : "rides_storage_unavailable"),
                                                     now: nowWall()))
            return
        }
        let generation = self.generation
        // The language too: a page rebuilt in another language inside the 10 s gets its own words (#1035 r1).
        let key = profile + ":" + String(days) + ":" + (reference.map { String($0) } ?? "null") + ":"
            + (languageSource?() ?? TextCatalog.language)
        let mono = nowMono()
        // A ride deleted or ended since (the rides' count moved) makes it old, as Android's invalidate clears it.
        if let cached = cache[key], cached.generation == generation, mono >= cached.mono, mono - cached.mono < 10_000 {
            done(cached.result); return
        }
        if pending[key] != nil { pending[key]?.append(done); return }
        pending[key] = [done]
        // Completed charges independently check the ride-based charge (read here, on the main thread).
        let gauge = model.charges.snapshot?.gaugeCharge[profile]
        let charging = gauge.map { BatteryCapacityEstimate.ChargeEvidence(ah: $0.ah, points: $0.points, sessions: $0.sessions) }
        let wall = nowWall()
        let directory = rides.root.appendingPathComponent("rides", isDirectory: true)
        // Worded here, on the main thread, for the range queue's failure.
        let unreadable = TextCatalog.string("ios_dashboard_capacity_rides_unreadable")
        analyses += 1
        // The recording's snapshot on its own queue, then the folder on the range queue.
        rides.queue.async { [weak rides] in
            guard let rides else { return }
            let active = rides.library?.activeCapacityRide
            rides.rangeQueue.async { [weak self] in
                let result: BatteryCapacityEstimate.Result
                do {
                    let input = try RideLibrary.capacityRides(directory: directory, active: active, profile: profile,
                                                              sinceWallMs: wall - Int64(days) * 86_400_000)
                    result = BatteryCapacityEstimate.calculate(profileId: profile, rides: input, advertisedWh: reference, now: wall,
                                                               windowDays: days, charging: charging)
                } catch {
                    result = BatteryCapacityEstimate.unavailable(profileId: profile, advertisedWh: reference, windowDays: days,
                                                                 reason: unreadable, now: wall)
                }
                DispatchQueue.main.async { self?.finished(key, days, reference, generation, result) }
            }
        }
    }

    private func finished(_ key: String, _ days: Int, _ reference: Double?, _ generation: Int,
                          _ result: BatteryCapacityEstimate.Result) {
        let callbacks = pending.removeValue(forKey: key) ?? []
        guard model != nil else { return }
        let current = self.generation
        // Anything changed while it ran (the rides, a ride starting, the simulation starting or ending): every caller asks
        // again, so an answer read for an earlier state (another scooter, real rides during the simulation) never
        // reaches them (#780 r2).
        if generation != current {
            for done in callbacks { request(advertisedWh: reference, windowDays: days, done) }
            return
        }
        if cache[key] == nil { cacheOrder.append(key) }
        cache[key] = Cached(mono: nowMono(), generation: current, result: result)
        while cacheOrder.count > 16 { cache[cacheOrder.removeFirst()] = nil }
        for done in callbacks { done(result) }
    }

    /// invalidateCapacityEstimate: every kept answer goes, and one running is asked again.
    func invalidate() {
        cache.removeAll()
        cacheOrder.removeAll()
        epoch &+= 1
    }
}
