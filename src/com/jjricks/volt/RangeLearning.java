package com.jjricks.volt;

/**
 * Range at this pace while Volt is still learning a scooter (owner, Dec 7 2026): riding mode keeps the name, greys the
 * reading and puts a blue "?" at the name's upper right, instead of standing in the scooter's own range. A tap, while
 * stopped, says what's still missing against LearnedRangeEstimate's thresholds. Android-free, so plain JVM tests run it:
 * why the "?" shows, the shortfall, and when its rings pulse and its tap opens.
 */
final class RangeLearning {
    private RangeLearning() {}

    /** Battery points each recorded ride uses that the gauge never counts: its first, partial point. */
    static final int UNCOUNTED_PER_RIDE = 1;

    /** app_settings: the rider has tapped the "?" once, so its rings stop for good. */
    static final String SEEN_KEY = "riding_range_learning_seen";

    enum Why {
        /** No "?": another content, or Range at this pace runs on the live energy model (or its answer is on the way). */
        NONE,
        /** Volt is still learning this scooter: the sheet counts what's missing. */
        LEARNING,
        /** The scooter reports no power, so the energy model never comes: the sheet says why, with no countdown. */
        NO_POWER
    }

    /** The sheet's countdown sentence. */
    enum Line { NONE, RIDES_AND_BATTERY, RIDES, BATTERY, DISTANCE }

    /** The energy model's own counts from a learned result: rides with power readings, gauge points counted, their km. */
    static final class Progress {
        /** False when the result couldn't be worked out (unreadable rides, no storage): no countdown then. */
        final boolean readable;
        final int rides, batteryPoints, olderRides;
        final double km;
        Progress(boolean readable, int rides, int batteryPoints, double km, int olderRides) {
            this.readable = readable; this.rides = rides; this.batteryPoints = batteryPoints; this.km = km; this.olderRides = olderRides;
        }
        /**
         * Null for no result. A result beside an unreadable journal isn't readable either, even when Volt's distance
         * model is ready (council 2.0.8 P3): the ride that couldn't be read might have counted, so no exact countdown.
         */
        static Progress of(LearnedRangeEstimate.Result r) {
            if (r == null) return null;
            boolean readable = r.status != LearnedRangeEstimate.Status.UNAVAILABLE && r.unreadableRides == 0;
            return new Progress(readable, r.energyRides, r.gaugePoints, r.energyKm, r.olderRides);
        }
        /** A recorded ride had power readings, so this scooter reports power. */
        boolean powerEvidence() { return rides > 0 || batteryPoints > 0; }
    }

    /** What's left: the sentence, and its numbers (km only when distance alone is short). */
    static final class Gap {
        final Line line;
        final int rides, batteryPoints;
        final double km;
        /** Rides older than the 90-day window exist and no longer count. */
        final boolean olderRides;
        Gap(Line line, int rides, int batteryPoints, double km, boolean olderRides) {
            this.line = line; this.rides = rides; this.batteryPoints = batteryPoints; this.km = km; this.olderRides = olderRides;
        }
    }

    /**
     * Why Range at this pace carries the "?".
     *
     * @param paceModel RidingSession.paceModel(): the live energy model runs, or its answer hasn't come yet
     * @param powerSeen this riding mode has had a power reading from the scooter
     * @param powerMissing battery readings have kept coming for a while with no power reading among them
     *                     (RidingSession.powerMissing), so the scooter has none; never on the first battery reading
     */
    static Why why(String content, boolean paceModel, Progress progress, boolean powerSeen, boolean powerMissing) {
        if (!RidingLayout.RANGE_AT_PACE.equals(content) || paceModel) return Why.NONE;
        boolean power = powerSeen || progress != null && progress.powerEvidence();
        return !power && powerMissing ? Why.NO_POWER : Why.LEARNING;
    }

