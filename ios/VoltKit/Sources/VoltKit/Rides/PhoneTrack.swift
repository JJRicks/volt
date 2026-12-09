// Port of PhoneRideStore.load and its Track (toCsv, toJson, toGpx) for Export ride data: a ride's phone recording (GPS
// fixes, pressure, telemetry, motion summaries) read from Android's phone journal (<id>-phone.csv) into the route its
// exports write, byte for byte. The iPhone doesn't record phone journals yet; a ride restored with one exports it as
// Android does. Distances and barometric heights use FdLibm (Java's StrictMath), so every digit matches.
import Foundation

public final class PhoneTrack {
    /// One accepted fix and what was worked out for it (PhoneRideStore.Point).
    public struct Point {
        public let monoMs, wallMs, elapsedMs: Int64
        public let latitude, longitude, accuracyM: Double
        public let segment: Int
        public let gapBefore: Bool
        public let speedMps, speedAccuracyMps, altitudeM, verticalAccuracyM, relativeAltitudeM, gradePercent: Double?
        public let gpsAccelerationMps2, scooterAccelerationMps2, powerW, batteryPercent, scooterSpeedKmh: Double?
        public let elevationSource: String
        public let distanceSoFarMeters: Double
    }

    /// PhoneRideStore.AccuracySample: one fix's reported accuracy for the ride graph, rejected fixes included (a bad fix
    /// is what the line is for), with its clocks and segment (each GAP row starts the next); no position.
    public struct AccuracySample: Equatable, Sendable {
        public let monoMs, wallMs, elapsedMs: Int64
        public let metres: Double
        public let segment: Int

        /// AccuracySample.bounded: at most about `limit`; runs of consecutive samples in one segment become their worst
        /// (largest), so a short spike of bad fixes still shows on a long ride's preview. A run never spans a segment.
        static func bounded(_ all: [AccuracySample], limit: Int) -> [AccuracySample] {
            if all.count <= limit { return all }
            let stride = Swift.max(1, (all.count + limit - 1) / limit)
            var out: [AccuracySample] = []
            var worst: AccuracySample?
            var count = 0
            for s in all {
                if let w = worst, count == stride || s.segment != w.segment { out.append(w); worst = nil; count = 0 }
                if worst == nil || s.metres > worst!.metres { worst = s }
                count += 1
            }
            if let worst { out.append(worst) }
            return out
        }
    }

    public let id: String
    /// What an older Volt recorded in START ("mounted" or "pocket"); nil for a journal that leaves it empty.
    public let placement: String?
    public let points: [Point]
    public let rejectedLocationCount, rejectedElevationCount: Int
    public let motionSampleCount: Int64
    public let distanceMeters, ascentMeters, descentMeters: Double?
    /// Track's extremes for ride details' Acceleration group (RidesScreen.phoneRide): the GPS speed change over every
    /// accepted fix, the scooter's speed change over every telemetry row, and the motion summaries' linear peak.
    public let minGpsAccelerationMps2, maxGpsAccelerationMps2: Double?
    public let minScooterAccelerationMps2, maxScooterAccelerationMps2: Double?
    public let maxLinearAccelerationMps2: Double?
    public var locationCount: Int { points.count }
    /// Every fix's accuracy (Track.fullAccuracy), and the graph preview's bounded list (Track.accuracy: about 3000).
    public let fullAccuracy: [AccuracySample]
    public let accuracy: [AccuracySample]

    init(id: String, placement: String?, points: [Point], rejected: Int, rejectedElevation: Int, motionCount: Int64,
         distance: Double?, ascent: Double?, descent: Double?, accuracy: [AccuracySample] = [], motionPeak: Double? = nil,
         scooterAccelerations: [Double?] = []) {
        self.id = id; self.placement = placement; self.points = points
        fullAccuracy = accuracy
        self.accuracy = AccuracySample.bounded(accuracy, limit: 3000)
        rejectedLocationCount = rejected; rejectedElevationCount = rejectedElevation; motionSampleCount = motionCount
        distanceMeters = distance; ascentMeters = ascent; descentMeters = descent
        maxLinearAccelerationMps2 = motionPeak
        // Track's constructor: Java's Math.max/min over the values present (a null leaves the other side).
        var maxG: Double?, minG: Double?, maxS: Double?, minS: Double?
        for p in points {
            maxG = PhoneTrack.maxOpt(maxG, p.gpsAccelerationMps2)
            minG = PhoneTrack.minOpt(minG, p.gpsAccelerationMps2)
        }
        for a in scooterAccelerations {
            maxS = PhoneTrack.maxOpt(maxS, a)
            minS = PhoneTrack.minOpt(minS, a)
        }
        maxGpsAccelerationMps2 = maxG; minGpsAccelerationMps2 = minG
        maxScooterAccelerationMps2 = maxS; minScooterAccelerationMps2 = minS
    }

