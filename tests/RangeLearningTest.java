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
            promise();
            batteryAlone();
            unreadableBeside();
            decisions();
            stored();
            rings();
            spot();
            session();
            noPowerWindow();
            relearn();
            backup();
        } finally {
            for (File dir : directories) remove(dir);
        }
        System.out.println("RangeLearningTest: " + checks + " checks passed (why, each shortfall, the battery promise kept, battery alone at the "
                + "rider's average ride, an unreadable journal beside a ready distance model, the decision table, aged rides from the "
                + "store, rings and tap gate, no scooter stand-in, session, the no-power window, a recording stopped in riding mode, backup)");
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
        check(RangeLearning.why(RidingLayout.RANGE_AT_PACE, false, none, false, false) == RangeLearning.Why.LEARNING,
                "battery readings, power not yet missing for the window: learning (council 2.0.8 P3)");
        check(RangeLearning.why(RidingLayout.RANGE_AT_PACE, false, none, false, true) == RangeLearning.Why.NO_POWER, "battery readings for the window but never power: no power");
        RangeLearning.Progress recorded = new RangeLearning.Progress(true, 1, 9, 1.2, 0);
        check(RangeLearning.why(RidingLayout.RANGE_AT_PACE, false, recorded, false, true) == RangeLearning.Why.LEARNING,
                "a recorded ride had power: learning, even before this ride's first power reading");
    }

    /** Each threshold short, from journals the real estimator reads: rides, battery, distance, age, and none readable. */
    private static void shortfalls() throws Exception {
        // One ride, 10 points (9 counted), 1.25 km: rides and battery are short; distance never named alongside them. 11
        // points still to count, and each of the 2 rides still needed loses its first, partial point: 13% to use.
        RangeLearning.Gap one = gap("A", Collections.singletonList(energy("A", 10, 60, 1.25, 600, NOW)));
        check(one.line == RangeLearning.Line.RIDES_AND_BATTERY && one.rides == 2 && one.batteryPoints == 13 && one.km == 0 && !one.olderRides,
                "one ride: 2 more rides, 13% more battery (11 to count + 1 uncounted per ride): " + describe(one));
        // Three rides of 5 points (4 counted each), 4.5 km: battery alone, 8 to count, which at 4 a ride is 2 more rides,
        // each losing one: 10%.
        List<LearnedRangeEstimate.Evidence> small = new ArrayList<>();
        for (int i = 0; i < 3; i++) small.add(energy("B", 5, 60, 1.5, 600, NOW - i * DAY));
        RangeLearning.Gap battery = gap("B", small);
        check(battery.line == RangeLearning.Line.BATTERY && battery.rides == 0 && battery.batteryPoints == 10, "three short rides: battery only, 10%: " + describe(battery));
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

    /**
     * The owner-visible case (council round 1, F04): one 10% ride, and the sheet's promise. Rides that use what it says
     * finish learning; the review's 6% + 5% fall short of the promise (11% < 13%), so asking again is honest, and the
     * new ask is again enough.
     */
    private static void promise() throws Exception {
        LearnedRangeEstimate.Evidence first = energy("P", 10, 60, 1.25, 600, NOW - 2 * DAY);
        RangeLearning.Gap after1 = gap("P", Collections.singletonList(first));
        check(after1.line == RangeLearning.Line.RIDES_AND_BATTERY && after1.rides == 2 && after1.batteryPoints == 13, "one 10% ride: 2 rides, 13%: " + describe(after1));
        // Doing what it says: 13% over the 2 rides (7% + 6%), 1 km each: ready, so the "?" goes.
        LearnedRangeEstimate.Result kept = LearnedRangeEstimate.calculate("P",
                Arrays.asList(first, energy("P", 7, 50, 1, 600, NOW - DAY), energy("P", 6, 40, 1, 600, NOW)), NOW);
        check(kept.model == LearnedRangeEstimate.Model.ENERGY && kept.gaugePoints == 20 && LiveRangeEstimator.Prior.of(kept).energy(),
                "7% + 6% (the 13% promised): the energy model is ready: " + kept.gaugePoints);
        check(RangeLearning.gap(RangeLearning.Progress.of(kept)).line == RangeLearning.Line.NONE, "the promise kept: nothing short");
        // The review's rides, 6% + 5% (11%, less than the 13% promised): 18 counted, not ready yet.
        LearnedRangeEstimate.Evidence six = energy("P", 6, 50, 1, 600, NOW - DAY);
        LearnedRangeEstimate.Evidence five = energy("P", 5, 40, 1, 600, NOW);
        LearnedRangeEstimate.Result fell = LearnedRangeEstimate.calculate("P", Arrays.asList(first, six, five), NOW);
        check(fell.gaugePoints == 18 && !LiveRangeEstimator.Prior.of(fell).energy(), "6% + 5%: 18 counted, still learning: " + fell.gaugePoints);
        check(6 + 5 < after1.batteryPoints, "6% + 5% used less than the sheet asked for");
        RangeLearning.Gap after3 = RangeLearning.gap(RangeLearning.Progress.of(fell));
        check(after3.line == RangeLearning.Line.BATTERY && after3.rides == 0 && after3.batteryPoints == 3, "then: battery alone, 3% (2 to count + 1): " + describe(after3));
        // And that ask is enough as well: one 3% ride counts 2, so 20.
        LearnedRangeEstimate.Result last = LearnedRangeEstimate.calculate("P", Arrays.asList(first, six, five, energy("P", 3, 30, .5, 600, NOW - 3600000L)), NOW);
        check(last.gaugePoints == 20 && LiveRangeEstimator.Prior.of(last).energy(), "the 3% asked for: ready: " + last.gaugePoints);
    }

    /**
     * Council 2.0.8 P3 (round 2, F3): with the rides already enough, battery alone is short, and the rest of the battery
     * takes several rides, each losing its first point. The rides are estimated from the rider's own average ride, so
     * rides like theirs that use what the sheet says finish learning. The review's case: three 4% rides (3 counted each).
     */
    private static void batteryAlone() throws Exception {
        List<LearnedRangeEstimate.Evidence> three = new ArrayList<>();
        for (int i = 0; i < 3; i++) three.add(energy("Q", 4, 60, 1.5, 600, NOW - (10 + i) * DAY));
        LearnedRangeEstimate.Result before = LearnedRangeEstimate.calculate("Q", three, NOW);
        check(before.energyRides == 3 && before.gaugePoints == 9, "fixture: three 4% rides count 9: " + before.gaugePoints);
        RangeLearning.Gap ask = RangeLearning.gap(RangeLearning.Progress.of(before));
        // 11 to count at 3 a ride is 4 rides: 11 + 4 = 15% (it said 12% before, and 12% of such rides counted only 9).
        check(ask.line == RangeLearning.Line.BATTERY && ask.rides == 0 && ask.batteryPoints == 15, "three 4% rides: about 15%: " + describe(ask));
        // Four more 4% rides (the 15% asked for, give or take a ride's rounding): ready.
        List<LearnedRangeEstimate.Evidence> kept = new ArrayList<>(three);
        for (int i = 0; i < 4; i++) kept.add(energy("Q", 4, 50, 1.5, 600, NOW - (1 + i) * DAY));
        LearnedRangeEstimate.Result done = LearnedRangeEstimate.calculate("Q", kept, NOW);
        check(done.gaugePoints >= 20 && LiveRangeEstimator.Prior.of(done).energy(), "four more rides like theirs (16%): ready: " + done.gaugePoints);
        check(RangeLearning.gap(RangeLearning.Progress.of(done)).line == RangeLearning.Line.NONE, "the battery-alone promise kept: nothing short");
        // The old ask, 12%, as three more such rides: 18 counted, still short; the sheet's ask was more than that.
        List<LearnedRangeEstimate.Evidence> shortOf = new ArrayList<>(three);
        for (int i = 0; i < 3; i++) shortOf.add(energy("Q", 4, 50, 1.5, 600, NOW - (1 + i) * DAY));
        LearnedRangeEstimate.Result fell = LearnedRangeEstimate.calculate("Q", shortOf, NOW);
        check(fell.gaugePoints == 18 && 3 * 4 < ask.batteryPoints, "three more 4% rides (12%) use less than asked, 18 counted: " + fell.gaugePoints);
        // Never less than one ride, and a history of tiny rides (under one counted point each) is taken as 1 a ride.
        check(RangeLearning.ridesFor(1, new RangeLearning.Progress(true, 3, 19, 4, 0)) == 1, "one point short: one ride");
        check(RangeLearning.ridesFor(5, new RangeLearning.Progress(true, 3, 60, 4, 0)) == 1, "big rides: still one ride, never none");
        check(RangeLearning.ridesFor(17, new RangeLearning.Progress(true, 3, 3, 4, 0)) == 17, "1 counted a ride: 17 rides for 17");
        check(RangeLearning.ridesFor(20, new RangeLearning.Progress(true, 4, 0, 4, 0)) == 20, "no counted points yet: taken as 1 a ride, never endless");
        check(RangeLearning.ridesFor(0, new RangeLearning.Progress(true, 3, 25, 4, 0)) == 0, "nothing to count: no rides");
    }

    /**
     * Council 2.0.8 P3 (round 1, F3): Volt's distance model is ready, and one ride journal can't be read. The ride that
     * couldn't be read might have counted, so the sheet shows its body without a count, never an exact countdown.
     */
    private static void unreadableBeside() throws Exception {
        List<LearnedRangeEstimate.Evidence> rides = new ArrayList<>();
        for (int i = 0; i < 3; i++) rides.add(distanceOnly("U", 20, 3, NOW - (2 + i) * DAY));
        rides.add(energy("U", 10, 60, 1.25, 600, NOW));
        LearnedRangeEstimate.Result clean = LearnedRangeEstimate.calculate("U", rides, NOW, 0);
        check(clean.status == LearnedRangeEstimate.Status.READY && clean.model == LearnedRangeEstimate.Model.DISTANCE
                && RangeLearning.gap(RangeLearning.Progress.of(clean)).line == RangeLearning.Line.RIDES_AND_BATTERY,
                "fixture: a ready distance model and a ride with power: a countdown when every journal reads");
        LearnedRangeEstimate.Result beside = LearnedRangeEstimate.calculate("U", rides, NOW, 1);
        check(beside.status == LearnedRangeEstimate.Status.READY && beside.unreadableRides == 1, "fixture: still READY beside the unreadable journal");
        RangeLearning.Progress p = RangeLearning.Progress.of(beside);
        check(!p.readable && RangeLearning.gap(p).line == RangeLearning.Line.NONE, "an unreadable journal: no exact countdown");
        check(p.powerEvidence() && RangeLearning.why(RidingLayout.RANGE_AT_PACE, false, p, false, false) == RangeLearning.Why.LEARNING,
                "still the learning sheet, with its body and no count");
        // Through the store: a journal that can't be read, beside the readable ones.
        File dir = Files.createTempDirectory("volt-range-learning-unreadable-").toFile(); directories.add(dir);
        RideStore store = new RideStore(dir);
        record(store, "V", 10, 60, 1.25, 600, NOW);
        File journal = null;
        for (File f : dir.listFiles()) if (f.isFile() && f.length() > 0 && (journal == null || f.getName().compareTo(journal.getName()) < 0)) journal = f;
        check(journal != null, "fixture: a journal on disk");
        // A copy cut off halfway (its stop never written): this scooter's, recent, and not a ride that can be read.
        byte[] whole = Files.readAllBytes(journal.toPath());
        Files.write(new File(dir, "00000000-0000-0000-0000-000000000000.csv").toPath(), Arrays.copyOf(whole, whole.length / 2));
        LearnedRangeEstimate.Result stored = store.learnedRange("V", NOW);
        check(stored.unreadableRides >= 1 && !RangeLearning.Progress.of(stored).readable, "from the store: no countdown beside an unreadable journal: " + stored.unreadableRides);
    }

    /** The PR's decision table, row by row: which line shows, with which figures. */
    private static void decisions() {
        // rides counted, points counted, km → line, rides, battery %, km
        row(1, 9, 1.25, RangeLearning.Line.RIDES_AND_BATTERY, 2, 13, 0);     // rides and battery short: 11 + 2
        row(0, 0, 0, RangeLearning.Line.RIDES_AND_BATTERY, 3, 23, 0);        // a new scooter: 20 + 3
        row(2, 19, 4, RangeLearning.Line.RIDES_AND_BATTERY, 1, 2, 0);        // one point and one ride short: 1 + 1
        row(2, 25, 5, RangeLearning.Line.RIDES, 1, 0, 0);                    // rides alone: battery already counted
        row(3, 12, 4.5, RangeLearning.Line.BATTERY, 0, 10, 0);               // battery alone: 8 at 4 a ride, 2 rides: 8 + 2
        row(3, 3, 4.5, RangeLearning.Line.BATTERY, 0, 34, 0);                // tiny rides, 1 a ride: 17 + 17
        row(3, 18, 4.5, RangeLearning.Line.BATTERY, 0, 3, 0);                // 6 a ride, 2 to count: 2 + 1
        row(4, 19, 6, RangeLearning.Line.BATTERY, 0, 2, 0);                  // one point short: 1 + 1
        row(3, 30, 2.4, RangeLearning.Line.DISTANCE, 0, 0, .6);              // distance the one gap left
        row(3, 20, 3, RangeLearning.Line.NONE, 0, 0, 0);                     // nothing short
    }

    private static void row(int rides, int points, double km, RangeLearning.Line line, int moreRides, int battery, double moreKm) {
        RangeLearning.Gap g = RangeLearning.gap(new RangeLearning.Progress(true, rides, points, km, 0));
        check(g.line == line && g.rides == moreRides && g.batteryPoints == battery && Math.abs(g.km - moreKm) < 1e-9,
                rides + " rides, " + points + " points, " + km + " km: " + describe(g));
    }

    /**
     * Round 1, F01: RideStore.learnedRange skips journals past the 90 days unread, so the estimate's own count was always
     * 0 and the 90-day line never showed. The store now counts this scooter's skipped journals (never another scooter's),
     * and the estimate still uses only the recent ride.
     */
    private static void stored() throws Exception {
        File dir = Files.createTempDirectory("volt-range-learning-store-").toFile(); directories.add(dir);
        RideStore store = new RideStore(dir);
        for (int i = 0; i < 3; i++) record(store, "S", 20, 60, 2.5, 600, NOW - (91 + i) * DAY);
        record(store, "other", 20, 60, 2.5, 600, NOW - 95 * DAY);
        record(store, "S", 10, 60, 1.25, 600, NOW);
        LearnedRangeEstimate.Result r = store.learnedRange("S", NOW);
        check(r.olderRides == 3, "this scooter's 3 aged-out journals are counted, not the other scooter's: " + r.olderRides);
        check(r.energyRides == 1 && r.gaugePoints == 9 && r.status != LearnedRangeEstimate.Status.READY, "the estimate uses the recent ride only");
        RangeLearning.Gap g = RangeLearning.gap(RangeLearning.Progress.of(r));
        check(g.olderRides && g.line == RangeLearning.Line.RIDES_AND_BATTERY && g.rides == 2 && g.batteryPoints == 13, "the 90-day line shows with the countdown: " + describe(g));
        File fresh = Files.createTempDirectory("volt-range-learning-store-").toFile(); directories.add(fresh);
        RideStore recent = new RideStore(fresh);
        record(recent, "S", 10, 60, 1.25, 600, NOW);
        check(recent.learnedRange("S", NOW).olderRides == 0, "no aged rides: no 90-day line");
    }

    /** Rings until the first tap, only while stopped and with animations on; the tap opens only while stopped. */
    private static void rings() {
        RangeLearning.Why learning = RangeLearning.Why.LEARNING;
        check(RangeLearning.rings(learning, false, true, true, true), "first time, stopped, motion on, on screen: rings");
        check(!RangeLearning.rings(learning, true, true, true, true), "after the first tap: still");
        check(!RangeLearning.rings(learning, false, false, true, true), "moving: no rings");
        check(!RangeLearning.rings(learning, false, true, false, true), "Reduce motion: no rings");
        check(RangeLearning.rings(RangeLearning.Why.NO_POWER, false, true, true, true), "the no-power ? rings too until opened");
        check(!RangeLearning.rings(RangeLearning.Why.NONE, false, true, true, true), "no ?: no rings");
        // Round 1, F09: Volt paused or stopped (another app in front, a recording keeping it alive): the animator stops,
        // and the same rule starts it again on return while the rings are still owed.
        check(!RangeLearning.rings(learning, false, true, true, false), "off screen: no rings, the animator stops");
        check(RangeLearning.rings(learning, false, true, true, true), "back on screen, not yet tapped: rings again");
        check(!RangeLearning.rings(learning, true, true, true, true), "back on screen after the first tap: still");
        check(RangeLearning.opens(learning, true, null) && !RangeLearning.opens(learning, false, null), "the tap opens the sheet only while stopped");
        check(RangeLearning.opens(learning, true, 0.0), "later taps open it as well");
        check(!RangeLearning.opens(RangeLearning.Why.NONE, true, 0.0), "no ?: a tap does nothing");
        // Round 1, F10: the stopped controls' 2 s hold can still read stopped just after setting off; the live speed at
        // the sheet's close speed or above must not open it (the next refresh would close it at once).
        double close = RidingFrames.MENU_CLOSE_KMH;
        check(!RangeLearning.opens(learning, true, close), "at the close speed, inside the 2 s hold: no sheet");
        check(!RangeLearning.opens(learning, true, close + 10), "well past it, inside the 2 s hold: no sheet");
        check(RangeLearning.opens(learning, true, close - .01), "just under the close speed while the controls show: opens");
        check(RangeLearning.opens(learning, true, null), "disconnected (no live speed) while stopped: opens, as the tune menu's rule");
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
        check(!session.powerSeen() && !session.powerMissing(0), "nothing seen before a reading");
        for (long t = 1000; t <= 5000; t += 1000) {
            sim.tick(telemetry, t);
            List<Telemetry.Metric> unpowered = new ArrayList<>();
            for (Telemetry.Metric m : telemetry.metrics()) if (!RidingValues.POWER_KEY.equals(m.key)) unpowered.add(m);
            session.feed(unpowered, t, false, "km", true);
        }
        check(!session.powerSeen() && session.powerMissing(5000 + 6000), "battery without power readings, for the window");
        for (long t = 6000; t <= 8000; t += 1000) { sim.tick(telemetry, t); session.feed(telemetry.metrics(), t, false, "km", true); }
        check(session.powerSeen(), "a power reading is noted");
    }

    /**
     * Council 2.0.8 P3: a battery reading can land a second or more before the first power reading on a scooter that has
     * them. "No power readings" waits for a window of battery readings without power (5 s, or three electrical intervals
     * when slower), never the first battery reading.
     */
    private static void noPowerWindow() {
        ScooterSimulation sim = new ScooterSimulation();
        sim.setScript(ScooterSimulation.RIDING);
        Telemetry telemetry = new Telemetry();
        long wait = RangeLearning.noPowerWaitMs(RidingValues.RECORDING_ELECTRICAL_MS);
        check(wait == 6000 && RangeLearning.noPowerWaitMs(500) == RangeLearning.NO_POWER_WAIT_MS && RangeLearning.noPowerWaitMs(10000) == 30000,
                "the window: 5 s, or three electrical intervals when slower: " + wait);
        // A scooter with power: battery first, power a second later. Never "no power".
        RidingSession powered = new RidingSession("p1", new RidingValues.PowerScale(), 0);
        sim.tick(telemetry, 1000);
        powered.feed(without(telemetry.metrics(), RidingValues.POWER_KEY), 1000, false, "km", true);
        RangeLearning.Progress none = new RangeLearning.Progress(true, 0, 0, 0, 0);
        check(!powered.powerMissing(1000) && RangeLearning.why(RidingLayout.RANGE_AT_PACE, false, none, powered.powerSeen(), powered.powerMissing(1000))
                == RangeLearning.Why.LEARNING, "the first battery reading, no power yet: learning, not 'no power'");
        sim.tick(telemetry, 2000);
        powered.feed(telemetry.metrics(), 2000, false, "km", true);
        check(powered.powerSeen() && !powered.powerMissing(60000), "power a second later: never 'no power'");
        // A scooter without power: learning until the window has passed since the first battery reading, then no power.
        RidingSession unpowered = new RidingSession("p1", new RidingValues.PowerScale(), 0);
        for (long t = 1000; t <= 10000; t += 1000) {
            sim.tick(telemetry, t);
            unpowered.feed(without(telemetry.metrics(), RidingValues.POWER_KEY), t, false, "km", true);
            boolean due = t - 1000 >= wait;
            check(unpowered.powerMissing(t) == due, "no power at " + t + " ms: " + (due ? "no power" : "still waiting"));
            check(RangeLearning.why(RidingLayout.RANGE_AT_PACE, false, none, unpowered.powerSeen(), unpowered.powerMissing(t))
                    == (due ? RangeLearning.Why.NO_POWER : RangeLearning.Why.LEARNING), "the sheet's reason at " + t + " ms");
        }
        // The electrical report polled every 5 s (the telemetry refresh setting): the window is 15 s.
        RidingSession slow = new RidingSession("p1", new RidingValues.PowerScale(), 0);
        slow.values.setNominalIntervals(1000, 5000);
        sim.tick(telemetry, 1000);
        slow.feed(without(telemetry.metrics(), RidingValues.POWER_KEY), 1000, false, "km", true);
        check(!slow.powerMissing(1000 + 14999) && slow.powerMissing(1000 + 15000), "a 5 s electrical report: 15 s before 'no power'");
    }

    private static List<Telemetry.Metric> without(List<Telemetry.Metric> metrics, String key) {
        List<Telemetry.Metric> out = new ArrayList<>();
        for (Telemetry.Metric m : metrics) if (!key.equals(m.key)) out.add(m);
        return out;
    }

    /**
     * Council 2.0.8 P3: a ride recorded and stopped from riding mode's own Record control moves the ride history's
     * revision; riding mode asks again and the counts follow, for this open session only.
     */
    private static void relearn() throws Exception {
        LearnedRangeEstimate.Evidence first = energy("R", 10, 60, 1.25, 600, NOW - DAY);
        LearnedRangeEstimate.Result one = LearnedRangeEstimate.calculate("R", Collections.singletonList(first), NOW);
        RidingSession session = new RidingSession("R", new RidingValues.PowerScale(), 0);
        check(!session.relearnDue(7), "the first look only notes the revision (the opening request is on its way)");
        session.relearned(one);
        check(session.learning() == null, "before the opening answer: a relearned answer waits for it");
        learned(session, one, () -> "R");
        check(RangeLearning.gap(session.learning()).rides == 2, "opening answer: 2 more rides");
        check(!session.relearnDue(7), "nothing changed: no new request");
        // A ride recorded and stopped in riding mode: the revision moves, the counts follow.
        check(session.relearnDue(8), "the history changed (a recording stopped): ask again");
        check(!session.relearnDue(8), "asked once per change");
        LearnedRangeEstimate.Result two = LearnedRangeEstimate.calculate("R", Arrays.asList(first, energy("R", 10, 50, 1.25, 600, NOW)), NOW);
        session.relearned(two);
        RangeLearning.Gap g = RangeLearning.gap(session.learning());
        check(g.line == RangeLearning.Line.RIDES_AND_BATTERY && g.rides == 1 && g.batteryPoints == 3, "after the ride: 1 more ride, 2 to count + 1: " + describe(g));
        check(!session.paceModel(), "still learning: no live model yet");
        // Another scooter's answer never lands here.
        session.relearned(LearnedRangeEstimate.unavailable("other", "x"));
        check(RangeLearning.gap(session.learning()).rides == 1, "another scooter's answer: ignored");
        // The ride that finishes learning: the counts clear and the live energy model starts at once.
        LearnedRangeEstimate.Result ready = LearnedRangeEstimate.calculate("R",
                Arrays.asList(first, energy("R", 10, 50, 1.25, 600, NOW), energy("R", 10, 40, 1.25, 600, NOW - 3600000L)), NOW);
        check(session.relearnDue(9), "another stop");
        session.relearned(ready);
        check(RangeLearning.gap(session.learning()).line == RangeLearning.Line.NONE && session.paceModel(), "learned: no countdown, and Range at this pace runs");
        // Closed: a late answer is dropped, and no new request.
        RidingSession closed = new RidingSession("R", new RidingValues.PowerScale(), 0);
        learned(closed, one, () -> "R");
        closed.relearnDue(1);
        closed.close();
        check(!closed.relearnDue(2), "closed: no new request");
        closed.relearned(two);
        check(RangeLearning.gap(closed.learning()).rides == 2, "closed: a late answer is dropped");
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
        RideStore store = new RideStore(dir);
        String id = record(store, profile, drop, soc0, km, watts, end);
        return LearnedRangeEstimate.inspect(store.get(id), store.fullTrend(id));
    }

    /** Records the energy fixture's ride into a store (several rides can share one), and returns its id. */
    private static String record(RideStore store, String profile, double drop, double soc0, double km, double watts, long end) throws Exception {
        int seconds = 600; long start = end - seconds * 1000L;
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
        return id;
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
