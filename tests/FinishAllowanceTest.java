package com.jjricks.volt;

import java.nio.file.Files;
import java.util.ArrayList;
import java.util.List;

/**
 * finish-v13 (FinishAllowance, ChargingEstimate.withFinishAllowance): the slow finish of a charge on a model with no
 * finish model of its own. Every charge here is synthesized from the shape FinishAllowance describes (a GT3 Max on its
 * standard charger: a steady 1.27 A, 5.6 minutes a percent below 90%, 3 minutes a percent from 90% to 96%, the percent
 * holding at 96% for 30 minutes at full current and then an exponential fade to 45% of it, and 97% to 100% in half a
 * minute each); round numbers, never a recording. Each estimate is wired as ScooterService.computedChargingEstimate
 * wires it (ChargeProgressTracker, ChargeCurrentAverage, calculate, forScooter, withUsableCapacity, then the finish).
 */
public final class FinishAllowanceTest {
    private static int checks;
    private static final long WALL = 1_800_000_000_000L, MONO = 1_000_000L, STEP = 10_000L;
    private static final double RATED = 12.75, AMPS = 1.27, TAU = 28 / Math.log(2);
    private static final String PROFILE = "synthetic";
    private static void check(boolean condition, String message) { checks++; if (!condition) throw new AssertionError(message); }

    /** One synthesized reading: ms from the charge's start, percent, volts, amps (positive), battery temperature. */
    static final class Reading {
        final long t; final double soc, volts, amps, tempC;
        Reading(long t, double soc, double volts, double amps, double tempC) { this.t = t; this.soc = soc; this.volts = volts; this.amps = amps; this.tempC = tempC; }
    }

    /**
     * A GT3-Max-shaped stock charge from start% at full current amps (the stock charger's 1.27 A, or less for a cold
     * battery), to 100% when complete, else stopping stopMinutesInHold into the hold at 96%. Times scale with the
     * current; the fade's shape does not.
     */
    static List<Reading> charge(int start, double amps, boolean complete, double stopMinutesInHold, double tempC) {
        List<Reading> out = new ArrayList<>();
        double scale = AMPS / amps;
        long t = 0;
        for (int level = start; level < 96; level++) {
            double minutes = (level < 90 ? 5.6 : 3) * scale;
            for (long at = 0; at < minutes * 60000; at += STEP, t += STEP) out.add(new Reading(t, level, volts(level, 0), amps, tempC));
        }
        double cc = 30 * scale, end = cc + TAU * Math.log(1 / .45);
        for (double m = 0; m < end && (complete || m < stopMinutesInHold); m += STEP / 60000d, t += STEP) {
            double a = m < cc ? amps : amps * Math.exp(-(m - cc) / TAU);
            out.add(new Reading(t, 96, volts(96, m / end), a, tempC));
        }
        if (!complete) return out;
        for (int level = 97; level <= 100; level++)
            for (long at = 0; at < (level == 100 ? STEP : 30_000); at += STEP, t += STEP) out.add(new Reading(t, level, 53.9, amps * .45, tempC));
        return out;
    }
    private static double volts(int level, double holdShare) { return level < 96 ? 46 + 7 * level / 100.0 : 52.72 + 1.18 * holdShare; }
    /** Minutes from reading i to the first reading at 100%. */
    private static double actual(List<Reading> charge, int i) {
        for (Reading r : charge) if (r.soc >= 100) return (r.t - charge.get(i).t) / 60000d;
        throw new AssertionError("Not a complete charge");
    }
    private static int first(List<Reading> charge, double soc) {
        for (int i = 0; i < charge.size(); i++) if (charge.get(i).soc >= soc) return i;
        throw new AssertionError("Never reaches " + soc);
    }
    private static int at(List<Reading> charge, double minutes) {
        for (int i = 0; i < charge.size(); i++) if (charge.get(i).t >= minutes * 60000) return i;
        return charge.size() - 1;
    }

