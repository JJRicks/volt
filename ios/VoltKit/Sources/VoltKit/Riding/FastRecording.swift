// Faster readings in ride recordings (Volt 2.0.9; FastRecording.java, Android #1057): which fast samples a recording
// keeps. The Session offers each new shown sample (FastSpeedReads' speed, FastPowerReads' voltage and current) and each
// push of the same kind; the app's 1 s ride tick drains the confirmed ones into RideLibrary.sample as FAST rows
// (RideStore+Fast.swift). Pure and single-threaded: both sides run on the main thread.
//
// - A sample waits until the next push of its kind judges it: a speed push whose window (FastSpeedReads.window, the test
//   riding mode's Max uses) holds it, or a power push that agrees (FastPowerReads.agrees), confirms it; any other push
//   drops it. Only confirmed samples are ever drained, each once.
// - A sample no push judged within its kind's push freshness plus a second (speedExpireMs, powerExpireMs) is dropped, on
//   the tick (expire()) or by a push that comes later than that, even one that agrees (judge()).
// - The rate cap (5 a second, Android #1057 r1, F03): confirmed samples are kept one per cap interval (minSpacingMs from
//   the interval's first), and the interval keeps its extreme: a higher speed, or a larger |volts x amps| pair, replaces
//   the one held; one already drained stays written and the more extreme one follows it. So a ride's Max is never below
//   riding mode's push-confirmed Max for the same samples. At most pendingMax wait per kind.
// - clear() drops everything waiting and confirmed (ride start and stop, a gap or heartbeat tick). keep() decides each
//   tick, before drain: a stop, a watch strike or the switch off close the kind for the rest of the link (close()); a
//   reading not showing yet (being checked) holds nothing but stays open, so a verdict mid-ride starts recording with the
//   next confirmed samples (F05). open() (a new link) takes samples again. Nothing already drained is ever taken back.
// - No sample from a read that crossed a write (spec case 16): one asked at or before the latest write's start (write()),
//   or sent while a write was in flight (asked(); a 0x72 read shared with the battery poll still goes), is refused, and
//   the Session offers none while a write is in flight. The reads themselves pause for writes as before.
// - The reads run with riding mode closed only while a ride records, and only for readings already showing (foreground();
//   owner, Dec 9 2026, Q1): a scooter being checked shows nothing, so its check stays riding-mode-only.

import Foundation

public final class FastRecording {
    public static let speedExpireMs: Int64 = FastSpeedReads.PUSH_FRESH_MS + 1000
    public static let powerExpireMs: Int64 = FastPowerReads.PUSH_FRESH_MS + 1000
    public static let minSpacingMs: Int64 = 200
    public static let pendingMax = FastVerify.PENDING_MAX
    /// Confirmed samples older than this against the newest drain are never kept (RideStore.fastMaxAgeMs).
    public static let confirmedMaxAgeMs: Int64 = RideStore.fastMaxAgeMs
    /// A ride counts as recording this long after the app's ride tick last said so (the tick runs each second).
    public static let rideTickMs: Int64 = 2500

    /// Whether a ride records now: its tick (ms, -1 none or ended) came within rideTickMs. Never a charge recording.
    public static func rideRecording(_ tickMs: Int64, _ nowMs: Int64) -> Bool { tickMs >= 0 && nowMs >= tickMs && nowMs - tickMs <= rideTickMs }
    /// The reads' "foreground" (FastSpeedReads.wanted, FastPowerReads.wanted): riding mode in front, or a ride recording
    /// with this reading showing. A reading being checked (showing false) reads only with riding mode in front.
    public static func foreground(_ visible: Bool, _ rideRecording: Bool, _ showing: Bool) -> Bool { visible || rideRecording && showing }

