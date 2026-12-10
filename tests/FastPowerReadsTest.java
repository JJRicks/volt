package com.jjricks.volt;

import java.io.File;
import java.nio.file.Files;
import java.util.*;

/**
 * Faster live power (FastPowerReads, with Faster live readings' switch): the 0x72 battery read's voltage and current on
 * synthesized answers shaped like the UT5 Ultra X's (Dec 8 2026 ride: 36 bytes after the status byte, mV at 2-5, mA at
 * 6-9, little-endian, sign-magnitude), the read scheduler alternating with the 0x71 read (cadence, the write-in-flight
 * pause, the miss, error and layout stops, each stopping the power reads only), the agreement with the push (a throttle
 * cut from 58 A, regen starting before the push, a held reading the next push confirms or contradicts), a reconnect, and
 * riding mode showing the faster power under the existing sign rules without recording it.
 */
public final class FastPowerReadsTest {
    private static int checks;

    private static void check(boolean ok, String message) { checks++; if (!ok) throw new AssertionError(message); }

    public static void main(String[] args) throws Exception {
        decode();
        gate();
        cadence();
        writeInFlight();
        refusedStopsOnlyPower();
        misses();
        layout();
        throttleOff();
        regenOnset();
        held();
        noAnchor();
        reconnect();
        rides();
        shown();
        signRule();
        fallback();
        summary();
        pollKeepsGoing();
        lateAnswers();
        latePollReply();
        pollInFasterWindow();
        sharedLostThenRefused();
        anyReplyResets();
        lostPollReply();
        checkInFasterWindow();
        earlyReplies();
        sources();
        System.out.println("FastPowerReadsTest: " + checks + " checks passed");
    }

    private static void le32(byte[] b, int at, long v) { for (int i = 0; i < 4; i++) b[at + i] = (byte) (v >> (8 * i)); }
    /** A 0x72 answer's payload (after the status byte) as the Ultra X sends it: mV at 2-5, mA at 6-9 (bit 31: regen). */
    static byte[] answer(double volts, double amps) {
        byte[] p = new byte[FastPowerReads.LENGTH];
        p[1] = 87; p[10] = 98; p[11] = 21;  // the battery %, health and temperature around them: not read here
        le32(p, 2, Math.round(volts * 1000));
        long ma = Math.round(Math.abs(amps) * 1000);
        le32(p, 6, amps < 0 ? ma | 0x80000000L : ma);
        return p;
    }
    /** A home report's payload (0x90, after the status byte): V at 8-11, I at 12-15, 17 bytes like the Ultra X's. */
    static byte[] push(double volts, double amps) {
        byte[] p = new byte[17];
        p[2] = 87;
        le32(p, 8, Math.round(volts * 1000));
        long ma = Math.round(Math.abs(amps) * 1000);
        le32(p, 12, amps < 0 ? ma | 0x80000000L : ma);
        return p;
    }

    private static void decode() {
        FastPowerReads.Sample s = FastPowerReads.decode(answer(63.21, 12.5), FastPowerReads.VOLTAGE_AT, FastPowerReads.CURRENT_AT, null);
        check(s != null && Math.abs(s.volts - 63.21) < 1e-9 && Math.abs(s.amps - 12.5) < 1e-9, "63.21 V, 12.5 A");
        check(Math.abs(s.watts - 63.21 * 12.5) < 1e-6, "watts = V x I");
        FastPowerReads.Sample r = FastPowerReads.decode(answer(64.8, -9.69), 2, 6, null);
        check(r.amps == -9.69 && r.watts < 0, "bit 31 set: regen, negative (sign-magnitude, not two's complement)");
        FastPowerReads.Sample flagged = FastPowerReads.decode(answer(64.8, 3.0), 2, 6, 1);
        check(flagged.amps == -3.0, "a separate sign state of 1 (0x79) signs it as Telemetry does");
        check(FastPowerReads.decode(answer(64.8, 3.0), 2, 6, 0).amps == 3.0, "sign state 0: as the bits say");
        check(FastPowerReads.decode(answer(0, 3.0), 2, 6, null) == null, "0 V is absent");
        check(FastPowerReads.decode(new byte[8], 2, 6, null) == null, "too short");
        FastPowerReads.Sample p = FastPowerReads.push(push(59.66, -7.93), null);
        check(p != null && p.volts == 59.66 && p.amps == -7.93, "0x90's voltage and current at 8 and 12, same rule");
        // Telemetry decodes the same bytes the same way (one sign rule for both).
        Telemetry t = new Telemetry();
        byte[] withStatus = new byte[FastPowerReads.LENGTH + 1];
        System.arraycopy(answer(61.5, -4.25), 0, withStatus, 1, FastPowerReads.LENGTH);
        t.accept(0x72, withStatus, 100);
        check(Math.abs(t.number("current_a") - -4.25) < 1e-9 && Math.abs(t.number("voltage_v") - 61.5) < 1e-9, "Telemetry reads this answer as 61.5 V, -4.25 A too");
    }

    /** Reads run only behind the model gate, the switch, the link, Volt in front and riding mode's heartbeat. */
    private static void gate() {
        FastPowerReads r = new FastPowerReads();
        r.reset(false); r.shown(0);
        check(!r.wanted(true, true, true, 10), "no model gate: no reads");
        r.supported(true);
        check(r.wanted(true, true, true, 10), "gate, switch, link, front, shown: wanted");
        check(!r.wanted(false, true, true, 10) && !r.wanted(true, false, true, 10) && !r.wanted(true, true, false, 10), "switch off, link not ready or Volt behind: none");
        check(!r.wanted(true, true, true, 10 + FastPowerReads.SHOWN_HOLD_MS + 1), "riding mode gone quiet: they end");
    }

    /** One extra read at a time on the link: 0x71 and 0x72 alternate, each about every 300-350 ms. */
    private static void cadence() {
        FastSpeedReads speed = new FastSpeedReads();
        FastPowerReads power = new FastPowerReads();
        speed.reset(new int[]{14, 0}); power.reset(true);
        int[] counts = alternate(speed, power, 0, 10_000, false, -1);
        check(counts[0] >= 25 && counts[1] >= 25, "both run: " + counts[0] + " x 0x71, " + counts[1] + " x 0x72 in 10 s");
        check(counts[2] == 0, "never two extra reads out at once");
        check(counts[0] <= 10_000 / FastSpeedReads.PERIOD_MS + 1 && counts[1] <= 10_000 / FastPowerReads.PERIOD_MS + 1, "never faster than their periods");
    }

