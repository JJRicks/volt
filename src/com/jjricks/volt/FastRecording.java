package com.jjricks.volt;

import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.Iterator;
import java.util.List;

/**
 * Faster readings in ride recordings (2.0.9; RideStore.FAST_ROW): which fast samples a recording keeps. BleController offers
 * each new shown sample (FastSpeedReads' speed, FastPowerReads' voltage and current) and each push of the same kind;
 * ScooterService's 1 s tick drains the confirmed ones into RideStore.sample. Pure and single-threaded: both sides run on
 * the main looper.
 *
 * - A sample waits until the next push of its kind judges it: a speed push whose window (FastSpeedReads.window, the test
 *   riding mode's Max uses) holds it, or a power push that agrees (FastPowerReads.agrees), confirms it; any other push drops
 *   it. Only confirmed samples are ever drained, each once.
 * - A sample no push judged within its kind's push freshness plus a second (SPEED_EXPIRE_MS, POWER_EXPIRE_MS) is dropped,
 *   on the tick (expire()) or by a push that comes later than that, even one that agrees (judge()).
 * - The rate cap (5 a second, round 1 of #1057, F03): confirmed samples are kept one per cap interval (MIN_SPACING_MS from
 *   the interval's first), and the interval keeps its extreme: a higher speed, or a larger |volts x amps| pair, replaces
 *   the one held; one already drained stays written and the more extreme one follows it. So a ride's Max is never below
 *   riding mode's push-confirmed Max for the same samples. At most PENDING_MAX wait per kind.
 * - clear() drops everything waiting and confirmed (ride start and stop, a gap or heartbeat tick, a profile change).
 *   keep() decides each tick, before drain: a stop, a watch strike or the switch off close the kind for the rest of the
 *   link (close()); a reading not showing yet (being checked) holds nothing but stays open, so a verdict mid-ride starts
 *   recording with the next confirmed samples (F05). open() (a new link) takes samples again. Nothing already drained is
 *   ever taken back: rows written stay.
 * - No sample from a read that crossed a write (spec case 16): one asked at or before the latest write's start (write()),
 *   or sent while a write was in flight (asked(); a 0x72 read shared with the battery poll still goes), is refused, and
 *   BleController offers none while a write is in flight. The reads themselves pause for writes as before.
 * - The reads run with riding mode closed only while a ride records, and only for readings already showing (foreground();
 *   owner, Dec 9 2026, Q1): a scooter being checked shows nothing, so its check stays riding-mode-only.
 */
final class FastRecording {
    static final long SPEED_EXPIRE_MS = FastSpeedReads.PUSH_FRESH_MS + 1000;
    static final long POWER_EXPIRE_MS = FastPowerReads.PUSH_FRESH_MS + 1000;
    static final long MIN_SPACING_MS = 200;
    static final int PENDING_MAX = FastVerify.PENDING_MAX;
    /** Confirmed samples older than this against the newest drain are never kept (RideStore.FAST_MAX_AGE_MS). */
    static final long CONFIRMED_MAX_AGE_MS = RideStore.FAST_MAX_AGE_MS;
    /** A ride counts as recording this long after the service's ride tick last said so (the tick runs each second). */
    static final long RIDE_TICK_MS = 2500;

    /** Whether a ride records now: its tick (ms, -1 none or ended) came within RIDE_TICK_MS. Never a charge recording. */
    static boolean rideRecording(long tickMs, long nowMs) { return tickMs >= 0 && nowMs >= tickMs && nowMs - tickMs <= RIDE_TICK_MS; }
    /**
     * The reads' "foreground" (FastSpeedReads.wanted, FastPowerReads.wanted): riding mode in front, or a ride recording with
     * this reading showing. A reading being checked (showing false) reads only with riding mode in front.
     */
    static boolean foreground(boolean visible, boolean rideRecording, boolean showing) { return visible || rideRecording && showing; }

