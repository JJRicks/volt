package com.jjricks.volt;

import java.io.BufferedReader;
import java.io.File;
import java.io.FileInputStream;
import java.io.InputStreamReader;
import java.io.Reader;
import java.lang.reflect.Method;
import java.nio.file.Files;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Calendar;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Random;
import java.util.TimeZone;

/**
 * The iPhone parity kit's golden cases for range and rides (ios/Parity/rides-v1.json; ios/README.md, "Parity kit"):
 * PowerSign, the live and learned range, the range figure, a ride's summary maths replayed from its journal rows, the
 * automatic ends (RideAutoStopPolicy, RideChargeRule, RideAutoEnds), the riding totals and the averages.
 *
 * Inputs follow the shapes of Volt's own tests (PowerSignTest, LiveRangeScenarios, LearnedRangeEstimateTest's fixtures,
 * RideAutoStopPolicyTest, RideTotalsTest) plus seeded random sequences; every expected value is what the Java computes.
 * Rides are recorded through RideStore into a temporary folder and handed to the Swift side as the journal's own rows.
 * Synthetic data only: no owner recordings, routes or keys.
 */
final class ParityExportRides {
    private ParityExportRides() {}

    private static final long NOW = 1800000000000L, DAY = 86400000L;
    private static final List<File> folders = new ArrayList<File>();

    static String rides() throws Exception {
        ParityExport.Json out = new ParityExport.Json();
        try {
            out.open('{');
            out.key("format").str("volt-parity").key("version").num(ParityExport.VERSION).key("generator").str("tests/ParityExportRides.java")
                    .key("covers").str("PowerSign, LiveRangeEstimator, RangeReadout, LearnedRangeEstimate, RangeSource, RangeFollowPolicy, "
                            + "RangeFigure, RideText, RideStore's summary maths, RideAutoStopPolicy, RideChargeRule, RideAutoEnds, RideTotals, "
                            + "RideTotalsLadder, RideAverages");
            powerSign(out);
            rangeFollow(out);
            rangeSource(out);
            text(out);
            List<Ride> rides = rideFixtures();
            ridesSection(out, rides);
            keepRule(out);
            charts(out, rides);
            List<LearnedRangeEstimate.Result> learned = learnedSection(out, rides);
            liveRange(out, learned);
            autoStop(out);
            chargeRule(out);
            autoEnds(out);
            totals(out);
            ladder(out);
            averages(out);
            out.close('}');
        } finally {
            for (File folder : folders) remove(folder);
            folders.clear();
        }
        return out.toString();
    }

    /** For ParityExportRideHistory, which records the same fixtures: removes their temporary folders. */
    static void removeFixtures() {
        for (File folder : folders) remove(folder);
        folders.clear();
    }

    // ---------------------------------------------------------------- helpers

    private static void d(ParityExport.Json out, String key, Double value) {
        out.key(key);
        if (value == null) out.nul(); else out.dbl(value);
    }
    private static void s(ParityExport.Json out, String key, String value) {
        out.key(key);
        if (value == null) out.nul(); else out.str(value);
    }
    private static void l(ParityExport.Json out, String key, Long value) {
        out.key(key);
        if (value == null) out.nul(); else out.num(value);
    }
    private static void formatted(ParityExport.Json out, String key, Formatted value) {
        out.key(key);
        if (value == null) { out.nul(); return; }
        out.open('{').key("text").str(value.toString()).key("numbers").open('[');
        for (int range : value.numberRanges()) out.num(range);
        out.close(']').key("units").open('[');
        for (int range : value.unitRanges()) out.num(range);
        out.close(']').close('}');
    }
    private static void remove(File file) {
        File[] children = file.listFiles();
        if (children != null) for (File child : children) remove(child);
        file.delete();
    }
    private static Object call(Class<?> type, Object target, String name, Class<?>[] types, Object... args) throws Exception {
        Method method = type.getDeclaredMethod(name, types);
        method.setAccessible(true);
        return method.invoke(target, args);
    }

    // ---------------------------------------------------------------- PowerSign

    private static void powerSign(ParityExport.Json out) {
        out.key("powerSign").open('[');
        List<double[][]> sequences = new ArrayList<double[][]>();
        // PowerSignTest's sequences: {kind (0 sign state, 1 current), value}.
        sequences.add(new double[][] {{1, 5}});
        sequences.add(new double[][] {{0, 0}});
        sequences.add(new double[][] {{0, 1}});
        sequences.add(new double[][] {{0, 254}, {1, 12.5}, {1, 0}, {1, -0.0}});
        sequences.add(new double[][] {{1, -3}, {0, 254}});
        sequences.add(new double[][] {{0, 254}, {1, -0.5}});
        sequences.add(new double[][] {{0, 1}, {1, -8}, {0, 254}, {1, -9}, {0, 0}});
        sequences.add(new double[][] {{0, 254}, {0, 1}, {1, -4}});
        sequences.add(new double[][] {{0, 254}, {1, -4}, {0, 1}});
        // The UT5 MAX sends no sign state: currents only, either sign.
        sequences.add(new double[][] {{1, 12}, {1, -2.16}, {1, 30.5}, {1, 0}});
        Random random = new Random(20261203);
        double[] states = {0, 1, 254, 2, 255}, currents = {-3, -0.0, 0, 5, 12.5, -0.25, 40};
        for (int i = 0; i < 40; i++) {
            double[][] steps = new double[2 + random.nextInt(9)][];
            for (int j = 0; j < steps.length; j++) {
                boolean sign = random.nextInt(3) == 0;
                steps[j] = new double[] {sign ? 0 : 1, sign ? states[random.nextInt(states.length)] : currents[random.nextInt(currents.length)]};
            }
            sequences.add(steps);
        }
        for (double[][] steps : sequences) {
            PowerSign sign = new PowerSign();
            out.open('{').key("steps").open('[');
            for (double[] step : steps) {
                if (step[0] == 0) sign.signState(step[1]); else sign.current(step[1]);
                out.open('{').key("op").str(step[0] == 0 ? "signState" : "current").key("value").dbl(step[1])
                        .key("expect").open('{').key("state").num(sign.state()).key("signedNow").bool(sign.signedNow())
                        .key("signedRide").bool(sign.signedRide()).key("present").bool(sign.present()).key("everKnown").bool(sign.everKnown())
                        .key("latestUnknown").bool(sign.latestUnknown()).key("sawNegative").bool(sign.sawNegative()).close('}').close('}');
            }
            out.close(']').close('}');
        }
        out.close(']');
    }

    // ---------------------------------------------------------------- RangeFollowPolicy and RangeSource

    private static void rangeFollow(ParityExport.Json out) {
        out.key("rangeFollow").open('{').key("targets").open('[');
        int[][] offered = {null, {}, {2, 3}, {3, 4}, {2, 3, 4}, {4}, {2}, {3}};
        Double[] modes = {null, Double.NaN, 1d, 2d, 3d, 4d, 11d, 2.5};
        for (int pid : new int[] {2538, 2539, 0})
            for (Double mode : modes)
                for (int[] offer : offered) {
                    out.open('{').key("pid").num(pid);
                    d(out, "mode", mode);
                    offeredJson(out, offer);
                    Integer target = RangeFollowPolicy.target(pid, mode, offer);
                    l(out, "expect", target == null ? null : (long) target);
                    out.close('}');
                }
        out.close(']');
        // RangeFollowPolicyTest's shape: one attempt per profile and mode, reconnects, a disabled toggle, simulation keys.
        out.key("sequences").open('[');
        Random random = new Random(41);
        for (int c = 0; c < 12; c++) {
            RangeFollowPolicy policy = new RangeFollowPolicy();
            out.open('{').key("steps").open('[');
            for (int i = 0; i < 30; i++) {
                int op = random.nextInt(20);
                if (op == 0) { policy.reset(); out.open('{').key("op").str("reset").close('}'); continue; }
                if (op == 1) { policy.forgetSimulation(); out.open('{').key("op").str("forgetSimulation").close('}'); continue; }
                String profile = random.nextInt(8) == 0 ? null : random.nextInt(6) == 0 ? "" : random.nextInt(4) == 0
                        ? RangeFollowPolicy.simulationKey("p1") : random.nextBoolean() ? "p1" : "p2";
                int pid = random.nextInt(6) == 0 ? 2539 : 2538;
                Double mode = modes[random.nextInt(modes.length)];
                int[] offer = offered[random.nextInt(offered.length)];
                Integer current = random.nextInt(5) == 0 ? null : new int[] {2, 3, 4}[random.nextInt(3)];
                boolean connected = random.nextInt(8) != 0, ready = random.nextInt(8) != 0, busy = random.nextInt(8) == 0,
                        fresh = random.nextInt(8) != 0, enabled = random.nextInt(8) != 0;
                Integer next = policy.next(profile, pid, mode, offer, current, connected, ready, busy, fresh, enabled);
                out.open('{').key("op").str("next");
                s(out, "profile", profile);
                out.key("pid").num(pid);
                d(out, "mode", mode);
                offeredJson(out, offer);
                l(out, "current", current == null ? null : (long) current);
                out.key("connected").bool(connected).key("ready").bool(ready).key("busy").bool(busy).key("fresh").bool(fresh).key("enabled").bool(enabled);
                l(out, "expect", next == null ? null : (long) next);
                out.close('}');
            }
            out.close(']').close('}');
        }
        out.close(']').close('}');
    }
    private static void offeredJson(ParityExport.Json out, int[] offer) {
        out.key("offered");
        if (offer == null) { out.nul(); return; }
        out.open('[');
        for (int value : offer) out.num(value);
        out.close(']');
    }

    private static void rangeSource(ParityExport.Json out) {
        out.key("rangeSource").open('[');
        for (String profile : new String[] {null, "", "p1"})
            for (String stored : new String[] {null, "", "scooter", "learned", "Learned"}) {
                out.open('{').key("kind").str("learned");
                s(out, "profile", profile);
                s(out, "stored", stored);
                out.key("expect").bool(RangeSource.learned(profile, stored)).close('}');
            }
        Double[] batteries = {null, 55d, Double.NaN}, kms = {null, 31.5, Double.NaN, Double.POSITIVE_INFINITY, 0d};
        for (boolean learned : new boolean[] {false, true})
            for (boolean simulating : new boolean[] {false, true})
                for (Double battery : batteries)
                    for (Double km : kms) {
                        out.open('{').key("kind").str("learnedKm").key("learned").bool(learned).key("simulating").bool(simulating);
                        d(out, "battery", battery);
                        d(out, "km", km);
                        d(out, "expect", RangeSource.learnedKm(learned, simulating, battery, km));
                        out.close('}');
                    }
        out.open('{').key("kind").str("key").key("profile").str("p1").key("expect").str(RangeSource.key("p1")).close('}');
        out.close(']');
    }

    // ---------------------------------------------------------------- display text (English)

