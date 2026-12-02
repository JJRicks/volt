package com.jjricks.volt;

import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.StringReader;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Random;

/**
 * The iPhone parity kit's golden cases for ride recording and the ride store on disk (ios/Parity/rides-recorder-v1.json;
 * ios/README.md, "Parity kit"): the journal's file format, byte for byte. Every script below runs through a real
 * RideStore (and RideHold) in a temporary folder; the Swift side runs the same operations through RideLibrary and must
 * write the same bytes, and must read Java's journals into the same summaries.
 *
 * - "doubles": Double.toString and Double.valueOf, the journal's numbers (telemetry-shaped values, edges, random bits).
 * - "utc": the recorded_utc column (SimpleDateFormat in UTC).
 * - "csv": csvRow's quoting and csvRecord's reading.
 * - "scripts": recordings (samples, gaps, heartbeats, directions, notes, charge standings, renames, every stop reason, the
 *   short-ride rule with and without a hold, Undo, purge, delete, a crash with a torn tail and its recovery). Each
 *   journal's final text, each stop's outcome, and every ride's summary as RideStore.get reads it.
 * - "reads": hand-damaged journals (malformed rows, broken frames, unreadable numbers, CRLF, quotes) and their summary.
 * - "repairs": unfinished journals and the text RideStore's recovery leaves (repairTail plus RECOVER).
 *
 * Synthetic data only: made-up scooter ids, labels and readings.
 */
final class ParityExportRideRecorder {
    private ParityExportRideRecorder() {}

    private static final List<File> folders = new ArrayList<>();

    static String build() throws Exception {
        ParityExport.Json out = new ParityExport.Json();
        out.open('{');
        out.key("format").str("volt-parity").key("version").num(ParityExport.VERSION).key("generator").str("tests/ParityExportRideRecorder.java")
                .key("covers").str("RideStore's journal format (Double.toString, the UTC stamp, CSV quoting and reading), its "
                        + "recording calls, stop reasons, the short-ride rule with RideHold's Undo and purge, rename, notes, delete, "
                        + "list order, recovery of an unfinished journal (repairTail, RECOVER) and the replay of damaged journals");
        try {
            doubles(out);
            utc(out);
            csv(out);
            scripts(out);
            reads(out);
            repairs(out);
            autoStart(out);
        } finally {
            for (File folder : folders) delete(folder);
        }
        out.close('}');
        return out.toString();
    }

    // ---------------------------------------------------------------- numbers

    private static void doubles(ParityExport.Json out) {
        List<Double> values = new ArrayList<>(Arrays.asList(0.0, -0.0, 1.0, -1.0, 0.1, 0.2, 0.1 + 0.2, 0.3, 1e-3, 0.001, 9.999999999999998e-4,
                1e-4, 1e7, 9999999.999999998, 1e7 - 1, 12345678.9, 1e16, 1e21, 1e22, 1e23, 2e23, 4.35, 100.0, 1234.5, 48.3, 2.5e-5,
                Double.MIN_VALUE, Double.MAX_VALUE, Double.MIN_NORMAL, 1.0 / 3, 2.0 / 3, Math.PI, Math.E, 5e-324, 123456789012345680.0,
                0.5, 0.25, 0.125, 1e-10, 1e10, 3.0e-3, 2.0e-3, 1.0e-5, 8.41e21, 5.0e-7, 9.007199254740993e15));
        values.add(Double.NaN); values.add(Double.POSITIVE_INFINITY); values.add(Double.NEGATIVE_INFINITY);
        Random random = new Random(41);
        // Telemetry-shaped: raw counts scaled the ways Telemetry and the service scale them.
        for (int i = 0; i < 1500; i++) {
            int raw = random.nextInt(4000) - 500;
            values.add(raw / 10.0); values.add(raw * 0.1); values.add(raw / 100.0); values.add(raw * 0.01); values.add(raw / 1000.0);
            values.add(raw * 0.001); values.add(raw * 1.609344); values.add(raw / 1.609344); values.add(raw * 0.0001);
        }
        // Powers of ten by multiplication and division only: Math.pow's last bits differ between platforms' JDKs.
        for (int i = 0; i < 1500; i++) {
            int exponent = random.nextInt(30) - 12;
            double scale = 1;
            for (int k = 0; k < Math.abs(exponent); k++) scale = exponent > 0 ? scale * 10 : scale / 10;
            values.add(random.nextDouble() * scale);
        }
        for (int i = 0; i < 1500; i++) {
            double d = Double.longBitsToDouble(random.nextLong());
            if (!Double.isNaN(d)) values.add(d);
        }
        out.key("doubles").open('[');
        for (double d : values) {
            // Left out: from 1e16 to 1e24, JDK 17's Double.toString (CI's, and Android's) can print one digit more than the
            // shortest (5.9495417319624888E16, 1.9999999999999998E23) where JDK 19 and later and Swift print the shortest.
            // No scooter reading comes near; such a number still reads back as the same double on either side.
            if (Math.abs(d) >= 1e16 && Math.abs(d) < 1e24) continue;
            out.open('{').key("value").dbl(d).key("expect").str(Double.toString(d)).close('}');
        }
        out.close(']');
        String[] texts = {"1", "1.", ".5", "-.5", "1e5", "1E+5", "1e-5", "-0", "+3.5", " 2.5 ", "\t7\n", "NaN", "Infinity", "-Infinity",
                "+Infinity", "1.5f", "1d", "2.5D", "abc", "", " ", "1e", "e5", "--1", "1,5", "1.2.3", "0.000", "00012.5000", "1e400",
                "1e-400", "inf", "nan", "Inf", "1_000", ".", "-", "+", "4.9E-324", "1.7976931348623157E308"};
        out.key("parses").open('[');
        for (String text : texts) {
            out.open('{').key("text").str(text).key("expect");
            try { out.dbl(Double.valueOf(text)); } catch (NumberFormatException failed) { out.nul(); }
            out.close('}');
        }
        out.close(']');
    }

