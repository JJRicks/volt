package com.jjricks.volt;

import java.io.File;
import java.lang.reflect.Method;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Random;
import java.util.TreeSet;

/**
 * The iPhone parity kit's golden cases for faster readings in ride recordings (Volt 2.0.9; ios/Parity/rides-fast-v1.json;
 * Android #1053 and #1057): FAST rows in the journal and every reader (RideStore's replay and Accumulator.fast, the tail
 * repair, the full detail and the expanded chart's merge), the writer (RideStore.sample with its FAST rows, including a FAST
 * write that fails and a cut-back that fails), torn tails cut at many offsets, and FastRecording's confirm/drop/cap rules.
 *
 * A ride's summary is compared as one digest: RealDataDigest.hash over every Summary.fields() entry but id, scooterId,
 * label and notes, then "stopped" (the iPhone's ReplayDigest.rideFields gives the same text). Synthetic data only.
 */
final class ParityExportRideFast {
    private ParityExportRideFast() {}

    private static final long WALL = 1791806400000L;
    private static final String HEADER = "schema_version,event,recorded_utc,wall_ms,monotonic_ms,frame,key,numeric,text,unit,source_command,sensor_updated_monotonic_ms,sensor_age_ms,current_direction,details\n";
    private static final List<File> folders = new ArrayList<>();

    static String build(Path repo) throws Exception {
        ParityExport.Json out = new ParityExport.Json();
        try {
            out.open('{');
            out.key("format").str("volt-parity").key("version").num(ParityExport.VERSION).key("generator").str("tests/ParityExportRideFast.java")
                    .key("covers").str("RideStore FAST rows: replay (Accumulator.fast), repairTail, fullDetail, RideChartData.forRide(Detail), "
                            + "the writer (sample with Fast, appendFast, fastCut), torn tails; FastRecording");
            journals(out, repo);
            writer(out);
            recording(out);
            out.close('}');
        } finally {
            for (File dir : folders) { File[] files = dir.listFiles(); if (files != null) for (File f : files) f.delete(); dir.delete(); }
            folders.clear();
            RideStore.appendRoomForTests = -1; RideStore.cutFailuresForTests = 0;
        }
        return out.toString();
    }

    private static File directory() throws Exception { File dir = Files.createTempDirectory("volt-parity-fast-").toFile(); folders.add(dir); return dir; }
    private static String text(File f) throws Exception { return new String(Files.readAllBytes(f.toPath()), StandardCharsets.UTF_8); }
    private static void write(File f, String s) throws Exception { Files.write(f.toPath(), s.getBytes(StandardCharsets.UTF_8)); }
    private static String row(String event, long wall, long mono, String frame, String key, String value, String unit, String cmd, String updated, String details) {
        return String.join(",", "1", event, "2026-10-12T12:00:00.000Z", Long.toString(wall), Long.toString(mono), frame, key, value, "", unit, cmd, updated, "", "", details) + "\n";
    }
    private static String fastRow(long mono, int frame, String key, String value, String unit, int cmd) {
        return row("FAST", WALL + mono, mono, Integer.toString(frame), key, value, unit, Integer.toString(cmd), Long.toString(mono), "");
    }
    /** tests/fixtures/fast-ride's journal (FastRideFixture.ID). */
    private static final String FIXTURE_ID = "f2090000-fa57-4000-8000-000000000209";
    /** A frame at mono: pushes of speed (0x92, measured ageMs ago), voltage and current (0x90), odometer and battery (RideStoreFastTest.frame). */
    private static Map<String, RideStore.Sample> frame(long mono, long ageMs, double kmh, double volts, double amps, double odo) {
        Map<String, RideStore.Sample> m = new LinkedHashMap<>();
        long pushed = mono - ageMs;
        m.put("speed_kmh", new RideStore.Sample(kmh, null, "km/h", 0x92, pushed));
        m.put("voltage_v", new RideStore.Sample(volts, null, "V", 0x90, pushed));
        m.put("current_a", new RideStore.Sample(amps, null, "A", 0x90, pushed));
        m.put("odometer_km", new RideStore.Sample(odo, null, "km", 0x92, pushed));
        m.put("battery_percent", new RideStore.Sample(80.0, null, "%", 0x90, pushed));
        return m;
    }
    private static RideStore.Fast speed(double kmh, long landed) { return RideStore.Fast.speed(kmh, landed, landed - 120); }
    private static RideStore.Fast power(double v, double a, long landed) { return RideStore.Fast.power(v, a, landed, landed - 140); }

    // ---------------------------------------------------------------- summaries

