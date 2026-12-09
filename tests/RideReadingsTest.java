package com.jjricks.volt;

import java.io.File;
import java.nio.file.Files;
import java.util.*;

/**
 * 2.0.8's Ride page changes, on synthesized rides: the live chart's line on a long ride (RideChartData.live), the
 * Battery temperature line (RideStore.Point.temperatureC, RideChartData.forRide with a temperature unit) from fresh
 * replays and from the saved index, and the rides list's loading count (RideStore.list with progress,
 * RideListProgress).
 */
public final class RideReadingsTest {
    private static int checks;
    private static void check(boolean value, String message) { checks++; if (!value) throw new AssertionError(message); }
    private static final long WALL = 1791806400000L;

    public static void main(String[] args) throws Exception {
        aLongLiveRideStaysOneLine();
        liveLineBreaksOnlyWhereTheRecordingDoes();
        thinnedAwayMissingReadingStillBreaksTheLiveLine();
        temperatureRidesThroughEachPoint();
        fewTemperaturesSurviveThinning();
        temperatureLine();
        temperatureFromTheSavedIndex();
        listProgressCountsEveryJournal();
        loadingLineRules();
        System.out.println("RideReadingsTest: " + checks + " checks passed");
    }

    private static File directory(String name) throws Exception { return Files.createTempDirectory("volt-readings-" + name + "-").toFile(); }
    private static Map<String, RideStore.Sample> row(long mono, Double watts, Double temperature) {
        Map<String, RideStore.Sample> values = new HashMap<>();
        if (watts != null) {
            values.put("voltage_v", new RideStore.Sample(50.0, "", "V", 0x72, mono));
            values.put("current_a", new RideStore.Sample(watts / 50, "", "A", 0x72, mono));
        }
        values.put("speed_kmh", new RideStore.Sample(20.0, mono));
        values.put("battery_percent", new RideStore.Sample(80.0, mono));
        if (temperature != null) values.put("temperature_c", new RideStore.Sample(temperature, mono));
        return values;
    }
    /** A ride sampled once a second for seconds, power and temperature on every sample. */
    private static String ride(RideStore store, long wall, int seconds) throws Exception {
        String id = store.start("UT5", "Long", wall, 0);
        for (int i = 0; i < seconds; i++) store.sample(wall + i * 1000L, i * 1000L, row(i * 1000L, 200.0 + i % 50, 30 + i / 600.0));
        return id;
    }

    /**
     * The bug (docket, "The Ride page's live chart turns into dots"): past 600 points the preview doubles its stride, so a
     * 40-minute ride's points are 4 s or more apart, past the chart's old 3.5 s rule, and every point stood alone. The
     * live line now breaks only where the recording does: one run for an unbroken ride.
     */
    private static void aLongLiveRideStaysOneLine() throws Exception {
        RideStore store = new RideStore(directory("long"));
        String id = ride(store, WALL, 40 * 60);
        List<RideStore.Point> preview = store.trend(id, RideStore.MAX_TREND_POINTS);
        check(preview.size() <= RideStore.MAX_TREND_POINTS, "the preview keeps its cap: " + preview.size());
        List<Long> spacing = new ArrayList<>();
        for (int i = 1; i < preview.size(); i++) spacing.add(preview.get(i).wallMs - preview.get(i - 1).wallMs);
        Collections.sort(spacing);
        long typical = spacing.get(spacing.size() / 2);
        check(typical >= 4000, "a 40-minute ride's preview points are typically 4 s apart or more (the old 3.5 s rule's dots): " + typical);
        for (String key : new String[] {"power_w", "voltage_v", "speed_kmh", "battery_percent"}) {
            List<RideChartData.Value> line = RideChartData.live(preview, key, false);
            check(line.size() == preview.size(), key + ": every point is on the line");
            check(line.get(0).segment == line.get(line.size() - 1).segment, key + ": one unbroken line, not dots");
        }
        // Still recording, and after it stops.
        store.stop(WALL + 40 * 60 * 1000L, 40 * 60 * 1000L);
        List<RideChartData.Value> saved = RideChartData.live(store.trend(id, RideStore.MAX_TREND_POINTS), "power_w", false);
        check(saved.get(0).segment == saved.get(saved.size() - 1).segment, "the finished ride's preview is one line too");
        // A short ride keeps its 1 s points, also one line.
        RideStore shortStore = new RideStore(directory("short"));
        String quick = ride(shortStore, WALL, 120);
        List<RideChartData.Value> line = RideChartData.live(shortStore.trend(quick, RideStore.MAX_TREND_POINTS), "power_w", false);
        check(line.size() == 120 && line.get(0).segment == line.get(119).segment, "a 2-minute ride: 120 points, one line");
    }

