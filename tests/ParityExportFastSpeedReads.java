package com.jjricks.volt;

import java.util.ArrayList;
import java.util.HashSet;
import java.util.List;
import java.util.Random;
import java.util.Set;

/**
 * The iPhone parity kit's golden cases for Faster live readings (ios/Parity/fast-speed-reads-v1.json; ios/README.md,
 * "Parity kit"), from Android's FastSpeedReads as it is:
 *
 * - "unwrap": FastSpeedReads.unwrap, reachKmh and window over a grid of wire bytes, reference speeds and times.
 * - "rides": FastSpeedReadsTest's seeded rides (java.util.Random, the same seeds; three read-time models, each plain,
 *   with a 2 s gap in the reads and with a reconnect): each ride's answers shown, answers, top speed shown, Max's agreed
 *   share, the stop and the sum of every shown speed in tenths, so the iPhone's replay must match answer for answer.
 * - "junk": FastSpeedReadsTest's random bytes on a stop-and-go ride (seed 7): every answer's result and the stop.
 *
 * Synthetic rides only; the owner's capture isn't used.
 */
final class ParityExportFastSpeedReads {
    private ParityExportFastSpeedReads() {}
    private static final int[] LAYOUT = {14, 0};

    static String build() {
        ParityExport.Json out = new ParityExport.Json();
        out.open('{');
        out.key("format").str("volt-parity").key("version").num(ParityExport.VERSION).key("generator").str("tests/ParityExportFastSpeedReads.java")
                .key("covers").str("FastSpeedReads (unwrap, reachKmh, window, answered, pushed, top, stop)");
        unwrap(out);
        rides(out);
        junk(out);
        out.close('}');
        return out.toString();
    }

    private static void unwrap(ParityExport.Json out) {
        out.key("unwrap").open('[');
        for (int wire = 0; wire < 256; wire += 23) {
            for (int ref = 0; ref <= 700; ref += 70) {
                for (long since : new long[]{0, 300, 450, 900, 1700}) {
                    double w = wire / 10.0, r = ref / 10.0;
                    Double got = FastSpeedReads.unwrap(w, r, since);
                    double[] win = FastSpeedReads.window(r, 0, since / 3, since / 2, since);
                    out.open('[').num(wire).num(ref).num(since);
                    if (got == null) out.nul(); else out.dbl(got);
                    out.dbl(FastSpeedReads.reachKmh(since, true)).dbl(win[0]).dbl(win[1]).dbl(FastSpeedReads.nearest(w, r));
                    out.close(']');
                }
            }
        }
        out.close(']');
    }

    private static void rides(ParityExport.Json out) {
        out.key("rides").open('[');
        for (char model : new char[]{'A', 'B', 'C'}) {
            for (long seed = 1; seed <= 60; seed++) {
                double[][] segments = segments(new Random(seed));
                long[][] variants = {{-1, -1, -1}, {2500, 4500, -1}, {-1, -1, 4000}};
                for (int v = 0; v < variants.length; v++) {
                    Object[] ride = ride(segments, seed, variants[v][0], variants[v][1], variants[v][2], model);
                    out.open('[').str(String.valueOf(model)).num(seed).num(v);
                    for (int i = 0; i < 4; i++) out.num((Long) ride[i]);
                    out.str((String) ride[4]);
                    out.close(']');
                }
            }
        }
        out.close(']');
    }

    private static void junk(ParityExport.Json out) {
        FastSpeedReads junk = new FastSpeedReads();
        junk.reset(LAYOUT); junk.shown(0); junk.pushed(3.0, 0);
        Random rnd = new Random(7);
        long time = 0;
        out.key("junk").open('[');
        for (int i = 0; i < 60 && junk.stop() == FastSpeedReads.Stop.NONE; i++) {
            time += 1000;
            junk.pushed(i % 20 < 8 ? 0.0 : 20.0, time);
            for (int k = 0; k < 3; k++) {
                int b = rnd.nextInt(256);
                junk.asked(time + 10 + 300 * k);
                Double got = junk.answered(0, FastSpeedReadsTest.answer(b, false), time + 150 + 300 * k);
                out.open('[').num(b);
                if (got == null) out.nul(); else out.dbl(got);
                out.str(junk.stop().name());
                Double moving = junk.movingKmh();
                if (moving == null) out.nul(); else out.dbl(moving);
                out.close(']');
            }
        }
        out.close(']');
    }

    /** FastSpeedReadsTest.truth. */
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

    /** FastSpeedReadsTest.segments. */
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
     * FastSpeedReadsTest.ride, event for event: {answers shown, answers, the sum of shown speeds in tenths, Max's agreed
     * share in tenths (-1: none), the stop's name}.
     */
    private static Object[] ride(double[][] segments, long seed, long gapFrom, long gapTo, long reconnectAt, char model) {
        Random rnd = new Random(seed * 7919);
        long endMs = (long) segments[segments.length - 1][0];
        FastSpeedReads r = new FastSpeedReads();
        r.reset(LAYOUT);
        r.top(0);
        long nextPush = 200 + rnd.nextInt(800), nextAsk = 0, land = -1, readAt = -1, askAt = -1, linkFrom = 0;
        long used = 0, answers = 0, shownTenths = 0;
        for (long t = 0; t <= endMs; t += 10) {
            if (reconnectAt >= 0 && t == reconnectAt) { r.reset(LAYOUT); r.top(0); land = -1; linkFrom = t + 2000; nextAsk = linkFrom; nextPush = linkFrom + rnd.nextInt(1000); }
            r.shown(t);
            if (t >= linkFrom && t >= nextPush) {
                r.pushed(Math.round(truth(segments, t - rnd.nextInt(201)) * 10) / 10.0, t);
                nextPush = t + 900 + rnd.nextInt(401);
            }
            if (land >= 0 && t >= land) {
                double real = truth(segments, readAt);
                Double got = r.answered(0, FastSpeedReadsTest.answer((int) Math.round(real * 10) & 255, false), t);
                answers++;
                if (got != null) { used++; shownTenths += Math.round(got * 10); }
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
        Double agreed = r.top(0);
        return new Object[]{used, answers, shownTenths, agreed == null ? -1L : Math.round(agreed * 10), r.stop().name()};
    }
}
