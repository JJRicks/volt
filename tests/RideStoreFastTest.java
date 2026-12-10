package com.jjricks.volt;

import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.RandomAccessFile;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

/**
 * FAST rows in ride journals (2.0.9; docs/volt-2-0-8 FAST-RECORDING-SPEC sections 2, 3 and 5): the writer's invariant, the
 * reader rule, the Max/peak rule (owner's Q2), full detail, and the spec's edge cases 1 and 5 to 14. All synthetic.
 */
public final class RideStoreFastTest {
    private static int checks;
    private static final long WALL = 1791806400000L;
    private static final String HEADER = "schema_version,event,recorded_utc,wall_ms,monotonic_ms,frame,key,numeric,text,unit,source_command,sensor_updated_monotonic_ms,sensor_age_ms,current_direction,details\n";
    private static void check(boolean ok, String why) { checks++; if (!ok) throw new AssertionError(why); }

    public static void main(String[] args) throws Exception {
        writerInvariant();
        writerDropsWhatAReaderWouldIgnore();
        readerRule();
        maxAndPeaksTakeFastValues();
        activeEqualsReplay();
        disconnectMidRide();                 // case 1
        clocksAndElapsedBase();              // case 5
        startAndStop();                      // case 6
        longRideSizeAndDetail();             // case 7
        lowStorageTornFastTail();            // case 8
        crashRecovery();                     // case 9
        olderRideUnchanged();                // case 10
        newRideOnAnOlderReader();            // case 11
        iphoneTodayAcceptsTheJournal();      // case 12 (Java side; tools/ios/replay-compare.sh for the Swift side)
        backupRoundTripAndUndoHold();        // case 13
        exports();                           // case 14
        fixtureMatchesTheWriter();
        writeFailsInsideTheFastRowsThenStop();        // #1053 round 1, F04 (F05, F06)
        writeFailsInsideTheFastRowsThenASample();     // #1053 round 1, F04 (F03)
        malformedFastRowInsideAFrame();               // #1053 round 1, F08 (F09, F10)
        survivingVoltageWithoutItsCurrent();          // #1053 round 1, F07
        fastRowsInsideAFrameSurviveARepair();         // #1053 round 2, F04
        renameAfterAFailedCutBack();                  // #1053 round 2, F03
        tornTailsAgreeEverywhere();                   // #1053 round 2, lead (kaizen 27): generated torn tails
        System.out.println("RideStoreFastTest: " + checks + " checks passed");
    }

    // ---- Helpers ------------------------------------------------------------------------------------------------

    private static File directory() throws Exception { return Files.createTempDirectory("volt-fast-rides-").toFile(); }
    /** A frame at mono: pushes of speed (0x92, measured ageMs ago), voltage and current (0x90), odometer and battery. */
    static Map<String, RideStore.Sample> frame(long mono, long ageMs, double kmh, double volts, double amps, double odo) {
        Map<String, RideStore.Sample> m = new LinkedHashMap<>();
        long pushed = mono - ageMs;
        m.put("speed_kmh", new RideStore.Sample(kmh, null, "km/h", 0x92, pushed));
        m.put("voltage_v", new RideStore.Sample(volts, null, "V", 0x90, pushed));
        m.put("current_a", new RideStore.Sample(amps, null, "A", 0x90, pushed));
        m.put("odometer_km", new RideStore.Sample(odo, null, "km", 0x92, pushed));
        m.put("battery_percent", new RideStore.Sample(80.0, null, "%", 0x90, pushed));
        return m;
    }
    private static List<RideStore.Fast> fast(RideStore.Fast... f) { return Arrays.asList(f); }
    private static RideStore.Fast speed(double kmh, long landed) { return RideStore.Fast.speed(kmh, landed, landed - 120); }
    private static RideStore.Fast power(double v, double a, long landed) { return RideStore.Fast.power(v, a, landed, landed - 140); }
    static String text(File f) throws Exception { return new String(Files.readAllBytes(f.toPath()), StandardCharsets.UTF_8); }
    private static void write(File f, String s) throws Exception { Files.write(f.toPath(), s.getBytes(StandardCharsets.UTF_8)); }
    private static List<String> lines(File f) throws Exception {
        List<String> out = new ArrayList<>(Arrays.asList(text(f).split("\n")));
        out.remove(0); return out;
    }
    private static String event(String line) { return line.split(",", -1)[1]; }
    /** A journal row as RideStore writes one (no quoting needed for these). */
    private static String row(String event, long wall, long mono, String frame, String key, String value, String unit, String cmd, String updated, String details) {
        return String.join(",", "1", event, "2026-10-12T12:00:00.000Z", Long.toString(wall), Long.toString(mono), frame, key, value, "", unit, cmd, updated, "", "", details) + "\n";
    }
    private static String fastRow(long mono, int frame, String key, String value, String unit, int cmd) {
        return row("FAST", WALL + mono, mono, Integer.toString(frame), key, value, unit, Integer.toString(cmd), Long.toString(mono), "");
    }
    /** A hand-written journal: START, then frames 1..n at 1 s with one speed push each (speed = 10 + k), then body, then STOP. */
    private static String journal(int frames, String after) {
        StringBuilder out = new StringBuilder(HEADER);
        out.append(row("START", WALL, 0, "", "scooter", "", "", "", "", ""));
        for (int k = 1; k <= frames; k++) {
            long mono = k * 1000L;
            out.append(row("BEGIN", WALL + mono, mono, Integer.toString(k), "", "1", "", "", "", ""));
            out.append(row("SENSOR", WALL + mono, mono, Integer.toString(k), "speed_kmh", Double.toString(10.0 + k), "km/h", "146", Long.toString(mono - 100), ""));
            out.append(row("COMMIT", WALL + mono, mono, Integer.toString(k), "", "1", "", "", "", ""));
            if (k == frames) out.append(after);
        }
        out.append(row("STOP", WALL + frames * 1000L + 500, frames * 1000L + 500, "", "", "", "", "", "", ""));
        return out.toString();
    }
    private static RideStore.Summary replay(String journal) throws Exception {
        File dir = directory(); File f = new File(dir, "00000000-0000-4000-8000-000000000001.csv"); write(f, journal);
        return RideStore.inspectJournal(f);
    }
    /** A ride of `seconds` frames; every frame k > 1 carries a FAST speed and power pair from 400 ms before it. */
    private static String fastRide(RideStore store, int seconds, double peakKmh) throws Exception {
        store.setCurrentDirection(RideStore.CurrentDirection.POSITIVE_IS_DRAW);
        String id = store.start("scooter-a", "Fast ride", WALL, 0);
        for (int k = 1; k <= seconds; k++) {
            long mono = k * 1000L;
            List<RideStore.Fast> f = k == 1 ? null : fast(speed(k == seconds / 2 ? peakKmh : 20 + k % 5 + 0.5, mono - 400), power(50.5, k == seconds / 2 ? 30 : 8, mono - 380));
            store.sample(WALL + mono, mono, frame(mono, 300, 20 + k % 5, 50, 6, 10 + k * 0.006), f);
        }
        store.stop(WALL + seconds * 1000L + 500, seconds * 1000L + 500);
        return id;
    }
    private static String strip(String journal) {
        StringBuilder out = new StringBuilder();
        for (String line : journal.split("\n", -1)) if (!line.isEmpty() && !line.startsWith("1,FAST,")) out.append(line).append('\n');
        return out.toString();
    }
    private static Map<String, Object> fields(RideStore.Summary s) { return new LinkedHashMap<>(s.fields()); }

    // ---- Writer -------------------------------------------------------------------------------------------------

    private static void writerInvariant() throws Exception {
        File dir = directory(); RideStore store = new RideStore(dir);
        String id = store.start("scooter", "Writer", WALL, 0);
        store.sample(WALL + 1000, 1000, frame(1000, 200, 20, 50, 5, 10));
        // Out of order on purpose: the writer sorts by when each answer landed.
        store.sample(WALL + 2000, 2000, frame(2000, 200, 21, 50, 5, 10.01), fast(speed(34.5, 1800), power(50.25, -3.5, 1500), speed(33.0, 1300)));
        store.sample(WALL + 3000, 3000, frame(3000, 200, 22, 50, 5, 10.02), null);
        store.stop(WALL + 3500, 3500);
        File journal = new File(dir, id + ".csv");
        List<String> rows = lines(journal);
        int commit2 = rows.indexOf(rows.stream().filter(l -> l.startsWith("1,COMMIT,") && l.split(",", -1)[5].equals("2")).findFirst().get());
        List<String> after = rows.subList(commit2 + 1, commit2 + 5);
        check(after.stream().allMatch(l -> event(l).equals("FAST")) && event(rows.get(commit2 + 5)).equals("BEGIN"),
                "Four FAST rows right after COMMIT 2, then frame 3: " + after);
        long previous = -1;
        for (String l : after) {
            String[] c = l.split(",", -1);
            long mono = Long.parseLong(c[4]);
            check(c.length == 15 && mono >= previous && mono <= 2000 && c[5].equals("2") && c[11].equals(c[4]) && c[12].isEmpty() && c[13].isEmpty() && c[8].isEmpty(),
                    "15 columns, sorted, mono = sensor clock, at most the frame's: " + l);
            check(Long.parseLong(c[3]) == WALL + 2000 - (2000 - mono), "wall = the tick's wall less the sample's age: " + l);
            previous = mono;
        }
        String speedRow = after.get(3);
        check(speedRow.equals("1,FAST,2026-10-12T12:00:01.800Z," + (WALL + 1800) + ",1800,2,speed_kmh,34.5,,km/h,113,1800,,,asked=1680"),
                "The spec's row layout, byte for byte: " + speedRow);
        check(after.get(1).endsWith(",1500,2,voltage_v,50.25,,V,114,1500,,,asked=1360") && after.get(2).endsWith(",1500,2,current_a,-3.5,,A,114,1500,,,asked=1360"),
                "A pair is two rows with the same clocks and command: " + after.get(1) + " / " + after.get(2));
        check(text(journal).split("\n")[0].concat("\n").equals(HEADER), "The header is unchanged");
        // Never inside a frame, never after STOP.
        boolean inFrame = false; boolean stopped = false;
        for (String l : rows) {
            String e = event(l);
            if (e.equals("BEGIN")) inFrame = true; else if (e.equals("COMMIT")) inFrame = false;
            if (e.equals("FAST")) check(!inFrame && !stopped, "FAST outside frames and before STOP: " + l);
            if (e.equals("STOP")) stopped = true;
        }
        check(RideStore.endsFinished(journal), "endsFinished still true");
        // The cap: at most MAX_FAST_PER_FRAME readings, the newest.
        File capDir = directory(); RideStore capped = new RideStore(capDir);
        String cid = capped.start("scooter", "Cap", WALL, 0);
        capped.sample(WALL + 1000, 1000, frame(1000, 200, 20, 50, 5, 10));
        List<RideStore.Fast> many = new ArrayList<>();
        for (int i = 0; i < 80; i++) many.add(speed(20 + i * 0.1, 1001 + i * 12));
        capped.sample(WALL + 2000, 2000, frame(2000, 200, 20, 50, 5, 10), many);
        List<String> capRows = new ArrayList<>();
        for (String l : lines(new File(capDir, cid + ".csv"))) if (event(l).equals("FAST")) capRows.add(l);
        check(capRows.size() == RideStore.MAX_FAST_PER_FRAME && capRows.get(capRows.size() - 1).contains(",27.9,"), "Capped at " + RideStore.MAX_FAST_PER_FRAME + ", newest kept: " + capRows.size());
    }

