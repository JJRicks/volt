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
        int taken = 0;
        for (long t = 0; t < 1000; t += 50) if (r.offerSpeed(20, t, 1000 + t)) taken++;
        check(taken == 5, "At most 5 a second (one per 200 ms): " + taken);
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
                r.keep(isSpeed, true, stop, true);
                boolean closes = stop != FastSpeedReads.Stop.NONE;
                check(r.closed(isSpeed) == closes && !r.closed(!isSpeed), kind + " " + stop + ": closes only on a stop");
                check(r.waiting(isSpeed) == (closes ? 0 : 1) && r.waiting(!isSpeed) == 1, kind + " " + stop + ": its waiting samples dropped");
                check(written.size() == 2, "Rows already written stay");
            }
            // A watch strike, or a demotion to FAILED on a later link: the reading stops showing.
            FastRecording strike = confirmedOfEach();
            offerEach(strike, 3000);
            strike.keep(isSpeed, true, FastSpeedReads.Stop.NONE, false);
            check(strike.closed(isSpeed) && strike.waiting(isSpeed) == 0 && strike.drain(5000).size() == 1, kind + ": a strike drops its kind's confirmed and waiting samples, not the other's");
            check(!(isSpeed ? strike.offerSpeed(20, 6000, 6100) : strike.offerPower(50, 5, 6000, 6100)), kind + ": nothing more for the rest of the link");
            strike.open(); strike.keep(isSpeed, true, FastSpeedReads.Stop.NONE, false);
            check(strike.closed(isSpeed), kind + ": a demoted scooter (never showing) records nothing on the next link either");
            // The switch turned off.
            FastRecording off = confirmedOfEach();
            off.keep(isSpeed, false, FastSpeedReads.Stop.NONE, true);
            check(off.closed(isSpeed) && !off.closed(!isSpeed), kind + ": the switch off closes it");
        }
        FastRecording off = new FastRecording();
        off.keep(true, false, FastSpeedReads.Stop.NONE, true); off.keep(false, false, FastSpeedReads.Stop.NONE, true);
        check(off.closed(true) && off.closed(false), "The switch off closes both (BleController keeps both each tick)");
    }
    private static FastRecording confirmedOfEach() {
        FastRecording r = new FastRecording();
        r.offerSpeed(20, 1000, 1100); r.offerPower(50, 5, 1000, 1100);
        r.speedPush(20, 1400); r.powerPush(50, 5, 1400);
        return r;
    }
    private static void offerEach(FastRecording r, long t) { r.offerSpeed(20, t, t + 100); r.offerPower(50, 5, t, t + 100); }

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
        FastRecording checked = new FastRecording(); checked.keep(true, true, FastSpeedReads.Stop.NONE, checking.showing());
        check(!checked.offerSpeed(20, tick, tick + 80), "Being checked: nothing recorded even with riding mode open");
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
        check(ble.contains("fastRecording.keep(true,on,fastReads.stop(),fastReads.showing());fastRecording.keep(false,on,fastPower.stop(),fastPower.showing());"), "case 2: each tick keeps or closes each kind");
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