    /**
     * BleController's tick with both readers (answers land 150 ms after the ask, pushes every 1000 ms). writeFrom..: a
     * write in flight from writeFrom for 2 s (-1: none). Returns {0x71 asked, 0x72 asked, overlaps, 0x72 asked during the write}.
     */
    private static int[] alternate(FastSpeedReads speed, FastPowerReads power, long from, long to, boolean refuse72, long writeFrom) {
        int speeds = 0, powers = 0, overlaps = 0, duringWrite = 0;
        long speedAnswerAt = -1, powerAnswerAt = -1;
        for (long t = from; t <= to; t += 10) {
            if (t % 1000 == 0) { speed.pushed(20.0, t); power.pushed(63.0, 10.0, t); speed.shown(t); power.shown(t); }
            if (speedAnswerAt >= 0 && t >= speedAnswerAt) { speed.answered(0, FastSpeedReadsTest.answer(200, false), t); speedAnswerAt = -1; }
            if (powerAnswerAt >= 0 && t >= powerAnswerAt) { power.answered(refuse72 ? 1 : 0, answer(63.0, 10.0), null, t); powerAnswerAt = -1; }
            if (t % 50 != 0) continue;
            boolean writeBusy = writeFrom >= 0 && t >= writeFrom && t < writeFrom + 2000;
            speed.expire(t); power.expire(t);
            boolean sw = speed.wanted(true, true, true, t), pw = power.wanted(true, true, true, t);
            if (!power.outstanding() && speed.due(sw, writeBusy, t)) { speed.asked(t); speeds++; speedAnswerAt = t + 150; }
            if (power.due(pw, true, writeBusy, speed.outstanding(), t)) { power.asked(t, false); powers++; powerAnswerAt = t + 150; if (writeBusy) duringWrite++; }
            if (speed.outstanding() && power.outstanding()) overlaps++;
        }
        return new int[]{speeds, powers, overlaps, duringWrite};
    }

    /** A write in progress pauses the 0x72 read (due() and again at the radio, BleController.pump). */
    private static void writeInFlight() {
        FastPowerReads r = running(0);
        check(!r.due(true, true, true, false, 1000), "a write in flight: no 0x72 read");
        check(r.due(true, true, false, false, 1000), "after it: reads again");
        check(!r.due(true, false, false, false, 1000), "the read policy dropped 0x72: none");
        FastSpeedReads speed = new FastSpeedReads();
        FastPowerReads power = new FastPowerReads();
        speed.reset(new int[]{14, 0}); power.reset(true);
        int[] counts = alternate(speed, power, 0, 6000, false, 2000);
        check(counts[3] == 0 && counts[1] >= 8, "none asked during a 2 s write, and they go on after it: " + counts[1]);
    }

    /** A refused 0x72 stops the power reads only; the speed reads go on. A refused 0x71 leaves the power reads running. */
    private static void refusedStopsOnlyPower() {
        FastSpeedReads speed = new FastSpeedReads();
        FastPowerReads power = new FastPowerReads();
        speed.reset(new int[]{14, 0}); power.reset(true);
        int[] counts = alternate(speed, power, 0, 5000, true, -1);
        check(power.stop() == FastSpeedReads.Stop.REFUSED && counts[1] == 1, "one refusal stops the power reads: " + counts[1]);
        check(speed.stop() == FastSpeedReads.Stop.NONE && counts[0] >= 12, "speed reads go on, now unhindered: " + counts[0]);
        check(!power.wanted(true, true, true, 4000) && power.sampleW() == null, "stopped: not wanted, nothing shown");
        FastSpeedReads s2 = new FastSpeedReads();
        FastPowerReads p2 = new FastPowerReads();
        s2.reset(new int[]{14, 0}); p2.reset(true);
        s2.shown(0); s2.asked(0); s2.answered(1, new byte[0], 100);
        check(s2.stop() == FastSpeedReads.Stop.REFUSED, "fixture: the 0x71 read refused");
        int[] c2 = alternate(s2, p2, 1000, 5000, false, -1);
        check(p2.stop() == FastSpeedReads.Stop.NONE && c2[1] >= 10, "power reads go on alone: " + c2[1]);
    }

    private static FastPowerReads running(long t) {
        FastPowerReads r = new FastPowerReads();
        r.reset(true); r.shown(t);
        return r;
    }

    private static void misses() {
        FastPowerReads r = running(0);
        long t = 0;
        for (int i = 0; i < FastPowerReads.MISSES_TO_STOP; i++) {
            check(r.due(true, true, false, false, t), "due " + i);
            r.asked(t, false); t += FastPowerReads.ANSWER_TIMEOUT_MS;
            check(r.expire(t), "a miss " + i);
            check(!r.due(true, true, false, false, t + FastSpeedReads.Late.LATE_MS), "none while it waits for its late answer");
            t += FastSpeedReads.Late.LATE_MS + 1;
        }
        check(r.stop() == FastSpeedReads.Stop.MISSES && r.misses() == 3, "three in a row: stopped");
        FastPowerReads s = running(0);
        s.pushed(63, 10, 0);
        s.asked(0, false); s.expire(1000);
        s.answered(0, answer(63, 10), null, 1100);
        check(s.answers() == 0 && s.due(true, true, false, false, 1100), "its late answer is its own; the next read goes");
        s.asked(1100, false); s.answered(0, answer(63, 10), null, 1250);
        check(s.answers() == 1 && !s.outstanding(), "the read out's own answer");
        s.asked(1550, false); s.expire(2550); s.asked(8600, false); s.expire(9600);
        check(s.stop() == FastSpeedReads.Stop.NONE, "an answer resets the count");
    }

    private static void layout() {
        FastPowerReads r = running(0);
        r.pushed(63, 10, 0);
        r.asked(100, false);
        check(r.answered(0, Arrays.copyOf(answer(63, 10), 35), null, 250) == null && r.stop() == FastSpeedReads.Stop.LAYOUT, "35 bytes: not this model's layout, stopped");
        FastPowerReads u = running(0);
        check(u.answered(0, answer(63, 10), null, 50) == null && u.answers() == 0, "an answer nobody here asked for (the poll's) is not ours");
    }

