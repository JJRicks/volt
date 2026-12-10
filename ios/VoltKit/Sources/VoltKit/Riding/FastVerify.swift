// Faster live readings' automatic check: Android's FastVerify.java (2.0.8, #1008; the owner, Dec 8 2026: "on by default
// on verified models, and an automatic check that turns it on automatically on all models"), the same rules. On a scooter
// whose family isn't verified by hand (ModelRegistry.rideReadSpeed), Volt asks for the ride read (0x71) and the battery
// read (0x72) while riding mode is on screen (VERIFY_PERIOD_MS each, through FastSpeedReads' loop and its pauses and stops),
// shows nothing from them, and compares what they say with the scooter's own once-a-second reports: the ride report's speed
// (0x91/0x92) for 0x71 and the status report's voltage and current (0x90) for 0x72. Each answer is held until the next
// report lands and judged against the two reports either side of it. Speed and power are judged separately, per scooter
// (profile), and the result is kept on this phone only (PREFIX + profile id; never backed up: PrefsRegistry.App.fasterVerify):
// VERIFIED turns that reading's faster display on for the scooter, FAILED keeps it off until the app's version changes.
// Only reads Volt already sends; never another opcode.
//
// Speed: an answer is judged only where two steady reports bracket it (asked after one report landed and landed before the
// next; those two and the report before them at HIGH_KMH or more, each within STEADY_KMH of the last). It agrees when within
// CLOSE_KMH of the band the two span. VERIFIED needs SPEED_SHARE agreeing over SAMPLES judged answers AND agreeing answers
// at LEVELS distinct LEVEL_KMH-wide speed levels, so a constant byte can't pass.
// Slow scooters (Android #1017, Dec 9 2026): judged answers sit at 7 km/h or more, so one that never reads 20 km/h (a
// 20 km/h-limited model, an Eco cap, a slow rider) has only 3 levels and could never VERIFY. The levels may instead be
// SLOW_LEVELS fine levels on one link (FINE_KMH wide, under FINE_BINS x FINE_KMH = 25 km/h), the lowest and highest
// SLOW_SPAN_KMH or more apart, from answers within FINE_CLOSE_KMH of the reports' band. Levels are the answers' own
// unwrapped values (wire + 25.6 x k) and the fine range is narrower than one wrap, so a constant byte has one value there:
// one fine level, never more. Any byte at one steady speed keeps its tight answers inside 3 km/h, under SLOW_SPAN_KMH.
// Fine levels aren't stored (the record and its diagnostics shape stay as they were): one ride has to show them.
// Either way, the levels count only once the byte has also followed the speed DOWN on that link: one tight agreeing answer
// whose fine level is DESCENT_KMH or more under an earlier tight agreeing answer's, in the same WRAP_KMH band. A byte that
// only ever rises (a trip maximum) climbs through the levels as the rider speeds up, then agrees with any speed up to
// CLOSE_KMH under it, and past a wrap wherever its wrapped value aliases. Its decoded value in one band only falls when the
// maximum passes that band's top, and a report or an answer there starts that band's peak over. Not stored either.
// The descent also has to come inside one moving segment and in time order (Android #1031, review of #1017 at fa0bcddb,
// P3s): a report under MOVING_KMH, or a 0x71 answer reading under it at the band nearest the latest report (sure of its
// band or not: a short stop can hide between reports a second apart, not from answers three times as often), starts every
// band's peak over, so a byte holding the highest speed since the last stop (it falls at every stop, never while moving)
// can't take a later lap's lower top as its descent; and an answer asked before its band's peak was last started over
// (judged after a newer answer passed the band's top) never sets that peak or counts as the descent.
// Power: judged against the band the two reports span (VOLT_MARGIN_V, AMP_MARGIN_A), loaded answers only (HIGH_AMPS);
// POWER_SHARE over SAMPLES. No report carrying power: no verdict.
// A stop of the reads (LAYOUT, REFUSED) fails a reading still being verified; DISAGREES only ends that reading on the link.
// After VERIFIED the same judgement keeps watching each link (Link): fewer than WATCH_SHARE agreeing over the last
// WATCH_WINDOW, or the reads' DISAGREES stop, stops that reading's faster display for the link and counts a strike;
// STRIKES_TO_DEMOTE strikes in a row demote it to FAILED. Pure Swift.

import Foundation

