package com.jjricks.volt;

/**
 * Faster live power (the Lab's Faster live readings switch, with FastSpeedReads). The scooter pushes its home report (0x90,
 * with the battery's voltage and current) about once a second; with the switch on, BleController also asks for the battery
 * read (0x72) between the ride reads (0x71) while riding mode is on screen, and riding mode's power reading and power bar
 * show that power when it is newer than the push. It only ever reads, and only feeds what is shown: recordings, charge
 * estimates, the peaks, the power scale and every other reading still take the push (and the 2 s battery poll) alone.
 *
 * Measured on a UT5 Ultra X (25852), Dec 8 2026, on a 3-minute ride polling 0x72 every ~350 ms between 0x71 reads: 0x72's
 * payload is 36 bytes after the status byte, voltage at payload bytes 2-5 (mV) and current at 6-9 (mA), both little-endian,
 * the current sign-magnitude (bit 31 set: negative, regen), exactly as 0x90 carries them. Over 120 push intervals 0x72 took
 * a median of 2 (at most 4) currents between pushes and was 0.6 A from the next push on average when it landed (the
 * previous push, today's reading, was 3.7 A off); the ranges matched the pushes (59.6-65.1 V, -9.7 to 58.4 A). Other
 * families: the same model gate as the faster speed (ModelRegistry.rideReadSpeed), none known yet.
 *
 * The rules, pure and on one clock (elapsed ms):
 * - Wanted only with the switch on, the model gate passed, the link ready, Volt in front and riding mode saying it shows
 *   the live readings within SHOWN_HOLD_MS (shown()). Never while a write is in flight, nor while the 0x71 read is queued
 *   or out (due()'s writeBusy and speedBusy); BleController holds the 0x71 read while this one is, so they alternate.
 * - One read at a time, no sooner than PERIOD_MS after the previous ask; unanswered ANSWER_TIMEOUT_MS: a miss. A reply's
 *   owner is certain as FastSpeedReads' is (rule 2): at most one 0x72 read can own a reply at any time, ours out, ours
 *   timed out and waiting FastSpeedReads.Late.LATE_MS for its late answer, or the battery poll's own out or within
 *   ANSWER_TIMEOUT_MS + LATE_MS of going (FastSpeedReads.Others). A late answer is never shown; its error status or wrong
 *   length still stops these reads, and BleController hands it to telemetry as the poll's answer would be (a real
 *   battery reading about as fresh as the poll's).
 * - Rule 3: the battery poll's own 0x72 (ReadPolicy, which stops asking for a refused optional read, or one silent twice,
 *   for the rest of the link) and a faster 0x72 never cross. A faster read never goes while the poll's is out or in its
 *   window (due()); the poll's that meets a faster read out joins it (other(): JOIN; its request is registered with the
 *   policy then, and the reply is the poll's too: SHARED, LATE_SHARED), and one that meets a faster read waiting for its
 *   late answer doesn't go and isn't asked of the policy at all (SKIP). So ReadPolicy hears a 0x72 reply only when the
 *   poll's request is its only possible owner (the poll's own read, or a faster read it joined), and a faster-only read's
 *   request, refusal, silence or late reply never reaches it (reply(): OWN, LATE_OWN). Failure modes: a slow poll reply
 *   taken as a faster read's and the faster read's refusal as the poll's (review of 079416b1, F01); the poll's own answer
 *   in a faster late window hidden from the policy, which counted it as a silence (F02); a newer faster refusal taken for
 *   a lost shared read's late reply (F03); first of all, every 0x72 reply going to the policy (the iPhone port's review of
 *   #1019, round 2, finding 2).
 * - Rule 4: any 0x72 reply resets the misses in a row (answered() takes every one, the poll's included).
 * - An answer is used only with a push at most PUSH_FRESH_MS old to anchor it, and only when it agrees with that push
 *   (agrees(): AGREE_A plus AGREE_A_PER_S, and AGREE_V plus AGREE_V_PER_S, per second the two can be apart). One that
 *   doesn't is held back, not shown: if the next push lands near it (the current can swing tens of amps within a second
 *   on a throttle change), it was early news; if not, the decoding can't be trusted and the use stops (DISAGREES).
 * - It stops for the rest of the link, silently, after MISSES_TO_STOP misses in a row, an error status, an answer whose
 *   length isn't LENGTH, or a disagreement. Each stop ends the power reads only; the speed reads go on, and the other way
 *   round.
 * - Checking (FastVerify; a family not verified by hand, while this scooter's power check runs): the same reads and stops,
 *   at FastVerify.VERIFY_PERIOD_MS, and nothing is shown (sampleW() is null); BleController hands each answer to the check.
 */
