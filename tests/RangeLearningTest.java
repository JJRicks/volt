package com.jjricks.volt;

import java.io.File;
import java.nio.file.Files;
import java.util.*;

/**
 * Range at this pace while Volt is still learning (owner, Dec 7 2026): why the "?" shows, the shortfall it explains
 * against LearnedRangeEstimate's thresholds (each one from real synthesized journals), the rings and the tap's gate,
 * riding mode never standing in the scooter's range, and the seen flag's backup round trip.
 */
public final class RangeLearningTest {
    private static final long NOW = 1800000000000L, DAY = 86400000L;
    private static final List<File> directories = new ArrayList<>();
    private static int checks;

    public static void main(String[] args) throws Exception {
        try {
            why();
            shortfalls();
            rings();
            spot();
            session();
            backup();
        } finally {
            for (File dir : directories) remove(dir);
        }
        System.out.println("RangeLearningTest: " + checks + " checks passed (why, each shortfall, rings and tap gate, no scooter stand-in, session, backup)");
    }

    /** The "?" shows only on Range at this pace without the live energy model; no power readings get their own reason. */
    private static void why() {
        RangeLearning.Progress none = new RangeLearning.Progress(true, 0, 0, 0, 0);
        check(RangeLearning.why(RidingLayout.RANGE_SCOOTER, false, none, true, true) == RangeLearning.Why.NONE, "the scooter's range has no ?");
        check(RangeLearning.why(RidingLayout.RANGE_VOLT, false, none, true, true) == RangeLearning.Why.NONE, "Volt's range chosen has no ?");
        check(RangeLearning.why(RidingLayout.BATTERY, false, none, true, true) == RangeLearning.Why.NONE, "other readings have no ?");
        check(RangeLearning.why(RidingLayout.RANGE_AT_PACE, true, none, true, true) == RangeLearning.Why.NONE, "the live energy model (or its answer still to come): no ?");
        check(RangeLearning.why(RidingLayout.RANGE_AT_PACE, false, none, true, true) == RangeLearning.Why.LEARNING, "power readings, no model yet: learning");
        check(RangeLearning.why(RidingLayout.RANGE_AT_PACE, false, null, true, true) == RangeLearning.Why.LEARNING, "no counts but power: learning");
        check(RangeLearning.why(RidingLayout.RANGE_AT_PACE, false, none, false, false) == RangeLearning.Why.LEARNING, "before any reading: learning, not a guess at no power");
        check(RangeLearning.why(RidingLayout.RANGE_AT_PACE, false, none, false, true) == RangeLearning.Why.NO_POWER, "battery readings but never power: no power");
        RangeLearning.Progress recorded = new RangeLearning.Progress(true, 1, 9, 1.2, 0);
        check(RangeLearning.why(RidingLayout.RANGE_AT_PACE, false, recorded, false, true) == RangeLearning.Why.LEARNING,
                "a recorded ride had power: learning, even before this ride's first power reading");
    }

