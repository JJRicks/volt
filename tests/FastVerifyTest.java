package com.jjricks.volt;

import java.io.File;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.util.*;

/**
 * Faster live readings' automatic check (FastVerify; 2.0.8): on synthesized rides only (shaped like the owner's Dec 8 2026
 * captures on the UT5 Ultra X: reports about once a second, the ride read's byte wrapping every 25.6 km/h, the battery
 * read's current fresher than the reports), a well-behaved model passes for speed and for power; a wrong length, a byte 0
 * that isn't the speed, a speed in whole km/h, a 0x72 with its voltage elsewhere, a refusal and a scooter that never
 * leaves walking pace don't; nothing faster shows before VERIFIED; misses, the write pause and a reconnect mid-check; the
 * stored verdict across restarts and app updates; a later disagreement and its demotion; the switch's default.
 */
public final class FastVerifyTest {
    private static final int[] LAYOUT = {14, 0};
    private static final List<File> directories = new ArrayList<>();
    private static int checks;

    private static void check(boolean ok, String message) { checks++; if (!ok) throw new AssertionError(message); }

    public static void main(String[] args) throws Exception {
        try {
            models();
            records();
            verdicts();
            speedPasses();
            speedFails();
            slowRider();
            powerPasses();
            powerFails();
            refusalsAndMisses();
            chainDrops();
            failsWithoutDisagrees();
            writePause();
            powerCheckMode();
            reconnect();
            restartsAndUpdates();
            laterDisagreement();
            hardStops();
            constantByte();
            slowScooter();
            slowConstantBytes();
            slowLevelEdges();
            slowTripMax();
            mainTripMax();
            pendingBeforeWrap();
            segmentMaxRides();
            strikeKeepsMoving();
            disagreesStop();
            powerLoaded();
            powerAskedBeforePush();
            defaults();
            diagnostics();
        } finally {
            for (File d : directories) delete(d);
        }
        System.out.println("FastVerifyTest: " + checks + " checks passed");
    }

    private static DeviceDescriptor model(String serial, String pid) {
        return DeviceDescriptor.of(serial, pid, pid.isEmpty() ? 0 : 1000, null, false, DeviceDescriptor.Transport.STANDARD, 0);
    }

    /** Which scooters are checked: every identified family not verified by hand; never the simulator or an unknown one. */
    private static void models() {
        check(ModelRegistry.rideReadSpeedToVerify(model("Q2585ZZ9US7777777", "25852")) == null, "UT5 Ultra X: verified by hand, no check");
        check(Arrays.equals(ModelRegistry.rideReadSpeedToVerify(model("Q2538ZZ9US7777777", "")), LAYOUT), "UT5 MAX: checked against the Ultra X's layout");
        check(Arrays.equals(ModelRegistry.rideReadSpeedToVerify(model("Q2529ZZ9US7777777", "25292")), LAYOUT), "XT5 Max: checked");
        check(ModelRegistry.rideReadSpeedToVerify(model("", "")) == null, "an unidentified scooter: no check");
        check(ModelRegistry.rideReadSpeedToVerify(DeviceDescriptor.simulated("24431", 0)) == null, "the simulator: never reads");
        check(ModelRegistry.rideReadSpeedToVerify(null) == null, "no scooter: none");
    }

    /** The stored record: numbers only, round trip, unreadable is fresh. */
    private static void records() {
        FastVerify.Record r = FastVerify.Record.fresh(68);
        check(r.encode().equals("v=68;s=0;sn=0;sh=0;sw=0;sk=0;sl=0;p=0;pn=0;ph=0;pw=0;pk=0"), "a fresh record: " + r.encode());
        r.speed.state = FastVerify.State.VERIFYING; r.speed.samples = 23; r.speed.high = 7; r.speed.close = 22; r.speed.levels = 0b1011 << 2;
        r.power.fail(FastVerify.Why.NO_REPORT);
        FastVerify.Record back = FastVerify.Record.decode(r.encode(), 68);
        check(back.encode().equals(r.encode()), "round trip: " + back.encode());
        check(back.speed.state == FastVerify.State.VERIFYING && back.speed.samples == 23 && back.speed.levels == 0b1011 << 2 && back.speed.levelCount() == 3 && back.power.why == FastVerify.Why.NO_REPORT, "the counts and the reason survive");
        for (FastVerify.Why why : FastVerify.Why.values()) {
            if (why == FastVerify.Why.NONE) continue;
            FastVerify.Record f = FastVerify.Record.fresh(68); f.speed.fail(why);
            check(FastVerify.Record.decode(f.encode(), 68).speed.why == why, "every reason survives: " + why);
        }
        for (String bad : new String[]{"", "x", "v=68", "v=68;s=a;p=0", "v=68;s=2;;p=0", "s=2;p=2", "v=68;s=99;p=-4"}) {
            FastVerify.Record f = FastVerify.Record.decode(bad, 68);
            check(!f.speed.verified() && !f.power.verified(), "unreadable or unknown codes never read as VERIFIED: " + bad);
        }
        FastVerify.Record forged = FastVerify.Record.decode("v=68;s=1;sn=5;sh=900;sw=900;sk=0;p=0;pn=0;ph=0;pw=0;pk=0", 68);
        check(forged.speed.high == 5 && forged.speed.close == 5, "counts can't exceed the samples");
        check(r.summary().equals("Faster readings check: speed verifying 23/60 (7 high, 3 levels), power failed no_report"), "the activity line: " + r.summary());
        check(FastVerify.Record.decode("v=68;s=1;sn=5;sh=5;sw=5;sk=0;p=0;pn=0;ph=0;pw=0;pk=0", 68).speed.levels == 0, "a record from before levels: none yet");
    }

    /** One answer against the reports either side of it (and the one before those). */
    private static void verdicts() {
        FastVerify.Verdict v = FastVerify.speed(21.0, 19.0, 20.0, 22.0);
        check(v.counted && v.high && v.close, "between steady reports, inside their band: agrees");
        check(!FastVerify.speed(0.0, 0.0, 0.0, 0.0).counted, "standing still: not judged");
        check(!FastVerify.speed(21.0, Double.NaN, 20.0, 22.0).counted, "no report before the pair: not judged");
        check(!FastVerify.speed(9.0, 9.0, 9.0, 9.0).counted, "under 10 km/h: not judged");
        check(!FastVerify.speed(20.0, 10.0, 20.0, 30.0).counted && !FastVerify.speed(20.0, 30.0, 30.0, 21.0).counted,
                "a report 9+ km/h from the last (a launch, a hard stop): not judged");
        check(FastVerify.speed(20.0, 22.0, 28.0, 21.0).counted, "a turn the third report shows (up 6, down 7, 2 below where it began): judged, steady");
        check(FastVerify.speed(23.9, 22.0, 20.0, 21.0).close, "2.9 km/h above the band: close");
        check(!FastVerify.speed(24.5, 22.0, 20.0, 21.0).close && FastVerify.speed(24.5, 22.0, 20.0, 21.0).counted, "3.5 km/h above: counted, not close (never a verdict by itself)");
        check(FastVerify.speed(Double.NaN, 30.0, 30.0, 30.0).counted && !FastVerify.speed(Double.NaN, 30.0, 30.0, 30.0).close, "no band fitted (a disagreement): counted, not close");
        FastVerify.Verdict p = FastVerify.power(60.1, 30.0, 60.4, 10.0, 59.9, 40.0);
        check(p.close && p.high && p.counted, "inside the band (fresher current between the reports): agrees");
        check(FastVerify.power(60.1, 42.9, 60.4, 10.0, 59.9, 40.0).close, "2.9 A beyond the band's top: still agrees");
        check(!FastVerify.power(60.1, 44.5, 60.4, 10.0, 59.9, 40.0).close, "4.5 A beyond: not");
        check(!FastVerify.power(61.0, 20.0, 60.4, 10.0, 59.9, 40.0).close && !FastVerify.power(64.0, 20.0, 60.4, 10.0, 59.9, 40.0).close, "0.6 V or 3.6 V over: not close");
        check(!FastVerify.power(65.0, 0.0, 65.0, 0.0, 65.0, 0.0).counted, "at rest: not counted at all (review of 90cc5cc, F10)");
        check(FastVerify.outside(5, 3, 7) == 0 && FastVerify.outside(2, 3, 7) == 1 && FastVerify.outside(9, 7, 3) == 2, "outside the band");
    }
    // ---- A synthesized ride: truth(t) km/h, reports every ~1 s, the read loop in check mode ----

    /** Speed (km/h) at t ms on a 90 s loop, continuous: a launch to 40 km/h (past the wrap at 25.6), cruising, braking, stops. */
    static double truth(long t) {
        double s = (t % 90_000) / 1000.0;
        if (s < 8) return s * 5;            // 0 -> 40 at 5 km/h/s
        if (s < 30) return 40 - (s - 8) * 0.3 + 2 * Math.sin(s - 8);
        if (s < 36) return 33.4 - (s - 30) * 4.5;
        if (s < 50) return 6.4 + (s - 36) * 1.2;
        if (s < 60) return 23.2 - (s - 50) * 2.32;
        return s < 64 ? 0 : s < 77 ? (s - 64) * 0.9 : (90 - s) * 0.9;
    }
    static int tenths(double kmh) { return (int) Math.round(kmh * 10); }

    /** The Ultra X's 0x71 answer: byte 0 = (speed x10) mod 256. */
    static byte[] answer(int byte0) { byte[] p = new byte[14]; p[0] = (byte) byte0; p[1] = 0x2a; p[9] = 0x3f; return p; }

    interface Wire { byte[] payload(long t); }

    /** Runs the check-mode read loop for this long; returns the link (its record holds the verdict). */
    static FastVerify.Link rideSpeed(FastVerify.Link link, FastSpeedReads r, Wire wire, long fromMs, long toMs, boolean[] shownEarly) {
        long nextReport = fromMs + 400, answerAt = -1;
        for (long t = fromMs; t < toMs; t += 50) {
            r.showing(link.speedShown());
            if (!link.record.speed.open() && !link.speedShown()) break;
            r.shown(t);
            if (t >= nextReport) {
                double kmh = Math.round(truth(t) * 10) / 10.0;
                long drops = r.disagreements(); FastSpeedReads.Stop before = r.stop();
                r.pushed(kmh, t); link.speedReport(kmh, t);
                if (r.disagreements() != drops) link.speedDisagreed(t, t);
                if (r.stop() != before && forwardStops) link.speedStop(r.stop());
                nextReport = t + 1050;
            }
            r.expire(t);
            if (answerAt >= 0 && t >= answerAt) {
                FastSpeedReads.Stop before = r.stop(); long drops = r.disagreements();
                r.answered(0, wire.payload(answerAt - 100), t);
                Double kmh = r.checkKmh();
                if (r.wireKmh() != null) link.speedRead(r.wireKmh(), r.answerAskedMs());
                if (kmh != null) link.speedAnswer(kmh, r.answerAskedMs(), t);
                if (r.disagreements() != drops) link.speedDisagreed(r.answerAskedMs(), t);
                if (r.stop() != before && forwardStops) link.speedStop(r.stop());
                answerAt = -1;
            }
            if (!link.speedShown() && r.sampleKmh() != null && shownEarly != null) shownEarly[0] = true;
            if (r.due(r.wanted(true, true, true, t), false, t)) { r.asked(t); answerAt = t + 150; }
        }
        return link;
    }
    /** failsWithoutDisagrees(): whether rideSpeed hands the reads' stops to the check. */
    static boolean forwardStops = true;
    static FastSpeedReads reads() { FastSpeedReads r = new FastSpeedReads(); r.reset(LAYOUT); return r; }
    static final Wire GOOD = t -> answer(tenths(truth(t)) & 255);

