package com.jjricks.volt;

import java.util.List;
import java.util.function.Consumer;
import java.util.function.Supplier;

/**
 * One open riding mode: its live values, the live range ("Range at this pace") and the battery
 * band, kept across rotations and rebuilds while the screen around it is re-laid. Android-free and
 * clock-free: every call takes the monotonic time, so the JVM tests drive it with synthetic readings.
 *
 * It only reads telemetry. It never asks the scooter for anything, never starts a recording (owner,
 * Q12 A) and never touches the lock.
 */
final class RidingSession {
    final String profileId;
    final RidingValues values;
    final long openedMs;
    /** A counter that falls by at least this much has restarted; a smaller fall is rounding. */
    static final double COUNTER_RESET_KM = 1;
    private final LiveRangeEstimator estimator = new LiveRangeEstimator();
    private final RangeReadout readout = new RangeReadout();
    private RangeReadout.Value range;
    private long fedMs = -1;
    private RidingValues.Band band;
    private boolean bandDropped, priorSet, closed;
    private LiveRangeEstimator.Prior prior;
    /** The learned model's counts, for Range at this pace's still-learning sheet (RangeLearning); null before its answer. */
    private RangeLearning.Progress learning;
    /** This riding mode has had a power reading from the scooter. */
    private boolean powerSeen;
    /** When this riding mode first had a battery reading from the scooter; -1 before one. */
    private long batteryFirstMs = -1;
    /** ScooterService.learnedRangeRevision() when the learned counts were last asked for; MIN_VALUE before the first look. */
    private long learnedRevision = Long.MIN_VALUE;
    /** The recording's distance so far, or null without a recording that has one. */
    private Double recordingKm;
    /** Distance banked from earlier stretches of this session. */
    private double bankedKm;
    /** The current stretch: its counter's first and highest value (NaN before the first reading), and which counter it follows. */
    private double baseKm = Double.NaN, peakKm = Double.NaN;
    private boolean fromRecording;
    /** The current stretch's counter has only reported whole km so far, so its true value is unknown within the km. */
    private boolean wholeKm;
    /**
     * The scooter's trip counter at the last feed that could pair it with the distance spot's count, and
     * whether it was a whole-km report. NaN when unknown, or when a recording kept counting beside a trip
     * that had gone quiet (the trip's catch-up would repeat what the recording already covered).
     */
    private double tripSeenKm = Double.NaN;
    private boolean tripSeenWhole;
    /** Top speed and the moving average since this riding mode opened. */
    private final RidingSpeed speed;
    /** ScooterService.rideAutoEnds() when this riding mode opened: a higher count now means its recording ended by itself. */
    private final long autoEnds;
    /** This riding mode has seen a scooter connected. Until it has, a missing connection is just how it was opened. */
    private boolean linkSeen;
    /** What the connection looked like when Volt went off screen, or null while it's on screen. */
    private RidingLink.Leave leave;
    /** The stopped controls' gate (tune, Lock and Record), kept across rebuilds so a rotation doesn't restart its 2 s hide. */
    final RidingFrames.StoppedGate stoppedGate = new RidingFrames.StoppedGate();
    /** The volume buttons' hold watch and one-time offer (RidingVolumeKeys), kept across rebuilds: asked once a session. */
    final RidingVolumeKeys.Offer volumeOffer = new RidingVolumeKeys.Offer();

    /**
     * The distance spot: how far since riding mode opened. km is null before the first usable reading.
     * fromRecording labels it "Ride" rather than "Trip".
     */
    static final class Trip {
        final Double km;
        final boolean fromRecording;
        private Trip(Double km, boolean fromRecording) { this.km = km; this.fromRecording = fromRecording; }
    }

