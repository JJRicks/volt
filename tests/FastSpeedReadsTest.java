package com.jjricks.volt;

import java.io.File;
import java.nio.file.Files;
import java.util.*;

/**
 * Faster live readings (FastSpeedReads; Lab, 2.0.8 docket item 3): the 0x71 speed layout for 2585 on synthesized answers
 * shaped like the UT5 Ultra X's (Dec 8 2026: 14 bytes, byte 0 speed x10, byte 1 0x2A/0x2B, byte 9 0x3F), which models
 * get it, the read scheduler (cadence on the answer, the write-in-flight pause, the background pause, the miss, error,
 * layout and disagreement stops), unwrapping the byte that wraps every 25.6 km/h (the push sets the band, answers follow
 * on between pushes) on seeded rides shaped like the owner's Dec 8 capture (launches 10-25 km/h/s, braking 20-35 km/h/s,
 * pushes overtaking answers, a gap, a reconnect), Max counting the faster speed, riding mode showing the faster speed without recording it, its stillness gates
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
            pushAnchors();
            rides();
            braking();
            max();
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
        check(FastSpeedReads.unwrap(20.0, 59.0, 300) == 45.6, "20.0 300 ms after 59.0 under hard braking: 45.6");
        check(FastSpeedReads.unwrap(3.0, 3.2, 300) == 3.0, "walking pace: the byte as it is");
        check(FastSpeedReads.unwrap(0.1, 14.0, 1700) == null, "0.1 against 14.0 1.7 s earlier: 0.1 (braking) or 25.7 (a launch) are both reachable, so neither");
        check(FastSpeedReads.unwrap(12.8, 0.0, 100) == null, "12.8 within 100 ms of standing still: nothing reachable, so nothing");
        check(FastSpeedReads.reachKmh(300, false) == 11.5 && FastSpeedReads.reachKmh(300, true) == 14.5, "in 300 ms: up 4 + 25 km/h/s, down 4 + 35 km/h/s");
        check(FastSpeedReads.nearest(0.1, 24.0) == 25.7 && FastSpeedReads.nearest(2.8, 50.0) == 54.0 && FastSpeedReads.nearest(5.0, 0.0) == 5.0, "nearest(): the candidate closest to a speed");
        check(FastSpeedReads.PUSH_CHECK_KMH < FastSpeedReads.WRAP_KMH / 2, "the push check never admits a full wrap, whatever the push's age");
    }

    /** Faster readings apply at every speed (no cut-over): reads keep coming at 50 km/h. */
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
        stale.pushed(3.0, 3200); stale.asked(3250);
        check(stale.answered(0, answer(31, false), 3330) == 3.1, "an answer just after a push starts again");
        FastSpeedReads late = running(0);
        late.pushed(3.0, 0); late.asked(200);
        check(late.answered(0, answer(31, false), 300) == 3.1, "with no chain, an answer 300 ms after the push and right where it says: shown");
        FastSpeedReads far = running(0);
        far.pushed(3.0, 0); far.asked(200);
        check(far.answered(0, answer(80, false), 300) == null && far.stop() == FastSpeedReads.Stop.NONE, "but 5 km/h from it, 300 ms on, it could be the next band down from 33.6: followed, not shown");
        far.pushed(8.5, 1000); far.asked(1010);
        check(far.answered(0, answer(86, false), 1100) == 8.6, "until the next push confirms it");
        FastSpeedReads none = new FastSpeedReads();
        none.reset(LAYOUT); none.shown(0); none.asked(0);
        check(none.answered(0, answer(30, false), 100) == null, "no push at all yet: not used");
    }

    /** A byte that isn't the speed: pushes in a row that disagree stop the faster readings (DISAGREES). */
    private static void disagreement() {
        FastSpeedReads r = running(0);
        long t = 0;
        for (int i = 0; i < 3; i++) {
            t += 1000;
            r.pushed(13.0, t);
            r.asked(t + 10);
            check(r.answered(0, answer(0, false), t + 100) == null, "a byte stuck at 0 while the push says 13: not used (" + i + ")");
        }
        check(r.stop() == FastSpeedReads.Stop.DISAGREES && !r.wanted(true, true, true, t + 200), "three pushes in a row disagree: stopped, no more reads");
        FastSpeedReads once = running(0);
        once.pushed(13.0, 1000); once.asked(1010);
        once.answered(0, answer(0, false), 1100);
        once.pushed(13.0, 2000); once.asked(2010);
        check(once.answered(0, answer(130, false), 2100) == 13.0 && once.stop() == FastSpeedReads.Stop.NONE, "one disagreement then agreement: shown, no stop");
    }

    /** Review of 77667bf6 (F03, F04): the push sets the band; an answer older than the push never overrides it. */
    private static void pushAnchors() {
        // F03: a chain one band low (18.9 while the scooter does 44.5) meets a push: dropped at once, its sample cleared.
        FastSpeedReads r = running(0);
        r.pushed(18.0, 0);
        r.asked(10); check(r.answered(0, answer(185, false), 100) == 18.5, "fixture: 18.5 just after an 18.0 push");
        r.asked(300); check(r.answered(0, answer(189, false), 400) == 18.9, "fixture: the chain follows to 18.9");
        r.pushed(45.0, 600);
        check(r.sampleKmh() == null, "a push 26 km/h away from the chain carried to it: the chain's sample is cleared at once");
        r.asked(610);
        Double got = r.answered(0, answer(452 & 255, false), 700);
        check(got != null && got == 45.2, "the next answer takes the push's band: 45.2 (" + got + ")");
        // F04: a push lands between a read's ask and its answer: the answer isn't shown over it, but carries the chain.
        FastSpeedReads b = running(0);
        b.pushed(20.0, 0);
        b.asked(10); check(b.answered(0, answer(200, false), 100) == 20.0, "fixture: 20.0");
        b.asked(300);
        b.pushed(14.6, 350);
        check(b.answered(0, answer(146, false), 400) == null && b.sampleMs() == 100, "an answer asked before the push landed: not shown over it");
        b.asked(600);
        check(b.answered(0, answer(110, false), 700) == 11.0, "the next answer follows on: 11.0");
    }

    /** Max in riding mode counts the shown faster speed too (review F09): Max is never below the current speed. */
    private static void max() {
        RidingSpeed s = new RidingSpeed(0);
        s.accept(30.0, 1000);
        s.top(31.4);
        check(s.maxKmh() == 31.4, "a faster speed above the pushes raises Max: " + s.maxKmh());
        s.top(20.0);
        check(s.maxKmh() == 31.4, "and a lower one doesn't");
        RidingSpeed none = new RidingSpeed(0);
        none.top(12.0);
        check(none.maxKmh() == null, "before any push, Max stays empty");
    }

    /**
     * The probes that broke rounds 1 and 2 (a hard launch past 25.5 km/h, a push up to 1.5 s old): inside a ride the answers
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
        FastSpeedReads bare = running(0);
        bare.pushed(14.0, 0);
        bare.asked(1400);
        check(bare.answered(0, answer(1, false), 1500) == null && bare.stop() == FastSpeedReads.Stop.NONE, "a bare 0.1 against a 1.5 s old push: not used, no fault");
        bare.pushed(26.0, 1550);
        bare.asked(1560);
        check(bare.answered(0, answer(264 & 255, false), 1650) == 26.4, "the answer just after the next push starts again: 26.4");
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

    /** A seeded ride: launches at 10-25 km/h/s to 30-60 km/h, cruises, braking at 20-35 km/h/s, twice, then to a stop. */
    private static double[][] segments(Random rnd) {
        List<double[]> out = new ArrayList<>();
        double kmh = 0; long t = 1000;
        out.add(new double[]{t, 0});
        for (int i = 0; i < 2; i++) {
            double rise = 10 + rnd.nextInt(16), top = 30 + rnd.nextInt(31);
            t += (long) ((top - kmh) / rise * 1000); out.add(new double[]{t, rise}); kmh = top;
            t += 1000 + rnd.nextInt(1500); out.add(new double[]{t, 0});
            double fall = 20 + rnd.nextInt(16), low = i == 0 ? 5 + rnd.nextInt(11) : 0;
            t += (long) ((kmh - low) / fall * 1000); out.add(new double[]{t, -fall}); kmh = low;
            t += 500 + rnd.nextInt(1000); out.add(new double[]{t, 0});
        }
        return out.toArray(new double[0][]);
    }

    /**
     * A synthesized ride shaped like the owner's Dec 8 capture: a read asked when the previous answer lands but no sooner
     * than 300 ms after the previous ask, landing 100-450 ms after it and read on the scooter 10-60 ms before it lands (on
     * the capture the pushes and the answers lined up on their landings); pushes every 0.9-1.3 s carrying the speed up to
     * 200 ms before they land, so they overtake answers in flight. No reads in [gapFrom, gapTo); a reconnect at reconnectAt
     * (nothing for 2 s, then a new link). Returns {answers shown, answers, the longest run of shown speeds more than 6 km/h
     * off, shown speeds a wrap (12.8 km/h) or more off, the top speed shown, wraps crossed while shown}.
     */
    private static double[] ride(double[][] segments, long seed, long gapFrom, long gapTo, long reconnectAt) {
        Random rnd = new Random(seed * 7919);
        long endMs = (long) segments[segments.length - 1][0];
        FastSpeedReads r = new FastSpeedReads();
        r.reset(LAYOUT);
        long nextPush = 200 + rnd.nextInt(800), nextAsk = 0, land = -1, readAt = -1, askAt = -1, linkFrom = 0;
        int used = 0, answers = 0, run = 0, longest = 0, wraps = 0;
        double top = 0;
        Set<Integer> bands = new HashSet<>();
        for (long t = 0; t <= endMs; t += 10) {
            if (reconnectAt >= 0 && t == reconnectAt) { r.reset(LAYOUT); land = -1; linkFrom = t + 2000; nextAsk = linkFrom; nextPush = linkFrom + rnd.nextInt(1000); }
            r.shown(t);
            if (t >= linkFrom && t >= nextPush) {
                r.pushed(Math.round(truth(segments, t - rnd.nextInt(201)) * 10) / 10.0, t);
                nextPush = t + 900 + rnd.nextInt(401);
            }
            if (land >= 0 && t >= land) {
                double real = truth(segments, readAt);
                Double got = r.answered(0, answer((int) Math.round(real * 10) & 255, false), t);
                answers++;
                if (got != null) {
                    used++;
                    double off = Math.abs(got - real);
                    run = off > 6 ? run + 1 : 0;
                    longest = Math.max(longest, run);
                    if (off >= FastSpeedReads.WRAP_KMH / 2) wraps++;
                    top = Math.max(top, got);
                    bands.add((int) (real / FastSpeedReads.WRAP_KMH));
                }
                land = -1;
                nextAsk = Math.max(t, askAt + FastSpeedReads.PERIOD_MS);
            }
            boolean paused = t >= gapFrom && t < gapTo;
            if (t >= linkFrom && land < 0 && t >= nextAsk && !paused && r.due(r.wanted(true, true, true, t), false, t)) {
                r.asked(t);
                askAt = t; land = t + 100 + rnd.nextInt(351); readAt = land - 10 - rnd.nextInt(51);
            }
        }
        check(r.stop() == FastSpeedReads.Stop.NONE, "seed " + seed + ": the ride ends with the faster readings still running (" + r.stop() + ")");
        return new double[]{used, answers, longest, wraps, top, bands.size() - 1};
    }

    /**
     * Seeded rides: no shown speed more than 6 km/h off for more than one answer, never a wrap off, and most answers shown
     * (an answer two bands could explain waits for the next push; the push shows meanwhile).
     */
    private static void rides() {
        double shown = 0, all = 0;
        for (long seed = 1; seed <= 60; seed++) {
            double[][] segments = segments(new Random(seed));
            double[] ride = ride(segments, seed, -1, -1, -1);
            check(ride[2] <= 1, "seed " + seed + ": no shown speed more than 6 km/h off for more than one answer (" + (int) ride[2] + " in a row)");
            check(ride[3] == 0, "seed " + seed + ": no shown speed a wrap off (" + (int) ride[3] + ")");
            check(ride[5] >= 1, "seed " + seed + ": the ride crossed a wrap while shown");
            shown += ride[0]; all += ride[1];
            double[] gap = ride(segments, seed, 2500, 4500, -1);
            check(gap[2] <= 1 && gap[3] == 0, "seed " + seed + ": a 2 s gap in the reads, started again on a push (" + (int) gap[2] + ", " + (int) gap[3] + ")");
            double[] again = ride(segments, seed, -1, -1, 4000);
            check(again[2] <= 1 && again[3] == 0, "seed " + seed + ": a reconnect mid-ride (" + (int) again[2] + ", " + (int) again[3] + ")");
        }
        check(shown >= 0.4 * all, "rides: answers shown " + (int) shown + " of " + (int) all);
    }

    /** Hard braking (25-30 km/h per second) from 55 km/h: never a wrong speed shown, never a stop. */
    private static void braking() {
        for (double rate : new double[]{25, 28, 30}) {
            for (long step : new long[]{300, 450}) {
                FastSpeedReads r = running(0);
                r.pushed(55.0, 1000);
                for (long t = 1100; t <= 2000; t += 300) { r.asked(t - 100); r.answered(0, answer(550 & 255, false), t); }
                check(r.sampleKmh() != null && r.sampleKmh() == 55.0, "fixture: steady at 55.0");
                double kmh = 55.0;
                int shown = 0, asked = 0;
                for (long t = 2000 + step; kmh > 0; t += step) {
                    kmh = Math.max(0, 55.0 - rate * (t - 2000) / 1000.0);
                    if ((t - 2000) % 1000 < step) r.pushed(Math.round(Math.max(0, 55.0 - rate * (t - 2150) / 1000.0) * 10) / 10.0, t - 150);
                    r.asked(t - 100);
                    Double got = r.answered(0, answer((int) Math.round(kmh * 10) & 255, false), t);
                    asked++;
                    if (got != null) { shown++; check(Math.abs(got - kmh) <= 0.051, "braking at " + rate + " km/h/s, reads " + step + " ms apart: " + kmh + " shown as " + got); }
                }
                check(r.stop() == FastSpeedReads.Stop.NONE, "hard braking is no fault");
                check(step == 300 ? shown * 2 >= asked : shown >= 1, "braking at " + rate + ", " + step + " ms: " + shown + " of " + asked + " shown");
            }
        }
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
