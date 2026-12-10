package com.jjricks.volt;

import java.io.File;
import java.nio.file.Files;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;

/**
 * The expanded chart's FAST merge (RideChartData.forRide with RideStore.Detail; 2.0.9 spec section 3): Power, Wheel speed and
 * Voltage take the FAST samples, the 1 Hz readings move to when they were measured, each push once, gaps still break,
 * peaks survive the pixel buckets, and a ride without FAST rows (or a line without them) is drawn exactly as before.
 */
public final class RideChartDataFastTest {
    private static int checks;
    private static final long WALL = 1791806400000L;
    private static void check(boolean ok, String why) { checks++; if (!ok) throw new AssertionError(why); }

    public static void main(String[] args) throws Exception {
        mergeAndReadingTimePlacement();
        repeatedPushesDrawnOnce();
        gapsStillBreak();
        peaksSurviveBuckets();
        milesAndUntouchedLines();
        inferredRegenSignOnFastPower();
        fixtureRide();
        signCorrectionKeepsTheLaterValue();   // #1053 round 1, F01
        endReadoutShowsTheLastValue();        // #1053 round 2, the lead's P2
        cursorEdgesWithinSegments();          // #1053 round 2, the lead's P2
        holdOnlyWithinTheGapRule();           // #1053 round 2, the lead's P2
        aNewSegmentRestartsTheDedupe();       // #1053 round 2, F01
        System.out.println("RideChartDataFastTest: " + checks + " checks passed");
    }
    private static RideChartData.Series line(List<RideChartData.Series> lines, String key) {
        for (RideChartData.Series s : lines) if (s.key.equals(key)) return s;
        throw new AssertionError("No line " + key);
    }
    private static List<Long> times(RideChartData.Series s) { List<Long> t = new ArrayList<>(); for (RideChartData.Value v : s.values) t.add(v.time); return t; }
    private static List<Double> values(RideChartData.Series s) { List<Double> t = new ArrayList<>(); for (RideChartData.Value v : s.values) t.add(v.value); return t; }

    private static void mergeAndReadingTimePlacement() throws Exception {
        File dir = Files.createTempDirectory("volt-fast-chart-").toFile(); RideStore store = new RideStore(dir);
        String id = store.start("scooter", "Merge", WALL, 0);
        // Pushes measured 600 ms before each frame; FAST samples between them.
        store.sample(WALL + 1000, 1000, RideStoreFastTest.frame(1000, 600, 10, 50, 2, 10));
        store.sample(WALL + 2000, 2000, RideStoreFastTest.frame(2000, 600, 20, 49, 4, 10), Arrays.asList(
                RideStore.Fast.speed(12, 1700, 1600), RideStore.Fast.power(49.5, 3, 1750, 1650), RideStore.Fast.speed(15, 1900, 1800)));
        store.sample(WALL + 3000, 3000, RideStoreFastTest.frame(3000, 600, 30, 48, 6, 10), Arrays.asList(RideStore.Fast.speed(25, 2800, 2700)));
        store.stop(WALL + 3500, 3500);
        RideStore.Detail d = store.fullDetail(id);
        List<RideChartData.Series> lines = RideChartData.forRide(d, null, false, false, store.get(id), "c");
        RideChartData.Series speed = line(lines, "speed_kmh");
        check(times(speed).equals(Arrays.asList(1000L, 1400L, 1700L, 1900L, 2400L, 2800L)), "Pushes at their reading time (never before the first frame), FAST between: " + times(speed));
        check(values(speed).equals(Arrays.asList(10.0, 20.0, 12.0, 15.0, 30.0, 25.0)), "Values in time order: " + values(speed));
        check(speed.values.size() > d.points.size(), "More speed values than frames");
        RideChartData.Series power = line(lines, "power_w"), voltage = line(lines, "voltage_v");
        check(times(power).equals(Arrays.asList(1000L, 1400L, 1750L, 2400L)) && values(power).get(2) == 49.5 * 3, "Power: the pair at its own time: " + times(power) + values(power));
        check(times(voltage).equals(times(power)) && values(voltage).get(2) == 49.5, "Voltage with the same times: " + values(voltage));
        // Lines without FAST samples are exactly the points' (battery, energy per distance, distance, temperature).
        List<RideChartData.Series> before = RideChartData.forRide(d.points, null, false, true, false, store.get(id), "c");
        for (RideChartData.Series s : before) if (!Arrays.asList("speed_kmh", "power_w", "voltage_v").contains(s.key))
            check(RideStoreFastTest.sameValues(s, line(lines, s.key)), "Line " + s.key + " unchanged");
        // A frame whose push is older than its age limit (missing) still breaks the line at its own time.
        File missingDir = Files.createTempDirectory("volt-fast-chart-").toFile(); RideStore missingStore = new RideStore(missingDir);
        String mid = missingStore.start("scooter", "Missing", WALL, 0);
        missingStore.sample(WALL + 1000, 1000, RideStoreFastTest.frame(1000, 200, 10, 50, 2, 10));
        missingStore.sample(WALL + 2000, 2000, RideStoreFastTest.frame(2000, 3500, 10, 50, 2, 10), Arrays.asList(RideStore.Fast.speed(11, 1500, 1400)));
        missingStore.sample(WALL + 3000, 3000, RideStoreFastTest.frame(3000, 200, 12, 50, 2, 10));
        missingStore.stop(WALL + 3500, 3500);
        RideChartData.Series broken = line(RideChartData.forRide(missingStore.fullDetail(mid), null, false, false, missingStore.get(mid), "c"), "speed_kmh");
        check(times(broken).equals(Arrays.asList(1000L, 1500L, 2000L, 2800L)) && broken.values.get(2).value == null, "A missing reading stays at its frame's time: " + times(broken));
        int[] drawn = broken.drawIndices(0, 3000, 600);
        int starts = 0; for (int i : drawn) if (i < 0) starts++;
        check(starts == 2, "The missing reading breaks the line: " + Arrays.toString(drawn));
    }

