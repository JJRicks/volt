package com.jjricks.volt;

import java.io.File;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.util.List;

/**
 * FastRecording (2.0.9): which fast samples a recording keeps. Spec cases 2-4, 15 and 16 (the pure side), the rate cap,
 * every clear, the reads' recording rule and the current_a sign. Case 17 (a simulation never records) is
 * FastRideRecordingValidation's: BleController's drain is empty while simulating and the simulator never runs the fast loop.
 */
public final class FastRecordingTest {
    private static int checks;
    private static void check(boolean ok, String why) { checks++; if (!ok) throw new AssertionError(why); }

    public static void main(String[] args) throws Exception {
        confirmedSpeedIsDrainedOnce();
        disagreeingPushDropsButAWindowedLaunchIsKept();   // case 4
        stalledPushesExpire();                            // case 3
        powerAgreesOrDrops();
        rateCapAndPendingBound();
        clearsAndCloses();                                // case 2, the pure side
        currentSignMatchesTelemetry();
        everyWayOutClosesItsKind();                       // case 2, each way in
        readsWhileARideRecords();                         // case 15
        writesPauseTheReadsAndNoSampleCrossesOne();       // case 16
        verdictMidRideStartsRecording();                  // #1057 r1 F05: not showing yet stays open
        strikeMidRideCloses();                            // #1057 r1 F05, F01: a strike closes, the striking push's samples never leave
        reconnectTakesAgain();                            // #1057 r1 F05
        capKeepsTheExtreme();                             // #1057 r1 F03
        capNeverBelowRidingModesMax();                    // #1057 r1 F03, on random sequences
        latePushNeverConfirms();                          // #1057 r1 F04
        sharedReadSentDuringAWriteIsCrossed();            // #1057 r1 F02 (case 16)
        wiring();
        System.out.println("FastRecordingTest: " + checks + " checks passed");
    }

    private static void confirmedSpeedIsDrainedOnce() {
        FastRecording r = new FastRecording();
        check(r.offerSpeed(30.2, 1000, 1080), "Taken");
        check(r.drain(5000).isEmpty(), "Nothing before a push judges it");
        r.speedPush(30.5, 1500);
        List<RideStore.Fast> out = r.drain(1000);
        check(out.isEmpty(), "Not drained into a frame before it landed: " + out.size());
        out = r.drain(2000);
        check(out.size() == 1 && out.get(0).isSpeed() && out.get(0).speedKmh() == 30.2 && out.get(0).landedMonoMs == 1080 && out.get(0).askedMonoMs == 1000, "Drained with its clocks");
        check(r.drain(3000).isEmpty(), "Each once");
        // A sample that landed after the push waits for the next one.
        r.offerSpeed(31, 1550, 1600); r.speedPush(31.2, 1590);
        check(r.waiting(true) == 1, "A push judges only samples that landed before it");
    }

    private static void disagreeingPushDropsButAWindowedLaunchIsKept() {
        FastRecording r = new FastRecording();
        r.offerSpeed(45.0, 1000, 1100);            // far from the push
        r.speedPush(20.0, 1300);
        check(r.drain(2000).isEmpty() && r.dropped() == 1, "A push that disagrees drops it");
        // A hard launch: 10 km/h at the read, 18 at a push 700 ms later is inside the window (25 km/h/s plus 4).
        r.offerSpeed(10.0, 2000, 2100);
        r.speedPush(18.0, 2800);
        check(r.drain(3000).size() == 1, "A launch the window allows is kept");
        // A hard brake: 30, then 10 at a push 800 ms later (35 km/h/s down plus 4) is kept.
        r.offerSpeed(30.0, 4000, 4100);
        r.speedPush(10.0, 4900);
        check(r.drain(5000).size() == 1, "A brake the window allows is kept");
    }

    private static void stalledPushesExpire() {
        FastRecording r = new FastRecording();
        r.offerSpeed(20, 1000, 1100); r.offerPower(50, 5, 1000, 1100);
        r.expire(1100 + FastRecording.SPEED_EXPIRE_MS);
        check(r.waiting(true) == 1 && r.waiting(false) == 1, "Not yet expired at the limit");
        r.expire(1101 + FastRecording.SPEED_EXPIRE_MS);
        check(r.waiting(true) == 0 && r.waiting(false) == 1, "Speed expires after 2.5 s without a push");
        r.expire(1101 + FastRecording.POWER_EXPIRE_MS);
        check(r.waiting(false) == 0 && r.expired() == 2, "Power after 3.5 s");
        r.speedPush(20, 6000); r.powerPush(50, 5, 6000);
        check(r.drain(7000).isEmpty(), "Nothing written for an expired sample");
    }

