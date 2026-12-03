package com.jjricks.volt;

import android.content.Context;
import android.database.Cursor;
import android.database.sqlite.SQLiteDatabase;
import android.database.sqlite.SQLiteOpenHelper;

import java.io.File;
import java.lang.reflect.Field;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.StandardCopyOption;
import java.util.*;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;

/**
 * Runs Android's TelemetryHistory (the source file, unchanged) on the JVM over SQLite, through
 * tools/ios/history-check/shims. Its clock is the real one, so the script is laid out back from the moment it runs
 * (T0 is midnight UTC 45 days before), the recording finishes inside the minute that gates maintenance, and retention
 * runs where the script says, through TelemetryHistory.applyRetention(db, end). Synthetic data only.
 *
 *   golden <out.json> <out.db>   records a scripted month and a half of readings for two scooters (sessions, gaps, a
 *                                clock jump, history off, repeats, unknown keys), writes the steps, the tables, the
 *                                latest snapshots, the charts' points at every window and the storage counts, then
 *                                the size-pressure case; and leaves Android's database at out.db
 *   read <db> <now> <t0> <out.json>   opens a database (the iPhone's) with TelemetryHistory and writes the same
 *                                reading side at that now: tables, latest, points, recorded keys
 */
final class HistoryCheck {
    private HistoryCheck() { }

    static final long DAY = 86400000L;
    static long T0;
    static final String A = "A0000000-0000-4000-8000-00000000000A", B = "B0000000-0000-4000-8000-00000000000B";
    static final String[] CHART_KEYS = {"battery_percent", "speed_kmh", "odometer_km", "voltage_v"};
    static final long[] WINDOWS = {0, 3600000L, 12 * 3600000L, 7 * DAY, 30 * DAY, 365 * DAY};

    public static void main(String[] args) throws Exception {
        if (args.length == 3 && args[0].equals("golden")) golden(new File(args[1]), new File(args[2]));
        else if (args.length == 5 && args[0].equals("read")) { T0 = Long.parseLong(args[3]); read(new File(args[1]), Long.parseLong(args[2]), new File(args[4])); }
        else { System.err.println("usage: HistoryCheck golden <out.json> <out.db> | read <db> <now> <t0> <out.json>"); System.exit(2); }
    }

    // MARK: the script

    static final class Step {
        long now, session, captured; String profile; boolean enabled;
        List<Object[]> readings = new ArrayList<>(); // key, value, number (Double or null), wall, live
        Map<String, Integer> features = new LinkedHashMap<>();
    }

    static double r1(double v) { return Math.round(v * 10) / 10.0; }

