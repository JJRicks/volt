package com.jjricks.volt;

import java.io.File;
import java.nio.file.Files;
import java.util.*;

/**
 * Faster live readings (FastSpeedReads; Lab, 2.0.8 docket item 3): the 0x71 speed layout for 2585 on synthesized answers
 * shaped like the UT5 Ultra X's (Dec 8 2026: 14 bytes, byte 0 speed x10, byte 1 0x2A/0x2B, byte 9 0x3F), which models
 * get it, the read scheduler (cadence on the answer, the write-in-flight pause, the background pause, the miss, error,
 * layout and disagreement stops), unwrapping the byte that wraps every 25.6 km/h (following on from the previous answer,
 * else re-anchored on a fresh push) on synthesized rides to 60 km/h shaped like the owner's Dec 8 capture (hard launches,
 * 30 km/h/s braking, a gap, a reconnect), riding mode showing the faster speed without recording it, its stillness gates
 * and its watcher, and the switch's backup round trip.
 */
public final class FastSpeedReadsTest {
    private static final int[] LAYOUT = {14, 0};
    private static final List<File> directories = new ArrayList<>();
    private static int checks;

    private static void check(boolean ok, String message) { checks++; if (!ok) throw new AssertionError(message); }

    public static void main(String[] args) throws Exception {
        try {
            parse();
            models();
            cadence();
            writeInFlight();
            background();
            misses();
            refusedAndLayout();
            unwrapping();
            everySpeed();
            disagreement();
            wrapped();
            rides();
            braking();
            reconnect();
            unasked();
            shown();
            gates();
            watcher();
            backup();
        } finally {
            for (File d : directories) delete(d);
        }
        System.out.println("FastSpeedReadsTest: " + checks + " checks passed");
    }

    /** A 0x71 answer's payload (after the status byte) as the Ultra X sends it: speed x10 in byte 0. */
    static byte[] answer(int tenths, boolean odd) {
        byte[] p = new byte[14];
        p[0] = (byte) tenths; p[1] = (byte) (odd ? 0x2b : 0x2a); p[9] = 0x3f;
        return p;
    }

    private static void parse() {
        check(FastSpeedReads.speed(LAYOUT, answer(0, false)) == 0.0, "at rest: 0 km/h (byte 1 0x2A is not speed)");
        check(FastSpeedReads.speed(LAYOUT, answer(0, true)) == 0.0, "byte 1 0x2B is not speed either");
        check(FastSpeedReads.speed(LAYOUT, answer(0x0b, false)) == 1.1, "0x0B: 1.1 km/h");
        check(FastSpeedReads.speed(LAYOUT, answer(0x2c, true)) == 4.4, "0x2C: 4.4 km/h, the walking-pace top");
        check(FastSpeedReads.speed(LAYOUT, answer(0xff, false)) == 25.5, "one unsigned byte: 25.5 on the wire at most (unwrapped from there)");
        check(FastSpeedReads.speed(LAYOUT, Arrays.copyOf(answer(0x10, false), 13)) == null, "13 bytes: not the layout");
        check(FastSpeedReads.speed(LAYOUT, Arrays.copyOf(answer(0x10, false), 15)) == null, "15 bytes: not the layout");
        check(FastSpeedReads.speed(LAYOUT, new byte[0]) == null, "an empty answer (an ack) is not the layout");
        check(FastSpeedReads.speed(null, answer(0x10, false)) == null, "no layout: no speed");
    }

