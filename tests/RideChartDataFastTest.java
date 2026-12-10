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
}