    private static Object replayed(File f) throws Exception {
        Method read = RideStore.class.getDeclaredMethod("read", File.class);
        read.setAccessible(true);
        return read.invoke(null, f);
    }
    private static RideStore.Summary summary(Object accumulator) throws Exception {
        if (accumulator == null) return null;
        java.lang.reflect.Constructor<RideStore.Summary> make = RideStore.Summary.class.getDeclaredConstructor(accumulator.getClass());
        make.setAccessible(true);
        return make.newInstance(accumulator);
    }
    private static boolean stopped(Object accumulator) throws Exception {
        java.lang.reflect.Field f = accumulator.getClass().getDeclaredField("stopped"); f.setAccessible(true); return f.getBoolean(accumulator);
    }
    /** The summary digest (see the class comment), or null. */
    static String digest(RideStore.Summary s, boolean stopped) {
        if (s == null) return null;
        StringBuilder text = new StringBuilder();
        for (Map.Entry<String, Object> e : s.fields().entrySet()) {
            String key = e.getKey();
            if (key.equals("id") || key.equals("scooterId") || key.equals("label") || key.equals("notes")) continue;
            text.append(key).append('=').append(String.valueOf(e.getValue())).append(';');
        }
        text.append("stopped=").append(stopped).append(';');
        return RealDataDigest.hash(text.toString());
    }
    /** A summary's digest plus the fields worth reading in a failure: frames and the three Q2 fields. */
    private static void summaryOut(ParityExport.Json out, String key, Object accumulator) throws Exception {
        out.key(key);
        if (accumulator == null) { out.nul(); return; }
        RideStore.Summary s = summary(accumulator);
        out.open('{').key("digest").str(digest(s, stopped(accumulator))).key("sampleCount").num(s.sampleCount);
        dbl(out, "maximumSpeedKmh", s.maximumSpeedKmh); dbl(out, "peakAbsolutePowerW", s.peakAbsolutePowerW);
        dbl(out, "maximumAbsoluteCurrentA", s.maximumAbsoluteCurrentA);
        out.close('}');
    }
    private static void dbl(ParityExport.Json out, String key, Double v) { out.key(key); if (v == null) out.nul(); else out.dbl(v); }

    // ---------------------------------------------------------------- journals and their readers

    private static void journals(ParityExport.Json out, Path repo) throws Exception {
        out.key("journals").open('[');
        journal(out, "fast-ride fixture", text(repo.resolve("tests/fixtures/fast-ride/" + FIXTURE_ID + ".csv").toFile()), true);
        journal(out, "writer ride with a gap, a note and a heartbeat", writerRide(), true);
        journal(out, "recovered ride", recoveredRide(), true);
        journal(out, "FAST rows inside frames", insideFrames(), true);
        journal(out, "reader rule", readerRule(), true);
        journal(out, "reboot restarts the dedupe", reboot(), true);
        journal(out, "unsigned current, inferred regen", unsigned(), true);
        journal(out, "older ride without FAST rows", olderRide(), true);
        out.close(']');
    }

    private static void journal(ParityExport.Json out, String name, String text, boolean withCuts) throws Exception {
        File dir = directory();
        String id = "00000000-0000-4000-8000-0000000000a1";
        File f = new File(dir, id + ".csv"); write(f, text);
        Object a = replayed(f);
        out.open('{').key("name").str(name).key("text").str(text);
        summaryOut(out, "replay", a);
        File g = new File(dir, "00000000-0000-4000-8000-0000000000a2.csv"); write(g, text);
        Method repair = RideStore.class.getDeclaredMethod("repairTail", File.class); repair.setAccessible(true); repair.invoke(null, g);
        String repaired = text(g);
        out.key("repairedBytes").num(repaired.getBytes(StandardCharsets.UTF_8).length).key("repairedHash").str(RealDataDigest.hash(repaired));
        if (a != null && stopped(a)) {
            RideStore store = new RideStore(dir);
            RideStore.Detail detail = store.fullDetail(id);
            detailOut(out, detail);
            RideStore.Summary s = summary(a);
            out.key("charts").open('[');
            for (int c = 0; c < 2; c++) {
                boolean miles = c == 1, regen = c == 1;
                List<RideChartData.Series> lines = RideChartData.forRide(detail, null, miles, regen, s, null);
                List<RideChartData.Series> plain = RideChartData.forRide(detail.points, null, miles, true, regen, s, null);
                out.open('{').key("miles").bool(miles).key("inferRegen").bool(regen).key("lines").open('[');
                Random random = new Random(209 + c);
                for (int i = 0; i < lines.size(); i++) {
                    RideChartData.Series line = lines.get(i);
                    boolean merged = line != plain.get(i) && !ParityExportRideFastSame.same(line, plain.get(i));
                    if (line.index != 0 && line.index != 1 && line.index != 3 && !merged) continue;
                    out.open('{').key("position").num(i).key("key").str(line.key).key("index").num(line.index).key("merged").bool(merged)
                            .key("min").dbl(line.min).key("max").dbl(line.max).key("endTime").num(line.endTime)
                            .key("typicalIntervalMs").num(line.typicalIntervalMs).key("directionInferred").bool(line.directionInferred);
                    out.key("values").open('[');
                    for (RideChartData.Value v : line.values) { out.open('[').num(v.time); if (v.value == null) out.nul(); else out.dbl(v.value); out.num(v.segment).close(']'); }
                    out.close(']');
                    long end = Math.max(1, line.endTime);
                    long chartEnd = 0; for (RideStore.Point p : detail.points) chartEnd = Math.max(chartEnd, p.elapsedMs);
                    out.key("samples").open('[');
                    List<Double> times = new ArrayList<>(Arrays.asList(Double.NaN, (double) chartEnd, chartEnd + 1.0, chartEnd - 0.5, (double) end, end + 300.0, -1.0, 0.0));
                    for (RideStore.Point p : detail.points) if (times.size() < 40 && random.nextInt(6) == 0) times.add(p.elapsedMs - random.nextInt(900) + 0.5);
                    for (int k = 0; k < 12; k++) times.add(Math.floor(random.nextDouble() * (chartEnd + 2000)));
                    for (double t : times) {
                        RideChartData.Value v = line.sampleAt(t);
                        out.open('[').dbl(t);
                        if (v == null) out.nul().nul(); else { out.num(v.time); if (v.value == null) out.nul(); else out.dbl(v.value); }
                        out.close(']');
                    }
                    out.close(']').key("draw").open('[');
                    for (int k = 0; k < 3; k++) {
                        double from = k == 0 ? 0 : random.nextDouble() * end, to = k == 0 ? end : from + random.nextDouble() * end / 2 + 1;
                        int columns = new int[] {1, 40, 400}[k];
                        out.open('{').key("from").dbl(from).key("to").dbl(to).key("columns").num(columns).key("expect").open('[');
                        for (int idx : line.drawIndices(from, to, columns)) out.num(idx);
                        out.close(']').close('}');
                    }
                    out.close(']').close('}');
                }
                out.close(']').close('}');
            }
            out.close(']');
        }
        if (withCuts) {
            out.key("cuts").open('[');
            for (int cut : cuts(text, 60, "1,FAST,", "1,COMMIT,", "1,SENSOR,", "1,GAP,", "1,RECOVER,")) {
                String part = new String(Arrays.copyOf(text.getBytes(StandardCharsets.UTF_8), cut), StandardCharsets.UTF_8);
                File p = new File(dir, "00000000-0000-4000-8000-0000000000a3.csv"); write(p, part);
                File q = new File(dir, "00000000-0000-4000-8000-0000000000a4.csv"); write(q, part);
                repair.invoke(null, q);
                out.open('{').key("at").num(cut);
                summaryOut(out, "replay", replayed(p));
                summaryOut(out, "repaired", replayed(q));
                out.close('}');
            }
            out.close(']');
        }
        out.close('}');
    }