    private static void utc(ParityExport.Json out) throws Exception {
        long[] walls = {0, 1, 999, 1000, 59_999, 86_399_999, 86_400_000, 951_782_400_000L, 951_868_799_999L, 1_764_633_600_000L,
                1_798_761_599_999L, 4_102_444_800_000L, 253_402_300_799_999L, 1_234_567_890_123L};
        Random random = new Random(43);
        long[] more = new long[60];
        for (int i = 0; i < more.length; i++) more[i] = (long) (random.nextDouble() * 4_102_444_800_000L);
        java.lang.reflect.Method utc = RideStore.class.getDeclaredMethod("utc", long.class);
        utc.setAccessible(true);
        out.key("utc").open('[');
        for (long[] list : new long[][] {walls, more})
            for (long wall : list) out.open('{').key("wall").num(wall).key("expect").str((String) utc.invoke(null, wall)).close('}');
        out.close(']');
    }

    private static void csv(ParityExport.Json out) throws Exception {
        java.lang.reflect.Method row = RideStore.class.getDeclaredMethod("csvRow", List.class);
        row.setAccessible(true);
        String[][] rows = {{"a", "b", "c"}, {"", "", ""}, {"comma,inside", "quote\"inside", "line\nfeed"}, {"cr\rhere", "\"", ","},
                {"été", "温度", "🛴 scooter"}, {null, "x", null}, {"  spaced  ", "tab\there", "semi;colon"}};
        out.key("csvRows").open('[');
        for (String[] values : rows) {
            out.open('{').key("values").open('[');
            for (String v : values) { if (v == null) out.nul(); else out.str(v); }
            out.close(']').key("expect").str((String) row.invoke(null, Arrays.asList(values))).close('}');
        }
        out.close(']');
        String[] texts = {"a,b,c\n", "a,b,c", "a,b\r\nc,d\n", "\"a,b\",c\n", "\"a\"\"b\",c\n", "\"line\nfeed\",x\n", "x\"y,z\n",
                "\"a\"b,c\n", "\"\"\"\",\n", ",,\n\n", "\"open,never closed\n", "a,\"b\"\"\"\"c\",d\n", "\"cr\r\",x\n", "1,é,🛴\n"};
        out.key("csvRecords").open('[');
        for (String text : texts) {
            out.open('{').key("text").str(text).key("expect").open('[');
            StringReader reader = new StringReader(text);
            List<String> record;
            while ((record = RideStore.csvRecord(reader)) != null) {
                out.open('[');
                for (String field : record) out.str(field);
                out.close(']');
            }
            out.close(']').close('}');
        }
        out.close(']');
    }

    // ---------------------------------------------------------------- scripts

    /** One script: operations on a RideStore in its own folder, recorded as they run. */
    private static final class Script {
        final String name;
        final File folder, held;
        RideStore store;
        final List<String> ids = new ArrayList<>();
        final ParityExport.Json ops;
        Script(String name, ParityExport.Json out) throws Exception {
            this.name = name; this.ops = out;
            out.open('{').key("name").str(name).key("ops").open('[');
            folder = Files.createTempDirectory("volt-parity-recorder-").toFile();
            folders.add(folder);
            held = new File(folder, "held");
            store = new RideStore(new File(folder, "rides"));
            // As ScooterService does at every start: a discarded ride is always held for its Undo window.
            store.holdDiscards(new RideHold(held));
        }
        File rides() { return new File(folder, "rides"); }
        File journal(int index) { return new File(rides(), ids.get(index) + ".csv"); }
        int active() { String id = store.activeId(); return id == null ? -1 : ids.indexOf(id); }

