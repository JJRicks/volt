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
 *   <li>when a new frame last read at least FinishAllowance.FADE_START of that peak, so a short dip is not yet the fade.</li>
 * </ul>
 * A lost link ({@link #linkLost}: the charger may be swapped meanwhile) forgets the peak; a charge seen ending where the
 * tracker is not called ({@link #chargeEnded}) forgets all three. The charge's age and its inference are untouched by both.
 */
public final class ChargeProgressTracker {
    public static final long START_GRACE_MS = 5 * 60_000L, MAX_SILENCE_MS = 30 * 60_000L, SPACING_MS = 30_000L;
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
        /** Minutes since a new frame last read at least FinishAllowance.FADE_START of the peak; NaN without a peak. */
        public final double sinceFullMinutes;
        Progress(double ageMinutes, double startSoc, boolean startObserved, boolean ageInferred) {
            this(ageMinutes, startSoc, startObserved, ageInferred, Double.NaN, Double.NaN, Double.NaN);
        }
        Progress(double ageMinutes, double startSoc, boolean startObserved, boolean ageInferred, double levelMinutes, double peakAmps,
                double sinceFullMinutes) {
            this.ageMinutes = ageMinutes; this.startSoc = startSoc;
            this.startObserved = startObserved; this.ageInferred = ageInferred;
            this.levelMinutes = levelMinutes; this.peakAmps = peakAmps; this.sinceFullMinutes = sinceFullMinutes;
        }
    }

    private String profile;
    private boolean active, startObserved;
    private long firstSeen, lastSeen, lastNotCharging, lastSample, spacing = SPACING_MS;
    private double startSoc = Double.NaN, lastSoc = Double.NaN;
    /** The highest percent of this charge and when it got there; the last two frames' currents, the held peak and its frames. */
    private double topSoc = Double.NaN;
    private long topSince, lastFrame, lastFull;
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
            lastFrame = frameMs;
            if (finite(beforeAmps)) {
                double held = Math.min(now, Math.min(lastAmps, beforeAmps));
                if (!finite(peakAmps) || held > peakAmps) peakAmps = held;
            }
            beforeAmps = lastAmps; lastAmps = now;
            if (finite(peakAmps) && now >= peakAmps * FinishAllowance.FADE_START) lastFull = nowMs;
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
        double sinceFull = !finite(peakAmps) ? Double.NaN : lastFull > 0 && nowMs >= lastFull ? (nowMs - lastFull) / 60000d : 0;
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

    /** The link was lost: the charger may be swapped before it is back, so the peak starts again. The rest is kept. */
    public void linkLost() { forgetPeak(); }

    /**
     * This profile's charge was seen ending where observe is not called (a background status): the level clock and the
     * peak start again with the next charge. The charge's age and start, which observe settles, are left to it.
     */
    public void chargeEnded(String profile) {
        if (profile == null || !profile.equals(this.profile)) return;
        topSince = 0; topSoc = Double.NaN; forgetPeak();
    }

    private void forgetPeak() {
        lastAmps = beforeAmps = peakAmps = Double.NaN; lastFrame = lastFull = 0;
    }

    private static boolean finite(double value) { return !Double.isNaN(value) && !Double.isInfinite(value); }
    private static boolean valid(Double value, double low, double high) {
        return value != null && finite(value) && value >= low && value <= high;
    }
}