public enum FastVerify {
    /// app_settings, + profile id: this phone's verdict for that scooter (Record.encode()). Device-only.
    public static let PREFIX = "faster_verify_"
    /// Each read's pace while verifying: the showing pace (FastSpeedReads.PERIOD_MS).
    public static let VERIFY_PERIOD_MS: Int64 = FastSpeedReads.PERIOD_MS
    /// An answer is judged only between two reports at most this far apart (they come about once a second).
    public static let REPORT_GAP_MS: Int64 = 2500
    /// Answers waiting for the next report, at most.
    public static let PENDING_MAX = 16
    public static let SAMPLES = 60, HIGH_SAMPLES = 20
    public static let HIGH_KMH = 10.0, STEADY_KMH = 8.0, CLOSE_KMH = 3.0, SPEED_SHARE = 0.90
    /// Speed levels: agreeing answers in this many LEVEL_KMH-wide bins, LEVEL_SAMPLES each, before speed can VERIFY.
    public static let LEVEL_KMH = 5.0
    public static let LEVELS = 4, LEVEL_SAMPLES = 3, LEVEL_BINS = 30
    /// Slow scooters' second way to the levels, per link: answers within FINE_CLOSE_KMH of the band (LEVEL_SAMPLES each) in
    /// SLOW_LEVELS distinct FINE_KMH-wide fine levels under FINE_BINS x FINE_KMH, the lowest and highest SLOW_SPAN_KMH or
    /// more apart. FINE_BINS x FINE_KMH stays under FastSpeedReads.WRAP_KMH (a constant byte has one fine level at most),
    /// and SLOW_SPAN_KMH over 2 x FINE_CLOSE_KMH + 1 (one steady speed can't span it).
    public static let FINE_KMH = 1.0, FINE_CLOSE_KMH = 1.0, SLOW_SPAN_KMH = 4.0
    /// Both ways also need a descent: one tight agreeing answer whose fine level (DESCENT_BINS of them, FINE_KMH wide) is
    /// this far or more under an earlier tight agreeing answer's on the link, in the same FastSpeedReads.WRAP_KMH band.
    public static let DESCENT_KMH = 2.0
    /// A report or answer under this (a stop, or slow enough that one can't be told from a stop between reads) ends the
    /// moving segment: the descent's peak starts over in every band. The judged answers' own floor (HIGH_KMH).
    public static let MOVING_KMH = HIGH_KMH
    public static let DESCENT_BINS = Int(Double(LEVEL_BINS) * LEVEL_KMH / FINE_KMH)
    public static let FINE_BINS = 25, SLOW_LEVELS = 4
    public static let HIGH_AMPS = 5.0, VOLT_MARGIN_V = 0.5, AMP_MARGIN_A = 3.0, POWER_SHARE = 0.90
    public static let WATCH_WINDOW = 20, STRIKES_TO_DEMOTE = 2
    public static let WATCH_SHARE = 0.8
    /// A link that checked this many answers with no strike clears the strikes.
    public static let CLEAN_LINK = SAMPLES
    static let COUNT_MAX = 999_999

    public enum State: Int, Sendable { case UNKNOWN, VERIFYING, VERIFIED, FAILED
        var name: String { ["UNKNOWN", "VERIFYING", "VERIFIED", "FAILED"][rawValue] }
    }
    /// Why a reading FAILED (NONE otherwise). Stored by ordinal: only ever add at the end.
    public enum Why: Int, Sendable, CaseIterable { case NONE, LAYOUT, REFUSED, DISAGREES, SPREAD, NO_REPORT, DEMOTED
        var name: String { ["NONE", "LAYOUT", "REFUSED", "DISAGREES", "SPREAD", "NO_REPORT", "DEMOTED"][rawValue] }
    }

    /// One reading's (speed or power) verdict and its running counts, as stored.
    public final class Channel {
        public var state: State = .UNKNOWN
        public var why: Why = .NONE
        /// Answers judged, those at speed or load (HIGH_*), those that agreed; strikes since the last clean link.
        public var samples = 0, high = 0, close = 0, strikes = 0
        /// Speed only: the LEVEL_KMH bins (bit i: i x LEVEL_KMH km/h) holding LEVEL_SAMPLES agreeing answers so far.
        public var levels = 0