final class FastPowerReads {
    static final int CMD = 0x72;
    /** The Ultra X's 0x72 payload after the status byte, and where its voltage (mV) and current (mA) sit in it. */
    static final int LENGTH = 36, VOLTAGE_AT = 2, CURRENT_AT = 6;
    /** The same places in the home report's payload (0x90; Telemetry.home). */
    static final int PUSH_VOLTAGE_AT = 8, PUSH_CURRENT_AT = 12;
    static final long PERIOD_MS = 350;
    static final long ANSWER_TIMEOUT_MS = 1000;
    static final int MISSES_TO_STOP = 3;
    /** Riding mode's "the live readings are showing" (shown()) counts this long, as FastSpeedReads.SHOWN_HOLD_MS. */
    static final long SHOWN_HOLD_MS = FastSpeedReads.SHOWN_HOLD_MS;
    /** An answer needs a push at most this old to anchor it (pushes come about once a second; one may be missed). */
    static final long PUSH_FRESH_MS = 2500;
    /** A push's reading may be this much older than its landing. */
    static final long PUSH_LAG_MS = 200;
    /**
     * How far an answer may sit from a push (agrees()): AGREE_A amps plus AGREE_A_PER_S per second between them, and
     * AGREE_V volts plus AGREE_V_PER_S. On the owner's ride the current moved up to 48 A within 0.63 s (throttle off at
     * 58 A) and the voltage up to 4.7 V with it, so these only catch a reading no ride makes: a wrong layout or decode.
     */
    static final double AGREE_A = 15, AGREE_A_PER_S = 80, AGREE_V = 5, AGREE_V_PER_S = 5;

    /** One decoded battery reading: volts, signed amps (regen negative) and their product. */
    static final class Sample {
        final double volts, amps, watts;
        Sample(double volts, double amps) { this.volts = volts; this.amps = amps; this.watts = volts * amps; }
    }

    private boolean supported, outstanding, shared;
    private final FastSpeedReads.Late late = new FastSpeedReads.Late();
    /** The battery poll's own 0x72 reads that went with nothing of ours out or waiting (other()). */
    private final FastSpeedReads.Others polls = new FastSpeedReads.Others(ANSWER_TIMEOUT_MS);
    private long askedMs = -1, shownMs = -1;
    private int missesInRow;
    private long reads, answers, misses;
    private FastSpeedReads.Stop stop = FastSpeedReads.Stop.NONE;
    /** Showing (a verified family or scooter) at PERIOD_MS, or checking: nothing shown, at the check's pace (showing()). */
    private boolean show = true;
    private long periodMs = PERIOD_MS;
    private double sampleW = Double.NaN;
    /** The shown sample's volts, signed amps and ask time (FastRecording records the pair, never the power). */
    private double sampleV = Double.NaN, sampleA = Double.NaN; private long sampleAskMs = -1;
    private long sampleMs = -1;
    /** The latest push (volts, signed amps) and when it landed, or -1. */
    private double pushV = Double.NaN, pushA = Double.NaN;
    private long pushMs = -1;
    /** An answer that disagreed with its push, held until the next push judges it: when it was asked, or -1 for none. */
    private double heldV = Double.NaN, heldA = Double.NaN;
    private long heldAskMs = -1, heldMs = -1;

