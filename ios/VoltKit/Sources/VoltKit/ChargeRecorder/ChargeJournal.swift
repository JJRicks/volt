// Port of ChargeSessionStore.java's saved-recording side: the journal format ("charge-v1"/"charge-v2" lines), reading a
// journal back (Session), what a recording teaches (Session.evidence, FinishingCurve.from, the plug-in catch-up, the
// scooter's own jump, usable-capacity steps, gauge charge), its one-line Facts, the id's label marks, and the gzip
// container Android keeps finished journals in. No Bluetooth, no screens. The Java is the specification; the parity
// cases (ios/Parity/charge-recorder-v1.json) come from it.
import Foundation

extension ChargeSessionStore {
    public static let SAMPLE_INTERVAL_MS: Int64 = 10000, MAX_FRAME_AGE_MS: Int64 = 5000, MAX_GAP_MS: Int64 = 25000
    public static let MAX_SESSION_MS: Int64 = 18 * 60 * 60 * 1000, MAX_FILE_BYTES: Int64 = 3_500_000
    public static let MAX_SAMPLES = 6500, MAX_PAUSES = 24
    /// The saved recordings' budget on disk, measured on the compressed files (the running journal aside).
    public static let BUDGET_BYTES: Int64 = 150 * 1024 * 1024
    public static let MAX_RECORDINGS = 1000
    public static let PAUSE_RELEASE_GRACE_MS: Int64 = 2 * 60_000
    public static let CHARGER_PAUSE_MAX_MS: Int64 = 30 * 60_000
    static let MIN_BINS = 10
    static let JUMP_MIN_FAST = 3
    static let JUMP_FAST_MS: Int64 = 30000, JUMP_HELD_MS: Int64 = 45000
    static let JUMP_RATIO = 3.0, JUMP_CURRENT = 0.25, JUMP_DIP = 0.5
    static let CATCH_UP_MS: Int64 = 5 * 60_000
    static let CATCH_UP_BELOW = 80.0, CATCH_UP_POWER = 0.25
    static let GAUGE_CHARGE_MAX_STEP_MS: Int64 = 30 * 60000
    static let GAUGE_CHARGE_GAP_MS: Int64 = 30000
    static let BASELINE_COMPARE_LEVELS = 3, BASELINE_COMPARE_BELOW = 90
    /// The battery temperatures (C, inclusive) a fast charge learns from: 68–100 F.
    public static let LEARN_MIN_C = 20.0, LEARN_MAX_C = 38.0

    /// Why a recording ended: the journal's "end," line, by name.
    public enum Stop: String, CaseIterable, Sendable {
        case stopped = "STOPPED", complete = "COMPLETE", chargingEnded = "CHARGING_ENDED", disconnected = "DISCONNECTED",
             profileChanged = "PROFILE_CHANGED", readingsStopped = "READINGS_STOPPED", limit = "LIMIT", error = "ERROR",
             processEnded = "PROCESS_ENDED", interrupted = "INTERRUPTED", recoveryTimeout = "RECOVERY_TIMEOUT",
             connectionFailed = "CONNECTION_FAILED", bluetoothOff = "BLUETOOTH_OFF", permissionLost = "PERMISSION_LOST",
             identityChanged = "IDENTITY_CHANGED"
    }

    /// What chargerStopped decided.
    public enum ChargerOff: String, Sendable { case paused = "PAUSED", waiting = "WAITING", ended = "ENDED" }

    /// What an automatic recording's id also records about its label (Volt 2.0.1 and later), for audit.
    public struct LabelAudit: Equatable, Sendable {
        public let setting, detected: Charger?
        /// The recording started as the scooter's stock baseline.
        public let baseline: Bool
    }

    /// Which automatic recordings are kept: ranMs from start to last saved sample, gainedPoints from first to last.
    public typealias AutomaticRules = (_ ranMs: Int64, _ gainedPoints: Double) -> Bool

    /// One reading as the recorder sees it: a value, when it arrived (monotonic ms) and the frame command it came in.
    public struct Value: Sendable {
        public let value: Double?
        public let mono: Int64
        public let source: Int
        public init(_ value: Double?, mono: Int64, source: Int) { self.value = value; self.mono = mono; self.source = source }
    }

