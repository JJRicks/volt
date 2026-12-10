// Ports of ChartScale.java (viewing ranges) and RideChartData.java's series (the ride chart's data, not its drawing):
// the scooter's, and the phone's GPS speed, elevation and GPS acceleration aligned to the scooter's timeline
// (ClockIndex); forRide adds the GPS accuracy line and the distance line (the odometer's, else the GPS track's).
import Foundation

public enum ChartScale {
    public struct Range: Equatable, Sendable {
        public let min, max: Double
        public init(_ min: Double, _ max: Double) { self.min = min; self.max = max }
        public func at(_ fraction: Double) -> Double { min * (1 - fraction) + max * fraction }
        public func fraction(_ value: Double) -> Double {
            let fraction = (value / 2 - min / 2) / (max / 2 - min / 2)
            return RideJava.max(0, RideJava.min(1, fraction))
        }
    }

    /// A readable viewing range for a metric's values (ChartScale.range). Uses log10 and pow: compare within 1e-9.
    public static func range(metric: String?, unit: String?, absolute: Bool, low lowIn: Double, high highIn: Double) -> Range {
        let metric = (metric ?? "").lowercased(), unit = (unit ?? "").trimmingCharacters(in: .whitespaces)
        var low = lowIn, high = highIn
        if !low.isFinite || !high.isFinite { low = 0; high = 1 }
        if low > high { swap(&low, &high) }
        let percent = unit == "%" || metric.hasSuffix("_percent")
        if percent {
            if absolute { return Range(0, 100) }
            low = RideJava.max(0, RideJava.min(100, low)); high = RideJava.max(0, RideJava.min(100, high))
        }
        let center = low / 2 + high / 2
        let minimumSpan = unit == "V" ? 0.1 : unit == "W" ? RideJava.max(1, abs(center) * 0.02) : 1
        if !absolute {
            let half = RideJava.max(high / 2 - low / 2, minimumSpan / 2)
            let padded = finite(half * 1.24)
            var min = finite(center - padded), max = finite(center + padded)
            if percent { min = RideJava.max(0, min); max = RideJava.min(100, max) }
            if min == max { min = min.nextDown; max = max.nextUp }
            return Range(finite(min), finite(max))
        }
        let signed = metric == "power_w" || metric == "current_a" || unit == "W" || unit == "A"
        let floor = unit == "V" ? 0.1 : 1
        if signed {
            let extent = ceiling(finite(RideJava.max(floor, RideJava.max(abs(low), abs(high))) * 1.08))
            return Range(-extent, extent)
        }
        let temperature = metric.contains("temperature") || unit == "°C" || unit == "°F"
        let nonnegative = !temperature && (percent || ["V", "km/h", "mph", "km", "mi", "Ah", "Wh", "min"].contains(unit)
            || metric.hasPrefix("speed_") || metric.hasPrefix("odometer_") || metric.contains("_count"))
        let min = nonnegative || low >= 0 ? 0 : -ceiling(finite(abs(low) * 1.08))
        var max = high > 0 ? ceiling(finite(high * 1.08)) : 0
        if min == max { max = floor }
        return Range(min, max)
    }
    private static func ceiling(_ value: Double) -> Double {
        if value <= 0 { return 1 }
        let magnitude = pow(10, log10(value).rounded(.down))
        if magnitude == 0 { return value }
        let scaled = value / magnitude
        let nice: Double = scaled <= 1 ? 1 : scaled <= 1.5 ? 1.5 : scaled <= 2 ? 2 : scaled <= 2.5 ? 2.5
            : scaled <= 3 ? 3 : scaled <= 4 ? 4 : scaled <= 5 ? 5 : scaled <= 6 ? 6 : scaled <= 8 ? 8 : 10
        return finite(nice * magnitude)
    }
    private static func finite(_ value: Double) -> Double {
        value == .infinity ? .greatestFiniteMagnitude : value == -.infinity ? -.greatestFiniteMagnitude : value
    }
}

public enum RideChartData {
    public static let keys = ["power_w", "speed_kmh", "gps_speed", "voltage_v", "battery_percent", "elevation", "gps_accel", "wh_per_distance"]
    public static let colors: [UInt32] = [0xffe69f00, 0xff56b4e9, 0xff009e73, 0xffcc79a7, 0xfff0e442, 0xff0072b2, 0xffd55e00, 0xff999999]
    public static let distanceKey = "distance", gpsDistanceLabel = "gps_distance"
    public static let distanceColor: UInt32 = 0xffe3c08f, distanceIndex = 11