    /** A charge's estimates, reading by reading, as the service makes them. */
    static final class Run {
        final ChargeProgressTracker progress = new ChargeProgressTracker();
        final ChargeCurrentAverage average = new ChargeCurrentAverage();
        final int product; final ChargeSessionStore.Charger charger; final ChargeSessionStore.Curve curve; final Double limit;
        final boolean finish;
        Run(int product, ChargeSessionStore.Charger charger, ChargeSessionStore.Curve curve, Double limit, boolean finish) {
            this.product = product; this.charger = charger; this.curve = curve; this.limit = limit; this.finish = finish;
        }
        /** Every reading's result; plugged: the charger was seen plugged in (a not-charging reading just before). */
        List<ChargingEstimate.Result> all(List<Reading> charge, boolean plugged) {
            List<ChargingEstimate.Result> out = new ArrayList<>();
            if (plugged) progress.observe(PROFILE, false, null, null, MONO - 1000);
            for (Reading r : charge) out.add(step(r));
            return out;
        }
        ChargingEstimate.Result step(Reading r) {
            long mono = MONO + r.t, wall = WALL + r.t;
            progress.observe(PROFILE, true, r.soc, -r.amps, mono);
            average.observe(PROFILE, true, -r.amps, mono);
            ChargingEstimate.Value soc = live(r.soc, wall), rated = live(RATED, wall);
            ChargingEstimate.Value current = average.steady(PROFILE, live(-r.amps, wall), mono);
            ChargingEstimate.Result base = ChargingEstimate.calculate(live(1, wall), live(r.volts, wall), current, soc, rated,
                    limit == null ? new ChargingEstimate.Value(null, false, 0) : live(limit, wall));
            ChargingEstimate.Result shown = ChargingEstimate.forScooter(base, soc, rated, -1, charger, curve, new ChargeReferenceGate(),
                    PROFILE + ":serial", wall, mono, progress.progress(PROFILE, mono), null, ChargeSlowdown.State.NONE);
            ChargingEstimate.Result usable = ChargingEstimate.withUsableCapacity(shown, base, soc, rated, null);
            return finish ? ChargingEstimate.withFinishAllowance(usable, base, soc, rated, product, charger, progress.progress(PROFILE, mono)) : usable;
        }
    }
    private static ChargingEstimate.Value live(double n, long t) { return new ChargingEstimate.Value(n, true, t); }

    public static void main(String[] args) throws Exception {
        shapes();
        gt3StockFromEachLevel();
        holdCountsDown();
        unknownModel();
        fastCharger();
        coldBattery();
        restartMidFade();
        limits();
        ut5Unchanged();
        firstCompleteCharge();
        version();
        System.out.println("FinishAllowance: " + checks + " checks passed");
    }

    /** Which finish applies: the seed only for the GT3 Max off the high-speed charger at its own current; never the UT5 MAX. */
    static void shapes() {
        check(FinishAllowance.shape(2538, ChargeSessionStore.Charger.STOCK, 15.3, 2) == null, "The UT5 MAX has its own finish");
        check(FinishAllowance.shape(2538, ChargeSessionStore.Charger.HIGH_SPEED, 15.3, 10) == null, "The UT5 MAX's fast charger has its own finish");
        check(FinishAllowance.shape(24182, ChargeSessionStore.Charger.STOCK, RATED, 1.27) == FinishAllowance.GT3_MAX_STOCK, "GT3 Max stock: the seed");
        check(FinishAllowance.shape(24182, null, RATED, 1.3) == FinishAllowance.GT3_MAX_STOCK, "GT3 Max, charger not known, at the stock current: the seed");
        check(!FinishAllowance.shape(24182, ChargeSessionStore.Charger.HIGH_SPEED, RATED, 1.27).seed, "GT3 Max high-speed: generic");
        check(!FinishAllowance.shape(24182, ChargeSessionStore.Charger.STOCK, RATED, 1.27 * 1.3).seed, "GT3 Max at a current the seed never saw: generic");
        check(!FinishAllowance.shape(0, ChargeSessionStore.Charger.STOCK, RATED, 1.27).seed, "An unknown model: generic");
        check(FinishAllowance.shape(0, ChargeSessionStore.Charger.STOCK, 0, 1.27) == null, "No rated capacity, no finish");
        double cc = FinishAllowance.GT3_MAX_STOCK.ccAhFrom / 1.27 * 60;
        near(cc + 28, FinishAllowance.minutes(FinishAllowance.GT3_MAX_STOCK, 90, 1.27, 1.27, Double.NaN), .01, "The seed's finish from 90%");
        near(28, FinishAllowance.minutes(FinishAllowance.GT3_MAX_STOCK, 96, 1.27, 1.27, 600), .01, "A long hold at full current keeps the whole fade");
        near(FinishAllowance.LAST_MINUTE, FinishAllowance.minutes(FinishAllowance.GT3_MAX_STOCK, 97, .5, 1.27, 0), 1e-9, "The fade's end shows its last minute");
        check(FinishAllowance.minutes(FinishAllowance.GT3_MAX_STOCK, 100, .5, 1.27, 0) == 0, "Nothing left at 100%");
    }
    private static void near(double expected, Double actual, double tolerance, String message) {
        check(actual != null && Math.abs(expected - actual) <= tolerance, message + ": expected " + expected + ", got " + actual);
    }

