package com.jjricks.volt;

import java.io.File;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.StandardCopyOption;
import java.util.ArrayList;
import java.util.List;

/**
 * A phone journal the iPhone recorded from a script (tests/fixtures/ios-phone-ride, written by VoltKit's
 * PhoneJournalFixtureTests through PhoneRideRecorderCore and PhoneRideJournal) read by Android's PhoneRideStore: every row
 * written again by PhoneRideStore.row from its parsed values is the same text (the iPhone writes Java's numbers), and
 * load's summary is the script's: 85 fixes in three segments (a lost location and a relaunch each a GAP), the torn line
 * the relaunch cut gone, 180 motion samples, the barometer's climb and fall, the scooter's readings beside the fixes.
 * Synthetic data only (open ocean near 0.5 N, 160 W).
 */
public final class IosPhoneJournalTest {
    private static final String ID = "00000034-0000-4000-8000-000000000001";
    private static int checks;

    private static void check(boolean value, String message) {
        checks++;
        if (!value) throw new AssertionError(message);
    }

    public static void main(String[] args) throws Exception {
        File fixtures = new File(args[0]);
        File folder = Files.createTempDirectory("volt-ios-phone").toFile();
        try {
            for (String suffix : new String[] {"-phone.csv", "-motion.csv"})
                Files.copy(new File(fixtures, ID + suffix).toPath(), new File(folder, ID + suffix).toPath(), StandardCopyOption.REPLACE_EXISTING);
            PhoneRideStore store = new PhoneRideStore(folder);
            rowsWriteBackTheSame(new String(Files.readAllBytes(store.rawCsv(ID).toPath()), StandardCharsets.UTF_8));
            PhoneRideStore.Track t = store.load(ID);
            check(t.placement == null, "a new journal leaves placement empty: " + t.placement);
            check(t.locationCount == 85, "fixes: " + t.locationCount);
            check(t.rejectedLocationCount == 0 && t.rejectedElevationCount == 0, "rejected: " + t.rejectedLocationCount + " " + t.rejectedElevationCount);
            check(t.motionSampleCount == 180, "motion samples: " + t.motionSampleCount);
            List<Integer> segments = new ArrayList<>();
            for (PhoneRideStore.Point p : t.fullPoints()) if (segments.isEmpty() || segments.get(segments.size() - 1) != p.segment) segments.add(p.segment);
            check(segments.size() == 3, "segments: " + segments);
            // 82 moving one-second steps of 5.5 m (28 + 26 + 28; a gap adds nothing).
            check(t.distanceMeters != null && Math.abs(t.distanceMeters - 82 * 5.5) < 1.0, "distance: " + t.distanceMeters);
            check(t.ascentMeters != null && t.ascentMeters > 2 && t.descentMeters != null && t.descentMeters > 2,
                    "the barometer's climb and fall: " + t.ascentMeters + " " + t.descentMeters);
            check(t.maxLinearAccelerationMps2 != null && t.maxLinearAccelerationMps2 > 0.5, "motion peak: " + t.maxLinearAccelerationMps2);
            boolean power = false;
            for (PhoneRideStore.Point p : t.fullPoints()) power |= p.powerW != null && p.scooterSpeedKmh != null;
            check(power, "the scooter's readings beside the fixes");
        } finally {
            File[] left = folder.listFiles();
            if (left != null) for (File f : left) f.delete();
            folder.delete();
        }
        System.out.println("IosPhoneJournalTest passed " + checks + " checks");
    }

    /** Each row parsed as PhoneRideStore.load parses it (Double, Long or Integer per column) and written again. */
    private static void rowsWriteBackTheSame(String text) {
        String[] lines = text.split("\n", -1);
        check(lines[0].equals("event,wall_ms,monotonic_ms,a,b,c,d,e,f,g,h,i,j"), "header");
        check(lines[lines.length - 1].isEmpty(), "the file ends with a whole line");
        int rows = 0;
        for (int i = 1; i < lines.length - 1; i++) {
            String[] f = lines[i].split(",", -1);
            String event = f[0];
            long wall = Long.parseLong(f[1]), mono = Long.parseLong(f[2]);
            Object[] values = new Object[f.length - 3];
            for (int c = 3; c < f.length; c++) {
                String v = f[c];
                Object parsed;
                if (v.isEmpty()) parsed = event.equals("START") ? "" : null;
                else if (event.equals("TELEMETRY") && c >= 6) parsed = Long.parseLong(v);
                else if (event.equals("MOTION") && c == 3) parsed = Integer.parseInt(v);
                else parsed = Double.parseDouble(v);
                values[c - 3] = parsed;
            }
            check(PhoneRideStore.row(event, wall, mono, values).equals(lines[i] + "\n"), "row " + i + " writes back differently");
            rows++;
        }
        check(rows > 300, "rows: " + rows);
    }
}
