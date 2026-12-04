package com.jjricks.volt;

import java.lang.reflect.Method;
import java.util.ArrayList;
import java.util.List;
import java.util.Random;

/**
 * The iPhone parity kit's golden cases for the ride map's pure rules (ios/Parity/route-map-v1.json).
 *
 * - "speed": RouteSpeedScale.of over RouteSpeedScaleTest's rides (stops, scooter preferred, sparse scooter, nothing,
 *   non-finite, spikes, all-zero, constant, parked, governed, negative) and seeded random rides: the source, the top,
 *   every point's chosen km/h and colour, fraction and colour at sample speeds, and the title.
 * - "labels": RouteSpeedScale.label in mi, km and dual over speeds with half-way ties, and wattsLabel.
 * - "power": RouteSpeedScale's top over power magnitudes (powerTopWatts), from seeded random rides and edge cases.
 * - "blend": RouteSpeedScale.blend over the ramp's ends and fractions outside 0..1.
 * - "popup": RoutePopupPlacement.top and clearOfPoint over RoutePopupPlacementTest's sizes, swept in quarter points.
 * - "wrap": SelectorWrap's columns, balancedColumns, rows and oneRow.
 * - "style": MapStyle's dark, picked and flipped over every stored value in both themes, pick, shown, and beside swept
 *   over widths and label widths.
 * - "summary": JustBackBasemap.summary over both switches.
 * - "justBack": JustBackBasemap's box (random rides, the 180th meridian, single places), world, tileZoom and touches (the
 *   card's basemap switch corner) swept.
 *
 * Every value is plain arithmetic (no exp, log or pow), so the Swift side compares every bit.
 */
final class ParityExportRouteMap {
    private ParityExportRouteMap() {}

    static String build() throws Exception {
        ParityExport.Json out = new ParityExport.Json();
        out.open('{');
        out.key("format").str("volt-parity").key("version").num(ParityExport.VERSION).key("generator").str("tests/ParityExportRouteMap.java")
                .key("covers").str("RouteSpeedScale, RoutePopupPlacement, SelectorWrap, MapStyle, JustBackBasemap (summary, box, world, tileZoom, touches)");
        speed(out);
        labels(out);
        power(out);
        blend(out);
        popup(out);
        wrap(out);
        style(out);
        summary(out);
        justBack(out);
        out.close('}');
        return out.toString();
    }

    // ---------------------------------------------------------------- RouteSpeedScale.of

    private static Double[] nulls(int n) { return new Double[n]; }
    private static Double[] constant(int n, double v) { Double[] a = new Double[n]; java.util.Arrays.fill(a, v); return a; }

    private static void values(ParityExport.Json out, Double[] values) {
        out.open('[');
        for (Double v : values) { if (v == null) out.nul(); else out.dbl(v); }
        out.close(']');
    }

    private static long color(int c) { return c & 0xffffffffL; }

    private static void ride(ParityExport.Json out, String name, Double[] gps, Double[] scooter) {
        RouteSpeedScale s = RouteSpeedScale.of(gps, scooter);
        out.open('{').key("name").str(name);
        out.key("gps"); values(out, gps);
        out.key("scooter"); values(out, scooter);
        out.key("source"); if (s.source == null) out.nul(); else out.str(s.source);
        out.key("top").dbl(s.topKmh).key("title").str(s.title());
        out.key("kmh").open('[');
        for (int i = -1; i <= gps.length; i++) { Double v = s.kmh(i); if (v == null) out.nul(); else out.dbl(v); }
        out.close(']');
        out.key("colors").open('[');
        for (int i = -1; i <= gps.length; i++) out.num(color(s.color(i)));
        out.close(']');
        double[] samples = {-5, 0, 0.1, 2.5, 7.4, 10, 12.5, 19.99, 20, 24.9, 25, 30, 47.5, 89, 130, Double.NaN, Double.POSITIVE_INFINITY};
        out.key("samples").open('[');
        for (double k : samples) {
            out.open('[').dbl(k).dbl(s.fraction(k)).num(color(s.color(Double.valueOf(k)))).close(']');
        }
        out.close(']');
        out.close('}');
    }

