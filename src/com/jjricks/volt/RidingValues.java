package com.jjricks.volt;

import java.util.*;

/**
 * Riding mode's live values, derived from Telemetry readings (a number and when it was measured).
 * Android-free, with no clock of its own: every call takes the monotonic time.
 *
 * It tracks each reading's interval (an EMA of the gaps between new samples), staleness, the
 * 30 s efficiency with the recording rules' 80 % coverage gate, ride energy, peak draw and regen,
 * the power scale, a 120 s trace buffer and recording time. Range readings come from
 * pluggable sources. Nothing here extrapolates past the latest real reading or invents a zero.
 */
final class RidingValues {
    /** The ride push (0x91/0x92), assumed about 1 s; not measured yet. */
    static final long RIDE_NOMINAL_MS = 1000;
    /** The battery read while recording; otherwise the Telemetry refresh setting paces it. */
    static final long RECORDING_ELECTRICAL_MS = 2000;
    static final long MIN_INTERVAL_MS = 250, MAX_INTERVAL_MS = 30_000;
    static final double EMA_ALPHA = 0.25;
    /** A reading older than this many intervals is stale (drawn dim). */
    static final int STALE_INTERVALS = 3;
    /** Speed older than this is gone, matching BleController.stationary(). */
    static final long SPEED_GONE_MS = 6000;
    /** Battery bands (owner): amber below 30 %, red below 15 %. */
    static final double BATTERY_AMBER_BELOW = 30, BATTERY_RED_BELOW = 15;
    static final long EFFICIENCY_WINDOW_MS = 30_000;
    /** Same gate as recordings (RideStore.MIN_EFFICIENCY_COVERAGE). */
    static final double EFFICIENCY_COVERAGE = 0.8;
    /** Below this distance in the window the rider is effectively stopped and Wh/km means nothing. */
    static final double EFFICIENCY_MIN_KM = 0.02;
    static final long TRACE_KEEP_MS = 120_000;
    /** Samples further apart than this many expected intervals are a gap, never joined or integrated. */
    static final int GAP_INTERVALS = 3;
    /** Recordings never integrate across more than this; a slower refresh gets its own allowance. */
    static final long MIN_GAP_MS = 3000;
    /**
     * An unknown-direction power reading at least this strong is inferred draw (owner, Nov 6:
     * "if we're kicking past 1kW its probably safe to say its sipping battery"). Over the owner's
     * 38 rides with a confirmed direction, the strongest regen was 863 W (at about 42 km/h), the
     * 99.9th percentile of regen 741 W, and no regen sample reached 1 kW; draw had a median of
     * 857 W and a 90th percentile of 1,784 W, and 85 % of draw energy came from samples over 1 kW.
     * 1 kW is only 16 % above that peak regen, so the floor is 1,200 W.
     */
    static final double INFERRED_DRAW_MIN_W = 1200;
    /** A ride that regenerates harder raises the threshold to this multiple of its strongest confirmed regen. */
    static final double INFERRED_DRAW_REGEN_FACTOR = 1.5;

    static final String SPEED_KEY = "speed_kmh", POWER_KEY = "power_w", SIGN_KEY = "current_sign_state",
            TRIP_MINUTES_KEY = "trip_minutes", TRIP_KM_KEY = "trip_km", MAX_SPEED_KEY = "maximum_speed_kmh", BATTERY_KEY = "battery_percent", SCOOTER_RANGE_KEY = "remaining_range_km";
    /** Readings from the ride push. */
    private static final Set<String> RIDE_KEYS = new HashSet<>(Arrays.asList(SPEED_KEY, "trip_km", TRIP_MINUTES_KEY,
            "maximum_speed_kmh", "average_speed_kmh", "odometer_km"));
    /** Readings from the battery read (or the home report). */
    private static final Set<String> ELECTRICAL_KEYS = new HashSet<>(Arrays.asList(POWER_KEY, "voltage_v", "current_a", "temperature_c"));
    /** Every reading riding mode uses. Others are ignored. */
    static final Set<String> KEYS;
    static {
        Set<String> keys = new HashSet<>(RIDE_KEYS);
        keys.addAll(ELECTRICAL_KEYS);
        keys.addAll(Arrays.asList(BATTERY_KEY, SCOOTER_RANGE_KEY, "driving_mode", SIGN_KEY, "warning_code"));
        KEYS = Collections.unmodifiableSet(keys);
    }
    static final int EXPANDED_RIDE_REPORT = 0x92;
    /** How old a speed reading can be and still be judged with a power reading, for inferred regen. */
    private static final long INFERENCE_SPEED_MAX_AGE_MS = 3_000;

    enum Band { GREEN, AMBER, RED }
    /**
     * How a power reading's direction is known. DRAW and REGEN came from a current this scooter
     * really signs, the rule recordings use (PowerSign). DRAW_INFERRED was unsigned but too strong
     * to be regen (inferredDrawThresholdW()); it counts as draw everywhere, yet stays apart from
     * confirmed so a screen can show the difference. UNKNOWN is a weaker unsigned reading: only
     * its magnitude is known. REGEN_INFERRED was unsigned too, and RegenInference judged it regen
     * from what the scooter was doing: shown on the regen side, but for energy it stays exactly
     * like UNKNOWN (range and efficiency don't move on an inference).
     */
    enum Direction { DRAW, REGEN, UNKNOWN, DRAW_INFERRED, REGEN_INFERRED;
        /** True for DRAW_INFERRED, UNKNOWN and REGEN_INFERRED: the reading's sign can't be trusted, so it counts as a magnitude. */
        boolean unsigned() { return this == UNKNOWN || this == DRAW_INFERRED || this == REGEN_INFERRED; }
        /** True when the reading counts as draw or regen with a known sense: not UNKNOWN or REGEN_INFERRED. */
        boolean knownOrInferred() { return this != UNKNOWN && this != REGEN_INFERRED; }
        /** True when a screen shows this reading on the regen side: confirmed or inferred. */
        boolean regen() { return this == REGEN || this == REGEN_INFERRED; }
    }

