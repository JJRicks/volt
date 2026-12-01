package com.jjricks.volt;

import java.nio.file.*;
import java.util.*;

/**
 * "Estimating time left" first (ChargeEstimateHold, ChargingEstimate.estimating): synthesized plug-ins (fast charger
 * soft start, Auto before detection settles, a charger stuck in its soft start, a standard charger read as the fast one,
 * a charge plugged in near full, a charge Volt joins midway, a charger pause, other models), the hold's shown form, and a
 * replay of the public fast-charge-taper-v7 charges. Argument: that data folder.
 */
public final class ChargeEstimateHoldTest {
    private static int checks;
    private static void check(boolean value, String message) { checks++; if (!value) throw new AssertionError(message); }
    private static final long T0 = 80_000_000L, SEC = 1000L, MIN = 60_000L;
    private static final ChargeSessionStore.Charger FAST = ChargeSessionStore.Charger.HIGH_SPEED, STOCK = ChargeSessionStore.Charger.STOCK;
    private static final int UT5 = Ut5MaxStockChargeReference.PRODUCT_ID, GT3 = 24182;
    private static ChargingEstimate.Value live(double value, long t) { return new ChargingEstimate.Value(value, true, t); }

    public static void main(String[] args) throws Exception {
        softStart();
        settleAfterBulk();
        autoDetection();
        hardCap();
        nearFull();
        standardCharger();
        joinedMidway();
        chargerPause();
        chargerSwitched();
        staleReading();
        reportTransitions();
        backgroundSwap();
        scope();
        shownForm();
        replay(Paths.get(args[0]));
        System.out.println("ChargeEstimateHold: " + checks + " checks passed");
    }

    /** A hold that saw the charge begin: a not-charging reading a second before t. */
    private static ChargeEstimateHold plugIn(long t) {
        ChargeEstimateHold hold = new ChargeEstimateHold();
        hold.observe("a", UT5, false, null, null, null, t - SEC);
        return hold;
    }

    /**
     * The fast charger's soft start: about 1.3 A for a minute, where the only time is the current rate (about 300 minutes
     * for a charge that takes about an hour). Held throughout, then the bulk current and one more settling minute.
     */
    private static void softStart() {
        long t = T0;
        ChargingEstimate.Result rate = ChargingEstimate.forScooter(ChargingEstimate.calculate(live(1, t), live(49.1, t), live(-1.28, t),
                live(58, t), live(15.3, t), new ChargingEstimate.Value(null, false, 0)), live(58, t), live(15.3, t), UT5, FAST, null, null, null, t, t, null, null);
        check(rate.remainingMinutesToFull != null && rate.remainingMinutesToFull > 250, "The soft start's time is the current rate, far off: " + rate.remainingMinutesToFull);
        ChargeEstimateHold hold = plugIn(t);
        for (long s = 0; s <= 60; s += 10) {
            hold.observe("a", UT5, true, FAST, 49.1, -1.28, t + s * SEC);
            check(hold.holding("a", t + s * SEC), "Held in the soft start at " + s + " s");
        }
        ChargingEstimate.Result shown = ChargingEstimate.estimating(rate);
        check(shown.remainingMinutesToFull == null && shown.remainingMinutesToLimit == null, "The held form shows no time");
        check("Estimating time left".equals(shown.label), "The held form's state is Estimating time left: " + shown.label);
    }