    /** What a recreated activity needs to keep counting: this boot's open time, the distance and speed so far, and which recordings had auto-ended by then. */
    static final class Resume {
        private final String profileId;
        private final long openedMs;
        private final double bankedKm, baseKm, peakKm, tripSeenKm;
        private final boolean fromRecording, wholeKm, tripSeenWhole;
        private final double[] speed;
        private final long autoEnds;
        private final boolean linkSeen;
        private final RidingLink.Leave leave;
        /** Max's held faster peak, the push it was shown over and the last speed shown (RidingValues.heldMax), or null. */
        private final double[] heldMax;
        private Resume(String profileId, long openedMs, double bankedKm, double baseKm, double peakKm, boolean fromRecording, boolean wholeKm, double tripSeenKm, boolean tripSeenWhole,
                double[] speed, long autoEnds, boolean linkSeen, RidingLink.Leave leave, double[] heldMax) {
            this.linkSeen = linkSeen; this.leave = leave; this.heldMax = heldMax;
            this.profileId = profileId; this.openedMs = openedMs; this.bankedKm = bankedKm; this.baseKm = baseKm; this.peakKm = peakKm; this.fromRecording = fromRecording; this.wholeKm = wholeKm;
            this.tripSeenKm = tripSeenKm; this.tripSeenWhole = tripSeenWhole;
            this.speed = speed; this.autoEnds = autoEnds;
        }
        String profileId() { return profileId; }
        long openedMs() { return openedMs; }
        double[] distance() { return new double[]{bankedKm, baseKm, peakKm, fromRecording ? 1 : 0, wholeKm ? 1 : 0, tripSeenKm, tripSeenWhole ? 1 : 0}; }
        double[] speed() { return speed; }
        long autoEnds() { return autoEnds; }
        boolean linkSeen() { return linkSeen; }
        /** The leave in progress as saved state, or null on screen. */
        long[] leave() { return leave == null ? null : leave.state(); }
        /** Max's held faster peak and the last speed shown, or null. */
        double[] heldMax() { return heldMax == null ? null : heldMax.clone(); }
        /** True when a recording ended by itself after this riding mode opened, so it must not come back. Unknown (a save from before this existed) never counts. */
        boolean autoEnded(long autoEndsNow) { return autoEnds >= 0 && autoEndsNow > autoEnds; }
        /** The same answer as RidingSession.lostOnReturn, for a riding mode the activity is about to restore. */
        boolean lostOnReturn(RidingLink.Now now, boolean recording, long elapsedMs) { return RidingLink.lost(linkSeen, leave, now, recording, elapsedMs); }
        /** Rebuilds saved state, or null when the distance array isn't the one distance() wrote. */
        static Resume of(String profileId, long openedMs, double[] distance) { return of(profileId, openedMs, distance, null, -1); }
        /** As above, with Max and Avg (a speed array of any other shape starts them over) and the auto-end count, -1 when unknown. */
        static Resume of(String profileId, long openedMs, double[] distance, double[] speed, long autoEnds) { return of(profileId, openedMs, distance, speed, autoEnds, false, null); }
        /**
         * As above, with what it knew about the connection when Volt went off screen; a save from before this counts as never connected.
         * Null too for what this app can't have saved: a negative open time, a banked distance that isn't a finite
         * number of km, or a leave that is there but unreadable. A null resume opens riding mode fresh.
         */
        static Resume of(String profileId, long openedMs, double[] distance, double[] speed, long autoEnds, boolean linkSeen, long[] leave) {
            return of(profileId, openedMs, distance, speed, autoEnds, linkSeen, leave, null);
        }
        /** As above, with Max's held faster peak and the last speed shown (RidingValues.heldMax; null or another shape: none). */
        static Resume of(String profileId, long openedMs, double[] distance, double[] speed, long autoEnds, boolean linkSeen, long[] leave, double[] heldMax) {
            if (profileId == null || openedMs < 0 || distance == null || distance.length != 7 || !Double.isFinite(distance[0]) || distance[0] < 0) return null;
            RidingLink.Leave left = RidingLink.Leave.of(leave);
            if (leave != null && left == null) return null;
            return new Resume(profileId, openedMs, distance[0], distance[1], distance[2], distance[3] != 0, distance[4] != 0, distance[5], distance[6] != 0, speed, autoEnds, linkSeen, left, heldMax);
        }

