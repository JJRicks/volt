package com.jjricks.volt;

/**
 * Session-local charge age for one profile's current charge. A start is "observed" only when a
 * fresh not-charging state precedes charging within a short grace period. Otherwise the charge
 * is assumed to have started at first sight until enough watched current lets
 * {@link Ut5MaxStockPackModel#inferStartAge} estimate how far its warm-up had progressed.
 * Nothing is persisted; a process restart observes the charge again.
 *
 * <p>It also keeps, for FinishAllowance (finish-v13), and only within one watched stretch of charging:
 * <ul>
 *   <li>how long the battery percent has held the charge's highest level: from the step up to it, or from first sight
 *   when the charge was first seen there (a restart, a late look: counted as just entered, the longer time). A reading
 *   back down one percent and up again keeps the first time;</li>
 *   <li>the held peak current: the highest that three battery readings in a row all reach, each a new frame (its own
 *   time, frameMs, as ChargeCurrentAverage keys it), so neither a stray reading nor the same frame observed again sets
 *   it;</li>
 *   <li>how long the current has stayed under FinishAllowance.FADE_START of that peak, counting only time its frames
 *   cover (two frames at most FRAME_GAP_MS apart): a gap pauses it, so one low reading after a gap is not a held fade,
 *   and a fade under way before a gap is still one after it.</li>
 * </ul>
 * The rules (review of #660, round 2):
 * <ul>
 *   <li>A lost link ({@link #linkLost}) keeps the session, the peak and the level clock: after a drop mid-fade the faded
 *   current must not become the full current. On the first frame after it, a current above RECONNECT_STRONGER times the
 *   held peak is a stronger charger: the peak starts again from the new frames. (A weaker charger swapped in while the
 *   link was down keeps the old peak and reads as a fade: a known limit, rarer than a plain drop mid-fade.)</li>
 *   <li>Charging false seen by observe, or a charge end seen only on the background path ({@link #chargeEnded}), ends the
 *   session (peak and level clock too) and notes the time, so a plug-in within START_GRACE_MS is a seen start.</li>
 * </ul>
 */
public final class ChargeProgressTracker {
    public static final long START_GRACE_MS = 5 * 60_000L, MAX_SILENCE_MS = 30 * 60_000L, SPACING_MS = 30_000L;
    /** Two current frames further apart than this leave the time between them out of the fade's hold. */
    public static final long FRAME_GAP_MS = 60_000L;
    /** After a lost link, a first current this many times the held peak is a stronger charger: the peak starts again. */
    public static final double RECONNECT_STRONGER = 1.10;
    private static final int CAPACITY = 120;

    /** Immutable view for one estimate. */
    public static final class Progress {
        public final double ageMinutes, startSoc;
        public final boolean startObserved, ageInferred;
        /**
         * Minutes since this charge reached its highest level (the step up to it, or first sight there), while the
         * percent reads that level; NaN below it.
         */
        public final double levelMinutes;
        /** The charge's held peak current in amperes (three new frames in a row all at least this), or NaN before three. */
        public final double peakAmps;
        /**
         * Minutes the current has stayed under FinishAllowance.FADE_START of the peak, counting only time its frames cover
         * (a gap over FRAME_GAP_MS pauses it); 0 at full current, NaN without a peak.
         */
        public final double lowMinutes;
        Progress(double ageMinutes, double startSoc, boolean startObserved, boolean ageInferred) {
            this(ageMinutes, startSoc, startObserved, ageInferred, Double.NaN, Double.NaN, Double.NaN);
        }
        Progress(double ageMinutes, double startSoc, boolean startObserved, boolean ageInferred, double levelMinutes, double peakAmps,
                double lowMinutes) {
            this.ageMinutes = ageMinutes; this.startSoc = startSoc;
            this.startObserved = startObserved; this.ageInferred = ageInferred;
            this.levelMinutes = levelMinutes; this.peakAmps = peakAmps; this.lowMinutes = lowMinutes;
        }
    }

    private String profile;
    private boolean active, startObserved;
    private long firstSeen, lastSeen, lastNotCharging, lastSample, spacing = SPACING_MS;
    private double startSoc = Double.NaN, lastSoc = Double.NaN;
    /** The highest percent of this charge and when it got there; the last two frames' currents, the held peak and its frames. */
    private double topSoc = Double.NaN;
    private long topSince, lastFrame, lowMs;
    private boolean reconnecting;
    private double lastAmps = Double.NaN, beforeAmps = Double.NaN, peakAmps = Double.NaN;
    private final double[] minutes = new double[CAPACITY], amps = new double[CAPACITY];
    private int count;

    public void reset() {
        profile = null; lastNotCharging = 0; clearSession();
    }

    /**
     * charging is the fresh charging state (null when stale/unknown, which changes nothing).
     * soc and amps are paired fresh readings or null. Times share one monotonic clock. The current's frame time is
     * taken as nowMs: every call a new frame.
     */
    public void observe(String profile, Boolean charging, Double soc, Double amps, long nowMs) {
        observe(profile, charging, soc, amps, nowMs, nowMs);
    }