        public init() {}
        public func verified() -> Bool { state == .VERIFIED }
        public func failed() -> Bool { state == .FAILED }
        /// Whether this reading still needs verifying (reads at the check's pace, shows nothing).
        public func open() -> Bool { state == .UNKNOWN || state == .VERIFYING }
        public func fail(_ why: Why) { state = .FAILED; self.why = why }
        /// The distinct levels so far (bits of levels).
        public func levelCount() -> Int { (levels & FastVerify.levelMask).nonzeroBitCount }
        /// One judged answer: high (at speed or load), close (agreed). needLevels: VERIFIED also needs the link's descent and
        /// LEVELS levels, or the link's fine levels (fine: bit i, i x FINE_KMH km/h) passing slowLevels (speed). Never a
        /// verdict from one answer: SPREAD only once SAMPLES are judged and fewer than the share agreed.
        func judged(_ high: Bool, _ close: Bool, _ share: Double, _ needLevels: Bool, _ fine: Int, _ descended: Bool) {
            if !open() { return }
            state = .VERIFYING
            samples = Swift.min(samples + 1, FastVerify.COUNT_MAX)
            if high { self.high = Swift.min(self.high + 1, FastVerify.COUNT_MAX) }
            if close { self.close = Swift.min(self.close + 1, FastVerify.COUNT_MAX) }
            if samples >= FastVerify.SAMPLES && self.high >= FastVerify.HIGH_SAMPLES {
                if Double(self.close) < share * Double(samples) { fail(.SPREAD) }
                else if !needLevels || descended && (levelCount() >= FastVerify.LEVELS || Channel.slowLevels(fine)) { state = .VERIFIED; strikes = 0 }
            }
        }
        /// Whether fine levels (bit i: i x FINE_KMH km/h) pass the slow way: SLOW_LEVELS, lowest to highest SLOW_SPAN_KMH or
        /// more.
        static func slowLevels(_ fine: Int) -> Bool {
            let f: Int = fine & ((1 << FastVerify.FINE_BINS) - 1)
            if f.nonzeroBitCount < FastVerify.SLOW_LEVELS { return false }
            let highest: Int = Int.bitWidth - 1 - f.leadingZeroBitCount
            return Double(highest - f.trailingZeroBitCount) * FastVerify.FINE_KMH >= FastVerify.SLOW_SPAN_KMH
        }
        /// "verified", "verifying 23/60 (7 high, 3 levels)", "failed layout": the connection activity's words (English,
        /// diagnostic).
        public func text() -> String {
            let s = state.name.lowercased()
            if state == .VERIFYING { return s + " \(samples)/\(FastVerify.SAMPLES) (\(high) high, \(levelCount()) levels)" }
            if state == .FAILED { return s + " " + why.name.lowercased() }
            return s
        }
        public func code() -> Int { state == .FAILED ? 3 + Swift.max(0, why.rawValue - 1) : state.rawValue }
        static func of(_ code: Int, _ samples: Int, _ high: Int, _ close: Int, _ strikes: Int, _ levels: Int) -> Channel {
            let c = Channel()
            if code >= 3 && code - 2 < Why.allCases.count { c.state = .FAILED; c.why = Why(rawValue: code - 2)! }
            else if code == 1 || code == 2 { c.state = State(rawValue: code)! }
            if c.state == .VERIFYING || c.state == .VERIFIED {
                c.samples = clamp(samples)
                c.high = Swift.min(clamp(high), c.samples)
                c.close = Swift.min(clamp(close), c.samples)
                c.levels = levels & FastVerify.levelMask
            }
            if c.state == .VERIFIED { c.strikes = Swift.min(clamp(strikes), FastVerify.STRIKES_TO_DEMOTE) }
            return c
        }
        private static func clamp(_ v: Int) -> Int { Swift.max(0, Swift.min(v, FastVerify.COUNT_MAX)) }
    }
    static let levelMask = (1 << LEVEL_BINS) - 1

    /// A scooter's record: speed, power and the app version (build number) it was written by. Stored as
    /// "v=68;s=2;sn=60;sh=20;sw=59;sk=0;sl=120;p=1;pn=12;ph=3;pw=12;pk=0" (DiagnosticsSettings shows it as it is).
    public final class Record {
        public let speed: Channel, power: Channel
        public let version: Int64
        public init(_ speed: Channel, _ power: Channel, _ version: Int64) { self.speed = speed; self.power = power; self.version = version }
        public static func fresh(_ version: Int64) -> Record { Record(Channel(), Channel(), version) }