    /** The ride's throttle cut: pushes 58.3 A then -0.1 A, the reads between them falling 58.3, 48.3, 32.7. */
    private static void throttleOff() {
        FastPowerReads r = running(0);
        RidingValues v = new RidingValues();
        r.pushed(62.0, 58.3, 1000); v.sample(RidingValues.POWER_KEY, 62.0 * 58.3, 0x90, 1000);
        double[] amps = {58.3, 48.3, 32.7};
        double[] volts = {62.0, 62.9, 63.8};
        long t = 1000;
        for (int i = 0; i < amps.length; i++) {
            r.shown(t);
            r.asked(t + 150, false);
            t += 300;
            FastPowerReads.Sample s = r.answered(0, answer(volts[i], amps[i]), null, t);
            check(s != null && Math.abs(s.amps - amps[i]) < 1e-9, "read " + i + " used: " + amps[i] + " A");
            v.fastPower(r.sampleW(), r.sampleMs());
            RidingValues.Power shown = v.shownPower(t);
            check(Math.abs(shown.watts - volts[i] * amps[i]) < 1e-6 && shown.direction == RidingValues.Direction.DRAW, "riding mode shows it: " + shown.watts);
            check(v.shownPowerReading(t).sourceCmd == 0x72, "the bar glides to it");
            check(Math.abs(v.power(t).watts - 62.0 * 58.3) < 1e-6, "power() itself stays on the push in between");
        }
        r.pushed(64.9, -0.1, 2050); v.sample(RidingValues.POWER_KEY, 64.9 * -0.1, 0x90, 2050);
        check(r.stop() == FastSpeedReads.Stop.NONE, "no stop through the cut");
        check(v.shownPower(2060).watts == 64.9 * -0.1 && v.shownPowerReading(2060).sourceCmd == 0x90, "the newer push is shown again");
    }

    /** Braking: regen shows before the push says so (pushes 43.0 A then -5.9 A; reads -2.2 and -3.0 between). */
    private static void regenOnset() {
        FastPowerReads r = running(0);
        RidingValues v = new RidingValues();
        r.pushed(61.0, 43.0, 1000); v.sample(RidingValues.POWER_KEY, 61.0 * 43.0, 0x90, 1000);
        r.asked(1300, false);
        FastPowerReads.Sample a = r.answered(0, answer(64.5, -2.2), null, 1450);
        check(a != null && a.watts < 0, "-2.2 A 450 ms after a 43 A push: within 15 A + 80 A/s, used");
        v.fastPower(r.sampleW(), r.sampleMs());
        RidingValues.Power p = v.shownPower(1460);
        check(p.direction == RidingValues.Direction.REGEN && p.watts < 0, "shown as regen (negative) before the push says so");
        r.asked(1650, false); r.answered(0, answer(64.6, -3.0), null, 1800);
        v.fastPower(r.sampleW(), r.sampleMs());
        check(Math.abs(v.shownPower(1810).watts - 64.6 * -3.0) < 1e-6, "then -3.0 A");
        check(v.power(1810).peakRegenW == 0 && v.power(1810).direction == RidingValues.Direction.DRAW, "peaks and the stored direction stay on the push");
    }

    /** A reading far from the push is held back; the next push confirms it (early news) or contradicts it (stop). */
    private static void held() {
        FastPowerReads r = running(0);
        r.pushed(62, 5, 1000);
        r.asked(1050, false);
        check(r.answered(0, answer(62, 50), null, 1100) == null && r.sampleW() == null, "45 A off 100 ms after the push (allowed: 15 + 80 x 0.3 s): held, not shown");
        r.pushed(62, 48, 2000);
        check(r.stop() == FastSpeedReads.Stop.NONE, "the next push came to it: no stop");
        r.asked(2100, false);
        check(r.answered(0, answer(62, 47), null, 2200) != null, "and reads are used again");
        FastPowerReads bad = running(0);
        bad.pushed(62, 5, 1000);
        bad.asked(1050, false); bad.answered(0, answer(62, 300), null, 1100);
        bad.pushed(62, 5.5, 2000);
        check(bad.stop() == FastSpeedReads.Stop.DISAGREES && bad.sampleW() == null, "300 A, and the next push says 5.5: stopped (DISAGREES)");
        FastPowerReads volts = running(0);
        volts.pushed(62, 5, 1000);
        volts.asked(1050, false);
        check(volts.answered(0, answer(6.2, 5), null, 1100) == null, "a voltage 10x off: held");
        volts.pushed(62, 5, 2000);
        check(volts.stop() == FastSpeedReads.Stop.DISAGREES, "not confirmed: stopped");
        check(FastPowerReads.agrees(62, 5 + 15 + 80, 62, 5, 1000) && !FastPowerReads.agrees(62, 5 + 15 + 80.5, 62, 5, 1000), "tolerance: 15 A + 80 A per second");
        check(FastPowerReads.agrees(62 + 10, 5, 62, 5, 1000) && !FastPowerReads.agrees(62 + 10.1, 5, 62, 5, 1000), "and 5 V + 5 V per second");
    }

    /** No push to anchor it (none yet, or older than PUSH_FRESH_MS): not used, no stop. */
    private static void noAnchor() {
        FastPowerReads r = running(0);
        r.asked(100, false);
        check(r.answered(0, answer(62, 5), null, 250) == null && r.stop() == FastSpeedReads.Stop.NONE, "no push yet: not used");
        r.pushed(62, 5, 1000);
        r.asked(1000 + FastPowerReads.PUSH_FRESH_MS, false);
        check(r.answered(0, answer(62, 5), null, 1001 + FastPowerReads.PUSH_FRESH_MS) == null, "a push older than 2.5 s: not used");
    }

    /** A reconnect (a new connection generation) starts everything again: stops, samples, pushes and counts. */
    private static void reconnect() {
        FastPowerReads r = running(0);
        r.pushed(62, 5, 0);
        r.asked(100, false); r.answered(0, answer(62, 6), null, 250);
        r.asked(400, false); r.answered(2, new byte[0], null, 550);
        check(r.stop() == FastSpeedReads.Stop.REFUSED && r.sampleW() == null, "refused on the first link");
        r.reset(true); r.shown(5000);
        check(r.stop() == FastSpeedReads.Stop.NONE && r.reads() == 0 && r.sampleW() == null, "the new link starts clean");
        r.asked(5100, false);
        check(r.answered(0, answer(62, 6), null, 5250) == null, "the old link's push doesn't anchor the new one");
        r.pushed(62, 6, 6000); r.asked(6100, false);
        check(r.answered(0, answer(62, 7), null, 6250) != null, "the new link's push does");
        r.asked(6400, false); r.reset(true);
        check(!r.outstanding(), "a read out on the old link isn't waited for");
    }

