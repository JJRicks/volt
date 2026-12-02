// Port of UsableCapacity.java (usable-capacity-v1): the charge a scooter's battery gauge takes per percent below
// BULK_LIMIT, learned from its own charge recordings. The per-recording steps come from storage (not ported); combine
// takes their totals.
import Foundation

public enum UsableCapacity {
    public static let BULK_LIMIT = 80.0
    public static let MIN_LEVELS = 10
    public static let AGREEMENT = 0.05
    public static let MIN_SHARE = 0.8, DEAD_BAND = 0.97

    /// What the recordings say: ampere-hours per 100 gauge points, from how many recordings, and whether only one.
    /// Tagged with the scooter profile whose recordings taught it (Android keys it by profile in its snapshot,
    /// usableCapacity.get(activeProfileId())), so another battery's capacity is never used: ChargeEstimator checks
    /// the tag against its own profile, as it does for learned curves.
    public struct Learned: Equatable, Sendable {
        public let profile: String
        public let ahPer100: Double
        public let recordings: Int
        public let provisional: Bool
        public init(profile: String, ahPer100: Double, recordings: Int, provisional: Bool) {
            self.profile = profile; self.ahPer100 = ahPer100; self.recordings = recordings; self.provisional = provisional
        }
    }

    /// Each recording's (ampere-hours, steps) below BULK_LIMIT, all from one profile's recordings. Nil when none counts,
    /// or two or more count and none agree.
    public static func combine(_ recordings: [[Double]?]?, profile: String) -> Learned? {
        var values: [Double] = []
        for r in recordings ?? [] {
            if let r, r.count >= 2, r[1] >= Double(MIN_LEVELS), r[0].isFinite, r[0] > 0 { values.append(r[0] / r[1] * 100) }
        }
        if values.isEmpty { return nil }
        if values.count == 1 { return Learned(profile: profile, ahPer100: values[0], recordings: 1, provisional: true) }
        if values.count == 2 {
            let a = values[0], b = values[1]
            return abs(a - b) <= chMin(a, b) * AGREEMENT ? Learned(profile: profile, ahPer100: (a + b) / 2, recordings: 2, provisional: false) : nil
        }
        let median = Self.median(values)
        var sum = 0.0, agreeing = 0
        for value in values where abs(value - median) <= median * AGREEMENT { sum += value; agreeing += 1 }
        return agreeing >= 2 ? Learned(profile: profile, ahPer100: sum / Double(agreeing), recordings: agreeing, provisional: false) : nil
    }

    static func median(_ values: [Double]) -> Double {
        let sorted = values.sorted()
        let middle = sorted.count / 2
        return sorted.count % 2 == 1 ? sorted[middle] : (sorted[middle - 1] + sorted[middle]) / 2
    }

    /// The ampere-hours per 100 gauge points to use below BULK_LIMIT, or nil (use the rated capacity).
    public static func usable(_ learned: Learned?, _ ratedAh: Double) -> Double? {
        guard let learned, ratedAh.isFinite, ratedAh > 0, learned.ahPer100.isFinite else { return nil }
        if learned.ahPer100 >= ratedAh * DEAD_BAND { return nil }
        return chMax(ratedAh * MIN_SHARE, learned.ahPer100)
    }

    /// Minutes from soc to target at amps: below BULK_LIMIT at usableAh per 100 gauge points, above it at ratedAh.
    public static func minutes(_ soc: Double, _ target: Double, _ amps: Double, _ usableAh: Double, _ ratedAh: Double) -> Double? {
        if !(amps > 0) || !soc.isFinite || !target.isFinite { return nil }
        let bulk = chMax(0, chMin(target, BULK_LIMIT) - soc), rest = chMax(0, target - chMax(soc, BULK_LIMIT))
        let result = (bulk * usableAh + rest * ratedAh) / 100 / amps * 60
        return result.isFinite && result >= 0 ? result : nil
    }
}