        public func encode() -> String {
            let v = Record.stored(version)
            let s = "v=\(v);s=\(speed.code());sn=\(speed.samples);sh=\(speed.high);sw=\(speed.close);sk=\(speed.strikes);sl=\(speed.levels)"
            let p = ";p=\(power.code());pn=\(power.samples);ph=\(power.high);pw=\(power.close);pk=\(power.strikes)"
            return s + p
        }
        /// The version as stored and compared: the whole build number, within an int's range. Android stores
        /// min(versionCode, 999_999); the iPhone's build number is versionCode x 100000 + the commits since its bump
        /// (#1023, Config/build-number.sh), so the same cap would store 999999 for every build and reset a FAILED reading
        /// on every link (round 3 F03). An int's range keeps Integer.parseInt's shape on decode for every field.
        static func stored(_ version: Int64) -> Int64 { Swift.max(0, Swift.min(version, Int64(Int32.max))) }

        /// The stored record (nil or unreadable: fresh). Written by another app version, a FAILED reading starts again
        /// (the owner's rule: no retry until the app changes); the rest carries over.
        public static func decode(_ stored: String?, _ version: Int64) -> Record {
            guard let stored, !stored.isEmpty else { return fresh(version) }
            // Java's String.split(";"): empty parts kept, trailing empty ones dropped.
            var parts = stored.split(separator: ";", omittingEmptySubsequences: false).map(String.init)
            while let last = parts.last, last.isEmpty, parts.count > 1 { parts.removeLast() }
            var f: [String: Int] = [:]
            for part in parts {
                guard let eq = part.firstIndex(of: "="), eq != part.startIndex else { return fresh(version) }
                // Integer.parseInt: an int's range, an optional sign, digits only.
                guard let n = Int32(part[part.index(after: eq)...]) else { return fresh(version) }
                f[String(part[..<eq])] = Int(n)
            }
            guard let v = f["v"], let s = f["s"], let p = f["p"] else { return fresh(version) }
            func get(_ k: String) -> Int { f[k] ?? 0 }
            var speed = Channel.of(s, get("sn"), get("sh"), get("sw"), get("sk"), get("sl"))
            var power = Channel.of(p, get("pn"), get("ph"), get("pw"), get("pk"), 0)
            if Int64(v) != Record.stored(version) {
                if speed.failed() { speed = Channel() }
                if power.failed() { power = Channel() }
            }
            return Record(speed, power, version)
        }

        /// The connection activity's line (English, diagnostic; numbers and fixed words only).
        public func summary() -> String { "Faster readings check: speed " + speed.text() + ", power " + power.text() }
    }

    /// One judged answer against the reports either side of it: counted (judged at all), high, close.
    public struct Verdict: Equatable, Sendable {
        public let counted: Bool, high: Bool, close: Bool
    }

    /// Speed: judged only between two steady reports (they and the report before them at HIGH_KMH or more, each within
    /// STEADY_KMH of the last; beforeKmh NaN: none); then it agrees within CLOSE_KMH of the band from and to span. NaN kmh
    /// (the reads found no band near the report): judged, never close.
    public static func speed(_ kmh: Double, _ beforeKmh: Double, _ fromKmh: Double, _ toKmh: Double) -> Verdict {
        let pair: Bool = Swift.min(fromKmh, toKmh) >= HIGH_KMH && Swift.abs(fromKmh - toKmh) <= STEADY_KMH
        let lead: Bool = beforeKmh.isFinite && beforeKmh >= HIGH_KMH && Swift.abs(beforeKmh - fromKmh) <= STEADY_KMH
        if !(pair && lead) { return Verdict(counted: false, high: false, close: false) }
        return Verdict(counted: true, high: true, close: kmh.isFinite && outside(kmh, fromKmh, toKmh) <= CLOSE_KMH)
    }
    /// Power: the answer's voltage and current against the band the two reports span; counted only under load.
    public static func power(_ volts: Double, _ amps: Double, _ fromVolts: Double, _ fromAmps: Double, _ toVolts: Double,
                             _ toAmps: Double) -> Verdict {
        let vOut = outside(volts, fromVolts, toVolts), aOut = outside(amps, fromAmps, toAmps)
        let high: Bool = Swift.max(Swift.abs(fromAmps), Swift.abs(toAmps)) >= HIGH_AMPS
        return Verdict(counted: high, high: high, close: vOut <= VOLT_MARGIN_V && aOut <= AMP_MARGIN_A)
    }
    /// How far a value lies outside the band [min(a, b), max(a, b)]; 0 inside.
    public static func outside(_ v: Double, _ a: Double, _ b: Double) -> Double {
        let lo = Swift.min(a, b), hi = Swift.max(a, b)
        return v < lo ? lo - v : v > hi ? v - hi : 0
    }