    /** One reading as riding mode sees it. */
    static final class Reading {
        final double value;
        final long updatedMs, intervalMs, ageMs;
        final int sourceCmd;
        final boolean stale;
        private Reading(double value, long updatedMs, long intervalMs, long ageMs, int sourceCmd) {
            this.value = value; this.updatedMs = updatedMs; this.intervalMs = intervalMs; this.ageMs = ageMs; this.sourceCmd = sourceCmd;
            this.stale = ageMs > STALE_INTERVALS * intervalMs;
        }
    }

    /** Speed: null kmh once it's gone, with the last value kept for "last 18.4". */
    static final class Speed {
        final Double kmh, lastKmh;
        /** True only for the expanded ride report (0x92); 0x91 sends whole units. */
        final boolean tenths;
        final boolean stale;
        private Speed(Double kmh, Double lastKmh, boolean tenths, boolean stale) { this.kmh = kmh; this.lastKmh = lastKmh; this.tenths = tenths; this.stale = stale; }
    }

    /** Power for the bar: null watts when stale, so the bar falls back to an outline at zero. */
    static final class Power {
        final Double watts;
        final Direction direction;
        /**
         * peakRegenW is confirmed regen only: what a "regen · peak" caption may claim. The strongest
         * inferred regen stays apart in peakInferredRegenW, never folded into a confirmed peak, since a
         * later 0/1 sign re-signs the newest reading, not the earlier ones Volt inferred.
         */
        final double peakDrawW, peakRegenW, peakInferredRegenW;
        /** The reading as range and energy count it: inferred regen stays a positive magnitude here. */
        final Double countedWatts;
        private Power(Double watts, Double countedWatts, Direction direction, double peakDrawW, double peakRegenW, double peakInferredRegenW) {
            this.watts = watts; this.countedWatts = countedWatts; this.direction = direction; this.peakDrawW = peakDrawW; this.peakRegenW = peakRegenW;
            this.peakInferredRegenW = peakInferredRegenW;
        }
    }

    static final class Efficiency {
        /** Wh per km, or null when the window isn't covered well enough or the rider is stopped. */
        final Double whPerKm;
        final double coverage;
        /**
         * True only when every stretch of the window was measured under a known sign. Otherwise
         * those stretches count their magnitude as draw, so an unconfirmed figure is an upper
         * bound, never a regen gain.
         */
        final boolean directionConfirmed;
        /**
         * True when every stretch was confirmed or inferred draw (Direction.DRAW_INFERRED), so the
         * figure has no stretch of genuinely unknown direction. Implied by directionConfirmed.
         */
        final boolean directionKnownOrInferred;
        private Efficiency(Double whPerKm, double coverage, boolean directionConfirmed, boolean directionKnownOrInferred) {
            this.whPerKm = whPerKm; this.coverage = coverage; this.directionConfirmed = directionConfirmed; this.directionKnownOrInferred = directionKnownOrInferred;
        }
    }

    /** A range reading: km (null when unavailable), how sure (0 to 1) and which estimator. */
    static final class Range {
        static final String PACE = "pace", SCOOTER = "scooter", VOLT = "volt", PLACEHOLDER = "placeholder";
        final Double km;
        final double confidence;
        final String source;
        Range(Double km, double confidence, String source) { this.km = km; this.confidence = Math.max(0, Math.min(1, confidence)); this.source = source; }
    }
    interface RangeSource { Range range(long nowMs); }
    /** Until the live-range estimator lands, Range at this pace shows as unavailable, never as a guess. */
    static final RangeSource PACE_PLACEHOLDER = now -> new Range(null, 0, Range.PLACEHOLDER);

    static final class TracePoint {
        final long t;
        final double value;
        /** True when this point follows a gap: draw a break, never a line through zero. */
        final boolean gapBefore;
        /** True for a power point measured without a known direction: a magnitude, drawn neutral, never as draw or regen. */
        final boolean directionUnknown;
        /** The chart's colour: directionUnknown, or inferred regen, which plots below zero but was never measured as regen. */
        final boolean directionUnconfirmed;
        private TracePoint(long t, double value, boolean gapBefore, boolean directionUnknown, boolean directionUnconfirmed) {
            this.t = t; this.value = value; this.gapBefore = gapBefore; this.directionUnknown = directionUnknown; this.directionUnconfirmed = directionUnconfirmed;
        }
    }

    /** The power bar's scale: 1,000 W draw to start, growing to the observed peak rounded up to 250 W. Regen has its own. */
    static final class PowerScale {
        static final double DRAW_START_W = 1000, REGEN_START_W = 500, STEP_W = 250;
        /** A reading above these is a decoding glitch, not a ride; it never stretches the scale. */
        static final double DRAW_CAP_W = 6000, REGEN_CAP_W = 3000;
        double drawW = DRAW_START_W, regenW = REGEN_START_W;
        PowerScale() { }
        PowerScale(double drawW, double regenW) {
            this.drawW = clamp(drawW, DRAW_START_W, DRAW_CAP_W);
            this.regenW = clamp(regenW, REGEN_START_W, REGEN_CAP_W);
        }
        private static double clamp(double v, double lo, double hi) { return !Double.isFinite(v) ? lo : Math.max(lo, Math.min(hi, v)); }
        /** Grows the scale for this reading; true when it changed and should be saved. */
        boolean observe(double watts, Direction direction) {
            if (!Double.isFinite(watts)) return false;
            double magnitude = Math.abs(watts);
            if (direction == Direction.REGEN) {
                if (magnitude <= regenW || magnitude > REGEN_CAP_W) return false;
                regenW = Math.min(REGEN_CAP_W, Math.ceil(magnitude / STEP_W) * STEP_W);
            } else {
                if (magnitude <= drawW || magnitude > DRAW_CAP_W) return false;
                drawW = Math.min(DRAW_CAP_W, Math.ceil(magnitude / STEP_W) * STEP_W);
            }
            return true;
        }
    }

    private static final class Track {
        double value;
        long updatedMs = -1;
        int sourceCmd = -1;
        double intervalMs;
        long nominalMs;
    }