    /** The scripted readings: deterministic, synthetic. */
    static List<Step> script() {
        List<Step> steps = new ArrayList<>();
        long session = 0;
        // Day by day for 45 days: A rides most days (a session of 20 minutes at five-second reports), B every fifth day.
        for (int day = 0; day < 45; day++) {
            for (String profile : new String[] {A, B}) {
                if (profile.equals(A) ? day % 7 == 6 : day % 5 != 0) continue;
                session++;
                long start = T0 + day * DAY + (profile.equals(A) ? 8 * 3600000L : 18 * 3600000L) + day * 37000L;
                int reports = profile.equals(A) ? 240 : 60;
                for (int i = 0; i < reports; i++) {
                    long wall = start + i * 5000L;
                    // A break mid-session (more than three detail intervals) on day 3, and a repeat of the last report.
                    if (day == 3 && i >= 100 && i < 110) continue;
                    Step s = new Step();
                    s.now = wall + 1200; s.profile = profile; s.session = session; s.captured = wall;
                    s.enabled = !(day == 10 && profile.equals(A) && i >= 120); // history switched off part-way
                    double battery = r1(95 - (i * 0.08) - (day % 5));
                    double speed = r1(12 + 10 * Math.sin(i / 9.0));
                    s.readings.add(new Object[] {"battery_percent", (int) battery + " %", battery, wall, true});
                    s.readings.add(new Object[] {"speed_kmh", speed + " km/h", speed, wall, true});
                    s.readings.add(new Object[] {"voltage_v", r1(40 + battery / 10) + " V", r1(40 + battery / 10), wall, true});
                    if (i % 12 == 0) s.readings.add(new Object[] {"odometer_km", "", r1(100 + day * 3.1 + i * 0.01), wall, true});
                    if (i % 30 == 0) s.readings.add(new Object[] {"lock_status", "Unlocked (0)", null, wall, true});
                    if (i % 60 == 0) s.readings.add(new Object[] {"made_up_key", "1", 1.0, wall, true});
                    if (i % 24 == 5) s.readings.add(new Object[] {"temperature_c", "21 °C", 21.0 + (i % 5), wall - 4000, i % 48 != 5});
                    if (i == 0) s.features.put("tail_light", day % 2);
                    steps.add(s);
                    if (day == 4 && i == 50) { Step repeat = copy(s); repeat.now += 5000; steps.add(repeat); }
                }
            }
            // Day 20: a new session for A with the same wall times as the last report of the previous one (session change
            // records again).
            if (day == 20) {
                Step last = null;
                for (int k = steps.size() - 1; k >= 0; k--) if (steps.get(k).profile.equals(A)) { last = steps.get(k); break; }
                if (last != null) { Step again = copy(last); again.session = ++session; again.now += 2000; steps.add(again); }
            }
        }
        return steps;
    }

    static Step copy(Step s) {
        Step c = new Step();
        c.now = s.now; c.profile = s.profile; c.session = s.session; c.captured = s.captured; c.enabled = s.enabled;
        for (Object[] r : s.readings) c.readings.add(r.clone());
        c.features.putAll(s.features);
        return c;
    }

    static TelemetryHistory.Snapshot snapshot(Step s) {
        Map<String, TelemetryHistory.Reading> readings = new LinkedHashMap<>();
        for (Object[] r : s.readings) {
            String key = (String) r[0];
            readings.put(key, new TelemetryHistory.Reading(key, key, "Ride", (String) r[1], TelemetryHistory.unitFor(key),
                    (Double) r[2], (Long) r[3], (Boolean) r[4]));
        }
        return new TelemetryHistory.Snapshot(readings, s.features, s.captured);
    }

    // MARK: waiting on the worker

    interface Call<T> { void run(java.util.function.Consumer<T> done); }
    static <T> T await(Call<T> call) throws InterruptedException {
        Object[] box = new Object[1];
        CountDownLatch latch = new CountDownLatch(1);
        call.run(v -> { box[0] = v; latch.countDown(); });
        if (!latch.await(120, TimeUnit.SECONDS)) throw new IllegalStateException("history worker stalled");
        @SuppressWarnings("unchecked") T result = (T) box[0];
        return result;
    }
    static void drain(TelemetryHistory h) throws InterruptedException { await(done -> h.storage(done::accept)); }

    // MARK: golden

