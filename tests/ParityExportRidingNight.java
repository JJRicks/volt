package com.jjricks.volt;

import java.io.ByteArrayInputStream;
import java.io.InputStreamReader;
import java.io.StringReader;
import java.lang.reflect.Constructor;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Paths;
import java.time.LocalDate;
import java.time.LocalDateTime;
import java.time.ZoneId;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import java.util.Random;
import java.util.TreeMap;

/**
 * The iPhone parity kit's golden cases for riding mode's night, frames, brightness and small rules
 * (ios/Parity/riding-night-v1.json; ios/README.md, "Parity kit").
 *
 * - "sun": SunTimes.day for public city coordinates and their zones over two years, the DST days and Apia's skipped day;
 *   altitude at random instants; the nights between horizon crossings.
 * - "schedule": NightSchedule.state for every mode and schedule over scripted wall times across both DST changes, an
 *   overnight custom window, a window inside a DST gap, polar day and polar night; the moon button's override.
 * - "places": NightPlaces.zones over the bundled table and a damaged one; firstFix over synthetic journals.
 * - "brightness": BrightnessCurve, its Smoother, RidingBrightness scripts with the store and window recorded.
 * - "vision": NightVision and NightFade.
 * - "frames": RidingFrames' ring, trace, record disc and picker sheet.
 * - "small": RidingClockSeconds, RidingAlert, RecordingPill, RidingDisc, RidingPowerCue, RidingBurnIn, ReadingSpan.
 *
 * Synthetic data only: city centres, made-up journals.
 */
final class ParityExportRidingNight {
    private ParityExportRidingNight() {}

    static String build() throws Exception {
        ParityExport.Json out = new ParityExport.Json();
        out.open('{');
        out.key("format").str("volt-parity").key("version").num(ParityExport.VERSION).key("generator").str("tests/ParityExportRidingNight.java")
                .key("covers").str("SunTimes, NightSchedule, NightPlaces, BrightnessCurve, RidingBrightness, NightVision, NightFade, "
                        + "RidingFrames, RidingClockSeconds, RidingAlert, RecordingPill, RidingDisc, RidingPowerCue, RidingBurnIn, ReadingSpan");
        sun(out);
        schedule(out);
        places(out);
        brightness(out);
        vision(out);
        frames(out);
        small(out);
        out.close('}');
        return out.toString();
    }

    /** City centres (public coordinates) with their zones; the last puts Boise's coordinates in Tokyo's zone. */
    static final Object[][] PLACES = {
            {"boise", 43.6, -116.2, "America/Boise"},
            {"tromso", 69.6, 18.9, "Europe/Oslo"},
            {"longyearbyen", 78.2, 15.6, "Arctic/Longyearbyen"},
            {"sydney", -33.9, 151.2, "Australia/Sydney"},
            {"lord-howe", -31.6, 159.1, "Australia/Lord_Howe"},
            {"kathmandu", 27.7, 85.3, "Asia/Kathmandu"},
            {"quito", -0.2, -78.5, "America/Guayaquil"},
            {"mcmurdo", -77.8, 166.7, "Antarctica/McMurdo"},
            {"apia", -13.8, -171.8, "Pacific/Apia"},
            {"london", 51.5, -0.1, "Europe/London"},
            {"chatham", -44.0, -176.6, "Pacific/Chatham"},
            {"wrong-zone", 43.6, -116.2, "Asia/Tokyo"},
    };

    private static void place(ParityExport.Json out, Object[] p) {
        out.str((String) p[0]).dbl((Double) p[1]).dbl((Double) p[2]).str((String) p[3]);
    }

    // ---------------------------------------------------------------- sun

    private static void sun(ParityExport.Json out) {
        out.key("sun").open('{');
        List<LocalDate> dates = new ArrayList<>();
        for (LocalDate d = LocalDate.of(2026, 1, 1); d.isBefore(LocalDate.of(2028, 1, 1)); d = d.plusDays(5)) dates.add(d);
        String[] extra = {"2026-03-08", "2026-11-01", "2026-03-29", "2026-10-25", "2026-04-05", "2026-10-04", "2026-06-21",
                "2026-12-21", "2026-07-26", "2026-07-27", "2011-12-29", "2011-12-30", "2011-12-31", "2024-02-29"};
        for (String e : extra) dates.add(LocalDate.parse(e));
        // [place..., epochDay, kind, riseMs, setMs]
        out.key("days").open('[');
        for (Object[] p : PLACES) {
            ZoneId zone = ZoneId.of((String) p[3]);
            for (LocalDate d : dates) {
                SunTimes.Day day = SunTimes.day(d, zone, (Double) p[1], (Double) p[2]);
                out.open('['); place(out, p);
                out.num(d.toEpochDay()).str(day.kind.name()).num(day.riseMs).num(day.setMs);
                out.close(']');
            }
        }
        out.close(']');
        Random random = new Random(2312);
        out.key("altitude").open('[');
        for (int i = 0; i < 600; i++) {
            double lat = random.nextDouble() * 180 - 90, lon = random.nextDouble() * 360 - 180;
            long t = 1_700_000_000_000L + (long) (random.nextDouble() * 4e10);
            // In micro-degrees: Math.sin and friends may round a last bit differently from one JVM run to the next (JIT
            // intrinsics against the interpreter), so the raw double isn't a stable golden value.
            out.open('[').num(t).dbl(lat).dbl(lon).num(Math.round(SunTimes.altitude(t, lat, lon) * 1e6)).close(']');
        }
        out.close(']');
        out.key("nights").open('[');
        for (Object[] p : PLACES) {
            for (int k = 0; k < 8; k++) {
                long from = LocalDate.of(2026, 1, 1).plusDays(46L * k).atStartOfDay(ZoneId.of("UTC")).toInstant().toEpochMilli();
                long to = from + 5 * 86_400_000L;
                out.open('['); place(out, p); out.num(from).num(to).open('[');
                for (long[] n : SunTimes.nights(from, to, (Double) p[1], (Double) p[2])) out.num(n[0]).num(n[1]);
                out.close(']').close(']');
            }
        }
        out.close(']');
        out.close('}');
    }