    public struct Value: Equatable, Sendable {
        public let time: Int64
        public let value: Double?
        public let segment: Int
        public init(time: Int64, value: Double?, segment: Int) { self.time = time; self.value = value; self.segment = segment }
    }

    public final class Series {
        public let key, unit: String
        /// The legend's name id (Series.label): the key, except "gps_distance" when the GPS track draws the distance line.
        public let label: String
        public let index: Int
        public let color: UInt32
        public let values: [Value]
        /// Power on an unsigned ride where RegenInference moved points below zero: the plotted direction isn't measured.
        public internal(set) var directionInferred = false
        public let min, max: Double
        public let scale: ChartScale.Range
        public let endTime: Int64
        public let typicalIntervalMs: Int64
        private let hasData, ordered: Bool
        private let observedHigh: Double
        /// A line drawn at reading time (fastValues): each segment's last frame time, by segment; nil for every other line.
        /// Its last reading in a segment was measured before that frame, so sampleAt holds it up to there (heldAt).
        private let segmentEnds: [Int: Int64]?

        /// A ride series (build): padded bounds of its values, battery fixed to 0...100. `segmentEnds` for a line drawn at
        /// reading time, else nil.
        convenience init(index: Int, unit: String, values: [Value], segmentEnds: [Int: Int64]? = nil) {
            self.init(key: RideChartData.keys[index], label: RideChartData.keys[index], unit: unit, color: RideChartData.colors[index], index: index,
                      values: values, scale: nil, custom: false, segmentEnds: segmentEnds)
        }
        /// A recorded series with its own scale (the requested one when usable).
        public convenience init(key: String, label: String? = nil, unit: String, color: UInt32, index: Int, values: [Value], scale: ChartScale.Range?) {
            self.init(key: key, label: label ?? key, unit: unit, color: color, index: index, values: values, scale: scale, custom: true,
                      segmentEnds: nil)
        }
        private init(key: String, label: String, unit: String, color: UInt32, index: Int, values: [Value], scale requested: ChartScale.Range?,
                     custom: Bool, segmentEnds: [Int: Int64]?) {
            self.key = key; self.label = label; self.unit = unit; self.color = color; self.index = index; self.values = values
            self.segmentEnds = segmentEnds
            var low = Double.infinity, high = -Double.infinity, end: Int64 = 0
            for p in values {
                end = Swift.max(end, p.time)
                if let v = p.value, v.isFinite { low = RideJava.min(low, v); high = RideJava.max(high, v) }
            }
            endTime = end
            observedHigh = high.isFinite ? high : .nan
            hasData = low.isFinite
            var sorted = true, intervals: [Int64] = []
            for i in values.indices.dropFirst() {
                let delta = values[i].time &- values[i - 1].time
                if delta < 0 { sorted = false }
                if delta > 0 { intervals.append(delta) }
            }
            ordered = sorted
            intervals.sort()
            typicalIntervalMs = intervals.isEmpty ? 1000 : intervals[intervals.count / 2]
            if !low.isFinite { low = 0; high = 1 }
            let chosen: ChartScale.Range
            if custom {
                if let requested, requested.min.isFinite, requested.max.isFinite, requested.max > requested.min { chosen = requested }
                else { chosen = ChartScale.range(metric: key, unit: unit, absolute: false, low: low, high: high) }
            } else {
                let rawLow = low, rawHigh = high
                if index == 4 { low = 0; high = 100 }
                else if high == low { let pad = RideJava.max(1, abs(high) * 0.05); low -= pad; high += pad }
                else { let pad = (high - low) * 0.06; low -= pad; high += pad }
                chosen = low.isFinite && high.isFinite && high > low ? ChartScale.Range(low, high)
                    : ChartScale.range(metric: key, unit: unit, absolute: false, low: rawLow, high: rawHigh)
            }
            scale = chosen; min = chosen.min; max = chosen.max
        }

        public var available: Bool { hasData }
        /// A value lies above the scale's top, so it draws at the top edge.
        public var clipsAbove: Bool { hasData && observedHigh > scale.max }

