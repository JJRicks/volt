package com.jjricks.volt;

import java.io.File;
import java.io.FileOutputStream;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.util.ArrayList;
import java.util.List;

/**
 * The iPhone parity kit's golden cases for the phone journal (ios/Parity/phone-journal-v1.json; ios/README.md, "Parity
 * kit"): PhoneRideStore's files byte for byte, and what PhoneRideStore.load reads back from them.
 *
 * - "rows": PhoneRideStore.row for every value type the recorders write (Double, Long, Integer, null).
 * - "scripts": recordings through a real PhoneRideStore in a temporary folder: start, batches of journal rows and motion
 *   lines (PhoneRideRecorder's line: values joined by commas, null empty), stop; a restart after a crash with a torn
 *   tail (repairTail, then GAP); a storage failure's boundary (a batch that begins with a blank line and a GAP); a lost
 *   fix (GAP); a wall clock that jumps (a time zone or clock change); a ride of one fix; an empty ride; delete. Each
 *   script's two files' final text and Track's summary as load reads it (with the acceleration extremes ride details
 *   show).
 *
 * Values are typed so the Swift side writes the same text: {"d": bits} a Double, {"l": n} a Long, {"i": n} an Integer,
 * {"s": text} a String.
 * Synthetic data only: the route is open ocean (near 0.5 N, 160 W), the pressures and motion are made up.
 */
final class ParityExportPhoneJournal {
    private ParityExportPhoneJournal() {}

    static String build() throws Exception {
        ParityExport.Json out = new ParityExport.Json();
        out.open('{');
        out.key("format").str("volt-parity").key("version").num(ParityExport.VERSION).key("generator").str("tests/ParityExportPhoneJournal.java")
                .key("covers").str("PhoneRideStore's journal and motion files (row, start, appendBatch, stop, repairTail, delete) and "
                        + "load's summary of them");
        out.key("rows").open('[');
        for (Object[] r : rowCases()) {
            out.open('{').key("event").str((String) r[0]).key("wall").num((Long) r[1]).key("mono").num((Long) r[2]).key("values");
            values(out, (Object[]) r[3]);
            out.key("expect").str(PhoneRideStore.row((String) r[0], (Long) r[1], (Long) r[2], (Object[]) r[3]));
            out.close('}');
        }
        out.close(']');
        out.key("scripts").open('[');
        for (Script s : scripts()) s.run(out);
        out.close(']');
        out.close('}');
        return out.toString();
    }

    private static void values(ParityExport.Json out, Object[] values) {
        out.open('[');
        for (Object v : values) {
            if (v == null) out.nul();
            else if (v instanceof Double) out.open('{').key("d").dbl((Double) v).close('}');
            else if (v instanceof Long) out.open('{').key("l").num((Long) v).close('}');
            else if (v instanceof Integer) out.open('{').key("i").num((Integer) v).close('}');
            else if (v instanceof String) out.open('{').key("s").str((String) v).close('}');
            else throw new IllegalArgumentException("value type");
        }
        out.close(']');
    }

    private static Object[] row(String event, long wall, long mono, Object... values) { return new Object[] {event, wall, mono, values}; }

    private static List<Object[]> rowCases() {
        List<Object[]> c = new ArrayList<>();
        c.add(row("START", 1791806400000L, 1000L, ""));
        c.add(row("GAP", 1791806401000L, 2000L));
        c.add(row("STOP", 1791806402000L, 3000L));
        c.add(row("GPS", 1791806403000L, 4000L, 0.5, -160.0, 4.737684726715088, 5.300000190734863, 0.5, 12.25, null));
        c.add(row("GPS", 1791806404000L, 5000L, 0.50001234, -159.99998765, 3.0, null, null, null, null));
        c.add(row("PRESSURE", 1791806405000L, 6000L, 1013.25));
        c.add(row("PRESSURE", 1791806405000L, 6000L, 1.0E-4));
        c.add(row("TELEMETRY", 1791806406000L, 7000L, 18.5, -64.59373, 67.0, 6500L, 6400L, -1L));
        c.add(row("TELEMETRY", 1791806406000L, 7000L, null, null, null, -1L, -1L, -1L));
        c.add(row("MOTION", 1791806407000L, 8000L, 20, 1.2345678901234567));
        c.add(row("MOTION", 1791806407000L, 8000L, 18, null));
        c.add(row("GPS", -1L, 9000L, 1.0E7, -0.0, Double.MIN_VALUE, 123456789.0, 1.0E-3, 9.999999E-4, 100.0));
        return c;
    }