    private static void settleAfterBulk() {
        long t = T0;
        ChargeEstimateHold hold = plugIn(t);
        hold.observe("a", UT5, true, FAST, 49.1, -1.28, t);
        hold.observe("a", UT5, true, FAST, 50.1, -10.06, t + 90 * SEC);
        check(hold.holding("a", t + 90 * SEC), "The bulk current's first reading is still held (settling)");
        check(hold.holding("a", t + 149 * SEC), "Held for the settling minute");
        check(!hold.holding("a", t + 150 * SEC), "Shown a minute after the bulk current started");
        hold.observe("a", UT5, true, FAST, 50.2, -1.5, t + 160 * SEC);
        check(!hold.holding("a", t + 160 * SEC), "Once shown, a dip below the bulk current doesn't hold it again");
        // Bulk from the first reading: just the settling minute.
        ChargeEstimateHold bulk = plugIn(t);
        bulk.observe("a", UT5, true, FAST, 50.0, -10.09, t);
        check(bulk.holding("a", t + 59 * SEC) && !bulk.holding("a", t + 60 * SEC), "Bulk at plug-in: one settling minute");
    }

    /** Auto: the real ChargerDetection decides the charger; no time until it has, at 10 A from the first reading. */
    private static void autoDetection() {
        long t = T0;
        ChargerDetection detection = new ChargerDetection();
        ChargeEstimateHold hold = plugIn(t);
        long identified = -1;
        for (long s = 0; s <= 120; s += 2) {
            long now = t + s * SEC;
            detection.observe("a", UT5, true, 61d, 49.9, -10.09, now, now);
            ChargeSessionStore.Charger charger = detection.selected("a", now);
            if (charger != null && identified < 0) identified = now;
            hold.observe("a", UT5, true, charger, 49.9, -10.09, now);
            if (identified < 0) check(hold.holding("a", now), "Held before the charger is identified, at " + s + " s");
        }
        check(identified > t, "Detection identified the fast charger");
        check(hold.holding("a", identified + 59 * SEC) && !hold.holding("a", identified + 60 * SEC), "Shown a minute after the charger is identified");
        // The soft start is not evidence for either charger: still unknown and held.
        ChargerDetection soft = new ChargerDetection();
        ChargeEstimateHold softHold = plugIn(t);
        for (long s = 0; s <= 60; s += 2) {
            long now = t + s * SEC;
            soft.observe("a", UT5, true, 58d, 49.1, -1.28, now, now);
            check(soft.selected("a", now) == null, "1.28 A identifies no charger");
            softHold.observe("a", UT5, true, soft.selected("a", now), 49.1, -1.28, now);
            check(softHold.holding("a", now), "Held while the charger is unknown");
        }
    }

    /** A charge that never becomes ready still gets a time at MAX_HOLD_MS. */
    private static void hardCap() {
        long t = T0, cap = ChargeEstimateHold.MAX_HOLD_MS;
        check(cap == 3 * MIN, "The cap is three minutes");
        ChargeEstimateHold stuck = plugIn(t), misread = plugIn(t), unknown = plugIn(t);
        for (long s = 0; s <= 240; s += 10) {
            long now = t + s * SEC;
            stuck.observe("a", UT5, true, FAST, 49.1, -1.28, now);       // a fast charger stuck in its soft start
            misread.observe("a", UT5, true, FAST, 49.5, -2.21, now);     // a standard charger read as the fast one
            unknown.observe("a", UT5, true, null, 50.0, -10.0, now);     // a charger never identified
            boolean before = now - t < cap;
            check(stuck.holding("a", now) == before && misread.holding("a", now) == before && unknown.holding("a", now) == before,
                    "Held only before the cap, at " + s + " s");
        }
        // The cap also ends a settling minute that would run past it.
        ChargeEstimateHold late = plugIn(t);
        late.observe("a", UT5, true, FAST, 49.1, -1.28, t);
        late.observe("a", UT5, true, FAST, 50.1, -10.06, t + 150 * SEC);
        check(late.holding("a", t + 179 * SEC) && !late.holding("a", t + cap), "The cap ends a late settling minute");
        // No reading arrives after plug-in (the link drops): the cap still ends the hold.
        ChargeEstimateHold silent = plugIn(t);
        silent.observe("a", UT5, true, FAST, 49.1, -1.28, t);
        check(silent.holding("a", t + cap - 1) && !silent.holding("a", t + cap + 5 * MIN), "Silence after plug-in: the cap");
    }

