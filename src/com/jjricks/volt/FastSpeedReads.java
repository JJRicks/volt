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
 *   Dec 8 2026, read 0x2B = 4.3 at a real 29.9 and 0x1C = 2.8 at a real 54.0; byte 1 is not a high byte). Each answer is
 *   unwrapped (answered()), on the phone's clock of landings (on that ride the pushes and the answers lined up best with
 *   no shift at all):
 *   - Between pushes the answers follow on from each other (the chain): the candidate (byte + 25.6 x k) nearest the
 *     previous answer carried forward at the chain's slope, within reach of it (reachKmh(): REACH_KMH plus
 *     RISE_KMH_PER_S up or FALL_KMH_PER_S down per second, from the previous ask to this landing).
 *   - A PUSH CHECKS AND SETS THE BAND. The first answer after a push must sit within PUSH_CHECK_KMH of the push carried
 *     forward at the chain's slope: 10 km/h, under half a wrap whatever the push's age, so a full wrap can never pass.
 *     Further off, the chain is dropped, nothing is shown, and DISAGREES_TO_STOP such pushes in a row stop the reads. With
 *     no sure chain (riding mode just opened, a gap of CONTINUITY_MS, a drop) the push picks the candidate.
 *   - Each push also checks the chain at once (pushed()): an answer asked within PUSH_CHECKS_ANSWER_MS of it, carried to
 *     its time, more than PUSH_CHECK_KMH away drops the chain and clears the shown sample. A wrong band never outlives
 *     the next push.
 *   - Unsure: a pick further from what was expected than WRAP_KMH less surprise() (the most a sudden change in rate, a
 *     cruise turning into FALL_KMH_PER_S braking, can move the speed over that time) could be the neighbouring band. It
 *     is followed but shown only once a push confirms it.
 *   - An answer asked before the latest push landed is no newer than that push: it carries the chain but is never shown
 *     (and so never feeds riding mode's stillness gates) over it.
 *   Failure modes these rules were written against (review of 77667bf6): continuity outranking the push let a wrong band
 *   stick for seconds on a strong launch (18-20 km/h/s on the dual-motor Ultra X) while the cross-check allowed a full
 *   wrap once the push was ~0.45 s old; a push landing between a read's ask and its answer was overridden by the older
 *   answer during hard braking near a band edge.
 * - It stops for the rest of the link, silently, after MISSES_TO_STOP misses in a row, an error status, an answer whose
 *   length doesn't match the model's layout, or DISAGREES_TO_STOP pushes in a row that disagree with the answers (a byte
 *   that isn't the speed, not a wrap).
 * - Verifying (FastVerify; a family not verified by hand, while this scooter's check runs): the same reads and stops, at
 *   FastVerify.VERIFY_PERIOD_MS, and nothing is shown (sampleKmh() is null). The check takes every answer the chain took
 *   (checkKmh(), shown or not; checkSure() whether its band is confirmed) and each push that drops the chain
 *   (disagreements()) as one that didn't agree.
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
     * What the scooter can have reached since a reference (reachKmh()): REACH_KMH for the byte's steps and the scooter's
     * own measurement, plus a strong launch (RISE_KMH_PER_S; the dual-motor Ultra X can do 18-20 km/h/s) or hard braking
     * (FALL_KMH_PER_S, about 1 g) per second.
     */
    static final double REACH_KMH = 4, RISE_KMH_PER_S = 25, FALL_KMH_PER_S = 35;
    /** How far the band-setting answer may sit from the push carried forward: under half a wrap (12.8), at any age. */
    static final double PUSH_CHECK_KMH = 10;
    /** A push's speed may be up to this old when it lands (on the owner's ride they lined up with no shift at all). */
    static final long PUSH_LAG_MS = 200;
    /** The scooter reads an answer's speed up to this long before it lands. */
    static final long SCOOTER_READ_MS = 60;
    /** A push checks the chain at once when its last answer was asked at most this long before. */
    static final long PUSH_CHECKS_ANSWER_MS = 400;
    /** Pushes in a row that disagree with the answers before the faster readings stop for the link (a wrong layout). */
    static final int DISAGREES_TO_STOP = 3;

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
    /** The chain's slope (km/h per second, NaN when unknown), whether its band is confirmed by a push, and disagreements in a row. */
    private double slope = Double.NaN;
    private boolean sure;
    private int disagreeRun;
    /** For FastVerify: the latest answer's unwrapped speed (NaN when none), whether its band was confirmed, and the chain drops a push caused. */
    private double checkKmh = Double.NaN;
    private boolean checkSure;
    private long disagreements, disagreedPushMs = -1;

    /** A new link (or none): everything starts again with this model's layout (ModelRegistry.rideReadSpeed; null: none). */
    void reset(int[] layout) {
        this.layout = layout == null ? null : layout.clone();
        outstanding = false; askedMs = -1; missesInRow = 0; reads = answers = misses = 0; stop = Stop.NONE;
        sampleKmh = Double.NaN; sampleMs = -1; pushKmh = Double.NaN; pushMs = -1; drop(); disagreeRun = 0;
        checkKmh = Double.NaN; disagreements = 0; disagreedPushMs = -1;
    }
    /** The model became known (or changed) on this link: its layout, keeping the counts. */
    void layout(int[] layout) {
        if (java.util.Arrays.equals(this.layout, layout)) return;
        this.layout = layout == null ? null : layout.clone();
        sampleKmh = Double.NaN; sampleMs = -1; drop();
    }
    boolean supported() { return layout != null; }
    /** Showing (PERIOD_MS, sampleKmh() offered) or verifying (FastVerify.VERIFY_PERIOD_MS, nothing shown). */
    void showing(boolean show) { this.show = show; periodMs = show ? PERIOD_MS : FastVerify.VERIFY_PERIOD_MS; }
    boolean showing() { return show; }

    /** A screen showing the live speed says so (riding mode's refresh). */
    void shown(long nowMs) { shownMs = nowMs; }
    /** The scooter pushed its ride report: speed in km/h. */
    void pushed(double kmh, long nowMs) {
        if (!Double.isFinite(kmh) || kmh < 0) return;
        pushKmh = kmh; pushMs = nowMs;
        // The chain, carried to this push, must be in its band: else it is dropped and its sample no longer shown.
        if (readMs >= 0 && nowMs >= readMs && nowMs - readAskMs <= PUSH_CHECKS_ANSWER_MS
                && Math.abs(carried(readKmh, nowMs - readMs) - kmh) > PUSH_CHECK_KMH) {
            drop(); sampleKmh = Double.NaN; sampleMs = -1; disagreed();
        }
    }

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
        outstanding = false; answers++; missesInRow = 0; checkKmh = Double.NaN;
        if (stop != Stop.NONE || layout == null) return null;
        if (status != 0) { stop = Stop.REFUSED; return null; }
        Double wire = speed(layout, payload);
        if (wire == null) { stop = Stop.LAYOUT; return null; }
        long askMs = Math.min(askedMs, nowMs);
        boolean chain = readMs >= 0 && nowMs > readMs && nowMs - readMs <= CONTINUITY_MS;
        boolean pushNew = pushMs >= 0 && pushMs <= nowMs && nowMs - pushMs <= PUSH_FRESH_MS && (!chain || pushMs > readMs);
        double rate = chain && Double.isFinite(slope) ? slope : 0;
        Double follow = null;
        boolean followSure = false;
        if (chain) {
            // The chain's pick: nearest the previous answer carried at the chain's slope, within reach of it.
            long span = nowMs - readAskMs;
            double expect = readKmh + rate * (nowMs - readMs) / 1000.0;
            double c = nearest(wire, expect);
            if (c >= readKmh - reachKmh(span, true) && c <= readKmh + reachKmh(span, false)) {
                follow = c;
                followSure = sure && Math.abs(c - expect) < WRAP_KMH - surprise(nowMs - readMs, 0);
            }
        }
        double kmh;
        boolean confirmed;
        if (pushNew) {
            // A push landed since the previous answer: it checks the band (never more than PUSH_CHECK_KMH off), and sets it
            // when the chain can't.
            double expect = pushKmh + rate * (nowMs - pushMs) / 1000.0;
            if (follow != null && followSure) {
                if (Math.abs(follow - expect) > PUSH_CHECK_KMH) return disagrees();
                kmh = follow; confirmed = true;
            } else {
                double c = nearest(wire, expect);
                if (Math.abs(c - expect) > PUSH_CHECK_KMH) return disagrees();
                kmh = c;
                confirmed = Math.abs(c - expect) < WRAP_KMH - surprise(nowMs - pushMs, PUSH_LAG_MS);
            }
            disagreeRun = 0;
        } else if (follow != null) {
            kmh = follow; confirmed = followSure;
        } else {
            drop();
            return null;
        }
        double step = chain ? (kmh - readKmh) * 1000.0 / Math.max(1, nowMs - readMs) : Double.NaN;
        slope = Double.isFinite(step) ? Math.max(-FALL_KMH_PER_S, Math.min(RISE_KMH_PER_S, step)) : Double.NaN;
        readKmh = kmh; readMs = nowMs; readAskMs = askMs; sure = confirmed;
        checkKmh = kmh; checkSure = confirmed;
        // Not shown when its band is unconfirmed, or when it was asked before the latest push landed (no newer than it).
        if (!confirmed || (pushMs >= 0 && pushMs > askMs)) return null;
        sampleKmh = kmh; sampleMs = nowMs;
        return kmh;
    }

    /** The chain (its last answer, at its slope) this many ms on. */
    private double carried(double kmh, long sinceMs) {
        return kmh + (Double.isFinite(slope) ? slope : 0) * Math.max(0, sinceMs) / 1000.0;
    }
    /**
     * How far the speed can stray from a value carried forward this long (plus a push's lag) at the chain's slope: REACH_KMH
     * plus the largest change in rate (a cruise turning into FALL_KMH_PER_S braking) over that time. A pick further from
     * what was expected than WRAP_KMH less this could be the neighbouring band: it is followed but not shown (unsure).
     */
    static double surprise(long sinceMs, long lagMs) {
        return REACH_KMH + FALL_KMH_PER_S * (Math.max(0, sinceMs) + SCOOTER_READ_MS + lagMs) / 1000.0;
    }
    private Double disagrees() {
        drop(); sampleKmh = Double.NaN; sampleMs = -1; disagreed();
        if (++disagreeRun >= DISAGREES_TO_STOP) stop = Stop.DISAGREES;
        return null;
    }
    /** The chain ends: the next answer needs a push to start one. */
    private void drop() { readKmh = Double.NaN; readMs = readAskMs = -1; slope = Double.NaN; sure = false; }
    /** The candidate (wire + WRAP_KMH x k, k >= 0) nearest a speed, to 0.1 km/h. */
    static double nearest(double wireKmh, double nearKmh) {
        long k = Math.max(0, Math.round((nearKmh - wireKmh) / WRAP_KMH));
        return Math.round((wireKmh + WRAP_KMH * k) * 10) / 10.0;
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
    /** The wire's speed (km/h, before unwrapping: 0-25.5) at the layout's byte, or null when the payload isn't the layout's length. */
    static Double speed(int[] layout, byte[] payload) {
        if (layout == null || payload == null || layout.length < 2 || payload.length != layout[0] || layout[1] >= payload.length) return null;
        return (payload[layout[1]] & 255) / 10.0;
    }

    /** The latest speed accepted for showing, or null: none, stopped, verifying, or nothing on this link. */
    Double sampleKmh() { return show && stop == Stop.NONE && sampleMs >= 0 ? sampleKmh : null; }
    long sampleMs() { return show && stop == Stop.NONE ? sampleMs : -1; }
    Stop stop() { return stop; }
    /**
     * For FastVerify, after answered(): this answer's unwrapped speed whenever the chain took it, shown or not (verifying,
     * unsure, or asked before the latest push), else null. At the check's 1 s pace most picks are unsure (surprise() over a
     * second is more than a wrap), so the check takes them all; checkSure() says whether a push or a sure chain confirmed
     * this one's band.
     */
    Double checkKmh() { return Double.isFinite(checkKmh) ? checkKmh : null; }
    boolean checkSure() { return Double.isFinite(checkKmh) && checkSure; }
    /**
     * Pushes on this link that disagreed with the answers and dropped the chain (pushed()'s check, or answered()'s), each
     * push counted once. Only the check's "didn't agree" samples use it; a failure comes only from the DISAGREES stop.
     */
    long disagreements() { return disagreements; }
    /** One count per push, however many answers disagree with it (several can, against one aging push). */
    private void disagreed() { if (pushMs != disagreedPushMs) { disagreements++; disagreedPushMs = pushMs; } }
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