        /**
         * Restoring a saved riding mode after the activity was recreated: true when it should show Home instead,
         * because its recording ended by itself or its connection was lost (RidingLink.lost). No usable resume
         * (1.12.0 saved only the riding flag, or the state is unreadable) never does: riding mode opens fresh, as before.
         */
        static boolean restoresHome(Resume resume, long autoEndsNow, RidingLink.Now now, boolean recording, long elapsedMs) {
            return resume != null && (resume.autoEnded(autoEndsNow) || resume.lostOnReturn(now, recording, elapsedMs));
        }
    }

    /** A fresh riding mode: ride time and distance start from zero. */
    RidingSession(String profileId, RidingValues.PowerScale scale, long nowMs) { this(profileId, scale, nowMs, null); }

    /**
     * @param resume this riding mode's own state when the activity was recreated, so rotation or a
     *               fold never restarts the count; ignored for another scooter or a later open time
     */
    RidingSession(String profileId, RidingValues.PowerScale scale, long nowMs, Resume resume) { this(profileId, scale, nowMs, resume, 0); }

    /** @param autoEndsNow ScooterService.rideAutoEnds() at this open; the resumed value wins when there is one */
    RidingSession(String profileId, RidingValues.PowerScale scale, long nowMs, Resume resume, long autoEndsNow) { this(profileId, scale, nowMs, resume, autoEndsNow, null); }

    /**
     * @param following what the service's Telemetry is feeding. It wins over what was saved when it is this
     *                  same riding mode, because it kept counting while the activity was gone
     */
    RidingSession(String profileId, RidingValues.PowerScale scale, long nowMs, Resume resume, long autoEndsNow, RidingSpeed following) {
        this.profileId = profileId == null ? "" : profileId;
        values = new RidingValues(scale == null ? new RidingValues.PowerScale() : scale);
        boolean resumes = resume != null && this.profileId.equals(resume.profileId) && resume.openedMs <= nowMs;
        openedMs = resumes ? resume.openedMs : nowMs;
        values.opened(openedMs);
        if (resumes) values.heldMax(resume.heldMax, nowMs);
        if (resumes) { bankedKm = resume.bankedKm; baseKm = resume.baseKm; peakKm = resume.peakKm; fromRecording = resume.fromRecording; wholeKm = resume.wholeKm; tripSeenKm = resume.tripSeenKm; tripSeenWhole = resume.tripSeenWhole; linkSeen = resume.linkSeen; }
        speed = !resumes ? new RidingSpeed(openedMs) : following != null && following.openedMs() == openedMs ? following : new RidingSpeed(openedMs, resume.speed, nowMs);
        autoEnds = resumes && resume.autoEnds >= 0 ? resume.autoEnds : autoEndsNow;
    }

    /** Ride time: since this riding mode opened, counted on the phone's clock. */
    Long rideTimeMs(long nowMs) { return Math.max(0, nowMs - openedMs); }

    /** This riding mode's state, to hand to the session that replaces it when the activity is recreated. */
    Resume resume() { return new Resume(profileId, openedMs, bankedKm, baseKm, peakKm, fromRecording, wholeKm, tripSeenKm, tripSeenWhole, speed.state(), autoEnds, linkSeen, leave, values.heldMax()); }

    /** True when a recording ended by itself after this riding mode opened: riding mode closes with it. */
    boolean autoEnded(long autoEndsNow) { return autoEndsNow > autoEnds; }

    /** The connection as an on-screen riding mode sees it. Off screen, only what left() and lostOnReturn() compare counts. */
    void observeLink(boolean connected) { if (connected && leave == null) linkSeen = true; }

