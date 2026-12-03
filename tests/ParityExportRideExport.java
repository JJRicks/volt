package com.jjricks.volt;

import java.io.File;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.util.*;

/**
 * The iPhone parity kit's golden cases for Export ride data (ios/Parity/ride-export-v1.json): every file
 * RideExportFiles offers, as the bytes Android saves, for ParityExportRides' 59 fixture rides and for rides with a
 * phone recording (a GPS track with gaps, rejected and too-fast fixes, pressure, telemetry, motion summaries and
 * samples, an unknown event, an over-long and an unfinished line; an empty one; a single fix; motion without a fix),
 * a ride with a time zone recorded, a renamed ride whose name needs escaping, and a ride carrying every withheld
 * reading and a profile id. Also which formats each ride offers and why not, the file names, the remembered choice,
 * and StrictMath's sin, cos, atan2 and pow on the values PhoneRideStore computes with.
 *
 * Each ride's journal is copied under a fixed id (a fresh store recovers the one still recording, as a restart does),
 * so the file is the same on every run; the Swift side reads the same journal and phone files and must write the same
 * bytes. Every file is held as its text (each is UTF-8) and its SHA-256. Synthetic data only: the track is in the
 * middle of the Pacific. The default time zone is fixed while this runs (America/Denver), since file names and
 * Everything's atExport read it.
 */
final class ParityExportRideExport {
    private ParityExportRideExport() {}

    static final String ZONE = "America/Denver", VERSION = "2.0.7-parity";
    private static final String PROFILE = "PROFILE-SECRET-77AB", SERIAL = "NSERIAL0099ZZTOP7", KEY = "a1b2c3d4e5f60718293a4b5c6d7e8f90";

