// Port of SunTimes.java: sunrise and sunset (NOAA's solar position, the standard 90.833° zenith) and the nights between
// the sun's horizon crossings. Pure arithmetic and trigonometry: a value that passes through sin, cos, tan, asin or
// acos may differ in its last bit between the JDK and this platform's libm, so the parity cases compare instants
// (whole milliseconds, found by a 1 s bisection) and say where they allow a difference.
import Foundation

public enum SunTimes {
    public struct Day: Sendable, Equatable {
        public enum Kind: String, Sendable { case NORMAL, ALWAYS_DAY, ALWAYS_NIGHT }
        public let kind: Kind
        public let riseMs, setMs: Int64
    }

    static let ZENITH = 90.833
    static let MINUTE: Int64 = 60_000, DAY: Int64 = 86_400_000
    /// Java's Math.toRadians and Math.toDegrees constants.
    static let DEGREES_TO_RADIANS = 0.017453292519943295, RADIANS_TO_DEGREES = 57.29577951308232
    static func toRadians(_ d: Double) -> Double { d * DEGREES_TO_RADIANS }
    static func toDegrees(_ r: Double) -> Double { r * RADIANS_TO_DEGREES }

    /// Sunrise and sunset on a local date (days since 1970-01-01) in a zone, or a polar day or night.
    public static func day(_ epochDay: Int64, _ zone: TimeZone, _ latitude: Double, _ longitude: Double) -> Day {
        let start = RidingTime.startOfDay(epochDay, zone), end = RidingTime.startOfDay(epochDay + 1, zone)
        let middle = start + (end - start) / 2
        var utcDay = JavaMath.floorDiv(middle, DAY) * DAY
        let noon = utcDay + RidingValues.round((720 - 4 * longitude) * Double(MINUTE))
        if noon - middle > DAY / 2 { utcDay -= DAY } else if middle - noon > DAY / 2 { utcDay += DAY }
        let julianDay = Double(utcDay) / Double(DAY) + 2440587.5
        let rise = event(true, julianDay, latitude, longitude), set = event(false, julianDay, latitude, longitude)
        guard let rise, let set else {
            let t = century(julianDay + 0.5 - longitude / 360)
            let up = altitudeAtNoon(t, latitude) > 0
            return Day(kind: up ? .ALWAYS_DAY : .ALWAYS_NIGHT, riseMs: -1, setMs: -1)
        }
        return Day(kind: .NORMAL, riseMs: utcDay + RidingValues.round(rise * Double(MINUTE)), setMs: utcDay + RidingValues.round(set * Double(MINUTE)))
    }

    /// The sun's altitude, degrees, at an instant and place.
    public static func altitude(_ epochMs: Int64, _ latitude: Double, _ longitude: Double) -> Double {
        let t = century(Double(epochMs) / Double(DAY) + 2440587.5)
        let declination = declination(t)
        let utcMinutes = Double(JavaMath.floorMod(epochMs, DAY)) / Double(MINUTE)
        let hour = toRadians((utcMinutes + equationOfTime(t) + 4 * longitude) / 4 - 180)
        let lat = toRadians(latitude)
        let a = sin(lat) * sin(declination), b = cos(lat) * cos(declination) * cos(hour)
        return toDegrees(asin(a + b))
    }

    public static let HORIZON = 90 - ZENITH
    public static let STEP_MS: Int64 = 5 * MINUTE

    /// The spans [from, to) of [fromMs, toMs) with the sun below the horizon, each end found to within a second.
    public static func nights(_ fromMs: Int64, _ toMs: Int64, _ latitude: Double, _ longitude: Double) -> [[Int64]] {
        var spans: [[Int64]] = []
        var at = fromMs
        var below = altitude(at, latitude, longitude) < HORIZON
        var start: Int64 = below ? fromMs : -1
        while at < toMs {
            let next = Swift.min(toMs, at + STEP_MS)
            let nowBelow = altitude(next, latitude, longitude) < HORIZON
            if nowBelow != below {
                var lo = at, hi = next
                while hi - lo > 1000 {
                    let mid = lo + (hi - lo) / 2
                    if (altitude(mid, latitude, longitude) < HORIZON) == below { lo = mid } else { hi = mid }
                }
                if nowBelow { start = hi } else { spans.append([start, hi]); start = -1 }
                below = nowBelow
            }
            at = next
        }
        if below { spans.append([start, toMs]) }
        return spans
    }