        public func connects(_ left: Value?, _ right: Value?) -> Bool {
            guard let left, let right, let l = left.value, let r = right.value, l.isFinite, r.isFinite else { return false }
            // Wrapping, as Java's long arithmetic: a damaged clock value never stops the app.
            return left.segment == right.segment && right.time > left.time && right.time &- left.time <= Swift.max(10000, typicalIntervalMs &* 3)
        }

        /// A real plotted sample, never interpolation or a value carried across a gap.
        public func sampleAt(_ time: Double) -> Value? {
            if !time.isFinite || values.isEmpty { return nil }
            if !ordered {
                for value in values where Double(value.time) == time { return value }
                for i in values.indices.dropFirst() {
                    let left = values[i - 1], right = values[i]
                    if Double(left.time) < time && time < Double(right.time) && connects(left, right) {
                        return time - Double(left.time) <= Double(right.time) - time ? left : right
                    }
                }
                for i in values.indices where heldAt(values[i], i + 1 < values.count ? values[i + 1] : nil, time) { return values[i] }
                return nil
            }
            let next = bound(time, after: false)
            if next < values.count && Double(values[next].time) == time { return values[next] }
            if next == 0 { return nil }
            let left = values[next - 1], right: Value? = next < values.count ? values[next] : nil
            if let right, connects(left, right) { return time - Double(left.time) <= Double(right.time) - time ? left : right }
            return heldAt(left, right, time) ? left : nil
        }
        /// Whether a line drawn at reading time shows `left` at `time`: left is its last reading in its segment (right, the
        /// point after it, is nil or in another segment), time is after it but no later than the segment's last frame, and
        /// within connects()'s gap. Such a line ends before its frames do (a reading is measured before the frame that
        /// records it), so without this the readout at the chart's end, or at a segment's last frame, shows nothing where a
        /// 1 Hz line, drawn at its frames, shows its last reading (Android #1053 r2).
        private func heldAt(_ left: Value, _ right: Value?, _ time: Double) -> Bool {
            guard let segmentEnds, let v = left.value, v.isFinite, time > Double(left.time) else { return false }
            if let right, right.segment == left.segment { return false }
            guard let end = segmentEnds[left.segment] else { return false }
            return time <= Double(end) && time - Double(left.time) <= Double(Swift.max(10000, typicalIntervalMs &* 3))
        }

        /// Half-open point range including one neighbour on either side.
        public func visibleRange(_ from: Double, _ to: Double) -> (Int, Int) {
            if !ordered { return (0, values.count) }
            let first = bound(from, after: false), end = bound(to, after: true)
            return (Swift.max(0, first - 1), Swift.min(values.count, end + 1))
        }

        /// Pixel buckets keep first/last/min/max and every discontinuity; -(index + 1) starts a new path.
        public func drawIndices(_ from: Double, _ to: Double, columns requested: Int) -> [Int] {
            let columns = Swift.max(1, Swift.min(4096, requested))
            var output: [Int] = []
            let visible = visibleRange(from, to)
            var first = -1, last = -1, low = -1, high = -1, bucket = -1
            var start = true
            var previous: Value?
            var i = visible.0
            while i < visible.1 {
                let value = values[i]
                let valid = value.value.map { $0.isFinite } ?? false
                let nextBucket = RideJava.intCast(((Double(value.time) - from) / RideJava.max(1, to - from) * Double(columns)).rounded(.down))
                let gap = previous == nil || !connects(previous, value)
                if first >= 0 && (gap || nextBucket != bucket || !valid) {
                    Self.emitBucket(&output, first, last, low, high, start); first = -1; start = gap || !valid
                } else if gap || !valid { start = true }
                if valid {
                    if first < 0 { first = i; last = i; low = i; high = i; bucket = nextBucket }
                    else {
                        last = i
                        if value.value! < values[low].value! { low = i }
                        if value.value! > values[high].value! { high = i }
                    }
                }
                previous = value
                i += 1
            }
            if first >= 0 { Self.emitBucket(&output, first, last, low, high, start) }
            return output
        }
        private static func emitBucket(_ out: inout [Int], _ first: Int, _ last: Int, _ low: Int, _ high: Int, _ startIn: Bool) {
            var start = startIn, previous = -1
            for i in [first, low, high, last].sorted() where i != previous {
                out.append(start ? -i - 1 : i); start = false; previous = i
            }
        }
        private func bound(_ time: Double, after: Bool) -> Int {
            var low = 0, high = values.count
            while low < high {
                let middle = (low + high) >> 1, value = Double(values[middle].time)
                if value < time || (after && value == time) { low = middle + 1 } else { high = middle }
            }
            return low
        }
    }