    /**
     * Rides shaped like the owner's: current swings between -10 and 58 A at up to 60 A/s, voltage sagging 0.1 V per amp,
     * pushes every ~1070 ms (lagging up to 150 ms), 0x72 answered 100-400 ms after its ask with the value at a random
     * moment in between. 25 seeds: no stop, every read with a fresh push used, except one asked before the latest push landed
     * (never shown over that newer push: review of 90cc5cc, F06).
     */
    private static void rides() {
        for (int seed = 1; seed <= 25; seed++) {
            Random rnd = new Random(seed);
            FastPowerReads r = running(0);
            double amps = 0, target = 0;
            double[] trace = new double[70_001];
            for (int t = 0; t < trace.length; t++) {
                if (t % 800 == 0) target = rnd.nextDouble() < 0.2 ? -10 + rnd.nextDouble() * 6 : rnd.nextDouble() * 58;
                double step = 0.06;  // 60 A/s
                amps += Math.max(-step, Math.min(step, target - amps));
                trace[t] = amps;
            }
            long nextPush = 1000, askAt = 300, answerAt = -1, measured = -1, lastPush = -1, askedAt = -1;
            int used = 0, asked = 0, early = 0;
            for (int t = 0; t < trace.length; t++) {
                if (t == nextPush) { int at = Math.max(0, t - rnd.nextInt(150)); r.pushed(65 - 0.1 * trace[at], trace[at], t); lastPush = t; nextPush += 1040 + rnd.nextInt(60); }
                if (t == answerAt) {
                    boolean before = lastPush > askedAt;
                    if (before) early++;
                    FastPowerReads.Sample s = r.answered(0, answer(65 - 0.1 * trace[(int) measured], trace[(int) measured]), null, t);
                    if (s != null) used++;
                    check(!(before && s != null), "seed " + seed + ": asked before the latest push: not shown");
                    answerAt = -1;
                }
                if (t == askAt) { r.shown(t); r.asked(t, false); asked++; askedAt = t; answerAt = t + 100 + rnd.nextInt(300); measured = t + rnd.nextInt((int) (answerAt - t)); askAt = answerAt + 200; }
            }
            check(r.stop() == FastSpeedReads.Stop.NONE, "seed " + seed + ": no stop");
            check(used >= asked - early - 3, "seed " + seed + ": " + used + " of " + asked + " used (" + early + " asked before a push)");
        }
    }

    /** Only riding mode's shown power takes the faster one: energy, peaks and the scale stay on the push. */
    private static void shown() {
        RidingValues v = new RidingValues();
        v.sample(RidingValues.POWER_KEY, 600, 0x90, 1000);
        double energy = v.rideEnergyWh(), drawScale = v.scale().drawW;
        v.fastPower(5000.0, 1300);
        check(v.shownPower(1310).watts == 5000.0, "the newer faster power is shown");
        check(v.power(1310).watts == 600 && v.power(1310).peakDrawW == 600, "power() and its peak stay on the push");
        check(v.rideEnergyWh() == energy && v.scale().drawW == drawScale && !v.takeScaleChanged(), "no energy, no scale growth from it");
        v.fastPower(4000.0, 1200);
        check(v.shownPower(1310).watts == 5000.0, "an older faster sample is ignored");
        v.fastPower(null, -1);
        check(v.shownPower(1310).watts == 600, "dropped (stopped or reconnected): the push");
    }

    /** The sign rule (PowerSign): a signed current shows draw / regen; an unsigned one keeps the push's reading. */
    private static void signRule() {
        RidingValues signed = new RidingValues();
        signed.sample(RidingValues.POWER_KEY, 300, 0x90, 1000);
        signed.fastPower(-250.0, 1300);
        check(signed.shownPower(1310).direction == RidingValues.Direction.REGEN && signed.shownPower(1310).watts == -250, "signed: regen, negative");
        signed.fastPower(800.0, 1600);
        check(signed.shownPower(1610).direction == RidingValues.Direction.DRAW, "signed: draw");
        RidingValues unsigned = new RidingValues();
        unsigned.sample(RidingValues.SIGN_KEY, 254, 0x79, 900);
        unsigned.sample(RidingValues.POWER_KEY, 300, 0x90, 1000);
        unsigned.fastPower(-250.0, 1300);
        check(unsigned.shownPower(1310).watts == 300 && unsigned.shownPowerReading(1310).sourceCmd == 0x90, "a current this scooter doesn't sign: the push stays");
    }

    /** Stale or disagreeing: the push. */
    private static void fallback() {
        RidingValues v = new RidingValues();
        v.sample(RidingValues.POWER_KEY, 300, 0x90, 1000);
        v.fastPower(700.0, 1300);
        check(v.shownPower(1300 + RidingValues.FAST_POWER_FRESH_MS).watts == 700, "fresh: the faster power");
        check(v.shownPower(1301 + RidingValues.FAST_POWER_FRESH_MS).watts == null || v.shownPower(1301 + RidingValues.FAST_POWER_FRESH_MS).watts == 300,
                "older than 1.5 s: the push (or nothing once that's stale)");
        RidingValues none = new RidingValues();
        none.fastPower(700.0, 1300);
        check(none.shownPower(1310).watts == null, "no push at all: nothing");
        FastPowerReads r = running(0);
        r.pushed(62, 5, 1000);
        r.asked(1050, false); r.answered(0, answer(62, 300), null, 1100);
        r.pushed(62, 5, 2000);
        v.fastPower(r.sampleW(), r.sampleMs());
        check(r.sampleW() == null && v.shownPower(1310).watts == 300, "disagreed and stopped: the push");
    }

    private static void summary() {
        FastSpeedReads s = new FastSpeedReads();
        s.reset(new int[]{14, 0}); s.shown(0); s.asked(0); s.answered(0, FastSpeedReadsTest.answer(10, false), 150);
        FastPowerReads p = running(0);
        p.asked(300, false); p.answered(0, answer(62, 5), null, 450); p.asked(800, false); p.expire(1800);
        check(s.summary(p).equals("Faster readings: 3 reads, 2 answers, 1 misses"), "the activity line counts both, numbers only: " + s.summary(p));
        check(s.summary().equals(s.summary(null)), "speed alone as before");
    }

    /**
     * BleController's routing of a 0x72 reply (incoming, fastFrame): the read policy hears it unless it is a faster read's
     * own (FastPowerReads.Reply.own()); then FastPowerReads takes every 0x72 reply (one that isn't a faster read's answers
     * the poll's own read). Returns whether telemetry takes it.
     */
    private static boolean route(ReadPolicy policy, FastPowerReads r, int status, byte[] payload, long now) {
        FastPowerReads.Reply who = r.reply(now);
        if (!who.own()) policy.responded(FastPowerReads.CMD, status, payload.length, now);
        r.answered(status, payload, null, now);
        return who != FastPowerReads.Reply.OWN;
    }