    private static void liveLineBreaksOnlyWhereTheRecordingDoes() throws Exception {
        RideStore store = new RideStore(directory("breaks"));
        String id = store.start("UT5", "Breaks", WALL, 0);
        for (int i = 0; i < 10; i++) store.sample(WALL + i * 1000L, i * 1000L, row(i * 1000L, 100.0, 25.0));
        // A recorded gap only 1.5 s long: the old 3.5 s rule joined it.
        store.markGap(WALL + 10000, 10000, "Bluetooth disconnected");
        for (int i = 11; i < 20; i++) store.sample(WALL + i * 1000L, i * 1000L, row(i * 1000L, 100.0, 25.0));
        // A sample without power (voltage and current missing): a break in the power line only.
        store.sample(WALL + 20000, 20000, row(20000, null, 25.0));
        for (int i = 21; i < 30; i++) store.sample(WALL + i * 1000L, i * 1000L, row(i * 1000L, 100.0, 25.0));
        List<RideStore.Point> preview = store.trend(id, RideStore.MAX_TREND_POINTS);
        List<RideChartData.Value> power = RideChartData.live(preview, "power_w", false);
        // 10 samples, the gap, 9, one without power, 9: 28 with power.
        check(power.size() == 28, "every point with power is drawn: " + power.size());
        check(runs(power) == 3, "the power line breaks at the recorded gap and at the missing reading: " + runs(power));
        check(power.get(9).segment != power.get(10).segment, "the 1.5 s recorded gap is a break");
        check(power.get(18).segment != power.get(19).segment, "the missing reading is a break");
        check(power.get(10).segment == power.get(18).segment, "and nothing breaks between them");
        List<RideChartData.Value> speed = RideChartData.live(preview, "speed_kmh", true);
        check(speed.size() == 29 && runs(speed) == 2, "speed was there throughout: only the recorded gap breaks it: " + runs(speed));
        check(Math.abs(speed.get(0).value - 20 / RideStore.KM_PER_MILE) < 1e-9, "speed in mph with miles");
        check(RideChartData.live(Collections.<RideStore.Point>emptyList(), "power_w", false).isEmpty(), "no points, no line");
    }
    /**
     * #969 round 3, P3: past 600 points the preview drops points (the stride skips samples, and each halving drops every
     * other kept point), and a missing reading on a dropped point was lost, so the live line joined across it. Long
     * synthesized rides with one sample missing power (and voltage) at places each way of thinning drops: the power line
     * breaks once, at the kept points either side of it; speed, which never went missing, stays one line.
     */
    private static void thinnedAwayMissingReadingStillBreaksTheLiveLine() throws Exception {
        int seconds = 40 * 60;
        // 300: kept at first, dropped by the first halving. 1001 and 1499: skipped by stride 2 and 4. 2001: skipped
        // by stride 8. 2398: in the stretch after the last kept point, before the latest sample (lastPoint).
        for (int missing : new int[] {300, 1001, 1499, 2001, 2398}) {
            RideStore store = new RideStore(directory("thinned-" + missing));
            String id = store.start("UT5", "Long", WALL, 0);
            for (int i = 0; i < seconds; i++)
                store.sample(WALL + i * 1000L, i * 1000L, row(i * 1000L, i == missing ? null : 200.0 + i % 50, 30.0));
            List<RideStore.Point> preview = store.trend(id, RideStore.MAX_TREND_POINTS);
            check(preview.size() <= RideStore.MAX_TREND_POINTS, missing + ": the preview keeps its cap: " + preview.size());
            boolean kept = false;
            for (RideStore.Point p : preview) kept |= p.wallMs == WALL + missing * 1000L;
            check(!kept, missing + ": the sample without power is one the preview thinned away");
            long at = WALL + missing * 1000L;
            for (String key : new String[] {"power_w", "voltage_v"}) {
                List<RideChartData.Value> line = RideChartData.live(preview, key, false);
                check(line.size() == preview.size(), missing + " " + key + ": every kept point is still drawn: " + line.size() + " of " + preview.size());
                check(runs(line) == 2, missing + " " + key + ": one break: " + runs(line));
                int split = 1;
                while (line.get(split).segment == line.get(split - 1).segment) split++;
                check(line.get(split - 1).time < at && line.get(split).time > at,
                        missing + " " + key + ": the break is where the reading went missing: " + line.get(split - 1).time + " < " + at + " < " + line.get(split).time);
            }
            List<RideChartData.Value> speed = RideChartData.live(preview, "speed_kmh", false);
            check(runs(speed) == 1, missing + ": speed never went missing: one line");
            store.stop(WALL + seconds * 1000L, seconds * 1000L);
            check(runs(RideChartData.live(store.trend(id, RideStore.MAX_TREND_POINTS), "power_w", false)) == 2,
                    missing + ": the finished ride's preview keeps the break");
        }
    }
    private static int runs(List<RideChartData.Value> line) {
        int runs = line.isEmpty() ? 0 : 1;
        for (int i = 1; i < line.size(); i++) if (line.get(i).segment != line.get(i - 1).segment) runs++;
        return runs;
    }