    /** Plugged in near full: the fast charger is at its voltage limit below 4 A, and the taper model times it. */
    private static void nearFull() {
        long t = T0;
        check(ChargeEstimateHold.ready(FAST, 54.30, -2.4), "At the voltage limit (54.30 + 0.107 x 2.4 V) the charge is ready below 4 A");
        check(!ChargeEstimateHold.ready(FAST, 52.40, -1.28), "Below the voltage limit 1.28 A is the soft start");
        check(ChargeEstimateHold.ready(FAST, 47.5, -4.0) && !ChargeEstimateHold.ready(FAST, 47.5, -3.99), "The bulk current starts at 4 A");
        check(!ChargeEstimateHold.ready(null, 54.3, -2.4) && !ChargeEstimateHold.ready(FAST, Double.NaN, -10), "Unknown charger or reading");
        ChargeEstimateHold hold = plugIn(t);
        hold.observe("a", UT5, true, FAST, 54.30, -2.4, t);
        check(hold.holding("a", t + 59 * SEC) && !hold.holding("a", t + 60 * SEC), "Near full: only the settling minute");
    }

    private static void standardCharger() {
        long t = T0;
        check(ChargeEstimateHold.ready(STOCK, 47.2, -2.12) && ChargeEstimateHold.ready(STOCK, 47.2, -1.2), "The standard charger's current at plug-in is its bulk");
        ChargeEstimateHold hold = plugIn(t);
        hold.observe("a", UT5, true, STOCK, 47.2, -2.12, t);
        check(hold.holding("a", t + 30 * SEC) && !hold.holding("a", t + 60 * SEC), "Standard charger: the settling minute only");
    }

    /** Volt joins a charge already running (a reconnect, a new process): held only until ready, no settling minute. */
    private static void joinedMidway() {
        long t = T0;
        ChargeEstimateHold hold = new ChargeEstimateHold();
        hold.observe("a", UT5, true, null, 52.0, -10.09, t);
        check(hold.holding("a", t + 2 * SEC), "Joined midway: held while the charger is identified");
        hold.observe("a", UT5, true, FAST, 52.0, -10.09, t + 4 * SEC);
        check(!hold.holding("a", t + 4 * SEC), "Joined midway: shown once the charger is known");
        ChargeEstimateHold manual = new ChargeEstimateHold();
        manual.observe("a", UT5, true, FAST, 52.0, -10.09, t);
        check(!manual.holding("a", t), "Joined midway with the charger chosen: never held");
        // An old not-charging reading (over the grace) doesn't count as seeing the start.
        ChargeEstimateHold stale = new ChargeEstimateHold();
        stale.observe("a", UT5, false, null, null, null, t - ChargeEstimateHold.START_GRACE_MS - SEC);
        stale.observe("a", UT5, true, FAST, 52.0, -10.09, t);
        check(!stale.holding("a", t), "A start not seen gets no settling minute");
    }