    private static void models() {
        DeviceDescriptor ultraX = DeviceDescriptor.of("Q2585ZZ9US7777777", "25852", 1000, null, false, DeviceDescriptor.Transport.STANDARD, 0);
        check(Arrays.equals(ModelRegistry.rideReadSpeed(ultraX), LAYOUT), "UT5 Ultra X (2585): 14 bytes, speed at byte 0");
        DeviceDescriptor ut5 = DeviceDescriptor.of("Q2538ZZ9US7777777", "", 0, null, false, DeviceDescriptor.Transport.STANDARD, 0);
        check(ModelRegistry.rideReadSpeed(ut5) == null, "UT5 MAX: 0x71 layout unknown, so hidden");
        DeviceDescriptor xt5 = DeviceDescriptor.of("Q2529ZZ9US7777777", "25292", 1000, null, false, DeviceDescriptor.Transport.STANDARD, 0);
        check(ModelRegistry.rideReadSpeed(xt5) == null, "XT5 Max: unknown, hidden");
        DeviceDescriptor none = DeviceDescriptor.of("", "", 0, null, false, DeviceDescriptor.Transport.STANDARD, 0);
        check(ModelRegistry.rideReadSpeed(none) == null, "an unidentified scooter: hidden");
        check(ModelRegistry.rideReadSpeed(DeviceDescriptor.simulated("25852", 0)) == null, "the simulator: never reads");
        check(Arrays.equals(ModelRegistry.rideReadSpeedKnown(DeviceDescriptor.simulated("25852", 0)), LAYOUT), "but the Lab shows the switch for a simulated Ultra X");
        check(ModelRegistry.rideReadSpeedKnown(DeviceDescriptor.simulated("24431", 0)) == null, "and not for another simulated model");
        check(ModelRegistry.rideReadSpeed(null) == null, "no scooter: never");
    }

    private static FastSpeedReads running(long now) {
        FastSpeedReads r = new FastSpeedReads();
        r.reset(LAYOUT);
        r.shown(now);
        r.pushed(3.0, now);
        return r;
    }
    private static boolean wanted(FastSpeedReads r, long now) { return r.wanted(true, true, true, now); }

    /** The next read goes when the previous answer lands, never sooner than PERIOD_MS after the previous ask. */
    private static void cadence() {
        FastSpeedReads r = running(0);
        check(!r.wanted(false, true, true, 0), "switch off: no reads");
        check(wanted(r, 0) && r.due(true, false, 0), "on, ready, in front, riding mode showing: a read is due");
        r.asked(0);
        check(!r.due(true, false, 100) && !r.due(true, false, 900), "one at a time: nothing while the answer is out");
        check(r.answered(0, answer(0x20, false), 150) != null, "the answer at 150 ms is shown");
        check(!r.due(true, false, 200) && r.due(true, false, 300), "a quick answer: the next read 300 ms after the last ask");
        r.asked(300);
        r.answered(0, answer(0x21, false), 754);
        check(r.due(true, false, 754), "a slow answer (454 ms): the next read as it lands");
        check(r.reads() == 2 && r.answers() == 2 && r.misses() == 0, "counts: 2 reads, 2 answers");
        check(r.summary().equals("Faster readings: 2 reads, 2 answers, 0 misses"), "the activity line is numbers only: " + r.summary());
    }

    private static void writeInFlight() {
        FastSpeedReads r = running(0);
        check(!r.due(true, true, 0), "a write in flight: no read");
        check(r.due(true, false, 50), "the write done: reads resume");
    }

    private static void background() {
        FastSpeedReads r = running(0);
        check(!r.wanted(true, true, false, 100), "Volt in the background: paused");
        check(!r.wanted(true, false, true, 100), "the link not ready: paused");
        check(wanted(r, FastSpeedReads.SHOWN_HOLD_MS), "riding mode said so within the hold: still wanted");
        check(!wanted(r, FastSpeedReads.SHOWN_HOLD_MS + 1), "riding mode closed (no refresh for the hold): paused");
        r.shown(5000);
        check(wanted(r, 5000), "riding mode open again: wanted again");
        FastSpeedReads never = new FastSpeedReads();
        never.reset(null);
        never.shown(0);
        check(!never.wanted(true, true, true, 0), "a model with no known layout: never");
    }

    private static void misses() {
        FastSpeedReads r = running(0);
        r.asked(0);
        check(!r.expire(999) && r.outstanding(), "not a miss before the timeout");
        check(r.expire(1000) && !r.outstanding(), "unanswered for 1 s: a miss");
        r.asked(1000); r.expire(2000);
        r.asked(2000); r.answered(0, answer(0x10, false), 2100);
        check(r.stop() == FastSpeedReads.Stop.NONE, "an answer resets the misses in a row");
        r.shown(2100);
        for (long t = 2400; t < 5000; t += 1000) { r.asked(t); r.expire(t + 1000); }
        check(r.stop() == FastSpeedReads.Stop.MISSES, "three misses in a row: stopped");
        r.shown(5400);
        check(!r.wanted(true, true, true, 5400), "stopped for misses: no reads");
        check(r.sampleKmh() == null && r.sampleMs() < 0, "and nothing shown from it: the pushes alone");
        check(r.misses() == 5, "misses counted: " + r.misses());
        r.reset(LAYOUT);
        check(r.stop() == FastSpeedReads.Stop.NONE && r.reads() == 0, "a new link starts again");
    }

