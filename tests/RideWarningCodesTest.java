package com.jjricks.volt;

import java.io.File;
import java.nio.file.Files;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

/**
 * Scooter warning codes in ride details (RideStore.WarningCode): derived from the journal's own warning_code readings,
 * on synthesized journals only. Asserts codes, times and durations, never shown text.
 */
public final class RideWarningCodesTest {
    private static int checks;
    private static final long WALL = 1791806400000L;

    public static void main(String[] args) throws Exception {
        noCodeAddsNothing();
        olderJournalWithoutTheReadingAddsNothing();
        oneCodeHasItsStartAndDuration();
        repeatsListEachOccurrenceInOrder();
        stillShowingAtTheEndSaysSo();
        flickerWithinASecondIsOneOccurrence();
        clearLongerThanASecondIsTwoOccurrences();
        startUsesTheReadingsOwnTime();
        repeatedOrStaleReadingsChangeNothing();
        staleCodeEndsAtItsLastFreshReading();
        linkGapEndsAnOccurrence();
        recoveredRecordingEndsAnOccurrence();
        invalidValuesAreIgnored();
        longFlappingRideIsCapped();
        activeRideShowsTheOpenCode();
        savedIndexSummaryIsReplayedForCodes();
        System.out.println("RideWarningCodesTest: " + checks + " checks passed");
    }

    // ---- fixtures ----------------------------------------------------------------------------------------------
    private static File directory(String name) throws Exception { return Files.createTempDirectory("volt-warning-" + name + "-").toFile(); }
    /** One second's sample with a warning code reading taken at {@code taken} (a negative code: no reading at all). */
    private static Map<String, RideStore.Sample> sample(long mono, double code, long taken) {
        Map<String, RideStore.Sample> values = new LinkedHashMap<>();
        values.put("voltage_v", new RideStore.Sample(50.0, "V", "V", 0x72, mono));
        values.put("current_a", new RideStore.Sample(3.0, "A", "A", 0x72, mono));
        values.put("speed_kmh", new RideStore.Sample(18, mono));
        values.put("odometer_km", new RideStore.Sample(mono / 200000.0, mono));
        values.put("battery_percent", new RideStore.Sample(80, mono));
        if (code >= -0.5 || code < -1.5) values.put("warning_code", new RideStore.Sample(code, code == 0 ? "None (0)" : "Code " + code, "", 0x51, taken));
        return values;
    }
    /** A ride sampled once a second; codes[i] is the reading taken at that second (-1: the reading is absent). */
    private static RideStore.Summary ride(RideStore store, double... codes) throws Exception {
        store.start("UT5", "Warnings", WALL, 0);
        for (int i = 0; i < codes.length; i++) store.sample(WALL + i * 1000L, i * 1000L, sample(i * 1000L, codes[i], i * 1000L));
        return store.stop(WALL + codes.length * 1000L, codes.length * 1000L);
    }
    private static RideStore.Summary ride(double... codes) throws Exception { return ride(new RideStore(directory("ride")), codes); }
    private static void occurrence(RideStore.WarningCode w, int code, long startOffsetMs, long durationMs, boolean toEnd, String what) {
        check(w.code == code && w.startWallMs == WALL + startOffsetMs && w.durationMs == durationMs && w.toEnd == toEnd,
                what + ": code " + w.code + " at +" + (w.startWallMs - WALL) + " ms for " + w.durationMs + " ms, to the end " + w.toEnd);
    }
    private static double[] repeat(double code, int times) { double[] out = new double[times]; java.util.Arrays.fill(out, code); return out; }
    private static double[] join(double[]... parts) {
        int n = 0; for (double[] p : parts) n += p.length;
        double[] out = new double[n]; int at = 0;
        for (double[] p : parts) { System.arraycopy(p, 0, out, at, p.length); at += p.length; }
        return out;
    }