    /**
     * As above, with frameMs the current reading's own frame time (0 for none): the held peak and the fade's start count
     * only a frame newer than the last one counted, so the same frame observed on every service update counts once.
     */
    public void observe(String profile, Boolean charging, Double soc, Double amps, long frameMs, long nowMs) {
        if (profile == null || profile.isEmpty() || nowMs <= 0 || charging == null) return;
        if (!profile.equals(this.profile)) { reset(); this.profile = profile; }
        if (active && nowMs < lastSeen) clearSession();
        if (!charging) { lastNotCharging = nowMs; clearSession(); return; }
        if (active && (nowMs - lastSeen > MAX_SILENCE_MS || valid(soc, 0, 100) && finite(lastSoc) && soc < lastSoc - 1))
            clearSession();
        if (!active) {
            active = true; firstSeen = nowMs; lastSample = 0;
            startObserved = lastNotCharging > 0 && nowMs - lastNotCharging <= START_GRACE_MS;
        }
        lastSeen = nowMs;
        if (valid(soc, 0, 100)) {
            if (!finite(startSoc)) startSoc = soc;
            if (!finite(topSoc) || soc > topSoc) { topSince = nowMs; topSoc = soc; }
            lastSoc = soc;
        }
        if (amps != null && finite(amps) && frameMs > 0 && frameMs > lastFrame) {
            double now = Math.abs(amps);
            long gap = lastFrame > 0 ? frameMs - lastFrame : 0;
            boolean covered = lastFrame > 0 && gap <= FRAME_GAP_MS;
            if (reconnecting) {
                reconnecting = false;
                if (finite(peakAmps) && now > peakAmps * RECONNECT_STRONGER) { forgetPeak(); covered = false; }
            }
            lastFrame = frameMs;
            if (finite(beforeAmps)) {
                double held = Math.min(now, Math.min(lastAmps, beforeAmps));
                if (!finite(peakAmps) || held > peakAmps) { peakAmps = held; lowMs = 0; }
            }
            beforeAmps = lastAmps; lastAmps = now;
            if (finite(peakAmps)) {
                if (now >= peakAmps * FinishAllowance.FADE_START) lowMs = 0;
                else if (covered) lowMs += gap;
            }
        }
        if (!startObserved && amps != null && finite(amps) && Math.abs(amps) > 0 && (count == 0 || nowMs - lastSample >= spacing)) {
            if (count == CAPACITY) compact();
            minutes[count] = (nowMs - firstSeen) / 60000d;
            this.amps[count++] = Math.abs(amps);
            lastSample = nowMs;
        }
    }

    /** Null without an active charge for this profile. */
    public Progress progress(String profile, long nowMs) {
        if (!active || profile == null || !profile.equals(this.profile) || nowMs < firstSeen) return null;
        double watched = (nowMs - firstSeen) / 60000d;
        double level = topSince > 0 && lastSoc == topSoc && nowMs >= topSince ? (nowMs - topSince) / 60000d : Double.NaN;
        double sinceFull = !finite(peakAmps) ? Double.NaN : lowMs / 60000d;
        if (startObserved) return new Progress(watched, startSoc, true, false, level, peakAmps, sinceFull);
        boolean infer = watched >= Ut5MaxStockPackModel.AGE_INFERENCE_MINUTES && count >= 2;
        double before = infer ? Ut5MaxStockPackModel.inferStartAge(minutes, amps, count) : 0;
        return new Progress(before + watched, startSoc, false, infer, level, peakAmps, sinceFull);
    }

    /** Keep the whole watched span at half the resolution once the buffer fills. */
    private void compact() {
        int kept = 0;
        for (int i = 0; i < count; i += 2) { minutes[kept] = minutes[i]; amps[kept++] = amps[i]; }
        count = kept; spacing *= 2;
    }

    private void clearSession() {
        active = startObserved = false; firstSeen = lastSeen = lastSample = 0; spacing = SPACING_MS;
        startSoc = lastSoc = Double.NaN; count = 0;
        topSince = 0; topSoc = Double.NaN; forgetPeak();
    }

    /**
     * The link was lost: everything is kept; the first current frame after it decides whether the peak starts again
     * (above RECONNECT_STRONGER times it: a stronger charger). Calling it again while the link is down changes nothing.
     */
    public void linkLost() { if (active) reconnecting = true; }

    /**
     * This profile's charge was seen ending at nowMs where observe is not called (a background status): as observe's
     * charging false, the session ends (peak and level clock too) and a plug-in within START_GRACE_MS is a seen start.
     */
    public void chargeEnded(String profile, long nowMs) {
        if (profile == null || profile.isEmpty() || nowMs <= 0) return;
        if (!profile.equals(this.profile)) { reset(); this.profile = profile; }
        lastNotCharging = nowMs; clearSession();
    }

    private void forgetPeak() {
        lastAmps = beforeAmps = peakAmps = Double.NaN; lastFrame = lowMs = 0; reconnecting = false;
    }

    private static boolean finite(double value) { return !Double.isNaN(value) && !Double.isInfinite(value); }
    private static boolean valid(Double value, double low, double high) {
        return value != null && finite(value) && value >= low && value <= high;
    }
}