    private static void writerDropsWhatAReaderWouldIgnore() throws Exception {
        File dir = directory(); RideStore store = new RideStore(dir);
        String id = store.start("scooter", "Drops", WALL, 0);
        // The first frame starts the segment: nothing from before it.
        store.sample(WALL + 1000, 1000, frame(1000, 200, 20, 50, 5, 10), fast(speed(30, 900), speed(31, 1000)));
        store.sample(WALL + 2000, 2000, frame(2000, 200, 20, 50, 5, 10), fast(
                speed(40, 2001),               // after the frame
                speed(-1, 1500),               // out of range
                speed(201, 1500),
                speed(Double.NaN, 1500),
                power(0, 5, 1500),             // no voltage
                power(201, 5, 1500),
                power(50, 501, 1500),
                speed(32, 1999)));
        store.sample(WALL + 8000, 8000, frame(8000, 200, 20, 50, 5, 10), fast(speed(33, 2900)));   // > 3 s after the last: a new segment
        store.stop(WALL + 8500, 8500);
        List<String> fastRows = new ArrayList<>();
        for (String l : lines(new File(dir, id + ".csv"))) if (event(l).equals("FAST")) fastRows.add(l.split(",", -1)[7]);
        check(fastRows.equals(Arrays.asList("31.0", "32.0")), "Only readable rows are written: " + fastRows);
    }

    // ---- Reader -------------------------------------------------------------------------------------------------

    private static void readerRule() throws Exception {
        double base = replay(journal(3, "")).maximumSpeedKmh;
        check(base == 13.0, "Base max is the pushes': " + base);
        check(replay(journal(3, fastRow(2900, 3, "speed_kmh", "30.5", "km/h", 113))).maximumSpeedKmh == 30.5, "A valid FAST speed counts");
        String[][] ignored = {
                {fastRow(2900, 2, "speed_kmh", "30.5", "km/h", 113), "another frame's number"},
                {fastRow(3001, 3, "speed_kmh", "30.5", "km/h", 113), "landed after the frame"},
                {fastRow(-2001, 3, "speed_kmh", "30.5", "km/h", 113), "older than 5 s"},
                {fastRow(999, 3, "speed_kmh", "30.5", "km/h", 113), "before the segment's first frame"},
                {fastRow(2900, 3, "speed_kmh", "200.5", "km/h", 113), "speed above 200"},
                {fastRow(2900, 3, "speed_kmh", "-0.5", "km/h", 113), "speed below 0"},
                {fastRow(2900, 3, "speed_kmh", "NaN", "km/h", 113), "NaN"},
                {fastRow(2900, 3, "speed_kmh", "30.5", "km/h", 114), "the wrong command"},
                {fastRow(2900, 3, "odometer_km", "30.5", "km", 113), "an unknown key"},
                {row("FAST", WALL + 2900, 2900, "3", "speed_kmh", "30.5", "km/h", "113", "2800", ""), "sensor clock differs"},
                {row("NOTE", WALL + 3000, 3000, "", "", "", "", "", "", "n") + fastRow(2900, 3, "speed_kmh", "30.5", "km/h", 113), "after another row"},
                {row("RENAME", WALL + 3000, 3000, "", "", "", "", "", "", "n") + fastRow(2900, 3, "speed_kmh", "30.5", "km/h", 113), "after a rename"},
                {"1,FAST,x\n" + fastRow(2900, 3, "speed_kmh", "30.5", "km/h", 113), "after a malformed row"},
        };
        for (String[] c : ignored) {
            RideStore.Summary s = replay(journal(3, c[0]));
            check(s.maximumSpeedKmh == 13.0 && s.sampleCount == 3, "Ignored (" + c[1] + "), no frame dropped: " + s.maximumSpeedKmh + " " + s.sampleCount);
        }
        // A FAST row that fails is ignored on its own: the next valid one still counts.
        check(replay(journal(3, fastRow(2800, 3, "speed_kmh", "x", "km/h", 113) + fastRow(2900, 3, "speed_kmh", "30.5", "km/h", 113))).maximumSpeedKmh == 30.5,
                "An unreadable FAST row leaves the next one counting");
        check(replay(journal(3, fastRow(2800, 3, "speed_kmh", "250", "km/h", 113) + fastRow(2900, 3, "speed_kmh", "30.5", "km/h", 113))).maximumSpeedKmh == 30.5,
                "An out-of-range FAST row leaves the next one counting");
        // FAST rows written inside a frame (never by Volt) don't drop it and don't count.
        String inside = HEADER + row("START", WALL, 0, "", "scooter", "", "", "", "", "")
                + row("BEGIN", WALL + 1000, 1000, "1", "", "1", "", "", "", "")
                + fastRow(900, 1, "speed_kmh", "30.5", "km/h", 113)
                + row("SENSOR", WALL + 1000, 1000, "1", "speed_kmh", "11.0", "km/h", "146", "900", "")
                + row("COMMIT", WALL + 1000, 1000, "1", "", "1", "", "", "", "")
                + row("STOP", WALL + 1500, 1500, "", "", "", "", "", "", "");
        RideStore.Summary in = replay(inside);
        check(in.sampleCount == 1 && in.maximumSpeedKmh == 11.0, "A FAST row inside a frame neither drops nor counts");
        // Pairs: voltage then current with the same clocks; anything else makes no power.
        String pair = fastRow(2900, 3, "voltage_v", "50.0", "V", 114) + fastRow(2900, 3, "current_a", "-20.0", "A", 114);
        RideStore.Summary p = replay(journal(3, pair));
        check(p.peakAbsolutePowerW == 1000.0 && p.maximumAbsoluteCurrentA == 20.0, "A pair: |V x A| and |A|: " + p.peakAbsolutePowerW + " " + p.maximumAbsoluteCurrentA);
        String[][] unpaired = {
                {fastRow(2900, 3, "current_a", "-20.0", "A", 114), "current alone"},
                {fastRow(2900, 3, "voltage_v", "50.0", "V", 114), "voltage alone"},
                {fastRow(2800, 3, "voltage_v", "50.0", "V", 114) + fastRow(2900, 3, "current_a", "-20.0", "A", 114), "different clocks"},
                {fastRow(2900, 3, "voltage_v", "0", "V", 114) + fastRow(2900, 3, "current_a", "-20.0", "A", 114), "no voltage"},
                {fastRow(2900, 3, "voltage_v", "50.0", "V", 114) + fastRow(2900, 3, "current_a", "-501", "A", 114), "current out of range"},
                {fastRow(2900, 3, "voltage_v", "50.0", "V", 113) + fastRow(2900, 3, "current_a", "-20", "A", 114), "the wrong command"},
                {fastRow(2900, 2, "voltage_v", "50.0", "V", 114) + fastRow(2900, 3, "current_a", "-20", "A", 114), "voltage of another frame"},
        };
        for (String[] c : unpaired) {
            RideStore.Summary s = replay(journal(3, c[0]));
            check(s.peakAbsolutePowerW == null && s.maximumAbsoluteCurrentA == null, "No pair (" + c[1] + ")");
        }
        // After STOP nothing counts (a RENAME after STOP doesn't reopen anything either).
        String afterStop = journal(3, "") + fastRow(2900, 3, "speed_kmh", "30.5", "km/h", 113);
        check(replay(afterStop).maximumSpeedKmh == 13.0, "A FAST row after STOP doesn't count");
    }

