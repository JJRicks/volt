package com.jjricks.volt;

/**
 * Faster live readings (Lab; on unless switched off, 2.0.8; docket item 3). The scooter pushes its ride report (0x92) about once a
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
 * - The speed byte is (speed x 10) mod 256: one byte that wraps every WRAP_KMH (25.6 km/h; the owner's ride to 59.6 km/h,
 *   Dec 8 2026, read 0x2B = 4.3 at a real 29.9 and 0x1C = 2.8 at a real 54.0; byte 1 is not a high byte). So each answer is
 *   unwrapped: of the speeds it can stand for (byte + 25.6 x k), the one the scooter can have reached from a reference
 *   (unwrap()): the previous accepted answer if it is at most CONTINUITY_MS old, else the latest push if it is at most
 *   PUSH_FRESH_MS old (a re-anchor). "Reached" is reachKmh(): REACH_KMH plus RISE_KMH_PER_S up or FALL_KMH_PER_S down per
 *   second since the reference. Exactly one candidate in reach is the speed; none, or two, and the answer isn't used and
 *   the next one starts again from the push. No reference at all (no recent answer, no fresh push): not used.
 * - It stops for the rest of the link, silently, after MISSES_TO_STOP misses in a row, an error status, an answer whose
 *   length doesn't match the model's layout, or an unwrapped speed further from the latest push than disagreeKmh() allows
 *   (a wrong layout, not a wrap).
 * - Verifying (FastVerify; a family not verified by hand, while this scooter's check runs): the same reads and stops, at
 *   FastVerify.VERIFY_PERIOD_MS, and nothing is shown (sampleKmh() is null); answered() still returns each unwrapped speed
 *   for the check.
 */
final class FastSpeedReads {
    /** The Lab switch (app_settings; travels in a backup). On when absent (the owner, Dec 8 2026); an explicit off stays off. */
    static final String KEY = "faster_live_readings";
    /** KEY's value when absent: every reader of KEY (BleController, the Lab's switch) uses this one default. */
    static final boolean DEFAULT_ON = true;
    static final int CMD = 0x71;
    static final long PERIOD_MS = 300;
    static final long ANSWER_TIMEOUT_MS = 1000;
    static final int MISSES_TO_STOP = 3;
    /** A screen's "the live speed is showing" (shown()) counts this long. */
    static final long SHOWN_HOLD_MS = 1500;
    /** One byte of speed x 10 wraps every 256 tenths. */
    static final double WRAP_KMH = 25.6;
    /** The previous accepted answer is the next one's reference this long (answers land about 300 ms apart). */
    static final long CONTINUITY_MS = 1500;
    /** With no recent answer, a push this recent re-anchors the unwrapping (pushes come about once a second). */
    static final long PUSH_FRESH_MS = 1500;
    /**
     * A push's speed may be this much older than its landing. On the owner's ride the pushes lined up with the answers
     * (which land about 150 ms after the scooter reads them) best with no shift at all; this allows a little more.
     */
    static final long PUSH_LAG_MS = 200;
    /**
     * What the scooter can have reached since a reference (reachKmh()): REACH_KMH for the byte's steps and the scooter's
     * own measurement, plus a hard launch (RISE_KMH_PER_S; between pushes the owner's ride peaked at 11.7 km/h/s) or strong
     * braking (FALL_KMH_PER_S, about 0.85 g) per second. The time is the most the wheel's clock can have moved: from the
     * reference's ask (or a push's landing less PUSH_LAG_MS) to this answer's landing. Answers land about 300 ms apart,
     * which keeps the window narrower than two candidates (WRAP_KMH apart) at a steady speed or a launch.
     */
    static final double REACH_KMH = 4, RISE_KMH_PER_S = 12, FALL_KMH_PER_S = 30;
    /**
     * How far an unwrapped speed may sit from the latest push before the layout counts as wrong (disagreeKmh()):
     * DISAGREE_KMH, plus what the scooter can gain or lose (RISE_KMH_PER_S, FALL_KMH_PER_S) over the push's age.
     */
    static final double DISAGREE_KMH = 12;