    private static void speed(ParityExport.Json out) {
        out.key("speed").open('[');
        Double[] gps = new Double[60];
        for (int i = 0; i < 60; i++) gps[i] = i < 10 ? 0.0 : i < 30 ? 10.0 : 25.0;
        ride(out, "gps only", gps, nulls(60));
        Double[] scooter = constant(60, 20.0); scooter[5] = null; scooter[6] = null;
        ride(out, "scooter preferred", gps, scooter);
        ride(out, "scooter only", nulls(20), constant(20, 15.0));
        Double[] sparse = nulls(60); for (int i = 0; i < 10; i++) sparse[i] = 18.0;
        ride(out, "sparse scooter", gps, sparse);
        Double[] half = nulls(10); for (int i = 0; i < 5; i++) half[i] = 12.0;
        ride(out, "scooter exactly half", constant(10, 14.0), half);
        ride(out, "nothing", nulls(5), nulls(5));
        ride(out, "empty", new Double[0], new Double[0]);
        ride(out, "non-finite", new Double[]{Double.NaN, Double.POSITIVE_INFINITY, 12.0}, nulls(3));
        Double[] spiky = new Double[40];
        for (int i = 0; i < 40; i++) spiky[i] = 10.0 + i % 10;
        spiky[20] = 89.0;
        ride(out, "spike", spiky, nulls(40));
        ride(out, "short spike", new Double[]{20.0, 21.0, 19.0, 20.0, 22.0, 20.0, 88.0, 21.0, 20.0, 19.0}, nulls(10));
        ride(out, "all zero", constant(30, 0.0), nulls(30));
        ride(out, "constant 20", constant(30, 20.0), nulls(30));
        ride(out, "constant 3", constant(30, 3.0), nulls(30));
        Double[] parked = new Double[100];
        for (int i = 0; i < 100; i++) parked[i] = i < 80 ? 0.0 : 15.0 + (i - 80) / 2.0;
        ride(out, "parked", parked, nulls(100));
        Double[] governed = constant(40, 25.0); for (int i = 36; i < 40; i++) governed[i] = 33.0;
        ride(out, "governed", governed, nulls(40));
        ride(out, "negative", new Double[]{-1.0, 5.0, -0.0}, nulls(3));
        ride(out, "very fast", constant(12, 400.0), nulls(12));
        Random random = new Random(4801);
        for (int r = 0; r < 40; r++) {
            int n = 1 + random.nextInt(120);
            Double[] g = new Double[n], sc = new Double[n];
            double gpsShare = random.nextDouble(), scooterShare = random.nextDouble(), cruise = 5 + random.nextDouble() * 40;
            for (int i = 0; i < n; i++) {
                if (random.nextDouble() < gpsShare) g[i] = random.nextInt(6) == 0 ? 0.0 : Math.max(0, cruise + random.nextGaussian() * 6);
                if (random.nextDouble() < scooterShare) sc[i] = random.nextInt(6) == 0 ? 0.0 : Math.round((cruise + random.nextGaussian() * 4) * 10) / 10.0;
            }
            if (random.nextInt(8) == 0 && n > 0) g[random.nextInt(n)] = 150.0;
            ride(out, "random " + r, g, sc);
        }
        out.close(']');
    }

    // ---------------------------------------------------------------- labels

