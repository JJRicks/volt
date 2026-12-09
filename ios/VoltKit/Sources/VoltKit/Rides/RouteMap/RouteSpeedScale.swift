// RouteSpeedScale.java, line for line: the speed route colours for one ride, and the power ramp's top. Speeds stay in
// km/h; only labels convert to the rider's units, so changing units never changes a colour.
//
// Source: scooter speed when it covers at least half the drawn points, or as many points as GPS does; otherwise GPS
// speed, for the whole ride. Scale: 0 to the 95th percentile of moving points, capped at the upper quartile plus three
// interquartile ranges when they spread, rounded up to a 5 km/h step with at least 10 km/h of span. ios/Parity/
// route-map-v1.json holds the Java's answers (tests/ParityExportRouteMap.java).

import Foundation

public struct RouteSpeedScale: Sendable {
    public static let SCOOTER = "scooter", GPS = "GPS"
    public static let STEP_KMH = 5.0, MIN_TOP_KMH = 10.0, MAX_TOP_KMH = 120.0
    public static let STEP_W = 500.0, MIN_TOP_W = 1000.0, MAX_TOP_W = 20000.0
    /// The blue → yellow sequential ramp route power, speed and elevation share (ARGB); grey marks missing data.
    public static let LOW: UInt32 = 0xff23499b, HIGH: UInt32 = 0xffffd246, NO_DATA: UInt32 = 0xff808080

    /// "scooter", "GPS", or nil when the ride has no usable speed at all.
    public let source: String?
    public let topKmh: Double
    let values: [Double?]

    /// RouteSpeedScale.of(List<Point>): GPS speed (m/s × 3.6) and scooter speed per drawn point.
    public static func of(_ points: [PhoneTrack.Point]) -> RouteSpeedScale {
        let gps: [Double?] = points.map { p in p.speedMps.map { $0 * 3.6 } }
        let scooter: [Double?] = points.map { $0.scooterSpeedKmh }
        return of(gps: gps, scooter: scooter)
    }

    /// Parallel per-point arrays in km/h; nil entries are unmeasured.
    public static func of(gps: [Double?], scooter: [Double?]) -> RouteSpeedScale {
        let n = gps.count
        let gpsCount = count(gps), scooterCount = count(scooter)
        let scooterWins = scooterCount > 0 && (2 * scooterCount >= n || scooterCount >= gpsCount)
        let source: String? = scooterWins ? SCOOTER : gpsCount > 0 ? GPS : nil
        var chosen = [Double?](repeating: nil, count: n)
        if let source {
            let from = source == SCOOTER ? scooter : gps
            for i in 0..<n {
                let v: Double? = i < from.count ? from[i] : nil
                chosen[i] = usable(v) ? RideJava.max(0, v!) : nil
            }
        }
        return RouteSpeedScale(source: source, topKmh: top(chosen, STEP_KMH, MIN_TOP_KMH, MAX_TOP_KMH), values: chosen)
    }

    /// The chosen source's speed at drawn point index, or nil when that point lacks it.
    public func kmh(_ index: Int) -> Double? { index < 0 || index >= values.count ? nil : values[index] }

    /// Position on the ramp, clipped to 0...1.
    public func fraction(_ kmh: Double) -> Double { RideJava.max(0, RideJava.min(1, kmh / topKmh)) }

    public func color(_ kmh: Double?) -> UInt32 {
        guard let kmh, Self.usable(kmh) else { return Self.NO_DATA }
        return Self.blend(Self.LOW, Self.HIGH, fraction(kmh))
    }

    public func color(index: Int) -> UInt32 { color(kmh(index)) }

    /// "Speed · scooter" / "Speed · GPS" / "Speed".
    public var title: String {
        guard let source else { return TextCatalog.string("units_route_speed_title") }
        return TextCatalog.string("units_route_speed_title_source", Self.sourceLabel(source))
    }

    /// The display label of a speed source id: the English id stays what code compares.
    public static func sourceLabel(_ source: String) -> String {
        source == SCOOTER ? TextCatalog.string("units_route_source_scooter")
            : source == GPS ? TextCatalog.string("units_route_source_gps") : source
    }

    /// The label for a canonical km/h value; units are "mi", "km" or "dual".
    public static func label(_ kmh: Double, units: String) -> String {
        let metric = UnitWords.quantity(Fmt.decimal(.us, kmh, 0), UnitWords.kmh)
        let imperial = UnitWords.quantity(Fmt.decimal(.us, kmh / RideStore.kmPerMile, 0), UnitWords.mph)
        return units == "km" ? metric : units == "dual" ? UnitWords.dual(imperial, metric) : imperial
    }

    /// RouteSpeedScale.blend: each channel a fraction (clipped to 0...1) of the way from a to b, truncated; opaque.
    public static func blend(_ a: UInt32, _ b: UInt32, _ fraction: Double) -> UInt32 {
        let f: Double = RideJava.max(0, RideJava.min(1, fraction))
        let r = channel(a >> 16, b >> 16, f), g = channel(a >> 8, b >> 8, f), bl = channel(a, b, f)
        return 0xff000000 | r << 16 | g << 8 | bl
    }

    private static func channel(_ a: UInt32, _ b: UInt32, _ f: Double) -> UInt32 {
        let x = Int(a & 0xff), y = Int(b & 0xff)
        let value: Double = Double(x) + Double(y - x) * f
        return UInt32(RideJava.intCast(value))
    }

    static func usable(_ v: Double?) -> Bool { guard let v else { return false }; return v.isFinite }

    private static func count(_ values: [Double?]) -> Int { values.reduce(0) { usable($1) ? $0 + 1 : $0 } }

    /// The top of the route power ramp for one ride: the same robust 95th percentile of power magnitude (braking
    /// included), rounded up to 500 W with at least 1,000 W.
    public static func powerTopWatts(_ points: [PhoneTrack.Point]) -> Double { powerTopWatts(watts: points.map { $0.powerW }) }

    public static func powerTopWatts(watts: [Double?]) -> Double {
        let magnitudes: [Double?] = watts.map { usable($0) ? abs($0!) : nil }
        return top(magnitudes, STEP_W, MIN_TOP_W, MAX_TOP_W)
    }

    /// "3,500 W".
    public static func wattsLabel(_ watts: Double) -> String { UnitWords.quantity(RouteMapText.grouped(watts, 0), TextCatalog.string("units_watt")) }

    static func top(_ values: [Double?], _ step: Double, _ minimum: Double, _ maximum: Double) -> Double {
        var sorted: [Double] = []
        for v in values { if let v, v > 0 { sorted.append(v) } }
        if sorted.isEmpty { return minimum }
        sorted.sort()
        let q1 = percentile(sorted, 0.25), q3 = percentile(sorted, 0.75), p95 = percentile(sorted, 0.95)
        // Identical quartiles (a held governor limit) would cap at q3 and clip every faster point.
        let spread: Double = q3 + 3 * (q3 - q1)
        let robust: Double = q3 > q1 ? RideJava.min(p95, spread) : p95
        var top: Double = (robust / step).rounded(.up) * step
        // A constant value sits just below the top instead of on the clipped end.
        if top <= robust { top += step }
        return RideJava.max(minimum, RideJava.min(maximum, top))
    }

    private static func percentile(_ sorted: [Double], _ p: Double) -> Double {
        let at: Double = p * Double(sorted.count - 1)
        let low = Int(at.rounded(.down)), high = Int(at.rounded(.up))
        return sorted[low] + (sorted[high] - sorted[low]) * (at - Double(low))
    }
}