    // ---------------------------------------------------------------- scripts

    private static final class Script {
        final String name, id;
        final List<Object[]> ops = new ArrayList<>();
        /** Also RideChartData.build's phone series for this track against scooter rides (aligned, none, another boot). */
        boolean charts;
        Script(String name, String id) { this.name = name; this.id = id; }
        Script charts() { charts = true; return this; }
        Script start(long wall, long mono) { ops.add(new Object[] {"start", wall, mono}); return this; }
        Script stop(long wall, long mono) { ops.add(new Object[] {"stop", wall, mono}); return this; }
        /** A batch: journal rows (each a row(...)) and motion lines (each an Object[] of values); `blankGap` puts the
         *  storage failure's "\n" + GAP before the rows. */
        Script batch(List<Object[]> rows, List<Object[]> motion, boolean blankGap, long gapWall, long gapMono) {
            ops.add(new Object[] {"batch", rows, motion, blankGap, gapWall, gapMono});
            return this;
        }
        Script torn(String phone, String motion) { ops.add(new Object[] {"torn", phone, motion}); return this; }
        Script delete() { ops.add(new Object[] {"delete"}); return this; }

        @SuppressWarnings("unchecked")
        void run(ParityExport.Json out) throws Exception {
            File folder = Files.createTempDirectory("volt-phone-parity").toFile();
            try {
                PhoneRideStore store = new PhoneRideStore(folder);
                out.open('{').key("name").str(name).key("id").str(id).key("ops").open('[');
                for (Object[] op : ops) {
                    String kind = (String) op[0];
                    out.open('{').key("op").str(kind);
                    switch (kind) {
                        case "start": out.key("wall").num((Long) op[1]).key("mono").num((Long) op[2]); store.start(id, (Long) op[1], (Long) op[2]); break;
                        case "stop": out.key("wall").num((Long) op[1]).key("mono").num((Long) op[2]); store.stop(id, (Long) op[1], (Long) op[2]); break;
                        case "torn":
                            out.key("phone").str((String) op[1]).key("motion").str((String) op[2]);
                            append(store.rawCsv(id), (String) op[1]);
                            append(store.motionCsv(id), (String) op[2]);
                            break;
                        case "delete": store.delete(id); break;
                        case "batch": {
                            List<Object[]> rows = (List<Object[]>) op[1];
                            List<Object[]> motion = (List<Object[]>) op[2];
                            boolean blankGap = (Boolean) op[3];
                            StringBuilder journal = new StringBuilder(), lines = new StringBuilder();
                            out.key("blankGap").bool(blankGap);
                            if (blankGap) {
                                out.key("gapWall").num((Long) op[4]).key("gapMono").num((Long) op[5]);
                                journal.append('\n').append(PhoneRideStore.row("GAP", (Long) op[4], (Long) op[5]));
                            }
                            out.key("rows").open('[');
                            for (Object[] r : rows) {
                                out.open('{').key("event").str((String) r[0]).key("wall").num((Long) r[1]).key("mono").num((Long) r[2]).key("values");
                                values(out, (Object[]) r[3]);
                                out.close('}');
                                journal.append(PhoneRideStore.row((String) r[0], (Long) r[1], (Long) r[2], (Object[]) r[3]));
                            }
                            out.close(']').key("motion").open('[');
                            for (Object[] m : motion) {
                                values(out, m);
                                // PhoneRideRecorder.onSensorChanged's line.
                                for (int i = 0; i < m.length; i++) {
                                    if (i > 0) lines.append(',');
                                    if (m[i] != null) lines.append(m[i]);
                                }
                                lines.append('\n');
                            }
                            out.close(']');
                            store.appendBatch(id, journal.toString(), lines.toString());
                            break;
                        }
                        default: throw new IllegalStateException(kind);
                    }
                    out.close('}');
                }
                out.close(']');
                File raw = store.rawCsv(id), motion = store.motionCsv(id);
                out.key("phone");
                if (raw.isFile()) out.str(new String(Files.readAllBytes(raw.toPath()), StandardCharsets.UTF_8)); else out.nul();
                out.key("motionFile");
                if (motion.isFile()) out.str(new String(Files.readAllBytes(motion.toPath()), StandardCharsets.UTF_8)); else out.nul();
                PhoneRideStore.Track t = store.load(id);
                out.key("track").open('{')
                        .key("placement");
                if (t.placement == null) out.nul(); else out.str(t.placement);
                out.key("locationCount").num(t.locationCount).key("rejectedLocationCount").num(t.rejectedLocationCount)
                        .key("rejectedElevationCount").num(t.rejectedElevationCount).key("motionSampleCount").num(t.motionSampleCount);
                optional(out, "distanceMeters", t.distanceMeters);
                optional(out, "ascentMeters", t.ascentMeters);
                optional(out, "descentMeters", t.descentMeters);
                optional(out, "maxLinearAccelerationMps2", t.maxLinearAccelerationMps2);
                // Ride details' Acceleration group (RidesScreen.phoneRide): GPS and scooter speed change, min and max.
                optional(out, "minGpsAccelerationMps2", t.minGpsAccelerationMps2);
                optional(out, "maxGpsAccelerationMps2", t.maxGpsAccelerationMps2);
                optional(out, "minScooterAccelerationMps2", t.minScooterAccelerationMps2);
                optional(out, "maxScooterAccelerationMps2", t.maxScooterAccelerationMps2);
                out.key("segments").open('[');
                for (PhoneRideStore.Point p : t.fullPoints()) out.num(p.segment);
                out.close(']');
                out.close('}');
                if (charts) writeCharts(out, t);
                out.close('}');
            } finally {
                for (File f : folder.listFiles()) f.delete();
                folder.delete();
            }
        }
    }

