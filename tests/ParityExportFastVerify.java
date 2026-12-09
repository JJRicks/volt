package com.jjricks.volt;

import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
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
 * - "slowRides" (#1017): FastVerifyTest.rideRoad on the slow roads (a 20 km/h-limited model, an Eco cap, stop-and-go, the
 *   review's steps up) and the descent's roads (a wrap past 25.6, steps up through 5 km/h levels, an alias past a wrap),
 *   each with a good byte, a trip-maximum byte, whole km/h and a byte 2.5 s late, at two lengths: the record, the link's
 *   fine levels, its descent, whether it shows and the highest report.
 * - "cruises" (#1017): FastVerifyTest.cruises sequences (the tests' own and a seeded grid of speeds, offsets and counts,
 *   some continuing on a new link with the same record): after each step the record, fine levels, descent and shown.
 * - "constantBytes" (#1017): FastVerifyTest.slowConstantBytes' cruises for each of the 256 bytes, and 87 in two bands.
 * - "slowLevels" / "jitter" (#1017): FastVerify.Channel.slowLevels over a grid of fine-level bits; the jittery byte at one
 *   steady speed (java.util.Random(7)).
 * - "slowRides" also has #1031's stop-and-go roads (laps topping 12.5-19 and 31-55 km/h, each ending at 0) and a byte
 *   holding the highest speed since the last stop (FastVerifyTest.segmentMax).
 * - "segments" (#1031): event sequences on one link, replayed call for call: reports, answers (some asked before an
 *   earlier report, or before a newer answer that passed a band's top), raw bytes (Link.speedRead) and dropped chains; the
 *   descent after every event, and the record and fine levels at the end. FastVerifyTest.pendingBeforeWrap's two orders
 *   and segmentMaxRides' edges by hand, then seeded rides (java.util.Random(1031)) drifting through stops, band tops and
 *   aliases.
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
        slow(out);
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

    // ---- #1017: the slow way and the descent ----

    static final String[] SLOW_ROADS = {"limited", "eco", "stopGo", "stepsUp", "wrapRide", "fastSteps", "aliasRide", "stopTops", "fastStopTops"};
    static final String[] SLOW_WIRES = {"good", "tripMax", "whole", "late", "segmentMax"};

    static java.util.function.LongToDoubleFunction road(String name) {
        switch (name) {
            case "limited": return FastVerifyTest::limited;
            case "eco": return FastVerifyTest::eco;
            case "stopGo": return FastVerifyTest::stopGo;
            case "stepsUp": return FastVerifyTest::stepsUp;
            case "wrapRide": return FastVerifyTest::wrapRide;
            case "fastSteps": return FastVerifyTest::fastSteps;
            case "stopTops": return FastVerifyTest::stopTops;
            case "fastStopTops": return FastVerifyTest::fastStopTops;
            default: return FastVerifyTest::aliasRide;
        }
    }

    static FastVerifyTest.Wire roadWire(String name, java.util.function.LongToDoubleFunction road) {
        switch (name) {
            case "good": return t -> FastVerifyTest.answer(FastVerifyTest.tenths(road.applyAsDouble(t)) & 255);
            case "tripMax": return FastVerifyTest.tripMax(road);
            case "whole": return t -> FastVerifyTest.answer((int) Math.round(road.applyAsDouble(t)) & 255);
            case "segmentMax": return FastVerifyTest.segmentMax(road);
            default: return t -> FastVerifyTest.answer(FastVerifyTest.tenths(road.applyAsDouble(Math.max(0, t - 2500))) & 255);
        }
    }

    /** The cruise sequences: each step {speeds..., off, n}; an empty step continues on a new link with the same record. */
    static double[][][] cruiseCases() {
        List<double[][]> cases = new ArrayList<>(Arrays.asList(new double[][][]{
                {{12, 13, 14, 15, 16, 1.5, 20}},
                {{13.9, 12.0, 11.0, 10.0, 0, 20}, {14.0, 0, 20}},
                {{10, 13, 16, 10, 13, 16, 0, 20}},
                {{10, 11, 0, 40}, {}, {13, 14, 0, 2}, {13, 14, 0, 20}, {10, 11, 0, 20}},
                {{10, 11, 12, 13, 14, 13.9, 13.0, 0, 20}, {12.9, 0, 2}},
                {{12, 10, 11, 13, 14, 0, 20}},
                {{14, 12, 0, 20}, {}, {10, 11, 12, 13, 14, 0, 20}},
                {{22, 30, 19, 0, 20}, {16.5, 0, 20}},
                {{45, 42.9, 0, 20}},
                {{27, 24, 0, 20}},
                {{38, 30, 22, 15, 0.4, 20}},
                {{15, 22, 30, 38, 0.4, 20}},
        }));
        Random rnd = new Random(1017);
        double[] offs = {0, 0.4, -0.6, 1.0, 1.2, -2.5, 3.5};
        int[] ns = {2, 3, 5, 20};
        for (int c = 0; c < 60; c++) {
            int steps = 1 + rnd.nextInt(3);
            double[][] seq = new double[steps][];
            for (int s = 0; s < steps; s++) {
                if (s > 0 && rnd.nextInt(4) == 0) { seq[s] = new double[0]; continue; }
                int k = 2 + rnd.nextInt(5);
                double[] step = new double[k + 2];
                for (int i = 0; i < k; i++) step[i] = (70 + rnd.nextInt(380)) / 10.0;
                step[k] = offs[rnd.nextInt(offs.length)];
                step[k + 1] = ns[rnd.nextInt(ns.length)];
                seq[s] = step;
            }
            cases.add(seq);
        }
        return cases.toArray(new double[0][][]);
    }

    private static void slow(ParityExport.Json out) {
        out.key("slowRides").open('[');
        for (String roadName : SLOW_ROADS) {
            for (String wireName : SLOW_WIRES) {
                for (long ms : new long[]{90_000, 600_000}) {
                    java.util.function.LongToDoubleFunction road = road(roadName);
                    double[] top = {0};
                    FastVerify.Link l = FastVerifyTest.rideRoad(new FastVerify.Link(FastVerify.Record.fresh(68)), road, roadWire(wireName, road), ms, top);
                    out.open('[').str(roadName).str(wireName).num(ms).str(l.record.encode()).num(l.fineLevels()).bool(l.descended())
                            .bool(l.speedShown()).dbl(top[0]).close(']');
                }
            }
        }
        out.close(']');

        out.key("cruises").open('[');
        long before = FastVerifyTest.cruiseMs;
        try {
            for (double[][] seq : cruiseCases()) {
                FastVerifyTest.cruiseMs = 1_000_000;
                FastVerify.Link l = new FastVerify.Link(FastVerify.Record.fresh(68));
                out.open('[');
                for (double[] step : seq) {
                    if (step.length == 0) l = new FastVerify.Link(l.record);
                    else FastVerifyTest.cruises(l, Arrays.copyOf(step, step.length - 2), step[step.length - 2], (int) step[step.length - 1]);
                    out.open('[').open('[');
                    for (double v : step) out.dbl(v);
                    out.close(']').str(l.record.encode()).num(l.fineLevels()).bool(l.descended()).bool(l.speedShown()).close(']');
                }
                out.close(']');
            }
        } finally { FastVerifyTest.cruiseMs = before; }
        out.close(']');

        out.key("constantBytes").open('[');
        for (int b = 0; b < 256; b++) {
            double wire = b / 10.0;
            FastVerify.Link l = new FastVerify.Link(FastVerify.Record.fresh(68));
            long t = 0;
            for (int pass = 0; pass < 4; pass++) {
                for (double kmh = 10; kmh <= 25; kmh += 0.5) {
                    double v = FastSpeedReads.nearest(wire, kmh);
                    if (Math.abs(v - kmh) > 2.9) continue;
                    for (int i = 0; i < 6; i++) { l.speedReport(kmh, t); l.speedAnswer(v, t + 100, t + 300); l.speedAnswer(v, t + 400, t + 600); t += 1000; }
                }
            }
            out.open('[').num(b).str(l.record.encode()).num(l.fineLevels()).bool(l.descended()).close(']');
        }
        FastVerify.Link two = new FastVerify.Link(FastVerify.Record.fresh(68));
        long t = 0;
        for (double kmh : new double[]{11.0, 34.3, 11.5, 33.0, 10.5, 36.0}) {
            for (int i = 0; i < 30; i++) { two.speedReport(kmh, t); two.speedAnswer(FastSpeedReads.nearest(8.7, kmh), t + 100, t + 300); t += 1000; }
        }
        out.open('[').num(-87).str(two.record.encode()).num(two.fineLevels()).bool(two.descended()).close(']');
        out.close(']');

        out.key("slowLevels").open('[');
        int[] edges = {0, 0b1111, 0b1111 << 10, 0b11111, 0b10001 << 3, 0b1001011 << 9, 0b111 << 10 | 1 << 30, 0b111 << 22 | 1 << 26,
                0b1111 << 21, 0b1111 << 22, 1 << 24 | 0b111, -1, Integer.MIN_VALUE | 0b1111, 0b1101 << 5, 0b1011 << 20};
        for (int f : edges) out.open('[').num(f).bool(FastVerify.Channel.slowLevels(f)).close(']');
        Random rnd = new Random(25);
        for (int i = 0; i < 400; i++) {
            int bits = 0;
            for (int k = 2 + rnd.nextInt(5); k > 0; k--) bits |= 1 << rnd.nextInt(28);
            out.open('[').num(bits).bool(FastVerify.Channel.slowLevels(bits)).close(']');
        }
        out.close(']');

        FastVerify.Link jitter = new FastVerify.Link(FastVerify.Record.fresh(68));
        Random jr = new Random(7);
        t = 0;
        for (int i = 0; i < 400; i++) {
            double kmh = 15 + (jr.nextDouble() - 0.5);
            jitter.speedReport(Math.round(kmh * 10) / 10.0, t);
            jitter.speedAnswer(Math.round((kmh + (jr.nextDouble() - 0.5) * 5.4) * 10) / 10.0, t + 100, t + 300);
            t += 1000;
        }
        out.key("jitter").open('[').str(jitter.record.encode()).num(jitter.fineLevels()).bool(jitter.descended()).close(']');

        out.key("segments").open('[');
        for (Events e : segmentCases()) e.write(out);
        out.close(']');
    }

    // ---- #1031: time order and one moving segment ----

    /**
     * One link's events, applied as they are added and kept for the file: {0, km/h, at} a report, {1, km/h, asked, at} an
     * answer, {2, wire km/h, asked} a raw byte (speedRead), {3, asked, at} a dropped chain; the descent after each.
     */
    static final class Events {
        final String name;
        final FastVerify.Link link = new FastVerify.Link(FastVerify.Record.fresh(68));
        final List<Object[]> events = new ArrayList<>();
        final StringBuilder descents = new StringBuilder();
        Events(String name) { this.name = name; }
        private void done(Object... e) { events.add(e); descents.append(link.descended() ? '1' : '0'); }
        void report(double kmh, long at) { link.speedReport(kmh, at); done(0, kmh, at); }
        void answer(double kmh, long asked, long at) { link.speedAnswer(kmh, asked, at); done(1, kmh, asked, at); }
        void read(double wire, long asked) { link.speedRead(wire, asked); done(2, wire, asked); }
        void disagreed(long asked, long at) { link.speedDisagreed(asked, at); done(3, asked, at); }
        /** FastVerifyTest.cruises: steady at each speed, n answers each, off km/h above it; returns the next time. */
        long cruise(long t, double[] speeds, double off, int n) {
            for (double kmh : speeds) {
                for (int i = 0; i < n; i++) { report(kmh, t); answer(kmh + off, t + 100, t + 300); t += 1000; }
                report(kmh, t); t += 5000;
            }
            return t;
        }
        void write(ParityExport.Json out) {
            out.open('[').str(name).open('[');
            for (Object[] e : events) {
                out.open('[');
                for (Object v : e) { if (v instanceof Double) out.dbl((Double) v); else out.num(((Number) v).longValue()); }
                out.close(']');
            }
            out.close(']').str(descents.toString()).str(link.record.encode()).num(link.fineLevels()).close(']');
        }
    }

    static List<Events> segmentCases() {
        List<Events> cases = new ArrayList<>();
        // pendingBeforeWrap: answers first then second inside one report gap at 25 km/h, then down to 11 and 10.4 x5.
        for (double[] order : new double[][]{{24.9, 28.9}, {28.9, 24.9}}) {
            Events e = new Events("wrap " + order[0] + " then " + order[1]);
            long t = e.cruise(1_000_000, new double[]{12, 17, 22, 27}, 0, 20);
            for (int i = 0; i < 3; i++) { e.report(25.0, t); t += 1000; }
            e.report(25.0, t);
            e.answer(order[0], t + 100, t + 300);
            e.answer(order[1], t + 400, t + 600);
            t += 1000;
            for (double kmh : new double[]{25.4, 20, 15, 12, 11}) { e.report(kmh, t); t += 1000; }
            for (int i = 0; i < 5; i++) { e.report(11, t); e.answer(10.4, t + 100, t + 300); t += 1000; }
            e.report(11, t);
            cases.add(e);
        }
        // segmentMaxRides' edges: a report at MOVING_KMH or just under it between 19 and 16.5 (then 14).
        for (double dip : new double[]{FastVerify.MOVING_KMH, FastVerify.MOVING_KMH - 0.1}) {
            Events e = new Events("dip " + dip);
            long t = e.cruise(1_000_000, new double[]{19}, 0, 20);
            e.report(dip, t); t += 5000;
            t = e.cruise(t, new double[]{16.5}, 0, 20);
            e.cruise(t, new double[]{14}, 0, 20);
            cases.add(e);
        }
        // ...and an answer at or under MOVING_KMH, or a byte beside a report (nearest band), between 19 and 16.5.
        String[] how = {"answer 10", "answer 9.9", "byte 2.0 beside 12", "byte 10.0 beside 12", "byte 2.0 beside 16"};
        for (int i = 0; i < how.length; i++) {
            Events e = new Events(how[i]);
            long t = e.cruise(1_000_000, new double[]{19}, 0, 20);
            e.report(i == 4 ? 16 : 12, t);
            if (i < 2) e.answer(FastVerify.MOVING_KMH - (i == 0 ? 0 : 0.1), t + 100, t + 300);
            else e.read(i == 3 ? 10.0 : 2.0, t + 100);
            e.cruise(t + 5000, new double[]{16.5}, 0, 20);
            cases.add(e);
        }
        // Seeded rides: reports about a second apart drifting (now and then a stop, a jump, or speeds through 25.6), 0-3
        // answers each landing in random order, some asked before the report or another answer, some a band off; most
        // answers with their raw byte first, as BleController hands them over.
        Random rnd = new Random(1031);
        for (int c = 0; c < 30; c++) {
            Events e = new Events("seeded " + c);
            long t = 1000;
            double v = 10 + rnd.nextInt(300) / 10.0;
            int reports = 80 + rnd.nextInt(80);
            for (int i = 0; i < reports; i++) {
                e.report(Math.round(v * 10) / 10.0, t);
                long gap = 900 + rnd.nextInt(250);
                int k = rnd.nextInt(4);
                for (int j = 0; j < k; j++) {
                    long asked = t + 20 + rnd.nextInt((int) gap - 150);
                    if (rnd.nextInt(8) == 0) asked -= 200 + rnd.nextInt(1200);
                    long at = asked + 80 + rnd.nextInt(300);
                    double kmh = Math.round((v + (rnd.nextDouble() - 0.5) * 3.0) * 10) / 10.0;
                    if (rnd.nextInt(10) == 0) kmh = Math.round((kmh + (rnd.nextBoolean() ? 25.6 : -25.6)) * 10) / 10.0;
                    kmh = Math.max(0, kmh);
                    double wire = (Math.round(kmh * 10) & 255) / 10.0;
                    int r = rnd.nextInt(10);
                    if (r < 6) { e.read(wire, asked); e.answer(kmh, asked, at); }
                    else if (r < 8) e.answer(kmh, asked, at);
                    else if (r < 9) e.read(wire, asked);
                    else e.disagreed(asked, at);
                }
                int m = rnd.nextInt(20);
                if (m == 0) v = rnd.nextInt(100) / 10.0;
                else if (m < 3) v = 10 + rnd.nextInt(450) / 10.0;
                else v = Math.max(0, Math.min(60, v + (rnd.nextDouble() - 0.5) * 4));
                t += gap;
            }
            cases.add(e);
        }
        return cases;
    }
}