    private static void refusedAndLayout() {
        FastSpeedReads r = running(0);
        r.asked(0);
        check(r.answered(1, new byte[0], 100) == null && r.stop() == FastSpeedReads.Stop.REFUSED, "an error status: stopped");
        check(!r.wanted(true, true, true, 200), "refused: no reads");
        FastSpeedReads l = running(0);
        l.asked(0);
        check(l.answered(0, Arrays.copyOf(answer(0x10, false), 12), 100) == null && l.stop() == FastSpeedReads.Stop.LAYOUT, "a different length: stopped");
        check(!l.wanted(true, true, true, 200), "a layout stop ends the reads");
        check(l.sampleKmh() == null, "and nothing is shown from them");
    }

    /** The wire's byte is (speed x 10) mod 256; unwrap() picks the one speed the scooter can have reached. */
    private static void unwrapping() {
        check(FastSpeedReads.unwrap(0.1, 24.5, 450) == 25.7, "0.1 just after 24.5: 25.7 (one wrap)");
        check(FastSpeedReads.unwrap(2.8, 52.0, 300) == 54.0, "0x1C (2.8) just after 52.0: 54.0 (two wraps; the owner's ride read this at a real 54)");
        check(FastSpeedReads.unwrap(4.3, 28.5, 300) == 29.9, "0x2B (4.3) just after 28.5: 29.9");
        check(FastSpeedReads.unwrap(25.5, 26.0, 300) == 25.5, "25.5 just after 26.0: back down through the wrap, 25.5");
        check(FastSpeedReads.unwrap(20.0, 59.0, 400) == 45.6, "20.0 after 59.0 under hard braking: 45.6");
        check(FastSpeedReads.unwrap(3.0, 3.2, 300) == 3.0, "walking pace: the byte as it is");
        check(FastSpeedReads.unwrap(0.1, 14.0, 1700) == null, "0.1 against 14.0 1.7 s earlier: 0.1 (braking) or 25.7 (a launch) are both reachable, so neither");
        check(FastSpeedReads.unwrap(12.8, 0.0, 100) == null, "12.8 within 100 ms of standing still: nothing reachable, so nothing");
        check(FastSpeedReads.reachKmh(300, false) == 7.6 && FastSpeedReads.reachKmh(300, true) == 13, "in 300 ms: up 4 + 12 km/h/s, down 4 + 30 km/h/s");
        check(FastSpeedReads.reachKmh(0, false) + FastSpeedReads.reachKmh(0, true) < FastSpeedReads.WRAP_KMH, "no two candidates (25.6 apart) fit one window right after a reference");
    }

    /** Faster readings apply at every speed now (the 20 km/h cut-over is gone): reads keep coming at 50 km/h. */
    private static void everySpeed() {
        FastSpeedReads r = running(0);
        r.pushed(50.0, 0);
        check(r.due(true, false, 0), "push 50 km/h: a read is due");
        r.asked(0);
        Double got = r.answered(0, answer(502 & 255, false), 150);
        check(got != null && got == 50.2, "the wire's 24.6 at 50 km/h shows as 50.2: " + got);
        check(r.due(true, false, 300), "and the next read follows");
        FastSpeedReads stale = running(0);
        stale.asked(3000);
        check(stale.answered(0, answer(30, false), 3100) == null && stale.stop() == FastSpeedReads.Stop.NONE, "no recent answer and no fresh push: not used yet, no fault");
        stale.pushed(3.0, 3200); stale.asked(3300);
        check(stale.answered(0, answer(31, false), 3400) == 3.1, "a push re-anchors it");
        FastSpeedReads none = new FastSpeedReads();
        none.reset(LAYOUT); none.shown(0); none.asked(0);
        check(none.answered(0, answer(30, false), 100) == null, "no push at all yet: not used");
    }

