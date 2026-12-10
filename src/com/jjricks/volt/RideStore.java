package com.jjricks.volt;

import java.io.BufferedReader;
import java.io.BufferedWriter;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.InputStreamReader;
import java.io.OutputStream;
import java.io.OutputStreamWriter;
import java.io.Reader;
import java.io.Writer;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.text.SimpleDateFormat;
import java.util.ArrayList;
import java.util.Collections;
import java.util.Comparator;
import java.util.Date;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.TimeZone;
import java.util.UUID;

/**
 * Offline ride journal and conservative analysis. No Android or network dependency.
 * Every sample is a committed CSV frame: interrupted writes are ignored on recovery.
 * V/A must be from the same report and <=3 seconds old. Missing data is never zero.
 * UNCONFIRMED integrates absolute electrical throughput, not battery consumption.
 */
public final class RideStore {
    public static final int SCHEMA_VERSION = 1;
    public static final long MAX_SENSOR_AGE_MS = 3000;
    public static final long MAX_INTEGRATION_INTERVAL_MS = 3000;
    public static final double KM_PER_MILE = 1.609344;
    public static final int MAX_TREND_POINTS = 600;
    public static final double MIN_EFFICIENCY_DISTANCE_KM = 0.2;
    public static final double MIN_EFFICIENCY_COVERAGE = 0.8;
    /** STOP details token for a ride Volt ended after a parked Bluetooth loss. An empty value means
     *  the rider stopped it; Volt 1.3.1 and earlier ignore the column, so old builds still load it. */
    public static final String STOP_AUTO_PARKED = "AUTO_PARKED_DISCONNECT";
    /** STOP details token for a ride Volt ended after the scooter went quiet (switched off or out of
     *  range) or the phone's Bluetooth stayed off. The journal stores it with parameters:
     *  {@code AUTO_QUIET_DISCONNECT;last=<monotonic ms of the last real reading, -1 none>;code=<native
     *  disconnect code, -1 unknown>} and {@code ;phone_bt=off} when the phone's Bluetooth was off.
     *  Older builds read it as a rider's stop and ignore the parameters. */
    public static final String STOP_AUTO_QUIET = "AUTO_QUIET_DISCONNECT";
    /** STOP details token for a ride Volt ended because the connected scooter showed no motion for
     *  {@link RideAutoStopPolicy#NO_MOTION_MS} (rule 3). It takes no parameters: the shown end, the last
     *  motion, comes from the journal's own samples. Older builds read it as a rider's stop. */
    public static final String STOP_AUTO_NO_MOTION = "automatic_no_motion";
    /** STOP details token for a ride Volt ended because its scooter started charging (RideChargeRule). No
     *  parameters. Older builds read it as a rider's stop. */
    public static final String STOP_CHARGING = "automatic_charging";
    /**
     * A ride shorter than this (by its summary's distance) is not kept when the service stops it ({@link #stop(long,
     * long, String, boolean)}): 0.01 mi (owner, Nov 24 2026: "Any recording under 0.01 mi or under 20 seconds [should] be
     * discarded, I'm getting a lot of accidental incidental ones cluttering my archive").
     */
    public static final double MIN_KEEP_KM = 0.01 * KM_PER_MILE;
    /**
     * app_settings: the space-separated ids of discarded rides (kept) whose phone files are still to be removed: they are
     * removed once the phone recorder has finished writing them, and a service start finishes any a process death left.
     * Belongs to this phone; BackupRegistry leaves it out.
     */
    public static final String DISCARD_PENDING_KEY = "ride_discard_pending";
    /** A ride shorter than this is not kept either (see {@link #kept} for which duration). */
    public static final long MIN_KEEP_MS = 20_000;
    /**
     * A hold for emulator validations only, like EndlessMotion's: their synthetic rides last seconds, and most of them
     * check what a saved ride does. False in the app, always: nothing in the app sets it and it has no setter; the
     * validations' shared base class (android-tests/ValidationInstrumentation) sets it by reflection in the test
     * process, and a validation that checks the keep rule turns it off again.
     */
    private static volatile boolean keepsShortForValidation;
    /** Whether the service's stops discard a ride that is not {@link #kept} (true outside validations). */
    static boolean discardsShort() { return !keepsShortForValidation; }
    private static final int MAX_STOP_DETAILS = 80;
    private static final int MAX_METRICS = 160;
    private static final String HEADER = "schema_version,event,recorded_utc,wall_ms,monotonic_ms,frame,key,numeric,text,unit,source_command,sensor_updated_monotonic_ms,sensor_age_ms,current_direction,details\n";

    public enum CurrentDirection { UNCONFIRMED, POSITIVE_IS_DRAW, NEGATIVE_IS_DRAW }
    /** Full detail must either fit in memory or fail explicitly, never silently thin data. */
    public static final class DetailMemoryException extends RuntimeException { DetailMemoryException() { super("Not enough memory to load all ride samples"); } }
    static void checkDetailMemory() {
        Runtime runtime = Runtime.getRuntime();
        long headroom = runtime.maxMemory() - (runtime.totalMemory() - runtime.freeMemory());
        long reserve = Math.min(32L * 1024 * 1024, runtime.maxMemory() / 8);
        if (headroom < reserve) throw new DetailMemoryException();
    }

    public static final class Sample {
        public final Double number;
        public final String text, unit;
        public final int sourceCmd;
        public final long updatedMonoMs;
        public Sample(Double number, String text, String unit, int sourceCmd, long updatedMonoMs) {
            this.number = finite(number) ? number : null;
            this.text = trim(text, 4096);
            this.unit = trim(unit, 80);
            this.sourceCmd = sourceCmd;
            this.updatedMonoMs = updatedMonoMs;
        }
        public Sample(double number, long updatedMonoMs) {
            this(number, null, null, -1, updatedMonoMs);
        }
    }

    /*
     * FAST rows (2.0.9, docs/recording-reference.md): the faster readings riding mode shows (FastSpeedReads' 0x71 speed,
     * FastPowerReads' 0x72 voltage and current), each kept only once the scooter's next push confirmed it. They use the
     * journal's 15 columns and header unchanged and sit right after a frame's COMMIT (written just after the frame, in a
     * write of their own: sample()), so every older reader (Android 2.0.8 and earlier, today's iPhone) skips them as an
     * unknown event without dropping a frame:
     *   1,FAST,<utc>,<wall>,<mono landed>,<frame k>,speed_kmh|voltage_v|current_a,<value>,,km/h|V|A,113|114,<mono landed>,,,asked=<mono>
     * A reader counts one only when it follows frame k's COMMIT with nothing but FAST rows between, landed at most
     * FAST_MAX_AGE_MS before frame k and no earlier than the first frame of k's segment, and its value is in range
     * (Accumulator.fast). Voltage and current with the same clocks are one pair: one power value.
     */
    static final String FAST_ROW = "FAST";
    static final int FAST_SPEED_COMMAND = 0x71, FAST_POWER_COMMAND = 0x72;
    /** The oldest a FAST row may be against the frame it follows. */
    static final long FAST_MAX_AGE_MS = 5000;
    /** At most this many readings follow one frame (the recorder's own cap is 5 a second per kind). */
    static final int MAX_FAST_PER_FRAME = 50;

    /** One push-confirmed fast reading for {@link #sample(long, long, Map, List)}: a speed, or a voltage and current pair. */
    public static final class Fast {
        final boolean speed;
        final double first, second;
        /** When the answer landed and when it was asked (the journal's monotonic clock; asked -1 for unknown). */
        public final long landedMonoMs, askedMonoMs;
        private Fast(boolean speed, double first, double second, long landed, long asked) {
            this.speed = speed; this.first = first; this.second = second; landedMonoMs = landed; askedMonoMs = asked;
        }
        public static Fast speed(double kmh, long landedMonoMs, long askedMonoMs) { return new Fast(true, kmh, Double.NaN, landedMonoMs, askedMonoMs); }
        public static Fast power(double volts, double amps, long landedMonoMs, long askedMonoMs) { return new Fast(false, volts, amps, landedMonoMs, askedMonoMs); }
        public boolean isSpeed() { return speed; }
        public double speedKmh() { return speed ? first : Double.NaN; }
        public double voltageV() { return speed ? Double.NaN : first; }
        public double currentA() { return speed ? Double.NaN : second; }
        /** The value is one a reader counts (fastSpeed, fastVoltage, fastCurrent). */
        boolean inRange() { return speed ? fastSpeed(first) : fastVoltage(first) && fastCurrent(second); }
    }
    static boolean fastSpeed(double kmh) { return Double.isFinite(kmh) && kmh >= 0 && kmh <= 200; }
    static boolean fastVoltage(double volts) { return Double.isFinite(volts) && volts > 0 && volts <= 200; }
    static boolean fastCurrent(double amps) { return Double.isFinite(amps) && Math.abs(amps) <= 500; }

    /** A line of FAST samples on the ride's chart clock (elapsed ms), in journal order; for the expanded chart. */
    public static final class FastLine {
        private long[] elapsed = new long[16];
        private float[] value = new float[16];
        private int[] segment = new int[16], frame = new int[16];
        private int size;
        public int size() { return size; }
        public long elapsedMs(int i) { return elapsed[i]; }
        public float value(int i) { return value[i]; }
        public int segment(int i) { return segment[i]; }
        /** The index in {@link Detail#points} of the frame this sample followed. */
        public int frame(int i) { return frame[i]; }
        void add(long at, double v, int seg, int point) {
            if (size == elapsed.length) {
                int grown = size * 2;
                elapsed = java.util.Arrays.copyOf(elapsed, grown); value = java.util.Arrays.copyOf(value, grown);
                segment = java.util.Arrays.copyOf(segment, grown); frame = java.util.Arrays.copyOf(frame, grown);
            }
            elapsed[size] = at; value[size] = (float) v; segment[size] = seg; frame[size] = point; size++;
        }
    }
    /** A growable long array (Detail's reading clocks). */
    private static final class Longs {
        long[] values = new long[64]; int size;
        void add(long v) { if (size == values.length) values = java.util.Arrays.copyOf(values, size * 2); values[size++] = v; }
        long[] toArray() { return java.util.Arrays.copyOf(values, size); }
    }
    /**
     * A finished ride's full detail for the expanded chart ({@link RideStore#fullDetail}): every frame's point, when each
     * point's speed and voltage/power reading was taken (its push's sensor clock, Long.MIN_VALUE for none), and the FAST
     * samples per line. A ride without FAST rows has empty lines and charts exactly as {@link RideStore#fullTrend}'s points.
     */
    public static final class Detail {
        public final List<Point> points;
        final long[] speedReadMono, electricalReadMono;
        public final FastLine speed, voltage, power;
        private Detail(Accumulator a) {
            points = Collections.unmodifiableList(a.points);
            speedReadMono = a.speedReads.toArray(); electricalReadMono = a.electricalReads.toArray();
            speed = a.fastSpeedLine; voltage = a.fastVoltageLine; power = a.fastPowerLine;
        }
        /** The sensor clock of point i's speed (speed true) or voltage and power reading, Long.MIN_VALUE for none. */
        public long readMono(int i, boolean speed) { return (speed ? speedReadMono : electricalReadMono)[i]; }
    }

    public static final class Point {
        public final long wallMs, monotonicMs, elapsedMs;
        public final int segment;
        /** Journal-derived cumulative coverage at this point, excluding later partial readings. */
        final long speedCoverageMs;
        public final Double voltageV, powerW, speedKmh, batteryPercent, odometerKm, chargingState;
        /**
         * The battery's temperature in °C (the journal's temperature_c, fresh and in range as the summary's minimum and
         * maximum take it), or null. A replay carries it; the saved index's preview doesn't (its layout is shared with
         * the iPhone): trendWithTemperatures() replays such a ride on a worker (missingTemperature).
         */
        public final Double temperatureC;
        /**
         * The live readings (LIVE_* bits) missing on points a preview thinned away just before this one (#969 round 3):
         * the live line breaks here as it would have there (RideChartData.live; keepThinned). In memory only: the saved
         * index keeps none, and a point that kept every one is 0.
         */
        final int thinnedMissing;
        static final int LIVE_VOLTAGE = 1, LIVE_POWER = 2, LIVE_SPEED = 4, LIVE_BATTERY = 8;
        private Point(long wallMs, long monotonicMs, long elapsedMs, int segment, Double voltageV, Double powerW,
                Double speedKmh, Double batteryPercent, Double odometerKm, Double chargingState, long speedCoverageMs) {
            this(wallMs, monotonicMs, elapsedMs, segment, voltageV, powerW, speedKmh, batteryPercent, odometerKm, chargingState,
                    speedCoverageMs, null);
        }
        private Point(long wallMs, long monotonicMs, long elapsedMs, int segment, Double voltageV, Double powerW,
                Double speedKmh, Double batteryPercent, Double odometerKm, Double chargingState, long speedCoverageMs,
                Double temperatureC) {
            this(wallMs, monotonicMs, elapsedMs, segment, voltageV, powerW, speedKmh, batteryPercent, odometerKm, chargingState,
                    speedCoverageMs, temperatureC, 0);
        }
        private Point(long wallMs, long monotonicMs, long elapsedMs, int segment, Double voltageV, Double powerW,
                Double speedKmh, Double batteryPercent, Double odometerKm, Double chargingState, long speedCoverageMs,
                Double temperatureC, int thinnedMissing) {
            this.wallMs = wallMs; this.monotonicMs = monotonicMs; this.elapsedMs = elapsedMs; this.segment = segment;
            this.voltageV = voltageV; this.powerW = powerW; this.speedKmh = speedKmh;
            this.batteryPercent = batteryPercent; this.odometerKm = odometerKm; this.chargingState = chargingState;
            this.speedCoverageMs = speedCoverageMs; this.temperatureC = temperatureC; this.thinnedMissing = thinnedMissing;
        }
        /** The LIVE_* bit of a live chart key (RideChartData.live's: power for anything else). */
        static int liveBit(String key) {
            return "voltage_v".equals(key) ? LIVE_VOLTAGE : "speed_kmh".equals(key) ? LIVE_SPEED
                    : "battery_percent".equals(key) ? LIVE_BATTERY : LIVE_POWER;
        }
        /** True when a point thinned away just before this one was missing key's live reading. */
        boolean missedBefore(String key) { return (thinnedMissing & liveBit(key)) != 0; }
        /** The live readings this point misses (null or not finite), with those its thinned-away neighbours missed. */
        int missingLive() {
            return thinnedMissing | (absent(voltageV) ? LIVE_VOLTAGE : 0) | (absent(powerW) ? LIVE_POWER : 0)
                    | (absent(speedKmh) ? LIVE_SPEED : 0) | (absent(batteryPercent) ? LIVE_BATTERY : 0);
        }
        private static boolean absent(Double value) { return value == null || !Double.isFinite(value); }
        /** This point, also missing missing's readings before it, with temperature as its battery temperature. */
        Point thinned(int missing, Double temperature) {
            return new Point(wallMs, monotonicMs, elapsedMs, segment, voltageV, powerW, speedKmh, batteryPercent, odometerKm,
                    chargingState, speedCoverageMs, temperature, thinnedMissing | missing);
        }
        public Map<String, Object> fields() {
            LinkedHashMap<String, Object> result = new LinkedHashMap<String, Object>();
            result.put("wallMs", wallMs); result.put("monotonicMs", monotonicMs); result.put("elapsedMs", elapsedMs); result.put("segment", segment);
            result.put("voltageV", voltageV); result.put("powerW", powerW);
            result.put("speedKmh", speedKmh); result.put("batteryPercent", batteryPercent);
            result.put("odometerKm", odometerKm); return Collections.unmodifiableMap(result);
        }
        public String toJson() { return json(fields()); }
    }

    /** Immutable, unit-explicit values; JSON null means insufficient evidence. */
    /**
     * One stretch of a warning code the scooter reported during a ride (the home report's byte 0, Telemetry's
     * warning_code; riding mode's "Scooter code N" chip). Derived from the journal's own warning_code readings, so every
     * ride recorded since that reading existed has them, and no new rows are written. Volt doesn't know what the numbers mean.
     */
    public static final class WarningCode {
        /** The number the scooter sent, 1 to 255. */
        public final int code;
        /** When the first reading of it was taken (wall clock). */
        public final long startWallMs;
        /**
         * Until the first reading of another value (0 or another code); after a link gap, a reboot or a recovered
         * recording, until Volt last saw it (at most MAX_SENSOR_AGE_MS past its last reading); when its readings go stale
         * (older than MAX_SENSOR_AGE_MS) while the link stays, until its last fresh reading. With {@link #toEnd}, from
         * the first to the last reading of it.
         */
        public final long durationMs;
        /** It was still showing when the recording stopped (or, for a recording in progress, it is showing now). */
        public final boolean toEnd;
        WarningCode(int code, long startWallMs, long durationMs, boolean toEnd) {
            this.code = code; this.startWallMs = startWallMs; this.durationMs = Math.max(0, durationMs); this.toEnd = toEnd;
        }
    }
    /** The journal's warning code reading (Telemetry); 0 is no warning. */
    static final String WARNING_KEY = "warning_code";
    /** A code that clears and comes back sooner than this is one occurrence (a flicker), not two. */
    static final long WARNING_MERGE_MS = 1000;
    /** At most this many occurrences are kept per ride; the rest are only counted (Summary.warningCodesOmitted). */
    static final int MAX_WARNING_CODES = 100;