    private static void powerAgreesOrDrops() {
        FastRecording r = new FastRecording();
        r.offerPower(50.2, -12, 1000, 1150);
        r.powerPush(50.0, -10, 1400);
        List<RideStore.Fast> out = r.drain(2000);
        check(out.size() == 1 && !out.get(0).isSpeed() && out.get(0).voltageV() == 50.2 && out.get(0).currentA() == -12, "An agreeing push confirms the pair, sign kept");
        r.offerPower(50.2, 100, 3000, 3150);   // 95 A from the push: beyond 15 A + 80 A/s over 0.6 s
        r.powerPush(50.0, 5, 3400);
        check(r.drain(4000).isEmpty(), "A disagreeing push drops it");
        check(!r.offerPower(0, 5, 5000, 5100) && !r.offerPower(50, 501, 5000, 5300) && !r.offerSpeed(-1, 0, 5500) && !r.offerSpeed(Double.NaN, 0, 5800),
                "Out-of-range values are never taken");
    }

    private static void rateCapAndPendingBound() {
        FastRecording r = new FastRecording();
        for (long t = 0; t < 1000; t += 50) r.offerSpeed(20, t, 1000 + t);
        r.speedPush(20, 1990);
        int kept = r.drain(3000).size();
        check(kept == 4 && r.thinned() == 12, "At most one per 200 ms interval (5 a second; the 4 oldest of 20 left the 16 waiting): " + kept + " kept, " + r.thinned() + " thinned");
        FastRecording many = new FastRecording();
        for (int i = 0; i < 30; i++) many.offerSpeed(20, 0, 1000 + i * 200L);
        check(many.waiting(true) == FastRecording.PENDING_MAX, "At most 16 waiting");
        many.speedPush(20, 1000 + 30 * 200L);
        List<RideStore.Fast> out = many.drain(100_000);
        check(out.isEmpty(), "Confirmed samples far older than the frame are not kept (more than 5 s)");
        many.offerSpeed(20, 0, 20_000); many.speedPush(20, 20_100);
        check(many.drain(20_500).size() == 1, "A fresh one still is");
    }

    /** A recorded FAST current_a uses exactly Telemetry's current_a sign for the same 0x72 payload and sign state. */
    private static void currentSignMatchesTelemetry() {
        long[][] raws = {{1800, -1}, {1800, 1}, {1800, 0}, {0x80000708L, 0}, {0x80000708L, -1}, {0x80000708L, 1}, {0, 1}};
        for (long[] c : raws) {
            Telemetry model = new Telemetry();
            if (c[1] >= 0) model.accept(0x79, new byte[] {0, (byte) c[1], (byte) c[1]}, 50);
            byte[] payload = new byte[FastPowerReads.LENGTH];
            long mv = 50_250;
            for (int i = 0; i < 4; i++) { payload[FastPowerReads.VOLTAGE_AT + i] = (byte) (mv >> (8 * i)); payload[FastPowerReads.CURRENT_AT + i] = (byte) (c[0] >> (8 * i)); }
            byte[] withStatus = new byte[payload.length + 1]; System.arraycopy(payload, 0, withStatus, 1, payload.length);
            model.accept(0x72, withStatus, 100);
            FastPowerReads.Sample fast = FastPowerReads.decode(payload, FastPowerReads.VOLTAGE_AT, FastPowerReads.CURRENT_AT, model.currentSignState());
            Double telemetry = model.number("current_a");
            check(fast != null && telemetry != null && fast.amps == telemetry, "current_a sign as Telemetry's (raw " + Long.toHexString(c[0]) + ", state " + c[1] + "): " + (fast == null ? null : fast.amps) + " vs " + telemetry);
        }
    }

    private static void clearsAndCloses() {
        FastRecording r = new FastRecording();
        r.offerSpeed(20, 0, 100); r.speedPush(20, 200); r.offerSpeed(21, 300, 400);
        r.clear();
        check(r.drain(1000).isEmpty() && r.waiting(true) == 0, "clear(): waiting and confirmed both dropped (start, stop, gap, heartbeat, profile)");
        check(r.offerSpeed(22, 500, 600), "Still taking after a clear");
        r.close(true);
        check(r.waiting(true) == 0 && !r.offerSpeed(23, 900, 1000) && r.closed(true), "close(): dropped and refused for the rest of the link");
        check(r.offerPower(50, 5, 900, 1000), "The other kind is unaffected");
        r.close(false);
        check(!r.offerPower(50, 5, 1300, 1400), "Power closed too");
        r.open();
        check(r.offerSpeed(24, 2000, 2100) && r.offerPower(50, 5, 2000, 2100), "A new link takes both again");
    }