    /// Answers waiting for the next report: each is judged against the reports either side of it, at most REPORT_GAP_MS
    /// apart, and only when it was asked at or after the first landed and landed at or before the second (one that
    /// straddles a report is never judged). Values are [speed] or [volts, amps].
    final class Pending {
        private var times: [(asked: Int64, at: Int64)] = []
        private var values: [[Double]] = []
        private var report: [Double]?, before: [Double]?
        private var reportMs: Int64 = -1

        func clear() { times.removeAll(); values.removeAll(); report = nil; before = nil; reportMs = -1 }
        func reported() -> Bool { reportMs >= 0 }
        /// An answer asked at askedMs, landed at atMs (only once a report has come, and asked after the latest one).
        func answer(_ v: [Double], _ askedMs: Int64, _ atMs: Int64) {
            if reportMs < 0 || askedMs < reportMs || atMs < askedMs { return }
            if times.count >= FastVerify.PENDING_MAX { times.removeFirst(); values.removeFirst() }
            times.append((askedMs, atMs)); values.append(v)
        }
        /// A report: the answers since the previous one are judged (if it was recent enough), then it is the new start.
        func report(_ v: [Double], _ atMs: Int64, _ judge: (_ answer: [Double], _ before: [Double]?, _ from: [Double], _ to: [Double]) -> Void) {
            let chained: Bool = reportMs >= 0 && atMs >= reportMs && atMs - reportMs <= FastVerify.REPORT_GAP_MS
            if chained, let from = report {
                for (i, t) in times.enumerated() where t.asked >= reportMs && t.at <= atMs { judge(values[i], before, from, v) }
            }
            times.removeAll(); values.removeAll()
            before = chained ? report : nil
            report = v; reportMs = atMs
        }
    }

    /// One link's check (Session: one per connection): judges the answers, keeps the record's counts, and on a VERIFIED
    /// reading watches for a later disagreement, which ends that reading's faster display for the link.
    public final class Link {
        public let record: Record
        private let speedPending = Pending(), powerPending = Pending()
        private var speedWindow = [Bool](repeating: false, count: FastVerify.WATCH_WINDOW)
        private var powerWindow = [Bool](repeating: false, count: FastVerify.WATCH_WINDOW)
        /// Agreeing speed answers per level on this link (Channel.levels keeps the levels reached).
        private var levelHits = [Int](repeating: 0, count: FastVerify.LEVEL_BINS)
        /// Tight agreeing answers per fine level on this link (DESCENT_BINS), and the fine levels reached under FINE_BINS
        /// (bit i: LEVEL_SAMPLES at level i).
        private var fineHits = [Int](repeating: 0, count: FastVerify.DESCENT_BINS)
        private var fine = 0
        /// Per WRAP_KMH band: the highest fine level of a tight agreeing answer in it since a report or answer was last at or
        /// above the band's top (-1: none).
        private var peaks = [Int](repeating: -1, count: Link.bands)
        private static let bands = Int((Double(FastVerify.DESCENT_BINS) * FastVerify.FINE_KMH / FastSpeedReads.WRAP_KMH).rounded(.up))
        /// Per band: when its peak last started over (a report's landing time, an answer's asked time). An answer asked
        /// before it (still pending when a newer one passed the top) never touches that band's peak or descent.
        private var resetMs = [Int64](repeating: Int64.min, count: Link.bands)
        /// Whether a tight agreeing answer came DESCENT_KMH or more under its band's peak on this link.
        private var descent = false
        /// The latest report's speed (NaN: none yet on this link).
        private var reportKmh = Double.nan
        private var speedSeen = 0, powerSeen = 0, speedChecked = 0, powerChecked = 0
        private var speedStopped = false, powerStopped = false, changed = false

        public init(_ record: Record) { self.record = record }

        /// Whether the record changed since the last call (save it then).
        public func takeChanged() -> Bool { let c = changed; changed = false; return c }
        /// Whether this reading shows faster values on this link: VERIFIED and not stopped on this link.
        public func speedShown() -> Bool { record.speed.verified() && !speedStopped }
        public func powerShown() -> Bool { record.power.verified() && !powerStopped }
        /// Whether this reading stopped on this link (a watch strike, or a disagreement while verifying): a recording
        /// closes it (FastRecording.keep).
        public func stopped(_ isSpeed: Bool) -> Bool { isSpeed ? speedStopped : powerStopped }