    public static final class Summary {
        public final String id, scooterId, label, notes, currentDirection, energyInterpretation;
        /** START record clocks; with the scooter they identify a recording across UUIDs. */
        public final long startMonotonicMs;
        public final long startWallMs, endWallMs, elapsedMs, electricalCoverageMs,
                skippedElectricalMs, speedCoverageMs, movingMs, stationaryMs;
        public final long sampleCount, gapCount, clockDiscontinuities, directionChanges;
        public final boolean active, recovered, odometerReset, directionConfirmed;
        public final Double startBatteryPercent, endBatteryPercent, batteryDropPercent,
                startVoltageV, minimumVoltageV, maximumVoltageV, observedVoltageDropV,
                minimumTemperatureC, maximumTemperatureC, startOdometerKm, endOdometerKm,
                distanceKm, distanceMiles, speedIntegratedDistanceKm, averageSpeedKmh,
                movingAverageSpeedKmh, maximumSpeedKmh, averageAbsolutePowerW,
                peakAbsolutePowerW, maximumAbsoluteCurrentA, measuredThroughputWh,
                drawWh, regeneratedWh, returnedWh, netConsumptionWh, throughputWhPerKm,
                throughputWhPerMile, netWhPerKm, netWhPerMile;
        public final double electricalCoverage, speedCoverage;
        public final long confirmedDirectionCoverageMs, unconfirmedDirectionCoverageMs;
        /**
         * For a ride whose current is unsigned (PowerSign), the energy as a magnitude, drawn the
         * whole ride and with no regen ever measured; null otherwise. Not a confirmed Draw (the
         * summary's drawWh and netConsumptionWh are null then), but what learned range can still use.
         */
        final Double unsignedDrawWh;
        /** True for a ride whose current has no direction at all: its regen can only be inferred. */
        boolean unsignedCurrent() { return unsignedDrawWh != null; }
        public final long movingElectricalCoverageMs, stationaryElectricalCoverageMs,
                unknownMotionElectricalCoverageMs;
        public final Double movingThroughputWh, stationaryThroughputWh, unknownMotionThroughputWh;
        public final String efficiencyStatus;
        /** Null while recording; "" for a rider's stop (and every older journal); otherwise a STOP token. */
        public final String stopReason;
        public final boolean automaticStop;
        /**
         * Volt ended it for no motion while connected ({@link RideStore#STOP_AUTO_NO_MOTION}). Kept apart
         * from {@link #automaticStop}, which means an end after a Bluetooth loss (the parked and quiet
         * rules); a screen showing any automatic end checks both. The analysis JSON names it by its token.
         */
        public final boolean noMotionStop;
        /** Volt ended it because its scooter started charging ({@link RideStore#STOP_CHARGING}); not an {@link #automaticStop}. */
        public final boolean chargingStop;
        /** A went-quiet stop whose scooter was switched off while still answering (switchedOffStopReason): ends at its last movement. */
        public final boolean stopSwitchedOff;
        /** The shown end is the ride's last movement (a no-motion or switched-off stop with motion recorded). */
        public final boolean stopEndsAtMotion;
        /**
         * What a rider sees as the end. For an automatic stop it is the last real reading (any fresh
         * scooter value), so the silent link, gap and wait after it never count; otherwise, and when
         * the ride has no reading, it equals {@link #endWallMs}, {@link #elapsedMs} and
         * {@link #gapCount}. Integrity checks and exports keep using the raw values.
         */
        public final long shownEndWallMs, shownElapsedMs, shownGapCount;
        /** Parameters of an {@link RideStore#STOP_AUTO_QUIET} stop: -1 when absent or unreadable. */
        public final long stopLastReadingMonotonicMs;
        public final int stopDisconnectCode;
        public final boolean stopPhoneBluetoothOff;
        /**
         * The warning codes the scooter reported, in time order (WarningCode); empty for a ride without any. Null when
         * this summary came from the saved index, which keeps none: {@link RideStore#withWarningCodes} replays it.
         */
        public final List<WarningCode> warningCodes;
        /** Occurrences past MAX_WARNING_CODES, counted but not listed (0 when warningCodes is null). */
        public final long warningCodesOmitted;
        private Summary(Accumulator a) {
            id = a.id; scooterId = a.scooterId; label = a.label; notes = a.notes;
            warningCodes = a.warningsKnown ? a.warningCodes() : null;
            warningCodesOmitted = !a.warningsKnown ? 0 : a.warningsOmitted + (a.warningCode != 0 && a.warnings.size() >= MAX_WARNING_CODES ? 1 : 0);
            currentDirection = a.direction.name(); startWallMs = a.startWall; startMonotonicMs = a.startMono;
            endWallMs = a.lastWall; elapsedMs = a.elapsed;
            electricalCoverageMs = a.electricalMs;
            skippedElectricalMs = Math.max(0, a.elapsed - a.electricalMs);
            speedCoverageMs = a.speedMs; movingMs = a.movingMs;
            stationaryMs = a.stationaryMs; sampleCount = a.samples;
            gapCount = a.gaps; clockDiscontinuities = a.clockDiscontinuities; directionChanges = a.directionChanges;
            active = !a.stopped; recovered = a.recovered; odometerReset = a.odometerReset;
            String details = a.stopped ? a.stopReason : null;
            boolean quiet = isQuietStop(details);
            Map<String, String> params = quiet ? stopParameters(details) : Collections.<String, String>emptyMap();
            stopReason = quiet ? STOP_AUTO_QUIET : details;
            noMotionStop = STOP_AUTO_NO_MOTION.equals(stopReason);
            chargingStop = STOP_CHARGING.equals(stopReason);
            automaticStop = quiet || STOP_AUTO_PARKED.equals(stopReason);
            long last = parseLong(params.get("last"), -1);
            stopLastReadingMonotonicMs = last < -1 ? -1 : last;
            stopDisconnectCode = disconnectCode(params);
            stopPhoneBluetoothOff = "off".equals(params.get("phone_bt"));
            stopSwitchedOff = quiet && stopDisconnectCode == SWITCHED_OFF_CODE;
            boolean trim = (automaticStop || noMotionStop) && a.readingElapsed >= 0 && a.readingElapsed <= a.elapsed;
            // A no-motion stop ends at its last motion, so the ten idle minutes never count; with no motion at all, as other automatic stops.
            // So does a switched-off scooter's: its answered polls kept the readings going after the switch-off.
            boolean still = (noMotionStop || stopSwitchedOff) && a.motionElapsed >= 0 && a.motionElapsed <= a.elapsed;
            stopEndsAtMotion = still;
            shownEndWallMs = still ? a.motionWall : trim ? a.readingWall : a.lastWall;
            shownElapsedMs = still ? a.motionElapsed : trim ? a.readingElapsed : a.elapsed;
            shownGapCount = still ? a.motionGaps : trim ? a.readingGaps : a.gaps;
            // An unsigned current (PowerSign) has no measured direction, whatever convention the ride was recorded under.
            // Time recorded while the sign state wasn't 0 or 1, and never settled by a 0 or 1 (see Accumulator.heldMs):
            // the whole-ride rule decides it. A negative current means a real sign bit; otherwise it is unsigned.
            boolean signedHeld = a.currentSign.signedRide();
            confirmedDirectionCoverageMs = a.confirmedMs + (signedHeld ? a.heldMs : 0);
            unconfirmedDirectionCoverageMs = a.unconfirmedMs + (signedHeld ? 0 : a.heldMs);
            movingElectricalCoverageMs = a.movingElectricalMs;
            stationaryElectricalCoverageMs = a.stationaryElectricalMs;
            unknownMotionElectricalCoverageMs = a.unknownMotionElectricalMs;
            movingThroughputWh = a.movingElectricalMs == 0 ? null : a.movingThroughputWh;
            stationaryThroughputWh = a.stationaryElectricalMs == 0 ? null : a.stationaryThroughputWh;
            unknownMotionThroughputWh = a.unknownMotionElectricalMs == 0 ? null : a.unknownMotionThroughputWh;
            directionConfirmed = confirmedDirectionCoverageMs > 0 && unconfirmedDirectionCoverageMs == 0;
            unsignedDrawWh = !signedHeld && a.heldMs > 0 && a.unconfirmedMs == 0 ? a.heldDrawWh - a.heldRegeneratedWh : null;
            startBatteryPercent = a.startSoc; endBatteryPercent = a.endSoc;
            batteryDropPercent = subtract(a.startSoc, a.endSoc);
            startVoltageV = a.startVoltage; minimumVoltageV = a.minVoltage;
            maximumVoltageV = a.maxVoltage;
            Double voltageDrop = subtract(a.startVoltage, a.minVoltage);
            observedVoltageDropV = voltageDrop == null ? null : Math.max(0, voltageDrop);
            minimumTemperatureC = a.minTemperature; maximumTemperatureC = a.maxTemperature;
            startOdometerKm = a.startOdo; endOdometerKm = a.endOdo;
            Double odoDelta = subtract(a.endOdo, a.startOdo);
            distanceKm = !a.odometerReset && odoDelta != null && odoDelta >= 0 ? odoDelta : null;
            distanceMiles = distanceKm == null ? null : distanceKm / KM_PER_MILE;
            speedIntegratedDistanceKm = a.speedMs == 0 ? null : a.speedDistance;
            averageSpeedKmh = a.speedMs == 0 ? null : a.speedDistance * 3600000 / a.speedMs;
            movingAverageSpeedKmh = a.movingMs == 0 ? null : a.movingDistance * 3600000 / a.movingMs;
            maximumSpeedKmh = a.maxSpeed;
            averageAbsolutePowerW = a.electricalMs == 0 ? null : a.throughputWh * 3600000 / a.electricalMs;
            peakAbsolutePowerW = a.peakPower; maximumAbsoluteCurrentA = a.maxCurrent;
            measuredThroughputWh = a.electricalMs == 0 ? null : a.throughputWh;
            double confirmedDrawWh = a.drawWh + (signedHeld ? a.heldDrawWh : 0), confirmedRegenWh = a.regeneratedWh + (signedHeld ? a.heldRegeneratedWh : 0);
            drawWh = confirmedDirectionCoverageMs == 0 ? null : confirmedDrawWh;
            regeneratedWh = confirmedDirectionCoverageMs == 0 ? null : confirmedRegenWh;
            returnedWh = regeneratedWh;
            netConsumptionWh = directionConfirmed ? confirmedDrawWh - confirmedRegenWh : null;
            energyInterpretation = !directionConfirmed
                    ? "Absolute measured electrical throughput. Current direction is not confirmed for the full recording."
                    : "Configured current direction. Battery input can include charger input; it is not proof of regenerative braking.";
            electricalCoverage = a.elapsed == 0 ? 0 : Math.min(1, a.electricalMs / (double) a.elapsed);
            speedCoverage = a.elapsed == 0 ? 0 : Math.min(1, a.speedMs / (double) a.elapsed);
            boolean adequateDistance = distanceKm != null && distanceKm + 1e-9 >= MIN_EFFICIENCY_DISTANCE_KM;
            boolean adequateCoverage = electricalCoverage >= MIN_EFFICIENCY_COVERAGE;
            throughputWhPerKm = adequateDistance && adequateCoverage && measuredThroughputWh != null
                    ? measuredThroughputWh / distanceKm : null;
            throughputWhPerMile = throughputWhPerKm == null ? null : throughputWhPerKm * KM_PER_MILE;
            netWhPerKm = adequateDistance && adequateCoverage && netConsumptionWh != null
                    ? netConsumptionWh / distanceKm : null;
            netWhPerMile = netWhPerKm == null ? null : netWhPerKm * KM_PER_MILE;
            efficiencyStatus = odometerReset ? "Odometer changed backwards; distance unavailable"
                    : !adequateDistance ? "Record at least 0.2 km of odometer distance"
                    : !adequateCoverage ? "Electrical coverage below 80%; efficiency unavailable"
                    : !directionConfirmed ? "Measured throughput per distance; current direction unconfirmed"
                    : "Measured net energy per distance; coverage is reported separately";
        }
        public Map<String, Object> fields() {
            LinkedHashMap<String, Object> m = new LinkedHashMap<String, Object>();
            m.put("schemaVersion", SCHEMA_VERSION);
            m.put("id", id); m.put("scooterId", scooterId); m.put("label", label); m.put("notes", notes);
            m.put("currentDirection", currentDirection); m.put("directionConfirmed", directionConfirmed);
            m.put("active", active); m.put("recovered", recovered); m.put("odometerReset", odometerReset);
            m.put("startWallMs", startWallMs); m.put("endWallMs", endWallMs); m.put("elapsedMs", elapsedMs);
            m.put("sampleCount", sampleCount); m.put("gapCount", gapCount); m.put("directionChanges", directionChanges);
            m.put("clockDiscontinuities", clockDiscontinuities);
            m.put("electricalCoverageMs", electricalCoverageMs); m.put("skippedElectricalMs", skippedElectricalMs);
            m.put("electricalCoverage", electricalCoverage); m.put("speedCoverageMs", speedCoverageMs);
            m.put("speedCoverage", speedCoverage); m.put("movingMs", movingMs); m.put("stationaryMs", stationaryMs);
            m.put("confirmedDirectionCoverageMs", confirmedDirectionCoverageMs);
            m.put("unconfirmedDirectionCoverageMs", unconfirmedDirectionCoverageMs);
            m.put("movingElectricalCoverageMs", movingElectricalCoverageMs);
            m.put("stationaryElectricalCoverageMs", stationaryElectricalCoverageMs);
            m.put("unknownMotionElectricalCoverageMs", unknownMotionElectricalCoverageMs);
            m.put("movingThroughputWh", movingThroughputWh);
            m.put("stationaryThroughputWh", stationaryThroughputWh);
            m.put("unknownMotionThroughputWh", unknownMotionThroughputWh);
            m.put("startBatteryPercent", startBatteryPercent); m.put("endBatteryPercent", endBatteryPercent);
            m.put("batteryDropPercent", batteryDropPercent); m.put("startVoltageV", startVoltageV);
            m.put("minimumVoltageV", minimumVoltageV); m.put("maximumVoltageV", maximumVoltageV);
            m.put("observedVoltageDropV", observedVoltageDropV);
            m.put("minimumTemperatureC", minimumTemperatureC); m.put("maximumTemperatureC", maximumTemperatureC);
            m.put("startOdometerKm", startOdometerKm); m.put("endOdometerKm", endOdometerKm);
            m.put("distanceKm", distanceKm); m.put("distanceMiles", distanceMiles);
            m.put("speedIntegratedDistanceKm", speedIntegratedDistanceKm);
            m.put("averageSpeedKmh", averageSpeedKmh); m.put("movingAverageSpeedKmh", movingAverageSpeedKmh);
            m.put("maximumSpeedKmh", maximumSpeedKmh); m.put("averageAbsolutePowerW", averageAbsolutePowerW);
            m.put("peakAbsolutePowerW", peakAbsolutePowerW); m.put("maximumAbsoluteCurrentA", maximumAbsoluteCurrentA);
            m.put("measuredThroughputWh", measuredThroughputWh); m.put("drawWh", drawWh);
            m.put("regeneratedWh", regeneratedWh); m.put("netConsumptionWh", netConsumptionWh);
            m.put("returnedWh", returnedWh); m.put("energyInterpretation", energyInterpretation);
            m.put("throughputWhPerKm", throughputWhPerKm); m.put("throughputWhPerMile", throughputWhPerMile);
            m.put("netWhPerKm", netWhPerKm); m.put("netWhPerMile", netWhPerMile);
            m.put("efficiencyStatus", efficiencyStatus);
            m.put("stopReason", stopReason == null ? null : STOP_AUTO_QUIET.equals(stopReason) ? "automatic_quiet_disconnect"
                    : automaticStop ? "automatic_parked_disconnect" : stopReason.isEmpty() ? "rider" : stopReason);
            m.put("shownEndWallMs", shownEndWallMs); m.put("shownElapsedMs", shownElapsedMs);
            return Collections.unmodifiableMap(m);
        }
        public String toJson() { return json(fields()); }
        /** Whether Volt ended it by itself (parked, went quiet, no motion or charging) rather than the rider. */
        public boolean endedByItself() { return automaticStop || noMotionStop || chargingStop; }
    }

    /**
     * The keep rule (owner, Nov 24 2026; #643 rounds 3 and 4): a finished ride is discarded only on positive evidence that
     * it is under 20 s or 0.01 mi, otherwise kept.
     * <ul>
     *   <li>Covered ({@link #covered}: the speed integrator measured all of it): discarded when its shown duration is under
     *       {@link #MIN_KEEP_MS}, whatever the phone says; otherwise when both its measured distance ({@link #measuredKm})
     *       and the phone's track are under {@link #MIN_KEEP_KM}. No phone track is none.</li>
     *   <li>Not covered: kept when the phone's track is MIN_KEEP_KM or more; otherwise discarded only when the whole
     *       recording, start to stop, is under MIN_KEEP_MS.</li>
     * </ul>
     * The phone's track is its saved journal read at the stop (PhoneRideStore.load: moving steps, speeds no less sure than
     * 1.5 m/s), asked only when it decides.
     *
     * @param odometerReadings fresh odometer readings in the ride
     * @param heldKm the window's two end intervals at the first and last speed reading held (km; measuredKm)
     * @param phoneKm the phone track's distance in km, or null for none; may be null itself
     */
    /**
     * The phone's answer when its track couldn't be read in full (the recorder's last fixes never flushed): no evidence for
     * a discard, so the track test keeps the ride (#643 round 7, F05). The covered rule's own duration test still applies.
     */
    public static final Double PHONE_TRACK_UNKNOWN = Double.POSITIVE_INFINITY;
    public static boolean kept(Summary s, boolean covered, int odometerReadings, double heldKm, java.util.function.Supplier<Double> phoneKm) {
        if (covered) {
            if (s.shownElapsedMs < MIN_KEEP_MS) return false;
            return measuredKm(s, odometerReadings, heldKm) + 1e-9 >= MIN_KEEP_KM || phoneAtLeastMinimum(phoneKm);
        }
        return s.elapsedMs >= MIN_KEEP_MS || phoneAtLeastMinimum(phoneKm);
    }
    private static boolean phoneAtLeastMinimum(java.util.function.Supplier<Double> phoneKm) {
        Double km = phoneKm == null ? null : phoneKm.get();
        return km != null && km + 1e-9 >= MIN_KEEP_KM;
    }
    /**
     * A covered ride's distance: the larger of the odometer's (the one Rides shows; two or more readings) and the speed's.
     * The speed's is the integrated one plus heldKm, the window's two end intervals that no pair of samples spans: from the
     * start to the first speed reading at that reading's speed, and for the rider's stop or a charge from the last reading
     * to the stop at its speed (#643 round 6, F02), so it spans the whole window. The odometer counts in tenths of a km
     * (whole km on older models), so a real 90 m ride can show 0.0 on it alone; the speed covers that.
     */
    static double measuredKm(Summary s, int odometerReadings, double heldKm) {
        double odometer = odometerReadings >= 2 && s.distanceKm != null ? s.distanceKm : 0;
        double speed = (s.speedIntegratedDistanceKm == null ? 0 : s.speedIntegratedDistanceKm) + heldKm;
        return Math.max(odometer, speed);
    }
    /** How a ride ended, for coverage (#643 round 5). */
    enum EndKind {
        /** The link was lost: a went-quiet end, and the parked end (a link loss plus its grace): what came after is unknown. */
        QUIET,
        /** The rider's stop or a charge: the ride ends at the stop itself. */
        AT_STOP,
        /** The no-motion end or the switch-off verdict: the ride ended before the verdict's own wait. */
        AFTER_WAIT
    }
    static EndKind endKind(Summary s) {
        if (STOP_AUTO_PARKED.equals(s.stopReason) || STOP_AUTO_QUIET.equals(s.stopReason) && !s.stopSwitchedOff) return EndKind.QUIET;
        return s.noMotionStop || s.stopSwitchedOff ? EndKind.AFTER_WAIT : EndKind.AT_STOP;
    }
    /**
     * Whether the measured distance covers the ride (#643 round 5): the speed integrator itself integrated the whole window,
     * from the ride's start to its end, with no interval it skipped. It integrates only between two samples that both
     * hold a speed no older than {@link #MAX_SENSOR_AGE_MS} (and no more than MAX_INTEGRATION_INTERVAL_MS apart), so a gap
     * it skips is a gap in coverage and the two never disagree. Odometer readings never count: one that doesn't advance
     * proves nothing at a tenth of a km.
     * <ul>
     *   <li>A quiet end ({@link EndKind#QUIET}) is never covered, nor is a ride with no speed reading.</li>
     *   <li>The window starts at the ride's start: the first speed reading within MAX_SENSOR_AGE_MS of it.</li>
     *   <li>It ends at the last speed reading (any value, 0 included) before the end cause's wait began. For the rider's
     *       stop and a charge there is no wait: the stop itself is the end, so that reading must still be fresh at the
     *       stop. For the no-motion end and the switch-off it is the last speed reading at or before the ride's last
     *       movement, or the last of all with no movement; the verdict's battery polls never extend it.</li>
     *   <li>A link gap anywhere in the recording, after the last movement too, leaves it uncovered (#643 round 6, F03): a gap
     *       can hide motion. It counts from its GAP row (markGap; a process restart or a clock jump counts too), not from
     *       the next speed reading, so a reconnect with no speed reading yet counts as well (round 7, F02). The end cause's
     *       own final drop, the switch-off the verdict judges ({@link #markGapSwitchedOff}), never counts; any other gap
     *       still open at the stop does. Only a gap after the first speed reading counts: one before it is the start's.</li>
     *   <li>An interval the integrator skipped (a speed reading it couldn't join to the one before: a push or a tick more
     *       than 3 s late) counts only inside the window (round 7, F03). For the no-motion end and the switch-off that is
     *       up to the last movement, and with no movement none counts: the whole recording is then the verdict's wait,
     *       which a late push doesn't break, and its measured distance and the phone's track decide.</li>
     * </ul>
     *
     * @param firstSpeed ride time (Summary.elapsedMs's clock) at the first sample with a fresh speed, -1 for none
     * @param windowEnd ride time the window's last speed reading was measured at, -1 for none
     * @param skipped a link gap anywhere in the recording, or an interval the integrator skipped inside the window
     */
    static boolean covered(EndKind end, long stopElapsed, long firstSpeed, long windowEnd, boolean skipped) {
        if (end == EndKind.QUIET || firstSpeed < 0 || firstSpeed > MAX_SENSOR_AGE_MS || windowEnd < firstSpeed || skipped) return false;
        return end == EndKind.AFTER_WAIT || stopElapsed - windowEnd <= MAX_SENSOR_AGE_MS;
    }