    /** Volt went off screen (onStop, not onPause). The first call of a leave counts: Android may save state before stopping. */
    void left(RidingLink.Now now, long elapsedMs) {
        if (leave != null) return;
        observeLink(now.connected());
        leave = new RidingLink.Leave(now, elapsedMs);
    }

    /** Off screen since left(). */
    boolean away() { return leave != null; }

    /**
     * Volt is back on screen. True when riding mode should close to Home; see RidingLink.lost.
     * Ends the leave either way, so a drop while on screen never counts.
     */
    boolean lostOnReturn(RidingLink.Now now, boolean recording, long elapsedMs) {
        boolean lost = RidingLink.lost(linkSeen, leave, now, recording, elapsedMs);
        leave = null;
        return lost;
    }

    /** Top speed since this riding mode opened: null before the first speed reading, then 0 until something has moved. */
    Double maxKmh() { return speed.maxKmh(); }

    /** Time-weighted average of speed while moving, since this riding mode opened; see RidingSpeed.averageKmh. */
    Double averageKmh() { return speed.averageKmh(); }

    /** What Telemetry feeds while this riding mode is open. */
    RidingSpeed speed() { return speed; }

    /** The recording's distance so far (null without one); the next feed folds it in. */
    void setRecordingKm(Double km) { recordingKm = km == null || !Double.isFinite(km) ? null : km; }

    /** How far since this riding mode opened. Never negative. */
    Trip trip() { return new Trip(Double.isNaN(peakKm) ? null : bankedKm + peakKm - baseKm, fromRecording); }

    /**
     * Follows the counter the distance spot reads: the recording's while one is running (it may have
     * started before this open), otherwise the scooter's trip. The first usable reading is the
     * baseline, so the spot starts at 0 whatever the counter already says.
     *
     * The count is kept in stretches, so a counter that restarts or a recording that starts or stops
     * banks what has been covered rather than snapping back. Only a fall of COUNTER_RESET_KM or more
     * is a restart: a whole-unit (0x91) report rounds down what a tenths (0x92) report showed, and
     * must neither subtract nor be counted twice when the tenths come back. The cost is a restart
     * from under that distance, which is only counted once it passes the old value.
     *
     * The other way round, a stretch that has only had whole-km reports may be anywhere in that km, so
     * the first tenths report sets its precision rather than adding its fraction. It adds only what
     * must have been ridden: anything beyond the km the last whole report could have meant.
     *
     * This only sees what a refresh saw, and refreshes stop while the screen is paused. So when the
     * counter being followed changes (a recording starts, stops or is replaced), whatever the trip
     * counter has gained since the last feed is banked too, under the same whole-km rule. A trip that
     * fell or was never paired adds nothing: that stretch is lost, not guessed.
     */
    private void trackDistance(long nowMs) {
        boolean recording = recordingKm != null && values.recordingTimeMs(nowMs) != null;
        RidingValues.Reading r = values.reading(RidingValues.TRIP_KM_KEY, nowMs);
        boolean tripWhole = r != null && r.sourceCmd != RidingValues.EXPANDED_RIDE_REPORT;
        double km;
        boolean whole = false;
        if (recording) km = recordingKm;
        else {
            // A leftover from before this open isn't a baseline: the scooter may have moved since.
            if (r == null || r.stale && r.updatedMs < openedMs) return;
            km = r.value;
            whole = tripWhole;
        }
        if (km < 0) return;
        if (Double.isNaN(peakKm)) { baseKm = peakKm = km; fromRecording = recording; wholeKm = whole; }
        else if (recording != fromRecording || peakKm - km >= COUNTER_RESET_KM) {
            bankedKm += peakKm - baseKm + unseenTripKm(r);
            baseKm = peakKm = km;
            fromRecording = recording;
            wholeKm = whole;
        } else if (wholeKm && !whole) {
            bankedKm += peakKm - baseKm + Math.max(0, km - peakKm - 1);
            baseKm = peakKm = km;
            wholeKm = false;
        } else peakKm = Math.max(peakKm, km);
        // A recording needs a live trip beside it to pair with; a stale one would be behind what it has counted.
        tripSeenKm = r == null || r.value < 0 || recording && r.stale ? Double.NaN : r.value;
        tripSeenWhole = tripWhole;
    }