        void direction(String direction) throws Exception {
            ops.open('[').str("direction").str(direction).close(']');
            store.setCurrentDirection(RideStore.CurrentDirection.valueOf(direction));
        }
        void start(String scooter, String label, long wall, long mono, String zone) throws Exception {
            ops.open('[').str("start").str(scooter).str(label).num(wall).num(mono);
            if (zone == null) ops.nul(); else ops.str(zone);
            ops.close(']');
            ids.add(store.start(scooter, label, wall, mono, zone));
        }
        void sample(long wall, long mono, List<Object[]> readings) throws Exception {
            ops.open('[').str("sample").num(wall).num(mono).open('[');
            Map<String, RideStore.Sample> values = new LinkedHashMap<>();
            for (Object[] r : readings) {
                String key = (String) r[0]; Double number = (Double) r[1]; String text = (String) r[2], unit = (String) r[3];
                int cmd = (Integer) r[4]; long updated = (Long) r[5];
                ops.open('[').str(key);
                if (number == null) ops.nul(); else ops.dbl(number);
                if (text == null) ops.nul(); else ops.str(text);
                if (unit == null) ops.nul(); else ops.str(unit);
                ops.num(cmd).num(updated).close(']');
                values.put(key, new RideStore.Sample(number, text, unit, cmd, updated));
            }
            ops.close(']').close(']');
            store.sample(wall, mono, values);
        }
        void gap(long wall, long mono, String reason) throws Exception {
            ops.open('[').str("gap").num(wall).num(mono).str(reason).close(']');
            store.markGap(wall, mono, reason);
        }
        void switchedOff() { ops.open('[').str("switchedOff").close(']'); store.markGapSwitchedOff(); }
        void heartbeat(long wall, long mono) throws Exception {
            ops.open('[').str("heartbeat").num(wall).num(mono).close(']');
            store.heartbeat(wall, mono);
        }
        void note(String text) throws Exception { ops.open('[').str("note").str(text).close(']'); store.setNotes(text); }
        void charge(String standing) throws Exception {
            ops.open('[').str("charge");
            if (standing == null) ops.nul(); else ops.str(standing);
            ops.close(']');
            store.markChargeExemption(standing);
        }
        void rename(int index, String name) throws Exception {
            ops.open('[').str("rename").num(index).str(name);
            try { store.rename(ids.get(index), name); ops.str("ok"); }
            catch (IllegalArgumentException | IOException refused) { ops.str("refused"); }
            ops.close(']');
        }
        /** phoneKm: null for none, NaN for "never asked" (no supplier); discarding: null for none, else its answer. */
        void stop(long wall, long mono, String reason, boolean discardShort, Double phoneKm, Boolean discarding) throws Exception {
            ops.open('[').str("stop").num(wall).num(mono).str(reason).bool(discardShort);
            if (phoneKm == null) ops.nul(); else ops.dbl(phoneKm);
            if (discarding == null) ops.nul(); else ops.bool(discarding);
            int index = active();
            final Double km = phoneKm;
            RideStore.Summary summary = store.stop(wall, mono, reason, discardShort, km == null ? null : () -> km,
                    discarding == null ? null : id -> discarding);
            ops.open('{').key("expect").open('{').key("ride").num(index).key("discarded").bool(store.lastStopDiscarded())
                    .key("lastStopWallMs").num(store.lastStopWallMs()).key("lastStopAutomatic").bool(store.lastStopAutomatic())
                    .key("summary").open('{');
            summary(ops, summary);
            ops.close('}').close('}').close('}');
            ops.close(']');
        }
        void restore(int index) {
            ops.open('[').str("restore").num(index).open('{').key("expect").bool(store.restoreHeld(ids.get(index))).close('}').close(']');
        }
        void purge(long now) {
            ops.open('[').str("purge").num(now);
            List<String> removed = new RideHold(held).purge(now);
            ops.open('{').key("expect").open('[');
            for (String id : removed) ops.num(ids.indexOf(id));
            ops.close(']').close('}').close(']');
        }
        void delete(int index) throws Exception {
            ops.open('[').str("delete").num(index).open('{').key("expect").bool(store.delete(ids.get(index))).close('}').close(']');
        }
        /** A crash: the process goes, with whatever text a torn write left on the active journal, and a new store recovers. */
        void crash(String torn) throws Exception {
            int index = active();
            ops.open('[').str("crash").num(index).str(torn).close(']');
            try (FileOutputStream append = new FileOutputStream(journal(index), true)) { append.write(torn.getBytes(StandardCharsets.UTF_8)); }
            store = new RideStore(rides());
            store.holdDiscards(new RideHold(held));
        }
    }

    private static void scripts(ParityExport.Json out) throws Exception {
        out.key("scripts").open('[');
        plain(out);
        gaps(out);
        stops(out);
        shortRides(out);
        crashes(out);
        oddText(out);
        clocks(out);
        out.close(']');
    }

    private static void finish(ParityExport.Json out, Script s) throws Exception {
        out.close(']').key("rides").open('[');
        for (int i = 0; i < s.ids.size(); i++) {
            File journal = s.journal(i);
            File heldJournal = new File(new File(s.held, s.ids.get(i)), s.ids.get(i) + ".csv");
            out.open('{');
            out.key("journal");
            if (journal.isFile()) out.str(new String(Files.readAllBytes(journal.toPath()), StandardCharsets.UTF_8)); else out.nul();
            out.key("held").bool(heldJournal.isFile());
            out.key("expect").open('{');
            RideStore.Summary summary = journal.isFile() ? s.store.get(s.ids.get(i)) : null;
            if (summary != null) summary(out, summary);
            out.close('}');
            out.close('}');
        }
        out.close(']').key("list").open('[');
        for (RideStore.Summary summary : s.store.list()) out.num(s.ids.indexOf(summary.id));
        out.close(']').key("active").num(s.active());
        // The learned range from the folder (RideStore.learnedRange) for the first ride's scooter.
        if (!s.ids.isEmpty()) {
            String profile = firstScooter(s);
            if (profile != null) {
                LearnedRangeEstimate.Result learned = s.store.learnedRange(profile, LEARNED_NOW);
                out.key("learned").open('{').key("profile").str(profile).key("expect").open('[').str(learned.status.name()).str(learned.model.name())
                        .num(learned.rides).num(learned.rejectedRides).num(learned.unreadableRides).num(learned.energyRides).num(learned.gaugePoints)
                        .dbl(learned.distanceKm);
                if (learned.fullRangeKm == null) out.nul(); else out.dbl(learned.fullRangeKm);
                if (learned.whPerKm == null) out.nul(); else out.dbl(learned.whPerKm);
                out.close(']').close('}');
            }
        }
        out.close('}');
    }

    static final long LEARNED_NOW = 1_766_000_000_000L;
    private static String firstScooter(Script s) throws Exception {
        for (int i = 0; i < s.ids.size(); i++) {
            File journal = s.journal(i);
            if (journal.isFile()) { RideStore.Summary summary = s.store.get(s.ids.get(i)); if (summary != null) return summary.scooterId; }
        }
        return null;
    }