    private final File directory;
    private Accumulator active;
    private CurrentDirection defaultDirection = CurrentDirection.UNCONFIRMED;
    /** Unfinished or recovered journals only; a finished journal's summary lives in analysisCache. */
    private final LinkedHashMap<String, CachedSummary> summaryCache = new LinkedHashMap<String, CachedSummary>(16, .75f, true);
    /** Consistent immutable summary/trend pair for off-thread display analysis. */
    public static final class AnalysisSnapshot {
        public final Summary summary;
        public final List<Point> points;
        private AnalysisSnapshot(Accumulator accumulator) {
            summary = new Summary(accumulator);
            points = trendPoints(accumulator, MAX_TREND_POINTS);
            savedPreview = false;
        }
        /** True for a preview read back from the saved index, which keeps no temperatures (Point.temperatureC). */
        private final boolean savedPreview;
        /** A saved summary with its saved preview (RideSummaryStore). */
        private AnalysisSnapshot(Summary summary, List<Point> points) { this.summary = summary; this.points = points; savedPreview = true; }
    }
    /**
     * One cache for every finished journal, keyed by its length and modified time: get(), list(), trend() and
     * analysisSnapshots() all read it, and the constructor fills it from the read it already does at service start.
     * Summaries are small and kept for every ride. Only the 600-point previews are capped: past PREVIEW_CAP, the least
     * recently used entries drop their preview and keep their summary, so a long history never rereads every ride.
     */
    private final LinkedHashMap<String, CachedAnalysis> analysisCache = new LinkedHashMap<>(16, .75f, true);
    static final int PREVIEW_CAP = 128;
    private int cachedPreviews;
    private static final class CachedAnalysis {
        final long length, modified;
        final Summary summary;
        /** Null once the preview is trimmed; the summary stays. */
        volatile AnalysisSnapshot snapshot;
        CachedAnalysis(long length, long modified, AnalysisSnapshot snapshot) {
            this.length = length; this.modified = modified; this.snapshot = snapshot; this.summary = snapshot.summary;
        }
        /** A summary read from the saved index; its preview stays on disk until a chart asks for it. */
        CachedAnalysis(long length, long modified, Summary summary) {
            this.length = length; this.modified = modified; this.snapshot = null; this.summary = summary;
        }
        boolean matches(long length, long modified) { return this.length == length && this.modified == modified; }
    }
    /** Stores a finished journal's analysis and trims the least recently used previews past PREVIEW_CAP. */
    private synchronized void putAnalysis(String id, CachedAnalysis entry) {
        CachedAnalysis old = analysisCache.put(id, entry);
        if (old != null && old.snapshot != null) cachedPreviews--;
        if (entry.snapshot != null) cachedPreviews++;
        if (cachedPreviews <= PREVIEW_CAP) return;
        for (CachedAnalysis eldest : analysisCache.values()) {
            if (cachedPreviews <= PREVIEW_CAP) break;
            if (eldest != entry && eldest.snapshot != null) { eldest.snapshot = null; cachedPreviews--; }
        }
    }
    private synchronized void forget(String id) {
        CachedAnalysis old = analysisCache.remove(id);
        if (old != null && old.snapshot != null) cachedPreviews--;
        summaryCache.remove(id);
    }
    private synchronized void retainCached(java.util.Set<String> existing) {
        summaryCache.keySet().retainAll(existing);
        analysisCache.keySet().retainAll(existing);
        cachedPreviews = 0;
        for (CachedAnalysis entry : analysisCache.values()) if (entry.snapshot != null) cachedPreviews++;
    }
    /** Package-private for tests: how many journal replays this process has done. */
    static final java.util.concurrent.atomic.AtomicLong replays = new java.util.concurrent.atomic.AtomicLong();
    /** Test-only: runs at the start of each replay (for example, to hold one open). Always null in the app. */
    static volatile Runnable replayHook;

    private static final class CachedSummary {
        final long length, modified;
        final Summary summary;
        CachedSummary(long length, long modified, Summary summary) {
            this.length = length; this.modified = modified; this.summary = summary;
        }
        boolean matches(long length, long modified) { return this.length == length && this.modified == modified; }
    }

    /**
     * Saved summaries (RideSummaryStore), or null: the in-memory cache alone, as before. Only finished journals are
     * saved, and an entry is used only while the journal's length and modified time still match.
     */
    private final RideSummaryStore index;

    public RideStore(File directory) throws IOException { this(directory, false); }
    public RideStore(File directory, boolean deferFinished) throws IOException { this(directory, deferFinished, null); }
    /**
     * deferFinished: replay only the journals that may be unfinished, so the service can start (and connect) without
     * reading every saved ride first. A journal whose tail is a STOP row followed by whole RENAME rows is finished and
     * is left for later; list() on a worker then reads it into the cache. Any other tail is replayed now, as before.
     *
     * indexDirectory: where finished rides' summaries are saved (no-backup storage; null for none). With deferFinished,
     * the index's own thread then seeds the cache from each deferred journal's saved entry that still matches (a few
     * hundred bytes, never the journal), so the first Rides open after a restart replays only new or changed rides.
     * The seed never runs on the caller's thread: the service start does exactly the work it did before.
     */
    public RideStore(File directory, boolean deferFinished, File indexDirectory) throws IOException {
        if (directory == null) throw new IllegalArgumentException("Ride directory required");
        this.directory = directory;
        this.index = indexDirectory == null ? null : new RideSummaryStore(indexDirectory, MAX_TREND_POINTS);
        if (!directory.isDirectory() && !directory.mkdirs()) throw new IOException("Cannot create ride directory");
        // A process restart never bridges a lost interval with stale measurements.
        File[] files = directory.listFiles();
        if (files == null) throw new IOException("Cannot list ride directory");
        java.util.HashSet<String> journals = new java.util.HashSet<>();
        final ArrayList<File> deferred = new ArrayList<>();
        for (File file : files) if (isJournal(file)) {
            journals.add(journalId(file));
            if (deferFinished) {
                String[] stop = finishedStop(file);
                if (stop != null) { noteStop(journalId(file), stop[14]); deferred.add(file); continue; }
            }
            long length = file.length(), modified = file.lastModified();
            Accumulator candidate = read(file);
            if (candidate == null) continue;
            // Keep this read: Rides opens from it instead of replaying every journal again.
            if (candidate.stopped) {
                noteStop(candidate.id, candidate.stopReason);
                if (file.length() == length && file.lastModified() == modified) cacheFinished(candidate.id, length, modified, candidate);
            } else if (active == null || candidate.startWall > active.startWall) active = candidate;
        }
        if (index != null) {
            if (!deferred.isEmpty()) index.submit(() -> { for (File file : deferred) seedSaved(file); });
            index.prune(journals);
        }
        if (active != null) {
            repairTail(file(active.id));
            append(file(active.id), row("RECOVER", active.lastWall, active.lastMono, "", "", "", "", "", "", "", "", "", "Recorder process restarted"));
            active.recover();
        }
    }

    /** The id of every journal found at this load whose STOP row names an automatic end. */
    private final ArrayList<String> automaticStops = new ArrayList<>();
    private void noteStop(String rideId, String details) {
        if (STOP_AUTO_PARKED.equals(details) || STOP_AUTO_NO_MOTION.equals(details) || STOP_CHARGING.equals(details) || isQuietStop(details)) automaticStops.add(rideId);
    }
    /** See {@link RideAutoEnds}: what the journals themselves recorded, as of this store's load. */
    String[] automaticStopsAtLoad() { return automaticStops.toArray(new String[0]); }

    /** Seeds the cache from a deferred (finished-looking) journal's saved summary when it matches. */
    private void seedSaved(File file) {
        String id = journalId(file);
        long length = file.length(), modified = file.lastModified();
        synchronized (this) {
            CachedAnalysis cached = analysisCache.get(id);
            if (cached != null && cached.matches(length, modified)) return;
        }
        readSaved(id, length, modified);
    }
    /**
     * A cache entry (summary only) from the index for this journal state, or null: no index, no matching entry, or a
     * damaged one. Callers check the journal ends finished first, so an unfinished journal is never served from disk.
     */
    private CachedAnalysis readSaved(String id, long length, long modified) {
        if (index == null) return null;
        byte[] state = index.readState(id, length, modified);
        if (state == null) return null;
        Accumulator saved;
        try { saved = decodeState(state, id); } catch (IOException | RuntimeException damaged) { return null; }
        if (saved == null) return null;
        CachedAnalysis entry = new CachedAnalysis(length, modified, new Summary(saved));
        putAnalysis(id, entry);
        index.markSaved(id, length, modified);
        return entry;
    }
    /** readSaved() for a journal a worker is about to replay, once its tail shows it finished. */
    private CachedAnalysis savedEntry(String id, File source, long length, long modified) {
        return index == null || !endsFinished(source) ? null : readSaved(id, length, modified);
    }
    /**
     * Caches a finished journal's analysis, read while its length and modified time stayed as given, and saves it to
     * the index unless that exact entry is already there. Encoding and the write run on the index's own thread.
     */
    private CachedAnalysis cacheFinished(String id, long length, long modified, Accumulator parsed) {
        CachedAnalysis entry = new CachedAnalysis(length, modified, new AnalysisSnapshot(parsed));
        putAnalysis(id, entry);
        if (index != null) {
            final List<Point> preview = entry.snapshot.points;
            index.write(id, length, modified, new RideSummaryStore.Encoder() {
                public byte[] state() throws IOException { return encodeState(parsed); }
                public byte[] preview() throws IOException { return encodePoints(preview); }
            });
        }
        return entry;
    }
    /**
     * A cached summary's preview from the index when memory has only the summary (seeded at start, or trimmed past
     * PREVIEW_CAP); null when the index has none for this journal state.
     */
    private AnalysisSnapshot savedPreview(String id, CachedAnalysis cached) {
        if (index == null || cached == null) return null;
        byte[] saved = index.readPreview(id, cached.length, cached.modified);
        List<Point> points = null;
        if (saved != null) {
            try { points = decodePoints(RideSummaryStore.inflate(saved)); } catch (IOException | RuntimeException damaged) { points = null; }
        }
        // An unusable preview: the replay that follows saves the whole entry again.
        if (points == null) { index.forgetSaved(id, cached.length, cached.modified); return null; }
        AnalysisSnapshot snapshot = new AnalysisSnapshot(cached.summary, points);
        synchronized (this) {
            if (analysisCache.get(id) == cached) putAnalysis(id, new CachedAnalysis(cached.length, cached.modified, snapshot));
        }
        return snapshot;
    }
    /** Test-only: waits for queued index writes. */
    void flushIndex() throws InterruptedException { if (index != null) index.flush(); }
    private static String journalId(File file) { return file.getName().substring(0, file.getName().length() - 4); }

    public synchronized String start(String scooterId, String label, long wallMillis,
            long monotonicMillis) throws IOException {
        return start(scooterId, label, wallMillis, monotonicMillis, null);
    }
    /**
     * As above; timeZone is the phone's time zone id when the ride began. A valid id is kept in START's details as
     * time_zone=&lt;id&gt; (the Everything export reads it back for local clock times); null or anything else
     * leaves details empty, as rides recorded before it were.
     */
    public synchronized String start(String scooterId, String label, long wallMillis,
            long monotonicMillis, String timeZone) throws IOException {
        if (active != null) throw new IllegalStateException("A ride is already recording");
        if (wallMillis < 0 || monotonicMillis < 0) throw new IllegalArgumentException("Invalid clock");
        String id = UUID.randomUUID().toString();
        Accumulator candidate = new Accumulator(id, trim(scooterId, 160), trim(label, 200), wallMillis, monotonicMillis);
        candidate.direction = defaultDirection;
        String start = row("START", wallMillis, monotonicMillis, "", candidate.scooterId, "", candidate.label,
                "", "", "", "", candidate.direction.name(), timeZoneDetail(timeZone));
        writeNew(file(id), HEADER + start);
        active = candidate;
        tailTorn = false; fastCut = -1;
        return id;
    }

    /** START's details for a time zone id: empty unless it looks like a zone id (letters, digits and _+-/ only). */
    static String timeZoneDetail(String timeZone) {
        return timeZone != null && timeZone.matches("[A-Za-z0-9_+/-]{1,64}") ? RideExportEverything.TIME_ZONE_DETAIL + timeZone : "";
    }

    /** The map is a current snapshot, including unavailable/stale fields if desired. */
    public synchronized void sample(long wallMillis, long monotonicMillis,
            Map<String, Sample> values) throws IOException {
        sample(wallMillis, monotonicMillis, values, null);
    }
    /**
     * As above, with push-confirmed fast readings (FastRecording) written as FAST rows right after the frame's COMMIT,
     * sorted by when they landed. Only readings a reader would count are written (Accumulator.fast's rule: landed no later
     * than this frame, at most FAST_MAX_AGE_MS before it and not before its segment's first frame, value in range), at
     * most MAX_FAST_PER_FRAME of them (the newest). The rest are dropped.
     * <p>
     * The frame (BEGIN..COMMIT) is its own write, as before 2.0.9, and is counted only once it is saved; its FAST rows
     * follow in a second write (appendFast). So a write cut short keeps or loses the frame on disk and in memory alike:
     * stop()'s keep rule and the next frame's number always match the journal (#1053 round 1, F04). A FAST write that
     * fails loses only that frame's FAST rows, on disk and in memory, and doesn't fail the sample.
     */
    public synchronized void sample(long wallMillis, long monotonicMillis,
            Map<String, Sample> values, List<Fast> fast) throws IOException {
        if (active == null) return;
        Map<String, Sample> bounded = new LinkedHashMap<String, Sample>();
        if (values != null) for (Map.Entry<String, Sample> entry : values.entrySet()) {
            String key = entry.getKey();
            if (key == null || key.length() > 120 || isSecret(key) || entry.getValue() == null) continue;
            bounded.put(key, entry.getValue());
            if (bounded.size() >= MAX_METRICS) break;
        }
        String frame = Long.toString(active.samples + 1);
        StringBuilder rows = new StringBuilder(row("BEGIN", wallMillis, monotonicMillis, frame,
                "", Integer.toString(bounded.size()), "", "", "", "", "", "", ""));
        for (Map.Entry<String, Sample> entry : bounded.entrySet()) {
            Sample s = entry.getValue();
            String age = s.updatedMonoMs < 0 || monotonicMillis < s.updatedMonoMs ? ""
                    : Long.toString(monotonicMillis - s.updatedMonoMs);
            rows.append(row("SENSOR", wallMillis, monotonicMillis, frame, entry.getKey(),
                    s.number == null ? "" : Double.toString(s.number), s.text, s.unit,
                    Integer.toString(s.sourceCmd), Long.toString(s.updatedMonoMs), age, "", ""));
        }
        rows.append(row("COMMIT", wallMillis, monotonicMillis, frame, "", Integer.toString(bounded.size()), "", "", "", "", "", "", ""));
        List<String[]> fastRows = fastRows(wallMillis, monotonicMillis, frame, fast);
        appendActive(rows.toString());
        active.accept(wallMillis, monotonicMillis, bounded);
        active.committed(frame);
        if (!fastRows.isEmpty()) appendFast(frame, fastRows);
    }
    /**
     * Writes frame `frame`'s FAST rows right after its COMMIT (sample() has just saved and counted the frame), then counts
     * them in the active summary exactly as a replay reads them back. When the write fails (storage full), the rows it
     * left are cut off at once, back to the COMMIT: the frame keeps none of its FAST rows, on disk or in memory, and the
     * sample doesn't fail (the next frame's own write meets a full disk, if it still is). Should the cut fail too, the
     * next write cuts there first ({@link #fastCut}).
     */
    private void appendFast(String frame, List<String[]> fastRows) {
        StringBuilder text = new StringBuilder();
        for (String[] f : fastRows) text.append(row(FAST_ROW, Long.parseLong(f[0]), Long.parseLong(f[1]), frame, f[2], f[3], "", f[4], f[5], f[1], "", "", f[6]));
        File journal = file(active.id);
        long cut = journal.length();
        try { append(journal, text.toString()); }
        catch (IOException | RuntimeException failed) {
            active.closeFast();
            tailTorn = true; fastCut = cut;
            try { cutTo(journal, cut); tailTorn = false; fastCut = -1; } catch (IOException | RuntimeException stillTorn) { }
            return;
        }
        for (String[] f : fastRows) active.fast(frame, f[2], Double.valueOf(f[3]), Integer.parseInt(f[5]), Long.parseLong(f[1]), Long.parseLong(f[1]));
    }
    /** The FAST rows for frame (wall, mono), as {wall, mono, key, numeric, unit, command, details}, sorted by mono. */
    private List<String[]> fastRows(long wall, long mono, String frame, List<Fast> fast) {
        if (fast == null || fast.isEmpty()) return Collections.emptyList();
        long floor = active.nextSegmentStartMono(mono);
        ArrayList<Fast> kept = new ArrayList<Fast>();
        for (Fast f : fast) {
            if (f == null || !f.inRange()) continue;
            long landed = f.landedMonoMs;
            if (landed > mono || mono - landed > FAST_MAX_AGE_MS || landed < floor) continue;
            kept.add(f);
        }
        kept.sort(Comparator.comparingLong(f -> f.landedMonoMs));
        if (kept.size() > MAX_FAST_PER_FRAME) kept = new ArrayList<Fast>(kept.subList(kept.size() - MAX_FAST_PER_FRAME, kept.size()));
        ArrayList<String[]> out = new ArrayList<String[]>();
        for (Fast f : kept) {
            String w = Long.toString(wall - (mono - f.landedMonoMs)), m = Long.toString(f.landedMonoMs);
            String asked = f.askedMonoMs >= 0 ? "asked=" + f.askedMonoMs : "";
            if (f.speed) out.add(new String[] {w, m, SPEED_KEY, Double.toString(f.first), "km/h", Integer.toString(FAST_SPEED_COMMAND), asked});
            else {
                out.add(new String[] {w, m, "voltage_v", Double.toString(f.first), "V", Integer.toString(FAST_POWER_COMMAND), asked});
                out.add(new String[] {w, m, "current_a", Double.toString(f.second), "A", Integer.toString(FAST_POWER_COMMAND), asked});
            }
        }
        return out;
    }