    private static void text(ParityExport.Json out) {
        out.key("text").open('[');
        double[] values = {0, 0.004, 0.005, 0.0049999, 0.125, 1.005, 1.6, 2.5, 3.5, 12.345, 31.5, 49.5, 50.5, 99.95, 100, 1234.5678, 0.3, 16.09344, 1e-7,
                -0.004, -0.5, -12.3, 1e308, Double.MAX_VALUE, Double.NaN, Double.POSITIVE_INFINITY, Double.NEGATIVE_INFINITY};
        String[] units = {"mi", "km", "dual"};
        for (double value : values)
            for (String unit : units) {
                case_(out, "rangeFigure", value, unit, 0, RangeFigure.of(value, unit));
                case_(out, "rangeFigurePrimary", value, unit, 0, RangeFigure.primary(value, unit));
                case_(out, "distance", value, unit, 2, RideText.distance(value, unit));
                case_(out, "distance", value, unit, 1, RideText.distance(value, unit, 1));
                case_(out, "speed", value, unit, 1, RideText.speed(value, unit));
            }
        for (double value : values)
            for (int decimals : new int[] {0, 1, 2}) case_(out, "quantityWh", value, "", decimals, RideText.quantity(value, "Wh", decimals));
        for (double value : values)
            for (String unit : units)
                for (boolean net : new boolean[] {false, true}) {
                    out.open('{').key("kind").str("efficiency").key("value").dbl(value).key("perMile").dbl(value * RideStore.KM_PER_MILE)
                            .key("units").str(unit).key("net").bool(net);
                    formatted(out, "expect", RideText.efficiency(value, value * RideStore.KM_PER_MILE, net, unit));
                    out.close('}');
                }
        out.close(']');
    }
    private static void case_(ParityExport.Json out, String kind, double value, String units, int decimals, Formatted expect) {
        out.open('{').key("kind").str(kind).key("value").dbl(value).key("units").str(units).key("decimals").num(decimals);
        formatted(out, "expect", expect);
        out.close('}');
    }

    // ---------------------------------------------------------------- rides: journals and their summaries

    /** A ride recorded through RideStore; its journal's rows are the Swift side's input. */
    static final class Ride {
        final String name;
        RideStore store;
        final File folder;
        String id;
        RideStore.Summary summary;
        LearnedRangeEstimate.Evidence evidence;
        Ride(String name) throws Exception {
            this.name = name;
            folder = Files.createTempDirectory("volt-parity-ride-").toFile();
            folders.add(folder);
            store = new RideStore(folder);
        }
        void direction(RideStore.CurrentDirection direction) throws Exception { store.setCurrentDirection(direction); }
        void start(String profile, long wall, long mono) throws Exception { id = store.start(profile, "Synthetic", wall, mono); }
        void sample(long wall, long mono, Map<String, RideStore.Sample> values) throws Exception { store.sample(wall, mono, values); }
        /** A process restart mid-ride: a new store finds the journal unfinished and recovers it. */
        void restart() throws Exception { store = new RideStore(folder); }
        Ride stop(long wall, long mono, String reason) throws Exception {
            store.stop(wall, mono, reason);
            summary = store.get(id);
            evidence = LearnedRangeEstimate.inspect(summary, store.fullTrend(id));
            return this;
        }
        Ride unfinished() throws Exception {
            summary = store.activeSummary();
            evidence = LearnedRangeEstimate.inspect(summary, null);
            return this;
        }
        File journal() { return new File(folder, id + ".csv"); }
    }

    private static Map<String, RideStore.Sample> values() { return new LinkedHashMap<String, RideStore.Sample>(); }
    private static RideStore.Sample at(double value, long mono) { return new RideStore.Sample(value, mono); }
    private static RideStore.Sample electrical(double value, long mono) { return new RideStore.Sample(value, "", "", 0x72, mono); }

    static List<Ride> rideFixtures() throws Exception {
        List<Ride> rides = new ArrayList<Ride>();
        // LearnedRangeEstimateTest's distance-model fixtures (every 2 s instead of every second).
        rides.add(fixture("A", 8, 2, "normal", NOW, 600));
        rides.add(fixture("A", 8, 1.2, "normal", NOW, 600));
        rides.add(fixture("A", 4, 1.2, "normal", NOW, 600));
        rides.add(fixture("B", 50, 50, "normal", NOW, 600));
        rides.add(fixture("A", 20, 20, "normal", NOW - 91 * DAY, 600));
        rides.add(fixture("A", 2, .5, "normal", NOW, 600));
        rides.add(fixture("A", 4, 1.2, "one_rebound", NOW, 600));
        rides.add(fixture("A", 8, 2, "no_temperature", NOW, 600));
        for (String mode : new String[] {"gap", "rebound", "charging", "reset", "missing_first_soc", "missing_last_odo", "speed_missing",
                "soc_missing", "clock", "distance_mismatch"})
            rides.add(fixture("A", 8, 2, mode, NOW, 600));
        rides.add(fixture("A", 4, 2, "normal", NOW, 20));
        rides.add(fixture("A", 4, 2, "normal", NOW + DAY, 600));
        rides.add(fixture("A", 20, 3, "active", NOW, 300));
        // The energy model's fixtures: confirmed direction, unsigned current (GT3 Max), the negative convention, regen,
        // a gap, charging, a skipped point, sparse power, and the UT5 MAX's missing sign state.
        for (String mode : new String[] {"normal", "unconfirmed", "unsigned_current", "negative", "regen", "gap", "charging", "jump",
                "sparse_power", "ut5_no_sign", "sign_then_unknown", "unknown_then_sign", "direction_change"})
            rides.add(energy("A", 20, 60, 2.5, mode.equals("negative") ? -600 : 600, mode, NOW));
        for (String mode : new String[] {"complete", "dropout", "blip", "slow_blip"}) rides.add(stepped(mode));
        // likelyRange: ten 20-point rides alternating 2 and 3 km.
        for (int i = 0; i < 10; i++) rides.add(energy("A", 20, 60, i % 2 == 0 ? 2 : 3, 600, "normal", NOW - (10 - i) * 3600000L));
        // Automatic ends: parked, went quiet (with its parameters), switched off, no motion, charging; a restart.
        rides.add(ended(RideStore.STOP_AUTO_PARKED, false));
        rides.add(ended(RideStore.quietStopReason(8, false), false));
        rides.add(ended(RideStore.quietStopReason(19, true), false));
        rides.add(ended(RideStore.switchedOffStopReason(""), true));
        rides.add(ended(RideStore.switchedOffStopReason(""), false));
        rides.add(ended(RideStore.STOP_AUTO_NO_MOTION, true));
        rides.add(ended(RideStore.STOP_AUTO_NO_MOTION, false));
        rides.add(ended(RideStore.STOP_CHARGING, false));
        rides.add(ended("", false));
        rides.add(restarted());
        rides.add(staleAndStray());
        return rides;
    }

    private static Ride fixture(String profile, double drop, double km, String mode, long end, int seconds) throws Exception {
        Ride ride = new Ride("fixture " + profile + " " + drop + " " + km + " " + mode + " " + seconds + " s");
        long start = end - seconds * 1000L;
        ride.start(profile, start, 0);
        for (int sec = 0; sec <= seconds; sec += seconds > 100 ? 2 : 1) {
            long mono = sec * 1000L;
            double fraction = sec / (double) seconds, soc = 80 - drop * fraction;
            if (mode.equals("one_rebound") && sec == seconds / 2) soc += .9;
            if (mode.equals("rebound") && sec == seconds / 2) soc += 3;
            double odo = 100 + km * fraction;
            if (mode.equals("reset") && sec > seconds / 2) odo -= 10;
            Map<String, RideStore.Sample> values = values();
            if ((!mode.equals("missing_first_soc") || sec != 0) && (!mode.equals("soc_missing") || sec % 4 == 0)) values.put("battery_percent", at(soc, mono));
            if (!mode.equals("missing_last_odo") || sec != seconds) values.put("odometer_km", at(odo, mono));
            if (!mode.equals("speed_missing") || sec % 4 == 0) values.put("speed_kmh", at(km * 3600 / seconds * (mode.equals("distance_mismatch") ? 2 : 1), mono));
            if (!mode.equals("no_temperature")) values.put("temperature_c", at(20, mono));
            values.put("charging_state", at(mode.equals("charging") ? 1 : 0, mono));
            if (mode.equals("gap") && sec == seconds / 2) ride.store.markGap(start + mono, mono, "Synthetic gap");
            ride.sample(start + mono + (mode.equals("clock") && sec > seconds / 2 ? 30000 : 0), mono, values);
        }
        if (mode.equals("active")) return ride.unfinished();
        return ride.stop(end + (mode.equals("clock") ? 30000 : 0), seconds * 1000L, "");
    }

    /** 600 s at 600 W: 80% to second 99, 79% to 199, then 78% (LearnedRangeEstimateTest.stepped). */
    private static Ride stepped(String mode) throws Exception {
        Ride ride = new Ride("stepped " + mode);
        int seconds = 600; long start = NOW - seconds * 1000L;
        ride.direction(RideStore.CurrentDirection.POSITIVE_IS_DRAW);
        ride.start("A", start, 0);
        boolean slow = mode.equals("slow_blip");
        for (int sec = 0; sec <= seconds; sec += slow ? 3 : 1) {
            long mono = sec * 1000L;
            Map<String, RideStore.Sample> values = values();
            boolean missing = mode.equals("dropout") && sec > 100 && sec < seconds || mode.equals("blip") && sec == 150 || slow && sec == 150;
            if (!missing) values.put("battery_percent", at(sec < 100 ? 80 : sec < 200 ? 79 : 78, mono));
            values.put("odometer_km", at(100 + 2.5 * sec / seconds, mono));
            values.put("speed_kmh", at(15, mono));
            values.put("charging_state", at(0, mono));
            values.put("voltage_v", electrical(50.0, mono));
            values.put("current_a", electrical(12.0, mono));
            ride.sample(start + mono, mono, values);
        }
        return ride.stop(NOW, seconds * 1000L, "");
    }

    /** LearnedRangeEstimateTest.energy: soc0 + drop down to soc0 over 600 s (every 2 s), plus the sign-state shapes. */
    private static Ride energy(String profile, double drop, double soc0, double km, double watts, String mode, long end) throws Exception {
        Ride ride = new Ride("energy " + mode + " " + km + " km " + watts + " W ending " + end);
        int seconds = 600; long start = end - seconds * 1000L;
        ride.direction(mode.equals("unconfirmed") ? RideStore.CurrentDirection.UNCONFIRMED
                : mode.equals("negative") ? RideStore.CurrentDirection.NEGATIVE_IS_DRAW : RideStore.CurrentDirection.POSITIVE_IS_DRAW);
        ride.start(profile, start, 0);
        for (int sec = 0; sec <= seconds; sec += 2) {
            long mono = sec * 1000L;
            double fraction = sec / (double) seconds;
            double soc = Math.ceil(soc0 + drop - drop * fraction);
            if (mode.equals("jump") && sec >= 300) soc = Math.max(soc0, soc - 3);
            Map<String, RideStore.Sample> values = values();
            values.put("battery_percent", at(soc, mono));
            values.put("odometer_km", at(100 + km * fraction, mono));
            values.put("speed_kmh", at(km * 3600 / seconds, mono));
            values.put("charging_state", at(mode.equals("charging") && sec == 400 ? 1 : 0, mono));
            values.put("temperature_c", at(18 + sec / 100, mono));
            double current = watts / 50;
            if ((mode.equals("regen") || mode.startsWith("sign_") || mode.startsWith("unknown_") || mode.equals("ut5_no_sign"))
                    && sec >= 100 && sec < 160) current = -current / 2;
            if (!mode.equals("sparse_power") || sec % 20 < 10) {
                values.put("voltage_v", electrical(50.0 - sec / 300.0, mono));
                values.put("current_a", electrical(current, mono));
            }
            if (mode.equals("unsigned_current")) values.put("current_sign_state", new RideStore.Sample(254.0, "254 (raw)", "", 0x79, mono));
            if (mode.equals("sign_then_unknown")) values.put("current_sign_state", new RideStore.Sample(sec < 300 ? 1.0 : 254.0, "", "", 0x79, mono));
            if (mode.equals("unknown_then_sign")) values.put("current_sign_state", new RideStore.Sample(sec < 300 ? 254.0 : 0.0, "", "", 0x79, mono));
            if (mode.equals("gap") && sec == 300) ride.store.markGap(start + mono, mono, "Synthetic gap");
            if (mode.equals("direction_change") && sec == 300) ride.direction(RideStore.CurrentDirection.NEGATIVE_IS_DRAW);
            ride.sample(start + mono, mono, values);
        }
        return ride.stop(end, seconds * 1000L, "");
    }

