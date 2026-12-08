package com.jjricks.volt;

import java.io.*;
import java.nio.file.*;
import java.util.*;

/**
 * A backup counts as saved only once its saved file is checked (BackupSaveCheck, 2.0.8): a truncated file, flipped
 * bytes in a record, a missing terminal record, the wrong password, or a provider that can't open the file again
 * each record no KeyBackups evidence, and the check never changes live data or leaves staging behind.
 *
 * VOLT_BACKUP_CHECK_TIMING=<rides> also times the check on a big synthesized backup (not part of tests/run.sh).
 */
public final class BackupSaveCheckTest {
    private static int checks;
    private static void check(boolean condition, String message) { checks++; if (!condition) throw new AssertionError(message); }
    private interface Action { void run() throws Exception; }
    private static void rejects(Action action, String message) throws Exception { checks++; try { action.run(); throw new AssertionError(message); } catch (IOException expected) { } }

    public static void main(String[] args) throws Exception {
        File root = Files.createTempDirectory("volt-backup-check-").toFile();
        try {
            BackupTestStore phone = BackupTestStore.rich(new File(root, "phone"));
            Map<String, Map<String, Object>> prefs = phone.preferences(); Map<String, String> files = phone.fileHashes();
            Set<String> all = BackupTestStore.all();
            Map<String, String> keys = KeyBackups.held(BackupArchive.profiles(prefs));
            check(!keys.isEmpty(), "the fixture phone holds an owner key to record");
            File written = new File(root, "written.voltbackup"); Files.write(written.toPath(), phone.export(all));
            byte[] bytes = Files.readAllBytes(written.toPath());

            BackupSaveCheck.Checked checked = BackupSaveCheck.written(phone, written, BackupTestStore.PASSWORD, all, keys);
            check(checked.length == bytes.length && checked.keys.equals(keys), "the checked copy keeps its length and keys");
            untouched(phone, prefs, files, "a passing check");
            check(BackupSaveCheck.matches(saved(bytes), checked, null), "an intact saved file matches");
            check(BackupSaveCheck.evidence(checked, true).equals(keys), "an intact saved file records its owner keys");

            // Saved copies a provider got wrong: each records nothing.
            int terminal = 4 + 16; // a zero length and its tag
            Map<String, byte[]> damaged = new LinkedHashMap<>();
            damaged.put("truncated by one byte", Arrays.copyOf(bytes, bytes.length - 1));
            damaged.put("truncated to half", Arrays.copyOf(bytes, bytes.length / 2));
            damaged.put("header only", Arrays.copyOf(bytes, 32));
            damaged.put("empty", new byte[0]);
            damaged.put("missing terminal record", Arrays.copyOf(bytes, bytes.length - terminal));
            damaged.put("flipped byte in a record", flip(bytes, bytes.length / 2));
            damaged.put("flipped byte in the terminal record", flip(bytes, bytes.length - 3));
            damaged.put("flipped byte in the header", flip(bytes, 9));
            damaged.put("trailing bytes", Arrays.copyOf(bytes, bytes.length + 7));
            for (Map.Entry<String, byte[]> copy : damaged.entrySet()) {
                boolean matched = BackupSaveCheck.matches(saved(copy.getValue()), checked, null);
                check(!matched, "saved file " + copy.getKey() + " doesn't match");
                check(BackupSaveCheck.evidence(checked, matched).isEmpty(), "saved file " + copy.getKey() + " records nothing");
                // The restore's own check refuses the same file: the byte comparison is no looser than staging it.
                File bad = new File(root, "bad.voltbackup"); Files.write(bad.toPath(), copy.getValue());
                rejects(() -> BackupSaveCheck.written(phone, bad, BackupTestStore.PASSWORD, all, keys), "staging refuses a copy " + copy.getKey());
                untouched(phone, prefs, files, copy.getKey());
            }

            // A provider that can't open the file again, or fails part way: nothing recorded.
            Map<String, BackupSaveCheck.Source> refusing = new LinkedHashMap<>();
            refusing.put("returns no stream", () -> null);
            refusing.put("throws FileNotFoundException", () -> { throw new FileNotFoundException("gone"); });
            refusing.put("throws SecurityException", () -> { throw new SecurityException("no read grant"); });
            refusing.put("throws a runtime failure", () -> { throw new IllegalStateException("provider crashed"); });
            refusing.put("fails part way", () -> new FilterInputStream(new ByteArrayInputStream(bytes)) {
                int read; @Override public int read(byte[] b, int off, int len) throws IOException { if (read > bytes.length / 3) throw new IOException("network"); int n = super.read(b, off, Math.min(len, 4096)); read += Math.max(n, 0); return n; } });
            refusing.put("fails on close", () -> new ByteArrayInputStream(bytes) { @Override public void close() throws IOException { throw new IOException("close"); } });
            for (Map.Entry<String, BackupSaveCheck.Source> provider : refusing.entrySet()) {
                boolean matched = BackupSaveCheck.matches(provider.getValue(), checked, null);
                check(!matched && BackupSaveCheck.evidence(checked, matched).isEmpty(), "a provider that " + provider.getKey() + " records nothing");
            }
            check(!BackupSaveCheck.matches(null, checked, null), "no saved file to read records nothing");
            check(!BackupSaveCheck.matches(saved(bytes), null, null) && BackupSaveCheck.evidence(null, true).isEmpty(), "no checked copy records nothing");
            check(!BackupSaveCheck.matches(saved(bytes), checked, () -> true), "a cancelled read-back records nothing");

            // The written copy itself: the wrong password, or a copy that isn't what was written, fails before the picker.
            rejects(() -> BackupSaveCheck.written(phone, written, "a different password".toCharArray(), all, keys), "the wrong password fails the check");
            Map<String, String> extra = new LinkedHashMap<>(keys); extra.put(KeyBackups.key("d0000000-0000-4000-8000-00000000000d"), "a000000000000000");
            rejects(() -> BackupSaveCheck.written(phone, written, BackupTestStore.PASSWORD, all, extra), "a key the backup doesn't hold fails the check");
            Map<String, String> changed = new LinkedHashMap<>(); for (String k : keys.keySet()) changed.put(k, "a000000000000000");
            rejects(() -> BackupSaveCheck.written(phone, written, BackupTestStore.PASSWORD, all, changed), "a changed key fails the check");
            rejects(() -> BackupSaveCheck.written(phone, written, BackupTestStore.PASSWORD, Collections.singleton(BackupRegistry.SCOOTERS), keys), "other categories than written fail the check");
            untouched(phone, prefs, files, "refused checks");

            // A backup without Scooters & setup keys records no key, and must hold none.
            Set<String> rides = Collections.singleton(BackupRegistry.RIDES);
            File ridesOnly = new File(root, "rides.voltbackup"); Files.write(ridesOnly.toPath(), phone.export(rides));
            BackupSaveCheck.Checked ridesChecked = BackupSaveCheck.written(phone, ridesOnly, BackupTestStore.PASSWORD, rides, Collections.<String, String>emptyMap());
            check(ridesChecked.keys.isEmpty() && BackupSaveCheck.matches(saved(Files.readAllBytes(ridesOnly.toPath())), ridesChecked, null), "a rides-only backup checks and records no key");
            rejects(() -> BackupSaveCheck.written(phone, ridesOnly, BackupTestStore.PASSWORD, rides, keys), "a rides-only backup can't claim owner keys");
            // Scooters only, partial: the keys still check.
            Set<String> scooters = Collections.singleton(BackupRegistry.SCOOTERS);
            File scootersOnly = new File(root, "scooters.voltbackup"); Files.write(scootersOnly.toPath(), phone.export(scooters));
            check(BackupSaveCheck.written(phone, scootersOnly, BackupTestStore.PASSWORD, scooters, keys).keys.equals(keys), "a scooters-only backup records its keys");
            untouched(phone, prefs, files, "partial checks");

            // The checked copy itself changed or gone (the cache cleared under it): nothing to compare with, nothing recorded.
            Files.write(written.toPath(), flip(bytes, 40));
            check(!BackupSaveCheck.matches(saved(bytes), checked, null), "a changed checked copy records nothing");
            check(written.delete() && !BackupSaveCheck.matches(saved(bytes), checked, null), "a missing checked copy records nothing");

            String timing = System.getenv("VOLT_BACKUP_CHECK_TIMING");
            if (timing != null && !timing.isEmpty()) timed(new File(root, "big"), Integer.parseInt(timing));
            System.out.println("BackupSaveCheckTest: " + checks + " checks passed (truncated, flipped, missing terminal, trailing, wrong password, refusing providers, cancel)");
        } finally { AppDataArchive.deleteTree(root); }
    }