    private static void labels(ParityExport.Json out) {
        out.key("labels").open('[');
        double[] speeds = {0, 0.4, 0.5, 1.5, 2.5, 10, 12.5, 15.0, 19.4, 24.14016, 24.140160000000002, 25, 30, 32.18688, 40.2336, 99.5, 120, 1234.5};
        for (double k : speeds) {
            out.open('[').dbl(k).str(RouteSpeedScale.label(k, "mi")).str(RouteSpeedScale.label(k, "km"))
                    .str(RouteSpeedScale.label(k, "dual")).str(RouteSpeedScale.label(k, "other")).close(']');
        }
        out.close(']');
        out.key("watts").open('[');
        double[] watts = {0, 1, 499.5, 500, 999.5, 1000, 1500, 2500, 9999.5, 12345.5, 20000, 1234567};
        for (double w : watts) out.open('[').dbl(w).str(RouteSpeedScale.wattsLabel(w)).close(']');
        out.close(']');
        out.key("sources").open('[');
        for (String s : new String[]{RouteSpeedScale.SCOOTER, RouteSpeedScale.GPS, "phone"}) out.open('[').str(s).str(RouteSpeedScale.sourceLabel(s)).close(']');
        out.close(']');
    }

    // ---------------------------------------------------------------- the power ramp's top

    private static double top(Double[] values, double step, double minimum, double maximum) throws Exception {
        Method m = RouteSpeedScale.class.getDeclaredMethod("top", Double[].class, double.class, double.class, double.class);
        m.setAccessible(true);
        return (Double) m.invoke(null, values, step, minimum, maximum);
    }

    /** powerTopWatts: the magnitudes of the usable watts, through top with the power steps. */
    private static double powerTop(Double[] watts) throws Exception {
        Double[] magnitudes = new Double[watts.length];
        for (int i = 0; i < watts.length; i++) {
            Double w = watts[i];
            magnitudes[i] = w != null && !w.isNaN() && !w.isInfinite() ? Math.abs(w) : null;
        }
        return top(magnitudes, RouteSpeedScale.STEP_W, RouteSpeedScale.MIN_TOP_W, RouteSpeedScale.MAX_TOP_W);
    }

    private static void power(ParityExport.Json out) throws Exception {
        out.key("power").open('[');
        List<Double[]> rides = new ArrayList<Double[]>();
        rides.add(new Double[0]);
        rides.add(nulls(4));
        rides.add(constant(20, 0.0));
        rides.add(constant(20, 800.0));
        rides.add(constant(20, 1000.0));
        rides.add(constant(20, -1200.0));
        rides.add(new Double[]{Double.NaN, Double.NEGATIVE_INFINITY, 300.0, -0.0, null});
        rides.add(constant(10, 50000.0));
        Random random = new Random(4802);
        for (int r = 0; r < 30; r++) {
            int n = 1 + random.nextInt(150);
            Double[] w = new Double[n];
            double cruise = 200 + random.nextDouble() * 3000;
            for (int i = 0; i < n; i++) {
                int kind = random.nextInt(10);
                w[i] = kind == 0 ? null : kind == 1 ? 0.0 : kind == 2 ? -random.nextDouble() * 800 : Math.round(cruise + random.nextGaussian() * cruise / 3) * 1.0;
            }
            rides.add(w);
        }
        for (Double[] w : rides) {
            out.open('['); values(out, w); out.dbl(powerTop(w)).close(']');
        }
        out.close(']');
    }

    // ---------------------------------------------------------------- blend

    private static void blend(ParityExport.Json out) {
        out.key("blend").open('[');
        int[][] pairs = {{RouteSpeedScale.LOW, RouteSpeedScale.HIGH}, {0xffe2e2e2, 0xff0072b2}, {0xffe2e2e2, 0xffd55e00}, {0xff000000, 0xffffffff}};
        double[] fractions = {-1, 0, 0.001, 0.1, 1.0 / 3, 0.5, 0.75, 0.999, 1, 2, Double.NaN};
        for (int[] pair : pairs)
            for (double f : fractions) out.open('[').num(color(pair[0])).num(color(pair[1])).dbl(f).num(color(RouteSpeedScale.blend(pair[0], pair[1], f))).close(']');
        out.close(']');
    }