    private final Map<String, Track> tracks = new HashMap<>();
    private long rideNominalMs = RIDE_NOMINAL_MS, electricalNominalMs = RECORDING_ELECTRICAL_MS;
    /** Times as {ms, 1 after a gap}; values as {value} for speed and {watts, Direction ordinal} for power. */
    private final ArrayDeque<long[]> speedSamples = new ArrayDeque<>(), powerSamples = new ArrayDeque<>();
    private final ArrayDeque<double[]> speedValues = new ArrayDeque<>(), powerValues = new ArrayDeque<>();
    private final PowerScale scale;
    private boolean scaleChanged, simulated;
    /** Whether this scooter's current carries a real sign: the same rule a recording's summary uses. */
    private final PowerSign sign = new PowerSign();
    /**
     * Ride energy; the part of it from stretches touching an unknown direction (counted as
     * magnitude); and the part from stretches touching inferred draw (and no unknown end).
     */
    private double rideEnergyWh, unconfirmedEnergyWh, inferredDrawWh, peakDrawW, peakRegenW, peakInferredRegenW;
    /** Past-only regen inference, fed only for readings this scooter doesn't sign. */
    private final RegenInference.Live inference = new RegenInference.Live();
    /** The inference's run of readings, advanced by a new connection; readings measured by inferenceFloorMs belong to the old one. */
    private int inferenceSegment, linkGeneration = NO_LINK_YET;
    private long inferenceFloorMs = -1;
    private static final int NO_LINK_YET = Integer.MIN_VALUE;
    /** What the latest power sample added, so a sign correction can redo it without double-counting. */
    private double lastSegmentWh, lastSegmentUnconfirmedWh, lastSegmentInferredWh, peakDrawBeforeW, peakRegenBeforeW, peakInferredRegenBeforeW, scaleDrawBeforeW, scaleRegenBeforeW;
    private double lastSegmentPreviousW;
    private Direction lastSegmentPreviousDirection = Direction.UNKNOWN;
    private long lastSegmentPreviousMs = -1;
    private Double lastSpeedKmh;
    private boolean lastSpeedTenths;
    private Long recordingStartMs;
    private final Map<String, RangeSource> ranges = new HashMap<>();

    RidingValues() { this(new PowerScale()); }
    RidingValues(PowerScale scale) {
        this.scale = scale;
        ranges.put(RidingLayout.RANGE_AT_PACE, PACE_PLACEHOLDER);
        ranges.put(RidingLayout.RANGE_SCOOTER, now -> {
            Reading r = reading(SCOOTER_RANGE_KEY, now);
            return new Range(r == null ? null : r.value, r == null || r.stale ? 0 : 1, Range.SCOOTER);
        });
        ranges.put(RidingLayout.RANGE_VOLT, now -> new Range(null, 0, Range.VOLT));
    }

    /**
     * Expected intervals: the ride push, and the battery read (2 s while recording, otherwise the
     * Telemetry refresh setting). A change restarts the measured interval of the affected readings.
     */
    void setNominalIntervals(long rideMs, long electricalMs) {
        rideNominalMs = Math.max(MIN_INTERVAL_MS, rideMs);
        electricalNominalMs = Math.max(MIN_INTERVAL_MS, electricalMs);
        for (Map.Entry<String, Track> e : tracks.entrySet()) {
            long nominal = nominal(e.getKey());
            if (e.getValue().nominalMs != nominal) { e.getValue().nominalMs = nominal; e.getValue().intervalMs = nominal; }
        }
    }
    private long nominal(String key) {
        return RIDE_KEYS.contains(key) ? rideNominalMs : ELECTRICAL_KEYS.contains(key) ? electricalNominalMs : Math.max(rideNominalMs, electricalNominalMs);
    }

    /** Plugs in a range estimator for RANGE_AT_PACE or RANGE_VOLT (or replaces the scooter's). */
    void setRangeSource(String contentId, RangeSource source) {
        if (source != null && (contentId.equals(RidingLayout.RANGE_AT_PACE) || contentId.equals(RidingLayout.RANGE_SCOOTER) || contentId.equals(RidingLayout.RANGE_VOLT)))
            ranges.put(contentId, source);
    }
    /** The reading a range spot shows, or null for a content that isn't a range. */
    Range range(String contentId, long nowMs) { RangeSource s = ranges.get(contentId); return s == null ? null : s.range(nowMs); }

    /**
     * The connection the next snapshot comes from, and when that connection began (not when a
     * screen first saw it, because a snapshot can already hold readings from it). A new one is an
     * interruption the readings can't show when it is shorter than their gap rule, so the
     * inference starts a new run of readings; only readings measured by the start are the old link's.
     */
    void setLinkGeneration(int generation, long connectionStartMs) {
        if (linkGeneration != NO_LINK_YET && generation != linkGeneration) { inferenceSegment++; inferenceFloorMs = Math.max(inferenceFloorMs, connectionStartMs); }
        linkGeneration = generation;
    }

    /** Feeds every reading in a Telemetry snapshot. Readings already seen add nothing; a re-signed one is a correction. */
    void update(List<Telemetry.Metric> metrics) {
        // The sign first, so power in the same snapshot is read with the direction it was measured under.
        // Power last, so the voltage and speed that inferred regen needs are this snapshot's too.
        for (int pass = 0; pass < 3; pass++)
            for (Telemetry.Metric m : metrics)
                if (m.numericValue != null && m.updatedMs >= 0 && KEYS.contains(m.key)
                        && pass == (m.key.equals(SIGN_KEY) ? 0 : m.key.equals(POWER_KEY) ? 2 : 1))
                    sample(m.key, m.numericValue, m.sourceCmd, m.updatedMs);
    }