    public synchronized void markGap(long wallMillis, long monotonicMillis, String reason) throws IOException {
        if (active == null) return;
        appendActive(row("GAP", wallMillis, monotonicMillis, "", "", "", "", "", "", "", "", "", trim(reason, 500)));
        active.gap(wallMillis, monotonicMillis);
    }
    /**
     * The open gap is the switch-off the off verdict judges (the scooter still answering, its pushes stopped): the end
     * cause's own drop, which never breaks coverage while nothing follows it ({@link #covered}). Call right after the
     * verdict's markGap; any reading after it makes it an ordinary reconnected gap.
     */
    public synchronized void markGapSwitchedOff() { if (active != null && active.gapOpen) active.openGapSwitchedOff = true; }

    /** Advance missing exposure during one ongoing gap without inventing samples or new gaps. */
    public synchronized void heartbeat(long wallMillis, long monotonicMillis) throws IOException {
        if (active == null) return;
        appendActive(row("HEARTBEAT", wallMillis, monotonicMillis, "", "", "", "", "", "", "", "", "", ""));
        active.heartbeat(wallMillis, monotonicMillis);
    }

    public synchronized Summary stop(long wallMillis, long monotonicMillis) throws IOException {
        return stop(wallMillis, monotonicMillis, "");
    }
    /** Stops at the given (current) time; the reason never moves the end or adds samples. */
    public synchronized Summary stop(long wallMillis, long monotonicMillis, String reason) throws IOException {
        return stop(wallMillis, monotonicMillis, reason, false);
    }
    /**
     * As {@link #stop(long, long, String)}; with discardShort, a ride that is not kept ({@link #kept}) is removed at once, its
     * journal and any saved summary, and {@link #lastStopDiscarded} says so. A discarded ride leaves
     * {@link #lastStopWallMs} and {@link #lastStopAutomatic} as they were, so nothing reads it as a saved ride. If the
     * journal can't be deleted, the ride is kept.
     */
    public synchronized Summary stop(long wallMillis, long monotonicMillis, String reason, boolean discardShort) throws IOException {
        return stop(wallMillis, monotonicMillis, reason, discardShort, null, null);
    }
    /**
     * As above, with the phone track's distance for the keep rule (phoneKm: km, or null for none; asked only when needed)
     * and discarding: when not null, it is asked once the ride is judged too short and before its journal is deleted, so
     * the caller can note what is still to remove (the phone files) before anything is gone (#643 round 2, F06). It
     * returns whether that note was saved; when it wasn't, the ride is kept (#643 round 3, F08).
     */
    public synchronized Summary stop(long wallMillis, long monotonicMillis, String reason, boolean discardShort,
            java.util.function.Supplier<Double> phoneKm, java.util.function.Predicate<String> discarding) throws IOException {
        if (active == null) return null;
        String details = STOP_AUTO_PARKED.equals(reason) || STOP_AUTO_NO_MOTION.equals(reason) || STOP_CHARGING.equals(reason) ? reason
                : isQuietStop(reason) ? quietDetails(reason, active.readingElapsed >= 0 ? active.readingMono : -1) : "";
        // After a failed write (Retry save), or with a tail that doesn't end its last row, the torn tail is repaired as the
        // recovery at the next launch would (repairTail), so STOP starts its own row instead of joining half of one.
        appendActive(row("STOP", wallMillis, monotonicMillis, "", "", "", "", "", "", "", "", "", details), true);
        active.stop(wallMillis, monotonicMillis); active.stopReason = details;
        Summary result = new Summary(active);
        EndKind end = endKind(result);
        boolean atMotion = end == EndKind.AFTER_WAIT && active.motionElapsed >= 0;
        // The window's last speed reading, timed when it was measured (round 7, F04), and what breaks it (round 7, F02 and F03).
        boolean skipped = active.linkGap() || (end != EndKind.AFTER_WAIT ? active.speedSkipped : atMotion && active.skippedAtMotion);
        boolean covered = covered(end, active.elapsed, active.firstSpeed, atMotion ? active.speedAtMotion : active.lastSpeedMeasured, skipped);
        // The window's end intervals at the first and last speed held (measuredKm): the tail only up to a rider's stop or a charge.
        double heldKm = active.firstSpeed < 0 ? 0 : (active.firstSpeedKmh * active.firstSpeed
                + (end == EndKind.AT_STOP ? active.lastSpeedKmh * Math.max(0, active.elapsed - active.lastSpeed) : 0)) / 3_600_000.0;
        int odometerReadings = active.odoReadings;
        active = null;
        boolean tooShort = discardShort && !kept(result, covered, odometerReadings, heldKm, phoneKm);
        if (tooShort && discarding != null && !discarding.test(result.id)) tooShort = false;
        // Held for Undo when the store has a holding area (RideHold), else deleted.
        lastStopDiscarded = tooShort && (hold != null ? hold.hold(result.id, wallMillis, file(result.id)) : file(result.id).delete());
        if (lastStopDiscarded) { forget(result.id); if (index != null) index.remove(result.id); return result; }
        lastStopWallMs = wallMillis;
        lastStopAutomatic = result.endedByItself();
        // Save the finished ride now, so a restart before Rides opens still finds it. The save replays the journal
        // once on the index's low-priority thread, so the entry is exactly what any later replay gives.
        if (index != null) { final String id = result.id; index.submit(() -> { try { get(id); } catch (IOException | RuntimeException ignored) { } }); }
        return result;
    }

    /**
     * The disconnect code a switched-off end saves in place of a native one: the scooter was switched off while still
     * answering, so no Bluetooth drop caused it (any drop came after). Android's codes are never negative below -1.
     */
    static final int SWITCHED_OFF_CODE = -2;
    /**
     * The stop reason for an automatic end whose countdown a switch-off started (RideAutoStopPolicy.switchedOffCountdown):
     * a went-quiet stop with {@link #SWITCHED_OFF_CODE}, whichever rule came due (the parked rule's too).
     */
    public static String switchedOffStopReason(String reason) { return quietStopReason(SWITCHED_OFF_CODE, false); }
    /** Whether a stop reason or saved details is a switched-off end (switchedOffStopReason). */
    static boolean isSwitchedOffStop(String details) { return isQuietStop(details) && disconnectCode(stopParameters(details)) == SWITCHED_OFF_CODE; }
    /** The stop reason for a went-quiet end; {@link #stop} adds the last reading itself. */
    public static String quietStopReason(int disconnectCode, boolean phoneBluetoothOff) {
        return STOP_AUTO_QUIET + ";code=" + disconnectCode + (phoneBluetoothOff ? ";phone_bt=off" : "");
    }
    static boolean isQuietStop(String details) {
        return details != null && (details.equals(STOP_AUTO_QUIET) || details.startsWith(STOP_AUTO_QUIET + ";"));
    }
    /** Known parameters only, in a fixed order; anything malformed or too long degrades to the bare token. */
    private static String quietDetails(String reason, long lastReadingMono) {
        Map<String, String> params = stopParameters(reason);
        String details = STOP_AUTO_QUIET + ";last=" + lastReadingMono + ";code=" + disconnectCode(params)
                + ("off".equals(params.get("phone_bt")) ? ";phone_bt=off" : "");
        return details.length() <= MAX_STOP_DETAILS ? details : STOP_AUTO_QUIET;
    }
    /** The native disconnect code, or -1 when absent, malformed or outside an int: the writer and reader agree. */
    private static int disconnectCode(Map<String, String> params) {
        long code = parseLong(params.get("code"), -1);
        return code < Integer.MIN_VALUE || code > Integer.MAX_VALUE ? -1 : (int) code;
    }
    private static Map<String, String> stopParameters(String details) {
        LinkedHashMap<String, String> params = new LinkedHashMap<String, String>();
        if (details == null) return params;
        String[] parts = details.split(";", -1);
        for (int i = 1; i < parts.length; i++) {
            int eq = parts[i].indexOf('=');
            if (eq > 0 && !params.containsKey(parts[i].substring(0, eq))) params.put(parts[i].substring(0, eq), parts[i].substring(eq + 1));
        }
        return params;
    }
    private static long parseLong(String value, long fallback) {
        if (value == null || !value.matches("-?[0-9]{1,19}")) return fallback;
        try { return Long.parseLong(value); } catch (NumberFormatException ignored) { return fallback; }
    }

    /** Direction changes affect future intervals only; do not reinterpret earlier data. */
    public synchronized void setCurrentDirection(CurrentDirection direction) throws IOException {
        if (direction == null) direction = CurrentDirection.UNCONFIRMED;
        if (active != null && direction != active.direction) {
            appendActive(row("DIRECTION", active.lastWall, active.lastMono, "", "", "", "", "", "", "", "", direction.name(), ""));
            if (active.samples > 0) active.directionChanges++; active.direction = direction; active.breakAnchor();
        }
        defaultDirection = direction;
    }

    /**
     * A ride's standing against a charge (RideChargeRule.Exempt), kept in its journal as a CHARGE row with the name in
     * details, so a recovered ride keeps it. Older builds skip the row. Only an active ride takes one.
     */
    private static final String CHARGE_ROW = "CHARGE";
    public synchronized void markChargeExemption(String standing) throws IOException {
        if (active == null) return;
        String clean = trim(standing == null ? "" : standing, 40);
        appendActive(row(CHARGE_ROW, active.lastWall, active.lastMono, "", "", "", "", "", "", "", "", "", clean));
        active.chargeExemption = clean;
    }
    /** The active ride's last CHARGE row (see markChargeExemption), or null for none or no active ride. */
    public synchronized String activeChargeExemption() { return active == null ? null : active.chargeExemption; }

    public synchronized void setNotes(String notes) throws IOException {
        if (active == null) return;
        String clean = trim(notes, 2000);
        appendActive(row("NOTE", active.lastWall, active.lastMono, "", "", "", "", "", "", "", "", "", clean));
        active.notes = clean;
    }

    /** Append-only rename: original measurements and their clock/energy interpretation stay intact. */
    public synchronized void rename(String id, String name) throws IOException {
        String clean = trim(name == null ? "" : name.trim(), 200);
        if (clean.isEmpty()) throw new IllegalArgumentException("A ride needs a name");
        Accumulator ride = active != null && active.id.equals(id) ? active : read(file(id));
        if (ride == null) throw new IOException("Ride does not exist");
        // A failed FAST write whose cut-back failed too is cut first, as the next frame's write would, so that cut can't
        // take this RENAME with it (#1053 round 2, F03).
        if (ride == active && fastCut >= 0) { cutTo(file(id), fastCut); fastCut = -1; tailTorn = false; }
        repairTail(file(id));
        append(file(id), row("RENAME", ride.lastWall, ride.lastMono, "", "", "", "", "", "", "", "", "", clean));
        ride.label = clean; ride.closeFast();
        forget(id);
    }

    public synchronized String activeId() { return active == null ? null : active.id; }
    /** When this process last stopped and saved a ride (the stop's wall time, not the ride's trimmed end), or -1. */
    private long lastStopWallMs = -1;
    private boolean lastStopAutomatic;
    public synchronized long lastStopWallMs() { return lastStopWallMs; }
    /** Whether that stop was automatic (parked, went quiet, no motion or charging) rather than the rider's. */
    public synchronized boolean lastStopAutomatic() { return lastStopAutomatic; }
    private boolean lastStopDiscarded;
    /** Whether the last stop removed its ride as too short (stop with discardShort). */
    public synchronized boolean lastStopDiscarded() { return lastStopDiscarded; }
    /** Where a ride the short-ride rule discards goes, for Undo; null deletes it at once. */
    private RideHold hold;
    synchronized void holdDiscards(RideHold hold) { this.hold = hold; }
    /**
     * Undo for a discarded ride (RideHold): its journal and the given phone files go back where they were, byte for byte,
     * and it is saved as a kept ride is, so Rides lists it and its summary is saved again. False when it isn't held any
     * more (purged, or already back) or its place is taken; then nothing changes.
     */
    synchronized boolean restoreHeld(String id, File... phoneFiles) {
        if (hold == null || active != null && active.id.equals(id)) return false;
        File journal = file(id);
        if (!hold.restore(id, journal, phoneFiles)) return false;
        forget(id);
        if (index != null) index.submit(() -> { try { get(id); } catch (IOException | RuntimeException ignored) { } });
        return true;
    }
    public synchronized Summary activeSummary() { return active == null ? null : new Summary(active); }
    /**
     * The active ride is answered from memory. A finished journal comes from the shared cache while its length and
     * modified time match. A miss replays outside the recorder monitor, so sampling continues meanwhile.
     */
    public Summary get(String id) throws IOException {
        File source = file(id);
        synchronized (this) {
            if (active != null && active.id.equals(id)) return new Summary(active);
        }
        long length = source.length(), modified = source.lastModified();
        if (!source.isFile()) { forget(id); return null; }
        synchronized (this) {
            CachedAnalysis analysis = analysisCache.get(id);
            if (analysis != null && analysis.matches(length, modified)) return analysis.summary;
            CachedSummary cached = summaryCache.get(id);
            if (cached != null && cached.matches(length, modified)) return cached.summary;
        }
        CachedAnalysis saved = savedEntry(id, source, length, modified);
        if (saved != null) return saved.summary;
        Accumulator parsed;
        try { parsed = read(source); }
        catch (IOException e) { if (!source.exists()) { forget(id); return null; } throw e; }
        if (parsed == null) return null;
        // Only an unchanged journal is cached; one that changed during the replay just misses next time.
        if (source.length() != length || source.lastModified() != modified) return new Summary(parsed);
        if (parsed.stopped) return cacheFinished(id, length, modified, parsed).summary;
        Summary summary = new Summary(parsed);
        synchronized (this) { summaryCache.put(id, new CachedSummary(length, modified, summary)); }
        return summary;
    }
    /**
     * get(id) with its {@link Summary#warningCodes} known, for a worker (it may replay a journal): a summary from the saved
     * index, which keeps no warning codes, is replaced by a replay of the journal, cached like any other.
     */
    public Summary withWarningCodes(String id) throws IOException {
        Summary summary = get(id);
        if (summary == null || summary.warningCodes != null) return summary;
        File source = file(id);
        long length = source.length(), modified = source.lastModified();
        Accumulator parsed = read(source);
        if (parsed == null) return summary;
        if (parsed.stopped && source.length() == length && source.lastModified() == modified)
            return cacheFinished(id, length, modified, parsed).summary;
        return new Summary(parsed);
    }
    /** Not synchronized as a whole: each get() takes the monitor only to read or fill the cache. */
    public List<Summary> list() throws IOException { return list(null); }
    /** How far list() has got: the journals read so far and how many there are (the Rides list's "Reading rides…"). */
    public interface ListProgress { void read(int done, int total); }
    /** list(), telling progress (when not null) the count once the folder is listed and again after each journal. */
    public List<Summary> list(ListProgress progress) throws IOException {
        ArrayList<Summary> result = new ArrayList<Summary>();
        File[] files = directory.listFiles();
        if (files == null) throw new IOException("Cannot list rides");
        int total = 0, done = 0;
        for (File f : files) if (isJournal(f)) total++;
        if (progress != null) progress.read(0, total);
        java.util.HashSet<String> existing = new java.util.HashSet<>();
        for (File f : files) if (isJournal(f)) {
            String id = f.getName().substring(0, f.getName().length() - 4);
            existing.add(id);
            Summary summary = get(id); if (summary != null) result.add(summary);
            if (progress != null) progress.read(++done, total);
        }
        retainCached(existing);
        Collections.sort(result, NEWEST_FIRST);
        return Collections.unmodifiableList(result);
    }
    private static final Comparator<Summary> NEWEST_FIRST = new Comparator<Summary>() { public int compare(Summary a, Summary b) {
        return a.startWallMs < b.startWallMs ? 1 : a.startWallMs == b.startWallMs ? a.id.compareTo(b.id) : -1;
    }};
    /**
     * list() from memory alone, for the UI thread: null when any journal would need a replay (a cold cache, a
     * changed file, or a journal that can't be read) or the folder can't be listed. No I/O beyond listing the folder and each file's length and
     * modified time; it never fills or trims the cache, so a miss leaves the work to list() on a worker.
     */
    public List<Summary> listCached() {
        File[] files = directory.listFiles();
        // list() reports a folder that can't be listed.
        if (files == null) return null;
        ArrayList<Summary> result = new ArrayList<Summary>();
        for (File f : files) if (isJournal(f)) {
            String id = f.getName().substring(0, f.getName().length() - 4);
            synchronized (this) { if (active != null && active.id.equals(id)) { result.add(new Summary(active)); continue; } }
            long length = f.length(), modified = f.lastModified();
            if (!f.isFile()) continue;
            Summary hit = null;
            synchronized (this) {
                CachedAnalysis analysis = analysisCache.get(id);
                if (analysis != null && analysis.matches(length, modified)) hit = analysis.summary;
                CachedSummary cached = hit == null ? summaryCache.get(id) : null;
                if (cached != null && cached.matches(length, modified)) hit = cached.summary;
            }
            if (hit == null) return null;
            result.add(hit);
        }
        Collections.sort(result, NEWEST_FIRST);
        return Collections.unmodifiableList(result);
    }
    /**
     * Call from a worker. Active state is copied atomically without disk I/O; completed
     * journals are immutable and replay outside the recorder monitor so sampling can continue.
     * Unlike constructing a second RideStore, this operation never recovers or modifies a journal.
     */
    public List<AnalysisSnapshot> analysisSnapshots(String scooterId, long sinceWallMs) throws IOException {
        ArrayList<AnalysisSnapshot> result = new ArrayList<>();
        String copiedActiveId;
        synchronized (this) {
            copiedActiveId = active == null ? null : active.id;
            if (active != null && active.scooterId.equals(scooterId) && active.lastWall >= sinceWallMs)
                result.add(new AnalysisSnapshot(active));
        }
        File[] files = directory.listFiles();
        if (files == null) throw new IOException("Cannot list rides");
        java.util.HashSet<String> existing = new java.util.HashSet<>();
        for (File source : files) if (isJournal(source)) {
            String id = source.getName().substring(0, source.getName().length() - 4);
            existing.add(id);
            if (id.equals(copiedActiveId)) continue;
            CachedAnalysis cached;
            synchronized (this) {
                if (active != null && active.id.equals(id)) continue;
                cached = analysisCache.get(id);
            }
            long length = source.length(), modified = source.lastModified();
            boolean matches = cached != null && cached.matches(length, modified);
            if (!matches && (cached = savedEntry(id, source, length, modified)) != null) matches = true;
            AnalysisSnapshot snapshot = matches ? cached.snapshot : null;
            if (snapshot == null && matches) snapshot = savedPreview(id, cached);
            if (snapshot == null) {
                Accumulator parsed;
                try { parsed = read(source); }
                catch (IOException e) { if (!source.exists()) continue; throw e; }
                // A new active journal or an incomplete tail is not a completed snapshot.
                if (parsed == null || !parsed.stopped) continue;
                if (source.length() == length && source.lastModified() == modified)
                    snapshot = cacheFinished(id, length, modified, parsed).snapshot;
                else snapshot = new AnalysisSnapshot(parsed);
            }
            if (snapshot.summary.scooterId.equals(scooterId)
                    && snapshot.summary.endWallMs >= sinceWallMs) result.add(snapshot);
        }
        retainCached(existing);
        return Collections.unmodifiableList(result);
    }