    /** Each threshold short, from journals the real estimator reads: rides, battery, distance, age, and none readable. */
    private static void shortfalls() throws Exception {
        // One ride, 10 points (9 counted), 1.25 km: rides and battery are short; distance never named alongside them.
        RangeLearning.Gap one = gap("A", Collections.singletonList(energy("A", 10, 60, 1.25, 600, NOW)));
        check(one.line == RangeLearning.Line.RIDES_AND_BATTERY && one.rides == 2 && one.batteryPoints == 11 && one.km == 0 && !one.olderRides,
                "one ride: 2 more rides, 11% more battery: " + describe(one));
        // Three rides of 5 points (4 counted each), 4.5 km: battery alone.
        List<LearnedRangeEstimate.Evidence> small = new ArrayList<>();
        for (int i = 0; i < 3; i++) small.add(energy("B", 5, 60, 1.5, 600, NOW - i * DAY));
        RangeLearning.Gap battery = gap("B", small);
        check(battery.line == RangeLearning.Line.BATTERY && battery.rides == 0 && battery.batteryPoints == 8, "three short rides: battery only: " + describe(battery));
        // Two long rides (38 points counted), 5 km: rides alone.
        List<LearnedRangeEstimate.Evidence> two = Arrays.asList(energy("C", 20, 60, 2.5, 600, NOW), energy("C", 20, 30, 2.5, 600, NOW - DAY));
        RangeLearning.Gap rides = gap("C", two);
        check(rides.line == RangeLearning.Line.RIDES && rides.rides == 1 && rides.batteryPoints == 0, "two long rides: one more ride: " + describe(rides));
        // Three rides of 10 points, 0.8 km each (2.4 km): distance is the one gap left.
        List<LearnedRangeEstimate.Evidence> slow = new ArrayList<>();
        for (int i = 0; i < 3; i++) slow.add(energy("D", 10, 60 - i * 10, .8, 600, NOW - i * DAY));
        RangeLearning.Gap distance = gap("D", slow);
        check(distance.line == RangeLearning.Line.DISTANCE && distance.rides == 0 && distance.batteryPoints == 0 && Math.abs(distance.km - .6) < 1e-6,
                "slow short rides: distance only: " + describe(distance));
        check(RangeLearning.tenthsUp(distance.km, "km") == .6 && RangeLearning.tenthsUp(distance.km, "mi") == .4,
                "the distance left rounds up to a tenth in the rider's unit");
        check(RangeLearning.tenthsUp(.001, "km") == .1, "a sliver left never reads 0.0");
        // Three rides past the 90 days and one recent: they no longer count, and the sheet says so.
        List<LearnedRangeEstimate.Evidence> aged = new ArrayList<>();
        for (int i = 0; i < 3; i++) aged.add(energy("E", 20, 60, 2.5, 600, NOW - (91 + i) * DAY));
        aged.add(energy("E", 10, 60, 1.25, 600, NOW));
        LearnedRangeEstimate.Result agedResult = LearnedRangeEstimate.calculate("E", aged, NOW);
        check(agedResult.olderRides == 3 && agedResult.status != LearnedRangeEstimate.Status.READY, "rides past 90 days are counted apart: " + agedResult.olderRides);
        RangeLearning.Gap age = RangeLearning.gap(RangeLearning.Progress.of(agedResult));
        check(age.line == RangeLearning.Line.RIDES_AND_BATTERY && age.rides == 2 && age.olderRides, "aged-out rides: the countdown and the 90-day line: " + describe(age));
        // Enough of everything: the energy model is ready, so there is no ? at all (RidingSession.paceModel).
        List<LearnedRangeEstimate.Evidence> ready = new ArrayList<>();
        for (int i = 0; i < 3; i++) ready.add(energy("F", 20, 60, 2.5, 600, NOW - i * DAY));
        LearnedRangeEstimate.Result readyResult = LearnedRangeEstimate.calculate("F", ready, NOW);
        check(readyResult.model == LearnedRangeEstimate.Model.ENERGY && LiveRangeEstimator.Prior.of(readyResult).energy(), "the fixture's three rides make the energy model");
        check(RangeLearning.gap(RangeLearning.Progress.of(readyResult)).line == RangeLearning.Line.NONE, "nothing short once ready");
        // Unreadable rides or no storage: no countdown, never a made-up one.
        RangeLearning.Gap unreadable = RangeLearning.gap(RangeLearning.Progress.of(LearnedRangeEstimate.unavailable("G", "Some recorded rides could not be read")));
        check(unreadable.line == RangeLearning.Line.NONE && !unreadable.olderRides, "an unavailable result promises no countdown");
        check(RangeLearning.gap(null).line == RangeLearning.Line.NONE, "no result: no countdown");
        // No power readings: the distance model is ready (Volt's approximate range), and its rides show no power.
        List<LearnedRangeEstimate.Evidence> unpowered = new ArrayList<>();
        for (int i = 0; i < 3; i++) unpowered.add(distanceOnly("H", 20, 3, NOW - i * DAY));
        LearnedRangeEstimate.Result distanceModel = LearnedRangeEstimate.calculate("H", unpowered, NOW);
        RangeLearning.Progress noPower = RangeLearning.Progress.of(distanceModel);
        check(distanceModel.status == LearnedRangeEstimate.Status.READY && distanceModel.model == LearnedRangeEstimate.Model.DISTANCE
                && !LiveRangeEstimator.Prior.of(distanceModel).energy(), "no power: the distance model, as today");
        check(!noPower.powerEvidence() && RangeLearning.why(RidingLayout.RANGE_AT_PACE, false, noPower, false, true) == RangeLearning.Why.NO_POWER,
                "no power readings: the ? says why, with no countdown");
    }