    private static void maxAndPeaksTakeFastValues() throws Exception {
        File dir = directory(); RideStore store = new RideStore(dir);
        String id = fastRide(store, 60, 41.5);
        File journal = new File(dir, id + ".csv");
        RideStore.Summary with = new RideStore(dir).get(id), without = replay(strip(text(journal)));
        check(with.maximumSpeedKmh == 41.5 && without.maximumSpeedKmh == 24.0, "Max speed takes the FAST peak: " + with.maximumSpeedKmh + " vs " + without.maximumSpeedKmh);
        check(with.peakAbsolutePowerW == 50.5 * 30 && with.maximumAbsoluteCurrentA == 30.0, "Peak power and max current take the FAST pair: " + with.peakAbsolutePowerW);
        Map<String, Object> a = fields(with), b = fields(without);
        for (String k : new String[] {"maximumSpeedKmh", "maximumSpeedMph", "peakAbsolutePowerW", "maximumAbsoluteCurrentA"}) { a.remove(k); b.remove(k); }
        a.remove("id"); b.remove("id");
        check(a.equals(b), "Every other field (energy, distance, averages, coverage, voltages) stays on the frames:\n" + a + "\n" + b);
    }

    private static void activeEqualsReplay() throws Exception {
        File dir = directory(); RideStore store = new RideStore(dir);
        store.setCurrentDirection(RideStore.CurrentDirection.POSITIVE_IS_DRAW);
        String id = store.start("scooter", "Active", WALL, 0);
        for (int k = 1; k <= 12; k++) {
            long mono = k * 1000L;
            store.sample(WALL + mono, mono, frame(mono, 250, 20 + k, 50, 6, 10 + k * .005), k % 3 == 0 ? null : fast(speed(25 + k, mono - 300), power(51, 10 + k, mono - 200)));
            if (k == 4) store.markGap(WALL + 4500, 4500, "link lost");
            if (k == 7) store.setNotes("note mid-ride");
            if (k == 9) store.heartbeat(WALL + 9500, 9500);
        }
        RideStore.Summary active = store.activeSummary();
        RideStore.Summary stopped = store.stop(WALL + 12500, 12500);
        RideStore.Summary replayed = new RideStore(dir).get(id);
        check(stopped.toJson().equals(replayed.toJson()), "Active summary equals the replay:\n" + stopped.toJson() + "\n" + replayed.toJson());
        check(active.maximumSpeedKmh.equals(stopped.maximumSpeedKmh) && active.peakAbsolutePowerW.equals(stopped.peakAbsolutePowerW), "The live summary already takes them");
        check(replayed.maximumSpeedKmh == 36.0, "Max is the last FAST speed (frame 12 had none): " + replayed.maximumSpeedKmh);
    }

    // ---- Edge cases -----------------------------------------------------------------------------------------------

    /** Case 1: a GAP starts a new segment; a FAST row from before the reconnect frame never maps across it. */
    private static void disconnectMidRide() throws Exception {
        File dir = directory(); RideStore store = new RideStore(dir);
        String id = store.start("scooter", "Gap", WALL, 0);
        store.sample(WALL + 1000, 1000, frame(1000, 200, 20, 50, 5, 10));
        store.sample(WALL + 2000, 2000, frame(2000, 200, 20, 50, 5, 10), fast(speed(25, 1600)));
        store.markGap(WALL + 2500, 2500, "lost");
        // The first frame after the reconnect: samples from before it (from before the gap, or the reconnect itself) are dropped.
        store.sample(WALL + 9000, 9000, frame(9000, 200, 20, 50, 5, 10), fast(speed(45, 1900), speed(44, 8800)));
        store.sample(WALL + 10000, 10000, frame(10000, 200, 20, 50, 5, 10), fast(speed(26, 9500)));
        store.stop(WALL + 10500, 10500);
        List<String> kept = new ArrayList<>();
        for (String l : lines(new File(dir, id + ".csv"))) if (event(l).equals("FAST")) kept.add(l.split(",", -1)[7]);
        check(kept.equals(Arrays.asList("25.0", "26.0")), "Only post-reconnect samples after the reconnect frame: " + kept);
        RideStore.Detail d = new RideStore(dir).fullDetail(id);
        check(d.speed.size() == 2 && d.speed.segment(0) != d.speed.segment(1), "Each FAST sample keeps its own segment");
        // A hand-written row that crosses the gap is ignored by the reader.
        String crossing = HEADER + row("START", WALL, 0, "", "scooter", "", "", "", "", "")
                + row("BEGIN", WALL + 1000, 1000, "1", "", "1", "", "", "", "") + row("SENSOR", WALL + 1000, 1000, "1", "speed_kmh", "11.0", "km/h", "146", "900", "") + row("COMMIT", WALL + 1000, 1000, "1", "", "1", "", "", "", "")
                + row("GAP", WALL + 1500, 1500, "", "", "", "", "", "", "lost")
                + row("BEGIN", WALL + 4000, 4000, "2", "", "1", "", "", "", "") + row("SENSOR", WALL + 4000, 4000, "2", "speed_kmh", "12.0", "km/h", "146", "3900", "") + row("COMMIT", WALL + 4000, 4000, "2", "", "1", "", "", "", "")
                + fastRow(1200, 2, "speed_kmh", "50", "km/h", 113)
                + row("STOP", WALL + 4500, 4500, "", "", "", "", "", "", "");
        check(replay(crossing).maximumSpeedKmh == 12.0, "A FAST row from before the gap is ignored after the reconnect frame");
    }

    /** Case 5: FAST mono is on the frame's clock; chart times map inside the segment; a wall jump moves nothing. */
    private static void clocksAndElapsedBase() throws Exception {
        for (long wallJump : new long[] {0, 3_600_000L, -7_200_000L}) {
            File dir = directory(); RideStore store = new RideStore(dir);
            String id = store.start("scooter", "Clock", WALL, 10_000);
            store.sample(WALL + 1000, 11_000, frame(11_000, 200, 20, 50, 5, 10));
            store.sample(WALL + 2000 + wallJump, 12_000, frame(12_000, 200, 20, 50, 5, 10), fast(speed(25, 11_400), power(50, 4, 11_700)));
            store.sample(WALL + 3000 + wallJump, 13_000, frame(13_000, 200, 20, 50, 5, 10), fast(speed(26, 12_250)));
            store.stop(WALL + 3500 + wallJump, 13_500);
            RideStore.Detail d = new RideStore(dir).fullDetail(id);
            long e2 = d.points.get(1).elapsedMs, e3 = d.points.get(2).elapsedMs;
            check(d.speed.size() == 2 && d.speed.elapsedMs(0) == e2 - 600 && d.speed.elapsedMs(1) == e3 - 750,
                    "elapsed_k - (mono_k - mono), whatever the wall clock did (" + wallJump + "): " + d.speed.elapsedMs(0) + " " + d.speed.elapsedMs(1));
            check(d.power.size() == 1 && d.power.elapsedMs(0) == e2 - 300 && d.voltage.elapsedMs(0) == e2 - 300 && d.power.value(0) == 200f, "The pair maps the same way");
            long segmentStart = d.points.get(0).elapsedMs;
            for (int i = 0; i < d.speed.size(); i++) check(d.speed.elapsedMs(i) >= segmentStart && d.speed.elapsedMs(i) <= e3, "Inside the segment");
        }
    }

    /** Case 6: nothing before the first frame, nothing after STOP, endsFinished stays true. */
    private static void startAndStop() throws Exception {
        File dir = directory(); RideStore store = new RideStore(dir);
        String id = store.start("scooter", "Ends", WALL, 5000);
        store.sample(WALL + 1000, 6000, frame(6000, 200, 20, 50, 5, 10), fast(speed(30, 4900), speed(31, 5500)));
        store.sample(WALL + 2000, 7000, frame(7000, 200, 20, 50, 5, 10), fast(speed(32, 6600)));
        RideStore.Summary s = store.stop(WALL + 2500, 7500);
        store.rename(id, "Renamed");
        File journal = new File(dir, id + ".csv");
        List<String> rows = lines(journal);
        int stop = -1; for (int i = 0; i < rows.size(); i++) if (event(rows.get(i)).equals("STOP")) stop = i;
        for (int i = stop + 1; i < rows.size(); i++) check(event(rows.get(i)).equals("RENAME"), "Only RENAME after STOP");
        long fastCount = rows.stream().filter(l -> event(l).equals("FAST")).count();
        check(fastCount == 1 && s.maximumSpeedKmh == 32.0, "No sample from before the first frame (START, pre-ride): " + fastCount);
        check(RideStore.endsFinished(journal), "endsFinished true with FAST rows in the journal");
        // A sample() after stop writes nothing (no active ride).
        store.sample(WALL + 3000, 8000, frame(8000, 200, 20, 50, 5, 10), fast(speed(33, 7900)));
        check(lines(journal).size() == rows.size(), "Nothing after STOP");
    }