        /// An unwrapped 0x71 answer (FastSpeedReads.checkKmh()), asked at askedMs and landed at atMs: held until the next
        /// report, then judged if two steady reports bracket it.
        public func speedAnswer(_ kmh: Double, _ askedMs: Int64, _ atMs: Int64) {
            if !kmh.isFinite { return }
            passed(kmh < FastVerify.MOVING_KMH ? .infinity : kmh, askedMs)
            speedPending.answer([kmh, Double(askedMs)], askedMs, atMs)
        }
        public func speedReport(_ kmh: Double, _ atMs: Int64) {
            if !kmh.isFinite || kmh < 0 { return }
            speedPending.report([kmh], atMs) { a, before, from, to in
                let v = FastVerify.speed(a[0], before?[0] ?? .nan, from[0], to[0])
                if !v.counted { return }
                if v.close && a[0].isFinite {
                    level(a[0], FastVerify.outside(a[0], from[0], to[0]) <= FastVerify.FINE_CLOSE_KMH, Int64(a[1]))
                }
                judge(true, v)
            }
            reportKmh = kmh
            passed(kmh < FastVerify.MOVING_KMH ? .infinity : kmh, atMs)
        }
        /// Every 0x71 answer's byte as read (FastSpeedReads.wireKmh(), whether a band fitted or not), asked at askedMs:
        /// under MOVING_KMH at the band nearest the latest report, it ends the moving segment. Never judged by itself.
        public func speedRead(_ wireKmh: Double, _ askedMs: Int64) {
            if wireKmh.isFinite && FastSpeedReads.nearest(wireKmh, reportKmh.isFinite ? reportKmh : 0) < FastVerify.MOVING_KMH {
                passed(.infinity, askedMs)
            }
        }
        /// A report or answer at this speed (at ms: a report's landing, an answer's asking): every band whose top it
        /// reaches starts its peak over (the end of a moving segment, passed as infinity: every band).
        private func passed(_ kmh: Double, _ ms: Int64) {
            var band = 0
            while band < peaks.count && kmh >= Double(band + 1) * FastSpeedReads.WRAP_KMH {
                peaks[band] = -1; resetMs[band] = Swift.max(resetMs[band], ms); band += 1
            }
        }
        /// The reads found no band for an answer asked at askedMs (or a report against their chain: askedMs = atMs = that
        /// report's time) and dropped their chain (FastSpeedReads.disagreements()): judged like an answer, as one that
        /// didn't agree, and only where two steady reports bracket it.
        public func speedDisagreed(_ askedMs: Int64, _ atMs: Int64) { speedPending.answer([.nan, Double(askedMs)], askedMs, atMs) }
        /// An agreeing answer (asked at askedMs): its level, and its fine level when also tight (within FINE_CLOSE_KMH of
        /// the band); a tight one DESCENT_KMH or more under its band's peak is the descent, unless asked before that peak
        /// last started over.
        private func level(_ kmh: Double, _ tight: Bool, _ askedMs: Int64) {
            let bin = Int(Swift.min(Double(FastVerify.LEVEL_BINS - 1), Swift.max(0, (kmh / FastVerify.LEVEL_KMH).rounded(.down))))
            levelHits[bin] += 1
            if levelHits[bin] >= FastVerify.LEVEL_SAMPLES && (record.speed.levels & (1 << bin)) == 0 && record.speed.open() {
                record.speed.levels |= 1 << bin; changed = true
            }
            if !tight || kmh < 0 || kmh >= Double(FastVerify.DESCENT_BINS) * FastVerify.FINE_KMH { return }
            let fineBin = Int((kmh / FastVerify.FINE_KMH).rounded(.down)), band = Int((kmh / FastSpeedReads.WRAP_KMH).rounded(.down))
            fineHits[fineBin] += 1
            if fineHits[fineBin] >= FastVerify.LEVEL_SAMPLES && fineBin < FastVerify.FINE_BINS { fine |= 1 << fineBin }
            if askedMs < resetMs[band] { return }
            if peaks[band] >= 0 && Double(peaks[band] - fineBin) * FastVerify.FINE_KMH >= FastVerify.DESCENT_KMH { descent = true }
            peaks[band] = Swift.max(peaks[band], fineBin)
        }
        /// This link's fine levels (bit i: LEVEL_SAMPLES tight agreeing answers at i x FINE_KMH km/h).
        func fineLevels() -> Int { fine }
        /// Whether this link saw a descent (a tight agreeing answer DESCENT_KMH under an earlier one's fine level, same band).
        func descended() -> Bool { descent }
        /// A 0x72 answer (FastPowerReads.decode), asked at askedMs; none is judged before a report carrying power.
        public func powerAnswer(_ volts: Double, _ amps: Double, _ askedMs: Int64, _ atMs: Int64) {
            if !volts.isFinite || !amps.isFinite { return }
            powerPending.answer([volts, amps], askedMs, atMs)
        }
        public func powerReport(_ volts: Double, _ amps: Double, _ atMs: Int64) {
            if !volts.isFinite || !amps.isFinite { return }
            powerPending.report([volts, amps], atMs) { a, _, from, to in
                let v = FastVerify.power(a[0], a[1], from[0], from[1], to[0], to[1])
                if v.counted { judge(false, v) }
            }
        }