    /** A concurrent file change may be retried once; permanent storage errors are not retried. */
    static final class JournalChangedException extends IOException {
        JournalChangedException() { super("Ride history changed while reading"); }
    }
    /**
     * Analyze committed samples in a single streaming pass per completed journal. The bounded
     * preview is never used for quality decisions, and no full-detail list or raw routes survive.
     * This is read-only: an unfinished/invalid journal is omitted, never recovered or rewritten.
     */
    LearnedRangeEstimate.Result learnedRange(String profile, long now) throws IOException {
        List<LearnedRangeEstimate.Evidence> evidence = new ArrayList<>();
        int unreadable = 0, older = 0;
        File[] files = directory.listFiles();
        if (files == null) throw new IOException("Cannot list rides");
        for (File source : files) if (isJournal(source)) {
            if (Thread.currentThread().isInterrupted()) throw new java.io.InterruptedIOException("Range analysis canceled");
            String id = source.getName().substring(0, source.getName().length() - 4);
            synchronized (this) { if (active != null && active.id.equals(id)) continue; }
            long length = source.length(), modified = source.lastModified();
            LearnedRangeEstimate.Inspector inspector = new LearnedRangeEstimate.Inspector();
            Accumulator parsed;
            try { parsed = read(source, false, inspector); }
            catch (java.io.InterruptedIOException canceled) { throw canceled; }
            catch (IOException error) {
                if (!source.isFile() || source.length() != length || source.lastModified() != modified)
                    throw new JournalChangedException();
                unreadable++; continue;
            }
            if (!source.isFile() || source.length() != length || source.lastModified() != modified)
                throw new JournalChangedException();
            if (parsed == null) { unreadable++; continue; }
            if (!profile.equals(parsed.scooterId)) continue;
            // Past the 90-day window: not read into the estimate, only counted, so the still-learning sheet can say why
            // these rides no longer count (RangeLearning; council round 1, F01).
            if (parsed.lastWall < now - LearnedRangeEstimate.WINDOW_DAYS * 86400000L) { older++; continue; }
            if (!parsed.stopped) { unreadable++; continue; }
            evidence.add(inspector.finish(new Summary(parsed)));
        }
        return LearnedRangeEstimate.calculate(profile, evidence, now, unreadable, older);
    }

    public synchronized boolean delete(String id) throws IOException {
        if (active != null && active.id.equals(id)) throw new IllegalStateException("Stop recording before deleting");
        File f = file(id); if (!f.exists()) return false;
        if (!f.delete()) throw new IOException("Could not delete ride"); forget(id);
        if (index != null) index.remove(id);
        return true;
    }
    /** The ride's journal file, for exports that stream it (RideExportEverything); it may not exist. */
    File journal(String id) { return file(id); }
    public synchronized void exportCsv(String id, File destination) throws IOException {
        File source = file(id);
        if (!source.isFile()) throw new IOException("Ride does not exist");
        if (source.getCanonicalFile().equals(destination.getCanonicalFile())) throw new IOException("Export destination is source");
        FileInputStream input = new FileInputStream(source);
        try {
            FileOutputStream output = new FileOutputStream(destination);
            try { byte[] buffer = new byte[8192]; int n; while ((n = input.read(buffer)) >= 0) output.write(buffer, 0, n); }
            finally { output.close(); }
        } finally { input.close(); }
    }
    /**
     * Chart preview. A completed ride's full-resolution preview is its cached analysis snapshot, so
     * reopening a long ride (the wide Rides pane rebuilds on every visit) never replays the journal
     * again. A miss replays outside the recorder monitor, as analysisSnapshots does.
     */
    public List<Point> trend(String id, int maxPoints) throws IOException { return trend(id, maxPoints, false); }
    /**
     * trend(id, MAX_TREND_POINTS) with battery temperatures, for a worker only (it may replay a journal): a preview from
     * the saved index, which keeps none (its layout is shared with the iPhone), is replaced by a replay of the journal
     * once per process when the ride recorded temperatures (missingTemperature). The Battery temperature line's points.
     */
    public List<Point> trendWithTemperatures(String id) throws IOException { return trend(id, MAX_TREND_POINTS, true); }
    private List<Point> trend(String id, int maxPoints, boolean temperatures) throws IOException {
        File source = file(id);
        CachedAnalysis cached;
        synchronized (this) {
            if (active != null && active.id.equals(id)) return trendPoints(active, maxPoints);
            cached = analysisCache.get(id);
        }
        long length = source.length(), modified = source.lastModified();
        boolean preview = maxPoints >= MAX_TREND_POINTS;
        boolean matches = preview && cached != null && cached.matches(length, modified);
        if (preview && !matches && (cached = savedEntry(id, source, length, modified)) != null) matches = true;
        AnalysisSnapshot hit = matches ? cached.snapshot : null;
        if (hit == null && matches) hit = savedPreview(id, cached);
        if (hit != null && !(temperatures && missingTemperature(hit))) return hit.points;
        Accumulator parsed;
        // A replay for temperatures that can't run still has the saved preview to show.
        try { parsed = read(source); } catch (IOException | RuntimeException unreadable) { if (hit != null) return hit.points; throw unreadable; }
        if (parsed == null && hit != null) return hit.points;
        // Only an unchanged, completed journal is cached; a rename during the replay just misses next time.
        if (parsed != null && parsed.stopped && source.length() == length && source.lastModified() == modified) {
            AnalysisSnapshot replayed = cacheFinished(id, length, modified, parsed).snapshot;
            if (preview) return replayed.points;
        }
        return trendPoints(parsed, maxPoints);
    }
    /** trend(id, MAX_TREND_POINTS) from memory alone, for the UI thread: null when it would need a replay. */
    public List<Point> trendCached(String id) {
        File source = file(id);
        CachedAnalysis cached;
        synchronized (this) {
            if (active != null && active.id.equals(id)) return trendPoints(active, MAX_TREND_POINTS);
            cached = analysisCache.get(id);
        }
        if (cached == null || !cached.matches(source.length(), source.lastModified())) return null;
        AnalysisSnapshot hit = cached.snapshot;
        return hit == null ? null : hit.points;
    }
    /**
     * A preview from the saved index for a ride that recorded battery temperatures: the index keeps none, so the
     * Battery temperature line would be empty. trendWithTemperatures() replays it instead, once per process (the
     * replay's preview then stays in memory); trend() and trendCached() keep serving it as is, never reading a journal.
     */
    private static boolean missingTemperature(AnalysisSnapshot snapshot) {
        return snapshot.savedPreview && snapshot.summary.maximumTemperatureC != null;
    }
    /** Replay a finished journal without the preview cap or holding the recorder monitor. */
    public List<Point> fullTrend(String id) throws IOException { return Collections.unmodifiableList(fullReplay(id).points); }
    /**
     * fullTrend's points with the ride's FAST samples and reading clocks, for the expanded chart (RideChartData.forRide
     * with a Detail). A ride without FAST rows gives empty FAST lines. About 16 bytes per FAST sample and 16 per frame more
     * than fullTrend; checkDetailMemory guards it as it guards the points.
     */
    public Detail fullDetail(String id) throws IOException { return new Detail(fullReplay(id)); }
    private Accumulator fullReplay(String id) throws IOException {
        File source = file(id);
        synchronized (this) {
            if (active != null && active.id.equals(id)) throw new IOException("Ride is still recording");
        }
        long length = source.length(), modified = source.lastModified();
        Accumulator replay = read(source, true);
        if (replay == null || !replay.stopped) throw new IOException("Finished ride unavailable");
        if (!source.isFile() || source.length() != length || source.lastModified() != modified)
            throw new IOException("Ride changed while loading; try again");
        return replay;
    }
    private static List<Point> trendPoints(Accumulator a, int maxPoints) {
        if (a == null || maxPoints <= 0) return Collections.emptyList();
        List<Point> source = new ArrayList<Point>(a.points);
        // The latest sample, when the stride skipped it, takes what the samples skipped before it held.
        if (a.lastPoint != null && (source.isEmpty() || source.get(source.size() - 1) != a.lastPoint))
            source.add(keepThinned(source, source.size() - 1, a.lastPoint, a.thinnedMissing, a.thinnedWarm));
        ArrayList<Point> result = new ArrayList<Point>();
        int count = Math.min(Math.min(maxPoints, MAX_TREND_POINTS), source.size());
        for (int i = 0, taken = -1; i < count; i++) {
            int index = count <= 1 ? source.size() - 1 : (int) ((long) i * (source.size() - 1) / (count - 1));
            int missing = 0; Point warm = null;
            for (int skipped = taken + 1; skipped < index; skipped++) {
                Point dropped = source.get(skipped);
                missing |= dropped.missingLive(); if (dropped.temperatureC != null) warm = dropped;
            }
            result.add(keepThinned(result, result.size() - 1, source.get(index), missing, warm));
            taken = index;
        }
        return Collections.unmodifiableList(result);
    }
    /**
     * What a preview keeps of the points it thins away (#969 round 3): next, the kept point after them, takes their
     * missing live readings (Point.thinnedMissing), so the live line still breaks there, and, with no battery temperature
     * of its own, the latest one among them (warm) from its own recorded stretch, so a ride with only a few temperatures
     * keeps them. A temperature from before a recorded gap goes to the kept point before them instead (kept's previous
     * index, -1 for none), if that one has none. The reading then shows at that kept point's time, at most a stride from
     * its own. Returns next as kept.
     */
    private static Point keepThinned(List<Point> kept, int previous, Point next, int missing, Point warm) {
        Double temperature = next.temperatureC;
        if (warm != null) {
            if (warm.segment == next.segment) { if (temperature == null) temperature = warm.temperatureC; }
            else if (previous >= 0) {
                Point before = kept.get(previous);
                if (before.temperatureC == null && before.segment == warm.segment) kept.set(previous, before.thinned(0, warm.temperatureC));
            }
        }
        missing &= ~next.missingLive();
        return missing == 0 && temperature == next.temperatureC ? next : next.thinned(missing, temperature);
    }

