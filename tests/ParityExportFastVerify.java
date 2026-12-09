package com.jjricks.volt;

import java.util.Random;

/**
 * The iPhone parity kit's golden cases for Faster live readings' power reads and automatic check
 * (ios/Parity/fast-verify-v1.json; ios/README.md, "Parity kit"), from Android's FastPowerReads and FastVerify as they are:
 *
 * - "records": FastVerify.Record.decode of stored strings (good, forged, unreadable) at three app versions, re-encoded,
 *   with the activity line.
 * - "speedVerdicts" / "powerVerdicts": FastVerify.speed and FastVerify.power over grids of answers and reports.
 * - "speedRides": FastVerifyTest.rideSpeed (the check-mode read loop through FastSpeedReads) with a good byte, a constant
 *   byte, whole km/h, a counter and a late byte, with and without the reads' stops forwarded: the stored record after the
 *   ride and whether anything showed before VERIFIED.
 * - "powerRides": FastVerifyTest.ridePower with a good 0x72, swapped fields, a zero current and a current in tenths.
 * - "brakes": FastVerifyTest.oneBrake at three braking rates and four phases, fresh and VERIFIED.
 * - "powerReads": FastPowerReadsTest's seeded rides (java.util.Random, the same seeds): reads used, asked, asked before a
 *   push, the stop and the sum of the accepted watts.
 * - "agrees" / "decode": FastPowerReads.agrees over a grid, and decode of a few payloads with each sign state.
 *
 * Synthetic rides only; the owner's captures aren't used.
 */
final class ParityExportFastVerify {
    private ParityExportFastVerify() {}

    static String build() {
        ParityExport.Json out = new ParityExport.Json();
        out.open('{');
        out.key("format").str("volt-parity").key("version").num(ParityExport.VERSION).key("generator").str("tests/ParityExportFastVerify.java")
                .key("covers").str("FastVerify (Record, speed, power, Link via FastVerifyTest's rides), FastPowerReads (answered, pushed, agrees, decode)");
        records(out);
        verdicts(out);
        speedRides(out);
        powerRides(out);
        brakes(out);
        powerReads(out);
        agrees(out);
        out.close('}');
        return out.toString();
    }

    private static void records(ParityExport.Json out) {
        String[] stored = {null, "", "x", "v=68", "v=68;s=a;p=0", "v=68;s=2;;p=0", "s=2;p=2", "v=68;s=99;p=-4", "v=68;s=2;p=1;",
                "v=68;s=1;sn=5;sh=900;sw=900;sk=0;p=0;pn=0;ph=0;pw=0;pk=0", "v=68;s=1;sn=23;sh=7;sw=22;sk=0;sl=44;p=7;pn=0;ph=0;pw=0;pk=0",
                "v=68;s=2;sn=60;sh=60;sw=60;sk=5;sl=1073741823;p=2;pn=60;ph=60;pw=59;pk=1", "v=68;s=6;sn=60;sh=60;sw=1;sk=0;sl=0;p=3;pn=60;ph=60;pw=1;pk=0",
                "v=68;s=8;p=9", "v=68;s=+2;sn=-5;p=1", "v=68;s=2;sn=3000000000;p=0", "v=2147483648;s=2;p=2", "v=68;s=2;s=3;p=0", "=1;v=68;s=2;p=0"};
        out.key("records").open('[');
        for (String s : stored) {
            for (long version : new long[]{67, 68, 69}) {
                FastVerify.Record r = FastVerify.Record.decode(s, version);
                out.open('[');
                if (s == null) out.nul(); else out.str(s);
                out.num(version).str(r.encode()).str(r.summary());
                out.close(']');
            }
        }
        out.close(']');
    }

