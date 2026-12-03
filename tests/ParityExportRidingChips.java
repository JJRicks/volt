package com.jjricks.volt;

import java.util.ArrayList;
import java.util.List;
import java.util.Random;
import java.util.TreeSet;

/**
 * The iPhone parity kit's golden cases for riding mode's chips and Focus's rules (ios/Parity/riding-chips-v1.json).
 *
 * - "fits": random chip groups from a pool of real readings' marks (shared route and speedometer icons, decorative icons,
 *   a chip without names, a GPS chip with a compact form, the same reading twice), with random width tables by rung and
 *   name step; for each, every room where one more point changes a row's or the rows' answer (and the room one under
 *   it): RidingChipFit.row, column (with and without a limit), stepping, steadyStepping, steppingColumn, sized, and
 *   RidingChipRows.split (1, 2 and 3 rows) with lefts, across, fitting and narrowed.
 * - "fixed": RidingChipFitTest's fixed tables swept over every room.
 * - "helpers": spread, stackable, columnRoom, Hold, Reserve, widened, widestDigit, emptyValue, drawn, form, refitsCompact.
 * - "focus": RidingFocus's gauge, segments, tenths, clock, side by side, label cap, range; RidingNameGroup, RidingUnitLine,
 *   RidingHighlightSize, RidingChipPlace.
 */
final class ParityExportRidingChips {
    private ParityExportRidingChips() {}

    private static final String ROUTE = RidingChipFit.iconMark("route"), SPEED = RidingChipFit.iconMark("speed_average"),
            MAX = RidingChipFit.iconMark("speed_max"), CLOCK = RidingChipFit.iconMark("clock"), TEMP = RidingChipFit.iconMark("temperature");
    private static final String[][] POOL_MARKS = {
            {"Range at this pace", "Range", ROUTE}, {"Scooter's range", "Range", ROUTE}, {"Volt's range", "Range", ROUTE},
            {"Average speed", "Avg", SPEED}, {"Max speed", "Max", SPEED}, {null, null, CLOCK}, {null, null, TEMP}, null,
            {"Trip", "Trip", RidingChipFit.iconMark("trip")}, {"GPS accuracy", "GPS", RidingChipFit.iconMark("gps_accuracy")},
            {"Odometer", "Odo.", RidingChipFit.iconMark("distance")}, {"Battery", null, RidingChipFit.iconMark("battery")},
            {"Efficiency", "Eff.", RidingChipFit.iconMark("efficiency")}, {"Max speed", "Max", MAX}};
    private static final String[] POOL_CONTENTS = {"range_at_pace", "range_scooter", "range_volt", "average_speed", "max_speed", "clock",
            "battery_temperature", "drive_mode", "trip", "gps_accuracy", "odometer", "battery", "efficiency", "max_speed"};

    static String build() {
        ParityExport.Json out = new ParityExport.Json();
        out.open('{');
        out.key("format").str("volt-parity").key("version").num(ParityExport.VERSION).key("generator").str("tests/ParityExportRidingChips.java")
                .key("covers").str("RidingChipFit, RidingChipRows, RidingChipPlace, RidingFocus, RidingNameGroup, RidingUnitLine, RidingHighlightSize");
        fits(out);
        fixed(out);
        helpers(out);
        focus(out);
        out.close('}');
        return out.toString();
    }

    private static void ints(ParityExport.Json out, int[] values) { out.open('['); for (int v : values) out.num(v); out.close(']'); }
    private static void bools(ParityExport.Json out, boolean[] values) { out.open('['); for (boolean v : values) out.bool(v); out.close(']'); }
    private static void fit(ParityExport.Json out, RidingChipFit f) {
        out.open('[').num(f.count).num(f.rung); bools(out, f.shown); ints(out, f.steps); bools(out, f.compact); out.close(']');
    }
    private static void rows(ParityExport.Json out, RidingChipRows r) {
        out.open('['); ints(out, r.row); ints(out, r.step); bools(out, r.compact); out.num(r.rung).num(r.rows).close(']');
    }
    private static void str(ParityExport.Json out, String s) { if (s == null) out.nul(); else out.str(s); }