    /** A short ride ended by a rule: motion, then standing still (moved false) or no motion recorded at all. */
    private static Ride ended(String reason, boolean moved) throws Exception {
        Ride ride = new Ride("ended " + reason + (moved ? " after motion" : " without motion"));
        long start = NOW - 900000L;
        ride.direction(RideStore.CurrentDirection.POSITIVE_IS_DRAW);
        ride.start("A", start, 5000);
        long mono = 5000;
        for (int i = 0; i < 150; i++, mono += 1000) {
            Map<String, RideStore.Sample> values = values();
            double speed = moved && i < 60 ? 12 + (i % 7) : 0;
            values.put("speed_kmh", at(speed, mono));
            values.put("driving_status", at(speed > 0 ? 1 : 0, mono));
            values.put("odometer_km", at(250 + (moved ? Math.min(i, 60) * .004 : 0), mono));
            values.put("trip_km", at(moved ? Math.min(i, 60) * .004 : 0, mono));
            values.put("battery_percent", at(70 - i / 50, mono));
            values.put("voltage_v", electrical(51.2, mono));
            values.put("current_a", electrical(speed > 0 ? 9.5 : .3, mono));
            if (i == 100) ride.store.markGap(start + mono - 5000, mono, "Bluetooth lost");
            if (i >= 100 && i < 110) { ride.store.heartbeat(start + mono - 5000, mono); continue; }
            ride.sample(start + mono - 5000, mono, values);
        }
        return ride.stop(start + mono + 40000 - 5000, mono + 40000, reason);
    }

    /** A restart mid-ride (RECOVER), then a direction change and a note. */
    private static Ride restarted() throws Exception {
        Ride ride = new Ride("restarted mid-ride");
        long start = NOW - 300000L;
        ride.start("A", start, 1000);
        for (int i = 0; i < 120; i++) {
            long mono = 1000 + i * 1500L;
            if (i == 60) ride.restart();
            if (i == 80) ride.direction(RideStore.CurrentDirection.POSITIVE_IS_DRAW);
            Map<String, RideStore.Sample> values = values();
            values.put("speed_kmh", at(18.5, mono));
            values.put("odometer_km", at(40 + i * .0077, mono));
            values.put("battery_percent", at(90 - i / 30, mono));
            values.put("voltage_v", electrical(54.6, mono));
            values.put("current_a", electrical(i % 10 == 0 ? -2.5 : 8.25, mono));
            values.put("temperature_c", at(i % 2 == 0 ? 21 : -61, mono));
            ride.sample(start + i * 1500L, mono, values);
        }
        ride.store.setNotes("A note");
        return ride.stop(start + 181000, 182000, "");
    }

    /** Stale and out-of-range readings, power from different commands, a clock that goes back, an odometer reset. */
    private static Ride staleAndStray() throws Exception {
        Ride ride = new Ride("stale and stray readings");
        long start = NOW - 200000L;
        ride.direction(RideStore.CurrentDirection.NEGATIVE_IS_DRAW);
        ride.start("A", start, 10000);
        Random random = new Random(77);
        long mono = 10000, wall = start;
        for (int i = 0; i < 90; i++) {
            long dt = i == 40 ? 9000 : 500 + random.nextInt(2500);
            if (i == 55) mono -= 20000; else mono += dt;
            wall += dt;
            Map<String, RideStore.Sample> values = values();
            long age = random.nextInt(5) == 0 ? 4000 : random.nextInt(1500);
            values.put("speed_kmh", at(random.nextInt(9) == 0 ? -1 : random.nextInt(9) == 0 ? 250 : 5 + random.nextInt(20), mono - age));
            values.put("voltage_v", new RideStore.Sample(random.nextInt(15) == 0 ? 0 : 48 + random.nextDouble(), "", "", random.nextInt(6) == 0 ? 0x71 : 0x72, mono - age));
            values.put("current_a", new RideStore.Sample(random.nextInt(15) == 0 ? 600 : -10 + random.nextDouble() * 25, "", "", 0x72, mono - age));
            values.put("battery_percent", at(random.nextInt(20) == 0 ? 101 : 60 - i / 10, mono));
            values.put("odometer_km", at(i == 70 ? 5 : 300 + i * .01, mono));
            values.put("temperature_c", at(25, mono + 10));
            values.put("charging_state", at(0, mono));
            ride.sample(wall, mono, values);
        }
        return ride.stop(wall + 1000, mono + 1000, "");
    }

    private static void ridesSection(ParityExport.Json out, List<Ride> rides) throws Exception {
        out.key("rides").open('[');
        for (Ride ride : rides) {
            out.open('{').key("name").str(ride.name);
            rows(out, ride.journal());
            out.key("expect").open('{');
            summary(out, ride.summary);
            out.close('}');
            out.key("evidence").open('{');
            LearnedRangeEstimate.Evidence e = ride.evidence;
            s(out, "rejection", e.rejection);
            d(out, "rideWh", e.rideWh);
            out.key("bandWh").open('[');
            for (double wh : e.bandWh) out.dbl(wh);
            out.close(']').key("bandPoints").open('[');
            for (int n : e.bandPoints) out.num(n);
            out.close(']').close('}');
            out.close('}');
        }
        out.close(']');
    }

    /** The journal's rows, a committed sample as one row; keys by index into the ride's key list. */
    static void rows(ParityExport.Json out, File journal) throws Exception {
        List<String> keys = new ArrayList<String>();
        List<List<String>> records = new ArrayList<List<String>>();
        try (Reader reader = new BufferedReader(new InputStreamReader(new FileInputStream(journal), "UTF-8"))) {
            List<String> r;
            while ((r = RideStore.csvRecord(reader)) != null) records.add(r);
        }
        for (List<String> r : records) if ("SENSOR".equals(r.get(1)) && !keys.contains(r.get(6))) keys.add(r.get(6));
        out.key("keys").open('[');
        for (String key : keys) out.str(key);
        out.close(']').key("rows").open('[');
        List<List<String>> sensors = null;
        for (List<String> r : records) {
            String event = r.get(1);
            if (event.equals("event")) continue;
            if (event.equals("BEGIN")) { sensors = new ArrayList<List<String>>(); continue; }
            if (event.equals("SENSOR")) { sensors.add(r); continue; }
            out.open('[');
            if (event.equals("COMMIT")) {
                out.str("S").num(Long.parseLong(r.get(3))).num(Long.parseLong(r.get(4))).open('[');
                long mono = Long.parseLong(r.get(4));
                for (List<String> sensor : sensors) {
                    out.open('[').num(keys.indexOf(sensor.get(6)));
                    if (sensor.get(7).isEmpty()) out.nul(); else out.str(sensor.get(7));
                    int cmd = Integer.parseInt(sensor.get(10));
                    long updated = Long.parseLong(sensor.get(11));
                    if (cmd != -1 || updated != mono) out.num(cmd).num(updated);
                    out.close(']');
                }
                out.close(']');
                sensors = null;
            } else if (event.equals("START")) {
                out.str("START").num(Long.parseLong(r.get(3))).num(Long.parseLong(r.get(4))).str(r.get(6)).str(r.get(8)).str(r.get(13));
            } else if (event.equals("GAP")) {
                // The switch-off verdict's gap: ScooterService marks it (markGapSwitchedOff) right after a GAP whose reason is
                // SWITCHED_OFF_GAP. RideStore's replay doesn't read the mark back; the live recording has it, and so does this row.
                out.str(event).num(Long.parseLong(r.get(3))).num(Long.parseLong(r.get(4))).bool(SWITCHED_OFF_GAP.equals(r.get(14)));
            } else if (event.equals("HEARTBEAT")) {
                out.str(event).num(Long.parseLong(r.get(3))).num(Long.parseLong(r.get(4)));
            } else if (event.equals("STOP")) {
                out.str("STOP").num(Long.parseLong(r.get(3))).num(Long.parseLong(r.get(4))).str(r.get(14));
            } else if (event.equals("RECOVER")) {
                out.str("RECOVER");
            } else if (event.equals("DIRECTION")) {
                out.str("DIRECTION").str(r.get(13));
            } else if (event.equals("NOTE") || event.equals("RENAME") || event.equals("CHARGE")) {
                out.str(event).str(r.get(14));
            } else {
                throw new IllegalStateException("Unexpected journal row " + event);
            }
            out.close(']');
        }
        out.close(']');
    }

    private static void summary(ParityExport.Json out, RideStore.Summary s) {
        for (Map.Entry<String, Object> field : s.fields().entrySet()) {
            String key = field.getKey();
            Object value = field.getValue();
            if (key.equals("id")) continue; // a random UUID
            out.key(key);
            if (value == null) out.nul();
            else if (value instanceof Double) out.dbl((Double) value);
            else if (value instanceof Long || value instanceof Integer) out.num(((Number) value).longValue());
            else if (value instanceof Boolean) out.bool((Boolean) value);
            else out.str(value.toString());
        }
        out.key("startMonotonicMs").num(s.startMonotonicMs).key("automaticStop").bool(s.automaticStop).key("noMotionStop").bool(s.noMotionStop)
                .key("chargingStop").bool(s.chargingStop).key("stopSwitchedOff").bool(s.stopSwitchedOff).key("stopEndsAtMotion").bool(s.stopEndsAtMotion)
                .key("shownGapCount").num(s.shownGapCount).key("stopLastReadingMonotonicMs").num(s.stopLastReadingMonotonicMs)
                .key("stopDisconnectCode").num(s.stopDisconnectCode).key("stopPhoneBluetoothOff").bool(s.stopPhoneBluetoothOff)
                .key("endedByItself").bool(s.endedByItself());
        s(out, "rawStopReason", s.stopReason);
        d(out, "unsignedDrawWh", s.unsignedDrawWh);
        d(out, "averageSpeedShownKmh", RideAverages.speedKmh(s));
        // What the ride's page shows (RidesScreen): distance, average speed, Draw, Input, Net and energy per distance.
        out.key("shown").open('{');
        for (String units : new String[] {"mi", "km", "dual"}) {
            out.key(units).open('{');
            formatted(out, "distance", s.distanceKm == null ? null : RideText.distance(s.distanceKm, units));
            Double average = RideAverages.speedKmh(s);
            formatted(out, "averageSpeed", average == null ? null : RideText.speed(average, units));
            Double km = s.netWhPerKm == null ? s.throughputWhPerKm : s.netWhPerKm, mi = s.netWhPerMile == null ? s.throughputWhPerMile : s.netWhPerMile;
            formatted(out, "efficiency", km == null || mi == null ? null : RideText.efficiency(km, mi, s.netWhPerKm != null, units));
            out.close('}');
        }
        formatted(out, "draw", s.drawWh == null ? null : RideText.quantity(s.drawWh, "Wh", 2));
        formatted(out, "input", s.returnedWh == null ? null : RideText.quantity(s.returnedWh, "Wh", 2));
        formatted(out, "net", s.netConsumptionWh == null ? null : RideText.quantity(s.netConsumptionWh, "Wh", 2));
        out.key("partialDirection").bool(s.confirmedDirectionCoverageMs > 0 && !s.directionConfirmed);
        out.close('}');
    }