    /** A byte that isn't the speed (or a wrong layout) shows up against the pushes: DISAGREES, as before. */
    private static void disagreement() {
        check(FastSpeedReads.disagreeKmh(0, false) == 12 && FastSpeedReads.disagreeKmh(1000, false) == 24, "above the push: 12 km/h, plus 12 km/h per second of its age");
        check(FastSpeedReads.disagreeKmh(1000, true) == 42, "below it: 12 km/h, plus 30 km/h per second (hard braking)");
        FastSpeedReads r = running(0);
        r.pushed(10.0, 0);
        for (long t = 100; t <= 1000; t += 300) { r.asked(t - 100); check(r.answered(0, answer(100, false), t) == 10.0, "fixture: steady at 10.0"); }
        r.pushed(40.0, 1100);
        r.asked(1200);
        check(r.answered(0, answer(100, false), 1300) == null && r.stop() == FastSpeedReads.Stop.DISAGREES, "the byte stays at 10.0 while the push says 40: stopped");
        check(r.sampleKmh() == null && !r.wanted(true, true, true, 1300), "nothing shown from it, and no more reads on this link");
        FastSpeedReads far = running(0);
        far.pushed(10.0, 0); far.asked(0);
        check(far.answered(0, answer(200, false), 100) == null && far.stop() == FastSpeedReads.Stop.NONE, "no reference and a value nothing explains: not used (no fault yet)");
    }

    /**
     * The probes that broke round 1 and 2 (a hard launch past 25.5 km/h, a push up to 1.5 s old). In a ride the answers
     * follow on from each other, and the wrapped wire value decodes to the real speed.
     */
    private static void wrapped() {
        double[][] cases = {{14.0, 1500, 25.7}, {12.0, 1200, 26.1}, {15.0, 1400, 28.0}};
        for (double[] c : cases) {
            double push = c[0], real = c[2]; long age = (long) c[1];
            double rate = (real - push) * 1000 / age;
            FastSpeedReads r = running(0);
            r.pushed(push, 0);
            Double got = null;
            for (long at = 150; ; at = Math.min(at + 300, age)) {
                r.asked(at - 150);
                got = r.answered(0, answer((int) Math.round((push + rate * at / 1000.0) * 10) & 255, false), at);
                if (at == age) break;
            }
            check(got != null && Math.abs(got - real) < 0.15, "push " + push + " at " + age + " ms, a real " + real + " (wire " + (Math.round(real * 10) & 255) / 10.0 + "): decoded " + got);
            check(r.stop() == FastSpeedReads.Stop.NONE, "and no fault");
        }
        // With nothing before it (riding mode just opened), 0.1 against a 14.0 push 1.5 s old could be either: not used,
        // no fault; the answer right after the next push decodes.
        FastSpeedReads bare = running(0);
        bare.pushed(14.0, 0);
        bare.asked(1400);
        check(bare.answered(0, answer(1, false), 1500) == null && bare.stop() == FastSpeedReads.Stop.NONE, "a bare 0.1 against a 1.5 s old push: not used, no fault");
        bare.pushed(26.0, 1550);
        bare.asked(1500);
        check(bare.answered(0, answer(264 & 255, false), 1650) == 26.4, "the next push re-anchors: 26.4");
    }

    /** The ride's shape: {until ms, km/h per second}, from a standstill; 0 km/h at the least. */
    private static double truth(double[][] segments, long t) {
        double kmh = 0, from = 0;
        for (double[] s : segments) {
            double until = Math.min(t, s[0]);
            if (until > from) kmh = Math.max(0, kmh + s[1] * (until - from) / 1000.0);
            from = s[0];
            if (t <= s[0]) break;
        }
        return kmh;
    }