    /** A charger pause (not charging) begins a new charge; readings stopping for 30 minutes too; so does a new scooter. */
    private static void chargerPause() {
        long t = T0;
        ChargeEstimateHold hold = plugIn(t);
        hold.observe("a", UT5, true, FAST, 50.0, -10.09, t);
        check(!hold.holding("a", t + 2 * MIN), "Shown");
        hold.observe("a", UT5, false, FAST, null, null, t + 5 * MIN);
        check(!hold.holding("a", t + 5 * MIN), "Not charging: nothing held");
        hold.observe("a", UT5, true, FAST, 49.2, -1.28, t + 5 * MIN + 5 * SEC);
        check(hold.holding("a", t + 5 * MIN + 5 * SEC), "After a charger pause the next plug-in is held again");
        hold.observe("a", UT5, true, FAST, 50.0, -10.09, t + 5 * MIN + 30 * SEC);
        check(!hold.holding("a", t + 6 * MIN + 30 * SEC), "And shown a settling minute after its bulk current");
        hold.observe("a", UT5, true, FAST, 50.0, -10.09, t + 40 * MIN);
        check(!hold.holding("a", t + 40 * MIN), "Readings every few minutes keep the charge");
        hold.observe("a", UT5, true, null, 50.0, -10.09, t + 75 * MIN);
        check(hold.holding("a", t + 75 * MIN), "After 30 minutes without readings a new charge is watched");
        check(!hold.holding("b", t + 75 * MIN), "Another scooter's charge is not this one's");
        hold.observe("b", UT5, true, FAST, 50.0, -10.09, t + 76 * MIN);
        check(!hold.holding("a", t + 76 * MIN) && !hold.holding("b", t + 76 * MIN), "A new scooter starts afresh (joined midway, charger known)");
        hold.reset();
        check(!hold.holding("b", t + 76 * MIN), "Reset forgets the charge");
    }

    /**
     * Standard chosen at plug-in, High-speed chosen during the fast charger's soft start (review of #619): the Standard
     * readiness doesn't carry over, so the soft start is held again until its bulk current and settling minute.
     */
    private static void chargerSwitched() {
        long t = T0;
        ChargeEstimateHold hold = plugIn(t);
        hold.observe("a", UT5, true, STOCK, 49.1, -1.28, t);
        hold.observe("a", UT5, true, FAST, 49.1, -1.28, t + 30 * SEC);
        check(hold.holding("a", t + 61 * SEC), "Switched to High-speed in the soft start: still held after Standard's settling minute");
        hold.observe("a", UT5, true, FAST, 50.1, -10.06, t + 90 * SEC);
        check(hold.holding("a", t + 149 * SEC) && !hold.holding("a", t + 150 * SEC), "Shown a settling minute after the bulk current");
        // Switched after the time showed, still within the cap: held again until ready, or at the cap.
        ChargeEstimateHold late = plugIn(t);
        late.observe("a", UT5, true, STOCK, 49.1, -1.28, t);
        check(!late.holding("a", t + 60 * SEC), "Standard: shown after its settling minute");
        late.observe("a", UT5, true, FAST, 49.1, -1.28, t + 70 * SEC);
        check(late.holding("a", t + 70 * SEC) && !late.holding("a", t + ChargeEstimateHold.MAX_HOLD_MS), "High-speed in its soft start: held again, to the cap");
        // Standard chosen, then Auto while it identifies the charger (none in effect): a change too (round 2 of #619).
        ChargeEstimateHold auto = plugIn(t);
        auto.observe("a", UT5, true, STOCK, true, 49.1, -1.28, t, t);
        auto.observe("a", UT5, true, null, false, 49.1, -1.28, t + 30 * SEC, t + 30 * SEC);
        check(auto.holding("a", t + 61 * SEC), "Standard, then Auto still identifying: held after Standard's settling minute");
        auto.observe("a", UT5, true, FAST, false, 50.1, -10.06, t + 90 * SEC, t + 90 * SEC);
        check(auto.holding("a", t + 149 * SEC) && !auto.holding("a", t + 150 * SEC), "Detected fast at its bulk current: a settling minute, then shown");
        // Detection losing the charger for a moment (null) is not another charger: the time stays.
        ChargeEstimateHold flicker = plugIn(t);
        flicker.observe("a", UT5, true, FAST, 50.0, -10.09, t);
        flicker.observe("a", UT5, true, null, 50.0, -10.09, t + 70 * SEC);
        flicker.observe("a", UT5, true, FAST, 50.0, -10.09, t + 75 * SEC);
        check(!flicker.holding("a", t + 75 * SEC), "The same charger again: still shown");
    }