    enum Stop { NONE, MISSES, REFUSED, LAYOUT, DISAGREES }

    private int[] layout;
    private boolean outstanding;
    private long askedMs = -1, shownMs = -1;
    private int missesInRow;
    private long reads, answers, misses;
    private Stop stop = Stop.NONE;
    /** Showing (a verified family or scooter) at PERIOD_MS, or verifying: nothing shown, at the slower pace. */
    private boolean show = true;
    private long periodMs = PERIOD_MS;
    private double sampleKmh = Double.NaN;
    private long sampleMs = -1;
    /** The latest push's speed and time (elapsed ms), or -1. */
    private double pushKmh = Double.NaN;
    private long pushMs = -1;
    /** The previous accepted answer, unwrapped (the next one's reference; unwrap()), and when it landed, or -1. */
    private double readKmh = Double.NaN;
    private long readMs = -1, readAskMs = -1;

    /** A new link (or none): everything starts again with this model's layout (ModelRegistry.rideReadSpeed; null: none). */
    void reset(int[] layout) {
        this.layout = layout == null ? null : layout.clone();
        outstanding = false; askedMs = -1; missesInRow = 0; reads = answers = misses = 0; stop = Stop.NONE;
        sampleKmh = Double.NaN; sampleMs = -1; pushKmh = Double.NaN; pushMs = -1; readKmh = Double.NaN; readMs = readAskMs = -1;
    }
    /** The model became known (or changed) on this link: its layout, keeping the counts. */
    void layout(int[] layout) {
        if (java.util.Arrays.equals(this.layout, layout)) return;
        this.layout = layout == null ? null : layout.clone();
        sampleKmh = Double.NaN; sampleMs = -1; readKmh = Double.NaN; readMs = readAskMs = -1;
    }
    boolean supported() { return layout != null; }
    /** Showing (PERIOD_MS, sampleKmh() offered) or verifying (FastVerify.VERIFY_PERIOD_MS, nothing shown). */
    void showing(boolean show) { this.show = show; periodMs = show ? PERIOD_MS : FastVerify.VERIFY_PERIOD_MS; }
    boolean showing() { return show; }

    /** A screen showing the live speed says so (riding mode's refresh). */
    void shown(long nowMs) { shownMs = nowMs; }
    /** The scooter pushed its ride report: speed in km/h. */
    void pushed(double kmh, long nowMs) { if (Double.isFinite(kmh) && kmh >= 0) { pushKmh = kmh; pushMs = nowMs; } }

    /** Whether reads should run now (before the write and cadence checks of due()). */
    boolean wanted(boolean enabled, boolean ready, boolean foreground, long nowMs) {
        return enabled && layout != null && stop == Stop.NONE && ready && foreground
                && shownMs >= 0 && nowMs >= shownMs && nowMs - shownMs <= SHOWN_HOLD_MS;
    }

    /** Whether to ask for a 0x71 now. */
    boolean due(boolean wanted, boolean writeBusy, long nowMs) {
        if (!wanted || writeBusy || outstanding) return false;
        return askedMs < 0 || nowMs - askedMs >= periodMs;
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
     * probe gets its answer too). Returns the speed it accepted for showing (unwrapped), or null.
     */
    Double answered(int status, byte[] payload, long nowMs) {
        if (!outstanding) return null;
        outstanding = false; answers++; missesInRow = 0;
        if (stop != Stop.NONE || layout == null) return null;
        if (status != 0) { stop = Stop.REFUSED; return null; }
        Double wire = speed(layout, payload);
        if (wire == null) { stop = Stop.LAYOUT; return null; }
        // On the wheel's clock the scooter read this answer between its ask and now, the previous one between its own ask
        // and landing, and a push up to PUSH_LAG_MS before it landed: the spans below cover the most time between them.
        long askMs = Math.min(askedMs, nowMs);
        Double kmh = null;
        // Follow on from the previous answer; failing that (none recent, or it can't tell), re-anchor on a fresh push.
        if (readMs >= 0 && nowMs >= readMs && nowMs - readMs <= CONTINUITY_MS) kmh = unwrap(wire, readKmh, nowMs - readAskMs);
        boolean pushKnown = pushMs >= 0 && nowMs >= pushMs;
        long pushSpan = pushKnown ? Math.max(nowMs - pushMs + PUSH_LAG_MS, pushMs - askMs) : -1;
        if (kmh == null && pushKnown && nowMs - pushMs <= PUSH_FRESH_MS) kmh = unwrap(wire, pushKmh, pushSpan);
        if (kmh == null) { readKmh = Double.NaN; readMs = readAskMs = -1; return null; }
        if (pushKnown && !agrees(kmh, pushKmh, pushSpan)) {
            stop = Stop.DISAGREES; sampleKmh = Double.NaN; sampleMs = -1; readKmh = Double.NaN; readMs = readAskMs = -1;
            return null;
        }
        readKmh = kmh; readMs = nowMs; readAskMs = askMs;
        sampleKmh = kmh; sampleMs = nowMs;
        return kmh;
    }