    private static List<Object[]> readings(Random random, long mono, int step) {
        List<Object[]> r = new ArrayList<>();
        int speedRaw = Math.max(0, 180 + random.nextInt(80) - 40 - (step % 50 == 0 ? 200 : 0));
        double voltage = (4800 + random.nextInt(300) - step) / 100.0, current = (random.nextInt(2400) - 300) / 100.0;
        r.add(new Object[] {"voltage_v", voltage, String.format(java.util.Locale.US, "%.2f V", voltage), "", 0x72, mono - random.nextInt(400)});
        r.add(new Object[] {"current_a", current, String.format(java.util.Locale.US, "%.2f A", current), "", 0x72, mono - random.nextInt(400)});
        r.add(new Object[] {"speed_kmh", speedRaw * 0.1, String.format(java.util.Locale.US, "%.1f km/h", speedRaw * 0.1), "", 0x76, mono - random.nextInt(900)});
        r.add(new Object[] {"battery_percent", (double) (90 - step / 20), (90 - step / 20) + "%", "", 0x70, mono - 1200});
        r.add(new Object[] {"odometer_km", (12_000 + step * 5) / 10.0, ((12_000 + step * 5) / 10.0) + " km", "", 0x73, mono - 500});
        r.add(new Object[] {"trip_km", step * 0.005, null, "", 0x73, mono - 500});
        r.add(new Object[] {"temperature_c", 21 + step * 0.01, "21 °C", "", 0x74, mono - 2000});
        r.add(new Object[] {"current_sign_state", 1.0, "1", "", 0x72, mono - 100});
        r.add(new Object[] {"driving_mode", 3.0, "SPORT", "", 0x75, mono - 4000});
        r.add(new Object[] {"charging_state", 0.0, "Not charging", "", 0x70, mono - 1200});
        r.add(new Object[] {"serial", null, "SYNTH0000001", "", 0x79, step % 3 == 0 ? -1L : mono - 8000});
        return r;
    }

    private static void ride(Script s, Random random, long wall, long mono, int from, int count) throws Exception {
        for (int i = from; i < from + count; i++) s.sample(wall + i * 1000L, mono + i * 1000L, readings(random, mono + i * 1000L, i));
    }

    private static void plain(ParityExport.Json out) throws Exception {
        Script s = new Script("a ride from start to the rider's stop", out);
        Random random = new Random(51);
        long wall = 1_764_633_600_000L, mono = 5_000_000L;
        s.direction("POSITIVE_IS_DRAW");
        s.start("synthetic-scooter-1", "Dec 2, 2026 - 10:00 AM - SPORT", wall, mono, "America/Boise");
        ride(s, random, wall, mono, 1, 120);
        s.note("Synthetic note");
        s.charge("YES");
        s.charge("NO");
        s.rename(0, "  Renamed while riding  ");
        ride(s, random, wall, mono, 121, 60);
        s.stop(wall + 181_500, mono + 181_500, "", true, null, null);
        s.rename(0, "After the stop");
        s.rename(0, "   ");
        s.direction("NEGATIVE_IS_DRAW");
        s.start("synthetic-scooter-1", "Second", wall + 400_000, mono + 400_000, null);
        ride(s, random, wall + 400_000, mono + 400_000, 1, 40);
        s.stop(wall + 441_000, mono + 441_000, "", false, null, null);
        s.direction("UNCONFIRMED");
        s.start("synthetic-scooter-2", "Third", wall + 100_000_000, mono + 100_000_000, "Bad Zone!");
        ride(s, random, wall + 100_000_000, mono + 100_000_000, 1, 30);
        s.direction("POSITIVE_IS_DRAW");
        ride(s, random, wall + 100_000_000, mono + 100_000_000, 31, 30);
        s.stop(wall + 100_061_000, mono + 100_061_000, "", false, null, null);
        s.delete(1);
        s.delete(1);
        finish(out, s);
    }

    private static void gaps(ParityExport.Json out) throws Exception {
        Script s = new Script("Bluetooth gaps, heartbeats and a switch-off", out);
        Random random = new Random(52);
        long wall = 1_764_640_000_000L, mono = 9_000_000L;
        s.direction("POSITIVE_IS_DRAW");
        s.start("synthetic-scooter-1", "Gaps", wall, mono, "Europe/Berlin");
        ride(s, random, wall, mono, 1, 60);
        s.gap(wall + 61_000, mono + 61_000, "Bluetooth disconnected");
        for (int i = 62; i < 70; i++) s.heartbeat(wall + i * 1000L, mono + i * 1000L);
        ride(s, random, wall, mono, 70, 60);
        s.gap(wall + 131_000, mono + 131_000, "Scooter switched off");
        s.switchedOff();
        for (int i = 132; i < 140; i++) s.heartbeat(wall + i * 1000L, mono + i * 1000L);
        s.stop(wall + 140_000, mono + 140_000, RideStore.switchedOffStopReason(RideStore.STOP_AUTO_PARKED), true, null, null);
        finish(out, s);
    }

    private static void stops(ParityExport.Json out) throws Exception {
        Script s = new Script("every stop reason", out);
        Random random = new Random(53);
        String[] reasons = {"", RideStore.STOP_AUTO_PARKED, RideStore.quietStopReason(8, true), RideStore.quietStopReason(19, false),
                RideStore.STOP_AUTO_NO_MOTION, RideStore.STOP_CHARGING, "something else", RideStore.STOP_AUTO_QUIET + ";code=99999999999",
                RideStore.STOP_AUTO_QUIET + ";code=1;" + new String(new char[90]).replace('\0', 'x')};
        long wall = 1_764_700_000_000L, mono = 20_000_000L;
        for (String reason : reasons) {
            s.direction("POSITIVE_IS_DRAW");
            s.start("synthetic-scooter-3", "Stop " + reason, wall, mono, "Asia/Tokyo");
            ride(s, random, wall, mono, 1, 45);
            for (int i = 46; i < 50; i++) s.heartbeat(wall + i * 1000L, mono + i * 1000L);
            s.stop(wall + 50_000, mono + 50_000, reason, true, null, null);
            wall += 3_600_000; mono += 3_600_000;
        }
        finish(out, s);
    }

