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
 * pushes overtaking answers, a gap, a reconnect; three models of when the scooter reads the speed), the review of
 * b7251ffe's probes, Max taking only faster speeds a later push agreed with, the stillness gates' moving evidence, riding
 * mode showing the faster speed without recording it, its stillness gates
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
            probes();
            maxAgreed();
            maxNeverDips();
            movingEvidence();
            reconnect();
            unasked();
            shown();
            gates();
            heldLock();
            lateReply();
            lateOrder();
            lateMovingAfterStop();
            outOfOrderZero();
            ambiguousTimeout();
            ownersCertain();
            anyReplyResets();
            otherReads();
            modelLater();
            menu();
            watcher();
            backup();
            heldMaxRecreated();
            heldMaxThisSession();
            heldMaxMoving();
            menuSinceOpen();
            menuGateFresh();
            menuNeverLooser();
            menuPeak();
            learningTap();
            ringTop();
            averageAgreedPeak();
            lastShown();
            radioBoundary();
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
        long open = 1000 + FastSpeedReads.Late.LATE_MS;
        check(!r.due(true, false, 1000) && !r.due(true, false, open), "no read while it waits for its late answer (rule 2)");
        check(r.due(true, false, open + 1), "its window closed: the next read is due");
        long t = open + 1;
        r.asked(t); r.expire(t + 1000);
        r.answered(0, answer(0x10, false), t + 1100);
        check(r.answers() == 0 && r.due(true, false, t + 1100), "its late answer is its own (not counted as an answer), and the next read goes");
        r.asked(t + 1100); r.answered(0, answer(0x10, false), t + 1250);
        check(r.answers() == 1 && !r.outstanding(), "the read out's own answer");
        check(r.stop() == FastSpeedReads.Stop.NONE, "an answer resets the misses in a row");
        long s = t + 1550;
        for (int i = 0; i < FastSpeedReads.MISSES_TO_STOP; i++) {
            check(r.due(true, false, s), "the read at " + s);
            r.asked(s); r.expire(s + 1000); s += 1001 + FastSpeedReads.Late.LATE_MS;
        }
        check(r.stop() == FastSpeedReads.Stop.MISSES, "three misses in a row: stopped");
        r.shown(s);
        check(!r.wanted(true, true, true, s), "stopped for misses: no reads");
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
        double[] w = FastSpeedReads.window(10.0, 0, 100, 400, 500);
        check(w[0] == 10.0 - 4 - 35 * 0.5 && w[1] == 10.0 + 4 + 25 * 0.5, "window(): from the reference's ask to this landing, down at 35 and up at 25 km/h/s, plus 4: " + Arrays.toString(w));
        double[] back = FastSpeedReads.window(10.0, 400, 500, 0, 100);
        check(back[0] == 10.0 - 4 - 25 * 0.5 && back[1] == 10.0 + 4 + 35 * 0.5, "a reading taken before the reference: the same rates the other way round: " + Arrays.toString(back));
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
        check(far.answered(0, answer(80, false), 300) == 8.0 && far.stop() == FastSpeedReads.Stop.NONE, "5 km/h from it, 300 ms on: a launch reaches it and nothing reaches 33.6, so it is the one band: shown");
        FastSpeedReads two = running(0);
        two.pushed(12.0, 0); two.asked(500);
        check(two.answered(0, answer(10, false), 900) == null && two.stop() == FastSpeedReads.Stop.NONE, "1.0 against a 12.0 push 0.9 s old: braking reaches 1.0 and a launch reaches 26.6, so neither is shown");
        two.pushed(2.0, 1000); two.asked(1010);
        check(two.answered(0, answer(15, false), 1100) == 1.5, "until the next push leaves one band");
        FastSpeedReads none = new FastSpeedReads();
        none.reset(LAYOUT); none.shown(0); none.asked(0);
        check(none.answered(0, answer(30, false), 100) == null, "no push at all yet: not used");
    }

    /**
     * A byte that isn't the speed: pushes in a row that disagree stop the faster readings (DISAGREES). Each push counts once,
     * however many answers meet it (review of b7251ffe, F07, F08).
     */
    private static void disagreement() {
        FastSpeedReads r = running(0);
        long t = 0;
        for (int i = 0; i < 3; i++) {
            t += 1000;
            r.pushed(0.0, t);
            for (int k = 0; k < 3; k++) {
                r.asked(t + 10 + 100 * k);
                check(r.answered(0, answer(200, false), t + 100 + 100 * k) == null, "a byte stuck at 20.0 while the scooter stands: not used (" + i + "." + k + ")");
                if (i < 2) check(r.stop() == FastSpeedReads.Stop.NONE, "three answers against one push are one disagreeing push, not a stop (" + i + "." + k + ")");
            }
        }
        check(r.stop() == FastSpeedReads.Stop.DISAGREES && !r.wanted(true, true, true, t + 1000), "three pushes in a row disagree: stopped, no more reads");
        FastSpeedReads once = running(0);
        once.pushed(0.0, 1000); once.asked(1010);
        once.answered(0, answer(200, false), 1100);
        once.pushed(20.0, 2000); once.asked(2010);
        check(once.answered(0, answer(200, false), 2100) == 20.0 && once.stop() == FastSpeedReads.Stop.NONE, "one disagreement then agreement: shown, no stop");
        // An agreeing push between two disagreeing ones ends the run.
        FastSpeedReads run = running(0);
        long at = 0;
        for (double push : new double[]{0, 0, 20, 0, 0}) {
            at += 1000;
            run.pushed(push, at); run.asked(at + 10);
            run.answered(0, answer(200, false), at + 100);
        }
        check(run.stop() == FastSpeedReads.Stop.NONE, "two disagreeing pushes, an agreeing one, two more: no stop");
        // Garbage on a stop-and-go ride: a seeded random byte still stops the reads.
        FastSpeedReads junk = running(0);
        Random rnd = new Random(7);
        long time = 0;
        for (int i = 0; i < 60 && junk.stop() == FastSpeedReads.Stop.NONE; i++) {
            time += 1000;
            junk.pushed(i % 20 < 8 ? 0.0 : 20.0, time);
            for (int k = 0; k < 3; k++) { junk.asked(time + 10 + 300 * k); junk.answered(0, answer(rnd.nextInt(256), false), time + 150 + 300 * k); }
        }
        check(junk.stop() == FastSpeedReads.Stop.DISAGREES, "random bytes on a stop-and-go ride: stopped (" + junk.stop() + ", " + time + " ms)");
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

    /** RidingSpeed.top(): a faster speed a later push agreed with (FastSpeedReads.top) raises Max, never lowers it. */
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

    /** Feeds a probe's events: {"ask", t}, {"push", t, kmh}, {"ans", t, wire, real}; returns the most any shown answer was off. */
    private static double probe(FastSpeedReads r, Object[][] events, String name) {
        double worst = 0;
        for (Object[] e : events) {
            long t = ((Number) e[1]).longValue();
            switch ((String) e[0]) {
                case "ask": r.asked(t); break;
                case "push": r.pushed(((Number) e[2]).doubleValue(), t); break;
                default:
                    double wire = ((Number) e[2]).doubleValue(), real = ((Number) e[3]).doubleValue();
                    Double got = r.answered(0, answer((int) Math.round(wire * 10), false), t);
                    if (got != null) worst = Math.max(worst, Math.abs(got - real));
                    check(got == null || Math.abs(got - real) <= 0.15, name + ": at " + t + " wire " + wire + " (real " + real + ") shown as " + got);
            }
        }
        check(r.stop() == FastSpeedReads.Stop.NONE, name + ": no stop (" + r.stop() + ")");
        return worst;
    }

    /**
     * The review of b7251ffe's probes, event for event (its Probe.java, Probe2.java and the seeds 221 and 877 it replayed),
     * and the other seat's: a wrong band is never shown, and Max never takes one.
     */
    private static void probes() {
        // F04 (R3): a hard launch to 34 km/h turns into hard braking at once; carried at the launch's slope, the push let 57.4
        // through at a real 6.2. Windows hold whatever the slope does.
        FastSpeedReads launch = running(0);
        launch.top(0);
        probe(launch, new Object[][]{
                {"ask", 7710}, {"push", 7890, 8.0}, {"ans", 7940, 8.0, 8.0}, {"ask", 8010}, {"ans", 8190, 8.0, 8.0}, {"ask", 8310}, {"ans", 8470, 10.1, 10.1},
                {"ask", 8610}, {"push", 8810, 14.9}, {"ans", 8970, 20.4, 20.4}, {"ask", 8970}, {"ans", 9400, 4.5, 30.1}, {"ask", 9400}, {"ans", 9690, 8.6, 34.2},
                {"ask", 9700}, {"push", 9780, 31.7}, {"ans", 10090, 19.1, 19.1}, {"ask", 10090}, {"ans", 10480, 6.2, 6.2}, {"ask", 10480}, {"ans", 10660, 0.0, 0.0},
                {"push", 10880, 0.0}}, "launch then braking (Probe)");
        Double top = launch.top(0);
        check(top == null || top <= 34.2, "and Max's share stays at most the real top, 34.2: " + top);
        // F05 (R2): braking, then a quick relaunch: the push re-picks the band, and no slope from the wrong-band answer
        // before it carries the next one (1.3 was shown at a real 26.9).
        probe(running(0), new Object[][]{
                {"push", 1000, 30.0}, {"ask", 1700}, {"ans", 1900, 10.7, 10.7}, {"ask", 1900}, {"push", 2120, 16.3}, {"ans", 2200, 17.4, 17.4},
                {"ask", 2200}, {"ans", 2620, 1.3, 26.9}}, "a re-picked band (Probe2)");
        // Seed 877's events around the same re-pick, with the answer after it.
        probe(running(0), new Object[][]{
                {"push", 7650, 34.9}, {"ask", 7900}, {"ans", 8250, 19.5, 19.5}, {"ask", 8250}, {"push", 8620, 16.3}, {"ans", 8700, 17.4, 17.4},
                {"ask", 8700}, {"ans", 9120, 1.3, 26.9}, {"ask", 9120}, {"ans", 9450, 9.2, 34.8}, {"push", 9670, 38.5}}, "seed 877");
        // F07 (R4): steady 57, then braking at 30 km/h/s to 14: three answers against one push (seed 221) are no stop.
        probe(running(0), new Object[][]{
                {"push", 47230, 57.0}, {"ask", 47300}, {"ans", 47600, 57.0 - 51.2, 57.0}, {"ask", 47930}, {"ans", 48220, 3.0, 28.6}, {"push", 48230, 29.1},
                {"ask", 48230}, {"ans", 48560, 18.2, 18.2}, {"ask", 48560}, {"ans", 48890, 14.1, 14.1}, {"ask", 48890}, {"ans", 49090, 14.1, 14.1},
                {"push", 49150, 14.1}}, "seed 221");
        // F07 (the other seat): riding mode opens 400 ms after a zero push, a launch at 20 km/h/s: no stop before the next push.
        probe(running(0), new Object[][]{
                {"push", 0, 0.0}, {"ask", 400}, {"ans", 550, 11.0, 11.0}, {"ask", 550}, {"ans", 850, 17.0, 17.0}, {"ask", 850}, {"ans", 1150, 23.0, 23.0},
                {"push", 1200, 22.0}}, "a launch against one zero push");
        // F03 (the other seat): a launch at 20 km/h/s turns into braking at 35 with no push in between: 11.2 is never 36.8.
        probe(running(0), new Object[][]{
                {"push", 300, 15.0}, {"ask", 310}, {"ans", 400, 15.0, 15.0}, {"ask", 400}, {"ans", 700, 21.0, 21.0}, {"ask", 700}, {"ans", 1000, 27.0, 27.0},
                {"ask", 1000}, {"ans", 1450, 11.2, 11.2}, {"push", 1600, 6.0}}, "a reversal between pushes");
    }

    /**
     * Review of b7251ffe, F14 and F13 (R1): Max takes a shown faster speed only once the next push agrees with it, never one
     * a push drops, and never one from before the riding session opened; the Max shown is never below the speed on screen,
     * without keeping it.
     */
    private static void maxAgreed() {
        FastSpeedReads r = running(0);
        check(r.top(0) == null, "nothing agreed yet");
        r.pushed(30.0, 0);
        r.asked(10); check(r.answered(0, answer(314 & 255, false), 100) == 31.4, "fixture: 31.4 shown");
        check(r.top(0) == null, "shown, but no push has agreed yet: not Max's");
        r.pushed(31.0, 1000);
        check(r.top(0) == 31.4, "the next push agrees: Max's share is 31.4 (" + r.top(0) + ")");
        check(r.top(500) == null, "a riding session opened later (another since) starts again: nothing of the old link's");
        r.asked(1010); r.answered(0, answer(320 & 255, false), 1100);
        r.pushed(31.5, 2000);
        check(r.top(500) == 32.0, "and takes what lands after it: 32.0 (" + r.top(500) + ")");
        // A shown speed the next push disagrees with is dropped, never Max's.
        FastSpeedReads d = running(0);
        d.top(0);
        d.pushed(20.0, 0);
        d.asked(10); check(d.answered(0, answer(200, false), 100) == 20.0, "fixture: 20.0 shown");
        d.pushed(60.0, 1000);
        check(d.top(0) == null && d.sampleKmh() == null, "a push no ride can reach from it: dropped, its sample cleared, not Max's");
        // An unsure or an older-than-the-push answer is never Max's.
        FastSpeedReads u = running(0);
        u.top(0);
        u.pushed(12.0, 0); u.asked(500);
        check(u.answered(0, answer(10, false), 900) == null, "fixture: 1.0 or 26.6, unsure");
        u.pushed(14.0, 1000);
        check(u.top(0) == null, "an unsure answer never reaches Max");
        // Riding mode: the Max shown is never below the faster speed on screen, and doesn't keep it.
        RidingValues v = new RidingValues();
        v.sample(RidingValues.SPEED_KEY, 30.0, 0x92, 1000);
        v.fastSpeed(33.0, 1300);
        check(v.shownMaxKmh(30.0, 1350) == 33.0, "a faster 33.0 on screen over a Max of 30.0: 33.0");
        check(v.shownMaxKmh(35.0, 1350) == 35.0, "a higher Max stays");
        v.sample(RidingValues.SPEED_KEY, 29.0, 0x92, 2000);
        check(v.shownMaxKmh(30.0, 2050) == 30.0, "a newer push on screen: back to the session's Max (never kept)");
        v.fastSpeed(33.0, 2300);
        check(v.shownMaxKmh(30.0, 2300 + RidingValues.FAST_SPEED_FRESH_MS + 1) == 30.0, "an expired faster speed: not counted");
        check(v.shownMaxKmh(null, 2400) == null, "no Max before the first push stays none");
    }

    /**
     * Review of 90f90eb0, F10: the Max riding mode shows never goes down between pushes. It keeps the highest faster speed
     * shown since the latest push, not the one on screen now; only a push that disagrees takes it back to the session's.
     */
    private static void maxNeverDips() {
        // The review's example: a session Max of 30.0 from pushes, faster 33.0 then 31.5 before the next push.
        RidingValues v = new RidingValues();
        v.sample(RidingValues.SPEED_KEY, 30.0, 0x92, 1000);
        v.fastSpeed(33.0, 1300);
        check(v.shownMaxKmh(30.0, 1350) == 33.0, "a new top of 33.0 on screen: Max 33.0");
        v.fastSpeed(31.5, 1600);
        check(v.shownMaxKmh(30.0, 1650) == 33.0, "a lower 31.5 next: Max stays 33.0 (" + v.shownMaxKmh(30.0, 1650) + ")");
        v.fastSpeed(32.2, 1900);
        check(v.shownMaxKmh(30.0, 1950) == 33.0, "and 32.2: still 33.0");
        // The next push agrees: the session's Max takes 33.0 (FastSpeedReads.top), so nothing moves.
        v.sample(RidingValues.SPEED_KEY, 32.0, 0x92, 2000);
        check(v.shownMaxKmh(33.0, 2050) == 33.0, "an agreeing push: 33.0, now the session's");
        v.fastSpeed(32.5, 2300);
        check(v.shownMaxKmh(33.0, 2350) == 33.0, "a lower faster speed after it: 33.0");

        // A push that disagrees: the one correction, back to the session's Max at that push, then no dip until the next.
        RidingValues d = new RidingValues();
        d.sample(RidingValues.SPEED_KEY, 30.0, 0x92, 1000);
        d.fastSpeed(33.0, 1300); d.shownMaxKmh(30.0, 1350);
        d.fastSpeed(31.5, 1600);
        check(d.shownMaxKmh(30.0, 1650) == 33.0, "fixture: 33.0 held");
        d.sample(RidingValues.SPEED_KEY, 29.0, 0x92, 2000);
        check(d.shownMaxKmh(30.0, 2050) == 30.0, "a disagreeing push: back to the session's 30.0, never kept");
        d.fastSpeed(31.0, 2300);
        check(d.shownMaxKmh(30.0, 2350) == 31.0, "a new faster top over it: 31.0");
        d.fastSpeed(30.4, 2600);
        check(d.shownMaxKmh(30.0, 2650) == 31.0, "a lower one after it: 31.0 held");
        d.sample(RidingValues.SPEED_KEY, 30.0, 0x92, 3000);
        check(d.shownMaxKmh(31.0, 3050) == 31.0, "the next push agrees: 31.0, the session's");
        // A faster speed older than the latest push isn't shown, so it never reaches Max.
        d.fastSpeed(40.0, 2900);
        check(d.shownMaxKmh(31.0, 3100) == 31.0, "an answer older than the push: not shown, not Max (" + d.shownMaxKmh(31.0, 3100) + ")");

        // Zero and unsure answers, and the faster speed ageing out, don't take a shown top away before the next push.
        RidingValues z = new RidingValues();
        z.sample(RidingValues.SPEED_KEY, 30.0, 0x92, 1000);
        z.fastSpeed(33.0, 1300);
        check(z.shownMaxKmh(30.0, 1350) == 33.0, "fixture: 33.0 shown");
        z.fastSpeed(0.0, 1600);
        check(z.shownMaxKmh(30.0, 1650) == 33.0, "a faster 0: Max stays 33.0 (" + z.shownMaxKmh(30.0, 1650) + ")");
        z.fastSpeed(null, 1900);
        check(z.shownMaxKmh(30.0, 1950) == 33.0, "an unsure answer (dropped): Max stays 33.0 (" + z.shownMaxKmh(30.0, 1950) + ")");
        check(z.shownMaxKmh(30.0, 1300 + RidingValues.FAST_SPEED_FRESH_MS + 500) == 33.0, "the faster speed aged out, no push yet: still 33.0");
        check(z.shownMaxKmh(35.0, 3000) == 35.0, "a higher session Max always shows");
        z.sample(RidingValues.SPEED_KEY, 29.0, 0x92, 3100);
        check(z.shownMaxKmh(30.0, 3150) == 30.0, "the next push (disagreeing): the session's 30.0");
        // A peak counts only for the push it was shown over: the one after the next starts again.
        z.fastSpeed(30.5, 3400);
        check(z.shownMaxKmh(30.0, 3450) == 30.5, "a new faster top: 30.5");
        z.sample(RidingValues.SPEED_KEY, 28.0, 0x92, 4100);
        check(z.shownMaxKmh(30.0, 4150) == 30.0, "another disagreeing push: 30.0, the old 33.0 not back");

        // A new riding session starts with no shown peak: only its own Max.
        RidingValues n = new RidingValues();
        n.sample(RidingValues.SPEED_KEY, 20.0, 0x92, 1000);
        check(n.shownMaxKmh(20.0, 1050) == 20.0, "a new session: its own Max, nothing of the last one's 33.0");
        check(n.shownMaxKmh(null, 1100) == null, "no Max yet stays none");

        // With FastSpeedReads deciding what shows and what Max agrees to, as riding mode wires them (refresh): the Max shown
        // over a ride never goes down between pushes, and goes up as soon as a higher speed shows.
        FastSpeedReads r = running(0);
        r.top(0);
        RidingValues w = new RidingValues();
        double pushMax = 0;
        // {time, 1 for a push or 0 for a faster answer, km/h}
        double[][] ride = {{0, 1, 30.0}, {300, 0, 33.0}, {600, 0, 31.5}, {900, 0, 32.2}, {1000, 1, 32.5}, {1300, 0, 34.0},
                {1600, 0, 33.6}, {1900, 0, 33.0}, {2000, 1, 33.5}, {2300, 0, 30.0}, {2600, 0, 29.0}, {3000, 1, 29.0}};
        Double last = null;
        for (double[] e : ride) {
            long t = (long) e[0];
            if (e[1] == 1) {
                r.pushed(e[2], t); w.sample(RidingValues.SPEED_KEY, e[2], 0x92, t); pushMax = Math.max(pushMax, e[2]);
                last = null;
            } else {
                r.asked(t - 200);
                check(r.answered(0, answer((int) Math.round(e[2] * 10) & 255, false), t) != null, "fixture: " + e[2] + " shown at " + t);
            }
            w.fastSpeed(r.sampleKmh(), r.sampleMs());
            Double top = r.top(0);
            Double shown = w.shownMaxKmh(top == null ? pushMax : Math.max(pushMax, top), t + 10);
            check(shown != null && (last == null || shown >= last), "t=" + t + ": Max " + shown + " never below the " + last + " shown since the push");
            last = shown;
        }
        check(last == 34.0, "the ride's Max: 34.0, agreed by the push at 2000 (" + last + ")");
    }

    /**
     * Review of b7251ffe, F06 and F11 (R5): every answer whose byte isn't 0 is moving evidence for the stillness gates, sure
     * or not, kept through a refused, dropped or disagreeing read until it ages out. It only ever adds moving.
     */
    private static void movingEvidence() {
        // A push of 0, a faster 0, then 11.0 before the next push: unsure (0.5 s from 0 reaches 11.0, and maybe not), but moving.
        FastSpeedReads r = running(0);
        r.pushed(0.0, 0);
        r.asked(10); check(r.answered(0, answer(0, false), 100) == 0.0, "fixture: a faster 0");
        r.asked(300); r.answered(0, answer(110, false), 650);
        check(r.movingKmh() != null && r.movingKmh() >= 11.0 && r.movingMs() == 650, "11.0 on the wire: moving at 11.0 or more (" + r.movingKmh() + ")");
        Double gate = RidingValues.gateKmh(0.0, r.sampleKmh(), r.sampleMs(), r.movingKmh(), r.movingMs(), 700);
        check(gate != null && gate >= 11.0 && !RidingFrames.still(true, gate), "the gate counts it: not still (" + gate + ")");
        // Unsure: the byte itself is the floor.
        FastSpeedReads u = running(0);
        u.pushed(12.0, 0); u.asked(500);
        check(u.answered(0, answer(10, false), 900) == null && u.movingKmh() == 1.0 && u.movingMs() == 900, "an unsure 1.0 (or 26.6): moving at 1.0 at least");
        // A refused read after it: stopped, the sample gone, the evidence kept until it ages out.
        FastSpeedReads x = running(0);
        x.pushed(0.0, 0);
        x.asked(10); x.answered(0, answer(32, false), 300);
        check(x.movingKmh() == 3.2, "fixture: 3.2 moving");
        x.asked(300); x.answered(1, new byte[0], 400);
        check(x.stop() == FastSpeedReads.Stop.REFUSED && x.sampleKmh() == null && x.movingKmh() == 3.2 && x.movingMs() == 300, "a refused read: stopped, the evidence kept");
        check(RidingValues.gateKmh(0.0, x.sampleKmh(), x.sampleMs(), x.movingKmh(), x.movingMs(), 1000) == 3.2, "the gate still says moving");
        check(RidingValues.gateKmh(0.0, x.sampleKmh(), x.sampleMs(), x.movingKmh(), x.movingMs(), 300 + RidingValues.FAST_SPEED_FRESH_MS + 1) == 0.0, "until it ages out");
        // A disagreeing read: the chain dropped, the evidence kept; a 0 byte after it doesn't clear it (0 may be 25.6).
        FastSpeedReads d = running(0);
        d.pushed(0.0, 0);
        d.asked(10); d.answered(0, answer(200, false), 100);
        check(d.sampleKmh() == null && d.movingKmh() == 20.0, "20.0 against a stand: disagrees, but the wheel turns");
        d.asked(100); d.answered(0, answer(0, false), 1600);
        check(d.movingKmh() == 20.0 && d.movingMs() == 100, "a 0 byte later keeps the last moving evidence");
        // Only ever more moving: never below the round-4 gate (the push, or a fresh faster speed above it), null only when it was.
        Random rnd = new Random(11);
        for (int i = 0; i < 2000; i++) {
            Double push = rnd.nextInt(4) == 0 ? null : rnd.nextInt(3) * 1.0;
            Double fast = rnd.nextInt(3) == 0 ? null : rnd.nextInt(30) / 10.0;
            Double moving = rnd.nextInt(3) == 0 ? null : rnd.nextInt(30) / 10.0;
            long fastMs = rnd.nextInt(3000), movingMs = rnd.nextInt(3000), now = 1500 + rnd.nextInt(1500);
            Double before = RidingValues.gateKmh(push, fast, fastMs, null, -1, now), after = RidingValues.gateKmh(push, fast, fastMs, moving, movingMs, now);
            check(before == null ? after == null : after != null && after >= before, "the gate only adds moving: " + before + " -> " + after);
        }
        check(RidingValues.gateKmh(null, null, -1, 3.0, 1000, 1200) == null, "no push and no faster speed: still unknown (the stationary flag decides; it never says stopped)");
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
    private static double[] ride(double[][] segments, long seed, long gapFrom, long gapTo, long reconnectAt) { return ride(segments, seed, gapFrom, gapTo, reconnectAt, 'A'); }
    /**
     * The same, with the review's three models of when the scooter reads an answer's speed (review of b7251ffe): A 10-60 ms
     * before it lands, B anywhere between the ask and the landing, C 20-80 ms after the ask. Also returns, at [6], how far
     * Max's share (top()) ends above the ride's real top speed.
     */
    private static double[] ride(double[][] segments, long seed, long gapFrom, long gapTo, long reconnectAt, char model) {
        Random rnd = new Random(seed * 7919);
        long endMs = (long) segments[segments.length - 1][0];
        FastSpeedReads r = new FastSpeedReads();
        r.reset(LAYOUT);
        r.top(0);
        double realTop = 0;
        long nextPush = 200 + rnd.nextInt(800), nextAsk = 0, land = -1, readAt = -1, askAt = -1, linkFrom = 0;
        int used = 0, answers = 0, run = 0, longest = 0, wraps = 0;
        double top = 0;
        Set<Integer> bands = new HashSet<>();
        for (long t = 0; t <= endMs; t += 10) {
            realTop = Math.max(realTop, truth(segments, t));
            if (reconnectAt >= 0 && t == reconnectAt) { r.reset(LAYOUT); r.top(0); land = -1; linkFrom = t + 2000; nextAsk = linkFrom; nextPush = linkFrom + rnd.nextInt(1000); }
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
                askAt = t; land = t + 100 + rnd.nextInt(351);
                readAt = model == 'A' ? land - 10 - rnd.nextInt(51) : model == 'B' ? t + 20 + rnd.nextInt((int) (land - t - 29)) : t + 20 + rnd.nextInt(61);
            }
        }
        check(r.stop() == FastSpeedReads.Stop.NONE, "seed " + seed + ": the ride ends with the faster readings still running (" + r.stop() + ")");
        Double agreed = r.top(0);
        return new double[]{used, answers, longest, wraps, top, bands.size() - 1, agreed == null ? 0 : agreed - realTop};
    }

    /**
     * Seeded rides, in each of the three read-time models: no shown speed more than 6 km/h off, never a wrap off, Max's share
     * never above the real top speed, never a stop; most rides cross a wrap while shown, and a fair share of the answers is
     * shown (an answer two bands could explain is never shown; the push shows meanwhile).
     */
    private static void rides() {
        for (char model : new char[]{'A', 'B', 'C'}) {
            double shown = 0, all = 0;
            int crossed = 0;
            for (long seed = 1; seed <= 60; seed++) {
                double[][] segments = segments(new Random(seed));
                double[] ride = ride(segments, seed, -1, -1, -1, model);
                check(ride[2] == 0 && ride[3] == 0, model + " seed " + seed + ": no shown speed more than 6 km/h off (" + (int) ride[2] + ", " + (int) ride[3] + " a wrap off)");
                check(ride[6] <= 0.2, model + " seed " + seed + ": Max's share at most the real top speed (" + ride[6] + " above)");
                if (ride[5] >= 1) crossed++;
                shown += ride[0]; all += ride[1];
                double[] gap = ride(segments, seed, 2500, 4500, -1, model);
                check(gap[2] == 0 && gap[3] == 0 && gap[6] <= 0.2, model + " seed " + seed + ": a 2 s gap in the reads, started again on a push (" + (int) gap[2] + ", " + (int) gap[3] + ")");
                double[] again = ride(segments, seed, -1, -1, 4000, model);
                check(again[2] == 0 && again[3] == 0 && again[6] <= 0.2, model + " seed " + seed + ": a reconnect mid-ride (" + (int) again[2] + ", " + (int) again[3] + ")");
            }
            check(crossed >= 45, model + ": rides that crossed a wrap while shown: " + crossed + " of 60");
            check(shown >= 0.3 * all, model + ": answers shown " + (int) shown + " of " + (int) all);
        }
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
        check(RidingValues.gateKmh(0.0, 3.2, 1000, null, -1, 1200) == 3.2, "push 0, a fresh faster 3.2: moving");
        check(RidingValues.gateKmh(4.0, 3.2, 1000, null, -1, 1200) == 4.0, "push 4.0, faster 3.2: the higher");
        check(RidingValues.gateKmh(0.0, 0.0, 1000, null, -1, 1200) == 0.0, "both 0: still");
        check(RidingValues.gateKmh(0.0, 3.2, 1000, null, -1, 1000 + RidingValues.FAST_SPEED_FRESH_MS + 1) == 0.0, "a faster speed gone stale: the push alone");
        check(RidingValues.gateKmh(0.0, null, -1, null, -1, 1200) == 0.0, "no faster speed: the push alone");
        check(RidingValues.gateKmh(null, 0.0, 1000, null, -1, 1200) == null, "no push and a faster 0: still unknown (the stationary flag decides)");
        check(RidingValues.gateKmh(null, 2.0, 1000, null, -1, 1200) == 2.0, "no push and a faster 2.0: moving");
    }

    /**
     * Review of #1019, finding 2: a queued riding-mode Lock carries a latched "still" (LatchedCondition over the stillness
     * gate). A 0x71 answer showing movement must close it at once, because that evidence ages out (1.5 s) long before the
     * zero push does (3 s): looked at only on pushes and at transmission, the Lock would go out on the stale zero push.
     */
    private static void heldLock() throws Exception {
        Telemetry telemetry = new Telemetry();
        FastSpeedReads r = running(0);
        telemetry.accept(0x91, new byte[]{0, 72, 1, 0, 38, 3, 12, 30, 15, 100}, 1_000);
        r.pushed(0.0, 1_000);
        final long[] now = {1_000};
        // RidingScreen.still(): the stationary flag and the gate's speed, the 0x71 moving evidence included.
        java.util.function.BooleanSupplier still = () -> RidingFrames.still(true,
                RidingValues.gateKmh(telemetry.liveSpeedKmh(now[0]), r.sampleKmh(), r.sampleMs(), r.movingKmh(), r.movingMs(), now[0]));
        LatchedCondition looked = new LatchedCondition(still), unlooked = new LatchedCondition(still);
        check(looked.holds() && unlooked.holds(), "the tap while stopped: held, and still holds");
        // The 0x71 answer: 8.0 km/h, no push lands, and the write's callback takes 1.5-3.5 s.
        r.asked(1_100); now[0] = 1_400; r.answered(0, answer(80, false), now[0]);
        check(!still.getAsBoolean(), "fixture: the answer's moving evidence makes the gate say moving");
        check(!looked.holds(), "the look after the answer closes the held Lock");
        now[0] = 1_400 + RidingValues.FAST_SPEED_FRESH_MS + 1;
        check(telemetry.liveSpeedKmh(now[0]) != null && still.getAsBoolean(), "fixture: at the send the evidence aged out and the zero push is still fresh");
        check(unlooked.holds(), "fixture: never looked at after the answer, the Lock would go out on the stale zero push");
        check(!looked.holds(), "looked at after the answer: it stays closed, the Lock never goes out");
        // The wiring: every 0x71 answer taken is followed by that look, before anything returns.
        String ble = new String(Files.readAllBytes(new File("src/com/jjricks/volt/BleController.java").toPath()), java.nio.charset.StandardCharsets.UTF_8);
        String fast = ble.substring(ble.indexOf("private boolean fastFrame(Protocol.Frame f){"), ble.indexOf("if(cmd==0x90&&", ble.indexOf("private boolean fastFrame(Protocol.Frame f){")));
        int taken = fast.indexOf("fastReads.answered(");
        int look = fast.indexOf("lookAtHeldChange();", taken);
        check(taken > 0 && look > taken && fast.indexOf("return", taken) < 0, "fastFrame looks at the held change after every 0x71 answer it takes");
    }

    /**
     * The iPhone port's review of #1019 (round 2, finding 3; F14): the scooter's 0x71 answers carry no sequence number. A read
     * while stopped times out, the next is sent as the scooter moves off, the old read's late zero lands, then the moving
     * answer. The late zero must not take the newer read's place: else the moving answer finds no read out, is dropped, and a
     * Lock queued on a slow write goes out on the stale stopped push. BleController hands every 0x71 reply to answered() and
     * looks at the held change after each one.
     */
    private static void lateReply() throws Exception {
        Telemetry telemetry = new Telemetry();
        FastSpeedReads r = running(0);
        telemetry.accept(0x91, new byte[]{0, 72, 1, 0, 38, 3, 12, 30, 15, 100}, 1_000);
        r.pushed(0.0, 1_000);
        final long[] now = {1_000};
        java.util.function.BooleanSupplier still = () -> RidingFrames.still(true,
                RidingValues.gateKmh(telemetry.liveSpeedKmh(now[0]), r.sampleKmh(), r.sampleMs(), r.movingKmh(), r.movingMs(), now[0]));
        LatchedCondition lock = new LatchedCondition(still);
        check(lock.holds(), "the Lock tapped while stopped: held");
        r.asked(1_050);
        check(r.expire(2_050) && !r.outstanding(), "the read while stopped goes unanswered for 1 s: a miss");
        check(!r.due(true, false, 2_100) && !r.send(true, false, 2_100), "no newer read while it waits for its late answer (rule 2)");
        now[0] = 2_150;
        check(r.answered(0, answer(0, false), now[0]) == null, "its late zero lands: not shown");
        check(lock.holds(), "fixture: a zero says nothing new; the Lock still waits");
        check(r.send(true, false, 2_150) && r.outstanding(), "the late zero closes its window: the newer read goes and waits for its own answer");
        now[0] = 2_250;
        r.answered(0, answer(60, false), now[0]);
        check(r.movingKmh() != null && r.movingKmh() >= 6.0 && r.movingMs() == 2_250, "the moving answer is the newer read's and taken: moving evidence (" + r.movingKmh() + ")");
        check(!lock.holds(), "the look after it closes the held Lock");
        now[0] = 2_250 + RidingValues.FAST_SPEED_FRESH_MS + 1;
        check(telemetry.liveSpeedKmh(now[0]) != null && still.getAsBoolean(), "fixture: at the send the moving evidence aged out and the zero push is still fresh");
        check(!lock.holds(), "so the Lock never goes out on the stale stopped push");

        // A late answer one band fits is still never shown (it is older than the read now out), nor Max's, nor the check's.
        FastSpeedReads s = running(0);
        s.top(0);
        s.pushed(3.0, 2_000);
        s.asked(900); s.expire(1_900);
        check(s.answered(0, answer(30, false), 2_150) == null && s.sampleKmh() == null && s.checkKmh() == null, "a late 3.0 (one band fits): not shown, not judged");
        check(s.movingKmh() != null && s.movingKmh() == 3.0 && s.movingMs() == 2_150, "but its nonzero byte is moving evidence");
        check(s.send(true, false, 2_150), "fixture: the newer read goes");
        Double own = s.answered(0, answer(32, false), 2_250);
        check(own != null && own == 3.2 && s.sampleKmh() == 3.2, "the newer read's own 3.2 is shown");
        s.pushed(3.3, 2_900);
        check(s.top(0) != null && s.top(0) == 3.2, "Max takes the shown 3.2 the push agreed with, never the late one: " + s.top(0));

        // The wiring: every 0x71 reply reaches answered() and the look, whether or not a read is out.
        String ble = new String(Files.readAllBytes(new File("src/com/jjricks/volt/BleController.java").toPath()), java.nio.charset.StandardCharsets.UTF_8);
        int start = ble.indexOf("private boolean fastFrame(Protocol.Frame f){");
        String fast = ble.substring(start, ble.indexOf("if(cmd==0x90&&", start));
        check(fast.contains("if(cmd==FastSpeedReads.CMD){") && !fast.contains("fastReads.outstanding()"), "fastFrame takes every 0x71 reply, not only one that finds a read out");
    }

    /** The order rules around a late answer (FastSpeedReads.Late), at their edges. */
    private static void lateOrder() {
        // A really lost answer: no read goes while its window is open; once it closes, the next answer is the read out's.
        FastSpeedReads r = running(0);
        r.asked(0); r.expire(1_000);
        long open = 1_000 + FastSpeedReads.Late.LATE_MS;
        check(!r.due(true, false, open) && !r.send(true, false, open), "no read while its window is open");
        r.pushed(3.0, open);
        check(r.send(true, false, open + 1), "the window closed: the next read goes");
        Double next = r.answered(0, answer(32, false), open + 150);
        check(next != null && next == 3.2, "its answer is its own and shown: " + next);
        check(r.reads() == 2 && r.answers() == 1 && r.misses() == 1, "counted: " + r.summary());
        // A scooter that never answers still stops after MISSES_TO_STOP.
        FastSpeedReads silent = running(0);
        for (long t = 0; t < 21_000; t += 7_001) { check(silent.send(true, false, t), "the read at " + t); silent.expire(t + 1_000); }
        check(silent.stop() == FastSpeedReads.Stop.MISSES, "three misses in a row: stopped");
        // A new link forgets the windows.
        FastSpeedReads n = running(0);
        n.asked(0); n.expire(1_000); n.reset(LAYOUT); n.shown(1_000); n.pushed(3.0, 1_000);
        check(n.send(true, false, 1_050), "a new link waits for no late answer");
        check(n.answered(0, answer(30, false), 1_150) != null, "and the answer is the read out's");
        // A late refusal or a late answer of another length stops the reads, as the read out's would.
        FastSpeedReads x = running(0);
        x.asked(0); x.expire(1_000);
        x.answered(2, new byte[0], 1_100);
        check(x.stop() == FastSpeedReads.Stop.REFUSED, "a late refusal: stopped");
        FastSpeedReads y = running(0);
        y.asked(0); y.expire(1_000);
        y.answered(0, Arrays.copyOf(answer(30, false), 12), 1_100);
        check(y.stop() == FastSpeedReads.Stop.LAYOUT, "a late answer of 12 bytes: stopped");
        // Nobody's answer (the connection's probe): not ours, never a stop, but its nonzero byte is moving evidence.
        FastSpeedReads u = running(0);
        check(u.answered(0, answer(50, false), 200) == null && u.answers() == 0 && u.movingKmh() == 5.0 && u.movingMs() == 200, "an answer nobody here asked for: moving evidence only");
        u.answered(1, new byte[0], 300);
        check(u.stop() == FastSpeedReads.Stop.NONE, "and its refusal isn't ours");
        // FastVerify's raw-byte hand-over (#1031, speedRead): every answer of ours, a late one included, gives its byte once,
        // with its own read's ask time, in order; one nobody here asked for gives nothing (and never the previous byte again).
        FastSpeedReads f = running(0);
        f.asked(100); f.expire(1_100);
        f.answered(0, answer(5, false), 1_200);
        check(f.wireKmh() != null && f.wireKmh() == 0.5 && f.answerAskedMs() == 100, "the late byte, with the timed-out read's ask time: " + f.wireKmh() + " @" + f.answerAskedMs());
        check(f.send(true, false, 1_200), "fixture: the next read goes");
        f.answered(0, answer(6, false), 1_300);
        check(f.wireKmh() != null && f.wireKmh() == 0.6 && f.answerAskedMs() == 1_200, "then the newer read's own byte and ask time");
        f.answered(0, answer(7, false), 1_400);
        check(f.wireKmh() == null, "a reply nobody here asked for: nothing for the check");
        FastSpeedReads fv = running(0);
        fv.showing(false); fv.asked(0); fv.expire(1_000);
        fv.answered(0, answer(5, false), 1_100);
        check(fv.wireKmh() != null && fv.wireKmh() == 0.5, "verifying: the late byte still reaches the check");
        // Verifying: no moving evidence from a late answer either.
        FastSpeedReads v = running(0);
        v.showing(false); v.asked(0); v.expire(1_000);
        v.answered(0, answer(50, false), 1_100);
        check(v.movingKmh() == null, "verifying: a late answer gives no moving evidence");
    }

    /**
     * BleController's 0x71 loop on a scripted scooter, for the order rules (review of 079416b1): every 10 ms the replies due
     * land in time order and the pushes due land; every 50 ms riding mode says it shows, then expire(), due() and send()
     * (fastTick, pump). Each read's reply lands after its own delay; plan(n, askMs) gives read n's {delay ms (a multiple of
     * 10; -1: lost), tenths on the wire, status}. Every reply answered() shows must be the newest read's own (the scooter's
     * truth): else wrong names the first one that wasn't.
     */
    static final class Line71 {
        final FastSpeedReads r;
        final java.util.function.BiFunction<Integer, Long, long[]> plan;
        /** Each read sent: {asked, lands (-1: lost), tenths, status}. */
        final List<long[]> reads = new ArrayList<>();
        final TreeMap<Long, List<Integer>> landing = new TreeMap<>();
        final TreeMap<Long, Double> pushes = new TreeMap<>();
        /** Each shown answer: {landed, km/h, read n}. */
        final List<double[]> shown = new ArrayList<>();
        String wrong;
        java.util.function.LongConsumer each = t -> { };
        Line71(FastSpeedReads r, java.util.function.BiFunction<Integer, Long, long[]> plan) { this.r = r; this.plan = plan; }
        Line71 push(long ms, double kmh) { pushes.put(ms, kmh); return this; }
        Line71 run(long from, long to) {
            for (long t = from; t <= to; t += 10) {
                List<Integer> land = landing.remove(t);
                if (land != null) for (int n : land) {
                    long[] read = reads.get(n);
                    Double kmh = r.answered((int) read[3], read[3] == 0 ? answer((int) read[2] & 255, false) : new byte[0], t);
                    if (kmh == null) continue;
                    shown.add(new double[]{t, kmh, n});
                    if (n != reads.size() - 1 && wrong == null)
                        wrong = "read " + n + "'s reply (asked at " + read[0] + ") shown at " + t + " as " + kmh + " while read " + (reads.size() - 1) + " was out";
                }
                Double push = pushes.get(t);
                if (push != null) r.pushed(push, t);
                if (t % 50 == 0) {
                    r.shown(t);
                    r.expire(t);
                    if (r.due(r.wanted(true, true, true, t), false, t) && r.send(true, false, t)) {
                        long[] p = plan.apply(reads.size(), t);
                        long lands = p[0] < 0 ? -1 : t + p[0];
                        reads.add(new long[]{t, lands, p[1], p.length > 2 ? p[2] : 0});
                        if (lands >= 0) landing.computeIfAbsent(lands, k -> new ArrayList<>()).add(reads.size() - 1);
                    }
                }
                each.accept(t);
            }
            return this;
        }
    }

    /**
     * Review of 079416b1, F07 (P1; rule 1): every 0x71 reply whose byte isn't 0 is moving evidence whenever it lands, after
     * any stop too. Reads go unanswered until they stop (MISSES) while a Lock waits behind a slow write; a moving reply then
     * lands late: it must close the held Lock, or the Lock goes out on the stale stopped push.
     */
    private static void lateMovingAfterStop() throws Exception {
        byte[] still91 = {0, 72, 1, 0, 38, 3, 12, 30, 15, 100};
        Telemetry telemetry = new Telemetry();
        FastSpeedReads r = running(0);
        telemetry.accept(0x91, still91, 1_000);
        r.pushed(0.0, 1_000);
        final long[] now = {1_000};
        java.util.function.BooleanSupplier still = () -> RidingFrames.still(true,
                RidingValues.gateKmh(telemetry.liveSpeedKmh(now[0]), r.sampleKmh(), r.sampleMs(), r.movingKmh(), r.movingMs(), now[0]));
        LatchedCondition lock = new LatchedCondition(still);
        check(lock.holds(), "the Lock tapped while stopped: held");
        // Three reads unanswered, each waiting out its late window: the third miss in a row stops the reads.
        r.asked(0); r.expire(1_000);
        r.asked(7_100); r.expire(8_100);
        r.asked(14_200); r.expire(15_200);
        check(r.stop() == FastSpeedReads.Stop.MISSES, "fixture: three misses in a row stop the reads");
        telemetry.accept(0x91, still91, 15_000); r.pushed(0.0, 15_000);
        now[0] = 15_300;
        r.answered(0, answer(60, false), now[0]);
        check(r.movingKmh() != null && r.movingKmh() >= 6.0 && r.movingMs() == 15_300, "the third read's late moving reply, after the stop: moving evidence (" + r.movingKmh() + ")");
        check(!lock.holds(), "the look after it closes the held Lock");
        now[0] = 15_300 + RidingValues.FAST_SPEED_FRESH_MS + 1;
        check(telemetry.liveSpeedKmh(now[0]) != null && still.getAsBoolean() && !lock.holds(), "so the Lock never goes out on the stale stopped push");
        // Its window closed, a moving reply nobody here asked for: still evidence.
        r.answered(0, answer(70, false), 30_000);
        check(r.movingKmh() == 7.0 && r.movingMs() == 30_000, "stopped, a reply nobody here asked for: moving evidence");
        // After a refusal and after a wrong length: the next reply that reads a byte is evidence.
        FastSpeedReads x = running(0);
        x.asked(0); x.answered(1, new byte[0], 100);
        check(x.stop() == FastSpeedReads.Stop.REFUSED, "fixture: refused");
        x.answered(0, answer(50, false), 400);
        check(x.movingKmh() != null && x.movingKmh() == 5.0 && x.movingMs() == 400, "refused, then a moving reply: evidence (" + x.movingKmh() + ")");
        FastSpeedReads y = running(0);
        y.asked(0); y.answered(0, Arrays.copyOf(answer(30, false), 12), 100);
        check(y.stop() == FastSpeedReads.Stop.LAYOUT, "fixture: a wrong length");
        y.answered(0, answer(40, false), 400);
        check(y.movingKmh() != null && y.movingKmh() == 4.0, "a wrong length, then a moving reply of the layout's length: evidence (" + y.movingKmh() + ")");
        y.answered(0, Arrays.copyOf(answer(90, false), 12), 500);
        check(y.movingKmh() == 4.0 && y.movingMs() == 400, "one of another length reads no byte: nothing");
        // The reads no longer wanted (the switch off, riding mode closed): a reply still counts.
        FastSpeedReads z = running(0);
        check(!z.wanted(false, true, true, 100), "fixture: the switch off");
        z.answered(0, answer(30, false), 100);
        check(z.movingKmh() != null && z.movingKmh() == 3.0, "the switch off: a moving reply is still evidence");
        // While the check still decides whether the byte is the speed (verifying), no reply is evidence (as before).
        FastSpeedReads v = running(0);
        v.showing(false); v.asked(0); v.answered(1, new byte[0], 100);
        v.answered(0, answer(50, false), 200);
        check(v.movingKmh() == null, "verifying: no evidence, stopped or not");
        // The reviewers' chain: lost, answered, lost, answered, then a read whose moving reply comes late, while a Lock waits.
        Telemetry t2 = new Telemetry();
        FastSpeedReads c = new FastSpeedReads();
        c.reset(LAYOUT);
        final long[] at = {0};
        LatchedCondition held = new LatchedCondition(() -> RidingFrames.still(true,
                RidingValues.gateKmh(t2.liveSpeedKmh(at[0]), c.sampleKmh(), c.sampleMs(), c.movingKmh(), c.movingMs(), at[0])));
        Line71 line = new Line71(c, (n, ask) -> n == 0 || n == 2 ? new long[]{-1, 0} : n == 4 ? new long[]{1_500, 80} : n < 4 ? new long[]{150, 0} : new long[]{150, 80});
        for (long p = 0; p <= 60_000; p += 1_000) line.push(p, 0.0);
        boolean[] closed = {false};
        line.each = t -> {
            at[0] = t;
            if (t % 1_000 == 0) t2.accept(0x91, still91, t);
            if (line.reads.size() >= 4 && !closed[0]) closed[0] = !held.holds();
        };
        t2.accept(0x91, still91, 0);
        check(held.holds(), "the Lock tapped while stopped: held");
        line.run(0, 60_000);
        check(line.reads.size() >= 5, "fixture: five reads went: " + line.reads.size());
        check(closed[0], "the late moving reply closed the held Lock: " + c.summary());
    }

    /**
     * Review of 079416b1, F06 (rule 2): a read while stopped times out and a newer one would go as the scooter moves off; if
     * the newer read's 10 km/h landed first and the old zero second, the zero was shown as the newer read's: 0 km/h while
     * moving. No read goes while an older read's late window is open, so the order is never in doubt.
     */
    private static void outOfOrderZero() {
        FastSpeedReads r = new FastSpeedReads();
        r.reset(LAYOUT);
        Line71 line = new Line71(r, (n, ask) -> n == 0 ? new long[]{1_300, 0} : new long[]{100, 100}).push(0, 0.0).push(1_000, 0.0).run(0, 2_500);
        for (double[] s : line.shown) check(!(s[0] >= 1_100 && s[1] == 0.0), "the old zero is never shown once the scooter moved: " + s[1] + " at " + (long) s[0]);
        check(line.wrong == null, "only the read out's own reply is shown: " + line.wrong);
        check(r.sampleKmh() != null && r.sampleKmh() == 10.0, "the moving speed is shown: " + r.sampleKmh());
        check(line.reads.get(1)[0] >= 1_300, "the newer read went only once the old zero had landed: " + line.reads.get(1)[0]);
    }

    /**
     * Review of 079416b1, F04 (rule 2): A times out and B goes; A's late reply lands while B is out, so B's owner is in doubt;
     * B times out too and C goes; B's 6 km/h then landed as C's and was shown over a newer stopped push.
     */
    private static void ambiguousTimeout() {
        FastSpeedReads r = new FastSpeedReads();
        r.reset(LAYOUT);
        Line71 line = new Line71(r, (n, ask) -> n <= 1 ? new long[]{1_400, 60} : n == 2 ? new long[]{600, 0} : new long[]{150, 0})
                .push(0, 6.0).push(1_000, 6.0).push(1_950, 0.0).push(2_950, 0.0).push(3_950, 0.0).run(0, 6_000);
        check(line.wrong == null, "a late reply is never shown as a newer read's: " + line.wrong);
        for (double[] s : line.shown) check(s[1] == 0.0 || s[0] < 1_950, "nothing moving shown over the newer stopped push: " + s[1] + " at " + (long) s[0]);
    }

    /**
     * Rule 2 on seeded rides, pushes every second: under stress (replies 1-4 s late 10%, 4-6.5 s late 5%, lost 5%) every
     * reply shown is the read out's own; on a clean link (the Ultra X on Dec 8: every 0x71 answered, the longest in 454 ms)
     * the rate is as before; with 1% late and 1% lost it stays near it (a lost reply holds the reads for its window).
     */
    private static void ownersCertain() {
        double[] stress = rides(200, 0.05, 0.10, 0.05);
        double[] clean = rides(50, 0, 0, 0);
        double[] mild = rides(100, 0.01, 0.01, 0);
        check(clean[0] >= 2.8, "a clean link: " + clean[0] + " reads/s");
        check(mild[0] >= 0.75 * clean[0], "1% late, 1% lost: " + mild[0] + " reads/s (clean " + clean[0] + ")");
        check(stress[0] >= 0.75, "under stress the reads go on: " + stress[0] + " reads/s, " + stress[1] + " shown/s");
    }
    /** Seeded rides as ownersCertain() says: {reads/s, shown/s}; checks every shown reply is the read out's own. */
    private static double[] rides(int seeds, double lost, double late, double veryLate) {
        long reads = 0, shown = 0, ms = 0;
        for (int seed = 1; seed <= seeds; seed++) {
            Random rnd = new Random(seed);
            FastSpeedReads r = new FastSpeedReads();
            r.reset(LAYOUT);
            java.util.function.LongToDoubleFunction truth = t -> { long c = t % 40_000; return c < 5_000 ? 0 : c < 15_000 ? (c - 5_000) * 0.0025 : c < 25_000 ? 25 : c < 30_000 ? 25 - (c - 25_000) * 0.005 : 0; };
            Line71 line = new Line71(r, (n, ask) -> {
                double u = rnd.nextDouble();
                long d = u < lost ? -1 : u < lost + late ? 1_000 + rnd.nextInt(300) * 10 : u < lost + late + veryLate ? 4_000 + rnd.nextInt(250) * 10 : 100 + rnd.nextInt(36) * 10;
                return new long[]{d, Math.round(truth.applyAsDouble(ask + 60) * 10)};
            });
            for (long p = 0; p <= 60_000; p += 1_000) line.push(p, Math.round(truth.applyAsDouble(p - 100) * 10) / 10.0);
            line.run(0, 60_000);
            check(line.wrong == null, "seed " + seed + ": " + line.wrong);
            check(r.stop() == FastSpeedReads.Stop.NONE || r.stop() == FastSpeedReads.Stop.MISSES, "seed " + seed + ": no other stop: " + r.summary());
            reads += line.reads.size(); shown += line.shown.size(); ms += 60_000;
        }
        return new double[]{reads * 1000.0 / ms, shown * 1000.0 / ms};
    }

    /**
     * Review of 079416b1, F05 (rule 4): any reply received resets the misses in a row (the scooter is answering). Lost,
     * answered, lost, answered, lost (and lost, lost, answered, answered, lost) never stop the reads; a reply nobody here
     * asked for resets them too.
     */
    private static void anyReplyResets() {
        long[] lost = {-1, 0}, ok = {150, 30};
        for (long[][] pattern : new long[][][]{{lost, ok, lost, ok, lost}, {lost, lost, ok, ok, lost}}) {
            FastSpeedReads r = running(0);
            Line71 line = new Line71(r, (n, ask) -> n < pattern.length ? pattern[n] : ok);
            line.run(0, 60_000);
            check(line.reads.size() > pattern.length && r.stop() == FastSpeedReads.Stop.NONE, "scattered losses never stop the reads: " + r.summary());
        }
        FastSpeedReads u = running(0);
        u.asked(0); u.expire(1_000);
        u.asked(7_100); u.expire(8_100);
        u.answered(0, answer(30, false), 16_000);
        u.asked(16_100); u.expire(17_100);
        check(u.stop() == FastSpeedReads.Stop.NONE, "two misses, a reply nobody here asked for, a miss: still reading");
        FastSpeedReads s = running(0);
        s.asked(0); s.expire(1_000);
        s.answered(0, answer(30, false), 2_000);
        s.asked(2_050); s.expire(3_050);
        s.asked(9_100); s.expire(10_100);
        check(s.stop() == FastSpeedReads.Stop.NONE, "a miss, its late answer, two misses: still reading");
        s.asked(16_200); s.expire(17_200);
        check(s.stop() == FastSpeedReads.Stop.MISSES, "three misses with no reply between them still stop the reads");
    }

    /**
     * Rule 2 with another sender's 0x71 (a diagnostics refresh, the connection's own probe): no two 0x71 reads cross. One
     * that meets ours out joins it (it doesn't go; our reply serves both), one that meets ours waiting for its late answer
     * doesn't go either, and one that goes makes ours wait for its reply or its window (ANSWER_TIMEOUT_MS + LATE_MS). Its
     * reply is nobody's here: moving evidence only.
     */
    private static void otherReads() throws Exception {
        FastSpeedReads r = running(0);
        r.asked(0);
        check(r.other(50) == FastSpeedReads.Other.JOIN, "ours out: it joins ours");
        check(r.answered(0, answer(30, false), 150) != null && r.answers() == 1, "and our reply is ours");
        r.asked(300); r.expire(1_300);
        check(r.other(1_400) == FastSpeedReads.Other.SKIP, "ours waiting for its late answer: it doesn't go");
        check(!r.due(true, false, 1_400), "and ours waits too");
        r.answered(0, answer(30, false), 1_500);
        check(r.due(true, false, 1_500), "the late answer closes the window");
        check(r.other(1_550) == FastSpeedReads.Other.SEND, "nothing of ours out or waiting: it goes");
        check(!r.due(true, false, 1_600) && !r.send(true, false, 1_600) && !r.outstanding(), "ours waits for its reply");
        long answers = r.answers();
        r.pushed(4.0, 1_600);
        check(r.answered(0, answer(40, false), 1_700) == null && r.answers() == answers && r.sampleKmh() != null && r.sampleKmh() == 3.0, "its reply is nobody's here: not shown");
        check(r.movingKmh() == 4.0 && r.movingMs() == 1_700, "but its nonzero byte is moving evidence");
        check(r.due(true, false, 1_700), "then ours goes");
        check(r.other(2_000) == FastSpeedReads.Other.SEND && r.other(2_100) == FastSpeedReads.Other.SEND, "two go");
        r.answered(0, answer(40, false), 2_200);
        check(!r.due(true, false, 2_250), "one reply: ours still waits for the other");
        r.answered(0, answer(40, false), 2_300);
        check(r.due(true, false, 2_300), "both replies: ours goes");
        check(r.other(3_000) == FastSpeedReads.Other.SEND, "one goes and is never answered");
        long until = 3_000 + FastSpeedReads.ANSWER_TIMEOUT_MS + FastSpeedReads.Late.LATE_MS;
        check(!r.due(true, false, until) && r.due(true, false, until + 1), "ours waits out its timeout and window: " + until);
        r.other(until + 100); r.reset(LAYOUT); r.shown(until + 100);
        check(r.due(true, false, until + 100), "a new link waits for nothing");
        // The wiring: pump asks other() for every 0x71 that isn't our read going as ours.
        String ble = new String(Files.readAllBytes(new File("src/com/jjricks/volt/BleController.java").toPath()), java.nio.charset.StandardCharsets.UTF_8);
        int pump = ble.indexOf("private void pump(){");
        String p = ble.substring(pump, ble.indexOf("private boolean admitQueuedMutation(){", pump));
        check(p.contains("if(!fastReads.send(fastReads.wanted(fastEnabled(),fastReady(),fastSpeedForeground(),now()),fastWriteBusy(),now())&&(!shared||fastReads.other(now())!=FastSpeedReads.Other.SEND)){pump();return;}}"),
                "our queued read that doesn't go as ours goes only as another sender's that may (shared)");
        check(p.contains("else if(frame.length==7&&cmd==FastSpeedReads.CMD){fastLink();if(fastReads.other(now())!=FastSpeedReads.Other.SEND){pump();return;}}"),
                "another sender's 0x71 joins ours or waits out our late window, on this link's state");
    }

    /**
     * Review of 692bf814, F01 (rule 1): fastLink() runs at the radio too (pump), so on a profile with no saved model the speed
     * layout can be set before the scooter is identified; with faster readings off nothing set it again, and a moving 0x71
     * reply (a compatibility check's, in riding mode while a Lock waits) was no evidence. The layout is set again when the
     * model becomes known (remember(), READY) and whenever a 0x71 reply finds none (fastSpeedModel()).
     */
    private static void modelLater() throws Exception {
        DeviceDescriptor unknown = DeviceDescriptor.of("", "", 0, null, false, DeviceDescriptor.Transport.STANDARD, 0);
        DeviceDescriptor ultraX = DeviceDescriptor.of("Q2585ZZ9US7777777", "25852", 1000, null, false, DeviceDescriptor.Transport.STANDARD, 0);
        FastSpeedReads r = new FastSpeedReads();
        r.reset(ModelRegistry.rideReadSpeed(unknown));
        check(!r.supported(), "fixture: the connection's first 0x71 went before the scooter was identified: no layout");
        r.answered(0, answer(60, false), 1_000);
        check(r.movingKmh() == null, "fixture: no layout, no moving evidence");
        r.layout(ModelRegistry.rideReadSpeed(ultraX));
        r.answered(0, answer(60, false), 5_000);
        check(r.movingKmh() != null && r.movingKmh() == 6.0 && r.movingMs() == 5_000, "the model known: a moving 0x71 reply is moving evidence");
        // The wiring: faster readings off, nothing else sets the layout on this link.
        String ble = new String(Files.readAllBytes(new File("src/com/jjricks/volt/BleController.java").toPath()), java.nio.charset.StandardCharsets.UTF_8);
        check(ble.contains("private void fastSpeedModel(){if(fastGeneration==generation)fastReads.layout(fastSpeedLayout());}"), "the layout again from the model known now, on this link's reads");
        check(ble.contains("state=State.READY;fastSpeedModel();"), "when the model becomes known (remember(), READY)");
        int frame = ble.indexOf("private boolean fastFrame(Protocol.Frame f){");
        String fast = ble.substring(frame, ble.indexOf("private void event(", frame));
        int speed = fast.indexOf("if(cmd==FastSpeedReads.CMD){");
        int model = fast.indexOf("if(!fastReads.supported())fastSpeedModel();", speed);
        check(speed > 0 && model > speed && model < fast.indexOf("fastReads.answered(", speed), "and at every 0x71 reply that finds no layout, before answered()");
        int early = ble.indexOf("private void fastEarly(Protocol.Frame f){");
        String e = early < 0 ? "" : ble.substring(early, ble.indexOf("\n    private ", early));
        check(e.contains("if(!fastReads.supported())fastSpeedModel();"), "before READY too");
    }

    /**
     * Review of #1019, finding 1: the tune menu's and the still-learning sheet's close rule (4 mph) and change gate read the
     * faster speed riding mode shows while it is fresh, not only the pushes' peak, and never let through a change the
     * push-only rule refused.
     */
    private static void menu() throws Exception {
        double close = RidingFrames.MENU_CLOSE_KMH;
        // Pulling away: a fresh faster 7.0 km/h while the newest push is under 4 mph.
        Double kmh = RidingFrames.menuKmh(true, 3.0, 7.0, 1_000, 1_200);
        check(kmh != null && kmh >= close, "push peak 3.0, a fresh faster 7.0: at the close speed (" + kmh + ")");
        RidingFrames.PickerSheet sheet = new RidingFrames.PickerSheet();
        check(sheet.open(true) && !sheet.accept(kmh) && sheet.update(kmh) && !sheet.isOpen(), "the change is refused and the menu closes");
        check(RidingFrames.menuKmh(true, null, 7.0, 1_000, 1_200) == 7.0, "no push since the last look: the faster speed alone closes it");
        check(RidingFrames.menuKmh(true, 3.0, 7.0, 1_000, 1_000 + RidingValues.FAST_SPEED_FRESH_MS + 1) == 3.0, "a faster speed gone stale: the push peak");
        check(RidingFrames.menuKmh(true, 3.0, null, -1, 1_200) == 3.0, "no faster readings: the push peak, as before");
        check(RidingFrames.menuKmh(true, null, 0.0, 1_000, 1_200) == null, "a faster 0 and no push: no speed, as before");
        check(RidingFrames.menuKmh(false, 3.0, 7.0, 1_000, 1_200) == null, "disconnected: no speed, as before");
        check(RidingFrames.menuKmh(true, 9.0, 2.0, 1_000, 1_200) == 9.0, "a lower faster speed never lowers the push peak");
        // Never through where the push-only rule refused: the same or a higher speed, null only when it was null.
        Random rnd = new Random(1019);
        for (int i = 0; i < 4000; i++) {
            boolean connected = rnd.nextInt(5) != 0;
            Double peak = rnd.nextInt(4) == 0 ? null : rnd.nextInt(120) / 10.0;
            Double fast = rnd.nextInt(3) == 0 ? null : rnd.nextInt(120) / 10.0;
            long fastMs = rnd.nextInt(3) == 0 ? -1 : rnd.nextInt(3000), now = 1500 + rnd.nextInt(2000);
            Double before = RidingFrames.menuKmh(connected, peak), after = RidingFrames.menuKmh(connected, peak, fast, fastMs, now);
            RidingFrames.PickerSheet a = new RidingFrames.PickerSheet(), b = new RidingFrames.PickerSheet();
            a.open(true); b.open(true);
            check(before == null || after != null && after >= before, "only ever higher: " + before + " -> " + after);
            check(a.accept(before) || !b.accept(after), "never accepted where the push peak refused: " + before + " -> " + after);
        }
        // The wiring: the menu, the sheet and a rebuilt screen's reopening read it.
        String screen = new String(Files.readAllBytes(new File("src/com/jjricks/volt/RidingScreen.java").toPath()), java.nio.charset.StandardCharsets.UTF_8);
        check(screen.contains("RidingFrames.menuKmh(ble.connected(), ble.telemetry.takeSpeedPeak(now), ble.takeFastSpeedPeak(now), now, now)"), "the close rule and change gate (liveKmh) take the faster speed");
        check(screen.contains("RidingValues.gateKmh(ble.telemetry.liveSpeedKmh(now), ble.fastSpeedKmh(), ble.fastSpeedMs(), null, -1, now)"), "a rebuilt screen reopens the menu only under the close speed, the faster speed included");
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

    /**
     * Review of #1015, F01: the held faster peak (Max never dips between pushes) carries over when the activity is recreated
     * inside a push gap (a theme change), as the rest of the riding session does (RidingSession.Resume), until the next push.
     */
    private static void heldMaxRecreated() {
        RidingSession s = new RidingSession("p", null, 500);
        s.values.sample(RidingValues.SPEED_KEY, 30.0, 0x92, 1000);
        s.values.fastSpeed(33.0, 1300);
        check(s.values.shownMaxKmh(30.0, 1350) == 33.0, "fixture: 33.0 shown over a Max of 30.0");
        s.values.fastSpeed(31.5, 1600);
        check(s.values.shownMaxKmh(30.0, 1650) == 33.0, "fixture: 33.0 held under a faster 31.5");
        // Through the saved state's own arrays, as MainActivity saves and restores them.
        RidingSession.Resume r = s.resume();
        RidingSession.Resume saved = RidingSession.Resume.of(r.profileId(), r.openedMs(), r.distance(), r.speed(), r.autoEnds(), r.linkSeen(), r.leave(), r.heldMax());
        RidingSession again = new RidingSession("p", null, 1700, saved, 0);
        check(again.values.shownMaxKmh(30.0, 1700) == 33.0, "recreated, before its first feed: Max 33.0 (" + again.values.shownMaxKmh(30.0, 1700) + ")");
        again.values.sample(RidingValues.SPEED_KEY, 30.0, 0x92, 1000);
        again.values.fastSpeed(31.5, 1600);
        check(again.values.shownMaxKmh(30.0, 1750) == 33.0, "recreated, the same push fed again: Max still 33.0 (" + again.values.shownMaxKmh(30.0, 1750) + ")");
        again.values.fastSpeed(32.0, 1900);
        check(again.values.shownMaxKmh(30.0, 1950) == 33.0, "a lower faster speed after it: 33.0");
        again.values.sample(RidingValues.SPEED_KEY, 29.0, 0x92, 2000);
        check(again.values.shownMaxKmh(30.0, 2050) == 30.0, "the next push (disagreeing): back to the session's 30.0, never kept");
        // Only the same riding session takes it: a fresh open, another scooter, or a peak from a later time doesn't.
        RidingSession fresh = new RidingSession("p", null, 1700);
        fresh.values.sample(RidingValues.SPEED_KEY, 30.0, 0x92, 1000);
        check(fresh.values.shownMaxKmh(30.0, 1750) == 30.0, "a new riding mode: its own Max");
        RidingSession other = new RidingSession("q", null, 1700, saved, 0);
        other.values.sample(RidingValues.SPEED_KEY, 30.0, 0x92, 1000);
        check(other.values.shownMaxKmh(30.0, 1750) == 30.0, "another scooter's saved state: not taken");
        RidingSession.Resume later = RidingSession.Resume.of("p", 500, r.distance(), r.speed(), 0, true, null, new double[]{33.0, 9_000, Double.NaN});
        RidingSession future = new RidingSession("p", null, 1700, later, 0);
        future.values.sample(RidingValues.SPEED_KEY, 30.0, 0x92, 1000);
        check(future.values.shownMaxKmh(30.0, 1750) == 30.0, "a held push time after now (another boot): ignored");
        RidingSession.Resume bad = RidingSession.Resume.of("p", 500, r.distance(), r.speed(), 0, true, null, new double[]{33.0});
        check(new RidingSession("p", null, 1700, bad, 0).values.shownMaxKmh(30.0, 1700) == 30.0, "another shape: ignored");
        check(RidingSession.Resume.of("p", 500, r.distance(), r.speed(), 0, true, null).heldMax() == null, "an older save without it: none");
        RidingValues none = new RidingValues();
        none.sample(RidingValues.SPEED_KEY, 30.0, 0x92, 1000);
        check(none.shownMaxKmh(30.0, 1050) == 30.0 && none.heldMax() == null, "nothing held: nothing to save");
    }

    /**
     * Review of #1015, F02: a faster speed from the riding session just closed (landed before this one opened) is neither
     * shown nor held as the new session's Max; the next one after opening is.
     */
    private static void heldMaxThisSession() {
        RidingSession s = new RidingSession("p", null, 2000);
        s.values.sample(RidingValues.SPEED_KEY, 30.0, 0x92, 1000);
        s.values.fastSpeed(33.0, 1900);
        check(s.values.shownMaxKmh(30.0, 2050) == 30.0, "a faster 33.0 that landed before opening: not Max (" + s.values.shownMaxKmh(30.0, 2050) + ")");
        check(s.values.shownSpeed(2050).kmh == 33.0, "but shown while fresh, as a push from then would be (review of #1027, F06)");
        s.values.fastSpeed(31.5, 2200);
        check(s.values.shownMaxKmh(30.0, 2250) == 31.5 && s.values.shownSpeed(2250).kmh == 31.5, "the first one after opening: shown, and Max 31.5");
        RidingSession at = new RidingSession("p", null, 2000);
        at.values.sample(RidingValues.SPEED_KEY, 30.0, 0x92, 1000);
        at.values.fastSpeed(33.0, 2000);
        check(at.values.shownMaxKmh(30.0, 2050) == 33.0, "one landing as it opens counts (FastSpeedReads.top's line)");
    }

    /** Review of #1015, F03: a faster speed under Max's moving line (1 km/h) is shown, but never held as Max. */
    private static void heldMaxMoving() {
        RidingValues v = new RidingValues();
        v.sample(RidingValues.SPEED_KEY, 0.0, 0x92, 1000);
        v.fastSpeed(0.8, 1300);
        check(v.shownSpeed(1350).kmh == 0.8, "fixture: 0.8 shown");
        check(v.shownMaxKmh(0.0, 1350) == 0.0, "a crawl of 0.8: Max stays 0 (" + v.shownMaxKmh(0.0, 1350) + ")");
        v.sample(RidingValues.SPEED_KEY, 0.0, 0x92, 2000);
        check(v.shownMaxKmh(0.0, 2050) == 0.0, "and no drop at the next push");
        v.fastSpeed(RidingSpeed.MOVING_KMH, 2300);
        check(v.shownMaxKmh(0.0, 2350) == RidingSpeed.MOVING_KMH, "at the line: held, as the session's Max would take it");
        RidingSpeed speed = new RidingSpeed(0);
        speed.accept(0.0, 1000);
        speed.top(0.8);
        check(speed.maxKmh() == 0.0, "the session's own rule: no Max under the line");
    }

    /**
     * Review of #1022, F01, as #1027 F01 settled it: opening the menu looks once (edit()), so a push from before it opened
     * never counts against it; a faster answer still fresh (1.5 s) always does, as on main, so the change gate is never
     * looser. Once that answer ages out, nothing from before the opening counts.
     */
    private static void menuSinceOpen() {
        FastSpeedReads r = running(0);
        r.asked(10);
        check(r.answered(0, answer(70, false), 100) == 7.0, "fixture: a faster 7.0 shown");
        r.pushed(0.0, 400);
        // The menu opens at 500: its look takes everything so far.
        r.takePeak(500);
        RidingFrames.PickerSheet sheet = new RidingFrames.PickerSheet();
        check(sheet.open(true), "fixture: open");
        Double kmh = RidingFrames.menuKmh(true, 0.0, r.takePeak(1000), 1000, 1000);
        check(kmh != null && kmh == 7.0 && !sheet.accept(kmh), "the 7.0 from before it opened, still fresh: a change is refused (" + kmh + ")");
        // Aged out (1.5 s after it landed), it no longer counts.
        RidingFrames.PickerSheet later = new RidingFrames.PickerSheet();
        check(later.open(true), "fixture: open");
        kmh = RidingFrames.menuKmh(true, 0.0, r.takePeak(100 + RidingValues.FAST_SPEED_FRESH_MS + 1), 1700, 1700);
        check(!later.update(kmh) && later.accept(kmh) && later.isOpen(), "aged out: it stays open and takes changes (" + kmh + ")");
        // One after it opened closes it.
        r.pushed(0.0, 1705);
        r.asked(1710);
        check(r.answered(0, answer(70, false), 1800) == 7.0, "fixture: a faster 7.0 after opening");
        kmh = RidingFrames.menuKmh(true, null, r.takePeak(1900), 1900, 1900);
        check(later.update(kmh) && !later.isOpen(), "a faster 7.0 after it opened closes it (" + kmh + ")");
    }

    /**
     * Review of #1027, F01 (failing first at d4d6dc5d): in the stopped controls' 2 s hold, a fresh faster 7 km/h answer over
     * an older zero push; the tune menu opens (its opening look) and an option changes before the next answer lands. The
     * change gate (menuChangeAllowed: liveKmh, then the sheet's update and accept) must refuse it, as main's rule did.
     */
    private static void menuGateFresh() {
        FastSpeedReads r = running(0);
        r.pushed(0.0, 50);
        r.asked(60);
        check(r.answered(0, answer(70, false), 100) == 7.0, "fixture: a faster 7.0 over the zero push");
        RidingFrames.PickerSheet sheet = new RidingFrames.PickerSheet();
        check(sheet.open(true), "fixture: the menu opens in the controls' hold");
        r.takePeak(300); // edit()'s opening look
        // A change at 500, no answer since: menuChangeAllowed's own look.
        Double kmh = RidingFrames.menuKmh(true, null, r.takePeak(500), 500, 500);
        boolean closes = sheet.update(kmh);
        boolean accepted = sheet.accept(kmh);
        check(!accepted, "a change with a fresh faster 7.0 on screen is refused (look " + kmh + ")");
        check(closes && !sheet.isOpen(), "and the menu closes, as on main");
        // A second look in the same window sees it again: looks never use up the fresh sample.
        check(r.takePeak(600) == 7.0 && r.takePeak(700) == 7.0, "every look sees the fresh 7.0");
    }

    /**
     * Review of #1027, F01: on seeded random rides (answers, pushes, refused and dropped answers, verifying, a new layout,
     * looks at any time), every look of the close rule and change gate is at least main's rule at that moment (the push
     * peak, or the newest faster sample while fresh when higher: #1022), and a change it accepts main's would too.
     */
    private static void menuNeverLooser() {
        Random rnd = new Random(1027);
        int looks = 0, refusedByFast = 0;
        for (int ride = 0; ride < 400; ride++) {
            FastSpeedReads f = running(0);
            long t = 0;
            for (int step = 0; step < 80; step++) {
                t += 20 + rnd.nextInt(rnd.nextInt(8) == 0 ? 2500 : 400);
                int pick = rnd.nextInt(12);
                if (pick < 2) f.pushed(rnd.nextInt(120) / 10.0, t);
                else if (pick < 5) {
                    boolean connected = rnd.nextInt(8) != 0;
                    Double pushPeak = rnd.nextInt(3) == 0 ? null : rnd.nextInt(80) / 10.0;
                    Double main = RidingFrames.menuKmh(connected, pushPeak, f.sampleKmh(), f.sampleMs(), t);
                    Double now = RidingFrames.menuKmh(connected, pushPeak, f.takePeak(t), t, t);
                    check(main == null || now != null && now >= main, "never below main's rule: " + main + " -> " + now);
                    RidingFrames.PickerSheet a = new RidingFrames.PickerSheet(), b = new RidingFrames.PickerSheet();
                    a.open(true); b.open(true);
                    check(a.accept(main) || !b.accept(now), "never accepted where main's refused: " + main + " -> " + now);
                    check(!a.update(main) || b.update(now), "closes wherever main's closes: " + main + " -> " + now);
                    looks++;
                    if (main != null && main >= RidingFrames.MENU_CLOSE_KMH && (pushPeak == null || pushPeak < RidingFrames.MENU_CLOSE_KMH)) refusedByFast++;
                } else if (pick == 5) f.showing(rnd.nextBoolean());
                else if (pick == 6) { f.asked(t); f.answered(rnd.nextInt(10) == 0 ? 1 : 0, answer(rnd.nextInt(120), rnd.nextBoolean()), t + 10); t += 10; }
                else { f.asked(t); f.answered(0, answer(rnd.nextInt(120), false), t + 20 + rnd.nextInt(200)); t += 220; }
                f.expire(t);
            }
        }
        check(looks > 5000 && refusedByFast > 200, "the rides exercise the fast-only refusals: " + looks + " looks, " + refusedByFast);
    }

    /**
     * Review of #1022, F02: the faster speeds' peak since the last look, like Telemetry.takeSpeedPeak, so a brief crossing
     * of 4 mph between refreshes closes the menu; and never looser than the newest sample alone.
     */
    private static void menuPeak() {
        FastSpeedReads r = running(0);
        r.takePeak(0);
        r.asked(200); check(r.answered(0, answer(70, false), 300) == 7.0, "fixture: 7.0");
        r.asked(300); check(r.answered(0, answer(60, false), 600) == 6.0, "fixture: then 6.0");
        Double kmh = RidingFrames.menuKmh(true, null, r.takePeak(1000), 1000, 1000);
        check(kmh != null && kmh >= RidingFrames.MENU_CLOSE_KMH, "7.0 then 6.0 between refreshes: the 7.0 closes the menu (" + kmh + ")");
        check(r.takePeak(1100) == 6.0, "a look starts the peak over; the newest 6.0, still fresh, stays");
        // A peak that aged out leaves the newest one shown since the look, if that is fresh.
        r.asked(1100); check(r.answered(0, answer(80, false), 1150) == 8.0, "fixture: 8.0");
        r.asked(1150); check(r.answered(0, answer(60, false), 1500) == 6.0, "fixture: 8.0 then 6.0");
        Double aged = r.takePeak(2700);
        check(aged != null && aged == 6.0, "the 8.0 aged out (1.55 s): the fresh 6.0 (" + aged + ")");
        check(r.takePeak(2800) == 6.0 && r.takePeak(1500 + RidingValues.FAST_SPEED_FRESH_MS + 1) == null, "and over again, until the 6.0 ages out");
        // Stopped or verifying: nothing.
        FastSpeedReads v = running(0);
        v.asked(10); v.answered(0, answer(70, false), 100);
        v.showing(false);
        check(v.takePeak(200) == null, "verifying: none");
        // Never looser than the newest sample: on random answers, each look gives at least the newest fresh sample that
        // landed since the previous look.
        Random rnd = new Random(1022);
        for (int ride = 0; ride < 300; ride++) {
            FastSpeedReads f = running(0);
            long t = 0, lastLook = 0;
            f.takePeak(0);
            for (int step = 0; step < 60; step++) {
                t += 50 + rnd.nextInt(400);
                if (rnd.nextInt(6) == 0) f.pushed(rnd.nextInt(90) / 10.0, t);
                else if (rnd.nextInt(3) == 0) {
                    Double sample = f.sampleKmh();
                    long at = f.sampleMs();
                    Double before = sample != null && at > lastLook && t - at <= RidingValues.FAST_SPEED_FRESH_MS ? sample : null;
                    Double after = f.takePeak(t);
                    check(before == null || after != null && after >= before, "never below the newest fresh sample: " + before + " -> " + after);
                    lastLook = t;
                } else { f.asked(t); f.answered(0, answer(rnd.nextInt(90), false), t + 20 + rnd.nextInt(200)); t += 220; }
            }
        }
    }

    /**
     * Review of #1022, F03: a tap on the still-learning cue opens the sheet on the close rule's own speed, the faster speed
     * included, so a tap while pulling away is refused: no flash, and RangeLearning.SEEN_KEY stays unset.
     */
    private static void learningTap() throws Exception {
        RangeLearning.Why why = RangeLearning.Why.LEARNING;
        // Pulling away: a faster 7.0 shown, the push still under 4 mph.
        Double look = RidingFrames.menuKmh(true, 5.0, 7.0, 1000, 1000);
        Double live = RidingValues.gateKmh(5.0, 7.0, 1000, null, -1, 1000);
        check(!RangeLearning.opens(why, true, RidingFrames.tapKmh(look, live)), "a faster 7.0 while the push reads 5.0: refused");
        check(!RangeLearning.opens(why, true, RidingFrames.tapKmh(7.0, 6.0)), "a 7.0 since the last look, 6.0 now: refused (the next look would close it)");
        check(!RangeLearning.opens(why, true, RidingFrames.tapKmh(null, 7.0)), "nothing since the last look, 7.0 live: refused");
        check(RangeLearning.opens(why, true, RidingFrames.tapKmh(2.0, 3.0)), "slow: opens");
        check(RangeLearning.opens(why, true, RidingFrames.tapKmh(null, null)), "no speed at all: opens, as before");
        check(RidingFrames.tapKmh(3.0, null) == 3.0 && RidingFrames.tapKmh(null, 4.0) == 4.0, "either alone");
        // The wiring: learningTap reads the close rule's look (liveKmh) and the live fast-aware speed, before SEEN_KEY is set.
        String screen = new String(Files.readAllBytes(new File("src/com/jjricks/volt/RidingScreen.java").toPath()), java.nio.charset.StandardCharsets.UTF_8);
        int tap = screen.indexOf("private void learningTap(");
        String body = screen.substring(tap, screen.indexOf("showCues(stopped);", tap));
        check(body.contains("RidingFrames.tapKmh(liveKmh(),") && body.contains("RidingValues.gateKmh(ble.telemetry.liveSpeedKmh(now), ble.fastSpeedKmh(), ble.fastSpeedMs(), null, -1, now)")
                && body.indexOf("RangeLearning.opens(") < body.indexOf("SEEN_KEY"), "learningTap opens on the close rule's fast-aware speed, before the cue is retired");
    }

    /** Review of #1019 (Android's side of F02): Halo's ring top covers the faster speed shown, not only pushes and the trip max. */
    private static void ringTop() throws Exception {
        List<RidingValues.TracePoint> trace = new RidingValues().speedTrace(0, 1000);
        Double seen = RidingFrames.fastest(trace, 28.0, 30.6);
        check(seen == 30.6 && RidingFrames.ringTop(seen, "km") == 35, "pushes and trip max 28, faster 30.6 shown: top 35 (" + seen + ")");
        check(RidingFrames.fastest(trace, 28.0, 20.0) == 28.0, "a slower faster speed leaves the trip max");
        check(RidingFrames.fastest(trace, null, null) == null && RidingFrames.fastest(trace, 28.0, null) == 28.0, "none shown: as before");
        RidingValues v = new RidingValues();
        v.sample(RidingValues.SPEED_KEY, 28.0, 0x92, 1000);
        v.fastSpeed(30.6, 1300);
        Double withShown = RidingFrames.fastest(v.speedTrace(1350, RidingValues.TRACE_KEEP_MS), 28.0, v.shownSpeed(1350).kmh);
        check(withShown == 30.6, "through RidingValues: 30.6 (" + withShown + ")");
        String screen = new String(Files.readAllBytes(new File("src/com/jjricks/volt/RidingScreen.java").toPath()), java.nio.charset.StandardCharsets.UTF_8);
        int note = screen.indexOf("private void noteFastest(");
        check(screen.substring(note, screen.indexOf("}", note)).contains("session.values.shownSpeed(now).kmh"), "noteFastest takes the speed shown");
        // Review of #1027, F03: a rebuild (rotation) inside a push gap keeps the held faster peak as Max; the ring's top
        // takes it too, so the Max tick never sits past the ring's end.
        RidingSession s = new RidingSession("p", null, 500);
        s.speed().accept(28.0, 1000);
        s.values.sample(RidingValues.SPEED_KEY, 28.0, 0x92, 1000);
        s.values.fastSpeed(30.6, 1300);
        check(s.values.shownMaxKmh(s.maxKmh(), 1350) == 30.6, "fixture: Max 30.6 over pushes of 28");
        RidingSession.Resume r = s.resume();
        RidingSession again = new RidingSession("p", null, 1700, RidingSession.Resume.of(r.profileId(), r.openedMs(), r.distance(), r.speed(), r.autoEnds(), r.linkSeen(), r.leave(), r.heldMax()), 0);
        again.values.sample(RidingValues.SPEED_KEY, 28.0, 0x92, 1000);
        again.values.fastSpeed(25.0, 1650);
        Double rebuilt = RidingFrames.fastest(again.values.speedTrace(1700, RidingValues.TRACE_KEEP_MS), 28.0, again.values.shownSpeed(1700).kmh);
        check(rebuilt == 28.0, "fixture: trace, trip max and speed shown alone say 28 (" + rebuilt + ")");
        Double top = RidingFrames.higher(rebuilt, again.values.shownMaxKmh(again.maxKmh(), 1700));
        check(top == 30.6 && RidingFrames.ringTop(top, "km") == 35, "with the session's held Max: 30.6, top 35 (" + top + ")");
        check(RidingFrames.higher(null, null) == null && RidingFrames.higher(2.0, null) == 2.0 && RidingFrames.higher(Double.NaN, 3.0) == 3.0, "higher: either alone");
        String fastest = screen.substring(note, screen.indexOf("\n    }", note));
        check(fastest.contains("seen = RidingFrames.higher(seen, session.values.shownMaxKmh(session.maxKmh(), now));"), "noteFastest takes the session's Max with its held peak");
    }

    /**
     * Review of #1019, F03: a tiny faster peak a push agreed with raises Max, but leaves Avg at 0 while no push has moved;
     * Avg's dash stays for pushes that moved for no measurable time.
     */
    private static void averageAgreedPeak() {
        RidingSpeed s = new RidingSpeed(0);
        s.accept(0.0, 1000);
        s.accept(0.0, 2000);
        s.top(1.2);
        s.accept(0.0, 3000);
        check(s.maxKmh() == 1.2, "fixture: Max 1.2");
        check(Double.valueOf(0).equals(s.averageKmh()), "Avg stays 0, not a dash (" + s.averageKmh() + ")");
        s.accept(10.0, 4000);
        check(s.averageKmh() != null && s.averageKmh() > 0, "pushes that move: an average");
        // Opened while moving, then nothing measurable: still the dash.
        RidingSpeed moving = new RidingSpeed(0);
        moving.accept(20.0, 1000);
        check(moving.averageKmh() == null, "a moving push with no measurable time: the dash, as before");
        // A restored collector keeps the rule it had (state() carries no split).
        RidingSpeed restored = new RidingSpeed(0, s.state(), 5000);
        check(restored.averageKmh() != null && restored.averageKmh() > 0, "restored: its average");
        RidingSpeed agreed = new RidingSpeed(0);
        agreed.accept(0.0, 1000);
        agreed.top(1.2);
        RidingSpeed back = new RidingSpeed(0, agreed.state(), 2000);
        check(back.maxKmh() == 1.2 && Double.valueOf(0).equals(back.averageKmh()), "restored from saved state: Avg still 0, Max kept (review of #1027, F05; " + back.averageKmh() + ")");
        check(agreed.state().length == 8 && back.state().length == 8, "the pushes' own top saved when a faster peak made it differ");
        RidingSpeed older = new RidingSpeed(0, java.util.Arrays.copyOf(agreed.state(), 7), 2000);
        check(older.maxKmh() == 1.2 && older.averageKmh() == null, "a save without it: the rule before (a dash)");
        RidingSpeed odd = new RidingSpeed(0, new double[]{1, 1.2, 0, 0, 1000, 0, 1000, 5.0}, 2000);
        check(odd.averageKmh() == null && odd.maxKmh() == 1.2, "a saved pushes' top above the top is capped at it");
        check(new RidingSpeed(0, new double[]{1, 1.2, 0, 0, 1000, 0, 1000, Double.NaN}, 2000).averageKmh() == null, "not a number: as a save without it");
        check(new RidingSpeed(0, new double[9], 2000).maxKmh() == null, "another shape: ignored");
        check(moving.state().length == 7 && s.state().length == 7, "no faster peak over the pushes: saved as before (7)");
    }

    /**
     * Review of #1019, F04: once the speed is gone, "last" names the last speed riding mode showed: the faster one when it
     * was still on screen, the push when that showed after it.
     */
    private static void lastShown() {
        // Pushes stall while the answers go on; the speed goes with the link.
        RidingValues v = new RidingValues();
        v.sample(RidingValues.SPEED_KEY, 20.0, 0x92, 1000);
        v.fastSpeed(28.0, 6000);
        check(v.shownSpeed(6100).kmh == 28.0, "fixture: 28.0 shown");
        check(v.shownSpeed(7100).kmh == 28.0, "fixture: the push is gone, the faster 28.0 still shows");
        v.fastSpeed(null, 7200);
        RidingValues.Speed gone = v.shownSpeed(7300);
        check(gone.kmh == null && gone.lastKmh != null && gone.lastKmh == 28.0, "last 28.0, the speed shown, not the push's 20.0 (" + gone.lastKmh + ")");
        // A link lost inside a push gap: the push shows again once the faster speed is dropped, so last says that.
        RidingValues w = new RidingValues();
        w.sample(RidingValues.SPEED_KEY, 20.0, 0x92, 1000);
        w.fastSpeed(28.0, 1300);
        check(w.shownSpeed(1350).kmh == 28.0, "fixture: 28.0 shown");
        w.fastSpeed(null, 1500);
        check(w.shownSpeed(1600).kmh == 20.0, "fixture: the link lost, the push's 20.0 shows (dim once stale)");
        check(w.shownSpeed(1000 + RidingValues.SPEED_GONE_MS + 100).lastKmh == 20.0, "then last 20.0, the last on screen");
        // No faster speed at all: the push, as before.
        RidingValues p = new RidingValues();
        p.sample(RidingValues.SPEED_KEY, 18.4, 0x92, 1000);
        check(p.shownSpeed(1000 + RidingValues.SPEED_GONE_MS + 100).lastKmh == 18.4, "pushes only: last 18.4");
        check(new RidingValues().shownSpeed(0).lastKmh == null, "nothing yet: no last");
        // Review of #1027, F04: a recreate (theme change) keeps the last speed shown, with or without a held peak.
        RidingSession s = new RidingSession("p", null, 500);
        s.values.sample(RidingValues.SPEED_KEY, 20.0, 0x92, 1000);
        s.values.fastSpeed(28.0, 6000);
        check(s.values.shownSpeed(6100).kmh == 28.0, "fixture: 28.0 shown, pushes stalled at 20.0");
        RidingSession.Resume r = s.resume();
        check(r.heldMax() != null && r.heldMax().length == 3 && r.heldMax()[2] == 28.0, "saved: the last speed shown");
        RidingSession again = new RidingSession("p", null, 6200, RidingSession.Resume.of(r.profileId(), r.openedMs(), r.distance(), r.speed(), r.autoEnds(), r.linkSeen(), r.leave(), r.heldMax()), 0);
        again.values.sample(RidingValues.SPEED_KEY, 20.0, 0x92, 1000);
        RidingValues.Speed after = again.values.shownSpeed(7300);
        check(after.kmh == null && after.lastKmh != null && after.lastKmh == 28.0, "recreated, then the speed goes: last 28.0, not 20.0 (" + after.lastKmh + ")");
        RidingValues bad = new RidingValues();
        bad.heldMax(new double[]{Double.NaN, -1, -3.0}, 100);
        check(bad.heldMax() == null, "a negative last speed: ignored");
        bad.heldMax(new double[]{Double.NaN, -1, 12.5}, 100);
        check(bad.heldMax()[2] == 12.5 && Double.isNaN(bad.heldMax()[0]), "a last speed alone, no held peak: kept");
    }

    /**
     * Review of #1019, F06: a 0x71 read queued while it was wanted isn't sent if, by the time it reaches the radio, riding
     * mode closed or Volt left the screen; it leaves nothing outstanding, and the next read is asked as usual.
     */
    private static void radioBoundary() throws Exception {
        FastSpeedReads r = running(0);
        check(r.due(wanted(r, 100), false, 100), "fixture: due at 100, queued behind a long read");
        long at = FastSpeedReads.SHOWN_HOLD_MS + 1;
        check(!r.send(r.wanted(true, true, true, at), false, at), "riding mode closed since: not sent");
        check(!r.outstanding() && r.reads() == 0 && !r.expire(at + FastSpeedReads.ANSWER_TIMEOUT_MS), "nothing outstanding, no read, no miss");
        FastSpeedReads b = running(0);
        check(!b.send(b.wanted(true, true, false, 200), false, 200) && !b.outstanding() && b.reads() == 0, "Volt left the screen: not sent");
        check(!b.send(b.wanted(false, true, true, 200), false, 200), "the switch turned off: not sent");
        check(!b.send(b.wanted(true, false, true, 200), false, 200), "the link no longer ready: not sent");
        check(!b.send(b.wanted(true, true, true, 200), true, 200) && !b.outstanding(), "a write started since: dropped, as before");
        check(b.due(wanted(b, 300), false, 300), "after a dropped read the next is due as usual");
        check(b.send(b.wanted(true, true, true, 300), false, 300) && b.outstanding() && b.reads() == 1, "still wanted: sent and asked");
        String ble = new String(Files.readAllBytes(new File("src/com/jjricks/volt/BleController.java").toPath()), java.nio.charset.StandardCharsets.UTF_8);
        check(ble.contains("if(frame==fastQueued){fastQueued=null;boolean shared=fastShared;fastShared=false;if(!fastReads.send(fastReads.wanted(fastEnabled(),fastReady(),fastSpeedForeground(),now()),fastWriteBusy(),now())&&(!shared||fastReads.other(now())!=FastSpeedReads.Other.SEND)){pump();return;}}"),
                "pump rechecks wanted at the radio; a read another one joined still goes, as that sender's (review of #1027, F02)");
        check(ble.contains("if(existing==fastQueued&&frame!=existing)fastShared=true;") && ble.contains("fastQueued=frame;fastShared=false;send(frame);"),
                "send() records a read joining our queued 0x71, and each new one starts unshared");
        check(ble.contains("if((fastWriteBusy()||!fastPower.wanted(fastEnabled(),fastReady(),fastPowerForeground(),now())||!fastPower.free(now()))&&fastPowerOwn){pump();return;}"),
                "our own queued 0x72 is rechecked at the radio too");
        check(ble.contains("boolean ready=fastReady();"), "the tick and the radio judge the same link");
    }

    private static void delete(File f) {
        File[] children = f.listFiles();
        if (children != null) for (File c : children) delete(c);
        f.delete();
    }
}