    /**
     * One reading. A sample older than the last one for its key is ignored. One with the same
     * time is a correction (Telemetry re-signs current and power after a 0x79 reply but keeps the
     * measurement time): it replaces the value without counting as a new measurement.
     */
    void sample(String key, double value, int sourceCmd, long updatedMs) {
        if (!KEYS.contains(key) || !Double.isFinite(value) || updatedMs < 0) return;
        if (key.equals(SIGN_KEY)) sign.signState(value);
        else if (key.equals(POWER_KEY) || key.equals("current_a")) sign.current(value);
        Track t = tracks.get(key);
        if (t == null) { t = new Track(); t.nominalMs = nominal(key); t.intervalMs = t.nominalMs; tracks.put(key, t); }
        else if (updatedMs < t.updatedMs) return;
        else if (updatedMs == t.updatedMs) { correct(key, value, t); return; }
        long previous = t.updatedMs;
        if (previous >= 0) {
            long gap = updatedMs - previous;
            // A dropout is staleness, not cadence: it doesn't stretch the interval.
            if (gap <= GAP_INTERVALS * Math.max(t.intervalMs, t.nominalMs))
                t.intervalMs = clampInterval(t.intervalMs * (1 - EMA_ALPHA) + gap * EMA_ALPHA);
        }
        t.value = value; t.updatedMs = updatedMs; t.sourceCmd = sourceCmd;
        if (key.equals(SPEED_KEY)) {
            lastSpeedKmh = value; lastSpeedTenths = sourceCmd == EXPANDED_RIDE_REPORT;
            append(speedSamples, speedValues, updatedMs, new double[]{value}, gapMs(t));
        } else if (key.equals(POWER_KEY)) {
            powerSample(value, updatedMs, previous, t);
        }
    }
    static double clampInterval(double ms) { return Math.max(MIN_INTERVAL_MS, Math.min(MAX_INTERVAL_MS, ms)); }
    private static long gapMs(Track t) { return Math.max(MIN_GAP_MS, (long) (GAP_INTERVALS * Math.max(t.intervalMs, t.nominalMs))); }

    /**
     * A same-time sample. For power it is a correction only under a known sign, when the value or
     * its direction changed; it redoes that one sample's energy, peaks and scale, and never moves
     * the reading's time or interval. An unknown sign corrects nothing. Other keys take a changed value.
     */
    private void correct(String key, double value, Track t) {
        if (key.equals(POWER_KEY)) {
            if (powerValues.isEmpty() || powerSamples.peekLast()[0] != t.updatedMs) return;
            double[] last = powerValues.peekLast();
            Direction now = signDirection(value);
            if (now == Direction.UNKNOWN || (value == last[0] && now.ordinal() == (int) last[1])) return;
            t.value = value;
            last[0] = value;
            last[1] = now.ordinal();
            rideEnergyWh -= lastSegmentWh;
            unconfirmedEnergyWh -= lastSegmentUnconfirmedWh;
            inferredDrawWh -= lastSegmentInferredWh;
            peakDrawW = peakDrawBeforeW; peakRegenW = peakRegenBeforeW; peakInferredRegenW = peakInferredRegenBeforeW;
            double drawW = scale.drawW, regenW = scale.regenW;
            scale.drawW = scaleDrawBeforeW; scale.regenW = scaleRegenBeforeW;
            applyPower(value, now, t.updatedMs, lastSegmentPreviousMs, lastSegmentPreviousW, lastSegmentPreviousDirection);
            scaleChanged |= scale.drawW != drawW || scale.regenW != regenW;
            return;
        }
        if (value == t.value) return;
        t.value = value;
        if (key.equals(SPEED_KEY)) {
            lastSpeedKmh = value;
            if (!speedValues.isEmpty() && speedSamples.peekLast()[0] == t.updatedMs) speedValues.peekLast()[0] = value;
        }
    }

    /** The live inference for one unsigned power reading, from what was measured up to its own time. */
    private RegenInference.Label inferenceLabel(double watts, long updatedMs) {
        Track voltage = tracks.get("voltage_v");
        double volts = voltage == null || voltage.updatedMs <= inferenceFloorMs || voltage.updatedMs < 0 || voltage.updatedMs > updatedMs ? Double.NaN : voltage.value;
        return inference.accept(new RegenInference.Sample(updatedMs, watts, volts, speedAtOrBefore(updatedMs), inferenceSegment));
    }

    /** The newest recent speed measured no later than a power reading (a refresh can bring a later one first), or NaN. */
    private double speedAtOrBefore(long updatedMs) {
        java.util.Iterator<long[]> times = speedSamples.descendingIterator();
        java.util.Iterator<double[]> values = speedValues.descendingIterator();
        while (times.hasNext()) {
            long at = times.next()[0];
            double kmh = values.next()[0];
            if (at <= updatedMs) return at <= inferenceFloorMs || updatedMs - at > INFERENCE_SPEED_MAX_AGE_MS ? Double.NaN : kmh;
        }
        return Double.NaN;
    }

    private void powerSample(double watts, long updatedMs, long previousMs, Track t) {
        Direction direction = signDirection(watts);
        // Decided once, from what's known now; a later sign or threshold never revisits it.
        if (direction == Direction.UNKNOWN && Math.abs(watts) >= inferredDrawThresholdW() && Math.abs(watts) <= PowerScale.DRAW_CAP_W)
            direction = Direction.DRAW_INFERRED;
        if (direction == Direction.UNKNOWN || direction == Direction.DRAW_INFERRED) {
            // Fed every unsigned reading, so its resting voltage and resistance keep learning; a strong one still stays draw.
            RegenInference.Label label = inferenceLabel(watts, updatedMs);
            if (direction == Direction.UNKNOWN && label == RegenInference.Label.REGEN) direction = Direction.REGEN_INFERRED;
        }
        boolean joined = !powerValues.isEmpty() && previousMs >= 0 && updatedMs - previousMs > 0 && updatedMs - previousMs <= gapMs(t);
        double previousW = powerValues.isEmpty() ? 0 : powerValues.peekLast()[0];
        Direction previousDirection = direction();
        append(powerSamples, powerValues, updatedMs, new double[]{watts, direction.ordinal()}, gapMs(t));
        peakDrawBeforeW = peakDrawW; peakRegenBeforeW = peakRegenW; peakInferredRegenBeforeW = peakInferredRegenW;
        scaleDrawBeforeW = scale.drawW; scaleRegenBeforeW = scale.regenW;
        lastSegmentPreviousW = previousW;
        lastSegmentPreviousDirection = previousDirection;
        applyPower(watts, direction, updatedMs, joined ? previousMs : -1, previousW, previousDirection);
    }
    /**
     * The inferred-draw threshold right now: 1,200 W, or 1.5 x the strongest confirmed regen this
     * ride when that's higher, so a rider who regenerates hard never has regen read as draw.
     */
    double inferredDrawThresholdW() { return Math.max(INFERRED_DRAW_MIN_W, INFERRED_DRAW_REGEN_FACTOR * peakRegenW); }