    private static void shortRides(ParityExport.Json out) throws Exception {
        Script s = new Script("the short-ride rule, Undo and purge", out);
        Random random = new Random(54);
        long wall = 1_764_800_000_000L, mono = 40_000_000L;
        // Too short: held, and stays held.
        s.direction("POSITIVE_IS_DRAW");
        s.start("synthetic-scooter-1", "Too short", wall, mono, null);
        ride(s, random, wall, mono, 1, 5);
        s.stop(wall + 6_000, mono + 6_000, "", true, null, null);
        // Held, then brought back.
        s.start("synthetic-scooter-1", "Held", wall + 100_000, mono + 100_000, null);
        ride(s, random, wall + 100_000, mono + 100_000, 1, 8);
        s.stop(wall + 109_000, mono + 109_000, RideStore.STOP_AUTO_NO_MOTION, true, null, null);
        s.restore(1);
        s.restore(1);
        // Held, then purged a day later.
        s.start("synthetic-scooter-1", "Purged", wall + 200_000, mono + 200_000, null);
        ride(s, random, wall + 200_000, mono + 200_000, 1, 8);
        s.stop(wall + 209_000, mono + 209_000, "", true, null, null);
        s.purge(wall + 209_000 + RideHold.KEEP_MS);
        s.purge(wall + 209_000 + RideHold.KEEP_MS + 1);
        s.restore(2);
        // The caller couldn't note the phone files: kept.
        s.start("synthetic-scooter-1", "Kept by the note", wall + 300_000, mono + 300_000, null);
        ride(s, random, wall + 300_000, mono + 300_000, 1, 8);
        s.stop(wall + 309_000, mono + 309_000, "", true, null, false);
        // The phone track says it went far enough: kept.
        s.start("synthetic-scooter-1", "Kept by the phone", wall + 400_000, mono + 400_000, null);
        ride(s, random, wall + 400_000, mono + 400_000, 1, 25);
        s.stop(wall + 426_000, mono + 426_000, "", true, 0.05, true);
        // The phone track is too short too: held.
        s.start("synthetic-scooter-1", "Not far by the phone", wall + 500_000, mono + 500_000, null);
        ride(s, random, wall + 500_000, mono + 500_000, 1, 8);
        s.stop(wall + 509_000, mono + 509_000, "", true, 0.001, true);
        // Unknown phone track: kept unless the scooter's evidence decides.
        s.start("synthetic-scooter-1", "Unknown phone track", wall + 600_000, mono + 600_000, null);
        ride(s, random, wall + 600_000, mono + 600_000, 1, 8);
        s.stop(wall + 609_000, mono + 609_000, "", true, RideStore.PHONE_TRACK_UNKNOWN, true);
        // A long ride with discardShort on: kept.
        s.start("synthetic-scooter-1", "Long enough", wall + 700_000, mono + 700_000, null);
        ride(s, random, wall + 700_000, mono + 700_000, 1, 90);
        s.stop(wall + 791_000, mono + 791_000, "", true, null, true);
        finish(out, s);
    }

    private static void crashes(ParityExport.Json out) throws Exception {
        String[] torn = {"", "1,BEGIN,2026-12-02T10:00:00.000Z,1764669600000,60000000,999,,2,,,,,,,\n1,SENSOR,2026-12-02T10:00:00.000Z,1764669600000,60000000,999,speed_kmh,12.5,,,118,60000000,0,,\n",
                "1,HEARTBEAT,2026-12-02T10:00:00.000Z,176466", "1,NOTE,2026-12-02T10:00:00.000Z,1764669600000,60000000,,,,,,,,,,\"torn, quoted\n",
                "garbage without a newline", "\n\n1,BEGIN,x\n"};
        for (int t = 0; t < torn.length; t++) {
                Script s = new Script("a crash and its recovery " + t, out);
            Random random = new Random(60 + t);
            long wall = 1_764_900_000_000L, mono = 60_000_000L;
            s.direction("POSITIVE_IS_DRAW");
            s.start("synthetic-scooter-4", "Crash " + t, wall, mono, "UTC");
            ride(s, random, wall, mono, 1, 30);
            s.crash(torn[t]);
            ride(s, random, wall + 5_000, mono + 5_000, 31, 30);
            if (t == 2) s.crash("");
            s.stop(wall + 70_000, mono + 70_000, "", true, null, null);
            finish(out, s);
        }
    }

    private static void oddText(ParityExport.Json out) throws Exception {
        Script s = new Script("text that needs quoting, trimming and leaving out", out);
        long wall = 1_765_000_000_000L, mono = 70_000_000L;
        String longScooter = new String(new char[170]).replace('\0', 's');
        String longLabel = new String(new char[199]).replace('\0', 'l') + "🛴";
        s.direction("POSITIVE_IS_DRAW");
        s.start(longScooter, longLabel, wall, mono, "America/Argentina/Buenos_Aires");
        List<Object[]> many = new ArrayList<>();
        many.add(new Object[] {"speed_kmh", 12.5, "12,5 km/h", "km/h", 0x76, mono + 1000});
        many.add(new Object[] {"owner_identity_hint", 1.0, "secret", "", 1, mono});
        many.add(new Object[] {"Session_TOKEN", 2.0, "secret", "", 1, mono});
        many.add(new Object[] {"pin", 3.0, "secret", "", 1, mono});
        many.add(new Object[] {"pin_length", 4.0, "kept", "", 1, mono});
        many.add(new Object[] {new String(new char[121]).replace('\0', 'k'), 1.0, "too long a key", "", 1, mono});
        many.add(new Object[] {new String(new char[120]).replace('\0', 'k'), 1.0, "long key kept", "", 1, mono});
        many.add(new Object[] {"nan_reading", Double.NaN, "NaN", "", 1, mono});
        many.add(new Object[] {"inf_reading", Double.POSITIVE_INFINITY, null, null, -1, -1L});
        many.add(new Object[] {"quoted", 0.5, "say \"hi\"\nnext line\r", "u,nit", 7, mono + 5000});
        many.add(new Object[] {"unicode", -0.0, "温度 °C 🔋", "", 8, mono - 10});
        many.add(new Object[] {"long_text", 1.5, new String(new char[4095]).replace('\0', 't') + "\ud83d\udd0b" + "more", new String(new char[100]).replace('\0', 'u'), 10, mono});
        for (int i = 0; i < 160; i++) many.add(new Object[] {"extra_" + i, i * 0.1, "x" + i, "", 9, mono});
        s.sample(wall + 1000, mono + 1000, many);
        s.sample(wall + 2000, mono + 2000, new ArrayList<Object[]>());
        s.note("Line one,\nline \"two\"\r\n" + new String(new char[2100]).replace('\0', 'n'));
        s.charge("UNDECIDED-AND-A-LOT-LONGER-THAN-FORTY-CHARACTERS");
        s.charge(null);
        s.rename(0, "Name, with \"quotes\"\nand a line");
        s.rename(0, new String(new char[250]).replace('\0', 'r'));
        s.stop(wall + 3000, mono + 3000, "", false, null, null);
        finish(out, s);
    }

