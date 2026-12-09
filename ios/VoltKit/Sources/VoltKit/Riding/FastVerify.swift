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

    /// The slow-scooter verify rule's hook (Android #1017, "verify speed on scooters that never reach 20 km/h", still in
    /// review when this was ported): whether this link's fine levels let speed VERIFY without LEVELS levels. Until #1017
    /// merges and is ported, none do, exactly as Android main today; Link passes its fine levels (none yet) through here.
    static func slowScooterLevels(_ fine: Int) -> Bool { false }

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
        /// One judged answer: high (at speed or load), close (agreed). needLevels: VERIFIED also needs LEVELS levels
        /// (speed), or the slow-scooter rule's fine levels (slowScooterLevels; #1017's hook). Never a verdict from one
        /// answer: SPREAD only once SAMPLES are judged and fewer than the share agreed.
        func judged(_ high: Bool, _ close: Bool, _ share: Double, _ needLevels: Bool, _ fine: Int) {
            if !open() { return }
            state = .VERIFYING
            samples = Swift.min(samples + 1, FastVerify.COUNT_MAX)
            if high { self.high = Swift.min(self.high + 1, FastVerify.COUNT_MAX) }
            if close { self.close = Swift.min(self.close + 1, FastVerify.COUNT_MAX) }
            if samples >= FastVerify.SAMPLES && self.high >= FastVerify.HIGH_SAMPLES {
                if Double(self.close) < share * Double(samples) { fail(.SPREAD) }
                else if !needLevels || levelCount() >= FastVerify.LEVELS || FastVerify.slowScooterLevels(fine) { state = .VERIFIED; strikes = 0 }
            }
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
            let v = Swift.max(0, Swift.min(version, Int64(FastVerify.COUNT_MAX)))
            let s = "v=\(v);s=\(speed.code());sn=\(speed.samples);sh=\(speed.high);sw=\(speed.close);sk=\(speed.strikes);sl=\(speed.levels)"
            let p = ";p=\(power.code());pn=\(power.samples);ph=\(power.high);pw=\(power.close);pk=\(power.strikes)"
            return s + p
        }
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
            if Int64(v) != version {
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
        /// The slow-scooter rule's fine levels on this link (#1017's hook): none until it is ported.
        private let fine = 0
        private var speedSeen = 0, powerSeen = 0, speedChecked = 0, powerChecked = 0
        private var speedStopped = false, powerStopped = false, changed = false

        public init(_ record: Record) { self.record = record }

        /// Whether the record changed since the last call (save it then).
        public func takeChanged() -> Bool { let c = changed; changed = false; return c }
        /// Whether this reading shows faster values on this link: VERIFIED and not stopped on this link.
        public func speedShown() -> Bool { record.speed.verified() && !speedStopped }
        public func powerShown() -> Bool { record.power.verified() && !powerStopped }

        /// An unwrapped 0x71 answer (FastSpeedReads.checkKmh()), asked at askedMs and landed at atMs: held until the next
        /// report, then judged if two steady reports bracket it.
        public func speedAnswer(_ kmh: Double, _ askedMs: Int64, _ atMs: Int64) {
            if kmh.isFinite { speedPending.answer([kmh], askedMs, atMs) }
        }
        public func speedReport(_ kmh: Double, _ atMs: Int64) {
            if !kmh.isFinite || kmh < 0 { return }
            speedPending.report([kmh], atMs) { a, before, from, to in
                let v = FastVerify.speed(a[0], before?[0] ?? .nan, from[0], to[0])
                if !v.counted { return }
                if v.close && a[0].isFinite { level(a[0]) }
                judge(true, v)
            }
        }
        /// The reads found no band for an answer asked at askedMs (or a report against their chain: askedMs = atMs = that
        /// report's time) and dropped their chain (FastSpeedReads.disagreements()): judged like an answer, as one that
        /// didn't agree, and only where two steady reports bracket it.
        public func speedDisagreed(_ askedMs: Int64, _ atMs: Int64) { speedPending.answer([.nan], askedMs, atMs) }
        private func level(_ kmh: Double) {
            let bin = Int(Swift.min(Double(FastVerify.LEVEL_BINS - 1), Swift.max(0, (kmh / FastVerify.LEVEL_KMH).rounded(.down))))
            levelHits[bin] += 1
            if levelHits[bin] >= FastVerify.LEVEL_SAMPLES && (record.speed.levels & (1 << bin)) == 0 && record.speed.open() {
                record.speed.levels |= 1 << bin; changed = true
            }
        }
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
                c.judged(v.high, v.close, isSpeed ? FastVerify.SPEED_SHARE : FastVerify.POWER_SHARE, isSpeed, isSpeed ? fine : 0)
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