    /// The readings a charge sample is made from (ScooterService.chargeFrame).
    public struct Frame: Sendable {
        public let wall, mono: Int64
        public let state, soc, voltage, current, temperature: Value?
        public init(wall: Int64, mono: Int64, state: Value?, soc: Value?, voltage: Value?, current: Value?, temperature: Value?) {
            self.wall = wall; self.mono = mono; self.state = state; self.soc = soc; self.voltage = voltage; self.current = current
            self.temperature = temperature
        }
        public func usable() -> Bool { fresh(state, mono) && state!.value! == 1 && measurementsUsable() }
        public func usableCompletion() -> Bool {
            fresh(state, mono) && (state!.value! == 0 || state!.value! == 1) && measurementsUsable() && soc!.value! == 100
        }
        public func usableChargingEnded() -> Bool { fresh(state, mono) && state!.value! == 0 && measurementsUsable() }
        private func measurementsUsable() -> Bool {
            guard wall > 0 && mono > 0 && fresh(soc, mono) && between(soc!.value!, 0, 100) && fresh(voltage, mono)
                    && between(voltage!.value!, 1, 100) && fresh(current, mono) && abs(current!.value!) <= 30 else { return false }
            let v = voltage!, c = current!
            return v.mono == c.mono && v.source == c.source && v.value! * abs(c.value!) <= 3000
        }
    }

    /// A reading at most MAX_FRAME_AGE_MS old, with a finite value from a known frame.
    public static func fresh(_ value: Value?, _ now: Int64) -> Bool {
        guard let value, let v = value.value else { return false }
        return v.isFinite && value.source >= 0 && value.mono > 0 && now >= value.mono && now &- value.mono <= MAX_FRAME_AGE_MS
    }
    static func between(_ value: Double, _ low: Double, _ high: Double) -> Bool { value.isFinite && value >= low && value <= high }

    // MARK: - Ids and labels

    /// Null for a manual recording's id or file name.
    public static func labelSource(_ id: String?) -> LabelSource? {
        guard let id else { return nil }
        let u = Array(id.utf16)
        guard u.count >= 36, u[8] == 0x2d, u[13] == 0x2d else { return nil }
        switch u[14] {
        case 0x61: return .chosen
        case 0x62: return .detected
        case 0x63: return .guess
        case 0x64: return .setting
        default: return nil
        }
    }
    private static let BASELINE_DIGIT: UInt16 = 0x33
    /// Null for a manual recording, an automatic one saved before the audit existed, or a malformed id.
    public static func labelAudit(_ id: String?) -> LabelAudit? {
        guard labelSource(id) != nil, let id else { return nil }
        let u = Array(id.utf16)
        guard u.count >= 36, u[18] == 0x2d, auditDigit(u[19]) >= 0, auditDigit(u[20]) >= 0 || u[20] == BASELINE_DIGIT else { return nil }
        return LabelAudit(setting: auditCharger(u[19]), detected: auditCharger(u[20]), baseline: u[20] == BASELINE_DIGIT)
    }
    public static func baseline(_ id: String?) -> Bool { labelAudit(id)?.baseline ?? false }
    private static func auditDigit(_ digit: UInt16) -> Int { digit >= 0x30 && digit <= 0x32 ? Int(digit) - 0x30 : -1 }
    private static func auditCharger(_ digit: UInt16) -> Charger? { digit == 0x31 ? .stock : digit == 0x32 ? .highSpeed : nil }
    private static func auditChar(_ charger: Charger?) -> UInt16 { charger == nil ? 0x30 : charger == .stock ? 0x31 : 0x32 }
    static func ordinal(_ source: LabelSource) -> UInt16 {
        switch source { case .chosen: return 0; case .detected: return 1; case .guess: return 2; case .setting: return 3 }
    }
    static func replacing(_ id: String, _ changes: [Int: UInt16]) -> String {
        var u = Array(id.utf16.prefix(36))
        for (index, unit) in changes { u[index] = unit }
        return String(decoding: u, as: UTF16.self)
    }
    static func automaticId(_ id: String, _ source: LabelSource) -> String { replacing(id, [14: 0x61 + ordinal(source)]) }
    static func auditId(_ id: String, _ setting: Charger?, _ detected: Charger?) -> String {
        replacing(id, [19: auditChar(setting), 20: auditChar(detected)])
    }
    static func baselineId(_ id: String) -> String { replacing(id, [20: BASELINE_DIGIT]) }

    /// A label the owner gave: a manual recording's charger, one chosen during an automatic recording, or the setting's.
    static func ownersLabel(_ id: String) -> Bool {
        let source = labelSource(id)
        return source == nil || source == .chosen || source == .setting
    }
    /// Whether a saved recording may teach its charger's curve.
    public static func learnsCurve(_ id: String) -> Bool { labelSource(id) != .guess || baseline(id) }
    /// Whether a reading on this charger at this battery temperature may teach a learned curve.
    public static func learnsAtTemperature(_ charger: Charger?, _ batteryC: Double?) -> Bool {
        guard charger == .highSpeed, let batteryC, batteryC.isFinite else { return true }
        return batteryC >= LEARN_MIN_C && batteryC <= LEARN_MAX_C
    }
    /// A learned curve's key: profile and charger.
    public static func key(_ profile: String, _ charger: Charger) -> String { profile + ":" + charger.rawValue }