    // ---------------------------------------------------------------- schedule

    /** [mode, schedule, startMin, endMin] */
    static final Object[][] CONFIGS = {
            {"off", "sun", -1, -1}, {"on", "sun", -1, -1}, {null, null, -1, -1}, {"weird", "custom", 1, 2},
            {"scheduled", "sun", -1, -1}, {"scheduled", null, -1, -1},
            {"scheduled", "custom", 20 * 60, 7 * 60}, {"scheduled", "custom", 7 * 60, 20 * 60},
            {"scheduled", "custom", 600, 600}, {"scheduled", "custom", -1, 1440}, {"scheduled", "custom", 23 * 60 + 30, 30},
            {"scheduled", "custom", 2 * 60 + 30, 3 * 60 + 30}, {"scheduled", "custom", 60 + 30, 2 * 60 + 15},
    };

    private static void schedule(ParityExport.Json out) {
        out.key("schedule").open('{');
        // Wall times: across the US and EU DST days, midsummer and midwinter, every 37 minutes for two days, in each zone.
        String[] starts = {"2026-03-07T12:00", "2026-10-31T12:00", "2026-03-28T12:00", "2026-10-24T12:00", "2026-04-04T12:00",
                "2026-06-20T12:00", "2026-12-20T12:00", "2026-07-26T12:00", "2026-01-15T12:00"};
        out.key("states").open('[');
        int count = 0;
        for (Object[] p : PLACES) {
            ZoneId zone = ZoneId.of((String) p[3]);
            NightSchedule.Place[] where = {
                    new NightSchedule.Place((Double) p[1], (Double) p[2], NightSchedule.Source.RIDE),
                    new NightSchedule.Place((Double) p[1], (Double) p[2], NightSchedule.Source.ZONE), null};
            for (String s : starts) {
                long at = LocalDateTime.parse(s).atZone(zone).toInstant().toEpochMilli();
                for (int step = 0; step < 78; step += 3) {
                    long now = at + step * 37 * 60_000L;
                    for (int c = 0; c < CONFIGS.length; c++) {
                        Object[] config = CONFIGS[c];
                        // The sun configs with a ride and a zone place and none; the rest with the ride place only.
                        boolean sunConfig = c >= 4 && c <= 5;
                        int places = sunConfig ? 3 : 1;
                        if (!sunConfig && step % 6 != 0) continue;
                        for (int w = 0; w < places; w++) {
                            NightSchedule.State st = NightSchedule.state((String) config[0], (String) config[1], (Integer) config[2],
                                    (Integer) config[3], where[w], zone, now);
                            out.open('[').str((String) p[3]).num(c).num(w).num(now);
                            out.bool(st.night).num(st.nextMs);
                            if (st.source == null) out.nul(); else out.str(st.source.name());
                            if (st.today == null) out.nul(); else out.str(st.today.name());
                            out.close(']');
                            count++;
                        }
                    }
                }
            }
        }
        out.close(']');
        out.key("configs").open('[');
        for (Object[] c : CONFIGS) {
            out.open('[');
            if (c[0] == null) out.nul(); else out.str((String) c[0]);
            if (c[1] == null) out.nul(); else out.str((String) c[1]);
            out.num((Integer) c[2]).num((Integer) c[3]).close(']');
        }
        out.close(']');
        out.key("places").open('[');
        for (Object[] p : PLACES) { out.open('['); place(out, p); out.close(']'); }
        out.close(']');
        // The moon button: a tap's override, then shown and wake at instants before, at and after its end.
        out.key("override").open('[');
        Random random = new Random(77);
        for (int i = 0; i < 400; i++) {
            boolean night = random.nextBoolean();
            long next = random.nextInt(4) == 0 ? -1 : 1_000_000L + random.nextInt(1_000_000);
            NightSchedule.State st = new NightSchedule.State(night, next, NightSchedule.Source.RIDE, SunTimes.Day.Kind.NORMAL);
            boolean shownNow = random.nextBoolean();
            NightSchedule.Override o = random.nextInt(5) == 0 ? null : NightSchedule.tap(st, shownNow);
            if (o != null && random.nextInt(3) == 0) o = new NightSchedule.Override(o.night, 500_000L + random.nextInt(1_500_000));
            out.open('[').bool(night).num(next).bool(shownNow);
            if (o == null) out.nul().nul(); else out.bool(o.night).num(o.untilMs);
            for (long now : new long[]{0, 999_999, next, next + 1, o == null ? 5 : o.untilMs - 1, o == null ? 6 : o.untilMs}) {
                out.num(now).bool(NightSchedule.shown(st, o, now)).num(NightSchedule.wake(st, o, now));
            }
            out.close(']');
        }
        out.close(']');
        out.key("count").num(count);
        out.close('}');
    }

    // ---------------------------------------------------------------- places

