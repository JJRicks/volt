package com.jjricks.volt;

/**
 * Faster live readings (Lab, off by default; 2.0.8 docket item 3). The scooter pushes its ride report (0x92) about once a
 * second; with this on, BleController also asks for the ride read (0x71) between pushes while riding mode is on screen,
 * and riding mode shows that speed when it is newer than the push. It only ever reads, and only feeds what is shown:
 * recordings, the range estimate and every other reading still take the pushed speed alone.
 *
 * Measured on a UT5 Ultra X (25852), Dec 8 2026, rolling at walking pace: pushes every 1065 ms (median); 0x71 asked every
 * 250 ms answered in 150 ms (median, max 454 ms), 14 bytes, byte 0 speed x10 km/h. In 36 of 54 push intervals 0x71 held
 * values beyond the previous push, and in 18 it showed the next push's speed early. Cost: about +220 frames / +1.5 kB sent
 * and +5.2 kB received per minute. Other families: ModelRegistry.rideReadSpeed (none known yet).
 *
 * The rules, pure and on one clock (elapsed ms):
 * - Wanted only with the switch on, a known layout, the link ready, Volt in front and a screen that shows the live speed
 *   saying so within SHOWN_HOLD_MS (shown()). Never while a write is in flight (due()'s writeBusy).
 * - One read at a time: the next is asked when the previous answer lands, no sooner than PERIOD_MS after the previous ask,
 *   or once it has gone ANSWER_TIMEOUT_MS unanswered (a miss).
 * - It stops for the rest of the link, silently, after MISSES_TO_STOP misses in a row, an error status, an answer whose
 *   length doesn't match the model's layout, or a speed that disagrees with a fresh push by more than disagreeKmh().
 * - The 0x71 speed is one byte (up to 25.5 km/h; what comes above is unknown), so it is used only while the latest push
 *   reads below PUSH_ONLY_FROM_KMH and it reads below that too; above, the pushes alone. Out of that range no read is
 *   asked at all, unless a development build's capture wants the replies (capture).
 */
final class FastSpeedReads {
    /** The Lab switch (app_settings; travels in a backup). Off when absent. */
    static final String KEY = "faster_live_readings";
    static final int CMD = 0x71;
    static final long PERIOD_MS = 300;
    static final long ANSWER_TIMEOUT_MS = 1000;
    static final int MISSES_TO_STOP = 3;
    /** A screen's "the live speed is showing" (shown()) counts this long. */
    static final long SHOWN_HOLD_MS = 1500;
    /** The 0x71 speed is used only while the latest push, and the answer itself, read below this. */
    static final double PUSH_ONLY_FROM_KMH = 20;
    /**
     * A push older than this is no reference: the 0x71 speed waits for a fresh one. Pushes come about once a second; kept
     * short so that a byte wrapped past 25.5 km/h can't hide inside disagreeKmh()'s allowance for a push's age.
     */
    static final long PUSH_FRESH_MS = 1500;
    /** How far a 0x71 speed may differ from the latest push before the layout counts as wrong (disagreeKmh()). */
    static final double DISAGREE_KMH = 5, DISAGREE_KMH_PER_S = 6;

    enum Stop { NONE, MISSES, REFUSED, LAYOUT, DISAGREES }

    private int[] layout;
    private boolean outstanding;
    private long askedMs = -1, shownMs = -1;
    private int missesInRow;
    private long reads, answers, misses;
    private Stop stop = Stop.NONE;
    private double sampleKmh = Double.NaN;
    private long sampleMs = -1;
    /** The latest push's speed and time (elapsed ms), or -1. */
    private double pushKmh = Double.NaN;
    private long pushMs = -1;

    /** A new link (or none): everything starts again with this model's layout (ModelRegistry.rideReadSpeed; null: none). */
    void reset(int[] layout) {
        this.layout = layout == null ? null : layout.clone();
        outstanding = false; askedMs = -1; missesInRow = 0; reads = answers = misses = 0; stop = Stop.NONE;
        sampleKmh = Double.NaN; sampleMs = -1; pushKmh = Double.NaN; pushMs = -1;
    }
    /** The model became known (or changed) on this link: its layout, keeping the counts. */
    void layout(int[] layout) {
        if (java.util.Arrays.equals(this.layout, layout)) return;
        this.layout = layout == null ? null : layout.clone();
        sampleKmh = Double.NaN; sampleMs = -1;
    }
    boolean supported() { return layout != null; }

    /** A screen showing the live speed says so (riding mode's refresh). */
    void shown(long nowMs) { shownMs = nowMs; }
    /** The scooter pushed its ride report: speed in km/h. */
    void pushed(double kmh, long nowMs) { if (Double.isFinite(kmh) && kmh >= 0) { pushKmh = kmh; pushMs = nowMs; } }