    /** Case 2: each way a reading stops (every stop, a watch strike, a demotion, the switch off) closes only its kind. */
    private static void everyWayOutClosesItsKind() {
        for (boolean isSpeed : new boolean[] {true, false}) {
            String kind = isSpeed ? "speed" : "power";
            for (FastSpeedReads.Stop stop : FastSpeedReads.Stop.values()) {
                FastRecording r = confirmedOfEach();
                List<RideStore.Fast> written = r.drain(2000);
                check(written.size() == 2, "Both kinds confirmed and written first");
                offerEach(r, 3000);
                r.keep(isSpeed, true, stop, false, true);
                boolean closes = stop != FastSpeedReads.Stop.NONE;
                check(r.closed(isSpeed) == closes && !r.closed(!isSpeed), kind + " " + stop + ": closes only on a stop");
                check(r.waiting(isSpeed) == (closes ? 0 : 1) && r.waiting(!isSpeed) == 1, kind + " " + stop + ": its waiting samples dropped");
                check(written.size() == 2, "Rows already written stay");
            }
            // A watch strike (or the second one, a demotion): the check stopped the reading on this link.
            FastRecording strike = confirmedOfEach();
            offerEach(strike, 3000);
            strike.keep(isSpeed, true, FastSpeedReads.Stop.NONE, true, false);
            check(strike.closed(isSpeed) && strike.waiting(isSpeed) == 0 && strike.drain(5000).size() == 1, kind + ": a strike drops its kind's confirmed and waiting samples, not the other's");
            check(!(isSpeed ? strike.offerSpeed(20, 6000, 6100) : strike.offerPower(50, 5, 6000, 6100)), kind + ": nothing more for the rest of the link");
            // A demoted scooter on the next link never shows: it holds nothing (and BleController offers nothing, its
            // sampleKmh()/sampleW() being null), so nothing is recorded, though the kind stays open.
            strike.open(); offerEach(strike, 7000); confirm(strike, 7400);
            strike.keep(isSpeed, true, FastSpeedReads.Stop.NONE, false, false);
            check(!strike.closed(isSpeed) && strike.waiting(isSpeed) == 0 && strike.drain(9000).size() == 1, kind + ": a scooter not showing records nothing of that kind on the next link either");
            // The switch turned off.
            FastRecording off = confirmedOfEach();
            off.keep(isSpeed, false, FastSpeedReads.Stop.NONE, false, true);
            check(off.closed(isSpeed) && !off.closed(!isSpeed), kind + ": the switch off closes it");
        }
        FastRecording off = new FastRecording();
        off.keep(true, false, FastSpeedReads.Stop.NONE, false, true); off.keep(false, false, FastSpeedReads.Stop.NONE, false, true);
        check(off.closed(true) && off.closed(false), "The switch off closes both (BleController keeps both each tick)");
    }
    private static FastRecording confirmedOfEach() {
        FastRecording r = new FastRecording();
        r.offerSpeed(20, 1000, 1100); r.offerPower(50, 5, 1000, 1100);
        r.speedPush(20, 1400); r.powerPush(50, 5, 1400);
        return r;
    }
    private static void offerEach(FastRecording r, long t) { r.offerSpeed(20, t, t + 100); r.offerPower(50, 5, t, t + 100); }
    private static void confirm(FastRecording r, long t) { r.speedPush(20, t); r.powerPush(50, 5, t); }