    // ---------------------------------------------------------------- RideChartData: the scooter's series

    /** Chart series from a few rides' previews (RideStore.trend) and full points, without a phone track or inferred regen. */
    private static void charts(ParityExport.Json out, List<Ride> rides) throws Exception {
        out.key("charts").open('[');
        Random random = new Random(29);
        for (int index = 0; index < rides.size(); index++) {
            Ride ride = rides.get(index);
            boolean wanted = ride.name.startsWith("stepped complete") || ride.name.startsWith("restarted") || ride.name.startsWith("stale")
                    || ride.name.startsWith("ended AUTO_PARKED") || ride.name.startsWith("energy regen") || ride.name.startsWith("fixture A 8.0 2.0 reset");
            if (!wanted || ride.summary.active) continue;
            for (boolean full : new boolean[] {false, true}) {
                List<RideStore.Point> points = full ? ride.store.fullTrend(ride.id) : ride.store.trend(ride.id, 600);
                for (boolean miles : new boolean[] {false, true}) {
                    if (full && miles) continue;
                    out.open('{').key("ride").num(index).key("full").bool(full).key("miles").bool(miles).key("points").num(points.size());
                    out.key("series").open('[');
                    List<RideChartData.Series> series = new ArrayList<RideChartData.Series>(RideChartData.build(points, null, miles));
                    RideChartData.Series distance = RideChartData.distance(points, null, miles, false, ride.summary, 0, 0);
                    series.add(distance);
                    // The Battery temperature line (#969): °F with miles, °C (the unset default) without.
                    series.add(RideChartData.temperature(points, miles ? "f" : null, false, 0));
                    for (RideChartData.Series line : series) {
                        out.open('{').key("key").str(line.key).key("label").str(line.label).key("unit").str(line.unit).key("min").dbl(line.min).key("max").dbl(line.max)
                                .key("endTime").num(line.endTime).key("typicalIntervalMs").num(line.typicalIntervalMs).key("available").bool(line.available())
                                .key("clipsAbove").bool(line.clipsAbove()).key("values").open('[');
                        for (RideChartData.Value v : line.values) {
                            out.open('[').num(v.time);
                            if (v.value == null) out.nul(); else out.dbl(v.value);
                            out.num(v.segment).close(']');
                        }
                        out.close(']');
                        long end = Math.max(1, line.endTime);
                        out.key("draw").open('[');
                        for (int k = 0; k < 3; k++) {
                            double from = k == 0 ? 0 : random.nextDouble() * end, to = k == 0 ? end : from + random.nextDouble() * end / 2 + 1;
                            int columns = new int[] {1, 37, 400, 5000}[random.nextInt(4)];
                            out.open('{').key("from").dbl(from).key("to").dbl(to).key("columns").num(columns).key("expect").open('[');
                            for (int i : line.drawIndices(from, to, columns)) out.num(i);
                            out.close(']').close('}');
                        }
                        out.close(']').key("samples").open('[');
                        for (int k = 0; k < 6; k++) {
                            double time = k == 0 ? Double.NaN : k == 1 ? end + 50000 : Math.floor(random.nextDouble() * end) + (k % 2 == 0 ? 0.5 : 0);
                            RideChartData.Value v = line.sampleAt(time);
                            out.open('{').key("time").dbl(time).key("expect");
                            if (v == null) out.nul(); else out.num(line.values.indexOf(v));
                            out.close('}');
                        }
                        out.close(']');
                        if (line.key.equals("speed_kmh")) {
                            out.key("lowSpeedSpans").open('[');
                            for (double t : RideChartData.lowSpeedSpans(line)) out.dbl(t);
                            out.close(']');
                        }
                        out.close('}');
                    }
                    out.close(']').close('}');
                }
            }
        }
        out.close(']');
        out.key("chartScale").open('[');
        String[][] metrics = {{"power_w", "W"}, {"voltage_v", "V"}, {"battery_percent", "%"}, {"speed_kmh", "km/h"}, {"distance", "km"}, {"temperature_c", "°C"},
                {"clock", "Time"}, {"charge_count", ""}, {"current_a", "A"}};
        double[][] spans = {{0, 0}, {-5, 120}, {3, 3}, {48.1, 54.6}, {-1200, 3400}, {0.004, 0.006}, {Double.NaN, 5}, {120, -20}, {1e300, 1.7e308}, {-12, -3}};
        for (String[] metric : metrics)
            for (double[] span : spans)
                for (boolean absolute : new boolean[] {false, true}) {
                    ChartScale.Range r = ChartScale.range(metric[0], metric[1], absolute, span[0], span[1]);
                    out.open('{').key("metric").str(metric[0]).key("unit").str(metric[1]).key("absolute").bool(absolute).key("low").dbl(span[0]).key("high").dbl(span[1])
                            .key("expect").open('[').dbl(r.min).dbl(r.max).close(']').close('}');
                }
        out.close(']');
    }

    // ---------------------------------------------------------------- the keep rule: short rides

    /**
     * Short rides stopped with discardShort (RideStore.kept, covered, measuredKm): the verdict is read through stop's
     * discarding hook, which keeps the journal (returning false) so its rows can still be read.
     */
    private static void keepRule(ParityExport.Json out) throws Exception {
        out.key("keepRule").open('[');
        String[] reasons = {"", RideStore.STOP_AUTO_PARKED, RideStore.quietStopReason(8, false), RideStore.switchedOffStopReason(""),
                RideStore.STOP_AUTO_NO_MOTION, RideStore.STOP_CHARGING};
        Object[] phones = {"none", "null", 0.005, 0.02, RideStore.PHONE_TRACK_UNKNOWN};
        Random random = new Random(31);
        for (int c = 0; c < 60; c++) {
            int seconds = new int[] {8, 15, 19, 21, 25, 40}[random.nextInt(6)];
            double speed = new double[] {0, 0.4, 1.2, 3, 12}[random.nextInt(5)];
            long cadence = random.nextInt(4) == 0 ? 2500 : 1000;
            boolean gap = random.nextInt(6) == 0, late = random.nextInt(6) == 0, still = random.nextInt(3) == 0, odometer = random.nextInt(4) != 0;
            long tail = new long[] {0, 1000, 4000, 30000}[random.nextInt(4)];
            String reason = reasons[random.nextInt(reasons.length)];
            final Object phone = phones[random.nextInt(phones.length)];
            Ride ride = new Ride("short " + c);
            long start = NOW - 600000L;
            ride.direction(RideStore.CurrentDirection.POSITIVE_IS_DRAW);
            ride.start("A", start, 1000);
            long mono = 1000 + (random.nextInt(3) == 0 ? 3500 : 400);
            double odo = 120.0;
            for (long t = 0; t <= seconds * 1000L; t += cadence) {
                if (gap && t == 5000) ride.store.markGap(start + mono - 1000, mono, "Bluetooth lost");
                if (late && t == 6000) mono += 2500;
                boolean moving = !(still && t > seconds * 500L);
                double v = moving ? speed : 0;
                odo += v * cadence / 3600000.0;
                Map<String, RideStore.Sample> values = values();
                values.put("speed_kmh", at(v, mono));
                values.put("driving_status", at(v > 0 ? 1 : 0, mono));
                if (odometer) values.put("odometer_km", at(Math.floor(odo * 10) / 10, mono));
                values.put("battery_percent", at(55, mono));
                ride.sample(start + mono - 1000, mono, values);
                mono += cadence;
            }
            mono += tail;
            final boolean[] asked = {false}, judged = {false};
            java.util.function.Supplier<Double> supplier = phone.equals("none") ? null : () -> {
                asked[0] = true;
                return phone.equals("null") ? null : (Double) phone;
            };
            ride.store.stop(start + mono - 1000, mono, reason, true, supplier, id -> { judged[0] = true; return false; });
            out.open('{').key("name").str(ride.name + ": " + seconds + " s at " + speed + " km/h, every " + cadence + " ms"
                    + (gap ? ", a gap" : "") + (late ? ", a late reading" : "") + (still ? ", standing at the end" : "") + ", stopped "
                    + (reason.isEmpty() ? "by the rider" : reason) + " " + tail + " ms after");
            rows(out, ride.journal());
            out.key("phone");
            if (phone.equals("none")) out.str("none"); else if (phone.equals("null")) out.nul(); else out.dbl((Double) phone);
            out.key("expect").open('{').key("tooShort").bool(judged[0]).key("phoneAsked").bool(asked[0]).close('}').close('}');
        }
        switchOffRides(out);
        out.close(']');
    }

    static final String SWITCHED_OFF_GAP = "Scooter switched off";