    private static void clocks(ParityExport.Json out) throws Exception {
        Script s = new Script("a reboot mid-ride and readings out of order", out);
        Random random = new Random(57);
        long wall = 1_765_100_000_000L, mono = 80_000_000L;
        s.direction("NEGATIVE_IS_DRAW");
        s.start("synthetic-scooter-5", "Clocks", wall, mono, "Australia/Lord_Howe");
        ride(s, random, wall, mono, 1, 40);
        // The phone rebooted: the monotonic clock starts over while the wall clock goes on.
        ride(s, random, wall + 90_000, 1_000, 1, 40);
        ride(s, random, wall + 89_000, 41_000, 41, 5);
        s.stop(wall + 140_000, 50_000, "", true, null, null);
        finish(out, s);
    }

    // ---------------------------------------------------------------- damaged journals and recovery

    private static final String H = "schema_version,event,recorded_utc,wall_ms,monotonic_ms,frame,key,numeric,text,unit,source_command,sensor_updated_monotonic_ms,sensor_age_ms,current_direction,details\n";
    private static String r(String event, long wall, long mono, String frame, String key, String value, String cmd, String updated, String direction, String details) {
        return "1," + event + ",2026-12-02T00:00:00.000Z," + wall + "," + mono + "," + frame + "," + key + "," + value + ",,," + cmd + "," + updated + ",," + direction + "," + details + "\n";
    }
    private static String frame(int n, long wall, long mono, double speed, double voltage, double current) {
        String f = Integer.toString(n);
        return r("BEGIN", wall, mono, f, "", "3", "", "", "", "")
                + r("SENSOR", wall, mono, f, "speed_kmh", Double.toString(speed), "118", Long.toString(mono), "", "")
                + r("SENSOR", wall, mono, f, "voltage_v", Double.toString(voltage), "114", Long.toString(mono), "", "")
                + r("SENSOR", wall, mono, f, "current_a", Double.toString(current), "114", Long.toString(mono), "", "")
                + r("COMMIT", wall, mono, f, "", "3", "", "", "", "");
    }
    private static String frames(long wall, long mono, int from, int count) {
        StringBuilder b = new StringBuilder();
        for (int i = from; i < from + count; i++) b.append(frame(i, wall + i * 1000L, mono + i * 1000L, 10 + i % 7, 50 - i * 0.01, 5 + i % 3));
        return b.toString();
    }
    private static String start(long wall, long mono, String direction) { return H + r("START", wall, mono, "", "synthetic-scooter-6", "", "", "", direction, "") ; }