    private static void temperatureRidesThroughEachPoint() throws Exception {
        File folder = directory("points");
        RideStore store = new RideStore(folder);
        String id = store.start("UT5", "Warm", WALL, 0);
        double[] temperatures = {31, 32, 200, -70, 33};
        for (int i = 0; i < temperatures.length; i++) store.sample(WALL + i * 1000L, i * 1000L, row(i * 1000L, 100.0, temperatures[i]));
        store.sample(WALL + 5000, 5000, row(5000, 100.0, null));
        // A reading older than the journal's freshness window is not this point's.
        Map<String, RideStore.Sample> stale = row(9000, 100.0, null);
        stale.put("temperature_c", new RideStore.Sample(34.0, 9000 - RideStore.MAX_SENSOR_AGE_MS - 1));
        store.sample(WALL + 9000, 9000, stale);
        store.stop(WALL + 10000, 10000);
        List<RideStore.Point> points = store.trend(id, RideStore.MAX_TREND_POINTS);
        Double[] expected = {31.0, 32.0, null, null, 33.0, null, null};
        check(points.size() == expected.length, "one point per sample: " + points.size());
        for (int i = 0; i < expected.length; i++)
            check(Objects.equals(points.get(i).temperatureC, expected[i]), "point " + i + ": " + points.get(i).temperatureC + ", wanted " + expected[i]);
        RideStore.Summary summary = store.get(id);
        check(summary.minimumTemperatureC == 31 && summary.maximumTemperatureC == 33, "the summary's range takes the same readings");
        List<RideStore.Point> full = store.fullTrend(id);
        check(Objects.equals(full.get(4).temperatureC, 33.0), "the full replay carries it too");
        // Past rides: a store opened later replays the journal and finds the same temperatures.
        RideStore reopened = new RideStore(folder);
        check(Objects.equals(reopened.trend(id, RideStore.MAX_TREND_POINTS).get(1).temperatureC, 32.0), "a past ride's journal gives its temperatures");
    }