    /**
     * Case 15: the reads run with riding mode closed only while a ride records and only for a reading already showing; none
     * for a scooter being checked or with the switch off; they stop within SHOWN_HOLD_MS of the recording's last tick.
     */
    private static void readsWhileARideRecords() {
        check(!FastRecording.rideRecording(-1, 5000), "No ride tick: not recording");
        check(FastRecording.rideRecording(5000, 5000) && FastRecording.rideRecording(5000, 5000 + FastRecording.RIDE_TICK_MS), "Recording up to RIDE_TICK_MS after the tick");
        check(!FastRecording.rideRecording(5000, 5001 + FastRecording.RIDE_TICK_MS) && !FastRecording.rideRecording(5000, 4999), "Not after it, nor before it");
        // The foreground rule's whole table.
        for (int i = 0; i < 8; i++) {
            boolean visible = (i & 1) != 0, recording = (i & 2) != 0, showing = (i & 4) != 0;
            check(FastRecording.foreground(visible, recording, showing) == (visible || recording && showing), "foreground " + visible + "/" + recording + "/" + showing);
        }
        int[] layout = {14, 0};
        long tick = 10_000;
        FastSpeedReads speed = new FastSpeedReads(); speed.reset(layout); speed.showing(true);
        FastPowerReads power = new FastPowerReads(); power.reset(true); power.showing(true);
        // Riding mode open (liveSpeedShown), then closed: the ride's tick marks the showing reads shown each second.
        speed.shown(tick); power.shown(tick);
        boolean rec = FastRecording.rideRecording(tick, tick + 50);
        check(speed.wanted(true, true, FastRecording.foreground(true, rec, speed.showing()), tick + 50), "Riding mode open: read");
        check(speed.wanted(true, true, FastRecording.foreground(false, rec, speed.showing()), tick + 50)
                && power.wanted(true, true, FastRecording.foreground(false, rec, power.showing()), tick + 50), "Riding mode closed while a ride records: both still read");
        // Rows in both stretches: the recording takes the samples riding mode open or closed (only the ride tick gates them).
        FastRecording r = new FastRecording();
        r.offerSpeed(20, tick, tick + 80); r.speedPush(20, tick + 400);
        int open = r.drain(tick + 1000).size();
        r.offerSpeed(25, tick + 5000, tick + 5080); r.speedPush(25, tick + 5400);
        check(open == 1 && r.drain(tick + 6000).size() == 1, "Rows from the open stretch and the closed one");
        // A scooter being checked shows nothing: with riding mode closed its check doesn't read at all.
        FastSpeedReads checking = new FastSpeedReads(); checking.reset(layout); checking.showing(false); checking.shown(tick);
        FastPowerReads checkingPower = new FastPowerReads(); checkingPower.reset(true); checkingPower.showing(false); checkingPower.shown(tick);
        check(!checking.wanted(true, true, FastRecording.foreground(false, rec, checking.showing()), tick + 50)
                && !checkingPower.wanted(true, true, FastRecording.foreground(false, rec, checkingPower.showing()), tick + 50), "Being checked: no reads with riding mode closed");
        // With riding mode open it reads for the check but shows nothing (no sampleKmh(), so BleController offers nothing),
        // and the recording holds nothing of it until a verdict shows it (verdictMidRideStartsRecording).
        check(checking.wanted(true, true, FastRecording.foreground(true, rec, checking.showing()), tick + 50) && checking.sampleKmh() == null, "Being checked: reads with riding mode open, shows nothing");
        FastRecording checked = new FastRecording(); checked.offerSpeed(20, tick, tick + 80); checked.speedPush(20, tick + 400);
        checked.keep(true, true, FastSpeedReads.Stop.NONE, false, checking.showing());
        check(checked.drain(tick + 1000).isEmpty() && !checked.closed(true), "Being checked: nothing recorded, still open");
        // The switch off.
        check(!speed.wanted(false, true, FastRecording.foreground(false, rec, true), tick + 50) && !power.wanted(false, true, FastRecording.foreground(false, rec, true), tick + 50), "Switch off: no reads");
        // The recording ends (fastRecordingEnded: no tick): the reads riding mode doesn't hold stop at once.
        check(!speed.wanted(true, true, FastRecording.foreground(false, FastRecording.rideRecording(-1, tick + 100), true), tick + 100), "Ended: stops at once");
        // Its ticks just stop (the service ended without a stop): within SHOWN_HOLD_MS of the last tick.
        long last = tick + FastSpeedReads.SHOWN_HOLD_MS;
        check(speed.wanted(true, true, FastRecording.foreground(false, FastRecording.rideRecording(tick, last), true), last), "Still at SHOWN_HOLD_MS");
        check(!speed.wanted(true, true, FastRecording.foreground(false, FastRecording.rideRecording(tick, last + 1), true), last + 1)
                && !power.wanted(true, true, FastRecording.foreground(false, FastRecording.rideRecording(tick, last + 1), true), last + 1), "Stopped just after SHOWN_HOLD_MS");
        check(FastSpeedReads.SHOWN_HOLD_MS <= FastRecording.RIDE_TICK_MS, "The hold, not the tick, ends them");
    }

    /** Case 16: writes pause the reads as before, and no recorded sample comes from a read that crossed a write. */
    private static void writesPauseTheReadsAndNoSampleCrossesOne() {
        FastSpeedReads speed = new FastSpeedReads(); speed.reset(new int[] {14, 0});
        FastPowerReads power = new FastPowerReads(); power.reset(true);
        check(!speed.due(true, true, 1000) && speed.due(true, false, 1000), "A write in flight pauses the 0x71 read");
        check(!power.due(true, true, true, false, 1000) && power.due(true, true, false, false, 1000), "and the 0x72 read");
        check(!speed.send(true, true, 1000), "A queued read doesn't go once a write started");
        FastRecording r = new FastRecording();
        r.write(1000);
        check(!r.offerSpeed(20, 900, 1100) && !r.offerPower(50, 5, 1000, 1150), "Asked before or as the write started: not taken");
        check(r.crossed() == 2, "Counted as crossed");
        check(r.offerSpeed(20, 1001, 1100) && r.offerPower(50, 5, 1001, 1150), "Asked after it: taken");
        r.write(500);
        check(r.offerSpeed(21, 1400, 1500), "An older write time never moves the mark back");
    }