    private static void places(ParityExport.Json out) throws Exception {
        out.key("places").open('{');
        String bundled = new String(Files.readAllBytes(Paths.get("res/raw/tz_coords.txt")), StandardCharsets.UTF_8);
        Map<String, double[]> table = NightPlaces.zones(new StringReader(bundled));
        TreeMap<String, double[]> sorted = new TreeMap<>(table);
        out.key("bundledCount").num(table.size());
        out.key("bundled").open('[');
        for (Map.Entry<String, double[]> e : sorted.entrySet()) {
            NightSchedule.Place p = NightPlaces.zone(table, e.getKey());
            out.open('[').str(e.getKey()).dbl(p.latitude).dbl(p.longitude).close(']');
        }
        out.close(']');
        String damaged = "# comment\n\nA/One 10.5 20.25\nA/Two 91 0\nA/Three 0 181\nA/Four x 1\nA/Five 1 2 3\n  A/Six   -45.04   170.06  \n"
                + "A/Seven\t1e1\t-2.5\nA/One 11 21\nA/Eight NaN 0\nA/Nine +5 -0\n";
        Map<String, double[]> small = NightPlaces.zones(new StringReader(damaged));
        out.key("damaged").str(damaged).key("damagedParsed").open('[');
        for (Map.Entry<String, double[]> e : new TreeMap<>(small).entrySet())
            out.open('[').str(e.getKey()).dbl(e.getValue()[0]).dbl(e.getValue()[1]).close(']');
        out.close(']');
        String[] journals = {
                "",
                "START,1\nGPS,1,2,43.61234,-116.21234,12\n",
                "GPS,1,2,0,0,5\nGPS,1,2,43.6,-116.2,250\nGPS,1,2,43.66,-116.24,199.9\n",
                "GPS,1,2,95,0,5\nGPS,1,2,10,190,5\nGPS,1,2,x,1,5\nGPS,1,2,1,1\nGPS,1,2,-33.86,151.21,NaN\nGPS,1,2,-33.86,151.21,-1\nGPS,1,2,-33.86,151.21,0\n",
                "gps,1,2,1,1,1\r\nGPS,1,2,69.649,18.955,3\r\n",
                "GPS,,,51.5074,-0.1278,8,extra,fields\n",
                "GPS,1,2,0.04,-0.04,1\n",
                "GPS,1,2,-0.05,0,1\n",
        };
        out.key("firstFix").open('[');
        for (String j : journals) {
            NightSchedule.Place p = NightPlaces.firstFix(new ByteArrayInputStream(j.getBytes(StandardCharsets.UTF_8)));
            out.open('[').str(j);
            if (p == null) out.nul().nul(); else out.dbl(p.latitude).dbl(p.longitude);
            out.close(']');
        }
        // A fix after the first 256 KB is not read.
        StringBuilder longJournal = new StringBuilder();
        while (longJournal.length() < NightPlaces.READ_BYTES + 100) longJournal.append("SPEED,1,2,3,4,5,6,7,8,9\n");
        longJournal.append("GPS,1,2,43.6,-116.2,5\n");
        NightSchedule.Place late = NightPlaces.firstFix(new ByteArrayInputStream(longJournal.toString().getBytes(StandardCharsets.UTF_8)));
        out.open('[').str("long").bool(late == null).close(']');
        out.close(']');
        // Place rounding to 0.1 degree.
        out.key("round").open('[');
        Random random = new Random(5);
        for (int i = 0; i < 300; i++) {
            double d = i < 10 ? new double[]{0.05, -0.05, 0.15, -0.15, 0.25, 43.649999, -116.25, 89.95, -179.95, 0}[i]
                    : random.nextDouble() * 360 - 180;
            out.open('[').dbl(d).dbl(NightSchedule.round(d)).close(']');
        }
        out.close(']');
        out.close('}');
    }

    // ---------------------------------------------------------------- brightness

    static final class MemoryStore implements RidingBrightness.Store {
        final TreeMap<String, Object> map = new TreeMap<>();
        @Override public String getString(String key, String fallback) { Object v = map.get(key); return v instanceof String ? (String) v : fallback; }
        @Override public float getFloat(String key, float fallback) { Object v = map.get(key); return v instanceof Float ? (Float) v : fallback; }
        @Override public boolean contains(String key) { return map.containsKey(key); }
        @Override public void putString(String key, String value) { map.put(key, value); }
        @Override public void putFloat(String key, float value) { map.put(key, value); }
        @Override public void remove(String key) { map.remove(key); }
    }

    private static void store(ParityExport.Json out, MemoryStore store) {
        out.open('[');
        for (Map.Entry<String, Object> e : store.map.entrySet()) {
            out.str(e.getKey());
            if (e.getValue() instanceof Float) out.dbl((Float) e.getValue()); else out.str((String) e.getValue());
        }
        out.close(']');
    }

    private static final float[] LUX = {Float.NaN, -1, 0, 0.5f, 1, 9.99f, 10, 10.01f, 30, 49.9f, 50, 120, 199, 200, 500, 999,
            1000, 2500, 4999, 5000, 12000, 19999, 20000, 50000, 120000, Float.POSITIVE_INFINITY};

