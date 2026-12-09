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
 *   or once it has gone ANSWER_TIMEOUT_MS unanswered (a miss) and its late window has closed (below).
 * - The scooter's answers carry no sequence number, so a reply is used only when its owner is certain (rule 2 of #1032's
 *   round 1; the way chosen: one read in flight, and no new read while an older one's late window is open). At most one
 *   0x71 read can own a reply at any time: ours out; ours timed out and waiting Late.LATE_MS for its late answer; or
 *   another sender's (a diagnostics refresh's, the connection's probe) out or within ANSWER_TIMEOUT_MS + LATE_MS of going
 *   (Others). Ours waits until that read's reply lands or its window closes (free()); another sender's that meets ours out
 *   joins it and one that meets our late window doesn't go (other(); BleController.pump), so replies never cross.
 *   - The read out's answer is shown under the rules below. A late answer is never shown, never a reference, never Max's
 *     and never the check's judged answer; its stops (an error status, a wrong length) count, and its byte goes to the
 *     check's speedRead with its own read's ask time. A reply when nothing of ours is out or waiting (another sender's, or
 *     beyond every window) is nobody's here: never shown, never a stop, nothing for the check.
 *   - Failure modes: a late zero took the newer read's place and the newer read's moving answer was dropped as nobody's
 *     (iPhone port's review of #1019, round 2, finding 3); matched in order but with reads crossing, an old zero was shown
 *     as the newer read's while moving and an ambiguous read's late 6 km/h as the next read's over a stopped push (review of
 *     079416b1, F06, F04). The window is the model's bound: Dec 8's longest link hiccup held every frame 4.3 s.
 * - Rule 1: every reply whose byte isn't 0 is the stillness gates' moving evidence whenever it lands: the read out's, a
 *   late one, another sender's or nobody's, and after any stop or with the reads no longer wanted (answered() records it
 *   before anything else; BleController hands every 0x71 reply to answered() and looks at a held change after each one).
 *   Failure mode: a late moving reply after a MISSES stop was dropped before it counted, and a Lock queued on a slow write
 *   went out on the stale stopped push (review of 079416b1, F07).
 * - Rule 4: any reply resets the misses in a row (the scooter is answering), late or not ours too (review of 079416b1, F05).
 * - The speed byte is (speed x 10) mod 256: one byte that wraps every WRAP_KMH (25.6 km/h; the owner's ride to 59.6 km/h,
 *   Dec 8 2026, read 0x2B = 4.3 at a real 29.9 and 0x1C = 2.8 at a real 54.0; byte 1 is not a high byte). Each answer is
 *   unwrapped (answered()) by WINDOWS, never by carrying a speed forward at a slope:
 *   - A window is where the speed can be when this answer was read, from a reference read at a known speed: REACH_KMH plus
 *     RISE_KMH_PER_S up and FALL_KMH_PER_S down per second over the longest the two readings can lie apart (window()). The
 *     scooter reads an answer's speed somewhere between the ask and the landing, and a push's up to PUSH_LAG_MS before it
 *     lands, so both whole spans count.
 *   - The references: the latest push (within PUSH_FRESH_MS) and the chain's last SURE answer (within CONTINUITY_MS). Their
 *     windows are intersected. An answer is SURE only when exactly one candidate (wire + 25.6 x k) lies inside: then it is
 *     the speed, whatever the rate did in between, as long as the rates stay within the window's. Two or more: unsure,
 *     never shown, and never a reference (the last sure answer stays the chain's). None: the answers disagree with the
 *     push or the chain (disagrees()): the chain is dropped and the sample cleared.
 *   - Each push checks the chain at once (pushed()): a last sure answer whose window misses the push is dropped and its
 *     sample cleared, so a wrong band never outlives the next push.
 *   - An answer asked before the latest push landed is no newer than that push: it may be the chain's reference but is
 *     never shown over it.
 *   Failure modes these rules were written against: continuity outranking the push let a wrong band stick for seconds on
 *   a strong launch (review of 77667bf6, F03); a push landing between a read's ask and its answer was overridden by the
 *   older answer (F04); carrying the push or the chain forward at the chain's slope let the band above pass when a hard
 *   launch turned into hard braking (review of b7251ffe, F04: 57.4 shown at a real 6.2), and a slope measured from a
 *   wrong-band answer kept a re-picked band wrong (F05: 1.3 shown at a real 26.9). Windows hold whatever the slope does.
 * - Riding mode's Max takes a shown speed only once the next push agrees with it (pushed(), top()): never an unsure, a
 *   dropped or an expired answer, and never one from before the riding session opened (review of b7251ffe, F14, F13).
 * - Riding mode's stillness gates take moving evidence from every 0x71 reply whose wire byte isn't 0 (moving(); a nonzero
 *   byte means the wheel turns, whatever its band), sure or not, late or not even asked for here, kept through a refused,
 *   dropped or disagreeing read and a stop until it ages out (review of b7251ffe, F06, F11; rule 1 above).
 * - It stops for the rest of the link, silently, after MISSES_TO_STOP misses in a row (no reply at all between them), an
 *   error status, an answer whose length doesn't match the model's layout, or DISAGREES_TO_STOP pushes in a row that
 *   disagree with the answers (a byte that isn't the speed, not a wrap). A push disagrees once however many answers it
 *   meets (review of b7251ffe, F07).
 * - Verifying (FastVerify; a family not verified by hand, while this scooter's check runs): the same reads and stops, at
 *   FastVerify.VERIFY_PERIOD_MS, and no fast evidence at all: nothing shown, no Max, no moving evidence for the stillness
 *   gates (showing(false): the byte isn't known to be the speed yet, so no reply is evidence of anything). The check takes
 *   every answer exactly one band fits (checkKmh(), shown or not) and each push the answers disagreed with
 *   (disagreements()) as one that didn't agree; its verdict rests on those statistics.
 *
 * Checked on the review's own ride simulator (three models of when the scooter reads an answer's speed: 10-60 ms before it
 * lands, anywhere between the ask and the landing, 20-80 ms after the ask; 1000 rides each, Dec 8 2026):
 * - launches up to 20 km/h/s, braking up to 30, cruises 0-2.5 s: no answer shown a band off or more than 6 km/h off, no
 *   wrong Max, no DISAGREES stop; 35-45% of the answers shown (the rest wait: two bands fit).
 * - launches 15-25 km/h/s, braking 20-35: the same zeros; 34-37% shown.
 * - the owner's ride to 59.6 km/h (Dec 8, 1734 answers): none more than 6 km/h off, 86% shown (62% taking every ask at the
 *   previous landing), no stop.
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
    /** The chain's last sure answer is a reference this long (answers land about 300 ms apart). */
    static final long CONTINUITY_MS = 1500;
    /** A push is a reference this long (pushes come about once a second). */
    static final long PUSH_FRESH_MS = 1500;
    /**
     * How far the speed can move between two readings (window(), reachKmh()): REACH_KMH for the byte's steps and the
     * scooter's own measurement, plus a strong launch (RISE_KMH_PER_S; the dual-motor Ultra X can do 18-20 km/h/s) or hard
     * braking (FALL_KMH_PER_S, about 1 g) per second.
     */
    static final double REACH_KMH = 4, RISE_KMH_PER_S = 25, FALL_KMH_PER_S = 35;
    /** A push's speed may be up to this old when it lands (on the owner's ride they lined up with no shift at all). */
    static final long PUSH_LAG_MS = 200;
    /** Pushes in a row that disagree with the answers before the faster readings stop for the link (a wrong layout). */
    static final int DISAGREES_TO_STOP = 3;

    enum Stop { NONE, MISSES, REFUSED, LAYOUT, DISAGREES }

    private int[] layout;
    private boolean outstanding;
    private final Late late = new Late();
    private final Others others = new Others(ANSWER_TIMEOUT_MS);
    private long askedMs = -1, shownMs = -1;
    private int missesInRow;
    private long reads, answers, misses;
    private Stop stop = Stop.NONE;
    private double sampleKmh = Double.NaN;
    private long sampleMs = -1;
    /** The latest push's speed and time (elapsed ms), or -1. */
    private double pushKmh = Double.NaN;
    private long pushMs = -1;
    /** The chain's last sure answer, unwrapped (the next one's reference), when it was asked and when it landed, or -1. */
    private double readKmh = Double.NaN;
    private long readMs = -1, readAskMs = -1;
    /** Disagreeing pushes in a row, the latest push counted in it (-1: none), and whether an answer agreed with the latest push. */
    private int disagreeRun;
    private long disagreePushMs = -1;
    private boolean pushAgreed;
    /** The highest speed shown since the latest push (Max takes it once the next push agrees), when it was asked and landed. */
    private double peakKmh = Double.NaN;
    private long peakAskMs = -1, peakMs = -1;
    /** Max's share (top()): the highest agreed peak that landed at or after topSinceMs (-1: nobody asked yet). */
    private double topKmh = Double.NaN;
    private long topSinceMs = -1;
    /** The tune menu's share (takePeak()): the highest speed shown since its last look, and when it landed; NaN and -1 for none. */
    private double lookKmh = Double.NaN;
    private long lookMs = -1;
    /** The stillness gates' moving evidence (moving()): the latest answer whose wire byte wasn't 0, at least this fast, and when it landed. */
    private double movingKmh = Double.NaN;
    private long movingMs = -1;
    /**
     * Showing (the Ultra X family, or a scooter FastVerify VERIFIED) at PERIOD_MS, or verifying: at the check's slower pace,
     * and no fast evidence at all leaves (sampleKmh(), movingKmh(), top() are null; nothing is recorded for them).
     */
    private boolean show = true;
    private long periodMs = PERIOD_MS;
    /** For FastVerify: the latest answer's speed when exactly one band fits (NaN otherwise), and the pushes that disagreed. */
    private double checkKmh = Double.NaN, wireKmh = Double.NaN;
    private long disagreements, answerAskedMs = -1;

    /** A new link (or none): everything starts again with this model's layout (ModelRegistry.rideReadSpeed; null: none). */
    void reset(int[] layout) {
        this.layout = layout == null ? null : layout.clone();
        outstanding = false; late.clear(); others.clear(); askedMs = -1; missesInRow = 0; reads = answers = misses = 0; stop = Stop.NONE;
        sampleKmh = Double.NaN; sampleMs = -1; pushKmh = Double.NaN; pushMs = -1; drop(); unlook();
        disagreeRun = 0; disagreePushMs = -1; pushAgreed = false; peakKmh = Double.NaN; movingKmh = Double.NaN; movingMs = -1;
        checkKmh = wireKmh = Double.NaN; disagreements = 0;
    }
    /** The model became known (or changed) on this link: its layout, keeping the counts. */
    void layout(int[] layout) {
        if (java.util.Arrays.equals(this.layout, layout)) return;
        this.layout = layout == null ? null : layout.clone();
        sampleKmh = Double.NaN; sampleMs = -1; peakKmh = Double.NaN; drop(); unlook();
    }
    boolean supported() { return layout != null; }
    /**
     * Showing (PERIOD_MS; the fast evidence offered) or verifying (FastVerify.VERIFY_PERIOD_MS; none offered or kept). A
     * change either way starts the shown evidence again, so nothing read while verifying is ever shown or held as Max. The
     * stillness gates' moving evidence is only ever taken while showing, and a change to verifying (a strike) keeps it until
     * it ages out, as a stop does (review of 90cc5cc, F07).
     */
    void showing(boolean show) {
        if (show != this.show) { sampleKmh = Double.NaN; sampleMs = -1; peakKmh = Double.NaN; topKmh = Double.NaN; unlook(); }
        this.show = show; periodMs = show ? PERIOD_MS : FastVerify.VERIFY_PERIOD_MS;
    }
    boolean showing() { return show; }
    long periodMs() { return periodMs; }

    /** A screen showing the live speed says so (riding mode's refresh). */
    void shown(long nowMs) { shownMs = nowMs; }
    /** The scooter pushed its ride report: speed in km/h. */
    void pushed(double kmh, long nowMs) {
        if (!Double.isFinite(kmh) || kmh < 0) return;
        // The previous push ends: one an answer agreed with, and none disagreed with, ends a run of disagreeing pushes.
        if (pushMs >= 0 && pushAgreed && disagreePushMs != pushMs) disagreeRun = 0;
        pushAgreed = false;
        pushKmh = kmh; pushMs = nowMs;
        // The chain's last sure answer must be in this push's window: else it is dropped and its sample no longer shown.
        if (chain(nowMs) && !inside(kmh, window(readKmh, readAskMs, readMs, nowMs - PUSH_LAG_MS, nowMs))) disagrees();
        // Max takes the highest shown speed since the previous push once this push agrees with it (top()).
        if (Double.isFinite(peakKmh) && inside(kmh, window(peakKmh, peakAskMs, peakMs, nowMs - PUSH_LAG_MS, nowMs))
                && topSinceMs >= 0 && peakMs >= topSinceMs)
            topKmh = Double.isFinite(topKmh) ? Math.max(topKmh, peakKmh) : peakKmh;
        peakKmh = Double.NaN;
    }

    /** Whether reads should run now (before the write and cadence checks of due()). */
    boolean wanted(boolean enabled, boolean ready, boolean foreground, long nowMs) {
        return enabled && layout != null && stop == Stop.NONE && ready && foreground
                && shownMs >= 0 && nowMs >= shownMs && nowMs - shownMs <= SHOWN_HOLD_MS;
    }

    /** Whether to ask for a 0x71 now. */
    boolean due(boolean wanted, boolean writeBusy, long nowMs) {
        if (!wanted || writeBusy || !free(nowMs)) return false;
        return askedMs < 0 || nowMs - askedMs >= periodMs;
    }
    /**
     * Whether no 0x71 read is out or waiting for its late answer, ours or another sender's: a read asked now is then the only
     * one that can own the next reply (rule 2).
     */
    private boolean free(long nowMs) { return !outstanding && late.waiting(nowMs) == null && !others.busy(nowMs); }
    /** A read went to the radio (BleController.pump, through send()): its answer is due within ANSWER_TIMEOUT_MS. */
    void asked(long nowMs) { outstanding = true; askedMs = nowMs; reads++; }
    /**
     * A queued read reaches the radio (BleController.pump): it goes, and counts as asked, only while reads are still wanted
     * (wanted(): riding mode on screen, Volt in front, the switch on, the link ready), no write started since it was queued
     * and no other 0x71 read is out or waiting (free()). True when it goes; a dropped one leaves nothing outstanding and no
     * read counted (review of #1019, F06).
     */
    boolean send(boolean wanted, boolean writeBusy, long nowMs) {
        if (!wanted || writeBusy || !free(nowMs)) return false;
        asked(nowMs);
        return true;
    }
    boolean outstanding() { return outstanding; }
    /** What another sender's read does at the radio (other()). */
    enum Other {
        /** Ours is out: it doesn't go, and our reply answers both (BleController hands every reply to every reader). */
        JOIN,
        /** Ours waits for its late answer: it doesn't go (a reply could then be either's). */
        SKIP,
        /** Nothing of ours out or waiting: it goes, and ours waits for its reply or its window (free()). */
        SEND
    }
    /** Another sender's 0x71 (a diagnostics refresh's, the connection's probe) reaches the radio (BleController.pump). */
    Other other(long nowMs) {
        if (outstanding) return Other.JOIN;
        if (skips(nowMs)) return Other.SKIP;
        others.sent(nowMs);
        return Other.SEND;
    }
    /**
     * Whether another sender's 0x71 reaching the radio now would be skipped (other(): ours waits for its late answer). The
     * compatibility check asks first, so a read that doesn't go is never its attempt (review of 692bf814, F03).
     */
    boolean skips(long nowMs) { return !outstanding && late.waiting(nowMs) != null; }

    /**
     * An unanswered read past ANSWER_TIMEOUT_MS is a miss; true when this call counted one. It waits Late.LATE_MS for its late
     * answer, and no read goes meanwhile (free()).
     */
    boolean expire(long nowMs) {
        if (!outstanding || nowMs - askedMs < ANSWER_TIMEOUT_MS) return false;
        outstanding = false; misses++;
        late.timedOut(nowMs, false, askedMs);
        if (++missesInRow >= MISSES_TO_STOP && stop == Stop.NONE) stop = Stop.MISSES;
        return true;
    }

    /**
     * Every 0x71 reply: status and the payload after it. First, whoever it is from: a byte that isn't 0 is moving evidence
     * (rule 1) and the misses in a row start again (rule 4). Then its one possible owner (rule 2): a timed-out read's late
     * answer (its stops count, its byte goes to the check, nothing is shown), else the read out's answer (shown or counted as
     * below), else nobody's here (another sender's read, which it answers, or none). Returns the speed it accepted for
     * showing (unwrapped), or null.
     */
    Double answered(int status, byte[] payload, long nowMs) {
        // Cleared for every reply: one nobody here asked for hands FastVerify nothing (as before), never the previous answer's.
        checkKmh = wireKmh = Double.NaN;
        missesInRow = 0;
        Double wire = status == 0 ? speed(layout, payload) : null;
        // A byte that isn't 0 means the wheel turns, whatever the band, sure or not, whoever's and whenever (the stillness
        // gates' evidence), while the byte is known to be the speed (showing; verifying offers no evidence at all).
        if (wire != null && wire > 0 && show) { movingKmh = wire; movingMs = nowMs; }
        long[] timedOut = late.take(nowMs);
        if (timedOut != null) {
            if (stop != Stop.NONE || layout == null) return null;
            if (status != 0) { stop = Stop.REFUSED; return null; }
            if (wire == null) { stop = Stop.LAYOUT; return null; }
            // FastVerify's raw-byte look (speedRead) takes it, with its own read's ask time; it is judged no further.
            wireKmh = wire; answerAskedMs = Math.min(timedOut[2], nowMs);
            return null;
        }
        if (!outstanding) { others.answered(nowMs); return null; }
        outstanding = false; answers++; answerAskedMs = Math.min(askedMs, nowMs);
        if (stop != Stop.NONE || layout == null) return null;
        if (status != 0) { stop = Stop.REFUSED; return null; }
        if (wire == null) { stop = Stop.LAYOUT; return null; }
        wireKmh = wire;
        long askMs = Math.min(askedMs, nowMs);
        boolean chain = chain(nowMs) && nowMs > readMs;
        boolean push = pushMs >= 0 && pushMs <= nowMs && nowMs - pushMs <= PUSH_FRESH_MS;
        if (!chain && !push) { drop(); return null; }
        // Where the speed can be when this answer was read: the push's window and the last sure answer's, intersected.
        double[] in = {0, Double.POSITIVE_INFINITY};
        if (chain) clip(in, window(readKmh, readAskMs, readMs, askMs, nowMs));
        if (push) clip(in, window(pushKmh, pushMs - PUSH_LAG_MS, pushMs, askMs, nowMs));
        int found = 0;
        double kmh = Double.NaN;
        for (int k = 0; wire + WRAP_KMH * k <= in[1]; k++) {
            double c = Math.round((wire + WRAP_KMH * k) * 10) / 10.0;
            if (c < in[0]) continue;
            found++; kmh = c;
        }
        if (found == 0) return push ? disagrees() : dropped();
        if (push) pushAgreed = true;
        // Two bands or more fit: unsure, not shown, and not a reference (the last sure answer stays the chain's).
        if (found > 1) return null;
        if (kmh > 0 && show) { movingKmh = Math.max(wire, kmh); movingMs = nowMs; }
        readKmh = kmh; readMs = nowMs; readAskMs = askMs;
        // The check judges every answer exactly one band fits, shown or not (verifying, or asked before the latest push).
        checkKmh = kmh;
        // Not shown when it was asked before the latest push landed (no newer than it).
        if (pushMs >= 0 && pushMs > askMs || !show) return null;
        sampleKmh = kmh; sampleMs = nowMs;
        if (!(kmh <= peakKmh)) { peakKmh = kmh; peakAskMs = askMs; peakMs = nowMs; }
        // An aged peak gives way to any newer answer, so a later crossing still counts at the next look.
        if (!(kmh <= lookKmh) || lookMs < 0 || !fresh(lookMs, nowMs)) { lookKmh = kmh; lookMs = nowMs; }
        return kmh;
    }

    /**
     * Reads that went unanswered past their timeout, oldest first, each waiting LATE_MS for its late answer; modeled on
     * PinReadHold.Reads. No read goes while one waits (free()), so one waits at most, and an answer landing then is its late
     * answer, never a newer read's. FastPowerReads uses it too (shared: the battery poll had joined that read).
     */
    static final class Late {
        /** How long after its timeout a read's late answer is still expected. */
        static final long LATE_MS = 6_000;
        /** At most this many waiting; the oldest go first (a backstop: no read goes while one waits). */
        static final int MAX_OPEN = 8;
        /** Each read waiting: when it timed out, 1 when the battery poll had joined it, and when it was asked. */
        private final java.util.ArrayDeque<long[]> open = new java.util.ArrayDeque<>();

        void clear() { open.clear(); }
        /** A read asked at askedMs timed out at nowMs. */
        void timedOut(long nowMs, boolean shared, long askedMs) {
            while (open.size() >= MAX_OPEN) open.removeFirst();
            open.addLast(new long[]{nowMs, shared ? 1 : 0, askedMs});
        }
        /** Whether the oldest read still waiting at nowMs (windows past LATE_MS closed) had the poll joined; null: none waits. */
        Boolean waiting(long nowMs) {
            while (!open.isEmpty() && (nowMs < open.peekFirst()[0] || nowMs - open.peekFirst()[0] > LATE_MS)) open.removeFirst();
            return open.isEmpty() ? null : open.peekFirst()[1] == 1;
        }
        /** An answer landed: the oldest waiting read ({timed out, shared, asked}) when it is that read's late answer, else null. */
        long[] take(long nowMs) {
            return waiting(nowMs) == null ? null : open.removeFirst();
        }
    }

    /**
     * Another sender's reads of the same opcode that went with nothing of ours out or waiting (other()): ours waits until each
     * has its reply, or until timeoutMs + Late.LATE_MS after it went (its reply lost, or later than any window). Each read
     * closes on its own, so a lost reply holds ours for its own window only, however often the others go (review of
     * 692bf814, F04/F05). FastPowerReads uses it for the battery poll's own 0x72.
     */
    static final class Others {
        private final long timeoutMs, windowMs;
        /** When each read still waiting went, oldest first. */
        private final java.util.ArrayDeque<Long> out = new java.util.ArrayDeque<>();
        Others(long timeoutMs) { this.timeoutMs = timeoutMs; windowMs = timeoutMs + Late.LATE_MS; }
        void clear() { out.clear(); }
        void sent(long nowMs) { out.addLast(nowMs); }
        /**
         * A reply that wasn't ours answers one of theirs: the newest while it is within its timeout (an answer on time is its
         * own read's), else the oldest (late answers come in order). So the read whose reply was lost is the one left waiting.
         */
        void answered(long nowMs) {
            if (!busy(nowMs)) return;
            if (nowMs - out.peekLast() <= timeoutMs) out.removeLast(); else out.removeFirst();
        }
        /** Whether one of theirs still waits for its reply: each until windowMs after it went. */
        boolean busy(long nowMs) {
            while (!out.isEmpty() && (nowMs < out.peekFirst() || nowMs - out.peekFirst() > windowMs)) out.removeFirst();
            return !out.isEmpty();
        }
    }

    /** Whether the chain's last sure answer is still a reference. */
    private boolean chain(long nowMs) { return readMs >= 0 && nowMs >= readMs && nowMs - readMs <= CONTINUITY_MS; }
    /**
     * Where the speed can be at a reading taken between fromMs and toMs, given kmh read between refFromMs and refToMs:
     * {low, high}. REACH_KMH plus the most RISE_KMH_PER_S or FALL_KMH_PER_S can move it over the longest time between the
     * two, either way round. No slope: the rate may turn from a full launch to full braking at any moment.
     */
    static double[] window(double kmh, long refFromMs, long refToMs, long fromMs, long toMs) {
        double after = Math.max(0, toMs - refFromMs) / 1000.0, before = Math.max(0, refToMs - fromMs) / 1000.0;
        return new double[]{kmh - REACH_KMH - Math.max(FALL_KMH_PER_S * after, RISE_KMH_PER_S * before),
                kmh + REACH_KMH + Math.max(RISE_KMH_PER_S * after, FALL_KMH_PER_S * before)};
    }
    private static boolean inside(double kmh, double[] window) { return kmh >= window[0] && kmh <= window[1]; }
    private static void clip(double[] in, double[] window) { in[0] = Math.max(in[0], window[0]); in[1] = Math.min(in[1], window[1]); }
    /**
     * The answers disagree with the latest push: the chain is dropped and the sample cleared. DISAGREES_TO_STOP pushes in a
     * row that disagree stop the reads; each push counts once, however many answers meet it.
     */
    private Double disagrees() {
        dropped();
        if (pushMs >= 0 && disagreePushMs != pushMs) {
            disagreePushMs = pushMs; disagreements++;
            if (++disagreeRun >= DISAGREES_TO_STOP) stop = Stop.DISAGREES;
        }
        return null;
    }
    /** The chain disagrees with this answer and no push says which: dropped, its sample no longer shown. */
    private Double dropped() { drop(); sampleKmh = Double.NaN; sampleMs = -1; peakKmh = Double.NaN; unlook(); return null; }
    private void unlook() { lookKmh = Double.NaN; lookMs = -1; }
    /** The chain ends: the next answer needs a push to start one. */
    private void drop() { readKmh = Double.NaN; readMs = readAskMs = -1; }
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

    /** The latest speed accepted for showing, or null: none, stopped, or nothing on this link. */
    Double sampleKmh() { return show && stop == Stop.NONE && sampleMs >= 0 ? sampleKmh : null; }
    long sampleMs() { return show && stop == Stop.NONE ? sampleMs : -1; }
    /**
     * The stillness gates' moving evidence: the latest answer whose wire byte wasn't 0, at least this fast (km/h; the byte
     * itself when its band is unsure), or null. Kept through a refused, dropped or disagreeing read and a stop: its age
     * (movingMs()) decides.
     */
    Double movingKmh() { return movingMs >= 0 ? movingKmh : null; }
    /**
     * The tune menu's and the still-learning sheet's look (RidingFrames.menuKmh), like Telemetry.takeSpeedPeak for the
     * pushes: the newest speed shown while it is fresh (RidingValues.FAST_SPEED_FRESH_MS), as sampleKmh() gives it, or the
     * highest one shown since the last look while that is fresh when it is higher, or null; then the peak starts over. The
     * newest fresh sample counts at every look, however many came before (review of #1027, F01): the peak only ever adds
     * a brief crossing between looks (review of #1022, F02), so a look is never below the rule on main (sampleKmh() while
     * fresh). A dropped or cleared sample leaves it, as sampleKmh(); stopped or verifying: null.
     */
    Double takePeak(long nowMs) {
        Double kmh = sampleMs >= 0 && Double.isFinite(sampleKmh) && fresh(sampleMs, nowMs) ? sampleKmh : null;
        if (lookMs >= 0 && Double.isFinite(lookKmh) && fresh(lookMs, nowMs) && (kmh == null || lookKmh > kmh)) kmh = lookKmh;
        unlook();
        return show && stop == Stop.NONE ? kmh : null;
    }
    private static boolean fresh(long ms, long nowMs) { return nowMs >= ms && nowMs - ms <= RidingValues.FAST_SPEED_FRESH_MS; }
    long movingMs() { return movingMs; }
    /**
     * Riding mode's Max share: the highest shown speed a later push agreed with, among those that landed at or after
     * sinceMs (the riding session's opening), or null. Asking with another sinceMs (a new session) starts it again.
     */
    Double top(long sinceMs) {
        if (sinceMs != topSinceMs) { topSinceMs = sinceMs; topKmh = Double.NaN; }
        return show && Double.isFinite(topKmh) ? topKmh : null;
    }
    Stop stop() { return stop; }
    /**
     * For FastVerify, after answered(): this answer's unwrapped speed when exactly one band fits the push's and the chain's
     * windows, shown or not, else null (two bands: no single speed to judge).
     */
    Double checkKmh() { return Double.isFinite(checkKmh) ? checkKmh : null; }
    /**
     * For FastVerify, after answered(): this answer's byte as read (km/h, before any band: under WRAP_KMH), whether or not a
     * band fitted, else null (no answer read: a refusal, a wrong length, a stopped read).
     */
    Double wireKmh() { return Double.isFinite(wireKmh) ? wireKmh : null; }
    /** When the latest answer (checkKmh()'s, or one the reads disagreed with) was asked, or -1. */
    long answerAskedMs() { return answerAskedMs; }
    /** Pushes on this link the answers disagreed with (each counted once; the same count DISAGREES_TO_STOP runs on). */
    long disagreements() { return disagreements; }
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