    // ---- cases -------------------------------------------------------------------------------------------------
    private static void noCodeAddsNothing() throws Exception {
        RideStore.Summary s = ride(repeat(0, 30));
        check(s.warningCodes != null && s.warningCodes.isEmpty() && s.warningCodesOmitted == 0, "no code: an empty list");
        check(noWarningKey(s), "no code: the analysis JSON is as before");
    }
    private static void olderJournalWithoutTheReadingAddsNothing() throws Exception {
        RideStore.Summary s = ride(repeat(-1, 20));
        check(s.warningCodes != null && s.warningCodes.isEmpty(), "no warning_code reading: nothing");
    }
    private static void oneCodeHasItsStartAndDuration() throws Exception {
        RideStore.Summary s = ride(join(repeat(0, 10), repeat(36, 4), repeat(0, 10)));
        check(s.warningCodes.size() == 1, "one code: one row, got " + s.warningCodes.size());
        occurrence(s.warningCodes.get(0), 36, 10000, 4000, false, "one code");
        check(noWarningKey(s), "one code: the analysis JSON is unchanged (a follow-up adds them)");
    }
    private static void repeatsListEachOccurrenceInOrder() throws Exception {
        // The mockup's four codes: 14 for 2 s, 36 for 1 s, 36 again for 4 s, then 22 until the recording stopped.
        RideStore.Summary s = ride(join(repeat(14, 2), repeat(0, 5), repeat(36, 1), repeat(0, 5), repeat(36, 4), repeat(22, 3)));
        check(s.warningCodes.size() == 4, "repeats: four rows, got " + s.warningCodes.size());
        occurrence(s.warningCodes.get(0), 14, 0, 2000, false, "repeats 1");
        occurrence(s.warningCodes.get(1), 36, 7000, 1000, false, "repeats 2");
        occurrence(s.warningCodes.get(2), 36, 13000, 4000, false, "repeats 3 (a code straight into another ends at it)");
        occurrence(s.warningCodes.get(3), 22, 17000, 2000, true, "repeats 4");
    }
    private static void stillShowingAtTheEndSaysSo() throws Exception {
        RideStore.Summary s = ride(join(repeat(0, 5), repeat(36, 6)));
        check(s.warningCodes.size() == 1, "to the end: one row");
        occurrence(s.warningCodes.get(0), 36, 5000, 5000, true, "to the end");
        // A single reading at the very end still lists it, to the end.
        RideStore.Summary last = ride(join(repeat(0, 5), repeat(9, 1)));
        occurrence(last.warningCodes.get(0), 9, 5000, 0, true, "a last-second code");
    }
    private static void flickerWithinASecondIsOneOccurrence() throws Exception {
        // Readings every half second: 36, 36, 0 (cleared), 36 again 500 ms later, ..., then 0. One occurrence, not two.
        RideStore store = new RideStore(directory("flicker"));
        store.start("UT5", "Flicker", WALL, 0);
        double[] codes = {0, 36, 36, 0, 36, 36, 36, 0, 0, 0};
        for (int i = 0; i < codes.length; i++) store.sample(WALL + i * 500L, i * 500L, sample(i * 500L, codes[i], i * 500L));
        RideStore.Summary s = store.stop(WALL + 5000, 5000);
        check(s.warningCodes.size() == 1, "flicker: merged into one row, got " + s.warningCodes.size());
        occurrence(s.warningCodes.get(0), 36, 500, 3000, false, "flicker");
    }
    private static void clearLongerThanASecondIsTwoOccurrences() throws Exception {
        RideStore.Summary s = ride(join(repeat(36, 2), repeat(0, 1), repeat(36, 2), repeat(0, 3)));
        // Cleared for exactly one second (reading at +2 s, back at +3 s): not under a second, so two rows.
        check(s.warningCodes.size() == 2, "a one-second clear: two rows, got " + s.warningCodes.size());
        occurrence(s.warningCodes.get(0), 36, 0, 2000, false, "two 1");
        occurrence(s.warningCodes.get(1), 36, 3000, 2000, false, "two 2");
        // Another code in between never merges the two around it.
        RideStore store = new RideStore(directory("between"));
        store.start("UT5", "Between", WALL, 0);
        double[] codes = {36, 14, 36, 0, 0};
        for (int i = 0; i < codes.length; i++) store.sample(WALL + i * 400L, i * 400L, sample(i * 400L, codes[i], i * 400L));
        RideStore.Summary b = store.stop(WALL + 2000, 2000);
        check(b.warningCodes.size() == 3, "36, 14, 36: three rows, got " + b.warningCodes.size());
    }
    private static void startUsesTheReadingsOwnTime() throws Exception {
        // The sample at +10 s carries a reading taken 600 ms earlier: the code started then.
        RideStore store = new RideStore(directory("taken"));
        store.start("UT5", "Taken", WALL, 0);
        for (int i = 0; i < 10; i++) store.sample(WALL + i * 1000L, i * 1000L, sample(i * 1000L, 0, i * 1000L));
        store.sample(WALL + 10000, 10000, sample(10000, 36, 9400));
        store.sample(WALL + 11000, 11000, sample(11000, 36, 10900));
        store.sample(WALL + 12000, 12000, sample(12000, 0, 11700));
        RideStore.Summary s = store.stop(WALL + 13000, 13000);
        occurrence(s.warningCodes.get(0), 36, 9400, 2300, false, "the reading's own time");
    }
    private static void repeatedOrStaleReadingsChangeNothing() throws Exception {
        // One reading of 36 (taken at +5 s) repeated by later samples while still fresh (the last at exactly
        // MAX_SENSOR_AGE_MS old): it stays open until the 0; and a reading older than MAX_SENSOR_AGE_MS when first
        // recorded never starts one.
        RideStore store = new RideStore(directory("stale"));
        store.start("UT5", "Stale", WALL, 0);
        for (int i = 0; i < 5; i++) store.sample(WALL + i * 1000L, i * 1000L, sample(i * 1000L, 0, i * 1000L));
        for (int i = 5; i < 9; i++) store.sample(WALL + i * 1000L, i * 1000L, sample(i * 1000L, 36, 5000));
        store.sample(WALL + 9000, 9000, sample(9000, 0, 9000));
        store.sample(WALL + 20000, 20000, sample(20000, 44, 15000));
        RideStore.Summary s = store.stop(WALL + 21000, 21000);
        check(s.warningCodes.size() == 1, "stale: only the fresh code, got " + s.warningCodes.size());
        occurrence(s.warningCodes.get(0), 36, 5000, 4000, false, "a repeated reading");
    }
    private static void staleCodeEndsAtItsLastFreshReading() throws Exception {
        // #992 round 1, F02: 36 read at +5, +6 and +7 s, then the home reports stop for 30 s while the other readings
        // go on (each sample repeats the reading taken at +7 s). The row ends at +7 s, not at the 0 read at +40 s.
        RideStore store = new RideStore(directory("stale-close"));
        store.start("UT5", "Stale close", WALL, 0);
        for (int i = 0; i < 5; i++) store.sample(WALL + i * 1000L, i * 1000L, sample(i * 1000L, 0, i * 1000L));
        for (int i = 5; i < 8; i++) store.sample(WALL + i * 1000L, i * 1000L, sample(i * 1000L, 36, i * 1000L));
        for (int i = 8; i < 40; i++) store.sample(WALL + i * 1000L, i * 1000L, sample(i * 1000L, 36, 7000));
        for (int i = 40; i < 43; i++) store.sample(WALL + i * 1000L, i * 1000L, sample(i * 1000L, 0, i * 1000L));
        RideStore.Summary s = store.stop(WALL + 43000, 43000);
        check(s.warningCodes.size() == 1, "stale close: one row, got " + s.warningCodes.size());
        occurrence(s.warningCodes.get(0), 36, 5000, 2000, false, "ends at its last fresh reading");
        // Still stale when the recording stops: ended at its last fresh reading, not "to the end".
        File endRides = directory("stale-end");
        RideStore end = new RideStore(endRides);
        String id = end.start("UT5", "Stale end", WALL, 0);
        for (int i = 0; i < 3; i++) end.sample(WALL + i * 1000L, i * 1000L, sample(i * 1000L, 36, i * 1000L));
        for (int i = 3; i < 20; i++) end.sample(WALL + i * 1000L, i * 1000L, sample(i * 1000L, 36, 2000));
        RideStore.Summary e = end.stop(WALL + 20000, 20000);
        check(e.warningCodes.size() == 1, "stale at the stop: one row, got " + e.warningCodes.size());
        occurrence(e.warningCodes.get(0), 36, 0, 2000, false, "stale at the stop");
        check(sameCodes(e.warningCodes, new RideStore(endRides).withWarningCodes(id).warningCodes), "stale at the stop: a replay agrees");
        // The reading absent from later samples (no warning_code at all) ends it the same way.
        RideStore.Summary gone = ride(join(repeat(0, 2), repeat(36, 3), repeat(-1, 10), repeat(0, 2)));
        check(gone.warningCodes.size() == 1, "reading gone: one row, got " + gone.warningCodes.size());
        occurrence(gone.warningCodes.get(0), 36, 2000, 2000, false, "reading gone");
        // Fresh reports of the same code after the stale stretch start a new row: Volt didn't see the time between.
        RideStore.Summary back = ride(join(repeat(0, 2), repeat(36, 2), repeat(-1, 6), repeat(36, 3), repeat(0, 2)));
        check(back.warningCodes.size() == 2, "back after stale: two rows, got " + back.warningCodes.size());
        occurrence(back.warningCodes.get(0), 36, 2000, 1000, false, "before the stale stretch");
        occurrence(back.warningCodes.get(1), 36, 10000, 3000, false, "after the stale stretch");
        // A live recording whose code has gone stale no longer shows it as showing now.
        RideStore live = new RideStore(directory("stale-live"));
        String liveId = live.start("UT5", "Stale live", WALL, 0);
        for (int i = 0; i < 3; i++) live.sample(WALL + i * 1000L, i * 1000L, sample(i * 1000L, 36, i * 1000L));
        for (int i = 3; i < 10; i++) live.sample(WALL + i * 1000L, i * 1000L, sample(i * 1000L, 36, 2000));
        RideStore.Summary now = live.get(liveId);
        check(now.active && now.warningCodes.size() == 1 && !now.warningCodes.get(0).toEnd && now.warningCodes.get(0).durationMs == 2000,
                "recording: a stale code is ended, not showing now");
    }
    private static void linkGapEndsAnOccurrence() throws Exception {
        // 36 shows, the link drops (the Ultra X cut-out), it reconnects showing 36 again, then clears.
        RideStore store = new RideStore(directory("gap"));
        store.start("UT5", "Gap", WALL, 0);
        for (int i = 0; i < 5; i++) store.sample(WALL + i * 1000L, i * 1000L, sample(i * 1000L, i < 2 ? 0 : 36, i * 1000L));
        store.markGap(WALL + 6000, 6000, "Bluetooth disconnected");
        for (int i = 0; i < 6; i++) store.heartbeat(WALL + 10000 + i * 10000L, 10000 + i * 10000L);
        store.sample(WALL + 70000, 70000, sample(70000, 36, 70000));
        store.sample(WALL + 71000, 71000, sample(71000, 0, 71000));
        RideStore.Summary s = store.stop(WALL + 72000, 72000);
        check(s.warningCodes.size() == 2, "gap: two rows, got " + s.warningCodes.size());
        occurrence(s.warningCodes.get(0), 36, 2000, 4000, false, "ends at the gap (last seen +4 s, gap at +6 s)");
        occurrence(s.warningCodes.get(1), 36, 70000, 1000, false, "after the reconnect");
        // A gap long after its last reading: at most a reading's age (3 s) past it.
        RideStore late = new RideStore(directory("gap-late"));
        late.start("UT5", "Late", WALL, 0);
        late.sample(WALL, 0, sample(0, 36, 0));
        late.markGap(WALL + 30000, 30000, "Bluetooth disconnected");
        RideStore.Summary l = late.stop(WALL + 60000, 60000);
        occurrence(l.warningCodes.get(0), 36, 0, RideStore.MAX_SENSOR_AGE_MS, false, "a late gap");
    }
    private static void recoveredRecordingEndsAnOccurrence() throws Exception {
        File rides = directory("recover");
        RideStore store = new RideStore(rides);
        String id = store.start("UT5", "Interrupted", WALL, 0);
        for (int i = 0; i < 6; i++) store.sample(WALL + i * 1000L, i * 1000L, sample(i * 1000L, i < 2 ? 0 : 36, i * 1000L));
        // The process dies; a new store recovers the journal and the ride continues on a new clock.
        RideStore again = new RideStore(rides);
        check(id.equals(again.activeId()), "recover: the ride continues");
        for (int i = 0; i < 3; i++) again.sample(WALL + 20000 + i * 1000L, 500 + i * 1000L, sample(500 + i * 1000L, 0, 500 + i * 1000L));
        RideStore.Summary s = again.stop(WALL + 23000, 3500);
        check(s.warningCodes.size() == 1, "recover: one row, got " + s.warningCodes.size());
        occurrence(s.warningCodes.get(0), 36, 2000, 3000, false, "recover ends it at its last reading");
        check(sameCodes(s.warningCodes, again.withWarningCodes(id).warningCodes), "recover: a replay agrees");
    }
    private static void invalidValuesAreIgnored() throws Exception {
        RideStore.Summary s = ride(join(repeat(0, 2), new double[] {300, 2.5, -7}, repeat(0, 2)));
        check(s.warningCodes.isEmpty(), "out of range or fractional values are not codes");
    }
    private static void longFlappingRideIsCapped() throws Exception {
        // 130 occurrences, each 1 s on and 2 s off: the first 100 are listed, the rest counted.
        double[] codes = new double[130 * 3];
        for (int i = 0; i < codes.length; i++) codes[i] = i % 3 == 0 ? 36 : 0;
        RideStore.Summary s = ride(codes);
        check(s.warningCodes.size() == RideStore.MAX_WARNING_CODES && s.warningCodesOmitted == 30,
                "capped: " + s.warningCodes.size() + " listed, " + s.warningCodesOmitted + " omitted");
    }
    private static void activeRideShowsTheOpenCode() throws Exception {
        RideStore store = new RideStore(directory("active"));
        String id = store.start("UT5", "Live", WALL, 0);
        for (int i = 0; i < 4; i++) store.sample(WALL + i * 1000L, i * 1000L, sample(i * 1000L, i < 1 ? 0 : 36, i * 1000L));
        RideStore.Summary live = store.get(id);
        check(live.active && live.warningCodes.size() == 1 && live.warningCodes.get(0).toEnd, "recording: the code showing now is listed");
    }
    private static void savedIndexSummaryIsReplayedForCodes() throws Exception {
        File rides = directory("index-rides"), index = directory("index");
        RideStore first = new RideStore(rides, false, index);
        RideStore.Summary recorded = ride(first, join(repeat(0, 3), repeat(36, 4), repeat(0, 3)));
        String plain = first.start("UT5", "Plain", WALL + 86400000L, 0);
        for (int i = 0; i < 10; i++) first.sample(WALL + 86400000L + i * 1000L, i * 1000L, sample(i * 1000L, 0, i * 1000L));
        first.stop(WALL + 86400000L + 10000, 10000);
        first.flushIndex();
        // A new process reads summaries from the saved index, which keeps no warning codes: they are unknown, not none.
        RideStore cold = new RideStore(rides, true, index);
        // Its index thread seeds the cache from the saved entries; let that finish first, as it does long before Rides
        // opens. A seed still running could put a ride's saved entry (codes unknown) over the replay below, so the second
        // withWarningCodes replayed again (english-proof on Dec 9 2026: "then served from memory").
        cold.flushIndex();
        RideStore.Summary saved = cold.get(recorded.id);
        check(saved != null && saved.warningCodes == null, "from the index: unknown");
        long before = RideStore.replays.get();
        RideStore.Summary known = cold.withWarningCodes(recorded.id);
        check(RideStore.replays.get() == before + 1, "withWarningCodes replays the journal once");
        check(sameCodes(known.warningCodes, recorded.warningCodes), "the replay finds the recorded codes");
        check(known.toJson().equals(recorded.toJson()), "the replay's analysis equals the recording's");
        check(cold.withWarningCodes(recorded.id) == known && RideStore.replays.get() == before + 1, "then served from memory");
        check(cold.get(recorded.id).warningCodes != null, "get() now has them too");
        RideStore.Summary none = cold.withWarningCodes(plain);
        check(none.warningCodes != null && none.warningCodes.isEmpty(), "a ride without codes: known and empty after the replay");
    }
    /** The analysis JSON (Summary.fields) has no warning code key yet. */
    private static boolean noWarningKey(RideStore.Summary s) {
        for (String key : s.fields().keySet()) if (key.toLowerCase(java.util.Locale.ROOT).contains("warning")) return false;
        return true;
    }
    private static boolean sameCodes(List<RideStore.WarningCode> a, List<RideStore.WarningCode> b) {
        if (a == null || b == null || a.size() != b.size()) return false;
        for (int i = 0; i < a.size(); i++) {
            RideStore.WarningCode x = a.get(i), y = b.get(i);
            if (x.code != y.code || x.startWallMs != y.startWallMs || x.durationMs != y.durationMs || x.toEnd != y.toEnd) return false;
        }
        return true;
    }
    private static void check(boolean ok, String what) {
        if (!ok) throw new AssertionError(what);
        checks++;
    }
}