    static String build() throws Exception {
        TimeZone before = TimeZone.getDefault();
        TimeZone.setDefault(TimeZone.getTimeZone(ZONE));
        List<File> folders = new ArrayList<>();
        try {
            ParityExport.Json out = new ParityExport.Json();
            out.open('{');
            out.key("format").str("volt-parity").key("version").num(ParityExport.VERSION).key("generator").str("tests/ParityExportRideExport.java")
                    .key("covers").str("RideExportFiles (formats, ids, names, MIME types, why, listed, parse, format, initial, remember, payload) "
                            + "and RideExportEverything, RideStore.exportCsv, Summary.toJson, PhoneRideStore.load and Track.toCsv, toGpx, toJson, combinedJson")
                    .key("zone").str(ZONE).key("appVersion").str(VERSION);
            out.key("formats").open('[');
            for (RideExportFiles.Format f : RideExportFiles.Format.values())
                out.open('[').str(f.name()).str(f.id).str(f.suffix).str(f.mime).bool(f.phone).num(f.section()).close(']');
            out.close(']');

            List<Case> cases = new ArrayList<>();
            List<ParityExportRides.Ride> fixtures = ParityExportRides.rideFixtures();
            try {
                int n = 0;
                for (ParityExportRides.Ride ride : fixtures) cases.add(new Case(ride.name, read(ride.journal()), null, null));
                cases.add(new Case("time zone recorded", zoned(), null, null));
                cases.add(new Case("renamed, escapes", renamed(), null, null));
                cases.add(new Case("withheld readings and a profile id", secrets(), null, null));
                String normal = read(fixtures.get(0).journal());
                cases.add(new Case("phone: a track with gaps, pressure, telemetry and motion", normal, track(), motion(200)));
                cases.add(new Case("phone: the recovered ride with a track", read(fixtures.get(recovered(fixtures)).journal()), track(), null));
                cases.add(new Case("phone: an empty journal", normal, "event,wall_ms,monotonic_ms,a,b,c,d,e,f,g,h,i,j\n", null));
                cases.add(new Case("phone: one fix", normal, single(), motion(0)));
                cases.add(new Case("phone: motion without a fix", normal, motionOnly(), motion(3)));
                cases.add(new Case("phone only: no scooter journal", null, track(), motion(5)));
                for (Case c : cases) c.id = String.format(Locale.ROOT, "%08x-0000-4000-8000-%012d", 0x5eed0000 + n, n++);
            } finally {
                ParityExportRides.removeFixtures();
            }

            out.key("rides").open('[');
            for (Case c : cases) {
                File folder = Files.createTempDirectory("volt-parity-export-").toFile(); folders.add(folder);
                File rideDir = new File(folder, "rides"), phoneDir = new File(folder, "phone"), cache = new File(folder, "cache");
                rideDir.mkdirs(); phoneDir.mkdirs(); cache.mkdirs();
                if (c.journal != null) Files.write(new File(rideDir, c.id + ".csv").toPath(), c.journal.getBytes(StandardCharsets.UTF_8));
                RideStore rides = new RideStore(rideDir);
                // A fresh store recovers a ride that was still recording; the journal the Swift side reads is the one after.
                String journal = c.journal == null ? null : read(new File(rideDir, c.id + ".csv"));
                RideStore.Summary summary = c.journal == null ? null : rides.get(c.id);
                PhoneRideStore phones = new PhoneRideStore(phoneDir);
                if (c.phone != null) Files.write(phones.rawCsv(c.id).toPath(), c.phone.getBytes(StandardCharsets.UTF_8));
                if (c.motion != null) Files.write(phones.motionCsv(c.id).toPath(), c.motion.getBytes(StandardCharsets.UTF_8));
                boolean hasJournal = phones.rawCsv(c.id).isFile(), hasMotion = phones.motionCsv(c.id).isFile();
                PhoneRideStore.Track track = null; boolean unreadable = false;
                if (hasJournal || hasMotion) {
                    try { track = phones.load(c.id); } catch (IOException | RuntimeException failure) { unreadable = true; }
                }
                RideExportFiles.Phone phone = c.phone == null && c.motion == null ? null : new RideExportFiles.Phone(false, hasJournal, hasMotion, track, unreadable);
                String stem = RideExportFiles.stem(c.id, summary);
                out.open('{').key("name").str(c.name).key("id").str(c.id);
                text(out.key("journal"), journal); text(out.key("phone"), c.phone); text(out.key("motionFile"), c.motion);
                out.key("summaryJson"); text(out, summary == null ? null : summary.toJson());
                out.key("stem").str(stem);
                out.key("recorded").bool(phone != null && phone.recorded());
                out.key("listed").open('[');
                for (RideExportFiles.Format f : RideExportFiles.listed(phone)) out.str(f.id);
                out.close(']');
                out.key("files").open('{');
                for (RideExportFiles.Format f : RideExportFiles.Format.values()) {
                    out.key(f.id).open('{').key("why").str(RideExportFiles.why(f, phone).name())
                            .key("name").str(RideExportFiles.fileName(f, stem)).key("shown").str(RideExportFiles.shownName(f, stem));
                    try {
                        RideExportFiles.Payload payload = RideExportFiles.payload(f, c.id, rides, summary, phones, track, cache, VERSION);
                        try {
                            byte[] bytes = payload.bytes();
                            out.key("sha256").str(sha256(bytes)).key("length").num(bytes.length);
                            String made = new String(bytes, StandardCharsets.UTF_8);
                            // A file that is a source's bytes as they are names that source rather than repeating it.
                            String source = made.equals(journal) ? "journal" : made.equals(c.phone) ? "phone" : made.equals(c.motion) ? "motionFile" : null;
                            if (source != null && f != RideExportFiles.Format.ANALYSIS_JSON) out.key("copyOf").str(source);
                            else { out.key("text"); text(out, made); }
                        } finally { payload.discard(); }
                    } catch (RideExportFiles.Missing missing) {
                        out.key("missing").bool(true);
                    } catch (IOException | RuntimeException failure) {
                        out.key("failed").str(failure.getClass().getSimpleName());
                    }
                    out.close('}');
                }
                out.close('}');
                out.close('}');
            }
            out.close(']');

            // Which formats a phone recording in each state offers, and why not (RideExportFiles.why and listed).
            out.key("states").open('[');
            for (boolean saving : new boolean[]{false, true}) for (boolean journal : new boolean[]{false, true}) for (boolean motion : new boolean[]{false, true})
                for (int t = 0; t < 4; t++) {
                    // t: 0 no track, 1 unreadable, 2 a track without fixes or motion, 3 fixes; 4 motion only below
                    for (int m = 0; m < 2; m++) {
                        PhoneRideStore.Track track = t >= 2 ? fakeTrack(t == 3, m == 1) : null;
                        RideExportFiles.Phone phone = new RideExportFiles.Phone(saving, journal, motion, track, t == 1);
                        out.open('{').key("saving").bool(saving).key("journal").bool(journal).key("motion").bool(motion)
                                .key("track").num(t).key("motionSamples").bool(m == 1).key("recorded").bool(phone.recorded());
                        out.key("why").open('[');
                        for (RideExportFiles.Format f : RideExportFiles.Format.values()) out.str(RideExportFiles.why(f, phone).name());
                        out.close(']');
                        out.key("listed").open('[');
                        for (RideExportFiles.Format f : RideExportFiles.listed(phone)) out.str(f.id);
                        out.close(']');
                        out.close('}');
                    }
                }
            out.close(']');

            // The remembered choice (ride_export_choice): parse, format, initial and remember.
            out.key("choices").open('[');
            String[] stored = {null, "", "sensor_csv", "sensor_csv,analysis_json", "everything_json", "everything_json_off",
                    "sensor_csv,everything_json_off", "gpx,route_csv,unknown,phone_raw", "combined_json,motion_raw,everything_json",
                    ",,sensor_csv,,", "SENSOR_CSV"};
            RideExportFiles.Phone noPhone = null, withFixes = new RideExportFiles.Phone(false, true, true, fakeTrack(true, true), false),
                    noFixes = new RideExportFiles.Phone(false, true, false, fakeTrack(false, true), false);
            for (String s : stored) for (boolean everything : new boolean[]{false, true}) {
                Set<RideExportFiles.Format> parsed = RideExportFiles.parse(s, everything);
                out.open('{').key("stored"); text(out, s);
                out.key("everything").bool(everything).key("parsed").open('[');
                for (RideExportFiles.Format f : parsed) out.str(f.id);
                out.close(']').key("formatted").str(RideExportFiles.format(parsed, everything));
                if (everything) {
                    RideExportFiles.Phone[] phones = {noPhone, withFixes, noFixes};
                    out.key("initial").open('[');
                    for (RideExportFiles.Phone p : phones) { out.open('['); for (RideExportFiles.Format f : RideExportFiles.initial(parsed, p)) out.str(f.id); out.close(']'); }
                    out.close(']');
                    // Remember after checking only the sensor CSV and GPX, for each phone state.
                    Set<RideExportFiles.Format> checked = EnumSet.of(RideExportFiles.Format.SENSOR_CSV, RideExportFiles.Format.GPX);
                    out.key("remember").open('[');
                    for (RideExportFiles.Phone p : phones) out.str(RideExportFiles.format(RideExportFiles.remember(parsed, p, checked)));
                    out.close(']');
                }
                out.close('}');
            }
            out.close(']');

            // Stems: no start, a start in two zones, a short id.
            out.key("stems").open('[');
            long[] starts = {0, -5, 1800000000000L, 1735689599999L};
            for (String zone : new String[]{ZONE, "UTC", "Asia/Kathmandu"}) for (long start : starts) for (String id : new String[]{"0123456789abcdef", "abc"})
                out.open('[').str(zone).num(start).str(id).str(RideExportFiles.stem(id, start, TimeZone.getTimeZone(zone))).close(']');
            out.close(']');

            // JSON values (RideExportEverything.value and quote).
            out.key("values").open('[');
            for (String s : new String[]{"", "0", "-0", "1.5", "1e5", "1E+5", "-1.25e-3", "01", "1.", ".5", "+1", "NaN", "Infinity", "0x10",
                    "12345678901234567890", "1.0E-4", "abc", "é", "tab\there", "quote\"back\\slash", "\u0001\u001f\u007f", "١٢٣", "-", "1e", "1e+"})
                out.open('[').str(s).str(RideExportEverything.value(s)).bool(RideExportEverything.isNumber(s)).close(']');
            out.close(']');

            // StrictMath (fdlibm) on PhoneRideStore's kind of inputs. Not Math: a JVM may use its own sin and cos (this
            // Mac's arm64 JDK 11 differs from StrictMath by one unit in the last place for about 1 in 10 of these angles,
            // and Android's Math is bionic's libm), so only StrictMath gives the same golden on every machine.
            out.key("math").open('[');
            Random random = new Random(20261202);
            for (int i = 0; i < 400; i++) {
                double lat1 = random.nextDouble() * 170 - 85, lon1 = random.nextDouble() * 358 - 179;
                double lat2 = lat1 + (random.nextDouble() - 0.5) * 0.01, lon2 = lon1 + (random.nextDouble() - 0.5) * 0.01;
                double p = 0.9 + random.nextDouble() * 0.2, angle = (random.nextDouble() - 0.5) * 7;
                out.open('[').dbl(lat1).dbl(lon1).dbl(lat2).dbl(lon2).dbl(strictDistance(lat1, lon1, lat2, lon2))
                        .dbl(p).dbl(StrictMath.pow(p, 0.190294957)).dbl(angle).dbl(StrictMath.sin(angle)).dbl(StrictMath.cos(angle))
                        .dbl(StrictMath.atan2(angle, p)).close(']');
            }
            out.close(']');
            out.close('}');
            return out.toString();
        } finally {
            TimeZone.setDefault(before);
            for (File folder : folders) remove(folder);
        }
    }

