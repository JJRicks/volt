package com.jjricks.volt;

import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.Random;

/**
 * Faster readings in ride recordings (2.0.9), spec section 6: synthetic rides replayed through FastSpeedReads and
 * FastRecording the way BleController and ScooterService drive them (2.0.8's ride simulator, research r5-sim: launches,
 * cruising and hard brakes; pushes every 0.9-1.3 s that lag the truth by up to 200 ms; 0x71 reads every PERIOD_MS that land
 * 100-450 ms after they're asked, with the scooter reading its speed at one of three timings; lost answers and write
 * pauses). Every recorded speed must lie in its own band (never a wrap off), and the recorded Max never above the true
 * maximum + 0.1. CI runs 100 rides per timing model; `java ... FastRecordingReplayTest 1000` runs the full 1000.
 */
public final class FastRecordingReplayTest {
    /** A: the scooter reads 10-60 ms before the answer lands; B: anywhere in the round trip; C: 20-80 ms after the ask. */
    private static final String[] MODELS = {"A", "B", "C"};

    public static void main(String[] args) {
        int rides = args.length > 0 ? Integer.parseInt(args[0]) : 100;
        long recorded = 0;
        for (String model : MODELS) {
            Result r = run(model, rides);
            System.out.printf("FastRecordingReplayTest model %s: offered %d confirmed %d dropped %d expired %d crossed %d%n", model, r.offered, r.confirmed, r.dropped, r.expired, r.crossed);
            System.out.printf("FastRecordingReplayTest model %s: %d rides, %d answers, %d recorded, off>6 %d, a band off %d, Max over truth+0.1 %d (worst %+.2f), stops %d%n",
                    model, rides, r.answers, r.recorded, r.off6, r.bandOff, r.maxOver, r.worstOver, r.stops);
            if (r.bandOff != 0) throw new AssertionError("Model " + model + ": " + r.bandOff + " recorded speeds a band off");
            if (r.maxOver != 0) throw new AssertionError("Model " + model + ": recorded Max above the true max + 0.1 on " + r.maxOver + " rides (worst " + r.worstOver + ")");
            if (r.recorded < rides * 5L) throw new AssertionError("Model " + model + ": too few recorded (" + r.recorded + "), the replay isn't recording");
            recorded += r.recorded;
        }
        System.out.println("FastRecordingReplayTest: " + recorded + " recorded speeds checked");
    }

    static final class Result { long answers, offered, confirmed, dropped, expired, crossed, recorded, off6, bandOff, maxOver, stops; double worstOver; }

    private static double[][] seg;
    private static double truth(long t) {
        double v = 0;
        for (int i = 0; i + 1 < seg.length; i++) {
            long a = (long) seg[i][0], b = (long) seg[i + 1][0];
            if (t <= a) break;
            v += seg[i][1] * (Math.min(t, b) - a) / 1000.0;
        }
        return Math.max(0, v);
    }
    /** Laps of launch (15-25 km/h/s) to 30-60 km/h, a cruise, a brake (20-35 km/h/s) to 5-15 or a stop. */
    private static double[][] segments(Random rnd, int laps) {
        java.util.ArrayList<double[]> out = new java.util.ArrayList<>();
        double kmh = 0; long t = 1000;
        out.add(new double[] {0, 0});
        for (int i = 0; i < laps; i++) {
            double rise = 15 + rnd.nextDouble() * 10, top = Math.max(kmh + 8, 30 + rnd.nextInt(31));
            out.add(new double[] {t, rise}); t += (long) ((top - kmh) / rise * 1000); kmh = top;
            out.add(new double[] {t, 0}); t += 1000 + rnd.nextInt(1500);
            double fall = 20 + rnd.nextDouble() * 15, low = i < laps - 1 ? 5 + rnd.nextInt(11) : 0;
            out.add(new double[] {t, -fall}); t += (long) ((kmh - low) / fall * 1000); kmh = low;
            out.add(new double[] {t, 0}); t += 300 + rnd.nextInt(1000);
        }
        out.add(new double[] {t, 0});
        return out.toArray(new double[0][]);
    }
    private static byte[] answer(int tenths) { byte[] p = new byte[14]; p[0] = (byte) tenths; p[1] = 0x2a; p[9] = 0x3f; return p; }