    /**
     * The iPhone port's review of #1019 (round 2, finding 2; F13): the read policy stops asking for a refused optional read
     * (0x72) for the rest of the link. Fed the faster read's refusal, it stopped the regular battery poll for the link. A
     * faster read's refusal (its own, late or not) stops the faster power only; a refusal of a read the poll joined is the
     * poll's too, as before.
     */
    private static void pollKeepsGoing() {
        // The faster read alone, refused: the faster power stops, the battery poll goes on.
        ReadPolicy policy = ReadPolicy.forLayer(ModelRegistry.Layer.SHARED);
        check(!policy.isLegacy() && policy.allowed(FastPowerReads.CMD), "fixture: an adaptive policy asks for 0x72");
        FastPowerReads r = running(0);
        r.pushed(63, 10, 0);
        r.asked(100, false);
        check(r.reply(250) == FastPowerReads.Reply.OWN, "the faster read's own reply");
        check(!route(policy, r, 3, new byte[0], 250), "not telemetry's");
        check(r.stop() == FastSpeedReads.Stop.REFUSED && !r.wanted(true, true, true, 300), "a refused faster read stops the faster power");
        check(policy.allowed(FastPowerReads.CMD) && Arrays.equals(policy.periodicBattery(), new int[]{0x72}), "and the battery poll still asks for 0x72");
        // Its late refusal: the same.
        ReadPolicy late = ReadPolicy.forLayer(ModelRegistry.Layer.SHARED);
        FastPowerReads l = running(0);
        l.asked(0, false); l.expire(1000);
        check(l.reply(1200) == FastPowerReads.Reply.LATE_OWN, "a timed-out faster read's late reply is still the faster read's");
        route(late, l, 3, new byte[0], 1200);
        check(l.stop() == FastSpeedReads.Stop.REFUSED && late.allowed(FastPowerReads.CMD), "late and refused: the faster power stops, the poll goes on");
        // The poll joined it: the poll's answer too, as before (refused: the poll stops).
        ReadPolicy joined = ReadPolicy.forLayer(ModelRegistry.Layer.SHARED);
        FastPowerReads j = running(0);
        j.asked(0, false); j.share();
        check(j.reply(150) == FastPowerReads.Reply.SHARED && route(joined, j, 3, new byte[0], 150), "shared with the poll: telemetry's too");
        check(!joined.allowed(FastPowerReads.CMD) && j.stop() == FastSpeedReads.Stop.REFUSED, "a shared refusal stops the poll, as before");
        ReadPolicy joinedLate = ReadPolicy.forLayer(ModelRegistry.Layer.SHARED);
        FastPowerReads jl = running(0);
        jl.asked(0, true); jl.expire(1000);
        check(jl.reply(1300) == FastPowerReads.Reply.LATE_SHARED, "a shared read's late reply");
        route(joinedLate, jl, 3, new byte[0], 1300);
        check(!joinedLate.allowed(FastPowerReads.CMD), "is the poll's too, as before");
        // The poll's own read (none of ours out or waiting): the poll's, refused or not, as before.
        ReadPolicy own = ReadPolicy.forLayer(ModelRegistry.Layer.SHARED);
        FastPowerReads n = running(0);
        check(n.reply(50) == FastPowerReads.Reply.NONE && route(own, n, 0, answer(63, 10), 50) && own.answered(FastPowerReads.CMD), "the poll's answer: telemetry's and the policy's");
        route(own, n, 3, new byte[0], 2100);
        check(!own.allowed(FastPowerReads.CMD) && n.stop() == FastSpeedReads.Stop.NONE, "the poll's own refusal stops the poll, never the faster power");
        // A faster read's late answer first, then the poll's (sent once it landed): each to its own.
        ReadPolicy order = ReadPolicy.forLayer(ModelRegistry.Layer.SHARED);
        FastPowerReads o = running(0);
        o.asked(0, false); o.expire(1000);
        route(order, o, 0, answer(63, 10), 1100);
        check(o.reply(1200) == FastPowerReads.Reply.NONE, "the late answer taken, the next reply is the poll's");
        route(order, o, 3, new byte[0], 1200);
        check(!order.allowed(FastPowerReads.CMD) && o.stop() == FastSpeedReads.Stop.NONE, "the poll's refusal is the poll's");
        // Silence: the faster read's own unanswered requests are never the poll's silences (BleController doesn't hand
        // them to the policy), so only the poll's own two silences stop it.
        ReadPolicy quiet = ReadPolicy.forLayer(ModelRegistry.Layer.SHARED);
        quiet.requested(FastPowerReads.CMD, 0); quiet.tick(ReadPolicy.SILENCE_MS);
        check(quiet.allowed(FastPowerReads.CMD), "fixture: one silence of the poll's own leaves it asking");
    }

    /**
     * BleController's 0x72 wiring around FastPowerReads and the read policy: pump (the battery poll's own 0x72 asks other():
     * one that joins the faster read out is the poll's request too, one that goes is the poll's own, one skipped isn't asked
     * at all) and incoming/fastFrame (route()).
     */
    private static final class Bus {
        final ReadPolicy policy;
        final FastPowerReads r;
        Bus(ReadPolicy policy, FastPowerReads r) { this.policy = policy; this.r = r; }
        /** The poll's 0x72 reaches the radio: true when it goes. */
        boolean poll(long now) {
            FastSpeedReads.Other o = r.other(now);
            if (o != FastSpeedReads.Other.SKIP) policy.requested(FastPowerReads.CMD, now);
            return o == FastSpeedReads.Other.SEND;
        }
        boolean reply(int status, byte[] payload, long now) { return route(policy, r, status, payload, now); }
        /** fastTick from from to to (every 50 ms): the first time a faster read is due it goes; its time, or -1. */
        long faster(long from, long to) {
            for (long t = from; t <= to; t += 50) { r.expire(t); if (r.due(true, true, false, false, t)) { r.asked(t, false); return t; } }
            return -1;
        }
    }