    /** Case 7: size growth at the typical rate and at the cap; a long ride's full detail; replay cost. */
    private static void longRideSizeAndDetail() throws Exception {
        // Size on the realistic frame (about 94 readings, as tests/fixtures/ios-app-ride's).
        long[] sizes = new long[3];
        int[][] rates = {{0, 0}, {3, 2}, {5, 5}};   // per second: speed samples, power pairs (typical about 2.5 each; cap 5 each)
        for (int r = 0; r < rates.length; r++) {
            File dir = directory(); RideStore store = new RideStore(dir);
            String id = store.start("scooter", "Size", WALL, 0);
            for (int k = 1; k <= 120; k++) {
                long mono = k * 1000L;
                Map<String, RideStore.Sample> m = frame(mono, 300, 25.5, 50.25, 7.5, 10 + k * .007);
                for (int i = 0; i < 89; i++) m.put("metric_" + i, new RideStore.Sample(i * 1.25, null, "u", 0x90, mono - 300));
                List<RideStore.Fast> f = new ArrayList<>();
                for (int i = 0; i < rates[r][0]; i++) f.add(speed(25.5 + i * .1, mono - 999 + i * 1000 / Math.max(1, rates[r][0])));
                for (int i = 0; i < rates[r][1]; i++) f.add(power(50.25, 7.5 + i * .25, mono - 990 + i * 1000 / Math.max(1, rates[r][1])));
                store.sample(WALL + mono, mono, m, k == 1 ? null : f);
            }
            store.stop(WALL + 120_500, 120_500);
            sizes[r] = new File(dir, id + ".csv").length();
        }
        double typical = sizes[1] / (double) sizes[0] - 1, cap = sizes[2] / (double) sizes[0] - 1;
        System.out.println(String.format("RideStoreFastTest: 94-reading frames, %.1f KB/frame; FAST growth %.1f%% typical, %.1f%% at the cap", sizes[0] / 120.0 / 1024, typical * 100, cap * 100));
        check(typical > 0.04 && typical <= 0.15, "Typical growth within the spec's estimate (about 9%, at most 15%): " + typical);
        check(cap <= 0.25, "Growth at the cap within the spec's estimate (about 18%): " + cap);
        // A 1-hour ride with compact frames at the cap: full detail loads every sample under the memory guard.
        File dir = directory(); RideStore store = new RideStore(dir);
        String id = store.start("scooter", "Long", WALL, 0);
        int frames = 3600;
        for (int k = 1; k <= frames; k++) {
            long mono = k * 1000L;
            List<RideStore.Fast> f = k == 1 ? null : fast(speed(20, mono - 900), speed(21, mono - 700), speed(22, mono - 500), speed(23, mono - 300), speed(24, mono - 100),
                    power(50, 5, mono - 950), power(50, 6, mono - 750), power(50, 7, mono - 550), power(50, 8, mono - 350), power(50, 9, mono - 150));
            store.sample(WALL + mono, mono, frame(mono, 300, 20, 50, 5, 10 + k * .005), f);
        }
        store.stop(WALL + frames * 1000L + 500, frames * 1000L + 500);
        RideStore reopened = new RideStore(dir);
        long t0 = System.nanoTime(); List<RideStore.Point> points = reopened.fullTrend(id); long trendNs = System.nanoTime() - t0;
        t0 = System.nanoTime(); RideStore.Detail d = reopened.fullDetail(id); long detailNs = System.nanoTime() - t0;
        check(points.size() == frames && d.points.size() == frames && d.speed.size() == 5 * (frames - 1) && d.power.size() == 5 * (frames - 1),
                "Every frame and every FAST sample: " + d.speed.size() + " " + d.power.size());
        // Replay cost against the same ride without its FAST rows (printed, not asserted: timings vary with load).
        File plainDir = directory(); write(new File(plainDir, id + ".csv"), strip(text(new File(dir, id + ".csv"))));
        RideStore plain = new RideStore(plainDir);
        t0 = System.nanoTime(); plain.fullTrend(id); long plainNs = System.nanoTime() - t0;
        System.out.println(String.format("RideStoreFastTest: 1 h at the cap: journal %.1f MB, full replay %d ms (trend) / %d ms (detail) / %d ms without FAST rows",
                new File(dir, id + ".csv").length() / 1048576.0, trendNs / 1_000_000, detailNs / 1_000_000, plainNs / 1_000_000));
    }

    /** Case 8: a failed write leaves a torn FAST row; the stop's repair keeps whole rows and the ride ends finished. */
    private static void lowStorageTornFastTail() throws Exception {
        File dir = directory(); RideStore store = new RideStore(dir);
        String id = store.start("scooter", "Torn", WALL, 0);
        store.sample(WALL + 1000, 1000, frame(1000, 200, 20, 50, 5, 10));
        store.sample(WALL + 2000, 2000, frame(2000, 200, 20, 50, 5, 10), fast(speed(30, 1500)));
        File journal = new File(dir, id + ".csv");
        // What a write cut short leaves: frame 3 whole, its first FAST row whole, the second half written.
        String frame3 = "1,BEGIN,2026-10-12T12:00:03.000Z," + (WALL + 3000) + ",3000,3,,1,,,,,,,\n"
                + "1,SENSOR,2026-10-12T12:00:03.000Z," + (WALL + 3000) + ",3000,3,speed_kmh,22.0,,km/h,146,2800,200,,\n"
                + "1,COMMIT,2026-10-12T12:00:03.000Z," + (WALL + 3000) + ",3000,3,,1,,,,,,,\n"
                + fastRow(2600, 3, "speed_kmh", "33.0", "km/h", 113) + "1,FAST,2026-10-12T12:00:02.800Z," + (WALL + 2800) + ",2800,3,speed_kmh,3";
        Files.write(journal.toPath(), frame3.getBytes(StandardCharsets.UTF_8), java.nio.file.StandardOpenOption.APPEND);
        RideStore.Summary stopped = store.stop(WALL + 3500, 3500);
        String after = text(journal);
        check(stopped != null && after.endsWith("\n") && !after.contains(",2800,3,speed_kmh,3\n") && after.contains(",2600,3,speed_kmh,33.0,"),
                "The torn FAST row is cut, the whole one kept, STOP is its own row");
        check(RideStore.endsFinished(journal), "Ends finished after the repair");
        RideStore.Summary saved = new RideStore(dir).get(id);
        check(saved.sampleCount == 3 && saved.maximumSpeedKmh == 33.0 && !saved.active, "The repaired journal replays: " + saved.maximumSpeedKmh);
    }

    /** Case 9: killed inside the FAST rows, and inside the frame before them; recovery, RECOVER and continuing all work. */
    private static void crashRecovery() throws Exception {
        for (boolean insideFrame : new boolean[] {false, true}) {
            File dir = directory(); RideStore store = new RideStore(dir);
            String id = store.start("scooter", "Crash", WALL, 0);
            store.sample(WALL + 1000, 1000, frame(1000, 200, 20, 50, 5, 10));
            store.sample(WALL + 2000, 2000, frame(2000, 200, 21, 50, 5, 10), fast(speed(30, 1500), power(50, 9, 1600)));
            File journal = new File(dir, id + ".csv");
            String full = text(journal);
            // Cut inside frame 2's FAST rows (mid voltage/current pair), or inside frame 2 itself.
            int cut = insideFrame ? full.lastIndexOf("1,SENSOR,") + 20 : full.lastIndexOf("1,FAST,") + 30;
            try (RandomAccessFile out = new RandomAccessFile(journal, "rw")) { out.setLength(cut); }
            RideStore recovered = new RideStore(dir);
            check(id.equals(recovered.activeId()), "Recovered as the active ride");
            String repaired = text(journal);
            check(repaired.contains(",RECOVER,") && repaired.endsWith("\n"), "RECOVER written after the repair");
            check(insideFrame ? !repaired.contains(",FAST,") : repaired.contains(",1500,2,speed_kmh,30.0,") && repaired.contains(",1600,2,voltage_v,50.0,") && !repaired.contains(",1600,2,current_a,"),
                    "Whole FAST rows kept, the torn one gone (" + insideFrame + ")");
            // Continuing: the frame after RECOVER starts a segment; nothing from before it maps across.
            recovered.sample(WALL + 5000, 5000, frame(5000, 200, 22, 50, 5, 10), fast(speed(40, 1900), speed(31, 4900)));
            recovered.sample(WALL + 6000, 6000, frame(6000, 200, 22, 50, 5, 10), fast(speed(32, 5700)));
            RideStore.Summary stopped = recovered.stop(WALL + 6500, 6500);
            RideStore.Summary replayed = new RideStore(dir).get(id);
            check(stopped.toJson().equals(replayed.toJson()) && replayed.recovered, "After recovery, the active summary equals the replay");
            check(replayed.maximumSpeedKmh == 32.0 && replayed.peakAbsolutePowerW == 250.0, "Orphaned rows and a torn pair count for nothing (the frames' 50 V x 5 A stays the peak): "
                    + replayed.maximumSpeedKmh + " " + replayed.peakAbsolutePowerW);
            check(replayed.sampleCount == (insideFrame ? 3 : 4), "Frames: " + replayed.sampleCount);
        }
        // An orphaned FAST row (its frame dropped) after the frame before it is ignored by its frame number.
        String orphan = journal(2, fastRow(1900, 3, "speed_kmh", "50", "km/h", 113));
        check(replay(orphan).maximumSpeedKmh == 12.0, "A FAST row whose frame was dropped is ignored");
    }

    /** Case 10: a ride without FAST rows reads exactly as before: summary, preview, chart series (golden on the fixtures). */
    private static void olderRideUnchanged() throws Exception {
        List<File> files = new ArrayList<>();
        for (String folder : new String[] {"tests/fixtures/ios-app-ride", "tests/fixtures/ios-app-relaunch-ride"}) {
            File[] found = new File(folder).listFiles((d, n) -> n.endsWith(".csv"));
            if (found != null) files.addAll(Arrays.asList(found));
        }
        check(files.size() == 2, "Fixture rides present: " + files.size());
        for (File source : files) {
            File dir = directory(); File copy = new File(dir, source.getName()); Files.copy(source.toPath(), copy.toPath());
            RideStore store = new RideStore(dir);
            String id = source.getName().replace(".csv", "");
            RideStore.Summary s = store.get(id);
            if (s == null || s.active) continue;
            RideStore.Detail d = store.fullDetail(id);
            check(d.speed.size() == 0 && d.power.size() == 0 && d.voltage.size() == 0, "No FAST samples in an older ride");
            List<RideStore.Point> points = store.fullTrend(id);
            check(points.size() == d.points.size(), "The same points");
            for (boolean miles : new boolean[] {false, true}) for (boolean regen : new boolean[] {false, true}) {
                List<RideChartData.Series> before = RideChartData.forRide(points, null, miles, true, regen, s, "c");
                List<RideChartData.Series> after = RideChartData.forRide(d, null, miles, regen, s, "c");
                check(before.size() == after.size(), "Same lines");
                for (int i = 0; i < before.size(); i++) check(sameValues(before.get(i), after.get(i)), "Line " + before.get(i).key + " unchanged");
            }
        }
    }
    static boolean sameValues(RideChartData.Series a, RideChartData.Series b) {
        if (!a.key.equals(b.key) || a.values.size() != b.values.size() || a.min != b.min || a.max != b.max) return false;
        for (int i = 0; i < a.values.size(); i++) {
            RideChartData.Value x = a.values.get(i), y = b.values.get(i);
            if (x.time != y.time || x.segment != y.segment || !java.util.Objects.equals(x.value, y.value)) return false;
        }
        return true;
    }