    static func median(_ values: [Double]) -> Double {
        let sorted = values.sorted()
        let middle = sorted.count / 2
        return sorted.count % 2 == 1 ? sorted[middle] : (sorted[middle - 1] + sorted[middle]) / 2
    }
    /// Java's Math.abs on a long (Long.MIN_VALUE stays negative).
    @inline(__always) static func labs(_ x: Int64) -> Int64 { x == .min ? .min : abs(x) }

    // MARK: - A saved journal

    /// One saved sample ("s," line).
    public struct Point: Equatable, Sendable {
        public let wall, mono: Int64
        public let soc, voltage, current, signedPower: Double
        /// |signedPower|.
        public let power: Double
        public let temperature: Double?
        public let gap: Bool
        public let estimate: Estimate?
        init(wall: Int64, mono: Int64, soc: Double, voltage: Double, current: Double, signedPower: Double, temperature: Double?, gap: Bool,
             estimate: Estimate?) {
            self.wall = wall; self.mono = mono; self.soc = soc; self.voltage = voltage; self.current = current
            self.signedPower = signedPower; self.power = abs(signedPower); self.temperature = temperature; self.gap = gap
            self.estimate = estimate
        }
    }

    /// A schedule or charger pause: its start, its end (0 while it was still open) and whether the charger itself stopped.
    public struct Pause: Equatable, Sendable {
        public let startWall, startMono: Int64
        public internal(set) var endWall: Int64 = 0, endMono: Int64 = 0
        public let charger: Bool
    }

    /// A saved journal read back (Java's Session).
    public struct Session: Sendable {
        public internal(set) var profile = ""
        public internal(set) var charger: Charger = .stock
        public internal(set) var stop: Stop?
        public internal(set) var startedWall: Int64 = 0, startedMono: Int64 = 0
        public internal(set) var format = 0
        public internal(set) var points: [Point] = []
        public internal(set) var pauses: [Pause] = []

        /// Reads a plain journal. Nil when it is no readable recording, exactly where Java's read returns null.
        public static func parse(_ plain: Data) -> Session? {
            if Int64(plain.count) > MAX_FILE_BYTES + 1024 { return nil }
            var session = Session()
            var lines = 0
            var sawHeader = false
            for line in ChargeJava.lines(String(decoding: plain, as: UTF8.self)) {
                lines += 1
                if lines > MAX_SAMPLES + 3 + 2 * MAX_PAUSES || ChargeJava.length(line) > 512 { return nil }
                let parts = line.components(separatedBy: ",")
                if lines == 1 {
                    guard parts.count == 5, parts[0] == "charge-v1" || parts[0] == "charge-v2", ChargeJava.validProfile(parts[1]),
                          let charger = Charger(rawValue: parts[2]), let wall = ChargeJava.parseLong(parts[3]),
                          let mono = ChargeJava.parseLong(parts[4]) else { return nil }
                    session.format = parts[0] == "charge-v1" ? 1 : 2; session.profile = parts[1]; session.charger = charger
                    session.startedWall = wall; session.startedMono = mono; sawHeader = true
                    if wall <= 0 || mono <= 0 || wall > Int64.max - MAX_SESSION_MS || mono > Int64.max - MAX_SESSION_MS { return nil }
                } else if parts.count == 2 && parts[0] == "end" {
                    guard session.stop == nil, let stop = Stop(rawValue: parts[1]) else { return nil }
                    session.stop = stop
                } else if parts.count == 4 && parts[0] == "p" && session.format == 2 && session.stop == nil {
                    guard let wall = ChargeJava.parseLong(parts[1]), let mono = ChargeJava.parseLong(parts[2]) else { return nil }
                    let charger = parts[3] == "2", begins = charger || parts[3] == "1"
                    let isOpen = session.pauses.last.map { $0.endMono == 0 } ?? false
                    if wall <= 0 || mono <= 0 || !(begins || parts[3] == "0") || begins == isOpen { return nil }
                    if begins {
                        if session.pauses.count >= MAX_PAUSES { return nil }
                        session.pauses.append(Pause(startWall: wall, startMono: mono, charger: charger))
                    } else {
                        if mono < session.pauses[session.pauses.count - 1].startMono { return nil }
                        session.pauses[session.pauses.count - 1].endWall = wall
                        session.pauses[session.pauses.count - 1].endMono = mono
                    }
                } else if parts.count == (session.format == 1 ? 9 : 16) && parts[0] == "s" && session.stop == nil {
                    if session.points.count >= MAX_SAMPLES { return nil }
                    guard let wall = ChargeJava.parseLong(parts[1]), let mono = ChargeJava.parseLong(parts[2]),
                          let soc = ChargeJava.parseDouble(parts[3]), let volts = ChargeJava.parseDouble(parts[4]),
                          let amps = ChargeJava.parseDouble(parts[5]), let power = ChargeJava.parseDouble(parts[6]) else { return nil }
                    if wall <= 0 || mono <= 0 || !between(soc, 0, 100) || !between(volts, 1, 100) || !between(amps, -30, 30)
                        || !between(power, -3000, 3000) || abs(volts * amps - power) > 0.001 || !(parts[8] == "0" || parts[8] == "1") { return nil }
                    var temperature: Double?
                    if !parts[7].isEmpty {
                        guard let t = ChargeJava.parseDouble(parts[7]), between(t, -40, 100) else { return nil }
                        temperature = t
                    }
                    session.points.append(Point(wall: wall, mono: mono, soc: soc, voltage: volts, current: amps, signedPower: power,
                                                temperature: temperature, gap: parts[8] == "1",
                                                estimate: session.format == 1 ? nil : readEstimate(parts)))
                } else { return nil }
            }
            return sawHeader ? session : nil
        }