    // ---------------------------------------------------------------- RoutePopupPlacement

    private static void popup(ParityExport.Json out) {
        out.key("popup").open('[');
        float[][] sizes = {{16, 44, 8}, {22.4f, 61.6f, 11.2f}};
        float[] heights = {30, 71, 94, 120.5f};
        float[] maps = {110, 120, 130, 160, 290, 300, 400};
        for (float[] s : sizes)
            for (float h : heights)
                for (float m : maps)
                    for (float py = -20; py <= m + 20; py += 2.25f) {
                        out.open('[').num(Float.floatToRawIntBits(py)).num(Float.floatToRawIntBits(h)).num(Float.floatToRawIntBits(m))
                                .num(Float.floatToRawIntBits(s[0])).num(Float.floatToRawIntBits(s[1])).num(Float.floatToRawIntBits(s[2]))
                                .num(Float.floatToRawIntBits(RoutePopupPlacement.top(py, h, m, s[0], s[1], s[2])))
                                .bool(RoutePopupPlacement.clearOfPoint(py, h, m, s[0], s[1], s[2])).close(']');
                    }
        out.close(']');
    }

    // ---------------------------------------------------------------- SelectorWrap

    private static void wrap(ParityExport.Json out) {
        out.key("wrap").open('[');
        Random random = new Random(4803);
        for (int c = 0; c < 400; c++) {
            int count = random.nextInt(7), natural = random.nextInt(900), available = random.nextInt(700) + (c % 5 == 0 ? -5 : 1),
                    word = random.nextInt(260) - (c % 9 == 0 ? 10 : 0);
            int columns = SelectorWrap.columns(count, natural, available, word);
            out.open('[').num(count).num(natural).num(available).num(word).bool(SelectorWrap.oneRow(natural, available)).num(columns)
                    .num(SelectorWrap.balancedColumns(count, natural, available, word)).num(SelectorWrap.rows(count, columns)).close(']');
        }
        out.close(']');
    }

    // ---------------------------------------------------------------- MapStyle

    private static void style(ParityExport.Json out) {
        out.key("style").open('{');
        out.key("states").open('[');
        for (String stored : new String[]{null, "dark", "light", "Dark", "", "auto"})
            for (boolean theme : new boolean[]{false, true}) {
                out.open('[');
                if (stored == null) out.nul(); else out.str(stored);
                out.bool(theme).bool(MapStyle.dark(stored, theme)).bool(MapStyle.picked(stored)).str(MapStyle.flipped(stored, theme)).close(']');
            }
        out.close(']');
        out.key("pick").open('[').str(MapStyle.pick(false)).str(MapStyle.pick(true)).close(']');
        out.key("shown").open('[');
        for (boolean rides : new boolean[]{false, true}) for (boolean card : new boolean[]{false, true})
            out.open('[').bool(rides).bool(card).bool(MapStyle.shown(rides, card)).close(']');
        out.close(']');
        out.key("beside").open('[');
        Random random = new Random(4804);
        for (int c = 0; c < 300; c++) {
            int width = random.nextInt(500) - 10, gap = random.nextInt(20), inset = random.nextInt(8), half = (width - gap - inset) / 2;
            int basemap = c % 3 == 0 ? half + random.nextInt(3) - 1 : random.nextInt(260), style = c % 4 == 0 ? half + random.nextInt(3) - 1 : random.nextInt(260);
            out.open('[').num(width).num(gap).num(inset).num(basemap).num(style).bool(MapStyle.beside(width, gap, inset, basemap, style)).close(']');
        }
        out.close(']');
        out.close('}');
    }

    // ---------------------------------------------------------------- JustBackBasemap.summary

    private static void summary(ParityExport.Json out) {
        out.key("summary").open('[');
        for (boolean rides : new boolean[]{false, true}) for (boolean card : new boolean[]{false, true})
            out.open('[').bool(rides).bool(card).str(JustBackBasemap.summary(rides, card, "Apple Maps", "Off", "Last ride")).close(']');
        out.close(']');
    }

