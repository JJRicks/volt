package com.jjricks.volt;

import java.io.BufferedReader;
import java.io.File;
import java.io.FileInputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.InputStreamReader;
import java.io.Reader;
import java.nio.charset.StandardCharsets;
import java.util.Arrays;
import java.util.HashMap;
import java.util.Map;

/**
 * The places night vision's sunset schedule can use, without any new permission or network
 * (ride-display plan, PR 3):
 *   - the last place a ride was recorded with location, rounded to 0.1° (about 11 km), only once the
 *     rider has agreed (owner Q21 A). It's read from the newest phone journals each time and never
 *     stored, so deleting rides removes it;
 *   - the time zone's reference city from tzdata, in res/raw/tz_coords.txt (tools/riding/tz_coords.py).
 * Pure Java.
 */
final class NightPlaces {
    private NightPlaces() { }

    /** ScooterService's folder of phone journals, under the app's files. */
    static final String JOURNAL_DIR = "phone-rides";
    /** The newest journals checked for a fix, and how much of each is read. */
    static final int JOURNALS = 5, READ_BYTES = 256 * 1024;
    /** Phone journals store fixes up to 35 m accuracy; the schedule needs far less. */
    private static final double ACCURACY_M = 200;

    /** Zone id to {latitude, longitude} from the generated table: "Zone lat lon" lines, # comments. */
    static Map<String, double[]> zones(Reader source) throws IOException {
        Map<String, double[]> out = new HashMap<>();
        BufferedReader in = new BufferedReader(source);
        for (String line; (line = in.readLine()) != null; ) {
            line = line.trim();
            if (line.isEmpty() || line.startsWith("#")) continue;
            String[] parts = line.split("\\s+");
            if (parts.length != 3) continue;
            try {
                double latitude = Double.parseDouble(parts[1]), longitude = Double.parseDouble(parts[2]);
                if (Math.abs(latitude) <= 90 && Math.abs(longitude) <= 180) out.put(parts[0], new double[]{latitude, longitude});
            } catch (NumberFormatException ignored) { }
        }
        return out;
    }

    /** The time zone's place, or null when the table doesn't know the zone. */
    static NightSchedule.Place zone(Map<String, double[]> table, String id) {
        double[] place = id == null ? null : table.get(id);
        return place == null ? null : new NightSchedule.Place(place[0], place[1], NightSchedule.Source.ZONE);
    }

    /**
     * The first good fix of the newest phone journal (…-phone.csv) that has one, rounded; null when no
     * recent ride was recorded with location. Newest by the journal's own START time, not its file date: a
     * restore doesn't keep phone journals' dates. A journal with no readable START (a torn first write) is
     * placed by its first fix's time, and only without one by its file date (which a restore resets).
     */
    static NightSchedule.Place lastRide(File directory) {
        File[] journals = directory == null ? null : directory.listFiles((dir, name) -> name.endsWith("-phone.csv"));
        if (journals == null || journals.length == 0) return null;
        Map<File, long[]> keys = new HashMap<>();
        for (File journal : journals) {
            long start = startWall(journal), modified = journal.lastModified();
            if (start == Long.MIN_VALUE) start = firstFixWall(journal);
            keys.put(journal, new long[]{start == Long.MIN_VALUE ? modified : start, modified});
        }
        Arrays.sort(journals, (a, b) -> {
            long[] x = keys.get(a), y = keys.get(b);
            if (x[0] != y[0]) return Long.compare(y[0], x[0]);
            if (x[1] != y[1]) return Long.compare(y[1], x[1]);
            return a.getName().compareTo(b.getName());
        });
        for (int i = 0; i < Math.min(JOURNALS, journals.length); i++) {
            try (InputStream in = new FileInputStream(journals[i])) {
                NightSchedule.Place place = firstFix(in);
                if (place != null) return place;
            } catch (IOException | RuntimeException ignored) { }
        }
        return null;
    }

    /** How much of a journal's start is read for its START row (the header line, then START). */
    static final int START_BYTES = 1024;