    /**
     * RecordingRulesTest's switch-offs (#643 round 7): the off verdict's gap is marked (markGapSwitchedOff) and never breaks
     * coverage, so a 4 s jostle then a switch-off is discarded whatever the phone's track says. The same gap left unmarked
     * (an ordinary Bluetooth gap) keeps it: the contrast the mark makes.
     */
    private static void switchOffRides(ParityExport.Json out) throws Exception {
        String off = RideStore.switchedOffStopReason(RideStore.STOP_AUTO_QUIET);
        for (int c = 0; c < 7; c++) {
            Ride ride = new Ride("switch-off " + c);
            RideStore rides = ride.store;
            long t = 5_000_000;
            ride.start("A", NOW + t, t);
            long stop;
            Double phone = 0.45;
            String name;
            if (c == 0 || c == 1) {
                for (long u = t; u <= t + 4_000; u += 1000) rulesSample(rides, u, 3.0, 100.0);
                stop = rulesSwitchOff(rides, t + 5_000, 3.0, t + 4_000, c == 0);
                name = c == 0 ? "a 4 s jostle, then switched off (the verdict's gap marked): discarded even with a 450 m track"
                        : "the same 4 s jostle with the gap left unmarked (a Bluetooth gap): not covered, and over 20 s recorded, so kept";
            } else if (c == 2) {
                for (long u = t; u <= t + 25_000; u += 1000) rulesSample(rides, u, 15.0, 100.0 + (u - t) / 3.6e9 * 15_000);
                stop = rulesSwitchOff(rides, t + 26_000, 15.0, t + 25_000, true); phone = null;
                name = "a covered 25 s ride at 15 km/h, then switched off: kept";
            } else if (c == 3) {
                for (long u = t; u <= t + 25_000; u += 1000) rulesSample(rides, u, 0.0, 100.0);
                stop = rulesSwitchOff(rides, t + 26_000, 0.0, t + 25_000, true); phone = 0.0;
                name = "parked 25 s, then switched off: discarded";
            } else if (c == 4) {
                for (long u = t; u <= t + 8_000; u += 1000) rulesSample(rides, u, 15.0, 100.0);
                rides.markGap(NOW + t + 9_000, t + 9_000, "Bluetooth disconnected");
                for (long u = t + 10_000; u < t + 100_000; u += 1000) rides.heartbeat(NOW + u, u);
                for (long u = t + 100_000; u <= t + 101_000; u += 1000) rulesSample(rides, u, null, null);
                rides.markGap(NOW + t + 102_000, t + 102_000, SWITCHED_OFF_GAP);
                rides.markGapSwitchedOff();
                for (long u = t + 103_000; u <= t + 112_000; u += 1000) rides.heartbeat(NOW + u, u);
                stop = t + 112_000;
                name = "a reconnect with no speed frame, then the switch-off: not covered, over 20 s recorded, kept";
            } else if (c == 5) {
                for (long u = t; u <= t + 8_000; u += 1000) rulesSample(rides, u, 15.0, 100.0);
                rides.markGap(NOW + t + 9_000, t + 9_000, "Bluetooth disconnected");
                for (long u = t + 10_000; u < t + 100_000; u += 1000) rides.heartbeat(NOW + u, u);
                for (long u = t + 100_000; u <= t + 130_000; u += 1000) rulesSample(rides, u, 0.0, 100.0);
                stop = rulesSwitchOff(rides, t + 131_000, 0.0, t + 130_000, true);
                name = "8 s at 15 km/h, a Bluetooth gap, back stopped, then switched off: not covered, kept";
            } else {
                for (long u = t; u <= t + 4_000; u += 1000) rulesSample(rides, u, 3.0, 100.0);
                stop = rulesSwitchOff(rides, t + 5_000, 3.0, t + 4_000, true); phone = null;
                name = "a 4 s jostle, then switched off, no phone track: discarded";
            }
            final boolean[] asked = {false}, judged = {false};
            final Double km = phone;
            rides.stop(NOW + stop, stop, off, true, km == null ? null : () -> { asked[0] = true; return km; }, id -> { judged[0] = true; return false; });
            out.open('{').key("name").str(name);
            rows(out, ride.journal());
            out.key("phone");
            if (km == null) out.str("none"); else out.dbl(km);
            out.key("expect").open('{').key("tooShort").bool(judged[0]).key("phoneAsked").bool(asked[0]).close('}').close('}');
        }
    }
    private static void rulesSample(RideStore rides, long now, Double kmh, Double odometer) throws Exception {
        Map<String, RideStore.Sample> v = values();
        if (kmh != null) v.put("speed_kmh", new RideStore.Sample(kmh, now));
        if (odometer != null) v.put("odometer_km", new RideStore.Sample(odometer, now));
        v.put("voltage_v", new RideStore.Sample(50, now)); v.put("current_a", new RideStore.Sample(0.1, now)); v.put("battery_percent", new RideStore.Sample(60, now));
        rides.sample(NOW + now, now, v);
    }
    /** RecordingRulesTest.switchOff: 10 s with no new push, the verdict's gap (marked when mark), its 10 s of heartbeats. */
    private static long rulesSwitchOff(RideStore rides, long from, double kmh, long lastPush, boolean mark) throws Exception {
        for (long u = from; u < from + 10_000; u += 1000) {
            Map<String, RideStore.Sample> v = values();
            v.put("speed_kmh", new RideStore.Sample(kmh, lastPush));
            v.put("odometer_km", new RideStore.Sample(100.0, u));
            v.put("voltage_v", new RideStore.Sample(50, u)); v.put("current_a", new RideStore.Sample(0.1, u)); v.put("battery_percent", new RideStore.Sample(60, u));
            rides.sample(NOW + u, u, v);
        }
        rides.markGap(NOW + from + 10_000, from + 10_000, mark ? SWITCHED_OFF_GAP : "Bluetooth disconnected");
        if (mark) rides.markGapSwitchedOff();
        for (long u = from + 11_000; u <= from + 20_000; u += 1000) rides.heartbeat(NOW + u, u);
        return from + 20_000;
    }

    // ---------------------------------------------------------------- learned range

    private static List<LearnedRangeEstimate.Result> learnedSection(ParityExport.Json out, List<Ride> rides) throws Exception {
        List<LearnedRangeEstimate.Result> results = new ArrayList<LearnedRangeEstimate.Result>();
        List<int[]> sets = new ArrayList<int[]>();
        List<String> profiles = new ArrayList<String>();
        List<Long> nows = new ArrayList<Long>();
        // LearnedRangeEstimateTest.poolingAndScope: profile and date scope, deduplication, minimums.
        sets.add(new int[] {0, 1, 2, 0, 3, 4}); profiles.add("A"); nows.add(NOW);
        sets.add(new int[] {0, 1, 2, 0, 3, 4}); profiles.add("B"); nows.add(NOW);
        sets.add(new int[] {0, 1}); profiles.add("A"); nows.add(NOW);
        sets.add(new int[] {0, 1, 5}); profiles.add("A"); nows.add(NOW);
        sets.add(new int[] {0, 1, 6}); profiles.add("A"); nows.add(NOW);
        sets.add(new int[] {7, 1, 2}); profiles.add("A"); nows.add(NOW);
        sets.add(new int[] {8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 0, 1, 2}); profiles.add("A"); nows.add(NOW);
        sets.add(new int[] {18, 19, 20, 0, 1, 2}); profiles.add("A"); nows.add(NOW);
        int energyStart = 21, steppedStart = energyStart + 13, likelyStart = steppedStart + 4;
        // The energy model: three normal rides plus each other shape.
        for (int i = 0; i < 13; i++) { sets.add(new int[] {energyStart, energyStart + i, energyStart + i, likelyStart}); profiles.add("A"); nows.add(NOW); }
        sets.add(new int[] {energyStart + 1, energyStart + 1, energyStart + 1}); profiles.add("A"); nows.add(NOW);
        sets.add(new int[] {energyStart + 2, likelyStart + 1, likelyStart + 2}); profiles.add("A"); nows.add(NOW);
        int[] ten = new int[10];
        for (int i = 0; i < 10; i++) ten[i] = likelyStart + i;
        sets.add(ten); profiles.add("A"); nows.add(NOW);
        sets.add(Arrays.copyOf(ten, 4)); profiles.add("A"); nows.add(NOW);
        int[] everything = new int[rides.size()];
        for (int i = 0; i < everything.length; i++) everything[i] = i;
        sets.add(everything); profiles.add("A"); nows.add(NOW);
        sets.add(everything); profiles.add("A"); nows.add(NOW + 89 * DAY);
        sets.add(new int[] {steppedStart, steppedStart + 1, steppedStart + 2, steppedStart + 3, energyStart}); profiles.add("A"); nows.add(NOW);
        sets.add(new int[] {}); profiles.add("A"); nows.add(NOW);
        // -1: a ride whose journal gave no summary (LearnedRangeEstimate.inspect(null, null)): rejected evidence, skipped.
        sets.add(new int[] {-1, 0, 1, 2, -1}); profiles.add("A"); nows.add(NOW);

        LearnedRangeEstimate.Evidence none = LearnedRangeEstimate.inspect(null, null);
        out.key("noSummaryEvidence").open('{').key("rejection").str(none.rejection).key("rideWh").bool(none.rideWh != null)
                .key("gaugePoints").num(none.gaugePoints()).close('}');
        out.key("learned").open('[');
        for (int c = 0; c < sets.size(); c++) {
            List<LearnedRangeEstimate.Evidence> evidence = new ArrayList<LearnedRangeEstimate.Evidence>();
            for (int index : sets.get(c)) evidence.add(index < 0 ? LearnedRangeEstimate.inspect(null, null) : rides.get(index).evidence);
            LearnedRangeEstimate.Result r = LearnedRangeEstimate.calculate(profiles.get(c), evidence, nows.get(c));
            results.add(r);
            out.open('{').key("profile").str(profiles.get(c)).key("now").num(nows.get(c)).key("rides").open('[');
            for (int index : sets.get(c)) out.num(index);
            out.close(']');
            result(out, r);
            out.close('}');
        }
        // Unreadable rides (calculate's package-private count) and the unavailable result.
        for (int unreadable : new int[] {1, 3}) {
            for (int[] set : new int[][] {{0, 1}, {0, 1, 2}}) {
                List<LearnedRangeEstimate.Evidence> evidence = new ArrayList<LearnedRangeEstimate.Evidence>();
                for (int index : set) evidence.add(rides.get(index).evidence);
                LearnedRangeEstimate.Result r = LearnedRangeEstimate.calculate("A", evidence, NOW, unreadable);
                results.add(r);
                out.open('{').key("profile").str("A").key("now").num(NOW).key("unreadable").num(unreadable).key("rides").open('[');
                for (int index : set) out.num(index);
                out.close(']');
                result(out, r);
                out.close('}');
            }
        }
        out.close(']');
        return results;
    }

    private static void result(ParityExport.Json out, LearnedRangeEstimate.Result r) {
        out.key("expect").open('{').key("status").str(r.status.name()).key("model").str(r.model.name());
        s(out, "reason", r.reason);
        out.key("rides").num(r.rides).key("rejectedRides").num(r.rejectedRides).key("unreadableRides").num(r.unreadableRides)
                .key("energyRides").num(r.energyRides).key("gaugePoints").num(r.gaugePoints).key("distanceKm").dbl(r.distanceKm)
                .key("batteryPoints").dbl(r.batteryPoints).key("energyKm").dbl(r.energyKm);
        d(out, "fullRangeKm", r.fullRangeKm);
        d(out, "minimumTemperatureC", r.minimumTemperatureC);
        d(out, "maximumTemperatureC", r.maximumTemperatureC);
        d(out, "minimumBatteryPercent", r.minimumBatteryPercent);
        d(out, "maximumBatteryPercent", r.maximumBatteryPercent);
        d(out, "whPerKm", r.whPerKm);
        d(out, "likelyLowFactor", r.likelyLowFactor);
        d(out, "likelyHighFactor", r.likelyHighFactor);
        Integer lowest = r.lowestSeenPercent();
        l(out, "lowestSeenPercent", lowest == null ? null : (long) lowest);
        out.key("at").open('[');
        for (Double percent : LEARNED_PERCENTS) {
            out.open('{');
            d(out, "percent", percent);
            d(out, "remainingKm", r.remainingKm(percent));
            d(out, "likelyLowKm", r.likelyLowKm(percent));
            d(out, "likelyHighKm", r.likelyHighKm(percent));
            d(out, "energyLeftWh", percent == null ? null : r.energyLeftWh(percent));
            out.close('}');
        }
        out.close(']').close('}');
    }
    private static final Double[] LEARNED_PERCENTS = {null, Double.NaN, -1d, 0d, 0.5, 1d, 9.5, 10d, 33.3, 50d, 55.5, 61d, 79.99, 99.5, 100d, 101d};

    // ---------------------------------------------------------------- live range