    public static func defaults() -> [String] { ["power_w", "speed_kmh"] }

    /// RideChartView.lastSampleTime: the latest time every series has a real reading at or after (each series' last
    /// finite value, the earliest of those); NaN when none has data. Where the readout starts before a touch.
    public static func lastSampleTime(_ series: [Series]) -> Double {
        var result = Double.nan
        for s in series {
            guard let last = s.values.last(where: { $0.value?.isFinite == true }) else { continue }
            result = result.isFinite ? Swift.min(result, Double(last.time)) : Double(last.time)
        }
        return result
    }

    /// W / (km/h) = Wh/km; nil near a stop (under 3 km/h) or for a missing reading.
    public static func energyPerDistance(powerW: Double?, speedKmh: Double?, miles: Bool) -> Double? {
        guard let powerW, let speedKmh, powerW.isFinite, speedKmh.isFinite, speedKmh >= 3 else { return nil }
        return powerW / speedKmh * (miles ? RideStore.kmPerMile : 1)
    }

    /// Confirmed sub-3 km/h stretches, in chart time.
    public static func lowSpeedSpans(_ speed: Series?) -> [Double] {
        guard let speed, speed.key == "speed_kmh" else { return [] }
        let threshold = speed.unit == "mph" ? 3 / RideStore.kmPerMile : 3
        var spans: [Double] = [], previous: Value?, extend = false
        for value in speed.values {
            var below = false
            if speed.connects(previous, value), let p = previous!.value, let v = value.value {
                below = p >= 0 && v >= 0 && p < threshold && v < threshold
            }
            if below {
                if extend { spans[spans.count - 1] = Double(value.time) }
                else { spans.append(Double(previous!.time)); spans.append(Double(value.time)) }
            }
            extend = below; previous = value
        }
        return spans
    }

    /// build(): the eight series in KEYS order: the scooter's (power, wheel speed, voltage, battery, energy per distance)
    /// and the phone's (GPS speed, elevation, GPS acceleration; empty without a track). A phone fix is placed on the
    /// scooter's timeline by ClockIndex (dropped when no scooter point within 2 minutes shares its boot); with no scooter
    /// points, at its own elapsed time. `fullDetail`: every fix, else the track's bounded preview (PhoneTrack.preview).
    /// inferRegen: a ride whose current is unsigned (Summary.unsignedCurrent) plots inferred regen below zero.
    public static func build(_ scooter: [RideStore.Point], phone: PhoneTrack? = nil, miles: Bool, fullDetail: Bool = false,
                             inferRegen: Bool = false) -> [Series] {
        let regen: [RegenInference.Label]? = inferRegen ? regenLabels(scooter) : nil
        let phonePoints: [PhoneTrack.Point] = phone.map { fullDetail ? $0.points : $0.preview } ?? []
        let clocks = ClockIndex(scooter)
        let aligned: [Int64?] = phonePoints.map { clocks.align(monoMs: $0.monoMs, wallMs: $0.wallMs, elapsedMs: $0.elapsedMs) }
        return (0..<keys.count).map { index in
            var values: [Value] = []
            if index == 2 || index == 5 || index == 6 {
                let speedFactor: Double = miles ? 3.6 / RideStore.kmPerMile : 3.6
                for (position, p) in phonePoints.enumerated() {
                    var v: Double? = index == 2 ? p.speedMps : index == 5 ? p.relativeAltitudeM : p.gpsAccelerationMps2
                    if let x = v { v = x * (index == 2 ? speedFactor : index == 5 && miles ? 3.280839895 : 1) }
                    // Phone capture begins on its own; its clock is aligned to the scooter's timeline.
                    if let time = aligned[position] { values.append(Value(time: time, value: v, segment: p.segment)) }
                }
            } else {
                for (position, p) in scooter.enumerated() {
                    var v: Double? = index == 0 ? shownPower(p, regen, position) : index == 1 ? p.speedKmh : index == 3 ? p.voltageV : index == 4 ? p.batteryPercent
                        : energyPerDistance(powerW: p.powerW, speedKmh: p.speedKmh, miles: miles)
                    if index == 1, miles, let speed = v { v = speed / RideStore.kmPerMile }
                    values.append(Value(time: p.elapsedMs, value: v, segment: p.segment))
                }
            }
            let unit = index == 0 ? "W" : index == 1 || index == 2 ? (miles ? "mph" : "km/h") : index == 3 ? "V" : index == 4 ? "%"
                : index == 5 ? (miles ? "ft" : "m") : index == 6 ? "m/s²" : miles ? "Wh/mi" : "Wh/km"
            let series = Series(index: index, unit: unit, values: values)
            series.directionInferred = index == 0 && plotsInferredRegen(scooter, regen)
            return series
        }
    }