    private static String[][] damaged() {
        long w = 1_765_200_000_000L, m = 90_000_000L;
        String stop = r("STOP", w + 60_000, m + 60_000, "", "", "", "", "", "", "");
        return new String[][] {
            {"clean", start(w, m, "POSITIVE_IS_DRAW") + frames(w, m, 1, 50) + stop},
            {"rows before START and a second START", r("NOTE", w, m, "", "", "", "", "", "", "early") + start(w, m, "POSITIVE_IS_DRAW") + frames(w, m, 1, 20)
                    + r("START", w + 30_000, m + 30_000, "", "other", "", "", "", "NEGATIVE_IS_DRAW", "") + frames(w, m, 21, 20) + stop},
            {"an unknown direction", start(w, m, "SIDEWAYS") + frames(w, m, 1, 30) + stop},
            {"CRLF line endings", (start(w, m, "POSITIVE_IS_DRAW") + frames(w, m, 1, 30) + stop).replace("\n", "\r\n")},
            {"a frame with the wrong count", start(w, m, "POSITIVE_IS_DRAW") + frames(w, m, 1, 10)
                    + frame(11, w + 11_000, m + 11_000, 12, 49, 5).replace(",COMMIT,", ",COMMIT,").replace(",3,,,,,,,\n1,SENSOR", ",4,,,,,,,\n1,SENSOR")
                    + frames(w, m, 12, 10) + stop},
            {"a SENSOR from another frame", start(w, m, "POSITIVE_IS_DRAW") + frames(w, m, 1, 10)
                    + frame(11, w + 11_000, m + 11_000, 12, 49, 5).replace(",11,voltage_v,", ",12,voltage_v,") + frames(w, m, 12, 10) + stop},
            {"an unreadable number", start(w, m, "POSITIVE_IS_DRAW") + frames(w, m, 1, 10)
                    + frame(11, w + 11_000, m + 11_000, 12, 49, 5).replace("speed_kmh,12.0", "speed_kmh,twelve") + frames(w, m, 12, 10) + stop},
            {"an unreadable clock", start(w, m, "POSITIVE_IS_DRAW") + frames(w, m, 1, 10)
                    + r("GAP", w + 11_000, m + 11_000, "", "", "", "", "", "", "x").replace("," + (w + 11_000) + ",", ",soon,") + frames(w, m, 12, 10) + stop},
            {"a short row and an old schema", start(w, m, "POSITIVE_IS_DRAW") + frames(w, m, 1, 10) + "1,GAP,x\n"
                    + r("GAP", w + 11_000, m + 11_000, "", "", "", "", "", "", "old").replaceFirst("^1,", "2,") + frames(w, m, 12, 10) + stop},
            {"notes, directions and charge rows inside a frame", start(w, m, "POSITIVE_IS_DRAW") + frames(w, m, 1, 10)
                    + frame(11, w + 11_000, m + 11_000, 12, 49, 5).replace("1,COMMIT", r("NOTE", w, m, "", "", "", "", "", "", "\"a, quoted note\"") + r("DIRECTION", w, m, "", "", "", "", "", "NEGATIVE_IS_DRAW", "") + r("CHARGE", w, m, "", "", "", "", "", "", "YES") + "1,COMMIT")
                    + frames(w, m, 12, 10) + stop},
            {"rows after STOP", start(w, m, "POSITIVE_IS_DRAW") + frames(w, m, 1, 20) + stop + frames(w, m, 30, 5)
                    + r("RENAME", w, m, "", "", "", "", "", "", "Renamed after") + r("NOTE", w, m, "", "", "", "", "", "", "ignored")},
            {"numbers in Java's other forms", start(w, m, "POSITIVE_IS_DRAW") + frames(w, m, 1, 10)
                    + frame(11, w + 11_000, m + 11_000, 12, 49, 5).replace("speed_kmh,12.0", "speed_kmh, 12.5d ").replace("voltage_v,49.0", "voltage_v,4.9E1")
                    + frames(w, m, 12, 10) + stop},
            {"unfinished", start(w, m, "POSITIVE_IS_DRAW") + frames(w, m, 1, 25)},
            {"no START", H + frames(w, m, 1, 10) + stop},
        };
    }

    private static void reads(ParityExport.Json out) throws Exception {
        out.key("reads").open('[');
        for (String[] journal : damaged()) {
            File folder = Files.createTempDirectory("volt-parity-read-").toFile();
            folders.add(folder);
            RideStore store = new RideStore(folder);
            String id = "0f0e0d0c-0b0a-4908-8706-050403020100";
            Files.write(new File(folder, id + ".csv").toPath(), journal[1].getBytes(StandardCharsets.UTF_8));
            RideStore.Summary summary = store.get(id);
            out.open('{').key("name").str(journal[0]).key("journal").str(journal[1]).key("expect").open('{');
            if (summary != null) summary(out, summary);
            out.close('}').close('}');
        }
        out.close(']');
    }

    private static String otherCommit(String frame) {
        int at = frame.lastIndexOf(",13,,3,");
        return frame.substring(0, at) + ",14,,3," + frame.substring(at + 7);
    }

    private static void repairs(ParityExport.Json out) throws Exception {
        long w = 1_765_300_000_000L, m = 95_000_000L;
        String base = start(w, m, "POSITIVE_IS_DRAW") + frames(w, m, 1, 12);
        String[][] cases = {
            {"a clean tail", base},
            {"a torn frame", base + frame(13, w + 13_000, m + 13_000, 9, 48, 2).replaceAll("1,COMMIT.*\n$", "")},
            {"a torn row", base + "1,SENSOR,2026-12-02T00:00:00.000Z,17653"},
            {"rows of another width", base + "1,GAP,only,four\n" + r("HEARTBEAT", w + 14_000, m + 14_000, "", "", "", "", "", "", "")},
            {"a quoted field that never closes", base + "1,NOTE,x," + w + "," + m + ",,,,,,,,,,\"never closed\n"},
            {"rows needing quotes again", base + r("NOTE", w + 15_000, m + 15_000, "", "", "", "", "", "", "\"one, two\"")},
            {"a frame whose COMMIT names another frame", base + otherCommit(frame(13, w + 13_000, m + 13_000, 9, 48, 2))},
        };
        out.key("repairs").open('[');
        for (String[] c : cases) {
            File folder = Files.createTempDirectory("volt-parity-repair-").toFile();
            folders.add(folder);
            String id = "1f1e1d1c-1b1a-4918-9716-151413121110";
            File journal = new File(folder, id + ".csv");
            Files.write(journal.toPath(), c[1].getBytes(StandardCharsets.UTF_8));
            RideStore store = new RideStore(folder);
            out.open('{').key("name").str(c[0]).key("journal").str(c[1])
                    .key("expect").str(new String(Files.readAllBytes(journal.toPath()), StandardCharsets.UTF_8))
                    .key("active").bool(id.equals(store.activeId())).close('}');
        }
        out.close(']');
    }

    // ---------------------------------------------------------------- auto-record's gate and holds