    private static void speedPasses() {
        FastVerify.Link link = new FastVerify.Link(FastVerify.Record.fresh(68));
        FastSpeedReads r = reads();
        boolean[] early = {false};
        r.showing(false);
        check(r.due(true, false, 0) && !r.showing(), "checking: reads go, at the check's pace");
        rideSpeed(link, r, GOOD, 0, 10_000, early);
        check(link.record.speed.state == FastVerify.State.VERIFYING, "10 s in: still checking: " + link.record.speed.text());
        check(link.takeChanged(), "the counts changed: saved");
        rideSpeed(link, r, GOOD, 10_000, 200_000, early);
        check(link.record.speed.verified(), "a well-behaved model passes: " + link.record.speed.text());
        check(!early[0], "nothing faster shows before VERIFIED");
        check(link.speedShown(), "VERIFIED: shown on this link");
        r.showing(link.speedShown());
        check(r.showing(), "and the reads show again at the faster pace");
        // It never counted standing still: the 4 s stop doesn't add.
        check(link.record.speed.close >= FastVerify.SPEED_SHARE * link.record.speed.samples, "the share agreeing");
    }

    private static FastVerify.Record runSpeed(Wire wire, long ms) {
        FastVerify.Link link = new FastVerify.Link(FastVerify.Record.fresh(68));
        FastSpeedReads r = reads();
        boolean[] early = {false};
        rideSpeed(link, r, wire, 0, ms, early);
        check(!early[0], "nothing shown while checking");
        return link.record;
    }

    private static void speedFails() {
        FastVerify.Record wrongLength = runSpeed(t -> Arrays.copyOf(answer(tenths(truth(t)) & 255), 12), 20_000);
        check(wrongLength.speed.failed() && wrongLength.speed.why == FastVerify.Why.LAYOUT, "a 12-byte answer: FAILED (layout): " + wrongLength.speed.text());
        FastVerify.Record battery = runSpeed(t -> answer(87), 200_000);
        check(battery.speed.failed(), "byte 0 is the battery's 87%: FAILED: " + battery.speed.text());
        FastVerify.Record whole = runSpeed(t -> answer((int) Math.round(truth(t)) & 255), 200_000);
        check(!whole.speed.verified(), "byte 0 in whole km/h, not tenths: never VERIFIED: " + whole.speed.text());
        FastVerify.Record counter = runSpeed(t -> answer((int) ((t / 300) * 37 & 255)), 200_000);
        check(counter.speed.failed(), "byte 0 a counter: FAILED: " + counter.speed.text());
        FastVerify.Record late = runSpeed(t -> answer(tenths(truth(Math.max(0, t - 2500))) & 255), 200_000);
        check(!late.speed.verified(), "a speed 2.5 s behind the reports: never VERIFIED: " + late.speed.text());
    }
    /** A rider who never passes 10 km/h: still checking (never VERIFIED on walking pace alone), and never FAILED for it. */
    private static void slowRider() {
        FastVerify.Link link = new FastVerify.Link(FastVerify.Record.fresh(68));
        long report = 0;
        for (long t = 0; t < 400_000; t += 500) {
            double kmh = 6 + 2 * Math.sin(t / 7000.0);
            if (t >= report) { link.speedReport(Math.round(kmh * 10) / 10.0, t); report = t + 1000; }
            else link.speedAnswer(Math.round(kmh * 10) / 10.0, t - 100, t);
        }
        check(link.record.speed.open() && link.record.speed.samples == 0 && !link.takeChanged(),
                "walking pace only: nothing judged, nothing stored: " + link.record.speed.text());
    }

    // ---- Power: reports of {volts, amps} about once a second; 0x72 answers fresher between them ----

    static double amps(long t) { double s = (t % 60_000) / 1000.0; return s < 5 ? 0 : s < 20 ? 45 * Math.abs(Math.sin(s / 2)) : s < 25 ? -6 : s < 50 ? 15 + 10 * Math.sin(s) : 0; }
    static double volts(long t) { return 65.0 - amps(t) * 0.05; }

    static byte[] battery(double v, double a) {
        byte[] p = new byte[36];
        p[1] = 87; put(p, 2, Math.round(v * 1000)); put(p, 6, a < 0 ? 0x80000000L | Math.round(-a * 1000) : Math.round(a * 1000));
        return p;
    }
    static byte[] status(double v, double a) {
        byte[] p = new byte[17];
        put(p, 8, Math.round(v * 1000)); put(p, 12, a < 0 ? 0x80000000L | Math.round(-a * 1000) : Math.round(a * 1000));
        return p;
    }
    static void put(byte[] p, int at, long v) { for (int i = 0; i < 4; i++) p[at + i] = (byte) (v >> (8 * i)); }

    interface Battery { byte[] payload(long t); }
    /** As BleController: FastPowerReads decodes both (Telemetry's sign rule; no 0x79 sign state here). */
    static double[] decode(byte[] p) {
        FastPowerReads.Sample s = FastPowerReads.decode(p, FastPowerReads.VOLTAGE_AT, FastPowerReads.CURRENT_AT, null);
        return s == null ? null : new double[]{s.volts, s.amps};
    }
    static double[] report(byte[] p) { FastPowerReads.Sample s = FastPowerReads.push(p, null); return s == null ? null : new double[]{s.volts, s.amps}; }

    static FastVerify.Record ridePower(FastVerify.Link link, Battery wire, long fromMs, long toMs) {
        long report = fromMs + 300;
        for (long t = fromMs; t < toMs; t += 500) {
            if (t >= report) {
                double[] s = report(status(volts(t), amps(t)));
                link.powerReport(s[0], s[1], t); report = t + 1000;
            } else {
                byte[] p = wire.payload(t);
                // FastPowerReads.answered stops on a length other than LENGTH (LAYOUT); BleController hands the stop over.
                if (p.length != FastPowerReads.LENGTH) { link.powerStop(FastVerify.Link.why(FastSpeedReads.Stop.LAYOUT)); continue; }
                double[] b = decode(p);
                if (b == null) continue;   // a voltage of 0 reads as absent (FastPowerReads.decode): nothing to judge
                link.powerAnswer(b[0], b[1], t - 100, t);
            }
        }
        return link.record;
    }

    private static void powerPasses() {
        check(Arrays.equals(decode(battery(60.123, -9.69)), new double[]{60.123, -9.69}), "fixture: 0x72 volts at 2-5, amps at 6-9 with bit 31 the sign");
        check(Arrays.equals(report(status(59.66, 58.34)), new double[]{59.66, 58.34}), "fixture: 0x90 volts at 8-11, amps at 12-15");
        check(report(new byte[15]) == null, "a 0x90 too short to carry them: none");
        FastVerify.Link link = new FastVerify.Link(FastVerify.Record.fresh(68));
        ridePower(link, t -> battery(volts(t), amps(t)), 0, 120_000);
        check(link.record.power.verified(), "a well-behaved 0x72 passes: " + link.record.power.text());
        check(link.powerShown() && link.record.speed.state == FastVerify.State.UNKNOWN, "power on its own: speed untouched");
    }

    private static void powerFails() {
        FastVerify.Record swapped = ridePower(new FastVerify.Link(FastVerify.Record.fresh(68)), t -> {
            byte[] p = battery(volts(t), amps(t)); byte[] q = p.clone();
            System.arraycopy(p, 2, q, 6, 4); System.arraycopy(p, 6, q, 2, 4); return q;
        }, 0, 120_000);
        check(swapped.power.failed() && swapped.power.why == FastVerify.Why.SPREAD, "voltage and current elsewhere: FAILED: " + swapped.power.text());
        FastVerify.Record zero = ridePower(new FastVerify.Link(FastVerify.Record.fresh(68)), t -> battery(volts(t), 0), 0, 120_000);
        check(zero.power.failed() && zero.power.why == FastVerify.Why.SPREAD, "a current that never moves: FAILED (spread): " + zero.power.text());
        FastVerify.Record tenth = ridePower(new FastVerify.Link(FastVerify.Record.fresh(68)), t -> battery(volts(t), amps(t) / 10), 0, 120_000);
        check(tenth.power.failed(), "current in another unit: FAILED: " + tenth.power.text());
        FastVerify.Record shortAnswer = ridePower(new FastVerify.Link(FastVerify.Record.fresh(68)), t -> new byte[8], 0, 10_000);
        check(shortAnswer.power.failed() && shortAnswer.power.why == FastVerify.Why.LAYOUT, "a 0x72 too short: FAILED (layout)");
        // No 0x90 report on a link (a scooter off but answering, or reports that never carry power): no power verdict (F11).
        FastVerify.Link unreported = new FastVerify.Link(FastVerify.Record.fresh(68));
        for (int i = 0; i < 200; i++) unreported.powerAnswer(60, 10, i * 300L, i * 300L + 100);
        check(unreported.record.power.state == FastVerify.State.UNKNOWN && !unreported.takeChanged(),
                "200 power answers and no report: nothing judged, nothing stored: " + unreported.record.power.text());
    }

    private static void refusalsAndMisses() {
        FastVerify.Link link = new FastVerify.Link(FastVerify.Record.fresh(68));
        FastSpeedReads r = reads(); r.showing(false); r.shown(0);
        r.asked(0);
        r.answered(1, new byte[0], 100);
        link.speedStop(r.stop());
        check(link.record.speed.failed() && link.record.speed.why == FastVerify.Why.REFUSED, "an error status: FAILED (refused)");
        FastVerify.Link missed = new FastVerify.Link(FastVerify.Record.fresh(68));
        FastSpeedReads m = reads(); m.showing(false); m.shown(0);
        for (long t = 0; t < 3000; t += 1000) { m.asked(t); m.expire(t + 1000); }
        check(m.stop() == FastSpeedReads.Stop.MISSES && !m.wanted(true, true, true, 3000), "three misses: the reads stop for the link");
        missed.speedStop(m.stop());
        check(missed.record.speed.open() && !missed.takeChanged(), "misses are the link's, not the model's: nothing stored");
        check(FastVerify.Link.why(FastSpeedReads.Stop.NONE) == FastVerify.Why.NONE && FastVerify.Link.why(null) == FastVerify.Why.NONE, "no stop: no reason");
    }