    private static final class Case {
        final String name, journal, phone, motion; String id;
        Case(String name, String journal, String phone, String motion) { this.name = name; this.journal = journal; this.phone = phone; this.motion = motion; }
    }

    private static void text(ParityExport.Json out, String text) { if (text == null) out.nul(); else out.str(text); }
    private static String read(File file) throws IOException { return new String(Files.readAllBytes(file.toPath()), StandardCharsets.UTF_8); }
    private static String sha256(byte[] bytes) throws Exception {
        StringBuilder hex = new StringBuilder();
        for (byte b : java.security.MessageDigest.getInstance("SHA-256").digest(bytes)) hex.append(String.format(Locale.ROOT, "%02x", b & 0xff));
        return hex.toString();
    }
    private static int recovered(List<ParityExportRides.Ride> rides) {
        for (int i = 0; i < rides.size(); i++) if (rides.get(i).summary != null && rides.get(i).summary.recovered) return i;
        return 0;
    }

    // ---- Scooter journals of their own

    private static final long START = 1800000000000L - 600000L;

    private interface Steps { void run(RideStore store, String id) throws Exception; }
    private static String record(String timeZone, Steps steps, String profile) throws Exception {
        File folder = Files.createTempDirectory("volt-parity-export-ride-").toFile();
        try {
            RideStore store = new RideStore(folder);
            String id = store.start(profile, "Synthetic", START, 0, timeZone);
            for (int sec = 0; sec <= 120; sec += 2) {
                Map<String, RideStore.Sample> values = new LinkedHashMap<>();
                values.put("battery_percent", new RideStore.Sample(80 - sec / 60.0, sec * 1000L));
                values.put("odometer_km", new RideStore.Sample(100 + sec / 300.0, sec * 1000L));
                values.put("speed_kmh", new RideStore.Sample(12 + (sec % 7) * 0.37, sec * 1000L));
                values.put("voltage_v", new RideStore.Sample(51.3 - sec / 1000.0, "", "", 0x72, sec * 1000L));
                values.put("current_a", new RideStore.Sample(sec == 60 ? -2.5 : 9.75, "", "", 0x72, sec * 1000L));
                if (sec == 40) values.put("motor_temperature_c", new RideStore.Sample(Double.NaN, "warm", "", -1, sec * 1000L));
                store.sample(START + sec * 1000L, sec * 1000L, values);
                if (sec == 80) store.setCurrentDirection(RideStore.CurrentDirection.NEGATIVE_IS_DRAW);
            }
            store.stop(START + 121000L, 121000L, "");
            steps.run(store, id);
            return read(new File(folder, id + ".csv"));
        } finally { remove(folder); }
    }
    private static String zoned() throws Exception { return record("America/Denver", (s, id) -> { }, "A"); }
    private static String renamed() throws Exception {
        return record(null, (s, id) -> { if (id != null) s.rename(id, "Café run ✓ \"quoted\" \\ back\u0001\ttab, comma"); }, "A");
    }
    private static String secrets() throws Exception {
        File folder = Files.createTempDirectory("volt-parity-export-ride-").toFile();
        try {
            RideStore store = new RideStore(folder);
            String id = store.start(PROFILE, "Synthetic", START, 0, "Europe/Lisbon");
            for (int sec = 0; sec <= 20; sec += 2) {
                Map<String, RideStore.Sample> values = new LinkedHashMap<>();
                values.put("battery_percent", new RideStore.Sample(70, sec * 1000L));
                values.put("speed_kmh", new RideStore.Sample(10, sec * 1000L));
                values.put("scooter_serial", new RideStore.Sample(Double.NaN, SERIAL, "", 0x10, sec * 1000L));
                values.put("battery_serial_raw", new RideStore.Sample(Double.NaN, KEY, "", 0x11, sec * 1000L));
                values.put("ride_read_raw", new RideStore.Sample(Double.NaN, KEY.toUpperCase(Locale.ROOT), "", 0x12, sec * 1000L));
                values.put("fault_history_raw", new RideStore.Sample(Double.NaN, "00ff" + KEY, "", 0x13, sec * 1000L));
                values.put("firmware", new RideStore.Sample(Double.NaN, "1.2.3", "", 0x14, sec * 1000L));
                store.sample(START + sec * 1000L, sec * 1000L, values);
            }
            store.stop(START + 21000L, 21000L, "");
            return read(new File(folder, id + ".csv"));
        } finally { remove(folder); }
    }