    static void golden(File out, File dbOut) throws Exception {
        File work = Files.createTempDirectory("history-check").toFile();
        long clock = System.currentTimeMillis();
        T0 = clock / DAY * DAY - 45 * DAY;
        try {
            TelemetryHistory h = new TelemetryHistory(new Context(work));
            StringBuilder json = new StringBuilder("{\n\"t0\":" + T0 + ",\n\"clock\":" + clock + ",\n\"steps\":[\n");
            List<Step> steps = script();
            for (int i = 0; i < steps.size(); i++) {
                Step s = steps.get(i);
                h.record(s.profile, snapshot(s), s.session, s.enabled);
                if (i % 200 == 0) drain(h);
                json.append(i == 0 ? "" : ",\n").append(stepJson(s));
            }
            drain(h);
            long end = System.currentTimeMillis();
            // Maintenance runs again only a minute after the first record (or above 22 MiB): the iPhone replays the
            // script at one instant, so the recording must finish inside that minute.
            if (end - clock > 50000) throw new IllegalStateException("recording took " + (end - clock) + " ms; it must take under 50 s");
            TelemetryHistory.applyRetention(db(h), end);
            TelemetryHistory.Storage storage = await(done -> h.storage(done::accept));
            json.append("\n],\n\"end\":").append(end).append(",\n");
            json.append("\"storage\":[").append(storage.detailedRows).append(',').append(storage.minuteRows).append(',').append(storage.dailyRows)
                    .append(",\"").append(storage.status).append("\"],\n");
            json.append(readSide(h, work, end)).append(",\n");
            // Clearing one scooter, then its counts.
            await(done -> h.clear(B, () -> done.accept(null)));
            TelemetryHistory.Storage cleared = await(done -> h.storage(done::accept));
            json.append("\"afterClearB\":[").append(cleared.detailedRows).append(',').append(cleared.minuteRows).append(',')
                    .append(cleared.dailyRows).append(",\"").append(cleared.status).append("\"],\n");
            h.closeAndAwait(60000);
            json.append("\"pressure\":").append(pressure(work)).append("\n}\n");
            Files.write(out.toPath(), json.toString().getBytes(StandardCharsets.UTF_8));
        } finally { deleteTree(work); }
        // Android's own database for the iPhone to open: the script again, without the clear.
        File again = Files.createTempDirectory("history-check-db").toFile();
        try {
            TelemetryHistory h = new TelemetryHistory(new Context(again));
            for (Step s : script()) h.record(s.profile, snapshot(s), s.session, s.enabled);
            drain(h);
            TelemetryHistory.applyRetention(db(h), System.currentTimeMillis());
            h.closeAndAwait(120000);
            Files.copy(new File(again, "telemetry-history.db").toPath(), dbOut.toPath(), StandardCopyOption.REPLACE_EXISTING);
        } finally { deleteTree(again); }
    }

    static String stepJson(Step s) {
        StringBuilder b = new StringBuilder("[").append(s.now).append(",\"").append(s.profile).append("\",").append(s.session)
                .append(',').append(s.captured).append(',').append(s.enabled).append(",[");
        for (int i = 0; i < s.readings.size(); i++) {
            Object[] r = s.readings.get(i);
            b.append(i == 0 ? "" : ",").append("[\"").append(r[0]).append("\",\"").append(r[1]).append("\",")
                    .append(r[2] == null ? "null" : "\"" + hex((Double) r[2]) + "\"").append(',').append(r[3]).append(',').append(r[4]).append(']');
        }
        b.append("],{");
        int i = 0;
        for (Map.Entry<String, Integer> e : s.features.entrySet()) b.append(i++ == 0 ? "" : ",").append('"').append(e.getKey()).append("\":").append(e.getValue());
        return b.append("}]").toString();
    }

    static String hex(double v) { return Long.toHexString(Double.doubleToRawLongBits(v)); }

    // MARK: the reading side (the same for Android's database and the iPhone's)

    static SQLiteDatabase db(TelemetryHistory h) throws Exception {
        Field f = TelemetryHistory.class.getDeclaredField("helper");
        f.setAccessible(true);
        return ((SQLiteOpenHelper) f.get(h)).getWritableDatabase();
    }