    // ---------------------------------------------------------------- random groups at their boundaries

    private static void fits(ParityExport.Json out) {
        Random random = new Random(1114);
        out.key("fits").open('[');
        for (int c = 0; c < 48; c++) {
            int of = 1 + random.nextInt(5);
            String[][] marks = new String[of][];
            String[] contents = new String[of];
            boolean[] canStep = new boolean[of];
            final int[][][] full = new int[of][RidingChipFit.RUNGS][4], compact = new int[of][RidingChipFit.RUNGS][4];
            for (int i = 0; i < of; i++) {
                int pick = random.nextInt(POOL_MARKS.length);
                if (i > 0 && random.nextInt(8) == 0) pick = java.util.Arrays.asList(POOL_CONTENTS).indexOf(contents[i - 1]);
                marks[i] = POOL_MARKS[pick] == null ? null : POOL_MARKS[pick].clone();
                contents[i] = POOL_CONTENTS[pick];
                canStep[i] = "gps_accuracy".equals(contents[i]);
                int base = 50 + random.nextInt(90), fullName = 30 + random.nextInt(60), shortName = 10 + random.nextInt(25), icon = 14 + random.nextInt(8);
                for (int rung = 0; rung < RidingChipFit.RUNGS; rung++) {
                    int w = base - (rung >= RidingChipFit.NO_SPACING && contents[i].equals("drive_mode") ? 6 : 0)
                            - (rung >= RidingChipFit.NO_ICONS && marks[i] != null && marks[i][0] == null ? 22 : 0) - (rung >= RidingChipFit.TIGHT ? 12 : 0);
                    int[] byStep = {w, w + fullName, w + shortName, w + icon};
                    full[i][rung] = byStep;
                    for (int s = 0; s < 4; s++) compact[i][rung][s] = byStep[s] - 20 - random.nextInt(30);
                }
            }
            int gap = 4 + random.nextInt(9);
            final int[][][] f = full, k = compact;
            RidingChipFit.Widths fw = (chip, rung, step) -> f[chip][rung][step + 1], kw = (chip, rung, step) -> k[chip][rung][step + 1];
            RidingChipFit.SizedWidths sf = (size, chip, rung, step) -> Math.round(f[chip][rung][step + 1] * RidingChipFit.SIZE_SCALE[size]);
            RidingChipFit.SizedWidths sk = (size, chip, rung, step) -> Math.round(k[chip][rung][step + 1] * RidingChipFit.SIZE_SCALE[size]);
            int most = 0;
            for (int i = 0; i < of; i++) most += f[i][0][1] + gap;
            TreeSet<Integer> rooms = new TreeSet<>();
            String last = null, lastRows = null;
            for (int room = 0; room <= most + 10; room++) {
                RidingChipFit row = RidingChipFit.row(marks, contents, fw, gap, room);
                RidingChipRows two = RidingChipRows.split(marks, contents, fw, kw, canStep, gap, room, 2);
                String now = row.count + "/" + row.rung + java.util.Arrays.toString(row.steps);
                String nowRows = java.util.Arrays.toString(two.row) + two.rung + java.util.Arrays.toString(two.step);
                if (!now.equals(last) || !nowRows.equals(lastRows)) { rooms.add(room); if (room > 0) rooms.add(room - 1); }
                last = now; lastRows = nowRows;
            }
            rooms.add(Integer.MAX_VALUE);
            out.open('{').key("marks").open('[');
            for (String[] m : marks) { if (m == null) out.nul(); else { out.open('['); for (String s : m) str(out, s); out.close(']'); } }
            out.close(']').key("contents").open('[');
            for (String s : contents) str(out, s);
            out.close(']').key("canStep"); bools(out, canStep);
            out.key("full").open('[');
            for (int[][] chip : full) { out.open('['); for (int[] rung : chip) ints(out, rung); out.close(']'); }
            out.close(']').key("compact").open('[');
            for (int[][] chip : compact) { out.open('['); for (int[] rung : chip) ints(out, rung); out.close(']'); }
            out.close(']').key("gap").num(gap).key("rooms").open('[');
            for (int room : rooms) {
                out.open('{').key("room").num(room).key("expect").open('{');
                out.key("row"); fit(out, RidingChipFit.row(marks, contents, fw, gap, room));
                out.key("column"); fit(out, RidingChipFit.column(marks, contents, fw, room));
                out.key("column2"); fit(out, RidingChipFit.column(marks, contents, fw, room, 2));
                out.key("stepping"); fit(out, RidingChipFit.stepping(marks, contents, fw, kw, canStep, false, gap, room));
                out.key("steady"); fit(out, RidingChipFit.steadyStepping(marks, contents, fw, kw, canStep, false, gap, room));
                out.key("steadyStacked"); fit(out, RidingChipFit.steadyStepping(marks, contents, fw, kw, canStep, true, gap, room));
                out.key("steppingColumn"); fit(out, RidingChipFit.steppingColumn(marks, contents, fw, kw, canStep, room, 2));
                RidingChipFit.Sized sized = RidingChipFit.sized(marks, contents, sf, sk, canStep, RidingChipFit.largestSize(of), gap, room);
                out.key("sized").open('[').num(sized.size); fit(out, sized.fit); out.close(']');
                out.key("split").open('[');
                for (int m = 1; m <= 3; m++) {
                    RidingChipRows r = RidingChipRows.split(marks, contents, fw, kw, canStep, gap, room, m);
                    out.open('{').key("rows"); rows(out, r);
                    int[] widths = new int[of];
                    boolean[] showing = new boolean[of];
                    for (int i = 0; i < of; i++) {
                        widths[i] = r.row[i] < 0 ? 0 : (r.compact[i] ? k : f)[i][r.rung][r.step[i] + 1] + (i % 2 == 0 ? 7 : -3);
                        showing[i] = (i + m + room) % 4 != 1;
                    }
                    out.key("widths"); ints(out, widths); out.key("showing"); bools(out, showing);
                    out.key("lefts"); ints(out, r.lefts(widths, showing, gap));
                    out.key("across").num(r.across(widths, showing, gap)).key("height").num(r.height(30, 6));
                    int fitRoom = room == Integer.MAX_VALUE ? room : room - 5;
                    out.key("fitRoom").num(fitRoom).key("fitting"); bools(out, r.fitting(widths, showing, gap, fitRoom));
                    boolean[] shown = new boolean[of];
                    for (int i = 0; i < of; i++) shown[i] = r.row[i] >= 0;
                    final int chip = 0, cr = r.rung;
                    int[] narrowed = RidingChipRows.narrowed(marks, contents, shown, chip, cr, Math.max(-1, r.step[0]), r.compact[0], canStep[0],
                            (rung, step, small) -> (small ? k : f)[chip][rung][step + 1], room / 3);
                    out.key("narrowRoom").num(room / 3).key("narrowed"); ints(out, narrowed);
                    out.key("onUnitLine").bool(RidingChipPlace.onUnitLine(true, true, true, room, r));
                    out.close('}');
                }
                out.close(']').close('}').close('}');
            }
            out.close(']').close('}');
        }
        out.close(']');
    }