    static Result run(String model, int rides) {
        Result res = new Result();
        for (int seed = 1; seed <= rides; seed++) {
            Random rnd = new Random(seed * 1_000_003L + model.hashCode());
            seg = segments(rnd, 3);
            long end = (long) seg[seg.length - 1][0] + 1000;
            FastSpeedReads reads = new FastSpeedReads(); reads.reset(new int[] {14, 0});
            FastRecording rec = new FastRecording();
            long nextPush = 200 + rnd.nextInt(800), nextAsk = 0, land = -1, readAt = -1, askAt = -1, pauseUntil = -1, nextTick = 1000;
            boolean lost = false;
            double topTruth = 0, topRecorded = 0;
            Map<Long, Long> readOf = new HashMap<>();
            for (long t = 0; t <= end; t += 10) {
                reads.shown(t);
                topTruth = Math.max(topTruth, truth(t));
                if (t >= nextPush) {
                    long lag = rnd.nextInt(201);
                    double kmh = Math.round(truth(t - lag) * 10) / 10.0;
                    reads.pushed(kmh, t); rec.speedPush(kmh, t);   // BleController.fastFrame: the push, then the recording
                    topRecorded = Math.max(topRecorded, kmh);      // pushes are frames' readings: they count to Max too
                    nextPush = t + 900 + rnd.nextInt(401);
                }
                if (land >= 0 && t >= land) {
                    land = -1;
                    if (!lost) {
                        long before = reads.sampleMs();
                        reads.answered(0, answer((int) Math.round(truth(readAt) * 10) & 255), t);
                        res.answers++;
                        Double shown = reads.sampleKmh();
                        if (shown != null && reads.sampleMs() != before && t >= pauseUntil) {
                            if (rec.offerSpeed(shown, reads.answerAskedMs(), reads.sampleMs())) res.offered++;
                            readOf.put(reads.sampleMs(), readAt);
                        }
                    }
                    nextAsk = Math.max(t, askAt + FastSpeedReads.PERIOD_MS);
                }
                if (reads.expire(t)) { land = -1; nextAsk = t; }
                if (pauseUntil < t && rnd.nextDouble() < 0.0005) { pauseUntil = t + 500 + rnd.nextInt(2500); rec.write(t); }
                boolean writeBusy = t < pauseUntil;
                if (land < 0 && !reads.outstanding() && t >= nextAsk && reads.due(reads.wanted(true, true, true, t), writeBusy, t)) {
                    reads.asked(t); askAt = t;
                    long lat = 100 + rnd.nextInt(351);
                    land = t + lat;
                    lost = rnd.nextDouble() < 0.02;
                    if (model.equals("A")) readAt = land - 10 - rnd.nextInt(51);
                    else if (model.equals("B")) readAt = t + 20 + (long) (rnd.nextDouble() * (lat - 30));
                    else readAt = t + 20 + rnd.nextInt(61);
                }
                if (t >= nextTick) {   // ScooterService's 1 s ride tick
                    rec.keep(true, true, reads.stop(), false, reads.showing());
                    rec.expire(t);
                    List<RideStore.Fast> out = rec.drain(t);
                    for (RideStore.Fast f : out) {
                        res.recorded++;
                        double real = truth(readOf.getOrDefault(f.landedMonoMs, f.landedMonoMs));
                        double off = Math.abs(f.speedKmh() - real);
                        if (off > 6) res.off6++;
                        if (off >= FastSpeedReads.WRAP_KMH / 2) res.bandOff++;
                        topRecorded = Math.max(topRecorded, f.speedKmh());
                    }
                    nextTick += 1000;
                }
            }
            double over = topRecorded - topTruth;
            if (over > 0.1) { res.maxOver++; res.worstOver = Math.max(res.worstOver, over); }
            if (reads.stop() != FastSpeedReads.Stop.NONE) res.stops++;
            res.confirmed += rec.confirmed(); res.dropped += rec.dropped(); res.expired += rec.expired(); res.crossed += rec.crossed();
        }
        return res;
    }
}
