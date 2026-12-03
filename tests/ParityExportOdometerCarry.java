package com.jjricks.volt;

import java.util.Random;

/**
 * The iPhone parity kit's golden cases for the odometer carry-over (ios/Parity/odometer-carry-v1.json; ios/README.md,
 * "Parity kit"): OdometerCarry fed reading by reading, with the record after each (its step, baseline, field, laps,
 * carry-overs, pending drop and the numbers Home shows for that reading), over hand-written timelines (a reset carried
 * over, a wrap, a glitch then the real reading, whole km meeting tenths, the 16- and 32-bit fields, short reports,
 * Remove and seen) and seeded random walks over every field; then sameCounter, worthSaving and the stored text. Synthetic
 * readings only.
 */
final class ParityExportOdometerCarry {
    private ParityExportOdometerCarry() {}

    /** One reading: raw km (NaN allowed), field bits, extended, frame, wall; or an action ("undo", "ack"). */
    private static final class R {
        final double raw; final int bits; final boolean extended; final long frame, wall; final String action;
        R(double raw, int bits, boolean extended, long frame, long wall) { this.raw = raw; this.bits = bits; this.extended = extended; this.frame = frame; this.wall = wall; this.action = null; }
        R(String action) { this.raw = 0; this.bits = 0; this.extended = true; this.frame = 0; this.wall = 0; this.action = action; }
    }

    private static R r(double raw, int bits, long frame) { return new R(raw, bits, true, frame, 1_700_000_000_000L + frame * 1000); }
    private static R shortReport(double raw, long frame) { return new R(raw, 16, false, frame, 1_700_000_000_000L + frame * 1000); }