        /// The reads stopped themselves on this link (FastSpeedReads.Stop, or the power reads' own), on an answer or on a
        /// report: a wrong length or an error status fails a reading still being verified. A disagreement ends the reading
        /// on this link and is evidence, never a verdict on its own: a strike on a VERIFIED one (two in a row demote it),
        /// nothing more on one still verifying. Misses are the link's: nothing.
        public func speedStop(_ stop: FastSpeedReads.Stop) { stopped(true, Link.why(stop)) }
        public func powerStop(_ why: Why) { stopped(false, why) }
        public static func why(_ stop: FastSpeedReads.Stop?) -> Why {
            switch stop {
            case .LAYOUT: return .LAYOUT
            case .REFUSED: return .REFUSED
            case .DISAGREES: return .DISAGREES
            default: return .NONE
            }
        }

        private func stopped(_ isSpeed: Bool, _ why: Why) {
            if why == .NONE { return }
            let c = isSpeed ? record.speed : record.power
            if why == .DISAGREES {
                if c.verified() { strike(isSpeed) }
                else if isSpeed { speedStopped = true } else { powerStopped = true }
                return
            }
            if c.open() { c.fail(why); changed = true }
        }

        private func judge(_ isSpeed: Bool, _ v: Verdict) {
            let c = isSpeed ? record.speed : record.power
            if c.open() {
                c.judged(v.high, v.close, isSpeed ? FastVerify.SPEED_SHARE : FastVerify.POWER_SHARE, isSpeed, fine, descent)
                changed = true
                return
            }
            if !c.verified() || (isSpeed ? speedStopped : powerStopped) { return }
            let seen: Int
            if isSpeed { seen = speedSeen; speedSeen += 1; speedChecked += 1 } else { seen = powerSeen; powerSeen += 1; powerChecked += 1 }
            if isSpeed { speedWindow[seen % FastVerify.WATCH_WINDOW] = v.close } else { powerWindow[seen % FastVerify.WATCH_WINDOW] = v.close }
            let window = isSpeed ? speedWindow : powerWindow
            let n = Swift.min(seen + 1, FastVerify.WATCH_WINDOW)
            let agreeing = window[0..<n].filter { $0 }.count
            if n == FastVerify.WATCH_WINDOW && Double(agreeing) < FastVerify.WATCH_SHARE * Double(FastVerify.WATCH_WINDOW) { strike(isSpeed) }
        }

        private func strike(_ isSpeed: Bool) {
            let c = isSpeed ? record.speed : record.power
            if isSpeed { if speedStopped { return }; speedStopped = true } else { if powerStopped { return }; powerStopped = true }
            c.strikes += 1
            if c.strikes >= FastVerify.STRIKES_TO_DEMOTE { c.fail(.DEMOTED) }
            changed = true
        }

        /// The link ended: a VERIFIED reading that checked CLEAN_LINK answers with no strike clears its strikes.
        public func end() {
            if record.speed.verified() && !speedStopped && speedChecked >= FastVerify.CLEAN_LINK && record.speed.strikes > 0 {
                record.speed.strikes = 0; changed = true
            }
            if record.power.verified() && !powerStopped && powerChecked >= FastVerify.CLEAN_LINK && record.power.strikes > 0 {
                record.power.strikes = 0; changed = true
            }
        }
    }
}