    /**
     * A synthesized ride shaped like the owner's Dec 8 capture: a read asked when the previous answer lands but no sooner
     * than 300 ms after the previous ask, read on the scooter 10-60 ms after the ask and landing 100-200 ms after it (one in eleven 200-350 ms, one in a hundred
     * 350-450 ms: the capture's answers came 241-440 ms apart, 1st to 99th percentile, median 295); pushes
     * every 0.9-1.3 s (one in eight skipped, never two in a row, so up to 2.6 s apart) carrying the speed up to 200 ms before they land. No
     * reads in [gapFrom, gapTo) (a write in flight); a reconnect at reconnectAt (nothing for 2 s, then a new link). Returns
     * {answers used, answers, the largest error against the truth, the top truth shown, wraps crossed while shown}.
     */
    private static double[] ride(double[][] segments, long endMs, long seed, long gapFrom, long gapTo, long reconnectAt) {
        Random rnd = new Random(seed);
        FastSpeedReads r = new FastSpeedReads();
        r.reset(LAYOUT);
        long nextPush = 200 + rnd.nextInt(800), nextAsk = 0, land = -1, readAt = -1, askAt = -1, linkFrom = 0;
        int used = 0, answers = 0;
        boolean skipped = false;
        double worst = 0, top = 0;
        java.util.Set<Integer> bands = new java.util.HashSet<>();
        for (long t = 0; t <= endMs; t += 10) {
            if (reconnectAt >= 0 && t == reconnectAt) { r.reset(LAYOUT); land = -1; linkFrom = t + 2000; nextAsk = linkFrom; nextPush = linkFrom + rnd.nextInt(1000); }
            r.shown(t);
            if (t >= linkFrom && t >= nextPush) {
                if (skipped || rnd.nextInt(8) != 0) { r.pushed(Math.round(truth(segments, t - rnd.nextInt(201)) * 10) / 10.0, t); skipped = false; }
                else skipped = true;
                nextPush = t + 900 + rnd.nextInt(401);
            }
            if (land >= 0 && t >= land) {
                double real = truth(segments, readAt);
                Double got = r.answered(0, answer((int) Math.round(real * 10) & 255, false), t);
                answers++;
                if (got != null) {
                    used++;
                    worst = Math.max(worst, Math.abs(got - real));
                    top = Math.max(top, got);
                    bands.add((int) (real / FastSpeedReads.WRAP_KMH));
                }
                land = -1;
                nextAsk = Math.max(t, askAt + FastSpeedReads.PERIOD_MS);
            }
            boolean paused = t >= gapFrom && t < gapTo;
            if (t >= linkFrom && land < 0 && t >= nextAsk && !paused && r.due(r.wanted(true, true, true, t), false, t)) {
                r.asked(t);
                askAt = t; readAt = t + 10 + rnd.nextInt(51);
                int slow = rnd.nextInt(100);
                land = t + (slow < 90 ? 100 + rnd.nextInt(101) : slow < 99 ? 200 + rnd.nextInt(151) : 350 + rnd.nextInt(101));
                if (land < readAt) land = readAt;
            }
        }
        check(r.stop() == FastSpeedReads.Stop.NONE, "seed " + seed + ": the ride ends with the faster readings still running (" + r.stop() + ")");
        return new double[]{used, answers, worst, top, bands.size() - 1};
    }

    /** 0 to 60 km/h at up to 12 km/h per second (the byte wraps twice on the way up, twice on the way down). */
    private static final double[][] LAUNCH = {{1000, 0}, {3000, 12}, {4000, 8}, {6000, 12}, {6500, 8}, {9500, 0}, {11500, -2}, {19000, -6}, {22000, 0}};
    /** Up to 55 km/h, then strong braking at 30 km/h per second through both wraps. */
    private static final double[][] BRAKE = {{500, 0}, {6000, 10}, {8000, 0}, {9840, -30}, {12000, 0}};