    /** A new link (or none): everything starts again; supported is the model gate (BleController.fastLayout() != null). */
    void reset(boolean supported) {
        this.supported = supported;
        outstanding = shared = false; late.clear(); polls.clear(); askedMs = -1; missesInRow = 0; reads = answers = misses = 0; stop = FastSpeedReads.Stop.NONE;
        sampleW = Double.NaN; sampleMs = -1; pushV = pushA = Double.NaN; pushMs = -1; clearHeld();
    }
    /** The model became known (or changed) on this link, keeping the counts. */
    void supported(boolean supported) {
        if (this.supported == supported) return;
        this.supported = supported;
        sampleW = Double.NaN; sampleMs = -1; clearHeld();
    }
    boolean supported() { return supported; }
    /** Showing (sampleW() offered) rather than checking. */
    boolean showing() { return show; }
    /** Showing (PERIOD_MS, sampleW() offered) or checking (FastVerify.VERIFY_PERIOD_MS, nothing shown). */
    void showing(boolean show) { this.show = show; periodMs = show ? PERIOD_MS : Math.max(PERIOD_MS, FastVerify.VERIFY_PERIOD_MS); }

    /** Riding mode shows the live readings (its refresh). */
    void shown(long nowMs) { shownMs = nowMs; }

    /**
     * The scooter pushed its home report: volts and signed amps (pushed(), Telemetry's sign rule). A reading held back
     * for disagreeing is judged here: near this push it was early news, else the use stops (DISAGREES).
     */
    void pushed(double volts, double amps, long nowMs) {
        if (!Double.isFinite(volts) || !Double.isFinite(amps) || volts <= 0) return;
        if (heldAskMs >= 0 && nowMs >= heldMs) {
            boolean near = agrees(heldV, heldA, volts, amps, Math.max(0, nowMs - heldAskMs) + PUSH_LAG_MS);
            clearHeld();
            if (!near && stop == FastSpeedReads.Stop.NONE) { stop = FastSpeedReads.Stop.DISAGREES; sampleW = Double.NaN; sampleMs = -1; }
        }
        pushV = volts; pushA = amps; pushMs = nowMs;
    }

    /** Whether reads should run now (before the write, speed and cadence checks of due()). */
    boolean wanted(boolean enabled, boolean ready, boolean foreground, long nowMs) {
        return enabled && supported && stop == FastSpeedReads.Stop.NONE && ready && foreground
                && shownMs >= 0 && nowMs >= shownMs && nowMs - shownMs <= SHOWN_HOLD_MS;
    }

    /**
     * Whether to ask for a 0x72 now. allowed: the read policy still sends 0x72 on this link; speedBusy: the 0x71 read is
     * queued or out. Never while another 0x72 read is out or waiting (free()).
     */
    boolean due(boolean wanted, boolean allowed, boolean writeBusy, boolean speedBusy, long nowMs) {
        if (!wanted || !allowed || writeBusy || speedBusy || !free(nowMs)) return false;
        return askedMs < 0 || nowMs - askedMs >= periodMs;
    }
    /** Whether no 0x72 read is out or waiting for its late answer, ours or the battery poll's (rules 2 and 3). */
    boolean free(long nowMs) { return !outstanding && late.waiting(nowMs) == null && !polls.busy(nowMs); }
    /** A read went to the radio (BleController.pump). shared: the battery poll's own 0x72 joined it in the queue. */
    void asked(long nowMs, boolean shared) { outstanding = true; this.shared = shared; askedMs = nowMs; reads++; }
    boolean outstanding() { return outstanding; }
    /** When the latest read was asked (-1: none yet): the check judges its answer only between the reports around it. */
    long askedMs() { return askedMs; }
    /** The battery poll's own 0x72 joined the read already out (BleController.pump): its answer goes to the readings too. */
    void share() { if (outstanding) shared = true; }
    /** True while the read out is shared with the battery poll: its answer then also goes to the readings as before. */
    boolean shared() { return outstanding && shared; }
    /**
     * The battery poll's own 0x72 (or another sender's) reaches the radio (BleController.pump): JOIN while a faster read is
     * out (it doesn't go; the read out is shared, and the poll's request is registered with the policy), SKIP while one
     * waits for its late answer (it doesn't go, and nothing is asked of the policy), else SEND (it goes, and the faster reads
     * wait for its reply or its window).
     */
    FastSpeedReads.Other other(long nowMs) {
        if (outstanding) { share(); return FastSpeedReads.Other.JOIN; }
        if (skips(nowMs)) return FastSpeedReads.Other.SKIP;
        polls.sent(nowMs);
        return FastSpeedReads.Other.SEND;
    }
    /**
     * Whether another sender's 0x72 reaching the radio now would be skipped (other(): a faster read waits for its late
     * answer). The compatibility check asks first, so a read that doesn't go is never its attempt (review of 692bf814, F03).
     */
    boolean skips(long nowMs) { return !outstanding && late.waiting(nowMs) != null; }