    /**
     * #969 rounds 2 and 3, P3: the Battery temperature line reads the thinned preview, so a long ride whose scooter sent
     * only a few temperatures, all on points the preview dropped, said "no data". Each reading is fresh on its own
     * sample only. Every one now reaches the preview (on a kept point near it, never across a recorded gap), and the
     * line has data.
     */
    private static void fewTemperaturesSurviveThinning() throws Exception {
        int seconds = 40 * 60;
        int[] at = {301, 1001, 1499, 1802, 2001};
        double[] celsius = {31, 32, 33, 34, 35};
        // A recorded gap right after the fourth reading: its kept neighbour after it is past the gap.
        RideStore store = new RideStore(directory("sparse"));
        String id = store.start("UT5", "Sparse", WALL, 0);
        for (int i = 0; i < seconds; i++) {
            if (i == 1803) store.markGap(WALL + i * 1000L - 500, i * 1000L - 500, "Bluetooth disconnected");
            Map<String, RideStore.Sample> values = row(i * 1000L, 200.0, null);
            for (int r = 0; r < at.length; r++)
                if (i == at[r]) values.put("temperature_c", new RideStore.Sample(celsius[r], i * 1000L - RideStore.MAX_SENSOR_AGE_MS));
            store.sample(WALL + i * 1000L, i * 1000L, values);
        }
        store.stop(WALL + seconds * 1000L, seconds * 1000L);
        List<RideStore.Point> full = store.fullTrend(id);
        int recorded = 0;
        for (RideStore.Point p : full) if (p.temperatureC != null) recorded++;
        check(recorded == at.length, "each reading is fresh on its own sample only: " + recorded);
        List<RideStore.Point> preview = store.trend(id, RideStore.MAX_TREND_POINTS);
        check(preview.size() <= RideStore.MAX_TREND_POINTS, "the preview keeps its cap");
        for (int r = 0; r < at.length; r++) {
            RideStore.Point carrier = null;
            for (RideStore.Point p : preview) if (p.temperatureC != null && p.temperatureC == celsius[r]) carrier = p;
            check(carrier != null, celsius[r] + " °C reaches the preview");
            long drift = Math.abs(carrier.elapsedMs - full.get(at[r]).elapsedMs);
            check(drift <= 16_000, celsius[r] + " °C shows near its own time: " + drift + " ms away");
            check(carrier.segment == full.get(at[r]).segment, celsius[r] + " °C stays on its side of the recorded gap");
        }
        RideChartData.Series line = RideChartData.forRide(preview, null, false, false, false, store.get(id), "c").get(RideChartData.KEYS.length + 1);
        check(line.key.equals(RideChartData.TEMPERATURE_KEY) && line.available(), "Battery temperature has data, not no data");
        check(line.min <= 31 && line.max >= 35, "its scale holds every reading: " + line.min + "–" + line.max);
        // Thinning moves no other reading: every preview point's power is a recorded one.
        for (RideStore.Point p : preview) check(p.powerW != null && p.powerW == 200.0, "power is untouched");
    }

    private static void temperatureLine() throws Exception {
        RideStore store = new RideStore(directory("line"));
        String id = store.start("UT5", "Line", WALL, 0);
        for (int i = 0; i < 5; i++) store.sample(WALL + i * 1000L, i * 1000L, row(i * 1000L, 100.0, 40.0 + i));
        store.markGap(WALL + 5000, 5000, "Bluetooth disconnected");
        store.sample(WALL + 6000, 6000, row(6000, 100.0, 44.0));
        store.sample(WALL + 7000, 7000, row(7000, 100.0, null));
        store.sample(WALL + 8000, 8000, row(8000, 100.0, 44.0));
        store.stop(WALL + 9000, 9000);
        RideStore.Summary ride = store.get(id);
        List<RideStore.Point> points = store.trend(id, RideStore.MAX_TREND_POINTS);
        List<RideChartData.Series> before = RideChartData.forRide(points, null, false, false, false, ride);
        List<RideChartData.Series> lines = RideChartData.forRide(points, null, false, false, false, ride, "c");
        check(lines.size() == before.size() + 1, "the graph offers one more line");
        int at = before.size() - 1;
        for (int i = 0; i < at; i++) check(lines.get(i).key.equals(before.get(i).key), "the other lines keep their places: " + before.get(i).key);
        check(lines.get(at - 1).key.equals(GpsAccuracy.KEY) && lines.get(lines.size() - 1).key.equals(RideChartData.DISTANCE_KEY),
                "after GPS accuracy, and distance stays last");
        RideChartData.Series celsius = lines.get(at);
        check(celsius.key.equals(RideChartData.TEMPERATURE_KEY) && celsius.key.equals("temperature_c"), "Battery temperature, under the journal's key");
        check(celsius.displayLabel().equals(T.render(T.READINGS_TEMPERATURE_C)), "its legend name is the reading's own name");
        check(!RideChartData.defaults().contains(RideChartData.TEMPERATURE_KEY), "off unless chosen");
        check(UnitCode.CELSIUS.matches(celsius.unit) && celsius.available(), "°C, with data");
        check(celsius.values.size() == points.size() && celsius.values.get(0).value == 40.0, "a value (or none) at every point");
        check(celsius.connects(celsius.values.get(0), celsius.values.get(1)), "neighbouring readings join");
        check(!celsius.connects(celsius.values.get(4), celsius.values.get(5)), "a recorded gap is a break, as the other lines'");
        RideChartData.Value missing = celsius.sampleAt(celsius.values.get(6).time);
        check(celsius.values.get(6).value == null && (missing == null || missing.value == null), "a missing reading reads as none, never a zero");
        check(!celsius.connects(celsius.values.get(5), celsius.values.get(6)) && !celsius.connects(celsius.values.get(6), celsius.values.get(7)),
                "and the line breaks there");
        check(celsius.min <= 40 && celsius.max >= 44, "the scale holds the readings: " + celsius.min + "–" + celsius.max);
        RideChartData.Series fahrenheit = RideChartData.forRide(points, null, true, false, false, ride, "f").get(at);
        check(UnitCode.FAHRENHEIT.matches(fahrenheit.unit), "°F with Fahrenheit chosen");
        check(Math.abs(fahrenheit.values.get(0).value - 104) < 1e-9, "40 °C shows as 104 °F, as the charge graph converts");
        check(points.get(0).temperatureC == 40.0, "display conversion never changes the stored reading");
        // Its pattern and colour stand apart from every other line's.
        for (RideChartData.Series other : lines)
            if (other != celsius) check(other.color != celsius.color, "its colour is its own (" + other.key + ")");
        // A ride that recorded no temperature: the line is offered with no data.
        RideStore old = new RideStore(directory("none"));
        String none = old.start("UT5", "Cold", WALL, 0);
        for (int i = 0; i < 3; i++) old.sample(WALL + i * 1000L, i * 1000L, row(i * 1000L, 100.0, null));
        old.stop(WALL + 3000, 3000);
        List<RideChartData.Series> without = RideChartData.forRide(old.trend(none, 600), null, false, false, false, old.get(none), (String) null);
        check(without.get(at).key.equals(RideChartData.TEMPERATURE_KEY) && !without.get(at).available(), "no temperatures, no data");
        check(!RideChartData.forRide(Collections.<RideStore.Point>emptyList(), null, false, false, false, null, "f").get(at).available(),
                "no points at all: no data");
    }

