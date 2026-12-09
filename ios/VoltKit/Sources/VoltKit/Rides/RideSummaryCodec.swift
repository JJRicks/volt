// Port of RideStore.java's encodeState, decodeState, encodePoints and decodePoints: the saved form of a finished journal's
// analysis (RideSummaryStore). The summary is kept as the replay's final accumulator state, so Summary(state) derives
// every field exactly as a replay does; the preview is the replay's own (up to) 600 points. Fields are in Java's fixed
// order and Java's DataOutputStream layout, so the bytes before compression equal Java's (rides-summary-v1.json).
// Add new state to both sides together, with Android, and bump RideSummaryStore.ANALYSIS_VERSION as Android does.

extension RideStore {
    static func encodeState(_ a: Accumulator) throws -> [UInt8] {
        var out = JavaDataOutput()
        try out.utf(a.id); try out.utf(a.scooterId); try out.utf(a.label); try out.utf(a.notes)
        try out.utf(a.stopReason); try out.utf(a.direction.rawValue)
        out.bool(a.stopped); out.bool(a.recovered); out.bool(a.odometerReset)
        out.byte(a.currentSign.state)
        for value in [a.startWall, a.startMono, a.lastWall, a.lastMono, a.elapsed, a.electricalMs, a.speedMs,
                      a.movingMs, a.stationaryMs, a.samples, a.gaps, a.clockDiscontinuities, a.directionChanges, a.confirmedMs,
                      a.unconfirmedMs, a.pointStride, a.movingElectricalMs, a.stationaryElectricalMs, a.unknownMotionElectricalMs,
                      a.readingWall, a.readingMono, a.readingElapsed, a.readingGaps, a.heldMs] { out.long(value) }
        for value in [a.startSoc, a.endSoc, a.startVoltage, a.minVoltage, a.maxVoltage, a.minTemperature,
                      a.maxTemperature, a.startOdo, a.endOdo, a.maxSpeed, a.peakPower, a.maxCurrent] {
            out.bool(value != nil); if let value { out.double(value) }
        }
        for value in [a.throughputWh, a.drawWh, a.regeneratedWh, a.speedDistance, a.movingDistance,
                      a.movingThroughputWh, a.stationaryThroughputWh, a.unknownMotionThroughputWh, a.heldDrawWh, a.heldRegeneratedWh] {
            out.double(value)
        }
        // Rule 3's last motion (the no-motion stop's shown end); a finished journal needs no other motion state.
        for value in [a.motionWall, a.motionElapsed, a.motionGaps] { out.long(value) }
        return out.bytes
    }

    /// The finished state saved by encodeState, or nil when it is for another ride or not finished. Throws when damaged
    /// (cut short, trailing bytes, an unknown direction, bad modified UTF-8).
    static func decodeState(_ data: [UInt8], expectedId: String) throws -> Accumulator? {
        var r = JavaDataInput(data)
        let id = try r.utf(), scooterId = try r.utf(), label = try r.utf(), notes = try r.utf(), stopReason = try r.utf()
        guard let direction = CurrentDirection(rawValue: try r.utf()) else { throw RideSummaryFailure.damaged }
        let stopped = try r.bool(), recovered = try r.bool(), odometerReset = try r.bool()
        let currentSignState = Int(try r.byte())
        var l = [Int64](repeating: 0, count: 24)
        for i in l.indices { l[i] = try r.long() }
        var d = [Double?](repeating: nil, count: 12)
        for i in d.indices { d[i] = try r.bool() ? try r.double() : nil }
        var e = [Double](repeating: 0, count: 10)
        for i in e.indices { e[i] = try r.double() }
        var still = [Int64](repeating: 0, count: 3)
        for i in still.indices { still[i] = try r.long() }
        guard r.atEnd else { throw RideSummaryFailure.damaged }
        guard id == expectedId, stopped else { return nil }
        let a = Accumulator(id: id, scooterId: scooterId, label: label, wall: l[0], mono: l[1])
        a.notes = notes; a.stopReason = stopReason; a.direction = direction; a.currentSign = PowerSign(state: currentSignState)
        a.stopped = true; a.recovered = recovered; a.odometerReset = odometerReset
        // The saved state keeps no warning codes (its layout is shared with Android): RideLibrary.withWarningCodes replays.
        a.warningsKnown = false
        a.lastWall = l[2]; a.lastMono = l[3]; a.elapsed = l[4]; a.electricalMs = l[5]; a.speedMs = l[6]; a.movingMs = l[7]
        a.stationaryMs = l[8]; a.samples = l[9]; a.gaps = l[10]; a.clockDiscontinuities = l[11]; a.directionChanges = l[12]
        a.confirmedMs = l[13]; a.unconfirmedMs = l[14]; a.pointStride = l[15]; a.movingElectricalMs = l[16]
        a.stationaryElectricalMs = l[17]; a.unknownMotionElectricalMs = l[18]; a.readingWall = l[19]; a.readingMono = l[20]
        a.readingElapsed = l[21]; a.readingGaps = l[22]; a.heldMs = l[23]
        a.startSoc = d[0]; a.endSoc = d[1]; a.startVoltage = d[2]; a.minVoltage = d[3]; a.maxVoltage = d[4]
        a.minTemperature = d[5]; a.maxTemperature = d[6]; a.startOdo = d[7]; a.endOdo = d[8]; a.maxSpeed = d[9]
        a.peakPower = d[10]; a.maxCurrent = d[11]
        a.throughputWh = e[0]; a.drawWh = e[1]; a.regeneratedWh = e[2]; a.speedDistance = e[3]; a.movingDistance = e[4]
        a.movingThroughputWh = e[5]; a.stationaryThroughputWh = e[6]; a.unknownMotionThroughputWh = e[7]; a.heldDrawWh = e[8]
        a.heldRegeneratedWh = e[9]
        a.motionWall = still[0]; a.motionElapsed = still[1]; a.motionGaps = still[2]
        return a
    }