    private static void verdicts(ParityExport.Json out) {
        double[] answers = {Double.NaN, 9, 20, 22.9, 23.1, 30, 33.5};
        double[] reports = {Double.NaN, 9.9, 10, 14, 18.1, 22, 30.5};
        out.key("speedVerdicts").open('[');
        for (double a : answers) for (double b : reports) for (double f : reports) for (double t : reports) {
            FastVerify.Verdict v = FastVerify.speed(a, b, f, t);
            out.open('[').dbl(a).dbl(b).dbl(f).dbl(t).bool(v.counted).bool(v.high).bool(v.close).close(']');
        }
        out.close(']');
        double[] volts = {59.4, 59.9, 60.4, 60.95, 61.0};
        double[] amps = {-6, 0, 4.9, 5, 20, 42.9, 43.1};
        out.key("powerVerdicts").open('[');
        for (double v : volts) for (double a : amps) for (double fa : new double[]{-6, 0, 4.9, 10}) for (double ta : new double[]{0, 5, 40}) {
            FastVerify.Verdict p = FastVerify.power(v, a, 60.4, fa, 59.9, ta);
            out.open('[').dbl(v).dbl(a).dbl(fa).dbl(ta).bool(p.counted).bool(p.high).bool(p.close).close(']');
        }
        out.close(']');
    }

    private static FastVerifyTest.Wire speedWire(String name) {
        switch (name) {
            case "good": return FastVerifyTest.GOOD;
            case "battery87": return t -> FastVerifyTest.answer(87);
            case "whole": return t -> FastVerifyTest.answer((int) Math.round(FastVerifyTest.truth(t)) & 255);
            case "counter": return t -> FastVerifyTest.answer((int) ((t / 300) * 37 & 255));
            default: return t -> FastVerifyTest.answer(FastVerifyTest.tenths(FastVerifyTest.truth(Math.max(0, t - 2500))) & 255);
        }
    }

    private static void speedRides(ParityExport.Json out) {
        out.key("speedRides").open('[');
        boolean before = FastVerifyTest.forwardStops;
        try {
            for (String name : new String[]{"good", "battery87", "whole", "counter", "late"}) {
                for (boolean forward : new boolean[]{true, false}) {
                    for (long ms : new long[]{12_000, 60_000, 200_000}) {
                        FastVerifyTest.forwardStops = forward;
                        FastVerify.Link link = new FastVerify.Link(FastVerify.Record.fresh(68));
                        FastSpeedReads r = FastVerifyTest.reads();
                        boolean[] early = {false};
                        FastVerifyTest.rideSpeed(link, r, speedWire(name), 0, ms, early);
                        out.open('[').str(name).bool(forward).num(ms).str(link.record.encode()).bool(early[0]).bool(link.speedShown()).close(']');
                    }
                }
            }
        } finally { FastVerifyTest.forwardStops = before; }
        out.close(']');
    }

    private static void powerRides(ParityExport.Json out) {
        out.key("powerRides").open('[');
        for (String name : new String[]{"good", "swapped", "zero", "tenth"}) {
            for (long ms : new long[]{20_000, 120_000}) {
                FastVerifyTest.Battery wire;
                switch (name) {
                    case "good": wire = t -> FastVerifyTest.battery(FastVerifyTest.volts(t), FastVerifyTest.amps(t)); break;
                    case "swapped": wire = t -> {
                        byte[] p = FastVerifyTest.battery(FastVerifyTest.volts(t), FastVerifyTest.amps(t)); byte[] q = p.clone();
                        System.arraycopy(p, 2, q, 6, 4); System.arraycopy(p, 6, q, 2, 4); return q;
                    }; break;
                    case "zero": wire = t -> FastVerifyTest.battery(FastVerifyTest.volts(t), 0); break;
                    default: wire = t -> FastVerifyTest.battery(FastVerifyTest.volts(t), FastVerifyTest.amps(t) / 10);
                }
                FastVerify.Record r = FastVerifyTest.ridePower(new FastVerify.Link(FastVerify.Record.fresh(68)), wire, 0, ms);
                out.open('[').str(name).num(ms).str(r.encode()).close(']');
            }
        }
        out.close(']');
    }