    static String build() {
        ParityExport.Json out = new ParityExport.Json();
        out.open('{');
        out.key("format").str("volt-parity").key("version").num(ParityExport.VERSION).key("generator").str("tests/ParityExportOdometerCarry.java")
                .key("covers").str("OdometerCarry.observe step by step (hand-written timelines and seeded random walks), displayKm, shownKm, "
                        + "leavesOut, Remove and seen, sameCounter, worthSaving and the stored text");
        out.key("timelines").open('[');
        timeline(out, "reset carried over", new R[]{r(1000, 32, 1), r(1000.4, 32, 2), r(3.2, 32, 3), r(3.3, 32, 4), r(5, 32, 5)});
        timeline(out, "a single low reading changes nothing", new R[]{r(500, 16, 1), r(2, 16, 2), r(501, 16, 3), r(502, 16, 4)});
        timeline(out, "same frame twice is one reading", new R[]{r(500, 16, 1), r(2, 16, 2), r(2, 16, 2), r(2.1, 16, 3)});
        timeline(out, "a glitch then the real reading", new R[]{r(800, 16, 1), r(40, 16, 2), r(3, 16, 3), r(3.1, 16, 4)});
        timeline(out, "jitter breaks a pending drop", new R[]{r(800, 16, 1), r(3, 16, 2), r(799.9, 16, 3), r(3.1, 16, 4)});
        timeline(out, "8-bit wrap", new R[]{r(250, 8, 1), r(255, 8, 2), r(2, 8, 3), r(3, 8, 4), r(10, 8, 5)});
        timeline(out, "16-bit wrap", new R[]{r(6550, 16, 1), r(6553.4, 16, 2), r(0.3, 16, 3), r(0.5, 16, 4)});
        timeline(out, "whole km to tenths, same counter", new R[]{r(120, 8, 1), r(121, 8, 2), r(121.4, 16, 3), r(122, 8, 4), r(122.5, 16, 5)});
        timeline(out, "whole km to tenths after a reset", new R[]{r(120, 8, 1), r(0.2, 16, 2), r(0.3, 16, 3), r(1, 16, 4)});
        timeline(out, "one byte 255 then tenths 0.1", new R[]{r(255, 8, 1), r(0.1, 16, 2), r(0.2, 16, 3)});
        timeline(out, "16 to 32 bits keeps the total", new R[]{r(6550, 16, 1), r(0.5, 16, 2), r(0.6, 16, 3), r(6554.2, 32, 4), r(6555, 32, 5)});
        timeline(out, "32-bit record, short report left out", new R[]{r(9000, 32, 1), shortReport(0, 2), shortReport(0, 3), r(9001, 32, 4)});
        timeline(out, "32-bit record, full report's 16 bits at 0 is a drop", new R[]{r(9000, 32, 1), r(0, 16, 2), r(0.1, 16, 3), r(1, 32, 4)});
        timeline(out, "whole km record, short report not the same counter", new R[]{r(300, 8, 1), shortReport(0, 2), shortReport(0, 3), r(301, 8, 4)});
        timeline(out, "two resets, Remove the latest, seen", new R[]{r(100, 16, 1), r(1, 16, 2), r(1.1, 16, 3), r(50, 16, 4), r(2, 16, 5), r(2.2, 16, 6),
                new R("undo"), new R("ack"), r(3, 16, 7), r(0.5, 16, 8), r(0.6, 16, 9)});
        timeline(out, "invalid readings", new R[]{r(Double.NaN, 16, 1), r(-1, 16, 2), r(Double.POSITIVE_INFINITY, 16, 3), r(5, 0, 4), r(5, 16, 5), r(4.9, 16, 6)});
        timeline(out, "whole km after tenths left out", new R[]{r(50.5, 16, 1), r(3, 8, 2), r(3, 8, 3), r(51, 16, 4)});
        Random random = new Random(20261203L);
        int[] fields = {8, 16, 32};
        for (int walk = 0; walk < 40; walk++) {
            int n = 30 + random.nextInt(30);
            R[] readings = new R[n];
            double km = random.nextInt(4) == 0 ? 250 + random.nextDouble() * 6 : random.nextDouble() * 9000;
            int field = fields[random.nextInt(3)];
            long frame = 1;
            for (int i = 0; i < n; i++) {
                int roll = random.nextInt(20);
                if (roll == 0) km = Math.round(random.nextDouble() * 50 * 10) / 10.0;                  // a reset
                else if (roll == 1) km = Math.max(0, km - 0.1);                                     // jitter
                else if (roll == 2) field = fields[random.nextInt(3)];                               // another field
                else km = km + Math.round(random.nextDouble() * 30) / 10.0;                          // forward
                if (field == 8 && km >= 256) km = km % 256;
                if (field == 16 && km >= 6553.6) km = km % 6553.6;
                double raw = field == 8 ? Math.floor(km) : Math.round(km * 10) / 10.0;
                if (random.nextInt(8) != 0) frame++;
                readings[i] = random.nextInt(25) == 0 ? new R(random.nextBoolean() ? "undo" : "ack")
                        : new R(raw, field, random.nextInt(6) != 0, frame, 1_700_000_000_000L + frame * 1000);
            }
            timeline(out, "random walk " + walk, readings);
        }
        out.close(']');
        out.key("sameCounter").open('[');
        double[][] same = {{121.4, 121, 121}, {120.1, 121, 121}, {119.9, 121, 121}, {0.1, 255, 255}, {255.3, 255, 511}, {1.5, 1, 257}, {300, 44, 300},
                {44.2, 44, 300}, {10, 44, 300}, {45.9, 44, 556}, {43.5, 44, 44}};
        for (double[] c : same) out.open('[').dbl(c[0]).dbl(c[1]).dbl(c[2]).bool(OdometerCarry.sameCounter(c[0], c[1], c[2])).close(']');
        out.close(']');
        out.key("worthSaving").open('[');
        OdometerCarry a = new OdometerCarry();
        a.observe(100, 16, 1, 1_000_000);
        OdometerCarry b = a.copy();
        worth(out, "no saved record", a, null);
        worth(out, "the same", a, b);
        b.observe(100.05, 16, 2, 1_000_100);
        worth(out, "0.05 km on", b, a);
        b.observe(100.1, 16, 3, 1_000_200);
        worth(out, "0.1 km on", b, a);
        OdometerCarry c2 = a.copy();
        c2.observe(100, 16, 4, 1_000_000 + OdometerCarry.FRESHNESS_WRITE_MS);
        worth(out, "five minutes on", c2, a);
        OdometerCarry d = a.copy();
        d.observe(1, 16, 5, 1_000_500); d.observe(1.1, 16, 6, 1_000_600);
        worth(out, "a carry-over", d, a);
        OdometerCarry e = d.copy(); e.acknowledge();
        worth(out, "seen", e, d);
        out.close(']');
        out.key("stored").open('[');
        stored(out, null);
        stored(out, "");
        stored(out, "not json");
        stored(out, "{\"version\":1,\"last_raw_km\":-4,\"bits\":12,\"last_wall\":-5,\"wrapped_km\":\"x\",\"carries\":[{\"wall\":1,\"from_km\":2,\"to_km\":3},{\"wall\":2,\"from_km\":9,\"to_km\":1,\"seen\":true},7]}");
        stored(out, OdometerCarry.encode(d));
        out.close(']');
        out.close('}');
        return out.toString();
    }

