package com.jjricks.volt;

import java.util.List;

/** FastRecording (2.0.9): which fast samples a recording keeps. Spec cases 2-4 (the pure side), the rate cap and every clear. */
public final class FastRecordingTest {
    private static int checks;
    private static void check(boolean ok, String why) { checks++; if (!ok) throw new AssertionError(why); }

    public static void main(String[] args) {
        confirmedSpeedIsDrainedOnce();
        disagreeingPushDropsButAWindowedLaunchIsKept();   // case 4
        stalledPushesExpire();                            // case 3
        powerAgreesOrDrops();
        rateCapAndPendingBound();
        clearsAndCloses();                                // case 2, the pure side
        currentSignMatchesTelemetry();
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
}