    /// PhoneRideStore's refusal of a journal too large to load.
    public struct TooLarge: Error {}

    // MARK: Track.toCsv, toJson, toGpx

    public func csv() -> String {
        var b = "wall_ms,monotonic_ms,elapsed_ms,segment,latitude,longitude,accuracy_m,speed_mps,altitude_m,vertical_accuracy_m,relative_altitude_m,elevation_source,grade_percent,gps_acceleration_mps2,scooter_acceleration_mps2,power_w,battery_percent,scooter_speed_kmh\n"
        func d(_ x: Double?) -> String { x.map(RideExportText.double) ?? "" }
        for p in points {
            let fields: [String] = [String(p.wallMs), String(p.monoMs), String(p.elapsedMs), String(p.segment),
                                    RideExportText.double(p.latitude), RideExportText.double(p.longitude), RideExportText.double(p.accuracyM),
                                    d(p.speedMps), d(p.altitudeM), d(p.verticalAccuracyM), d(p.relativeAltitudeM), p.elevationSource,
                                    d(p.gradePercent), d(p.gpsAccelerationMps2), d(p.scooterAccelerationMps2), d(p.powerW),
                                    d(p.batteryPercent), d(p.scooterSpeedKmh)]
            b += fields.joined(separator: ",")
            b += "\n"
        }
        return b
    }

    public func json() -> String {
        func d(_ x: Double?) -> String { RideExportText.double(x) }
        var b = "{\"schemaVersion\":1,\"id\":\"" + id + "\",\"placement\":" + (placement.map { "\"" + $0 + "\"" } ?? "null")
        b += ",\"distanceMeters\":" + d(distanceMeters) + ",\"ascentMeters\":" + d(ascentMeters) + ",\"descentMeters\":" + d(descentMeters)
        b += ",\"rejectedLocationCount\":" + String(rejectedLocationCount) + ",\"rejectedElevationCount\":" + String(rejectedElevationCount)
        b += ",\"motionSampleCount\":" + String(motionSampleCount) + ",\"points\":["
        for (i, p) in points.enumerated() {
            if i > 0 { b += "," }
            b += "{\"monoMs\":" + String(p.monoMs) + ",\"wallMs\":" + String(p.wallMs) + ",\"segment\":" + String(p.segment)
            b += ",\"latitude\":" + RideExportText.double(p.latitude) + ",\"longitude\":" + RideExportText.double(p.longitude)
            b += ",\"accuracyM\":" + RideExportText.double(p.accuracyM) + ",\"speedMps\":" + d(p.speedMps)
            b += ",\"altitudeM\":" + d(p.altitudeM) + ",\"verticalAccuracyM\":" + d(p.verticalAccuracyM)
            b += ",\"relativeAltitudeM\":" + d(p.relativeAltitudeM) + ",\"gradePercent\":" + d(p.gradePercent)
            b += ",\"gpsAccelerationMps2\":" + d(p.gpsAccelerationMps2) + ",\"scooterAccelerationMps2\":" + d(p.scooterAccelerationMps2)
            b += ",\"powerW\":" + d(p.powerW) + ",\"batteryPercent\":" + d(p.batteryPercent) + ",\"scooterSpeedKmh\":" + d(p.scooterSpeedKmh)
            b += "}"
        }
        return b + "]}"
    }