    /**
     * AutoStartPolicy: seeded random sequences of link looks, speed samples and the rider's and Volt's own acts, with both
     * holds after each step; the static rules over every combination.
     */
    private static void autoStart(ParityExport.Json out) {
        out.key("autoStart").open('{').key("sequences").open('[');
        Random random = new Random(71);
        for (int sequence = 0; sequence < 40; sequence++) {
            AutoStartPolicy policy = new AutoStartPolicy();
            Object[] controllers = {new Object(), new Object()};
            long now = 1000 + random.nextInt(5000);
            int generation = 1, controller = 0;
            long disconnects = 0;
            boolean connected = true;
            out.open('[');
            for (int step = 0; step < 150; step++) {
                int pick = random.nextInt(20);
                long[] jumps = {0, 500, 1000, 3000, 20_000, 60_000, 121_000, 600_000, 1_900_000};
                now += jumps[random.nextInt(jumps.length)] + random.nextInt(1000);
                out.open('[');
                if (pick < 8) {
                    if (random.nextInt(4) == 0) connected = !connected;
                    if (random.nextInt(6) == 0) generation++;
                    if (random.nextInt(25) == 0) controller = 1 - controller;
                    if (random.nextInt(20) == 0) disconnects++;
                    boolean off = random.nextInt(10) == 0, pause = random.nextInt(3) == 0;
                    out.str("link").bool(connected).num(generation).num(now).bool(off).num(controller).num(disconnects).bool(pause);
                    policy.observeLink(connected, generation, now, off, controllers[controller], disconnects, pause);
                } else if (pick < 16) {
                    int speedRaw = random.nextInt(5) == 0 ? 0 : random.nextInt(4) == 0 ? 90 + random.nextInt(20) : 100 + random.nextInt(200);
                    long sample = random.nextInt(8) == 0 ? -1 : now - random.nextInt(4000);
                    boolean linkUp = random.nextInt(8) == 0 ? !connected : connected;
                    out.str("speed").bool(linkUp).num(speedRaw).num(sample).num(now);
                    policy.observeSpeed(linkUp, speedRaw, sample, now);
                } else {
                    String[] acts = {"riderStoppedRecording", "recordingStartFailed", "riderLeftRidingMode", "rideModeOpened"};
                    String act = acts[pick - 16];
                    out.str(act);
                    if (pick == 16) policy.riderStoppedRecording();
                    else if (pick == 17) policy.recordingStartFailed();
                    else if (pick == 18) policy.riderLeftRidingMode();
                    else policy.rideModeOpened();
                }
                out.open('{').key("expect").open('[').bool(policy.recordHeld()).bool(policy.rideModeHeld())
                        .bool(policy.shouldRecord(true, true, false, false, false, false, true))
                        .bool(policy.shouldOpenRidingMode(true, true, true)).close(']').close('}');
                out.close(']');
            }
            out.close(']');
        }
        out.close(']');
        out.key("moving").open('[');
        long[] samples = {-1, 0, 1, 5000, 6999, 7000, 8000, 8001, 9000};
        for (boolean connected : new boolean[] {false, true})
            for (int speed : new int[] {-1, 0, 1, 64, 101})
                for (long sample : samples)
                    out.open('[').bool(connected).num(speed).num(sample).num(8000).open('{').key("expect").bool(AutoStartPolicy.moving(connected, speed, sample, 8000)).close('}').close(']');
        out.close(']');
        out.key("rules").open('[');
        for (int bits = 0; bits < 128; bits++) {
            boolean[] b = new boolean[7];
            for (int i = 0; i < 7; i++) b[i] = (bits >> i & 1) == 1;
            out.open('[').num(bits).open('{').key("expect").open('[')
                    .bool(AutoStartPolicy.recordsNow(b[0], b[1], b[2])).bool(AutoStartPolicy.backgroundSwitchDrawnOn(b[0], b[1]))
                    .bool(AutoStartPolicy.asksLocationFirst(b[0], b[1], b[2])).bool(AutoStartPolicy.asksLocationOnGpsOn(b[0], b[1], b[2]))
                    .bool(AutoStartPolicy.offersLocationOnScreen(b[0], b[1], b[2], b[3], b[4], b[5], b[6]))
                    .bool(AutoStartPolicy.declineNote(b[0], b[1], b[2])).bool(AutoStartPolicy.screenClear(b[0], b[1], b[2], b[3], b[4], b[5]))
                    .close(']').close('}').close(']');
        }
        out.close(']').close('}');
    }

    // ---------------------------------------------------------------- summaries

    /** A summary's fields (RideStore.Summary.fields, without its random id) and the flags the keep rule and the app read. */
    static void summary(ParityExport.Json out, RideStore.Summary s) {
        for (Map.Entry<String, Object> field : s.fields().entrySet()) {
            String key = field.getKey();
            Object value = field.getValue();
            if (key.equals("id")) continue;
            out.key(key);
            if (value == null) out.nul();
            else if (value instanceof Double) out.dbl((Double) value);
            else if (value instanceof Long || value instanceof Integer) out.num(((Number) value).longValue());
            else if (value instanceof Boolean) out.bool((Boolean) value);
            else out.str(value.toString());
        }
        out.key("startMonotonicMs").num(s.startMonotonicMs).key("automaticStop").bool(s.automaticStop).key("noMotionStop").bool(s.noMotionStop)
                .key("chargingStop").bool(s.chargingStop).key("stopSwitchedOff").bool(s.stopSwitchedOff).key("stopEndsAtMotion").bool(s.stopEndsAtMotion)
                .key("shownGapCount").num(s.shownGapCount).key("stopLastReadingMonotonicMs").num(s.stopLastReadingMonotonicMs)
                .key("stopDisconnectCode").num(s.stopDisconnectCode).key("stopPhoneBluetoothOff").bool(s.stopPhoneBluetoothOff)
                .key("endedByItself").bool(s.endedByItself());
        out.key("rawStopReason");
        if (s.stopReason == null) out.nul(); else out.str(s.stopReason);
        out.key("unsignedDrawWh");
        if (s.unsignedDrawWh == null) out.nul(); else out.dbl(s.unsignedDrawWh);
    }

    private static void delete(File file) {
        File[] children = file.listFiles();
        if (children != null) for (File child : children) delete(child);
        file.delete();
    }
}