    /**
     * Review of 079416b1, F01 (rule 3): the battery poll's own 0x72 is slow (over a second). A faster 0x72 that went once the
     * poll's timed out took the poll's late reply as its own, and its refusal then reached the read policy as the poll's:
     * 0x72 suppressed for the link. A faster 0x72 never goes while the poll's is out or in its late window.
     */
    private static void latePollReply() {
        ReadPolicy policy = ReadPolicy.forLayer(ModelRegistry.Layer.SHARED);
        FastPowerReads r = running(0);
        r.pushed(63, 10, 0);
        Bus bus = new Bus(policy, r);
        check(bus.poll(0), "fixture: the poll's 0x72 goes");
        long faster = bus.faster(50, 1_050);
        boolean fed = bus.reply(0, answer(63, 10), 1_100);
        if (faster < 0) faster = bus.faster(1_100, 9_000);
        bus.reply(3, new byte[0], faster + 150);
        check(policy.allowed(FastPowerReads.CMD) && Arrays.equals(policy.periodicBattery(), new int[]{0x72}), "the battery poll still asks for 0x72");
        check(fed && policy.answered(FastPowerReads.CMD), "the poll's answer, over a second late, is the poll's: telemetry's and the policy's");
        check(faster >= 1_100, "no faster 0x72 while the poll's is out or waiting: " + faster);
        check(r.stop() == FastSpeedReads.Stop.REFUSED, "the refused faster read stops the faster power only");
        // The poll's reply lost: the faster reads wait out its timeout and window.
        FastPowerReads q = running(0);
        Bus quiet = new Bus(ReadPolicy.forLayer(ModelRegistry.Layer.SHARED), q);
        quiet.poll(0);
        long after = quiet.faster(50, 20_000);
        check(after > FastPowerReads.ANSWER_TIMEOUT_MS + FastSpeedReads.Late.LATE_MS, "the poll's reply lost: the faster reads wait " + after + " ms");
        // Two polls out (a refresh and the tick): both replies before a faster read.
        FastPowerReads two = running(0);
        Bus b2 = new Bus(ReadPolicy.forLayer(ModelRegistry.Layer.SHARED), two);
        b2.poll(0); b2.poll(100);
        b2.reply(0, answer(63, 10), 300);
        check(!two.due(true, true, false, false, 350), "one reply in: the faster read still waits");
        b2.reply(0, answer(63, 10), 400);
        check(two.due(true, true, false, false, 400), "both in: it goes");
    }

    /**
     * Review of 079416b1, F02 (rule 3): a faster 0x72 lost, the poll's own 0x72 went while its late window was open, and the
     * poll's answer was taken as the faster read's late one: the policy never heard it and counted a silence; twice, and the
     * battery poll stopped. The poll's 0x72 doesn't go while a faster read waits for its late answer (nothing is asked of
     * the policy for it), so the two never cross.
     */
    private static void pollInFasterWindow() {
        ReadPolicy policy = ReadPolicy.forLayer(ModelRegistry.Layer.SHARED);
        FastPowerReads r = running(0);
        Bus bus = new Bus(policy, r);
        boolean anySent = false, lateOwn = true;
        for (long base = 0; base < 24_000; base += 8_000) {
            r.shown(base); r.asked(base, false); r.expire(base + 1_000);
            boolean sent = bus.poll(base + 1_500);
            anySent |= sent;
            lateOwn &= r.reply(base + 1_600) == FastPowerReads.Reply.LATE_OWN;
            if (sent) bus.reply(0, answer(63, 10), base + 1_700);
            policy.tick(base + 4_500);
        }
        check(policy.allowed(FastPowerReads.CMD), "the battery poll still asks for 0x72");
        check(!anySent, "the poll's 0x72 doesn't go while a faster read waits for its late answer");
        check(lateOwn, "a reply then can only be the faster read's late one");
    }

    /**
     * Review of 079416b1, F03 (rule 3): the poll joined a faster 0x72 that was never answered; a newer faster-only 0x72 went
     * and was refused, and its refusal was taken as the lost shared read's late reply: the poll suppressed. No faster read
     * goes while an older one waits for its late answer.
     */
    private static void sharedLostThenRefused() {
        ReadPolicy policy = ReadPolicy.forLayer(ModelRegistry.Layer.SHARED);
        FastPowerReads r = running(0);
        Bus bus = new Bus(policy, r);
        r.asked(0, false);
        check(!bus.poll(50) && r.shared(), "fixture: the poll joins the faster read out");
        long next = bus.faster(1_000, 20_000);
        bus.reply(3, new byte[0], next + 150);
        policy.tick(next + 150);
        check(policy.allowed(FastPowerReads.CMD), "a newer faster-only refusal never lands on the lost shared read: the battery poll goes on");
        check(next > 1_000 + FastSpeedReads.Late.LATE_MS, "no faster read while the shared read's late window is open: " + next);
        check(r.stop() == FastSpeedReads.Stop.REFUSED, "the faster power stopped");
    }

    /** Review of 079416b1, F05 (rule 4): any 0x72 reply resets the misses in a row; scattered losses never stop the reads. */
    private static void anyReplyResets() {
        FastPowerReads r = running(0);
        r.pushed(63, 10, 0);
        boolean[] answeredRead = {false, true, false, true, false};
        int n = 0;
        long answerAt = -1;
        for (long t = 0; t <= 60_000 && r.stop() == FastSpeedReads.Stop.NONE; t += 10) {
            if (answerAt >= 0 && t >= answerAt) { r.answered(0, answer(63, 10), null, t); answerAt = -1; }
            if (t % 50 != 0) continue;
            r.shown(t); r.expire(t);
            if (r.due(true, true, false, false, t)) {
                r.asked(t, false);
                if (n >= answeredRead.length || answeredRead[n]) answerAt = t + 150;
                n++;
            }
        }
        check(r.stop() == FastSpeedReads.Stop.NONE && n > answeredRead.length, "lost, answered, lost, answered, lost: still reading (" + n + " reads)");
        FastPowerReads u = running(0);
        u.asked(0, false); u.expire(1_000); u.asked(7_100, false); u.expire(8_100);
        u.answered(0, answer(63, 10), null, 16_000);
        u.asked(16_100, false); u.expire(17_100);
        check(u.stop() == FastSpeedReads.Stop.NONE, "two misses, the poll's reply, a miss: still reading");
    }