    private static void liveRange(ParityExport.Json out, List<LearnedRangeEstimate.Result> learned) throws Exception {
        out.key("liveRangeFields").open('{').key("snapshot").open('[');
        for (String field : SNAPSHOT_FIELDS) out.str(field);
        out.close(']').key("value").open('[');
        for (String field : VALUE_FIELDS) out.str(field);
        out.close(']').close('}');
        out.key("liveRange").open('[');
        // LiveRangeScenarios' synthetic rides through the estimator and the readout.
        Object[][] runs = {
            {LiveRangeScenarios.steady(), 5.0, 1000L, "mi", true},
            {LiveRangeScenarios.climb(), 2.0, 1001L, "mi", true},
            {LiveRangeScenarios.speed(), 5.0, 1002L, "km", true},
            {LiveRangeScenarios.stops(), 5.0, 1003L, "dual", true},
            {LiveRangeScenarios.coasting(), 2.0, 1004L, "mi", false},
            {LiveRangeScenarios.descent(), 5.0, 1005L, "dual", false},
            {LiveRangeScenarios.lowBattery(), 5.0, 1006L, "km", false},
        };
        for (Object[] run : runs) {
            LiveRangeScenarios.Scenario scenario = (LiveRangeScenarios.Scenario) run[0];
            List<LiveRangeScenarios.Sample> samples = LiveRangeScenarios.run(scenario, (Double) run[1], (Long) run[2],
                    new LiveRangeEstimator.Params(), new RangeReadout.Params(), (String) run[3], (Boolean) run[4]);
            out.open('{').key("name").str(scenario.name + ", every " + run[1] + " s").key("prior").open('{').key("kind").str("synthetic")
                    .key("whPerKm").dbl(LiveRangeScenarios.PRIOR_WH_PER_KM).key("fullWh").dbl(LiveRangeScenarios.FULL_WH).key("lowestSeen").num(20).close('}');
            out.key("steps").open('[');
            for (LiveRangeScenarios.Sample sample : samples) {
                out.open('{').key("accept").open('[').num(sample.ms).dbl(sample.speed).dbl(sample.power).dbl(sample.soc).dbl(1000 + sample.odo).bool(false).close(']')
                        .key("at").num(sample.ms).key("units").str((String) run[3]).key("tenths").bool((Boolean) run[4]);
                live(out, sample.snap, sample.value);
                out.close('}');
            }
            out.close(']').close('}');
        }
        // Hand-made edges: charging, gaps, a long silence, a clock going back, missing readings, odometer scaling,
        // stale readings with a units change while frozen, almost empty, and the learned priors (energy and distance).
        Random random = new Random(55);
        for (int c = 0; c < 8; c++) {
            int stepsInCase = c < 3 ? 260 : 150;
            LiveRangeEstimator.Prior prior;
            String priorJson;
            int learnedIndex = c == 6 ? findModel(learned, LearnedRangeEstimate.Model.DISTANCE) : c == 7 || c == 5 ? findModel(learned, LearnedRangeEstimate.Model.ENERGY) : -1;
            if (learnedIndex >= 0) prior = LiveRangeEstimator.Prior.of(learned.get(learnedIndex));
            else prior = LiveRangeEstimator.Prior.synthetic(14 + c, 500 + 40 * c, c % 2 == 0 ? 20 : null);
            LiveRangeEstimator estimator = new LiveRangeEstimator();
            estimator.reset(prior);
            RangeReadout readout = new RangeReadout();
            out.open('{').key("name").str("edges " + c).key("prior").open('{');
            if (learnedIndex >= 0) out.key("kind").str("learned").key("learned").num(learnedIndex);
            else {
                out.key("kind").str("synthetic").key("whPerKm").dbl(14 + c).key("fullWh").dbl(500 + 40 * c);
                l(out, "lowestSeen", c % 2 == 0 ? 20L : null);
            }
            out.close('}').key("steps").open('[');
            long ms = 5000;
            double soc = c == 4 ? 6 : 64, odo = 812.3, speed = 0;
            String units = new String[] {"mi", "km", "dual"}[c % 3];
            boolean tenths = c % 2 == 0;
            for (int i = 0; i < stepsInCase; i++) {
                int kind = random.nextInt(40);
                long step = kind == 0 ? 13000 : kind == 1 ? 700000 : kind == 2 ? -3000 : 1000 + random.nextInt(3000);
                ms += step;
                speed = Math.max(0, Math.min(45, speed + random.nextGaussian() * 4 + (speed < 10 ? 3 : 0)));
                double power = speed * (12 + random.nextDouble() * 10) + random.nextGaussian() * 20;
                odo += speed * Math.max(0, step) / 3600000.0 * (c == 3 ? 1.4 : 1);
                if (random.nextInt(9) == 0) soc = Math.max(0, soc - 1);
                boolean charging = c == 1 && i >= 100 && i < 110;
                Double speedIn = random.nextInt(15) == 0 ? null : random.nextInt(40) == 0 ? (Double) Double.NaN : (Double) (Math.round(speed * 10) / 10.0);
                Double powerIn = random.nextInt(15) == 0 ? null : (Double) (double) Math.round(power);
                Double socIn = random.nextInt(12) == 0 ? null : random.nextInt(50) == 0 ? (Double) 120.0 : (Double) soc;
                Double odoIn = random.nextInt(10) == 0 ? null : (Double) (Math.floor(odo * 10) / 10);
                boolean silent = c == 2 && i >= 150 && i < 170;
                if (c == 2 && i == 160) units = "km";
                if (c == 2 && i == 165) tenths = !tenths;
                out.open('{');
                if (!silent) {
                    estimator.accept(ms, speedIn, powerIn, socIn, odoIn, charging);
                    out.key("accept").open('[').num(ms);
                    for (Double value : new Double[] {speedIn, powerIn, socIn, odoIn}) { if (value == null) out.nul(); else out.dbl(value); }
                    out.bool(charging).close(']');
                }
                out.key("at").num(ms).key("units").str(units).key("tenths").bool(tenths);
                LiveRangeEstimator.Snapshot snap = estimator.snapshot(ms);
                live(out, snap, readout.update(snap, units, tenths));
                out.close('}');
                if (c == 4 && i == 100) soc = 1;
            }
            out.close(']').close('}');
        }
        out.close(']');
    }
    private static int findModel(List<LearnedRangeEstimate.Result> results, LearnedRangeEstimate.Model model) {
        for (int i = 0; i < results.size(); i++)
            if (results.get(i).status == LearnedRangeEstimate.Status.READY && results.get(i).model == model) return i;
        throw new IllegalStateException("No ready " + model + " result");
    }
    /** Both as arrays, in the order of LIVE_FIELDS (written once in the file as "snapshotFields" and "valueFields"). */
    private static void live(ParityExport.Json out, LiveRangeEstimator.Snapshot s, RangeReadout.Value v) {
        out.key("expect").open('[').open('[').bool(s.available).bool(s.charging).bool(s.energyModel);
        for (Double value : new Double[] {s.rawKm, s.energyLeftWh, s.rateWhPerKm, s.cruiseKmh, s.batteryPercent}) { if (value == null) out.nul(); else out.dbl(value); }
        out.dbl(s.liveShare).dbl(s.movingKm).num(s.atPaceMs).bool(s.held).bool(s.settling).bool(s.belowSeen).bool(s.stale).close(']');
        out.open('[').str(v.state.name());
        for (Double value : new Double[] {v.primary, v.secondaryKm}) { if (value == null) out.nul(); else out.dbl(value); }
        out.bool(v.primaryIsKm).num(v.decimals).bool(v.approx).bool(v.amber).bool(v.held).bool(v.stale).bool(v.settling).close(']').close(']');
    }
    static final String[] SNAPSHOT_FIELDS = {"available", "charging", "energyModel", "rawKm", "energyLeftWh", "rateWhPerKm", "cruiseKmh",
            "batteryPercent", "liveShare", "movingKm", "atPaceMs", "held", "settling", "belowSeen", "stale"};
    static final String[] VALUE_FIELDS = {"state", "primary", "secondaryKm", "primaryIsKm", "decimals", "approx", "amber", "held", "stale", "settling"};

    // ---------------------------------------------------------------- RideAutoStopPolicy

    private static final String RIDE = "ride-one", PROFILE = "one", SERIAL = "X2538SYNTHETIC0001";

    /** Calls the policy and writes each call with its result and the policy's state after it. */
    static final class StopTrace {
        final ParityExport.Json out;
        RideAutoStopPolicy policy = new RideAutoStopPolicy(RIDE, PROFILE, SERIAL);
        long last = 1;
        StopTrace(ParityExport.Json out) { this.out = out; }
        /** The state after the call, in the order of STOP_FIELDS. */
        private void state(long now) {
            RideAutoStopPolicy p = policy;
            out.key("expect").open('[').bool(p.armed()).bool(p.parkedArmed()).bool(p.quietArmed()).str(p.quiet().name()).num(p.quietSince())
                    .bool(p.noMotionArmed()).num(p.noMotionSince()).num(p.remainingMs(now)).bool(p.seenOffWhileLinked()).bool(p.switchedOffCountdown());
        }
        void connected(long now, String profile, String serial, int transport, long frame, long motion, int speed, int driving, double odo, double trip) {
            policy.connected(now, profile, serial, transport, frame, motion, speed, driving, odo, trip);
            out.open('{').key("op").str("connected").key("now").num(now);
            s(out, "profile", profile);
            s(out, "serial", serial);
            out.key("transport").num(transport).key("frame").num(frame).key("motion").num(motion).key("speed").num(speed).key("driving").num(driving)
                    .key("odometer").dbl(odo).key("trip").dbl(trip);
            state(now); out.close(']').close('}'); last = now;
        }
        void push(long at, int speed, int driving) { connected(at, PROFILE, SERIAL, 1, at, at, speed, driving, Double.NaN, Double.NaN); }
        void disconnected(long now, RideAutoStopPolicy.Loss loss) {
            policy.disconnected(now, loss);
            out.open('{').key("op").str("disconnected").key("now").num(now).key("loss").str(loss.name());
            state(now); out.close(']').close('}'); last = now;
        }
        void scooterOff(long now, long push, long frame) {
            policy.scooterOff(now, push, frame);
            out.open('{').key("op").str("scooterOff").key("now").num(now).key("push").num(push).key("frame").num(frame);
            state(now); out.close(']').close('}'); last = now;
        }
        void distance(long now, double odo, double trip) {
            policy.distance(now, odo, trip);
            out.open('{').key("op").str("distance").key("now").num(now).key("odometer").dbl(odo).key("trip").dbl(trip);
            state(now); out.close(']').close('}'); last = now;
        }
        void awaitingPush(long now) {
            policy.awaitingPush(now);
            out.open('{').key("op").str("awaitingPush").key("now").num(now);
            state(now); out.close(']').close('}'); last = now;
        }
        void reset() {
            policy.reset();
            out.open('{').key("op").str("reset");
            state(last); out.close(']').close('}');
        }
        void due(String kind, long now) {
            boolean result = kind.equals("due") ? policy.due(now) : kind.equals("dueQuiet") ? policy.dueQuiet(now) : policy.dueNoMotion(now);
            out.open('{').key("op").str(kind).key("now").num(now).key("result").bool(result);
            state(now); out.close(']').close('}'); last = now;
        }
        void observe(long now, RideAutoStopPolicy.Link link, Object[] spec, boolean tick) {
            RideAutoStopPolicy.Stop stop = null;
            if (tick) stop = policy.due(now, link); else policy.observe(now, link);
            out.open('{').key("op").str(tick ? "dueLink" : "observe").key("now").num(now);
            writeLink(spec);
            out.key("mayEnd").bool(RideAutoStopPolicy.mayEnd(link)).key("recordsReadings").bool(link.recordsReadings());
            if (stop != null) out.key("result").str(stop.name());
            state(now); out.close(']').close('}'); last = now;
        }
        /** {up, profile, serial, transport, frame, motion, speed, driving, switchedOff, awaitingPush, push, loss}. */
        private void writeLink(Object[] spec) {
            out.key("link").open('{').key("up").bool((Boolean) spec[0]);
            if ((Boolean) spec[0]) {
                s(out, "profile", (String) spec[1]);
                s(out, "serial", (String) spec[2]);
                out.key("transport").num((Integer) spec[3]).key("frame").num((Long) spec[4]).key("motion").num((Long) spec[5])
                        .key("speed").num((Integer) spec[6]).key("driving").num((Integer) spec[7]).key("switchedOff").bool((Boolean) spec[8])
                        .key("awaitingPush").bool((Boolean) spec[9]).key("push").num((Long) spec[10]);
            } else out.key("loss").str(((RideAutoStopPolicy.Loss) spec[11]).name());
            out.close('}');
        }
        static RideAutoStopPolicy.Link link(Object[] spec) {
            if (!(Boolean) spec[0]) return RideAutoStopPolicy.Link.down((RideAutoStopPolicy.Loss) spec[11]);
            return RideAutoStopPolicy.Link.up((String) spec[1], (String) spec[2], (Integer) spec[3], (Long) spec[4], (Long) spec[5],
                    (Integer) spec[6], (Integer) spec[7], (Boolean) spec[8], (Boolean) spec[9], (Long) spec[10]);
        }
    }