    /**
     * F05: a scooter still being checked (not showing) holds nothing but stays open; when the check's verdict comes mid-ride
     * and the reading shows, recording starts with the next confirmed samples, for each kind.
     */
    private static void verdictMidRideStartsRecording() {
        for (boolean isSpeed : new boolean[] {true, false}) {
            String kind = isSpeed ? "speed" : "power";
            FastRecording r = new FastRecording();
            for (long tick = 1000; tick <= 5000; tick += 1000) {
                r.keep(isSpeed, true, FastSpeedReads.Stop.NONE, false, false);
                check(!r.closed(isSpeed) && r.drain(tick).isEmpty(), kind + ": being checked, open and empty at " + tick);
            }
            // The verdict (VERIFIED) at 5.3 s: the layout refresh shows the reading; the next samples are offered.
            if (isSpeed) r.offerSpeed(30, 5500, 5580); else r.offerPower(50, 10, 5500, 5580);
            if (isSpeed) r.speedPush(30.5, 5900); else r.powerPush(50, 10, 5900);
            r.keep(isSpeed, true, FastSpeedReads.Stop.NONE, false, true);
            List<RideStore.Fast> out = r.drain(6000);
            check(out.size() == 1 && out.get(0).isSpeed() == isSpeed && out.get(0).landedMonoMs == 5580, kind + ": recorded from the verdict on: " + out.size());
            if (isSpeed) r.offerSpeed(31, 6500, 6580); else r.offerPower(50, 11, 6500, 6580);
            if (isSpeed) r.speedPush(31, 6900); else r.powerPush(50, 11, 6900);
            r.keep(isSpeed, true, FastSpeedReads.Stop.NONE, false, true);
            check(r.drain(7000).size() == 1, kind + ": and on");
        }
    }

    /** F05/F01: a strike mid-ride closes its kind, including the samples the striking push itself confirmed. */
    private static void strikeMidRideCloses() {
        for (boolean isSpeed : new boolean[] {true, false}) {
            String kind = isSpeed ? "speed" : "power";
            FastRecording r = new FastRecording();
            offerEach(r, 1000); confirm(r, 1400);
            r.keep(isSpeed, true, FastSpeedReads.Stop.NONE, false, true); r.keep(!isSpeed, true, FastSpeedReads.Stop.NONE, false, true);
            List<RideStore.Fast> written = r.drain(2000);
            check(written.size() == 2, kind + ": rows before the strike");
            // The next push confirms the samples, then strikes the watch in the same frame (BleController judges the recording
            // before the check). showing() still says true until the next fast tick: the strike itself closes it.
            offerEach(r, 2200); confirm(r, 2600);
            r.keep(isSpeed, true, FastSpeedReads.Stop.NONE, true, true); r.keep(!isSpeed, true, FastSpeedReads.Stop.NONE, false, true);
            List<RideStore.Fast> after = r.drain(3000);
            check(after.size() == 1 && after.get(0).isSpeed() != isSpeed, kind + ": the striking push's samples never leave; the other kind's do");
            check(r.closed(isSpeed) && !(isSpeed ? r.offerSpeed(20, 3200, 3300) : r.offerPower(50, 5, 3200, 3300)), kind + ": closed for the rest of the link");
            r.keep(isSpeed, true, FastSpeedReads.Stop.NONE, true, false);
            check(r.closed(isSpeed) && written.size() == 2, kind + ": stays closed; rows written stay");
        }
    }

    /** F05: a reconnect (a new link) takes both kinds again, whatever closed them; a reading not showing on it waits open. */
    private static void reconnectTakesAgain() {
        FastRecording r = new FastRecording();
        r.keep(true, true, FastSpeedReads.Stop.NONE, true, false); r.keep(false, true, FastSpeedReads.Stop.DISAGREES, false, true);
        check(r.closed(true) && r.closed(false), "Struck and stopped");
        r.clear();   // the gap tick
        check(r.closed(true) && r.closed(false), "A gap's clear keeps them closed on that link");
        r.open();    // the new link (fastLink)
        check(!r.closed(true) && !r.closed(false), "Open again");
        r.keep(true, true, FastSpeedReads.Stop.NONE, false, false); r.keep(false, true, FastSpeedReads.Stop.NONE, false, false);
        check(!r.closed(true) && !r.closed(false), "Being checked on the new link: still open");
        offerEach(r, 10_000); confirm(r, 10_400);
        r.keep(true, true, FastSpeedReads.Stop.NONE, false, true); r.keep(false, true, FastSpeedReads.Stop.NONE, false, true);
        check(r.drain(11_000).size() == 2, "Its verdict shows them: both recorded");
    }

