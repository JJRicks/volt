package com.jjricks.volt;

/**
 * Max and Avg for one open riding mode. Android-free and clock-free, so the JVM tests drive it with
 * synthetic readings. The service's Telemetry feeds it every speed reading as it arrives, so a locked
 * phone or a coalesced screen refresh loses nothing; the screen's refresh feeds it too, which is how a
 * reading from just before opening becomes the baseline. Readings already counted add nothing.
 *
 * Avg is time-weighted over the intervals the scooter was moving, with each interval's speed the mean of
 * its two ends: the same rule as a recording's moving average, so a ride's last second before a stop
 * counts. An interval only counts from opening on, and a gap in the readings is not moving time, nor is
 * the time across a new connection, however short.
 */
final class RidingSpeed {
    /**
     * Max and Avg's moving line, km/h: a reading at or above it can be Max, and an interval with both ends under it isn't
     * moving time. Its own 1 km/h, as riding mode has always counted (it used to borrow RidingFrames.STOPPED_KMH, which is
     * now 1 mph for the stopped controls only). A recording's moving average (RideStore) counts an interval whose mean
     * speed is over 0.5 km/h instead; this line is unchanged by the controls' gate.
     */
    static final double MOVING_KMH = 1;
    /**
     * Length of state(): seen, top, moving time, moving km/h-ms, last reading's time and speed, and its interval; then the
     * pushes' own top (pushedTopKmh) as an eighth only when a faster peak made the two differ, so a ride without one saves
     * as before (and the iPhone's parity files stay as they are).
     */
    private static final int STATE_LENGTH = 7;
    private final long openedMs;
    private boolean seen;
    private double topKmh, movingMs, movingKmhMs, lastKmh;
    /**
     * The top of the pushed readings alone: Avg's dash (moved for no measurable time) looks at it, never at a faster peak
     * top() added (review of #1019, F03). In state() when it differs from topKmh (review of #1027, F05); a save without it
     * restores it as topKmh, the rule before this.
     */
    private double pushedTopKmh;
    /** When the newest reading counted was measured, or -1 before any. */
    private long lastMs = -1;
    /** A new connection began after that reading: it still spots a repeat, but no interval starts from it. */
    private boolean unanchored;
    /** The readings' measured interval, an EMA like RidingValues', which decides what counts as a gap. */
    private double intervalMs = RidingValues.RIDE_NOMINAL_MS;

    RidingSpeed(long openedMs) { this.openedMs = openedMs; }

    /** Carries on from state(); saved is ignored unless it has that shape, and a time from a later boot is no baseline. */
    RidingSpeed(long openedMs, double[] saved, long nowMs) {
        this(openedMs);
        if (saved == null || saved.length != STATE_LENGTH && saved.length != STATE_LENGTH + 1) return;
        seen = saved[0] != 0;
        topKmh = saved[1];
        movingMs = saved[2];
        movingKmhMs = saved[3];
        lastMs = (long) saved[4];
        lastKmh = saved[5];
        intervalMs = saved[6];
        if (lastMs > nowMs) lastMs = -1;
        pushedTopKmh = topKmh;
        // The pushes' own top, when saved: never above the top (which takes every push), and a number.
        if (saved.length > STATE_LENGTH && Double.isFinite(saved[STATE_LENGTH]) && saved[STATE_LENGTH] >= 0) pushedTopKmh = Math.min(saved[STATE_LENGTH], topKmh);
    }

    long openedMs() { return openedMs; }

    /** Saved without the last time once unanchored: a restored collector has no repeats to spot. */
    synchronized double[] state() {
        double[] state = {seen ? 1 : 0, topKmh, movingMs, movingKmhMs, unanchored ? -1 : lastMs, lastKmh, intervalMs};
        if (pushedTopKmh == topKmh) return state;
        double[] longer = java.util.Arrays.copyOf(state, STATE_LENGTH + 1);
        longer[STATE_LENGTH] = pushedTopKmh;
        return longer;
    }

    /** A new connection: Max and Avg stand, and the next reading starts a new interval however soon it comes. */
    synchronized void connectionReset() { unanchored = lastMs >= 0; }

    /** One speed reading and when it was measured. Time across a dropout isn't counted, the same gap rule as the speed trace. */
    synchronized void accept(double kmh, long atMs) {
        if (!Double.isFinite(kmh) || atMs < 0 || atMs <= lastMs) return;
        long previousMs = lastMs;
        double previousKmh = lastKmh;
        boolean first = previousMs < 0 || unanchored;
        unanchored = false;
        seen = true;
        lastMs = atMs;
        lastKmh = kmh;
        if (kmh >= MOVING_KMH) { topKmh = Math.max(topKmh, kmh); pushedTopKmh = Math.max(pushedTopKmh, kmh); }
        if (first) return;
        long stepMs = atMs - previousMs;
        boolean joined = stepMs <= Math.max(RidingValues.MIN_GAP_MS, RidingValues.GAP_INTERVALS * intervalMs);
        // A dropout is staleness, not cadence: it doesn't stretch the interval.
        if (stepMs <= RidingValues.GAP_INTERVALS * intervalMs)
            intervalMs = RidingValues.clampInterval(intervalMs * (1 - RidingValues.EMA_ALPHA) + stepMs * RidingValues.EMA_ALPHA);
        // A baseline from before this open: only the part of the interval after opening is this session's.
        long startMs = Math.max(previousMs, openedMs);
        if (!joined || atMs <= startMs) return;
        double startKmh = previousKmh + (kmh - previousKmh) * (startMs - previousMs) / stepMs;
        if (startKmh < MOVING_KMH && kmh < MOVING_KMH) return;
        movingMs += atMs - startMs;
        movingKmhMs += (startKmh + kmh) / 2 * (atMs - startMs);
    }

    /**
     * A faster live reading a later push agreed with (FastSpeedReads.top): it raises Max only. Nothing else (the average,
     * the moving time, Avg's dash) takes it; before the first pushed reading it is ignored.
     */
    synchronized void top(double kmh) { if (seen && Double.isFinite(kmh) && kmh >= MOVING_KMH) topKmh = Math.max(topKmh, kmh); }

    /** Top speed since opening: null before the first speed reading, then 0 until something has moved. */
    synchronized Double maxKmh() { return seen ? topKmh : null; }

    /**
     * Moving average since opening: null before the first reading or when the pushes have moved for no measurable time, 0
     * when no push has moved (a faster peak alone, however agreed, leaves it 0).
     */
    synchronized Double averageKmh() {
        if (!seen) return null;
        if (movingMs > 0) return movingKmhMs / movingMs;
        return pushedTopKmh > 0 ? null : Double.valueOf(0);
    }
}