    /// RideChartData.ClockIndex: the scooter's points by monotonic time; a phone time is placed at the nearest scooter
    /// point (within 2 minutes, nearest first) whose wall and monotonic differences agree within 3 s (the same boot,
    /// recovered recordings included).
    struct ClockIndex {
        let points: [RideStore.Point]
        init(_ source: [RideStore.Point]) { points = source.enumerated().sorted { ($0.element.monotonicMs, $0.offset) < ($1.element.monotonicMs, $1.offset) }.map(\.element) }
        func align(monoMs: Int64, wallMs: Int64, elapsedMs: Int64) -> Int64? {
            if points.isEmpty { return elapsedMs }
            var low = 0, high = points.count
            while low < high { let mid = (low + high) / 2; if points[mid].monotonicMs < monoMs { low = mid + 1 } else { high = mid } }
            var left = low - 1, right = low
            while left >= 0 || right < points.count {
                let ld: UInt64 = left < 0 ? UInt64.max : ClockIndex.distance(monoMs, points[left].monotonicMs)
                let rd: UInt64 = right >= points.count ? UInt64.max : ClockIndex.distance(monoMs, points[right].monotonicMs)
                if Swift.min(ld, rd) > 120_000 { break }
                let p: RideStore.Point
                if ld <= rd { p = points[left]; left -= 1 } else { p = points[right]; right += 1 }
                // A row whose clocks can't be compared within Int64 (a damaged journal's extreme times) is skipped, never
                // a trap: it can't share this fix's boot (#797 r1).
                let (monoDelta, monoOver) = monoMs.subtractingReportingOverflow(p.monotonicMs)
                let (wallDelta, wallOver) = wallMs.subtractingReportingOverflow(p.wallMs)
                if monoOver || wallOver { continue }
                let (drift, driftOver) = wallDelta.subtractingReportingOverflow(monoDelta)
                if driftOver || drift.magnitude > 3000 { continue }
                let (time, timeOver) = p.elapsedMs.addingReportingOverflow(monoDelta)
                if timeOver { continue }
                return Swift.max(0, time)
            }
            return nil
        }

        /// |a - b| without overflow (two monotonic times far apart: the most a UInt64 holds).
        static func distance(_ a: Int64, _ b: Int64) -> UInt64 {
            let (d, over) = a.subtractingReportingOverflow(b)
            if !over { return d.magnitude }
            return a > b ? UInt64(bitPattern: a) &- UInt64(bitPattern: b) : UInt64(bitPattern: b) &- UInt64(bitPattern: a)
        }
    }

    /// True when a stored power reading was labelled inferred regen, so the plot's sign isn't measured.
    private static func plotsInferredRegen(_ scooter: [RideStore.Point], _ regen: [RegenInference.Label]?) -> Bool {
        guard let regen else { return false }
        for i in regen.indices where regen[i] == .REGEN && scooter[i].powerW != nil { return true }
        return false
    }
    /// A plotted power value: inferred regen goes negative; every other reading stays as stored.
    static func shownPower(_ p: RideStore.Point, _ regen: [RegenInference.Label]?, _ position: Int) -> Double? {
        guard let power = p.powerW else { return nil }
        return regen?[position] == .REGEN ? -abs(power) : power
    }
    /// The whole-ride inference over a saved ride's points (a point missing a reading keeps its place, unknown).
    static func regenLabels(_ points: [RideStore.Point]) -> [RegenInference.Label] {
        RegenInference.wholeRide(points.map {
            RegenInference.Sample(timeMs: $0.elapsedMs, watts: $0.powerW ?? .nan, volts: $0.voltageV ?? .nan, speedKmh: $0.speedKmh ?? .nan,
                                  segment: $0.segment)
        })
    }