    private static void detailOut(ParityExport.Json out, RideStore.Detail d) {
        out.key("detail").open('{').key("points").num(d.points.size());
        for (boolean speed : new boolean[] {true, false}) {
            out.key(speed ? "speedRead" : "electricalRead").open('[');
            for (int i = 0; i < d.points.size(); i++) out.num(d.readMono(i, speed));
            out.close(']');
        }
        String[] names = {"speed", "voltage", "power"};
        RideStore.FastLine[] lines = {d.speed, d.voltage, d.power};
        for (int k = 0; k < 3; k++) {
            out.key(names[k]).open('[');
            RideStore.FastLine line = lines[k];
            for (int i = 0; i < line.size(); i++) out.open('[').num(line.elapsedMs(i)).dbl(line.value(i)).num(line.segment(i)).num(line.frame(i)).close(']');
            out.close(']');
        }
        out.close('}');
    }

    /** Byte offsets to cut at: around the first two rows of each kind named, and evenly over the rest; the whole journal. */
    private static List<Integer> cuts(String text, int cap, String... markers) {
        TreeSet<Integer> all = new TreeSet<>();
        int header = text.indexOf('\n') + 1;
        for (String marker : markers) {
            int from = header;
            for (int n = 0; n < 2; n++) {
                int at = text.indexOf(marker, from); if (at < 0) break;
                int end = text.indexOf('\n', at);
                for (int c : new int[] {at, at + 1, (at + end) / 2, end - 1, end, end + 1}) if (c >= header && c <= text.length()) all.add(c);
                from = end + 1;
            }
        }
        all.add(text.length()); all.add(0); all.add(header);
        int room = Math.max(0, cap - all.size());
        for (int i = 0; i < room; i++) all.add(header + (int) ((long) (text.length() - header) * i / Math.max(1, room)));
        return new ArrayList<>(all);
    }