    /** Case 11: the 2.0.8 reader (FAST rows skipped as unknown) gives every field but Max speed, peak power and max current. */
    private static void newRideOnAnOlderReader() throws Exception {
        File dir = directory(); RideStore store = new RideStore(dir);
        String id = fastRide(store, 90, 38.0);
        String journal = text(new File(dir, id + ".csv"));
        RideStore.Summary now = new RideStore(dir).get(id), older = replay(strip(journal));
        check(now.sampleCount == older.sampleCount && now.sampleCount == 90, "Same frame count");
        Map<String, Object> a = fields(now), b = fields(older);
        List<String> differ = new ArrayList<>();
        for (String k : a.keySet()) if (!k.equals("id") && !java.util.Objects.equals(a.get(k), b.get(k))) differ.add(k);
        Collections.sort(differ);
        check(differ.equals(Arrays.asList("maximumAbsoluteCurrentA", "maximumSpeedKmh", "peakAbsolutePowerW")),
                "Only the three fields differ: " + differ);
        check(now.maximumSpeedKmh > older.maximumSpeedKmh, "2.0.9's Max is higher");
    }

    /** Case 12, Java side: RideArchive.validateText (the iPhone's is the same rule: header, record size, whole rows) and inspectJournal. */
    private static void iphoneTodayAcceptsTheJournal() throws Exception {
        File dir = directory(); RideStore store = new RideStore(dir);
        String id = fastRide(store, 30, 35.0);
        File journal = new File(dir, id + ".csv");
        RideArchive.validateText(journal, true, false);
        RideStore.Summary s = RideStore.inspectJournal(journal);
        check(!s.active && s.sampleCount == 30, "validateText passes and inspectJournal reads it as stopped");
        int longest = 0; for (String l : text(journal).split("\n")) if (l.startsWith("1,FAST,")) longest = Math.max(longest, l.length() + 1);
        check(longest > 0 && longest <= 130, "FAST rows are about 110 B: " + longest);
    }

    /** Case 13: backup save, restore, add/merge, reassign to another scooter, and Undo hold keep the journal byte for byte. */
    private static void backupRoundTripAndUndoHold() throws Exception {
        File root = directory();
        Storage source = new Storage(new File(root, "source"));
        RideStore rides = new RideStore(new File(source.files(), "rides"));
        String id = fastRide(rides, 40, 36.0);
        byte[] original = Files.readAllBytes(new File(source.files(), "rides/" + id + ".csv").toPath());
        ByteArrayOutputStream out = new ByteArrayOutputStream();
        RideArchive.write(source, out, Collections.singletonMap("scooter-a", "Synthetic scooter"));
        byte[] backup = out.toByteArray();
        Storage same = new Storage(new File(root, "same"));
        RideArchive.apply(same, RideArchive.plan(same, RideArchive.stage(same, new ByteArrayInputStream(backup)), Collections.singletonMap("scooter-a", "scooter-a")));
        check(Arrays.equals(original, Files.readAllBytes(new File(same.files(), "rides/" + id + ".csv").toPath())), "Restore: byte for byte");
        // Add again (merge): identical, skipped, bytes unchanged.
        RideArchive.Plan again = RideArchive.plan(same, RideArchive.stage(same, new ByteArrayInputStream(backup)), Collections.singletonMap("scooter-a", "scooter-a"));
        check(again.identical == 1 && again.added == 0, "Merge finds it identical");
        RideArchive.apply(same, again);
        check(Arrays.equals(original, Files.readAllBytes(new File(same.files(), "rides/" + id + ".csv").toPath())), "Merge: byte for byte");
        // Reassigned to another scooter: only START's scooter column changes; every FAST row is kept as it was.
        Storage other = new Storage(new File(root, "other"));
        RideArchive.apply(other, RideArchive.plan(other, RideArchive.stage(other, new ByteArrayInputStream(backup)), Collections.singletonMap("scooter-a", "scooter-b")));
        String mapped = text(new File(other.files(), "rides/" + id + ".csv"));
        String expected = new String(original, StandardCharsets.UTF_8).replaceFirst(",START,([^,]*),([^,]*),([^,]*),,scooter-a,", ",START,$1,$2,$3,,scooter-b,");
        check(mapped.equals(expected), "Reassign: only the scooter changes");
        RideStore.Summary moved = new RideStore(new File(other.files(), "rides")).get(id), kept = new RideStore(new File(source.files(), "rides")).get(id);
        check(moved.maximumSpeedKmh.equals(kept.maximumSpeedKmh) && moved.peakAbsolutePowerW.equals(kept.peakAbsolutePowerW), "Reassigned ride keeps its FAST Max");
        // Undo hold: a discarded short ride goes back byte for byte.
        File dir = directory(); File held = directory();
        RideStore store = new RideStore(new File(dir, "rides"));
        store.holdDiscards(new RideHold(held));
        String shortId = store.start("scooter", "Short", WALL, 0);
        store.sample(WALL + 1000, 1000, frame(1000, 200, 5, 50, 5, 10));
        store.sample(WALL + 2000, 2000, frame(2000, 200, 5, 50, 5, 10), fast(speed(6, 1500), power(50, 3, 1600)));
        File shortJournal = new File(new File(dir, "rides"), shortId + ".csv");
        byte[] before = Files.readAllBytes(shortJournal.toPath());
        store.stop(WALL + 3000, 3000, "", true);
        check(store.lastStopDiscarded() && !shortJournal.exists(), "The short ride was held for Undo");
        check(store.restoreHeld(shortId), "Undo");
        byte[] restored = Files.readAllBytes(shortJournal.toPath());
        check(new String(restored, StandardCharsets.UTF_8).startsWith(new String(before, StandardCharsets.UTF_8)) && new String(restored, StandardCharsets.UTF_8).contains(",FAST,"),
                "Undo: the journal back as it was, FAST rows included");
    }
    private static final class Storage implements RideArchive.Storage {
        final File root;
        Storage(File root) { this.root = root; files().mkdirs(); work().mkdirs(); }
        public File files() { return new File(root, "files"); }
        public File work() { return new File(root, "no-backup/ride-transfer"); }
        public void sync(File directory) throws java.io.IOException { AppDataArchive.syncDirectory(directory); }
        public void copied(String path) { }
    }

    /** Case 14: the sensor CSV is the journal; Everything puts FAST rows in scooter.events and rebuilds the journal. */
    @SuppressWarnings("unchecked")
    private static void exports() throws Exception {
        File dir = directory(); RideStore store = new RideStore(dir);
        String id = fastRide(store, 20, 33.0);
        File journal = new File(dir, id + ".csv"), csv = new File(dir, "export.csv");
        store.exportCsv(id, csv);
        check(Arrays.equals(Files.readAllBytes(journal.toPath()), Files.readAllBytes(csv.toPath())), "Sensor CSV equals the journal");
        File json = new File(dir, "everything.json");
        RideExportEverything.write(json, id, "test", journal, store.get(id), null, null, null);
        String text = text(json);
        Map<String, Object> scooter = (Map<String, Object>) ((Map<String, Object>) RideExportEverythingTest.Json.parse(text)).get("scooter");
        List<Object> events = (List<Object>) ((Map<String, Object>) scooter.get("events")).get("rows");
        int fastEvents = 0; for (Object e : events) if ("FAST".equals(((List<Object>) e).get(1))) fastEvents++;
        long fastRows = lines(journal).stream().filter(l -> event(l).equals("FAST")).count();
        check(fastEvents == fastRows && fastRows == 19 * 3, "Every FAST row is in scooter.events: " + fastEvents + " of " + fastRows);
        java.lang.reflect.Method rebuild = RideExportEverythingTest.class.getDeclaredMethod("rebuildJournal", Map.class);
        rebuild.setAccessible(true);
        String rebuilt = (String) rebuild.invoke(null, scooter);
        String expected = text(journal).replace(",scooter-a,", ",,");
        check(rebuilt.equals(expected), "Everything rebuilds the journal byte for byte (START's profile withheld)");
    }

    /** tests/fixtures/fast-ride: the synthetic FAST journal the replay kit runs on is what the writer writes. */
    private static void fixtureMatchesTheWriter() throws Exception {
        File fixture = new File("tests/fixtures/fast-ride/" + FastRideFixture.ID + ".csv");
        check(fixture.isFile(), "Fixture present");
        File dir = directory();
        String written = text(FastRideFixture.write(dir));
        check(written.equals(text(fixture)), "tests/fixtures/fast-ride matches the writer (regenerate with FastRideFixture)");
        RideStore.Summary s = RideStore.inspectJournal(fixture), older = replay(strip(written));
        check(s.maximumSpeedKmh > older.maximumSpeedKmh && s.peakAbsolutePowerW > older.peakAbsolutePowerW, "The fixture's FAST rows raise Max and the peaks");
    }

    // ---- Round 1 (#1053) --------------------------------------------------------------------------------------------