    private static void repeatedPushesDrawnOnce() throws Exception {
        File dir = Files.createTempDirectory("volt-fast-chart-").toFile(); RideStore store = new RideStore(dir);
        String id = store.start("scooter", "Repeat", WALL, 0);
        // Frames 2 and 3 carry the same push (sensor clock 1800): drawn once.
        store.sample(WALL + 1000, 1000, RideStoreFastTest.frame(1000, 200, 10, 50, 2, 10));
        store.sample(WALL + 2000, 2000, RideStoreFastTest.frame(2000, 200, 20, 50, 2, 10), Arrays.asList(RideStore.Fast.speed(15, 1500, 1400)));
        store.sample(WALL + 3000, 3000, RideStoreFastTest.frame(3000, 1200, 20, 50, 2, 10), Arrays.asList(RideStore.Fast.speed(21, 2500, 2400)));
        store.stop(WALL + 3500, 3500);
        RideChartData.Series speed = line(RideChartData.forRide(store.fullDetail(id), null, false, false, store.get(id), "c"), "speed_kmh");
        check(times(speed).equals(Arrays.asList(1000L, 1500L, 1800L, 2500L)), "Each push once: " + times(speed));
        // Without FAST samples the same ride draws every frame at its own time, as today.
        RideChartData.Series old = line(RideChartData.forRide(store.fullTrend(id), null, false, true, false, store.get(id), "c"), "speed_kmh");
        check(times(old).equals(Arrays.asList(1000L, 2000L, 3000L)), "The points' line is unchanged: " + times(old));
    }