    // ---------------------------------------------------------------- fixed tables

    private static void fixed(ParityExport.Json out) {
        int[][][] tables = {
            {{96, 90, 104}, {90, 90, 104}, {90, 90, 104}, {90, 90, 104}, {90, 66, 80}, {76, 52, 66}},
            {{90, 104}, {90, 104}, {90, 104}, {90, 104}, {66, 80}, {52, 66}},
            {{190, 170, 180}, {190, 170, 180}, {130, 120, 140}, {120, 110, 140}, {120, 110, 140}, {104, 94, 124}},
        };
        out.key("fixed").open('[');
        for (int[][] table : tables) {
            out.open('{').key("widths").open('[');
            for (int[] rung : table) ints(out, rung);
            out.close(']').key("rooms").open('[');
            for (int room = 0; room <= 600; room++) {
                RidingChipFit row = RidingChipFit.choose(table, 8, room), stack = RidingChipFit.stack(table, room);
                out.open('[').num(row.count).num(row.rung).num(stack.count).num(stack.rung).close(']');
            }
            out.close(']').close('}');
        }
        out.close(']');
    }

    // ---------------------------------------------------------------- helpers

    private static void helpers(ParityExport.Json out) {
        out.key("helpers").open('{');
        Random random = new Random(3);
        out.key("spread").open('[');
        for (int c = 0; c < 40; c++) {
            int n = random.nextInt(5);
            int[] widths = new int[n];
            for (int i = 0; i < n; i++) widths[i] = 20 + random.nextInt(100);
            int gap = random.nextInt(12), room = c == 0 ? Integer.MAX_VALUE : random.nextInt(500);
            out.open('['); ints(out, widths); out.num(gap).num(room); ints(out, RidingChipFit.spread(widths, gap, room)); out.close(']');
        }
        out.close(']').key("stackable").open('[');
        for (int h : new int[]{-1, 0, 10, 30}) for (int g : new int[]{-40, 0, 6}) for (int height : new int[]{0, 9, 30, 65, 66, 300})
            out.open('[').num(h).num(g).num(height).num(RidingChipFit.stackable(h, g, height)).close(']');
        out.close(']').key("columnRoom").open('[');
        for (int c = 0; c < 20; c++) {
            int base = random.nextInt(200), size = random.nextInt(300);
            int[] widest = new int[random.nextInt(4)];
            for (int i = 0; i < widest.length; i++) widest[i] = random.nextInt(320);
            out.open('[').num(base).num(size); ints(out, widest); out.num(RidingChipFit.columnRoom(base, size, widest)).close(']');
        }
        out.close(']').key("hold").open('[');
        RidingChipFit.Hold hold = new RidingChipFit.Hold();
        for (int c = 0; c < 60; c++) {
            int base = 100 + random.nextInt(3) * 10, size = 300 + random.nextInt(2) * 50, rung = random.nextInt(6);
            boolean widened = random.nextBoolean();
            out.open('[').num(base).num(size).num(rung).bool(widened).num(hold.rung(base, size, rung, widened)).close(']');
        }
        out.close(']');
        // Reserve over a stream of drawn values, with a measure of 7 px a figure, 5 a letter, 3 anything else.
        RidingChipFit.Measure measure = text -> {
            float w = 0;
            for (int i = 0; i < text.length(); i++) { char ch = text.charAt(i); w += Character.isDigit(ch) ? 7.25f : Character.isLetter(ch) ? 5.5f : 3f; }
            return w;
        };
        String[][] usual = {{"±88 ft"}, {"±88"}, {"—"}}, strict = {{"±888 ft"}, {"±888"}, {"—"}};
        String[][] values = {{"±12 ft", null, "±12 ft"}, {"±120 ft", "±120", "±120 ft"}, {"±1000 ft", "±1000", "±1000 ft"}, {"Not recording", null, null},
                {"±1888 ft", "±1888", "±1888 ft"}, {"±999 ft", "±999", "±999 ft"}};
        for (String[][] u : new String[][][]{usual, null}) {
            RidingChipFit.Reserve reserve = new RidingChipFit.Reserve();
            out.key(u == null ? "reserveStrict" : "reserveUsual").open('[');
            for (String[] v : values) {
                String[] drawn = RidingChipFit.drawnByForm(v[0], v[1], v[2]);
                boolean changed = reserve.see(drawn, u, strict, measure, "0123456789", 8);
                out.open('['); for (String d : drawn) str(out, d);
                out.bool(changed).bool(reserve.pastUsual()).open('[');
                for (String kept : reserve.kept()) out.str(kept);
                out.close(']').open('[');
                for (float w : reserve.widest(reserve.samples(u, strict), measure)) out.dbl(w);
                out.close(']').close(']');
            }
            out.close(']');
        }
        out.key("widened").open('[');
        for (String[] w : new String[][]{{"12.3 km/h", "0123456789", "8"}, {"±1000 ft", "0123456789", "0"}, {"٣٤٫٥", "٠١٢٣٤٥٦٧٨٩", "8"}, {"abc", "012", "1"}, {null, "0123456789", "2"}, {"9", "0123456789", "10"}}) {
            out.open('['); str(out, w[0]); out.str(w[1]).num(Integer.parseInt(w[2])); str(out, RidingChipFit.widened(w[0], w[1], Integer.parseInt(w[2]))); out.close(']');
        }
        out.close(']').key("widestDigit").open('[');
        float[][] digitWidths = {{7, 6, 7, 7, 7.5f, 7, 7, 6.5f, 7.5f, 7}, {0, 0, 0, 0, 0, 0, 0, 0, 0, 0}, {1, 2}, null, {5, 5, 5, 5, 5, 5, 5, 5, 5, 5}};
        for (float[] d : digitWidths) {
            out.open('[');
            if (d == null) out.nul(); else { out.open('['); for (float x : d) out.dbl(x); out.close(']'); }
            out.num(RidingChipFit.widestDigit(d)).close(']');
        }
        out.close(']').key("emptyValue").open('[');
        for (String[] e : new String[][]{{"", " Wh/mi"}, {"", "%"}, {"", " %"}, {"%", ""}, {"≈", " mi"}, {"±", ""}, {"≈ ", ""}, {"", ""}, {null, null}, {"abc", "  "}, {"٪", ""}}) {
            out.open('['); str(out, e[0]); str(out, e[1]); out.str(RidingChipFit.emptyValue("—", e[0], e[1])).close(']');
        }
        out.close(']').key("drawn").open('[');
        for (int form = 0; form < RidingChipFit.FORMS; form++)
            for (String[] v : new String[][]{{"a", "b", "c"}, {"a", null, null}, {"a", "b", null}, {"a", null, "c"}}) {
                out.open('[').num(form); str(out, v[0]); str(out, v[1]); str(out, v[2]); str(out, RidingChipFit.drawn(form, v[0], v[1], v[2])); out.close(']');
            }
        out.close(']').key("form").open('[');
        for (int rung = 0; rung < RidingChipFit.RUNGS; rung++) for (boolean c : new boolean[]{false, true})
            out.open('[').num(rung).bool(c).num(RidingChipFit.form(rung, c)).num(RidingChipFit.nameStep(rung)).close(']');
        out.close(']').key("refitsCompact").open('[');
        for (String[] r : new String[][]{{"Off", "Off"}, {"Off", "Not recording"}, {null, "x"}, {null, null}})
            for (boolean c : new boolean[]{false, true}) { out.open('[').bool(c); str(out, r[0]); str(out, r[1]); out.bool(RidingChipFit.refitsCompact(c, r[0], r[1])).close(']'); }
        out.close(']').close('}');
    }