    /**
     * The reads' push check (#996's final round) in check mode: the check gets every answer exactly one band fits, shown or
     * not; a push the answers disagree with is one answer that didn't agree, counted once, never a failure by itself; and
     * nothing fast (display, Max, moving evidence) leaves the reads while verifying.
     */
    private static void chainDrops() {
        FastSpeedReads r = reads(); r.showing(false); r.shown(0);
        r.pushed(30.0, 0); r.asked(100);
        check(r.answered(0, answer(300 & 255), 250) == null && r.checkKmh() != null && r.checkKmh() == 30.0,
                "verifying: one band fits (30.0), the check gets it, nothing is returned for showing");
        r.shown(1100); r.asked(1100); r.pushed(30.5, 1150);
        r.answered(0, answer(305 & 255), 1250);
        check(r.checkKmh() != null && r.checkKmh() == 30.5, "asked before the push landed: never shown, but the check still gets 30.5: " + r.checkKmh());
        r.shown(1400); r.pushed(31.0, 1400);
        check(r.sampleKmh() == null && r.movingKmh() == null && r.top(0) == null,
                "verifying: no shown speed, no moving evidence for the stillness gates, no Max, even after a push agreed");
        long d = r.disagreements();
        r.shown(1500); r.asked(1500); r.answered(0, answer(320 & 255), 1650);
        r.shown(1800); r.pushed(50.0, 1800);
        check(r.disagreements() == d + 1 && r.stop() == FastSpeedReads.Stop.NONE, "a push the chain can't reach: one disagreement, no stop");
        r.shown(1900); r.pushed(50.0, 1900);
        check(r.disagreements() == d + 1, "the chain already dropped: a second push has nothing to disagree with");

        // Showing again (a VERIFIED verdict mid-link): the evidence starts afresh, then flows; back to verifying clears it.
        FastSpeedReads v = reads(); v.showing(false); v.shown(0);
        v.pushed(30.0, 0); v.asked(100); v.answered(0, answer(300 & 255), 250);
        v.showing(true);
        check(v.sampleKmh() == null && v.movingKmh() == null, "nothing read while verifying is shown after the switch to showing");
        v.shown(400); v.asked(400); v.answered(0, answer(302 & 255), 550);
        check(v.sampleKmh() != null && v.sampleKmh() == 30.2 && v.movingKmh() != null && v.periodMs() == FastSpeedReads.PERIOD_MS,
                "showing: the next answer is shown and is moving evidence, at the faster pace");
        v.showing(false);
        check(v.sampleKmh() == null && v.top(0) == null && v.periodMs() == FastVerify.VERIFY_PERIOD_MS,
                "back to verifying: the shown speed and Max gone, the check's pace");
        check(v.movingKmh() != null && v.movingKmh() >= 30.2 && v.movingMs() == 550, "but the moving evidence stays until it ages out (F07)");
        v.asked(700); v.answered(0, answer(310 & 255), 850);
        check(v.movingMs() == 550, "and nothing read while verifying adds to it");

        FastVerify.Link link = new FastVerify.Link(FastVerify.Record.fresh(68));
        link.speedReport(30.0, 0); link.speedReport(30.0, 1000);
        link.speedDisagreed(1100, 1250); link.speedDisagreed(1400, 1550);
        link.speedReport(30.0, 2000);
        check(link.record.speed.open() && link.record.speed.samples == 2 && link.record.speed.close == 0 && link.record.speed.high == 2,
                "two disagreements between steady reports at 30 km/h: two answers that didn't agree, still checking: " + link.record.speed.text());
        link.speedAnswer(30.0 + FastSpeedReads.WRAP_KMH, 2100, 2250); link.speedReport(30.0, 3000);
        check(link.record.speed.open() && link.record.speed.samples == 3 && link.record.speed.close == 0,
                "an answer a wrap away: not close, and never a verdict by itself: " + link.record.speed.text());
        link.speedDisagreed(2900, 3100); link.speedAnswer(30.0, 2900, 3100); link.speedReport(30.0, 4000);
        check(link.record.speed.samples == 3, "asked before a report landed and answered after it: never judged");
        link.speedDisagreed(4000, 4000); link.speedReport(31.0, 5000);
        check(link.record.speed.samples == 4, "a report the chain disagreed with: judged like an answer at that report");

        // VERIFIED: a disagreeing push is one miss in the watch window, not a strike by itself.
        FastVerify.Record ok = FastVerify.Record.fresh(68);
        ok.speed.state = FastVerify.State.VERIFIED; ok.speed.samples = 60; ok.speed.high = 20; ok.speed.close = 60;
        FastVerify.Link watch = new FastVerify.Link(ok);
        watch.speedReport(30.0, 0); watch.speedReport(30.0, 1000); watch.speedDisagreed(1000, 1000); watch.speedReport(30.0, 2000);
        check(watch.speedShown() && ok.speed.strikes == 0, "VERIFIED: one disagreeing push is no strike");
    }

    /** A wrong layout never VERIFIES on the check's own statistics, never needing the reads' DISAGREES stop. */
    private static void failsWithoutDisagrees() {
        forwardStops = false;
        try {
            FastVerify.Record battery = runSpeed(t -> answer(87), 200_000);
            check(!battery.speed.verified(), "byte 0 the battery's 87%, no stop forwarded: never VERIFIED: " + battery.speed.text());
            FastVerify.Record whole = runSpeed(t -> answer((int) Math.round(truth(t)) & 255), 200_000);
            check(!whole.speed.verified(), "whole km/h, no stop forwarded: never VERIFIED: " + whole.speed.text());
            FastVerify.Record counter = runSpeed(t -> answer((int) ((t / 300) * 37 & 255)), 200_000);
            check(counter.speed.failed(), "a counter, no stop forwarded: FAILED: " + counter.speed.text());
            FastVerify.Record late = runSpeed(t -> answer(tenths(truth(Math.max(0, t - 2500))) & 255), 200_000);
            check(!late.speed.verified(), "2.5 s late, no stop forwarded: never VERIFIED: " + late.speed.text());
            FastVerify.Record good = runSpeed(GOOD, 200_000);
            check(good.speed.verified(), "and a good model still VERIFIES: " + good.speed.text());
        } finally { forwardStops = true; }
    }
    /** The power reads in check mode: the check's pace, nothing shown, the write pause. */
    private static void powerCheckMode() {
        FastPowerReads p = new FastPowerReads();
        p.reset(true); p.showing(false); p.shown(0);
        p.pushed(60, 10, 0);
        check(!p.due(true, true, true, false, 0), "checking power, a write in flight: no read");
        check(p.due(true, true, false, false, 0), "the write done: the read goes");
        p.asked(0, false);
        check(p.answered(0, battery(60, 10), null, 150) != null && p.sampleW() == null && p.sampleMs() < 0, "checking: an agreeing answer is not shown");
        check(!p.due(true, true, false, false, FastPowerReads.PERIOD_MS - 1) && p.due(true, true, false, false, FastPowerReads.PERIOD_MS),
                "0x72 at its own pace while checking (never faster than showing)");
        p.showing(true);
        check(p.due(true, true, false, false, FastPowerReads.PERIOD_MS) && p.sampleW() != null, "VERIFIED: shown, at the faster pace");
    }

    private static void writePause() {
        FastSpeedReads r = reads(); r.showing(false); r.shown(0);
        check(!r.due(true, true, 0), "checking, a write in flight: no read");
        check(r.due(true, false, 0), "the write done: the read goes");
        r.asked(0); r.answered(0, answer(0), 150);
        check(!r.due(true, false, 299) && r.due(true, false, 300), "checking: the showing pace (FastVerify.VERIFY_PERIOD_MS), so the unwrap finds one band as often");
        check(!r.due(true, true, 300), "and a write still pauses it");
        r.showing(true);
        check(r.due(true, false, 300), "showing: the same pace");
        check(FastVerify.VERIFY_PERIOD_MS == FastSpeedReads.PERIOD_MS && FastSpeedReads.PERIOD_MS == 300, "the paces");
    }

    /** A reconnect mid-check: the counts carry over (stored), an answer from the old link is never judged on the new one. */
    private static void reconnect() {
        FastVerify.Link first = new FastVerify.Link(FastVerify.Record.fresh(68));
        rideSpeed(first, reads(), GOOD, 0, 12_000, null);
        int samples = first.record.speed.samples;
        check(samples > 5 && first.record.speed.open(), "mid-check at the drop: " + first.record.speed.text());
        first.speedAnswer(55.0, 40_000, 40_100);
        first.end();
        String stored = first.record.encode();
        FastVerify.Link second = new FastVerify.Link(FastVerify.Record.decode(stored, 68));
        check(second.record.speed.samples == samples, "the new link starts from the stored counts");
        second.speedReport(0.0, 41_000);
        second.speedReport(0.0, 42_000);
        check(second.record.speed.samples == samples && !second.record.speed.failed(), "the old link's answer is never judged against the new link's reports");
        rideSpeed(second, reads(), GOOD, 42_000, 250_000, null);
        check(second.record.speed.verified(), "and the check finishes on the new link: " + second.record.speed.text());
    }

    /** FAILED is kept across restarts of the same version and starts again after an app update; VERIFIED carries over. */
    private static void restartsAndUpdates() {
        FastVerify.Record r = FastVerify.Record.fresh(68);
        r.speed.fail(FastVerify.Why.DISAGREES);
        r.power.state = FastVerify.State.VERIFIED; r.power.samples = 60; r.power.high = 20; r.power.close = 60;
        FastVerify.Record restarted = FastVerify.Record.decode(r.encode(), 68);
        check(restarted.speed.failed() && restarted.speed.why == FastVerify.Why.DISAGREES, "a restart: still FAILED, no retry");
        check(restarted.power.verified(), "and power still VERIFIED");
        FastVerify.Record updated = FastVerify.Record.decode(r.encode(), 69);
        check(updated.speed.state == FastVerify.State.UNKNOWN && updated.speed.samples == 0, "an app update: FAILED checks again from the start");
        check(updated.power.verified() && updated.version == 69, "VERIFIED carries over; the record is the new version's");
        check(updated.encode().startsWith("v=69;s=0;"), "stored as the new version: " + updated.encode());
        FastVerify.Record downgraded = FastVerify.Record.decode(r.encode(), 67);
        check(downgraded.speed.open(), "another version either way: checks again");
    }

    /** A VERIFIED scooter that later disagrees: that link stops showing; a repeat on the next link demotes it. */
    private static void laterDisagreement() {
        FastVerify.Record r = FastVerify.Record.fresh(68);
        r.speed.state = FastVerify.State.VERIFIED; r.speed.samples = 60; r.speed.high = 20; r.speed.close = 60;
        FastVerify.Link a = new FastVerify.Link(r);
        a.speedReport(30.0, 0); a.speedReport(30.0, 1000); a.speedAnswer(39.0, 1100, 1500); a.speedReport(30.0, 2000);
        check(a.speedShown() && r.speed.strikes == 0, "one answer far off: never a strike by itself (only the window or a stop)");
        a.speedStop(FastSpeedReads.Stop.DISAGREES);
        check(!a.speedShown() && r.speed.verified() && r.speed.strikes == 1 && a.takeChanged(), "the reads' disagreement stop: this link stops showing, one strike");
        a.speedStop(FastSpeedReads.Stop.DISAGREES);
        check(r.speed.strikes == 1, "one strike per link");
        a.end();
        FastVerify.Link clean = new FastVerify.Link(FastVerify.Record.decode(r.encode(), 68));
        rideSpeed(clean, reads(), GOOD, 0, 200_000, null);
        check(clean.speedShown(), "a clean link shows");
        clean.end();
        check(clean.record.speed.strikes == 0, "and a clean link clears the strike: " + clean.record.encode());
        FastVerify.Record s = clean.record;
        FastVerify.Link b = new FastVerify.Link(s);
        b.speedStop(FastSpeedReads.Stop.DISAGREES);
        check(!b.speedShown() && s.speed.strikes == 1 && s.speed.verified(), "the reads' own disagreement stop: a strike");
        b.end();
        FastVerify.Link c = new FastVerify.Link(FastVerify.Record.decode(s.encode(), 68));
        // Fewer than WATCH_SHARE of the last WATCH_WINDOW agreeing (e.g. a byte that stops at 25.5 while the reports say 30).
        long t = 1000;
        c.speedReport(30.0, 0); c.speedReport(30.0, t);
        for (int i = 0; i < FastVerify.WATCH_WINDOW - 1; i++) { c.speedAnswer(25.5, t + 100, t + 500); t += 1000; c.speedReport(30.0, t); }
        check(c.speedShown(), "19 off by 4.5 km/h: not yet a full window");
        c.speedAnswer(25.5, t + 100, t + 500); t += 1000; c.speedReport(30.0, t);
        check(!c.speedShown() && c.record.speed.failed() && c.record.speed.why == FastVerify.Why.DEMOTED, "a second link in a row: demoted, FAILED: " + c.record.speed.text());
        FastVerify.Link registry = new FastVerify.Link(FastVerify.Record.fresh(68));
        registry.speedStop(FastSpeedReads.Stop.LAYOUT);
        check(registry.record.speed.why == FastVerify.Why.LAYOUT, "fixture");
    }

