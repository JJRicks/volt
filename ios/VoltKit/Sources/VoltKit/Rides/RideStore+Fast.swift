// FAST rows (Volt 2.0.9; RideStore.java's FAST_ROW, Android #1053): the faster readings riding mode shows (FastSpeedReads'
// 0x71 speed, FastPowerReads' 0x72 voltage and current), each kept only once the scooter's next push confirmed it
// (FastRecording). They use the journal's 15 columns and header unchanged and sit right after a frame's COMMIT, written
// just after the frame in a write of their own (RideLibrary.sample), so every older reader (Android 2.0.8 and earlier,
// iPhone builds before this one) skips them as an unknown event without dropping a frame:
//   1,FAST,<utc>,<wall>,<mono landed>,<frame k>,speed_kmh|voltage_v|current_a,<value>,,km/h|V|A,113|114,<mono landed>,,,asked=<mono>
// A reader counts one only when it follows frame k's COMMIT with nothing but FAST rows between, landed at most
// fastMaxAgeMs before frame k and no earlier than the first frame of k's segment, and its value is in range
// (Accumulator.fast). Voltage and current with the same clocks are one pair: one power value.

import Foundation

extension RideStore {
    static let fastRow = "FAST"
    static let fastSpeedCommand = 0x71, fastPowerCommand = 0x72
    /// The oldest a FAST row may be against the frame it follows.
    public static let fastMaxAgeMs: Int64 = 5000
    /// At most this many readings follow one frame (the recorder's own cap is 5 a second per kind).
    static let maxFastPerFrame = 50

    static func fastSpeed(_ kmh: Double) -> Bool { kmh.isFinite && kmh >= 0 && kmh <= 200 }
    static func fastVoltage(_ volts: Double) -> Bool { volts.isFinite && volts > 0 && volts <= 200 }
    static func fastCurrent(_ amps: Double) -> Bool { amps.isFinite && Swift.abs(amps) <= 500 }

    /// One push-confirmed fast reading for RideLibrary.sample: a speed, or a voltage and current pair (RideStore.Fast).
    public struct Fast: Equatable, Sendable {
        public let isSpeed: Bool
        let first, second: Double
        /// When the answer landed and when it was asked (the journal's monotonic clock; asked -1 for unknown).
        public let landedMonoMs, askedMonoMs: Int64
        public static func speed(_ kmh: Double, landedMonoMs: Int64, askedMonoMs: Int64) -> Fast {
            Fast(isSpeed: true, first: kmh, second: .nan, landedMonoMs: landedMonoMs, askedMonoMs: askedMonoMs)
        }
        public static func power(volts: Double, amps: Double, landedMonoMs: Int64, askedMonoMs: Int64) -> Fast {
            Fast(isSpeed: false, first: volts, second: amps, landedMonoMs: landedMonoMs, askedMonoMs: askedMonoMs)
        }
        public var speedKmh: Double { isSpeed ? first : .nan }
        public var voltageV: Double { isSpeed ? .nan : first }
        public var currentA: Double { isSpeed ? .nan : second }
        /// The value is one a reader counts (fastSpeed, fastVoltage, fastCurrent).
        var inRange: Bool { isSpeed ? RideStore.fastSpeed(first) : RideStore.fastVoltage(first) && RideStore.fastCurrent(second) }
        public static func == (a: Fast, b: Fast) -> Bool {
            a.isSpeed == b.isSpeed && a.first.bitPattern == b.first.bitPattern && a.second.bitPattern == b.second.bitPattern
                && a.landedMonoMs == b.landedMonoMs && a.askedMonoMs == b.askedMonoMs
        }
    }

    /// A line of FAST samples on the ride's chart clock (elapsed ms), in journal order; for the expanded chart. Values are
    /// kept as Float, as Java's float[] keeps them (the chart draws the same numbers).
    public struct FastLine: Sendable {
        public private(set) var elapsedMs: [Int64] = []
        public private(set) var values: [Float] = []
        public private(set) var segments: [Int] = []
        /// The index in Detail.points of the frame each sample followed.
        public private(set) var frames: [Int] = []
        public var count: Int { elapsedMs.count }
        public init() {}
        mutating func add(_ at: Int64, _ value: Double, _ segment: Int, _ frame: Int) {
            elapsedMs.append(at); values.append(Float(value)); segments.append(segment); frames.append(frame)
        }
    }