        /// A corrupt optional prediction must not erase sound raw measurements or learned evidence.
        static func readEstimate(_ parts: [String]) -> Estimate? {
            func optional(_ value: String) -> Double?? {
                if value.isEmpty { return .some(nil) }
                guard let number = ChargeJava.parseDouble(value), number.isFinite else { return .none }
                return .some(number)
            }
            guard let full = optional(parts[10]), let limit = optional(parts[11]), let target = optional(parts[12]),
                  let sessions = ChargeJava.parseInt(parts[15]) else { return nil }
            if let full, full < 0 { return nil }
            if let limit, limit < 0 { return nil }
            if let target, target <= 0 || target > 100 { return nil }
            if sessions < 0 || sessions > LEARN_SESSIONS { return nil }
            let fullSource: Source?, limitSource: Source?
            if parts[13].isEmpty { fullSource = nil } else { guard let s = Source(rawValue: parts[13]) else { return nil }; fullSource = s }
            if parts[14].isEmpty { limitSource = nil } else { guard let s = Source(rawValue: parts[14]) else { return nil }; limitSource = s }
            guard validVersion(parts[9]) else { return nil }
            return Estimate(version: parts[9], remainingMinutesToFull: full, remainingMinutesToLimit: limit, targetPercent: target,
                            fullSource: fullSource, limitSource: limitSource, learnedSessions: sessions)
        }

        func pausedMs(_ from: Int64, _ to: Int64, kind: Bool? = nil) -> Int64 {
            var total: Int64 = 0
            for pause in pauses where kind == nil || pause.charger == kind! {
                total &+= Swift.max(0, Swift.min(pause.endMono == 0 ? to : pause.endMono, to) &- Swift.max(pause.startMono, from))
            }
            return total
        }

        /// The observed displayed 100%'s time, or nil.
        public func observedCompletion() -> Int64? {
            if stop != .complete || points.count < 2 { return nil }
            var previous = startedMono - 1
            for point in points {
                if point.mono < startedMono || point.mono <= previous || point.mono &- startedMono > MAX_SESSION_MS { return nil }
                previous = point.mono
            }
            let end = points[points.count - 1], before = points[points.count - 2]
            return end.soc == 100 && before.soc < 100 && !end.gap && end.mono &- before.mono <= MAX_GAP_MS ? end.mono : nil
        }

        private static func continuous(_ previous: Point?, _ point: Point) -> Bool {
            guard let previous else { return false }
            return !point.gap && point.mono > previous.mono && point.mono &- previous.mono <= MAX_GAP_MS
                && labs((point.wall &- previous.wall) &- (point.mono &- previous.mono)) <= 2000
        }