    // ---- Review of 90cc5cc (round 1) ----

    /** OneBrake: launch to 30 km/h, cruise, one stop at rate km/h/s starting phase ms after a push; the byte IS the speed. */
    static FastVerify.Link oneBrake(FastVerify.Record record, double rate, long phase) {
        FastSpeedReads r = reads(); FastVerify.Link l = new FastVerify.Link(record);
        r.showing(l.speedShown());
        long brakeAt = 10 * 1065 + phase, nextPush = 0, nextAsk = 50;
        java.util.function.LongToDoubleFunction v = t -> t < brakeAt ? Math.min(30, Math.max(0, (t - 1000) / 1000.0 * 8)) : Math.max(0, 30 - rate * (t - brakeAt) / 1000.0);
        for (long t = 0; t <= 14_000; t += 5) {
            r.showing(l.speedShown());
            if (t >= nextPush) {
                double kmh = Math.round(v.applyAsDouble(t) * 10) / 10.0; long d = r.disagreements(); FastSpeedReads.Stop before = r.stop();
                r.pushed(kmh, t); l.speedReport(kmh, t);
                if (r.disagreements() != d) l.speedDisagreed(t, t);
                if (r.stop() != before) l.speedStop(r.stop());
                nextPush += 1065;
            }
            if (t >= nextAsk) {
                r.asked(t); long land = t + 150; double read = v.applyAsDouble(t + 110);
                long d = r.disagreements(); FastSpeedReads.Stop before = r.stop();
                r.answered(0, answer(tenths(read) & 255), land);
                Double k = r.checkKmh(); if (k != null) l.speedAnswer(k, r.answerAskedMs(), land);
                if (r.disagreements() != d) l.speedDisagreed(r.answerAskedMs(), land);
                if (r.stop() != before) l.speedStop(r.stop());
                nextAsk = t + 300;
            }
        }
        return l;
    }

    /** F09/F13/F03: hard braking and launches never FAIL a good byte, and never strike a VERIFIED one. */
    private static void hardStops() {
        for (double rate : new double[]{20, 25, 30, 40}) {
            for (long phase = 0; phase < 1065; phase += 50) {
                FastVerify.Link l = oneBrake(FastVerify.Record.fresh(68), rate, phase);
                check(!l.record.speed.failed(), "a stop at " + rate + " km/h/s, " + phase + " ms after a push: never FAILED: " + l.record.speed.text());
                FastVerify.Record ok = FastVerify.Record.fresh(68);
                ok.speed.state = FastVerify.State.VERIFIED; ok.speed.samples = 60; ok.speed.high = 60; ok.speed.close = 60;
                FastVerify.Link w = oneBrake(ok, rate, phase);
                check(w.speedShown() && ok.speed.strikes == 0, "VERIFIED, the same stop: no strike: " + ok.encode());
            }
        }
        // The chord case from the review: 25.2 asked after a 30.0 report, landing before an 11.6 one: not judged at all.
        FastVerify.Link l = new FastVerify.Link(FastVerify.Record.fresh(68));
        l.speedReport(30.0, 0); l.speedReport(30.0, 1065); l.speedAnswer(25.2, 1500, 1715); l.speedReport(11.6, 2130);
        check(l.record.speed.state == FastVerify.State.UNKNOWN, "braking between two reports: not judged: " + l.record.speed.text());
    }

    /** F08: a constant byte (87: 8.7 / 34.3 / 59.9 km/h) never VERIFIES, even cruising at exactly 34.3 km/h for ever. */
    private static void constantByte() {
        FastVerify.Link l = new FastVerify.Link(FastVerify.Record.fresh(68));
        FastSpeedReads r = reads(); r.showing(false);
        long t = 0;
        for (int i = 0; i < 2000; i++) {
            long d = r.disagreements();
            r.pushed(34.3, t); l.speedReport(34.3, t);
            if (r.disagreements() != d) l.speedDisagreed(t, t);
            for (long ask = t + 50; ask < t + 1000; ask += 300) {
                r.asked(ask); r.answered(0, answer(87), ask + 150);
                Double k = r.checkKmh(); if (k != null) l.speedAnswer(k, r.answerAskedMs(), ask + 150);
            }
            t += 1065;
        }
        check(l.record.speed.samples > 1000 && l.record.speed.close == l.record.speed.samples && !l.record.speed.verified() && l.record.speed.levelCount() == 1,
                "87 while cruising at 34.3 for 35 minutes: every answer agrees, one level, never VERIFIED: " + l.record.speed.text());
        // Cruises at every speed the byte can match (8.7, 34.3, 59.9) still make 3 levels at most (LEVELS is 4).
        FastVerify.Link m = new FastVerify.Link(FastVerify.Record.fresh(68));
        t = 0;
        for (double kmh : new double[]{34.3, 59.9, 11.0, 34.3, 59.9}) {
            for (int i = 0; i < 100; i++) { m.speedReport(kmh, t); m.speedAnswer(FastSpeedReads.nearest(8.7, kmh), t + 100, t + 300); t += 1000; }
        }
        check(!m.record.speed.verified() && m.record.speed.levelCount() <= 3, "cruises at each speed 87 matches: never 4 levels: " + m.record.speed.text());
        // A good byte over the same kind of cruises at 4 speeds VERIFIES (38 then 30: it follows the speed down too).
        FastVerify.Link g = new FastVerify.Link(FastVerify.Record.fresh(68));
        t = 0;
        for (double kmh : new double[]{38, 30, 22, 15}) {
            for (int i = 0; i < 20; i++) { g.speedReport(kmh, t); g.speedAnswer(kmh + 0.4, t + 100, t + 300); t += 1000; }
        }
        check(g.record.speed.verified(), "a byte that follows 4 cruises: VERIFIED: " + g.record.speed.text());
    }

    // ---- Slow scooters (review of f5f79c94, P3: one that never reads 20 km/h could never verify faster speed) ----

    /** A 20 km/h-limited model's loop (60 s): launch to 19.6, cruise just under it, ease to 12, cruise, up to 15, stop. Never 20. */
    static double limited(long t) {
        double s = (t % 60_000) / 1000.0;
        if (s < 5) return s * 3.92;
        if (s < 20) return 19.6 - 0.3 * Math.abs(Math.sin(s));
        if (s < 27.6) return 19.6 - (s - 20);
        if (s < 38) return 12 + 0.5 * Math.sin(s);
        if (s < 41) return 12 + (s - 38);
        if (s < 50) return 15;
        return s < 53 ? 15 - (s - 50) * 5 : 0;
    }
    /** A rider who never passes 15 km/h (an Eco cap): launch to 15, cruise, ease to 10, cruise, back to 15, stop. */
    static double eco(long t) {
        double s = (t % 50_000) / 1000.0;
        if (s < 5) return s * 3;
        if (s < 18) return 15;
        if (s < 23) return 15 - (s - 18);
        if (s < 33) return 10.5 + 0.4 * Math.sin(s);
        if (s < 38) return 10.5 + (s - 33) * 0.9;
        if (s < 44) return 15;
        return s < 47 ? 15 - (s - 44) * 5 : 0;
    }

    /** Stop-and-go under 20 km/h (25 s): launch to 19.5 at 4 km/h/s, cruise, brake to 11, cruise, launch again, stop. */
    static double stopGo(long t) {
        double s = (t % 25_000) / 1000.0;
        if (s < 4.875) return s * 4;
        if (s < 9) return 19.5;
        if (s < 11.125) return 19.5 - (s - 9) * 4;
        if (s < 14) return 11;
        if (s < 16.125) return 11 + (s - 14) * 4;
        if (s < 19) return 19.5;
        return s < 22.9 ? 19.5 - (s - 19) * 5 : 0;
    }
    /** rideSpeed's loop on another road (km/h at t ms); top[0] gets the highest report. */
    static FastVerify.Link rideRoad(FastVerify.Link link, java.util.function.LongToDoubleFunction road, Wire wire, long toMs, double[] top) {
        FastSpeedReads r = reads();
        long nextReport = 400, answerAt = -1;
        for (long t = 0; t < toMs; t += 50) {
            r.showing(link.speedShown());
            if (!link.record.speed.open() && !link.speedShown()) break;
            r.shown(t);
            if (t >= nextReport) {
                double kmh = Math.round(road.applyAsDouble(t) * 10) / 10.0;
                top[0] = Math.max(top[0], kmh);
                long drops = r.disagreements(); FastSpeedReads.Stop before = r.stop();
                r.pushed(kmh, t); link.speedReport(kmh, t);
                if (r.disagreements() != drops) link.speedDisagreed(t, t);
                if (r.stop() != before) link.speedStop(r.stop());
                nextReport = t + 1050;
            }
            r.expire(t);
            if (answerAt >= 0 && t >= answerAt) {
                FastSpeedReads.Stop before = r.stop(); long drops = r.disagreements();
                r.answered(0, wire.payload(answerAt - 100), t);
                Double kmh = r.checkKmh();
                if (r.wireKmh() != null) link.speedRead(r.wireKmh(), r.answerAskedMs());
                if (kmh != null) link.speedAnswer(kmh, r.answerAskedMs(), t);
                if (r.disagreements() != drops) link.speedDisagreed(r.answerAskedMs(), t);
                if (r.stop() != before) link.speedStop(r.stop());
                answerAt = -1;
            }
            if (r.due(r.wanted(true, true, true, t), false, t)) { r.asked(t); answerAt = t + 150; }
        }
        return link;
    }