    /**
     * RideChartData.build's phone series (GPS speed, elevation, GPS acceleration: KEYS 2, 5, 6) for a track against a
     * scooter ride recorded from W - 2000 / M - 2000 every second for 45 s (aligned by ClockIndex), against no scooter
     * points (the phone's own elapsed times), and against a ride on another boot (monotonic clocks 10 000 s apart: no
     * alignment, no values); preview and full detail, km and miles.
     */
    private static void writeCharts(ParityExport.Json out, PhoneRideStore.Track t) throws Exception {
        out.key("charts").open('[');
        String[] variants = {"aligned", "no scooter", "another boot"};
        for (int v = 0; v < 3; v++) {
            List<RideStore.Point> scooter = v == 1 ? new ArrayList<RideStore.Point>() : scooterRide(v == 2 ? 10_000_000L : 0);
            for (boolean full : new boolean[] {false, true}) for (boolean miles : new boolean[] {false, true}) {
                out.open('{').key("variant").str(variants[v]).key("full").bool(full).key("miles").bool(miles).key("scooter").open('[');
                for (RideStore.Point p : scooter) out.open('[').num(p.wallMs).num(p.monotonicMs).num(p.elapsedMs).num(p.segment).close(']');
                out.close(']').key("series").open('[');
                List<RideChartData.Series> series = RideChartData.build(scooter, t, miles, full);
                for (int index : new int[] {2, 5, 6}) {
                    RideChartData.Series line = series.get(index);
                    out.open('{').key("key").str(line.key).key("unit").str(line.unit).key("values").open('[');
                    for (RideChartData.Value value : line.values) {
                        out.open('[').num(value.time);
                        if (value.value == null) out.nul(); else out.dbl(value.value);
                        out.num(value.segment).close(']');
                    }
                    out.close(']').close('}');
                }
                out.close(']').key("forRide").open('[');
                // forRide's two own lines: GPS accuracy (every reported fix, rejected ones included) and the distance
                // line (this ride has no odometer, so the GPS track draws it).
                List<RideChartData.Series> lines = RideChartData.forRide(scooter, t, miles, full, false, null);
                for (int index : new int[] {8, 9}) {
                    RideChartData.Series line = lines.get(index);
                    out.open('{').key("key").str(line.key).key("label").str(line.label).key("unit").str(line.unit)
                            .key("index").num(line.index).key("min").dbl(line.min).key("max").dbl(line.max).key("values").open('[');
                    for (RideChartData.Value value : line.values) {
                        out.open('[').num(value.time);
                        if (value.value == null) out.nul(); else out.dbl(value.value);
                        out.num(value.segment).close(']');
                    }
                    out.close(']').close('}');
                }
                out.close(']').close('}');
            }
        }
        out.close(']');
    }