    private static void autoStop(ParityExport.Json out) {
        out.key("autoStop").open('{').key("loss").open('[');
        for (boolean permissions : new boolean[] {false, true})
            for (boolean enabled : new boolean[] {false, true})
                for (boolean recoverable : new boolean[] {false, true})
                    for (boolean adapterOff : new boolean[] {false, true})
                        out.open('{').key("permissions").bool(permissions).key("enabled").bool(enabled).key("recoverable").bool(recoverable)
                                .key("adapterOffLast").bool(adapterOff)
                                .key("expect").str(RideAutoStopPolicy.loss(permissions, enabled, recoverable, adapterOff).name()).close('}');
        out.close(']').key("fields").open('[');
        for (String field : new String[] {"armed", "parkedArmed", "quietArmed", "quiet", "quietSince", "noMotionArmed", "noMotionSince",
                "remainingMs", "seenOff", "offCountdown"}) out.str(field);
        out.close(']').key("sequences").open('[');
        long t = 1_000_000;
        // RideAutoStopPolicyTest.stationaryDropTimesOut: ride, park four seconds, the link goes silent, the grace runs out.
        {
            StopTrace p = begin(out, "parked drop times out");
            long last = rideThenPark(p, t, 4);
            p.connected(last + 12000, PROFILE, SERIAL, 1, last, last, 0, 0, Double.NaN, Double.NaN);
            long lost = last + 13000;
            p.disconnected(lost, RideAutoStopPolicy.Loss.RECOVERABLE);
            p.disconnected(lost + 1000, RideAutoStopPolicy.Loss.RECOVERABLE);
            p.due("due", lost + 9999); p.due("due", lost + 10000); p.due("due", lost + 11000);
            end(out);
        }
        // walkingQuietEndsAfterOneMinute and the long branch: walking pace, riding speed, a stale push.
        for (int speed : new int[] {0, 30, 64, 65, 150}) {
            StopTrace p = begin(out, "went quiet at " + speed);
            p.push(t, 150, 1); p.push(t + 1000, speed, speed > 0 ? 1 : 0);
            p.disconnected(t + 13000, RideAutoStopPolicy.Loss.RECOVERABLE);
            p.due("dueQuiet", t + 1000 + 59999); p.due("dueQuiet", t + 1000 + 60000); p.due("dueQuiet", t + 1000 + 299999); p.due("dueQuiet", t + 1000 + 300000);
            end(out);
        }
        // phoneBluetoothOff, restartWhileDisconnected.
        {
            StopTrace p = begin(out, "phone Bluetooth off");
            p.push(t, 40, 1);
            p.disconnected(t + 2000, RideAutoStopPolicy.Loss.PHONE_BLUETOOTH_OFF);
            p.disconnected(t + 5000, RideAutoStopPolicy.Loss.RECOVERABLE);
            p.due("dueQuiet", t + 300000); p.due("dueQuiet", t + 300001);
            p.disconnected(t + 400000, RideAutoStopPolicy.Loss.PHONE_BLUETOOTH_OFF);
            end(out);
            p = begin(out, "restart while disconnected");
            p.disconnected(t, RideAutoStopPolicy.Loss.RECOVERABLE);
            p.disconnected(t + 1000, RideAutoStopPolicy.Loss.PHONE_BLUETOOTH_OFF);
            p.due("dueQuiet", t + 300000);
            end(out);
        }
        // Rule 3: no motion while connected, a carried reconnect waiting for distance evidence.
        {
            StopTrace p = begin(out, "no motion, carried reconnect");
            p.connected(t, PROFILE, SERIAL, 1, t, t, 120, 1, 500.0, 2.0);
            for (long at = t + 2000; at <= t + 590000; at += 30000) p.connected(at, PROFILE, SERIAL, 1, at, at, 0, 0, 500.0, 2.0);
            p.disconnected(t + 595000, RideAutoStopPolicy.Loss.RECOVERABLE);
            p.connected(t + 605000, PROFILE, SERIAL, 2, t + 605000, 0, -1, -1, Double.NaN, Double.NaN);
            p.due("dueNoMotion", t + 610000);
            p.distance(t + 612000, 500.0, Double.NaN);
            p.connected(t + 640000, PROFILE, SERIAL, 2, t + 640000, t + 639000, 0, 0, 500.0, 2.0);
            p.due("dueNoMotion", t + 640000);
            end(out);
            p = begin(out, "no motion, odometer rises");
            p.connected(t, PROFILE, SERIAL, 1, t, t, 0, 0, 500.0, 2.0);
            p.distance(t + 300000, 500.1, 2.1);
            p.due("dueNoMotion", t + 600000);
            p.connected(t + 900000, PROFILE, SERIAL, 1, t + 900000, t + 899000, 0, 0, 500.1, 2.1);
            p.due("dueNoMotion", t + 900000); p.due("dueNoMotion", t + 900001);
            end(out);
        }
        // Switched off while answering, then a push-less reconnect: the countdown keeps its deadline.
        {
            StopTrace p = begin(out, "switched off while answering");
            p.push(t, 80, 1); p.push(t + 1000, 0, 0);
            Object[] off = {true, PROFILE, SERIAL, 1, t + 9000L, t + 1000L, 0, 0, true, false, t + 1000L, null};
            p.observe(t + 9000, StopTrace.link(off), off, false);
            p.observe(t + 9000, StopTrace.link(off), off, true);
            Object[] down = {false, "", "", 0, 0L, 0L, -1, -1, false, false, 0L, RideAutoStopPolicy.Loss.RECOVERABLE};
            p.observe(t + 30000, StopTrace.link(down), down, false);
            Object[] back = {true, PROFILE, SERIAL, 2, t + 40000L, 0L, -1, -1, false, false, 0L, null};
            p.observe(t + 40000, StopTrace.link(back), back, false);
            Object[] awaiting = {true, PROFILE, SERIAL, 2, t + 41000L, 0L, -1, -1, false, true, 0L, null};
            p.observe(t + 41000, StopTrace.link(awaiting), awaiting, true);
            p.observe(t + 61001, StopTrace.link(back), back, true);
            end(out);
        }
        // Seeded random sequences over every call, with clock edges.
        Random random = new Random(20261202);
        for (int c = 0; c < 36; c++) {
            StopTrace p = begin(out, "random " + c);
            long now = 1_000_000 + random.nextInt(100000);
            int transport = 1;
            double odometer = 300, trip = 1;
            long lastPush = 0;
            for (int i = 0; i < 70; i++) {
                int pick = random.nextInt(100);
                long[] steps = {0, 400, 1000, 1000, 2000, 3000, 5000, 12000, 15000, 31000, 61000, 300000, 600000};
                now += random.nextInt(60) == 0 ? -4000 : steps[random.nextInt(steps.length)];
                if (now <= 0) now = 1;
                if (random.nextInt(12) == 0) transport++;
                String profile = random.nextInt(15) == 0 ? "two" : PROFILE;
                String serial = random.nextInt(15) == 0 ? "" : random.nextInt(20) == 0 ? "OTHER" : SERIAL;
                int[] speeds = {-1, 0, 0, 0, 3, 30, 64, 65, 150};
                int speed = speeds[random.nextInt(speeds.length)], driving = random.nextInt(8) == 0 ? -1 : speed > 0 && random.nextBoolean() ? 1 : 0;
                long motion = random.nextInt(6) == 0 ? 0 : random.nextInt(4) == 0 ? lastPush : Math.max(1, now - random.nextInt(8000));
                long frame = random.nextInt(8) == 0 ? 0 : Math.max(1, now - random.nextInt(3000));
                if (random.nextInt(5) == 0) odometer += .1;
                if (random.nextInt(9) == 0) trip = random.nextInt(4) == 0 ? 0 : trip + .1;
                double odo = random.nextInt(6) == 0 ? Double.NaN : odometer, tr = random.nextInt(6) == 0 ? Double.NaN : trip;
                if (pick < 34) { p.connected(now, profile, serial, transport, frame, motion, speed, driving, odo, tr); if (motion > 0) lastPush = motion; }
                else if (pick < 44) {
                    RideAutoStopPolicy.Loss[] losses = RideAutoStopPolicy.Loss.values();
                    p.disconnected(now, random.nextInt(4) == 0 ? losses[random.nextInt(losses.length)] : RideAutoStopPolicy.Loss.RECOVERABLE);
                } else if (pick < 49) p.scooterOff(now, random.nextInt(3) == 0 ? 0 : lastPush, random.nextInt(3) == 0 ? 0 : frame);
                else if (pick < 57) p.distance(now, odo, tr);
                else if (pick < 59) p.awaitingPush(now);
                else if (pick < 61) p.reset();
                else if (pick < 75) p.due(new String[] {"due", "dueQuiet", "dueNoMotion"}[random.nextInt(3)], now);
                else {
                    boolean up = random.nextInt(4) != 0;
                    RideAutoStopPolicy.Loss[] losses = RideAutoStopPolicy.Loss.values();
                    long push = random.nextInt(3) == 0 ? 0 : lastPush;
                    Object[] spec = {up, profile, serial, transport, frame, motion, speed, driving, random.nextInt(4) == 0, random.nextInt(5) == 0, push,
                            up ? null : losses[random.nextInt(losses.length)]};
                    p.observe(now, StopTrace.link(spec), spec, random.nextBoolean());
                }
            }
            end(out);
        }
        out.close(']').close('}');
    }
    private static StopTrace begin(ParityExport.Json out, String name) {
        out.open('{').key("name").str(name).key("steps").open('[');
        return new StopTrace(out);
    }
    private static void end(ParityExport.Json out) { out.close(']').close('}'); }
    private static long rideThenPark(StopTrace p, long from, int seconds) {
        p.push(from, 150, 1); p.push(from + 1000, 80, 1);
        long at = from + 2000;
        for (int i = 0; i <= seconds; i++, at += 1000) p.push(at, 0, 0);
        return at - 1000;
    }

    // ---------------------------------------------------------------- RideChargeRule