    static String readSide(TelemetryHistory h, File folder, long now) throws Exception {
        StringBuilder b = new StringBuilder();
        // Tables, row by row in rowid order (read on the worker, after everything before it).
        String[] tables = {"profiles", "keys", "detail", "minute", "daily"};
        b.append("\"tables\":{");
        for (int t = 0; t < tables.length; t++) {
            String table = tables[t];
            String rows = await(done -> h.storage(s -> {
                try { done.accept(dump(db(h), table)); } catch (Exception e) { throw new RuntimeException(e); }
            }));
            b.append(t == 0 ? "" : ",").append('"').append(table).append("\":").append(rows);
        }
        b.append("},\n\"latest\":{");
        int p = 0;
        for (String profile : new String[] {A, B}) {
            TelemetryHistory.Snapshot snap = await(done -> h.load(profile, done::accept));
            b.append(p++ == 0 ? "" : ",").append('"').append(profile).append("\":[").append(snap.capturedWallMs).append(",{");
            int i = 0;
            for (TelemetryHistory.Reading r : snap.readings.values())
                b.append(i++ == 0 ? "" : ",").append('"').append(r.key).append("\":[").append(r.capturedWallMs).append(',')
                        .append(r.value == null ? "null" : quote(r.value)).append(',').append(r.number == null ? "null" : "\"" + hex(r.number) + "\"").append(']');
            b.append("},{");
            i = 0;
            for (Map.Entry<String, Integer> e : new TreeMap<>(snap.features).entrySet())
                b.append(i++ == 0 ? "" : ",").append('"').append(e.getKey()).append("\":").append(e.getValue());
            b.append("}]");
        }
        b.append("},\n\"recordedKeys\":{");
        p = 0;
        for (String profile : new String[] {A, B}) {
            Set<String> keys = await(done -> h.recordedKeys(profile, done::accept));
            b.append(p++ == 0 ? "" : ",").append('"').append(profile).append("\":[");
            int i = 0;
            for (String k : new TreeSet<>(keys)) b.append(i++ == 0 ? "" : ",").append('"').append(k).append('"');
            b.append(']');
        }
        b.append("},\n\"windows\":[");
        int w = 0;
        for (String profile : new String[] {A, B})
            for (String key : CHART_KEYS)
                for (long window : WINDOWS) {
                    List<TelemetryHistory.Point> points = await(done -> h.queryWindow(profile, key, window, now, done::accept));
                    b.append(w++ == 0 ? "\n" : ",\n").append("[\"").append(profile).append("\",\"").append(key).append("\",").append(window).append(',').append(points(points)).append(']');
                }
        b.append("],\n\"ranges\":[");
        long[][] ranges = {{now - 2 * 3600000L, now}, {now - 3 * DAY, now - 2 * DAY}, {now - 20 * DAY, now - 10 * DAY}, {T0, now}, {T0 + 3 * DAY, T0 + 4 * DAY}};
        w = 0;
        for (long[] range : ranges)
            for (String key : CHART_KEYS) {
                List<TelemetryHistory.Point> points = await(done -> h.query(A, key, range[0], range[1], done::accept));
                b.append(w++ == 0 ? "\n" : ",\n").append("[\"").append(key).append("\",").append(range[0]).append(',').append(range[1]).append(',').append(points(points)).append(']');
            }
        return b.append("]").toString();
    }

    static String points(List<TelemetryHistory.Point> points) {
        StringBuilder b = new StringBuilder("[");
        for (int i = 0; i < points.size(); i++) {
            TelemetryHistory.Point p = points.get(i);
            b.append(i == 0 ? "" : ",").append('[').append(p.wallMs).append(",\"").append(hex(p.value)).append("\",").append(p.gapBefore).append(']');
        }
        return b.append(']').toString();
    }

    static String dump(SQLiteDatabase db, String table) {
        StringBuilder b = new StringBuilder("[");
        try (Cursor c = db.rawQuery("SELECT * FROM " + table + " ORDER BY rowid", null)) {
            int n = 0;
            for (boolean ok = c.moveToFirst(); ok; ok = c.moveToNext()) {
                b.append(n++ == 0 ? "" : ",").append('[');
                int columns = table.equals("profiles") || table.equals("keys") ? 2 : table.equals("detail") ? 5 : 11;
                for (int i = 0; i < columns; i++) {
                    b.append(i == 0 ? "" : ",");
                    boolean real = table.equals("detail") ? i == 3 : (i == 3 || i == 5);
                    if (c.isNull(i)) b.append("null");
                    else if (columns == 2 && i == 1) b.append(quote(c.getString(i)));
                    else if (real) b.append('"').append(hex(c.getDouble(i))).append('"');
                    else b.append(c.getLong(i));
                }
                b.append(']');
            }
        }
        return b.append(']').toString();
    }