    /**
     * A charging report that omits voltage and current keeps the last values (Telemetry): a 10 A reading from before a
     * pause must not make the resumed charge ready while it is in its soft start (review of #619).
     */
    private static void staleReading() {
        long t = T0;
        ChargeEstimateHold hold = plugIn(t);
        hold.observe("a", UT5, true, FAST, 50.0, -10.09, t, t);
        check(!hold.holding("a", t + 2 * MIN), "Shown");
        long paused = t + 10 * MIN, resumed = paused + 20 * SEC;
        hold.observe("a", UT5, false, FAST, null, null, paused, paused);
        // The resumed charge's first reports carry the 10 A taken before the pause.
        hold.observe("a", UT5, true, FAST, 50.0, -10.09, paused - 5 * SEC, resumed);
        hold.observe("a", UT5, true, FAST, 50.0, -10.09, paused - 5 * SEC, resumed + 30 * SEC);
        check(hold.holding("a", resumed + 90 * SEC), "A reading from before the pause doesn't make the resumed charge ready");
        hold.observe("a", UT5, true, FAST, 49.2, -1.28, resumed + 95 * SEC, resumed + 95 * SEC);
        check(hold.holding("a", resumed + 95 * SEC), "Its own soft start: held");
        hold.observe("a", UT5, true, FAST, 50.1, -10.06, resumed + 100 * SEC, resumed + 100 * SEC);
        check(hold.holding("a", resumed + 159 * SEC) && !hold.holding("a", resumed + 160 * SEC), "Its own bulk current: a settling minute, then shown");
    }

    /**
     * The charging state alone, as the live card's reports give it between background status reads (review of #619): a
     * pause and resume seen only there starts a new hold, and the charge's own readings make it ready.
     */
    private static void reportTransitions() {
        long t = T0;
        ChargeEstimateHold hold = plugIn(t);
        hold.observe("a", UT5, true, FAST, 50.0, -10.09, t);
        check(!hold.holding("a", t + 2 * MIN), "Shown");
        hold.observe("a", UT5, false, FAST, null, null, t + 10 * MIN);
        hold.observe("a", UT5, true, FAST, null, null, t + 10 * MIN + 15 * SEC);
        check(hold.holding("a", t + 10 * MIN + 15 * SEC), "Resumed (seen only in the reports): held again");
        hold.observe("a", UT5, true, FAST, null, null, t + 10 * MIN + 30 * SEC);
        check(hold.holding("a", t + 10 * MIN + 30 * SEC), "A charging report without readings changes nothing else");
        hold.observe("a", UT5, true, FAST, 50.1, -10.06, t + 10 * MIN + 40 * SEC);
        check(hold.holding("a", t + 10 * MIN + 45 * SEC), "Settling");
        check(!hold.holding("a", t + 11 * MIN + 40 * SEC), "Its own bulk reading: shown a settling minute later");
    }