    // ---------------------------------------------------------------- Focus

    private static void focus(ParityExport.Json out) {
        out.key("focus").open('{');
        Random random = new Random(9);
        out.key("gauge").open('[');
        for (int c = 0; c < 300; c++) {
            RidingFocus.Gauge gauge = RidingFocus.Gauge.values()[c % 3];
            float w = random.nextInt(400) - 10 + random.nextFloat(), h = random.nextInt(200) - 5 + random.nextFloat(), max = 40 + random.nextInt(160),
                    wem = c % 37 == 0 ? 0 : 0.3f + random.nextFloat() * 2, hem = 0.5f + random.nextFloat();
            out.open('[').str(gauge.name()).dbl(w).dbl(h).dbl(max).dbl(wem).dbl(hem).bool(RidingFocus.gaugeFits(gauge, w, h, max, wem, hem)).close(']');
        }
        out.close(']').key("gaugeFor").open('[');
        for (String s : new String[]{"highlight", "tile_1", "big", "tile_2", null}) { out.open('['); str(out, s); out.str(RidingFocus.gaugeFor(s).name()).dbl(RidingFocus.belowDp(RidingFocus.gaugeFor(s))).close(']'); }
        out.close(']').key("segments").open('[');
        for (double p : new double[]{-1, 0, 0.1, 4.9, 5, 5.0000001, 14.99, 15, 25, 94.9, 95, 100, 140, Double.NaN, Double.POSITIVE_INFINITY})
            out.open('[').dbl(p).num(RidingFocus.segments(p)).close(']');
        out.close(']').key("tenths").open('[');
        for (double v : new double[]{0, 0.04, 0.05, 0.95, 12.34, 12.35, -3.45, 999.95, 1e9 + 0.05})
            { long[] t = RidingFocus.tenths(v); out.open('[').dbl(v).num(t[0]).num(t[1]).close(']'); }
        out.close(']').key("clock").open('[');
        for (long ms : new long[]{-5, 0, 999, 59_999, 60_000, 3_599_999, 3_600_000, 86_399_999, 360_000_000_123L})
            { long[] c = RidingFocus.clock(ms); out.open('[').num(ms).num(c[0]).num(c[1]).num(c[2]).close(']'); }
        out.close(']').key("layout").open('[');
        for (int w : new int[]{320, 412, 559, 560, 800}) for (int h : new int[]{300, 419, 420, 560, 900}) for (float scale : new float[]{1f, 1.29989f, 1.3f, 2f}) {
            boolean large = RidingFocus.largeText(scale), side = RidingFocus.sideBySide(w, h, large);
            out.open('[').num(w).num(h).dbl(scale).bool(large).bool(side).dbl(RidingFocus.labelCap(side, h));
            for (String s : RidingFocus.bottomRow(large)) out.str(s);
            out.close(']');
        }
        out.close(']').key("rideLabel").open('[');
        for (float[] p : new float[][]{{34, 100}, {34.01f, 100}, {0, 0}, {10, -1}, {33.999f, 100}})
            out.open('[').dbl(p[0]).dbl(p[1]).bool(RidingFocus.rideLabelFits(p[0], p[1])).close(']');
        out.close(']').key("links").open('[');
        for (boolean ready : new boolean[]{false, true}) for (boolean re : new boolean[]{false, true}) for (boolean off : new boolean[]{false, true})
            out.open('[').bool(ready).bool(re).bool(off).str(RidingFocus.link(ready, re).name()).bool(RidingFocus.showsOff(RidingFocus.link(ready, re), off)).close(']');
        out.close(']');
        // Range spots: every content with readouts in every state.
        out.key("range").open('[');
        RangeReadout readout = new RangeReadout();
        LiveRangeEstimator estimator = new LiveRangeEstimator();
        estimator.reset(LiveRangeEstimator.Prior.synthetic(20, 700, 10));
        List<RangeReadout.Value> lives = new ArrayList<>();
        lives.add(null);
        for (int i = 0; i < 90; i++) {
            long t = i * 1000L;
            estimator.accept(t, i < 70 ? 22.0 : 0.0, i < 70 ? 420.0 : 3.0, i < 80 ? 60.0 - i * 0.7 : 1.5, 100.0 + i * 0.006, false);
            RangeReadout.Value v = readout.update(estimator.snapshot(t + (i == 85 ? 40_000 : 0)), i % 3 == 0 ? "km" : "mi", i % 2 == 0);
            if (i % 6 == 0 || i > 78) lives.add(v);
        }
        for (String content : new String[]{"range_at_pace", "range_scooter", "range_volt", "battery"})
            for (RangeReadout.Value live : lives)
                for (int k = 0; k < 3; k++) {
                    Double scooter = k == 0 ? null : 31.4 + k, learned = k == 2 ? null : 40.6 - k, battery = k == 1 ? 1.5 : 64.0;
                    boolean pace = k == 1;
                    String units = k == 2 ? "km" : "mi";
                    RidingFocus.Range r = RidingFocus.range(content, live, scooter, k == 2, learned, battery, k == 0, pace, units);
                    out.open('[').str(content);
                    if (live == null) out.nul();
                    else { out.open('[').str(live.state.name()); if (live.primary == null) out.nul(); else out.dbl(live.primary);
                        out.num(live.decimals).bool(live.approx).bool(live.amber).bool(live.held).bool(live.stale).bool(live.settling).close(']'); }
                    if (scooter == null) out.nul(); else out.dbl(scooter);
                    out.bool(k == 2); if (learned == null) out.nul(); else out.dbl(learned);
                    out.dbl(battery).bool(k == 0).bool(pace).str(units);
                    out.open('[').str(r.kind.name()); if (r.value == null) out.nul(); else out.dbl(r.value);
                    out.num(r.decimals).bool(r.approx).bool(r.amber).bool(r.dim).close(']').close(']');
                }
        out.close(']').key("kinds").open('[');
        for (String content : new String[]{"range_at_pace", "range_scooter", "range_volt", null}) {
            out.open('['); str(out, content);
            for (RidingFocus.RangeKind kind : RidingFocus.kinds(content)) out.str(kind.name()).str(RidingFocus.namedAs(content, kind));
            out.close(']');
        }
        out.close(']');
        // Name groups.
        out.key("nameGroup").open('[');
        String[] icons = {"route", "speed", null, "route", "clock"};
        for (int c = 0; c < 120; c++) {
            int n = 1 + random.nextInt(4);
            int[] fits = new int[n];
            String[] ic = new String[n], co = new String[n];
            for (int i = 0; i < n; i++) {
                fits[i] = random.nextInt(5) - 2;
                ic[i] = icons[random.nextInt(icons.length)];
                co[i] = random.nextInt(3) == 0 ? null : "c" + random.nextInt(3);
            }
            boolean group = RidingNameGroup.icons(fits, ic, co);
            out.open('['); ints(out, fits); out.open('['); for (String s : ic) str(out, s); out.close(']').open('['); for (String s : co) str(out, s); out.close(']');
            out.bool(group).bool(RidingNameGroup.alone(fits[0], ic[0]));
            out.num(RidingNameGroup.shown(fits[0], 3, ic[0] != null, group)); str(out, RidingNameGroup.offered(ic[0], 2, fits[0]));
            out.close(']');
        }
        out.close(']');
        // The unit line and the highlight's size.
        out.key("unitLine").open('[');
        for (int c = 0; c < 200; c++) {
            float cap = 0.5f + random.nextFloat() * 0.4f, unitCap = c % 23 == 0 ? -1 : 0.2f + random.nextFloat() * 0.3f, unitW = 0.5f + random.nextFloat() * 2,
                    every = c % 7 == 0 ? 0 : 1 + random.nextFloat() * 3, max = 100 + random.nextInt(300);
            int width = random.nextInt(900) - 20, height = random.nextInt(700) - 20, top = random.nextInt(40), bottom = random.nextInt(60),
                    chip = c % 31 == 0 ? 0 : 20 + random.nextInt(30), gap = random.nextInt(20), clear = random.nextInt(10);
            RidingUnitLine.Place p = RidingUnitLine.place(cap, unitCap, unitW, every, max, width, height, top, bottom, chip, gap, clear);
            out.open('[').dbl(cap).dbl(unitCap).dbl(unitW).dbl(every).dbl(max).num(width).num(height).num(top).num(bottom).num(chip).num(gap).num(clear)
                    .num(p.room).num(p.top).dbl(RidingUnitLine.largestPx(cap, unitCap, max, height, bottom)).close(']');
        }
        out.close(']').key("everyday").open('[');
        for (String s : new String[]{null, "12", "123", "1234", "12.3", "٣٤٥", "a23"}) { out.open('['); str(out, s); str(out, RidingUnitLine.everyday(s)); out.close(']'); }
        out.close(']').key("highlight").open('[');
        for (int c = 0; c < 200; c++) {
            float widest = c % 17 == 0 ? 0 : 0.3f + random.nextFloat() * 3, heightPer = 0.6f + random.nextFloat(), w = random.nextInt(500) - 5 + random.nextFloat(),
                    h = random.nextInt(200) + random.nextFloat(), base = c % 19 == 0 ? 0 : 20 + random.nextInt(60), big = 20 + random.nextInt(150);
            out.open('[').dbl(widest).dbl(heightPer).dbl(w).dbl(h).dbl(base).dbl(big).dbl(RidingHighlightSize.px(widest, heightPer, w, h, base, big)).close(']');
        }
        out.close(']').key("grows").open('[');
        for (RidingLayout.Content c : RidingLayout.CATALOG) out.open('[').str(c.id).bool(RidingHighlightSize.grows(c.id)).close(']');
        out.close(']').key("wide").open('[');
        for (int dp : new int[]{0, 411, 599, 600, 673}) out.open('[').num(dp).bool(RidingChipPlace.wide(dp)).close(']');
        out.close(']').close('}');
    }
}