    private static void brightness(ParityExport.Json out) {
        out.key("brightness").open('{');
        out.key("lux").open('[');
        for (float lux : LUX) out.open('[').dbl(lux).num(BrightnessCurve.band(lux)).dbl(BrightnessCurve.base(lux)).close(']');
        out.close(']');
        out.key("levels").open('[');
        for (int n = -2; n <= 12; n++) out.open('[').num(n).dbl(BrightnessCurve.level(n)).close(']');
        out.close(']');
        out.key("notches").open('[');
        for (int i = -5; i <= 110; i++) {
            float level = i / 100f;
            out.open('[').dbl(level).num(BrightnessCurve.notch(level)).dbl(BrightnessCurve.clamp(level)).close(']');
        }
        out.open('[').dbl(Float.NaN).num(BrightnessCurve.notch(Float.NaN)).dbl(BrightnessCurve.clamp(Float.NaN)).close(']');
        out.close(']');
        Random random = new Random(41);
        // Curve corrections: [lux, notch] pairs, then target over LUX, offsets, learned.
        out.key("curves").open('[');
        for (int s = 0; s < 40; s++) {
            BrightnessCurve curve = new BrightnessCurve();
            out.open('[').open('[');
            int ops = 1 + random.nextInt(6);
            for (int i = 0; i < ops; i++) {
                float lux = LUX[2 + random.nextInt(LUX.length - 3)];
                int notch = random.nextInt(13) - 1;
                if (random.nextInt(8) == 0) {
                    int band = random.nextInt(9) - 1;
                    float offset = random.nextFloat() * 3 - 1.5f;
                    curve.restore(band, offset);
                    out.str("restore").num(band).dbl(offset);
                }
                else if (random.nextInt(10) == 0) { curve.reset(); out.str("reset"); }
                else { curve.correct(lux, notch); out.dbl(lux).num(notch); }
            }
            out.close(']').open('[');
            for (float lux : LUX) out.dbl(curve.target(lux));
            out.close(']').open('[');
            for (int b = 0; b < BrightnessCurve.BANDS; b++) out.dbl(curve.offset(b)).bool(curve.learned(b));
            out.close(']').close(']');
        }
        out.close(']');
        // Restore operations are random above; replay needs their arguments, so they get their own fixed list.
        out.key("restores").open('[');
        float[][] restores = {{0, 0.3f}, {6, -0.7f}, {3, 1.2f}, {3, -1.5f}, {-1, 0.2f}, {7, 0.2f}, {2, Float.NaN}, {4, Float.POSITIVE_INFINITY}};
        BrightnessCurve restored = new BrightnessCurve();
        for (float[] r : restores) {
            restored.restore((int) r[0], r[1]);
            out.open('[').num((int) r[0]).dbl(r[1]);
            for (int b = 0; b < BrightnessCurve.BANDS; b++) out.dbl(restored.offset(b)).bool(restored.learned(b));
            out.close(']');
        }
        out.close(']');
        // Smoother: [target, now] → shown, goal, settled.
        out.key("smoother").open('[');
        for (int s = 0; s < 30; s++) {
            BrightnessCurve.Smoother smoother = new BrightnessCurve.Smoother();
            long now = 1_000_000L * s;
            out.open('[');
            for (int i = 0; i < 40; i++) {
                now += random.nextInt(4) == 0 ? 0 : random.nextInt(1500);
                boolean jump = random.nextInt(15) == 0;
                float target = random.nextInt(6) == 0 ? (random.nextBoolean() ? 0 : 2) : random.nextFloat();
                float shown = jump ? smoother.jump(target, now) : smoother.update(target, now);
                out.bool(jump).dbl(target).num(now).dbl(shown).dbl(smoother.goal()).bool(smoother.settled());
            }
            out.close(']');
        }
        out.close(']');
        // RidingBrightness scripts: the stored mode and bands, a sensor or none, then ops; after each, the window's calls,
        // the notch, the applied level and the store.
        out.key("scripts").open('[');
        String[] modes = {null, "phone", "auto", "fixed", "nonsense"};
        for (int s = 0; s < 60; s++) {
            MemoryStore store = new MemoryStore();
            String mode = modes[s % modes.length];
            if (mode != null) store.putString(RidingBrightness.MODE_KEY, mode);
            if (s % 3 == 0) store.putFloat(RidingBrightness.BAND_KEYS[random.nextInt(7)], random.nextFloat() - 0.5f);
            if (s % 4 == 0) store.putFloat(RidingBrightness.FIXED_KEY, random.nextFloat());
            boolean sensor = s % 7 != 3;
            out.open('{').key("sensor").bool(sensor).key("store");
            store(out, store);
            List<Float> calls = new ArrayList<>();
            RidingBrightness b = new RidingBrightness(store, calls::add, sensor);
            out.key("mode").str(b.mode()).key("ops").open('[');
            long now = 5_000;
            for (int i = 0; i < 30; i++) {
                now += random.nextInt(900);
                int op = random.nextInt(10);
                calls.clear();
                Object result;
                float lux = 0; int arg = 0;
                if (i == 0) { op = -1; b.start(now); result = null; }
                else if (op < 4) { lux = random.nextInt(8) == 0 ? -3 : LUX[2 + random.nextInt(LUX.length - 3)]; result = b.light(lux, now); }
                else if (op < 6) result = b.tick(now);
                else if (op < 8) { arg = random.nextBoolean() ? 1 : -1; b.step(arg, now); result = null; }
                else if (op == 8) { arg = random.nextInt(14) - 2; b.choose(arg, now); result = null; }
                else { if (random.nextBoolean()) { b.stop(); op = 10; } else { b.start(now); op = 11; } result = null; }
                out.open('[').num(op).num(now).dbl(lux).num(arg);
                if (result == null) out.nul(); else out.bool((Boolean) result);
                out.open('[');
                for (float c : calls) out.dbl(c);
                out.close(']').num(b.notch()).dbl(b.applied());
                store(out, store);
                out.close(']');
            }
            out.close(']').close('}');
        }
        out.close(']');
        out.close('}');
    }

    // ---------------------------------------------------------------- vision