    /**
     * The keep-rule ride walks the scooter at 2 km/h with no GPS, and its frame n (its last, stopped 100 ms later) pushes
     * 12 km/h, so its distance reaches the keep minimum (0.01 mi) after its 20 s, at frame n (keepThreshold). Its FAST samples for frame k of n: a speed and a pair from just
     * before it, frame n's the peaks.
     */
    private static List<RideStore.Fast> keepFast(int k, int n) {
        long mono = k * 1000L;
        return k == 1 ? null : fast(speed(k == n ? 41.5 : 22.5, mono - 400), power(50.5, k == n ? 30 : 8, mono - 380));
    }
    /**
     * Records frames 1..upTo of the keep-rule ride; frame n without its FAST samples when fastAtN is false. Frame `failing`
     * (0 for none) gets `room` bytes of storage, then storage frees again. Returns whether that frame's sample() threw.
     */
    private static boolean recordKeepRide(RideStore store, int upTo, int n, boolean fastAtN, int failing, long room) throws Exception {
        boolean threw = false;
        for (int k = 1; k <= upTo; k++) {
            long mono = k * 1000L;
            if (k == failing) RideStore.appendRoomForTests = room;
            try { store.sample(WALL + mono, mono, frame(mono, 300, k == n ? 12 : 2, 50, 6, 10), k == n && !fastAtN ? null : keepFast(k, n)); }
            catch (java.io.IOException storageFull) { threw = true; }
            finally { RideStore.appendRoomForTests = -1; }
        }
        return threw;
    }
    private static RideStore keepStore(File dir) throws Exception {
        RideStore store = new RideStore(dir);
        store.setCurrentDirection(RideStore.CurrentDirection.POSITIVE_IS_DRAW);
        return store;
    }
    /** The fewest frames the keep-rule ride needs to be kept (a stop 100 ms after its last frame). */
    private static int keepThreshold() throws Exception {
        for (int n = 2; n <= 40; n++) {
            RideStore store = keepStore(directory());
            store.start("scooter", "Keep", WALL, 0);
            recordKeepRide(store, n, n, true, 0, 0);
            store.stop(WALL + n * 1000L + 100, n * 1000L + 100, "", true);
            if (!store.lastStopDiscarded()) return n;
        }
        throw new AssertionError("fixture: the keep-rule ride is never kept");
    }
    /** Room for frame n's whole BEGIN..COMMIT and 30 bytes of its first FAST row (the bytes before it are the same in every run). */
    private static long roomIntoFastRows(int n) throws Exception {
        File dir = directory(); RideStore store = keepStore(dir);
        String id = store.start("scooter", "Keep", WALL, 0);
        recordKeepRide(store, n, n, true, 0, 0);
        String journal = text(new File(dir, id + ".csv"));
        int begin = journal.lastIndexOf("\n", journal.indexOf("," + (n * 1000L) + "," + n + ",")) + 1;
        int firstFast = journal.indexOf("1,FAST,", begin);
        check(begin > 0 && journal.startsWith("1,BEGIN,", begin) && firstFast > begin && journal.indexOf("1,BEGIN,", begin + 1) < 0,
                "fixture: frame " + n + " and its FAST rows end the journal");
        return journal.substring(begin, firstFast).getBytes(StandardCharsets.UTF_8).length + 30;
    }
    private static List<String> beginFrames(File journal) throws Exception {
        List<String> out = new ArrayList<>();
        for (String l : lines(journal)) if (event(l).equals("BEGIN")) out.add(l.split(",", -1)[5]);
        return out;
    }

    /**
     * F04: storage fills inside the FAST rows of the frame that makes the ride long enough to keep, then frees, and the
     * rider stops. The frame is saved and counted, its FAST rows are lost on disk and in memory alike, and stop()'s summary
     * and keep decision are the repaired journal's: exactly a clean ride's without that frame's FAST rows.
     */
    private static void writeFailsInsideTheFastRowsThenStop() throws Exception {
        int n = keepThreshold();
        long room = roomIntoFastRows(n);
        File dir = directory(); RideStore store = keepStore(dir);
        String id = store.start("scooter", "Keep", WALL, 0);
        boolean threw = recordKeepRide(store, n, n, true, n, room);
        RideStore.Summary stopped = store.stop(WALL + n * 1000L + 100, n * 1000L + 100, "", true);
        File refDir = directory(); RideStore ref = keepStore(refDir);
        String refId = ref.start("scooter", "Keep", WALL, 0);
        recordKeepRide(ref, n, n, false, 0, 0);
        RideStore.Summary refStopped = ref.stop(WALL + n * 1000L + 100, n * 1000L + 100, "", true);
        check(!ref.lastStopDiscarded(), "fixture: the clean ride with frame " + n + " is kept");
        check(!store.lastStopDiscarded(), "The keep rule judges the frame the journal saved: kept, as its replay is (frame " + n + ")");
        check(stopped.sampleCount == n, "stop() counted the saved frame: " + stopped.sampleCount + " of " + n);
        check(!threw, "A write that fails inside the FAST rows doesn't fail the sample: its frame is saved");
        File journal = new File(dir, id + ".csv");
        check(text(journal).equals(text(new File(refDir, refId + ".csv"))), "The repaired journal is the clean ride's: the torn FAST rows are gone, every frame stays");
        Map<String, Object> a = fields(stopped), b = fields(refStopped);
        a.remove("id"); b.remove("id");
        check(a.equals(b), "stop()'s summary is the clean ride's:\n" + a + "\n" + b);
        check(stopped.toJson().equals(new RideStore(dir).get(id).toJson()), "stop()'s summary equals the replay of the repaired journal");
        check(stopped.maximumSpeedKmh < 41.5, "The lost FAST peak counts nowhere: " + stopped.maximumSpeedKmh);
    }

    /** F04 (F03): after a write that fails inside the FAST rows, the next sample takes the next frame number, and active equals replay. */
    private static void writeFailsInsideTheFastRowsThenASample() throws Exception {
        int n = keepThreshold();
        long room = roomIntoFastRows(n);
        File dir = directory(); RideStore store = keepStore(dir);
        String id = store.start("scooter", "Keep", WALL, 0);
        recordKeepRide(store, n + 2, n, true, n, room);
        RideStore.Summary active = store.activeSummary();
        File journal = new File(dir, id + ".csv");
        List<String> frames = beginFrames(journal), expected = new ArrayList<>();
        for (int k = 1; k <= n + 2; k++) expected.add(Integer.toString(k));
        check(frames.equals(expected), "Every frame number once, in order: " + frames);
        check(active.sampleCount == n + 2, "Active counts every saved frame: " + active.sampleCount);
        RideStore.Summary stopped = store.stop(WALL + (n + 2) * 1000L + 100, (n + 2) * 1000L + 100);
        RideStore.Summary replayed = new RideStore(dir).get(id);
        check(stopped.toJson().equals(replayed.toJson()), "Active equals the replay after a torn FAST tail:\n" + stopped.toJson() + "\n" + replayed.toJson());
        check(active.maximumSpeedKmh.equals(replayed.maximumSpeedKmh) && active.peakAbsolutePowerW.equals(replayed.peakAbsolutePowerW),
                "The live summary's FAST figures are the replay's");
        File refDir = directory(); RideStore ref = keepStore(refDir);
        String refId = ref.start("scooter", "Keep", WALL, 0);
        recordKeepRide(ref, n + 2, n, false, 0, 0);
        ref.stop(WALL + (n + 2) * 1000L + 100, (n + 2) * 1000L + 100);
        check(text(journal).equals(text(new File(refDir, refId + ".csv"))), "The journal is the clean ride's without frame " + n + "'s FAST rows");
    }

    /**
     * F08: a FAST row inside a frame (never written by Volt; an outside or damaged journal) whose fields don't parse is
     * ignored on its own and never drops the frame, as 2.0.8 and today's iPhone keep it around a row they don't know.
     */
    private static void malformedFastRowInsideAFrame() throws Exception {
        String[][] bad = {
                {row("FAST", WALL + 1900, 1900, "2", "speed_kmh", "x", "km/h", "113", "1900", ""), "a value that isn't a number"},
                {row("FAST", WALL + 1900, 1900, "2", "speed_kmh", "30.5", "km/h", "x", "1900", ""), "a command that isn't a number"},
                {row("FAST", WALL + 1900, 1900, "2", "speed_kmh", "30.5", "km/h", "113", "x", ""), "a sensor clock that isn't a number"},
                {row("FAST", WALL + 1900, 1900, "2", "speed_kmh", "", "km/h", "113", "1900", ""), "no value"},
        };
        for (String[] c : bad) {
            String text = HEADER + row("START", WALL, 0, "", "scooter", "", "", "", "", "");
            for (int k = 1; k <= 3; k++) {
                long mono = k * 1000L;
                text += row("BEGIN", WALL + mono, mono, Integer.toString(k), "", "1", "", "", "", "");
                if (k == 2) text += c[0];
                text += row("SENSOR", WALL + mono, mono, Integer.toString(k), "speed_kmh", Double.toString(10.0 + k), "km/h", "146", Long.toString(mono - 100), "");
                text += row("COMMIT", WALL + mono, mono, Integer.toString(k), "", "1", "", "", "", "");
            }
            text += row("STOP", WALL + 3500, 3500, "", "", "", "", "", "", "");
            RideStore.Summary s = replay(text);
            check(s.sampleCount == 3 && s.maximumSpeedKmh == 13.0, "A malformed FAST row inside a frame (" + c[1] + ") keeps the frame: " + s.sampleCount + " " + s.maximumSpeedKmh);
            check(s.toJson().equals(replay(strip(text)).toJson()), "The same summary as without it (" + c[1] + ")");
        }
    }