    /**
     * Every speed shown is right; an answer that two speeds could explain (a slow answer, or a push too old to tell) is
     * skipped rather than guessed, and the pushes show meanwhile: nearly all are used.
     */
    private static void rides() {
        double[] launches = new double[2], brakes = new double[2];
        for (long seed = 1; seed <= 25; seed++) {
            double[] launch = ride(LAUNCH, 22_000, seed, -1, -1, -1);
            check(launch[2] <= 1.0, "seed " + seed + ": every speed shown on the launch is within 1 km/h of the truth (worst " + launch[2] + ")");
            check(launch[3] >= 59 && launch[4] >= 2, "seed " + seed + ": shown up to 60 km/h, across both wraps (" + launch[3] + ", " + launch[4] + ")");
            check(launch[0] >= 0.8 * launch[1], "seed " + seed + ": most answers used (" + (int) launch[0] + " of " + (int) launch[1] + ")");
            launches[0] += launch[0]; launches[1] += launch[1];
            double[] brake = ride(BRAKE, 12_000, seed, -1, -1, -1);
            check(brake[2] <= 1.0 && brake[3] >= 54 && brake[4] >= 2, "seed " + seed + ": 30 km/h/s braking from 55 shown within 1 km/h, across both wraps (worst " + brake[2] + ")");
            check(brake[0] >= 0.7 * brake[1], "seed " + seed + ": most answers used (" + (int) brake[0] + " of " + (int) brake[1] + ")");
            brakes[0] += brake[0]; brakes[1] += brake[1];
            // No reads for 2 s while the launch crosses 25.6 km/h (2.0-4.0 s: 12 to 32 km/h): the push re-anchors.
            double[] gap = ride(LAUNCH, 22_000, seed, 2000, 4000, -1);
            check(gap[2] <= 1.0 && gap[3] >= 59, "seed " + seed + ": a 2 s gap across a wrap, re-anchored on the push: within 1 km/h (worst " + gap[2] + ")");
            // A reconnect at 40 km/h (5.4 s on the launch): a new link, re-anchored on its first pushes.
            double[] again = ride(LAUNCH, 22_000, seed, -1, -1, 5400);
            check(again[2] <= 1.0 && again[3] >= 59, "seed " + seed + ": a reconnect mid-ride: within 1 km/h (worst " + again[2] + ")");
        }
        check(launches[0] >= 0.95 * launches[1], "launches: answers used " + (int) launches[0] + " of " + (int) launches[1]);
        check(brakes[0] >= 0.9 * brakes[1], "braking: answers used " + (int) brakes[0] + " of " + (int) brakes[1]);
    }

    /** Real hard braking (25-30 km/h per second) is shown all the way down and never stops the use. */
    private static void braking() {
        for (double rate : new double[]{25, 28, 30}) {
            for (long step : new long[]{300, 450}) {
                FastSpeedReads r = running(0);
                // Steady at 55 km/h: the answers follow on from each other. Braking starts at 2 s, as a push lands.
                r.pushed(55.0, 1000);
                for (long t = 1100; t <= 2000; t += 300) { r.asked(t - 100); r.answered(0, answer(550 & 255, false), t); }
                check(r.sampleKmh() != null && r.sampleKmh() == 55.0, "fixture: steady at 55.0");
                r.pushed(55.0, 2000);
                double kmh = 55.0;
                for (long t = 2000 + step; kmh > 0; t += step) {
                    kmh = Math.max(0, 55.0 - rate * (t - 2000) / 1000.0);
                    if ((t - 2000) % 1000 < step) r.pushed(Math.round(kmh * 10) / 10.0, t - 50);
                    r.asked(t - 100);
                    Double got = r.answered(0, answer((int) Math.round(kmh * 10) & 255, false), t);
                    check(got != null && Math.abs(got - kmh) <= 0.051, "braking at " + rate + " km/h/s, reads " + step + " ms apart: " + kmh + " shown (" + got + ")");
                }
                check(r.stop() == FastSpeedReads.Stop.NONE, "hard braking is no fault");
            }
        }
        // Braking after a gap in the reads (riding mode just opened): the push re-anchors, 15 to 5 is reachable.
        FastSpeedReads gap = running(0);
        gap.pushed(15.0, 0);
        gap.asked(500);
        check(gap.answered(0, answer(50, false), 600) == 5.0 && gap.stop() == FastSpeedReads.Stop.NONE, "15 to 5 in 0.6 s with no read before it: 5.0, no fault");
    }