    private static void gapsStillBreak() throws Exception {
        File dir = Files.createTempDirectory("volt-fast-chart-").toFile(); RideStore store = new RideStore(dir);
        String id = store.start("scooter", "Gap", WALL, 0);
        store.sample(WALL + 1000, 1000, RideStoreFastTest.frame(1000, 200, 10, 50, 2, 10));
        store.sample(WALL + 2000, 2000, RideStoreFastTest.frame(2000, 200, 11, 50, 2, 10), Arrays.asList(RideStore.Fast.speed(10.5, 1500, 1400)));
        store.markGap(WALL + 2500, 2500, "lost");
        // The reconnect frame's push was measured before it (age 900): drawn no earlier than its segment's first frame.
        store.sample(WALL + 6000, 6000, RideStoreFastTest.frame(6000, 900, 20, 50, 2, 10));
        store.sample(WALL + 7000, 7000, RideStoreFastTest.frame(7000, 200, 21, 50, 2, 10), Arrays.asList(RideStore.Fast.speed(20.5, 6500, 6400)));
        store.stop(WALL + 7500, 7500);
        RideStore.Detail d = store.fullDetail(id);
        RideChartData.Series speed = line(RideChartData.forRide(d, null, false, false, store.get(id), "c"), "speed_kmh");
        check(times(speed).equals(Arrays.asList(1000L, 1500L, 1800L, 6000L, 6500L, 6800L)), "Clamped to the segment's start: " + times(speed));
        RideChartData.Value before = speed.values.get(2), after = speed.values.get(3);
        check(before.segment != after.segment && !speed.connects(before, after), "The gap breaks the line");
        check(speed.connects(speed.values.get(3), speed.values.get(4)), "Within a segment the line connects");
    }

    private static void peaksSurviveBuckets() throws Exception {
        File dir = Files.createTempDirectory("volt-fast-chart-").toFile(); RideStore store = new RideStore(dir);
        String id = store.start("scooter", "Peaks", WALL, 0);
        for (int k = 1; k <= 600; k++) {
            long mono = k * 1000L;
            List<RideStore.Fast> f = k == 1 ? null : Arrays.asList(RideStore.Fast.speed(k == 300 ? 47.5 : 25, mono - 600, mono - 700), RideStore.Fast.speed(25, mono - 300, mono - 400),
                    RideStore.Fast.power(50, k == 400 ? 40 : 5, mono - 500, mono - 600));
            store.sample(WALL + mono, mono, RideStoreFastTest.frame(mono, 200, 24, 50, 5, 10 + k * .007), f);
        }
        store.stop(WALL + 600_500, 600_500);
        List<RideChartData.Series> lines = RideChartData.forRide(store.fullDetail(id), null, false, false, store.get(id), "c");
        RideChartData.Series speed = line(lines, "speed_kmh"), power = line(lines, "power_w");
        double top = Double.NEGATIVE_INFINITY;
        for (int i : speed.drawIndices(0, 600_000, 40)) top = Math.max(top, speed.values.get(i < 0 ? -i - 1 : i).value);
        check(top == 47.5, "The FAST speed peak survives 40 columns: " + top);
        double peak = Double.NEGATIVE_INFINITY;
        for (int i : power.drawIndices(0, 600_000, 40)) peak = Math.max(peak, power.values.get(i < 0 ? -i - 1 : i).value);
        check(peak == 2000, "The FAST power peak survives: " + peak);
        check(store.get(id).maximumSpeedKmh == 47.5 && store.get(id).peakAbsolutePowerW == 2000, "Stats agree with the graph's top");
    }

    private static void milesAndUntouchedLines() throws Exception {
        File dir = Files.createTempDirectory("volt-fast-chart-").toFile(); RideStore store = new RideStore(dir);
        String id = store.start("scooter", "Miles", WALL, 0);
        store.sample(WALL + 1000, 1000, RideStoreFastTest.frame(1000, 200, 16.09344, 50, 2, 10));
        store.sample(WALL + 2000, 2000, RideStoreFastTest.frame(2000, 200, 16.09344, 50, 2, 10), Arrays.asList(RideStore.Fast.speed(32.18688, 1500, 1400)));
        store.stop(WALL + 2500, 2500);
        RideChartData.Series mph = line(RideChartData.forRide(store.fullDetail(id), null, true, false, store.get(id), "c"), "speed_kmh");
        check(Math.abs(mph.values.get(1).value - 20) < 1e-5 && Math.abs(mph.values.get(0).value - 10) < 1e-9, "mph for FAST samples and pushes alike: " + values(mph));
        // Speed only: power and voltage have no FAST samples, so they are the points' lines.
        RideStore.Detail d = store.fullDetail(id);
        List<RideChartData.Series> merged = RideChartData.forRide(d, null, false, false, store.get(id), "c"), plain = RideChartData.forRide(d.points, null, false, true, false, store.get(id), "c");
        check(RideStoreFastTest.sameValues(line(plain, "power_w"), line(merged, "power_w")) && RideStoreFastTest.sameValues(line(plain, "voltage_v"), line(merged, "voltage_v")),
                "Lines without FAST samples drawn exactly as before");
    }