    private static final class Pending {
        final double first, second; final long askMs, landMs;
        Pending(double first, double second, long askMs, long landMs) { this.first = first; this.second = second; this.askMs = askMs; this.landMs = landMs; }
    }
    private static final class Kind {
        final boolean isSpeed;
        final ArrayDeque<Pending> pending = new ArrayDeque<>(), confirmed = new ArrayDeque<>();
        boolean closed;
        /** The cap interval: when it started (landing ms), the sample it keeps, and whether that one was drained already. */
        long spanStart = Long.MIN_VALUE; Pending held; boolean heldOut;
        Kind(boolean isSpeed) { this.isSpeed = isSpeed; }
        void clear() { pending.clear(); confirmed.clear(); spanStart = Long.MIN_VALUE; held = null; heldOut = false; }
        boolean take(Pending p) {
            if (closed || p.landMs < 0) return false;
            if (pending.size() >= PENDING_MAX) pending.removeFirst();
            pending.addLast(p); return true;
        }
        /** The more extreme of two samples of this kind: the higher speed, or the larger |volts x amps|. */
        boolean beyond(Pending a, Pending b) { return isSpeed ? a.first > b.first : Math.abs(a.first * a.second) > Math.abs(b.first * b.second); }
        /** A sample a push confirmed (in landing order): kept, replacing its interval's held one, or thinned (false). */
        boolean keep(Pending p) {
            if (held != null && p.landMs - spanStart < MIN_SPACING_MS) {
                if (!beyond(p, held)) return false;
                if (!heldOut) confirmed.removeLastOccurrence(held);
            } else spanStart = p.landMs;
            confirmed.addLast(p); held = p; heldOut = false; return true;
        }
    }
    private final Kind speed = new Kind(true), power = new Kind(false);
    private long confirmedCount, droppedCount, expiredCount, crossedCount, thinnedCount;
    /** When the latest write started (ms), or MIN_VALUE: a read asked at or before it crossed it. */
    private long writeMs = Long.MIN_VALUE;

    /** A write (a setting, Lock, range follow, keep-on) started at ms: samples from reads asked by then are never taken. */
    void write(long ms) { writeMs = Math.max(writeMs, ms); }
    /** A read was sent at ms; one sent while a write was in flight (a shared 0x72 still goes) crossed it (F02). */
    void asked(boolean writeBusy, long ms) { if (writeBusy) write(ms); }
    private boolean crossed(long askMs) { if (writeMs != Long.MIN_VALUE && askMs <= writeMs) { crossedCount++; return true; } return false; }