    /**
     * BleController's loop as it runs on the handler: riding mode refreshes every second and stays open across a
     * disconnect and a reconnect. disconnect() and suspend() cancel the handler's pending work (the posted tick with it);
     * with stopOnClose (close()/suspend() call fastStop) the next link's refresh starts the loop again and reads flow.
     * Returns the reads asked on the second link.
     */
    private static long ride(boolean stopOnClose) {
        FastSpeedReads r = new FastSpeedReads();
        FastSpeedReads.Loop loop = new FastSpeedReads.Loop();
        boolean tickPosted = false, ready = true;
        int generation = 1, linked = -1;
        long tickAt = 0, secondLinkReads = 0, answerAt = -1;
        for (long t = 0; t <= 16_000; t += 10) {
            if (t == 5000) {  // disconnect(): handler.removeCallbacksAndMessages(null), then close()
                tickPosted = false; ready = false; generation++;
                if (stopOnClose) loop.stop();
            }
            if (t == 8000) { ready = true; generation++; }  // the reconnect's link is ready
            if (t % 1000 == 0) {  // riding mode's refresh: pushes and liveSpeedShown()
                if (ready) r.pushed(5.0, t);
                r.shown(t);
                if (loop.start(true)) { tickPosted = true; tickAt = t; }
            }
            if (answerAt >= 0 && t >= answerAt && linked == generation) { r.answered(0, answer(52, false), t); answerAt = -1; }
            if (tickPosted && t >= tickAt) {
                if (linked != generation) { r.reset(LAYOUT); linked = generation; answerAt = -1; }
                r.expire(t);
                boolean wanted = r.wanted(true, ready, true, t);
                if (!loop.keep(wanted, r.outstanding(), false)) { tickPosted = false; continue; }
                if (r.due(wanted, false, t)) { r.asked(t); answerAt = t + 150; if (t >= 8000) secondLinkReads++; }
                tickAt = t + 50;
            }
        }
        return secondLinkReads;
    }

    /** F01: riding mode open across a disconnect and a reconnect; the loop starts again on the new link. */
    private static void reconnect() throws Exception {
        long reads = ride(true);
        check(reads >= 15, "reads flow again after the reconnect: " + reads);
        check(ride(false) == 0, "fixture: without the stop (cfdd7953) the loop stays marked running and never restarts");
        FastSpeedReads.Loop loop = new FastSpeedReads.Loop();
        check(!loop.start(false) && !loop.running(), "switch off: never starts");
        check(loop.start(true) && !loop.start(true), "started once: a second refresh doesn't start a second loop");
        check(loop.keep(false, true, false) && loop.keep(false, false, true) && loop.running(), "an answer out or a read queued keeps it");
        check(!loop.keep(false, false, false) && !loop.running() && loop.start(true), "nothing left: it ends, and the next refresh starts it");
        String ble = new String(Files.readAllBytes(new File("src/com/jjricks/volt/BleController.java").toPath()), java.nio.charset.StandardCharsets.UTF_8);
        check(ble.contains("private void fastStop(){handler.removeCallbacks(fastTickRun);fastLoop.stop();"), "fastStop stops the loop");
        check(ble.contains("readPolicy=null;authVariant=\"\";\n        fastStop();\n        ++generation;"), "close() (every end of a link, disconnect() included) stops it");
        check(ble.contains("wanted=false;handler.removeCallbacksAndMessages(null);fastStop();"), "suspend() stops it with the handler's work, even when it returns before close()");
        check(ble.contains("if(fastLoop.start(fastEnabled()))handler.post(fastTickRun);"), "riding mode's refresh starts it");
    }

    private static void unasked() {
        FastSpeedReads r = running(0);
        check(r.answered(0, answer(0x10, false), 50) == null && r.answers() == 0, "an answer nobody here asked for (the connection's probe) is not ours");
    }

    /** Riding mode shows the newer of the push and the faster speed; nothing else takes the faster one. */
    private static void shown() {
        RidingValues v = new RidingValues();
        v.sample(RidingValues.SPEED_KEY, 3.0, 0x92, 1000);
        v.fastSpeed(3.4, 1300);
        check(v.shownSpeed(1350).kmh == 3.4 && v.shownSpeed(1350).tenths && !v.shownSpeed(1350).stale, "a newer faster speed is shown, in tenths");
        check(v.speed(1350).kmh == 3.0, "speed() (the range estimate's input) stays on the push");
        check(v.speedTrace(1350, RidingValues.TRACE_KEEP_MS).size() == 1, "the trace keeps only the push");
        RidingValues.Reading r = v.shownSpeedReading(1350);
        check(r.value == 3.4 && r.updatedMs == 1300 && r.intervalMs == RidingValues.FAST_NOMINAL_MS, "the gauge glides to it at the faster pace");
        v.fastSpeed(3.6, 1600);
        v.fastSpeed(3.5, 1600);
        check(v.shownSpeed(1650).kmh == 3.6, "a repeat of the same time changes nothing");
        v.sample(RidingValues.SPEED_KEY, 3.7, 0x92, 2000);
        check(v.shownSpeed(2050).kmh == 3.7, "a newer push is shown");
        check(v.shownSpeedReading(2050).intervalMs <= RidingValues.FAST_NOMINAL_MS + 100, "and glides at the faster pace while it runs");
        v.fastSpeed(3.9, 2300);
        check(v.shownSpeed(2300 + RidingValues.FAST_SPEED_FRESH_MS + 1).kmh == 3.7, "a faster speed gone stale: the push again");
        v.fastSpeed(null, -1);
        check(v.shownSpeed(2400).kmh == 3.7, "the reads stopped: the push");
        RidingValues none = new RidingValues();
        none.fastSpeed(5.0, 1000);
        check(none.shownSpeed(1100).kmh == 5.0 && none.speed(1100).kmh == null, "even before any push the faster speed is only shown");
    }