    /**
     * Whether reads should run now (before the write and cadence checks of due()). capture: a development build keeps the
     * raw replies (FastSpeedCapture), so a layout or disagreement stop ends only their use, not the reads; misses and
     * refusals end both. A release build never captures.
     */
    boolean wanted(boolean enabled, boolean ready, boolean foreground, boolean capture, long nowMs) {
        boolean reading = stop == Stop.NONE || capture && (stop == Stop.LAYOUT || stop == Stop.DISAGREES);
        return enabled && layout != null && reading && ready && foreground
                && shownMs >= 0 && nowMs >= shownMs && nowMs - shownMs <= SHOWN_HOLD_MS;
    }

    /**
     * Whether to ask for a 0x71 now. capture: a development build is keeping the raw replies, so reads also run at
     * speeds the display doesn't use them for.
     */
    boolean due(boolean wanted, boolean writeBusy, boolean capture, long nowMs) {
        if (!wanted || writeBusy || outstanding) return false;
        if (askedMs >= 0 && nowMs - askedMs < PERIOD_MS) return false;
        return capture || !pushOnly(nowMs);
    }
    /** True while the pushes alone show the speed: the latest fresh push is at or above PUSH_ONLY_FROM_KMH. */
    boolean pushOnly(long nowMs) {
        return pushMs >= 0 && nowMs - pushMs <= PUSH_FRESH_MS && pushKmh >= PUSH_ONLY_FROM_KMH;
    }
    void asked(long nowMs) { outstanding = true; askedMs = nowMs; reads++; }
    boolean outstanding() { return outstanding; }

    /** An unanswered read past ANSWER_TIMEOUT_MS is a miss; true when this call counted one. */
    boolean expire(long nowMs) {
        if (!outstanding || nowMs - askedMs < ANSWER_TIMEOUT_MS) return false;
        outstanding = false; misses++;
        if (++missesInRow >= MISSES_TO_STOP && stop == Stop.NONE) stop = Stop.MISSES;
        return true;
    }

    /**
     * A 0x71 answer: status and the payload after it. Only an answer to a read this asked for counts (the connection's own
     * probe gets its answer too). Returns the speed it accepted for showing, or null.
     */
    Double answered(int status, byte[] payload, long nowMs) {
        if (!outstanding) return null;
        outstanding = false; answers++; missesInRow = 0;
        if (stop != Stop.NONE || layout == null) return null;
        if (status != 0) { stop = Stop.REFUSED; return null; }
        Double kmh = speed(layout, payload);
        if (kmh == null) { stop = Stop.LAYOUT; return null; }
        boolean fresh = pushMs >= 0 && nowMs >= pushMs && nowMs - pushMs <= PUSH_FRESH_MS;
        if (!fresh || pushKmh >= PUSH_ONLY_FROM_KMH || kmh >= PUSH_ONLY_FROM_KMH) return null;
        if (Math.abs(kmh - pushKmh) > disagreeKmh(nowMs - pushMs)) { stop = Stop.DISAGREES; sampleKmh = Double.NaN; sampleMs = -1; return null; }
        sampleKmh = kmh; sampleMs = nowMs;
        return kmh;
    }

    /** The most a real speed change can explain over a push this old: DISAGREE_KMH plus DISAGREE_KMH_PER_S of its age. */
    static double disagreeKmh(long pushAgeMs) {
        return DISAGREE_KMH + DISAGREE_KMH_PER_S * Math.max(0, Math.min(PUSH_FRESH_MS, pushAgeMs)) / 1000.0;
    }

    /** The speed (km/h) at the layout's byte, or null when the payload isn't the layout's length. */
    static Double speed(int[] layout, byte[] payload) {
        if (layout == null || payload == null || layout.length < 2 || payload.length != layout[0] || layout[1] >= payload.length) return null;
        return (payload[layout[1]] & 255) / 10.0;
    }

    /** The latest speed accepted for showing, or null: none, stopped, or nothing on this link. */
    Double sampleKmh() { return stop == Stop.NONE && sampleMs >= 0 ? sampleKmh : null; }
    long sampleMs() { return stop == Stop.NONE ? sampleMs : -1; }
    Stop stop() { return stop; }
    long reads() { return reads; }
    long answers() { return answers; }
    long misses() { return misses; }
    /** The connection activity's line: numbers only. */
    String summary() {
        return "Faster readings: " + reads + " reads, " + answers + " answers, " + misses + " misses"
                + (stop == Stop.NONE ? "" : "; stopped (" + stop.name().toLowerCase(java.util.Locale.ROOT) + ")");
    }
}