    /**
     * How long battery readings come without a power reading before riding mode says the scooter has none: at least 5 s,
     * and three of the electrical report's intervals when it's polled slower (a battery reading can land a second or
     * more before the first power reading on a scooter that has them; council 2.0.8 P3).
     */
    static final long NO_POWER_WAIT_MS = 5000;
    static long noPowerWaitMs(long electricalIntervalMs) {
        return Math.max(NO_POWER_WAIT_MS, RidingValues.STALE_INTERVALS * Math.max(0, electricalIntervalMs));
    }

    /**
     * The shortfall against the energy model's thresholds: rides first, then battery used; distance only when it's the
     * one thing left (the usual gap is rides and battery). No countdown without a readable result.
     *
     * The battery figure is what the rider must use, not what the model still has to count (council round 1, F04): the
     * gauge counts only whole points it saw begin and end (LearnedRangeEstimate.Inspector.gauge), so each ride's first,
     * partial point never counts and a 10% ride counts 9. Each ride still needed adds that one point back. With the
     * rides already enough, battery alone is short and the rides it takes are estimated from the rider's own average
     * ride (counted points per ride so far, never under 1), at least one (council 2.0.8 P3): three 4% rides count 9, so
     * 11 more to count is 4 more such rides, about 15%.
     */
    static Gap gap(Progress p) {
        if (p == null || !p.readable) return new Gap(Line.NONE, 0, 0, 0, false);
        int rides = Math.max(0, LearnedRangeEstimate.MIN_RIDES - p.rides);
        int counted = (int) Math.max(0, Math.ceil(LearnedRangeEstimate.MIN_BATTERY_POINTS - p.batteryPoints - 1e-9));
        int points = counted > 0 ? counted + (rides > 0 ? rides : ridesFor(counted, p)) * UNCOUNTED_PER_RIDE : 0;
        double km = Math.max(0, LearnedRangeEstimate.MIN_DISTANCE_KM - p.km);
        Line line = rides > 0 && points > 0 ? Line.RIDES_AND_BATTERY : rides > 0 ? Line.RIDES : points > 0 ? Line.BATTERY
                : km > 1e-9 ? Line.DISTANCE : Line.NONE;
        return new Gap(line, rides, points, line == Line.DISTANCE ? km : 0, p.olderRides > 0);
    }

    /**
     * The rides it takes to count this many more points at the rider's average ride so far (counted points per ride with
     * power readings, taken as at least 1, so a history of tiny rides can't ask for an endless number), at least one.
     */
    static int ridesFor(int counted, Progress p) {
        if (counted <= 0) return 0;
        double average = p.rides > 0 ? Math.max(1, p.batteryPoints / (double) p.rides) : 1;
        return Math.max(1, (int) Math.ceil(counted / average - 1e-9));
    }

    /** A distance left, in the rider's unit, rounded up to a tenth so it never reads 0.0. */
    static double tenthsUp(double km, String units) {
        return Math.ceil(RidingFocus.distance(km, units) * 10 - 1e-9) / 10;
    }

    /**
     * The rings pulse until the first tap, only while stopped, never with animations off, and only while Volt is on
     * screen: stopped (out of sight), the animator stops, and it starts again on return if it's still owed (round 1,
     * F09). On screen follows the activity's start and stop, not its resume, so Volt beside another app in split screen,
     * paused on Android 9 and earlier but still in sight, keeps its rings (council 2.0.8 P3).
     */
    static boolean rings(Why why, boolean seen, boolean stopped, boolean motion, boolean onScreen) {
        return why != Why.NONE && !seen && stopped && motion && onScreen;
    }

    /**
     * A tap opens the sheet only while stopped (the layout picker's gate, RidingFrames.StoppedGate) and below the sheet's
     * close speed (RidingFrames.MENU_CLOSE_KMH), so a tap just after setting off doesn't flash it open (round 1, F10).
     *
     * @param kmh the live speed, or null when disconnected or no speed has come
     */
    static boolean opens(Why why, boolean stopped, Double kmh) {
        return why != Why.NONE && stopped && (kmh == null || kmh < RidingFrames.MENU_CLOSE_KMH);
    }
}
