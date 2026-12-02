package com.jjricks.volt;

import java.io.File;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.util.LinkedHashMap;
import java.util.Map;

/**
 * Synthetic folders for the replay kit (tools/ios/replay-compare.sh): charge recordings and ride journals written by
 * Volt's own stores from the parity exporters' fixture builders, plus damaged and unfinished copies. No real data.
 *
 * Usage: RealDataFixtures <charges-folder> <rides-folder> [<backups-folder>]
 *
 * The backups folder holds backup files Volt's Java writes (BackupTestStore's rich data, password BackupTestStore.PASSWORD):
 * complete and partial category backups, the older full backup, a .voltrides file, a layout and an owner file, and
 * refused copies (a wrong password, cut short, a flipped bit, trailing bytes, a damaged ride file, not Volt's).
 */
public final class RealDataFixtures {
    private RealDataFixtures() {}

    static final long WALL = ParityExportChargeRecorder.WALL, MONO = ParityExportChargeRecorder.MONO;
    static final String PROFILE = ParityExportChargeRecorder.PROFILE;

    public static void main(String[] args) throws Exception {
        if (args.length != 2 && args.length != 3) { System.err.println("usage: RealDataFixtures <charges-folder> <rides-folder> [<backups-folder>]"); System.exit(2); }
        charges(new File(args[0]));
        rides(new File(args[1]));
        if (args.length == 3) backups(new File(args[2]));
    }

    // ---------------------------------------------------------------------------------------------- charges

    private static int serial;
    /** A fixed id: manual ("4") or an automatic mark (ParityExportChargeRecorder.libraries' scheme). */
    private static String id(String mark) {
        serial++;
        return String.format("%08x-0000-%s000-%s%s00-000000000000", serial, mark.substring(0, 1),
                mark.length() > 1 ? mark.substring(1, 2) : "8", mark.length() > 2 ? mark.substring(2, 3) : "0");
    }

    /** The one journal a run wrote, as text. */
    private static String journal(ParityExportChargeRecorder.Run run) throws IOException {
        run.flush();
        File[] files = run.dir.listFiles();
        if (files == null || files.length != 1) throw new IOException("Expected one journal");
        String text = new String(Files.readAllBytes(files[0].toPath()), StandardCharsets.UTF_8);
        for (File f : files) f.delete();
        run.dir.delete();
        return text;
    }

    static void charges(File dir) throws Exception {
        if (!dir.isDirectory() && !dir.mkdirs()) throw new IOException("Cannot make " + dir);
        ParityExport.Json out = new ParityExport.Json();
        ChargeSessionStore.Charger STOCK = ChargeSessionStore.Charger.STOCK, FAST = ChargeSessionStore.Charger.HIGH_SPEED;
        Map<String, String> files = new LinkedHashMap<String, String>();
        // Whole stock charges, 45% (and 60%) to 100%, as the parity exporter's first runs.
        for (int k = 0; k < 3; k++) {
            ParityExportChargeRecorder.Run run = new ParityExportChargeRecorder.Run(out, "stock " + k, true);
            run.start(PROFILE, STOCK, WALL + k * 86_400_000L, MONO);
            final int kk = k;
            ParityExportChargeRecorder.charge(run, 0, k == 2 ? 60 : 45, 100, 5000, 1.98 + k * .01, p -> p < 85 ? 1.6 + kk * .05 : 1.6 + (p - 85) * .32,
                    p -> 23d + (p % 5) * .25, true);
            run.stop(ChargeSessionStore.Stop.COMPLETE);
            files.put(id(k == 1 ? "a01" : "4") + ".csv", journal(run));
        }
        // A high-speed charge with a hot stretch and the scooter's own jump.
        {
            ParityExportChargeRecorder.Run run = new ParityExportChargeRecorder.Run(out, "fast", false);
            run.start(PROFILE, FAST, WALL + 5 * 86_400_000L, MONO);
            ParityExportChargeRecorder.charge(run, 0, 37, 100, 5000, 6.5, 95, p -> p < 40 ? .55 : p < 84 ? 1.8 : p < 95 ? 20000 / 60000d : 1.6 + (p - 95) * .5,
                    p -> p >= 55 && p < 62 ? 39.5 : 30d, true);
            run.stop(ChargeSessionStore.Stop.COMPLETE);
            files.put(id("b12") + ".csv", journal(run));
        }
        // A stopped one with a gap and a schedule pause.
        String partial;
        {
            ParityExportChargeRecorder.Run run = new ParityExportChargeRecorder.Run(out, "partial", false);
            run.start(PROFILE, STOCK, WALL + 6 * 86_400_000L, MONO);
            long end = ParityExportChargeRecorder.charge(run, 0, 30, 50, 5000, 1.9, p -> 1.7, p -> null, false);
            run.markGap();
            run.pause(WALL + end + 10_000, MONO + end + 10_000);
            run.resume(WALL + end + 600_000, MONO + end + 600_000);
            ParityExportChargeRecorder.charge(run, end + 610_000, 50, 70, 5000, 1.9, p -> 1.7, p -> 24.5, false);
            run.stop(ChargeSessionStore.Stop.STOPPED);
            partial = journal(run);
            files.put(id("4") + ".csv", partial);
        }
        String whole = files.values().iterator().next();
        // Damaged and unfinished: cut mid-line, no end line (a running journal, and the same saved as .csv), bad bytes,
        // empty, and not a journal at all.
        files.put(id("4") + ".csv", whole.substring(0, whole.length() * 2 / 3));
        files.put(id("4") + ".active", whole.substring(0, whole.indexOf("end,")));
        files.put(id("c03") + ".active", partial.substring(0, partial.indexOf("\ns,", partial.length() / 2) + 1));
        files.put(id("4") + ".csv", whole.substring(0, whole.indexOf("end,")));
        files.put(id("4") + ".csv", whole.replace(",23.25,", ",9999,"));
        files.put(id("4") + ".csv", "");
        files.put(id("4") + ".csv", "not a journal\n");
        files.put("notes.txt", "an unrelated file\n");
        long time = WALL;
        for (Map.Entry<String, String> e : files.entrySet()) {
            File target = new File(dir, e.getKey());
            Files.write(target.toPath(), e.getValue().getBytes(StandardCharsets.UTF_8));
            target.setLastModified(time += 60_000);
        }
        // A compressed recording, as maintain() leaves an older one: the gzip file with its facts header.
        {
            String name = id("4") + ".csv";
            File plain = new File(dir, name);
            Files.write(plain.toPath(), partial.replace(",STOPPED", ",COMPLETE").getBytes(StandardCharsets.UTF_8));
            byte[] text = Files.readAllBytes(plain.toPath());
            ChargeSessionStore.writeCompressed(plain, text, (String) facts(text));
            plain.setLastModified(time + 60_000);
            if (!ChargeSessionStore.compressed(plain)) throw new AssertionError("not compressed");
        }
    }