    /** A sample's watts as riding mode counts them: signed when confirmed, magnitude (as draw) otherwise. */
    private static double counted(double watts, Direction direction) { return direction.unsigned() ? Math.abs(watts) : watts; }
    /** A sample's watts as a screen shows them: inferred regen goes negative, the rest as counted. */
    private static double shown(double watts, Direction direction) { return direction == Direction.REGEN_INFERRED ? -Math.abs(watts) : counted(watts, direction); }

    /**
     * Energy since the previous sample (when joined), peaks and scale for one power sample. A
     * segment with an unknown end adds both ends' magnitudes, as draw, and counts as unconfirmed.
     * So does one between inferred draw and confirmed regen: the direction changed at a moment
     * nobody measured (and the regen may be stronger than the threshold the draw was inferred
     * under). A segment between inferred draw and inferred or confirmed draw counts as inferred
     * draw; both ends are positive, so it is never negative.
     */
    private void applyPower(double watts, Direction direction, long updatedMs, long previousMs, double previousW, Direction previousDirection) {
        lastSegmentPreviousMs = previousMs;
        // Inferred regen stays out of the energy, as an UNKNOWN reading would.
        Direction shownDirection = direction;
        direction = direction == Direction.REGEN_INFERRED ? Direction.UNKNOWN : direction;
        previousDirection = previousDirection == Direction.REGEN_INFERRED ? Direction.UNKNOWN : previousDirection;
        boolean anyInferred = direction == Direction.DRAW_INFERRED || previousDirection == Direction.DRAW_INFERRED;
        boolean unknown = direction == Direction.UNKNOWN || previousDirection == Direction.UNKNOWN
                || anyInferred && (direction == Direction.REGEN || previousDirection == Direction.REGEN);
        boolean inferred = !unknown && anyInferred;
        double average = unknown ? (Math.abs(previousW) + Math.abs(watts)) / 2 : (counted(previousW, previousDirection) + counted(watts, direction)) / 2;
        lastSegmentWh = previousMs < 0 ? 0 : average * (updatedMs - previousMs) / 3_600_000.0;
        lastSegmentUnconfirmedWh = unknown ? lastSegmentWh : 0;
        lastSegmentInferredWh = inferred ? lastSegmentWh : 0;
        rideEnergyWh += lastSegmentWh;
        unconfirmedEnergyWh += lastSegmentUnconfirmedWh;
        inferredDrawWh += lastSegmentInferredWh;
        // Peaks ignore the same decoding glitches the scale ignores. Inferred draw is draw here too.
        if (direction == Direction.REGEN && -watts <= PowerScale.REGEN_CAP_W) peakRegenW = Math.max(peakRegenW, -watts);
        else if (direction == Direction.DRAW && watts <= PowerScale.DRAW_CAP_W) peakDrawW = Math.max(peakDrawW, watts);
        else if (direction == Direction.DRAW_INFERRED && Math.abs(watts) <= PowerScale.DRAW_CAP_W) peakDrawW = Math.max(peakDrawW, Math.abs(watts));
        if (shownDirection == Direction.REGEN_INFERRED) peakInferredRegenW = Math.max(peakInferredRegenW, Math.min(PowerScale.REGEN_CAP_W, Math.abs(watts)));
        // An unknown or inferred-draw direction still sizes the draw scale: the bar shows its magnitude.
        scaleChanged |= scale.observe(watts, shownDirection.regen() ? Direction.REGEN : Direction.DRAW);
    }

    private static void append(ArrayDeque<long[]> times, ArrayDeque<double[]> values, long t, double[] v, long gapMs) {
        boolean gap = !times.isEmpty() && t - times.peekLast()[0] > gapMs;
        times.addLast(new long[]{t, gap ? 1 : 0});
        values.addLast(v);
        while (!times.isEmpty() && t - times.peekFirst()[0] > TRACE_KEEP_MS) { times.removeFirst(); values.removeFirst(); }
    }

    /** The latest reading of a key, with its interval and staleness, or null before the first. */
    Reading reading(String key, long nowMs) {
        Track t = tracks.get(key);
        if (t == null || t.updatedMs < 0) return null;
        return new Reading(t.value, t.updatedMs, Math.round(t.intervalMs), Math.max(0, nowMs - t.updatedMs), t.sourceCmd);
    }
    /** The measured interval of a key, or its nominal before any reading. */
    long intervalMs(String key) { Track t = tracks.get(key); return t == null ? nominal(key) : Math.round(t.intervalMs); }

    Speed speed(long nowMs) {
        Reading r = reading(SPEED_KEY, nowMs);
        if (r == null) return new Speed(null, null, false, true);
        boolean gone = r.ageMs > SPEED_GONE_MS;
        return new Speed(gone ? null : r.value, lastSpeedKmh, lastSpeedTenths, r.stale || gone);
    }

    /** A faster 0x71 speed newer than this many ms is no longer shown over the push (FastSpeedReads). */
    static final long FAST_SPEED_FRESH_MS = 1500;
    /** The faster reads' pace (FastSpeedReads.PERIOD_MS) before any gap is measured, and their opcode. */
    static final long FAST_NOMINAL_MS = 300;
    static final int FAST_SPEED_CMD = 0x71;
    /** Faster live readings (FastSpeedReads): the newest 0x71 speed and its time, for what riding mode shows only; -1 for none. */
    private double fastKmh = Double.NaN;
    private long fastMs = -1;
    private double fastIntervalMs = FAST_NOMINAL_MS;
    /** When this riding session opened (RidingSession): a faster speed that landed before it is never held as Max; -1 for no line. */
    private long openedMs = -1;
    /** The last speed shownSpeed() gave a value for: what "last 18.4" says once the speed is gone. Null before one. */
    private Double lastShownKmh;

    /**
     * The riding session opened at this time: a faster speed that landed before it (the session just closed) is never held
     * as Max, as FastSpeedReads.top keeps it out of the session's Max (review of #1015, F02). It may still show as the
     * current speed while fresh, as a push from then does (review of #1027, F06).
     */
    void opened(long openedMs) { this.openedMs = openedMs; }

