package com.jjricks.volt;

import java.io.*;
import java.nio.charset.StandardCharsets;
import java.nio.file.*;
import java.util.*;

/**
 * Times each pass of a restore over a big synthetic backup (synthetic data only): the numbers in the 2.0.9 restore
 * progress PR. Not a test: run it by hand,
 *   java -cp <test classes> com.jjricks.volt.RestoreTimingProbe <empty folder> [rides] [journal MB]
 * (156 rides of about 3.65 MB, 300 phone files and 20 charges by default: the size of a real full backup). Each review
 * also prints its stage's size before, at most during (looked at every 50 ms) and after (#1042 r1 F03's port: a merge
 * review no longer needs the moved rides' size a second time).
 */
public final class RestoreTimingProbe {
    static final String A = BackupTestStore.A, C = "c0000000-0000-4000-8000-00000000000c";

    public static void main(String[] args) throws Exception {
        File root = new File(args[0]); if (root.exists() && Objects.requireNonNull(root.list()).length > 0) throw new IOException("Use an empty folder");
        int rides = args.length > 1 ? Integer.parseInt(args[1]) : 156; double mb = args.length > 2 ? Double.parseDouble(args[2]) : 3.65;
        long t = System.nanoTime();
        BackupTestStore source = BackupTestStore.rich(new File(root, "source"));
        long journalBytes = fill(source, rides, mb);
        File backup = new File(root, "big.voltbackup");
        try (OutputStream out = new BufferedOutputStream(new FileOutputStream(backup))) { BackupArchive.write(source, out, BackupTestStore.PASSWORD, BackupTestStore.all()); }
        print("setup: %d rides (%.0f MB of journals), %d files below files/, backup %.0f MB, built in %s", rides, journalBytes / 1e6,
                count(source.files()), backup.length() / 1e6, ms(t));
        AppDataArchive.deleteTree(source.files());

        // Replace everything on a fresh phone: the owner's case.
        BackupTestStore fresh = new BackupTestStore(new File(root, "fresh"));
        Timed staged = stage(fresh, backup);
        print("replace/stage: %s", staged);
        BackupArchive.Plan plan;
        try (Watch w = new Watch(fresh, "review", -1)) { t = System.nanoTime(); plan = BackupArchive.plan(fresh, staged.prepared, BackupTestStore.all(), true, Collections.<String, String>emptyMap()); }
        print("replace/review (plan): %s", ms(t));
        try (Watch w = new Watch(fresh, "apply", -1)) { t = System.nanoTime(); BackupTransaction.apply(fresh, plan); } print("replace/apply: %s", ms(t));
        check(fresh, rides);
        AppDataArchive.deleteTree(fresh.root);

        // Add to a phone that knows the same scooter under its own ID: every ride and charge is re-associated.
        BackupTestStore other = new BackupTestStore(new File(root, "other"));
        Map<String, Map<String, Object>> p = BackupTestStore.empty();
        p.get("profiles").put("items", "[" + BackupTestStore.profileItem(C, "Same scooter", "ABCDEF012345", "SERIAL-A") + "]"); p.get("profiles").put("active", C);
        other.write(p);
        staged = stage(other, backup);
        print("merge/stage: %s", staged);
        Map<String, String> chosen = new LinkedHashMap<>();
        for (BackupArchive.Destination d : BackupArchive.destinations(other, staged.prepared, BackupTestStore.all())) chosen.put(d.source, d.suggested != null ? d.suggested : BackupArchive.SKIP);
        print("merge/destinations: %s", chosen.values());
        try (Watch w = new Watch(other, "review", -1, staged.prepared.directory)) { t = System.nanoTime(); plan = BackupArchive.plan(other, staged.prepared, BackupTestStore.all(), false, chosen); }
        print("merge/review (plan): %s", ms(t));
        try (Watch w = new Watch(other, "apply", -1)) { t = System.nanoTime(); BackupTransaction.apply(other, plan); } print("merge/apply: %s", ms(t));
        print("merge: %d rides here after", Objects.requireNonNull(new File(other.files(), "rides").list()).length);

        // The same file again onto that phone: every ride is already here (each compared by digest).
        staged = stage(other, backup);
        try (Watch w = new Watch(other, "review", -1, staged.prepared.directory)) { t = System.nanoTime(); plan = BackupArchive.plan(other, staged.prepared, BackupTestStore.all(), false, chosen); }
        print("again/review (plan): %s; %s", ms(t), plan.lines);
        BackupArchive.discard(other, staged.prepared);
        // A first merge review on a phone that has none of these rides yet, then Replace everything chosen instead (what
        // Replace does with the rides the review wrote).
        BackupTestStore first = new BackupTestStore(new File(root, "first"));
        first.write(p);
        staged = stage(first, backup);
        try (Watch w = new Watch(first, "review", -1, staged.prepared.directory)) { t = System.nanoTime(); plan = BackupArchive.plan(first, staged.prepared, BackupTestStore.all(), false, chosen); }
        print("first/review (plan): %s", ms(t));
        try (Watch w = new Watch(first, "review", -1, staged.prepared.directory)) { t = System.nanoTime(); plan = BackupArchive.plan(first, staged.prepared, BackupTestStore.all(), true, Collections.<String, String>emptyMap()); }
        print("first/review, Replace everything after the merge review (plan): %s", ms(t));
        BackupArchive.discard(first, staged.prepared);
        AppDataArchive.deleteTree(first.root);
        AppDataArchive.deleteTree(other.root);

        // The passes inside stage, one at a time, on the backup's own files.
        BackupTestStore parts = new BackupTestStore(new File(root, "parts"));
        File plain = new File(root, "payload.zip");
        t = System.nanoTime(); try (InputStream in = new BufferedInputStream(new FileInputStream(backup), 65536); FileOutputStream out = new FileOutputStream(plain)) { AppDataArchive.decrypt(in, out, BackupTestStore.PASSWORD); out.getFD().sync(); }
        print("parts/decrypt to payload.zip (+1 fsync): %s, %.0f MB", ms(t), plain.length() / 1e6);
        staged = stage(parts, backup);
        File files = new File(staged.prepared.data, "files");
        List<File> all = new ArrayList<>(); for (String folder : new String[]{"rides", "phone-rides", "charge-recordings"}) all.addAll(Arrays.asList(Objects.requireNonNull(new File(files, folder).listFiles())));
        t = System.nanoTime(); long bytes = 0; byte[] buffer = new byte[65536];
        for (File f : all) try (InputStream in = new FileInputStream(f)) { for (int n; (n = in.read(buffer)) != -1; ) bytes += n; }
        print("parts/read every staged file once (raw bytes): %s, %.0f MB", ms(t), bytes / 1e6);
        t = System.nanoTime(); for (File f : all) if (!f.getParentFile().getName().equals("charge-recordings")) RideArchive.validateText(f, f.getParentFile().getName().equals("rides"), f.getName().endsWith("-motion.csv"));
        print("parts/validateText every ride file: %s", ms(t));
        t = System.nanoTime(); for (File f : all) if (f.getParentFile().getName().equals("rides")) RideStore.inspectJournal(f);
        print("parts/inspectJournal every journal: %s", ms(t));
        t = System.nanoTime(); for (File f : all) if (f.getParentFile().getName().equals("rides")) RideStore.inspectStaged(f);
        print("parts/inspectStaged every journal (no per-character lock): %s", ms(t));
        t = System.nanoTime(); for (File f : all) try (FileOutputStream out = new FileOutputStream(f, true)) { out.getFD().sync(); }
        print("parts/fsync every staged file (%d): %s", all.size(), ms(t));
        t = System.nanoTime(); for (File f : all) if (f.getParentFile().getName().equals("rides")) RideStore.reassignJournal(f, C);
        print("parts/reassignJournal every journal: %s", ms(t));
        t = System.nanoTime(); for (File f : all) RideArchive.digest(f);
        print("parts/digest every file: %s", ms(t));
        BackupArchive.discard(parts, staged.prepared);
        AppDataArchive.deleteTree(root);
    }