    private static Object facts(byte[] plain) throws Exception {
        Class<?> session = null, facts = null;
        for (Class<?> c : ChargeSessionStore.class.getDeclaredClasses()) {
            if (c.getSimpleName().equals("Session")) session = c;
            if (c.getSimpleName().equals("Facts")) facts = c;
        }
        java.lang.reflect.Method parse = ChargeSessionStore.class.getDeclaredMethod("parse", byte[].class);
        parse.setAccessible(true);
        java.lang.reflect.Method of = facts.getDeclaredMethod("of", session), line = facts.getDeclaredMethod("line");
        of.setAccessible(true);
        line.setAccessible(true);
        return line.invoke(of.invoke(null, parse.invoke(null, (Object) plain)));
    }

    // ---------------------------------------------------------------------------------------------- rides

    private static Map<String, RideStore.Sample> frame(double kmh, double odometer, double volts, double amps, double battery, long mono) {
        Map<String, RideStore.Sample> v = new LinkedHashMap<String, RideStore.Sample>();
        v.put("speed_kmh", new RideStore.Sample(kmh, mono));
        v.put("odometer_km", new RideStore.Sample(odometer, mono));
        v.put("voltage_v", new RideStore.Sample(volts, "", "", 0x72, mono));
        v.put("current_a", new RideStore.Sample(amps, "", "", 0x72, mono));
        v.put("battery_percent", new RideStore.Sample(battery, mono));
        v.put("battery_temperature_c", new RideStore.Sample(24.0, mono));
        return v;
    }

    /** A ride of `seconds` at about `kmh`, one frame a second, with an optional Bluetooth gap; null stop leaves it running. */
    private static String ride(RideStore store, long wall, double kmh, int seconds, boolean gap, String stop) throws Exception {
        long mono = MONO;
        String id = store.start("scooter-synthetic-1", "Synthetic ride", wall, mono);
        double odometer = 100.0;
        for (int s = 0; s < seconds; s++) {
            long t = mono + s * 1000L;
            if (gap && s == seconds / 2) { store.markGap(wall + s * 1000L, t, "synthetic"); continue; }
            double speed = s < 3 ? s * kmh / 3 : kmh + (s % 7) * .5;
            odometer += speed / 3600;
            store.sample(wall + s * 1000L, t, frame(speed, Math.round(odometer * 10) / 10d, 50 - s * .002, 6 + (s % 5), 80 - s * .01, t));
        }
        if (stop != null) store.stop(wall + seconds * 1000L, mono + seconds * 1000L, stop, false);
        return id;
    }