    private static String writerRide() throws Exception {
        File dir = directory(); RideStore store = new RideStore(dir);
        store.setCurrentDirection(RideStore.CurrentDirection.POSITIVE_IS_DRAW);
        String id = store.start("scooter", "Torn", WALL, 0, "UTC");
        for (int k = 1; k <= 14; k++) {
            long mono = k * 1000L;
            store.sample(WALL + mono, mono, frame(mono, 250, 20 + k, 50 - k * .1, k == 11 ? -7 : 6, 10 + k * .005),
                    k % 4 == 0 ? null : Arrays.asList(speed(25 + k, mono - 300), power(51, 10 + k, mono - 200), speed(24 + k, mono - 100)));
            if (k == 4) store.markGap(WALL + 4500, 4500, "link lost");
            if (k == 7) store.setNotes("note mid-ride");
            if (k == 9) store.heartbeat(WALL + 9500, 9500);
        }
        store.stop(WALL + 14500, 14500);
        return text(new File(dir, id + ".csv"));
    }
    private static String recoveredRide() throws Exception {
        File dir = directory(); RideStore store = new RideStore(dir);
        String id = store.start("scooter", "Recovered", WALL, 0, "UTC");
        for (int k = 1; k <= 5; k++) {
            long mono = k * 1000L;
            store.sample(WALL + mono, mono, frame(mono, 200, 18 + k, 50, 5, 10 + k * .005), k == 1 ? null : Arrays.asList(speed(30 + k, mono - 400), power(50, 9 + k, mono - 300)));
        }
        RideStore recovered = new RideStore(dir);
        for (int k = 6; k <= 10; k++) {
            long mono = k * 1000L + 20000;
            recovered.sample(WALL + mono, mono, frame(mono, 200, 18 + k, 50, 5, 10 + k * .005), Arrays.asList(speed(30 + k, mono - 400), power(50, 9 + k, mono - 300)));
        }
        recovered.stop(WALL + 30500, 30500);
        return text(new File(dir, id + ".csv"));
    }
    private static String insideFrames() {
        StringBuilder out = new StringBuilder(HEADER).append(row("START", WALL, 0, "", "scooter", "", "", "", "", ""));
        for (int k = 1; k <= 8; k++) {
            long mono = k * 1000L; String f = Integer.toString(k);
            out.append(row("BEGIN", WALL + mono, mono, f, "", "3", "", "", "", ""));
            if (k == 3) out.append(fastRow(mono - 100, k, "speed_kmh", "44.5", "km/h", 113));
            out.append(row("SENSOR", WALL + mono, mono, f, "speed_kmh", Double.toString(10.0 + k), "km/h", "146", Long.toString(mono - 100), ""));
            if (k == 6) out.append(row("FAST", WALL + mono - 50, mono - 50, f, "speed_kmh", "x", "km/h", "113", Long.toString(mono - 50), ""))
                    .append(fastRow(mono - 40, k, "voltage_v", "51.0", "V", 114)).append(fastRow(mono - 40, k, "current_a", "30.0", "A", 114));
            out.append(row("SENSOR", WALL + mono, mono, f, "voltage_v", "50.0", "V", "144", Long.toString(mono - 100), ""));
            out.append(row("SENSOR", WALL + mono, mono, f, "current_a", Double.toString(4.0 + k % 3), "A", "144", Long.toString(mono - 100), ""));
            out.append(row("COMMIT", WALL + mono, mono, f, "", "3", "", "", "", ""));
            if (k > 1) out.append(fastRow(mono - 300, k, "speed_kmh", Double.toString(20.5 + k), "km/h", 113))
                    .append(row("FAST", WALL + mono - 250, mono - 250, f, "speed_kmh", "31.5", "km/h", "x", Long.toString(mono - 250), ""))
                    .append(fastRow(mono - 200, k, "voltage_v", "49.5", "V", 114)).append(fastRow(mono - 200, k, "current_a", Double.toString(8.0 + k), "A", 114));
        }
        out.append(row("STOP", WALL + 8500, 8500, "", "", "", "", "", "", ""));
        return out.toString();
    }
    /** Every rule a FAST row must pass (RideStoreFastTest.readerRule's cases), one frame each, with a valid row after most. */
    private static String readerRule() {
        StringBuilder out = new StringBuilder(HEADER).append(row("START", WALL, 0, "", "scooter", "", "", "", "", ""));
        String[][] bad = {
            {"wrong frame"}, {"after the frame"}, {"older than 5 s"}, {"before the segment"}, {"speed out of range"}, {"NaN"},
            {"wrong command"}, {"unknown key"}, {"sensor clock differs"}, {"after NOTE"}, {"after RENAME"}, {"after a malformed row"},
            {"volts out of range"}, {"amps out of range"}, {"current without voltage"}, {"voltage, speed, current"}, {"empty value"},
            {"empty sensor clock"}, {"bad mono"}, {"bad wall (never read)"}, {"negative speed"}, {"zero volts"}, {"exactly 5 s"},
            {"short row"}, {"schema 2"},
        };
        long mono = 0;
        for (int k = 1; k <= bad.length + 2; k++) {
            mono += k == 6 ? 7000 : 1000;  // frame 6 opens a new segment (a long interval)
            String f = Integer.toString(k);
            out.append(row("BEGIN", WALL + mono, mono, f, "", "3", "", "", "", ""));
            out.append(row("SENSOR", WALL + mono, mono, f, "speed_kmh", Double.toString(10.0 + k % 7), "km/h", "146", Long.toString(mono - 100), ""));
            out.append(row("SENSOR", WALL + mono, mono, f, "voltage_v", "50.0", "V", "144", Long.toString(mono - 100), ""));
            out.append(row("SENSOR", WALL + mono, mono, f, "current_a", Double.toString(4.0 + k % 3), "A", "144", Long.toString(mono - 100), ""));
            out.append(row("COMMIT", WALL + mono, mono, f, "", "3", "", "", "", ""));
            int c = k - 1;
            if (c >= 0 && c < bad.length) {
                long m = mono - 300;
                switch (c) {
                    case 0: out.append(fastRow(m, k - 1, "speed_kmh", "61.0", "km/h", 113)); break;
                    case 1: out.append(fastRow(mono + 10, k, "speed_kmh", "62.0", "km/h", 113)); break;
                    case 2: out.append(fastRow(mono - 5001, k, "speed_kmh", "63.0", "km/h", 113)); break;
                    case 3: out.append(fastRow(mono - 6500, k, "speed_kmh", "64.0", "km/h", 113)); break;
                    case 4: out.append(fastRow(m, k, "speed_kmh", "200.5", "km/h", 113)); break;
                    case 5: out.append(fastRow(m, k, "speed_kmh", "NaN", "km/h", 113)); break;
                    case 6: out.append(fastRow(m, k, "speed_kmh", "65.0", "km/h", 114)); break;
                    case 7: out.append(fastRow(m, k, "power_w", "9000.0", "W", 114)); break;
                    case 8: out.append(row("FAST", WALL + m, m, f, "speed_kmh", "66.0", "km/h", "113", Long.toString(m - 1), "")); break;
                    case 9: out.append(row("NOTE", WALL + mono, mono, "", "", "", "", "", "", "n")).append(fastRow(m, k, "speed_kmh", "67.0", "km/h", 113)); break;
                    case 10: out.append(row("RENAME", WALL + mono, mono, "", "", "", "", "", "", "r")).append(fastRow(m, k, "speed_kmh", "68.0", "km/h", 113)); break;
                    case 11: out.append("1,BROKEN\n").append(fastRow(m, k, "speed_kmh", "69.0", "km/h", 113)); break;
                    case 12: out.append(fastRow(m, k, "voltage_v", "200.5", "V", 114)).append(fastRow(m, k, "current_a", "70.0", "A", 114)); break;
                    case 13: out.append(fastRow(m, k, "voltage_v", "51.0", "V", 114)).append(fastRow(m, k, "current_a", "-500.5", "A", 114)); break;
                    case 14: out.append(fastRow(m, k, "current_a", "71.0", "A", 114)); break;
                    case 15: out.append(fastRow(m, k, "voltage_v", "52.0", "V", 114)).append(fastRow(m, k, "speed_kmh", "20.0", "km/h", 113))
                            .append(fastRow(m, k, "current_a", "72.0", "A", 114)); break;
                    case 16: out.append(row("FAST", WALL + m, m, f, "speed_kmh", "", "km/h", "113", Long.toString(m), "")); break;
                    case 17: out.append(row("FAST", WALL + m, m, f, "speed_kmh", "73.0", "km/h", "113", "", "")); break;
                    case 18: out.append(row("FAST", WALL + m, "x".length() == 1 ? m : 0, f, "speed_kmh", "74.0", "km/h", "113", Long.toString(m), "").replace("," + m + "," + f + ",speed_kmh,74.0", ",m" + m + "," + f + ",speed_kmh,74.0")); break;
                    case 19: out.append(row("FAST", WALL + m, m, f, "speed_kmh", "75.0", "km/h", "113", Long.toString(m), "").replace("," + (WALL + m) + ",", ",w,")); break;
                    case 20: out.append(fastRow(m, k, "speed_kmh", "-0.5", "km/h", 113)); break;
                    case 21: out.append(fastRow(m, k, "voltage_v", "0.0", "V", 114)).append(fastRow(m, k, "current_a", "76.0", "A", 114)); break;
                    case 22: out.append(fastRow(mono - 5000, k, "speed_kmh", "33.0", "km/h", 113)); break;
                    case 23: out.append("1,FAST,2026-10-12T12:00:00.000Z," + (WALL + m) + "," + m + "," + k + ",speed_kmh,77.0\n"); break;
                    case 24: out.append(fastRow(m, k, "speed_kmh", "78.0", "km/h", 113).replaceFirst("^1,", "2,")); break;
                    default: break;
                }
                // A valid row after it (where the rule allows one): it still counts unless the placement closed.
                out.append(fastRow(mono - 150, k, "speed_kmh", Double.toString(12.25 + c * 0.5), "km/h", 113))
                        .append(fastRow(mono - 120, k, "voltage_v", "50.5", "V", 114)).append(fastRow(mono - 120, k, "current_a", Double.toString(5.5 + c), "A", 114));
            }
        }
        out.append(row("STOP", WALL + mono + 500, mono + 500, "", "", "", "", "", "", ""))
                .append(fastRow(mono + 100, bad.length + 2, "speed_kmh", "99.0", "km/h", 113))
                .append(row("RENAME", WALL + mono + 500, mono + 500, "", "", "", "", "", "", "after"));
        return out.toString();
    }
    /** A reboot mid-ride (the clock goes back, a new segment) whose first push carries the previous segment's clock. */
    private static String reboot() {
        StringBuilder out = new StringBuilder(HEADER).append(row("START", WALL, 50_000, "", "scooter", "", "", "", "", ""));
        long[] monos = {51_000, 52_000, 53_000, 2_000, 3_000, 4_000};
        double[] speeds = {10, 10.5, 11, 30, 30.5, 31};
        long[] reads = {50_800, 51_800, 51_800, 51_800, 2_800, 2_800};
        for (int k = 1; k <= monos.length; k++) {
            long mono = monos[k - 1], wall = WALL + k * 1000L; String f = Integer.toString(k);
            if (k == 4) out.append(row("RECOVER", WALL + 3500, 53_000, "", "", "", "", "", "", "Recorder process restarted"));
            out.append(row("BEGIN", wall, mono, f, "", "2", "", "", "", ""));
            out.append(row("SENSOR", wall, mono, f, "speed_kmh", Double.toString(speeds[k - 1]), "km/h", "146", Long.toString(reads[k - 1]), ""));
            out.append(row("SENSOR", wall, mono, f, "voltage_v", "50.0", "V", "144", Long.toString(reads[k - 1]), ""));
            out.append(row("COMMIT", wall, mono, f, "", "2", "", "", "", ""));
            out.append(row("FAST", wall - 400, mono - 400, f, "speed_kmh", Double.toString(speeds[k - 1] + 0.25), "km/h", "113", Long.toString(mono - 400), ""));
        }
        out.append(row("STOP", WALL + 6500, 4_500, "", "", "", "", "", "", ""));
        return out.toString();
    }
    /** An unconfirmed (unsigned) current: inferred regen labels the frames, and a FAST power sample takes its frame's. */
    private static String unsigned() throws Exception {
        File dir = directory(); RideStore store = new RideStore(dir);
        String id = store.start("scooter", "Unsigned", WALL, 0, "UTC");
        for (int k = 1; k <= 30; k++) {
            long mono = k * 1000L;
            double kmh = k < 12 ? k * 2.5 : Math.max(0, 27.5 - (k - 11) * 3.0);
            double amps = k < 12 ? 12 : 6;
            store.sample(WALL + mono, mono, frame(mono, 200, kmh, 50 - amps * .02, amps, 10 + k * .006),
                    k == 1 ? null : Arrays.asList(speed(kmh + 0.5, mono - 500), power(50.1, amps + 1.5, mono - 450)));
        }
        store.stop(WALL + 30500, 30500);
        return text(new File(dir, id + ".csv"));
    }
    private static String olderRide() throws Exception {
        File dir = directory(); RideStore store = new RideStore(dir);
        store.setCurrentDirection(RideStore.CurrentDirection.POSITIVE_IS_DRAW);
        String id = store.start("scooter", "2.0.8", WALL, 0, "UTC");
        for (int k = 1; k <= 12; k++) {
            long mono = k * 1000L;
            store.sample(WALL + mono, mono, frame(mono, 300, 15 + k, 50, 7, 10 + k * .004));
        }
        store.stop(WALL + 12500, 12500);
        return text(new File(dir, id + ".csv"));
    }