    /**
     * Hands the latest speed reading to Max and Avg (which count from this open and hold through a stop).
     * Telemetry has already given it every reading as it arrived; what this adds is the baseline: a reading
     * from just before opening, when riding mode opened while moving.
     */
    private void trackSpeed(long nowMs) {
        RidingValues.Reading r = values.reading(RidingValues.SPEED_KEY, nowMs);
        // A leftover from before this open isn't this ride's: the same rule as the distance baseline.
        if (r == null || r.stale && r.updatedMs < openedMs) return;
        speed.accept(r.value, r.updatedMs);
    }

    /** What the scooter's trip counter must have gained since the last feed; 0 when it's unknown or fell. */
    private double unseenTripKm(RidingValues.Reading trip) {
        if (trip == null || trip.value < 0 || Double.isNaN(tripSeenKm)) return 0;
        return Math.max(0, trip.value - tripSeenKm - (tripSeenWhole ? 1 : 0));
    }

    /** The learned model's battery table and starting energy per km; null leaves the live range without a model. */
    void setPrior(LiveRangeEstimator.Prior prior) { this.prior = prior; estimator.reset(prior); priorSet = true; }

    /** Volt's range: the learned model's remaining km at this battery reading, from past rides; null without either. */
    Double learnedKm(Double batteryPercent) { return prior == null ? null : prior.learnedKm(batteryPercent); }
    boolean priorSet() { return priorSet; }

    /**
     * Range at this pace runs on Volt's live energy model, or will once the learned prior lands: an energy
     * prior, or no answer yet. Until this ride's pace is known it then shows a dash, never the scooter's
     * range (RidingFocus.range). A prior without an energy model (no confirmed power direction, or no
     * learned result) keeps the fallbacks: Volt's distance figure, then the scooter's range.
     */
    boolean paceModel() { return !priorSet || prior != null && prior.energy(); }

    /**
     * Asks once for the learned model's prior. The answer may come at once (a cached result) or later;
     * either way it lands on this session, unless the session has closed, already has a prior, or the
     * active scooter is no longer this session's.
     *
     * @param request hands a callback to whatever computes the prior
     * @param activeProfile the active scooter's profile id now, or null when nothing should land
     */
    void requestPrior(Consumer<Consumer<LiveRangeEstimator.Prior>> request, Supplier<String> activeProfile) {
        request.accept(prior -> { if (!closed && !priorSet && profileId.equals(activeProfile.get())) setPrior(prior); });
    }

    /**
     * The learned result's counts for Range at this pace's "?" (RangeLearning), kept under requestPrior's rule: call it
     * with the answer just before handing its prior to requestPrior's callback, so the two land together or not at all.
     */
    void noteLearned(LearnedRangeEstimate.Result result, Supplier<String> activeProfile) {
        if (closed || priorSet || !profileId.equals(activeProfile.get())) return;
        learning = RangeLearning.Progress.of(result);
    }

    /**
     * Whether the learned counts should be asked for again: the ride history changed (ScooterService.learnedRangeRevision,
     * which a recording's stop moves) since they were last asked for. The first look only notes the revision, as riding
     * mode's opening request is already on its way (council 2.0.8 P3: a ride recorded and stopped from riding mode).
     */
    boolean relearnDue(long revision) {
        if (learnedRevision == revision) return false;
        boolean due = learnedRevision != Long.MIN_VALUE;
        learnedRevision = revision;
        return due && !closed;
    }