    public func gpx() -> String {
        var b = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><gpx version=\"1.1\" creator=\"Volt\" xmlns=\"http://www.topografix.com/GPX/1/1\"><trk><name>Ride "
            + id + "</name>"
        var segment = -1
        for p in points {
            if segment != p.segment {
                if segment >= 0 { b += "</trkseg>" }
                b += "<trkseg>"
                segment = p.segment
            }
            b += "<trkpt lat=\"" + RideExportText.double(p.latitude) + "\" lon=\"" + RideExportText.double(p.longitude) + "\">"
            b += "<time>" + PhoneTrack.utc(p.wallMs) + "</time></trkpt>"
        }
        if segment >= 0 { b += "</trkseg>" }
        return b + "</trk></gpx>"
    }

    /// SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss.SSS'Z'", Locale.ROOT) in UTC: Gregorian, ASCII digits.
    static func utc(_ ms: Int64) -> String {
        let floorSeconds = ms >= 0 ? ms / 1000 : (ms - 999) / 1000
        let millis = Int(ms - floorSeconds * 1000)
        let days = floorSeconds >= 0 ? floorSeconds / 86_400 : (floorSeconds - 86_399) / 86_400
        let secondOfDay = Int(floorSeconds - days * 86_400)
        let (y, m, d) = civil(days)
        func two(_ v: Int) -> String { v < 10 ? "0" + String(v) : String(v) }
        let ms3 = millis < 10 ? "00" + String(millis) : millis < 100 ? "0" + String(millis) : String(millis)
        let year = y >= 0 && y < 1000 ? String(repeating: "0", count: 4 - String(y).count) + String(y) : String(y)
        return year + "-" + two(m) + "-" + two(d) + "T" + two(secondOfDay / 3600) + ":" + two(secondOfDay / 60 % 60) + ":"
            + two(secondOfDay % 60) + "." + ms3 + "Z"
    }
    /// Days since 1970-01-01 as a proleptic Gregorian date (Howard Hinnant's civil_from_days).
    private static func civil(_ days: Int64) -> (Int, Int, Int) {
        let z = days + 719_468
        let era = (z >= 0 ? z : z - 146_096) / 146_097
        let doe = z - era * 146_097
        let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146_096) / 365
        let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
        let mp = (5 * doy + 2) / 153
        let d = doy - (153 * mp + 2) / 5 + 1
        let m = mp < 10 ? mp + 3 : mp - 9
        return (Int(yoe + era * 400 + (m <= 2 ? 1 : 0)), Int(m), Int(d))
    }

    // MARK: PhoneRideStore.load

    private struct Fix {
        var mono: Int64 = 0, wall: Int64 = 0
        var lat = 0.0, lon = 0.0, accuracy = 0.0
        var speed: Double?, speedAccuracy: Double?, alt: Double?, verticalAccuracy: Double?
        var gap = false
        var epoch = 0
    }
    private struct Pressure { let mono: Int64; let altitude: Double; let epoch: Int }
    private struct Telemetry {
        var mono: Int64 = 0, speedMono: Int64 = 0, powerMono: Int64 = 0, socMono: Int64 = 0
        var speed: Double?, power: Double?, soc: Double?, acceleration: Double?
        var epoch = 0
    }
    private struct Bad: Error {}

    private static func fresh(_ now: Int64, _ source: Int64) -> Bool { source >= 0 && now >= source && now &- source <= 3000 }
    private static func number(_ v: [String], _ i: Int) -> Double? {
        if i >= v.count || v[i].isEmpty { return nil }
        guard let n = ChargeJava.parseDouble(v[i]), n.isFinite else { return nil }
        return n
    }
    private static func required(_ v: [String], _ i: Int) throws -> Double {
        guard let n = number(v, i) else { throw Bad() }
        return n
    }
    private static func clock(_ v: [String], _ i: Int) throws -> Int64 {
        guard let n = ChargeJava.parseLong(v[i]), n >= 0 else { throw Bad() }
        return n
    }
    /// Java's (long) cast of a finite double: saturating.
    private static func longCast(_ x: Double) -> Int64 {
        if x >= 9.223372036854775807e18 { return .max }
        if x <= -9.223372036854775808e18 { return .min }
        return Int64(x.rounded(.towardZero))
    }
    static func legacyPlacement(_ start: [String]) -> String? {
        if start.count <= 3 { return "pocket" }
        if start[3].isEmpty { return nil }
        return start[3] == "mounted" ? "mounted" : "pocket"
    }
    private static func maxOpt(_ a: Double?, _ b: Double?) -> Double? {
        guard let b else { return a }
        guard let a else { return b }
        return RideJava.max(a, b)
    }
    private static func minOpt(_ a: Double?, _ b: Double?) -> Double? {
        guard let b else { return a }
        guard let a else { return b }
        return RideJava.min(a, b)
    }

    /// PhoneRideStore.distanceMeters, with Java's StrictMath.
    static func distanceMeters(_ lat1: Double, _ lon1: Double, _ lat2: Double, _ lon2: Double) -> Double {
        let toRadians = 0.017453292519943295
        let a = (lat2 - lat1) * toRadians, b = (lon2 - lon1) * toRadians
        let sa = FdLibm.sin(a / 2), sb = FdLibm.sin(b / 2)
        let c1 = FdLibm.cos(lat1 * toRadians), c2 = FdLibm.cos(lat2 * toRadians)
        let h: Double = sa * sa + c1 * c2 * sb * sb
        return 6371000 * 2 * FdLibm.atan2(h.squareRoot(), RideJava.max(0, 1 - h).squareRoot())
    }

    /// Reads the phone journal at `raw` (only newline-ended lines; each line's first 4096 bytes) as Android's load does.
    /// `cancelled` is checked between rows (Android's thread interrupt).
    public static func load(id: String, raw: URL, cancelled: () -> Bool = { false }) throws -> PhoneTrack {
        var fixes: [Fix] = [], pressures: [Pressure] = [], telemetry: [Telemetry] = []
        var placement: String? = "pocket"
        var start: Int64 = 0, motionCount: Int64 = 0
        var motionPeak: Double?, filteredPressure: Double?, baseline: Double?
        var pressureTime: Int64 = -1
        var rejected = 0, epoch = 0, accuracySegment = 0
        var accuracyRows: [AccuracySample] = []
        var gap = true
        if FileManager.default.fileExists(atPath: raw.path) {
            let size = (try? FileManager.default.attributesOfItem(atPath: raw.path)[.size] as? NSNumber)?.int64Value ?? 0
            if size > 128 * 1024 * 1024 { throw TooLarge() }
            try RideExportLines.each(raw, cap: 4096) { bytes in
                if cancelled() { throw CancellationError() }
                let v = String(decoding: bytes, as: UTF8.self).components(separatedBy: ",")
                if v.count < 3 { return }
                do {
                    let wall = try clock(v, 1), mono = try clock(v, 2)
                    switch v[0] {
                    case "START":
                        start = mono
                        placement = legacyPlacement(v)
                    case "GAP":
                        gap = true; epoch += 1; accuracySegment += 1
                        filteredPressure = nil; baseline = nil; pressureTime = -1
                    case "GPS":
                        var q = Fix()
                        q.wall = wall; q.mono = mono
                        q.lat = try required(v, 3); q.lon = try required(v, 4); q.accuracy = try required(v, 5)
                        q.speed = number(v, 6); q.speedAccuracy = number(v, 7); q.alt = number(v, 8); q.verticalAccuracy = number(v, 9)
                        q.gap = gap; q.epoch = epoch
                        gap = false
                        // The accuracy line plots every fix the phone reported, the ones the route rejects as low
                        // quality included; it keeps only the accuracy and clocks.
                        if abs(q.lat) <= 90 && abs(q.lon) <= 180 && q.accuracy >= 0 {
                            accuracyRows.append(AccuracySample(monoMs: mono, wallMs: wall, elapsedMs: 0, metres: q.accuracy, segment: accuracySegment))
                        }
                        if abs(q.lat) > 90 || abs(q.lon) > 180 || q.accuracy < 0 || q.accuracy > 35 {
                            rejected += 1; gap = true; return
                        }
                        if let s = q.speed, s < 0 || s > 25 { q.speed = nil }
                        if let a = q.speedAccuracy, a < 0 || a > 1.5 { q.speed = nil }
                        fixes.append(q)
                    case "PRESSURE":
                        let p = try required(v, 3)
                        if p < 300 || p > 1100 { return }
                        if pressureTime >= 0 && (mono <= pressureTime || mono &- pressureTime > 10000) {
                            filteredPressure = nil; baseline = nil; epoch += 1; gap = true
                        }
                        let alpha: Double = pressureTime < 0 ? 1 : RideJava.min(1, Double(mono &- pressureTime) / 3000.0)
                        if let f = filteredPressure { filteredPressure = f + alpha * (p - f) } else { filteredPressure = p }
                        pressureTime = mono
                        if baseline == nil { baseline = filteredPressure }
                        let relative: Double = 44330 * (1 - FdLibm.pow(filteredPressure! / baseline!, 0.190294957))
                        pressures.append(Pressure(mono: mono, altitude: relative, epoch: epoch))
                    case "TELEMETRY":
                        var t = Telemetry()
                        t.mono = mono; t.epoch = epoch
                        t.speed = number(v, 3); t.power = number(v, 4); t.soc = number(v, 5)
                        t.speedMono = v.count > 6 ? longCast(try required(v, 6)) : mono
                        t.powerMono = v.count > 7 ? longCast(try required(v, 7)) : mono
                        t.socMono = v.count > 8 ? longCast(try required(v, 8)) : mono
                        telemetry.append(t)
                    case "MOTION":
                        motionCount = motionCount &+ longCast(try required(v, 3))
                        motionPeak = maxOpt(motionPeak, number(v, 4))
                    default: break
                    }
                } catch is Bad { }
            }
        }
        // Derivatives use source-clock observations over >= 2 s, never synthetic zero values.
        for i in telemetry.indices {
            if cancelled() { throw CancellationError() }
            let t = telemetry[i]
            guard let speed = t.speed, fresh(t.mono, t.speedMono) else { continue }
            var j = i - 1
            while j >= 0 {
                let old = telemetry[j]
                let dt = t.speedMono &- old.speedMono
                if old.epoch != t.epoch || dt > 4000 { break }
                if dt >= 2000, let oldSpeed = old.speed, fresh(old.mono, old.speedMono) {
                    telemetry[i].acceleration = (speed - oldSpeed) / 3.6 / (Double(dt) / 1000.0)
                    break
                }
                j -= 1
            }
        }
        return try build(id: id, placement: placement, start: start, fixes: fixes, pressures: pressures, telemetry: telemetry,
                         rejected: rejected, motionCount: motionCount, motionPeak: motionPeak, accuracyRows: accuracyRows,
                         cancelled: cancelled)
    }

    private static func build(id: String, placement: String?, start: Int64, fixes input: [Fix], pressures: [Pressure],
                              telemetry: [Telemetry], rejected rejectedIn: Int, motionCount: Int64, motionPeak: Double?,
                              accuracyRows: [AccuracySample], cancelled: () -> Bool) throws -> PhoneTrack {
        var rejected = rejectedIn
        var points: [Point] = []
        var window: [Int] = []          // indices into points
        var windowHead = 0
        var positions: [Int: Double] = [:]
        var previous: Fix?
        var segment = 0, pressureIndex = 0, telemetryIndex = 0
        var distance = 0.0, ascent = 0.0, descent = 0.0
        var hasDistance = false, hasElevation = false, breakNext = false
        var elevationAnchor: Double?, gpsBaseline: Double?, pressureBaseline: Double?
        var pressureBaselineEpoch = -1
        var anchorSource = "", filterSource = ""
        var filterElevation: Double?, filterCheckpoint: Double?
        var filterMono: Int64 = -1, filterCheckpointMono: Int64 = -1
        var rejectedElevation = 0
        var segmentDistance = 0.0
        func clearWindow() { window.removeAll(); windowHead = 0; positions.removeAll() }
        for var q in input {
            if cancelled() { throw CancellationError() }
            if breakNext { q.gap = true; breakNext = false }
            var step = 0.0
            if let previous {
                let dt = q.mono &- previous.mono
                step = distanceMeters(previous.lat, previous.lon, q.lat, q.lon)
                if q.epoch != previous.epoch || dt <= 0 || dt > 10000 { q.gap = true }
                if !q.gap && step > 25 * (Double(dt) / 1000.0) + q.accuracy + previous.accuracy {
                    rejected += 1; breakNext = true; continue
                }
                if dt <= 0 && q.epoch == previous.epoch { rejected += 1; continue }
            }
            if q.gap || previous == nil {
                segment += 1
                clearWindow()
                segmentDistance = 0
                elevationAnchor = nil
                filterElevation = nil; filterSource = ""
            } else {
                let moving = (q.speed.map { $0 >= 1 } ?? false) || (previous!.speed.map { $0 >= 1 } ?? false)
                if moving { distance += step; segmentDistance += step; hasDistance = true }
            }
            while pressureIndex + 1 < pressures.count
                    && (pressures[pressureIndex + 1].epoch < q.epoch
                        || (pressures[pressureIndex + 1].epoch == q.epoch && pressures[pressureIndex + 1].mono <= q.mono)) {
                pressureIndex += 1
            }
            let pressure: Pressure? = pressures.isEmpty ? nil : pressures[pressureIndex]
            var relative: Double?
            var source = ""
            if let pressure, pressure.epoch == q.epoch, q.mono >= pressure.mono, q.mono &- pressure.mono <= 3000 {
                if pressureBaseline == nil || pressure.epoch != pressureBaselineEpoch {
                    pressureBaseline = pressure.altitude; pressureBaselineEpoch = pressure.epoch
                }
                relative = pressure.altitude - pressureBaseline!
                source = "barometer"
            } else if let alt = q.alt, let va = q.verticalAccuracy, va >= 0, va <= 10 {
                if gpsBaseline == nil { gpsBaseline = alt }
                relative = alt - gpsBaseline!
                source = "GPS"
            }
            if let r = relative {
                let dt = q.mono &- filterMono
                if filterElevation == nil || source != filterSource || dt <= 0 || dt > 20000 {
                    filterElevation = r; filterMono = q.mono; filterSource = source; filterCheckpoint = r; filterCheckpointMono = q.mono
                    elevationAnchor = nil
                } else {
                    let near: Double = RideJava.max(4, Double(Swift.min(dt, 3000)) / 1000.0 * 2.5)
                    let sinceCheckpoint: Double = RideJava.max(4, Double(q.mono &- filterCheckpointMono) / 1000.0 * 2.5)
                    if abs(r - filterElevation!) > near || abs(r - filterCheckpoint!) > sinceCheckpoint {
                        relative = nil; rejectedElevation += 1; elevationAnchor = nil; clearWindow()
                    } else {
                        filterElevation = r; filterMono = q.mono
                        if q.mono &- filterCheckpointMono >= 10000 { filterCheckpoint = r; filterCheckpointMono = q.mono }
                    }
                }
            }
            while telemetryIndex + 1 < telemetry.count
                    && (telemetry[telemetryIndex + 1].epoch < q.epoch
                        || (telemetry[telemetryIndex + 1].epoch == q.epoch && telemetry[telemetryIndex + 1].mono <= q.mono)) {
                telemetryIndex += 1
            }
            var t: Telemetry? = telemetry.isEmpty ? nil : telemetry[telemetryIndex]
            if let tt = t, tt.epoch != q.epoch || q.mono < tt.mono || q.mono &- tt.mono > 2500 { t = nil }
            var gpsAccel: Double?
            if let speed = q.speed, q.speedAccuracy != nil {
                var j = points.count - 1
                while j >= 0 {
                    let old = points[j]
                    let dt = q.mono &- old.monoMs
                    if old.segment != segment || dt > 4000 || dt <= 0 { break }
                    if dt >= 2000, let oldSpeed = old.speedMps, let oldAccuracy = old.speedAccuracyMps, oldAccuracy <= 1.5 {
                        gpsAccel = (speed - oldSpeed) / (Double(dt) / 1000.0)
                        break
                    }
                    j -= 1
                }
            }
            var grade: Double?
            if let r = relative, let speed = q.speed, speed >= 2 {
                var k = windowHead
                while k < window.count {
                    let old = points[window[k]]
                    k += 1
                    let run = segmentDistance - positions[window[k - 1]]!
                    guard run >= 50, run <= 200, let oldRelative = old.relativeAltitudeM, source == old.elevationSource else { continue }
                    if source == "GPS" {
                        guard run >= 150, let oldVertical = old.verticalAccuracyM, let qv = q.verticalAccuracy else { continue }
                        if (qv + oldVertical) * 100 / run > 5 { continue }
                    }
                    let candidate: Double = 100 * (r - oldRelative) / run
                    if abs(candidate) <= 45 { grade = candidate }
                    break
                }
            }
            if let r = relative, source == "barometer", let speed = q.speed, speed >= 1 {
                if elevationAnchor == nil || source != anchorSource {
                    elevationAnchor = r; anchorSource = source
                } else {
                    let delta = r - elevationAnchor!
                    if abs(delta) >= 2 {
                        if delta > 0 { ascent += delta } else { descent -= delta }
                        elevationAnchor = r; hasElevation = true
                    }
                }
            }
            let speedFresh = t.map { fresh(q.mono, $0.speedMono) } ?? false
            let powerFresh = t.map { fresh(q.mono, $0.powerMono) } ?? false
            let socFresh = t.map { fresh(q.mono, $0.socMono) } ?? false
            let point = Point(monoMs: q.mono, wallMs: q.wall, elapsedMs: Swift.max(0, q.mono &- start), latitude: q.lat, longitude: q.lon,
                              accuracyM: q.accuracy, segment: segment, gapBefore: q.gap, speedMps: q.speed, speedAccuracyMps: q.speedAccuracy,
                              altitudeM: q.alt, verticalAccuracyM: q.verticalAccuracy, relativeAltitudeM: relative, gradePercent: grade,
                              gpsAccelerationMps2: gpsAccel, scooterAccelerationMps2: speedFresh ? t!.acceleration : nil,
                              powerW: powerFresh ? t!.power : nil, batteryPercent: socFresh ? t!.soc : nil,
                              scooterSpeedKmh: speedFresh ? t!.speed : nil, elevationSource: source, distanceSoFarMeters: distance)
            points.append(point)
            window.append(points.count - 1)
            positions[points.count - 1] = segmentDistance
            while windowHead < window.count {
                let first = window[windowHead]
                if segmentDistance - positions[first]! > 200 || q.mono &- points[first].monoMs > 120000 {
                    positions[first] = nil; windowHead += 1
                } else { break }
            }
            previous = q
        }
        return PhoneTrack(id: id, placement: placement, points: points, rejected: rejected, rejectedElevation: rejectedElevation,
                          motionCount: motionCount, distance: hasDistance ? distance : nil, ascent: hasElevation ? ascent : nil,
                          descent: hasElevation ? descent : nil,
                          accuracy: accuracyRows.map { AccuracySample(monoMs: $0.monoMs, wallMs: $0.wallMs, elapsedMs: Swift.max(0, $0.monoMs &- start),
                                                                      metres: $0.metres, segment: $0.segment) },
                          motionPeak: motionPeak, scooterAccelerations: telemetry.map(\.acceleration))
    }
}