    /**
     * #619 r3: a charger swap in a pause seen only in the reports (Volt in the background, status every 15 s). The pause
     * clears detection, and the charger the hold takes as in effect (ChargeEstimateHold.inEffect) must not keep the old
     * one: a running automatic recording's DETECTED label stands only while detection names a charger again. So the fast
     * charger's 1.28 A soft start, taken for the standard charger's bulk, no longer makes the resumed charge ready.
     */
    private static void backgroundSwap() {
        ChargeSessionStore.LabelSource D = ChargeSessionStore.LabelSource.DETECTED;
        // The rule itself: a DETECTED label follows detection now, every other basis is unchanged.
        check(ChargeEstimateHold.inEffect(STOCK, D, null) == null, "A detected label with detection cleared: not known");
        check(ChargeEstimateHold.inEffect(STOCK, D, FAST) == FAST && ChargeEstimateHold.inEffect(STOCK, D, STOCK) == STOCK, "Detection names it again: that one");
        for (ChargeSessionStore.LabelSource owners : new ChargeSessionStore.LabelSource[]{null, ChargeSessionStore.LabelSource.CHOSEN, ChargeSessionStore.LabelSource.SETTING}) {
            check(ChargeEstimateHold.inEffect(STOCK, owners, null) == STOCK && ChargeEstimateHold.chosen(true, owners),
                    (owners == null ? "No recording's label in effect (manual, or the setting)" : owners + "") + ": the charger stands, chosen");
        }
        check(ChargeEstimateHold.inEffect(null, null, null) == null && !ChargeEstimateHold.chosen(false, null), "Auto, nothing known: nothing");
        check(!ChargeEstimateHold.chosen(true, D), "A detected label is detection's, never a choice");

        // The finding, end to end: Auto on a UT5 MAX, an automatic recording labelled Standard by detection, shown.
        long t = T0;
        ChargerDetection detection = new ChargerDetection();
        ChargeEstimateHold hold = plugIn(t);
        ChargeSessionStore.Charger label = null;
        for (long s = 0; s <= 120; s += 2) {
            long now = t + s * SEC;
            detection.observe("a", UT5, true, 40d, 49.0, -2.0, now, now);
            if (label == null) label = detection.selected("a", now);
            hold.observe("a", UT5, true, ChargeEstimateHold.inEffect(label, label == null ? null : D, detection.selected("a", now)),
                    ChargeEstimateHold.chosen(true, label == null ? null : D), 49.0, -2.0, now, now);
        }
        check(label == STOCK && !hold.holding("a", t + 120 * SEC), "Standard detected and shown");
        // The pause, seen only in the reports: detection's charge ends there (ScooterService.updateChargeLive), the hold's too.
        long paused = t + 10 * MIN, resumed = paused + 15 * SEC;
        detection.observe("a", UT5, false, null, null, null, 0, paused);
        hold.observe("a", UT5, false, ChargeEstimateHold.inEffect(label, D, detection.selected("a", paused)), false, null, null, paused, paused);
        // The fast charger plugged in: its soft start, the recording still labelled Standard (it waits for the charger).
        for (long s = 0; s <= 90; s += 2) {
            long now = resumed + s * SEC;
            detection.observe("a", UT5, true, 41d, 49.1, -1.28, now, now);
            ChargeSessionStore.Charger inEffect = ChargeEstimateHold.inEffect(label, D, detection.selected("a", now));
            check(inEffect == null, "The soft start names no charger, and the old label doesn't stand in: " + inEffect);
            hold.observe("a", UT5, true, inEffect, ChargeEstimateHold.chosen(true, D), 49.1, -1.28, now, now);
            check(hold.holding("a", now), "The soft start is held, not timed as the standard charger's bulk, at " + s + " s");
        }
        // Before: the label kept Standard in effect, and the same soft start was shown after a settling minute.
        ChargeEstimateHold before = plugIn(resumed);
        before.observe("a", UT5, true, STOCK, true, 49.1, -1.28, resumed, resumed);
        check(!before.holding("a", resumed + 60 * SEC), "Main's behaviour: shown a minute into the soft start");
        // Its bulk current: detection names the fast charger (and relabels the recording), then a settling minute.
        long bulk = resumed + 100 * SEC, identified = -1;
        for (long s = 0; s <= 30; s += 2) {
            long now = bulk + s * SEC;
            detection.observe("a", UT5, true, 61d, 49.9, -10.09, now, now);
            ChargeSessionStore.Charger d = detection.selected("a", now);
            if (d != null && identified < 0) identified = now;
            hold.observe("a", UT5, true, ChargeEstimateHold.inEffect(label, D, d), false, 49.9, -10.09, now, now);
        }
        check(identified > 0 && detection.selected("a", bulk + 30 * SEC) == FAST, "Detection identified the fast charger");
        check(hold.holding("a", identified + 59 * SEC) && !hold.holding("a", identified + 60 * SEC), "Shown a settling minute after it");
        // A cap still stands: never identified, shown at MAX_HOLD_MS after the resumed charge began.
        ChargeEstimateHold never = plugIn(resumed);
        for (long s = 0; s <= 200; s += 5) never.observe("a", UT5, true, ChargeEstimateHold.inEffect(STOCK, D, null), false, 49.1, -1.28, resumed + s * SEC, resumed + s * SEC);
        check(never.holding("a", resumed + ChargeEstimateHold.MAX_HOLD_MS - SEC) && !never.holding("a", resumed + ChargeEstimateHold.MAX_HOLD_MS), "The cap");
        // A label the owner chose stands across the pause (their choice, not detection's): ready on the soft start as before.
        ChargeEstimateHold mine = plugIn(resumed);
        mine.observe("a", UT5, true, ChargeEstimateHold.inEffect(STOCK, ChargeSessionStore.LabelSource.CHOSEN, null),
                ChargeEstimateHold.chosen(true, ChargeSessionStore.LabelSource.CHOSEN), 49.1, -1.28, resumed, resumed);
        check(!mine.holding("a", resumed + 60 * SEC), "Chosen Standard: the owner's label, a settling minute as before");
    }