    /** One possible owner at a time (FastSpeedReads.Late, Others): a late answer never takes the newer read's place. */
    private static void lateAnswers() {
        FastPowerReads r = running(0);
        r.pushed(63, 10, 900);
        r.asked(0, false); r.expire(1000);
        check(!r.due(true, true, false, false, 1000) && r.other(1050) == FastSpeedReads.Other.SKIP, "while it waits for its late answer no 0x72 goes, ours or the poll's");
        check(r.reply(1100) == FastPowerReads.Reply.LATE_OWN && r.answered(0, answer(63, 10), null, 1100) == null && r.sampleW() == null, "the late answer: not shown");
        check(r.due(true, true, false, false, 1100), "it closes the window: the next read goes");
        r.asked(1100, false);
        check(r.reply(1200) == FastPowerReads.Reply.OWN && r.answered(0, answer(63, 11), null, 1200) != null, "the newer read's own answer is shown");
        check(r.answers() == 1 && r.misses() == 1 && r.reads() == 2, "counted once each: " + r.answers() + "/" + r.misses() + "/" + r.reads());
        // The window closes after FastSpeedReads.Late.LATE_MS; a new link forgets it.
        FastPowerReads w = running(0);
        w.asked(0, false); w.expire(1000);
        long open = 1000 + FastSpeedReads.Late.LATE_MS;
        check(w.reply(open) == FastPowerReads.Reply.LATE_OWN && w.reply(open + 1) == FastPowerReads.Reply.NONE, "past the late window: nobody's");
        check(w.due(true, true, false, false, open + 1), "and the next read goes");
        w.asked(10_000, false); w.expire(11_000); w.reset(true); w.shown(11_000);
        check(w.reply(11_100) == FastPowerReads.Reply.NONE && w.due(true, true, false, false, 11_100), "a new link waits for no late answer");
        // A late answer of the wrong length stops the faster power, as the read out's would.
        FastPowerReads bad = running(0);
        bad.asked(0, false); bad.expire(1000);
        bad.answered(0, Arrays.copyOf(answer(63, 10), 35), null, 1200);
        check(bad.stop() == FastSpeedReads.Stop.LAYOUT, "a late answer of 35 bytes: stopped");
    }

    /**
     * Review of 692bf814, F04/F05: the battery poll's 0x72 every 2 s, one reply lost, the rest answered. The poll's reads were
     * one count and one last-send time, so the lost one never let go while the polls kept coming, and the faster power never
     * asked again on that link. Each poll's read closes on its own: an answer frees its own read, and the lost one's window
     * closes ANSWER_TIMEOUT_MS + LATE_MS (7 s) after it went.
     */
    private static void lostPollReply() {
        ReadPolicy policy = ReadPolicy.forLayer(ModelRegistry.Layer.SHARED);
        FastPowerReads r = running(0);
        Bus bus = new Bus(policy, r);
        long first = -1, pollReply = -1, fasterReply = -1;
        int faster = 0;
        for (long t = 0; t <= 30_000; t += 50) {
            if (t == pollReply) { bus.reply(0, answer(63, 10), t); pollReply = -1; }
            if (t == fasterReply) { bus.reply(0, answer(63, 10), t); fasterReply = -1; }
            // The poll every 2 s; the first one's reply is lost, every later one's lands 200 ms after it went.
            if (t % 2_000 == 0 && bus.poll(t) && t > 0) pollReply = t + 200;
            r.expire(t);
            if (fasterReply < 0 && r.due(true, true, false, false, t)) { r.asked(t, false); faster++; fasterReply = t + 100; if (first < 0) first = t; }
        }
        long window = FastPowerReads.ANSWER_TIMEOUT_MS + FastSpeedReads.Late.LATE_MS;
        check(first > window && first <= window + 100, "one lost poll reply holds the faster power for its own window only: the first faster read at " + first);
        check(faster > 40, "and the faster power goes on while the polls keep coming: " + faster + " reads");
        check(r.stop() == FastSpeedReads.Stop.NONE && policy.allowed(FastPowerReads.CMD), "nothing stopped");
    }

    /**
     * Review of 692bf814, F03: a faster 0x72 lost, and the compatibility check started inside its late window. The check's
     * 0x72 was counted as an attempt (DiscoveryCoordinator.transmitted) before other() skipped it, twice: the check ended
     * with 0x72 silent, and the read policy stopped the battery poll for the link. A read that would be skipped is no
     * attempt: it doesn't go, and the check asks again once the window closes.
     */
    private static void checkInFasterWindow() throws Exception {
        ReadPolicy policy = ReadPolicy.forLayer(ModelRegistry.Layer.SHARED);
        FastPowerReads r = running(0);
        r.asked(0, false); r.expire(1_000);
        DiscoveryCoordinator check = new DiscoveryCoordinator(1_500);
        Map<Integer, Long> replies = new HashMap<>();
        boolean skipped = false;
        long sent = -1;
        for (long t = 1_500; t <= 40_000 && !check.finished(t); t += 100) {
            for (Iterator<Map.Entry<Integer, Long>> i = replies.entrySet().iterator(); i.hasNext(); ) {
                Map.Entry<Integer, Long> e = i.next();
                if (e.getValue() > t) continue;
                boolean power = e.getKey() == FastPowerReads.CMD;
                if (power) route(policy, r, 0, answer(63, 10), t);
                check.onFrame(e.getKey(), 0, power ? FastPowerReads.LENGTH : 40, t);
                i.remove();
            }
            // discoveryTick, then BleController.pump for the check's queued read.
            Integer cmd = check.nextRead(t);
            if (cmd == null) continue;
            if (cmd == FastPowerReads.CMD && r.skips(t)) { check.skipped(cmd, t); skipped = true; continue; }
            if (!check.transmitted(cmd, t)) continue;
            if (cmd == FastPowerReads.CMD) {
                FastSpeedReads.Other o = r.other(t);
                if (o != FastSpeedReads.Other.SKIP) policy.requested(cmd, t);
                if (o != FastSpeedReads.Other.SEND) continue;
                sent = t;
            }
            replies.put(cmd, t + 100);
        }
        // finishDiscovery: normal polling stops asking for what the check found silent on every attempt.
        DiscoveryCoordinator.Read power = null;
        for (DiscoveryCoordinator.Read read : check.reads()) {
            if (read.outcome == DiscoveryCoordinator.Outcome.NO_RESPONSE && read.attempts >= DiscoveryCoordinator.maxAttempts(read.cls)) policy.unanswered(read.cmd);
            if (read.cmd == FastPowerReads.CMD) power = read;
        }
        check(policy.allowed(FastPowerReads.CMD) && Arrays.equals(policy.periodicBattery(), new int[]{0x72}), "the battery poll still asks for 0x72");
        check(power != null && power.outcome == DiscoveryCoordinator.Outcome.READ_SUPPORTED && power.attempts == 1, "the check's 0x72: one attempt, answered (" + power + ")");
        check(skipped && sent > 1_000 + FastSpeedReads.Late.LATE_MS, "it went once the faster read's late window closed: " + sent);
        // The wiring: pump asks before the check counts an attempt.
        String ble = new String(Files.readAllBytes(new File("src/com/jjricks/volt/BleController.java").toPath()), java.nio.charset.StandardCharsets.UTF_8);
        int pump = ble.indexOf("private void pump(){");
        String p = ble.substring(pump, ble.indexOf("private boolean admitQueuedMutation(){", pump));
        int skip = p.indexOf("if(owner!=null&&discovering&&owner==discovery&&fastSkips(cmd)){owner.skipped(cmd,awake());pump();return;}");
        check(skip > 0 && skip < p.indexOf("!owner.transmitted(cmd,awake())"), "pump: the check's read that would be skipped is no attempt");
        check(ble.contains("private boolean fastSkips(int cmd){") && ble.contains("fastReads.skips(") && ble.contains("fastPower.skips("), "for 0x71 and 0x72 alike");
    }