    static void rides(File dir) throws Exception {
        if (!dir.isDirectory() && !dir.mkdirs()) throw new IOException("Cannot make " + dir);
        RideStore store = new RideStore(dir);
        // A ride a process death interrupted: the next store resumes it with a RECOVER row, then it stops.
        ride(store, WALL - 3_600_000, 16, 90, false, null);
        store = new RideStore(dir);
        store.stop(WALL - 3_600_000 + 120_000, MONO + 120_000, "", false);
        // A two-hour ride (a journal of several MB) for the Swift side's time and memory.
        ride(store, WALL - 14_400_000, 20, 7200, true, "");
        ride(store, WALL, 18, 600, false, "");
        ride(store, WALL + 3_600_000, 22, 900, true, RideStore.STOP_AUTO_NO_MOTION);
        ride(store, WALL + 7_200_000, 15, 12, false, "");
        String running = ride(store, WALL + 10_800_000, 20, 120, false, null);
        store.setNotes("A synthetic note");
        // A damaged copy (cut mid-row), an empty journal and a file that isn't one.
        File full = new File(dir, running + ".csv");
        String text = new String(Files.readAllBytes(full.toPath()), StandardCharsets.UTF_8);
        Files.write(new File(dir, "00000000-0000-4000-8000-0000000000aa.csv").toPath(), text.substring(0, text.length() / 2 + 7).getBytes(StandardCharsets.UTF_8));
        Files.write(new File(dir, "00000000-0000-4000-8000-0000000000ab.csv").toPath(), new byte[0]);
        Files.write(new File(dir, "notes.txt").toPath(), "an unrelated file\n".getBytes(StandardCharsets.UTF_8));
    }

    // ---------------------------------------------------------------------------------------------- backups

    static void backups(File folder) throws Exception {
        folder.mkdirs();
        File root = Files.createTempDirectory("volt-backup-fixtures").toFile();
        try {
            BackupTestStore store = BackupTestStore.rich(new File(root, "rich"));
            byte[] complete = store.export(BackupTestStore.all());
            write(folder, "complete.voltbackup", complete);
            write(folder, "rides-and-settings.voltbackup", store.export(java.util.Arrays.asList(BackupRegistry.RIDES, BackupRegistry.PREFERENCES)));
            write(folder, "scooters.voltbackup", store.export(java.util.Collections.singleton(BackupRegistry.SCOOTERS)));
            write(folder, "history-charges.voltbackup", store.export(java.util.Arrays.asList(BackupRegistry.HISTORY, BackupRegistry.CHARGES)));
            java.io.ByteArrayOutputStream v1 = new java.io.ByteArrayOutputStream();
            AppDataArchive.write(store, v1, BackupTestStore.PASSWORD);
            write(folder, "full-v1.voltbackup", v1.toByteArray());
            java.io.ByteArrayOutputStream rides = new java.io.ByteArrayOutputStream();
            Map<String, String> names = new LinkedHashMap<>();
            names.put(BackupTestStore.A, "Fold UT5"); names.put(BackupTestStore.B, "Spare");
            RideArchive.write(new RideArchive.Storage() {
                public File files() { return store.files(); }
                public File work() { return new File(root, "ride-work"); }
            }, rides, names);
            write(folder, "rides.voltrides", rides.toByteArray());
            write(folder, "layout.json", ("\ufeff {\"format\":\"volt-dashboard-layouts\",\"version\":1,\"columns\":3,\"widgets\":[{\"id\":\"speed\"},{\"id\":\"battery\",\"w\":2.5}],"
                    + "\"slots\":[[{\"id\":\"power\"}],null,[]]}").getBytes(StandardCharsets.UTF_8));
            write(folder, "owner.json", ("{\"format\":\"navee-offline-owner-v1\",\"owner_identity\":\"0a1b2c3d4e5f\",\"role\":1,\"name\":\" Synthetic \","
                    + "\"scooter_address\":\"02:00:00:00:00:0a\",\"scooter_serial\":\"SYNTH-1\",\"model_name\":\"UT5 MAX\",\"note\":\"made up\"}").getBytes(StandardCharsets.UTF_8));
            // Refused copies: each must fail the same way on both sides.
            BackupTestStore other = new BackupTestStore(new File(root, "other"));
            other.put("app_settings", "theme", "light");
            java.io.ByteArrayOutputStream wrong = new java.io.ByteArrayOutputStream();
            BackupArchive.write(other, wrong, "another password entirely".toCharArray(), java.util.Collections.singleton(BackupRegistry.PREFERENCES));
            write(folder, "wrong-password.voltbackup", wrong.toByteArray());
            write(folder, "cut-short.voltbackup", java.util.Arrays.copyOf(complete, complete.length / 2));
            write(folder, "cut-at-terminal.voltbackup", java.util.Arrays.copyOf(complete, complete.length - 3));
            byte[] flipped = complete.clone(); flipped[200] ^= 0x10;
            write(folder, "flipped-bit.voltbackup", flipped);
            byte[] trailing = java.util.Arrays.copyOf(complete, complete.length + 1);
            write(folder, "trailing-byte.voltbackup", trailing);
            byte[] badRides = rides.toByteArray().clone(); badRides[badRides.length / 2] ^= 0x01;
            write(folder, "damaged.voltrides", badRides);
            write(folder, "notes.txt", "not a backup\n".getBytes(StandardCharsets.UTF_8));
            write(folder, "layout-wrong.json", "{\"format\":\"something else\"}".getBytes(StandardCharsets.UTF_8));
        } finally { BackupTestStore.delete(root); }
    }
    private static void write(File folder, String name, byte[] bytes) throws IOException { Files.write(new File(folder, name).toPath(), bytes); }
}
