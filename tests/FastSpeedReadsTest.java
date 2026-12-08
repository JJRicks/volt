package com.jjricks.volt;

import java.io.File;
import java.nio.file.Files;
import java.util.*;

/**
 * Faster live readings (FastSpeedReads; Lab, 2.0.8 docket item 3): the 0x71 speed layout for 2585 on synthesized answers
 * shaped like the UT5 Ultra X's (Dec 8 2026: 14 bytes, byte 0 speed x10, byte 1 0x2A/0x2B, byte 9 0x3F), which models
 * get it, the read scheduler (cadence on the answer, the write-in-flight pause, the background pause, the miss, error,
 * layout and disagreement stops), the 20 km/h cut-over, riding mode showing the faster speed without recording it,
 * the development capture's opcodes, and the switch's backup round trip.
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
            unasked();
            shown();
            capture();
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
    private static boolean wanted(FastSpeedReads r, long now) { return r.wanted(true, true, true, false, now); }

    /** The next read goes when the previous answer lands, never sooner than PERIOD_MS after the previous ask. */
    private static void cadence() {
        FastSpeedReads r = running(0);
        check(!r.wanted(false, true, true, false, 0), "switch off: no reads");
        check(wanted(r, 0) && r.due(true, false, false, 0), "on, ready, in front, riding mode showing: a read is due");
        r.asked(0);
        check(!r.due(true, false, false, 100) && !r.due(true, false, false, 900), "one at a time: nothing while the answer is out");
        check(r.answered(0, answer(0x20, false), 150) != null, "the answer at 150 ms is shown");
        check(!r.due(true, false, false, 200) && r.due(true, false, false, 300), "a quick answer: the next read 300 ms after the last ask");
        r.asked(300);
        r.answered(0, answer(0x21, false), 754);
        check(r.due(true, false, false, 754), "a slow answer (454 ms): the next read as it lands");
        check(r.reads() == 2 && r.answers() == 2 && r.misses() == 0, "counts: 2 reads, 2 answers");
        check(r.summary().equals("Faster readings: 2 reads, 2 answers, 0 misses"), "the activity line is numbers only: " + r.summary());
    }

    private static void writeInFlight() {
        FastSpeedReads r = running(0);
        check(!r.due(true, true, false, 0), "a write in flight: no read");
        check(!r.due(true, true, true, 0), "not even for a development capture");
        check(r.due(true, false, false, 50), "the write done: reads resume");
    }

    private static void background() {
        FastSpeedReads r = running(0);
        check(!r.wanted(true, true, false, false, 100), "Volt in the background: paused");
        check(!r.wanted(true, false, true, false, 100), "the link not ready: paused");
        check(wanted(r, FastSpeedReads.SHOWN_HOLD_MS), "riding mode said so within the hold: still wanted");
        check(!wanted(r, FastSpeedReads.SHOWN_HOLD_MS + 1), "riding mode closed (no refresh for the hold): paused");
        r.shown(5000);
        check(wanted(r, 5000), "riding mode open again: wanted again");
        FastSpeedReads never = new FastSpeedReads();
        never.reset(null);
        never.shown(0);
        check(!never.wanted(true, true, true, true, 0), "a model with no known layout: never, capture or not");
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
        check(!r.wanted(true, true, true, false, 5400) && !r.wanted(true, true, true, true, 5400), "stopped for misses: no reads, even for a capture");
        check(r.sampleKmh() == null && r.sampleMs() < 0, "and nothing shown from it: the pushes alone");
        check(r.misses() == 5, "misses counted: " + r.misses());
        r.reset(LAYOUT);
        check(r.stop() == FastSpeedReads.Stop.NONE && r.reads() == 0, "a new link starts again");
    }

    private static void refusedAndLayout() {
        FastSpeedReads r = running(0);
        r.asked(0);
        check(r.answered(1, new byte[0], 100) == null && r.stop() == FastSpeedReads.Stop.REFUSED, "an error status: stopped");
        check(!r.wanted(true, true, true, true, 200), "refused: no reads, even for a capture");
        FastSpeedReads l = running(0);
        l.asked(0);
        check(l.answered(0, Arrays.copyOf(answer(0x10, false), 12), 100) == null && l.stop() == FastSpeedReads.Stop.LAYOUT, "a different length: stopped");
        check(!l.wanted(true, true, true, false, 200), "a layout stop ends the reads");
        check(l.wanted(true, true, true, true, 200), "except for a development capture, which keeps the replies");
        l.asked(300);
        check(l.answered(0, answer(0x10, false), 400) == null && l.sampleKmh() == null, "but its speed is never shown again");
    }

    /** One byte holds 25.5 km/h at most: the 0x71 speed is used only below 20 km/h, the pushes alone above. */
    private static void cutOver() {
        FastSpeedReads r = running(0);
        r.pushed(19.9, 0);
        r.asked(0);
        check(r.answered(0, answer(199, false), 100) != null, "push 19.9, 0x71 19.9: shown");
        r.pushed(20.0, 1000);
        check(r.pushOnly(1000) && !r.due(true, false, false, 1000), "push at 20 km/h: pushes only, no read asked");
        check(r.due(true, false, true, 1000), "a development capture still asks");
        r.asked(1000);
        check(r.answered(0, answer(150, false), 1100) == null, "an answer while the push reads 20 km/h is not used");
        check(r.stop() == FastSpeedReads.Stop.NONE, "and is no fault");
        r.pushed(18.0, 2000);
        check(!r.pushOnly(2000) && r.due(true, false, false, 2000), "back below 20 km/h: reads again");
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
        check(FastSpeedReads.disagreeKmh(0) == 5 && FastSpeedReads.disagreeKmh(1000) == 11, "5 km/h, plus 6 km/h per second of the push's age");
        FastSpeedReads r = running(0);
        r.pushed(4.0, 0);
        r.asked(0);
        check(r.answered(0, answer(80, false), 100) != null, "push 4.0, 0x71 8.0 after 100 ms: within reach, shown");
        r.asked(400);
        check(r.answered(0, answer(150, false), 500) == null && r.stop() == FastSpeedReads.Stop.DISAGREES, "push 4.0, 0x71 15.0 after 500 ms: stopped");
        check(r.sampleKmh() == null, "nothing shown from it");
        // Past 25.5 km/h one byte would wrap (if that is what the firmware does): a "0.4" right after a push at 19 km/h stops it.
        FastSpeedReads wrap = running(0);
        wrap.pushed(19.0, 0);
        wrap.asked(200);
        check(wrap.answered(0, answer(4, false), 300) == null && wrap.stop() == FastSpeedReads.Stop.DISAGREES, "a wrapped byte (0.4 against 19.0): stopped");
        // The oldest push still counted (1.45 s): a hard start from 19.9 to a real 27 km/h would read 2.7 if wrapped; still stopped.
        FastSpeedReads late = running(0);
        late.pushed(19.9, 0);
        late.asked(1350);
        check(late.answered(0, answer(27, false), 1450) == null && late.stop() == FastSpeedReads.Stop.DISAGREES, "a wrapped byte 1.45 s after the push: stopped");
        check(FastSpeedReads.disagreeKmh(60_000) == 14, "the allowance stops growing at the push's freshness limit (1.5 s): 14 km/h");
        FastSpeedReads older = running(0);
        older.pushed(19.9, 0);
        older.asked(1500);
        check(older.answered(0, answer(80, false), 1600) == null && older.stop() == FastSpeedReads.Stop.NONE, "a push 1.6 s old is no reference: not used, no fault");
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

    private static void capture() {
        FastSpeedCapture c = new FastSpeedCapture();
        for (int cmd : new int[]{0x30, 0x31, 0x63, 0x7a, 0x70, 0x72, 0x74}) c.add(1, cmd, new byte[]{0, 1, 2});
        check(c.size() == 0, "never the owner check, the PIN or any other read");
        c.add(5, 0x92, new byte[]{0, 0x61, 0, 0x2a, 0});
        c.add(3, 0x71, new byte[]{0, 0x2a, 0x2a});
        c.add(4, 0x90, new byte[]{0, 1});
        String text = c.text();
        check(text.contains("3\t0x71\t002a2a\n4\t0x90\t0001\n5\t0x92\t0061002a00\n"), "time order, raw hex with the status byte: " + text);
        for (int i = 0; i < FastSpeedCapture.REPLIES + 10; i++) c.add(10 + i, 0x71, new byte[]{0});
        check(c.size() == FastSpeedCapture.REPLIES + 2, "a ring of " + FastSpeedCapture.REPLIES + " replies");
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
