// Ports of RideAverages.java (a finished ride's average speed, as every page shows it) and RideTotalsLadder.java (the
// riding totals tiles' narrow-label ladder).

public enum RideAverages {
    /// The ride's average speed in km/h, or nil when nothing measured gives one: the saved average, then the saved moving
    /// average, then the measured distance over the moving time, else over the shown time.
    public static func speedKmh(stored: Double?, movingStored: Double?, distanceKm: Double?, movingMs: Int64, shownElapsedMs: Int64) -> Double? {
        if let stored, usable(stored) { return stored }
        if let movingStored, usable(movingStored) { return movingStored }
        guard let distanceKm, distanceKm.isFinite, distanceKm > 0 else { return nil }
        let time = movingMs > 0 ? movingMs : shownElapsedMs
        return time > 0 ? distanceKm * 3_600_000 / Double(time) : nil
    }

    /// A saved ride's average speed, with the distance and Ride time its pages show.
    public static func speedKmh(_ ride: RideStore.Summary) -> Double? {
        speedKmh(stored: ride.averageSpeedKmh, movingStored: ride.movingAverageSpeedKmh, distanceKm: ride.distanceKm,
                 movingMs: ride.movingMs, shownElapsedMs: ride.shownElapsedMs)
    }

    private static func usable(_ value: Double) -> Bool { value.isFinite && value >= 0 }
}

public enum RideTotalsLadder {
    /// A rung: {columns, short labels, ride count and time on two lines, miles above kilometres}.
    public static let columns = 0, shortLabels = 1, twoLines = 2, stacked = 3
    public static let rungs: [[Int]] = [[4, 0, 0, 0], [4, 1, 1, 0], [2, 0, 0, 0], [2, 0, 1, 0], [2, 0, 0, 1], [2, 0, 1, 1], [2, 1, 1, 1],
                                        [1, 0, 0, 0], [1, 0, 1, 0], [1, 0, 0, 1], [1, 0, 1, 1]]

    public struct Choice: Equatable, Sendable {
        public let rung: Int
        /// No rung fitted: the tiles' text wraps between words instead of being cut.
        public let wrap: Bool
        public var layout: [Int] { RideTotalsLadder.rungs[rung] }
    }

    /// The first rung that fits (`fits` gets the rung's index). One unit never gets the stacked rungs; with none fitting,
    /// the last rung this rider can have, wrapping.
    public static func choose(dual: Bool, fits: (Int) -> Bool) -> Choice {
        var last = 0
        for i in rungs.indices {
            if rungs[i][stacked] == 1 && !dual { continue }
            if fits(i) { return Choice(rung: i, wrap: false) }
            last = i
        }
        return Choice(rung: last, wrap: true)
    }
}