    private static void vision(ParityExport.Json out) {
        out.key("vision").open('{');
        float[] days = {Float.NaN, -1, 0, 0.005f, 0.01f, 0.2f, 0.35f, 0.5f, 0.9f, 1, 1.5f, Float.POSITIVE_INFINITY};
        float[] amounts = {Float.NaN, -0.5f, 0, 0.1f, 0.25f, 0.5f, 0.75f, 0.999f, 1, 1.2f};
        out.key("level").open('[');
        for (float d : days) out.open('[').dbl(d).dbl(NightVision.level(d)).close(']');
        out.close(']');
        out.key("fade").open('[');
        for (float d : days) for (float a : amounts) out.open('[').dbl(d).dbl(a).dbl(NightFade.level(d, a)).close(']');
        out.close(']');
        out.key("matrix").open('[');
        for (float a : amounts) {
            out.open('[').dbl(a).dbl(NightFade.clamp(a));
            for (float m : NightFade.matrix(a)) out.dbl(m);
            out.close(']');
        }
        out.close(']');
        out.key("between").open('[');
        for (float from : new float[]{0, 0.3f, 1}) for (float to : new float[]{0, 0.7f, 1}) for (float p : amounts)
            out.open('[').dbl(from).dbl(to).dbl(p).dbl(NightFade.between(from, to, p)).close(']');
        out.close(']');
        out.key("instant").open('[');
        for (float s : new float[]{Float.NaN, -1, 0, 0.5f, 1, 10, Float.POSITIVE_INFINITY}) out.open('[').dbl(s).bool(NightFade.instant(s)).close(']');
        out.close(']');
        out.key("filter").open('[');
        Random random = new Random(9);
        for (int i = 0; i < 300; i++) {
            int r = i < 8 ? (i & 1) * 255 : random.nextInt(256), g = i < 8 ? (i >> 1 & 1) * 255 : random.nextInt(256),
                    b = i < 8 ? (i >> 2 & 1) * 255 : random.nextInt(256);
            int[] f = NightVision.filter(r, g, b);
            out.open('[').num(r).num(g).num(b);
            for (int v : f) out.num(v);
            out.close(']');
        }
        out.close(']');
        out.close('}');
    }

    // ---------------------------------------------------------------- frames

    private static Constructor<RidingValues.TracePoint> traceConstructor;
    static RidingValues.TracePoint point(long t, double value, boolean gap) throws Exception {
        if (traceConstructor == null) {
            traceConstructor = RidingValues.TracePoint.class.getDeclaredConstructor(long.class, double.class, boolean.class, boolean.class, boolean.class);
            traceConstructor.setAccessible(true);
        }
        return traceConstructor.newInstance(t, value, gap, false, false);
    }

    private static final Double[] SPEEDS = {null, Double.NaN, Double.NEGATIVE_INFINITY, -5.0, 0.0, 0.5, 1.609, 1.61, 6.4, 6.437, 6.5,
            20.0, 29.99, 30.0, 32.187, 32.19, 40.0, 48.28, 48.3, 55.5, 99.9, 1e6, Double.POSITIVE_INFINITY};