    private static void brakes(ParityExport.Json out) {
        out.key("brakes").open('[');
        for (double rate : new double[]{20, 30, 40}) {
            for (long phase : new long[]{0, 350, 700, 1050}) {
                FastVerify.Link fresh = FastVerifyTest.oneBrake(FastVerify.Record.fresh(68), rate, phase);
                FastVerify.Record ok = FastVerify.Record.fresh(68);
                ok.speed.state = FastVerify.State.VERIFIED; ok.speed.samples = 60; ok.speed.high = 60; ok.speed.close = 60;
                FastVerify.Link watched = FastVerifyTest.oneBrake(ok, rate, phase);
                out.open('[').dbl(rate).num(phase).str(fresh.record.encode()).str(watched.record.encode()).bool(watched.speedShown()).close(']');
            }
        }
        out.close(']');
    }

    /** FastPowerReadsTest.rides, one seed per row: used, asked, asked before a push, the stop and the accepted watts' sum. */
    private static void powerReads(ParityExport.Json out) {
        out.key("powerReads").open('[');
        for (int seed = 1; seed <= 25; seed++) {
            Random rnd = new Random(seed);
            FastPowerReads r = new FastPowerReads(); r.reset(true); r.shown(0);
            double amps = 0, target = 0;
            double[] trace = new double[70_001];
            for (int t = 0; t < trace.length; t++) {
                if (t % 800 == 0) target = rnd.nextDouble() < 0.2 ? -10 + rnd.nextDouble() * 6 : rnd.nextDouble() * 58;
                double step = 0.06;
                amps += Math.max(-step, Math.min(step, target - amps));
                trace[t] = amps;
            }
            long nextPush = 1000, askAt = 300, answerAt = -1, measured = -1, lastPush = -1, askedAt = -1;
            int used = 0, asked = 0, early = 0;
            double watts = 0;
            for (int t = 0; t < trace.length; t++) {
                if (t == nextPush) { int at = Math.max(0, t - rnd.nextInt(150)); r.pushed(65 - 0.1 * trace[at], trace[at], t); lastPush = t; nextPush += 1040 + rnd.nextInt(60); }
                if (t == answerAt) {
                    if (lastPush > askedAt) early++;
                    FastPowerReads.Sample s = r.answered(0, FastPowerReadsTest.answer(65 - 0.1 * trace[(int) measured], trace[(int) measured]), null, t);
                    if (s != null) { used++; watts += s.watts; }
                    answerAt = -1;
                }
                if (t == askAt) { r.shown(t); r.asked(t, false); asked++; askedAt = t; answerAt = t + 100 + rnd.nextInt(300); measured = t + rnd.nextInt((int) (answerAt - t)); askAt = answerAt + 200; }
            }
            out.open('[').num(seed).num(used).num(asked).num(early).str(r.stop().name()).dbl(watts).close(']');
        }
        out.close(']');
    }

    private static void agrees(ParityExport.Json out) {
        out.key("agrees").open('[');
        for (double dv : new double[]{0, 4.99, 5, 5.01, 7.5, 10.1}) for (double da : new double[]{0, 14.9, 15, 15.1, 55, 95.1}) for (long span : new long[]{-50, 0, 199, 500, 1000}) {
            out.open('[').dbl(dv).dbl(da).num(span).bool(FastPowerReads.agrees(62 + dv, 5 + da, 62, 5, span)).close(']');
        }
        out.close(']');
        out.key("decode").open('[');
        double[][] cases = {{63.21, 12.5}, {64.8, -9.69}, {0, 3}, {59.999, 0.001}, {4294.967, -2147.483}};
        for (double[] c : cases) {
            for (Integer sign : new Integer[]{null, 0, 1, 2}) {
                byte[] p = FastPowerReadsTest.answer(c[0], c[1]);
                FastPowerReads.Sample s = FastPowerReads.decode(p, FastPowerReads.VOLTAGE_AT, FastPowerReads.CURRENT_AT, sign);
                FastPowerReads.Sample q = FastPowerReads.push(FastPowerReadsTest.push(c[0], c[1]), sign);
                out.open('[').dbl(c[0]).dbl(c[1]);
                if (sign == null) out.nul(); else out.num(sign);
                if (s == null) out.nul().nul().nul(); else out.dbl(s.volts).dbl(s.amps).dbl(s.watts);
                if (q == null) out.nul().nul(); else out.dbl(q.volts).dbl(q.amps);
                out.close(']');
            }
        }
        out.close(']');
    }
}