    private static void inferredRegenSignOnFastPower() throws Exception {
        // Regen labels come from the frames: a FAST power sample takes its frame's label, so the line never saws across zero.
        File dir = Files.createTempDirectory("volt-fast-chart-").toFile(); RideStore store = new RideStore(dir);
        String id = store.start("scooter", "Regen", WALL, 0);
        for (int k = 1; k <= 40; k++) {
            long mono = k * 1000L;
            store.sample(WALL + mono, mono, RideStoreFastTest.frame(mono, 200, Math.max(0, 40 - k), 50, k > 20 ? 4 : 8, 10 + k * .005),
                    k == 1 ? null : Arrays.asList(RideStore.Fast.power(50, k > 20 ? 4 : 8, mono - 500, mono - 600)));
        }
        store.stop(WALL + 40_500, 40_500);
        RideStore.Detail d = store.fullDetail(id);
        RegenInference.Label[] labels = RideChartData.regenLabels(d.points);
        List<RideChartData.Value> merged = RideChartData.fastValues(d, 0, false, labels);
        for (int i = 0; i < d.power.size(); i++) {
            boolean regen = labels[d.power.frame(i)] == RegenInference.Label.REGEN;
            RideChartData.Value v = null;
            for (RideChartData.Value x : merged) if (x.time == d.power.elapsedMs(i) && x.segment == d.power.segment(i)) v = x;
            check(v != null && (regen ? v.value < 0 : v.value > 0), "FAST power takes its frame's label: " + i);
        }
    }

    private static void fixtureRide() throws Exception {
        File dir = Files.createTempDirectory("volt-fast-chart-").toFile();
        File journal = FastRideFixture.write(dir);
        RideStore store = new RideStore(dir);
        RideStore.Detail d = store.fullDetail(FastRideFixture.ID);
        List<RideChartData.Series> lines = RideChartData.forRide(d, null, false, false, store.get(FastRideFixture.ID), "c");
        for (String key : new String[] {"speed_kmh", "power_w", "voltage_v"}) {
            RideChartData.Series s = line(lines, key);
            for (int i = 1; i < s.values.size(); i++) {
                RideChartData.Value a = s.values.get(i - 1), b = s.values.get(i);
                check(a.segment < b.segment || a.segment == b.segment && a.time <= b.time, key + " ordered by segment then time at " + i);
            }
        }
        check(line(lines, "speed_kmh").values.size() > 2 * d.points.size(), "The fixture's speed line is more than twice as dense: " + line(lines, "speed_kmh").values.size());
        check(journal.isFile(), "Fixture journal");
    }

    /**
     * F01: a 0x79 sign correction (Telemetry.refreshSignedReadings) rewrites a reading's current, and so its power, but keeps
     * its clock. When the clock repeats, the later frame's value is drawn, once, at the reading's time.
     */
    private static void signCorrectionKeepsTheLaterValue() throws Exception {
        File dir = Files.createTempDirectory("volt-fast-chart-").toFile(); RideStore store = new RideStore(dir);
        store.setCurrentDirection(RideStore.CurrentDirection.POSITIVE_IS_DRAW);
        String id = store.start("scooter", "Sign", WALL, 0);
        store.sample(WALL + 1000, 1000, RideStoreFastTest.frame(1000, 200, 10, 50, 2, 10));
        // Frames 2 and 3 carry the same 0x90 push (clock 1800); frame 3's current has its corrected sign.
        store.sample(WALL + 2000, 2000, RideStoreFastTest.frame(2000, 200, 20, 50, 4, 10), Arrays.asList(RideStore.Fast.power(50, 3, 1500, 1400)));
        store.sample(WALL + 3000, 3000, RideStoreFastTest.frame(3000, 1200, 20, 50, -4, 10), Arrays.asList(RideStore.Fast.power(50, -3, 2500, 2400)));
        store.stop(WALL + 3500, 3500);
        RideStore.Detail d = store.fullDetail(id);
        check(d.points.get(1).powerW != null && d.points.get(2).powerW != null && !d.points.get(1).powerW.equals(d.points.get(2).powerW),
                "fixture: the frames' powers differ in sign: " + d.points.get(1).powerW + " " + d.points.get(2).powerW);
        RideChartData.Series power = line(RideChartData.forRide(d, null, false, false, store.get(id), "c"), "power_w");
        check(times(power).equals(Arrays.asList(1000L, 1500L, 1800L, 2500L)), "The push once, at its reading time: " + times(power));
        check(values(power).get(2).equals(d.points.get(2).powerW), "The later (corrected) frame's value: " + values(power));
    }