    /**
     * A GT3 Max stock charge from 40, 60, 80 and 90%: at 80, 90 and 95% and in the hold at 96%, the estimate is within
     * 6 minutes or 6% of what was left (the same charge without the pass was 15 to 40 minutes short: failing first).
     */
    static void gt3StockFromEachLevel() {
        for (int start : new int[]{40, 60, 80, 90}) {
            List<Reading> charge = charge(start, AMPS, true, 0, 22);
            List<ChargingEstimate.Result> after = new Run(24182, ChargeSessionStore.Charger.STOCK, null, null, true).all(charge, true);
            List<ChargingEstimate.Result> before = new Run(24182, ChargeSessionStore.Charger.STOCK, null, null, false).all(charge, true);
            for (double level : new double[]{81, 90, 95}) {
                if (level < start + 1) continue;
                int i = first(charge, level);
                double left = actual(charge, i), shown = after.get(i).remainingMinutesToFull;
                check(Math.abs(shown - left) <= Math.max(6, left * .06), "From " + start + "% at " + level + "%: shows " + shown + " for " + left);
                check(after.get(i).planningMinutesToFull != null && Math.abs(after.get(i).planningMinutesToFull - left) <= Math.max(6, left * .06),
                        "From " + start + "% at " + level + "%: Charge done by plans " + after.get(i).planningMinutesToFull + " for " + left);
                if (level >= 90) check(left - before.get(i).remainingMinutesToFull >= 15,
                        "The current rate alone was short at " + level + "% (failing first): " + before.get(i).remainingMinutesToFull + " for " + left);
                check(!after.get(i).learnedToFull && !after.get(i).referenceToFull, "The finish is no bundled reference or past charge");
                check(after.get(i).status.contains("this model's slow finish"), "The status names the finish: " + after.get(i).status);
            }
            int hold = first(charge, 96);
            for (double extra : new double[]{0, 15, 30, 40, 50}) {
                int i = at(charge, charge.get(hold).t / 60000d + extra);
                double left = actual(charge, i), shown = after.get(i).remainingMinutesToFull;
                check(Math.abs(shown - left) <= Math.max(6, left * .1), "From " + start + "%, " + extra + " min into the hold at 96%: shows " + shown + " for " + left);
            }
        }
    }

    /**
     * The % runs ahead, then holds: from 96% on, the time never grows as the current fades (the current rate alone grew
     * by half again over the same readings: failing first).
     */
    static void holdCountsDown() {
        List<Reading> charge = charge(60, AMPS, true, 0, 22);
        List<ChargingEstimate.Result> after = new Run(24182, ChargeSessionStore.Charger.STOCK, null, null, true).all(charge, true);
        List<ChargingEstimate.Result> before = new Run(24182, ChargeSessionStore.Charger.STOCK, null, null, false).all(charge, true);
        int hold = first(charge, 96), done = first(charge, 97);
        double last = Double.POSITIVE_INFINITY, beforeLow = Double.POSITIVE_INFINITY, beforeHigh = 0;
        for (int i = hold; i < done; i++) {
            double shown = after.get(i).remainingMinutesToFull;
            check(shown <= last + 1e-9, "The time rose in the hold at " + i + ": " + shown + " after " + last);
            last = shown;
            beforeLow = Math.min(beforeLow, before.get(i).remainingMinutesToFull);
            beforeHigh = Math.max(beforeHigh, before.get(i).remainingMinutesToFull);
        }
        check(beforeHigh > beforeLow * 1.5, "The current rate alone grew as the current faded (failing first): " + beforeLow + " to " + beforeHigh);
        check(after.get(done).remainingMinutesToFull <= 2, "After the fade the last percents show a minute or so: " + after.get(done).remainingMinutesToFull);
    }

