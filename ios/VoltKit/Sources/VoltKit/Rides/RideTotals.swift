// Port of RideTotals.java: riding totals for the Ride page (2.0.7): distance, ride count and riding time for today, the
// last three calendar days, this week and this month, each from a local midnight in the phone's time zone. A ride counts
// by its start time; days are counted on the calendar, so a daylight-saving change day is one day like any other.
import Foundation

public enum RideTotals {
    public static let today = 0, threeDays = 1, week = 2, month = 3, periods = 4

    /// What a total needs from one saved ride.
    public struct Ride: Equatable, Sendable {
        public let startWallMs: Int64
        /// Nil when the ride's distance was not measured.
        public let km: Double?
        public let elapsedMs: Int64
        public init(startWallMs: Int64, km: Double?, elapsedMs: Int64) { self.startWallMs = startWallMs; self.km = km; self.elapsedMs = elapsedMs }
    }

    /// One period's sums.
    public struct Period: Equatable, Sendable {
        public var rides = 0
        public var km = 0.0
        public var elapsedMs: Int64 = 0
        /// How many of its rides have a measured distance.
        public var measured = 0
    }

    /// How a period's distance reads.
    public enum Distance: String, Sendable { case NO_RIDES, UNMEASURED, PARTIAL, MEASURED }
    public static func distance(_ p: Period) -> Distance {
        if p.rides == 0 { return .NO_RIDES }
        if p.measured == 0 { return .UNMEASURED }
        return p.measured < p.rides ? .PARTIAL : .MEASURED
    }

    /// The first day of the week from a locale's "fw" keyword (sun ... sat), as Calendar's weekday numbers (1 = Sunday,
    /// the same in Java and Foundation); `fallback` (the locale's own convention, Calendar.firstWeekday) otherwise.
    public static func firstDayOfWeek(fw: String?, fallback: Int) -> Int {
        switch fw {
        case "sun": return 1
        case "mon": return 2
        case "tue": return 3
        case "wed": return 4
        case "thu": return 5
        case "fri": return 6
        case "sat": return 7
        default: return fallback
        }
    }

    /// Each period's start, a local midnight, at today, threeDays, week and month; and at `periods` the end of today.
    public static func bounds(now: Int64, zone: TimeZone, firstDayOfWeek: Int) -> [Int64] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let midnight = javaMidnight(calendar, calendar.startOfDay(for: Date(timeIntervalSince1970: Double(now) / 1000)))
        let day = calendar.dateComponents([.year, .month, .day, .weekday], from: midnight)
        func shifted(_ days: Int) -> Int64 {
            // Noon of the day that many calendar days away, then its first moment (a day with no 00:00 starts later).
            var target = DateComponents(year: day.year, month: day.month, day: day.day! + days, hour: 12)
            target.calendar = calendar
            let noon = calendar.date(from: target)!
            return millis(javaMidnight(calendar, calendar.startOfDay(for: noon)))
        }
        var result = [Int64](repeating: 0, count: periods + 1)
        result[today] = millis(midnight)
        result[threeDays] = shifted(-2)
        let back = (day.weekday! - firstDayOfWeek + 7) % 7
        result[week] = shifted(-back)
        result[month] = shifted(1 - day.day!)
        result[periods] = shifted(1)
        return result
    }

    /// Java's Calendar takes a local time that happens twice (clocks set back at midnight, as in Cuba) in standard time,
    /// the later of the two; Foundation's startOfDay is the first. A day whose midnight doesn't exist starts at its first
    /// moment in both.
    private static func javaMidnight(_ calendar: Calendar, _ start: Date) -> Date {
        let zone = calendar.timeZone, offset = zone.secondsFromGMT(for: start)
        for hours in [1, 2, 3, 6] {
            let later = start.addingTimeInterval(Double(offset - zone.secondsFromGMT(for: start.addingTimeInterval(Double(hours) * 3600))))
            guard later > start else { continue }
            let local = calendar.dateComponents([.hour, .minute, .second, .nanosecond], from: later)
            if local.hour == 0 && local.minute == 0 && local.second == 0 && local.nanosecond == 0 { return later }
        }
        return start
    }

    private static func millis(_ date: Date) -> Int64 { Int64((date.timeIntervalSince1970 * 1000).rounded()) }

    /// The four periods' sums over these saved rides.
    public static func of(_ rides: [Ride], now: Int64, zone: TimeZone, firstDayOfWeek: Int) -> [Period] {
        let bounds = bounds(now: now, zone: zone, firstDayOfWeek: firstDayOfWeek)
        var result = [Period](repeating: Period(), count: periods)
        for ride in rides where ride.startWallMs < bounds[periods] {
            for i in 0..<periods where ride.startWallMs >= bounds[i] {
                result[i].rides += 1
                result[i].elapsedMs += Swift.max(0, ride.elapsedMs)
                if let km = ride.km, km.isFinite { result[i].km += RideJava.max(0, km); result[i].measured += 1 }
            }
        }
        return result
    }

    /// The saved rides among the summaries, as the Rides list shows them; the ride being recorded is left out, and so are
    /// the iPhone's simulated rides (RideStore.simulationScooterId: listed, but no ride of the rider's).
    public static func saved(_ summaries: [RideStore.Summary]) -> [Ride] {
        summaries.filter { !$0.active && !RideStore.simulated($0.scooterId) }.map { Ride(startWallMs: $0.startWallMs, km: $0.distanceKm, elapsedMs: $0.shownElapsedMs) }
    }
}