    // ---------------------------------------------------------------- the writer

    /** One writer scenario: ops in order, each with what it did; the journal text and both summaries at the end. */
    private static void writer(ParityExport.Json out) throws Exception {
        out.key("writer").open('[');
        Random random = new Random(1053);
        for (int scenario = 0; scenario < 14; scenario++) {
            File dir = directory(); RideStore store = new RideStore(dir);
            store.setCurrentDirection(RideStore.CurrentDirection.POSITIVE_IS_DRAW);
            out.open('{').key("scenario").num(scenario).key("ops").open('[');
            String id = store.start("scooter-" + scenario, "Writer " + scenario, WALL, 0, "UTC");
            File journal = new File(dir, id + ".csv");
            out.open('{').key("op").str("start").key("scooter").str("scooter-" + scenario).key("label").str("Writer " + scenario)
                    .key("wall").num(WALL).key("mono").num(0).close('}');
            long mono = 0;
            int frames = 12 + random.nextInt(8);
            for (int k = 1; k <= frames; k++) {
                // Now and then a long interval (a new segment), never in scenario 3 (its frame 6 tests the per-frame cap).
                mono += scenario != 3 && random.nextInt(10) == 0 ? 4000 + random.nextInt(3000) : 900 + random.nextInt(250);
                // Failures in the FAST write (scenarios 4 and up): storage fills partway through this frame's FAST rows.
                Map<String, RideStore.Sample> m = frame(mono, 150 + random.nextInt(600), Math.round(random.nextDouble() * 400) / 10.0,
                        Math.round((48 + random.nextDouble() * 4) * 100) / 100.0, Math.round((random.nextDouble() * 40 - 8) * 10) / 10.0, 10 + k * 0.007);
                if (scenario >= 4 && k == 5 + scenario % 4) {
                    int frameBytes = frameBytes(WALL + mono, mono, Long.toString(store.activeSummary().sampleCount + 1), m);
                    long room = frameBytes + 30 + random.nextInt(120);
                    RideStore.appendRoomForTests = room;
                    out.open('{').key("op").str("room").key("bytes").num(room).close('}');
                    if (scenario % 3 == 0) { RideStore.cutFailuresForTests = 1; out.open('{').key("op").str("cutFail").key("count").num(1).close('}'); }
                }
                List<RideStore.Fast> fast = new ArrayList<>();
                int n = random.nextInt(9);
                for (int i = 0; i < n; i++) {
                    long landed = mono - random.nextInt(6200) + (random.nextInt(8) == 0 ? 400 : 0);
                    long asked = random.nextInt(10) == 0 ? -1 : landed - 60 - random.nextInt(200);
                    if (random.nextBoolean()) fast.add(RideStore.Fast.speed(random.nextInt(12) == 0 ? 250 : Math.round(random.nextDouble() * 450) / 10.0, landed, asked));
                    else fast.add(RideStore.Fast.power(Math.round((45 + random.nextDouble() * 10) * 100) / 100.0,
                            random.nextInt(15) == 0 ? 600 : Math.round((random.nextDouble() * 60 - 15) * 10) / 10.0, landed, asked));
                }
                if (scenario >= 4 && k == 5 + scenario % 4) {
                    // The failing frame always has FAST rows to fail in.
                    fast.add(speed(30.5, mono - 700)); fast.add(power(50.25, 12.5, mono - 650)); fast.add(speed(31.5, mono - 300));
                }
                if (scenario == 3 && k == 6) for (int i = 0; i < 70; i++) fast.add(speed(20 + i * 0.1, mono - 2000 + i * 20));  // past MAX_FAST_PER_FRAME
                boolean threw = false;
                try { store.sample(WALL + mono, mono, m, fast); } catch (java.io.IOException e) { threw = true; }
                out.open('{').key("op").str("sample").key("wall").num(WALL + mono).key("mono").num(mono).key("readings").open('[');
                for (Map.Entry<String, RideStore.Sample> e : m.entrySet()) {
                    RideStore.Sample s = e.getValue();
                    out.open('[').str(e.getKey()); if (s.number == null) out.nul(); else out.dbl(s.number);
                    out.str(s.unit).num(s.sourceCmd).num(s.updatedMonoMs).close(']');
                }
                out.close(']').key("fast").open('[');
                for (RideStore.Fast f : fast) {
                    out.open('[').bool(f.isSpeed()).dbl(f.isSpeed() ? f.speedKmh() : f.voltageV()).dbl(f.isSpeed() ? Double.NaN : f.currentA())
                            .num(f.landedMonoMs).num(f.askedMonoMs).close(']');
                }
                out.close(']').key("threw").bool(threw);
                summaryOut(out, "active", activeAccumulator(store));
                String now = text(journal);
                out.key("journalBytes").num(now.getBytes(StandardCharsets.UTF_8).length).key("journalHash").str(RealDataDigest.hash(now)).close('}');
                if (RideStore.appendRoomForTests >= 0 && (scenario >= 4 && k == 5 + scenario % 4)) {
                    RideStore.appendRoomForTests = -1;
                    out.open('{').key("op").str("room").key("bytes").num(-1).close('}');
                }
                if (scenario == 2 && k == 4) { store.markGap(WALL + mono + 400, mono + 400, "link lost"); out.open('{').key("op").str("gap").key("wall").num(WALL + mono + 400).key("mono").num(mono + 400).key("reason").str("link lost").close('}'); }
                if (scenario == 2 && k == 6) { store.heartbeat(WALL + mono + 300, mono + 300); out.open('{').key("op").str("heartbeat").key("wall").num(WALL + mono + 300).key("mono").num(mono + 300).close('}'); }
                if (scenario % 5 == 1 && k == 7) { store.setNotes("note " + scenario); out.open('{').key("op").str("note").key("text").str("note " + scenario).close('}'); }
                // After a failed cut, a rename goes first (scenario 6 and 9: cut failed at frame 7 and 6): it must cut first.
                if (scenario % 3 == 0 && scenario >= 4 && k == 5 + scenario % 4) {
                    store.rename(id, "Renamed " + scenario);
                    out.open('{').key("op").str("rename").key("name").str("Renamed " + scenario).close('}');
                }
            }
            store.stop(WALL + mono + 500, mono + 500);
            out.open('{').key("op").str("stop").key("wall").num(WALL + mono + 500).key("mono").num(mono + 500).close('}');
            out.close(']').key("journal").str(text(journal));
            summaryOut(out, "replay", replayed(journal));
            out.close('}');
            RideStore.appendRoomForTests = -1; RideStore.cutFailuresForTests = 0;
        }
        out.close(']');
    }
    /** The bytes of a frame's own write (BEGIN..COMMIT), as RideStore.sample builds it (its own row()). */
    private static int frameBytes(long wall, long mono, String frame, Map<String, RideStore.Sample> m) throws Exception {
        Method row = RideStore.class.getDeclaredMethod("row", String.class, long.class, long.class, String.class, String.class, String.class,
                String.class, String.class, String.class, String.class, String.class, String.class, String.class);
        row.setAccessible(true);
        StringBuilder rows = new StringBuilder((String) row.invoke(null, "BEGIN", wall, mono, frame, "", Integer.toString(m.size()), "", "", "", "", "", "", ""));
        for (Map.Entry<String, RideStore.Sample> e : m.entrySet()) {
            RideStore.Sample s = e.getValue();
            String age = s.updatedMonoMs < 0 || mono < s.updatedMonoMs ? "" : Long.toString(mono - s.updatedMonoMs);
            rows.append((String) row.invoke(null, "SENSOR", wall, mono, frame, e.getKey(), s.number == null ? "" : Double.toString(s.number), s.text, s.unit,
                    Integer.toString(s.sourceCmd), Long.toString(s.updatedMonoMs), age, "", ""));
        }
        rows.append((String) row.invoke(null, "COMMIT", wall, mono, frame, "", Integer.toString(m.size()), "", "", "", "", "", "", ""));
        return rows.toString().getBytes(StandardCharsets.UTF_8).length;
    }
    private static Object activeAccumulator(RideStore store) throws Exception {
        java.lang.reflect.Field f = RideStore.class.getDeclaredField("active"); f.setAccessible(true); return f.get(store);
    }