    /** An unknown model with no learning: the generic finish errs long, never short, and still counts down in the hold. */
    static void unknownModel() {
        List<Reading> charge = charge(40, AMPS, true, 0, 22);
        List<ChargingEstimate.Result> after = new Run(0, ChargeSessionStore.Charger.STOCK, null, null, true).all(charge, true);
        for (double level : new double[]{50, 81, 90, 95, 96}) {
            int i = first(charge, level);
            double left = actual(charge, i), shown = after.get(i).remainingMinutesToFull;
            check(shown >= left - 2 && shown <= left * 1.35 + 10, "Generic at " + level + "%: " + shown + " for " + left);
            check(after.get(i).status.contains("no charge of this scooter has shown yet"), "Generic status: " + after.get(i).status);
        }
        int hold = first(charge, 96), done = first(charge, 97);
        double last = Double.POSITIVE_INFINITY;
        for (int i = hold; i < done; i++) { check(after.get(i).remainingMinutesToFull <= last + 1e-9, "Generic rose in the hold"); last = after.get(i).remainingMinutesToFull; }
        ChargingEstimate.Result none = new Run(0, null, null, null, true).all(charge, true).get(first(charge, 90));
        check(none.remainingMinutesToFull > actual(charge, first(charge, 90)) - 2, "No charger chosen yet: the generic finish still applies");
    }

    /**
     * The GT3 Max's fast charger (no recording of one): the seed never applies, so a charge at 3 A gets the generic finish,
     * which scales its constant-current part with the live current and keeps its 40-minute fade. The standard charger
     * chosen but at a current the seed never saw is the same.
     */
    static void fastCharger() {
        List<Reading> fast = charge(40, 3, true, 0, 22);
        for (ChargeSessionStore.Charger charger : new ChargeSessionStore.Charger[]{ChargeSessionStore.Charger.HIGH_SPEED, ChargeSessionStore.Charger.STOCK}) {
            List<ChargingEstimate.Result> after = new Run(24182, charger, null, null, true).all(fast, true);
            ChargingEstimate.Result at90 = after.get(first(fast, 90));
            check(at90.status.contains("no charge of this scooter has shown yet"), charger + " at 3 A: generic, not the seed: " + at90.status);
            double generic = FinishAllowance.minutes(FinishAllowance.generic(RATED), 90, 3, 3, Double.NaN);
            near(generic, at90.remainingMinutesToFull, .5, charger + " at 3 A: the generic finish from 90% at the live current");
        }
    }

    /**
     * A cold battery (the estimator has no temperature rule for this model; the cold shows only as a lower current, here
     * 0.8 A all the way): the seed scales its constant-current part with the charge's own current and never mistakes the
     * low current for the fade. The same charge at 0 C and 45 C gives the same estimates.
     */
    static void coldBattery() {
        List<Reading> cold = charge(60, .8, true, 0, 0), hot = charge(60, .8, true, 0, 45);
        List<ChargingEstimate.Result> a = new Run(24182, ChargeSessionStore.Charger.STOCK, null, null, true).all(cold, true);
        List<ChargingEstimate.Result> b = new Run(24182, ChargeSessionStore.Charger.STOCK, null, null, true).all(hot, true);
        for (int i = 0; i < a.size(); i++) check(a.get(i).remainingMinutesToFull.equals(b.get(i).remainingMinutesToFull), "Temperature changed the estimate at " + i);
        for (double level : new double[]{81, 92, 96}) {
            int i = first(cold, level);
            double left = actual(cold, i), shown = a.get(i).remainingMinutesToFull;
            check(shown >= left - 8 && shown <= left * 1.15 + 6, "Cold at " + level + "%: " + shown + " for " + left);
        }
    }