    /** F07: a FAST voltage whose current row was cut off (a crash or full storage) is still drawn on the voltage line; power needs the pair. */
    private static void survivingVoltageWithoutItsCurrent() throws Exception {
        File dir = directory(); File f = new File(dir, "00000000-0000-4000-8000-000000000001.csv");
        write(f, journal(3, fastRow(2700, 3, "voltage_v", "50.0", "V", 114) + fastRow(2900, 3, "voltage_v", "49.5", "V", 114) + fastRow(2900, 3, "current_a", "-20.0", "A", 114)));
        RideStore store = new RideStore(dir);
        RideStore.Detail d = store.fullDetail("00000000-0000-4000-8000-000000000001");
        check(d.voltage.size() == 2 && d.power.size() == 1, "Both voltages drawn, one power (the pair): " + d.voltage.size() + " " + d.power.size());
        check(d.voltage.value(0) == 50.0 && d.voltage.elapsedMs(0) == 2700 && d.voltage.value(1) == 49.5 && d.power.value(0) == 49.5 * -20,
                "The lone voltage at its own time, the pair's power: " + d.voltage.value(0) + " " + d.voltage.elapsedMs(0));
        List<RideChartData.Series> lines = RideChartData.forRide(d, null, false, false, store.get("00000000-0000-4000-8000-000000000001"), "c");
        boolean drawn = false;
        for (RideChartData.Series s : lines) if (s.key.equals("voltage_v")) for (RideChartData.Value v : s.values) drawn |= v.time == 2700 && v.value != null && v.value == 50.0;
        check(drawn, "The expanded chart's voltage line has it");
        RideStore.Summary summary = store.get("00000000-0000-4000-8000-000000000001");
        check(summary.peakAbsolutePowerW == 49.5 * 20 && summary.maximumAbsoluteCurrentA == 20.0, "Stats still take only the pair: " + summary.peakAbsolutePowerW);
    }

    // ---- Round 2 (#1053) --------------------------------------------------------------------------------------------

    /**
     * F04 (round 2): journal repair (a rename, a recovery) follows the reader's FAST rule. A FAST row inside a frame, valid
     * or malformed, is dropped and the frame kept, so the journal replays the same before and after the repair. Before,
     * repair ended the frame at the FAST row and a rename deleted a frame the replay had counted.
     */
    private static void fastRowsInsideAFrameSurviveARepair() throws Exception {
        String[][] inside = {
                {fastRow(1900, 2, "speed_kmh", "30.5", "km/h", 113), "a valid FAST row"},
                {row("FAST", WALL + 1900, 1900, "2", "speed_kmh", "x", "km/h", "113", "1900", ""), "a malformed FAST row"},
                {fastRow(1900, 2, "speed_kmh", "30.5", "km/h", 113) + row("FAST", WALL + 1900, 1900, "2", "speed_kmh", "30.5", "km/h", "x", "1900", ""), "a valid and a malformed FAST row"},
        };
        for (String[] c : inside) {
            for (boolean beforeSensors : new boolean[] {true, false}) {
                String text = HEADER + row("START", WALL, 0, "", "scooter", "", "", "", "", "");
                for (int k = 1; k <= 3; k++) {
                    long mono = k * 1000L;
                    text += row("BEGIN", WALL + mono, mono, Integer.toString(k), "", "1", "", "", "", "");
                    if (k == 2 && beforeSensors) text += c[0];
                    text += row("SENSOR", WALL + mono, mono, Integer.toString(k), "speed_kmh", Double.toString(10.0 + k), "km/h", "146", Long.toString(mono - 100), "");
                    if (k == 2 && !beforeSensors) text += c[0];
                    text += row("COMMIT", WALL + mono, mono, Integer.toString(k), "", "1", "", "", "", "");
                }
                text += row("STOP", WALL + 3500, 3500, "", "", "", "", "", "", "");
                String why = c[1] + (beforeSensors ? ", before the frame's readings" : ", after them");
                File dir = directory(); String id = "00000000-0000-4000-8000-000000000002";
                File journal = new File(dir, id + ".csv"); write(journal, text);
                RideStore.Summary before = RideStore.inspectJournal(journal);
                check(before.sampleCount == 3, "fixture: the replay keeps the frame (" + why + "): " + before.sampleCount);
                new RideStore(dir).rename(id, "Renamed");
                RideStore.Summary after = RideStore.inspectJournal(journal);
                check(after.sampleCount == before.sampleCount, "A rename keeps the frame (" + why + "): " + after.sampleCount);
                check(beginFrames(journal).equals(Arrays.asList("1", "2", "3")), "Every frame is still on disk (" + why + "): " + beginFrames(journal));
                check(!text(journal).contains(",FAST,"), "The FAST row inside the frame is dropped (" + why + ")");
                Map<String, Object> a = fields(before), b = fields(after);
                a.remove("label"); b.remove("label");
                check(a.equals(b) && "Renamed".equals(after.label), "The replay is the same before and after the rename (" + why + "):\n" + a + "\n" + b);
                RideStore.Summary again = RideStore.inspectJournal(journal);
                new RideStore(dir).rename(id, "Again");
                check(RideStore.inspectJournal(journal).sampleCount == again.sampleCount, "A second rename changes nothing (" + why + ")");
            }
        }
        // FAST rows after a COMMIT (where Volt writes them) are kept by repair, as before.
        File dir = directory(); String id = "00000000-0000-4000-8000-000000000003";
        File journal = new File(dir, id + ".csv");
        write(journal, journal(3, fastRow(2900, 3, "speed_kmh", "30.5", "km/h", 113)));
        new RideStore(dir).rename(id, "Renamed");
        check(text(journal).contains(",2900,3,speed_kmh,30.5,") && RideStore.inspectJournal(journal).maximumSpeedKmh == 30.5, "A FAST row after its COMMIT survives the repair and counts");
    }

    /**
     * F03 (round 2): storage fills inside a frame's FAST rows and the cut back to the COMMIT fails too, so the next write
     * must cut there first. A rename in between cuts first itself: the RENAME row it writes survives the next frame, and
     * the ride keeps its new name after stop and on replay.
     */
    private static void renameAfterAFailedCutBack() throws Exception {
        int n = keepThreshold();
        long room = roomIntoFastRows(n);
        File dir = directory(); RideStore store = keepStore(dir);
        String id = store.start("scooter", "Keep", WALL, 0);
        recordKeepRide(store, n - 1, n, true, 0, 0);
        File journal = new File(dir, id + ".csv");
        RideStore.appendRoomForTests = room; RideStore.cutFailuresForTests = 1;
        try {
            long mono = n * 1000L;
            store.sample(WALL + mono, mono, frame(mono, 300, 12, 50, 6, 10), keepFast(n, n));
        } finally { RideStore.appendRoomForTests = -1; }
        check(RideStore.cutFailuresForTests == 0, "fixture: the cut back to the COMMIT failed");
        RideStore.cutFailuresForTests = 0;
        String torn = text(journal);
        int commitEnd = torn.lastIndexOf("1,COMMIT,");
        check(commitEnd > 0 && torn.indexOf("1,FAST,", commitEnd) > 0 && !torn.endsWith("\n"), "fixture: the torn FAST rows are still on disk");
        store.rename(id, "Renamed");
        long mono = (n + 1) * 1000L;
        store.sample(WALL + mono, mono, frame(mono, 300, 2, 50, 6, 10), keepFast(n + 1, n + 2));
        List<String> rows = lines(journal);
        long renames = rows.stream().filter(l -> event(l).equals("RENAME")).count();
        check(renames == 1, "The RENAME row survives the next frame: " + renames);
        boolean tornLeft = false;
        for (String l : rows) tornLeft |= event(l).equals("FAST") && l.split(",", -1)[5].equals(Integer.toString(n));
        check(!tornLeft, "Frame " + n + "'s torn FAST rows are gone");
        check(beginFrames(journal).size() == n + 1, "Every frame saved: " + beginFrames(journal).size());
        RideStore.Summary stopped = store.stop(WALL + mono + 100, mono + 100, "", true);
        check("Renamed".equals(stopped.label), "stop() keeps the new name: " + stopped.label);
        RideStore.Summary replayed = new RideStore(dir).get(id);
        check(replayed != null && "Renamed".equals(replayed.label), "The replay has the new name");
        check(stopped.toJson().equals(replayed.toJson()), "stop()'s summary equals the replay");
    }

    // ---- Generated torn tails (#1053 round 2, lead, kaizen 27) ------------------------------------------------------

