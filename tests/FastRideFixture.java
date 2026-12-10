package com.jjricks.volt;

import java.io.File;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;

/**
 * tests/fixtures/fast-ride: a synthetic 2.0.9 ride journal with FAST rows (RideStore.FAST_ROW), for the replay kit
 * (tools/ios/replay-compare.sh rides) and RideStoreFastTest. Two minutes at 1 Hz with a launch, a top-speed run, a brake
 * and a stop; FAST speed at about 2.5/s and voltage/current pairs at about 2.5/s, as FastRecording confirms them; one
 * link gap. Regenerate with `java -cp <classes> com.jjricks.volt.FastRideFixture tests/fixtures/fast-ride`.
 */
public final class FastRideFixture {
    static final String ID = "f2090000-fa57-4000-8000-000000000209";
    static final long WALL = 1791806400000L, MONO = 3_600_000L;

    public static void main(String[] args) throws Exception {
        File out = new File(args[0]); out.mkdirs();
        File written = write(java.nio.file.Files.createTempDirectory("fast-ride-fixture-").toFile());
        java.nio.file.Files.copy(written.toPath(), new File(out, ID + ".csv").toPath(), java.nio.file.StandardCopyOption.REPLACE_EXISTING);
    }

    /** Records the ride into dir and returns its journal, renamed to ID. */
    static File write(File dir) throws Exception {
        RideStore store = new RideStore(dir);
        store.setCurrentDirection(RideStore.CurrentDirection.POSITIVE_IS_DRAW);
        String id = store.start("synthetic-scooter", "Synthetic fast ride", WALL, MONO, "UTC");
        double odo = 120.0;
        for (int k = 1; k <= 120; k++) {
            long mono = MONO + k * 1000L;
            if (k == 70) { store.markGap(WALL + k * 1000L - 500, mono - 500, "Bluetooth link lost"); continue; }
            double kmh = truth(k * 1000.0 - 450), amps = current(k * 1000.0 - 450);
            odo += kmh / 3600.0;
            Map<String, RideStore.Sample> m = RideStoreFastTest.frame(mono, 450, Math.round(kmh * 10) / 10.0, 50.0 - amps * 0.05, Math.round(amps * 10) / 10.0, Math.round(odo * 1000) / 1000.0);
            List<RideStore.Fast> fast = new ArrayList<>();
            if (k > 1 && k != 71) {
                for (int i = 0; i < 3; i++) {
                    double at = k * 1000.0 - 1000 + 120 + i * 330;
                    if ((k + i) % 5 == 4) continue;  // about 2.5 a second each
                    fast.add(RideStore.Fast.speed(Math.round(truth(at) * 10) / 10.0, MONO + (long) at, MONO + (long) at - 110));
                    double a = Math.round(current(at + 160) * 10) / 10.0;
                    fast.add(RideStore.Fast.power(Math.round((50.0 - a * 0.05) * 10) / 10.0, a, MONO + (long) at + 160, MONO + (long) at + 30));
                }
            }
            store.sample(WALL + k * 1000L, mono, m, fast);
        }
        store.stop(WALL + 120_600, MONO + 120_600);
        File journal = new File(dir, id + ".csv"), named = new File(dir, ID + ".csv");
        if (!journal.renameTo(named)) throw new java.io.IOException("rename");
        return named;
    }
    /** The scooter's true speed (km/h) at t ms: a launch to 32, a top-speed run peaking at 41.3 between two frames, a hard brake, a stop, a ride on. */
    static double truth(double t) {
        double s = t / 1000;
        if (s < 8) return Math.max(0, s * 4);
        if (s < 30) return 32;
        if (s < 36) return 32 + (s - 30) * 1.55;
        if (s < 50) return 41.3 - (s - 36) * 0.6;
        if (s < 54) return Math.max(0, 33 - (s - 50) * 8.25);
        if (s < 60) return 0;
        return Math.min(28, (s - 60) * 3.5);
    }
    /** Battery current (A): high on launches, negative while braking. */
    static double current(double t) {
        double s = t / 1000;
        if (s < 8) return 18 + s * 1.5;
        if (s >= 30 && s < 36) return 24;
        if (s >= 50 && s < 54) return -9;
        if (s >= 54 && s < 60) return 0.4;
        if (s >= 60 && s < 68) return 22;
        return 7;
    }
}