    // ---------------------------------------------------------------- JustBackBasemap geometry

    private static void justBack(ParityExport.Json out) {
        Random random = new Random(4807);
        out.key("justBack").open('{');
        out.key("boxes").open('[');
        for (int c = 0; c < 120; c++) {
            int n = c % 10 == 0 ? 1 : 2 + random.nextInt(63);
            double[] lat = new double[n], lon = new double[n];
            double lat0 = random.nextDouble() * 170 - 85, lon0 = c % 7 == 0 ? 179.99 : random.nextDouble() * 360 - 180;
            for (int i = 0; i < n; i++) {
                lat[i] = Math.max(-90, Math.min(90, lat0 + random.nextGaussian() * 0.01));
                double l = lon0 + random.nextGaussian() * 0.01;
                lon[i] = l > 180 ? l - 360 : l < -180 ? l + 360 : l;
            }
            out.open('[').open('[');
            for (double v : lat) out.dbl(v);
            out.close(']').open('[');
            for (double v : lon) out.dbl(v);
            out.close(']').open('[');
            for (double v : JustBackBasemap.box(lat, lon)) out.dbl(v);
            out.close(']').close(']');
        }
        out.close(']');
        out.key("world").open('[');
        for (int c = 0; c < 200; c++) {
            float w = c % 9 == 0 ? 0 : random.nextFloat(), h = c % 11 == 0 ? 0 : random.nextFloat();
            float scale = c % 13 == 0 ? 0 : 20 + random.nextFloat() * 400;
            double west = random.nextDouble(), north = random.nextDouble(), across = c % 5 == 0 ? 0 : random.nextDouble() * 1e-3, down = random.nextDouble() * 1e-3;
            double[] box = {west, north, west + across, north + down};
            float[] outline = {w, h};
            double world = JustBackBasemap.world(outline, box, scale, 128);
            out.open('[').num(Float.floatToRawIntBits(w)).num(Float.floatToRawIntBits(h)).num(Float.floatToRawIntBits(scale));
            for (double v : box) out.dbl(v);
            out.dbl(world).num(JustBackBasemap.tileZoom(world, 128, 19)).close(']');
        }
        out.close(']');
        out.key("zoom").open('[');
        for (int c = 0; c < 200; c++) {
            double world = c % 17 == 0 ? 0 : 128 * Math.pow(2, random.nextDouble() * 26 - 1);
            int max = 14 + random.nextInt(6);
            out.open('[').dbl(world).num(max).num(JustBackBasemap.tileZoom(world, 128, max)).close(']');
        }
        out.close(']');
        out.key("touches").open('[');
        for (int c = 0; c < 400; c++) {
            int n = 2 + random.nextInt(30);
            float[] outline = new float[2 + 2 * n];
            outline[0] = random.nextFloat(); outline[1] = random.nextFloat();
            for (int i = 2; i < outline.length; i++) outline[i] = random.nextFloat();
            float ox = random.nextFloat() * 40, oy = random.nextFloat() * 40, scale = 50 + random.nextFloat() * 250;
            float left = 100 + random.nextFloat() * 200, top = 40 + random.nextFloat() * 160;
            float[] rect = {left, top, left + 48, top + 48};
            boolean hit = JustBackBasemap.touches(outline, ox, oy, scale, rect, 7);
            out.open('[').open('[');
            for (float v : outline) out.num(Float.floatToRawIntBits(v));
            out.close(']').num(Float.floatToRawIntBits(ox)).num(Float.floatToRawIntBits(oy)).num(Float.floatToRawIntBits(scale));
            for (float v : rect) out.num(Float.floatToRawIntBits(v));
            out.bool(hit).close(']');
        }
        out.close(']');
        out.close('}');
    }
}
