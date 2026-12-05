// Range source on the iPhone (ScooterService.usesLearnedRange / useLearnedRange / dashboardReadings, RangeSource): each
// saved scooter's choice between the scooter's own remaining range and Volt's, learned from its recorded rides, under
// Android's key (range_source_<id>, backed up with the scooter's preferences). With Learned, every glanceable range that
// takes the connection's readings (Home's battery card, Battery & charging's summary, the recording moment) shows the
// learned figure at the current battery reading, falling back to the scooter's own as RangeSource.learnedKm does.
// A local choice: nothing here writes to the scooter. (Follow riding mode's writes are RangeFollowHub's.)

import Foundation
import ObjectiveC
import VoltKit

extension AppModel {
    private static var learnedRangeKey: UInt8 = 0

    /// The learned estimate Home uses, per scooter, with the ride generation it was read at (ScooterService.rangeCache);
    /// and the scooters whose estimate is being read (rangePending).
    private final class LearnedRangeCache {
        /// Each scooter's last answer with the ride generation its replay read and the day it was read on.
        var results: [String: (generation: Int, day: Int64, result: LearnedRangeEstimate.Result?)] = [:]
        var pending: Set<String> = []
    }

    private var learnedRangeCache: LearnedRangeCache {
        if let c = objc_getAssociatedObject(self, &AppModel.learnedRangeKey) as? LearnedRangeCache { return c }
        let c = LearnedRangeCache()
        objc_setAssociatedObject(self, &AppModel.learnedRangeKey, c, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        return c
    }

    /// ScooterService.usesLearnedRange: the active scooter's stored choice is Learned (false for none).
    var usesLearnedRange: Bool {
        guard let id = activeScooter?.id.uuidString else { return false }
        return RangeSource.learned(profileId: id, stored: settings.string(forKey: RangeSource.key(id)))
    }

    /// ScooterService.useLearnedRange: stores the active scooter's choice, and Home's readings follow at once.
    func useLearnedRange(_ learned: Bool) {
        guard let id = activeScooter?.id.uuidString else { return }
        objectWillChange.send()
        settings.set(learned ? RangeSource.learned : RangeSource.scooter, forKey: RangeSource.key(id))
        connection?.refresh()
    }

    /// ScooterService.followsRidingMode: the range_follow_mode_<id> preference (on unless turned off).
    var followsRidingMode: Bool {
        guard let id = activeScooter?.id.uuidString, let pref = PrefsRegistry.App.rangeFollowMode(id) else { return true }
        return Prefs(UserDefaultsPrefStorage(settings)).get(pref) ?? true
    }

    /// ScooterService.followRidingMode: stores the choice, forgets what the follower tried (RangeFollowPolicy.reset) and
    /// lets it look at once (changed()): on, a parked UT5 MAX's range estimate follows its drive mode (RangeFollowHub).
    func followRidingMode(_ on: Bool) {
        guard let id = activeScooter?.id.uuidString, let pref = PrefsRegistry.App.rangeFollowMode(id) else { return }
        _ = Prefs(UserDefaultsPrefStorage(settings)).set(pref, on)
        rangeFollow.choiceChanged()
    }

    /// Whether "Volt's estimate" has been explained once (MainActivity's range_learned_intro_seen).
    var rangeIntroSeen: Bool {
        get { Prefs(UserDefaultsPrefStorage(settings)).get(PrefsRegistry.App.rangeLearnedIntroSeen) ?? false }
        set { _ = Prefs(UserDefaultsPrefStorage(settings)).set(PrefsRegistry.App.rangeLearnedIntroSeen, newValue) }
    }

    /// ScooterService.requestLearnedRangeEstimate for the active scooter: Android's sample-data answer in simulation
    /// or with no scooter; otherwise RideController's replay of its rides (nil from it: the rides couldn't be read).
    func requestLearnedRange(fresh: Bool = false, _ done: @escaping (LearnedRangeEstimate.Result) -> Void) {
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        guard let id = activeScooter?.id.uuidString, connection?.isSimulated != true else {
            let why = connection?.isSimulated == true ? RangeSourceSheet.reasonSimulation : RangeSourceSheet.reasonNoScooter
            done(LearnedRangeEstimate.unavailable(profile: activeScooter?.id.uuidString, reason: why, now: now))
            return
        }
        let day = RideController.rangeDay(rides.wallClock())
        rides.learnedRange(profile: id, fresh: fresh) { [weak self] result, generation in
            let answer = result ?? LearnedRangeEstimate.unavailable(profile: id, reason: RangeSourceSheet.reasonUnreadable, now: now)
            // Kept under the generation its replay read, never a newer one (#750 r1 F02).
            self?.learnedRangeCache.results[id] = (generation, day, answer)
            done(answer)
        }
    }

    /// What a ride ending or a restore changes: the estimate is read again (ScooterService.learnedRangeRevision).
    var learnedRangeRevision: Int { rides.rangeGeneration }

    /// The connection's learned range (ScooterConnection.learnedRangeKm) for a real scooter: RangeSource.learnedKm with
    /// the estimate at this battery reading, reading the estimate when it's missing or old and refreshing the readings
    /// when it arrives. A failed read is kept until the rides change, so Home doesn't retry on every report.
    func wireLearnedRange(_ c: ScooterConnection, _ id: UUID) {
        let profile = id.uuidString
        c.learnedRangeKm = { [weak self, weak c] percent in
            guard let self else { return nil }
            let stored = self.settings.string(forKey: RangeSource.key(profile))
            let learned = RangeSource.learned(profileId: profile, stored: stored)
            guard learned else { return nil }
            let cache = self.learnedRangeCache
            // Good for the rides it read and the day it was read on (Android recomputes daily; #750 r1 F03).
            let day = RideController.rangeDay(self.rides.wallClock())
            let cached = cache.results[profile].flatMap { $0.generation == self.rides.rangeGeneration && $0.day == day ? $0.result : nil }
            if cached == nil, !cache.pending.contains(profile) {
                cache.pending.insert(profile)
                self.rides.learnedRange(profile: profile) { [weak self, weak c] result, generation in
                    guard let self else { return }
                    let now = Int64(Date().timeIntervalSince1970 * 1000)
                    let answer = result ?? LearnedRangeEstimate.unavailable(profile: profile, reason: RangeSourceSheet.reasonUnreadable, now: now)
                    self.learnedRangeCache.results[profile] = (generation, day, answer)
                    self.learnedRangeCache.pending.remove(profile)
                    // Never inside the refresh that asked (a cached estimate answers at once).
                    DispatchQueue.main.async { c?.refresh() }
                }
            }
            return RangeSource.learnedKm(learned: learned, simulating: c?.isSimulated ?? false, batteryPercent: percent,
                                         learnedKm: cached?.remainingKm(percent))
        }
    }
}