    /** Only models with charger detection: elsewhere the charger is never identified and the hold would only delay. */
    private static void scope() {
        long t = T0;
        check(ChargeEstimateHold.applies(UT5) && !ChargeEstimateHold.applies(GT3) && !ChargeEstimateHold.applies(-1), "UT5 MAX only");
        ChargeEstimateHold hold = new ChargeEstimateHold();
        hold.observe("a", GT3, false, null, null, null, t - SEC);
        hold.observe("a", GT3, true, null, 41.0, -1.2, t);
        check(!hold.holding("a", t), "Another model is never held");
        check(!new ChargeEstimateHold().holding("a", t), "No watched charge, nothing held");
    }

    /** The shown form keeps everything but the time; recordings keep the estimate itself. */
    private static void shownForm() {
        long t = T0;
        ChargingEstimate.Result rate = ChargingEstimate.calculate(live(1, t), live(49.1, t), live(-1.28, t), live(58, t), live(15.3, t), live(80, t));
        ChargingEstimate.Result shown = ChargingEstimate.estimating(rate);
        check(shown.charging && shown.inputAmps.equals(rate.inputAmps) && shown.inputWatts.equals(rate.inputWatts)
                && shown.targetPercent.equals(80d), "Still charging, with its power, current and limit");
        check(shown.remainingMinutesToLimit == null && shown.remainingMinutesToFull == null
                && shown.planningMinutesToLimit == null && shown.planningMinutesToFull == null, "No time and nothing for Charge done by to plan with");
        check(!shown.learnedToFull && !shown.referenceToFull && shown.learnedSessions == 0 && shown.referenceCharger == null, "Claims no source");
        check(shown.labelMsg.render().equals("Estimating time left"), "The state is the live card's words");
        // The time tiles speak the state, then any status: an empty one, so TalkBack says the words once (review of #619);
        // empty, never null, since the widgets' descriptions take the status as text (round 2: null crashed them).
        check(shown.status != null && shown.status.isEmpty(), "An empty status beside the state: " + shown.status);
        check(ChargingEstimate.minutesToFullBesideLimit(shown, 58d) == null && "".equals(ChargingEstimate.statusBesideLimit(shown, 58d)),
                "The 100% reading beside a limit is held too");
        check(ChargingEstimate.minutesToAlert(ChargingEstimate.estimating(rate), shown) == null, "So is the charge alert's countdown");
        ChargeSessionStore.Estimate recorded = ChargingEstimate.recordingSnapshot(rate);
        check(recorded.remainingMinutesToFull != null && recorded.fullSource == ChargeSessionStore.Source.CURRENT_RATE,
                "The recording keeps what the estimator computed, with its source");
        ChargingEstimate.Result stopped = ChargingEstimate.calculate(live(0, t), live(49.1, t), live(0, t), live(58, t), live(15.3, t), live(80, t));
        check(ChargingEstimate.estimating(stopped) == stopped, "Not charging: unchanged");
        ChargingEstimate.Result low = ChargingEstimate.calculate(live(1, t), live(49.1, t), live(-.01, t), live(58, t), live(15.3, t), live(80, t));
        check(ChargingEstimate.estimating(low) == low, "No time to hold (low current): its own state stays");
        check(ChargingEstimate.estimating(null) == null, "Null stays null");
    }