    private static void timeline(ParityExport.Json out, String name, R[] readings) {
        OdometerCarry c = new OdometerCarry();
        out.open('{').key("name").str(name).key("steps").open('[');
        for (R x : readings) {
            out.open('{');
            if (x.action != null) {
                out.key("action").str(x.action);
                out.key("result").bool("undo".equals(x.action) ? c.undo() : c.acknowledge());
            } else {
                out.key("raw").dbl(x.raw).key("bits").num(x.bits).key("extended").bool(x.extended).key("frame").num(x.frame).key("wall").num(x.wall);
                boolean leaves = c.leavesOut(x.raw, x.bits, x.extended);
                OdometerCarry.Step step = c.observe(x.raw, x.bits, x.extended, x.frame, x.wall);
                out.key("leavesOutBefore").bool(leaves).key("step").str(step.name());
                out.key("display").dbl(c.displayKm(x.raw)).key("displayField").dbl(c.displayKm(x.raw, x.bits, x.extended));
                out.key("shownLive").dbl(c.shownKm(x.raw, x.wall, true, x.bits, x.extended))
                        .key("shownCachedOlder").dbl(c.shownKm(x.raw, x.wall - 5000, false))
                        .key("shownWallCachedOlder").num(c.shownWallMs(x.raw, x.wall - 5000, false));
            }
            record(out, c);
            out.close('}');
        }
        out.close(']').close('}');
    }

    private static void record(ParityExport.Json out, OdometerCarry c) {
        out.key("lastRawKm").dbl(c.lastRawKm).key("recordBits").num(c.bits).key("lastWall").num(c.lastWall).key("wrappedKm").dbl(c.wrappedKm)
                .key("carriedKm").dbl(c.carriedKm()).key("offsetKm").dbl(c.offsetKm()).key("totalKm").dbl(c.totalKm())
                .key("dropPending").bool(c.dropPending()).key("leftOutKm").dbl(c.leftOutKm).key("unacknowledged").bool(c.unacknowledged());
        out.key("carries").open('[');
        for (OdometerCarry.Carry x : c.carries) out.open('[').num(x.wall).dbl(x.fromKm).dbl(x.toKm).bool(x.seen).close(']');
        out.close(']');
    }

    private static void worth(ParityExport.Json out, String name, OdometerCarry c, OdometerCarry saved) {
        out.open('{').key("name").str(name).key("record").str(OdometerCarry.encode(c)).key("saved");
        if (saved == null) out.nul(); else out.str(OdometerCarry.encode(saved));
        out.key("worthSaving").bool(c.worthSaving(saved)).close('}');
    }

    private static void stored(ParityExport.Json out, String text) {
        OdometerCarry c = OdometerCarry.read(text);
        out.open('{').key("text");
        if (text == null) out.nul(); else out.str(text);
        out.key("readable").bool(c != null);
        if (c != null) { record(out, c); out.key("encoded").str(OdometerCarry.encode(c)); }
        out.close('}');
    }
}