    /** A scooter that never reads 20 km/h, or never 15: VERIFIED by the slow way (fewer than LEVELS 5 km/h levels). */
    private static void slowScooter() {
        double[] top = {0};
        FastVerify.Link limited = rideRoad(new FastVerify.Link(FastVerify.Record.fresh(68)), FastVerifyTest::limited,
                t -> answer(tenths(limited(t)) & 255), 600_000, top);
        check(top[0] < 20, "fixture: never a report at 20 km/h: " + top[0]);
        check(limited.record.speed.verified() && limited.record.speed.levelCount() < FastVerify.LEVELS,
                "a 20 km/h-limited model with a good byte: VERIFIED (slow way): " + limited.record.speed.text() + " " + limited.record.encode());
        check(limited.speedShown(), "and it shows on this link");
        top[0] = 0;
        FastVerify.Link eco = rideRoad(new FastVerify.Link(FastVerify.Record.fresh(68)), FastVerifyTest::eco,
                t -> answer(tenths(eco(t)) & 255), 600_000, top);
        check(top[0] <= 15, "fixture: never over 15 km/h: " + top[0]);
        check(eco.record.speed.verified() && eco.record.speed.levelCount() < FastVerify.LEVELS,
                "an Eco cap at 15 km/h with a good byte: VERIFIED (slow way): " + eco.record.speed.text() + " " + eco.record.encode());
        top[0] = 0;
        FastVerify.Link stopGo = rideRoad(new FastVerify.Link(FastVerify.Record.fresh(68)), FastVerifyTest::stopGo,
                t -> answer(tenths(stopGo(t)) & 255), 600_000, top);
        check(top[0] < 20 && stopGo.record.speed.verified() && stopGo.record.speed.levelCount() < FastVerify.LEVELS,
                "stop-and-go under 20 km/h with a good byte: VERIFIED (slow way): " + stopGo.record.encode());
        // The slow way keeps every other rule: whole km/h or a counter never VERIFY on the 20 km/h roads, nor a byte 2.5 s
        // late in stop-and-go (on a gentle road a late byte agrees within 3 km/h: see the PR; the watch then strikes it).
        String[] names = {"in whole km/h", "a counter", "2.5 s late"};
        Wire[] bad = {t -> answer((int) Math.round(limited(t)) & 255), t -> answer((int) ((t / 300) * 37 & 255)),
                t -> answer(tenths(stopGo(Math.max(0, t - 2500))) & 255)};
        for (int i = 0; i < bad.length; i++) {
            FastVerify.Link l = rideRoad(new FastVerify.Link(FastVerify.Record.fresh(68)), i < 2 ? FastVerifyTest::limited : FastVerifyTest::stopGo, bad[i], 600_000, new double[1]);
            check(!l.record.speed.verified(), "a byte " + names[i] + " under 20 km/h: never VERIFIED: " + l.record.speed.text() + " " + l.record.encode());
        }
    }

    /**
     * A constant byte never VERIFIES the slow way: decoded, it is one value per 25.6 km/h band, so one value under 25 km/h
     * (one fine level). Each of the 256 bytes, ridden where it agrees most (every speed it can match from 10 to 25 km/h, its
     * window straddling fine and 5 km/h edges alike), and the review's examples (87; windows at 8-14, 11-17, 14-20 km/h).
     */
    private static void slowConstantBytes() {
        for (int b = 0; b < 256; b++) {
            double wire = b / 10.0;
            FastVerify.Link l = new FastVerify.Link(FastVerify.Record.fresh(68));
            long t = 0;
            // Cruise at each speed in its window (wire + 25.6 k within 3 km/h), 10 to 25 km/h, 0.5 km/h apart, back and forth.
            for (int pass = 0; pass < 4; pass++) {
                for (double kmh = 10; kmh <= 25; kmh += 0.5) {
                    double v = FastSpeedReads.nearest(wire, kmh);
                    if (Math.abs(v - kmh) > 2.9) continue;
                    for (int i = 0; i < 6; i++) { l.speedReport(kmh, t); l.speedAnswer(v, t + 100, t + 300); l.speedAnswer(v, t + 400, t + 600); t += 1000; }
                }
            }
            FastVerify.Channel c = l.record.speed;
            check(!c.verified() && Integer.bitCount(l.fineLevels()) <= 1, "byte " + b + ": never VERIFIED, one fine level at most: " + c.text() + " " + l.fineLevels());
            if (b == 87 || b == 110 || b == 140 || b == 170) {
                check(c.samples >= FastVerify.SAMPLES && c.close == c.samples && c.high >= FastVerify.HIGH_SAMPLES,
                        "byte " + b + ": every judged answer agrees, so only the levels keep it out: " + c.text());
            }
        }
        // One byte held 87 through cruises at every speed it matches in two bands (8.7 + 25.6 = 34.3): still one fine level.
        FastVerify.Link two = new FastVerify.Link(FastVerify.Record.fresh(68));
        long t = 0;
        for (double kmh : new double[]{11.0, 34.3, 11.5, 33.0, 10.5, 36.0}) {
            for (int i = 0; i < 30; i++) { two.speedReport(kmh, t); two.speedAnswer(FastSpeedReads.nearest(8.7, kmh), t + 100, t + 300); t += 1000; }
        }
        check(!two.record.speed.verified() && Integer.bitCount(two.fineLevels()) <= 1, "87 in two bands: never VERIFIED: " + two.record.encode());
    }

    /** The slow way's edges: fine levels counted only from tight answers, the span by level, the record, across links. */
    private static void slowLevelEdges() {
        // Answers 1.5 km/h off a steady 12-16 km/h: they agree (within 3), never tight: no fine level.
        FastVerify.Link loose = cruises(new FastVerify.Link(FastVerify.Record.fresh(68)), new double[]{12, 13, 14, 15, 16}, 1.5, 20);
        check(loose.fineLevels() == 0 && !loose.record.speed.verified() && loose.record.speed.close == loose.record.speed.samples,
                "answers 1.5 km/h off: agree, no fine levels, not VERIFIED: " + loose.record.encode());
        // One steady speed, any byte inside +-3 km/h of it (a jittery byte): its tight answers span 2 km/h at most.
        FastVerify.Link jitter = new FastVerify.Link(FastVerify.Record.fresh(68));
        Random rnd = new Random(7);
        long t = 0;
        for (int i = 0; i < 400; i++) {
            double kmh = 15 + (rnd.nextDouble() - 0.5);
            jitter.speedReport(Math.round(kmh * 10) / 10.0, t);
            jitter.speedAnswer(Math.round((kmh + (rnd.nextDouble() - 0.5) * 5.4) * 10) / 10.0, t + 100, t + 300);
            t += 1000;
        }
        check(!jitter.record.speed.verified() && jitter.record.speed.samples >= FastVerify.SAMPLES, "a jittery byte at one steady speed: not VERIFIED: " + jitter.record.encode());
        // Levels 13.9, 12, 11 and 10 (fine levels 10-13: a span of 3; 11 is the descent): not yet; 14.0 makes it 4.
        FastVerify.Link edge = cruises(new FastVerify.Link(FastVerify.Record.fresh(68)), new double[]{13.9, 12.0, 11.0, 10.0}, 0, 20);
        check(edge.fineLevels() == 0b1111 << 10 && edge.record.speed.state == FastVerify.State.VERIFYING && edge.record.speed.samples >= FastVerify.SAMPLES,
                "fine levels 10-13 (13.9 is level 13): a span of 3, not VERIFIED: " + edge.record.encode() + " " + edge.fineLevels());
        cruises(edge, new double[]{14.0}, 0, 20);
        check(edge.record.speed.verified() && edge.record.speed.levelCount() == 1, "and 14.0 (level 14): VERIFIED by the slow way: " + edge.record.encode());
        // Three fine levels spanning 6 km/h: not enough levels.
        FastVerify.Link three = cruises(new FastVerify.Link(FastVerify.Record.fresh(68)), new double[]{10, 13, 16, 10, 13, 16}, 0, 20);
        check(Integer.bitCount(three.fineLevels()) == 3 && !three.record.speed.verified(), "three fine levels: not VERIFIED: " + three.record.encode());
        // A fine level needs LEVEL_SAMPLES tight answers on one link, and the slow way needs its levels on one link: they
        // aren't stored (the record keeps its 12 fields; the diagnostics show it as it is).
        FastVerify.Link a = cruises(new FastVerify.Link(FastVerify.Record.fresh(68)), new double[]{10, 11}, 0, 40);
        check(a.fineLevels() == 0b11 << 10 && a.record.speed.state == FastVerify.State.VERIFYING && a.record.speed.samples >= FastVerify.SAMPLES,
                "first link: fine levels 10 and 11: " + a.record.encode());
        FastVerify.Record stored = FastVerify.Record.decode(a.record.encode(), 68);
        check(a.record.encode().split(";").length == 12 && stored.encode().equals(a.record.encode()), "the record as before: " + stored.encode());
        FastVerify.Link b = new FastVerify.Link(stored);
        check(b.fineLevels() == 0, "a new link starts with no fine levels");
        long u = 0;
        for (double kmh : new double[]{13, 14}) for (int i = 0; i < 2; i++) { b.speedReport(kmh, u); b.speedAnswer(kmh, u + 100, u + 300); u += 1000; }
        b.speedReport(14, u);
        check(b.fineLevels() == 0, "under LEVEL_SAMPLES tight answers per level: none yet: " + b.fineLevels());
        cruises(b, new double[]{13, 14}, 0, 20);
        check(b.fineLevels() == 0b11 << 13 && !b.record.speed.verified(), "levels 13 and 14 on this link, 10 and 11 on the last: not VERIFIED: " + b.record.encode());
        cruises(b, new double[]{10, 11}, 0, 20);
        check(b.record.speed.verified(), "and all four on this link: VERIFIED: " + b.record.encode());
        check(FastVerify.Channel.slowLevels(0b1001011 << 9) && !FastVerify.Channel.slowLevels(0b111 << 10 | 1 << 30)
                && !FastVerify.Channel.slowLevels(0b111 << 22 | 1 << 26), "4 levels spanning 4 km/h or more pass; bits past 25 km/h never count");
        check(FastVerify.FINE_BINS * FastVerify.FINE_KMH < FastSpeedReads.WRAP_KMH && FastVerify.SLOW_SPAN_KMH > 2 * FastVerify.FINE_CLOSE_KMH + 1,
                "the fine range is under one wrap; one steady speed can't span SLOW_SPAN_KMH");
    }
    /**
     * The review's ride (r1 of #1017): a new trip, cruise 10, then steady at 11, 12, 13 and 14, then on at 11.5-14 km/h, under
     * the top and within CLOSE_KMH of it. Never 20.
     */
    static double stepsUp(long t) {
        double s = t / 1000.0;
        if (s < 5) return s * 2;
        if (s < 25) return 10;
        if (s < 85) return 11 + Math.floor((s - 25) / 15);
        return 12.75 + 1.25 * Math.sin((s - 85) / 4);
    }
    /**
     * Steps up 10 to 24 km/h (2 km/h, 10 s each), 2 s at 36 (too short to judge: main's levels stay 3), then 10.4 km/h:
     * (36 x 10) mod 256 reads 10.4.
     */
    static double wrapRide(long t) {
        double s = t / 1000.0;
        if (s < 5) return s * 2;
        if (s < 85) return 10 + 2 * Math.floor((s - 5) / 10);
        if (s < 87) return 36;
        return 10.4;
    }
    /** A byte that holds the trip's highest speed so far (sampled every 50 ms up to t), x10 mod 256. */
    static Wire tripMax(java.util.function.LongToDoubleFunction road) {
        double[] max = {0};
        long[] upTo = {-50};
        return t -> {
            for (long u = upTo[0] + 50; u <= t; u += 50) max[0] = Math.max(max[0], road.applyAsDouble(u));
            upTo[0] = Math.max(upTo[0], t);
            return answer(tenths(max[0]) & 255);
        };
    }