    /// RideChartData.live: the Rides page's live chart line for key (power_w, voltage_v, speed_kmh in mph with imperial,
    /// battery_percent): each point's reading at its wall time, numbered by run. A new run starts where the recording has
    /// a gap (a new segment, as connects() breaks a saved ride's line) or the reading is missing, and nowhere else. The
    /// live preview thins itself as the ride grows (the stride doubles past 600 points), so after about 20 minutes its
    /// points are 4 s or more apart: a rule on the time between points would break every one of them apart (#969).
    public static func live(_ source: [RideStore.Point], key: String, imperial: Bool) -> [Value] {
        var result: [Value] = []
        var run = 0, segment = 0
        var broken = false
        for p in source {
            let value: Double? = key == "voltage_v" ? p.voltageV : key == "speed_kmh" ? p.speedKmh
                : key == "battery_percent" ? p.batteryPercent : p.powerW
            if !result.isEmpty && p.segment != segment { broken = true }
            segment = p.segment
            // A reading missing on a point the thinning dropped still breaks the line, here (#987).
            if !result.isEmpty && p.missedBefore(key) { broken = true }
            guard let value, value.isFinite else {
                if !result.isEmpty { broken = true }
                continue
            }
            if broken { run += 1 }
            broken = false
            let shown: Double = key == "speed_kmh" && imperial ? value / RideStore.kmPerMile : value
            result.append(Value(time: p.wallMs, value: shown, segment: run))
        }
        return result
    }

    /// forRide: the lines Ride details' Ride readings graph offers: build()'s eight, then GPS accuracy and distance (off
    /// unless chosen). `ride`, the ride's summary (nil without one), is what the distance line counts from.
    public static func forRide(_ scooter: [RideStore.Point], phone: PhoneTrack?, miles: Bool, fullDetail: Bool = false, inferRegen: Bool = false,
                               ride: RideStore.Summary? = nil) -> [Series] {
        build(scooter, phone: phone, miles: miles, fullDetail: fullDetail, inferRegen: inferRegen)
            + [gpsAccuracy(scooter, phone: phone, miles: miles, fullDetail: fullDetail),
               distance(scooter, phone: phone, miles: miles, fullDetail: fullDetail, ride: ride)]
    }

    /// forRide with Battery temperature (off unless chosen, as GPS accuracy and distance are) after GPS accuracy, so
    /// distance stays last. `temperatureUnit` is the Units setting's temperature_unit ("f" for °F; anything else, nil
    /// included, is °C), read as the charge graph reads it (DisplayTemperature) (#969).
    public static func forRide(_ scooter: [RideStore.Point], phone: PhoneTrack?, miles: Bool, fullDetail: Bool = false, inferRegen: Bool = false,
                               ride: RideStore.Summary? = nil, temperatureUnit: String?) -> [Series] {
        withTemperature(forRide(scooter, phone: phone, miles: miles, fullDetail: fullDetail, inferRegen: inferRegen, ride: ride),
                        scooter, temperatureUnit: temperatureUnit, fullDetail: fullDetail)
    }

    /// forRide()'s lines with Battery temperature from `scooter`'s points added before the last (distance).
    public static func withTemperature(_ forRide: [Series], _ scooter: [RideStore.Point], temperatureUnit: String?, fullDetail: Bool = false) -> [Series] {
        var lines = forRide
        lines.insert(temperature(scooter, temperatureUnit: temperatureUnit, fullDetail: fullDetail), at: Swift.max(0, lines.count - 1))
        return lines
    }

    /// RideChartData.replayTemperatures (#969 round 2, F03): whether a Ride readings panel wants its ride's journal
    /// replayed for the Battery temperature line now: only the inline panel (the expanded one's full load reads the
    /// journal itself), only while it is on screen, only when the rider has the line chosen, and only for a ride that
    /// recorded temperatures whose preview (the saved index's) has none. A panel that stops wanting it cancels its read.
    public static func replayTemperatures(chosen: Bool, expandedPanel: Bool, onScreen: Bool, previewHasTemperatures: Bool,
                                          recordedMaximumC: Double?) -> Bool {
        chosen && !expandedPanel && onScreen && !previewHasTemperatures && recordedMaximumC != nil
    }