    static final class Timed {
        final BackupArchive.Prepared prepared; final long nanos;
        Timed(BackupArchive.Prepared prepared, long nanos) { this.prepared = prepared; this.nanos = nanos; }
        @Override public String toString() { return String.format(Locale.ROOT, "%.0f ms", nanos / 1e6); }
    }
    static Timed stage(BackupTestStore store, File backup) throws IOException {
        long t = System.nanoTime();
        try (InputStream in = new FileInputStream(backup); Watch watch = new Watch(store, "stage", backup.length())) { BackupArchive.Prepared prepared = BackupArchive.stage(store, in, BackupTestStore.PASSWORD); return new Timed(prepared, System.nanoTime() - t); }
    }
    static final String[] NAMES = {"idle", "unpacking", "rides", "charges", "history", "matching", "safety copy", "saving"};
    /**
     * Watches a store's progress every 10 ms while one wait runs: prints each step's time, and the longest stretch the bar
     * held one value (the screen's "never stuck" rule) when that is over 250 ms.
     */
    static final class Watch implements AutoCloseable {
        final Thread thread; volatile boolean done; final String label; final BackupTestStore store;
        final File stage; final long before; volatile long most;
        Watch(BackupTestStore store, String label, long size) { this(store, label, size, null); }
        /** With `stage`: that folder's size (every file below it) before, at most during (every 50 ms) and after. */
        Watch(BackupTestStore store, String label, long size, File stage) {
            this.store = store; this.label = label; this.stage = stage; before = stage == null ? 0 : bytes(stage); most = before;
            RestoreProgress progress = new RestoreProgress(); progress.source(size); store.progress = progress;
            thread = new Thread(() -> {
                long start = System.nanoTime(), stepStart = start, held = start, longest = 0; int serial = -1, step = 0, looks = 0; double fraction = -1; StringBuilder out = new StringBuilder();
                while (!done) {
                    RestoreProgress.Now now = progress.now(); long at = System.nanoTime();
                    if (now.serial != serial) {
                        if (serial >= 0) out.append(String.format(Locale.ROOT, " %s %.0f ms;", NAMES[step], (at - stepStart) / 1e6));
                        serial = now.serial; step = now.step; stepStart = at;
                    }
                    if (now.fraction != fraction) { longest = Math.max(longest, at - held); held = at; fraction = now.fraction; }
                    if (stage != null && ++looks % 5 == 0) most = Math.max(most, bytes(stage));
                    try { Thread.sleep(10); } catch (InterruptedException e) { break; }
                }
                long end = System.nanoTime(); longest = Math.max(longest, end - held);
                out.append(String.format(Locale.ROOT, " %s %.0f ms", NAMES[step], (end - stepStart) / 1e6));
                System.out.println("  " + label + " steps:" + out + String.format(Locale.ROOT, " | bar held one value at most %.0f ms, ended at %.3f", longest / 1e6, progress.now().fraction));
            });
            thread.setDaemon(true); thread.start();
        }
        @Override public void close() {
            done = true; try { thread.join(); } catch (InterruptedException e) { Thread.currentThread().interrupt(); } store.progress = RestoreProgress.NONE;
            if (stage != null) {
                long after = bytes(stage); most = Math.max(most, after);
                System.out.println(String.format(Locale.ROOT, "  stage: %.1f MB before, %.1f MB at most during, %.1f MB after (%s%.1f MB)", before / 1e6, most / 1e6, after / 1e6, after >= before ? "+" : "", (after - before) / 1e6));
            }
        }
        /** Every file's bytes below a folder (0 once it's gone). */
        static long bytes(File folder) { long n = 0; File[] list = folder.listFiles(); if (list != null) for (File f : list) n += f.isDirectory() ? bytes(f) : f.length(); return n; }
    }
    static void check(BackupTestStore store, int rides) throws IOException {
        int here = Objects.requireNonNull(new File(store.files(), "rides").list()).length;
        if (here != rides + 3) throw new AssertionError("expected " + (rides + 3) + " rides, found " + here);
    }
    static int count(File folder) { int n = 0; File[] list = folder.listFiles(); if (list != null) for (File f : list) n += f.isDirectory() ? count(f) : 1; return n; }
    static String ms(long start) { return String.format(Locale.ROOT, "%.0f ms", (System.nanoTime() - start) / 1e6); }
    static void print(String format, Object... args) { System.out.println(String.format(Locale.ROOT, format, args)); }

