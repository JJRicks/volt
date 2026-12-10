package com.jjricks.volt;

import java.util.*;

/** Immutable ride plot data. Display conversion never changes stored sensor values. */
public final class RideChartData {
    public static final String[] KEYS = {"power_w", "speed_kmh", "gps_speed", "voltage_v", "battery_percent", "elevation", "gps_accel", "wh_per_distance"};
    public static final String[] LABELS = {"Power", "Wheel speed", "GPS speed", "Voltage", "Battery %", "Elevation", "GPS acceleration", "Energy / distance"};
    /** The legend names of LABELS from the catalog, by index: LABELS stays English (Series.label). */
    private static final int[] LABEL_IDS = {T.READINGS_CHART_POWER, T.READINGS_CHART_WHEEL_SPEED, T.READINGS_CHART_GPS_SPEED,
            T.READINGS_CHART_VOLTAGE, T.READINGS_CHART_BATTERY, T.READINGS_CHART_ELEVATION, T.READINGS_CHART_GPS_ACCELERATION,
            T.READINGS_CHART_ENERGY_DISTANCE};
    // Distinct Okabe–Ito-inspired hues plus line patterns; never color alone in the legend.
    public static final int[] COLORS = {0xffe69f00, 0xff56b4e9, 0xff009e73, 0xffcc79a7, 0xfff0e442, 0xff0072b2, 0xffd55e00, 0xff999999};
    public static final class Value {
        public final long time; public final Double value; public final int segment;
        public Value(long time, Double value, int segment) { this.time = time; this.value = value; this.segment = segment; }
    }
    public static final class Series {
        public final String key, label, unit; public final int color, index; public final List<Value> values;
        public final double min, max;
        public final ChartScale.Range scale;
        public final long endTime;
        public final long typicalIntervalMs; private final boolean hasData, ordered;
        /** The largest finite value, NaN with none: above scale.max when the scale leaves outliers at its top edge. */
        private final double observedHigh;
        /** The catalog id of the legend name, or -1 for a series whose label is already display text. */
        private final int labelId;
        private double drawnFrom = Double.NaN, drawnTo; private int drawnColumns; private int[] drawn;
        /**
         * A line drawn at reading time (fastValues): each segment's last frame time, by segment; null for every other line.
         * Its last reading in a segment was measured before that frame, so sampleAt holds it up to there (heldAt).
         */
        private final Map<Integer, Long> segmentEnds;
        /** Power on an unsigned ride where RegenInference moved points below zero: the plotted direction isn't measured. */
        boolean directionInferred;
        /** Set by the screen (catalog text can't be read while building off the main thread). */
        public String directionNote;
        Series(int index, String unit, List<Value> values) { this(index, unit, values, false); }
        Series(int index, String unit, List<Value> values, boolean fullDetail) { this(index, unit, values, fullDetail, null); }
        /** A ride line; segmentEnds (each segment's last frame time) for a line drawn at reading time, else null. */
        Series(int index, String unit, List<Value> values, boolean fullDetail, Map<Integer, Long> segmentEnds) {
            this(KEYS[index], LABELS[index], LABEL_IDS[index], unit, COLORS[index], index, values, null, fullDetail, false, segmentEnds);
        }
        /** A recorded series with its own label and scale, using the same inspection and
         * gap-preserving pixel buckets as ride data. The caller cannot mutate its source list. */
        public Series(String key, String label, String unit, int color, int index,
                      List<Value> values, ChartScale.Range scale) {
            this(key, label, -1, unit, color, index, values, scale, false, true, null);
        }
        /** A recorded series whose English label has a catalog name, labelId (ChargeChartData's series). */
        Series(String key, String label, int labelId, String unit, int color, int index,
               List<Value> values, ChartScale.Range scale) {
            this(key, label, labelId, unit, color, index, values, scale, false, true, null);
        }
        private Series(String key, String label, int labelId, String unit, int color, int index,
                       List<Value> values, ChartScale.Range requestedScale, boolean fullDetail, boolean custom,
                       Map<Integer, Long> segmentEnds) {
            this.labelId = labelId; this.segmentEnds = segmentEnds;
            this.index = index; this.key = key; this.label = label; this.unit = unit; this.color = color;
            this.values = Collections.unmodifiableList(custom ? new ArrayList<>(values) : values);
            values = this.values;
            double low = Double.POSITIVE_INFINITY, high = Double.NEGATIVE_INFINITY;
            long end = 0;
            for (Value p : values) { checkCanceled(); end = Math.max(end, p.time); if (p.value != null && Double.isFinite(p.value)) { low = Math.min(low, p.value); high = Math.max(high, p.value); } }
            endTime = end;
            observedHigh = Double.isFinite(high) ? high : Double.NaN;
            hasData=Double.isFinite(low);boolean sorted=true;List<Long> intervals=new ArrayList<>();
            for(int i=1;i<values.size();i++){checkCanceled();if(fullDetail)RideStore.checkDetailMemory();long delta=values.get(i).time-values.get(i-1).time;if(delta<0)sorted=false;if(delta>0)intervals.add(delta);}
            ordered=sorted;Collections.sort(intervals);typicalIntervalMs=intervals.isEmpty()?1000:intervals.get(intervals.size()/2);
            if (!Double.isFinite(low)) { low = 0; high = 1; }
            if (custom) {
                scale = requestedScale != null && Double.isFinite(requestedScale.min)
                        && Double.isFinite(requestedScale.max) && requestedScale.max > requestedScale.min
                        ? requestedScale : ChartScale.range(key, unit, false, low, high);
            } else {
                // Keep existing ride bounds while making pathological imported values safe.
                double rawLow = low, rawHigh = high;
                if (index == 4) { low = 0; high = 100; }
                else if (high == low) { double pad = Math.max(1, Math.abs(high) * .05); low -= pad; high += pad; }
                else { double pad = (high - low) * .06; low -= pad; high += pad; }
                scale = Double.isFinite(low) && Double.isFinite(high) && high > low
                        ? new ChartScale.Range(low, high) : ChartScale.range(key, unit, false, rawLow, rawHigh);
            }
            min = scale.min; max = scale.max;
        }
        /** The legend name in the current language; label stays the English name. */
        public String displayLabel() { return labelId < 0 ? label : T.render(labelId); }
        /** The label to read out and name the series with: the legend name, plus directionNote when inferred regen is plotted. */
        public String notedLabel() { return directionNote == null ? displayLabel() : displayLabel() + " · " + directionNote; }
        public boolean available() { return hasData; }
        /** True when a value lies above the scale's top, so it draws at the top edge (GPS accuracy's outliers). */
        public boolean clipsAbove() { return hasData && observedHigh > scale.max; }
        public boolean connects(Value left, Value right) {
            return left != null && right != null && left.value != null && right.value != null
                    && Double.isFinite(left.value) && Double.isFinite(right.value)
                    && left.segment == right.segment && right.time > left.time
                    && right.time - left.time <= Math.max(10000, typicalIntervalMs * 3);
        }
        /** A real plotted sample, never interpolation or a value carried across a gap. */
        public Value sampleAt(double time) {
            if (!Double.isFinite(time) || values.isEmpty()) return null;
            if (!ordered) {
                // Old recovered journals can have nonmonotonic source time. Preserve their
                // source order and only inspect a real point or a valid adjacent segment.
                for (Value value : values) if (value.time == time) return value;
                for (int i = 1; i < values.size(); i++) {
                    Value left = values.get(i - 1), right = values.get(i);
                    if (left.time < time && time < right.time && connects(left, right))
                        return time - left.time <= right.time - time ? left : right;
                }
                for (int i = 0; i < values.size(); i++)
                    if (heldAt(values.get(i), i + 1 < values.size() ? values.get(i + 1) : null, time)) return values.get(i);
                return null;
            }
            int next = bound(time, false);
            if (next < values.size() && values.get(next).time == time) return values.get(next);
            if (next == 0) return null;
            Value left = values.get(next - 1), right = next < values.size() ? values.get(next) : null;
            if (connects(left, right)) return time - left.time <= right.time - time ? left : right;
            return heldAt(left, right, time) ? left : null;
        }
        /**
         * Whether a line drawn at reading time shows left at time: left is its last reading in its segment (right, the
         * point after it, is null or in another segment), time is after it but no later than the segment's last frame,
         * and within connects()'s gap. Such a line ends before its frames do (a reading is measured before the frame that
         * records it), so without this the readout at the chart's end, or at a segment's last frame, shows nothing where a
         * 1 Hz line, drawn at its frames, shows its last reading (#1053 round 2).
         */
        private boolean heldAt(Value left, Value right, double time) {
            if (segmentEnds == null || left == null || left.value == null || !Double.isFinite(left.value) || !(time > left.time)) return false;
            if (right != null && right.segment == left.segment) return false;
            Long end = segmentEnds.get(left.segment);
            return end != null && time <= end && time - left.time <= Math.max(10000, typicalIntervalMs * 3);
        }
        /** Half-open point range includes one neighbor on either side for clipped edge segments. */
        public int[] visibleRange(double from,double to){
            if(!ordered)return new int[]{0,values.size()};
            int first=bound(from,false),end=bound(to,true);
            return new int[]{Math.max(0,first-1),Math.min(values.size(),end+1)};
        }
        /** Pixel buckets retain first/last/min/max and every discontinuity. Negative entries
         * encode the first index of a new path as -(index+1); inspection still uses all values. */
        public int[] drawIndices(double from, double to, int columns) {
            columns = Math.max(1, Math.min(4096, columns));
            if (drawn != null && from == drawnFrom && to == drawnTo && columns == drawnColumns) return drawn;
            ArrayList<Integer> output = new ArrayList<>();
            int[] visible = visibleRange(from, to); int first = -1, last = -1, low = -1, high = -1, bucket = -1;
            boolean start = true; Value previous = null;
            for (int i = visible[0]; i < visible[1]; i++) {
                Value value = values.get(i); boolean valid = value.value != null && Double.isFinite(value.value);
                int nextBucket = (int)Math.floor((value.time - from) / Math.max(1, to - from) * columns);
                boolean gap = previous == null || !connects(previous, value);
                if (first >= 0 && (gap || nextBucket != bucket || !valid)) {
                    emitBucket(output, first, last, low, high, start); first = -1; start = gap || !valid;
                } else if (gap || !valid) start = true;
                if (valid) {
                    if (first < 0) { first = last = low = high = i; bucket = nextBucket; }
                    else { last = i; if (value.value < values.get(low).value) low = i; if (value.value > values.get(high).value) high = i; }
                }
                previous = value;
            }
            if (first >= 0) emitBucket(output, first, last, low, high, start);
            drawn = new int[output.size()]; for (int i = 0; i < drawn.length; i++) drawn[i] = output.get(i);
            drawnFrom = from; drawnTo = to; drawnColumns = columns; return drawn;
        }
        private static void emitBucket(List<Integer> out, int first, int last, int low, int high, boolean start) {
            int[] indices = {first, low, high, last}; Arrays.sort(indices); int previous = -1;
            for (int i : indices) if (i != previous) { out.add(start ? -i - 1 : i); start = false; previous = i; }
        }
        private int bound(double time,boolean after){int low=0,high=values.size();while(low<high){int middle=(low+high)>>>1;long value=values.get(middle).time;if(value<time||(after&&value==time))low=middle+1;else high=middle;}return low;}
    }
    /** One axis for each deliberately shared scale. Equal bounds alone do not imply that
     * different readings are comparable; callers opt in by reusing the same Range object. */
    public static List<Series> axes(List<Series> selected) {
        List<Series> axes = new ArrayList<>();
        for (Series candidate : selected) {
            int shared = -1;
            for (int i = 0; i < axes.size(); i++) if (sharesAxis(axes.get(i), candidate)) { shared = i; break; }
            if (shared < 0) axes.add(candidate);
            // A missing estimate must not turn an available observed-completion axis into dashes.
            else if (!axes.get(shared).available() && candidate.available()) axes.set(shared, candidate);
        }
        return Collections.unmodifiableList(axes);
    }
    public static boolean sharesAxis(Series first, Series second) {
        return first.scale == second.scale && first.unit.equals(second.unit);
    }
    public static Set<String> defaults() { return new LinkedHashSet<String>(Arrays.asList("power_w", "speed_kmh")); }
    public static Double energyPerDistance(Double powerW, Double speedKmh, boolean miles) {
        // W / (km/h) = Wh/km. Near a stop the ratio is not useful and tends to infinity.
        if (powerW == null || speedKmh == null || !Double.isFinite(powerW) || !Double.isFinite(speedKmh) || speedKmh < 3) return null;
        return powerW / speedKmh * (miles ? RideStore.KM_PER_MILE : 1);
    }
    /** Confirmed sub-3 km/h stretches, in chart time. Missing power is not evidence
     * of low speed; missing speed, source gaps and backwards clocks break a span. */
    public static double[] lowSpeedSpans(Series speed) {
        if (speed == null || !"speed_kmh".equals(speed.key)) return new double[0];
        double threshold = UnitCode.MPH.matches(speed.unit) ? 3 / RideStore.KM_PER_MILE : 3;
        ArrayList<Double> spans = new ArrayList<>();
        Value previous = null; boolean extend = false;
        for (Value value : speed.values) {
            checkCanceled();
            boolean below = speed.connects(previous, value)
                    && previous.value >= 0 && value.value >= 0
                    && previous.value < threshold && value.value < threshold;
            if (below) {
                if (extend) spans.set(spans.size() - 1, (double) value.time);
                else { spans.add((double) previous.time); spans.add((double) value.time); }
            }
            extend = below; previous = value;
        }
        double[] result = new double[spans.size()];
        for (int i = 0; i < result.length; i++) result[i] = spans.get(i);
        return result;
    }
    private static final class ClockIndex {
        final List<RideStore.Point> points;
        ClockIndex(List<RideStore.Point> source) { points = new ArrayList<>(source); points.sort(Comparator.comparingLong(p -> p.monotonicMs)); }
        Long align(PhoneRideStore.Point phone) { return align(phone.monoMs, phone.wallMs, phone.elapsedMs); }
        Long align(long monoMs, long wallMs, long elapsedMs) {
            if (points.isEmpty()) return elapsedMs;
            int low = 0, high = points.size();
            while (low < high) { int mid = (low + high) >>> 1; if (points.get(mid).monotonicMs < monoMs) low = mid + 1; else high = mid; }
            int left = low - 1, right = low;
            while (left >= 0 || right < points.size()) {
                checkCanceled();
                long ld = left < 0 ? Long.MAX_VALUE : Math.abs(monoMs - points.get(left).monotonicMs);
                long rd = right >= points.size() ? Long.MAX_VALUE : Math.abs(monoMs - points.get(right).monotonicMs);
                if (Math.min(ld, rd) > 120000) break;
                RideStore.Point p = ld <= rd ? points.get(left--) : points.get(right++);
                long monoDelta = monoMs - p.monotonicMs;
                // Matching wall/source deltas identify the same boot, including recovered recordings.
                if (Math.abs((wallMs - p.wallMs) - monoDelta) <= 3000)
                    return Math.max(0, p.elapsedMs + monoDelta);
            }
            return null;
        }
    }
    public static List<Series> build(List<RideStore.Point> scooter, PhoneRideStore.Track phone, boolean miles) {
        return build(scooter, phone, miles, false);
    }
    public static List<Series> build(List<RideStore.Point> scooter, PhoneRideStore.Track phone, boolean miles, boolean fullDetail) {
        return build(scooter, phone, miles, fullDetail, false);
    }
    /** inferRegen: a ride whose current is unsigned plots inferred regen below zero. Stored values never change. */
    public static List<Series> build(List<RideStore.Point> scooter, PhoneRideStore.Track phone, boolean miles, boolean fullDetail, boolean inferRegen) {
        if (fullDetail) RideStore.checkDetailMemory();
        RegenInference.Label[] regen = inferRegen ? regenLabels(scooter) : null;
        List<Series> result = new ArrayList<>();
        List<PhoneRideStore.Point> phonePoints = phone == null ? Collections.emptyList() : fullDetail ? phone.fullPoints() : phone.points;
        ClockIndex clocks = new ClockIndex(scooter); List<Long> alignedTimes = new ArrayList<>();
        for (PhoneRideStore.Point p : phonePoints) { checkCanceled(); if (fullDetail) RideStore.checkDetailMemory(); alignedTimes.add(clocks.align(p)); }
        for (int index = 0; index < KEYS.length; index++) {
            List<Value> values = new ArrayList<>();
            if (index == 2 || index == 5 || index == 6) {
                for (int position = 0; position < phonePoints.size(); position++) {
                    checkCanceled(); PhoneRideStore.Point p = phonePoints.get(position);
                    if (fullDetail) RideStore.checkDetailMemory();
                    Double v = index == 2 ? p.speedMps : index == 5 ? p.relativeAltitudeM : p.gpsAccelerationMps2;
                    if (v != null) v *= index == 2 ? (miles ? 3.6 / RideStore.KM_PER_MILE : 3.6) : index == 5 && miles ? 3.280839895 : 1;
                    // Phone capture begins asynchronously. Align source monotonic clocks to the
                    // scooter timeline, rather than pretending both recorders started at once.
                    Long aligned = alignedTimes.get(position);
                    if (aligned != null) values.add(new Value(aligned, v, p.segment));
                }
            } else for (int position = 0; position < scooter.size(); position++) {
                RideStore.Point p = scooter.get(position);
                checkCanceled();
                if (fullDetail) RideStore.checkDetailMemory();
                Double v = index == 0 ? shownPower(p, regen, position) : index == 1 ? p.speedKmh : index == 3 ? p.voltageV : index == 4 ? p.batteryPercent : energyPerDistance(p.powerW, p.speedKmh, miles);
                if (index == 1 && v != null && miles) v /= RideStore.KM_PER_MILE;
                values.add(new Value(p.elapsedMs, v, p.segment));
            }
            String unit = index == 0 ? UnitCode.WATT.code : index == 1 || index == 2 ? miles ? UnitCode.MPH.code : UnitCode.KMH.code : index == 3 ? UnitCode.VOLT.code : index == 4 ? "%" : index == 5 ? miles ? "ft" : "m" : index == 6 ? "m/s²" : miles ? "Wh/mi" : "Wh/km";
            Series series = new Series(index, unit, values, fullDetail);
            series.directionInferred = index == 0 && plotsInferredRegen(scooter, regen);
            result.add(series);
        }
        return Collections.unmodifiableList(result);
    }
    /**
     * The Rides page's live chart line for key (power_w, voltage_v, speed_kmh in mph with imperial, battery_percent):
     * each point's reading at its wall time, numbered by run. A new run starts where the recording has a gap (a new
     * segment, as connects() breaks a saved ride's line) or the reading is missing, and nowhere else. The live preview
     * thins itself as the ride grows (RideStore's pointStride doubles past 600 points), so after about 20 minutes its
     * points are 4 s or more apart: a rule on the time between points would break every one of them apart. A reading
     * missing on a point the thinning dropped still breaks the line, at the kept point after it (Point.missedBefore).
     */
    public static List<Value> live(List<RideStore.Point> source, String key, boolean imperial) {
        List<Value> result = new ArrayList<>();
        int run = 0, segment = 0; boolean broken = false;
        for (RideStore.Point p : source) {
            Double value = "voltage_v".equals(key) ? p.voltageV : "speed_kmh".equals(key) ? p.speedKmh
                    : "battery_percent".equals(key) ? p.batteryPercent : p.powerW;
            if (!result.isEmpty() && p.segment != segment) broken = true;
            segment = p.segment;
            if (!result.isEmpty() && p.missedBefore(key)) broken = true;
            if (value == null || !Double.isFinite(value)) { broken |= !result.isEmpty(); continue; }
            if (broken) run++;
            broken = false;
            result.add(new Value(p.wallMs, "speed_kmh".equals(key) && imperial ? value / RideStore.KM_PER_MILE : value, run));
        }
        return result;
    }
    /** Detail's FAST line for build()'s line index (0 Power, 1 Wheel speed, 3 Voltage), or null when it has none. */
    private static RideStore.FastLine fastLine(RideStore.Detail detail, int index) {
        RideStore.FastLine line = index == 0 ? detail.power : index == 1 ? detail.speed : index == 3 ? detail.voltage : null;
        return line == null || line.size() == 0 ? null : line;
    }
    /**
     * Power, Wheel speed or Voltage with the ride's FAST samples (2.0.9; RideStore.FAST_ROW). The 1 Hz readings are placed
     * when they were measured (the frame's time less its reading's age, never before the segment's first frame), each push
     * once (a reading repeated in later frames, the same sensor clock, is drawn once, with the latest frame's value); otherwise a push drawn up to a second
     * late beside the fast samples would saw the line at every launch and brake. A frame missing the reading stays at its
     * own time, so the line still breaks there. With inferred regen, a FAST power sample takes its frame's label.
     * Everything is ordered by segment, then time (stable). Lines without FAST samples never come here: they are drawn
     * exactly as before.
     */
    static List<Value> fastValues(RideStore.Detail detail, int index, boolean miles, RegenInference.Label[] regen) {
        List<RideStore.Point> points = detail.points;
        RideStore.FastLine fast = fastLine(detail, index);
        boolean speed = index == 1;
        List<Value> values = new ArrayList<>(points.size() + fast.size());
        long lastRead = Long.MIN_VALUE, segmentStart = 0; int segment = Integer.MIN_VALUE, lastIndex = -1;
        for (int position = 0; position < points.size(); position++) {
            checkCanceled(); RideStore.checkDetailMemory();
            RideStore.Point p = points.get(position);
            // A new segment starts the dedupe again: a clock equal to the last segment's (a reboot) is a new reading (#1053 round 2, F01).
            if (p.segment != segment) { segment = p.segment; segmentStart = p.elapsedMs; lastRead = Long.MIN_VALUE; lastIndex = -1; }
            Double v = index == 0 ? shownPower(p, regen, position) : speed ? p.speedKmh : p.voltageV;
            if (v == null || !Double.isFinite(v)) { values.add(new Value(p.elapsedMs, v, p.segment)); continue; }
            long read = detail.readMono(position, speed);
            double shown = speed && miles ? v / RideStore.KM_PER_MILE : v;
            if (read != Long.MIN_VALUE && read == lastRead) {
                // The same reading again: drawn once, with the later frame's value, since a 0x79 sign correction
                // (Telemetry.refreshSignedReadings) changes current and power but keeps the clock (#1053 round 1, F01).
                Value first = values.get(lastIndex);
                values.set(lastIndex, new Value(first.time, shown, first.segment));
                continue;
            }
            lastRead = read;
            long at = read == Long.MIN_VALUE ? p.elapsedMs : Math.max(segmentStart, Math.min(p.elapsedMs, p.elapsedMs - (p.monotonicMs - read)));
            lastIndex = values.size();
            values.add(new Value(at, shown, p.segment));
        }
        for (int i = 0; i < fast.size(); i++) {
            checkCanceled();
            double v = fast.value(i);
            if (speed && miles) v /= RideStore.KM_PER_MILE;
            if (index == 0 && regen != null && fast.frame(i) >= 0 && regen[fast.frame(i)] == RegenInference.Label.REGEN) v = -Math.abs(v);
            values.add(new Value(fast.elapsedMs(i), v, fast.segment(i)));
        }
        values.sort(Comparator.<Value>comparingInt(x -> x.segment).thenComparingLong(x -> x.time));
        return values;
    }
    /** The lines Ride details' Ride readings graph offers: build()'s eight, then GPS accuracy and distance (off unless chosen). */
    public static List<Series> forRide(List<RideStore.Point> scooter, PhoneRideStore.Track phone, boolean miles, boolean fullDetail, boolean inferRegen) {
        return forRide(scooter, phone, miles, fullDetail, inferRegen, null);
    }
    /** The same, given the ride's summary (null without one), which the distance line counts from (distance()). */
    public static List<Series> forRide(List<RideStore.Point> scooter, PhoneRideStore.Track phone, boolean miles, boolean fullDetail, boolean inferRegen,
                                       RideStore.Summary ride) {
        List<Series> lines = new ArrayList<>(build(scooter, phone, miles, fullDetail, inferRegen));
        lines.add(gpsAccuracy(scooter, phone, miles, fullDetail, T.READINGS_CHART_GPS_ACCURACY));
        lines.add(distance(scooter, phone, miles, fullDetail, ride, T.READINGS_CHART_DISTANCE, T.READINGS_CHART_GPS_DISTANCE));
        return Collections.unmodifiableList(lines);
    }
    /**
     * The lines Ride details' Ride readings graph shows: forRide()'s, with Battery temperature (off unless chosen, as
     * GPS accuracy and distance are) after GPS accuracy, so distance stays last. temperatureUnit is the Units setting's
     * temperature_unit ("f" for °F; anything else, null included, is °C), read as the charge graph reads it
     * (DisplayTemperature).
     */
    public static List<Series> forRide(List<RideStore.Point> scooter, PhoneRideStore.Track phone, boolean miles, boolean fullDetail, boolean inferRegen,
                                       RideStore.Summary ride, String temperatureUnit) {
        return withTemperature(forRide(scooter, phone, miles, fullDetail, inferRegen, ride), scooter, temperatureUnit, fullDetail);
    }
    /**
     * The expanded chart's lines for a ride's full detail (RideStore.fullDetail): forRide()'s full-detail lines, with Power,
     * Wheel speed and Voltage, when the ride has FAST samples for them, built again with those merged (fastValues).
     */
    public static List<Series> forRide(RideStore.Detail detail, PhoneRideStore.Track phone, boolean miles, boolean inferRegen,
                                       RideStore.Summary ride, String temperatureUnit) {
        List<Series> lines = new ArrayList<>(forRide(detail.points, phone, miles, true, inferRegen, ride, temperatureUnit));
        RegenInference.Label[] regen = null; Map<Integer, Long> ends = null;
        for (int i = 0; i < lines.size(); i++) {
            Series line = lines.get(i);
            if (line.index != 0 && line.index != 1 && line.index != 3 || !line.key.equals(KEYS[line.index]) || fastLine(detail, line.index) == null) continue;
            if (inferRegen && line.index == 0 && regen == null) regen = regenLabels(detail.points);
            if (ends == null) { ends = new HashMap<>(); for (RideStore.Point p : detail.points) ends.merge(p.segment, p.elapsedMs, Math::max); }
            Series merged = new Series(line.index, line.unit, fastValues(detail, line.index, miles, line.index == 0 ? regen : null), true, ends);
            merged.directionInferred = line.directionInferred;
            lines.set(i, merged);
        }
        return Collections.unmodifiableList(lines);
    }
    /** forRide()'s lines with Battery temperature from scooter's points added before the last (distance). */
    static List<Series> withTemperature(List<Series> forRide, List<RideStore.Point> scooter, String temperatureUnit, boolean fullDetail) {
        List<Series> lines = new ArrayList<>(forRide);
        lines.add(Math.max(0, lines.size() - 1), temperature(scooter, temperatureUnit, fullDetail, T.READINGS_TEMPERATURE_C));
        return Collections.unmodifiableList(lines);
    }
    /**
     * Whether a Ride readings panel wants its ride's journal replayed for the Battery temperature line now (#969 round 2,
     * F03): only the inline panel (the expanded one's full load reads the journal itself), only while it is on screen,
     * only when the rider has the line chosen, and only for a ride that recorded temperatures whose preview (the saved
     * index's) has none. A panel that stops wanting it cancels a replay it started.
     */
    static boolean replayTemperatures(boolean chosen, boolean expandedPanel, boolean onScreen, boolean previewHasTemperatures, Double recordedMaximumC) {
        return chosen && !expandedPanel && onScreen && !previewHasTemperatures && recordedMaximumC != null;
    }
    /**
     * Whether a line's chip offers it with data (no "· no data"): its own values, or Battery temperature on a ride whose
     * summary recorded temperatures (recordedMaximumC) that this panel hasn't read yet (temperaturesRead false): its
     * preview from the saved index has none, and choosing the line reads them (replayTemperatures). Once read, the line's
     * own values decide, so a read that finds none says no data.
     */
    static boolean offersData(Series series, Double recordedMaximumC, boolean temperaturesRead) {
        return series.available() || TEMPERATURE_KEY.equals(series.key) && recordedMaximumC != null && !temperaturesRead;
    }
    /** True when any of points carries a battery temperature. */
    static boolean anyTemperature(List<RideStore.Point> points) {
        if (points != null) for (RideStore.Point p : points) if (p.temperatureC != null) return true;
        return false;
    }
    /** True when lines already hold the Battery temperature line. */
    static boolean hasTemperature(List<Series> lines) {
        for (Series line : lines) if (TEMPERATURE_KEY.equals(line.key)) return true;
        return false;
    }
    /** The Battery temperature line's key: the journal's own, as the charge graph's Temperature line. */
    public static final String TEMPERATURE_KEY = "temperature_c";
    /**
     * Its colour, a warm red no other ride line uses, and its pattern slot (10: dashed, index % 3 == 1, as Wheel speed,
     * Battery % and Energy / distance, whose blue, yellow and grey it stands apart from).
     */
    public static final int TEMPERATURE_COLOR = 0xffe8675f, TEMPERATURE_INDEX = 10;
    /**
     * The battery's temperature at each scooter point (RideStore.Point.temperatureC), shown in °C or °F as the charge
     * graph's Temperature line (DisplayTemperature.fromCelsius), with its scale (ChartScale.range for a temperature, which
     * may go below zero). A point without a reading is a break, and a recorded gap stays one (connects()), as the other
     * scooter lines. A ride that recorded none has no values ("no data"). labelId is its legend name's catalog id.
     */
    static Series temperature(List<RideStore.Point> scooter, String temperatureUnit, boolean fullDetail, int labelId) {
        String unit = DisplayTemperature.unit(temperatureUnit);
        List<Value> values = new ArrayList<>(scooter.size());
        double low = Double.POSITIVE_INFINITY, high = Double.NEGATIVE_INFINITY;
        for (RideStore.Point p : scooter) {
            checkCanceled(); if (fullDetail) RideStore.checkDetailMemory();
            Double shown = p.temperatureC == null ? null : DisplayTemperature.fromCelsius(p.temperatureC, temperatureUnit);
            if (shown != null && !Double.isFinite(shown)) shown = null;
            if (shown != null) { low = Math.min(low, shown); high = Math.max(high, shown); }
            values.add(new Value(p.elapsedMs, shown, p.segment));
        }
        if (!Double.isFinite(low)) { low = 0; high = 1; }
        return new Series(TEMPERATURE_KEY, TEMPERATURE_KEY, labelId, unit, TEMPERATURE_COLOR, TEMPERATURE_INDEX, values,
                ChartScale.range(TEMPERATURE_KEY, unit, false, low, high));
    }
    /**
     * The GPS accuracy line: each fix's reported accuracy (metres, or feet for miles), on the scooter's timeline like
     * the other phone lines, with GpsAccuracy.scale. A recorded GAP or a pause longer than the line's own rhythm
     * (connects) is a break, never a zero; a ride without GPS has no values, so the line shows as "no data".
     * labelId is its legend name's catalog id.
     */
    static Series gpsAccuracy(List<RideStore.Point> scooter, PhoneRideStore.Track phone, boolean miles, boolean fullDetail, int labelId) {
        List<PhoneRideStore.AccuracySample> samples = phone == null ? Collections.<PhoneRideStore.AccuracySample>emptyList()
                : fullDetail ? phone.fullAccuracy() : phone.accuracy;
        ClockIndex clocks = new ClockIndex(scooter);
        List<Value> values = new ArrayList<>(samples.size()); List<Double> shown = new ArrayList<>(samples.size());
        for (PhoneRideStore.AccuracySample sample : samples) {
            checkCanceled(); if (fullDetail) RideStore.checkDetailMemory();
            Long aligned = clocks.align(sample.monoMs, sample.wallMs, sample.elapsedMs);
            if (aligned == null) continue;
            double value = GpsAccuracy.shown(sample.metres, miles);
            values.add(new Value(aligned, value, sample.segment)); shown.add(value);
        }
        return new Series(GpsAccuracy.KEY, GpsAccuracy.KEY, labelId, GpsAccuracy.unit(miles), GpsAccuracy.COLOR, GpsAccuracy.CHART_INDEX,
                values, GpsAccuracy.scale(shown, miles));
    }
    /** The distance line's key, whichever source draws it, so a chosen line stays chosen from ride to ride. */
    public static final String DISTANCE_KEY = "distance";
    /** Its label (Series.label) when the phone's GPS track draws it; DISTANCE_KEY when the scooter's odometer does. */
    static final String GPS_DISTANCE_LABEL = "gps_distance";
    /**
     * Its own colour, a light tan no other ride line uses, and its pattern slot (11: dotted, index % 3 == 2). It never
     * looks like Power (solid orange, a default line), and among the dotted lines (GPS speed, Elevation, GPS accuracy)
     * its grey level stands at least 30 apart (RideDistanceSourceTest). Only the pattern and colour use the index.
     */
    public static final int DISTANCE_COLOR = 0xffe3c08f, DISTANCE_INDEX = 11;

