// Ports of RangeSource.java (where Home's range figure comes from) and RangeFollowPolicy.java (which firmware range
// model to select; never invents or rescales a reported distance).

public enum RangeSource {
    /// The stored values.
    public static let scooter = "scooter", learned = "learned"

    /// The preference that holds a scooter's choice.
    public static func key(_ profileId: String) -> String { "range_source_" + profileId }

    /// Whether a scooter (its id; "" for none) shows Volt's learned range: only a stored "learned" says so.
    public static func learned(profileId: String?, stored: String?) -> Bool {
        guard let profileId, !profileId.isEmpty else { return false }
        return stored == learned
    }

    /// The learned figure (km) shown in place of the scooter's own remaining range, or nil to keep the scooter's.
    public static func learnedKm(learned: Bool, simulating: Bool, batteryPercent: Double?, learnedKm: Double?) -> Double? {
        guard learned, !simulating, batteryPercent != nil, let learnedKm, learnedKm.isFinite else { return nil }
        return learnedKm
    }
}

public final class RangeFollowPolicy {
    private var attempted: [String: String] = [:]
    private static let simulationPrefix = "simulation:"

    public init() {}

    /// UT5 MAX uses 2=Eco, 3=Sport and 11=Walk. Some firmware only offers D/S.
    public static func target(pid: Int, ridingMode: Double?, offered: [Int]?) -> Int? {
        guard pid == 2538, let ridingMode, ridingMode.isFinite else { return nil }
        let offers = offered ?? []
        if ridingMode == 3 { return offers.contains(3) ? 3 : nil }
        if ridingMode == 2 || ridingMode == 11 {
            if offers.contains(4) { return 4 }
            if offers.contains(2) { return 2 }
        }
        return nil
    }

    /// At most one attempt per profile/mode, including reconnects after an unconfirmed write.
    public func next(profile: String?, pid: Int, mode: Double?, offered: [Int]?, current: Int?,
                     connected: Bool, ready: Bool, busy: Bool, fresh: Bool, enabled: Bool) -> Int? {
        if !enabled { if let profile { attempted[profile] = nil }; return nil }
        // A mutation timeout can itself reconnect BLE. Forgetting here would retry forever.
        if !connected { return nil }
        guard ready, !busy, fresh, let profile, !profile.isEmpty, let current else { return nil }
        guard let target = Self.target(pid: pid, ridingMode: mode, offered: offered) else { return nil }
        let key = Self.javaString(mode) + ":" + String(target)
        if target == current { attempted[profile] = key; return nil }
        if attempted[profile] == key { return nil }
        attempted[profile] = key
        return target
    }

    public func reset() { attempted.removeAll() }
    /// iPhone only (#878 r1): a try cancelled before its frame left the phone (the scooter started moving, or the rider's
    /// lock tap went first) reached nothing, so it doesn't count: the next parked look may try again.
    public func forgetUnsent(profile: String) { attempted[profile] = nil }
    /// The key the developer simulator's attempts are kept under, apart from the real scooter's own.
    public static func simulationKey(_ profile: String) -> String { simulationPrefix + profile }
    /// Forgets the simulator's attempts only.
    public func forgetSimulation() { attempted = attempted.filter { !$0.key.hasPrefix(Self.simulationPrefix) } }

    /// String.valueOf(Double) for the attempt key: only equality matters, so any one-to-one spelling works.
    private static func javaString(_ mode: Double?) -> String { mode.map { "\($0.bitPattern)" } ?? "null" }
}