    private static void chargeRule(ParityExport.Json out) {
        out.key("chargeRule").open('{').key("saveDue").open('[');
        for (long seen : new long[] {-1, 0, 10000})
            for (long saved : new long[] {-1, 0, 5000, 10000})
                for (boolean savedCharging : new boolean[] {false, true})
                    for (Boolean live : new Boolean[] {null, false, true})
                        out.open('{').key("seen").num(seen).key("saved").num(saved).key("savedCharging").bool(savedCharging)
                                .key("live").str(String.valueOf(live)).key("expect").bool(RideChargeRule.saveDue(seen, saved, savedCharging, live)).close('}');
        out.close(']').key("exemptOf").open('[');
        for (String stored : new String[] {null, "", "NO", "YES", "UNDECIDED", "yes"})
            out.open('{').key("stored").str(String.valueOf(stored)).key("expect").str(RideChargeRule.Exempt.of(stored).name()).close('}');
        out.close(']').key("sequences").open('[');
        Random random = new Random(7);
        String[] rides = {null, "r1", "r2"}, profiles = {null, "", "p1", "p2"};
        String[] waits = {null, "", "4;1000;C;p1", "4;1000;E;p1", "5;1000;E;p1", "4;x;E;p1", "4;99999999;E;p1", "4;1000;Q;p1", "4;1000;E", "4;-5;C;p2", "4;2000;C;p1;extra"};
        for (int c = 0; c < 20; c++) {
            RideChargeRule rule = new RideChargeRule();
            out.open('{').key("steps").open('[');
            long now = 1000 + random.nextInt(5000);
            for (int i = 0; i < 40; i++) {
                now += new long[] {0, 1000, 2000, 5000, 10000, 29999, 30000, 31000}[random.nextInt(8)];
                Boolean live = random.nextInt(3) == 0 ? null : (Boolean) random.nextBoolean();
                String ride = rides[random.nextInt(rides.length)], profile = profiles[random.nextInt(profiles.length)];
                boolean fast = random.nextInt(5) == 0;
                int op = random.nextInt(10);
                out.open('{').key("now").num(now);
                if (op < 3) { rule.observe(profile, live, now); out.key("op").str("observe"); s(out, "profile", profile); out.key("live").str(String.valueOf(live)); }
                else if (op == 3) {
                    boolean hand = random.nextBoolean();
                    RideChargeRule.Exempt e = rule.rideStarted(ride, now, hand, live);
                    out.key("op").str("rideStarted"); s(out, "ride", ride); out.key("byHand").bool(hand).key("live").str(String.valueOf(live)).key("result").str(e.name());
                } else if (op == 4) {
                    RideChargeRule.Exempt stored = random.nextInt(4) == 0 ? null : RideChargeRule.Exempt.values()[random.nextInt(3)];
                    rule.rideRecovered(ride, now, stored);
                    out.key("op").str("rideRecovered"); s(out, "ride", ride); out.key("stored").str(String.valueOf(stored));
                } else if (op < 7) {
                    long reading = now - random.nextInt(3) * 2000L;
                    boolean ends = rule.endsRide(ride, live, reading, fast);
                    out.key("op").str("endsRide"); s(out, "ride", ride);
                    out.key("live").str(String.valueOf(live)).key("reading").num(reading).key("movingFast").bool(fast).key("result").bool(ends);
                } else if (op == 7) { rule.stopTried(ride); out.key("op").str("stopTried"); s(out, "ride", ride); }
                else if (op == 8) {
                    String saved = waits[random.nextInt(waits.length)];
                    int boot = random.nextInt(4) == 0 ? -1 : random.nextInt(3) == 0 ? 5 : 4;
                    boolean took = rule.restoreWait(saved, boot, now);
                    out.key("op").str("restoreWait"); s(out, "saved", saved); out.key("boot").num(boot).key("result").bool(took);
                } else {
                    boolean blocks = rule.blocksAutoRecord(profile, now, fast);
                    out.key("op").str("blocksAutoRecord"); s(out, "profile", profile); out.key("movingFast").bool(fast).key("result").bool(blocks);
                }
                out.key("expect").open('{').key("chargingSeenMs").num(rule.chargingSeenMs());
                s(out, "savedWaitC", rule.savedWait(4, true));
                s(out, "savedWaitE", rule.savedWait(4, false));
                out.key("tracksR1").bool(rule.tracks("r1")).key("exemptR1").str(rule.exempt("r1").name()).key("exemptR2").str(rule.exempt("r2").name())
                        .key("exemptNull").str(rule.exempt(null).name()).close('}');
                out.close('}');
            }
            out.close(']').close('}');
        }
        out.close(']').close('}');
    }

    // ---------------------------------------------------------------- RideAutoEnds

    private static void autoEnds(ParityExport.Json out) {
        out.key("autoEnds").open('[');
        Random random = new Random(11);
        String[] starts = {null, "", "!!!not base64", "AQ=="};
        for (int c = 0; c < 6; c++) {
            final long[] count = {c == 3 ? 7 : 0};
            final String[] counted = {starts[c % starts.length]};
            RideAutoEnds ends = new RideAutoEnds(new RideAutoEnds.Store() {
                public long count() { return count[0]; }
                public String counted() { return counted[0]; }
                public void save(long n, String filter) { count[0] = n; counted[0] = filter; }
            });
            out.open('{').key("count").num(count[0]);
            s(out, "counted", counted[0]);
            out.key("steps").open('[');
            List<String> ids = new ArrayList<String>();
            for (int i = 0; i < 16; i++) {
                if (random.nextInt(3) == 0 || ids.isEmpty()) {
                    String id = "ride-" + c + "-" + i + (random.nextBoolean() ? "-é" : "");
                    ids.add(id);
                    ends.stopped(id);
                    out.open('{').key("op").str("stopped").key("id").str(id);
                } else {
                    List<String> batch = new ArrayList<String>();
                    for (int k = random.nextInt(5); k >= 0; k--) batch.add(random.nextBoolean() ? ids.get(random.nextInt(ids.size())) : "new-" + c + "-" + i + "-" + k);
                    ends.reconcile(batch.toArray(new String[0]));
                    out.open('{').key("op").str("reconcile").key("ids").open('[');
                    for (String id : batch) out.str(id);
                    out.close(']');
                    for (String id : batch) if (id.startsWith("new-")) ids.add(id);
                }
                out.key("expect").open('{').key("count").num(ends.count());
                s(out, "counted", counted[0]);
                out.close('}').close('}');
            }
            out.close(']').close('}');
        }
        out.close(']');
    }

    // ---------------------------------------------------------------- RideTotals, the ladder, the averages

    private static void totals(ParityExport.Json out) {
        out.key("totals").open('{').key("firstDayOfWeek").open('[');
        for (String tag : new String[] {"en-US-u-fw-sun", "en-US-u-fw-mon", "en-GB-u-fw-tue", "de-DE-u-fw-wed", "en-US-u-fw-thu", "fr-FR-u-fw-fri", "en-US-u-fw-sat"})
            out.open('{').key("fw").str(Locale.forLanguageTag(tag).getUnicodeLocaleType("fw")).key("expect").num(RideTotals.firstDayOfWeek(Locale.forLanguageTag(tag))).close('}');
        out.close(']').key("cases").open('[');
        // Zones whose rules have stood for years, so every JDK and Apple OS agrees (Cuba changed its rules, so tzdata versions
        // differ on Havana). Beirut changes its clocks at midnight.
        String[] zones = {"UTC", "America/Boise", "Asia/Kolkata", "Asia/Beirut", "Australia/Lord_Howe", "Pacific/Chatham"};
        // Local times (zone's own) to take as now: ordinary days, month and week edges, DST change days, midnight itself.
        int[][] nows = {{2026, 12, 2, 1, 39}, {2026, 12, 1, 0, 0}, {2026, 11, 30, 23, 59}, {2026, 3, 8, 12, 0}, {2026, 3, 9, 0, 30}, {2026, 3, 29, 12, 0}, {2026, 10, 25, 12, 0},
                {2026, 11, 1, 1, 30}, {2026, 11, 2, 9, 0}, {2026, 1, 1, 0, 0}, {2026, 2, 28, 23, 0}, {2026, 4, 5, 6, 0}, {2026, 10, 4, 8, 0},
                {2026, 9, 27, 4, 0}, {2026, 12, 31, 23, 59}};
        Random random = new Random(19);
        int c = 0;
        for (String zoneId : zones) {
            TimeZone zone = TimeZone.getTimeZone(zoneId);
            for (int[] local : nows) {
                Calendar calendar = Calendar.getInstance(zone, Locale.ROOT);
                calendar.clear();
                calendar.set(local[0], local[1] - 1, local[2], local[3], local[4], 0);
                long now = calendar.getTimeInMillis() + random.nextInt(60000);
                int firstDay = new int[] {Calendar.SUNDAY, Calendar.MONDAY, Calendar.SATURDAY, Calendar.WEDNESDAY}[c++ % 4];
                List<RideTotals.Ride> rides = new ArrayList<RideTotals.Ride>();
                for (int i = 0; i < 30; i++) {
                    long start = now - (long) (random.nextDouble() * 40 * DAY) + (random.nextInt(12) == 0 ? DAY : 0);
                    if (i < 4) start = RideTotals.bounds(now, zone, firstDay)[i] - 1 + random.nextInt(3); // either side of each period's start
                    Double km = random.nextInt(5) == 0 ? null : random.nextInt(30) == 0 ? (Double) Double.NaN : random.nextInt(30) == 0 ? (Double) (-1.0)
                            : (Double) (random.nextDouble() * 30);
                    long elapsed = random.nextInt(30) == 0 ? -5000 : (long) (random.nextDouble() * 4 * 3600000);
                    rides.add(new RideTotals.Ride(start, km, elapsed));
                }
                long[] bounds = RideTotals.bounds(now, zone, firstDay);
                RideTotals.Period[] periods = RideTotals.of(rides, now, zone, firstDay);
                out.open('{').key("zone").str(zoneId).key("now").num(now).key("firstDayOfWeek").num(firstDay).key("rides").open('[');
                for (RideTotals.Ride ride : rides) {
                    out.open('[').num(ride.startWallMs);
                    if (ride.km == null) out.nul(); else out.dbl(ride.km);
                    out.num(ride.elapsedMs).close(']');
                }
                out.close(']').key("expect").open('{').key("bounds").open('[');
                for (long bound : bounds) out.num(bound);
                out.close(']').key("periods").open('[');
                for (RideTotals.Period p : periods) {
                    out.open('{').key("rides").num(p.rides).key("km").dbl(p.km).key("elapsedMs").num(p.elapsedMs).key("measured").num(p.measured)
                            .key("distance").str(RideTotals.distance(p).name());
                    out.key("shown").open('{');
                    for (String units : new String[] {"mi", "km", "dual"}) formatted(out, units, RideText.distance(p.km, units, 1));
                    out.close('}').close('}');
                }
                out.close(']').close('}').close('}');
            }
        }
        out.close(']').close('}');
    }

    private static void ladder(ParityExport.Json out) {
        out.key("ladder").open('[');
        Random random = new Random(23);
        for (int c = 0; c < 60; c++) {
            final boolean[] fits = new boolean[RideTotalsLadder.RUNGS.length];
            int from = c < 12 ? c : -1;
            for (int i = 0; i < fits.length; i++) fits[i] = from >= 0 ? i >= from : random.nextInt(4) == 0;
            for (boolean dual : new boolean[] {false, true}) {
                RideTotalsLadder.Choice choice = RideTotalsLadder.choose(dual, rung -> {
                    for (int i = 0; i < RideTotalsLadder.RUNGS.length; i++) if (RideTotalsLadder.RUNGS[i] == rung) return fits[i];
                    throw new IllegalStateException();
                });
                out.open('{').key("dual").bool(dual).key("fits").open('[');
                for (boolean fit : fits) out.bool(fit);
                out.close(']').key("expect").open('{').key("rung").num(choice.rung).key("wrap").bool(choice.wrap).key("columns").num(choice.rung()[0])
                        .close('}').close('}');
            }
        }
        out.close(']');
    }

    private static void averages(ParityExport.Json out) {
        out.key("averages").open('[');
        Double[] stored = {null, Double.NaN, -1d, 0d, 14.25};
        Double[] distances = {null, Double.NaN, 0d, -2d, 3.2};
        long[] times = {0, 600000};
        for (Double a : stored)
            for (Double m : stored)
                for (Double km : distances)
                    for (long moving : times)
                        for (long shown : times) {
                            out.open('{');
                            d(out, "stored", a); d(out, "movingStored", m); d(out, "distanceKm", km);
                            out.key("movingMs").num(moving).key("shownElapsedMs").num(shown);
                            d(out, "expect", RideAverages.speedKmh(a, m, km, moving, shown));
                            out.close('}');
                        }
        out.close(']');
    }
}
