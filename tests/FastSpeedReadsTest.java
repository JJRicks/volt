package com.jjricks.volt;

import java.io.File;
import java.nio.file.Files;
import java.util.*;

/**
 * Faster live readings (FastSpeedReads; Lab, 2.0.8 docket item 3): the 0x71 speed layout for 2585 on synthesized answers
 * shaped like the UT5 Ultra X's (Dec 8 2026: 14 bytes, byte 0 speed x10, byte 1 0x2A/0x2B, byte 9 0x3F), which models
 * get it, the read scheduler (cadence on the answer, the write-in-flight pause, the background pause, the miss, error,
 * layout and disagreement stops), the 20 km/h cut-over, the wrapped-byte guards (a read follows on from the previous one;
 * with none recent, a low read against a fast push isn't used) and real hard braking, riding mode showing the faster speed
 * without recording it, its stillness gates and its watcher, and the switch's backup round trip.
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
            cutOver();
            disagreement();
            wrapped();
            launch();
            braking();
            reconnect();
            unasked();
            shown();
            gates();
            watcher();
            backup();
            captureRules();
            capture();
            captureAcrossReconnect();
            batteryReads();
            batteryLoop();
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
        check(FastSpeedReads.speed(LAYOUT, answer(0xff, false)) == 25.5, "one unsigned byte: 25.5 km/h at most");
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

    /** One byte holds 25.5 km/h at most: the 0x71 speed is used only below 20 km/h, the pushes alone above. */
    private static void cutOver() {
        FastSpeedReads r = running(0);
        r.pushed(19.9, 0);
        r.asked(0);
        check(r.answered(0, answer(199, false), 100) != null, "push 19.9, 0x71 19.9: shown");
        r.pushed(20.0, 1000);
        check(r.pushOnly(1000) && !r.due(true, false, 1000), "push at 20 km/h: pushes only, no read asked");
        r.asked(950);
        check(r.answered(0, answer(150, false), 1100) == null, "an answer still out when the push reached 20 km/h is not used");
        check(r.stop() == FastSpeedReads.Stop.NONE, "and is no fault");
        r.pushed(18.0, 2000);
        check(!r.pushOnly(2000) && r.due(true, false, 2000), "back below 20 km/h: reads again");
        r.asked(2000);
        check(r.answered(0, answer(201, false), 2100) == null && r.stop() == FastSpeedReads.Stop.NONE, "0x71 at 20.1 km/h: not used, no fault");
        r.asked(2400);
        check(r.answered(0, answer(185, false), 2500) == 18.5, "0x71 at 18.5: used");
        FastSpeedReads stale = running(0);
        stale.asked(3000);
        check(stale.answered(0, answer(30, false), 3100) == null && stale.stop() == FastSpeedReads.Stop.NONE, "no fresh push to check against: not used yet");
        FastSpeedReads none = new FastSpeedReads();
        none.reset(LAYOUT); none.shown(0); none.asked(0);
        check(none.answered(0, answer(30, false), 100) == null, "no push at all yet: not used");
    }

    private static void disagreement() {
        check(FastSpeedReads.disagreeKmh(0, false) == 5 && FastSpeedReads.disagreeKmh(1000, false) == 15, "above the push: 5 km/h, plus 10 km/h per second of its age");
        check(FastSpeedReads.disagreeKmh(1000, true) == 35, "below it: 5 km/h, plus 30 km/h per second (hard braking)");
        check(FastSpeedReads.disagreeKmh(60_000, false) == 20, "the allowance stops growing at the push's freshness limit (1.5 s)");
        FastSpeedReads r = running(0);
        r.pushed(4.0, 0);
        r.asked(0);
        check(r.answered(0, answer(80, false), 100) != null, "push 4.0, 0x71 8.0 after 100 ms: within reach, shown");
        r.asked(400);
        check(r.answered(0, answer(150, false), 500) == null && r.stop() == FastSpeedReads.Stop.DISAGREES, "push 4.0, 0x71 15.0 after 500 ms: stopped");
        check(r.sampleKmh() == null, "nothing shown from it");
        // Following on from a read at 19.0, a wrapped "0.4" 300 ms later falls further than any brake: stopped.
        FastSpeedReads wrap = running(0);
        wrap.pushed(19.0, 0);
        wrap.asked(0);
        check(wrap.answered(0, answer(190, false), 100) == 19.0, "fixture: 19.0 read as the push says");
        wrap.asked(300);
        check(wrap.answered(0, answer(4, false), 400) == null && wrap.stop() == FastSpeedReads.Stop.DISAGREES, "a wrapped byte (0.4 right after 19.0): stopped");
        check(wrap.sampleKmh() == null, "and the 19.0 is no longer shown either");
        FastSpeedReads older = running(0);
        older.pushed(19.9, 0);
        older.asked(1500);
        check(older.answered(0, answer(80, false), 1600) == null && older.stop() == FastSpeedReads.Stop.NONE, "a push 1.6 s old is no reference: not used, no fault");
    }

    /** A seat's probe (review of cfdd7953): one byte wrapped past 25.5 km/h, no read just before it, a push up to 1.5 s old. */
    private static Double probe(double pushKmh, long ageMs, double realKmh, FastSpeedReads r) {
        r.reset(LAYOUT); r.shown(0); r.pushed(pushKmh, 0);
        r.asked(ageMs - 100);
        return r.answered(0, answer((int) Math.round(realKmh * 10) & 255, false), ageMs);
    }

    private static void wrapped() {
        // cfdd7953 showed each of these: the wire's 0.1 / 0.5 / 2.4 fit the old allowance for the push's age.
        double[][] cases = {{14.0, 1500, 25.7}, {12.0, 1200, 26.1}, {15.0, 1400, 28.0}};
        for (double[] c : cases) {
            FastSpeedReads r = new FastSpeedReads();
            Double got = probe(c[0], (long) c[1], c[2], r);
            check(got == null && r.sampleKmh() == null, "push " + c[0] + " at " + (long) c[1] + " ms, a real " + c[2] + " wrapped: not shown (" + got + ")");
            check(r.stop() == FastSpeedReads.Stop.NONE, "and no fault: wrapped or braking, the push shows");
        }
        FastSpeedReads hold = new FastSpeedReads();
        probe(14.0, 1500, 25.7, hold);
        hold.asked(1600);
        check(hold.answered(0, answer(4, false), 1700) == null, "a second low read after it isn't used either: the first was no reference");
        FastSpeedReads slow = new FastSpeedReads();
        check(probe(7.9, 1000, 5.0, slow) == 5.0, "below a push under 8 km/h it is used: a byte can't wrap from there in 1.5 s");
        FastSpeedReads up = new FastSpeedReads();
        check(probe(14.0, 1000, 16.0, up) == 16.0, "at or above a fast push it is used: a wrap only ever reads low");
        check(FastSpeedReads.fallKmh(300) == 13 && FastSpeedReads.fallKmh(500) == 19 && FastSpeedReads.fallKmh(5000) == 19,
                "a read may fall 4 km/h plus 30 km/h per second below the previous one (up to the 500 ms that links them)");
    }

    /** A hard launch from 14 km/h at 8 km/h per second, read every 300 ms, with the next push late: the wrap stops the use. */
    private static void launch() {
        FastSpeedReads r = running(0);
        r.pushed(14.0, 0);
        double kmh = 14.0;
        long t = 0;
        boolean stopped = false;
        for (int i = 0; i < 8 && !stopped; i++) {
            t += 300; kmh += 8 * 0.3;
            r.asked(t - 150);
            Double got = r.answered(0, answer((int) Math.round(kmh * 10) & 255, false), t);
            if (kmh >= 25.6) { check(got == null, "the wrapped byte at a real " + kmh + " is never shown"); stopped = r.stop() == FastSpeedReads.Stop.DISAGREES; }
            else if (kmh < 20) check(got != null && Math.abs(got - kmh) < 0.05, "the launch below 20 km/h is shown: " + kmh);
            else check(got == null && r.stop() == FastSpeedReads.Stop.NONE, "from 20 km/h it isn't, but no fault: " + kmh);
        }
        check(stopped, "the wrapped byte after the launch stopped the use");
        check(r.sampleKmh() == null, "and nothing faster is shown for the rest of the link");
    }

    /** Real hard braking (25-30 km/h per second) is shown all the way down and never stops the use. */
    private static void braking() {
        for (double rate : new double[]{25, 28, 30}) {
            for (long step : new long[]{300, 450}) {
                FastSpeedReads r = running(0);
                // Steady at 19 km/h: the reads follow on from each other. Braking starts at 2 s, as a push lands.
                r.pushed(19.0, 1000);
                for (long t = 1100; t <= 2000; t += 300) { r.asked(t - 100); r.answered(0, answer(190, false), t); }
                check(r.sampleKmh() != null && r.sampleKmh() == 19.0, "fixture: steady at 19.0");
                r.pushed(19.0, 2000);
                double kmh = 19.0;
                for (long t = 2000 + step; kmh > 0; t += step) {
                    kmh = Math.max(0, 19.0 - rate * (t - 2000) / 1000.0);
                    r.asked(t - 100);
                    Double got = r.answered(0, answer((int) Math.round(kmh * 10), false), t);
                    check(got != null && Math.abs(got - kmh) <= 0.051, "braking at " + rate + " km/h/s, reads " + step + " ms apart: " + kmh + " shown (" + got + ")");
                }
                check(r.stop() == FastSpeedReads.Stop.NONE, "hard braking is no fault");
            }
        }
        // Braking after a gap in the reads (riding mode just opened, or back below 20 km/h): the push shows, no fault.
        FastSpeedReads gap = running(0);
        gap.pushed(15.0, 0);
        gap.asked(500);
        check(gap.answered(0, answer(50, false), 600) == null && gap.stop() == FastSpeedReads.Stop.NONE, "15 to 5 with no read before it: the push, no fault");
        gap.pushed(6.0, 1000);
        gap.asked(1100);
        check(gap.answered(0, answer(30, false), 1200) == 3.0, "the next push under 8 km/h: shown again");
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

    // ---- CAPTURE BUILD ONLY (never merged): the development capture (FastSpeedCapture) and its read rules ----

    /** A development capture: layout and disagreement stops end only the use; misses and refusals end the reads too. */
    private static void captureRules() {
        FastSpeedReads l = running(0);
        l.asked(0);
        l.answered(0, Arrays.copyOf(answer(0x10, false), 12), 100);
        check(l.stop() == FastSpeedReads.Stop.LAYOUT && !l.wanted(true, true, true, false, 200), "a layout stop ends the reads");
        check(l.wanted(true, true, true, true, 200) && l.due(true, false, true, 300), "except for a capture, which keeps the replies");
        check(l.sampleKmh() == null, "and nothing is shown from them");
        FastSpeedReads d = running(0);
        d.pushed(19.0, 0); d.asked(0); d.answered(0, answer(190, false), 100);
        d.asked(400);
        check(d.answered(0, answer(4, false), 450) == null && d.stop() == FastSpeedReads.Stop.DISAGREES, "a wrapped byte (26.0 as 0.4 after 19.0): the continuity guard stops the use");
        d.shown(500);
        check(!d.wanted(true, true, true, false, 500) && d.wanted(true, true, true, true, 500), "the reads go on only for a capture");
        check(d.sampleKmh() == null, "nothing shown from them");
        FastSpeedReads m = running(0);
        for (long t = 0; t < 3000; t += 1000) { m.asked(t); m.expire(t + 1000); }
        m.shown(3000);
        check(m.stop() == FastSpeedReads.Stop.MISSES && !m.wanted(true, true, true, true, 3000), "stopped for misses: no reads, even for a capture");
        FastSpeedReads f = running(0);
        f.asked(0); f.answered(1, new byte[0], 100);
        check(!f.wanted(true, true, true, true, 200), "refused: no reads, even for a capture");
        FastSpeedReads c = running(0);
        c.pushed(28.0, 1000);
        check(c.pushOnly(1000) && !c.due(true, false, false, 1000) && c.due(true, false, true, 1000), "push at 28 km/h: pushes only, but a capture still asks");
        check(!c.due(true, true, true, 1000), "never during a write, capture or not");
        FastSpeedReads never = new FastSpeedReads();
        never.reset(null); never.shown(0);
        check(!never.wanted(true, true, true, true, 0), "no known layout: never, capture or not");
        String ble = src("src/com/jjricks/volt/BleController.java");
        check(ble.contains("boolean wanted=fastReads.wanted(fastEnabled(),ready,visible,capture,t);"), "the loop passes the capture to wanted()");
        check(ble.contains("fastReads.due(wanted,fastWriteBusy(),capture,t)"), "and to due() (the write pause stays)");
        check(ble.contains("private boolean capturing(){return devBuild()&&fastEnabled();}"), "a capture only in a development build");
        check(ble.contains("fastLoop.stop();fastQueued=null;fastBatteryQueued=null;fastBattery.cancel();writeCapture(true);}"), "every end of a link writes the capture");
        check(ble.contains("if((fastLoop.running()||fastReads.outstanding()||fastBattery.outstanding())&&FastSpeedCapture.kept(cmd)&&capturing())"), "frames are kept while the loop runs");
    }

    private static String src(String path) {
        try { return new String(Files.readAllBytes(new File(path).toPath()), java.nio.charset.StandardCharsets.UTF_8); }
        catch (java.io.IOException e) { throw new AssertionError(e); }
    }

    private static void capture() {
        FastSpeedCapture c = new FastSpeedCapture();
        for (int cmd : new int[]{0x30, 0x31, 0x63, 0x7a, 0x70, 0x73, 0x74, 0x75, 0x79}) c.add(1, cmd, new byte[]{0, 1, 2});
        check(c.size() == 0, "never the owner check, the PIN or any other read");
        c.add(5, 0x92, new byte[]{0, 0x61, 0, 0x2a, 0});
        c.add(3, 0x71, new byte[]{0, 0x2a, 0x2a});
        c.add(4, 0x90, new byte[]{0, 1});
        String text = c.text();
        check(text.contains("3\t0x71\t002a2a\n4\t0x90\t0001\n5\t0x92\t0061002a00\n"), "time order, raw hex with the status byte: " + text);
        for (int i = 0; i < FastSpeedCapture.REPLIES + 10; i++) c.add(10 + i, 0x71, new byte[]{0});
        check(c.size() == FastSpeedCapture.REPLIES + 2, "a ring of " + FastSpeedCapture.REPLIES + " replies");
        c.add(20_000, 0x72, new byte[]{0, 0x50, 0x10, 0x27});
        check(c.size() == FastSpeedCapture.REPLIES + 3 && c.text().contains("20000\t0x72\t00501027\n"), "capture 3: a 0x72 battery read is kept");
        for (int i = 0; i < FastSpeedCapture.BATTERY + 10; i++) c.add(30_000 + i, 0x72, new byte[]{0});
        check(c.size() == FastSpeedCapture.REPLIES + FastSpeedCapture.BATTERY + 2, "0x72 in its own ring of " + FastSpeedCapture.BATTERY + ", the 0x71 ring untouched");
    }

    /**
     * BleController's loop with a development capture, riding above 25.5 km/h (pushes at 28 km/h, the byte wraps) with
     * riding mode open across a disconnect (5 s) and a reconnect (8 s): returns {reads on link 1, reads on link 2,
     * 0x71 replies captured on link 1, on link 2, pushes captured}. The capture (one per BleController) spans both links.
     */
    private static long[] captureRide(boolean capture) {
        FastSpeedReads r = new FastSpeedReads();
        FastSpeedReads.Loop loop = new FastSpeedReads.Loop();
        FastSpeedCapture cap = new FastSpeedCapture();
        boolean tickPosted = false, ready = true;
        int generation = 1, linked = -1;
        long tickAt = 0, answerAt = -1;
        long[] out = new long[5];
        for (long t = 0; t <= 16_000; t += 10) {
            if (t == 5000) { tickPosted = false; ready = false; generation++; loop.stop(); }  // disconnect(): close() -> fastStop()
            if (t == 8000) { ready = true; generation++; }
            long speedTenths = 200 + Math.min(80, t / 100);  // 20 km/h rising to 28, then held
            if (t % 1000 == 0) {
                if (ready) {
                    if (linked != generation) { r.reset(LAYOUT); linked = generation; answerAt = -1; }  // fastFrame(): fastLink() first
                    r.pushed(speedTenths / 10.0, t);
                    if ((loop.running() || r.outstanding()) && capture) { cap.add(t, 0x92, new byte[]{0, 0, 0, (byte) speedTenths, (byte) (speedTenths >> 8)}); out[4]++; }
                }
                r.shown(t);
                if (loop.start(true)) { tickPosted = true; tickAt = t; }
            }
            if (answerAt >= 0 && t >= answerAt && linked == generation) {
                byte[] payload = answer((int) (speedTenths & 255), false);
                if ((loop.running() || r.outstanding()) && capture) { byte[] f = new byte[15]; System.arraycopy(payload, 0, f, 1, 14); cap.add(t, 0x71, f); out[t < 5000 ? 2 : 3]++; }
                r.answered(0, payload, t); answerAt = -1;
            }
            if (tickPosted && t >= tickAt) {
                if (linked != generation) { r.reset(LAYOUT); linked = generation; answerAt = -1; }
                r.expire(t);
                boolean wanted = r.wanted(true, ready, true, capture, t);
                if (!loop.keep(wanted, r.outstanding(), false)) { tickPosted = false; continue; }
                if (r.due(wanted, false, capture, t)) { r.asked(t); answerAt = t + 150; out[t < 5000 ? 0 : 1]++; }
                tickAt = t + 50;
            }
        }
        check(cap.size() == out[2] + out[3] + out[4], "fixture: every captured frame is in the capture");
        return out;
    }

    /** The capture goes on above 25.5 km/h (wrapped bytes) and across a disconnect and a reconnect, in one file. */
    private static void captureAcrossReconnect() {
        long[] with = captureRide(true);
        check(with[0] >= 10, "link 1: reads at 20-28 km/h for the capture: " + with[0]);
        check(with[1] >= 15, "link 2 after the reconnect: reads again: " + with[1]);
        check(with[2] >= 10 && with[3] >= 15, "replies captured on both links: " + with[2] + ", " + with[3]);
        check(with[4] >= 10, "pushes captured alongside: " + with[4]);
        long[] without = captureRide(false);
        check(without[1] == 0, "fixture: without a capture, a 28 km/h push asks no read: " + without[1]);
    }

    // ---- CAPTURE BUILD ONLY, capture 3: the extra 0x72 battery read between the 0x71 reads ----

    /** BatteryReads' rules: capture only, one at a time, its period, the write pause, the 0x71 read first, misses, refusal. */
    private static void batteryReads() {
        FastSpeedCapture.BatteryReads b = new FastSpeedCapture.BatteryReads();
        check(!b.due(false, true, true, false, false, 0), "no capture (a release build): never");
        check(!b.due(true, false, true, false, false, 0), "the 0x71 loop wants no reads: none");
        check(!b.due(true, true, false, false, false, 0), "the read policy stopped 0x72 on this link: none");
        check(!b.due(true, true, true, true, false, 0), "a write in flight: none");
        check(!b.due(true, true, true, false, true, 0), "the 0x71 read queued or out: none");
        check(b.due(true, true, true, false, false, 0), "otherwise due");
        b.asked(0, false);
        check(b.busy() && !b.due(true, true, true, false, false, 200), "one at a time (and the 0x71 read waits: busy)");
        check(!b.shared() && b.answered(0, 170) && !b.busy(), "its reply takes it; not the poll's, so the readings don't get it");
        check(!b.due(true, true, true, false, false, 300) && b.due(true, true, true, false, false, 350), "the next one PERIOD_MS (350) after the last ask");
        check(!b.answered(0, 400), "a 0x72 reply with none out is the battery poll's own: untouched");
        b.asked(400, true);
        check(b.shared() && b.answered(0, 560), "the poll's own read joined it: its reply goes to the readings as before");
        for (long t = 1000; t < 4000; t += 1000) { b.asked(t, false); check(b.expire(t + FastSpeedCapture.BatteryReads.ANSWER_TIMEOUT_MS), "a miss"); }
        check(b.stopped() && !b.due(true, true, true, false, false, 9000), "three misses in a row: stopped for the link");
        b.reset();
        check(b.due(true, true, true, false, false, 9000) && b.reads() == 0, "a new link starts again");
        b.asked(9000, false); b.answered(1, 9100);
        check(b.stopped() && !b.due(true, true, true, false, false, 10_000), "an error status: stopped for the link");
        b.reset(); b.asked(0, false); b.cancel();
        check(!b.outstanding() && b.due(true, true, true, false, false, 400), "a link's end cancels the read that was out");
        check(Protocol.frame(FastSpeedCapture.BatteryReads.CMD, null).length == 7, "0x72 in read form (7 bytes), the battery poll's own builder");
        String ble = src("src/com/jjricks/volt/BleController.java");
        check(ble.contains("fastBattery.due(capture,wanted,readPolicy!=null&&readPolicy.allowed(FastSpeedCapture.BatteryReads.CMD),fastWriteBusy(),fastQueued!=null||fastReads.outstanding(),t)){byte[] frame=Protocol.frame(FastSpeedCapture.BatteryReads.CMD,null);"),
                "the loop asks 0x72 with the capture, the write pause and the 0x71 read's turn, in read form");
        check(ble.contains("if(fastQueued==null&&fastBatteryQueued==null&&!fastBattery.busy()&&fastReads.due(wanted,fastWriteBusy(),capture,t))"), "the 0x71 read waits for the 0x72 one");
        check(ble.contains("if(frame==fastBatteryQueued){fastBatteryQueued=null;fastBatteryOwn=!fastBatteryShared;if(fastWriteBusy()&&fastBatteryOwn){pump();return;}"), "a write started since it was queued drops it at the radio");
        check(ble.contains("if(cmd==FastSpeedCapture.BatteryReads.CMD&&fastBattery.outstanding()){boolean feed=fastBattery.shared();fastBattery.answered(f.error(),now());return feed;}")
                && ble.contains("boolean fed=f.cmd!=0x7a&&f.cmd!=0x63&&fastFrame(f);\n                if(fed)feed(f.cmd,f.data,now());"), "its own replies stay out of the readings");
        int frames = 0; for (int i = ble.indexOf("Protocol.frame(FastSpeedCapture.BatteryReads.CMD"); i >= 0; i = ble.indexOf("Protocol.frame(FastSpeedCapture.BatteryReads.CMD", i + 1)) frames++;
        check(frames == 1 && FastSpeedCapture.BatteryReads.CMD == 0x72, "one 0x72 builder in the loop and no other opcode");
    }

    /**
     * BleController's tick (every 50 ms) with a capture on, the 0x71 read and the 0x72 read through one loop, answers after
     * 150 ms (0x71) and 170 ms (0x72), pushes once a second, a write in flight from 6 s to 7.5 s; the capture is then written
     * to a file as BleController's writer does, and read back.
     */
    private static void batteryLoop() throws Exception {
        FastSpeedReads r = running(0);
        FastSpeedReads.Loop loop = new FastSpeedReads.Loop();
        FastSpeedCapture.BatteryReads b = new FastSpeedCapture.BatteryReads();
        FastSpeedCapture cap = new FastSpeedCapture();
        check(loop.start(true), "riding mode starts the loop");
        long speedAnswerAt = -1, batteryAnswerAt = -1;
        List<Long> battery = new ArrayList<>(), speed = new ArrayList<>();
        int overlap = 0, duringWrite = 0, batteryKept = 0;
        for (long t = 0; t <= 12_000; t += 10) {
            boolean writeBusy = t >= 6000 && t < 7500;
            if (t % 1000 == 0) {
                r.pushed(12.0, t); r.shown(t);
                cap.add(t, 0x90, new byte[]{0, 0, 1}); cap.add(t, 0x92, new byte[]{0, 0x61, 0, 120, 0});
            }
            if (speedAnswerAt >= 0 && t >= speedAnswerAt) {
                byte[] f = new byte[15]; System.arraycopy(answer(120, false), 0, f, 1, 14); cap.add(t, 0x71, f);
                r.answered(0, answer(120, false), t); speedAnswerAt = -1;
            }
            if (batteryAnswerAt >= 0 && t >= batteryAnswerAt) {
                check(b.outstanding() && !b.shared(), "the 0x72 reply is the loop's own");
                cap.add(t, 0x72, new byte[]{0, 0x50, (byte) 0xa0, (byte) 0x86, 0x01, 0, (byte) (t / 10), 0x1f, 0, 0});
                b.answered(0, t); batteryKept++; batteryAnswerAt = -1;
            }
            if (t % 50 != 0) continue;
            r.expire(t); b.expire(t);
            boolean wanted = r.wanted(true, true, true, true, t);
            if (!loop.keep(wanted, r.outstanding() || b.outstanding(), false)) break;
            if (!b.busy() && r.due(wanted, writeBusy, true, t)) {
                r.asked(t); speedAnswerAt = t + 150; speed.add(t);
                if (writeBusy) duringWrite++;
            }
            if (b.due(true, wanted, true, writeBusy, r.outstanding(), t)) {
                b.asked(t, false); batteryAnswerAt = t + 170; battery.add(t);
                if (writeBusy) duringWrite++;
            }
            if (r.outstanding() && b.outstanding()) overlap++;
        }
        check(duringWrite == 0, "no read during the write: " + duringWrite);
        check(overlap == 0, "one read on the link at a time: " + overlap);
        List<Long> gaps = new ArrayList<>();
        for (int i = 1; i < battery.size(); i++) if (battery.get(i - 1) >= 7500 || battery.get(i) < 6000) gaps.add(battery.get(i) - battery.get(i - 1));
        Collections.sort(gaps);
        check(gaps.get(0) >= FastSpeedCapture.BatteryReads.PERIOD_MS && gaps.get(gaps.size() - 1) <= 400, "0x72 every 350-400 ms outside the write: " + gaps);
        boolean resumed = false; for (long a : battery) resumed |= a >= 7500 && a <= 7500 + 150 + 50;
        check(resumed, "0x72 resumes as the write ends (right after the 0x71 read): " + battery);
        List<Long> speedGaps = new ArrayList<>();
        for (int i = 1; i < speed.size(); i++) if (speed.get(i - 1) >= 7500 || speed.get(i) < 6000) speedGaps.add(speed.get(i) - speed.get(i - 1));
        Collections.sort(speedGaps);
        check(speedGaps.get(0) >= FastSpeedReads.PERIOD_MS && speedGaps.get(speedGaps.size() - 1) <= 400, "0x71 goes on, every 300-400 ms: " + speedGaps);
        check(battery.size() >= 25 && speed.size() >= 25, "both reads ran: " + battery.size() + " x 0x72, " + speed.size() + " x 0x71");
        File dir = Files.createTempDirectory("fast-capture-3").toFile(); directories.add(dir);
        File out = new File(dir, FastSpeedCapture.FILE_NAME);
        Files.write(out.toPath(), cap.text().getBytes(java.nio.charset.StandardCharsets.UTF_8));
        int lines72 = 0, lines71 = 0;
        for (String line : Files.readAllLines(out.toPath())) { if (line.contains("\t0x72\t")) lines72++; if (line.contains("\t0x71\t")) lines71++; }
        check(lines72 == batteryKept && lines72 >= 25, "every 0x72 reply is in the file: " + lines72 + " of " + batteryKept);
        check(lines71 >= 25, "beside the 0x71 replies: " + lines71);
    }

    private static void delete(File f) {
        File[] children = f.listFiles();
        if (children != null) for (File c : children) delete(c);
        f.delete();
    }
}
