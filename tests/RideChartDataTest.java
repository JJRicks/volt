package com.jjricks.volt;
import java.util.*;
import java.nio.file.Files;
import java.io.File;

public final class RideChartDataTest {
    static int checks;
    static void check(boolean value, String message) { checks++; if (!value) throw new AssertionError(message); }
    static void near(double expected, Double actual, String message) { check(actual != null && Math.abs(expected - actual) < 0.00001, message + ": " + actual); }
    public static void main(String[] args) throws Exception {
        inferredRegen();
        signedRideIsNotInferred();
        noRegenAcrossARecordedGap();
        distanceLine();
        temperatureReplayDecision();
        near(50, RideChartData.energyPerDistance(1000d, 20d, false), "W divided by km/h yields Wh/km");
        near(80.4672, RideChartData.energyPerDistance(1000d, 20d, true), "Imperial conversion preserves energy");
        near(-10, RideChartData.energyPerDistance(-200d, 20d, false), "Battery input keeps negative sign");
        check(RideChartData.energyPerDistance(1000d, 2.9, false) == null, "Low-speed ratio unavailable");
        check(RideChartData.energyPerDistance(1000d, 0d, false) == null, "Stationary energy does not divide by zero");
        check(RideChartData.energyPerDistance(Double.NaN, 20d, false) == null, "Nonfinite readings excluded");
        check(RideChartData.energyPerDistance(null, 20d, false) == null, "Missing readings excluded");
        check(RideChartData.defaults().equals(new LinkedHashSet<String>(Arrays.asList("power_w", "speed_kmh"))), "Power and wheel speed default together");
        File dir = Files.createTempDirectory("ride-chart").toFile(); RideStore store = new RideStore(dir);
        String id = store.start("fixture", "Hill", 1000000, 1000);
        for (int i = 0; i < 3; i++) { Map<String,RideStore.Sample> row = new HashMap<>(); long mono = 1000 + i * 1000;
            row.put("voltage_v", new RideStore.Sample(50d, "", "V", 0x72, mono)); row.put("current_a", new RideStore.Sample(20d, "", "A", 0x72, mono));
            row.put("speed_kmh", new RideStore.Sample(20d, mono)); row.put("battery_percent", new RideStore.Sample(95d, mono)); store.sample(1000000 + i * 1000, mono, row); }
        store.stop(1003000, 4000); List<RideStore.Point> points = store.trend(id, 600);
        List<RideChartData.Series> metric = RideChartData.build(points, null, false), imperial = RideChartData.build(points, null, true);
        check(metric.size() == 8, "Every unified graph series exists");
        check(RideChartData.axes(metric).equals(metric), "Ride readings retain their independent axes");
        ChartScale.Range shared = ChartScale.range("clock", "Time", false, 1000, 2000);
        List<RideChartData.Value> axisValues = Arrays.asList(new RideChartData.Value(0, 1500d, 0));
        RideChartData.Series a = new RideChartData.Series("a", "A", "Time", 1, 0, axisValues, shared);
        RideChartData.Series b = new RideChartData.Series("b", "B", "Time", 2, 1, axisValues, new ChartScale.Range(shared.min, shared.max));
        RideChartData.Series c = new RideChartData.Series("c", "C", "min", 3, 2, axisValues, shared);
        check(RideChartData.axes(Arrays.asList(a, b, c)).size() == 3, "Equal bounds or different units do not accidentally share axes");
        boolean frozen = false; try { RideChartData.axes(Arrays.asList(a)).clear(); } catch (UnsupportedOperationException expected) { frozen = true; }
        check(frozen, "Axis selection is immutable");
        near(20, metric.get(1).values.get(0).value, "Metric wheel speed"); near(20 / 1.609344, imperial.get(1).values.get(0).value, "Imperial wheel speed");
        near(50, metric.get(7).values.get(0).value, "Instantaneous efficiency is separate from ride average");
        check(metric.get(4).min == 0 && metric.get(4).max == 100, "Battery scale fixed to meaningful limits");
        check(!metric.get(2).available() && !metric.get(5).available() && !metric.get(6).available(), "Old rides do not invent phone data");
        check(metric.get(0).max > metric.get(0).min, "Constant data still has valid scale");
        check(points.get(0).speedKmh == 20, "Display conversion does not mutate canonical readings");
        PhoneRideStore phoneStore = new PhoneRideStore(Files.createTempDirectory("ride-chart-phone").toFile());
        phoneStore.start("delayed", 1000500, 1500);
        phoneStore.appendBatch("delayed", PhoneRideStore.row("GPS", 1001000, 2000, 43.82, -111.78, 3, 5, .2, 1500, 4), "");
        PhoneRideStore.Track track = phoneStore.load("delayed");
        List<RideChartData.Series> together = RideChartData.build(points, track, false);
        check(together.get(2).values.get(0).time == 1000, "Delayed phone start aligns using source clocks, not its own zero");
        near(18, together.get(2).values.get(0).value, "GPS speed converted from m/s independently of wheel speed");
        check(together.get(5).available(), "Recorded phone elevation included in unified plot");
        String gapId = store.start("fixture", "Gap", 2000000, 10000);
        Map<String,RideStore.Sample> row = new HashMap<>(); row.put("speed_kmh", new RideStore.Sample(10d, 10000));
        store.sample(2000000, 10000, row); store.markGap(2000500, 10500, "Bluetooth disconnected");
        row.put("speed_kmh", new RideStore.Sample(12d, 11000)); store.sample(2001000, 11000, row); store.stop(2001500,11500);
        List<RideChartData.Value> segmented = RideChartData.build(store.trend(gapId, 600), null, false).get(1).values;
        check(segmented.get(0).segment != segmented.get(1).segment, "Short gaps break plotted lines even below ten seconds");
        List<RideChartData.Value> longRide=new ArrayList<>();for(int i=0;i<10000;i++)longRide.add(new RideChartData.Value(i*1000L,(double)i,i<5000?0:1));
        RideChartData.Series series=new RideChartData.Series(0,"W",longRide);int[] visible=series.visibleRange(4500000,4510000);
        check(visible[0]==4499&&visible[1]==4512,"Viewport keeps only visible points and edge neighbors");
        check(series.typicalIntervalMs==1000,"Sampling interval cached once");
        check(Arrays.equals(series.visibleRange(0,9999000),new int[]{0,10000}),"Whole-ride view retains endpoints");
        check(Arrays.equals(series.visibleRange(-1000,-500),new int[]{0,1}),"Range before first point remains bounded");
        check(Arrays.equals(series.visibleRange(10000000,10001000),new int[]{9999,10000}),"Range after last point remains bounded");
        RideChartData.Series unordered=new RideChartData.Series(0,"W",Arrays.asList(new RideChartData.Value(2000,1d,0),new RideChartData.Value(1000,2d,1)));
        check(Arrays.equals(unordered.visibleRange(1000,1500),new int[]{0,2}),"Nonmonotonic source timeline preserves safe full traversal");
        check(Arrays.equals(new RideChartData.Series(0,"W",Collections.emptyList()).visibleRange(0,1),new int[]{0,0}),"Empty series range is safe");
        check(series.sampleAt(4500400) == longRide.get(4500), "Inspection returns the original nearest sample, not interpolation");
        check(series.sampleAt(4500600) == longRide.get(4501), "Sliding picks the next original sample");
        check(series.sampleAt(4999500) == null, "Inspection never bridges a segment boundary");
        check(series.sampleAt(4999000) == longRide.get(4999) && series.sampleAt(5000000) == longRide.get(5000), "Real samples on both gap edges remain inspectable");
        check(series.sampleAt(-1) == null && series.sampleAt(9999001) == null, "Inspection does not carry endpoints beyond recorded data");
        check(series.sampleAt(Double.NaN) == null, "Unset cursor is safe");
        List<RideChartData.Value> sparse = Arrays.asList(new RideChartData.Value(0, 12.3456, 0), new RideChartData.Value(1000, null, 0),
                new RideChartData.Value(2000, 23.4567, 0), new RideChartData.Value(3000, 34.5678, 0), new RideChartData.Value(90000, 45.6789, 0));
        RideChartData.Series gaps = new RideChartData.Series(0, "W", sparse);
        check(gaps.sampleAt(500) == null && gaps.sampleAt(1500) == null, "Missing-value spans stay unavailable, not nearest valid values");
        check(gaps.sampleAt(1000) == sparse.get(1) && gaps.sampleAt(1000).value == null, "Exact missing sample preserves its identity");
        check(gaps.sampleAt(30000) == null, "Long unobserved interval stays unavailable");
        near(23.4567, gaps.sampleAt(2400).value, "Raw numeric precision is retained before display formatting");
        near(20 / 1.609344, imperial.get(1).sampleAt(1000).value, "Inspected wheel speed follows displayed units");
        check(together.get(2).sampleAt(1000).time == 1000, "Phone readout uses the aligned scooter elapsed timestamp");
        check(unordered.sampleAt(2000).value == 1 && unordered.sampleAt(1500) == null, "Unordered timeline permits exact points but not reversed segments");
        check(new RideChartData.Series(0, "W", Collections.emptyList()).sampleAt(0) == null, "Empty series inspection is safe");
        List<RideChartData.Value> dense = new ArrayList<>();
        for (int i = 0; i < 100000; i++) { Double value = 100d; if (i == 12345) value = 9999d; else if (i == 12346) value = -9876d; else if (i == 45001) value = null; dense.add(new RideChartData.Value(i * 100L, value, i < 60000 ? 0 : 1)); }
        RideChartData.Series denseSeries = new RideChartData.Series(0, "W", dense);
        int[] plan = denseSeries.drawIndices(0, 9999900, 320);
        check(plan.length < 320 * 4 + 20, "Dense rendering is bounded by pixel columns and gap edges");
        Set<Integer> kept = new HashSet<>(); for (int encoded : plan) kept.add(encoded < 0 ? -encoded - 1 : encoded);
        for (int index : new int[]{0,12345,12346,45000,45002,59999,60000,99999}) check(kept.contains(index), "Drawing preserves endpoint/extremum/gap edge " + index);
        for (int encoded : plan) if (encoded == -45003 || encoded == -60001) check(encoded < 0, "New paths are encoded at data gaps");
        check(Arrays.stream(plan).anyMatch(i -> i == -45003) && Arrays.stream(plan).anyMatch(i -> i == -60001), "Pixel compression never joins a missing sample or segment boundary");
        check(plan == denseSeries.drawIndices(0, 9999900, 320), "Scrubbing reuses the unchanged viewport drawing plan");
        check(denseSeries.sampleAt(1234500) == dense.get(12345), "Inspection accesses original full source, including a brief spike");
        int[] zoomed = denseSeries.drawIndices(1234000,1235000,320);
        check(Arrays.stream(zoomed).anyMatch(i -> i == 12345 || i == -12346), "Zoom resolves the original short spike");
        check(denseSeries.values.size() == 100000 && denseSeries.endTime == 9999900, "Drawing never removes source data");
        RideChartData.Series isolated = new RideChartData.Series(0, "W", Arrays.asList(new RideChartData.Value(0, null, 0), new RideChartData.Value(1000, 321d, 0), new RideChartData.Value(2000, null, 0)));
        check(Arrays.equals(isolated.drawIndices(0,2000,1),new int[]{-2}), "An isolated valid source sample remains a visible standalone point");
        String bootId=store.start("fixture","Reboot clocks",600000,1000);
        Map<String,RideStore.Sample> bootRow=new HashMap<>();bootRow.put("speed_kmh",new RideStore.Sample(20d,1000));store.sample(600000,1000,bootRow);
        bootRow.put("speed_kmh",new RideStore.Sample(20d,2000));store.sample(601000,2000,bootRow);
        bootRow.put("speed_kmh",new RideStore.Sample(20d,1000));store.sample(700000,1000,bootRow);store.stop(701000,2000);
        List<RideStore.Point> bootPoints=store.fullTrend(bootId);
        phoneStore.start("boot",700000,1000);phoneStore.appendBatch("boot",PhoneRideStore.row("GPS",700500,1500,43.82,-111.78,2,5,.1,1500,2),"");
        List<RideChartData.Value> bootPhone=RideChartData.build(bootPoints,phoneStore.loadSnapshot("boot"),false,true).get(2).values;
        check(bootPhone.size()==1&&bootPhone.get(0).time==bootPoints.get(2).elapsedMs+500,"Indexed alignment disambiguates repeated monotonic clocks by matching the correct boot's wall offset");
        phoneStore.start("unmatched",900000,1000);phoneStore.appendBatch("unmatched",PhoneRideStore.row("GPS",900500,1500,43.82,-111.78,2,5,.1,1500,2),"");
        check(RideChartData.build(bootPoints,phoneStore.loadSnapshot("unmatched"),false,true).get(2).values.isEmpty(),"Unmatched phone clock epoch is excluded instead of assigned a fabricated elapsed timestamp");
        List<RideChartData.Value> slow = Arrays.asList(
                new RideChartData.Value(0, 1d, 0), new RideChartData.Value(1000, 2d, 0),
                new RideChartData.Value(2000, 0d, 0), new RideChartData.Value(3000, 3d, 0),
                new RideChartData.Value(4000, null, 0), new RideChartData.Value(5000, 1d, 0),
                new RideChartData.Value(6000, 1d, 1), new RideChartData.Value(7000, 2d, 1),
                new RideChartData.Value(90000, 2d, 1), new RideChartData.Value(91000, 2d, 1));
        double[] slowExpected = {0, 2000, 6000, 7000, 90000, 91000};
        check(Arrays.equals(slowExpected, RideChartData.lowSpeedSpans(new RideChartData.Series(1, "km/h", slow))),
                "Low-speed shading excludes threshold, missing readings, segment boundaries and long gaps");
        List<RideChartData.Value> slowMiles = new ArrayList<>();
        for (RideChartData.Value value : slow) slowMiles.add(new RideChartData.Value(value.time,
                value.value == null ? null : value.value / RideStore.KM_PER_MILE, value.segment));
        check(Arrays.equals(slowExpected, RideChartData.lowSpeedSpans(new RideChartData.Series(1, "mph", slowMiles))),
                "Low-speed shading uses identical physical threshold in miles");
        check(RideChartData.lowSpeedSpans(new RideChartData.Series(1, "km/h", segmented)).length == 0,
                "Missing electrical readings at riding speed are not labeled below walking pace");
        check(RideChartData.lowSpeedSpans(new RideChartData.Series(7, "Wh/km", sparse)).length == 0,
                "Missing efficiency cannot be used as evidence of low speed");
        check(RideChartData.lowSpeedSpans(new RideChartData.Series(1, "km/h", Arrays.asList(
                new RideChartData.Value(2000, 1d, 0), new RideChartData.Value(1000, 1d, 0)))).length == 0,
                "Reversed timestamps cannot hatch an unobserved interval");
        List<RideChartData.Value> customValues = new ArrayList<>(Arrays.asList(
                new RideChartData.Value(0, 123.456789, 0), new RideChartData.Value(1000, 100d, 0),
                new RideChartData.Value(2000, null, 0), new RideChartData.Value(3000, 75d, 1)));
        ChartScale.Range customScale = ChartScale.range("charge_power", "W", true, 75, 124);
        RideChartData.Series custom = new RideChartData.Series("charge_power", "Power", "W", 0xff56b4e9,
                19, customValues, customScale);
        check(custom.key.equals("charge_power") && custom.label.equals("Power") && custom.index == 19
                && custom.color == 0xff56b4e9, "Custom series accepts independent identity and styling");
        check(custom.scale == customScale && custom.min == customScale.min && custom.max == customScale.max,
                "Custom series preserves its requested viewing range");
        check(custom.available() && custom.endTime == 3000 && custom.typicalIntervalMs == 1000,
                "Custom series uses the recorded sampling timeline");
        near(123.456789, custom.sampleAt(0).value, "Custom inspection preserves exact recorded scalar");
        check(custom.sampleAt(1500) == null && custom.sampleAt(2500) == null,
                "Custom inspection does not bridge missing readings or segment gaps");
        customValues.clear();
        check(custom.values.size() == 4 && custom.sampleAt(0).value == 123.456789,
                "Mutating the adapter source cannot alter immutable chart data");
        boolean immutable = false;
        try { custom.values.clear(); } catch (UnsupportedOperationException expected) { immutable = true; }
        check(immutable, "Custom chart source is exposed read-only");
        check(Arrays.equals(custom.drawIndices(0, 3000, 1), new int[]{-1, 1, -4}),
                "Custom pixel buckets preserve gap-edge samples");
        RideChartData.Series extreme = new RideChartData.Series("estimated_minutes", "Est. countdown", "min",
                0xffe69f00, 0, Arrays.asList(new RideChartData.Value(0, -Double.MAX_VALUE, 0),
                new RideChartData.Value(1000, Double.MAX_VALUE, 0)), null);
        check(Double.isFinite(extreme.min) && Double.isFinite(extreme.max) && extreme.max > extreme.min,
                "Extreme custom values receive finite viewing bounds");
        for (int i = 0; i <= 4; i++) {
            double fraction = i / 4d, tick = extreme.scale.at(fraction);
            check(Double.isFinite(tick), "Extreme axis interpolation stays finite at " + fraction);
            near(fraction, extreme.scale.fraction(tick), "Extreme sample placement remains meaningful at " + fraction);
        }
        check(extreme.sampleAt(1000).value == Double.MAX_VALUE, "Safe rendering never clamps the recorded scalar");
        RideChartData.Series legacyExtreme = new RideChartData.Series(0, "W", extreme.values);
        check(Double.isFinite(legacyExtreme.min) && Double.isFinite(legacyExtreme.max),
                "Ride series also recover from overflowing imported bounds");
        RideChartData.Series sameIndex = new RideChartData.Series("temperature", "Temperature", "°C", 0xffe69f00,
                4, Arrays.asList(new RideChartData.Value(0, 20d, 0)), null);
        check(sameIndex.min > 0 && sameIndex.max < 100, "Custom color index does not trigger the ride battery scale");
        Thread.currentThread().interrupt(); boolean canceled = false;
        try { RideChartData.build(points, null, false, true); } catch (java.util.concurrent.CancellationException expected) { canceled = true; } finally { Thread.interrupted(); }
        check(canceled, "Full chart preparation honors cancellation before posting UI data");
        System.out.println("RideChartDataTest: " + checks + " assertions passed");
    }
    /** A ride sampled each second; odometer(i) is the scooter's odometer at second i (null: not sent), gapAfter marks a gap. */
    private static String odometerRide(RideStore store, String label, long wall, int seconds, java.util.function.IntFunction<Double> odometer, int gapAfter) throws Exception {
        String id = store.start("fixture", label, wall, 1000);
        for (int i = 0; i < seconds; i++) {
            long mono = 1000 + i * 1000L;
            Map<String, RideStore.Sample> row = new HashMap<>();
            row.put("speed_kmh", new RideStore.Sample(18d, mono));
            Double odo = odometer.apply(i);
            if (odo != null) row.put("odometer_km", new RideStore.Sample(odo, mono));
            store.sample(wall + i * 1000L, mono, row);
            if (i == gapAfter) store.markGap(wall + i * 1000L + 500, mono + 500, "Bluetooth disconnected");
        }
        store.stop(wall + seconds * 1000L, 1000 + seconds * 1000L);
        return id;
    }
    /** A phone journal on the ride's clocks: a moving fix each second from second 1 to last, northward, a GAP before gapAt. */
    private static PhoneRideStore.Track gpsTrack(PhoneRideStore phones, String id, long wall, int last, int gapAt) throws Exception {
        phones.start(id, wall, 1000);
        StringBuilder batch = new StringBuilder();
        for (int t = 1; t <= last; t++) {
            if (t == gapAt) batch.append(PhoneRideStore.row("GAP", wall + t * 1000L - 200, 1000 + t * 1000L - 200));
            batch.append(PhoneRideStore.row("GPS", wall + t * 1000L, 1000 + t * 1000L, 43.82 + t * 4.5e-5, -111.78, 3, 5, .2, 1500, 4));
        }
        phones.appendBatch(id, batch.toString(), "");
        phones.stop(id, wall + (last + 1) * 1000L, 1000 + (last + 1) * 1000L);
        return phones.load(id);
    }
    /** The distance line (owner, Nov 23 2026): the scooter's odometer, else the phone's GPS distance, never both. */
    /**
     * #969 round 2, F03: a panel replays a journal for Battery temperature only when the rider chose the line, on the
     * inline panel while it is on screen, for a ride that recorded temperatures whose preview has none. Every other cell
     * of the grid is no (and a panel that stops wanting it cancels its read).
     */
    private static void temperatureReplayDecision() throws Exception {
        check(RideChartData.replayTemperatures(true, false, true, false, 31d), "chosen, inline, on screen, index preview without temperatures: replay");
        check(!RideChartData.replayTemperatures(false, false, true, false, 31d), "not chosen (the default): no replay, the F03 case");
        check(!RideChartData.replayTemperatures(true, true, true, false, 31d), "the expanded panel never replays: its full load reads the journal");
        check(!RideChartData.replayTemperatures(true, false, false, false, 31d), "off screen (built but not attached, or closed): no replay");
        check(!RideChartData.replayTemperatures(true, false, true, true, 31d), "a preview that already has temperatures (reopened, from memory): no replay");
        check(!RideChartData.replayTemperatures(true, false, true, false, null), "a ride that recorded none: no replay");
        int wanted = 0;
        for (int bits = 0; bits < 32; bits++)
            if (RideChartData.replayTemperatures((bits & 1) != 0, (bits & 2) != 0, (bits & 4) != 0, (bits & 8) != 0, (bits & 16) != 0 ? 31d : null)) wanted++;
        check(wanted == 1, "exactly one of the 32 cells replays: " + wanted);
        check(!RideChartData.anyTemperature(null) && !RideChartData.anyTemperature(Collections.<RideStore.Point>emptyList()), "no points, no temperatures");
        File dir = Files.createTempDirectory("ride-chart-temperature").toFile(); RideStore store = new RideStore(dir);
        String cold = store.start("fixture", "Cold", 5000000, 1000), warm;
        for (int i = 0; i < 3; i++) { long mono = 1000 + i * 1000; Map<String,RideStore.Sample> row = new HashMap<>();
            row.put("speed_kmh", new RideStore.Sample(20d, mono)); store.sample(5000000 + i * 1000, mono, row); }
        store.stop(5003000, 4000);
        warm = store.start("fixture", "Warm", 6000000, 1000);
        for (int i = 0; i < 3; i++) { long mono = 1000 + i * 1000; Map<String,RideStore.Sample> row = new HashMap<>();
            row.put("speed_kmh", new RideStore.Sample(20d, mono)); if (i == 1) row.put("temperature_c", new RideStore.Sample(24d, mono)); store.sample(6000000 + i * 1000, mono, row); }
        store.stop(6003000, 4000);
        check(!RideChartData.anyTemperature(store.trend(cold, 600)), "a ride without temperature readings has none");
        check(RideChartData.anyTemperature(store.trend(warm, 600)), "one reading among the points is enough");
    }
    private static void distanceLine() throws Exception {
        File dir = Files.createTempDirectory("ride-chart-distance").toFile(); RideStore store = new RideStore(dir);
        PhoneRideStore phones = new PhoneRideStore(Files.createTempDirectory("ride-chart-distance-phone").toFile());
        // Scooter source: 0.1 km steps every 20 s from 1234.5 km; the line starts at zero and reads km or mi.
        String odo = odometerRide(store, "Odometer", 3000000, 61, i -> 1234.5 + (i / 20) * 0.1, -1);
        List<RideStore.Point> points = store.fullTrend(odo);
        PhoneRideStore.Track track = gpsTrack(phones, odo, 3000000, 59, -1);
        RideChartData.Series km = RideChartData.distance(points, track, false, true, 101, 202), mi = RideChartData.distance(points, track, true, true, 101, 202);
        check(km.key.equals(RideChartData.DISTANCE_KEY) && km.label.equals(RideChartData.DISTANCE_KEY), "the odometer draws it when the ride has one: " + km.label);
        check(km.unit.equals("km") && mi.unit.equals("mi"), "units follow the setting: " + km.unit + " / " + mi.unit);
        near(0, km.values.get(0).value, "the line starts at zero, not at the odometer's reading");
        near(0.3, km.values.get(km.values.size() - 1).value, "the last point is the ride's odometer distance");
        near(0.3 / RideStore.KM_PER_MILE, mi.values.get(mi.values.size() - 1).value, "in miles");
        near(0.1, km.sampleAt(25000).value, "between steps it reads the odometer's own distance");
        check(km.scale.min == 0 && km.scale.max >= 0.3, "the scale starts at zero: " + km.scale.min + ".." + km.scale.max);
        check(km.available() && km.color == RideChartData.DISTANCE_COLOR && km.index == RideChartData.DISTANCE_INDEX, "its own colour and pattern");
        Set<Integer> colours = new HashSet<>(); for (int c : RideChartData.COLORS) colours.add(c);
        check(!colours.contains(RideChartData.DISTANCE_COLOR) && RideChartData.DISTANCE_COLOR != GpsAccuracy.COLOR, "a colour no other line uses");
        check(!Arrays.asList(RideChartData.KEYS).contains(RideChartData.DISTANCE_KEY) && !RideChartData.DISTANCE_KEY.equals(GpsAccuracy.KEY), "a key of its own");
        check(!RideChartData.defaults().contains(RideChartData.DISTANCE_KEY), "off until chosen");
        // The preview (600 points) and the full journal agree.
        RideChartData.Series preview = RideChartData.distance(store.trend(odo, 600), null, false, false, 101, 202);
        near(0.3, preview.values.get(preview.values.size() - 1).value, "the preview reads the same distance");
        check(preview.label.equals(RideChartData.DISTANCE_KEY), "the preview has the same source");

        // GPS fallback: no odometer at all, so the phone's track draws it, labelled as GPS, matching the ride's GPS distance.
        String noOdo = odometerRide(store, "No odometer", 4000000, 61, i -> null, -1);
        PhoneRideStore.Track gpsOnly = gpsTrack(phones, noOdo, 4000000, 59, -1);
        RideChartData.Series gps = RideChartData.distance(store.fullTrend(noOdo), gpsOnly, false, true, 101, 202);
        check(gps.key.equals(RideChartData.DISTANCE_KEY) && gps.label.equals(RideChartData.GPS_DISTANCE_LABEL), "GPS draws it without an odometer: " + gps.label);
        check(gps.available() && gpsOnly.distanceMeters != null, "the track has a distance");
        near(gpsOnly.distanceMeters / 1000, gps.values.get(gps.values.size() - 1).value, "GPS line ends at the ride's GPS distance");
        check(gps.values.get(0).time == 1000, "on the scooter's timeline (the first fix is 1 s in)");
        RideChartData.Series gpsMiles = RideChartData.distance(store.fullTrend(noOdo), gpsOnly, true, true, 101, 202);
        near(gpsOnly.distanceMeters / 1000 / RideStore.KM_PER_MILE, gpsMiles.values.get(gpsMiles.values.size() - 1).value, "GPS distance in miles");
        for (int i = 1; i < gps.values.size(); i++) check(gps.values.get(i).value + 1e-9 >= gps.values.get(i - 1).value, "distance never goes down");
        // One odometer reading is not a distance: GPS draws the whole line rather than mixing the two.
        String oneReading = odometerRide(store, "One reading", 5000000, 61, i -> i == 10 ? 500d : null, -1);
        PhoneRideStore.Track oneTrack = gpsTrack(phones, oneReading, 5000000, 59, -1);
        RideChartData.Series single = RideChartData.distance(store.fullTrend(oneReading), oneTrack, false, true, 101, 202);
        check(single.label.equals(RideChartData.GPS_DISTANCE_LABEL) && single.values.size() == oneTrack.fullPoints().size(), "one odometer reading falls back to GPS for the whole line");
        // An odometer that steps backwards (a reset, an 8-bit wrap) is not a distance either, as for the Distance tile.
        String reset = odometerRide(store, "Reset", 6000000, 61, i -> i < 30 ? 254.0 + i * 0.01 : 0.2 + i * 0.01, -1);
        check(store.get(reset).odometerReset && store.get(reset).distanceKm == null, "the ride summary calls it a reset");
        RideChartData.Series afterReset = RideChartData.distance(store.fullTrend(reset), gpsTrack(phones, reset, 6000000, 59, -1), false, true, 101, 202);
        check(afterReset.label.equals(RideChartData.GPS_DISTANCE_LABEL), "a backwards odometer falls back to GPS");
        RideChartData.Series nothing = RideChartData.distance(store.fullTrend(reset), null, false, true, 101, 202);
        check(!nothing.available() && nothing.values.isEmpty(), "a backwards odometer and no GPS: no data, never a made-up line");

        // Gaps: a missing odometer reading is left out (never a zero), and a recorded gap breaks the line.
        String sparse = odometerRide(store, "Sparse", 7000000, 61, i -> i % 5 == 0 ? 10.0 + i * 0.005 : null, -1);
        List<RideStore.Point> sparsePoints = store.fullTrend(sparse);
        int withOdometer = 0; for (RideStore.Point p : sparsePoints) if (p.odometerKm != null) withOdometer++;
        check(withOdometer < sparsePoints.size(), "the fixture has points without an odometer reading");
        RideChartData.Series every5 = RideChartData.distance(sparsePoints, null, false, true, 101, 202);
        check(every5.values.size() == withOdometer, "only points with an odometer reading: " + every5.values.size() + " of " + sparsePoints.size());
        for (RideChartData.Value v : every5.values) check(v.value != null, "no empty points");
        check(every5.sampleAt(12000) != null, "readings 5 s apart still join up");
        String gapped = odometerRide(store, "Gap", 8000000, 61, i -> 50.0 + i * 0.005, 29);
        RideChartData.Series broken = RideChartData.distance(store.fullTrend(gapped), null, false, true, 101, 202);
        RideChartData.Value before = broken.sampleAt(29000), after = broken.sampleAt(30000);
        check(before != null && after != null && after.segment != before.segment, "a recorded gap breaks the line");
        check(!broken.connects(before, after), "and isn't bridged");
        near(0.15, after.value, "distance carries on from the ride's start after the gap");
        // GPS with a gap: the line breaks there and the distance over the gap isn't counted, as the ride's GPS distance.
        String gpsGap = odometerRide(store, "GPS gap", 9000000, 61, i -> null, -1);
        PhoneRideStore.Track gappedTrack = gpsTrack(phones, gpsGap, 9000000, 59, 30);
        RideChartData.Series gpsBroken = RideChartData.distance(store.fullTrend(gpsGap), gappedTrack, false, true, 101, 202);
        RideChartData.Value g29 = gpsBroken.sampleAt(29000), g30 = gpsBroken.sampleAt(30000);
        check(g29 != null && g30 != null && g29.segment != g30.segment && !gpsBroken.connects(g29, g30), "a GPS gap breaks the line");
        near(g29.value, g30.value, "no distance is counted across the GPS gap");
        near(gappedTrack.distanceMeters / 1000, gpsBroken.values.get(gpsBroken.values.size() - 1).value, "and the line ends at the ride's GPS distance");

        // A track with no GPS distance (fixes too slow to count as moving, or a single fix) is no data, never a flat zero.
        String still = odometerRide(store, "Still", 10000000, 61, i -> null, -1);
        phones.start(still, 10000000, 1000);
        StringBuilder slow = new StringBuilder();
        for (int t = 1; t <= 59; t++) slow.append(PhoneRideStore.row("GPS", 10000000 + t * 1000L, 1000 + t * 1000L, 43.82 + t * 1e-6, -111.78, 3, 0.2, .2, 1500, 4));
        phones.appendBatch(still, slow.toString(), "");
        phones.stop(still, 10060000, 61000);
        PhoneRideStore.Track stillTrack = phones.load(still);
        check(stillTrack.distanceMeters == null && !stillTrack.fullPoints().isEmpty(), "the fixture's track has fixes but no distance");
        RideChartData.Series noDistance = RideChartData.distance(store.fullTrend(still), stillTrack, false, true, 101, 202);
        check(!noDistance.available() && noDistance.values.isEmpty(), "a track without a distance draws no GPS distance line: " + noDistance.values.size() + " values");
        String oneFix = odometerRide(store, "One fix", 11000000, 61, i -> null, -1);
        phones.start(oneFix, 11000000, 1000);
        phones.appendBatch(oneFix, PhoneRideStore.row("GPS", 11010000, 11000, 43.82, -111.78, 3, 5, .2, 1500, 4), "");
        phones.stop(oneFix, 11060000, 61000);
        check(!RideChartData.distance(store.fullTrend(oneFix), phones.load(oneFix), false, true, 101, 202).available(), "one fix: no GPS distance line");

        // The preview's thinned points can drop the ride's first odometer reading (past 600 samples the journal keeps 0, 1,
        // then every other one, so sample 2 goes): it still counts from the ride's start.
        String thinned = odometerRide(store, "Thinned", 12000000, 1300, i -> i < 2 ? null : i == 2 ? 700.0 : 700.1 + (i / 100) * 0.1, -1);
        RideStore.Summary thinnedRide = store.get(thinned);
        List<RideStore.Point> previewPoints = store.trend(thinned, 600), allPoints = store.fullTrend(thinned);
        Double previewFirst = null; for (RideStore.Point p : previewPoints) if (p.odometerKm != null) { previewFirst = p.odometerKm; break; }
        check(previewFirst != null && previewFirst > 700.0 + 1e-6 && thinnedRide.startOdometerKm == 700.0, "the fixture's preview drops the first reading: " + previewFirst + " vs " + thinnedRide.startOdometerKm);
        RideChartData.Series fullLine = RideChartData.distance(allPoints, null, false, true, thinnedRide, 101, 202),
                previewLine = RideChartData.distance(previewPoints, null, false, false, thinnedRide, 101, 202);
        near(thinnedRide.distanceKm, fullLine.values.get(fullLine.values.size() - 1).value, "the full line ends at the ride's distance");
        near(thinnedRide.distanceKm, previewLine.values.get(previewLine.values.size() - 1).value, "the preview ends at the ride's distance too");
        // A ride whose odometer went backwards anywhere is GPS's, even when the points passed in don't show the step.
        String hiddenReset = odometerRide(store, "Hidden reset", 13000000, 61, i -> i == 30 ? 5.0 : 300.0 + i * 0.01, -1);
        RideStore.Summary hidden = store.get(hiddenReset);
        List<RideStore.Point> withoutStep = new ArrayList<>(); for (RideStore.Point p : store.fullTrend(hiddenReset)) if (p.odometerKm == null || p.odometerKm > 100) withoutStep.add(p);
        check(hidden.odometerReset && RideChartData.distance(withoutStep, null, false, true, hidden, 101, 202).label.equals(RideChartData.GPS_DISTANCE_LABEL), "the ride's own reset rules the source");

        // An old ride (no odometer, no phone journal) opens with the line offered and empty.
        String old = odometerRide(store, "Old", 1000000, 10, i -> null, -1);
        RideChartData.Series none = RideChartData.distance(store.trend(old, 600), null, false, false, 101, 202);
        check(!none.available() && none.label.equals(RideChartData.GPS_DISTANCE_LABEL) && none.scale.max > none.scale.min, "an old ride has an empty line with a valid scale");
        RideChartData.Series empty = RideChartData.distance(Collections.<RideStore.Point>emptyList(), null, true, false, 101, 202);
        check(!empty.available() && empty.unit.equals("mi"), "no points at all is safe");
    }
    /** Unsigned ride: the power line goes below zero on the brake, and the energy rows stay unavailable; a signed plot is untouched. */
    private static void inferredRegen() throws Exception {
        File dir = Files.createTempDirectory("ride-chart-regen").toFile(); RideStore store = new RideStore(dir);
        store.setCurrentDirection(RideStore.CurrentDirection.POSITIVE_IS_DRAW); String id = store.start("fixture", "Brake", 1000000, 1000);
        long t = 0; double kmh = 0, rest = 50, r = 0.08;
        for (int i = 0; i < 8; i++) unsigned(store, t++, 0.2, rest, 0);
        for (int i = 0; i < 8; i++) { kmh += 3; unsigned(store, t++, 18, rest - 18 * r, kmh); }
        for (int i = 0; i < 8; i++) unsigned(store, t++, 0.4, rest, kmh);
        for (int i = 0; i < 6; i++) { kmh -= 3.2; unsigned(store, t++, 8, rest + 8 * r, kmh); }
        for (int i = 0; i < 4; i++) unsigned(store, t++, 0.3, rest, kmh);
        store.stop(1000000 + t * 1000, 1000 + t * 1000);
        RideStore.Summary s = store.get(id);
        check(s.unsignedCurrent(), "254 with no negative current is an unsigned ride");
        List<RideStore.Point> points = store.fullTrend(id);
        List<RideChartData.Value> raw = RideChartData.build(points, null, false, true).get(0).values, shown = RideChartData.build(points, null, false, true, true).get(0).values;
        int negative = 0;
        for (RideChartData.Value v : raw) check(v.value == null || v.value >= 0, "the stored line never goes negative");
        for (int i = 0; i < shown.size(); i++) if (shown.get(i).value != null && shown.get(i).value < 0) {
            negative++; check(Math.abs(shown.get(i).value + raw.get(i).value) < 1e-9, "a flipped point is the same magnitude"); }
        check(negative >= 4, "the brake goes below zero: " + negative);
        RideChartData.Series power = RideChartData.build(points, null, false, true, true).get(0);
        check(power.directionInferred, "a plot with inferred regen says so");
        check(!RideChartData.build(points, null, false, true, true).get(1).directionInferred, "only power's direction is inferred");
        check(!RideChartData.build(points, null, false, true, false).get(0).directionInferred, "the raw plot isn't");
        check(power.notedLabel().equals(power.displayLabel()), "no note until the screen sets one");
        power.directionNote = "Direction ?";
        check(power.notedLabel().equals(power.displayLabel() + " · Direction ?"), "the label carries the note: " + power.notedLabel());
        check(s.drawWh == null && s.returnedWh == null, "an unsigned ride's draw and input stay unavailable, inference or not");
        check(s.measuredThroughputWh != null, "its throughput is still measured");
    }
    /** A signed ride keeps its stored power line and its measured draw and input. */
    private static void signedRideIsNotInferred() throws Exception {
        File dir = Files.createTempDirectory("ride-chart-signed").toFile(); RideStore store = new RideStore(dir);
        store.setCurrentDirection(RideStore.CurrentDirection.POSITIVE_IS_DRAW); String id = store.start("fixture", "Signed", 1000000, 1000);
        long t = 0; double kmh = 0;
        for (int i = 0; i < 8; i++) { kmh += 3; signed(store, t++, 18, 48.56, kmh); }
        for (int i = 0; i < 6; i++) { kmh -= 3.2; signed(store, t++, -8, 50.64, kmh); }
        store.stop(1000000 + t * 1000, 1000 + t * 1000);
        RideStore.Summary s = store.get(id);
        check(!s.unsignedCurrent(), "a scooter that signs its current is not an unsigned ride");
        check(s.drawWh != null && s.drawWh > 0 && s.returnedWh != null && s.returnedWh > 0, "its draw and input are the measured ones: " + s.drawWh + " / " + s.returnedWh);
        List<RideStore.Point> points = store.fullTrend(id);
        List<RideChartData.Value> shown = RideChartData.build(points, null, false, true, s.unsignedCurrent()).get(0).values;
        for (int i = 0; i < shown.size(); i++) check(Objects.equals(shown.get(i).value, points.get(i).powerW), "a signed point plots as stored");
        check(!RideChartData.build(points, null, false, true, s.unsignedCurrent()).get(0).directionInferred, "a signed plot is never marked inferred");
    }
    /** Different speeds on the two sides of a marked gap don't make a slowing; the same readings without one do. */
    private static void noRegenAcrossARecordedGap() throws Exception {
        RegenInference.Label[] gap = gapRide(true), joined = gapRide(false);
        for (int i = 0; i < gap.length; i++) check(gap[i] != RegenInference.Label.REGEN, "no regen on either side of the gap, at " + i + ": " + gap[i]);
        boolean found = false;
        for (RegenInference.Label label : joined) found |= label == RegenInference.Label.REGEN;
        check(found, "the same readings with no gap are read as a slowing, so the gap is what stops it");
    }
    private static RegenInference.Label[] gapRide(boolean marked) throws Exception {
        File dir = Files.createTempDirectory("ride-chart-gap").toFile(); RideStore store = new RideStore(dir);
        store.setCurrentDirection(RideStore.CurrentDirection.POSITIVE_IS_DRAW); String id = store.start("fixture", "Gap", 1000000, 1000);
        long t = 0; double kmh = 0, watts = 150, volts = 50.24, amps = watts / volts;
        for (int i = 0; i < 8; i++) unsigned(store, t++, 0.2, 50, 0);
        for (int i = 0; i < 8; i++) { kmh += 3.75; unsigned(store, t++, 18, 50 - 18 * 0.08, kmh); }
        for (int i = 0; i < 3; i++) unsigned(store, t++, 0.4, 50, 30);
        for (int i = 0; i < 3; i++) unsigned(store, t++, amps, volts, 30);
        if (marked) store.markGap(1000000 + t * 1000, 1000 + t * 1000, "Bluetooth disconnected");
        t++; // one second missed
        for (int i = 0; i < 2; i++) unsigned(store, t++, amps, volts, 20);
        store.stop(1000000 + t * 1000, 1000 + t * 1000);
        return RideChartData.regenLabels(store.fullTrend(id));
    }
    private static void signed(RideStore store, long t, double amps, double volts, double kmh) throws Exception {
        long mono = 1000 + t * 1000; Map<String,RideStore.Sample> row = new HashMap<>();
        row.put("voltage_v", new RideStore.Sample(volts, "", "V", 0x72, mono)); row.put("current_a", new RideStore.Sample(amps, "", "A", 0x72, mono));
        row.put("speed_kmh", new RideStore.Sample(kmh, mono)); row.put("current_sign_state", new RideStore.Sample(1d, mono)); row.put("battery_percent", new RideStore.Sample(90d, mono));
        store.sample(1000000 + t * 1000, mono, row);
    }
    private static void unsigned(RideStore store, long t, double amps, double volts, double kmh) throws Exception {
        long mono = 1000 + t * 1000; Map<String,RideStore.Sample> row = new HashMap<>();
        row.put("voltage_v", new RideStore.Sample(volts, "", "V", 0x72, mono)); row.put("current_a", new RideStore.Sample(amps, "", "A", 0x72, mono));
        row.put("speed_kmh", new RideStore.Sample(kmh, mono)); row.put("current_sign_state", new RideStore.Sample(254d, mono)); row.put("battery_percent", new RideStore.Sample(90d, mono));
        store.sample(1000000 + t * 1000, mono, row);
    }
}