    // ---- Phone recordings (synthetic: the middle of the Pacific)

    private static String track() {
        StringBuilder b = new StringBuilder("event,wall_ms,monotonic_ms,a,b,c,d,e,f,g,h,i,j\n");
        long wall0 = START, mono0 = 5000;
        b.append(PhoneRideStore.row("START", wall0, mono0, ""));
        double lat = 0.5, lon = -150.25;
        for (int s = 0; s < 240; s++) {
            long mono = mono0 + 1000L + s * 1000L, wall = wall0 + 1000L + s * 1000L;
            if (s == 90 || s == 91 || s == 92) continue;                     // a 4 s dropout (no gap row)
            if (s == 150) { b.append(PhoneRideStore.row("GAP", wall, mono)); continue; }
            if (s >= 170 && s < 182) continue;                               // a dropout past 10 s
            double speed = 3 + (s % 11) * 0.41;
            lat += speed / 111320.0 * 0.8; lon += speed / 111320.0 * 0.6;
            double accuracy = s == 30 ? 50 : 3.5 + (s % 5) * 0.25;           // one rejected for accuracy
            double drawnLat = s == 60 ? lat + 0.01 : lat;                     // one impossible jump
            Double alt = s % 13 == 0 ? null : 12.5 + Math.sin(s / 9.0) * 3;
            Double vAcc = s % 17 == 0 ? 15.0 : 2.5;
            Double speedAcc = s % 19 == 0 ? 2.0 : 0.4;
            b.append(PhoneRideStore.row("GPS", wall, mono, drawnLat, lon, accuracy, s == 45 ? 40.0 : speed, speedAcc, alt, vAcc));
            if (s < 120) b.append(PhoneRideStore.row("PRESSURE", wall + 200, mono + 200, 1013.25 - s * 0.012 + (s == 70 ? 400 : 0)));
            b.append(PhoneRideStore.row("TELEMETRY", wall + 300, mono + 300, 12 + s % 9, 350.5 + s, 80 - s / 60.0, mono + 100, mono + 150, s % 4 == 0 ? mono - 5000 : mono + 200));
            if (s % 30 == 0) b.append(PhoneRideStore.row("MOTION", wall + 400, mono + 400, 50, 1.25 + s / 100.0));
            if (s == 100) b.append("BEACON,").append(wall).append(',').append(mono).append(",x,\"y\",é\n");
            if (s == 101) b.append("GPS,1,2\n").append("XY\n");
            if (s == 102) { b.append("GPS,").append(wall).append(',').append(mono).append(','); for (int i = 0; i < 70000; i++) b.append('9'); b.append('\n'); }
            if (s == 103) b.append(PhoneRideStore.row("GPS", wall, mono, "NaN", lon, 3.0, 2.0, 0.5, "", ""));
        }
        b.append(PhoneRideStore.row("STOP", wall0 + 241000L, mono0 + 241000L));
        b.append("GPS,").append(wall0 + 242000L).append(',').append(mono0 + 242000L).append(",0.6,-150.2,3");  // unfinished
        return b.toString();
    }
    private static String single() {
        return "event,wall_ms,monotonic_ms,a,b,c,d,e,f,g,h,i,j\n" + PhoneRideStore.row("START", START, 0, "mounted")
                + PhoneRideStore.row("GPS", START + 1000, 1000, -12.000001, 170.5, 4.0, 1.5, 0.3, 3.25, 1.75)
                + PhoneRideStore.row("STOP", START + 2000, 2000);
    }
    private static String motionOnly() {
        return "event,wall_ms,monotonic_ms,a,b,c,d,e,f,g,h,i,j\n" + PhoneRideStore.row("START", START, 0)
                + PhoneRideStore.row("MOTION", START + 1000, 1000, 3, 0.75) + PhoneRideStore.row("STOP", START + 2000, 2000);
    }
    private static String motion(int rows) {
        StringBuilder b = new StringBuilder("monotonic_ms,raw_x_mps2,raw_y_mps2,raw_z_mps2,linear_x_mps2,linear_y_mps2,linear_z_mps2,earth_east_mps2,earth_north_mps2,earth_up_mps2,rotation_x,rotation_y,rotation_z,rotation_w,accuracy\n");
        for (int i = 0; i < rows; i++) {
            b.append(6000 + i * 20L);
            for (int c = 0; c < 13; c++) b.append(',').append(c == 3 && i % 50 == 7 ? "" : Double.toString(((i * 31 + c * 7) % 200 - 100) / 37.0));
            b.append(',').append(i % 3).append('\n');
        }
        if (rows > 0) b.append("6999999,1,2");  // unfinished
        return b.toString();
    }
    /** A loaded track with or without fixes and motion samples, for the availability table. */
    private static PhoneRideStore.Track fakeTrack(boolean fixes, boolean motion) throws Exception {
        File folder = Files.createTempDirectory("volt-parity-export-phone-").toFile();
        try {
            PhoneRideStore store = new PhoneRideStore(folder);
            String raw = "event,wall_ms,monotonic_ms,a,b,c,d,e,f,g,h,i,j\n" + PhoneRideStore.row("START", START, 0)
                    + (fixes ? PhoneRideStore.row("GPS", START + 1000, 1000, 0.5, -150.0, 3.0, "", "", "", "") : "")
                    + (motion ? PhoneRideStore.row("MOTION", START + 1000, 1000, 4, 0.5) : "");
            Files.write(store.rawCsv("fake").toPath(), raw.getBytes(StandardCharsets.UTF_8));
            return store.load("fake");
        } finally { remove(folder); }
    }

    private static void remove(File file) {
        File[] children = file.listFiles();
        if (children != null) for (File child : children) remove(child);
        file.delete();
    }

    /** PhoneRideStore.distanceMeters with StrictMath for sin, cos and atan2 (toRadians is plain arithmetic either way). */
    static double strictDistance(double lat1, double lon1, double lat2, double lon2) {
        double a = Math.toRadians(lat2 - lat1), b = Math.toRadians(lon2 - lon1);
        double h = StrictMath.sin(a / 2) * StrictMath.sin(a / 2)
                + StrictMath.cos(Math.toRadians(lat1)) * StrictMath.cos(Math.toRadians(lat2))
                        * StrictMath.sin(b / 2) * StrictMath.sin(b / 2);
        return 6371000 * 2 * StrictMath.atan2(StrictMath.sqrt(h), StrictMath.sqrt(Math.max(0, 1 - h)));
    }
}