    /**
     * A trip-maximum byte (review of 20304192, P2): it climbs through the fine levels while the rider speeds up, then holds,
     * and riding up to 3 km/h under it agrees. It must never VERIFY the slow way: the slow way also needs the byte to
     * follow the speed down. A good byte on the same roads does.
     */
    private static void slowTripMax() {
        double[] top = {0};
        FastVerify.Link max = rideRoad(new FastVerify.Link(FastVerify.Record.fresh(68)), FastVerifyTest::stepsUp,
                tripMax(FastVerifyTest::stepsUp), 600_000, top);
        check(top[0] < 15, "fixture: never a report at 15 km/h: " + top[0]);
        check(!max.record.speed.verified() && !max.speedShown(),
                "a trip-max byte up 10-14 km/h, then riding under it: never VERIFIED: " + max.record.speed.text() + " " + max.record.encode());
        check(Integer.bitCount(max.fineLevels()) >= FastVerify.SLOW_LEVELS && max.record.speed.close >= FastVerify.SPEED_SHARE * max.record.speed.samples
                && max.record.speed.samples >= FastVerify.SAMPLES, "only the descent keeps it out (levels and share pass): " + max.record.encode() + " " + max.fineLevels());
        FastVerify.Link good = rideRoad(new FastVerify.Link(FastVerify.Record.fresh(68)), FastVerifyTest::stepsUp,
                t -> answer(tenths(stepsUp(t)) & 255), 600_000, new double[1]);
        check(good.record.speed.verified() && good.record.speed.levelCount() < FastVerify.LEVELS,
                "a good byte on the same road (it follows the speed down): VERIFIED (slow way): " + good.record.encode());
        for (FastVerify.Link l : new FastVerify.Link[]{
                rideRoad(new FastVerify.Link(FastVerify.Record.fresh(68)), FastVerifyTest::limited, tripMax(FastVerifyTest::limited), 600_000, new double[1]),
                rideRoad(new FastVerify.Link(FastVerify.Record.fresh(68)), FastVerifyTest::eco, tripMax(FastVerifyTest::eco), 600_000, new double[1]),
                rideRoad(new FastVerify.Link(FastVerify.Record.fresh(68)), FastVerifyTest::stopGo, tripMax(FastVerifyTest::stopGo), 600_000, new double[1])}) {
            check(!l.record.speed.verified(), "a trip-max byte on the slow roads: never VERIFIED: " + l.record.encode());
        }
        // Past 25.6 km/h a trip max wraps: 36 reads 10.4, a lower fine level than the 24 it climbed to. The reports at 36 start
        // the descent's peak over, so the held 10.4 (one value: one fine level) is no descent.
        top[0] = 0;
        FastVerify.Link wrap = rideRoad(new FastVerify.Link(FastVerify.Record.fresh(68)), FastVerifyTest::wrapRide,
                tripMax(FastVerifyTest::wrapRide), 400_000, top);
        check(top[0] == 36 && !wrap.record.speed.verified() && wrap.record.speed.levelCount() < FastVerify.LEVELS
                        && wrap.record.speed.close >= FastVerify.SPEED_SHARE * wrap.record.speed.samples,
                "a trip max wrapped past 25.6, held at 10.4 while riding 10.4: never VERIFIED: " + wrap.record.encode() + " " + wrap.fineLevels());
        FastVerify.Link wrapGood = rideRoad(new FastVerify.Link(FastVerify.Record.fresh(68)), FastVerifyTest::wrapRide,
                t -> answer(tenths(wrapRide(t)) & 255), 400_000, new double[1]);
        check(wrapGood.record.speed.state != FastVerify.State.FAILED, "a good byte on the wrap ride: never FAILED: " + wrapGood.record.encode());
        // The descent edge: levels 10-14 reached; answers at 13 (1 km/h under) aren't one; at 12 (2 under) are.
        FastVerify.Link edge = cruises(new FastVerify.Link(FastVerify.Record.fresh(68)), new double[]{10, 11, 12, 13, 14, 13.9, 13.0}, 0, 20);
        check(edge.record.speed.state == FastVerify.State.VERIFYING && Integer.bitCount(edge.fineLevels()) == 5,
                "levels 10-14, then 13: 1 km/h under the top, no descent yet: " + edge.record.encode());
        int judged = edge.record.speed.samples;
        cruises(edge, new double[]{12.9}, 0, 2);   // the first answer has no steady report before it: one is judged
        check(edge.record.speed.verified() && edge.record.speed.samples == judged + 1,
                "one tight agreeing answer at 12.9 (level 12, 2 under 14): VERIFIED: " + edge.record.encode());
        // A descent before the levels are there counts once they are; a descent on the last link doesn't.
        FastVerify.Link early = cruises(new FastVerify.Link(FastVerify.Record.fresh(68)), new double[]{12, 10, 11, 13, 14}, 0, 20);
        check(early.record.speed.verified(), "12 then 10 (a descent), then 11, 13, 14: VERIFIED: " + early.record.encode());
        FastVerify.Link first = cruises(new FastVerify.Link(FastVerify.Record.fresh(68)), new double[]{14, 12}, 0, 20);
        check(!first.record.speed.verified(), "first link: 14 then 12, two levels: " + first.record.encode());
        FastVerify.Link second = cruises(new FastVerify.Link(first.record), new double[]{10, 11, 12, 13, 14}, 0, 20);
        check(!second.record.speed.verified(), "a new link only climbing 10-14: not VERIFIED (its descent was on the last link): " + second.record.encode());
    }
    /** Up through 5 km/h levels (12, 17, 22, 27, 32 km/h, 15 s each), then on at 29.5-32 km/h, under the top. */
    static double fastSteps(long t) {
        double s = t / 1000.0;
        if (s < 6) return s * 2;
        if (s < 81) return 12 + 5 * Math.floor((s - 6) / 15);
        return 30.75 + 1.25 * Math.sin((s - 81) / 4);
    }
    /** Up through 12, 17, 22, 30, 38, 45 and 50 km/h (10 s each), then 24.4: (50 x 10) mod 256 reads 24.4. */
    static double aliasRide(long t) {
        double s = t / 1000.0;
        double[] steps = {12, 17, 22, 30, 38, 45, 50};
        if (s < 6) return s * 2;
        if (s < 76) return steps[(int) ((s - 6) / 10)];
        return 24.4;
    }

    /**
     * Main's 4-level path needs the descent too: a trip-maximum byte climbing through 4 levels while the rider speeds up, then
     * riding under it, VERIFIED there before. And past a wrap its value aliases into the band below (50 reads 24.4).
     */
    private static void mainTripMax() {
        FastVerify.Link max = rideRoad(new FastVerify.Link(FastVerify.Record.fresh(68)), FastVerifyTest::fastSteps,
                tripMax(FastVerifyTest::fastSteps), 600_000, new double[1]);
        check(!max.record.speed.verified() && max.record.speed.levelCount() >= FastVerify.LEVELS
                        && max.record.speed.close >= FastVerify.SPEED_SHARE * max.record.speed.samples && !max.descended(),
                "a trip-max byte up 12-32 km/h, then riding under it: 5 levels, every answer agreeing, never VERIFIED: " + max.record.encode());
        FastVerify.Link good = rideRoad(new FastVerify.Link(FastVerify.Record.fresh(68)), FastVerifyTest::fastSteps,
                t -> answer(tenths(fastSteps(t)) & 255), 600_000, new double[1]);
        check(good.record.speed.verified() && good.descended(), "a good byte on the same road: VERIFIED: " + good.record.encode());
        FastVerify.Link alias = rideRoad(new FastVerify.Link(FastVerify.Record.fresh(68)), FastVerifyTest::aliasRide,
                tripMax(FastVerifyTest::aliasRide), 400_000, new double[1]);
        check(!alias.record.speed.verified() && alias.record.speed.levelCount() >= FastVerify.LEVELS && !alias.descended()
                        && alias.record.speed.close >= FastVerify.SPEED_SHARE * alias.record.speed.samples,
                "a trip max of 50 read as 24.4 while riding 24.4: not a descent from 50 (another band) nor from 22 (25.6 passed since): "
                        + alias.record.encode());
        // A descent counts within one band only while nothing reached its top: 22 then 30 (passing 25.6), then 19.
        FastVerify.Link band = cruises(new FastVerify.Link(FastVerify.Record.fresh(68)), new double[]{22, 30, 19}, 0, 20);
        check(!band.descended(), "22, then 30 (band 0's top passed), then 19: no descent yet: " + band.record.encode());
        cruises(band, new double[]{16.5}, 0, 20);
        check(band.descended(), "and 16.5 (2 km/h under 19, same band): a descent: " + band.record.encode());
        FastVerify.Link high = cruises(new FastVerify.Link(FastVerify.Record.fresh(68)), new double[]{45, 42.9}, 0, 20);
        check(high.descended(), "45 then 42.9 (band 1): a descent above 25.6 km/h: " + high.record.encode());
        FastVerify.Link across = cruises(new FastVerify.Link(FastVerify.Record.fresh(68)), new double[]{27, 24}, 0, 20);
        check(!across.descended(), "27 then 24 (a band apart): no descent: " + across.record.encode());
    }
    /**
     * Review of #1017 at fa0bcddb, P3 1 (the seat's trace): a trip max at 24.9 is pending when the next answer, 28.9, passes
     * band 0's top and starts its peak over; the report then judges the older 24.9, which must not set band 0's peak again.
     * Otherwise the max's later wrapped value (36 reads 10.4) against 11 km/h reports is a "descent" from 24.9 and, with
     * the levels already there, VERIFIES a byte that never falls.
     */
    private static void pendingBeforeWrap() {
        FastVerify.Link max = cruises(new FastVerify.Link(FastVerify.Record.fresh(68)), new double[]{12, 17, 22, 27}, 0, 20);
        check(max.record.speed.levelCount() >= FastVerify.LEVELS && max.record.speed.samples >= FastVerify.SAMPLES && !max.descended(),
                "fixture: rising 12-27 km/h, 4 levels, no descent: " + max.record.encode());
        wrapTrace(max, 24.9, 28.9);
        check(!max.descended() && !max.record.speed.verified(),
                "24.9 asked before 28.9 passed 25.6, judged after it: no peak, so 10.4 at 11 km/h is no descent: " + max.record.encode());
        // The other order (28.9 first, then a fresh 24.9 asked after it): a real fall in band 0, so the descent counts.
        FastVerify.Link fell = cruises(new FastVerify.Link(FastVerify.Record.fresh(68)), new double[]{12, 17, 22, 27}, 0, 20);
        wrapTrace(fell, 28.9, 24.9);
        check(fell.descended() && fell.record.speed.verified(), "28.9, then 24.9 asked after it, then 10.4: a descent: " + fell.record.encode());
    }
    /** Steady at 25-25.4 km/h, answers first then second inside one report gap, down to 11 km/h in steps, then 10.4 x5. */
    private static void wrapTrace(FastVerify.Link l, double first, double second) {
        long t = cruiseMs;
        for (int i = 0; i < 3; i++) { l.speedReport(25.0, t); t += 1000; }
        l.speedReport(25.0, t);
        l.speedAnswer(first, t + 100, t + 300);
        l.speedAnswer(second, t + 400, t + 600);
        t += 1000;
        for (double kmh : new double[]{25.4, 20, 15, 12, 11}) { l.speedReport(kmh, t); t += 1000; }
        for (int i = 0; i < 5; i++) { l.speedReport(11, t); l.speedAnswer(10.4, t + 100, t + 300); t += 1000; }
        l.speedReport(11, t);
        cruiseMs = t + 5000;
    }