    private static List<RideStore.Point> scooterRide(long monoOffset) throws Exception {
        File folder = Files.createTempDirectory("volt-phone-chart").toFile();
        try {
            RideStore store = new RideStore(folder);
            long w0 = W - 2000, m0 = M - 2000 + monoOffset;
            String id = store.start("chart-scooter", "", w0, m0);
            for (int i = 1; i <= 45; i++) {
                long mono = m0 + i * 1000L;
                java.util.Map<String, RideStore.Sample> values = new java.util.LinkedHashMap<>();
                values.put("speed_kmh", new RideStore.Sample(18.0 + i % 3, "18 km/h", "km/h", 0x92, mono));
                store.sample(w0 + i * 1000L, mono, values);
            }
            store.stop(w0 + 46_000, m0 + 46_000);
            return store.trend(id, 600);
        } finally {
            File[] left = folder.listFiles();
            if (left != null) for (File f : left) { File[] inner = f.listFiles(); if (inner != null) for (File g : inner) g.delete(); f.delete(); }
            folder.delete();
        }
    }

    private static void optional(ParityExport.Json out, String key, Double value) {
        out.key(key);
        if (value == null) out.nul(); else out.dbl(value);
    }

    private static void append(File f, String text) throws Exception {
        try (FileOutputStream o = new FileOutputStream(f, true)) { o.write(text.getBytes(StandardCharsets.UTF_8)); }
    }

    private static final long W = 1791806400000L, M = 100_000L;

    private static Object[] gps(long t, double lat, double lon, double acc, Double speed, Double alt) {
        return row("GPS", W + t, M + t, lat, lon, acc, speed, speed == null ? null : 0.4, alt, alt == null ? null : 3.0);
    }

    private static Object[] motionLine(long t, boolean linear) {
        double x = 0.01 * (t % 97), y = -0.02 * (t % 53), z = 9.80665 + 0.001 * (t % 11);
        return new Object[] {M + t, x, y, z, linear ? x * 0.5 : null, linear ? y * 0.5 : null, linear ? 0.05 : null,
                linear ? 0.1 : null, linear ? -0.1 : null, linear ? 0.02 : null, 0.0, 0.0, 0.7071067811865476, 0.7071067811865476, 3};
    }

    private static List<Object[]> list(Object[]... rows) { List<Object[]> l = new ArrayList<>(); for (Object[] r : rows) l.add(r); return l; }