    private static final class Accumulator {
        final String id, scooterId;
        String label;
        String notes = "";
        final long startWall, startMono;
        long lastWall, lastMono, elapsed, electricalMs, speedMs, movingMs, stationaryMs;
        long samples, gaps, clockDiscontinuities, directionChanges, confirmedMs, unconfirmedMs, pointStride = 1;
        long movingElectricalMs, stationaryElectricalMs, unknownMotionElectricalMs;
        boolean stopped, recovered, odometerReset;
        /** The last CHARGE row's standing (markChargeExemption), or null. Active rides only: never saved in a summary. */
        String chargeExemption;
        /** For the keep rule (kept, covered): fresh odometer readings; the ride time at the first and last sample with a fresh
         *  speed (-1 for none) and their speeds, whether the integrator skipped an interval between them, and the last one at
         *  the last motion. */
        int odoReadings; long firstSpeed = -1, lastSpeed = -1, speedAtMotion = -1;
        double firstSpeedKmh, lastSpeedKmh;
        boolean speedSkipped, skippedAtMotion;
        /** The last speed reading's ride time when it was measured (its sample's age taken off; #643 round 7, F04), -1 for none. */
        long lastSpeedMeasured = -1;
        /** Coverage's link gaps (covered): a gap after the first speed reading still open (and whether it is the switch-off
         *  verdict's, markGapSwitchedOff), and whether one was followed by a reading. Active rides only. */
        boolean gapOpen, openGapSwitchedOff, gapReconnected;
        boolean linkGap() { return gapReconnected || gapOpen && !openGapSwitchedOff; }
        /** A gap begins: it counts once a speed reading has opened the window. */
        void gapBegins() { if (firstSpeed >= 0 && !gapOpen) { gapOpen = true; openGapSwitchedOff = false; } }
        String stopReason = "";
        /** The last committed sample with any fresh scooter reading; elapsed -1 until one arrives. */
        long readingWall, readingMono, readingElapsed = -1, readingGaps;
        /** The last committed sample with motion (a fresh speed above 0, driving status 1, odometer or trip going up); elapsed -1 until one. */
        long motionWall, motionElapsed = -1, motionGaps, motionPush = -1;
        Double previousTrip;
        CurrentDirection direction = CurrentDirection.UNCONFIRMED;
        Double startSoc, endSoc, startVoltage, minVoltage, maxVoltage, minTemperature, maxTemperature;
        Double startOdo, endOdo, maxSpeed, peakPower, maxCurrent;
        Double previousPower, previousSpeed;
        final PowerSign currentSign = new PowerSign();
        /**
         * Configured-direction time and energy recorded while the sign state wasn't 0 or 1 (either end of the interval)
         * and before any 0 or 1: unsettled until a first 0 or 1 arrives or the ride ends. Intervals like that after a
         * 0 or 1 had been read carry Telemetry's stale sign, so they count unconfirmed at once and add no energy.
         */
        long heldMs;
        double heldDrawWh, heldRegeneratedWh;
        boolean previousSignUnknown;
        Point lastPoint;
        /** What the samples the stride skipped since the last kept point held (keepThinned): missing live readings, the latest temperature. */
        int thinnedMissing; Point thinnedWarm;
        double throughputWh, drawWh, regeneratedWh, speedDistance, movingDistance;
        double movingThroughputWh, stationaryThroughputWh, unknownMotionThroughputWh;
        final ArrayList<Point> points = new ArrayList<Point>();
        boolean keepAllPoints;
        LearnedRangeEstimate.Inspector rangeInspector;
        /** Warning codes (WarningCode): false for a state from the saved index, which keeps none. */
        boolean warningsKnown = true;
        final ArrayList<WarningCode> warnings = new ArrayList<WarningCode>();
        long warningsOmitted;
        /** The code showing now (0 for none), its first and last reading, and the last reading taken (its sensor clock). */
        int warningCode; long warningStart, warningSeen, warningReading = Long.MIN_VALUE;
        /** The newest listed occurrence ended at a reading of another value (so a flicker may join it again). */
        boolean warningClosedByReading;
        /**
         * FAST rows (fast()): the last committed frame's number, clocks, elapsed time and segment; whether nothing but FAST
         * rows came since its COMMIT; the mono of its segment's first frame and the gap count after it (nextSegmentStartMono
         * and accept() agree on where a segment starts); a FAST voltage waiting for its current.
         */
        String fastFrame; boolean fastOpen;
        long frameMono, frameElapsed, segmentStartMono, frameGaps = -1; int frameSegment;
        long fastVoltageMono = Long.MIN_VALUE; double fastVoltageValue;
        /** Full detail only (keepAll): each point's speed and voltage reading clocks, and the FAST lines. */
        Longs speedReads, electricalReads; FastLine fastSpeedLine, fastVoltageLine, fastPowerLine;
        Accumulator(String id, String scooterId, String label, long wall, long mono) {
            this.id = id; this.scooterId = scooterId; this.label = label;
            startWall = lastWall = wall; lastMono = startMono = mono;
        }
        void breakAnchor() { previousPower = null; previousSpeed = null; }
        void recover() { recovered = true; gaps++; breakAnchor(); gapBegins(); warningLost(warningSeen); closeFast(); }
        void keepAll() {
            keepAllPoints = true; speedReads = new Longs(); electricalReads = new Longs();
            fastSpeedLine = new FastLine(); fastVoltageLine = new FastLine(); fastPowerLine = new FastLine();
        }
        /** A row other than FAST was written or read: no FAST row counts until the next COMMIT. */
        void closeFast() { fastOpen = false; fastVoltageMono = Long.MIN_VALUE; }
        /** Frame `frame`, just accepted, was committed: the FAST rows right after it may count. */
        void committed(String frame) { fastFrame = frame; fastOpen = true; fastVoltageMono = Long.MIN_VALUE; }
        /** The mono of the first frame of the segment a frame at mono would be in (accept()'s numbering), changing nothing. */
        long nextSegmentStartMono(long mono) {
            boolean starts = samples == 0 || gaps != frameGaps || mono < lastMono || mono - lastMono > MAX_INTEGRATION_INTERVAL_MS;
            return starts ? mono : segmentStartMono;
        }
        /**
         * One FAST row (see FAST_ROW). It counts only right after its own frame's COMMIT, landed (mono, equal to its sensor
         * clock) no later than that frame, at most FAST_MAX_AGE_MS before it and not before its segment's first frame, with
         * its own command and a value in range; a current counts with the voltage just before it of the same clocks, as one
         * pair (power). A voltage is drawn on its own, pair or not. A row that fails is ignored on its own. Counted readings raise Max speed, peak power and max current
         * (owner, Dec 9 2026: push-confirmed values, as riding mode's Max takes them); every other figure stays on the
         * frames. A 2.0.9 ride whose saved summary an older build wrote (restored into it, then updated) keeps that
         * push-only Max until its journal changes: RideSummaryStore.ANALYSIS_VERSION was deliberately not raised.
         */
        void fast(String frame, String key, double value, int command, long mono, long updated) {
            if (!fastOpen || !frame.equals(fastFrame) || updated != mono) return;
            long age = frameMono - mono;
            if (age < 0 || age > FAST_MAX_AGE_MS || mono < segmentStartMono) return;
            long at = frameElapsed - age;
            int point = points.size() - 1;
            if (SPEED_KEY.equals(key)) {
                fastVoltageMono = Long.MIN_VALUE;
                if (command != FAST_SPEED_COMMAND || !fastSpeed(value)) return;
                maxSpeed = max(maxSpeed, value);
                if (fastSpeedLine != null) fastSpeedLine.add(at, value, frameSegment, point);
            } else if ("voltage_v".equals(key)) {
                boolean valid = command == FAST_POWER_COMMAND && fastVoltage(value);
                fastVoltageMono = valid ? mono : Long.MIN_VALUE;
                fastVoltageValue = value;
                // Drawn on its own: a voltage whose current row was cut off (a crash, full storage) still counts (#1053 round 1, F07).
                if (valid && fastVoltageLine != null) fastVoltageLine.add(at, value, frameSegment, point);
            } else if ("current_a".equals(key)) {
                boolean paired = command == FAST_POWER_COMMAND && fastCurrent(value) && fastVoltageMono == mono;
                fastVoltageMono = Long.MIN_VALUE;
                if (!paired) return;
                double power = fastVoltageValue * value;
                peakPower = max(peakPower, Math.abs(power)); maxCurrent = max(maxCurrent, Math.abs(value));
                if (fastPowerLine != null) fastPowerLine.add(at, power, frameSegment, point);
            } else fastVoltageMono = Long.MIN_VALUE;
        }
        long advance(long wall, long mono) {
            long dt = mono >= lastMono ? mono - lastMono : 0;
            if (mono < lastMono) { clockDiscontinuities++; gaps++; breakAnchor(); gapBegins(); warningLost(warningSeen); }
            // On a reboot use wall time only for the missing coverage, never for energy.
            if (mono < lastMono && wall > lastWall) dt = wall - lastWall;
            elapsed += dt; lastWall = wall; lastMono = mono; return dt;
        }
        void gap(long wall, long mono) {
            advance(wall, mono); gaps++; breakAnchor(); gapBegins(); closeFast();
            // Volt can't see past a link gap: a code showing then lasted until the gap, at most a reading's age past its last one.
            warningLost(Math.max(warningSeen, Math.min(wall, warningSeen + MAX_SENSOR_AGE_MS)));
        }
        /** A reading of the warning code taken at wall time {@code at}: opens, extends or ends an occurrence. */
        void warning(double value, long at) {
            if (value < 0 || value > 255 || value != Math.rint(value)) return;
            int code = (int) value;
            if (warningCode != 0) at = Math.max(at, warningSeen);
            if (code == warningCode) { if (code != 0) warningSeen = at; return; }
            // Only a listed occurrence may take a flicker back (past MAX_WARNING_CODES it was only counted).
            if (warningCode != 0) { warningClosedByReading = listWarning(new WarningCode(warningCode, warningStart, at - warningStart, false)); warningCode = 0; }
            if (code == 0) return;
            WarningCode last = warnings.isEmpty() ? null : warnings.get(warnings.size() - 1);
            if (warningClosedByReading && last != null && last.code == code && at - (last.startWallMs + last.durationMs) < WARNING_MERGE_MS) {
                // A flicker: the same code back within a second of clearing continues its occurrence.
                warnings.remove(warnings.size() - 1); warningStart = last.startWallMs;
            } else warningStart = at;
            warningCode = code; warningSeen = at;
        }
        /** The link, clock or recording broke while a code showed: its occurrence ends at {@code end}. */
        void warningLost(long end) {
            if (warningCode == 0) return;
            listWarning(new WarningCode(warningCode, warningStart, end - warningStart, false));
            warningCode = 0; warningClosedByReading = false;
        }
        /** Lists an ended occurrence, or past MAX_WARNING_CODES counts it; true when it was listed. */
        private boolean listWarning(WarningCode code) {
            warningClosedByReading = false;
            if (warnings.size() < MAX_WARNING_CODES) { warnings.add(code); return true; }
            warningsOmitted++;
            return false;
        }
        /** The listed occurrences, and the one still showing (to the end). */
        List<WarningCode> warningCodes() {
            if (warnings.isEmpty() && warningCode == 0) return Collections.<WarningCode>emptyList();
            ArrayList<WarningCode> all = new ArrayList<WarningCode>(warnings);
            if (warningCode != 0 && all.size() < MAX_WARNING_CODES) all.add(new WarningCode(warningCode, warningStart, warningSeen - warningStart, true));
            return Collections.unmodifiableList(all);
        }
        void heartbeat(long wall, long mono) { advance(wall, mono); breakAnchor(); closeFast(); }
        void stop(long wall, long mono) { advance(wall, mono); stopped = true; breakAnchor(); closeFast(); }
        void accept(long wall, long mono, Map<String, Sample> m) {
            long previousMono = lastMono;
            long dt = advance(wall, mono);
            // A reading after a gap: it reconnected (covered).
            if (gapOpen) { gapReconnected = true; gapOpen = false; openGapSwitchedOff = false; }
            boolean sameClock = mono >= previousMono;
            // Each new warning code reading once, at the time it was taken (its sample's age taken off).
            Double warning = number(m, WARNING_KEY, mono);
            if (warning != null) {
                long taken = m.get(WARNING_KEY).updatedMonoMs;
                if (taken != warningReading) { warningReading = taken; warning(warning, Math.max(startWall, wall - (mono - taken))); }
            }
            // No fresh reading (the home reports stopped while the link stays): Volt can't see the code any more, so its
            // occurrence ends at its last fresh reading, not at a later value or the stop (#992 round 1, F02).
            else warningLost(warningSeen);
            Double voltage = number(m, "voltage_v", mono), current = number(m, "current_a", mono);
            if (voltage != null && (voltage <= 0 || voltage > 200)) voltage = null;
            if (current != null && Math.abs(current) > 500) current = null;
            boolean signPresentBefore = currentSign.present(), signKnownBefore = currentSign.everKnown();
            Sample signSample = m.get("current_sign_state");
            if (signSample != null && finite(signSample.number)) currentSign.signState(signSample.number);
            if (current != null) currentSign.current(current);
            // Time before a first sign state belongs to it: a scooter that starts answering 254 was never confirmed.
            if (!signPresentBefore && currentSign.latestUnknown()) {
                heldMs += confirmedMs; heldDrawWh += drawWh; heldRegeneratedWh += regeneratedWh;
                confirmedMs = 0; drawWh = regeneratedWh = 0;
            }
            boolean signUnknown = currentSign.latestUnknown();
            Sample vs = m.get("voltage_v"), cs = m.get("current_a");
            Double power = voltage != null && current != null && vs.updatedMonoMs == cs.updatedMonoMs
                    && vs.sourceCmd == cs.sourceCmd ? voltage * current : null;
            Double speed = number(m, "speed_kmh", mono);
            if (speed != null && (speed < 0 || speed > 200)) speed = null;
            Double soc = number(m, "battery_percent", mono);
            if (soc != null && (soc < 0 || soc > 100)) soc = null;
            Double odo = number(m, "odometer_km", mono);
            if (odo != null && odo < 0) odo = null;
            Double temperature = number(m, "temperature_c", mono);
            boolean moved = motion(this, m, mono, odo);
            if (temperature != null && (temperature < -60 || temperature > 150)) temperature = null;
            if (soc != null) { if (startSoc == null) startSoc = soc; endSoc = soc; }
            if (voltage != null) { if (startVoltage == null) startVoltage = voltage;
                minVoltage = min(minVoltage, voltage); maxVoltage = max(maxVoltage, voltage); }
            if (temperature != null) { minTemperature = min(minTemperature, temperature); maxTemperature = max(maxTemperature, temperature); }
            if (odo != null) odoReadings++;
            if (odo != null) { if (startOdo == null) startOdo = odo;
                if (endOdo != null && odo + 0.000001 < endOdo) odometerReset = true; endOdo = odo; }
            if (speed != null) maxSpeed = max(maxSpeed, speed);
            if (power != null) peakPower = max(peakPower, Math.abs(power));
            if (current != null) maxCurrent = max(maxCurrent, Math.abs(current));
            boolean shortInterval = sameClock && dt > 0 && dt <= MAX_INTEGRATION_INTERVAL_MS;
            if (shortInterval && previousPower != null && power != null) {
                double[] energy = segmentEnergy(previousPower, power, dt);
                double throughput = energy[0] + energy[1];
                throughputWh += throughput; electricalMs += dt;
                if (previousSpeed == null || speed == null) {
                    unknownMotionThroughputWh += throughput; unknownMotionElectricalMs += dt;
                } else if ((previousSpeed + speed) / 2 > 0.5) {
                    movingThroughputWh += throughput; movingElectricalMs += dt;
                } else { stationaryThroughputWh += throughput; stationaryElectricalMs += dt; }
                double draw = direction == CurrentDirection.POSITIVE_IS_DRAW ? energy[0] : energy[1];
                double regen = direction == CurrentDirection.POSITIVE_IS_DRAW ? energy[1] : energy[0];
                if (direction == CurrentDirection.UNCONFIRMED) unconfirmedMs += dt;
                else if (previousSignUnknown || signUnknown) {
                    // Into or out of an unknown state: the interval's energy mixes readings from it.
                    if (signKnownBefore) unconfirmedMs += dt;
                    else { heldMs += dt; heldDrawWh += draw; heldRegeneratedWh += regen; }
                } else { confirmedMs += dt; drawWh += draw; regeneratedWh += regen; }
            }
            // A first 0 or 1 settles what was held: confirmed only if the value's own sign bit had shown a negative.
            if (!signKnownBefore && currentSign.everKnown() && heldMs > 0) {
                if (currentSign.sawNegative()) { confirmedMs += heldMs; drawWh += heldDrawWh; regeneratedWh += heldRegeneratedWh; }
                else unconfirmedMs += heldMs;
                heldMs = 0; heldDrawWh = heldRegeneratedWh = 0;
            }
            previousSignUnknown = signUnknown;
            if (shortInterval && previousSpeed != null && speed != null) {
                double distance = (previousSpeed + speed) / 2 * dt / 3600000.0;
                speedDistance += distance; speedMs += dt;
                if ((previousSpeed + speed) / 2 > 0.5) { movingMs += dt; movingDistance += distance; }
                else stationaryMs += dt;
            }
            // Coverage (covered): a speed sample the integrator couldn't join to the one before is a skipped interval.
            if (speed != null) {
                if (firstSpeed < 0) { firstSpeed = elapsed; firstSpeedKmh = speed; }
                else if (!(shortInterval && previousSpeed != null)) speedSkipped = true;
                lastSpeed = elapsed; lastSpeedKmh = speed;
                lastSpeedMeasured = Math.max(firstSpeed, elapsed - (mono - m.get(SPEED_KEY).updatedMonoMs));
            }
            if (dt > MAX_INTEGRATION_INTERVAL_MS && samples > 0) gaps++;
            previousPower = power; previousSpeed = speed; samples++;
            Double chargingState = number(m, "charging_state", mono);
            // Any fresh, valid scooter value this ride records moves the shown end, not only the energy inputs.
            if (voltage != null || current != null || speed != null || soc != null || odo != null
                    || temperature != null || chargingState != null) {
                readingWall = wall; readingMono = mono; readingElapsed = elapsed; readingGaps = gaps;
            }
            if (moved) { motionWall = wall; motionElapsed = elapsed; motionGaps = gaps; speedAtMotion = lastSpeedMeasured; skippedAtMotion = speedSkipped; }
            Point point = new Point(wall, mono, elapsed, (int)Math.min(Integer.MAX_VALUE, gaps), voltage, power, speed, soc, odo, chargingState, speedMs,
                    temperature);
            // FAST rows after this frame map onto its clocks (fast()); a new segment starts where accept() numbers one.
            closeFast();
            if (frameGaps < 0 || gaps != frameGaps) segmentStartMono = mono;
            frameGaps = gaps; frameMono = mono; frameElapsed = elapsed; frameSegment = point.segment;
            if (keepAllPoints) {
                speedReads.add(speed != null ? m.get(SPEED_KEY).updatedMonoMs : Long.MIN_VALUE);
                electricalReads.add(voltage != null ? vs.updatedMonoMs : Long.MIN_VALUE);
            }
            lastPoint = point;
            if (rangeInspector != null) rangeInspector.accept(point);
            if (keepAllPoints) points.add(point);
            else if ((samples - 1) % pointStride == 0) {
                if (points.size() >= MAX_TREND_POINTS) {
                    // Halving: each dropped point's missing readings and temperature go to the kept ones beside it.
                    for (int i = points.size() - 2; i > 0; i -= 2) {
                        Point dropped = points.remove(i);
                        points.set(i, keepThinned(points, i - 1, points.get(i), dropped.missingLive(), dropped.temperatureC != null ? dropped : null));
                    }
                    pointStride *= 2;
                }
                lastPoint = point = keepThinned(points, points.size() - 1, point, thinnedMissing, thinnedWarm);
                thinnedMissing = 0; thinnedWarm = null;
                points.add(point);
            } else {
                thinnedMissing |= point.missingLive();
                if (point.temperatureC != null) thinnedWarm = point;
            }
        }
    }

    /**
     * Rule 3's motion, judged from the journal so a reload agrees: a new speed or driving-status push
     * (speed above 0 or status 1), or the odometer or trip above its previous fresh value. Call before
     * endOdo moves.
     */
    private static boolean motion(Accumulator a, Map<String, Sample> m, long mono, Double odo) {
        boolean moved = false;
        Double speed = number(m, SPEED_KEY, mono), driving = number(m, DRIVING_KEY, mono);
        Sample push = m.get(speed != null ? SPEED_KEY : DRIVING_KEY);
        if (push != null && (speed != null || driving != null) && push.updatedMonoMs != a.motionPush) {
            a.motionPush = push.updatedMonoMs;
            moved = speed != null && speed > 0 && speed <= 200 || driving != null && driving == 1;
        }
        if (odo != null && a.endOdo != null && odo > a.endOdo + 0.000001) moved = true;
        Double trip = number(m, TRIP_KEY, mono);
        if (trip != null && trip >= 0) { if (a.previousTrip != null && trip > a.previousTrip + 0.000001) moved = true; a.previousTrip = trip; }
        return moved;
    }
    private static final String SPEED_KEY = "speed_kmh", DRIVING_KEY = "driving_status";
    /** Journal keys rule 3 also reads live (ScooterService), so both sides judge the same readings. */
    static final String ODOMETER_KEY = "odometer_km", TRIP_KEY = "trip_km";