    /** F03: within a cap interval the extreme sample is kept, so the ride's Max is riding mode's (40 -> 45 km/h 150 ms apart, and back). */
    private static void capKeepsTheExtreme() {
        FastRecording up = new FastRecording();
        check(up.offerSpeed(40, 1000, 1080) && up.offerSpeed(45, 1150, 1230), "Both taken");
        up.speedPush(45, 1500);
        List<RideStore.Fast> out = up.drain(2000);
        check(out.size() == 1 && out.get(0).speedKmh() == 45 && out.get(0).landedMonoMs == 1230 && out.get(0).askedMonoMs == 1150, "40 then 45: 45 kept, with its own clocks");
        FastRecording down = new FastRecording();
        down.offerSpeed(45, 1000, 1080); down.offerSpeed(40, 1150, 1230); down.speedPush(43, 1500);
        out = down.drain(2000);
        check(out.size() == 1 && out.get(0).speedKmh() == 45 && out.get(0).landedMonoMs == 1080 && down.thinned() == 1, "45 then 40: 45 kept");
        // The higher one contradicted, the lower one confirmed: the lower one is kept (never a dropped value).
        FastRecording split = new FastRecording();
        split.offerSpeed(40, 1000, 1080); split.offerSpeed(60, 1150, 1230); split.speedPush(41, 1300);
        out = split.drain(2000);
        check(out.size() == 1 && out.get(0).speedKmh() == 40 && split.dropped() == 1, "A contradicted higher one never replaces a confirmed lower one");
        // Judged by different pushes; the held one already written at a tick in between: the higher one follows it.
        FastRecording late = new FastRecording();
        late.offerSpeed(40, 1800, 1880); late.speedPush(40, 1950);
        check(late.drain(2000).size() == 1, "40 written at the tick");
        late.offerSpeed(45, 1950, 2030); late.speedPush(45, 2900);
        out = late.drain(3000);
        check(out.size() == 1 && out.get(0).speedKmh() == 45, "A higher one in the same interval after it was written still is (the ride's Max)");
        late.offerSpeed(44, 2950, 3060); late.speedPush(44, 3400);
        check(late.drain(4000).size() == 1, "A new interval 200 ms on takes its own");
        // The next interval starts 200 ms after the interval's first, not after the replacement.
        FastRecording span = new FastRecording();
        span.offerSpeed(40, 900, 1000); span.offerSpeed(45, 1050, 1150); span.offerSpeed(46, 1130, 1210); span.speedPush(46, 1500);
        out = span.drain(2000);
        check(out.size() == 2 && out.get(0).speedKmh() == 45 && out.get(1).speedKmh() == 46, "Interval [1000, 1200) keeps 45, the next starts at 1210: " + out.size());
        // Power: the larger |V x A|, regen included.
        FastRecording power = new FastRecording();
        power.offerPower(50, 10, 1000, 1080); power.offerPower(50, -30, 1150, 1230); power.offerPower(50, 20, 1180, 1260);
        power.powerPush(50, -25, 1500);
        out = power.drain(2000);
        check(out.size() == 1 && out.get(0).currentA() == -30, "Power: the largest |V x A| (a hard brake's regen) is kept: " + (out.isEmpty() ? null : out.get(0).currentA()));
    }

