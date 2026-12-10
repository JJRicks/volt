// The expanded chart's lines with a ride's FAST samples (Volt 2.0.9; RideChartData.java's fastValues and
// forRide(Detail, ...), Android #1053): Power, Wheel speed and Voltage, when the ride has FAST samples for them, are built
// again with those merged and their 1 Hz readings placed when they were measured. Every other line, and every ride
// without FAST rows, is drawn exactly as forRide(points) draws it. The inline preview never comes here (owner, Dec 9
// 2026, Q3: expanded only).

import Foundation

extension RideChartData {
    /// Detail's FAST line for build()'s line index (0 Power, 1 Wheel speed, 3 Voltage), or nil when it has none.
    static func fastLine(_ detail: RideStore.Detail, _ index: Int) -> RideStore.FastLine? {
        let line: RideStore.FastLine? = index == 0 ? detail.power : index == 1 ? detail.speed : index == 3 ? detail.voltage : nil
        guard let line, line.count > 0 else { return nil }
        return line
    }

    /// Power, Wheel speed or Voltage with the ride's FAST samples. The 1 Hz readings are placed when they were measured
    /// (the frame's time less its reading's age, never before the segment's first frame), each push once (a reading
    /// repeated in later frames, the same sensor clock, is drawn once, with the latest frame's value: a 0x79 sign
    /// correction keeps the clock); otherwise a push drawn up to a second late beside the fast samples would saw the line
    /// at every launch and brake. A frame missing the reading stays at its own time, so the line still breaks there. The
    /// dedupe starts again at each segment (a reboot's equal clock is a new reading). With inferred regen, a FAST power
    /// sample takes its frame's label. Everything is ordered by segment, then time (stable).
    static func fastValues(_ detail: RideStore.Detail, _ index: Int, miles: Bool, regen: [RegenInference.Label]?) -> [Value] {
        let points = detail.points
        guard let fast = fastLine(detail, index) else { return [] }
        let speed = index == 1
        var values: [Value] = []
        values.reserveCapacity(points.count + fast.count)
        var lastRead = Int64.min, segmentStart: Int64 = 0
        var segment = Int.min, lastIndex = -1
        for (position, p) in points.enumerated() {
            if p.segment != segment { segment = p.segment; segmentStart = p.elapsedMs; lastRead = Int64.min; lastIndex = -1 }
            let reading: Double? = index == 0 ? shownPower(p, regen, position) : speed ? p.speedKmh : p.voltageV
            guard let v = reading, v.isFinite else { values.append(Value(time: p.elapsedMs, value: reading, segment: p.segment)); continue }
            let read = detail.readMono(position, speed: speed)
            let shown: Double = speed && miles ? v / RideStore.kmPerMile : v
            if read != Int64.min && read == lastRead {
                let first = values[lastIndex]
                values[lastIndex] = Value(time: first.time, value: shown, segment: first.segment)
                continue
            }
            lastRead = read
            let at: Int64
            if read == Int64.min { at = p.elapsedMs } else {
                let measured: Int64 = p.elapsedMs &- (p.monotonicMs &- read)
                at = Swift.max(segmentStart, Swift.min(p.elapsedMs, measured))
            }
            lastIndex = values.count
            values.append(Value(time: at, value: shown, segment: p.segment))
        }
        for i in 0..<fast.count {
            var v = Double(fast.values[i])
            if speed && miles { v /= RideStore.kmPerMile }
            let frame = fast.frames[i]
            if index == 0, let regen, frame >= 0, frame < regen.count, regen[frame] == .REGEN { v = -Swift.abs(v) }
            values.append(Value(time: fast.elapsedMs[i], value: v, segment: fast.segments[i]))
        }
        let order = values.indices.sorted { a, b in
            let x = values[a], y = values[b]
            if x.segment != y.segment { return x.segment < y.segment }
            if x.time != y.time { return x.time < y.time }
            return a < b
        }
        return order.map { values[$0] }
    }

    /// The expanded chart's lines for a ride's full detail (RideLibrary.fullDetail): forRide()'s full-detail lines (with
    /// Battery temperature), with Power, Wheel speed and Voltage, when the ride has FAST samples for them, built again with
    /// those merged (fastValues). Such a line carries each segment's last frame time, so its readout holds its last
    /// reading up to there (Series.heldAt).
    public static func forRide(detail: RideStore.Detail, phone: PhoneTrack?, miles: Bool, inferRegen: Bool = false,
                               ride: RideStore.Summary? = nil, temperatureUnit: String?) -> [Series] {
        var lines = forRide(detail.points, phone: phone, miles: miles, fullDetail: true, inferRegen: inferRegen, ride: ride,
                            temperatureUnit: temperatureUnit)
        var regen: [RegenInference.Label]?
        var ends: [Int: Int64]?
        for i in lines.indices {
            let line = lines[i]
            guard line.index == 0 || line.index == 1 || line.index == 3, line.key == keys[line.index], fastLine(detail, line.index) != nil else { continue }
            if inferRegen && line.index == 0 && regen == nil { regen = regenLabels(detail.points) }
            if ends == nil {
                var found: [Int: Int64] = [:]
                for p in detail.points { found[p.segment] = Swift.max(found[p.segment] ?? Int64.min, p.elapsedMs) }
                ends = found
            }
            let merged = Series(index: line.index, unit: line.unit, values: fastValues(detail, line.index, miles: miles, regen: line.index == 0 ? regen : nil),
                                segmentEnds: ends)
            merged.directionInferred = line.directionInferred
            lines[i] = merged
        }
        return lines
    }
}