    /**
     * The newest faster speed (BleController.fastSpeedKmh/fastSpeedMs), or null to drop it. It never enters a track: speed(),
     * the range estimate, efficiency, inference and the trace stay on the pushed speed; only shownSpeed() and
     * shownSpeedReading() use it.
     */
    void fastSpeed(Double kmh, long updatedMs) {
        if (kmh == null || !Double.isFinite(kmh) || updatedMs < 0) { fastKmh = Double.NaN; fastMs = -1; return; }
        if (updatedMs <= fastMs) return;
        if (fastMs >= 0 && updatedMs - fastMs <= 3 * FAST_NOMINAL_MS)
            fastIntervalMs = clampInterval(fastIntervalMs * (1 - EMA_ALPHA) + (updatedMs - fastMs) * EMA_ALPHA);
        fastKmh = kmh; fastMs = updatedMs;
    }
    /** True while a faster speed is recent: the push's reading then also glides at the faster pace. */
    private boolean fastActive(long nowMs) { return fastMs >= 0 && nowMs >= fastMs && nowMs - fastMs <= FAST_SPEED_FRESH_MS; }
    /** True when the faster speed is newer than the push and recent: it is the one shown. */
    private boolean fastShown(long nowMs) {
        Track t = tracks.get(SPEED_KEY);
        return fastActive(nowMs) && (t == null || t.updatedMs < fastMs);
    }

    /**
     * The speed riding mode shows: speed(), or a newer faster speed (in tenths, live) while Faster live readings runs. Once
     * the speed is gone, its last value is the last one this gave: the faster speed when that was still on screen (pushes
     * stalled while the answers went on, then the link went), else the latest push (review of #1019, F04).
     */
    Speed shownSpeed(long nowMs) {
        Speed shown = fastShown(nowMs) ? new Speed(fastKmh, fastKmh, true, false) : speed(nowMs);
        if (shown.kmh != null) lastShownKmh = shown.kmh;
        else if (lastShownKmh != null) return new Speed(null, lastShownKmh, shown.tenths, shown.stale);
        return shown;
    }
    /** The reading the speed gauge glides to (GaugeSmoother): reading(SPEED_KEY), or the newer faster one, at the faster pace. */
    Reading shownSpeedReading(long nowMs) {
        long interval = Math.round(fastIntervalMs);
        if (fastShown(nowMs)) return new Reading(fastKmh, fastMs, interval, Math.max(0, nowMs - fastMs), FAST_SPEED_CMD);
        Reading pushed = reading(SPEED_KEY, nowMs);
        if (pushed == null || !fastActive(nowMs)) return pushed;
        return new Reading(pushed.value, pushed.updatedMs, Math.min(pushed.intervalMs, interval), pushed.ageMs, pushed.sourceCmd);
    }

    /**
     * The speed riding mode's stillness gates judge (Lock and the other stopped controls showing, and a lock tap's wait for a
     * complete stop): the push's live speed, or a fresh faster speed (FAST_SPEED_FRESH_MS) above it, so either one saying
     * moving counts as moving. A faster 0 never makes a missing push a stop: null stays null. The 0x71 answers' moving
     * evidence (FastSpeedReads.movingKmh: any answer whose byte wasn't 0, shown or not, kept through a refused, dropped or
     * disagreeing read) raises it too while fresh: it only ever adds moving (review of b7251ffe, F06, F11).
     */
    static Double gateKmh(Double pushKmh, Double fastKmh, long fastMs, Double movingKmh, long movingMs, long nowMs) {
        Double kmh = pushKmh;
        if (fresh(fastKmh, fastMs, nowMs) && fastKmh > 0) kmh = kmh == null ? fastKmh : Math.max(kmh, fastKmh);
        if (kmh != null && fresh(movingKmh, movingMs, nowMs) && movingKmh > 0) kmh = Math.max(kmh, movingKmh);
        return kmh;
    }
    private static boolean fresh(Double kmh, long ms, long nowMs) {
        return kmh != null && Double.isFinite(kmh) && ms >= 0 && nowMs >= ms && nowMs - ms <= FAST_SPEED_FRESH_MS;
    }
    /** The highest faster speed Max has shown since the push it was shown over (shownPeakPushMs); NaN for none. */
    private double shownPeakKmh = Double.NaN;
    private long shownPeakPushMs = -1;
    /**
     * The Max riding mode shows: the session's (pushes, and faster speeds a later push agreed with: FastSpeedReads.top), or
     * the highest faster speed shown since the latest push when that is higher, so Max is never below the speed shown and
     * never goes down between pushes: a lower, zero or unsure answer after a new top keeps it (review of 90f90eb0, F10).
     * That peak is never kept past the next push: one that agrees put it into the session's Max (top), and one that
     * disagrees takes Max back to the session's (review of b7251ffe, F14). A faster speed under the session Max's moving
     * line (RidingSpeed.MOVING_KMH) is never held, as the session's Max never takes one (review of #1015, F03).
     */
    Double shownMaxKmh(Double sessionMaxKmh, long nowMs) {
        Track t = tracks.get(SPEED_KEY);
        long pushMs = t == null ? -1 : t.updatedMs;
        // No push yet on a rebuilt screen keeps the peak it was handed (heldMax): only a different push ends it.
        if (pushMs >= 0 && pushMs != shownPeakPushMs) { shownPeakKmh = Double.NaN; shownPeakPushMs = pushMs; }
        if (sessionMaxKmh == null) return null;
        if (fastShown(nowMs) && fastMs >= openedMs && fastKmh >= RidingSpeed.MOVING_KMH && !(fastKmh <= shownPeakKmh)) shownPeakKmh = fastKmh;
        return shownPeakKmh > sessionMaxKmh ? shownPeakKmh : sessionMaxKmh;
    }
    /**
     * What the session that replaces this one carries on with: the held peak (shownMaxKmh) and the push it was shown over,
     * and the last speed shown (shownSpeed's "last"), as {km/h, ms, km/h} with NaN for a part that's missing; null for none.
     */
    double[] heldMax() {
        if (!Double.isFinite(shownPeakKmh) && lastShownKmh == null) return null;
        return new double[]{shownPeakKmh, shownPeakPushMs, lastShownKmh == null ? Double.NaN : lastShownKmh};
    }
    /**
     * A recreated riding screen carries on with the held peak the last one had (heldMax), until a push other than the one it
     * was shown over (review of #1015, F01), and with its last speed shown (review of #1027, F04). Anything else (another
     * shape, under the moving line, a later time, a negative speed) is ignored, each part on its own.
     */
    void heldMax(double[] held, long nowMs) {
        if (held == null || held.length != 3) return;
        if (Double.isFinite(held[0]) && held[0] >= RidingSpeed.MOVING_KMH && held[1] <= nowMs) {
            shownPeakKmh = held[0];
            shownPeakPushMs = (long) held[1];
        }
        if (Double.isFinite(held[2]) && held[2] >= 0) lastShownKmh = held[2];
    }
    /**
     * Whether riding mode keeps looking for a newer faster speed between its once-a-second refreshes: only with Volt in front
     * and while the latest faster speed is fresh. A sample left unchanged that long means the reads have paused or stopped;
     * the next refresh that finds a newer one looks again.
     */
    static boolean watchFastSpeed(boolean resumed, long fastMs, long nowMs) {
        return resumed && fastMs >= 0 && nowMs >= fastMs && nowMs - fastMs <= FAST_SPEED_FRESH_MS;
    }