        /// FinishingCurve.from: the complete finish after the last break, and whether a break came before it.
        func finishing(normalTemperatures: Bool) -> (curve: FinishingCurve, recovered: Bool)? {
            if stop != .complete || points.count < 61 || points[points.count - 1].soc != 100 { return nil }
            var start = -1
            var recovered = false
            for i in 1..<points.count {
                let before = points[i - 1], point = points[i]
                if point.gap || point.mono <= before.mono || point.mono &- before.mono > MAX_GAP_MS
                    || labs((point.wall &- before.wall) &- (point.mono &- before.mono)) > 2000
                    || point.soc < before.soc || point.soc - before.soc > 1
                    || point.soc != point.soc.rounded(.down) || before.soc != before.soc.rounded(.down)
                    || before.soc >= 100 || before.power < 1 || (point.soc < 100 && point.power < 1) {
                    start = -1; recovered = true; continue
                }
                if normalTemperatures && (!learnsAtTemperature(charger, point.temperature) || !learnsAtTemperature(charger, before.temperature)) {
                    start = -1; continue
                }
                if start < 0 && point.soc > before.soc { start = i }
            }
            if start < 0 || points.count - start < 61 || 100 - points[start].soc < 10
                || points[points.count - 1].mono &- points[start].mono < 600000 { return nil }
            let finish = points[start...].map { FinishPoint(mono: $0.mono, soc: $0.soc, power: $0.power, voltage: $0.voltage) }
            guard let curve = FinishingCurve(points: finish) else { return nil }
            return (curve, recovered)
        }

        /// What this recording teaches a curve, or nil when it does not qualify (Java's Session.evidence).
        public func evidence() -> Evidence? {
            if stop == nil || stop == .interrupted || stop == .processEnded || stop == .error || points.count < 61 { return nil }
            let whole = finishing(normalTemperatures: false)
            var minutes = [Double](repeating: .nan, count: 100), watts = [Double](repeating: .nan, count: 100)
            var outsideTemperature = [Bool](repeating: false, count: 100)
            var repeated = [Bool](repeating: false, count: 100), outsideBins = [Bool](repeating: false, count: 100)
            var powerSamples: [Double] = []
            var previous: Point?
            var anchorSoc = Double.nan
            var anchorTime: Int64 = 0, covered: Int64 = 0
            var bins = 0
            var outside = false
            var kept: [(bin: Int, mono: Int64)] = []
            for point in points {
                let continuous = Self.continuous(previous, point)
                if !continuous || previous != nil && (point.soc < previous!.soc || point.soc - previous!.soc > 1) {
                    anchorSoc = .nan; anchorTime = 0; powerSamples.removeAll(); outside = false
                } else { covered &+= point.mono &- previous!.mono }
                if continuous && point.soc > previous!.soc {
                    if anchorSoc.isFinite && point.soc - anchorSoc == 1 && anchorSoc == anchorSoc.rounded(.down) {
                        let bin = chInt(anchorSoc)
                        let span = Double(point.mono &- anchorTime) / 60000
                        if bin >= 0 && bin < 100 && span >= 0.5 && span <= 90 && !repeated[bin] {
                            if minutes[bin].isFinite { minutes[bin] = .nan; watts[bin] = .nan; repeated[bin] = true; bins -= 1 }
                            else {
                                minutes[bin] = span
                                if powerSamples.count >= 3 { watts[bin] = median(powerSamples) }
                                bins += 1; kept.append((bin, point.mono))
                            }
                            if outside || !learnsAtTemperature(charger, point.temperature) { outsideBins[bin] = true }
                        }
                    }
                    anchorSoc = point.soc; anchorTime = point.mono; powerSamples.removeAll(); outside = false
                }
                if point.soc == anchorSoc {
                    powerSamples.append(point.power)
                    if !learnsAtTemperature(charger, point.temperature) { outside = true }
                }
                previous = point
            }
            let first = points[0].mono, last = points[points.count - 1].mono
            let elapsed = last &- first &- pausedMs(first, last)
            let binsQualified = bins >= MIN_BINS && elapsed >= 600000 && Double(covered) >= Double(elapsed) * 0.9
                || whole != nil && !whole!.recovered
            if !binsQualified {
                minutes = [Double](repeating: .nan, count: 100); watts = [Double](repeating: .nan, count: 100)
            }
            let qualified = whole != nil || binsQualified
            Self.catchUp(&minutes, &watts, kept, first)
            for bin in 0..<100 where outsideBins[bin] {
                if binsQualified && minutes[bin].isFinite { outsideTemperature[bin] = true }
                minutes[bin] = .nan; watts[bin] = .nan
            }
            var finishingCurve = whole?.curve
            if whole != nil && charger == .highSpeed { finishingCurve = finishing(normalTemperatures: true)?.curve }
            guard qualified, var result = Evidence(minutes: minutes, watts: watts, finishing: finishingCurve) else { return nil }
            result.outsideTemperature = outsideTemperature
            result.jump = jump()
            return result
        }