    /**
     * The saved index keeps no temperatures (its layout is the iPhone's too). trend() and trendCached() still serve its
     * preview without reading the journal (they run on the UI thread); a worker's trendWithTemperatures() replays a ride
     * with temperatures once, for the Battery temperature line; a ride without any keeps the index's preview.
     */
    private static void temperatureFromTheSavedIndex() throws Exception {
        File rides = directory("index-rides"), index = directory("index");
        RideStore first = new RideStore(rides, false, index);
        String warm = ride(first, WALL, 700);
        first.stop(WALL + 700_000, 700_000);
        String cold = first.start("UT5", "Cold", WALL + 86_400_000L, 0);
        for (int i = 0; i < 30; i++) first.sample(WALL + 86_400_000L + i * 1000L, i * 1000L, row(i * 1000L, 100.0, null));
        first.stop(WALL + 86_430_000L, 30_000);
        List<RideStore.Point> replayed = first.trend(warm, RideStore.MAX_TREND_POINTS);
        // A store started over the journals saves both rides' entries; the next one starts cold from them.
        RideStore saving = new RideStore(rides, false, index);
        saving.flushIndex();
        RideStore second = new RideStore(rides, true, index);
        second.flushIndex();
        check(second.listCached() != null, "the second store has both rides from the index");
        long before = RideStore.replays.get();
        List<RideStore.Point> fromIndex = second.trend(warm, RideStore.MAX_TREND_POINTS);
        check(second.trendCached(warm) == fromIndex, "a UI-thread read gets the index's preview");
        check(RideStore.replays.get() == before, "trend() and trendCached() on an index hit never read the journal (#969 review, F03)");
        check(fromIndex.size() == replayed.size() && fromIndex.get(0).temperatureC == null, "the index's preview keeps no temperatures");
        // The owner's Pixel, Dec 8: before the line is chosen (nothing read yet), its chip said "no data" on a ride that
        // recorded temperatures. The chip offers it with data while the ride's summary says it recorded some.
        int at = RideChartData.KEYS.length + 1;
        RideChartData.Series unread = RideChartData.forRide(fromIndex, null, false, false, false, second.get(warm), "c").get(at);
        check(unread.key.equals(RideChartData.TEMPERATURE_KEY) && !unread.available(), "the index's preview alone has no temperature values");
        check(RideChartData.offersData(unread, second.get(warm).maximumTemperatureC, false), "its chip offers Battery temperature with data, unread");
        check(!RideChartData.offersData(unread, second.get(warm).maximumTemperatureC, true), "a read that found none says no data");
        check(!RideChartData.offersData(unread, null, false), "a ride that recorded none says no data");
        RideChartData.Series power = RideChartData.forRide(fromIndex, null, false, false, false, second.get(warm), "c").get(0);
        check(RideChartData.offersData(power, null, true), "other lines go by their own values");
        List<RideStore.Point> again = second.trendWithTemperatures(warm);
        check(RideChartData.offersData(RideChartData.forRide(again, null, false, false, false, second.get(warm), "c").get(at),
                second.get(warm).maximumTemperatureC, true), "read, the line has its own temperatures");
        check(RideStore.replays.get() - before == 1, "a worker's trendWithTemperatures() replays the ride once");
        check(again.size() == replayed.size(), "the same preview");
        for (int i = 0; i < again.size(); i++)
            check(Objects.equals(again.get(i).temperatureC, replayed.get(i).temperatureC), "point " + i + "'s temperature, as a fresh replay");
        check(second.trendWithTemperatures(warm) == again && RideStore.replays.get() - before == 1, "then it stays in memory");
        check(second.trendCached(warm) == again, "and the UI thread's read has the temperatures too");
        List<RideStore.Point> noTemperatures = second.trendWithTemperatures(cold);
        check(noTemperatures.size() == 30 && noTemperatures.get(0).temperatureC == null && RideStore.replays.get() - before == 1,
                "a ride without temperatures keeps the index's preview, no replay");
    }