    /** A faster 0x72 power newer than this many ms is no longer shown over the push (FastPowerReads). */
    static final long FAST_POWER_FRESH_MS = 1500;
    /** The faster power's pace (FastPowerReads.PERIOD_MS) before any gap is measured, and its opcode. */
    static final long FAST_POWER_NOMINAL_MS = 350;
    static final int FAST_POWER_CMD = 0x72;
    /** Faster live power (FastPowerReads): the newest 0x72 power (W, regen negative) and its time, for what riding mode shows only. */
    private double fastW = Double.NaN;
    private long fastWMs = -1;
    private double fastPowerIntervalMs = FAST_POWER_NOMINAL_MS;

    /**
     * The newest faster power (BleController.fastPowerW/fastPowerMs), or null to drop it. It never enters a track: power(),
     * energy, peaks, the scale, inference and the trace stay on the push; only shownPower() and shownPowerReading() use it.
     */
    void fastPower(Double watts, long updatedMs) {
        if (watts == null || !Double.isFinite(watts) || updatedMs < 0) { fastW = Double.NaN; fastWMs = -1; return; }
        if (updatedMs <= fastWMs) return;
        if (fastWMs >= 0 && updatedMs - fastWMs <= 3 * FAST_POWER_NOMINAL_MS)
            fastPowerIntervalMs = clampInterval(fastPowerIntervalMs * (1 - EMA_ALPHA) + (updatedMs - fastWMs) * EMA_ALPHA);
        fastW = watts; fastWMs = updatedMs;
    }
    /**
     * True when the faster power is the one shown: recent, newer than the push's power, and read under a known sign
     * (PowerSign.signedNow). An unsigned current's direction is a judgement on the push's reading (inference), never made
     * here, so the push stays.
     */
    private boolean fastPowerShown(long nowMs) {
        Track t = tracks.get(POWER_KEY);
        return fastWMs >= 0 && nowMs >= fastWMs && nowMs - fastWMs <= FAST_POWER_FRESH_MS && t != null && t.updatedMs >= 0
                && t.updatedMs < fastWMs && signDirection(fastW) != Direction.UNKNOWN;
    }
    /** The power riding mode's readout and bar show: power(), or a newer faster power while Faster live readings runs. */
    Power shownPower(long nowMs) {
        if (!fastPowerShown(nowMs)) return power(nowMs);
        return new Power(fastW, fastW, signDirection(fastW), peakDrawW, peakRegenW, peakInferredRegenW);
    }
    /** The reading the power bar glides to: reading(POWER_KEY), or the newer faster one, at the faster pace. */
    Reading shownPowerReading(long nowMs) {
        Reading pushed = reading(POWER_KEY, nowMs);
        if (fastPowerShown(nowMs)) return new Reading(fastW, fastWMs, Math.round(fastPowerIntervalMs), Math.max(0, nowMs - fastWMs), FAST_POWER_CMD);
        return pushed;
    }

    private Direction signDirection(double watts) { return !sign.signedNow() ? Direction.UNKNOWN : watts < 0 ? Direction.REGEN : Direction.DRAW; }

    /**
     * The direction of the latest power reading, as stored when it was measured (or corrected).
     * A later sign never reinterprets it. UNKNOWN before any power or for an unsigned current
     * (PowerSign); DRAW_INFERRED for a strong reading that was unsigned.
     */
    Direction direction() {
        return powerValues.isEmpty() ? Direction.UNKNOWN : Direction.values()[(int) powerValues.peekLast()[1]];
    }
    /** The direction a new power reading would be read under (PowerSign.signedNow): UNKNOWN only for an unsigned current. */
    Direction signState() { return signDirection(0); }

    Power power(long nowMs) {
        Reading r = reading(POWER_KEY, nowMs);
        Direction direction = direction();
        Double watts = r == null || r.stale ? null : shown(r.value, direction);
        Double countedWatts = r == null || r.stale ? null : Double.valueOf(counted(r.value, direction));
        return new Power(watts, countedWatts, direction, peakDrawW, peakRegenW, peakInferredRegenW);
    }

    PowerScale scale() { return scale; }
    /** True once since the last call when the scale grew, so its owner saves it. Never while the readings are simulated. */
    boolean takeScaleChanged() { boolean changed = scaleChanged && !simulated; scaleChanged = false; return changed; }

    /**
     * Whether the readings come from the developer simulator; called before each feed. Simulation never changes the
     * real scooter's saved data: a scale grown by simulated readings shows on this screen but is never saved, and when
     * simulation starts or ends the scale goes back to the scooter's saved one, so a grown scale is never saved later.
     *
     * @param saved the scale saved for this scooter, read only when simulation starts or ends
     */
    void followSimulation(boolean simulating, java.util.function.Supplier<PowerScale> saved) {
        if (simulating == simulated) return;
        simulated = simulating;
        PowerScale real = saved.get();
        scale.drawW = scaleDrawBeforeW = real.drawW;
        scale.regenW = scaleRegenBeforeW = real.regenW;
        scaleChanged = false;
    }