    /*
     * The saved form of a finished journal's analysis (RideSummaryStore). The summary is kept as the replay's final
     * accumulator state, so new Summary(state) derives every field exactly as a replay does; the preview is the
     * replay's own 600 points. Fields are written in a fixed order: add new state to both methods together and bump
     * RideSummaryStore.ANALYSIS_VERSION. RideSummaryStoreTest checks every Summary and Point field against a replay.
     */
    private static byte[] encodeState(Accumulator a) throws IOException {
        java.io.ByteArrayOutputStream bytes = new java.io.ByteArrayOutputStream(640);
        java.io.DataOutputStream out = new java.io.DataOutputStream(bytes);
        out.writeUTF(a.id); out.writeUTF(a.scooterId); out.writeUTF(a.label); out.writeUTF(a.notes);
        out.writeUTF(a.stopReason == null ? "" : a.stopReason); out.writeUTF(a.direction.name());
        out.writeBoolean(a.stopped); out.writeBoolean(a.recovered); out.writeBoolean(a.odometerReset);
        out.writeByte(a.currentSign.state());
        for (long value : new long[] {a.startWall, a.startMono, a.lastWall, a.lastMono, a.elapsed, a.electricalMs, a.speedMs,
                a.movingMs, a.stationaryMs, a.samples, a.gaps, a.clockDiscontinuities, a.directionChanges, a.confirmedMs,
                a.unconfirmedMs, a.pointStride, a.movingElectricalMs, a.stationaryElectricalMs, a.unknownMotionElectricalMs,
                a.readingWall, a.readingMono, a.readingElapsed, a.readingGaps, a.heldMs}) out.writeLong(value);
        for (Double value : new Double[] {a.startSoc, a.endSoc, a.startVoltage, a.minVoltage, a.maxVoltage, a.minTemperature,
                a.maxTemperature, a.startOdo, a.endOdo, a.maxSpeed, a.peakPower, a.maxCurrent}) writeOptional(out, value);
        for (double value : new double[] {a.throughputWh, a.drawWh, a.regeneratedWh, a.speedDistance, a.movingDistance,
                a.movingThroughputWh, a.stationaryThroughputWh, a.unknownMotionThroughputWh, a.heldDrawWh, a.heldRegeneratedWh}) out.writeDouble(value);
        // Rule 3's last motion (the no-motion stop's shown end); a finished journal needs no other motion state.
        for (long value : new long[] {a.motionWall, a.motionElapsed, a.motionGaps}) out.writeLong(value);
        out.flush(); return bytes.toByteArray();
    }
    /** The finished state saved by encodeState, or null when it is for another ride or not finished. */
    private static Accumulator decodeState(byte[] data, String expectedId) throws IOException {
        java.io.DataInputStream in = new java.io.DataInputStream(new java.io.ByteArrayInputStream(data));
        String id = in.readUTF(), scooterId = in.readUTF(), label = in.readUTF(), notes = in.readUTF(), stopReason = in.readUTF();
        CurrentDirection direction = CurrentDirection.valueOf(in.readUTF());
        boolean stopped = in.readBoolean(), recovered = in.readBoolean(), odometerReset = in.readBoolean();
        int currentSignState = in.readByte();
        long[] l = new long[24];
        for (int i = 0; i < l.length; i++) l[i] = in.readLong();
        Double[] d = new Double[12];
        for (int i = 0; i < d.length; i++) d[i] = readOptional(in);
        double[] e = new double[10];
        for (int i = 0; i < e.length; i++) e[i] = in.readDouble();
        long[] still = new long[3];
        for (int i = 0; i < still.length; i++) still[i] = in.readLong();
        if (in.read() != -1) throw new IOException("trailing");
        if (!id.equals(expectedId) || !stopped) return null;
        Accumulator a = new Accumulator(id, scooterId, label, l[0], l[1]);
        a.notes = notes; a.stopReason = stopReason; a.direction = direction; a.currentSign.restore(currentSignState);
        a.stopped = true; a.recovered = recovered; a.odometerReset = odometerReset;
        a.lastWall = l[2]; a.lastMono = l[3]; a.elapsed = l[4]; a.electricalMs = l[5]; a.speedMs = l[6]; a.movingMs = l[7];
        a.stationaryMs = l[8]; a.samples = l[9]; a.gaps = l[10]; a.clockDiscontinuities = l[11]; a.directionChanges = l[12];
        a.confirmedMs = l[13]; a.unconfirmedMs = l[14]; a.pointStride = l[15]; a.movingElectricalMs = l[16];
        a.stationaryElectricalMs = l[17]; a.unknownMotionElectricalMs = l[18]; a.readingWall = l[19]; a.readingMono = l[20];
        a.readingElapsed = l[21]; a.readingGaps = l[22]; a.heldMs = l[23];
        a.startSoc = d[0]; a.endSoc = d[1]; a.startVoltage = d[2]; a.minVoltage = d[3]; a.maxVoltage = d[4];
        a.minTemperature = d[5]; a.maxTemperature = d[6]; a.startOdo = d[7]; a.endOdo = d[8]; a.maxSpeed = d[9];
        a.peakPower = d[10]; a.maxCurrent = d[11];
        a.throughputWh = e[0]; a.drawWh = e[1]; a.regeneratedWh = e[2]; a.speedDistance = e[3]; a.movingDistance = e[4];
        a.movingThroughputWh = e[5]; a.stationaryThroughputWh = e[6]; a.unknownMotionThroughputWh = e[7]; a.heldDrawWh = e[8]; a.heldRegeneratedWh = e[9];
        a.motionWall = still[0]; a.motionElapsed = still[1]; a.motionGaps = still[2];
        // The saved state keeps no warning codes (its layout is shared with the iPhone): withWarningCodes replays the journal.
        a.warningsKnown = false;
        return a;
    }
    /**
     * Column by column, so deflate finds the repeats: each clock is a difference from the previous point, and each
     * reading is its bits XORed with the previous point's reading of the same kind (exact, unlike rounding).
     */
    private static byte[] encodePoints(List<Point> points) throws IOException {
        java.io.ByteArrayOutputStream bytes = new java.io.ByteArrayOutputStream(64 + points.size() * 64);
        java.io.DataOutputStream out = new java.io.DataOutputStream(bytes);
        int n = points.size();
        out.writeInt(n);
        long previous = 0;
        for (Point p : points) { out.writeLong(p.wallMs - previous); previous = p.wallMs; }
        previous = 0;
        for (Point p : points) { out.writeLong(p.monotonicMs - previous); previous = p.monotonicMs; }
        previous = 0;
        for (Point p : points) { out.writeLong(p.elapsedMs - previous); previous = p.elapsedMs; }
        previous = 0;
        for (Point p : points) { out.writeLong(p.speedCoverageMs - previous); previous = p.speedCoverageMs; }
        int segment = 0;
        for (Point p : points) { out.writeInt(p.segment - segment); segment = p.segment; }
        for (int k = 0; k < 6; k++) {
            long bits = 0;
            for (Point p : points) {
                Double value = reading(p, k);
                out.writeBoolean(value != null);
                if (value != null) { long now = Double.doubleToRawLongBits(value); out.writeLong(now ^ bits); bits = now; }
            }
        }
        out.flush(); return bytes.toByteArray();
    }
    private static Double reading(Point p, int k) {
        return k == 0 ? p.voltageV : k == 1 ? p.powerW : k == 2 ? p.speedKmh : k == 3 ? p.batteryPercent : k == 4 ? p.odometerKm : p.chargingState;
    }
    private static List<Point> decodePoints(byte[] data) throws IOException {
        java.io.DataInputStream in = new java.io.DataInputStream(new java.io.ByteArrayInputStream(data));
        int n = in.readInt();
        if (n < 0 || n > MAX_TREND_POINTS) throw new IOException("size");
        long[][] clocks = new long[4][n];
        for (long[] column : clocks) { long value = 0; for (int i = 0; i < n; i++) column[i] = value += in.readLong(); }
        int[] segments = new int[n];
        int segment = 0;
        for (int i = 0; i < n; i++) segments[i] = segment += in.readInt();
        Double[][] readings = new Double[6][n];
        for (Double[] column : readings) {
            long bits = 0;
            for (int i = 0; i < n; i++) if (in.readBoolean()) { bits ^= in.readLong(); column[i] = Double.longBitsToDouble(bits); }
        }
        if (in.read() != -1) throw new IOException("trailing");
        ArrayList<Point> points = new ArrayList<>(n);
        for (int i = 0; i < n; i++)
            points.add(new Point(clocks[0][i], clocks[1][i], clocks[2][i], segments[i], readings[0][i], readings[1][i],
                    readings[2][i], readings[3][i], readings[4][i], readings[5][i], clocks[3][i]));
        return Collections.unmodifiableList(points);
    }
    private static void writeOptional(java.io.DataOutputStream out, Double value) throws IOException {
        out.writeBoolean(value != null); if (value != null) out.writeDouble(value);
    }
    private static Double readOptional(java.io.DataInputStream in) throws IOException {
        return in.readBoolean() ? Double.valueOf(in.readDouble()) : null;
    }

    // Exact trapezoidal signed energy, split at zero when direction reverses.
    private static double[] segmentEnergy(double a, double b, long dt) {
        double factor = dt / 3600000.0;
        if (a >= 0 && b >= 0) return new double[] {(a + b) * factor / 2, 0};
        if (a <= 0 && b <= 0) return new double[] {0, -(a + b) * factor / 2};
        double magnitude = Math.abs(a) + Math.abs(b);
        double first = a * a / magnitude * factor / 2;
        double second = b * b / magnitude * factor / 2;
        return a > 0 ? new double[] {first, second} : new double[] {second, first};
    }
    private static Double number(Map<String, Sample> m, String key, long mono) {
        Sample sample = m.get(key);
        return sample != null && finite(sample.number) && sample.updatedMonoMs >= 0
                && mono >= sample.updatedMonoMs && mono - sample.updatedMonoMs <= MAX_SENSOR_AGE_MS
                ? sample.number : null;
    }

    private static Accumulator read(File file) throws IOException { return read(file, false); }
    private static Accumulator read(File file, boolean keepAll) throws IOException { return read(file, keepAll, null); }
    private static Accumulator read(File file, boolean keepAll, LearnedRangeEstimate.Inspector inspector) throws IOException {
        if (!file.isFile()) return null;
        replays.incrementAndGet();
        Runnable hook = replayHook; if (hook != null) hook.run();
        String id = file.getName().substring(0, file.getName().length() - 4);
        Reader reader = new BufferedReader(new InputStreamReader(new FileInputStream(file), "UTF-8"));
        return read(id, reader, keepAll, inspector);
    }
    /** One replay of a journal from a reader this call closes; `id` is the ride's (its file name). */
    private static Accumulator read(String id, Reader reader, boolean keepAll, LearnedRangeEstimate.Inspector inspector) throws IOException {
        Accumulator a = null;
        Map<String, Sample> pending = null;
        String pendingFrame = null;
        long pendingWall = 0, pendingMono = 0;
        int expectedSensors = -1;
        try {
            List<String> r;
            while ((r = csvRecord(reader)) != null) {
                if (Thread.currentThread().isInterrupted()) throw new java.io.InterruptedIOException("Ride loading canceled");
                if (keepAll) checkDetailMemory();
                boolean fastRow = r.size() == 15 && "1".equals(r.get(0)) && FAST_ROW.equals(r.get(1));
                // Anything but a FAST row closes the FAST rows after a COMMIT (Accumulator.fast).
                if (a != null && !fastRow) a.closeFast();
                if (r.size() != 15 || !"1".equals(r.get(0))) { pending = null; continue; }
                if (fastRow) {
                    // Placement first, then its own parse: a FAST row never touches a frame (pending stays, as older
                    // readers leave it for an event they don't know), and one that doesn't parse is ignored on its own
                    // (#1053 round 1, F08). Only one right after a COMMIT (fastOpen) can count.
                    if (a != null && !a.stopped && a.fastOpen) {
                        try {
                            if (r.get(7).length() > 0 && r.get(11).length() > 0)
                                a.fast(r.get(5), r.get(6), Double.parseDouble(r.get(7)), Integer.parseInt(r.get(10)), Long.parseLong(r.get(4)), Long.parseLong(r.get(11)));
                        } catch (NumberFormatException ignored) { }
                    }
                    continue;
                }
                String event = r.get(1);
                try {
                    long wall = Long.parseLong(r.get(3)), mono = Long.parseLong(r.get(4));
                    if (a == null && acceptedStartRecord(r)) {
                        a = new Accumulator(id, r.get(6), r.get(8), wall, mono);
                        if (keepAll) a.keepAll();
                        a.rangeInspector = inspector;
                        a.direction = direction(r.get(13));
                    } else if (a != null && "RENAME".equals(event)) {
                        a.label = trim(r.get(14), 200);
                    } else if (a != null && !a.stopped) {
                        if ("BEGIN".equals(event)) {
                            pending = new LinkedHashMap<String, Sample>(); pendingFrame = r.get(5);
                            pendingWall = wall; pendingMono = mono;
                            expectedSensors = r.get(7).length() == 0 ? -1 : Integer.parseInt(r.get(7));
                        } else if ("SENSOR".equals(event) && pending != null && pendingFrame.equals(r.get(5))
                                && pendingWall == wall && pendingMono == mono && pending.size() < MAX_METRICS) {
                            Double value = r.get(7).length() == 0 ? null : Double.valueOf(r.get(7));
                            pending.put(r.get(6), new Sample(value, r.get(8), r.get(9), Integer.parseInt(r.get(10)), Long.parseLong(r.get(11))));
                        } else if ("COMMIT".equals(event) && pending != null && pendingFrame.equals(r.get(5))
                                && pendingWall == wall && pendingMono == mono
                                && (expectedSensors < 0 || expectedSensors == pending.size())
                                && (r.get(7).length() == 0 || Integer.parseInt(r.get(7)) == pending.size())) {
                            a.accept(wall, mono, pending); pending = null;
                            a.committed(r.get(5));
                        } else if ("GAP".equals(event)) { a.gap(wall, mono); pending = null; }
                        else if ("HEARTBEAT".equals(event)) { a.heartbeat(wall, mono); pending = null; }
                        else if ("RECOVER".equals(event)) { a.recover(); pending = null; }
                        else if ("STOP".equals(event)) { a.stop(wall, mono); a.stopReason = trim(r.get(14), MAX_STOP_DETAILS); pending = null; }
                        else if ("NOTE".equals(event)) a.notes = r.get(14);
                        else if (CHARGE_ROW.equals(event)) a.chargeExemption = trim(r.get(14), 40);
                        else if ("DIRECTION".equals(event)) { CurrentDirection changed = direction(r.get(13)); if (changed != a.direction && a.samples > 0) a.directionChanges++; a.direction = changed; a.breakAnchor(); }
                    }
                } catch (NumberFormatException ignored) { pending = null; }
            }
        } finally { reader.close(); }
        return a;
    }
    /**
     * True only when the journal ends with a STOP row followed by nothing but whole RENAME rows, the only rows Volt
     * appends after STOP. A full replay of such a journal finds it finished (or unreadable without a START), never
     * unfinished. Quotes, carriage returns, a partial last row or any other event return false, so the caller replays.
     */
    static boolean endsFinished(File file) { return finishedStop(file) != null; }
    /** The STOP row's columns when the journal {@linkplain #endsFinished ends finished}, otherwise null. */
    private static String[] finishedStop(File file) {
        try (java.io.RandomAccessFile in = new java.io.RandomAccessFile(file, "r")) {
            long length = in.length();
            int window = (int) Math.min(length, 16384);
            if (window == 0) return null;
            byte[] tail = new byte[window];
            in.seek(length - window); in.readFully(tail);
            String text = new String(tail, "UTF-8");
            if (!text.endsWith("\n")) return null;
            String[] lines = text.substring(0, text.length() - 1).split("\n", -1);
            // The window's first line may start mid-row; it is never trusted.
            int first = window < length ? 1 : 0;
            for (int i = lines.length - 1; i >= first; i--) {
                String line = lines[i];
                if (line.indexOf('"') >= 0 || line.indexOf('\r') >= 0) return null;
                String[] f = line.split(",", -1);
                if (f.length != 15 || !"1".equals(f[0])) return null;
                if ("RENAME".equals(f[1])) continue;
                if (!"STOP".equals(f[1])) return null;
                Long.parseLong(f[3]); Long.parseLong(f[4]);
                return f;
            }
            return null;
        } catch (IOException | RuntimeException unreadable) { return null; }
    }
    /** Read a staged journal without recovery or any writes to its containing folder. */
    static Summary inspectJournal(File source) throws IOException {
        Accumulator parsed = read(source);
        if (parsed == null || !parsed.stopped) throw new IOException("The backup contains an unfinished or unreadable ride.");
        return new Summary(parsed);
    }
    /**
     * inspectJournal for the restore's own checks (2.0.9): the same replay, read without BufferedReader's per-character
     * lock (PlainReader), on any thread. Throws for a ride inspectJournal refuses; the restore only lists it as unreadable.
     */
    static Summary inspectStaged(File source) throws IOException {
        if (!source.isFile()) throw new java.io.FileNotFoundException();
        String name = source.getName();
        Accumulator parsed = read(name.substring(0, name.length() - 4), new PlainReader(new InputStreamReader(new FileInputStream(source), StandardCharsets.UTF_8)), false, null);
        if (parsed == null || !parsed.stopped) throw new java.io.EOFException();
        return new Summary(parsed);
    }

    /** A journal's scooter and START clocks, read from its first records only; null if unreadable.
     * With the scooter, the two clocks identify one recording even under another UUID. */
    static final class Start { final String scooterId; final long wallMs, monotonicMs;
        Start(String scooter, long wall, long mono) { scooterId = scooter; wallMs = wall; monotonicMs = mono; } }
    static Start start(File source) {
        try (Reader in = new BufferedReader(new InputStreamReader(new FileInputStream(source), "UTF-8"))) {
            List<String> record;
            for (int i = 0; i < 4 && (record = csvRecord(in)) != null; i++)
                if (acceptedStartRecord(record)) return new Start(record.get(6), Long.parseLong(record.get(3)), Long.parseLong(record.get(4)));
        } catch (IOException | RuntimeException unreadable) { return null; }
        return null;
    }

    /** The reader ignores unsupported schemas and START records with invalid clocks. */
    private static boolean acceptedStartRecord(List<String> record) {
        if (record.size() != 15 || !"1".equals(record.get(0)) || !"START".equals(record.get(1))) return false;
        try {
            Long.parseLong(record.get(3)); Long.parseLong(record.get(4));
            return true;
        } catch (NumberFormatException ignored) { return false; }
    }