    private static void frames(ParityExport.Json out) throws Exception {
        out.key("frames").open('{');
        String[] units = {"km", "mi", null, "other"};
        out.key("ring").open('[');
        for (String u : units) for (Double kmh : SPEEDS) {
            double top = RidingFrames.ringTop(kmh, u);
            float share = RidingFrames.share(kmh == null ? null : RidingFocus.distance(kmh, u), top);
            out.open('[');
            if (u == null) out.nul(); else out.str(u);
            if (kmh == null) out.nul(); else out.dbl(kmh);
            out.dbl(top).dbl(share).dbl(RidingFrames.ringAngle(share));
            if (kmh != null) out.dbl(RidingFrames.speedY(kmh, top, u)); else out.nul();
            out.close(']');
        }
        out.close(']');
        out.key("share").open('[');
        double[] tops = {Double.NaN, -1, 0, 1e-9, 20, 30, 35, 1e300};
        for (Double v : SPEEDS) for (double top : tops) {
            out.open('[');
            if (v == null) out.nul(); else out.dbl(v);
            out.dbl(top).dbl(RidingFrames.share(v, top)).close(']');
        }
        out.close(']');
        out.key("angle").open('[');
        for (float s : new float[]{Float.NaN, -1, 0, 0.25f, 0.5f, 0.999f, 1, 2}) out.open('[').dbl(s).dbl(RidingFrames.ringAngle(s)).close(']');
        out.close(']');
        out.key("x").open('[');
        long now = 10_000_000L;
        for (long t : new long[]{Long.MIN_VALUE / 4, 0, now - 120_000, now - 60_001, now - 60_000, now - 59_999, now - 30_000, now - 1, now, now + 1, now + 60_000})
            out.open('[').num(t).num(now).dbl(RidingFrames.x(t, now)).close(']');
        out.close(']');
        out.key("powerY").open('[');
        double[][] scales = {{1000, 500}, {1250, 750}, {3000, 250}};
        double[] watts = {Double.NaN, Double.NEGATIVE_INFINITY, -2000, -500, -250, -1, -0.0, 0, 1, 250, 999, 1000, 1500, 5000, Double.POSITIVE_INFINITY};
        for (double[] s : scales) for (double w : watts)
            out.open('[').dbl(s[0]).dbl(s[1]).dbl(w).dbl(RidingFrames.powerY(w, new RidingValues.PowerScale(s[0], s[1]))).close(']');
        out.close(']');
        // Trace runs and the fastest speed: points with gaps.
        out.key("trace").open('[');
        Random random = new Random(1);
        for (int s = 0; s < 40; s++) {
            List<RidingValues.TracePoint> points = new ArrayList<>();
            int n = random.nextInt(12);
            long t = 1_000_000;
            for (int i = 0; i < n; i++) {
                t += 200 + random.nextInt(3000);
                points.add(point(t, random.nextInt(6) == 0 ? -random.nextDouble() * 40 : random.nextDouble() * 60, random.nextInt(4) == 0));
            }
            Double also = random.nextInt(3) == 0 ? null : random.nextInt(5) == 0 ? Double.NaN : random.nextDouble() * 50;
            out.open('[').open('[');
            for (RidingValues.TracePoint p : points) out.num(p.t).dbl(p.value).bool(p.gapBefore);
            out.close(']');
            if (also == null) out.nul(); else out.dbl(also);
            Double fastest = RidingFrames.fastest(points, also);
            if (fastest == null) out.nul(); else out.dbl(fastest);
            out.open('[');
            for (List<RidingValues.TracePoint> run : RidingFrames.runs(points)) out.num(run.size());
            out.close(']').close(']');
        }
        out.close(']');
        out.key("record").open('[');
        for (int bits = 0; bits < 32; bits++) {
            boolean connected = (bits & 1) != 0, shown = (bits & 2) != 0, recording = (bits & 4) != 0, ready = (bits & 8) != 0, stop = (bits & 16) != 0;
            out.open('[').num(bits).num(RidingFrames.recordAction(connected, shown, recording, ready, stop))
                    .bool(RidingFrames.recordEnabled(recording, ready, stop)).close(']');
        }
        out.close(']');
        out.key("lead").open('[');
        for (int bits = 0; bits < 8; bits++)
            out.open('[').num(bits).num(RecorderTap.lead((bits & 1) != 0, (bits & 2) != 0, (bits & 4) != 0)).close(']');
        out.close(']');
        out.key("still").open('[');
        for (Double v : SPEEDS) for (boolean st : new boolean[]{false, true}) {
            out.open('[');
            if (v == null) out.nul(); else out.dbl(v);
            out.bool(st).bool(RidingFrames.slow(st, v)).bool(RidingFrames.still(st, v));
            Double m = RidingFrames.menuKmh(st, v);
            if (m == null) out.nul(); else out.dbl(m);
            out.close(']');
        }
        out.close(']');
        // The tune menu's speed with Faster live readings (Android #1022): the push peak, or the faster speed while it is fresh
        // and higher, as the stillness gates take it (RidingFrames.menuKmh's five-argument form is exactly this).
        out.key("menuFast").open('[');
        for (Double peak : new Double[]{null, 0.0, 3.0, 6.437, 9.0}) for (Double fast : new Double[]{null, 0.0, 2.5, 7.0, 12.0})
            for (long fastMs : new long[]{-1, 1_000}) for (long atMs : new long[]{900, 1_000, 2_500, 2_501}) for (boolean c : new boolean[]{false, true}) {
                Double m = RidingFrames.menuKmh(c, RidingValues.gateKmh(peak, fast, fastMs, null, -1, atMs));
                out.open('[').bool(c);
                if (peak == null) out.nul(); else out.dbl(peak);
                if (fast == null) out.nul(); else out.dbl(fast);
                out.num(fastMs).num(atMs);
                if (m == null) out.nul(); else out.dbl(m);
                out.close(']');
            }
        out.close(']');
        // Picker sheet scripts: op codes 0 open(allowed) 1 open(not allowed) 2 dismissed 3 update(speed) 4 accept(speed) 5 close.
        out.key("picker").open('[');
        for (int s = 0; s < 40; s++) {
            RidingFrames.PickerSheet sheet = new RidingFrames.PickerSheet();
            out.open('[');
            for (int i = 0; i < 12; i++) {
                int op = random.nextInt(i == 11 ? 6 : 5);
                Double speed = SPEEDS[random.nextInt(SPEEDS.length)];
                boolean result;
                switch (op) {
                    case 0: result = sheet.open(true); break;
                    case 1: result = sheet.open(false); break;
                    case 2: sheet.dismissed(); result = false; break;
                    case 3: result = sheet.update(speed); break;
                    case 4: result = sheet.accept(speed); break;
                    default: result = sheet.close(); break;
                }
                out.num(op);
                if (speed == null) out.nul(); else out.dbl(speed);
                out.bool(result).bool(sheet.isOpen());
            }
            out.close(']');
        }
        out.close(']');
        out.close('}');
    }

    // ---------------------------------------------------------------- small rules