    /** The view's chart end (RideChartView.set: the largest endTime of every line). */
    private static long chartEnd(List<RideChartData.Series> lines) { long end = 1; for (RideChartData.Series s : lines) end = Math.max(end, s.endTime); return end; }
    private static RideChartData.Value lastValid(RideChartData.Series s) {
        for (int i = s.values.size() - 1; i >= 0; i--) { RideChartData.Value v = s.values.get(i); if (v.value != null && Double.isFinite(v.value)) return v; }
        return null;
    }

    /**
     * #1053 round 2 (the lead's P2, found by PR2's validation): a line with FAST samples is drawn at reading time, so it ends
     * just before the chart does. The expanded chart opens its cursor at the end, where Power, Wheel speed and Voltage read
     * "—" unless the readout holds each line's last reading up to its segment's last frame, as a 1 Hz line (drawn at its
     * frames) shows it there.
     */
    private static void endReadoutShowsTheLastValue() throws Exception {
        File dir = Files.createTempDirectory("volt-fast-chart-").toFile();
        FastRideFixture.write(dir);
        RideStore store = new RideStore(dir);
        RideStore.Detail d = store.fullDetail(FastRideFixture.ID);
        List<RideChartData.Series> lines = RideChartData.forRide(d, null, false, false, store.get(FastRideFixture.ID), "c");
        List<RideChartData.Series> plain = RideChartData.forRide(d.points, null, false, true, false, store.get(FastRideFixture.ID), "c");
        long end = chartEnd(lines);
        check(end == chartEnd(plain) && end == d.points.get(d.points.size() - 1).elapsedMs, "fixture: the chart ends at the last frame: " + end);
        for (String key : new String[] {"power_w", "speed_kmh", "voltage_v"}) {
            RideChartData.Series s = line(lines, key);
            RideChartData.Value last = lastValid(s);
            check(last != null && last.time < end, "fixture: " + key + "'s line ends before the chart: " + (last == null ? null : last.time) + " < " + end);
            RideChartData.Value at = s.sampleAt(end);
            check(at == last, key + " reads its last value at the chart's end: " + (at == null ? "—" : at.value) + " (last " + last.value + ")");
            check(s.sampleAt((last.time + end) / 2.0) == last, key + " reads its last value between its last reading and the end");
            check(line(plain, key).sampleAt(end) != null && line(plain, key).sampleAt(end).value != null, "fixture: the 1 Hz line (2.0.8's) reads a value there too");
            check(s.sampleAt(end + 1) == null, key + ": nothing past the end");
        }
        // Lines without FAST samples are untouched: no hold, as before.
        RideChartData.Series battery = line(lines, "battery_percent");
        check(battery.sampleAt(end) == lastValid(battery) && battery.sampleAt(end + 1) == null, "Battery % unchanged at the end");
    }