    private static void listProgressCountsEveryJournal() throws Exception {
        File folder = directory("list");
        RideStore store = new RideStore(folder);
        for (int r = 0; r < 4; r++) {
            store.start("UT5", "Ride " + r, WALL + r * 86_400_000L, 0);
            store.sample(WALL + r * 86_400_000L, 0, row(0, 100.0, 20.0));
            store.stop(WALL + r * 86_400_000L + 1000, 1000);
        }
        RideStore cold = new RideStore(folder);
        final List<int[]> seen = new ArrayList<>();
        List<RideStore.Summary> list = cold.list((done, total) -> seen.add(new int[] {done, total}));
        check(list.size() == 4, "every ride is listed");
        check(seen.size() == 5 && seen.get(0)[0] == 0 && seen.get(0)[1] == 4, "the count first, before any ride is read");
        for (int i = 1; i < seen.size(); i++) check(seen.get(i)[0] == i && seen.get(i)[1] == 4, "then one more after each ride: " + Arrays.toString(seen.get(i)));
        check(cold.list().size() == 4, "list() without progress is unchanged");
        RideStore empty = new RideStore(directory("empty"));
        seen.clear(); empty.list((done, total) -> seen.add(new int[] {done, total}));
        check(seen.size() == 1 && seen.get(0)[1] == 0, "no rides: a count of none");
    }

    /** The iPhone's RideLoadingLine rules, which Android's line follows. */
    private static void loadingLineRules() {
        RideListProgress progress = new RideListProgress(10_000);
        check(progress.shown(10_000) == null && progress.shown(20_000) == null, "nothing before the rides are counted");
        progress.read(0, 135);
        check(progress.shown(11_499) == null, "a quick load never shows it: not before 1.5 s");
        check(Arrays.equals(progress.shown(11_500), new int[] {0, 135}), "at 1.5 s");
        progress.read(42, 135);
        check(Arrays.equals(progress.shown(12_000), new int[] {42, 135}), "42 of 135");
        progress.read(41, 135);
        check(progress.shown(12_250)[0] == 42, "the count never goes backwards");
        progress.read(500, 135);
        check(progress.shown(12_500)[0] == 135, "and never passes the total");
        progress.read(-1, 135);
        check(progress.shown(12_750)[0] == 135, "a nonsense report changes nothing");
        check(RideListProgress.DELAY_MS == 1500 && RideListProgress.TICK_MS == 250 && RideListProgress.ROOM == 8888,
                "1.5 s, four times a second at most, room for 8888 of 8888 (the iPhone's)");
    }
}