        private static func catchUp(_ minutes: inout [Double], _ watts: inout [Double], _ kept: [(bin: Int, mono: Int64)], _ first: Int64) {
            var after = 0
            while after < kept.count && kept[after].mono &- first <= CATCH_UP_MS { after += 1 }
            if after == 0 || after >= kept.count { return }
            let next = kept[after].bin
            if kept[after - 1].bin != next - 1 || !minutes[next].isFinite || !watts[next].isFinite { return }
            let held = minutes[next], power = watts[next]
            for i in 0..<after {
                let bin = kept[i].bin
                if Double(bin) < CATCH_UP_BELOW && minutes[bin].isFinite && minutes[bin] * JUMP_RATIO <= held
                    && watts[bin].isFinite && abs(watts[bin] - power) <= power * CATCH_UP_POWER {
                    minutes[bin] = .nan; watts[bin] = .nan
                }
            }
        }

        /// The scooter's own battery-percent jump, {from, to}, or nil (display only).
        func jump() -> [Int]? {
            // {level, entered mono (-1: not entered by a step), left mono, index of its first reading, index of the step out}
            var held: [[Int64]] = []
            var best: [Int]?
            var open: [Int64]?
            var previous: Point?
            for i in 0...points.count {
                let point: Point? = i < points.count ? points[i] : nil
                var continuous = false
                if let point, let previous {
                    continuous = Self.continuous(previous, point) && point.soc >= previous.soc && point.soc - previous.soc <= 1
                }
                if !continuous {
                    if let current = open { best = Self.widest(best, jumpIn(held, current)) }
                    held.removeAll()
                    if let point, point.soc == point.soc.rounded(.down) {
                        open = [Int64(point.soc), -1, point.mono, Int64(i), Int64(i)]
                    } else { open = nil }
                } else if point!.soc > previous!.soc {
                    if var current = open { current[2] = point!.mono; current[4] = Int64(i); held.append(current) }
                    if point!.soc == point!.soc.rounded(.down) && previous!.soc == previous!.soc.rounded(.down) {
                        open = [Int64(point!.soc), point!.mono, point!.mono, Int64(i), Int64(i)]
                    } else { open = nil; held.removeAll() }
                } else if open != nil { open![2] = point!.mono }
                previous = point
            }
            return best
        }

        private func jumpIn(_ held: [[Int64]], _ open: [Int64]) -> [Int]? {
            var best: [Int]?
            var core = 0
            while core + JUMP_MIN_FAST <= held.count {
                defer { core += 1 }
                var fast = true
                for k in core..<(core + JUMP_MIN_FAST) where !(Self.dwell(held[k]) < JUMP_FAST_MS) { fast = false }
                if !fast { continue }
                var start = core, end = core + JUMP_MIN_FAST - 1
                while start > 0 && Self.dwell(held[start - 1]) < JUMP_HELD_MS { start -= 1 }
                while end + 1 < held.count && Self.dwell(held[end + 1]) < JUMP_HELD_MS { end += 1 }
                core = end
                if start == 0 { continue }
                let before = held[start - 1]
                if before[1] < 0 { continue }
                var total: Int64 = 0
                for k in start...end { total &+= Self.dwell(held[k]) }
                let average = Double(total) / Double(end - start + 1)
                if Self.dwell(before) < JUMP_HELD_MS || Double(Self.dwell(before)) < average * JUMP_RATIO { continue }
                let after = end + 1 < held.count ? held[end + 1] : open
                if after[0] < 100 && after[2] &- after[1] < JUMP_HELD_MS { continue }
                let from = held[start][1], to = held[end][2]
                if pausedMs(from, to) > 0 { continue }
                var reference: [Double] = [], during: [Double] = []
                var k = Int(before[3])
                while k < Int(before[4]) { reference.append(abs(points[k].current)); k += 1 }
                let steady = reference.isEmpty ? 0 : median(reference)
                if !(steady > 0) { continue }
                var charging = true
                k = Int(held[start][3])
                while k < Int(held[end][4]) {
                    let point = points[k], amps = abs(point.current)
                    if !(point.power >= 1 && amps >= steady * JUMP_DIP) { charging = false }
                    during.append(amps); k += 1
                }
                if !charging || during.isEmpty { continue }
                let typical = median(during)
                if typical < steady * (1 - JUMP_CURRENT) || typical > steady * (1 + JUMP_CURRENT) { continue }
                best = Self.widest(best, [Int(before[0]), Int(after[0])])
            }
            return best
        }
        private static func dwell(_ percent: [Int64]) -> Int64 { percent[1] < 0 ? Int64.max : percent[2] &- percent[1] }
        private static func widest(_ a: [Int]?, _ b: [Int]?) -> [Int]? {
            guard let a else { return b }
            guard let b else { return a }
            return b[1] - b[0] > a[1] - a[0] ? b : a
        }