    /**
     * The cursor's other edges, on a ride with a gap: the start, each segment's first frame (a reading clamped there), each
     * segment's last frame (held), the gap between the segments (nothing, never carried across), and past the end.
     */
    private static void cursorEdgesWithinSegments() throws Exception {
        File dir = Files.createTempDirectory("volt-fast-chart-").toFile(); RideStore store = new RideStore(dir);
        String id = store.start("scooter", "Edges", WALL, 0);
        store.sample(WALL + 1000, 1000, RideStoreFastTest.frame(1000, 200, 10, 50, 2, 10));
        store.sample(WALL + 2000, 2000, RideStoreFastTest.frame(2000, 200, 11, 51, 3, 10), Arrays.asList(RideStore.Fast.speed(10.5, 1500, 1400), RideStore.Fast.power(50.5, 2.5, 1550, 1450)));
        store.markGap(WALL + 2500, 2500, "lost");
        store.sample(WALL + 6000, 6000, RideStoreFastTest.frame(6000, 900, 20, 49, 4, 10));
        store.sample(WALL + 7000, 7000, RideStoreFastTest.frame(7000, 200, 21, 48, 5, 10), Arrays.asList(RideStore.Fast.speed(20.5, 6500, 6400), RideStore.Fast.power(48.5, 4.5, 6550, 6450)));
        store.stop(WALL + 7500, 7500);
        RideStore.Detail d = store.fullDetail(id);
        List<RideChartData.Series> lines = RideChartData.forRide(d, null, false, false, store.get(id), "c");
        RideChartData.Series speed = line(lines, "speed_kmh"), power = line(lines, "power_w"), voltage = line(lines, "voltage_v");
        check(times(speed).equals(Arrays.asList(1000L, 1500L, 1800L, 6000L, 6500L, 6800L)), "fixture: speed's times: " + times(speed));
        check(chartEnd(lines) == 7000, "fixture: the chart ends at 7000: " + chartEnd(lines));
        // The start and each segment's first frame: a real reading there (clamped to the frame).
        check(speed.sampleAt(1000).value == 10 && speed.sampleAt(6000).value == 20, "The start and the second segment's first frame read their own readings");
        check(power.sampleAt(1000).value == 100 && voltage.sampleAt(6000).value == 49, "Power and Voltage at those edges too");
        // Each segment's last frame: the last reading, held (frame 2's push at 1800; frame 4's at 6800).
        check(speed.sampleAt(2000).value == 11 && speed.sampleAt(1900).value == 11, "Segment 1's last frame reads its last reading: " + speed.sampleAt(2000));
        check(power.sampleAt(2000).value == 51 * 3 && voltage.sampleAt(2000).value == 51, "Power and Voltage at segment 1's last frame");
        check(speed.sampleAt(7000).value == 21 && power.sampleAt(7000).value == 48 * 5 && voltage.sampleAt(7000).value == 48, "The end reads each line's last reading");
        // Never carried across the gap, before the start, or past the end.
        check(speed.sampleAt(2001) == null && speed.sampleAt(4000) == null && speed.sampleAt(5999) == null, "Nothing in the gap between the segments");
        check(power.sampleAt(2001) == null && voltage.sampleAt(5999) == null, "Power and Voltage: nothing in the gap");
        check(speed.sampleAt(999) == null && speed.sampleAt(7001) == null, "Nothing before the start or past the end");
        // Between two readings inside a segment, the nearest one, as before.
        check(speed.sampleAt(1600).value == 10.5 && speed.sampleAt(1700).value == 11, "Inside a segment: the nearest reading");
    }