    /// Whether a line's chip offers it with data (no "· no data", RideChartData.offersData, #987): its own values, or
    /// Battery temperature on a ride whose summary recorded temperatures (recordedMaximumC) that this panel hasn't read
    /// yet (temperaturesRead false): its preview from the saved index has none, and choosing the line reads them. Once
    /// read, the line's own values decide, so a read that finds none says no data.
    public static func offersData(_ series: Series, recordedMaximumC: Double?, temperaturesRead: Bool) -> Bool {
        series.available || series.key == temperatureKey && recordedMaximumC != nil && !temperaturesRead
    }

    /// True when any of the points carries a battery temperature.
    public static func anyTemperature(_ points: [RideStore.Point]?) -> Bool {
        points?.contains { $0.temperatureC != nil } ?? false
    }

    /// True when the lines already hold the Battery temperature line.
    public static func hasTemperature(_ lines: [Series]) -> Bool { lines.contains { $0.key == temperatureKey } }

    /// The Battery temperature line's key: the journal's own, as the charge graph's Temperature line.
    public static let temperatureKey = "temperature_c"
    /// Its colour, a warm red no other ride line uses, and its pattern slot (10: dashed, index % 3 == 1, as Wheel speed,
    /// Battery % and Energy / distance, whose blue, yellow and grey it stands apart from).
    public static let temperatureColor: UInt32 = 0xffe8675f, temperatureIndex = 10

    /// RideChartData.temperature: the battery's temperature at each scooter point, in °C or °F as the charge graph's
    /// Temperature line (DisplayTemperature.fromCelsius), with its scale (ChartScale.range for a temperature, which may go
    /// below zero). A point without a reading is a break, and a recorded gap stays one (connects()), as the other
    /// scooter lines. A ride that recorded none has no values ("no data").
    public static func temperature(_ scooter: [RideStore.Point], temperatureUnit: String?, fullDetail: Bool = false) -> Series {
        let preference = temperatureUnit ?? ""
        // DisplayTemperature.unit: the symbol as data, as Java writes it.
        let unit = preference == "f" ? "\u{00B0}F" : "\u{00B0}C"
        var values: [Value] = []
        values.reserveCapacity(scooter.count)
        var low = Double.infinity, high = -Double.infinity
        for p in scooter {
            var shown: Double? = p.temperatureC.map { DisplayTemperature.fromCelsius($0, preference) }
            if let s = shown, !s.isFinite { shown = nil }
            if let s = shown { low = RideJava.min(low, s); high = RideJava.max(high, s) }
            values.append(Value(time: p.elapsedMs, value: shown, segment: p.segment))
        }
        if !low.isFinite { low = 0; high = 1 }
        return Series(key: temperatureKey, label: temperatureKey, unit: unit, color: temperatureColor, index: temperatureIndex, values: values,
                      scale: ChartScale.range(metric: temperatureKey, unit: unit, absolute: false, low: low, high: high))
    }

    /// RideChartData.gpsAccuracy: each fix's reported accuracy (metres, or feet for miles), on the scooter's timeline like
    /// the other phone lines, with GpsAccuracy.scale. A recorded GAP is a break, never a zero; a ride without GPS has no
    /// values ("no data").
    public static func gpsAccuracy(_ scooter: [RideStore.Point], phone: PhoneTrack?, miles: Bool, fullDetail: Bool = false) -> Series {
        let samples = phone.map { fullDetail ? $0.fullAccuracy : $0.accuracy } ?? []
        let clocks = ClockIndex(scooter)
        var values: [Value] = [], shown: [Double] = []
        for sample in samples {
            guard let aligned = clocks.align(monoMs: sample.monoMs, wallMs: sample.wallMs, elapsedMs: sample.elapsedMs) else { continue }
            let value = GpsAccuracy.shown(sample.metres, miles)
            values.append(Value(time: aligned, value: value, segment: sample.segment)); shown.append(value)
        }
        return Series(key: GpsAccuracy.key, unit: GpsAccuracy.unit(miles), color: GpsAccuracy.color, index: GpsAccuracy.chartIndex,
                      values: values, scale: GpsAccuracy.scale(shown, feet: miles))
    }