    private final class Pending {
        let first, second: Double
        let askMs, landMs: Int64
        init(_ first: Double, _ second: Double, _ askMs: Int64, _ landMs: Int64) {
            self.first = first; self.second = second; self.askMs = askMs; self.landMs = landMs
        }
    }
    private final class Kind {
        let isSpeed: Bool
        var pending: [Pending] = [], confirmed: [Pending] = []
        var closed = false
        /// The cap interval: when it started (landing ms), the sample it keeps, and whether that one was drained already.
        var spanStart = Int64.min
        var held: Pending?
        var heldOut = false
        init(_ isSpeed: Bool) { self.isSpeed = isSpeed }
        func clear() { pending.removeAll(); confirmed.removeAll(); spanStart = Int64.min; held = nil; heldOut = false }
        func take(_ p: Pending) -> Bool {
            if closed || p.landMs < 0 { return false }
            if pending.count >= FastRecording.pendingMax { pending.removeFirst() }
            pending.append(p)
            return true
        }
        /// The more extreme of two samples of this kind: the higher speed, or the larger |volts x amps|.
        func beyond(_ a: Pending, _ b: Pending) -> Bool {
            if isSpeed { return a.first > b.first }
            let pa: Double = Swift.abs(a.first * a.second), pb: Double = Swift.abs(b.first * b.second)
            return pa > pb
        }
        /// A sample a push confirmed (in landing order): kept, replacing its interval's held one, or thinned (false).
        func keep(_ p: Pending) -> Bool {
            if let held, p.landMs &- spanStart < FastRecording.minSpacingMs {
                if !beyond(p, held) { return false }
                if !heldOut, let at = confirmed.lastIndex(where: { $0 === held }) { confirmed.remove(at: at) }
            } else { spanStart = p.landMs }
            confirmed.append(p); held = p; heldOut = false
            return true
        }
    }
    private let speed = Kind(true), power = Kind(false)
    public private(set) var confirmedCount: Int64 = 0, droppedCount: Int64 = 0, expiredCount: Int64 = 0, crossedCount: Int64 = 0,
                            thinnedCount: Int64 = 0
    /// When the latest write started (ms), or Int64.min: a read asked at or before it crossed it.
    private var writeMs = Int64.min

    public init() {}

    /// A write (a setting, Lock, range follow, keep-on) started at ms: samples from reads asked by then are never taken.
    public func write(_ ms: Int64) { writeMs = Swift.max(writeMs, ms) }
    /// A read was sent at ms; one sent while a write was in flight (a shared 0x72 still goes) crossed it (F02).
    public func asked(_ writeBusy: Bool, _ ms: Int64) { if writeBusy { write(ms) } }
    private func crossed(_ askMs: Int64) -> Bool {
        if writeMs != Int64.min && askMs <= writeMs { crossedCount += 1; return true }
        return false
    }