    /** The hold is the gap rule's (connects: 10 s, or 3 typical intervals), only to the segment's last frame, and only on a line drawn at reading time. */
    private static void holdOnlyWithinTheGapRule() {
        List<RideChartData.Value> v = Arrays.asList(new RideChartData.Value(0, 10.0, 0), new RideChartData.Value(1000, 11.0, 0),
                new RideChartData.Value(30000, 20.0, 1), new RideChartData.Value(31000, 21.0, 1));
        java.util.Map<Integer, Long> ends = new java.util.HashMap<>(); ends.put(0, 20000L); ends.put(1, 31500L);
        RideChartData.Series held = new RideChartData.Series(1, "km/h", v, true, ends);
        check(held.sampleAt(11000) == v.get(1), "Held up to 10 s after the last reading");
        check(held.sampleAt(11001) == null, "Not past the gap rule, though the segment runs to 20 s");
        check(held.sampleAt(31500) == v.get(3) && held.sampleAt(31501) == null, "To the last segment's end, not past it");
        check(held.sampleAt(-1) == null, "Nothing before the first reading");
        check(new RideChartData.Series(1, "km/h", v, true).sampleAt(1500) == null, "A line drawn at its frames (no segment ends) is unchanged");
        // A missing reading ends the hold: the frame with it is the point after, in the same segment.
        List<RideChartData.Value> missing = Arrays.asList(new RideChartData.Value(0, 10.0, 0), new RideChartData.Value(800, 11.0, 0), new RideChartData.Value(2000, null, 0));
        ends.put(0, 2000L);
        RideChartData.Series broken = new RideChartData.Series(1, "km/h", missing, true, ends);
        check(broken.sampleAt(1500) == null && broken.sampleAt(2000) == missing.get(2), "A missing last reading reads as missing, as at 1 Hz");
        // An old recovered ride's clock runs backwards between segments (unordered): the hold still ends each segment.
        List<RideChartData.Value> back = Arrays.asList(new RideChartData.Value(5000, 10.0, 0), new RideChartData.Value(5800, 11.0, 0),
                new RideChartData.Value(1000, 20.0, 1), new RideChartData.Value(1800, 21.0, 1));
        java.util.Map<Integer, Long> backEnds = new java.util.HashMap<>(); backEnds.put(0, 6000L); backEnds.put(1, 2000L);
        RideChartData.Series unordered = new RideChartData.Series(1, "km/h", back, true, backEnds);
        check(unordered.sampleAt(6000) == back.get(1) && unordered.sampleAt(2000) == back.get(3), "Unordered: each segment's end holds its last reading");
        check(unordered.sampleAt(6001) == null && unordered.sampleAt(3000) == null, "Unordered: nothing past a segment's end");
    }

    /**
     * F01 (#1053 round 2): the repeated-clock dedupe starts again at each segment. After a reboot the uptime clock starts
     * over, so a reading in the new segment can carry the same clock as the last one before it: it is a new reading, drawn
     * in its own segment, and the earlier segment's value stays.
     */
    private static void aNewSegmentRestartsTheDedupe() throws Exception {
        File dir = Files.createTempDirectory("volt-fast-chart-").toFile(); RideStore store = new RideStore(dir);
        String id = store.start("scooter", "Reboot", WALL, 0);
        store.sample(WALL + 1000, 1000, RideStoreFastTest.frame(1000, 200, 10, 50, 2, 10));
        store.sample(WALL + 2000, 2000, RideStoreFastTest.frame(2000, 200, 11, 50, 2, 10), Arrays.asList(RideStore.Fast.speed(10.5, 1500, 1400)));
        // The phone reboots: recovery starts a new segment, and the uptime clock starts over, so frame 3's push carries
        // frame 2's sensor clock (1800).
        RideStore rebooted = new RideStore(dir);
        check(id.equals(rebooted.activeId()), "fixture: recovered as the active ride");
        rebooted.sample(WALL + 60000, 2000, RideStoreFastTest.frame(2000, 200, 30, 50, 2, 10));
        rebooted.sample(WALL + 61000, 3000, RideStoreFastTest.frame(3000, 200, 31, 50, 2, 10), Arrays.asList(RideStore.Fast.speed(30.5, 2500, 2400)));
        rebooted.stop(WALL + 61500, 3500);
        RideStore.Detail d = rebooted.fullDetail(id);
        check(d.points.size() == 4 && d.points.get(1).segment != d.points.get(2).segment, "fixture: two segments: " + d.points.size());
        check(d.readMono(1, true) == d.readMono(2, true), "fixture: frames 2 and 3 carry the same sensor clock: " + d.readMono(1, true) + " " + d.readMono(2, true));
        RideChartData.Series speed = line(RideChartData.forRide(d, null, false, false, rebooted.get(id), "c"), "speed_kmh");
        List<Double> before = new ArrayList<>(), after = new ArrayList<>();
        for (RideChartData.Value v : speed.values) (v.segment == d.points.get(0).segment ? before : after).add(v.value);
        check(before.equals(Arrays.asList(10.0, 10.5, 11.0)), "The first segment keeps its own last reading: " + before);
        check(after.equals(Arrays.asList(30.0, 30.5, 31.0)), "The reading after the reboot is drawn in its own segment: " + after);
    }
}