    /**
     * A restart or a late look: first seen at 96% with the current already fading (no peak of its own, no level entered),
     * the seed reads the fade against its own full current; first seen at 96% at full current, it counts the level as just
     * entered (the longer time). Volt's own reconnect inside a charge keeps the clock (same tracker).
     */
    static void restartMidFade() {
        List<Reading> charge = charge(60, AMPS, true, 0, 22);
        int hold = first(charge, 96);
        int mid = at(charge, charge.get(hold).t / 60000d + 45);
        List<Reading> late = charge.subList(mid, charge.size());
        ChargingEstimate.Result seen = new Run(24182, ChargeSessionStore.Charger.STOCK, null, null, true).all(late, false).get(30);
        double left = actual(charge, mid + 30);
        check(Math.abs(seen.remainingMinutesToFull - left) <= 5, "Seen first mid-fade: " + seen.remainingMinutesToFull + " for " + left);
        List<Reading> entry = charge.subList(hold + 30, charge.size());
        ChargingEstimate.Result full = new Run(24182, ChargeSessionStore.Charger.STOCK, null, null, true).all(entry, false).get(0);
        double fromEntry = actual(charge, hold);
        check(full.remainingMinutesToFull >= actual(charge, hold + 30) && full.remainingMinutesToFull <= fromEntry + 3,
                "Seen first in the hold at full current: counted as just entered, " + full.remainingMinutesToFull);
    }

    /** A limit of 100% is the time to 100%; a lower one keeps its own time, never past the time to 100%. */
    static void limits() {
        List<Reading> charge = charge(60, AMPS, true, 0, 22);
        int i = first(charge, 85);
        ChargingEstimate.Result to100 = new Run(0, ChargeSessionStore.Charger.STOCK, null, 100d, true).all(charge, true).get(i);
        check(to100.remainingMinutesToLimit.equals(to100.remainingMinutesToFull) && to100.planningMinutesToLimit.equals(to100.planningMinutesToFull),
                "A 100% limit is the time to 100%");
        ChargingEstimate.Result to80 = new Run(0, ChargeSessionStore.Charger.STOCK, null, 80d, true).all(charge, true).get(first(charge, 70));
        ChargingEstimate.Result plain = new Run(0, ChargeSessionStore.Charger.STOCK, null, 80d, false).all(charge, true).get(first(charge, 70));
        check(to80.remainingMinutesToLimit.equals(plain.remainingMinutesToLimit), "An 80% limit keeps its own time");
        check(to80.remainingMinutesToFull > plain.remainingMinutesToFull, "Beside it, the time to 100% allows for the finish");
    }

    /** The UT5 MAX on either charger: withFinishAllowance hands back the very estimate it was given, at every level. */
    static void ut5Unchanged() {
        for (ChargeSessionStore.Charger charger : new ChargeSessionStore.Charger[]{ChargeSessionStore.Charger.STOCK, ChargeSessionStore.Charger.HIGH_SPEED, null}) {
            double amps = charger == ChargeSessionStore.Charger.HIGH_SPEED ? 9.5 : 2.0;
            for (int level = 20; level < 100; level += 3) {
                ChargingEstimate.Value soc = live(level, WALL), rated = live(15.3, WALL);
                ChargingEstimate.Result base = ChargingEstimate.calculate(live(1, WALL), live(50 + level / 20.0, WALL), live(-amps, WALL), soc, rated,
                        new ChargingEstimate.Value(null, false, 0));
                ChargingEstimate.Result shown = ChargingEstimate.forScooter(base, soc, rated, 2538, charger, null);
                ChargingEstimate.Result last = ChargingEstimate.withFinishAllowance(shown, base, soc, rated, 2538, charger, null);
                check(last == shown, "UT5 MAX " + charger + " at " + level + "%: changed");
                ChargingEstimate.Result rate = ChargingEstimate.withFinishAllowance(base, base, soc, rated, 2538, charger, null);
                check(rate == base, "UT5 MAX " + charger + " at the current rate at " + level + "%: changed");
            }
        }
    }

