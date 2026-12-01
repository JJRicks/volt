package com.jjricks.volt;

/**
 * Session-local charge age for one profile's current charge. A start is "observed" only when a
 * fresh not-charging state precedes charging within a short grace period. Otherwise the charge
 * is assumed to have started at first sight until enough watched current lets
 * {@link Ut5MaxStockPackModel#inferStartAge} estimate how far its warm-up had progressed.
 * Nothing is persisted; a process restart observes the charge again.
 *
 * <p>It also keeps, for FinishAllowance (finish-v13), how long the battery percent has held its level (from the step
 * this charge was seen to make up to it; a level first seen as it is never counts as entered, and a reading back down
 * one percent and up again keeps the first step's time) and the charge's held peak
 * current (the highest that three readings in a row all reach, so a stray reading never sets it).
 */
public final class ChargeProgressTracker {
    public static final long START_GRACE_MS = 5 * 60_000L, MAX_SILENCE_MS = 30 * 60_000L, SPACING_MS = 30_000L;
    private static final int CAPACITY = 120;

    /** Immutable view for one estimate. */
    public static final class Progress {
        public final double ageMinutes, startSoc;
        public final boolean startObserved, ageInferred;
        /**
         * Minutes since this charge was seen stepping up to its highest level, while the percent reads that level; NaN
         * otherwise (below it, the level was the first seen, or the charge was first seen at it after a restart).
         */
        public final double levelMinutes;
        /** The charge's held peak current in amperes (three readings in a row all at least this), or NaN before three. */
        public final double peakAmps;
        Progress(double ageMinutes, double startSoc, boolean startObserved, boolean ageInferred) {
            this(ageMinutes, startSoc, startObserved, ageInferred, Double.NaN, Double.NaN);
        }
        Progress(double ageMinutes, double startSoc, boolean startObserved, boolean ageInferred, double levelMinutes, double peakAmps) {
            this.ageMinutes = ageMinutes; this.startSoc = startSoc;
            this.startObserved = startObserved; this.ageInferred = ageInferred;
            this.levelMinutes = levelMinutes; this.peakAmps = peakAmps;
        }
    }

    private String profile;
    private boolean active, startObserved;
    private long firstSeen, lastSeen, lastNotCharging, lastSample, spacing = SPACING_MS;
    private double startSoc = Double.NaN, lastSoc = Double.NaN;
    /** The highest percent of this charge, when it stepped up to it (0: first seen there), the last current and the held peak. */
    private double topSoc = Double.NaN;
    private long topSince;
    private double lastAmps = Double.NaN, beforeAmps = Double.NaN, peakAmps = Double.NaN;
    private final double[] minutes = new double[CAPACITY], amps = new double[CAPACITY];
    private int count;

    public void reset() {
        profile = null; lastNotCharging = 0; clearSession();
    }

    /**
     * charging is the fresh charging state (null when stale/unknown, which changes nothing).
     * soc and amps are paired fresh readings or null. Times share one monotonic clock.
     */
    public void observe(String profile, Boolean charging, Double soc, Double amps, long nowMs) {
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
            if (!finite(topSoc) || soc > topSoc) { topSince = finite(topSoc) ? nowMs : 0; topSoc = soc; }
            lastSoc = soc;
        }
        if (amps != null && finite(amps)) {
            double now = Math.abs(amps);
            if (finite(beforeAmps)) {
                double held = Math.min(now, Math.min(lastAmps, beforeAmps));
                if (!finite(peakAmps) || held > peakAmps) peakAmps = held;
            }
            beforeAmps = lastAmps; lastAmps = now;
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
        if (startObserved) return new Progress(watched, startSoc, true, false, level, peakAmps);
        boolean infer = watched >= Ut5MaxStockPackModel.AGE_INFERENCE_MINUTES && count >= 2;
        double before = infer ? Ut5MaxStockPackModel.inferStartAge(minutes, amps, count) : 0;
        return new Progress(before + watched, startSoc, false, infer, level, peakAmps);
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
        topSince = 0; topSoc = lastAmps = beforeAmps = peakAmps = Double.NaN;
    }

    private static boolean finite(double value) { return !Double.isNaN(value) && !Double.isInfinite(value); }
    private static boolean valid(Double value, double low, double high) {
        return value != null && finite(value) && value >= low && value <= high;
    }
}