    private static List<Script> scripts() {
        List<Script> s = new ArrayList<>();
        // A ride: fixes along a line in the open ocean, pressure every second, the scooter's readings, motion.
        List<Object[]> fixes = new ArrayList<>(), motion = new ArrayList<>();
        for (int i = 0; i < 40; i++) {
            long t = i * 1000L;
            fixes.add(gps(t, 0.5 + i * 0.00005, -160.0 + i * 0.00003, 4.0 + (i % 3), 5.5 + 0.1 * (i % 4), 12.0 + 0.2 * i));
            fixes.add(row("PRESSURE", W + t, M + t + 10, 1013.25 - 0.025 * i));
            fixes.add(row("TELEMETRY", W + t, M + t + 20, 18.0 + (i % 5), 250.0 - i, 80.0 - i * 0.05, M + t, M + t, M + t - 500));
            motion.add(motionLine(t, true));
            motion.add(motionLine(t + 50, true));
            if (i % 10 == 9) fixes.add(row("MOTION", W + t, M + t + 30, 20, 0.8 + 0.01 * i));
        }
        s.add(new Script("a ride", "ride-a").start(W - 1000, M - 1000)
                .batch(fixes.subList(0, 60), motion.subList(0, 40), false, 0, 0)
                .batch(fixes.subList(60, fixes.size()), motion.subList(40, motion.size()), false, 0, 0)
                .stop(W + 41_000, M + 41_000).charts());
        // A lost fix (the provider off: GAP) and a gap in fixes, then fixes again; raw motion only (no linear).
        s.add(new Script("a lost fix and a gap", "ride-b").start(W, M)
                .batch(list(gps(1000, 0.5, -160.0, 5.0, 4.0, 10.0), gps(2000, 0.50004, -160.0, 5.0, 4.0, 10.1),
                        row("GAP", W + 2500, M + 2500), gps(20_000, 0.5008, -160.0, 48.0, 4.0, 11.0),
                        gps(30_000, 0.5009, -160.0, 6.0, 4.0, 11.0),
                        gps(31_000, 0.50094, -160.0, 6.0, null, null), row("MOTION", W + 31_000, M + 31_000, 12, null)),
                        list(motionLine(1000, false), motionLine(1050, false)), false, 0, 0)
                .stop(W + 32_000, M + 32_000).charts());
        // The wall clock jumps an hour forward (a time zone or clock change); monotonic times carry on.
        s.add(new Script("a wall clock jump", "ride-c").start(W, M)
                .batch(list(gps(1000, 0.5, -160.0, 4.0, 5.0, 12.0), row("PRESSURE", W + 1000, M + 1010, 1013.0),
                        row("GPS", W + 3_600_000 + 2000, M + 2000, 0.50005, -160.0, 4.0, 5.0, 0.4, 12.1, 3.0),
                        row("PRESSURE", W + 3_600_000 + 2000, M + 2010, 1012.98)), list(), false, 0, 0)
                .stop(W + 3_600_000 + 3000, M + 3000).charts());
        s.add(new Script("a ride of one fix", "ride-d").start(W, M).batch(list(gps(1000, 0.5, -160.0, 3.5, 2.0, 9.0)), list(), false, 0, 0)
                .stop(W + 2000, M + 2000));
        s.add(new Script("an empty ride", "ride-e").start(W, M).stop(W + 5000, M + 5000));
        // A crash mid-write: torn tails; the next start repairs them and marks a GAP (the ride continues).
        s.add(new Script("a restart after a crash", "ride-f").start(W, M)
                .batch(list(gps(1000, 0.5, -160.0, 4.0, 5.0, 12.0), gps(2000, 0.50005, -160.0, 4.0, 5.0, 12.1)),
                        list(motionLine(1000, true)), false, 0, 0)
                .torn("GPS," + (W + 3000) + "," + (M + 3000) + ",0.5001", String.valueOf(M + 3000) + ",0.1,0.2")
                .start(W + 20_000, M + 20_000)
                .batch(list(gps(21_000, 0.5002, -160.0, 4.0, 5.0, 12.5)), list(motionLine(21_000, true)), false, 0, 0)
                .stop(W + 22_000, M + 22_000));
        // A failed write's boundary: the next batch starts with a blank line and a GAP (PhoneRideRecorder.flushNow).
        s.add(new Script("a storage failure's boundary", "ride-g").start(W, M)
                .batch(list(gps(1000, 0.5, -160.0, 4.0, 5.0, 12.0)), list(), false, 0, 0)
                .batch(list(gps(5000, 0.5002, -160.0, 4.0, 5.0, 12.0)), list(), true, W + 4000, M + 4000)
                .stop(W + 6000, M + 6000));
        s.add(new Script("deleted", "ride-h").start(W, M).batch(list(gps(1000, 0.5, -160.0, 4.0, 5.0, 12.0)), list(motionLine(1000, true)), false, 0, 0)
                .delete());
        return s;
    }
}