    /**
     * A phone journal's START wall time (PhoneRideStore.start: the header line, then START,wall,mono,…), or
     * Long.MIN_VALUE when its first lines hold no readable one.
     */
    static long startWall(File journal) {
        byte[] head = new byte[START_BYTES];
        int length = 0;
        try (InputStream in = new FileInputStream(journal)) {
            for (int n; length < head.length && (n = in.read(head, length, head.length - length)) > 0; ) length += n;
        } catch (IOException | RuntimeException unreadable) { return Long.MIN_VALUE; }
        String[] lines = new String(head, 0, length, StandardCharsets.UTF_8).split("\n", -1);
        // The last piece may be cut off by the read; only whole lines count.
        for (int i = 0; i < Math.min(3, lines.length - 1); i++) {
            String line = lines[i].endsWith("\r") ? lines[i].substring(0, lines[i].length() - 1) : lines[i];
            if (!line.startsWith("START,")) continue;
            String[] v = line.split(",", -1);
            try {
                long wall = Long.parseLong(v[1]);
                return wall > 0 ? wall : Long.MIN_VALUE;
            } catch (RuntimeException malformed) { return Long.MIN_VALUE; }
        }
        return Long.MIN_VALUE;
    }

    /**
     * The wall time of a phone journal's first GPS row (GPS,wall,…) within READ_BYTES, or Long.MIN_VALUE when none
     * has a readable one: when START is unreadable, the ride's own time, which a restore keeps.
     */
    static long firstFixWall(File journal) {
        try (Reader in = new BufferedReader(new InputStreamReader(new FileInputStream(journal), StandardCharsets.UTF_8))) {
            // Read by characters within READ_BYTES: a corrupt journal's one huge line is never read whole. Each line keeps
            // only its start, which holds the wall time.
            StringBuilder line = new StringBuilder();
            for (int read = 0, c; read < READ_BYTES && (c = in.read()) != -1; read++) {
                if (c != '\n') { if (line.length() < 64) line.append((char) c); continue; }
                long wall = gpsWall(line);
                if (wall > 0) return wall;
                line.setLength(0);
            }
            // The last line, unended or cut by the budget, may be a torn write: its wall time counts only if a comma ends it.
            long wall = gpsWall(line);
            if (wall > 0) return wall;
        } catch (IOException | RuntimeException unreadable) { }
        return Long.MIN_VALUE;
    }
    /** A GPS line's wall time (GPS,wall,…) when a comma ends it, else 0. */
    private static long gpsWall(CharSequence line) {
        String text = line.toString();
        if (!text.startsWith("GPS,")) return 0;
        int end = text.indexOf(',', 4);
        if (end < 0) return 0;
        try { return Long.parseLong(text.substring(4, end)); } catch (NumberFormatException malformed) { return 0; }
    }

    /** The first GPS row of a phone journal: GPS,wall,mono,latitude,longitude,accuracy,… */
    static NightSchedule.Place firstFix(InputStream journal) throws IOException {
        BufferedReader in = new BufferedReader(new InputStreamReader(journal, StandardCharsets.UTF_8));
        int read = 0;
        for (String line; (line = in.readLine()) != null && read < READ_BYTES; ) {
            read += line.length() + 1;
            if (!line.startsWith("GPS,")) continue;
            String[] v = line.split(",", -1);
            if (v.length < 6) continue;
            try {
                double latitude = Double.parseDouble(v[3]), longitude = Double.parseDouble(v[4]), accuracy = Double.parseDouble(v[5]);
                // NaN passes every range test below (and rounds to 0), so a fix must be finite first.
                if (!Double.isFinite(latitude) || !Double.isFinite(longitude)) continue;
                if (Math.abs(latitude) > 90 || Math.abs(longitude) > 180 || !(accuracy >= 0) || accuracy > ACCURACY_M) continue;
                if (latitude == 0 && longitude == 0) continue;
                return new NightSchedule.Place(latitude, longitude, NightSchedule.Source.RIDE);
            } catch (NumberFormatException ignored) { }
        }
        return null;
    }
}