    static String quote(String s) {
        StringBuilder b = new StringBuilder("\"");
        for (char ch : s.toCharArray()) {
            if (ch == '"' || ch == '\\') b.append('\\').append(ch);
            else if (ch < 0x20) b.append(String.format("\\u%04x", (int) ch));
            else b.append(ch);
        }
        return b.append('"').toString();
    }

    // MARK: size pressure

    /** Fills detail rows until more than 21 MiB is used (pressure starts above 20 MiB; the file stops at 24), then runs
     * the retention rules at a fixed now: the oldest rows go 2000 at a time until 20 MiB or less is used. */
    static String pressure(File work) throws Exception {
        File folder = new File(work, "pressure");
        TelemetryHistory h = new TelemetryHistory(new Context(folder));
        await(done -> h.storage(done::accept)); // creates the file
        SQLiteDatabase db = db(h);
        long inserted = fill(db);
        long before = count(db, "detail");
        TelemetryHistory.applyRetention(db, T0 + 2 * DAY);
        String result = "[" + inserted + "," + before + "," + count(db, "detail") + "," + first(db) + "]";
        h.closeAndAwait(60000);
        return result;
    }

    /** The fill both phones run: ten keys, one row each per second from T0, in transactions of 10,000. */
    static long fill(SQLiteDatabase db) {
        db.execSQL("INSERT OR IGNORE INTO profiles(id,name) VALUES(1,'" + A + "')");
        for (int k = 1; k <= 10; k++) db.execSQL("INSERT OR IGNORE INTO keys(id,name) VALUES(" + k + ",'k" + k + "')");
        long n = 0;
        while (used(db) <= 21L * 1024 * 1024) {
            db.beginTransaction();
            try {
                for (int i = 0; i < 10000; i++, n++)
                    db.execSQL("INSERT INTO detail(pid,kid,wall,value,session) VALUES(1,?,?,?,1)",
                            new Object[] {n % 10 + 1, T0 + (n / 10) * 1000, (double) (n % 997) / 7});
                db.setTransactionSuccessful();
            } finally { db.endTransaction(); }
        }
        return n;
    }

    static long used(SQLiteDatabase db) {
        return Math.max(0, pragma(db, "page_count") - pragma(db, "freelist_count")) * pragma(db, "page_size");
    }
    static long pragma(SQLiteDatabase db, String key) { try (Cursor c = db.rawQuery("PRAGMA " + key, null)) { return c.moveToFirst() ? c.getLong(0) : 0; } }
    static long count(SQLiteDatabase db, String table) { try (Cursor c = db.rawQuery("SELECT COUNT(*) FROM " + table, null)) { return c.moveToFirst() ? c.getLong(0) : 0; } }
    static long first(SQLiteDatabase db) { try (Cursor c = db.rawQuery("SELECT MIN(wall) FROM detail", null)) { return c.moveToFirst() ? c.getLong(0) : 0; } }

    // MARK: read

    static void read(File database, long now, File out) throws Exception {
        File work = Files.createTempDirectory("history-read").toFile();
        try {
            Files.copy(database.toPath(), new File(work, "telemetry-history.db").toPath());
            TelemetryHistory h = new TelemetryHistory(new Context(work));
            String side = readSide(h, work, now);
            h.closeAndAwait(60000);
            Files.write(out.toPath(), ("{\n" + side + "\n}\n").getBytes(StandardCharsets.UTF_8));
        } finally { deleteTree(work); }
    }

    static void deleteTree(File f) {
        File[] children = f.listFiles();
        if (children != null) for (File c : children) deleteTree(c);
        f.delete();
    }
}