    /**
     * F03 on random sequences: every speed a push confirmed under riding mode's test (FastSpeedReads.window, by the next
     * push within the age limit) counts to riding mode's Max; the recording's Max over the same samples is never below it,
     * and the cap still holds (about 5 a second).
     */
    private static void capNeverBelowRidingModesMax() {
        java.util.Random rnd = new java.util.Random(209);
        for (int run = 0; run < 400; run++) {
            FastRecording r = new FastRecording();
            List<double[]> offers = new java.util.ArrayList<>();   // {kmh, ask, land}
            double ridingMax = Double.NEGATIVE_INFINITY, recordedMax = Double.NEGATIVE_INFINITY;
            long t = 1000, nextPush = 1000 + rnd.nextInt(1000), nextTick = 1000;
            double kmh = 20;
            List<RideStore.Fast> rows = new java.util.ArrayList<>();
            while (t < 30_000) {
                t += 40 + rnd.nextInt(260);
                kmh = Math.max(0, kmh + rnd.nextGaussian() * 3);
                if (t >= nextTick) { r.expire(t); rows.addAll(r.drain(t)); nextTick += 1000; }
                if (t >= nextPush) {
                    double push = Math.round(Math.max(0, kmh + rnd.nextGaussian() * 2) * 10) / 10.0;
                    for (java.util.Iterator<double[]> it = offers.iterator(); it.hasNext(); ) {
                        double[] o = it.next();
                        if (o[2] > t) continue;
                        it.remove();
                        double[] w = FastSpeedReads.window(o[0], (long) o[1], (long) o[2], t - FastSpeedReads.PUSH_LAG_MS, t);
                        if (t - o[2] <= FastRecording.SPEED_EXPIRE_MS && push >= w[0] && push <= w[1]) ridingMax = Math.max(ridingMax, o[0]);
                    }
                    r.speedPush(push, t);
                    nextPush = t + 700 + rnd.nextInt(700);
                    continue;
                }
                double shown = Math.round(Math.max(0, kmh + rnd.nextGaussian() * 2) * 10) / 10.0;
                long ask = t - 60 - rnd.nextInt(200);
                r.offerSpeed(shown, ask, t);   // riding mode shows (and may count) every one, whatever the recording takes
                offers.add(new double[] {shown, ask, t});
                if (offers.size() > FastRecording.PENDING_MAX) offers.remove(0);
            }
            rows.addAll(r.drain(t + 1000));
            for (RideStore.Fast f : rows) recordedMax = Math.max(recordedMax, f.speedKmh());
            check(recordedMax >= ridingMax, "run " + run + ": recorded Max " + recordedMax + " below riding mode's " + ridingMax);
            // The cap: intervals start at least 200 ms apart, so any second holds at most 5 starts plus one interval begun just
            // before it; a row after an already-written one of its interval is the only extra, and only when higher.
            for (int i = 0; i < rows.size(); i++) {
                int n = 0;
                for (int j = i; j < rows.size() && rows.get(j).landedMonoMs - rows.get(i).landedMonoMs < 1000; j++)
                    if (j == i || rows.get(j).landedMonoMs - rows.get(j - 1).landedMonoMs >= FastRecording.MIN_SPACING_MS || rows.get(j).speedKmh() <= rows.get(j - 1).speedKmh()) n++;
                check(n <= 6, "run " + run + ": " + n + " rows in a second");
            }
        }
    }

    /** F04: a push that comes after a sample's age limit drops it even when it agrees (2.5 s speed, 3.5 s power). */
    private static void latePushNeverConfirms() {
        FastRecording r = new FastRecording();
        r.offerSpeed(20, 100, 200); r.offerPower(50, 5, 100, 200);
        r.expire(1000); r.expire(2000);   // the ticks before the push: not yet expired
        r.speedPush(20, 200 + FastRecording.SPEED_EXPIRE_MS + 1); r.powerPush(50, 5, 200 + FastRecording.POWER_EXPIRE_MS + 1);
        check(r.drain(10_000).isEmpty() && r.expired() == 2 && r.confirmed() == 0, "A late agreeing push confirms nothing");
        FastRecording edge = new FastRecording();
        edge.offerSpeed(20, 100, 200); edge.offerPower(50, 5, 100, 200);
        edge.speedPush(20, 200 + FastRecording.SPEED_EXPIRE_MS); edge.powerPush(50, 5, 200 + FastRecording.POWER_EXPIRE_MS);
        check(edge.drain(5000).size() == 2, "At the limit itself it still does");
        // The review's case: a speed at 0.2 s, ticks at 1 s and 2 s, the next push at 2.7 s.
        FastRecording review = new FastRecording();
        review.offerSpeed(20, 150, 200); review.expire(1000); review.expire(2000); review.speedPush(20, 2701);
        check(review.drain(3000).isEmpty(), "0.2 s sample, push at 2.701 s: dropped");
    }

    /** F02 (case 16): a 0x72 read shared with the battery poll still goes during a write; its answer is never recorded. */
    private static void sharedReadSentDuringAWriteIsCrossed() {
        FastRecording r = new FastRecording();
        r.asked(true, 1000);   // pump(): the shared read sent with a write in flight
        check(!r.offerPower(50, 5, 1000, 1150) && r.crossed() == 1, "Its answer is crossed");
        r.asked(false, 2000);  // sent with no write in flight
        check(r.offerPower(50, 5, 2000, 2150), "One sent with no write is taken");
        r.write(2500);
        check(!r.offerPower(50, 5, 2000, 2600), "A write starting while it's out crosses it too (as before)");
    }