    /** Only used on private staging after the rider explicitly chooses a destination scooter. */
    static void reassignJournal(File source, String profile) throws IOException { reassignJournal(source, source, profile); }
    /** The journal at `source` (the stage's kept original, 2.0.9), rewritten for `profile` into `destination`'s place. */
    static void reassignJournal(File source, File destination, String profile) throws IOException { reassignJournal(source, destination, profile, null); }
    /**
     * reassignJournal, and with `own`: true when writing the result back for `own` gives `source` byte for byte (its first
     * accepted START named `own`, and its bytes are its records as csvRow writes them, which a journal Volt wrote always
     * is), so a restore's stage needn't keep the source to get it back (#1042 r1 F03, Android's port). Checked by digest
     * in the same read, before the rename; false whenever it can't tell.
     */
    static boolean reassignJournal(File source, File destination, String profile, String own) throws IOException { return reassignJournal(source, destination, profile, own, null); }
    /**
     * reassignJournal with `own`, and a `mark` created (new and empty) before the result is installed when it says true, so
     * a journal written that way never stands without its mark (#1054 r1 F06). A mark that can't be created refuses the
     * write before the install; an install that fails removes the mark again.
     */
    static boolean reassignJournal(File source, File destination, String profile, String own, File mark) throws IOException {
        destination(profile);
        File temporary = new File(source.getPath() + ".mapping");
        Mapped mapped;
        try (FileOutputStream bytes = new FileOutputStream(temporary)) {
            OutputStream out = new java.io.BufferedOutputStream(bytes, 1 << 16);
            mapped = mapRecords(source, profile, own != null, out);
            out.flush(); bytes.getFD().sync();
        } catch (IOException failure) { temporary.delete(); throw failure; }
        boolean reversible = own != null && own.equals(mapped.scooter) && mapped.canonical != null && mapped.raw != null
                && mapped.canonicalSize == mapped.rawSize && MessageDigest.isEqual(mapped.canonical, mapped.raw);
        boolean marked = false;
        try {
            if (mapped.scooter == null || !profile.equals(inspectStaged(temporary).scooterId)) throw notAssociated();
            if (reversible && mark != null) { if (!mark.createNewFile()) throw notAssociated(); marked = true; }
            if (!temporary.renameTo(destination)) throw notAssociated();
        } catch (IOException failure) { temporary.delete(); if (marked) mark.delete(); throw failure; }
        return reversible;
    }
    /**
     * Whether a journal's bytes are its records as csvRow writes them (as every journal Volt wrote is), from its bytes
     * alone, without parsing them (#1054 r1 F04): before a review writes, it reserves the space of each copy it will keep
     * (rewrite() keeps the journal of a ride whose bytes writing back can't give). An estimate only: the rewrite's own
     * digest decides what is kept, and a review that runs out of space anyway is refused for space. False for a quoted
     * field csvRow wouldn't quote, a CR outside quotes (CRLF), a partial last row, or bytes that aren't UTF-8.
     */
    static boolean canonical(File journal) throws IOException {
        // 0: a field's start; 1: in a plain field; 2: in quotes; 3: a quote in quotes (the end, or the first of two).
        int state = 0, more = 0, last = -1; boolean needs = false;
        byte[] buffer = new byte[1 << 16];
        try (InputStream in = new FileInputStream(journal)) {
            for (int n; (n = in.read(buffer)) > 0; ) for (int i = 0; i < n; i++) {
                int b = buffer[i] & 0xff; last = b;
                if (more > 0) { if ((b & 0xc0) != 0x80) return false; more--; continue; }
                if (b >= 0x80) {
                    if (b >= 0xc2 && b <= 0xdf) more = 1; else if (b >= 0xe0 && b <= 0xef) more = 2; else if (b >= 0xf0 && b <= 0xf4) more = 3; else return false;
                    if (state == 3) return false;
                    if (state == 0) state = 1;
                    continue;
                }
                if (state == 2) { if (b == '"') state = 3; else if (b == ',' || b == '\n' || b == '\r') needs = true; }
                else if (state == 3) {
                    if (b == '"') { state = 2; needs = true; }
                    else if ((b == ',' || b == '\n') && needs) state = 0;
                    else return false;
                }
                else if (b == ',' || b == '\n') state = 0;
                else if (b == '\r') return false;
                else if (b == '"') { if (state == 1) return false; state = 2; needs = false; }
                else state = 1;
            }
        }
        return state == 0 && more == 0 && last == '\n';
    }
    /**
     * The size and SHA-256 (RideArchive.digest's) of the journal reassignJournal would write for `profile`, written nowhere:
     * a ride this phone has already is compared as it would be restored, without a second copy in the stage (#1042 r1
     * F03). Refused as reassignJournal refuses a journal with no START to name. reassignJournal's last check (the written
     * file replays to its STOP) has no file to read here: staging lists only journals that replay to their STOP, and the
     * ride is never added (this phone has it), so a review compares it rather than refusing.
     */
    static Digest reassignedDigest(File source, String profile) throws IOException {
        destination(profile);
        MessageDigest hash = sha256(); long[] size = {0};
        OutputStream sink = new OutputStream() {
            @Override public void write(int b) { hash.update((byte) b); size[0]++; }
            @Override public void write(byte[] b, int off, int len) { hash.update(b, off, len); size[0] += len; }
        };
        Mapped mapped = mapRecords(source, profile, false, sink);
        if (mapped.scooter == null) throw notAssociated();
        return new Digest(size[0], hash.digest());
    }
    /** A scooter a journal can be written for: refused as the rider's choice otherwise. */
    private static void destination(String profile) throws IOException {
        if (profile == null || profile.isEmpty() || profile.length() > 160)
            throw new IOException("Choose a destination scooter.");
    }
    private static IOException notAssociated() { return new IOException("Could not associate the restored ride."); }
    /** A journal's size and SHA-256. */
    static final class Digest {
        final long size; final byte[] sha256;
        Digest(long size, byte[] sha256) { this.size = size; this.sha256 = sha256; }
        boolean matches(long size, byte[] sha256) { return this.size == size && MessageDigest.isEqual(this.sha256, sha256); }
    }
    /** What mapRecords met: the replaced START's own scooter (null: none was replaced) and, when asked, the size and
     * SHA-256 of the source as read and of its records written back as they were. */
    private static final class Mapped { String scooter; byte[] canonical, raw; long canonicalSize, rawSize; }
    /**
     * The records of `source`, read as reassignJournal always read them (UTF-8, RFC 4180), with the first accepted START's
     * scooter replaced by `profile`, written as csvRow writes them into `out`. `canonical`: also the digest of the source's
     * bytes as read and of each record as csvRow writes it unchanged.
     */
    private static Mapped mapRecords(File source, String profile, boolean canonical, OutputStream out) throws IOException {
        Mapped result = new Mapped();
        MessageDigest raw = canonical ? sha256() : null, rows = canonical ? sha256() : null;
        long[] rawSize = {0};
        InputStream file = new FileInputStream(source);
        InputStream counted = !canonical ? file : new java.io.FilterInputStream(file) {
            @Override public int read() throws IOException { int b = super.read(); if (b >= 0) { raw.update((byte) b); rawSize[0]++; } return b; }
            @Override public int read(byte[] b, int off, int len) throws IOException { int n = super.read(b, off, len); if (n > 0) { raw.update(b, off, n); rawSize[0] += n; } return n; }
            @Override public long skip(long n) throws IOException { throw new IOException("skip"); }
        };
        try (Reader in = new BufferedReader(new InputStreamReader(counted, "UTF-8"))) {
            List<String> record;
            while ((record = csvRecord(in)) != null) {
                byte[] row = csvRow(record).getBytes(StandardCharsets.UTF_8);
                if (rows != null) { rows.update(row); result.canonicalSize += row.length; }
                if (result.scooter == null && acceptedStartRecord(record)) {
                    result.scooter = record.get(6);
                    record.set(6, profile);
                    row = csvRow(record).getBytes(StandardCharsets.UTF_8);
                }
                out.write(row);
            }
        }
        if (canonical) { result.canonical = rows.digest(); result.raw = raw.digest(); result.rawSize = rawSize[0]; }
        return result;
    }
    private static MessageDigest sha256() {
        try { return MessageDigest.getInstance("SHA-256"); } catch (java.security.NoSuchAlgorithmException missing) { throw new AssertionError(missing); }
    }

    private static CurrentDirection direction(String value) {
        try { return CurrentDirection.valueOf(value); }
        catch (IllegalArgumentException ignored) { return CurrentDirection.UNCONFIRMED; }
    }
    private File file(String id) {
        if (id == null || !id.matches("[a-fA-F0-9]{8}-[a-fA-F0-9]{4}-[a-fA-F0-9]{4}-[a-fA-F0-9]{4}-[a-fA-F0-9]{12}"))
            throw new IllegalArgumentException("Invalid ride ID");
        return new File(directory, id + ".csv");
    }
    private static boolean isJournal(File file) {
        return file.isFile() && file.getName().matches("[a-fA-F0-9]{8}-[a-fA-F0-9]{4}-[a-fA-F0-9]{4}-[a-fA-F0-9]{4}-[a-fA-F0-9]{12}\\.csv");
    }
    /** Remove an incomplete trailing frame before appending after a crash. */
    private static void repairTail(File file) throws IOException {
        File replacement = new File(file.getParentFile(), file.getName() + ".repair");
        Reader reader = new BufferedReader(new InputStreamReader(new FileInputStream(file), "UTF-8"));
        BufferedWriter writer;
        try { writer = new BufferedWriter(new OutputStreamWriter(new FileOutputStream(replacement), "UTF-8")); }
        catch (IOException | RuntimeException failed) { reader.close(); throw failed; }
        List<List<String>> pending = null;
        try {
            List<String> row;
            while ((row = csvRecord(reader)) != null) {
                if (row.size() != 15) continue;
                // A FAST row inside a frame (never written by Volt) is dropped, and the frame kept, as a replay ignores it
                // and keeps the frame (#1053 round 2, F04). Other rows Volt doesn't know still end the frame.
                if (pending != null && "1".equals(row.get(0)) && FAST_ROW.equals(row.get(1))) continue;
                if ("BEGIN".equals(row.get(1))) { pending = new ArrayList<List<String>>(); pending.add(row); }
                else if ("SENSOR".equals(row.get(1))) { if (pending != null && pending.size() <= MAX_METRICS) pending.add(row); }
                else if ("COMMIT".equals(row.get(1))) {
                    if (pending != null && pending.get(0).get(5).equals(row.get(5))) {
                        for (List<String> r : pending) writer.write(csvRow(r)); writer.write(csvRow(row));
                    }
                    pending = null;
                } else { pending = null; writer.write(csvRow(row)); }
            }
        } finally { reader.close(); writer.close(); }
        if (!replacement.renameTo(file)) throw new IOException("Could not recover interrupted ride journal");
    }
    /**
     * A write to the recording's journal failed and its tail hasn't been repaired since, so it may end in half a row or
     * half a frame: the next write repairs it first (the iPhone repairs at the stop: RideRecorder.repairBeforeStop).
     */
    private boolean tailTorn;
    /**
     * Where a failed FAST write's torn rows start (the end of their frame's COMMIT), when cutting them off right away
     * failed too; -1 otherwise. The next write cuts there instead of repairing, so no FAST row of that write survives
     * (sample() never counted them).
     */
    private long fastCut = -1;
    /** Test-only: how many of the next cuts fail (0, as always in the app: none). */
    static volatile int cutFailuresForTests = 0;
    private static void cutTo(File journal, long length) throws IOException {
        if (cutFailuresForTests > 0) { cutFailuresForTests--; throw new IOException("EIO"); } // Test-only (cutFailuresForTests).
        try (java.io.RandomAccessFile out = new java.io.RandomAccessFile(journal, "rw")) { if (out.length() > length) out.setLength(length); }
    }
    private void appendActive(String text) throws IOException { appendActive(text, false); }
    /**
     * Appends to the recording's journal. After a failed write ({@link #tailTorn}), or with checkTail (the stop) when the
     * journal doesn't end its last row, the tail is repaired first ({@link #endTornTail}), so the new rows are read as
     * their own. A failed write leaves the tail for the next one.
     */
    private void appendActive(String text, boolean checkTail) throws IOException {
        File journal = file(active.id);
        // Any row written closes the FAST rows after the last COMMIT; sample() opens them again after its frame.
        active.closeFast();
        try {
            if (fastCut >= 0 && journal.isFile()) { cutTo(journal, fastCut); fastCut = -1; tailTorn = false; }
            if (journal.isFile() && (tailTorn || checkTail && !endsWithNewline(journal))) endTornTail(journal);
            append(journal, text);
            tailTorn = false;
        } catch (IOException | RuntimeException failed) { tailTorn = true; throw failed; }
    }
    /**
     * Repairs a torn tail as the recovery at the next launch would (repairTail). The repair copies the journal, so it
     * can fail where a row alone fits (storage still nearly full): then no copy is left behind, and the torn row is cut
     * off in place instead, at the end of the last whole row as csvRecord reads it ({@link #wholeRowsEnd}). That needs
     * no room, and drops exactly the unended last row the recovery would drop. Nothing is patched onto it: a closed
     * quote or a newline would keep half a note (or half a character) as a real row (#958 r2 F02/F03). When even the
     * cut fails, this throws, the write after it never happens, and the STOP is left to Retry save or to the recovery
     * at the next launch.
     */
    private static void endTornTail(File journal) throws IOException {
        try { repairTail(journal); }
        catch (IOException | RuntimeException failed) {
            new File(journal.getPath() + ".repair").delete();
            long end = wholeRowsEnd(journal);
            try (java.io.RandomAccessFile out = new java.io.RandomAccessFile(journal, "rw")) { if (out.length() > end) out.setLength(end); }
        }
    }
    /**
     * The byte offset just past the file's last whole row as csvRecord reads it (its newline outside any quoted field),
     * or 0 when it has none: what follows is an unended row, which csvRecord discards. Quotes, commas and newlines are
     * single bytes in UTF-8 and never part of a longer character, so bytes are read as csvRecord reads characters.
     */
    static long wholeRowsEnd(File file) throws IOException {
        java.io.InputStream in = new java.io.BufferedInputStream(new FileInputStream(file));
        boolean quoted = false, afterQuote = false, fieldEmpty = true;
        long offset = 0, end = 0;
        int c;
        try {
            while ((c = in.read()) != -1) {
                offset++;
                if (quoted) { if (c == '"') { quoted = false; afterQuote = true; } else fieldEmpty = false; }
                else if (afterQuote && c == '"') { fieldEmpty = false; quoted = true; afterQuote = false; }
                else if (c == ',') { fieldEmpty = true; afterQuote = false; }
                else if (c == '\n') { end = offset; fieldEmpty = true; afterQuote = false; }
                else if (c == '\r') { }
                else if (c == '"' && fieldEmpty && !afterQuote) quoted = true;
                else { fieldEmpty = false; afterQuote = false; }
            }
        } finally { in.close(); }
        return end;
    }
    /** Whether the file is empty or its last byte ends a line. */
    static boolean endsWithNewline(File file) throws IOException {
        try (java.io.RandomAccessFile in = new java.io.RandomAccessFile(file, "r")) {
            long length = in.length();
            if (length == 0) return true;
            in.seek(length - 1);
            return in.read() == '\n';
        }
    }
    private static void writeNew(File file, String text) throws IOException {
        if (file.exists()) throw new IOException("Ride ID already exists");
        write(file, text, false);
    }
    /**
     * Test-only: the bytes appends may still write (negative, as always in the app: no limit). An append that needs more
     * writes what fits and fails, as a write storage fills partway through would, and every append after it fails until
     * a test frees room again.
     */
    static volatile long appendRoomForTests = -1;
    private static void append(File file, String text) throws IOException {
        long room = appendRoomForTests;
        if (room >= 0) {
            byte[] bytes = text.getBytes("UTF-8");
            if (bytes.length > room) {
                appendRoomForTests = 0;
                try (FileOutputStream stream = new FileOutputStream(file, true)) { stream.write(bytes, 0, (int) room); }
                throw new IOException("ENOSPC"); // Test-only (appendRoomForTests).
            }
            appendRoomForTests = room - bytes.length;
        }
        write(file, text, true);
    }
    private static void write(File file, String text, boolean append) throws IOException {
        FileOutputStream stream = new FileOutputStream(file, append);
        try { stream.write(text.getBytes("UTF-8")); stream.flush(); }
        finally { stream.close(); }
    }
    private static String row(String event, long wall, long mono, String frame, String key,
            String value, String text, String unit, String cmd, String updated, String age,
            String direction, String details) {
        ArrayList<String> columns = new ArrayList<String>();
        Collections.addAll(columns, Integer.toString(SCHEMA_VERSION), event, utc(wall),
                Long.toString(wall), Long.toString(mono), frame, key, value, text, unit,
                cmd, updated, age, direction, details);
        return csvRow(columns);
    }
    private static String utc(long millis) {
        SimpleDateFormat format = new SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss.SSS'Z'", Locale.US);
        format.setTimeZone(TimeZone.getTimeZone("UTC")); return format.format(new Date(millis));
    }
    private static String csvRow(List<String> values) {
        StringBuilder out = new StringBuilder();
        for (String value : values) {
            if (out.length() > 0) out.append(',');
            String v = value == null ? "" : value;
            if (v.indexOf(',') >= 0 || v.indexOf('"') >= 0 || v.indexOf('\n') >= 0 || v.indexOf('\r') >= 0)
                out.append('"').append(v.replace("\"", "\"\"")).append('"');
            else out.append(v);
        }
        return out.append('\n').toString();
    }
    /** Streaming RFC4180 reader. A partial final row or quoted field is discarded. */
    static List<String> csvRecord(Reader reader) throws IOException {
        ArrayList<String> result = new ArrayList<String>();
        StringBuilder field = new StringBuilder();
        boolean quoted = false, afterQuote = false, began = false;
        int size = 0, c;
        while ((c = reader.read()) != -1) {
            began = true;
            if (++size > 65536) throw new IOException("Ride journal record too large");
            if (quoted) {
                if (c == '"') { quoted = false; afterQuote = true; }
                else field.append((char) c);
            } else if (afterQuote && c == '"') { field.append('"'); quoted = true; afterQuote = false; }
            else if (c == ',' ) { result.add(field.toString()); field.setLength(0); afterQuote = false; }
            else if (c == '\n') { result.add(field.toString()); return result; }
            else if (c == '\r') { /* CRLF; CR inside quotes was retained above. */ }
            else if (c == '"' && field.length() == 0 && !afterQuote) quoted = true;
            else { field.append((char) c); afterQuote = false; }
        }
        return null; // Journals always end each committed row with a newline.
    }
    private static boolean isSecret(String key) {
        String lower = key.toLowerCase(Locale.US);
        return lower.contains("password") || lower.contains("token") || lower.contains("credential")
                || lower.contains("owner_identity") || lower.contains("auth_identity") || lower.equals("pin");
    }
    private static String trim(String s, int max) {
        if (s == null) return ""; if(s.length()<=max)return s;
        int end=max;if(end>0&&Character.isHighSurrogate(s.charAt(end-1))&&Character.isLowSurrogate(s.charAt(end)))end--;
        return s.substring(0,end);
    }
    private static boolean finite(Double value) { return value != null && !value.isNaN() && !value.isInfinite(); }
    private static Double subtract(Double a, Double b) { return a == null || b == null ? null : a - b; }
    private static Double min(Double a, double b) { return a == null ? b : Math.min(a, b); }
    private static Double max(Double a, double b) { return a == null ? b : Math.max(a, b); }
    private static String json(Map<String, Object> values) {
        StringBuilder out = new StringBuilder("{");
        for (Map.Entry<String, Object> e : values.entrySet()) {
            if (out.length() > 1) out.append(','); out.append(quote(e.getKey())).append(':');
            Object v = e.getValue();
            out.append(v == null ? "null" : v instanceof Number || v instanceof Boolean ? v.toString() : quote(v.toString()));
        }
        return out.append('}').toString();
    }
    private static String quote(String value) {
        StringBuilder out = new StringBuilder("\"");
        for (int i = 0; i < value.length(); i++) {
            char c = value.charAt(i);
            if (c == '"' || c == '\\') out.append('\\').append(c);
            else if (c == '\n') out.append("\\n");
            else if (c == '\r') out.append("\\r");
            else if (c == '\t') out.append("\\t");
            else if (c < 32) out.append(String.format(Locale.US, "\\u%04x", (int) c));
            else out.append(c);
        }
        return out.append('"').toString();
    }
}