    /// RideChartData.distance: since the ride started, in km (or mi), on the scooter's timeline. The scooter's odometer
    /// draws it when it moved during the ride and never went backwards (the ride's summary decides when it has odometer
    /// readings); otherwise the phone's GPS track draws it, counted as the ride's GPS distance is (distanceSoFarMeters),
    /// and its legend says GPS. One source per line, never mixed; a ride with neither has no values ("no data").
    public static func distance(_ scooter: [RideStore.Point], phone: PhoneTrack?, miles: Bool, fullDetail: Bool = false,
                                ride: RideStore.Summary? = nil) -> Series {
        let unit = miles ? "mi" : "km"
        let perKm = miles ? 1 / RideStore.kmPerMile : 1
        let scooterLine = odometerDistance(scooter, miles: miles, ride: ride)
        var values = scooterLine?.values ?? []
        if scooterLine == nil {
            values = []
            // A track with no distance (no moving step between two fixes) has none to draw: no data, not a flat zero.
            let points: [PhoneTrack.Point] = phone.map { $0.distanceMeters == nil ? [] : fullDetail ? $0.points : $0.preview } ?? []
            let clocks = ClockIndex(scooter)
            for p in points {
                if let aligned = clocks.align(monoMs: p.monoMs, wallMs: p.wallMs, elapsedMs: p.elapsedMs) {
                    values.append(Value(time: aligned, value: p.distanceSoFarMeters / 1000 * perKm, segment: p.segment))
                }
            }
        }
        var high = 0.0
        for v in values { high = RideJava.max(high, v.value!) }
        return Series(key: distanceKey, label: scooterLine == nil ? gpsDistanceLabel : distanceKey, unit: unit, color: distanceColor,
                      index: distanceIndex, values: values, scale: ChartScale.range(metric: distanceKey, unit: unit, absolute: true, low: 0, high: high))
    }

    /// The distance line from the scooter's odometer (RideChartData.distance with no phone track): km or mi since the
    /// ride's first odometer reading. Nil where the GPS track would draw it instead (the odometer never moved or went
    /// backwards); that needs PhoneRideStore.
    public static func odometerDistance(_ scooter: [RideStore.Point], miles: Bool, ride: RideStore.Summary?) -> Series? {
        let perKm = miles ? 1 / RideStore.kmPerMile : 1
        let unit = miles ? "mi" : "km"
        var values: [Value] = []
        var first = ride?.startOdometerKm, previous: Double?, readings = 0
        var backwards = ride?.odometerReset ?? false
        for p in scooter {
            guard let odometer = p.odometerKm, odometer.isFinite else { continue }
            if first == nil { first = odometer }
            if let previous, odometer + 0.000001 < previous { backwards = true }
            if previous == nil || abs(odometer - previous!) > 0.000001 { readings += 1 }
            previous = odometer
            values.append(Value(time: p.elapsedMs, value: RideJava.max(0, odometer - first!) * perKm, segment: p.segment))
        }
        let summed = ride != nil && ride!.startOdometerKm != nil && ride!.endOdometerKm != nil
        let gps = summed ? ride!.odometerReset || ride!.endOdometerKm! <= ride!.startOdometerKm! + 0.000001 || values.isEmpty : readings < 2 || backwards
        if gps { return nil }
        var high = 0.0
        for v in values { high = RideJava.max(high, v.value!) }
        return Series(key: distanceKey, unit: unit, color: distanceColor, index: distanceIndex, values: values,
                      scale: ChartScale.range(metric: distanceKey, unit: unit, absolute: true, low: 0, high: high))
    }

    /// A finished ride's chart preview (RideStore.trend): at most maxPoints of the kept points, evenly spaced, the last
    /// reading included.
    public static func trendPoints(_ a: RideStore.Accumulator, maxPoints: Int = RideStore.maxTrendPoints) -> [RideStore.Point] {
        RideStore.trendPoints(a, maxPoints)
    }
}

extension PhoneTrack {
    /// Track.points: the bounded preview the map and the chart's preview use (every stride-th fix, and the last, at most
    /// about 3000).
    public var preview: [Point] {
        let stride = Swift.max(1, (points.count + 2998) / 2999)
        return points.enumerated().filter { $0.offset % stride == 0 || $0.offset == points.count - 1 }.map(\.element)
    }
}