/// Newline-ended lines of a file, read in chunks: Android's loops over a BufferedInputStream that collect bytes up to
/// '\n', keep at most `cap` of a line and drop a last line with no newline.
enum RideExportLines {
    /// Calls `each` with each line's bytes (at most `cap`) and whether the line was longer than that.
    static func each(_ url: URL, cap: Int, _ each: (ArraySlice<UInt8>, Bool) throws -> Void) throws {
        guard let handle = try? FileHandle(forReadingFrom: url) else { throw CocoaError(.fileReadNoSuchFile) }
        defer { try? handle.close() }
        var line: [UInt8] = []
        line.reserveCapacity(Swift.min(cap, 4096))
        var tooLong = false
        while true {
            let chunk = try handle.read(upToCount: 1 << 16) ?? Data()
            if chunk.isEmpty { break }
            try chunk.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
                for byte in raw {
                    if byte != 0x0A {
                        if line.count < cap { line.append(byte) } else { tooLong = true }
                        continue
                    }
                    try each(line[...], tooLong)
                    line.removeAll(keepingCapacity: true); tooLong = false
                }
            }
        }
    }
    static func each(_ url: URL, cap: Int, _ each: (ArraySlice<UInt8>) throws -> Void) throws {
        try self.each(url, cap: cap) { bytes, _ in try each(bytes) }
    }
}