    /**
     * An unanswered read past ANSWER_TIMEOUT_MS is a miss; true when this call counted one. It waits for its late answer
     * (FastSpeedReads.Late), and no 0x72 read goes meanwhile (free(), other()).
     */
    boolean expire(long nowMs) {
        if (!outstanding || nowMs - askedMs < ANSWER_TIMEOUT_MS) return false;
        boolean joined = shared;
        outstanding = shared = false; misses++;
        late.timedOut(nowMs, joined, askedMs);
        if (++missesInRow >= MISSES_TO_STOP && stop == FastSpeedReads.Stop.NONE) stop = FastSpeedReads.Stop.MISSES;
        return true;
    }

    /** Whose a 0x72 reply landing now is, before answered() takes it (BleController routes it by this). */
    enum Reply {
        /** Not a faster read's: the battery poll's own (or another sender's), or nobody's. */
        NONE,
        /** The faster read out, the poll not joined. */
        OWN,
        /** The faster read out, the poll's own 0x72 joined to it. */
        SHARED,
        /** A timed-out faster read's late answer, the poll not joined. */
        LATE_OWN,
        /** A timed-out read's late answer, the poll joined to it. */
        LATE_SHARED;
        /** A faster read's alone: the read policy (the battery poll's suppression) never hears it. */
        boolean own() { return this == OWN || this == LATE_OWN; }
    }
    /** Whose the 0x72 reply landing now is, its one possible owner: a timed-out read's late answer, the read out's, or NONE. */
    Reply reply(long nowMs) {
        Boolean joined = late.waiting(nowMs);
        if (joined != null) return joined ? Reply.LATE_SHARED : Reply.LATE_OWN;
        return !outstanding ? Reply.NONE : shared ? Reply.SHARED : Reply.OWN;
    }