    /** Big synthetic rides on scooter A (a phone and a motion file for all but 6), and 20 charges. Returns journal bytes. */
    static long fill(BackupTestStore store, int rides, double mb) throws IOException {
        long total = 0; Random random = new Random(209);
        int frames = (int) Math.max(1, mb * 1e6 / 9000);
        for (int i = 0; i < rides; i++) {
            String id = UUID.nameUUIDFromBytes(("probe-ride-" + i).getBytes(StandardCharsets.UTF_8)).toString();
            long wall = 1770000000000L + i * 86400000L, mono = 100000L + i;
            File journal = new File(store.files(), "rides/" + id + ".csv"); journal.getParentFile().mkdirs();
            try (Writer out = new BufferedWriter(new OutputStreamWriter(new FileOutputStream(journal), StandardCharsets.UTF_8), 1 << 16)) {
                out.write("schema_version,event,recorded_utc,wall_ms,monotonic_ms,frame,key,numeric,text,unit,source_command,sensor_updated_monotonic_ms,sensor_age_ms,current_direction,details\n");
                // Every row as Volt writes it (RideStore.csvRow quotes only a field holding a comma, a quote or a line break):
                // a merge review then keeps no copy of these journals, as of the owner's (#1042 r1 F03).
                out.write("1,START,2026-02-02T12:00:00.000Z," + wall + "," + mono + ",," + A + ",,Probe ride " + i + ",,,,,POSITIVE_IS_DRAW,time_zone=GMT\n");
                for (int f = 1; f <= frames; f++) {
                    long w = wall + f * 1000L, m = mono + f * 1000L; String head = ",2026-02-02T12:00:00.000Z," + w + "," + m + "," + f + ",";
                    out.write("1,BEGIN" + head + ",90,,,,,,,\n");
                    for (int k = 0; k < 90; k++) {
                        double value = random.nextInt(100000) / 100.0;
                        out.write("1,SENSOR" + head + "metric_" + k + "," + value + "," + value + " u,,114," + (m - 500) + ",500,,\n");
                    }
                    out.write("1,COMMIT" + head + ",90,,,,,,,\n");
                }
                out.write("1,STOP,2026-02-02T12:30:00.000Z," + (wall + frames * 1000L + 1000) + "," + (mono + frames * 1000L + 1000) + ",,,,,,,,,,\n");
            }
            total += journal.length();
            if (i < rides - 6) {
                File phone = new File(store.files(), "phone-rides/" + id + "-phone.csv"), motion = new File(store.files(), "phone-rides/" + id + "-motion.csv"); phone.getParentFile().mkdirs();
                try (Writer out = new BufferedWriter(new OutputStreamWriter(new FileOutputStream(phone), StandardCharsets.UTF_8), 1 << 16)) {
                    out.write("event,wall_ms,monotonic_ms,a,b,c,d,e,f,g,h,i,j\nSTART," + wall + "," + mono + ",pocket\n");
                    for (int r = 0; r < 2500; r++) out.write("GPS," + (wall + r * 700L) + "," + (mono + r * 700L) + ",40." + random.nextInt(99999) + ",-111." + random.nextInt(99999) + ",3.5,4,5,6,7\n");
                    out.write("STOP," + (wall + 1800000) + "," + (mono + 1800000) + "\n");
                }
                try (Writer out = new BufferedWriter(new OutputStreamWriter(new FileOutputStream(motion), StandardCharsets.UTF_8), 1 << 16)) {
                    out.write("monotonic_ms,raw_x_mps2,raw_y_mps2,raw_z_mps2,linear_x_mps2,linear_y_mps2,linear_z_mps2,earth_east_mps2,earth_north_mps2,earth_up_mps2,rotation_x,rotation_y,rotation_z,rotation_w,accuracy\n");
                    for (int r = 0; r < 4000; r++) out.write((mono + r * 50L) + ",0.1" + random.nextInt(99) + ",0.2,9.8,0.01,0.02,0.03,0.1,0.2,9.7,0.1,0.2,0.3,0.9,3\n");
                }
            }
        }
        for (int i = 0; i < 20; i++) store.charge(A, 1771000000000L + i * 86400000L, false);
        return total;
    }
}