    private static void small(ParityExport.Json out) {
        out.key("small").open('{');
        Random random = new Random(3);
        out.key("clockDelay").open('[');
        for (long w : new long[]{Long.MIN_VALUE + 1, -1001, -1000, -999, -1, 0, 1, 984, 985, 999, 1000, 1_764_000_000_123L, Long.MAX_VALUE})
            out.open('[').num(w).num(RidingClockSeconds.delayMs(w)).close(']');
        for (int i = 0; i < 50; i++) { long w = random.nextLong() / 4; out.open('[').num(w).num(RidingClockSeconds.delayMs(w)).close(']'); }
        out.close(']');
        out.key("marker").open('[');
        float[] px = {Float.NaN, 0, 31.9f, 32, 40, 64, 100};
        for (float f : px) for (float mx : px) for (float mn : px)
            out.open('[').dbl(f).dbl(mx).dbl(mn).bool(RidingClockSeconds.keepsMarker(f, mx, mn)).close(']');
        out.close(']');
        // Tick: [secondsOn, clockShown, resumed] then ops 0 resumed(true) 1 resumed(false) 2 fired 3 close 4 sync; timer log.
        out.key("tick").open('[');
        for (int s = 0; s < 40; s++) {
            List<Long> log = new ArrayList<>();
            boolean on = s % 4 != 0, clock = s % 5 != 1, resumed = s % 3 != 2;
            RidingClockSeconds.Tick tick = new RidingClockSeconds.Tick(on, clock, resumed, new RidingClockSeconds.Timer() {
                @Override public void post(long delayMs) { log.add(delayMs); }
                @Override public void cancel() { log.add(-1L); }
            });
            out.open('[').bool(on).bool(clock).bool(resumed).open('[');
            long wall = 1_764_000_000_000L + random.nextInt(1000);
            for (int i = 0; i < 14; i++) {
                wall += random.nextInt(1500);
                int op = random.nextInt(i == 13 ? 5 : 4);
                if (op == 3) op = 4;
                if (i == 13) op = 3;
                log.clear();
                Boolean fired = null;
                switch (op) {
                    case 0: tick.resumed(true, wall); break;
                    case 1: tick.resumed(false, wall); break;
                    case 2: fired = tick.fired(wall); break;
                    case 3: tick.close(); break;
                    default: tick.sync(wall); break;
                }
                out.num(op).num(wall);
                if (fired == null) out.nul(); else out.bool(fired);
                out.bool(tick.live()).bool(tick.posted()).open('[');
                for (long l : log) out.num(l);
                out.close(']');
            }
            out.close(']').close(']');
        }
        out.close(']');
        // Alert: shown and silentLeft over seen times; Seen scripts; leave over all inputs; inline.
        out.key("alert").open('[');
        for (long seen : new long[]{0, 1, 9_999, 10_000, 10_001, 60_000})
            for (boolean sounded : new boolean[]{false, true}) {
                RidingAlert a = new RidingAlert(ChargeAlertPolicy.Event.LOW, 20, 1, seen, sounded, null);
                out.open('[').num(seen).bool(sounded).bool(a.shown(false)).bool(a.shown(true)).num(a.silentLeft()).close(']');
            }
        out.close(']');
        out.key("seen").open('[');
        for (int s = 0; s < 20; s++) {
            RidingAlert.Seen seen = new RidingAlert.Seen();
            out.open('[');
            long t = 100_000;
            for (int i = 0; i < 20; i++) {
                t += random.nextInt(5) == 0 ? -random.nextInt(800) : random.nextInt(2500);
                boolean in = random.nextInt(4) != 0;
                out.num(t).bool(in).num(seen.tick(t, in));
            }
            out.close(']');
        }
        out.close(']');
        out.key("leave").open('[');
        for (int bits = 0; bits < 64; bits++)
            out.open('[').num(bits).str(RidingAlert.leave((bits & 1) != 0, (bits & 2) != 0, (bits & 4) != 0, (bits & 8) != 0,
                    (bits & 16) != 0, (bits & 32) != 0).name()).bool(RidingAlert.waits((bits & 4) != 0, (bits & 8) != 0)).close(']');
        out.close(']');
        out.key("inline").open('[');
        for (int room : new int[]{-1, 0, 99, 100, 101}) for (boolean c : new boolean[]{false, true})
            out.open('[').bool(c).num(room).bool(RidingAlert.inline(c, room, 100)).close(']');
        out.close(']');
        // Pill: look over recording/link/saved/automatic/off.
        out.key("pill").open('[');
        Long[] recordings = {null, 0L, 61_000L};
        Long[] saved = {null, -1L, 0L, 3_999L, 4_000L, 9_999L, 10_000L};
        for (Long r : recordings) for (RidingFocus.Link link : RidingFocus.Link.values()) for (Long sv : saved)
            for (boolean auto : new boolean[]{false, true}) for (boolean off : new boolean[]{false, true}) {
                out.open('[');
                if (r == null) out.nul(); else out.num(r);
                out.str(link.name());
                if (sv == null) out.nul(); else out.num(sv);
                out.bool(auto).bool(off).str(RecordingPill.look(r, link, sv, auto, off).name())
                        .str(RecordingPill.look(r, link, sv, auto).name()).str(RecordingPill.look(r, link).name());
                out.bool(RecordingPill.pulses(RecordingPill.look(r, link, sv, auto, off), true))
                        .bool(RecordingPill.pulses(RecordingPill.look(r, link, sv, auto, off), false));
                out.close(']');
            }
        out.close(']');
        // Which rung the pill shows (from the Java's rung lists: 2 = the recording time, 3 = both, 1 = the problem) and
        // whether the off pill shows the time.
        out.key("rungs").open('[');
        for (RidingFocus.Link link : RidingFocus.Link.values()) for (boolean room : new boolean[]{false, true})
            for (boolean motion : new boolean[]{false, true}) for (long nowMs : new long[]{-3001, -3000, -1, 0, 2999, 3000, 5999, 6000, 9000}) {
                String[] rungs = RecordingPill.rungs(65_000, link, room, nowMs, motion);
                String[] off = RecordingPill.offRungs(65_000, nowMs, motion);
                String rung = rungs.length == 3 ? "BOTH" : rungs.length == 1 ? "PROBLEM" : "RECORDING";
                out.open('[').str(link.name()).bool(room).bool(motion).num(nowMs).str(rung)
                        .bool(off[1].equals(RidingFocus.clockText(65_000))).bool(RecordingPill.timeHalf(nowMs)).close(']');
            }
        out.close(']');
        out.key("elapsed").open('[');
        for (int i = 0; i < 40; i++) {
            long rec = random.nextInt(3) == 0 ? -random.nextInt(1000) : random.nextInt(100_000);
            long start = 1_000_000 + random.nextInt(100_000), wall = 1_000_000 + random.nextInt(200_000);
            out.open('[').num(rec).num(start).num(wall).num(RecordingPill.elapsedMs(rec, start, wall)).close(']');
        }
        out.close(']');
        // Disc: duration grid and curves; a script of want/at/finish.
        out.key("disc").open('[');
        float[] progress = {Float.NaN, -0.5f, 0, 0.1f, 0.25f, 0.333f, 0.5f, 0.75f, 0.9f, 1, 1.5f};
        for (float p : progress) {
            out.open('[').dbl(p).dbl(RidingDisc.width(p)).dbl(RidingDisc.alpha(p)).dbl(RidingDisc.scale(p)).dbl(RidingDisc.readout(p));
            for (boolean target : new boolean[]{false, true}) for (boolean on : new boolean[]{false, true})
                out.num(RidingDisc.duration(300, p, target, on));
            out.close(']');
        }
        out.close(']');
        out.key("discScript").open('[');
        RidingDisc disc = new RidingDisc();
        for (int i = 0; i < 60; i++) {
            int op = random.nextInt(4);
            boolean arg = random.nextBoolean();
            float at = progress[random.nextInt(progress.length)];
            Boolean result = null;
            if (op == 0) result = disc.want(arg); else if (op == 1) disc.at(at); else if (op == 2) disc.finish();
            out.num(op).bool(arg).dbl(at);
            if (result == null) out.nul(); else out.bool(result);
            out.bool(disc.target()).dbl(disc.progress()).bool(disc.takesTaps()).bool(disc.visible());
        }
        out.close(']');
        // Power cue.
        out.key("cueRung").open('[');
        float[] sizes = {Float.NaN, -1, 0, 10, 20, 30};
        for (float full : sizes) for (float cue : sizes) for (float room : sizes)
            out.open('[').dbl(full).dbl(cue).dbl(room).num(RidingPowerCue.rung(full, cue, room)).close(']');
        out.close(']');
        out.key("cueWatts").open('[');
        for (RidingValues.Direction d : RidingValues.Direction.values()) for (int rung = -1; rung <= 3; rung++)
            for (double w : new double[]{-350.5, -0.0, 0, 120}) {
                out.open('[').str(d.name()).num(rung).dbl(w).dbl(RidingPowerCue.shownWatts(w, d, rung)).num(RidingPowerCue.rungOfLabel(rung));
                String note = RidingPowerCue.readoutNote(d, "U", null);
                if (note == null) out.nul(); else out.str(note);
                out.str(RidingPowerCue.readoutNote(d, "U", "C"));
                out.close(']');
            }
        out.close(']');
        out.key("spoken").open('[');
        for (String note : new String[]{null, "", "estimated"})
            out.open('[').str(note == null ? "<null>" : note).str(RidingPowerCue.spokenValue("120 W", note)).close(']');
        out.close(']');
        out.key("burnIn").open('[');
        for (long t : new long[]{Long.MIN_VALUE / 2, -1, 0, 1, 1000, 59_999, 165_000, 179_999, 180_000, 180_001, 210_000, 239_999, 240_000,
                240_001, 330_000, 420_000, 660_000, 3_600_000, 86_400_000, 1_000_000_007L}) {
            float[] o = RidingBurnIn.offsetDp(t);
            out.open('[').num(t).dbl(o[0]).dbl(o[1]).dbl(RidingBurnIn.chromeAlpha(t)).close(']');
        }
        for (int i = 0; i < 60; i++) {
            long t = random.nextInt(10_000_000);
            float[] o = RidingBurnIn.offsetDp(t);
            out.open('[').num(t).dbl(o[0]).dbl(o[1]).dbl(RidingBurnIn.chromeAlpha(t)).close(']');
        }
        out.close(']');
        out.key("span").open('[');
        for (int count = -1; count <= 8; count++) for (int columns = 0; columns <= 4; columns++)
            out.open('[').num(count).num(columns).num(ReadingSpan.last(count, columns)).close(']');
        out.close(']');
        out.key("splitThree").open('[');
        for (int i = 0; i < 300; i++) {
            int count = i < 250 ? 3 : random.nextInt(5), columns = i < 250 ? 3 : random.nextInt(5);
            int width = random.nextInt(1200) - 20, budget = random.nextInt(1400) - 20, gap = random.nextInt(40), full = random.nextInt(400) - 5;
            out.open('[').num(count).num(columns).num(width).num(budget).num(gap).num(full)
                    .bool(ReadingSpan.splitThree(count, columns, width, budget, gap, full)).close(']');
        }
        out.close(']');
        out.key("spanWidth").open('[');
        for (int span = -1; span <= 4; span++) out.open('[').num(span).num(ReadingSpan.width(span, 130, 12)).close(']');
        out.close(']');
        out.key("refit").open('[');
        for (int bits = 0; bits < 16; bits++)
            out.open('[').num(bits).bool(ReadingSpan.refit((bits & 1) != 0, (bits & 2) != 0 ? 4 : 3, 3, (bits & 4) != 0)).close(']');
        out.close(']');
        out.key("toggles").open('[');
        for (String s : new String[]{null, "", "lock", "follow", "FOLLOW", "other"}) out.open('[').str(s == null ? "<null>" : s).bool(RidingRotation.locks(s)).close(']');
        for (Boolean b : new Boolean[]{null, false, true}) out.open('[').str(String.valueOf(b)).bool(RidingBars.hidesStatusBar(b)).close(']');
        out.close(']');
        out.close('}');
    }
}
