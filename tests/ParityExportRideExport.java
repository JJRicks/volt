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
                cases.add(new Case("unsigned current, braking: regen inferred over the full ride", unsignedBraking(), null, null));
                // PhoneRideStoreTest's recordings (moved to the open Pacific), each as a phone-only ride.
                for (Map.Entry<String, String> e : phoneStoreTests().entrySet()) cases.add(new Case("PhoneRideStoreTest: " + e.getKey(), null, e.getValue(), null));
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
                // The full chart's power line (RidesScreen.java:1379): RideStore.fullTrend, every kept point, with regen
                // inferred over the whole of it on an unsigned ride.
                if (summary != null) {
                    out.key("fullChart").open('{');
                    try {
                        List<RideStore.Point> full = rides.fullTrend(c.id);
                        RideChartData.Series power = RideChartData.build(full, null, false, true, summary.unsignedCurrent()).get(0);
                        out.key("points").num(full.size()).key("inferred").bool(power.directionInferred).key("power").open('[');
                        for (RideChartData.Value v : power.values) {
                            out.open('[').num(v.time); if (v.value == null) out.nul(); else out.dbl(v.value); out.num(v.segment).close(']');
                        }
                        out.close(']');
                    } catch (IOException unavailable) {
                        out.key("unavailable").bool(true);
                    }
                    out.close('}');
                }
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
                            String made = new String(bytes, StandardCharsets.UTF_8);
                            // A file that is a source's bytes as they are names that source rather than repeating it.
                            String source = made.equals(journal) ? "journal" : made.equals(c.phone) ? "phone" : made.equals(c.motion) ? "motionFile" : null;
                            if (source != null && f != RideExportFiles.Format.ANALYSIS_JSON) out.key("copyOf").str(source);
                            else { out.key("text"); text(out, made); }
                            // After the text, so the check (matches) can let them follow a number that moved in its last bits.
                            out.key("sha256").str(sha256(bytes)).key("length").num(bytes.length);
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

            // Automatic copies (RideAutoExport): the waiting list, the row, the notice, names, and scripted passes.
            auto(out);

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
    /**
     * An unsigned-current ride (current_sign_state 254, the GT3 Max) of 900 half-second samples, longer than the
     * 600-point preview: speed rises and falls, braking raises the voltage, so the full chart infers regen (StrictMath:
     * the same journal on every machine).
     */
    private static String unsignedBraking() throws Exception {
        File folder = Files.createTempDirectory("volt-parity-export-ride-").toFile();
        try {
            RideStore store = new RideStore(folder);
            store.setCurrentDirection(RideStore.CurrentDirection.POSITIVE_IS_DRAW);
            String id = store.start(PROFILE, "Synthetic", START, 0, "America/Denver");
            Random random = new Random(1379);
            for (int i = 0; i < 900; i++) {
                long mono = i * 500L;
                double speed = Math.max(0, 18 + 12 * StrictMath.sin(i / 15.0)), next = 18 + 12 * StrictMath.sin((i + 1) / 15.0);
                boolean braking = next < speed - 0.2, resting = i % 70 < 8;
                double amps = resting ? 0.4 : braking ? 3 + random.nextInt(600) / 100.0 : 6 + random.nextInt(1400) / 100.0;
                double volts = 50.5 - i * 0.002 + (braking && !resting ? amps * 0.09 : -amps * 0.09);
                Map<String, RideStore.Sample> values = new LinkedHashMap<>();
                values.put("battery_percent", new RideStore.Sample(Math.ceil(80 - i / 90.0), "", "", 0x70, mono));
                values.put("odometer_km", new RideStore.Sample(100 + i * 0.002, "", "", 0x92, mono));
                values.put("speed_kmh", new RideStore.Sample(resting ? 0 : Math.round(speed * 10) / 10.0, "", "", 0x92, mono));
                values.put("voltage_v", new RideStore.Sample(Math.round(volts * 100) / 100.0, "", "", 0x72, mono));
                values.put("current_a", new RideStore.Sample(Math.round(amps * 100) / 100.0, "", "", 0x72, mono));
                values.put("current_sign_state", new RideStore.Sample(254.0, "254 (raw)", "", 0x79, mono));
                store.sample(START + mono, mono, values);
            }
            store.stop(START + 450500L, 450500L, "");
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
            Double alt = s % 13 == 0 ? null : 12.5 + StrictMath.sin(s / 9.0) * 3;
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

    // ---- PhoneRideStoreTest's recordings ---------------------------------------------------------------------------

    /** PhoneRideStoreTest's gps(): its fixes, moved from 43.82 N 111.78 W to the open Pacific (0.5 N 150.25 W). */
    private static String gps(long mono, double lat, double accuracy, double speed, Double speedAccuracy, Double altitude, Double vertical) {
        return PhoneRideStore.row("GPS", 1700000000000L + mono, mono, lat - 43.32, -150.25, accuracy, speed, speedAccuracy, altitude, vertical);
    }

    /** The raw phone journals PhoneRideStoreTest writes through PhoneRideStore, in its order (the long one left out for size). */
    private static Map<String, String> phoneStoreTests() throws IOException {
        File dir = Files.createTempDirectory("volt-parity-phone-store-").toFile();
        Map<String, String> out = new LinkedHashMap<>();
        try {
            PhoneRideStore store = new PhoneRideStore(dir);
            StringBuilder b = new StringBuilder();
            store.start("hill", 1700000000000L, 1000);
            for (int i = 0; i <= 40; i++) {
                long mono = 1000 + i * 1000;
                double height = i * .25, p = 900 * StrictMath.pow(1 - height / 44330, 1 / 0.190294957);
                b.append(PhoneRideStore.row("PRESSURE", 1700000000000L + mono, mono, p));
                b.append(PhoneRideStore.row("TELEMETRY", 1700000000000L + mono, mono, 18, 1500, 90, mono, mono, mono));
                b.append(gps(mono, 43.82 + i * 5 / 111194.9266, 3, 5, .2, 1500 + height, 4.0));
            }
            b.append(PhoneRideStore.row("MOTION", 1700000041000L, 41000, 800, 3.4));
            store.appendBatch("hill", b.toString(), "");
            store.stop("hill", 1700000042000L, 42000);
            store.start("altitude-spike", 1700000000000L, 1000);
            b.setLength(0);
            for (int i = 0; i <= 30; i++) {
                double altitude = i >= 5 && i <= 25 ? 1500 + 76.2 * (1 - Math.abs(i - 15) / 10.0) : 1500;
                b.append(gps(1000 + i * 1000, 43.82 + i * 5 / 111194.9266, 3, 5, .2, altitude, 4d));
            }
            store.appendBatch("altitude-spike", b.toString(), "");
            store.start("pressure-spike", 1700000000000L, 1000);
            b.setLength(0);
            for (int i = 0; i <= 60; i++) {
                double altitude = i >= 5 && i <= 45 ? 76.2 * (1 - Math.abs(i - 25) / 20.0) : 0;
                double pressure = 900 * StrictMath.pow(1 - altitude / 44330, 1 / 0.190294957);
                b.append(PhoneRideStore.row("PRESSURE", 1700000000000L + i * 1000, 1000 + i * 1000, pressure));
                b.append(gps(1000 + i * 1000, 43.82 + i * 5 / 111194.9266, 3, 5, .2, 1500d, 4d));
            }
            store.appendBatch("pressure-spike", b.toString(), "");
            store.start("quality", 1700000000000L, 1000);
            store.appendBatch("quality", gps(1000, 43.82, 2, 0, .1, 1500.0, 25.0) + gps(2000, 43.82005, 2, 0, .1, 1550.0, 25.0)
                    + gps(3000, 43.8201, 90, 5, .1, 1600.0, 25.0) + gps(4000, 43.8202, 2, 5, .1, 1600.0, 25.0) + gps(20000, 43.83, 2, 5, .1, 1600.0, 25.0)
                    + gps(21000, 45.0, 2, 5, .1, 1600.0, 25.0) + gps(20000, 45.001, 2, 5, .1, 1600.0, 25.0), "");
            store.start("accel", 1700000000000L, 1000);
            b.setLength(0);
            for (int i = 0; i < 6; i++) {
                long mono = 1000 + i * 1000;
                b.append(PhoneRideStore.row("TELEMETRY", 1700000000000L + mono, mono, i * 3.6, 100, 90, mono, mono, mono));
                b.append(gps(mono, 43.82 + i * 4 / 111194.9266, 2, i, .1, null, null));
            }
            b.append(PhoneRideStore.row("TELEMETRY", 1700000007000L, 7000, 50, 200, 80, 1000, 1000, 1000));
            b.append(gps(7000, 43.82022, 2, 7, .1, null, null));
            store.appendBatch("accel", b.toString(), "");
            store.start("restart", 1700000000000L, 1000);
            store.appendBatch("restart", gps(1000, 43.82, 2, 5, .1, null, null) + PhoneRideStore.row("GAP", 1700000001500L, 1500)
                    + gps(2000, 43.83, 2, 5, .1, null, null), "");
            store.start("tail", 1700000000000L, 1000);
            store.appendBatch("tail", gps(1000, 43.82, 2, 5, .1, null, null) + "GPS,1700000002000,2000,0.51", "");
            out.put("an interrupted final row", read(store.rawCsv("tail")));
            store.start("tail", 1700000002000L, 2000);
            store.appendBatch("tail", gps(3000, 43.8201, 2, 5, .1, null, null), "");
            store.start("gps-height", 1700000000000L, 1000);
            store.appendBatch("gps-height", gps(1000, 43.82, 2, 5, .1, 1500.0, 2.0) + gps(2000, 43.8201, 2, 5, .1, 1501.0, 2.0), "");
            for (boolean barometer : new boolean[]{true, false}) {
                String id = barometer ? "tunnel-barometer" : "tunnel-gps";
                store.start(id, 1700000000000L, 1000);
                b.setLength(0);
                for (int i = 0; i <= 60; i++) {
                    long mono = 1000 + i * 1000;
                    double height = i * .1;
                    if (barometer) b.append(PhoneRideStore.row("PRESSURE", 1700000000000L + mono, mono, 900 * StrictMath.pow(1 - height / 44330, 1 / 0.190294957)));
                    if (i < 20 || i >= 35) b.append(gps(mono, 43.82 + i * 5 / 111194.9266, 3, 5, .2, 1500 + height, 2.0));
                }
                store.appendBatch(id, b.toString(), "");
            }
            store.start("uncertain-speed", 1700000000000L, 1000);
            store.appendBatch("uncertain-speed", gps(1000, 43.82, 2, 0, null, null, null) + gps(3000, 43.8201, 2, 5, .1, null, null), "");
            store.start("stale-speed", 1700000000000L, 1000);
            store.appendBatch("stale-speed", PhoneRideStore.row("TELEMETRY", 1700000001000L, 1000, 0, 100, 90, 1000, 1000, 1000)
                    + PhoneRideStore.row("TELEMETRY", 1700000020000L, 20000, 100, 100, 90, 3000, 3000, 3000), "");
            store.start("reboot", 1700000000000L, 100000);
            store.appendBatch("reboot", gps(100000, 43.82, 2, 5, .1, null, null) + PhoneRideStore.row("GAP", 1700000002000L, 1000)
                    + gps(1000, 43.8201, 2, 5, .1, null, null), "");
            for (String id : new String[] {"hill", "altitude-spike", "pressure-spike", "quality", "accel", "restart", "tail", "gps-height",
                    "tunnel-barometer", "tunnel-gps", "uncertain-speed", "stale-speed", "reboot"}) out.put(id, read(store.rawCsv(id)));
            // Placement: a new START row has an empty fourth column; older Volts wrote mounted or pocket.
            String header = "event,wall_ms,monotonic_ms,a,b,c,d,e,f,g,h,i,j\n";
            for (String[] item : new String[][] {{"old-mounted", ",mounted"}, {"old-pocket", ",pocket"}, {"old-missing", ""}, {"old-other", ",handlebar"}})
                out.put(item[0], header + "START,1700000000000,1000" + item[1] + "\n" + gps(2000, 43.82, 4, 5, .5, null, null));
            return out;
        } finally {
            remove(dir);
        }
    }

    // ---- The check on another machine ------------------------------------------------------------------------------

    /** A decimal Double.toString number (always with a point), anywhere in the file, strings included. */
    private static final java.util.regex.Pattern DECIMAL = java.util.regex.Pattern.compile("-?[0-9]+\\.[0-9]+(?:E-?[0-9]+)?");
    /** A file entry's hash and length (written after its text). */
    private static final java.util.regex.Pattern HASH = java.util.regex.Pattern.compile("\"sha256\":\"[0-9a-f]{64}\",\"length\":[0-9]+");

    /**
     * Whether the committed file still matches this JDK's output where the bytes differ. PhoneRideStore uses Math.sin,
     * cos, atan2 and pow, which differ in the last bits between JDKs and platforms (written on this Mac's arm64, checked
     * on CI's x64). So every decimal number, inside the files' text too (CSV, GPX and JSON split at their separators by
     * the pattern), may be within 1e-9 relative of the committed one; and only after such a number, the same file's
     * sha256 and length may differ. Everything else (text between numbers, integers, names, labels) is exact.
     */
    static boolean matches(byte[] committed, byte[] wanted) {
        String a = new String(committed, StandardCharsets.UTF_8), b = new String(wanted, StandardCharsets.UTF_8);
        java.util.regex.Matcher x = DECIMAL.matcher(a), y = DECIMAL.matcher(b);
        int ax = 0, by = 0, close = 0;
        boolean loose = false;
        while (true) {
            boolean fx = x.find(), fy = y.find();
            String sa = a.substring(ax, fx ? x.start() : a.length()), sb = b.substring(by, fy ? y.start() : b.length());
            if (loose) { sa = HASH.matcher(sa).replaceFirst("#"); sb = HASH.matcher(sb).replaceFirst("#"); }
            if (!sa.equals(sb)) { if (!quiet) System.err.println("ride-export-v1.json: differs at committed offset " + ax + ": " + clip(sa) + " / now " + clip(sb)); return false; }
            if (sa.contains("\"length\":") || sa.contains("#")) loose = false;
            if (fx != fy) return false;
            if (!fx) break;
            String nx = x.group(), ny = y.group();
            if (!nx.equals(ny)) {
                double u = Double.parseDouble(nx), v = Double.parseDouble(ny);
                if (!(Double.isFinite(u) && Double.isFinite(v) && Math.abs(u - v) <= 1e-9 * Math.max(Math.abs(u), Math.abs(v)))) {
                    if (!quiet) System.err.println("ride-export-v1.json: committed " + nx + ", now " + ny + " at offset " + x.start());
                    return false;
                }
                close++; loose = true;
            }
            ax = x.end(); by = y.end();
        }
        if (!quiet) System.out.println("ride-export-v1.json: " + close + " numbers differ from this JDK's in the last bits only (within 1e-9)");
        return true;
    }
    private static String clip(String s) { return s.length() > 160 ? s.substring(0, 160) + "..." : s; }

    /** The check's own proof, run before every --check: a last-bit change passes, a 1e-6 change and any other change fail. */
    static void selfTest() {
        quiet = true;
        try { selfTestCases(); } finally { quiet = false; }
    }
    /** Messages off while the self-test runs its failing cases on purpose. */
    private static boolean quiet;
    private static void selfTestCases() {
        String hash = "\"sha256\":\"" + new String(new char[64]).replace((char) 0, (char) 48) + "\",\"length\":24", other = "\"sha256\":\"" + new String(new char[64]).replace((char) 0, (char) 49) + "\",\"length\":23";
        String base = "{\"route_csv\":{\"why\":\"NONE\",\"text\":\"GPS,1700,0.5,9.722891778277909,2.5\\n\"," + hash + "},\"gpx\":{\"why\":\"NONE\"," + hash + "}}";
        String lastBit = base.replaceFirst("9\\.722891778277909", Double.toString(Math.nextUp(9.722891778277909))).replaceFirst(hash, other);
        check(matches(utf8(base), utf8(base)), "the same file");
        check(matches(utf8(base), utf8(lastBit)), "a number one ulp away, its hash and length following");
        check(!matches(utf8(base), utf8(base.replace("9.722891778277909", Double.toString(9.722891778277909 * (1 + 1e-6))))), "a 1e-6 change");
        check(!matches(utf8(base), utf8(base.replaceFirst(hash, other))), "a hash with no number moved before it");
        check(!matches(utf8(base), utf8(lastBit.replace("\"gpx\":{\"why\":\"NONE\"," + hash, "\"gpx\":{\"why\":\"NONE\"," + other))), "the next file's hash");
        check(!matches(utf8(base), utf8(base.replace("GPS,1700", "GPS,1701"))), "an integer");
        check(!matches(utf8(base), utf8(base.replace("NONE", "NO_PHONE"))), "a word");
    }
    private static byte[] utf8(String s) { return s.getBytes(StandardCharsets.UTF_8); }
    private static void check(boolean ok, String what) { if (!ok) throw new AssertionError("ParityExportRideExport.matches: " + what); }

    // ---- Automatic copies ----------------------------------------------------------------------------------------

    private static void auto(ParityExport.Json out) throws IOException {
        out.key("auto").open('{');
        String[] stored = {null, "", "a", "a,b", "b,a,b", ",a,,b,", "a b", "x".replace("x", new String(new char[81]).replace('\0', 'z')),
                "ok-1,BAD_ID,é,c", "1,2,3"};
        out.key("lists").open('[');
        for (String st : stored) {
            opt(out.open('['), st);
            out.open('['); for (String id : RideAutoExport.parse(st)) out.str(id); out.close(']');
            out.str(RideAutoExport.add(st, "new-1")).str(RideAutoExport.add(st, "a")).str(RideAutoExport.add(st, null)).str(RideAutoExport.add(st, "bad id"));
            out.str(RideAutoExport.remove(st, Arrays.asList("a", "zz"))).close(']');
        }
        out.close(']');
        StringBuilder many = new StringBuilder();
        for (int i = 0; i < RideAutoExport.MAX_PENDING; i++) { if (i > 0) many.append(','); many.append("r").append(i); }
        String full = RideAutoExport.add(many.toString(), "last");
        out.key("full").open('[').num(RideAutoExport.parse(full).size()).str(RideAutoExport.parse(full).get(0)).str(RideAutoExport.parse(full).get(RideAutoExport.MAX_PENDING - 1)).close(']');
        out.key("rows").open('[');
        for (boolean on : new boolean[]{false, true}) for (boolean folder : new boolean[]{false, true}) for (boolean granted : new boolean[]{false, true})
            for (RideAutoExport.Problem p : RideAutoExport.Problem.values())
                out.open('[').bool(on).bool(folder).bool(granted).str(p.name()).str(RideAutoExport.rowState(on, folder, granted, p).name()).close(']');
        out.close(']');
        out.key("notices").open('[');
        for (RideAutoExport.Problem b : RideAutoExport.Problem.values()) for (RideAutoExport.Problem a : RideAutoExport.Problem.values())
            for (RideAutoExport.Problem n : RideAutoExport.Problem.values()) for (boolean visible : new boolean[]{false, true})
                out.open('[').str(b.name()).str(a.name()).str(n.name()).bool(visible).bool(RideAutoExport.notifies(b, a, n, visible))
                        .str(RideAutoExport.notifiedAfter(b, a, n, visible).name()).close(']');
        out.close(']');
        out.key("problems").open('[');
        for (String st : new String[]{null, "", "folder", "save", "FOLDER", "other"}) opt(out.open('['), st).str(RideAutoExport.Problem.of(st).name()).close(']');
        out.close(']');
        out.key("labels").open('[');
        for (String id : new String[]{null, "", "primary", "primary:", "primary:Download/VoltRides", "primary:Download/VoltRides//", "1234-5678:Rides",
                "msd:42", "primary:" + new String(new char[121]).replace('\0', 'x'), "a:b:c"})
            opt(opt(out.open('['), id), RideAutoExport.folderLabel(id)).close(']');
        out.close(']');
        out.key("names").open('[');
        for (long start : new long[]{0, 1800000000000L}) for (String id : new String[]{"5eed0000-0000-4000-8000-000000000001", "abc"}) {
            String name = RideAutoExport.everythingName(id, start);
            out.open('[').str(id).num(start).str(name).str(RideAutoExport.temporaryName(name)).close(']');
        }
        out.close(']');
        out.key("normalize").open('[');
        String[] legacyLabels = {"absent", "TRUE", "FALSE", "string true"};
        Object[] legacyValues = {null, Boolean.TRUE, Boolean.FALSE, "true"};
        for (int li = 0; li < legacyValues.length; li++) for (Object on : new Object[]{null, Boolean.FALSE}) {
            Object legacy = legacyValues[li];
            Map<String, Object> settings = new LinkedHashMap<>();
            if (legacy != null) settings.put(RideAutoExport.LEGACY_ROUTE_CSV, legacy);
            if (on != null) settings.put(RideAutoExport.ON, on);
            boolean changed = RideAutoExport.normalize(settings);
            out.open('[').str(legacyLabels[li]).str(String.valueOf(on)).bool(changed).str(String.valueOf(settings.get(RideAutoExport.ON)))
                    .str(String.valueOf(settings.get(RideAutoExport.LEGACY_ROUTE_CSV))).close(']');
        }
        out.close(']');
        out.key("passes").open('[');
        for (Object[] pass : passes()) pass(out, pass);
        out.close(']');
        out.close('}');
    }

    /**
     * Scripted passes: {name, pending ids, the rides' files (id: content; "-" deleted, "!" the source fails), the folder's
     * files before (name: content), the folder's failures ("none" no folder, "open:<name>" unreachable when that file is
     * opened, "create:<name>" and "rename:<name>" failing writes)}.
     */
    private static Object[][] passes() {
        return new Object[][]{
            {"two rides, empty folder", "a,b", "a=alpha;b=beta", "", ""},
            {"the same bytes already there", "a", "a=alpha", "N(a)=alpha", ""},
            {"a different file of the name replaced", "a", "a=alpha", "N(a)=old", ""},
            {"a temporary left by an interrupted pass", "a", "a=alpha", "T(a)=part", ""},
            {"a deleted ride needs no folder", "a,b", "a=-;b=-", "", "none"},
            {"no folder stops at the first ride with a file", "a,b,c", "a=-;b=beta;c=gamma", "", "none"},
            {"the folder gone at the second ride", "a,b,c", "a=alpha;b=beta;c=gamma", "", "open:N(b)"},
            {"a write that fails keeps that ride and moves on", "a,b", "a=alpha;b=beta", "", "create:T(a)"},
            {"a rename that fails removes its temporary", "a,b", "a=alpha;b=beta", "", "rename:T(a)"},
            {"a source that fails keeps that ride", "a,b", "a=!;b=beta", "", ""},
            {"empty", "", "", "N(a)=alpha", ""},
        };
    }

    private static ParityExport.Json opt(ParityExport.Json out, String value) { return value == null ? out.nul() : out.str(value); }

    private static String autoName(String spec) {
        if (spec.startsWith("N(")) return RideAutoExport.everythingName(spec.substring(2, spec.length() - 1), 1800000000000L);
        if (spec.startsWith("T(")) return RideAutoExport.temporaryName(RideAutoExport.everythingName(spec.substring(2, spec.length() - 1), 1800000000000L));
        return spec;
    }

    private static void pass(ParityExport.Json out, Object[] pass) throws IOException {
        File dir = Files.createTempDirectory("volt-parity-auto-").toFile();
        try {
            Map<String, String> rides = new LinkedHashMap<>();
            for (String kv : ((String) pass[2]).split(";")) if (!kv.isEmpty()) rides.put(kv.substring(0, kv.indexOf('=')), kv.substring(kv.indexOf('=') + 1));
            final Map<String, byte[]> files = new TreeMap<>();
            for (String kv : ((String) pass[3]).split(";")) if (!kv.isEmpty()) files.put(autoName(kv.substring(0, kv.indexOf('='))), kv.substring(kv.indexOf('=') + 1).getBytes(StandardCharsets.UTF_8));
            String failure = (String) pass[4];
            String failAt = failure.contains(":") ? autoName(failure.substring(failure.indexOf(':') + 1)) : null;
            List<String> log = new ArrayList<>();
            RideAutoExport.Source source = id -> {
                String content = rides.get(id);
                if (content == null || content.equals("-")) return null;
                if (content.equals("!")) throw new IOException("unreadable");
                File staging = RideExportFiles.newStaging(dir, System.currentTimeMillis());
                File file = new File(staging, RideAutoExport.everythingName(id, 1800000000000L));
                Files.write(file.toPath(), content.getBytes(StandardCharsets.UTF_8));
                return new RideAutoExport.Output(file.getName(), file, staging);
            };
            RideAutoExport.Folder folder = failure.equals("none") ? null : new RideAutoExport.Folder() {
                public java.io.InputStream open(String name) throws IOException {
                    log.add("open " + name);
                    if (failure.startsWith("open:") && name.equals(failAt)) throw new RideAutoExport.Unavailable("gone");
                    byte[] b = files.get(name); return b == null ? null : new java.io.ByteArrayInputStream(b);
                }
                public void delete(String name) { log.add("delete " + name); files.remove(name); }
                public String create(String name, File data) throws IOException {
                    log.add("create " + name);
                    if (failure.startsWith("create:") && name.equals(failAt)) throw new IOException("full");
                    files.put(name, Files.readAllBytes(data.toPath())); return name;
                }
                public void rename(String from, String to) throws IOException {
                    log.add("rename " + from + " " + to);
                    if (failure.startsWith("rename:") && from.equals(failAt)) throw new IOException("refused");
                    files.put(to, files.remove(from));
                }
            };
            RideAutoExport.Result result = RideAutoExport.run(RideAutoExport.parse((String) pass[1]), source, folder);
            out.open('{').key("name").str((String) pass[0]).key("pending").str((String) pass[1]).key("rides").str((String) pass[2])
                    .key("before").str((String) pass[3]).key("failure").str(failure);
            out.key("finished").open('['); for (String id : result.finished) out.str(id); out.close(']');
            out.key("saved").open('['); for (String name : result.saved) out.str(name); out.close(']');
            out.key("problem").str(result.problem.name());
            out.key("log").open('['); for (String line : log) out.str(line); out.close(']');
            out.key("after").open('['); for (Map.Entry<String, byte[]> e : files.entrySet()) out.open('[').str(e.getKey()).str(new String(e.getValue(), StandardCharsets.UTF_8)).close(']'); out.close(']');
            String[] left = dir.list();
            out.key("stagingLeft").num(left == null ? 0 : left.length);
            out.close('}');
        } finally {
            remove(dir);
        }
    }
}