    // ---------------------------------------------------------------- FastRecording

    private static void recording(ParityExport.Json out) {
        out.key("recording").open('[');
        Random random = new Random(1057);
        for (int sequence = 0; sequence < 40; sequence++) {
            FastRecording r = new FastRecording();
            out.open('{').key("sequence").num(sequence).key("ops").open('[');
            long t = 10_000 + random.nextInt(5000);
            double kmh = random.nextDouble() * 30, volts = 50, amps = 5;
            for (int i = 0; i < 120; i++) {
                t += 40 + random.nextInt(260);
                kmh = Math.max(0, kmh + random.nextGaussian() * 3); amps = amps + random.nextGaussian() * 6; volts = 50 - amps * 0.03;
                int op = random.nextInt(100);
                out.open('{');
                if (op < 30) {
                    double v = random.nextInt(20) == 0 ? kmh + 15 : Math.round((kmh + random.nextGaussian()) * 10) / 10.0;
                    long ask = t - 50 - random.nextInt(250);
                    out.key("op").str("offerSpeed").key("kmh").dbl(v).key("ask").num(ask).key("land").num(t).key("expect").bool(r.offerSpeed(v, ask, t));
                } else if (op < 55) {
                    double v = Math.round(volts * 100) / 100.0, a = random.nextInt(20) == 0 ? amps + 40 : Math.round((amps + random.nextGaussian() * 2) * 10) / 10.0;
                    long ask = t - 50 - random.nextInt(250);
                    out.key("op").str("offerPower").key("volts").dbl(v).key("amps").dbl(a).key("ask").num(ask).key("land").num(t).key("expect").bool(r.offerPower(v, a, ask, t));
                } else if (op < 68) {
                    double v = Math.round(kmh * 10) / 10.0;
                    r.speedPush(v, t);
                    out.key("op").str("speedPush").key("kmh").dbl(v).key("ms").num(t);
                } else if (op < 80) {
                    double v = Math.round(volts * 100) / 100.0, a = Math.round(amps * 10) / 10.0;
                    r.powerPush(v, a, t);
                    out.key("op").str("powerPush").key("volts").dbl(v).key("amps").dbl(a).key("ms").num(t);
                } else if (op < 85) {
                    r.expire(t);
                    out.key("op").str("expire").key("ms").num(t);
                } else if (op < 93) {
                    long until = t - random.nextInt(800);
                    out.key("op").str("drain").key("until").num(until).key("expect").open('[');
                    for (RideStore.Fast f : r.drain(until)) {
                        out.open('[').bool(f.isSpeed()).dbl(f.isSpeed() ? f.speedKmh() : f.voltageV()).dbl(f.isSpeed() ? Double.NaN : f.currentA())
                                .num(f.landedMonoMs).num(f.askedMonoMs).close(']');
                    }
                    out.close(']');
                } else if (op < 95) {
                    boolean isSpeed = random.nextBoolean(), enabled = random.nextInt(8) != 0, struck = random.nextInt(10) == 0, showing = random.nextInt(4) != 0;
                    FastSpeedReads.Stop stop = random.nextInt(10) == 0 ? FastSpeedReads.Stop.values()[1 + random.nextInt(FastSpeedReads.Stop.values().length - 1)] : FastSpeedReads.Stop.NONE;
                    r.keep(isSpeed, enabled, stop, struck, showing);
                    out.key("op").str("keep").key("speed").bool(isSpeed).key("enabled").bool(enabled).key("stop").str(stop.name()).key("struck").bool(struck).key("showing").bool(showing);
                } else if (op < 96) {
                    r.clear(); out.key("op").str("clear");
                } else if (op < 97) {
                    r.open(); out.key("op").str("open");
                } else if (op < 98) {
                    long ms = t - random.nextInt(300); r.write(ms); out.key("op").str("write").key("ms").num(ms);
                } else {
                    boolean busy = random.nextBoolean(); r.asked(busy, t); out.key("op").str("asked").key("busy").bool(busy).key("ms").num(t);
                }
                // After the op: waiting speed and power samples, and whether each kind is closed.
                out.key("state").str(r.waiting(true) + "," + r.waiting(false) + "," + r.closed(true) + "," + r.closed(false)).close('}');
            }
            out.close(']').key("confirmed").num(r.confirmed()).key("dropped").num(r.dropped()).key("expired").num(r.expired())
                    .key("crossed").num(r.crossed()).key("thinned").num(r.thinned()).close('}');
        }
        out.close(']');
    }
}

/** Whether two chart series hold the same values (RideStoreFastTest.sameValues, here so the exporter needs no test class). */
final class ParityExportRideFastSame {
    private ParityExportRideFastSame() {}
    static boolean same(RideChartData.Series a, RideChartData.Series b) {
        if (a.values.size() != b.values.size()) return false;
        for (int i = 0; i < a.values.size(); i++) {
            RideChartData.Value x = a.values.get(i), y = b.values.get(i);
            if (x.time != y.time || x.segment != y.segment || !java.util.Objects.equals(x.value, y.value)) return false;
        }
        return true;
    }
}
