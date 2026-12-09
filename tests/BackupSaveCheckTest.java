package com.jjricks.volt;

import java.io.*;
import java.nio.file.*;
import java.util.*;
import java.util.concurrent.CountDownLatch;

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

            // The cache copy changed after the check, same length (from outside Volt): what gets saved now is not what was
            // checked, so it doesn't match and records nothing. The comparison is with the digest taken while staging,
            // never with the cache file as it is now; the bytes checked still match with the copy changed or gone.
            byte[] tampered = flip(bytes, 40);
            Files.write(written.toPath(), tampered);
            check(tampered.length == checked.length && !BackupSaveCheck.matches(saved(tampered), checked, null), "a cache copy changed after the check (same length) doesn't match");
            check(BackupSaveCheck.evidence(checked, BackupSaveCheck.matches(saved(tampered), checked, null)).isEmpty(), "a cache copy changed after the check records nothing");
            check(BackupSaveCheck.matches(saved(bytes), checked, null), "the bytes checked still match with the cache copy changed");
            check(written.delete() && BackupSaveCheck.matches(saved(bytes), checked, null), "the bytes checked still match with the cache copy gone");

            // Not enough room for the check: NoRoom (the screen says "Not enough free storage") before any staging. The need
            // counts the decrypted ZIP (no larger than the encrypted copy) beside the files it unpacks, and MARGIN.
            File roomy = new File(root, "room.voltbackup"); Files.write(roomy.toPath(), bytes);
            long need = BackupSaveCheck.room(phone, roomy, all), unpacked = BackupArchive.unpacked(phone, all);
            check(unpacked > 0 && need == BackupSaveCheck.MARGIN + unpacked + bytes.length, "the room needed counts the backup's own size beside its files: " + need + " for " + unpacked + " + " + bytes.length);
            phone.usable = need - 1;
            try { BackupSaveCheck.written(phone, roomy, BackupTestStore.PASSWORD, all, keys); check(false, "a phone without room for the ZIP beside its files refuses the check"); }
            catch (BackupSaveCheck.NoRoom refused) { check(true, "a phone without room is refused for room"); }
            untouched(phone, prefs, files, "a check without room");
            phone.usable = need;
            check(BackupSaveCheck.written(phone, roomy, BackupTestStore.PASSWORD, all, keys).keys.equals(keys), "a phone with just enough room checks");
            phone.usable = Long.MAX_VALUE;
            untouched(phone, prefs, files, "a check with just enough room");
            corruptJournal(new File(root, "corrupt"));

            // A provider that stalls (opening, or part way) is abandoned after the stall limit: nothing recorded, and a
            // stream it opened is closed. A slow provider that keeps making progress still matches.
            long stall = 300;
            CountDownLatch never = new CountDownLatch(1);
            long t0 = System.nanoTime();
            check(!BackupSaveCheck.matches(() -> { await(never); return new ByteArrayInputStream(bytes); }, checked, null, stall), "a provider that never opens records nothing");
            long openMs = (System.nanoTime() - t0) / 1_000_000;
            check(openMs >= stall && openMs < 10_000, "a provider that never opens is given up after the stall limit: " + openMs + " ms");
            CountDownLatch closed = new CountDownLatch(1);
            t0 = System.nanoTime();
            check(!BackupSaveCheck.matches(() -> new FilterInputStream(new ByteArrayInputStream(bytes)) {
                int reads;
                @Override public int read(byte[] b, int off, int len) throws IOException {
                    if (reads++ > 0) { await(closed); throw new IOException("closed under the read"); }
                    return super.read(b, off, Math.min(len, 1024)); }
                @Override public void close() { closed.countDown(); } }, checked, null, stall), "a provider that stalls part way records nothing");
            long partMs = (System.nanoTime() - t0) / 1_000_000;
            check(partMs >= stall && partMs < 10_000, "a provider that stalls part way is given up after the stall limit: " + partMs + " ms");
            check(closed.await(5, java.util.concurrent.TimeUnit.SECONDS), "a stalled read-back's stream is closed");
            check(BackupSaveCheck.matches(() -> new FilterInputStream(new ByteArrayInputStream(bytes)) {
                @Override public int read(byte[] b, int off, int len) throws IOException {
                    try { Thread.sleep(stall / 3); } catch (InterruptedException e) { throw new InterruptedIOException(); }
                    return super.read(b, off, Math.min(len, Math.max(1, bytes.length / 6))); } }, checked, null, stall), "a slow provider that keeps making progress matches");
            CountDownLatch held = new CountDownLatch(1);
            t0 = System.nanoTime();
            check(!BackupSaveCheck.matches(() -> { await(held); return null; }, checked, () -> true, 60_000), "a cancelled stalled read-back records nothing");
            check((System.nanoTime() - t0) / 1_000_000 < 10_000, "a cancelled stalled read-back returns without waiting out the stall limit");
            never.countDown(); held.countDown();

            setAsideText(root);

            String timing = System.getenv("VOLT_BACKUP_CHECK_TIMING");
            if (timing != null && !timing.isEmpty()) timed(new File(root, "big"), Integer.parseInt(timing));
            System.out.println("BackupSaveCheckTest: " + checks + " checks passed (truncated, flipped, missing terminal, trailing, wrong password, refusing providers, cancel, changed cache copy, no room, stalled providers)");
        } finally { AppDataArchive.deleteTree(root); }
    }

    /** Blocks as a stalled provider does, until the latch opens (a close, or the end of the test). */
    private static void await(CountDownLatch latch) throws IOException { try { latch.await(); } catch (InterruptedException e) { throw new InterruptedIOException(); } }
    /**
     * A phone holding saved scooter text Volt can't read (#993): Back up writes it set aside (profiles.unreadable), and
     * records the readable owner keys and that text's fingerprint (BackupArchive.heldKeys). The check reads the staged
     * backup by the same rule, so such a backup checks, records exactly those keys, and nothing else passes.
     */
    private static void setAsideText(File root) throws Exception {
        for (boolean setAside : new boolean[]{false, true}) {
            String when = setAside ? "after Set aside" : "while held";
            BackupTestStore held = ScooterProfilesTest.heldPhone(new File(root, "held-" + setAside), ScooterProfilesTest.K_ENTRY);
            if (setAside) {
                Map<String, Map<String, Object>> prefs = held.preferences();
                String[] result = ScooterProfiles.setAside((String) prefs.get("profiles").get("items"), null);
                prefs.get("profiles").put("items", result[0]); prefs.get("profiles").put(ScooterProfiles.UNREADABLE, result[1]); held.preferences(prefs);
            }
            Map<String, Map<String, Object>> prefs = held.preferences(); Map<String, String> files = held.fileHashes();
            Set<String> all = BackupTestStore.all();
            Map<String, String> keys = BackupArchive.heldKeys(prefs);
            check(keys.containsKey(KeyBackups.UNREADABLE) && keys.size() == 3, "the fixture " + when + " records two owner keys and the text: " + keys.keySet());
            File copy = new File(root, "held-" + setAside + ".voltbackup"); byte[] bytes = held.export(all); Files.write(copy.toPath(), bytes);
            BackupSaveCheck.Checked checked = BackupSaveCheck.written(held, copy, BackupTestStore.PASSWORD, all, keys);
            check(checked.keys.equals(keys), "a backup carrying set-aside text " + when + " checks with its keys and the text's fingerprint");
            check(BackupSaveCheck.evidence(checked, BackupSaveCheck.matches(saved(bytes), checked, null)).equals(keys), "its saved file records exactly those " + when);
            untouched(held, prefs, files, "checking a backup carrying set-aside text " + when);
            // Only the right keys pass: without the text's record (the list-only rule), or with another fingerprint for it.
            Map<String, String> listOnly = new LinkedHashMap<>(keys); listOnly.remove(KeyBackups.UNREADABLE);
            rejects(() -> BackupSaveCheck.written(held, copy, BackupTestStore.PASSWORD, all, listOnly), "keys without the text's record fail the check " + when);
            Map<String, String> otherText = new LinkedHashMap<>(keys); otherText.put(KeyBackups.UNREADABLE, KeyBackups.fingerprint("[\"something else\"]"));
            rejects(() -> BackupSaveCheck.written(held, copy, BackupTestStore.PASSWORD, all, otherText), "another text's fingerprint fails the check " + when);
            // Without Scooters & setup keys the backup carries no text and records nothing.
            Set<String> rides = Collections.singleton(BackupRegistry.RIDES);
            File ridesCopy = new File(root, "held-rides-" + setAside + ".voltbackup"); Files.write(ridesCopy.toPath(), held.export(rides));
            check(BackupSaveCheck.written(held, ridesCopy, BackupTestStore.PASSWORD, rides, Collections.<String, String>emptyMap()).keys.isEmpty(), "a rides-only backup " + when + " records nothing");
            untouched(held, prefs, files, "the refused checks " + when);
        }
    }

    /**
     * A compressed charge journal whose gzip size field (the last four bytes) claims about 4 GiB, its data damaged: the
     * Back up list's cheap hint believes it, but the room check counts it as write() packs it, at its own size, so the
     * backup still checks on a phone with ordinary free space.
     */
    private static void corruptJournal(File root) throws Exception {
        BackupTestStore phone = BackupArchiveTest.phone(root);
        byte[] journal = new byte[4096]; journal[0] = 0x1f; journal[1] = (byte) 0x8b; journal[2] = 8;
        for (int i = 10; i < journal.length - 4; i++) journal[i] = (byte) (i * 31);
        for (int i = journal.length - 4; i < journal.length; i++) journal[i] = (byte) 0xff;
        File file = new File(phone.files(), "charge-recordings/" + UUID.randomUUID() + ".csv"); file.getParentFile().mkdirs(); Files.write(file.toPath(), journal);
        Set<String> all = BackupTestStore.all();
        check(BackupArchive.inventory(phone).get(BackupRegistry.CHARGES)[1] >= 0xffffffffL, "the fixture journal's size field claims about 4 GiB");
        long unpacked = BackupArchive.unpacked(phone, all);
        check(unpacked < 16L * 1024 * 1024, "the room check counts a corrupt journal at its own size: " + unpacked);
        Map<String, String> keys = KeyBackups.held(BackupArchive.profiles(phone.preferences()));
        File copy = new File(root.getParentFile(), "corrupt.voltbackup"); Files.write(copy.toPath(), phone.export(all));
        phone.usable = BackupSaveCheck.MARGIN + 64L * 1024 * 1024;
        check(BackupSaveCheck.written(phone, copy, BackupTestStore.PASSWORD, all, keys).keys.equals(keys), "a backup holding a corrupt journal checks with ordinary free space");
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