    /** Riding mode's stillness gates: moving when either the push or a fresh faster speed says so. */
    private static void gates() {
        check(RidingValues.gateKmh(0.0, 3.2, 1000, 1200) == 3.2, "push 0, a fresh faster 3.2: moving");
        check(RidingValues.gateKmh(4.0, 3.2, 1000, 1200) == 4.0, "push 4.0, faster 3.2: the higher");
        check(RidingValues.gateKmh(0.0, 0.0, 1000, 1200) == 0.0, "both 0: still");
        check(RidingValues.gateKmh(0.0, 3.2, 1000, 1000 + RidingValues.FAST_SPEED_FRESH_MS + 1) == 0.0, "a faster speed gone stale: the push alone");
        check(RidingValues.gateKmh(0.0, null, -1, 1200) == 0.0, "no faster speed: the push alone");
        check(RidingValues.gateKmh(null, 0.0, 1000, 1200) == null, "no push and a faster 0: still unknown (the stationary flag decides)");
        check(RidingValues.gateKmh(null, 2.0, 1000, 1200) == 2.0, "no push and a faster 2.0: moving");
    }

    /** Riding mode's 100 ms watcher: only with Volt in front, and not forever on a sample that no longer changes. */
    private static void watcher() {
        check(RidingValues.watchFastSpeed(true, 1000, 1100), "in front, a fresh sample: keep looking");
        check(!RidingValues.watchFastSpeed(false, 1000, 1100), "paused (Home, screen off): stop");
        check(!RidingValues.watchFastSpeed(true, 1000, 1000 + RidingValues.FAST_SPEED_FRESH_MS + 1), "the same sample for 1.5 s: stop");
        check(!RidingValues.watchFastSpeed(true, -1, 1100), "no sample: never starts");
    }

    /** The switch is an app preference: it travels in a backup. */
    private static void backup() throws Exception {
        check(BackupRegistry.rule("app_settings", FastSpeedReads.KEY) != null
                && BackupRegistry.rule("app_settings", FastSpeedReads.KEY).type == Boolean.class
                && BackupRegistry.PREFERENCES.equals(BackupRegistry.category("app_settings", FastSpeedReads.KEY)), "registered with App preferences");
        File root = Files.createTempDirectory("volt-faster-readings-backup-").toFile(); directories.add(root);
        BackupTestStore phone = BackupArchiveTest.phone(new File(root, "phone"));
        phone.put("app_settings", FastSpeedReads.KEY, true);
        byte[] backup = phone.export(Collections.singleton(BackupRegistry.PREFERENCES));
        BackupTestStore fresh = BackupArchiveTest.phone(new File(root, "fresh"));
        check(!fresh.preferences().get("app_settings").containsKey(FastSpeedReads.KEY), "fixture: off (absent) on a fresh phone");
        BackupArchive.Plan plan = fresh.plan(fresh.stage(backup), Collections.singleton(BackupRegistry.PREFERENCES), false, BackupArchiveTest.C);
        BackupTransaction.apply(fresh, plan);
        check(Boolean.TRUE.equals(fresh.preferences().get("app_settings").get(FastSpeedReads.KEY)), "restored: on");
    }

    private static void delete(File f) {
        File[] children = f.listFiles();
        if (children != null) for (File c : children) delete(c);
        f.delete();
    }
}
