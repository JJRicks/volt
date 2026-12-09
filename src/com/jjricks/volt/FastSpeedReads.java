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
 *   length doesn't match the model's layout, or a speed that disagrees with a fresh push by more than disagreeKmh(), or
 *   falls below the previous read by more than a real brake can (fallKmh()).
 * - The 0x71 speed is one byte (up to 25.5 km/h; what comes above is unknown), so it is used only while the latest push
 *   reads below PUSH_ONLY_FROM_KMH and it reads below that too; above, the pushes alone, and no read is asked at all.
 * - A byte that wrapped past 25.5 km/h reads low (26 km/h as 0.4), which a hard launch can make look like a fresh push's
 *   allowance. So a read must follow on from the previous read (CONTINUITY_MS, fallKmh()); with none that recent, one
 *   lower than a push at or above WRAP_GUARD_PUSH_KMH is not used (wrapped or braking, it can't tell; the push shows).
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
    /**
     * How far a 0x71 speed may differ from the latest push before the layout counts as wrong (disagreeKmh()): DISAGREE_KMH,
     * plus what the scooter can gain (RISE_KMH_PER_S) or lose (FALL_KMH_PER_S) over the push's age.
     */
    static final double DISAGREE_KMH = 5, RISE_KMH_PER_S = 10;
    /**
     * Strong braking on a scooter is about 25-30 km/h per second (0.7-0.85 g); FALL_KMH_PER_S takes the top of that, and
     * FALL_KMH covers the byte's 0.1 km/h steps and the answers' own timing (each lands 60-450 ms after the scooter read
     * it, so two answers 300 ms apart can be up to about 130 ms further apart on the wheel than on the phone at 30 km/h/s).
     */
    static final double FALL_KMH = 4, FALL_KMH_PER_S = 30;
    /**
     * A read this recent is the next one's reference (fallKmh()). Reads land every 300-450 ms. Within it a wrapped byte
     * always shows as a fall no brake explains: reaching 25.6 km/h from a read r takes (25.6 - r) / 10 s at a hard launch
     * (10 km/h/s), and the wrapped value then sits 25.6 km/h below the real speed: a fall of at least
     * 25.6 - 10 x 0.63 = 19.3 km/h over 500 ms on the phone (up to 630 ms on the wheel), against fallKmh(500) = 19 km/h.
     */
    static final long CONTINUITY_MS = 500;
    /**
     * With no recent read to follow on from, a read below a push at or above this isn't used. Below it, the push's 1.5 s
     * freshness can't reach 25.6 km/h short of 11.7 km/h/s (a third of a g, sustained), beyond a scooter's launch.
     */
    static final double WRAP_GUARD_PUSH_KMH = 8;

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
    /** The previous read that followed on (the next one's reference; fallKmh()) and when it landed, or -1. */
    private double readKmh = Double.NaN;
    private long readMs = -1;

    /** A new link (or none): everything starts again with this model's layout (ModelRegistry.rideReadSpeed; null: none). */
    void reset(int[] layout) {
        this.layout = layout == null ? null : layout.clone();
        outstanding = false; askedMs = -1; missesInRow = 0; reads = answers = misses = 0; stop = Stop.NONE;
        sampleKmh = Double.NaN; sampleMs = -1; pushKmh = Double.NaN; pushMs = -1; readKmh = Double.NaN; readMs = -1;
    }
    /** The model became known (or changed) on this link: its layout, keeping the counts. */
    void layout(int[] layout) {
        if (java.util.Arrays.equals(this.layout, layout)) return;
        this.layout = layout == null ? null : layout.clone();
        sampleKmh = Double.NaN; sampleMs = -1; readKmh = Double.NaN; readMs = -1;
    }
    boolean supported() { return layout != null; }

    /** A screen showing the live speed says so (riding mode's refresh). */
    void shown(long nowMs) { shownMs = nowMs; }
    /** The scooter pushed its ride report: speed in km/h. */
    void pushed(double kmh, long nowMs) { if (Double.isFinite(kmh) && kmh >= 0) { pushKmh = kmh; pushMs = nowMs; } }

    /** Whether reads should run now (before the write and cadence checks of due()). */
    boolean wanted(boolean enabled, boolean ready, boolean foreground, long nowMs) {
        return wanted(enabled, ready, foreground, false, nowMs);
    }
    /**
     * CAPTURE BUILD ONLY. capture: a development build keeps the raw replies (FastSpeedCapture), so a layout or
     * disagreement stop (a wrapped byte above 25.5 km/h trips the continuity guard) ends only their use, not the reads;
     * misses and refusals end both. A release build never captures.
     */
    boolean wanted(boolean enabled, boolean ready, boolean foreground, boolean capture, long nowMs) {
        boolean reading = stop == Stop.NONE || capture && (stop == Stop.LAYOUT || stop == Stop.DISAGREES);
        return enabled && layout != null && reading && ready && foreground
                && shownMs >= 0 && nowMs >= shownMs && nowMs - shownMs <= SHOWN_HOLD_MS;
    }

    /** Whether to ask for a 0x71 now. */
    boolean due(boolean wanted, boolean writeBusy, long nowMs) { return due(wanted, writeBusy, false, nowMs); }
    /** CAPTURE BUILD ONLY. capture: reads also run at speeds the display doesn't use them for (the 20 km/h push-only rule). */
    boolean due(boolean wanted, boolean writeBusy, boolean capture, long nowMs) {
        if (!wanted || writeBusy || outstanding) return false;
        if (askedMs >= 0 && nowMs - askedMs < PERIOD_MS) return false;
        return capture || !pushOnly(nowMs);
    }
    /** True while the pushes alone show the speed: the latest fresh push is at or above PUSH_ONLY_FROM_KMH. */
    boolean pushOnly(long nowMs) {
        return pushMs >= 0 && nowMs - pushMs <= PUSH_FRESH_MS && pushKmh >= PUSH_ONLY_FROM_KMH;
    }
    /** A read went to the radio (BleController.pump): its answer is due within ANSWER_TIMEOUT_MS. */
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
        boolean follows = readMs >= 0 && nowMs >= readMs && nowMs - readMs <= CONTINUITY_MS;
        if (follows) {
            // Lower than the previous read by more than a brake can: a wrapped byte (or a wrong layout).
            if (kmh < readKmh - fallKmh(nowMs - readMs)) return disagrees();
        } else if (!fresh || pushKmh >= WRAP_GUARD_PUSH_KMH && kmh < pushKmh) {
            // Nothing recent to follow on from: below a push this fast it may be a wrapped byte. Not used, and no reference.
            return null;
        }
        if (fresh && (kmh - pushKmh > disagreeKmh(nowMs - pushMs, false) || pushKmh - kmh > disagreeKmh(nowMs - pushMs, true))) return disagrees();
        readKmh = kmh; readMs = nowMs;
        if (!fresh || pushKmh >= PUSH_ONLY_FROM_KMH || kmh >= PUSH_ONLY_FROM_KMH) return null;
        sampleKmh = kmh; sampleMs = nowMs;
        return kmh;
    }
    private Double disagrees() {
        stop = Stop.DISAGREES; sampleKmh = Double.NaN; sampleMs = -1;
        return null;
    }

    /**
     * The most a real speed change can explain against a push this old: DISAGREE_KMH plus RISE_KMH_PER_S (the 0x71 speed
     * above the push) or FALL_KMH_PER_S (below it) of its age.
     */
    static double disagreeKmh(long pushAgeMs, boolean falling) {
        return DISAGREE_KMH + (falling ? FALL_KMH_PER_S : RISE_KMH_PER_S) * Math.max(0, Math.min(PUSH_FRESH_MS, pushAgeMs)) / 1000.0;
    }
    /** The most a read may fall below the previous one this many ms earlier: FALL_KMH plus FALL_KMH_PER_S of the time. */
    static double fallKmh(long sinceMs) {
        return FALL_KMH + FALL_KMH_PER_S * Math.max(0, Math.min(CONTINUITY_MS, sinceMs)) / 1000.0;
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
    /**
     * BleController's read loop (one handler tick every 50 ms while it runs). Riding mode's refresh starts it; a tick that
     * finds nothing wanted, outstanding or queued ends it; and every end of a link or pause that cancels the handler's
     * pending work (close(), suspend()) must stop() it, or the loop stays marked running with no tick left and riding
     * mode's refreshes never start it again on the next link (review of cfdd7953, F01; seen on a ride Dec 8).
     */
    static final class Loop {
        private boolean running;
        boolean running() { return running; }
        /** A refresh of a screen showing the live speed: true when the loop must start (post its first tick). */
        boolean start(boolean enabled) {
            if (running || !enabled) return false;
            running = true;
            return true;
        }
        /** A tick: true to go on (post the next one); false ends the loop. */
        boolean keep(boolean wanted, boolean outstanding, boolean queued) {
            if (wanted || outstanding || queued) return true;
            running = false;
            return false;
        }
        /** The link ended, or the handler's pending work was cancelled with the posted tick in it. */
        void stop() { running = false; }
    }

    /** The connection activity's line: numbers only. */
    String summary() {
        return "Faster readings: " + reads + " reads, " + answers + " answers, " + misses + " misses"
                + (stop == Stop.NONE ? "" : "; stopped (" + stop.name().toLowerCase(java.util.Locale.ROOT) + ")");
    }
}