    /** Rings until the first tap, only while stopped and with animations on; the tap opens only while stopped. */
    private static void rings() {
        RangeLearning.Why learning = RangeLearning.Why.LEARNING;
        check(RangeLearning.rings(learning, false, true, true), "first time, stopped, motion on: rings");
        check(!RangeLearning.rings(learning, true, true, true), "after the first tap: still");
        check(!RangeLearning.rings(learning, false, false, true), "moving: no rings");
        check(!RangeLearning.rings(learning, false, true, false), "Reduce motion: no rings");
        check(RangeLearning.rings(RangeLearning.Why.NO_POWER, false, true, true), "the no-power ? rings too until opened");
        check(!RangeLearning.rings(RangeLearning.Why.NONE, false, true, true), "no ?: no rings");
        check(RangeLearning.opens(learning, true) && !RangeLearning.opens(learning, false), "the tap opens the sheet only while stopped");
        check(RangeLearning.opens(learning, true), "later taps open it as well");
        check(!RangeLearning.opens(RangeLearning.Why.NONE, true), "no ?: a tap does nothing");
    }

    /** Range at this pace keeps its name over a dash, never the scooter's figure; the scooter's own choice is unchanged. */
    private static void spot() {
        RangeReadout.Value hidden = null;
        RidingFocus.Range r = RidingFocus.shown(RidingLayout.RANGE_AT_PACE, hidden, 38.4, false, null, 70.0, false, "km");
        check(r.kind == RidingFocus.RangeKind.NONE && r.value == null, "no model: a dash, not the scooter's 38 km: " + r.kind);
        check(RidingFocus.namedAs(RidingLayout.RANGE_AT_PACE, r.kind).equals(RidingLayout.RANGE_AT_PACE), "it keeps the Range at this pace name");
        RidingFocus.Range scooter = RidingFocus.shown(RidingLayout.RANGE_SCOOTER, hidden, 38.4, false, null, 70.0, false, "km");
        check(scooter.kind == RidingFocus.RangeKind.SCOOTER && scooter.value == 38, "the scooter's range stays its own choice");
    }

    /** The session keeps the learned counts with its prior, under the same rule, and notes power and battery readings. */
    private static void session() {
        LearnedRangeEstimate.Result insufficient = LearnedRangeEstimate.unavailable("p1", "x");
        RidingSession session = new RidingSession("p1", new RidingValues.PowerScale(), 0);
        check(session.paceModel() && session.learning() == null, "before the answer: the live model is assumed, no counts");
        learned(session, insufficient, () -> "p1");
        check(!session.paceModel() && session.learning() != null && !session.learning().readable, "the answer lands: counts and no live model");
        RidingSession other = new RidingSession("p1", new RidingValues.PowerScale(), 0);
        learned(other, insufficient, () -> "p2");
        check(other.learning() == null && other.paceModel(), "another scooter active: nothing lands");
        RidingSession closed = new RidingSession("p1", new RidingValues.PowerScale(), 0);
        closed.close();
        learned(closed, insufficient, () -> "p1");
        check(closed.learning() == null, "a closed riding mode drops a late answer");

        ScooterSimulation sim = new ScooterSimulation();
        sim.setScript(ScooterSimulation.RIDING);
        Telemetry telemetry = new Telemetry();
        check(!session.powerSeen() && !session.batterySeen(), "nothing seen before a reading");
        for (long t = 1000; t <= 5000; t += 1000) {
            sim.tick(telemetry, t);
            List<Telemetry.Metric> unpowered = new ArrayList<>();
            for (Telemetry.Metric m : telemetry.metrics()) if (!RidingValues.POWER_KEY.equals(m.key)) unpowered.add(m);
            session.feed(unpowered, t, false, "km", true);
        }
        check(session.batterySeen() && !session.powerSeen(), "battery without power readings");
        for (long t = 6000; t <= 8000; t += 1000) { sim.tick(telemetry, t); session.feed(telemetry.metrics(), t, false, "km", true); }
        check(session.powerSeen(), "a power reading is noted");
    }

    /** The seen flag is an app preference: it travels in a backup, so a restored phone doesn't ring again. */
    private static void backup() throws Exception {
        check(BackupRegistry.rule("app_settings", RangeLearning.SEEN_KEY) != null
                && BackupRegistry.rule("app_settings", RangeLearning.SEEN_KEY).type == Boolean.class
                && BackupRegistry.PREFERENCES.equals(BackupRegistry.category("app_settings", RangeLearning.SEEN_KEY)), "registered with App preferences");
        File root = Files.createTempDirectory("volt-range-learning-backup-").toFile(); directories.add(root);
        BackupTestStore phone = BackupArchiveTest.phone(new File(root, "phone"));
        phone.put("app_settings", RangeLearning.SEEN_KEY, true);
        byte[] backup = phone.export(Collections.singleton(BackupRegistry.PREFERENCES));
        BackupTestStore fresh = BackupArchiveTest.phone(new File(root, "fresh"));
        check(!fresh.preferences().get("app_settings").containsKey(RangeLearning.SEEN_KEY), "fixture: a fresh phone hasn't seen it");
        BackupArchive.Plan plan = fresh.plan(fresh.stage(backup), Collections.singleton(BackupRegistry.PREFERENCES), false, BackupArchiveTest.C);
        BackupTransaction.apply(fresh, plan);
        check(Boolean.TRUE.equals(fresh.preferences().get("app_settings").get(RangeLearning.SEEN_KEY)), "restored: seen, so no rings");
    }