    /** The wiring the pure rules rely on (BleController and ScooterService can't run here). */
    private static void wiring() throws Exception {
        String ble = new String(Files.readAllBytes(new File("src/com/jjricks/volt/BleController.java").toPath()), StandardCharsets.UTF_8);
        String svc = new String(Files.readAllBytes(new File("src/com/jjricks/volt/ScooterService.java").toPath()), StandardCharsets.UTF_8);
        check(ble.contains("private boolean fastSpeedForeground(){return FastRecording.foreground(visible,fastRideRecording(),fastReads.showing());}")
                && ble.contains("private boolean fastPowerForeground(){return FastRecording.foreground(visible,fastRideRecording(),fastPower.showing());}"), "case 15: the foreground rule");
        check(ble.contains("boolean wanted=fastReads.wanted(fastEnabled(),ready,fastSpeedForeground(),t),powerWanted=fastPower.wanted(fastEnabled(),ready,fastPowerForeground(),t);"),
                "case 15: the loop takes it");
        check(ble.contains("fastReads.send(fastReads.wanted(fastEnabled(),fastReady(),fastSpeedForeground(),now()),fastWriteBusy(),now())")
                && ble.contains("!fastPower.wanted(fastEnabled(),fastReady(),fastPowerForeground(),now())"), "case 15: and the radio's recheck of a queued read");
        check(ble.contains("private boolean fastRideRecording(){return FastRecording.rideRecording(fastRideTickMs,now());}")
                && ble.contains("public void fastRecordingEnded(){fastRideTickMs=-1;fastRecording.clear();}"), "the ride flag, never BleController.recording");
        check(ble.contains("if(fastRideRecording()&&!fastWriteBusy()&&shownKmh!=null&&fastReads.sampleMs()!=shownBefore)fastRecording.offerSpeed(")
                && ble.contains("if(fastRideRecording()&&!fastWriteBusy()&&fastPower.sampleMs()>=0&&fastPower.sampleMs()!=powerShownBefore)fastRecording.offerPower("),
                "case 16: offers only while a ride records and no write is in flight");
        check(ble.contains("fastRecording.write(now());\n        mutation=new Mutation(") && ble.contains("if(cmd==0x7a){pinReadPending=true;fastRecording.write(now());"), "case 16: every write's start");
        check(ble.contains("FastVerify.Link c=fastCheck;\n        fastRecording.keep(true,on,fastReads.stop(),c!=null&&c.stopped(true),fastReads.showing());fastRecording.keep(false,on,fastPower.stop(),c!=null&&c.stopped(false),fastPower.showing());\n        fastRecording.expire(now());\n        return fastRecording.drain(mono);"),
                "case 2, F01, F05: each tick keeps or closes each kind, reading the check's strike directly, before expire and drain");
        String verify = new String(Files.readAllBytes(new File("src/com/jjricks/volt/FastVerify.java").toPath()), StandardCharsets.UTF_8);
        check(verify.contains("boolean stopped(boolean isSpeed) { return isSpeed ? speedStopped : powerStopped; }")
                && verify.contains("boolean speedShown() { return record.speed.verified() && !speedStopped; }"), "F01: the strike keep() reads is the one that hides the reading");
        check(ble.contains("long asked=now();fastRecording.asked(fastWriteBusy(),asked);fastPower.asked(asked,fastPowerShared);"), "F02: a shared 0x72 sent during a write is crossed");
        check(ble.contains("if(fastReads.supported()&&fastReads.showing()&&fastReads.stop()==FastSpeedReads.Stop.NONE){fastReads.shown(t);any=true;}")
                && ble.contains("if(fastPower.supported()&&fastPower.showing()&&fastPower.stop()==FastSpeedReads.Stop.NONE){fastPower.shown(t);any=true;}"),
                "Q1: background reads only for a reading showing; the check stays riding-mode-only");
        check(ble.contains("public List<RideStore.Fast> fastRecordingDrain(long mono){\n        if(simulating())return Collections.emptyList();")
                && ble.contains("public void fastRecordingTick(){\n        if(simulating())return;"), "case 17: nothing while simulating");
        check(ble.contains("fastReads.pushed(kmh,now());fastRecording.speedPush(kmh,now());") && ble.contains("fastSummary(true);}\n                // The push judges the power samples a recording holds (FastRecording).\n                fastRecording.powerPush(p.volts,p.amps,now());"), "every push judges");
        // A scooter switch can't happen while a ride records (ScooterService.scooterChangeUnavailable), and it ends the link
        // first: the next link's fastLink() opens the recording afresh.
        check(ble.contains("fastGeneration=generation;fastRecording.open();"), "a new link opens afresh");
        check(svc.contains("rideStartMono);ble.fastRecordingClear();") || svc.contains("TimeZone.getDefault().getID());ble.fastRecordingClear();"), "ride start clears");
        check(svc.indexOf("ble.fastRecordingEnded();") >= 0 && svc.indexOf("ble.fastRecordingEnded();") < svc.indexOf("stopped=rides.stop("), "the stop ends it before STOP is written");
        check(svc.contains("ble.fastRecordingClear();\n                                    if (!gapMarked)"), "a gap or heartbeat tick clears");
        check(svc.contains("rides.sample(wall, mono, values, ble.fastRecordingDrain(mono));\n") && svc.contains("ble.fastRecordingTick();"), "the tick drains into the frame");
    }
}