    /**
     * A fresh learned answer for this open riding mode, after the ride history changed: its counts replace the old ones,
     * so the "?" sheet's countdown follows a ride just recorded. Only after the opening answer has landed (until then that
     * one is still coming, from the changed history), only for this scooter, and never once closed. A result that now has
     * the live energy model takes the place of a prior without one, so Range at this pace starts at once; an energy prior
     * already running is kept.
     */
    void relearned(LearnedRangeEstimate.Result result) {
        if (closed || !priorSet || result == null || !profileId.equals(result.profileId)) return;
        learning = RangeLearning.Progress.of(result);
        LiveRangeEstimator.Prior fresh = LiveRangeEstimator.Prior.of(result);
        if ((prior == null || !prior.energy()) && fresh != null && fresh.energy()) setPrior(fresh);
    }

    /** The learned model's counts, or null before its answer (or with a synthetic prior). */
    RangeLearning.Progress learning() { return learning; }
    /** Whether this riding mode has had a power reading from the scooter. */
    boolean powerSeen() { return powerSeen; }
    /**
     * Battery readings have come for RangeLearning.noPowerWaitMs with no power reading: the scooter reports none. Never
     * on the first battery reading, which can land before the first power reading (council 2.0.8 P3).
     */
    boolean powerMissing(long nowMs) {
        return !powerSeen && batteryFirstMs >= 0
                && nowMs - batteryFirstMs >= RangeLearning.noPowerWaitMs(values.intervalMs(RidingValues.POWER_KEY));
    }

    /** Riding mode left: a late prior is dropped. */
    void close() { closed = true; }
    boolean closed() { return closed; }

    /**
     * Feeds a telemetry snapshot. The live range learns only from new readings, timed by when they were
     * measured; its readout is updated every call, so it settles and goes stale on time.
     *
     * @param units the rider's units ("mi", "km" or "dual")
     * @param tenths the range's tenths (on by default, owner Q23 B)
     */
    void feed(List<Telemetry.Metric> metrics, long nowMs, boolean charging, String units, boolean tenths) {
        values.update(metrics);
        if (values.reading(RidingValues.POWER_KEY, nowMs) != null) powerSeen = true;
        if (batteryFirstMs < 0 && values.reading(RidingValues.BATTERY_KEY, nowMs) != null) batteryFirstMs = nowMs;
        trackDistance(nowMs);
        trackSpeed(nowMs);
        long newest = -1;
        for (String key : new String[]{RidingValues.SPEED_KEY, RidingValues.POWER_KEY, RidingValues.BATTERY_KEY}) {
            RidingValues.Reading r = values.reading(key, nowMs);
            if (r != null) newest = Math.max(newest, r.updatedMs);
        }
        if (newest > fedMs) {
            RidingValues.Speed speed = values.speed(nowMs);
            RidingValues.Power power = values.power(nowMs);
            RidingValues.Reading battery = values.reading(RidingValues.BATTERY_KEY, nowMs);
            RidingValues.Reading odometer = values.reading("odometer_km", nowMs);
            estimator.accept(newest, speed.kmh, power.countedWatts, battery == null || battery.stale ? null : battery.value,
                    odometer == null ? null : odometer.value, charging);
            fedMs = newest;
        }
        range = readout.update(estimator.snapshot(nowMs), units, tenths);
        RidingValues.Band now = values.batteryBand(nowMs);
        if (RidingFocus.droppedBand(band, now)) bandDropped = true;
        if (now != null) band = now;
    }

    /** The live range readout, or null before the first feed. */
    RangeReadout.Value range() { return range; }

    /** True once after the battery dropped into a lower band, for the one haptic tick (plan: low battery). */
    boolean takeBandDrop() { boolean dropped = bandDropped; bandDropped = false; return dropped; }

    /** When the newest reading riding mode uses was measured, or -1 before any: the "last seen" clock. */
    long lastReadingMs(long nowMs) {
        long newest = -1;
        for (String key : RidingValues.KEYS) {
            RidingValues.Reading r = values.reading(key, nowMs);
            if (r != null) newest = Math.max(newest, r.updatedMs);
        }
        return newest;
    }
}