    /** As MainActivity.openRidingSession asks: the counts noted, then the prior handed to requestPrior's callback. */
    private static void learned(RidingSession session, LearnedRangeEstimate.Result result, java.util.function.Supplier<String> active) {
        session.requestPrior(answer -> { session.noteLearned(result, active); answer.accept(LiveRangeEstimator.Prior.of(result)); }, active);
    }

    private static RangeLearning.Gap gap(String profile, List<LearnedRangeEstimate.Evidence> evidence) {
        return RangeLearning.gap(RangeLearning.Progress.of(LearnedRangeEstimate.calculate(profile, evidence, NOW)));
    }

    private static String describe(RangeLearning.Gap g) { return g.line + " rides=" + g.rides + " battery=" + g.batteryPoints + " km=" + g.km + " older=" + g.olderRides; }

    /** A ride with power (LearnedRangeEstimateTest's energy fixture): from soc0 + drop down to soc0 over 600 s. */
    private static LearnedRangeEstimate.Evidence energy(String profile, double drop, double soc0, double km, double watts, long end) throws Exception {
        File dir = Files.createTempDirectory("volt-range-learning-").toFile(); directories.add(dir);
        RideStore store = new RideStore(dir); int seconds = 600; long start = end - seconds * 1000L;
        store.setCurrentDirection(RideStore.CurrentDirection.POSITIVE_IS_DRAW);
        String id = store.start(profile, "Synthetic", start, 0);
        for (int sec = 0; sec <= seconds; sec++) {
            long mono = sec * 1000L; double fraction = sec / (double) seconds;
            Map<String, RideStore.Sample> values = new LinkedHashMap<>();
            values.put("battery_percent", new RideStore.Sample(Math.ceil(soc0 + drop - drop * fraction), mono));
            values.put("odometer_km", new RideStore.Sample(100 + km * fraction, mono));
            values.put("speed_kmh", new RideStore.Sample(km * 3600 / seconds, mono));
            values.put("charging_state", new RideStore.Sample(0, mono));
            values.put("voltage_v", new RideStore.Sample(50.0, "50V", "V", 0x72, mono));
            values.put("current_a", new RideStore.Sample(watts / 50, "current", "A", 0x72, mono));
            store.sample(start + mono, mono, values);
        }
        store.stop(end, seconds * 1000L);
        return LearnedRangeEstimate.inspect(store.get(id), store.fullTrend(id));
    }

    /** A ride with no power readings (LearnedRangeEstimateTest's plain fixture): 80% down by drop over 1000 s. */
    private static LearnedRangeEstimate.Evidence distanceOnly(String profile, double drop, double km, long end) throws Exception {
        File dir = Files.createTempDirectory("volt-range-learning-").toFile(); directories.add(dir);
        RideStore store = new RideStore(dir); int seconds = 1000; long start = end - seconds * 1000L;
        String id = store.start(profile, "Synthetic", start, 0);
        for (int sec = 0; sec <= seconds; sec++) {
            long mono = sec * 1000L; double fraction = sec / (double) seconds;
            Map<String, RideStore.Sample> values = new LinkedHashMap<>();
            values.put("battery_percent", new RideStore.Sample(80 - drop * fraction, mono));
            values.put("odometer_km", new RideStore.Sample(100 + km * fraction, mono));
            values.put("speed_kmh", new RideStore.Sample(km * 3600 / seconds, mono));
            values.put("temperature_c", new RideStore.Sample(20, mono));
            values.put("charging_state", new RideStore.Sample(0, mono));
            store.sample(start + mono, mono, values);
        }
        store.stop(end, seconds * 1000L);
        return LearnedRangeEstimate.inspect(store.get(id), store.fullTrend(id));
    }

    private static void check(boolean condition, String message) { checks++; if (!condition) throw new AssertionError(message); }
    private static void remove(File file) { File[] children = file.listFiles(); if (children != null) for (File child : children) remove(child); file.delete(); }
}