    /// A finished ride's full detail for the expanded chart (RideLibrary.fullDetail; RideStore.Detail): every frame's
    /// point, when each point's speed and voltage/power reading was taken (its push's sensor clock, Int64.min for none),
    /// and the FAST samples per line. A ride without FAST rows has empty lines and charts exactly as fullTrend's points.
    public struct Detail: Sendable {
        public let points: [Point]
        let speedReadMono, electricalReadMono: [Int64]
        public let speed, voltage, power: FastLine
        init(_ a: Accumulator) {
            points = a.points
            speedReadMono = a.speedReads; electricalReadMono = a.electricalReads
            speed = a.fastSpeedLine; voltage = a.fastVoltageLine; power = a.fastPowerLine
        }
        /// For tests: a detail from its parts.
        init(points: [Point], speedReadMono: [Int64], electricalReadMono: [Int64], speed: FastLine, voltage: FastLine, power: FastLine) {
            self.points = points; self.speedReadMono = speedReadMono; self.electricalReadMono = electricalReadMono
            self.speed = speed; self.voltage = voltage; self.power = power
        }
        /// The sensor clock of point i's speed (speed true) or voltage and power reading, Int64.min for none.
        public func readMono(_ i: Int, speed: Bool) -> Int64 { (speed ? speedReadMono : electricalReadMono)[i] }
    }
}

extension RideStore.Accumulator {
    /// A row other than FAST was written or read: no FAST row counts until the next COMMIT.
    func closeFast() { fastOpen = false; fastVoltageMono = Int64.min }
    /// Frame `frame`, just accepted, was committed: the FAST rows right after it may count.
    func committed(_ frame: String) { fastFrame = frame; fastOpen = true; fastVoltageMono = Int64.min }
    /// The mono of the first frame of the segment a frame at mono would be in (accept()'s numbering), changing nothing.
    func nextSegmentStartMono(_ mono: Int64) -> Int64 {
        let starts: Bool = samples == 0 || gaps != frameGaps || mono < lastMono || mono &- lastMono > RideStore.maxIntegrationIntervalMs
        return starts ? mono : segmentStartMono
    }
    /// One FAST row (RideStore.fastRow). It counts only right after its own frame's COMMIT, landed (mono, equal to its
    /// sensor clock) no later than that frame, at most fastMaxAgeMs before it and not before its segment's first frame,
    /// with its own command and a value in range; a current counts with the voltage just before it of the same clocks,
    /// as one pair (power). A voltage is drawn on its own, pair or not. A row that fails is ignored on its own. Counted
    /// readings raise Max speed, peak power and max current (owner, Dec 9 2026: push-confirmed values, as riding mode's
    /// Max takes them); every other figure stays on the frames. A 2.0.9 ride whose saved summary an older build wrote
    /// keeps that push-only Max until its journal changes: RideSummaryStore.analysisVersion was deliberately not raised.
    func fast(_ frame: String, _ key: String, _ value: Double, _ command: Int, _ mono: Int64, _ updated: Int64) {
        if stopped || !fastOpen || frame != fastFrame || updated != mono { return }
        // Wrapping, as Java's long arithmetic: a damaged journal's extreme clocks never trap.
        let age: Int64 = frameMono &- mono
        if age < 0 || age > RideStore.fastMaxAgeMs || mono < segmentStartMono { return }
        let at: Int64 = frameElapsed &- age
        let point = points.count - 1
        if key == "speed_kmh" {
            fastVoltageMono = Int64.min
            if command != RideStore.fastSpeedCommand || !RideStore.fastSpeed(value) { return }
            maxSpeed = RideStore.max(maxSpeed, value)
            if keepAllPoints { fastSpeedLine.add(at, value, frameSegment, point) }
        } else if key == "voltage_v" {
            let valid: Bool = command == RideStore.fastPowerCommand && RideStore.fastVoltage(value)
            fastVoltageMono = valid ? mono : Int64.min
            fastVoltageValue = value
            // Drawn on its own: a voltage whose current row was cut off (a crash, full storage) still counts (#1053 r1, F07).
            if valid && keepAllPoints { fastVoltageLine.add(at, value, frameSegment, point) }
        } else if key == "current_a" {
            let paired: Bool = command == RideStore.fastPowerCommand && RideStore.fastCurrent(value) && fastVoltageMono == mono
            fastVoltageMono = Int64.min
            if !paired { return }
            let power: Double = fastVoltageValue * value
            peakPower = RideStore.max(peakPower, Swift.abs(power)); maxCurrent = RideStore.max(maxCurrent, Swift.abs(value))
            if keepAllPoints { fastPowerLine.add(at, power, frameSegment, point) }
        } else { fastVoltageMono = Int64.min }
    }
}