    /** A new shown speed sample (km/h) that was asked at askMs and landed at landMs; false when it isn't taken. */
    boolean offerSpeed(double kmh, long askMs, long landMs) {
        return RideStore.fastSpeed(kmh) && !crossed(askMs) && speed.take(new Pending(kmh, Double.NaN, askMs, landMs));
    }
    /** A new shown power sample (volts, amps). */
    boolean offerPower(double volts, double amps, long askMs, long landMs) {
        return RideStore.fastVoltage(volts) && RideStore.fastCurrent(amps) && !crossed(askMs) && power.take(new Pending(volts, amps, askMs, landMs));
    }
    /** A speed push (km/h) at ms judges every sample waiting that landed before it. */
    void speedPush(double kmh, long ms) {
        if (!Double.isFinite(kmh) || kmh < 0) return;
        judge(speed, ms, SPEED_EXPIRE_MS, p -> inside(kmh, FastSpeedReads.window(p.first, p.askMs, p.landMs, ms - FastSpeedReads.PUSH_LAG_MS, ms)));
    }
    /** A power push (volts, amps) at ms judges every power sample waiting that landed before it. */
    void powerPush(double volts, double amps, long ms) {
        if (!Double.isFinite(volts) || !Double.isFinite(amps) || volts <= 0) return;
        judge(power, ms, POWER_EXPIRE_MS, p -> FastPowerReads.agrees(p.first, p.second, volts, amps, Math.max(0, ms - p.askMs) + FastPowerReads.PUSH_LAG_MS));
    }
    private interface Agrees { boolean test(Pending p); }
    /** Judges the samples that landed by ms, oldest first: one past its kind's limit is dropped even if the push agrees (F04). */
    private void judge(Kind kind, long ms, long limit, Agrees agrees) {
        for (Iterator<Pending> it = kind.pending.iterator(); it.hasNext(); ) {
            Pending p = it.next();
            if (p.landMs > ms) continue;
            it.remove();
            if (ms - p.landMs > limit) expiredCount++;
            else if (!agrees.test(p)) droppedCount++;
            else { confirmedCount++; if (!kind.keep(p)) thinnedCount++; }
        }
    }
    private static boolean inside(double kmh, double[] window) { return kmh >= window[0] && kmh <= window[1]; }
    /** Drops samples no push judged in time (call each tick, before drain). */
    void expire(long nowMs) {
        expire(speed, nowMs, SPEED_EXPIRE_MS); expire(power, nowMs, POWER_EXPIRE_MS);
    }
    private void expire(Kind kind, long nowMs, long limit) {
        for (Iterator<Pending> it = kind.pending.iterator(); it.hasNext(); ) if (nowMs - it.next().landMs > limit) { it.remove(); expiredCount++; }
    }
    /**
     * The confirmed samples that landed at or before untilMono, oldest first, each once (RideStore.Fast; the store sorts
     * and writes them after this tick's frame). Confirmed samples older than CONFIRMED_MAX_AGE_MS are dropped.
     */
    List<RideStore.Fast> drain(long untilMono) {
        List<RideStore.Fast> out = new ArrayList<>();
        drain(speed, untilMono, out, true); drain(power, untilMono, out, false);
        return out;
    }
    private static void drain(Kind kind, long untilMono, List<RideStore.Fast> out, boolean isSpeed) {
        for (Iterator<Pending> it = kind.confirmed.iterator(); it.hasNext(); ) {
            Pending p = it.next();
            if (p.landMs > untilMono) continue;
            it.remove();
            if (p == kind.held) kind.heldOut = true;
            if (untilMono - p.landMs > CONFIRMED_MAX_AGE_MS) continue;
            out.add(isSpeed ? RideStore.Fast.speed(p.first, p.landMs, p.askMs) : RideStore.Fast.power(p.first, p.second, p.landMs, p.askMs));
        }
    }
    /** Drops everything waiting and confirmed (ride start/stop, a gap or heartbeat tick, a profile change). */
    void clear() { speed.clear(); power.clear(); }
    /** Drops the kind's samples and takes none for the rest of the link (a stop, a watch strike, the switch off). */
    void close(boolean isSpeed) { Kind k = isSpeed ? speed : power; k.clear(); k.closed = true; }
    /**
     * Each tick, before drain (spec case 2; round 1 of #1057, F05 and F01). A kind whose reads stopped on this link
     * (DISAGREES, MISSES, REFUSED, LAYOUT), that the check struck on this link (FastVerify.Link.stopped, read directly, so
     * the samples a striking push confirmed never leave), or with the switch off is closed for the rest of the link. One
     * not showing yet (a scooter being checked, or FAILED from an earlier link) holds nothing but stays open: when the
     * check's verdict comes mid-ride, the reading shows and recording starts with the next confirmed samples.
     */
    void keep(boolean isSpeed, boolean enabled, FastSpeedReads.Stop stop, boolean struck, boolean showing) {
        if (!enabled || stop != FastSpeedReads.Stop.NONE || struck) close(isSpeed);
        else if (!showing) (isSpeed ? speed : power).clear();
    }
    /** A new link: everything dropped, both kinds taken again. */
    void open() { clear(); speed.closed = false; power.closed = false; }
    boolean closed(boolean isSpeed) { return (isSpeed ? speed : power).closed; }
    int waiting(boolean isSpeed) { return (isSpeed ? speed : power).pending.size(); }
    long confirmed() { return confirmedCount; }
    long dropped() { return droppedCount; }
    long expired() { return expiredCount; }
    long crossed() { return crossedCount; }
    long thinned() { return thinnedCount; }
}