    /**
     * Every 0x72 reply: status, the payload after it and the current's separate sign state (Telemetry.currentSignState, or
     * null). Any reply resets the misses in a row (rule 4). Matched as reply() says: a late answer is never shown, but its
     * error status or wrong length stops these reads; one that isn't a faster read's (NONE) answers the poll's own read and
     * is not ours otherwise. Returns the reading it accepted for showing, or null.
     */
    Sample answered(int status, byte[] payload, Integer signState, long nowMs) {
        missesInRow = 0;
        if (late.take(nowMs) != null) {
            if (stop == FastSpeedReads.Stop.NONE && supported) {
                if (status != 0) stop = FastSpeedReads.Stop.REFUSED;
                else if (payload == null || payload.length != LENGTH) stop = FastSpeedReads.Stop.LAYOUT;
            }
            return null;
        }
        if (!outstanding) { polls.answered(nowMs); return null; }
        outstanding = shared = false; answers++;
        if (stop != FastSpeedReads.Stop.NONE || !supported) return null;
        if (status != 0) { stop = FastSpeedReads.Stop.REFUSED; return null; }
        if (payload == null || payload.length != LENGTH) { stop = FastSpeedReads.Stop.LAYOUT; return null; }
        Sample s = decode(payload, VOLTAGE_AT, CURRENT_AT, signState);
        if (s == null) return null;
        long askMs = Math.min(askedMs, nowMs);
        if (pushMs < 0 || nowMs < pushMs || nowMs - pushMs > PUSH_FRESH_MS) return null;
        // On the wheel's clock the scooter read this answer between its ask and now, and the push up to PUSH_LAG_MS before
        // it landed: the most time between them.
        long span = Math.max(nowMs - pushMs + PUSH_LAG_MS, pushMs - askMs);
        if (!agrees(s.volts, s.amps, pushV, pushA, span)) {
            if (heldAskMs < 0) { heldV = s.volts; heldA = s.amps; heldAskMs = askMs; heldMs = nowMs; }
            return null;
        }
        // Asked before the latest push landed, it is no newer than that push: never shown over it (review of 90cc5cc, F06).
        if (pushMs > askMs) return null;
        sampleW = s.watts; sampleMs = nowMs; sampleV = s.volts; sampleA = s.amps; sampleAskMs = askMs;
        return s;
    }

    /**
     * Volts and signed amps at these payload offsets (4 bytes each, little-endian; mV and mA, the current sign-magnitude
     * with Telemetry's rule), or null when the payload is too short or the voltage is 0 (absent).
     */
    static Sample decode(byte[] payload, int voltageAt, int currentAt, Integer signState) {
        if (payload == null || voltageAt < 0 || currentAt < 0 || payload.length < voltageAt + 4 || payload.length < currentAt + 4) return null;
        long mv = le32(payload, voltageAt);
        if (mv == 0) return null;
        return new Sample(mv / 1000.0, Telemetry.signedMagnitude(le32(payload, currentAt), 0x80000000L, signState) / 1000.0);
    }
    /** A home report's (0x90) voltage and current, payload after the status byte, or null (absent or too short). */
    static Sample push(byte[] payload, Integer signState) { return decode(payload, PUSH_VOLTAGE_AT, PUSH_CURRENT_AT, signState); }
    private static long le32(byte[] b, int at) {
        return (b[at] & 255L) | (b[at + 1] & 255L) << 8 | (b[at + 2] & 255L) << 16 | (b[at + 3] & 255L) << 24;
    }

    /** Whether a reading (volts, amps) sits where a push spanMs apart allows: AGREE_A/AGREE_V plus their rates. */
    static boolean agrees(double volts, double amps, double pushVolts, double pushAmps, long spanMs) {
        double s = Math.max(0, spanMs) / 1000.0;
        return Math.abs(amps - pushAmps) <= AGREE_A + AGREE_A_PER_S * s && Math.abs(volts - pushVolts) <= AGREE_V + AGREE_V_PER_S * s;
    }

    private void clearHeld() { heldV = heldA = Double.NaN; heldAskMs = heldMs = -1; }

    /** The latest power accepted for showing (W; regen negative), or null: none, stopped, or nothing on this link. */
    Double sampleW() { return show && stop == FastSpeedReads.Stop.NONE && sampleMs >= 0 ? sampleW : null; }
    long sampleMs() { return show && stop == FastSpeedReads.Stop.NONE ? sampleMs : -1; }
    /** The shown sample's volts and signed amps (Telemetry's current_a convention for this payload and sign state) and when
     *  it was asked; meaningful only while sampleMs() is not -1. */
    double sampleVolts() { return sampleV; }
    double sampleAmps() { return sampleA; }
    long sampleAskedMs() { return sampleAskMs; }
    FastSpeedReads.Stop stop() { return stop; }
    long reads() { return reads; }
    long answers() { return answers; }
    long misses() { return misses; }
}