    /**
     * The one speed the wire byte's value can stand for (wire + WRAP_KMH x k) that the scooter can have reached from refKmh
     * sinceMs earlier (reachKmh()), or null when none or more than one can.
     */
    static Double unwrap(double wireKmh, double refKmh, long sinceMs) {
        if (!Double.isFinite(wireKmh) || !Double.isFinite(refKmh)) return null;
        double low = refKmh - reachKmh(sinceMs, true), high = refKmh + reachKmh(sinceMs, false);
        Double found = null;
        for (int k = 0; wireKmh + WRAP_KMH * k <= high; k++) {
            double kmh = Math.round((wireKmh + WRAP_KMH * k) * 10) / 10.0;
            if (kmh < low) continue;
            if (found != null) return null;
            found = kmh;
        }
        return found;
    }
    /** How far the speed can have moved, down (falling) or up, in this many ms: REACH_KMH plus the rate's share. */
    static double reachKmh(long sinceMs, boolean falling) {
        return REACH_KMH + (falling ? FALL_KMH_PER_S : RISE_KMH_PER_S) * Math.max(0, sinceMs) / 1000.0;
    }
    /** Whether an unwrapped speed sits where a push this old allows (disagreeKmh()). */
    static boolean agrees(double kmh, double pushKmh, long pushAgeMs) {
        return kmh - pushKmh <= disagreeKmh(pushAgeMs, false) && pushKmh - kmh <= disagreeKmh(pushAgeMs, true);
    }
    /**
     * The most an unwrapped speed may differ from a push this old: DISAGREE_KMH plus RISE_KMH_PER_S (above the push) or
     * FALL_KMH_PER_S (below it) of its age.
     */
    static double disagreeKmh(long pushAgeMs, boolean falling) {
        return DISAGREE_KMH + (falling ? FALL_KMH_PER_S : RISE_KMH_PER_S) * Math.max(0, pushAgeMs) / 1000.0;
    }

    /** The wire's speed (km/h, before unwrapping: 0-25.5) at the layout's byte, or null when the payload isn't the layout's length. */
    static Double speed(int[] layout, byte[] payload) {
        if (layout == null || payload == null || layout.length < 2 || payload.length != layout[0] || layout[1] >= payload.length) return null;
        return (payload[layout[1]] & 255) / 10.0;
    }

    /** The latest speed accepted for showing, or null: none, stopped, verifying, or nothing on this link. */
    Double sampleKmh() { return show && stop == Stop.NONE && sampleMs >= 0 ? sampleKmh : null; }
    long sampleMs() { return show && stop == Stop.NONE ? sampleMs : -1; }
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
    String summary() { return summary(null); }
    /** The same with the power reads (FastPowerReads; null: none) counted in; the stop named is the speed reads'. */
    String summary(FastPowerReads power) {
        long reads = this.reads + (power == null ? 0 : power.reads()), answers = this.answers + (power == null ? 0 : power.answers()),
                misses = this.misses + (power == null ? 0 : power.misses());
        return "Faster readings: " + reads + " reads, " + answers + " answers, " + misses + " misses"
                + (stop == Stop.NONE ? "" : "; stopped (" + stop.name().toLowerCase(java.util.Locale.ROOT) + ")");
    }
}