    /**
     * Distance since the ride started, in km (or mi with miles), on the scooter's timeline. The scooter's odometer draws
     * it when the odometer moved during the ride (two or more distinct readings: one report snapshotted on several points
     * is one) and never went backwards, as the ride's Distance tile reads it (RideStore.Summary.distanceKm). Otherwise the phone's GPS track draws it, counted as the
     * ride's GPS distance is (PhoneRideStore.Point.distanceSoFarMeters), and its legend says GPS. One source per line,
     * never mixed. A point without an odometer reading is left out rather than drawn as zero, and a recorded gap stays a
     * gap. A ride with neither has no values ("no data"). scooterLabelId and gpsLabelId are the two legend names' catalog
     * ids.
     */
    static Series distance(List<RideStore.Point> scooter, PhoneRideStore.Track phone, boolean miles, boolean fullDetail,
                           int scooterLabelId, int gpsLabelId) {
        return distance(scooter, phone, miles, fullDetail, null, scooterLabelId, gpsLabelId);
    }
    /**
     * As above, with the ride's own summary (null when there's none): its first odometer reading is the line's zero
     * (the preview's thinned points can drop it), and it picks the source: the odometer when it moved during the ride
     * and never went backwards, else GPS, whatever the points passed in show.
     */
    static Series distance(List<RideStore.Point> scooter, PhoneRideStore.Track phone, boolean miles, boolean fullDetail,
                           RideStore.Summary ride, int scooterLabelId, int gpsLabelId) {
        double perKm = miles ? 1 / RideStore.KM_PER_MILE : 1;
        String unit = miles ? UnitCode.MI.code : UnitCode.KM.code;
        List<Value> values = new ArrayList<>();
        Double first = ride == null ? null : ride.startOdometerKm, previous = null; int readings = 0;
        boolean backwards = ride != null && ride.odometerReset;
        for (RideStore.Point p : scooter) {
            checkCanceled(); if (fullDetail) RideStore.checkDetailMemory();
            if (p.odometerKm == null || !Double.isFinite(p.odometerKm)) continue;
            if (first == null) first = p.odometerKm;
            // The ride summary's own tolerance for a backwards odometer.
            if (previous != null && p.odometerKm + 0.000001 < previous) backwards = true;
            // Distinct values, not points: the ride snapshots the last report each second and keeps a reading up to
            // 3 s, so one report shows on several points. An odometer that never moved isn't a distance to draw.
            if (previous == null || Math.abs(p.odometerKm - previous) > 0.000001) readings++;
            previous = p.odometerKm;
            values.add(new Value(p.elapsedMs, Math.max(0, p.odometerKm - first) * perKm, p.segment));
        }
        // The ride's summary decides when it has odometer readings, so a thinned preview (which can miss the readings
        // that moved) picks the same source as the full graph: the odometer moved and never went backwards.
        boolean summed = ride != null && ride.startOdometerKm != null && ride.endOdometerKm != null;
        boolean gps = summed ? ride.odometerReset || ride.endOdometerKm <= ride.startOdometerKm + 0.000001 || values.isEmpty()
                : readings < 2 || backwards;
        if (gps) {
            values = new ArrayList<>();
            // A track with no distance (no moving step between two fixes) has none to draw: no data, not a flat zero.
            List<PhoneRideStore.Point> points = phone == null || phone.distanceMeters == null ? Collections.<PhoneRideStore.Point>emptyList()
                    : fullDetail ? phone.fullPoints() : phone.points;
            ClockIndex clocks = new ClockIndex(scooter);
            for (PhoneRideStore.Point p : points) {
                checkCanceled(); if (fullDetail) RideStore.checkDetailMemory();
                Long aligned = clocks.align(p);
                if (aligned != null) values.add(new Value(aligned, p.distanceSoFarMeters / 1000 * perKm, p.segment));
            }
        }
        double high = 0;
        for (Value v : values) high = Math.max(high, v.value);
        return new Series(DISTANCE_KEY, gps ? GPS_DISTANCE_LABEL : DISTANCE_KEY, gps ? gpsLabelId : scooterLabelId, unit,
                DISTANCE_COLOR, DISTANCE_INDEX, values, ChartScale.range(DISTANCE_KEY, unit, true, 0, high));
    }
    /** True when a stored power reading was labelled inferred regen, so the plot's sign isn't measured. */
    private static boolean plotsInferredRegen(List<RideStore.Point> scooter, RegenInference.Label[] regen) {
        if (regen == null) return false;
        for (int i = 0; i < regen.length; i++) if (regen[i] == RegenInference.Label.REGEN && scooter.get(i).powerW != null) return true;
        return false;
    }
    /** A plotted power value: inferred regen goes negative; every other reading stays as stored. */
    private static Double shownPower(RideStore.Point p, RegenInference.Label[] regen, int position) {
        if (p.powerW == null) return null;
        return regen != null && regen[position] == RegenInference.Label.REGEN ? -Math.abs(p.powerW) : p.powerW;
    }
    /** The whole-ride inference over a saved ride's points (a point missing a reading keeps its place, unknown). */
    static RegenInference.Label[] regenLabels(List<RideStore.Point> points) {
        List<RegenInference.Sample> samples = new ArrayList<>(points.size());
        for (RideStore.Point p : points)
            samples.add(new RegenInference.Sample(p.elapsedMs, p.powerW == null ? Double.NaN : p.powerW,
                    p.voltageV == null ? Double.NaN : p.voltageV, p.speedKmh == null ? Double.NaN : p.speedKmh, p.segment));
        return RegenInference.wholeRide(samples);
    }
    private static void checkCanceled() { if (Thread.currentThread().isInterrupted()) throw new java.util.concurrent.CancellationException("Ride chart loading canceled"); }
}