    /** Stop-and-go under 20 km/h (30 s laps), a different top each lap: launch at 4 km/h/s, cruise to 14 s, brake at 5, stand. */
    static double stopTops(long t) {
        double[] tops = {19, 15.5, 12.5, 17, 14, 18};
        double top = tops[(int) (t / 30_000) % tops.length], s = (t % 30_000) / 1000.0;
        if (s < top / 4) return s * 4;
        if (s < 14) return top;
        return Math.max(0, top - (s - 14) * 5);
    }
    /**
     * The same at 31-55 km/h (40 s laps): launch at 6 km/h/s, ease off 2.5 km/h by 25 s, brake at 10 (too hard to judge: a
     * max held through it is never caught out), stand.
     */
    static double fastStopTops(long t) {
        double[] tops = {48, 36, 55, 31, 42, 52};
        double top = tops[(int) (t / 40_000) % tops.length], s = (t % 40_000) / 1000.0, up = top / 6;
        if (s < up) return s * 6;
        if (s < 25) return top - 2.5 * (s - up) / (25 - up);
        return Math.max(0, top - 2.5 - (s - 25) * 10);
    }
    /** A byte holding the highest speed since the rider last stood (under 1 km/h), sampled every 50 ms up to t, x10 mod 256. */
    static Wire segmentMax(java.util.function.LongToDoubleFunction road) {
        double[] max = {0};
        long[] upTo = {-50};
        return t -> {
            for (long u = upTo[0] + 50; u <= t; u += 50) { double v = road.applyAsDouble(u); max[0] = v < 1 ? 0 : Math.max(max[0], v); }
            upTo[0] = Math.max(upTo[0], t);
            return answer(tenths(max[0]) & 255);
        };
    }

    /**
     * Review of #1017 at fa0bcddb, P3 2: a byte holding the maximum since the last stop falls at every stop, so a later lap's
     * lower top was a descent across the stop. The descent must come inside one moving segment (no report under
     * MOVING_KMH between the peak and the lower answer), on both ways to the levels. A good byte on the same roads still
     * descends while braking inside a lap.
     */
    private static void segmentMaxRides() {
        double[] top = {0};
        FastVerify.Link slow = rideRoad(new FastVerify.Link(FastVerify.Record.fresh(68)), FastVerifyTest::stopTops,
                segmentMax(FastVerifyTest::stopTops), 900_000, top);
        check(top[0] < 20, "fixture: never a report at 20 km/h: " + top[0]);
        check(!slow.record.speed.verified() && !slow.descended(),
                "a stop-and-go max under 20 km/h (laps topping 12.5-19): never VERIFIED: " + slow.record.encode() + " " + slow.fineLevels());
        check(Integer.bitCount(slow.fineLevels()) >= FastVerify.SLOW_LEVELS && slow.record.speed.samples >= FastVerify.SAMPLES
                        && slow.record.speed.close >= FastVerify.SPEED_SHARE * slow.record.speed.samples,
                "only the descent keeps it out (fine levels and share pass): " + slow.record.encode() + " " + slow.fineLevels());
        FastVerify.Link fast = rideRoad(new FastVerify.Link(FastVerify.Record.fresh(68)), FastVerifyTest::fastStopTops,
                segmentMax(FastVerifyTest::fastStopTops), 900_000, new double[1]);
        check(!fast.record.speed.verified() && !fast.descended(),
                "a stop-and-go max at 31-55 km/h: never VERIFIED (main's way): " + fast.record.encode());
        check(fast.record.speed.levelCount() >= FastVerify.LEVELS && fast.record.speed.samples >= FastVerify.SAMPLES,
                "only the descent keeps it out (levels pass): " + fast.record.encode());
        FastVerify.Link goodSlow = rideRoad(new FastVerify.Link(FastVerify.Record.fresh(68)), FastVerifyTest::stopTops,
                t -> answer(tenths(stopTops(t)) & 255), 900_000, new double[1]);
        check(goodSlow.record.speed.verified() && goodSlow.record.speed.levelCount() < FastVerify.LEVELS,
                "a good byte on the slow stop-and-go: VERIFIED (slow way): " + goodSlow.record.encode());
        FastVerify.Link goodFast = rideRoad(new FastVerify.Link(FastVerify.Record.fresh(68)), FastVerifyTest::fastStopTops,
                t -> answer(tenths(fastStopTops(t)) & 255), 900_000, new double[1]);
        check(goodFast.record.speed.verified(), "a good byte on the fast stop-and-go: VERIFIED: " + goodFast.record.encode());
        // The segment edge, by hand: 19 then 16.5 with a report at MOVING_KMH between them (no stop): a descent; with one
        // just under it: none, until a lower answer in the new segment.
        FastVerify.Link edge = cruises(new FastVerify.Link(FastVerify.Record.fresh(68)), new double[]{19}, 0, 20);
        dip(edge, FastVerify.MOVING_KMH);
        cruises(edge, new double[]{16.5}, 0, 20);
        check(edge.descended(), "19, a report at " + FastVerify.MOVING_KMH + " km/h, then 16.5: a descent: " + edge.record.encode());
        FastVerify.Link stop = cruises(new FastVerify.Link(FastVerify.Record.fresh(68)), new double[]{19}, 0, 20);
        dip(stop, FastVerify.MOVING_KMH - 0.1);
        cruises(stop, new double[]{16.5}, 0, 20);
        check(!stop.descended(), "19, a report under " + FastVerify.MOVING_KMH + " km/h (a stop), then 16.5: no descent: " + stop.record.encode());
        cruises(stop, new double[]{14}, 0, 20);
        check(stop.descended(), "then 14 (2.5 under 16.5, the same segment): a descent: " + stop.record.encode());
        // A stop can hide between reports a second apart, not from the answers (3 a second): an answer under MOVING_KMH ends
        // the segment too, and so does any answer's byte reading under it at the band nearest the latest report, sure of its
        // band or not (speedRead). At MOVING_KMH, or nearest the report a band up (2.0 beside 16: 27.6), it doesn't.
        String[] how = {"an answer at " + FastVerify.MOVING_KMH, "an answer under " + FastVerify.MOVING_KMH, "a byte reading 2.0 beside 12",
                "a byte reading 10.0 beside 12", "a byte reading 2.0 beside 16 (27.6)"};
        boolean[] descends = {true, false, false, true, true};
        for (int i = 0; i < how.length; i++) {
            FastVerify.Link l = cruises(new FastVerify.Link(FastVerify.Record.fresh(68)), new double[]{19}, 0, 20);
            long t = cruiseMs;
            l.speedReport(i == 4 ? 16 : 12, t);
            if (i < 2) l.speedAnswer(FastVerify.MOVING_KMH - (i == 0 ? 0 : 0.1), t + 100, t + 300);
            else l.speedRead(i == 3 ? 10.0 : 2.0, t + 100);
            cruiseMs = t + 5000;
            cruises(l, new double[]{16.5}, 0, 20);
            check(l.descended() == descends[i], "19, " + how[i] + ", then 16.5: " + (descends[i] ? "a descent" : "no descent") + ": " + l.record.encode());
        }
        // FastSpeedReads hands every answer's byte over, whether a band fitted or not; none for a refusal or a wrong length.
        FastSpeedReads r = reads();
        r.pushed(12, 0);
        r.asked(100);
        r.answered(0, answer(20), 300);
        check(r.wireKmh() != null && r.wireKmh() == 2.0, "the byte read: 2.0: " + r.wireKmh());
        r.asked(400);
        r.answered(0, Arrays.copyOf(answer(20), 12), 600);
        check(r.wireKmh() == null, "a wrong length: none");
    }
    /** One report at kmh inside cruises()' clock (no answers). */
    private static void dip(FastVerify.Link l, double kmh) { l.speedReport(kmh, cruiseMs); cruiseMs += 5000; }
    /** cruises()' clock: only ever forward, past any link's own times. */
    static long cruiseMs = 1_000_000;
    /** Cruises at each speed (reports steady at it), n answers each, off km/h above it. */
    static FastVerify.Link cruises(FastVerify.Link l, double[] speeds, double off, int n) {
        long t = cruiseMs;
        for (double kmh : speeds) {
            for (int i = 0; i < n; i++) { l.speedReport(kmh, t); l.speedAnswer(kmh + off, t + 100, t + 300); t += 1000; }
            l.speedReport(kmh, t); t += 5000;
        }
        cruiseMs = t;
        return l;
    }

    /** F07: a strike (showing to verifying) keeps fresh moving evidence for the stillness gates until it ages out. */
    private static void strikeKeepsMoving() {
        FastVerify.Record ok = FastVerify.Record.fresh(68);
        ok.speed.state = FastVerify.State.VERIFIED; ok.speed.samples = 60; ok.speed.high = 60; ok.speed.close = 60;
        FastVerify.Link l = new FastVerify.Link(ok);
        FastSpeedReads r = reads(); r.showing(l.speedShown()); r.shown(0);
        r.pushed(12.0, 0); r.asked(100); r.answered(0, answer(120), 250);
        check(r.movingKmh() != null && r.movingKmh() >= 12.0 && r.movingMs() == 250, "fixture: moving evidence at 12 km/h");
        l.speedStop(FastSpeedReads.Stop.DISAGREES);
        r.showing(l.speedShown());
        check(!l.speedShown() && !r.showing(), "a strike: the link stops showing");
        check(r.movingKmh() != null && r.movingKmh() >= 12.0 && r.movingMs() == 250, "the moving evidence is kept");
        check(RidingValues.gateKmh(0.0, r.sampleKmh(), r.sampleMs(), r.movingKmh(), r.movingMs(), 400) >= 12.0, "a zero push right after: the gate still says moving");
        check(RidingValues.gateKmh(0.0, r.sampleKmh(), r.sampleMs(), r.movingKmh(), r.movingMs(), 250 + RidingValues.FAST_SPEED_FRESH_MS + 1) == 0.0, "until it ages out");
    }