    /**
     * Review of 692bf814, F02: the connection's own 0x72 and 0x71 go before the link is READY and are tracked (other()), but
     * replies before READY never reached the trackers, so an answered read stayed counted and held the faster reads. Every
     * 0x71 and 0x72 reply reaches them, READY or not (BleController.fastEarly).
     */
    private static void earlyReplies() throws Exception {
        FastPowerReads r = running(0);
        check(r.other(0) == FastSpeedReads.Other.SEND, "fixture: the connection's 0x72 goes");
        r.answered(0, answer(63, 10), null, 150);
        check(r.free(200) && r.due(true, true, false, false, 200), "answered before READY: nothing outstanding, the faster reads go");
        String ble = new String(Files.readAllBytes(new File("src/com/jjricks/volt/BleController.java").toPath()), java.nio.charset.StandardCharsets.UTF_8);
        check(ble.contains("if(state!=State.READY){fastEarly(f);changed();continue;}"), "a 0x71 or 0x72 reply before READY reaches the trackers");
        int early = ble.indexOf("private void fastEarly(Protocol.Frame f){");
        String e = early < 0 ? "" : ble.substring(early, ble.indexOf("\n    private ", early));
        check(e.contains("fastLink();") && e.contains("fastReads.answered(") && e.contains("fastPower.answered("), "both opcodes, on this link's trackers");
    }

    /** BleController wiring the pure rules can't show. */
    private static void sources() throws Exception {
        String ble = new String(Files.readAllBytes(new File("src/com/jjricks/volt/BleController.java").toPath()), java.nio.charset.StandardCharsets.UTF_8);
        check(ble.contains("fastReads.reset(fastSpeedLayout());fastPower.reset(fastPowerSupported());"), "each link starts again on the gates: a family verified by hand (fastLayout) or this scooter's check (FastVerify)");
        check(ble.contains("private boolean fastPowerSupported(){\n        if(fastLayout()!=null){fastPower.showing(true);return true;}"), "a family verified by hand reads and shows power");
        check(ble.contains("if(frame==fastPowerQueued){fastPowerQueued=null;fastPowerOwn=!fastPowerShared;if((fastWriteBusy()||!fastPower.wanted(fastEnabled(),fastReady(),fastPowerForeground(),now())||!fastPower.free(now()))&&fastPowerOwn){pump();return;}"), "pump drops our 0x72 when a write started since it was queued, reads are no longer wanted, or another 0x72 is out or waiting");
        check(ble.contains("fastPower.due(powerWanted,readPolicy!=null&&readPolicy.allowed(FastPowerReads.CMD),fastWriteBusy(),"), "queued only with no write in flight");
        check(ble.contains("boolean fed=f.cmd!=0x7a&&f.cmd!=0x63&&fastFrame(f);\n                if(fed)feed(f.cmd,f.data,now());"), "our own 0x72 answers never reach telemetry (recordings, estimates)");
        check(ble.contains("fastQueued=null;fastPowerQueued=null;}"), "fastStop forgets the queued 0x72 too");
        // F13 wiring: the faster read's own request and reply never reach the read policy; a poll joining it counts.
        check(ble.contains("if(frame.length==7&&readPolicy!=null&&!fastPowerOwn)readPolicy.requested("), "the faster read's own request isn't the poll's");
        // F01-F03 (#1032 rule 3): the poll's own 0x72 asks other() at the radio: joins (the poll's request from here), skipped
        // (nothing asked of the policy) or goes (the faster reads wait for it: FastPowerReads.free, not BleController's own timer).
        check(ble.contains("else if(frame.length==7&&cmd==FastPowerReads.CMD){fastLink();FastSpeedReads.Other other=fastPower.other(now());\n            if(other==FastSpeedReads.Other.JOIN&&readPolicy!=null)readPolicy.requested(cmd,awake(),")
                && ble.contains("if(other!=FastSpeedReads.Other.SEND){pump();return;}}"), "a poll joining it is the poll's request; one skipped isn't asked at all");
        check(!ble.contains("fastPollPowerMs") && ble.contains("boolean powerDue=fastPowerQueued==null&&fastPower.due("), "the poll's 0x72 out or waiting is FastPowerReads' alone");
        check(ble.contains("boolean fastPowerOwn=f.cmd==FastPowerReads.CMD&&fastGeneration==generation&&fastPower.reply(now()).own();")
                && ble.contains("if(readPolicy!=null&&!fastPowerOwn)readPolicy.responded(f.cmd,"), "the faster read's own reply, late or not, isn't the poll's");
        check(ble.split("readPolicy\\.responded\\(", -1).length == 2, "and that is the only reply the policy hears");
        int frame = ble.indexOf("private boolean fastFrame(Protocol.Frame f){");
        String fast = ble.substring(frame, ble.indexOf("private void event(", frame));
        int power = fast.indexOf("if(cmd==FastPowerReads.CMD){");
        check(power > 0 && fast.indexOf("FastPowerReads.Reply power=fastPower.reply(now());", power) > power
                && fast.indexOf("boolean feed=power!=FastPowerReads.Reply.OWN;", power) > power
                && fast.indexOf("fastPower.answered(", power) > power && fast.indexOf("return feed;", power) > fast.indexOf("fastPower.answered(", power),
                "fastFrame hands every 0x72 reply to answered() (the poll's own included: rule 4), matched to its one owner");
        String screen = new String(Files.readAllBytes(new File("src/com/jjricks/volt/RidingScreen.java").toPath()), java.nio.charset.StandardCharsets.UTF_8);
        check(!screen.contains(".power(now)"), "riding mode's power displays all read shownPower");
        check(screen.contains("RidingValues.Power p = session.values.shownPower(now);\n        RidingValues.Reading sample = session.values.shownPowerReading(now);"), "the readout and bar take the shown power");
    }
}