    private static BackupSaveCheck.Source saved(byte[] bytes) { return () -> new ByteArrayInputStream(bytes); }
    private static byte[] flip(byte[] bytes, int at) { byte[] copy = bytes.clone(); copy[at] ^= 0x40; return copy; }
    /** Live data is the same, and no staging is left behind. */
    private static void untouched(BackupTestStore phone, Map<String, Map<String, Object>> prefs, Map<String, String> files, String after) throws IOException {
        check(phone.preferences().equals(prefs) && phone.fileHashes().equals(files), "live data unchanged after " + after);
        String[] left = phone.work().list();
        check(left == null || left.length == 0, "no staging left after " + after + ": " + Arrays.toString(left));
    }
    /** The cost of checking: write, stage the written copy, read a saved copy back. */
    private static void timed(File root, int rideCount) throws Exception {
        BackupTestStore phone = BackupTestStore.rich(root);
        String profile = "a0000000-0000-4000-8000-00000000000a";
        for (int i = 0; i < rideCount; i++) phone.ride(profile, 1760000000000L + i * 3_600_000L, i % 2 == 0, "Ride " + i);
        Set<String> all = BackupTestStore.all(); Map<String, String> keys = KeyBackups.held(BackupArchive.profiles(phone.preferences()));
        File written = new File(root, "big.voltbackup");
        long t0 = System.nanoTime();
        try (OutputStream out = new FileOutputStream(written)) { BackupArchive.write(phone, out, BackupTestStore.PASSWORD, all); }
        long t1 = System.nanoTime();
        BackupSaveCheck.Checked checked = BackupSaveCheck.written(phone, written, BackupTestStore.PASSWORD, all, keys);
        long t2 = System.nanoTime();
        boolean matched; try (InputStream ignored = null) { matched = BackupSaveCheck.matches(() -> new FileInputStream(written), checked, null); }
        long t3 = System.nanoTime();
        check(matched, "the big backup matches");
        System.out.printf(Locale.ROOT, "timing: %d rides, %.1f MiB file; write %d ms, stage check %d ms, read-back %d ms%n",
                rideCount, written.length() / 1048576.0, (t1 - t0) / 1_000_000, (t2 - t1) / 1_000_000, (t3 - t2) / 1_000_000);
    }
}