    /** F12/F04: a DISAGREES stop ends the reading on the link and is evidence, never a verdict on its own; pushes' stops count. */
    private static void disagreesStop() {
        FastVerify.Link l = new FastVerify.Link(FastVerify.Record.fresh(68));
        l.speedStop(FastSpeedReads.Stop.DISAGREES); l.powerStop(FastVerify.Why.DISAGREES);
        check(l.record.speed.open() && l.record.power.open() && !l.speedShown() && !l.powerShown(), "still checking: no verdict from the stop");
        // A held power answer the next push disagrees with: FastPowerReads stops on the push; BleController hands that stop over.
        FastPowerReads p = new FastPowerReads(); p.reset(true); p.showing(false); p.shown(0);
        p.pushed(60, 5, 0); p.asked(100, false); p.answered(0, battery(60, 300), null, 250);
        FastSpeedReads.Stop before = p.stop(); p.pushed(60, 5, 1000);
        check(before == FastSpeedReads.Stop.NONE && p.stop() == FastSpeedReads.Stop.DISAGREES, "fixture: a push raises the stop");
        String ble = read("src/com/jjricks/volt/BleController.java");
        check(ble.contains("FastSpeedReads.Stop before=fastPower.stop();\n                fastPower.pushed(p.volts,p.amps,now());if(check!=null)check.powerReport(p.volts,p.amps,now());\n                // A push can stop the reads (a held answer it disagrees with): the check hears it as from an answer.\n                if(before!=fastPower.stop()){if(check!=null)check.powerStop(FastVerify.Link.why(fastPower.stop()));"),
                "power: a stop raised by a push reaches the record");
        check(ble.contains("long drops=fastReads.disagreements();FastSpeedReads.Stop before=fastReads.stop();\n            fastReads.pushed(kmh,now());") && ble.contains("if(check!=null&&fastReads.disagreements()!=drops)check.speedDisagreed(now(),now());\n            if(before!=fastReads.stop()){if(check!=null)check.speedStop(fastReads.stop());"),
                "speed: a stop raised by a push reaches the record");
        FastVerify.Record ok = FastVerify.Record.fresh(68);
        ok.power.state = FastVerify.State.VERIFIED; ok.power.samples = 60; ok.power.high = 60; ok.power.close = 60;
        FastVerify.Link w = new FastVerify.Link(ok);
        w.powerStop(FastVerify.Why.DISAGREES);
        check(!w.powerShown() && ok.power.verified() && ok.power.strikes == 1, "VERIFIED: a strike (two links in a row demote)");
    }

    /** F10: power's share is taken over loaded answers only, so parked time can't dilute a wrong current under load. */
    private static void powerLoaded() {
        FastVerify.Link l = new FastVerify.Link(FastVerify.Record.fresh(68));
        long t = 0; l.powerReport(60.0, 0.3, t);
        for (int i = 0; i < 400; i++) { if (i % 2 == 0) { t += 1000; l.powerReport(60.0, 0.3, t); } l.powerAnswer(60.0, 0.0, t + 250 + (i % 2) * 300, t + 300 + (i % 2) * 300); }
        t += 1000; l.powerReport(60.0, 0.3, t);
        check(l.record.power.samples == 0 && l.record.power.state == FastVerify.State.UNKNOWN, "400 parked answers: none counted: " + l.record.power.text());
        int loaded = 0;
        while (l.record.power.open() && loaded < 400) { l.powerAnswer(57.2, 0.0, t + 350, t + 400); loaded++; t += 1000; l.powerReport(57.0, 20.0, t); }
        check(l.record.power.failed() && l.record.power.why == FastVerify.Why.SPREAD, "then a current wrong under every load: FAILED, never VERIFIED: " + l.record.power.text());
    }

    /** F06, F05, F02, F01: an answer asked before the latest push never shows over it; one 0x72 in flight; turns; ReadPolicy. */
    private static void powerAskedBeforePush() {
        FastPowerReads p = new FastPowerReads(); p.reset(true); p.shown(0);
        p.pushed(60, 10, 0); p.asked(400, false); p.pushed(60, 0, 500);
        check(p.answered(0, battery(60, 10), null, 600) == null && p.sampleW() == null, "asked at 400, a 0 W push at 500, 600 W landing at 600: never shown over the push");
        p.asked(700, false);
        check(p.answered(0, battery(60, 1), null, 850) != null && p.sampleW() == 60.0, "asked after the push: shown");
        p.asked(1000, false); p.share();
        check(p.shared(), "the battery poll's 0x72 joining the read out: its answer feeds the readings");
        String ble = read("src/com/jjricks/volt/BleController.java");
        // The poll's own 0x72 joins a faster read out, doesn't go while one waits for its late answer, and else holds the
        // faster reads until its reply or window (FastPowerReads.other, free; #1032 rule 3).
        check(ble.contains("else if(frame.length==7&&cmd==FastPowerReads.CMD){fastLink();FastSpeedReads.Other other=fastPower.other(now());")
                && ble.contains("if(other!=FastSpeedReads.Other.SEND){pump();return;}}")
                && ble.contains("boolean powerDue=fastPowerQueued==null&&fastPower.due("), "never two 0x72 reads in flight (F05)");
        FastPowerReads q = new FastPowerReads(); q.reset(true); q.shown(0);
        q.asked(0, false);
        check(q.other(100) == FastSpeedReads.Other.JOIN && q.shared(), "the poll's 0x72 while a faster one is out: joins it");
        q.expire(1000);
        check(q.other(1100) == FastSpeedReads.Other.SKIP, "while it waits for its late answer: doesn't go");
        check(q.other(1000 + FastSpeedReads.Late.LATE_MS + 1) == FastSpeedReads.Other.SEND && !q.due(true, true, false, false, 7100), "else goes, and the faster read waits for it");
        check(ble.contains("if(speedDue&&(!powerDue||!fastSpeedLast)){fastSpeedLast=true;") && ble.contains("else if(powerDue){fastSpeedLast=false;"), "0x71 and 0x72 take turns when both are due (F02)");
        check(ble.contains("boolean speedAllowed=fastLayout()!=null||readPolicy!=null&&readPolicy.allowed(FastSpeedReads.CMD);"), "a checked model's 0x71 follows the read policy (F01)");
    }
    private static String read(String path) {
        try { return new String(Files.readAllBytes(new File(path).toPath()), StandardCharsets.UTF_8); } catch (java.io.IOException e) { throw new RuntimeException(e); }
    }
    /** The switch: on for a fresh install, an explicit off respected; and in a backup both travel. */
    private static void defaults() throws Exception {
        String ble = new String(Files.readAllBytes(new File("src/com/jjricks/volt/BleController.java").toPath()), StandardCharsets.UTF_8);
        check(FastSpeedReads.DEFAULT_ON, "a missing switch reads as on");
        check(ble.contains("getBoolean(FastSpeedReads.KEY,FastSpeedReads.DEFAULT_ON)") && !ble.contains("getBoolean(FastSpeedReads.KEY,true)")
                && !ble.contains("getBoolean(FastSpeedReads.KEY,false)"), "the controller reads the switch with the shared default");
        // Every reader of the switch (the controller, the Lab's row) takes its default from DEFAULT_ON: a row defaulting to off
        // would show OFF while the reads run.
        java.util.List<String> readers = new java.util.ArrayList<>();
        File[] sources = new File("src/com/jjricks/volt").listFiles((dir, name) -> name.endsWith(".java"));
        Arrays.sort(sources);
        java.util.regex.Pattern use = java.util.regex.Pattern.compile("FastSpeedReads\\.KEY\\s*,\\s*([A-Za-z_.]+)");
        for (File f : sources) {
            for (String line : Files.readAllLines(f.toPath(), StandardCharsets.UTF_8)) {
                String code = line.trim();
                if (code.startsWith("//") || code.startsWith("*") || code.startsWith("/*")) continue;
                java.util.regex.Matcher m = use.matcher(code);
                while (m.find()) readers.add(f.getName() + ":" + m.group(1));
            }
        }
        check(readers.contains("BleController.java:FastSpeedReads.DEFAULT_ON") && readers.contains("MoreScreen.java:FastSpeedReads.DEFAULT_ON"),
                "the controller and the Lab's row both read the switch: " + readers);
        for (String reader : readers) check(reader.endsWith(":FastSpeedReads.DEFAULT_ON"), "the switch's default is the shared one: " + reader);
        FastSpeedReads r = reads(); r.shown(0);
        check(!r.wanted(false, true, true, 0), "an explicit off: no reads, checking included");
        check(r.wanted(true, true, true, 0), "on: reads");
        check(ble.contains("FastVerify.Link check=fastCheck();") && ble.contains("Double kmh=fastReads.checkKmh();\n            if(check!=null&&kmh!=null)check.speedAnswer(kmh,fastReads.answerAskedMs(),now());")
                && ble.contains("if(check!=null&&fastReads.disagreements()!=drops)check.speedDisagreed(fastReads.answerAskedMs(),now());")
                && ble.contains("check.powerAnswer(s.volts,s.amps,fastPower.askedMs(),now());"), "the check sees every confirmed answer and every dropped chain, with when each was asked");
        check(ble.contains("Double wire=fastReads.wireKmh();\n            if(check!=null&&wire!=null)check.speedRead(wire,fastReads.answerAskedMs());\n            Double kmh=fastReads.checkKmh();"),
                "and every answer's byte, sure of its band or not, before the answer itself (the moving segment's end)");
        check(ble.contains("boolean shown=c.speedShown();fastReads.showing(shown);"), "a scooter being checked shows nothing faster");
        check(ble.contains("c.end();fastCheckSave(before,true);") && ble.contains("private void fastStop(){handler.removeCallbacks(fastTickRun);fastLoop.stop();fastCheckEnd();"),
                "every end of a link (close(), suspend()) saves what the check learned");
        check(ble.contains("if(!verdict&&!force&&fastCheckSavedMs>=0&&now()-fastCheckSavedMs<FAST_CHECK_SAVE_MS)return;"), "climbing counts are saved at most every 10 s; a verdict at once");
        File root = Files.createTempDirectory("volt-faster-verify-backup-").toFile(); directories.add(root);
        BackupTestStore phone = BackupArchiveTest.phone(new File(root, "phone"));
        phone.put("app_settings", FastSpeedReads.KEY, false);
        phone.put("app_settings", FastVerify.PREFIX + "p1", "v=68;s=2;sn=60;sh=20;sw=60;sk=0;sl=0;p=0;pn=0;ph=0;pw=0;pk=0");
        byte[] backup = phone.export(new HashSet<>(Arrays.asList(BackupRegistry.CATEGORIES)));
        BackupTestStore fresh = BackupArchiveTest.phone(new File(root, "fresh"));
        BackupArchive.Plan plan = fresh.plan(fresh.stage(backup), Collections.singleton(BackupRegistry.PREFERENCES), false, BackupArchiveTest.C);
        BackupTransaction.apply(fresh, plan);
        check(Boolean.FALSE.equals(fresh.preferences().get("app_settings").get(FastSpeedReads.KEY)), "an explicit off travels in a backup");
        check(!fresh.preferences().get("app_settings").containsKey(FastVerify.PREFIX + "p1"), "the check's verdict is this phone's: never restored");
        BackupRegistry.Rule rule = BackupRegistry.rule("app_settings", FastVerify.PREFIX + "p1");
        check(rule != null && rule.excluded() && rule.perProfile, "registered per scooter, device-only");
    }

    /** The report's diagnostics name the selected scooter's verdict, numbers only. */
    private static void diagnostics() {
        check(DiagnosticsSettings.SCOOTER_PREFIXES.contains(FastVerify.PREFIX), "listed");
        FastVerify.Record r = FastVerify.Record.fresh(68); r.speed.fail(FastVerify.Why.SPREAD);
        Map<String, Object> stored = new HashMap<>();
        stored.put(FastVerify.PREFIX + "p1", r.encode());
        Map<?, ?> scooter = (Map<?, ?>) DiagnosticsSettings.section(stored, "p1").get("selected_scooter");
        check(r.encode().equals(scooter.get("faster_verify")), "shows as stored: " + scooter.get("faster_verify"));
    }

    private static void delete(File f) {
        File[] children = f.listFiles();
        if (children != null) for (File c : children) delete(c);
        f.delete();
    }
}