    /**
     * The 96% recording that ended when the link was lost (RECOVERY_TIMEOUT) teaches no finish, so the next charge still
     * gets the seed above 90%; after the rider's first complete charge, past charges set the time to 100% and the seed
     * gives way (withFinishAllowance returns the learned estimate as it is).
     */
    static void firstCompleteCharge() throws Exception {
        ChargeSessionStore store = new ChargeSessionStore(Files.createTempDirectory("finish-allowance-test-").toFile());
        record(store, 0, charge(40, AMPS, false, 45, 22), ChargeSessionStore.Stop.RECOVERY_TIMEOUT);
        List<Reading> next = charge(60, AMPS, true, 0, 22);
        ChargeSessionStore.Curve partial = store.snapshot().curves.get(ChargeSessionStore.key(PROFILE, ChargeSessionStore.Charger.STOCK));
        check(partial != null, "The 96% recording teaches per-percent times");
        List<ChargingEstimate.Result> seeded = new Run(24182, ChargeSessionStore.Charger.STOCK, partial, null, true).all(next, true);
        for (double level : new double[]{92, 96}) {
            ChargingEstimate.Result r = seeded.get(first(next, level));
            check(!r.learnedToFull && r.status.contains("this model's slow finish"), "Before a complete charge, the seed at " + level + "%: " + r.status);
        }
        record(store, 1, charge(50, AMPS, true, 0, 22), ChargeSessionStore.Stop.COMPLETE);
        ChargeSessionStore.Curve learned = store.snapshot().curves.get(ChargeSessionStore.key(PROFILE, ChargeSessionStore.Charger.STOCK));
        Run run = new Run(24182, ChargeSessionStore.Charger.STOCK, learned, null, true);
        Run without = new Run(24182, ChargeSessionStore.Charger.STOCK, learned, null, false);
        List<ChargingEstimate.Result> after = run.all(next, true), plain = without.all(next, true);
        for (double level : new double[]{70, 92, 96}) {
            int i = first(next, level);
            ChargingEstimate.Result r = after.get(i);
            check(r.learnedToFull, "After the first complete charge, past charges set the time to 100% at " + level + "%: " + r.status);
            check(r.remainingMinutesToFull.equals(plain.get(i).remainingMinutesToFull) && r.status.equals(plain.get(i).status),
                    "The seed gave way at " + level + "%");
            check(Math.abs(r.remainingMinutesToFull - actual(next, i)) <= Math.max(8, actual(next, i) * .1),
                    "The learned finish at " + level + "%: " + r.remainingMinutesToFull + " for " + actual(next, i));
        }
    }
    private static void record(ChargeSessionStore store, int day, List<Reading> charge, ChargeSessionStore.Stop stop) throws Exception {
        long wall = WALL + day * 86_400_000L;
        store.start(PROFILE, ChargeSessionStore.Charger.STOCK, wall, MONO);
        for (Reading r : charge) {
            long mono = MONO + r.t;
            ChargeSessionStore.Frame frame = new ChargeSessionStore.Frame(wall + r.t, mono, value(1, mono), value(r.soc, mono), value(r.volts, mono),
                    value(-r.amps, mono), value(r.tempC, mono));
            check(r.soc >= 100 ? store.sampleCompletion(frame) : store.sample(frame), "Synthesized sample not saved at " + r.soc + "%");
        }
        store.stop(stop);
    }
    private static ChargeSessionStore.Value value(double v, long mono) { return new ChargeSessionStore.Value(v, mono, 0x72); }

    static void version() {
        check(ChargingEstimate.ESTIMATOR_VERSION.length() <= 64 && ChargingEstimate.ESTIMATOR_VERSION.matches("[A-Za-z0-9_.-]{1,64}"),
                "The version fits every saved sample");
        check(ChargingEstimate.ESTIMATOR_VERSION.startsWith("finish-v13.") && ChargingEstimate.ESTIMATOR_VERSION.endsWith(".plug-v1"),
                "Recorded predictions identify finish-v13 and plug-v1");
    }
}