    static func event(_ rise: Bool, _ julianDay: Double, _ latitude: Double, _ longitude: Double) -> Double? {
        guard let minutes = minutes(rise, century(julianDay + 0.5 - longitude / 360), latitude, longitude) else { return nil }
        let refined = self.minutes(rise, century(julianDay + minutes / 1440), latitude, longitude)
        return refined ?? minutes
    }

    static func minutes(_ rise: Bool, _ t: Double, _ latitude: Double, _ longitude: Double) -> Double? {
        let declination = declination(t)
        let first = cos(toRadians(ZENITH)) / (cos(toRadians(latitude)) * cos(declination))
        let cosHour = first - tan(toRadians(latitude)) * tan(declination)
        if cosHour > 1 || cosHour < -1 { return nil }
        let hour = toDegrees(acos(cosHour))
        let noon = 720 - 4 * longitude - equationOfTime(t)
        return rise ? noon - 4 * hour : noon + 4 * hour
    }

    static func altitudeAtNoon(_ t: Double, _ latitude: Double) -> Double { 90 - Swift.abs(latitude - toDegrees(declination(t))) }
    static func century(_ julianDay: Double) -> Double { (julianDay - 2451545.0) / 36525.0 }

    static func meanLongitude(_ t: Double) -> Double {
        let l = (280.46646 + t * (36000.76983 + t * 0.0003032)).truncatingRemainder(dividingBy: 360)
        return l < 0 ? l + 360 : l
    }
    static func meanAnomaly(_ t: Double) -> Double { 357.52911 + t * (35999.05029 - 0.0001537 * t) }
    static func eccentricity(_ t: Double) -> Double { 0.016708634 - t * (0.000042037 + 0.0000001267 * t) }
    static func omega(_ t: Double) -> Double { toRadians(125.04 - 1934.136 * t) }

    static func obliquity(_ t: Double) -> Double {
        let inner: Double = 21.448 - t * (46.815 + t * (0.00059 - t * 0.001813))
        let mean: Double = 23 + (26 + inner / 60) / 60
        return toRadians(mean + 0.00256 * cos(omega(t)))
    }

    static func declination(_ t: Double) -> Double {
        let m = toRadians(meanAnomaly(t))
        let c1: Double = sin(m) * (1.914602 - t * (0.004817 + 0.000014 * t))
        let c2: Double = sin(2 * m) * (0.019993 - 0.000101 * t)
        let c3: Double = sin(3 * m) * 0.000289
        let center = c1 + c2 + c3
        let apparent = toRadians(meanLongitude(t) + center - 0.00569 - 0.00478 * sin(omega(t)))
        return asin(sin(obliquity(t)) * sin(apparent))
    }

    static func equationOfTime(_ t: Double) -> Double {
        let e = eccentricity(t), l = toRadians(meanLongitude(t)), m = toRadians(meanAnomaly(t))
        var y = tan(obliquity(t) / 2); y *= y
        let v1: Double = y * sin(2 * l) - 2 * e * sin(m)
        let v2: Double = 4 * e * y * sin(m) * cos(2 * l)
        let v3: Double = 0.5 * y * y * sin(4 * l)
        let v4: Double = 1.25 * e * e * sin(2 * m)
        let value = v1 + v2 - v3 - v4
        return 4 * toDegrees(value)
    }
}

/// java.time's local dates and LocalDateTime.atZone as night's schedule uses them, from Foundation's zone offsets
/// (ChargeScheduleClock): the earlier offset in a repeated hour, and a wall time in a gap moved later by the gap.
enum RidingTime {
    /// LocalDateTime(local ms since the local epoch).atZone(zone).toInstant().toEpochMilli().
    static func instant(_ wall: Int64, _ zone: TimeZone) -> Int64 {
        let offsets = ChargeScheduleClock.validOffsets(zone, wall)
        return offsets.isEmpty ? ChargeScheduleClock.gapInstant(zone, wall) : wall - offsets[0]
    }
    /// LocalDate.atStartOfDay(zone).
    static func startOfDay(_ epochDay: Int64, _ zone: TimeZone) -> Int64 { instant(epochDay * 86_400_000, zone) }
    /// Instant.ofEpochMilli(ms).atZone(zone).toLocalDate().toEpochDay().
    static func epochDay(_ ms: Int64, _ zone: TimeZone) -> Int64 { ChargeScheduleClock.epochDay(zone, ms) }
}