    /**
     * The public replay set (fast-charge-taper-v7, each charge as a plug-in Volt saw, its charger as labelled): no reading
     * is held past MAX_HOLD_MS; standard-charger charges hold exactly their first settling minute; and the first time a
     * fast charge shows is closer to the real finish than the first time it showed before.
     */
    private static void replay(Path data) throws Exception {
        List<FastChargeTaperReplay.Row> rows = FastChargeTaperReplay.replay(data.resolve("sessions.csv"));
        Map<Integer, List<FastChargeTaperReplay.Row>> sessions = new TreeMap<>();
        for (FastChargeTaperReplay.Row r : rows) sessions.computeIfAbsent(r.sample.session, k -> new ArrayList<>()).add(r);
        double before = 0, after = 0; int fast = 0, held = 0;
        for (Map.Entry<Integer, List<FastChargeTaperReplay.Row>> e : sessions.entrySet()) {
            List<FastChargeTaperReplay.Row> rs = e.getValue();
            ChargeSessionStore.Charger charger = ChargeSessionStore.Charger.valueOf(rs.get(0).sample.charger);
            long start = FastChargeTaperReplay.mono(rs.get(0).sample);
            ChargeEstimateHold hold = plugIn(start);
            FastChargeTaperReplay.Row firstBefore = null, firstAfter = null;
            for (FastChargeTaperReplay.Row r : rs) {
                long now = FastChargeTaperReplay.mono(r.sample);
                hold.observe("a", UT5, true, charger, r.sample.volts, r.sample.amps, now);
                boolean h = hold.holding("a", now);
                if (h) held++;
                check(!h || now - start < ChargeEstimateHold.MAX_HOLD_MS, "Session " + e.getKey() + ": held at " + r.minutes + " min");
                if (charger == STOCK) check(h == (now - start < ChargeEstimateHold.SETTLE_MS), "Session " + e.getKey() + ": a standard charge holds its first minute only");
                if (r.full != null && firstBefore == null) firstBefore = r;
                if (r.full != null && !h && firstAfter == null) firstAfter = r;
            }
            if (charger == FAST && firstBefore != null && firstBefore.actual != null && firstAfter != null && firstAfter.actual != null) {
                fast++;
                before += Math.abs(firstBefore.full - firstBefore.actual);
                after += Math.abs(firstAfter.full - firstAfter.actual);
                if (e.getKey() == 6) {
                    // Its first reading is a 1.98 A ramp, then a 14.7-minute recording gap: the current rate read 82 minutes long.
                    check(firstBefore.full - firstBefore.actual > 60, "Session 6 first showed the ramp's current rate");
                    check(Math.abs(firstAfter.full - firstAfter.actual) < 3, "Session 6 now first shows the model: " + (firstAfter.full - firstAfter.actual));
                }
            }
        }
        check(fast == 7, "Seven complete fast charges in the public set: " + fast);
        check(after < before / 3, String.format(Locale.US, "The first time shown is closer: mean |error| %.1f before, %.1f after", before / fast, after / fast));
        check(held > 0, "Some readings are held");
        System.out.println(String.format(Locale.US, "ChargeEstimateHold replay: %d fast charges, first time shown mean |error| %.1f -> %.1f min; %d of %d readings held",
                fast, before / fast, after / fast, held, rows.size()));
    }
}
