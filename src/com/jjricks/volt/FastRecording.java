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
 * - A sample no push judged within its kind's push freshness plus a second (SPEED_EXPIRE_MS, POWER_EXPIRE_MS) is dropped.
 * - At most one sample per MIN_SPACING_MS per kind (5 a second) is taken, and at most PENDING_MAX wait per kind.
 * - clear() drops everything waiting and confirmed (ride start and stop, a gap or heartbeat tick, a profile change).
 *   close() also refuses the kind for the rest of the link (a stop, a watch strike, the switch turned off; keep() decides);
 *   open() (a new link) takes samples again. Nothing already drained is ever taken back: rows written stay.
 * - No sample from a read that crossed a write (spec case 16): one asked at or before the latest write's start (write()) is
 *   refused, and BleController offers none while a write is in flight. The reads themselves pause for writes as before.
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
        final ArrayDeque<Pending> pending = new ArrayDeque<>(), confirmed = new ArrayDeque<>();
        boolean closed; long lastOffer = Long.MIN_VALUE;
        void clear() { pending.clear(); confirmed.clear(); lastOffer = Long.MIN_VALUE; }
        boolean take(Pending p) {
            if (closed || p.landMs < 0 || lastOffer != Long.MIN_VALUE && p.landMs - lastOffer < MIN_SPACING_MS) return false;
            if (pending.size() >= PENDING_MAX) pending.removeFirst();
            pending.addLast(p); lastOffer = p.landMs; return true;
        }
    }
    private final Kind speed = new Kind(), power = new Kind();
    private long confirmedCount, droppedCount, expiredCount, crossedCount;
    /** When the latest write started (ms), or MIN_VALUE: a read asked at or before it crossed it. */
    private long writeMs = Long.MIN_VALUE;

    /** A write (a setting, Lock, range follow, keep-on) started at ms: samples from reads asked by then are never taken. */
    void write(long ms) { writeMs = Math.max(writeMs, ms); }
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
        judge(speed, ms, p -> inside(kmh, FastSpeedReads.window(p.first, p.askMs, p.landMs, ms - FastSpeedReads.PUSH_LAG_MS, ms)));
    }
    /** A power push (volts, amps) at ms judges every power sample waiting that landed before it. */
    void powerPush(double volts, double amps, long ms) {
        if (!Double.isFinite(volts) || !Double.isFinite(amps) || volts <= 0) return;
        judge(power, ms, p -> FastPowerReads.agrees(p.first, p.second, volts, amps, Math.max(0, ms - p.askMs) + FastPowerReads.PUSH_LAG_MS));
    }
    private interface Agrees { boolean test(Pending p); }
    private void judge(Kind kind, long ms, Agrees agrees) {
        for (Iterator<Pending> it = kind.pending.iterator(); it.hasNext(); ) {
            Pending p = it.next();
            if (p.landMs > ms) continue;
            it.remove();
            if (agrees.test(p)) { kind.confirmed.addLast(p); confirmedCount++; } else droppedCount++;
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
            if (untilMono - p.landMs > CONFIRMED_MAX_AGE_MS) continue;
            out.add(isSpeed ? RideStore.Fast.speed(p.first, p.landMs, p.askMs) : RideStore.Fast.power(p.first, p.second, p.landMs, p.askMs));
        }
    }
    /** Drops everything waiting and confirmed (ride start/stop, a gap or heartbeat tick, a profile change). */
    void clear() { speed.clear(); power.clear(); }
    /** Drops the kind's samples and takes none for the rest of the link (a stop, a watch strike, the switch off). */
    void close(boolean isSpeed) { Kind k = isSpeed ? speed : power; k.clear(); k.closed = true; }
    /**
     * Each tick, before drain: a kind whose reads stopped on this link (DISAGREES, MISSES, REFUSED, LAYOUT), that isn't
     * showing (a scooter being checked, a watch strike, a demotion) or with the switch off is closed (spec case 2).
     */
    void keep(boolean isSpeed, boolean enabled, FastSpeedReads.Stop stop, boolean showing) {
        if (!enabled || stop != FastSpeedReads.Stop.NONE || !showing) close(isSpeed);
    }
    /** A new link: everything dropped, both kinds taken again. */
    void open() { clear(); speed.closed = false; power.closed = false; }
    boolean closed(boolean isSpeed) { return (isSpeed ? speed : power).closed; }
    int waiting(boolean isSpeed) { return (isSpeed ? speed : power).pending.size(); }
    long confirmed() { return confirmedCount; }
    long dropped() { return droppedCount; }
    long expired() { return expiredCount; }
    long crossed() { return crossedCount; }
}