    /** Q2: the only fields FAST rows may move (spec section 3); the 2.0.8 view is compared without them. */
    private static final List<String> Q2_FIELDS = Arrays.asList("maximumSpeedKmh", "peakAbsolutePowerW", "maximumAbsoluteCurrentA");
    private static Map<String, Object> compared(RideStore.Summary s, boolean withoutQ2) {
        if (s == null) return null;
        Map<String, Object> m = fields(s); m.remove("id");
        if (withoutQ2) for (String k : Q2_FIELDS) m.remove(k);
        return m;
    }
    /** The journal without its whole FAST rows (an unended last row stays as it is: every reader discards it). */
    private static String stripWhole(String journal) {
        int end = journal.lastIndexOf('\n') + 1;
        StringBuilder out = new StringBuilder();
        for (String line : journal.substring(0, end).split("\n", -1)) if (!line.isEmpty() && !line.startsWith("1,FAST,")) out.append(line).append('\n');
        return out.append(journal.substring(end)).toString();
    }
    /** A replay of a journal, finished or not, without recovery (RideStore.read, as a recording's open does), or null. */
    private static RideStore.Summary replayFile(File f) throws Exception {
        java.lang.reflect.Method read = RideStore.class.getDeclaredMethod("read", File.class);
        read.setAccessible(true);
        Object parsed = read.invoke(null, f);
        if (parsed == null) return null;
        java.lang.reflect.Constructor<RideStore.Summary> summary = RideStore.Summary.class.getDeclaredConstructor(parsed.getClass());
        summary.setAccessible(true);
        return summary.newInstance(parsed);
    }
    private static RideStore.Summary replayAt(File dir, String text) throws Exception {
        File f = new File(dir, "00000000-0000-4000-8000-0000000000aa.csv"); write(f, text);
        return replayFile(f);
    }
    private static RideStore.Summary repairedReplayAt(File dir, String text) throws Exception {
        File f = new File(dir, "00000000-0000-4000-8000-0000000000ab.csv"); write(f, text);
        java.lang.reflect.Method repair = RideStore.class.getDeclaredMethod("repairTail", File.class);
        repair.setAccessible(true); repair.invoke(null, f);
        return replayFile(f);
    }
    /**
     * Byte offsets to cut at (at most `cap`): the start, middle and end of the first rows of each kind named (inside a FAST
     * row, a COMMIT, a SENSOR, and a FAST row inside a frame when the journal has one; a marker may be anywhere in its row), both sides of their newlines, and
     * evenly spaced offsets over the rest; the whole journal always.
     */
    private static List<Integer> cuts(String text, int cap, String... rowMarkers) {
        java.util.TreeSet<Integer> forced = new java.util.TreeSet<>(), even = new java.util.TreeSet<>();
        int header = text.indexOf('\n') + 1;
        for (String marker : rowMarkers) {
            int from = header;
            for (int n = 0; n < 2; n++) {
                int at = text.indexOf(marker, from); if (at < 0) break;
                at = text.lastIndexOf('\n', at) + 1;
                int end = text.indexOf('\n', at);
                for (int c : new int[] {at, at + 1, (at + end) / 2, end - 1, end, end + 1}) if (c >= header && c <= text.length()) forced.add(c);
                from = end + 1;
            }
        }
        forced.add(text.length());
        int room = Math.max(0, cap - forced.size());
        for (int i = 0; i < room; i++) even.add(header + (int) ((long) (text.length() - header) * i / Math.max(1, room)));
        java.util.TreeSet<Integer> all = new java.util.TreeSet<>(forced); all.addAll(even);
        return new ArrayList<>(all);
    }
    /** Where a writer step's journal ends, and the active summary after it. */
    private static final class Step {
        final String text; final RideStore.Summary active;
        Step(String text, RideStore.Summary active) { this.text = text; this.active = active; }
    }
    /**
     * For each cut: (1) the replay, (2) repairTail then the replay, (3) the writer's active summary at that point, where one
     * applies (the cut is outside a frame's FAST rows, so the journal holds exactly some step's rows plus a torn row or
     * frame), and (4) the 2.0.8 view (whole FAST rows stripped) agree on sampleCount and every Summary field, (4) apart
     * from the Q2 fields. Returns the number of cuts checked.
     */
    private static int agreeAtEveryCut(String name, String text, List<Step> steps, int cap, String... rowMarkers) throws Exception {
        File dir = directory();
        int count = 0, active = 0;
        for (int c : cuts(text, cap, rowMarkers)) {
            String cut = text.substring(0, c);
            String why = name + " cut at byte " + c + " of " + text.length();
            RideStore.Summary one = replayAt(dir, cut), two = repairedReplayAt(dir, cut), four = replayAt(dir, stripWhole(cut));
            check(java.util.Objects.equals(compared(one, false), compared(two, false)), "(1) replay = (2) repair then replay, " + why + ":\n" + compared(one, false) + "\n" + compared(two, false));
            check(java.util.Objects.equals(compared(one, true), compared(four, true)), "(1) replay = (4) the 2.0.8 view (no Q2 fields), " + why + ":\n" + compared(one, true) + "\n" + compared(four, true));
            if (one != null) check(one.sampleCount == four.sampleCount && one.sampleCount == two.sampleCount, "sampleCount agrees, " + why);
            if (steps != null) {
                // The last step whose journal the cut contains; (3) applies unless the cut is inside that step's frame's FAST rows.
                Step at = null, next = null;
                for (int i = 0; i < steps.size(); i++) if (steps.get(i).text.length() <= c) { at = steps.get(i); next = i + 1 < steps.size() ? steps.get(i + 1) : null; }
                boolean inFastRows = false;
                if (at != null && next != null) {
                    int commit = next.text.indexOf("1,COMMIT,", at.text.length());
                    int commitEnd = commit < 0 ? -1 : next.text.indexOf('\n', commit) + 1;
                    inFastRows = commitEnd > 0 && commitEnd <= c && commitEnd < next.text.length();
                }
                if (at != null && at.active != null && !inFastRows) {
                    active++;
                    check(compared(at.active, false).equals(compared(one, false)), "(3) the active summary = (1) the replay, " + why + ":\n" + compared(at.active, false) + "\n" + compared(one, false));
                }
            }
            count++;
        }
        check(steps == null || active > count / 2, "fixture: (3) applied at most cuts of " + name + ": " + active + " of " + count);
        return count;
    }
    private static Step step(RideStore store, File journal) throws Exception { return new Step(text(journal), store.activeSummary()); }

    private static void tornTailsAgreeEverywhere() throws Exception {
        int cuts = 0;
        // Shape 1: the writer's ride: FAST rows after most frames, a gap, a note and a heartbeat (as activeEqualsReplay).
        {
            File dir = directory(); RideStore store = new RideStore(dir);
            store.setCurrentDirection(RideStore.CurrentDirection.POSITIVE_IS_DRAW);
            String id = store.start("scooter", "Torn", WALL, 0);
            File journal = new File(dir, id + ".csv");
            List<Step> steps = new ArrayList<>(); steps.add(step(store, journal));
            for (int k = 1; k <= 14; k++) {
                long mono = k * 1000L;
                store.sample(WALL + mono, mono, frame(mono, 250, 20 + k, 50 - k * .1, k == 11 ? -7 : 6, 10 + k * .005),
                        k % 4 == 0 ? null : fast(speed(25 + k, mono - 300), power(51, 10 + k, mono - 200), speed(24 + k, mono - 100)));
                steps.add(step(store, journal));
                if (k == 4) { store.markGap(WALL + 4500, 4500, "link lost"); steps.add(step(store, journal)); }
                if (k == 7) { store.setNotes("note mid-ride"); steps.add(step(store, journal)); }
                if (k == 9) { store.heartbeat(WALL + 9500, 9500); steps.add(step(store, journal)); }
            }
            String text = text(journal);
            for (Step st : steps) check(text.startsWith(st.text), "fixture: every step's journal is a prefix of the ride's");
            cuts += agreeAtEveryCut("writer ride", text, steps, 200, "1,FAST,", "1,COMMIT,", "1,SENSOR,", "1,GAP,");
        }
        // Shape 2: a recovered ride (a process death after frame 5): RECOVER, a new segment, then more frames with FAST rows.
        {
            File dir = directory(); RideStore store = new RideStore(dir);
            String id = store.start("scooter", "Recovered", WALL, 0);
            File journal = new File(dir, id + ".csv");
            List<Step> steps = new ArrayList<>(); steps.add(step(store, journal));
            for (int k = 1; k <= 5; k++) {
                long mono = k * 1000L;
                store.sample(WALL + mono, mono, frame(mono, 200, 18 + k, 50, 5, 10 + k * .005), k == 1 ? null : fast(speed(30 + k, mono - 400), power(50, 9 + k, mono - 300)));
                steps.add(step(store, journal));
            }
            RideStore recovered = new RideStore(dir);
            check(id.equals(recovered.activeId()), "fixture: recovered as the active ride");
            steps.add(step(recovered, journal));
            for (int k = 6; k <= 10; k++) {
                long mono = k * 1000L + 20000;
                recovered.sample(WALL + mono, mono, frame(mono, 200, 18 + k, 50, 5, 10 + k * .005), fast(speed(30 + k, mono - 400), power(50, 9 + k, mono - 300)));
                steps.add(step(recovered, journal));
            }
            String text = text(journal);
            for (Step st : steps) check(text.startsWith(st.text), "fixture: every step's journal is a prefix of the recovered ride's");
            cuts += agreeAtEveryCut("recovered ride", text, steps, 200, "1,FAST,", "1,COMMIT,", "1,SENSOR,", "1,RECOVER,");
        }
        // Shape 3: hand-written, with valid and malformed FAST rows inside frames (never written by Volt) and after them.
        {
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
            String text = out.toString();
            check(replayAt(directory(), text).sampleCount == 8, "fixture: the hand-written journal replays all 8 frames");
            cuts += agreeAtEveryCut("FAST rows inside frames", text, null, 200, ",2900,3,speed_kmh,44.5,", ",5950,6,speed_kmh,x,", "1,FAST,", "1,COMMIT,", "1,SENSOR,");
            // The FAST row inside frame 3 and the malformed one inside frame 6, by their frame numbers' rows.
            int inside3 = text.indexOf(",2900,3,speed_kmh,44.5,"), inside6 = text.indexOf(",5950,6,speed_kmh,x,");
            check(inside3 > 0 && inside6 > 0, "fixture: FAST rows inside frames 3 and 6");
            File dir = directory();
            for (int at : new int[] {inside3, inside6}) for (int d = -12; d <= 40; d += 4) {
                String cut = text.substring(0, at + d);
                check(java.util.Objects.equals(compared(replayAt(dir, cut), false), compared(repairedReplayAt(dir, cut), false)), "(1) = (2) cut inside a frame's FAST row at " + (at + d));
                cuts++;
            }
        }
        // Shape 4: the fast-ride fixture (two minutes; the replay kit's journal), fewer cuts to stay quick.
        {
            String text = text(new File("tests/fixtures/fast-ride/" + FastRideFixture.ID + ".csv"));
            cuts += agreeAtEveryCut("fast-ride fixture", text, null, 120, "1,FAST,", "1,COMMIT,", "1,SENSOR,");
        }
        System.out.println("RideStoreFastTest: torn tails agree at " + cuts + " cuts");
    }
}