        /// {ampere-hours, steps} over whole-percent steps below UsableCapacity.BULK_LIMIT (Java's usableSteps).
        public func usableSteps() -> [Double] {
            var total = 0.0, ah = 0.0, level = Double.nan
            var steps = 0
            var entered = false, counts = true
            var previous: Point?
            for point in points {
                var continuous = false
                if let previous {
                    continuous = Self.continuous(previous, point) && point.soc >= previous.soc && point.soc - previous.soc <= 1
                }
                if !continuous {
                    level = point.soc; entered = false; ah = 0; counts = learnsAtTemperature(charger, point.temperature); previous = point; continue
                }
                ah += Double(point.mono &- previous!.mono) / 3600000 * (abs(previous!.current) + abs(point.current)) / 2
                counts = counts && learnsAtTemperature(charger, point.temperature)
                if point.soc > level {
                    if entered && level == level.rounded(.down) && point.soc <= UsableCapacity.BULK_LIMIT && counts { total += ah; steps += 1 }
                    level = point.soc; entered = true; ah = 0; counts = learnsAtTemperature(charger, point.temperature)
                }
                previous = point
            }
            return [total, Double(steps)]
        }

        /// {Ah, gauge points} from a completed charge's first percentage change to its first displayed 100%, or nil.
        public func gaugeCharge() -> [Double]? {
            if stop != .complete || points.count < 2 { return nil }
            var start = -1
            var ah = 0.0
            for i in 1..<points.count {
                let a = points[i - 1], b = points[i]
                if b.gap && b.mono &- a.mono > GAUGE_CHARGE_GAP_MS { start = -1; ah = 0; continue }
                if start < 0 { if b.soc > a.soc { start = i }; continue }
                let step = b.mono &- a.mono
                if step <= 0 || step > GAUGE_CHARGE_MAX_STEP_MS || !a.current.isFinite || !b.current.isFinite { return nil }
                ah += Double(step) / 3600000 * (abs(a.current) + abs(b.current)) / 2
                if b.soc >= 100 {
                    let from = points[start].soc, gaugePoints = 100 - from
                    return from < 80 && ah > 0 && gaugePoints > 0 ? [ah, gaugePoints] : nil
                }
            }
            return nil
        }
    }

    static func validVersion(_ version: String) -> Bool {
        let units = version.utf16
        return (1...64).contains(units.count) && units.allSatisfy {
            ($0 >= 0x41 && $0 <= 0x5a) || ($0 >= 0x61 && $0 <= 0x7a) || ($0 >= 0x30 && $0 <= 0x39) || $0 == 0x5f || $0 == 0x2e || $0 == 0x2d
        }
    }

    /// Whether the stock baseline's power disagrees with the recordings the owner labelled with the same charger.
    static func disagrees(_ baseline: Evidence, _ labelled: [Evidence]) -> Bool {
        if labelled.isEmpty { return false }
        let owners = Curve.familyPowers(labelled)
        var ratios: [Double] = []
        for bin in 0..<BASELINE_COMPARE_BELOW {
            let mine = baseline.watts[bin], theirs = owners[bin]
            if mine.isFinite && mine >= 1 && theirs.isFinite && theirs >= 1 { ratios.append(mine / theirs) }
        }
        if ratios.count < BASELINE_COMPARE_LEVELS { return false }
        let ratio = median(ratios)
        return ratio < 0.65 || ratio > 1.35
    }

    // MARK: - Facts

    /// What a saved recording is, kept in its compressed file's gzip header (Java's Facts, "volt-charge-facts-1").
    public struct Facts: Equatable, Sendable {
        public static let VERSION = "volt-charge-facts-1"
        public let profile: String
        public let charger: Charger
        public let startedWall, startedMono: Int64
        public let stop: Stop?
        public let qualified: Bool
        public let gaugeAh, gaugePoints: Double?
        public let firstPercent, lastPercent: Double
        public let lastSampleMono: Int64
        public let observedCompleteMono: Int64?
        public let pausedMs, chargerPausedMs: Int64
        public let pauses, chargerPauses: Int

        public static func == (a: Facts, b: Facts) -> Bool { a.line() == b.line() }