    static Band band(double percent) { return percent < BATTERY_RED_BELOW ? Band.RED : percent < BATTERY_AMBER_BELOW ? Band.AMBER : Band.GREEN; }
    /** Battery band, or null before the first reading. */
    Band batteryBand(long nowMs) { Reading r = reading(BATTERY_KEY, nowMs); return r == null ? null : band(r.value); }

    /**
     * Net ride energy in Wh: signed where both ends of a stretch had a known direction, magnitude
     * (as draw) where either was unknown, and inferred draw counted as draw. unconfirmedEnergyWh()
     * is the magnitude part and inferredDrawWh() the inferred part, so a consumer can take the
     * confirmed net as rideEnergyWh() - unconfirmedEnergyWh() - inferredDrawWh(), or the known-or-
     * inferred net as rideEnergyWh() - unconfirmedEnergyWh().
     */
    double rideEnergyWh() { return rideEnergyWh; }
    /** The part of rideEnergyWh() integrated with an unknown direction: magnitude, never negative. Excludes inferred draw. */
    double unconfirmedEnergyWh() { return unconfirmedEnergyWh; }
    /** The part of rideEnergyWh() from stretches between inferred draw and inferred or confirmed draw: never negative. */
    double inferredDrawWh() { return inferredDrawWh; }

    /**
     * Wh per km over the last 30 s. Power and speed each hold their value until the next sample,
     * at most one gap allowance. Energy and distance are both integrated only where both signals
     * are held, and that shared time must cover 80 % of the window. The direction is confirmed
     * only when every power sample in that shared time was measured under a known sign; a sample
     * without one counts its magnitude, so an unconfirmed old sign never reads as a regen gain.
     * Known-or-inferred also accepts inferred-draw samples.
     */
    Efficiency efficiency(long nowMs) {
        long from = nowMs - EFFICIENCY_WINDOW_MS;
        Track pt = tracks.get(POWER_KEY), st = tracks.get(SPEED_KEY);
        if (pt == null || st == null) return new Efficiency(null, 0, false, false);
        List<double[]> power = held(powerSamples, powerValues, from, nowMs, gapMs(pt));
        List<double[]> speed = held(speedSamples, speedValues, from, nowMs, gapMs(st));
        double energy = 0, distance = 0, covered = 0;
        boolean confirmed = true, knownOrInferred = true;
        for (int i = 0, j = 0; i < power.size() && j < speed.size(); ) {
            double[] p = power.get(i), s = speed.get(j);
            double a = Math.max(p[0], s[0]), b = Math.min(p[1], s[1]);
            if (b > a) {
                Direction d = Direction.values()[(int) p[3]];
                energy += counted(p[2], d) * (b - a); distance += s[2] * (b - a); covered += b - a;
                confirmed &= !d.unsigned();
                knownOrInferred &= d.knownOrInferred();
            }
            if (p[1] <= s[1]) i++; else j++;
        }
        confirmed &= covered > 0;
        knownOrInferred &= covered > 0;
        double coverage = covered / EFFICIENCY_WINDOW_MS;
        double km = distance / 3_600_000.0, wh = energy / 3_600_000.0;
        if (coverage < EFFICIENCY_COVERAGE || km < EFFICIENCY_MIN_KM) return new Efficiency(null, coverage, confirmed, knownOrInferred);
        return new Efficiency(wh / km, coverage, confirmed, knownOrInferred);
    }

    /**
     * The held stretches of a sample-and-hold signal inside [from, to], oldest first, as
     * {start, end, value, extra}: extra is the sample's second field (the power direction) or -1.
     */
    private static List<double[]> held(ArrayDeque<long[]> times, ArrayDeque<double[]> values, long from, long to, long holdMs) {
        List<double[]> out = new ArrayList<>();
        Iterator<long[]> ti = times.iterator();
        Iterator<double[]> vi = values.iterator();
        long[] previous = null;
        double[] previousValue = null;
        while (true) {
            long[] next = ti.hasNext() ? ti.next() : null;
            double[] nextValue = next == null ? null : vi.next();
            if (previous != null) {
                long end = Math.min(next == null ? to : next[0], previous[0] + holdMs);
                long a = Math.max(from, previous[0]), b = Math.min(to, end);
                if (b > a) out.add(new double[]{a, b, previousValue[0], previousValue.length > 1 ? previousValue[1] : -1});
            }
            if (next == null) break;
            previous = next; previousValue = nextValue;
        }
        return out;
    }

    /** Speed (km/h) points for the trace, oldest first, within the window. */
    List<TracePoint> speedTrace(long nowMs, long windowMs) { return trace(speedSamples, speedValues, nowMs, windowMs); }
    /** Power (W) points for the trace: each signed only when its own sample's direction was confirmed (inferred draw is positive). */
    List<TracePoint> powerTrace(long nowMs, long windowMs) { return trace(powerSamples, powerValues, nowMs, windowMs); }
    private static List<TracePoint> trace(ArrayDeque<long[]> times, ArrayDeque<double[]> values, long nowMs, long windowMs) {
        List<TracePoint> out = new ArrayList<>();
        Iterator<double[]> vi = values.iterator();
        boolean first = true;
        for (long[] t : times) {
            double[] sample = vi.next();
            Direction d = sample.length > 1 ? Direction.values()[(int) sample[1]] : null;
            double v = d != null ? shown(sample[0], d) : sample[0];
            if (t[0] < nowMs - windowMs || t[0] > nowMs) continue;
            out.add(new TracePoint(t[0], v, !first && t[1] == 1, d == Direction.UNKNOWN, d == Direction.UNKNOWN || d == Direction.REGEN_INFERRED));
            first = false;
        }
        return out;
    }

    /** Recording time is separate from ride time (RidingSession): a rider may record only part of a ride (owner). */
    void setRecordingStart(Long startMs) { recordingStartMs = startMs; }
    Long recordingTimeMs(long nowMs) { return recordingStartMs == null ? null : Math.max(0, nowMs - recordingStartMs); }
}