    /// A new shown speed sample (km/h) that was asked at askMs and landed at landMs; false when it isn't taken.
    @discardableResult
    public func offerSpeed(_ kmh: Double, _ askMs: Int64, _ landMs: Int64) -> Bool {
        RideStore.fastSpeed(kmh) && !crossed(askMs) && speed.take(Pending(kmh, .nan, askMs, landMs))
    }
    /// A new shown power sample (volts, amps).
    @discardableResult
    public func offerPower(_ volts: Double, _ amps: Double, _ askMs: Int64, _ landMs: Int64) -> Bool {
        RideStore.fastVoltage(volts) && RideStore.fastCurrent(amps) && !crossed(askMs) && power.take(Pending(volts, amps, askMs, landMs))
    }
    /// A speed push (km/h) at ms judges every sample waiting that landed before it.
    public func speedPush(_ kmh: Double, _ ms: Int64) {
        if !kmh.isFinite || kmh < 0 { return }
        judge(speed, ms, FastRecording.speedExpireMs) { p in
            let window = FastSpeedReads.window(p.first, p.askMs, p.landMs, ms - FastSpeedReads.PUSH_LAG_MS, ms)
            return kmh >= window[0] && kmh <= window[1]
        }
    }
    /// A power push (volts, amps) at ms judges every power sample waiting that landed before it.
    public func powerPush(_ volts: Double, _ amps: Double, _ ms: Int64) {
        if !volts.isFinite || !amps.isFinite || volts <= 0 { return }
        judge(power, ms, FastRecording.powerExpireMs) { p in
            FastPowerReads.agrees(p.first, p.second, volts, amps, Swift.max(0, ms - p.askMs) + FastPowerReads.PUSH_LAG_MS)
        }
    }
    /// Judges the samples that landed by ms, oldest first: one past its kind's limit is dropped even if the push agrees (F04).
    private func judge(_ kind: Kind, _ ms: Int64, _ limit: Int64, _ agrees: (Pending) -> Bool) {
        var waiting: [Pending] = []
        for p in kind.pending {
            if p.landMs > ms { waiting.append(p); continue }
            if ms - p.landMs > limit { expiredCount += 1 }
            else if !agrees(p) { droppedCount += 1 }
            else { confirmedCount += 1; if !kind.keep(p) { thinnedCount += 1 } }
        }
        kind.pending = waiting
    }
    /// Drops samples no push judged in time (call each tick, before drain).
    public func expire(_ nowMs: Int64) {
        expire(speed, nowMs, FastRecording.speedExpireMs); expire(power, nowMs, FastRecording.powerExpireMs)
    }
    private func expire(_ kind: Kind, _ nowMs: Int64, _ limit: Int64) {
        let before = kind.pending.count
        kind.pending.removeAll { nowMs - $0.landMs > limit }
        expiredCount += Int64(before - kind.pending.count)
    }
    /// The confirmed samples that landed at or before untilMono, oldest first, each once (RideStore.Fast; the library
    /// sorts and writes them after this tick's frame). Confirmed samples older than confirmedMaxAgeMs are dropped.
    public func drain(_ untilMono: Int64) -> [RideStore.Fast] {
        var out: [RideStore.Fast] = []
        drain(speed, untilMono, &out); drain(power, untilMono, &out)
        return out
    }
    private func drain(_ kind: Kind, _ untilMono: Int64, _ out: inout [RideStore.Fast]) {
        var left: [Pending] = []
        for p in kind.confirmed {
            if p.landMs > untilMono { left.append(p); continue }
            if p === kind.held { kind.heldOut = true }
            if untilMono - p.landMs > FastRecording.confirmedMaxAgeMs { continue }
            out.append(kind.isSpeed ? RideStore.Fast.speed(p.first, landedMonoMs: p.landMs, askedMonoMs: p.askMs)
                       : RideStore.Fast.power(volts: p.first, amps: p.second, landedMonoMs: p.landMs, askedMonoMs: p.askMs))
        }
        kind.confirmed = left
    }
    /// Drops everything waiting and confirmed (ride start and stop, a gap or heartbeat tick).
    public func clear() { speed.clear(); power.clear() }
    /// Drops the kind's samples and takes none for the rest of the link (a stop, a watch strike, the switch off).
    public func close(_ isSpeed: Bool) { let k = isSpeed ? speed : power; k.clear(); k.closed = true }
    /// Each tick, before drain (spec case 2; Android #1057 r1, F05 and F01). A kind whose reads stopped on this link
    /// (DISAGREES, MISSES, REFUSED, LAYOUT), that the check struck on this link (FastVerify.Link.stopped, read directly,
    /// so the samples a striking push confirmed never leave), or with the switch off is closed for the rest of the link.
    /// One not showing yet (a scooter being checked, or FAILED from an earlier link) holds nothing but stays open.
    public func keep(_ isSpeed: Bool, _ enabled: Bool, _ stop: FastSpeedReads.Stop, _ struck: Bool, _ showing: Bool) {
        if !enabled || stop != .NONE || struck { close(isSpeed) }
        else if !showing { (isSpeed ? speed : power).clear() }
    }
    /// A new link: everything dropped, both kinds taken again.
    public func open() { clear(); speed.closed = false; power.closed = false }
    public func closed(_ isSpeed: Bool) -> Bool { (isSpeed ? speed : power).closed }
    public func waiting(_ isSpeed: Bool) -> Int { (isSpeed ? speed : power).pending.count }
}