    /// Column by column, so deflate finds the repeats: each clock is a difference from the previous point, and each reading
    /// is its bits XORed with the previous point's reading of the same kind (exact, unlike rounding).
    static func encodePoints(_ points: [Point]) -> [UInt8] {
        var out = JavaDataOutput()
        out.int(Int32(truncatingIfNeeded: points.count))
        for column in [\Point.wallMs, \Point.monotonicMs, \Point.elapsedMs, \Point.speedCoverageMs] {
            var previous: Int64 = 0
            for p in points { out.long(p[keyPath: column] &- previous); previous = p[keyPath: column] }
        }
        var segment: Int32 = 0
        for p in points { let now = Int32(truncatingIfNeeded: p.segment); out.int(now &- segment); segment = now }
        for column in readingColumns {
            var bits: UInt64 = 0
            for p in points {
                let value = p[keyPath: column]
                out.bool(value != nil)
                if let value { let now = value.bitPattern; out.long(Int64(bitPattern: now ^ bits)); bits = now }
            }
        }
        return out.bytes
    }
    private static let readingColumns = [\Point.voltageV, \Point.powerW, \Point.speedKmh, \Point.batteryPercent, \Point.odometerKm, \Point.chargingState]

    /// encodePoints' points; throws when damaged (a size outside 0...600, cut short, trailing bytes).
    static func decodePoints(_ data: [UInt8]) throws -> [Point] {
        var r = JavaDataInput(data)
        let n = Int(try r.int())
        guard n >= 0, n <= maxTrendPoints else { throw RideSummaryFailure.damaged }
        var clocks = [[Int64]](repeating: [Int64](repeating: 0, count: n), count: 4)
        for c in 0..<4 { var value: Int64 = 0; for i in 0..<n { value = value &+ (try r.long()); clocks[c][i] = value } }
        var segments = [Int32](repeating: 0, count: n)
        var segment: Int32 = 0
        for i in 0..<n { segment = segment &+ (try r.int()); segments[i] = segment }
        var readings = [[Double?]](repeating: [Double?](repeating: nil, count: n), count: 6)
        for k in 0..<6 {
            var bits: UInt64 = 0
            for i in 0..<n where try r.bool() { bits ^= UInt64(bitPattern: try r.long()); readings[k][i] = Double(bitPattern: bits) }
        }
        guard r.atEnd else { throw RideSummaryFailure.damaged }
        return (0..<n).map { i in
            Point(wallMs: clocks[0][i], monotonicMs: clocks[1][i], elapsedMs: clocks[2][i], segment: Int(segments[i]),
                  speedCoverageMs: clocks[3][i], voltageV: readings[0][i], powerW: readings[1][i], speedKmh: readings[2][i],
                  batteryPercent: readings[3][i], odometerKm: readings[4][i], chargingState: readings[5][i])
        }
    }
}