        public static func of(_ session: Session) -> Facts {
            var first = Double.nan, last = Double.nan
            var end = session.startedMono
            for point in session.points {
                if point.soc.isFinite { if first.isNaN { first = point.soc }; last = point.soc }
                end = Swift.max(end, point.mono)
            }
            var until = session.points.last?.mono ?? session.startedMono
            for pause in session.pauses { until = Swift.max(until, pause.endMono) }
            let charger = session.pauses.filter { $0.charger }.count
            let gauge = session.gaugeCharge()
            return Facts(profile: session.profile, charger: session.charger, startedWall: session.startedWall, startedMono: session.startedMono,
                         stop: session.stop, qualified: session.evidence() != nil, gaugeAh: gauge?[0], gaugePoints: gauge?[1],
                         firstPercent: first, lastPercent: last, lastSampleMono: end, observedCompleteMono: session.observedCompletion(),
                         pausedMs: session.pausedMs(session.startedMono, until, kind: false),
                         chargerPausedMs: session.pausedMs(session.startedMono, until, kind: true),
                         pauses: session.pauses.count - charger, chargerPauses: charger)
        }

        public func line() -> String {
            func csv(_ value: Double?) -> String { value.map(ChargeJava.double) ?? "" }
            var parts: [String] = [Self.VERSION, profile, charger.rawValue, String(startedWall), String(startedMono), stop?.rawValue ?? "",
                                   qualified ? "1" : "0", csv(gaugeAh), csv(gaugePoints)]
            parts += [firstPercent.isNaN ? "" : ChargeJava.double(firstPercent), lastPercent.isNaN ? "" : ChargeJava.double(lastPercent),
                      String(lastSampleMono), observedCompleteMono.map { String($0) } ?? "", String(pausedMs), String(pauses),
                      String(chargerPausedMs), String(chargerPauses)]
            return parts.joined(separator: ",")
        }

        /// Nil for anything but this version's line, whole and in range.
        public static func parse(_ line: String?) -> Facts? {
            guard let line else { return nil }
            let p = line.components(separatedBy: ",")
            guard p.count == 17, p[0] == VERSION, ChargeJava.validProfile(p[1]), p[6] == "0" || p[6] == "1", p[7].isEmpty == p[8].isEmpty else { return nil }
            guard let wall = ChargeJava.parseLong(p[3]), let mono = ChargeJava.parseLong(p[4]), let end = ChargeJava.parseLong(p[11]),
                  let paused = ChargeJava.parseLong(p[13]), let chargerPaused = ChargeJava.parseLong(p[15]),
                  let pauses = ChargeJava.parseInt(p[14]), let chargerPauses = ChargeJava.parseInt(p[16]) else { return nil }
            if wall <= 0 || mono <= 0 || wall > Int64.max - MAX_SESSION_MS || mono > Int64.max - MAX_SESSION_MS || end < mono || paused < 0
                || chargerPaused < 0 || pauses < 0 || chargerPauses < 0 || pauses + chargerPauses > MAX_PAUSES { return nil }
            var first = Double.nan, last = Double.nan
            if !p[9].isEmpty { guard let v = ChargeJava.parseDouble(p[9]) else { return nil }; first = v }
            if !p[10].isEmpty { guard let v = ChargeJava.parseDouble(p[10]) else { return nil }; last = v }
            if !p[9].isEmpty && !between(first, 0, 100) || !p[10].isEmpty && !between(last, 0, 100) || p[9].isEmpty != p[10].isEmpty { return nil }
            var ah: Double?, points: Double?
            if !p[7].isEmpty {
                guard let a = ChargeJava.parseDouble(p[7]), let n = ChargeJava.parseDouble(p[8]) else { return nil }
                ah = a; points = n
            }
            if let ah, !(ah.isFinite && ah > 0 && points!.isFinite && points! > 0 && points! <= 100) { return nil }
            var observed: Int64?
            if !p[12].isEmpty { guard let o = ChargeJava.parseLong(p[12]) else { return nil }; observed = o }
            if let observed, observed < mono || observed > end { return nil }
            guard let charger = Charger(rawValue: p[2]) else { return nil }
            var stop: Stop?
            if !p[5].isEmpty { guard let s = Stop(rawValue: p[5]) else { return nil }; stop = s }
            return Facts(profile: p[1], charger: charger, startedWall: wall, startedMono: mono, stop: stop, qualified: p[6] == "1", gaugeAh: ah,
                         gaugePoints: points, firstPercent: first, lastPercent: last, lastSampleMono: end, observedCompleteMono: observed,
                         pausedMs: paused, chargerPausedMs: chargerPaused, pauses: pauses, chargerPauses: chargerPauses)
        }
    }
}
