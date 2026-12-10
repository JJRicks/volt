package com.jjricks.volt;

import java.io.*;
import java.lang.reflect.InvocationTargetException;
import java.lang.reflect.Proxy;
import java.nio.charset.StandardCharsets;
import java.nio.file.*;
import java.util.*;
import java.util.concurrent.*;
import java.util.zip.*;

/**
 * The Restore screen's progress (2.0.9): the bar's rules (RestoreProgress), what the backup engine reports at each step
 * of opening a file, the review and the restore, and the speed-ups behind it (side-by-side checks, the lock-free reader,
 * unpacked files synced beside the next ones, each journal matched to its scooter once) giving the same results as
 * before, failures included. Synthetic data, temporary files only.
 */
public final class RestoreProgressTest {
    private static int checks;
    private static void check(boolean condition, String message) { checks++; if (!condition) throw new AssertionError(message); }
    private interface Action { void run() throws Exception; }
    private static void rejects(Action action, String message) throws Exception { checks++; try { action.run(); throw new AssertionError(message); } catch (IOException expected) { } }
    private static boolean near(double a, double b) { return Math.abs(a - b) < 1e-9; }
    private static final String A = BackupTestStore.A, B = BackupTestStore.B, C = BackupArchiveTest.C;
    private static final int IDLE = RestoreProgress.IDLE, UNPACKING = RestoreProgress.UNPACKING, RIDES = RestoreProgress.RIDES, CHARGES = RestoreProgress.CHARGES,
            HISTORY = RestoreProgress.HISTORY, MATCHING = RestoreProgress.MATCHING, SAFETY_COPY = RestoreProgress.SAFETY_COPY, SAVING = RestoreProgress.SAVING,
            ITEMS = RestoreProgress.ITEMS, BYTES = RestoreProgress.BYTES, UNCOUNTED = RestoreProgress.UNCOUNTED;
    /** BackupArchiveTest's older files: a 1.3.1 full backup and ride file, with their password and scooter. */
    private static final File FIXTURES = new File("tests/fixtures/legacy");
    private static final String FIXTURE_PROFILE = "8c1f3a52-0d7e-4b8e-9a41-5b2f6c7d8e90";

    public static void main(String[] args) throws Exception {
        bar();
        concurrentBar();
        counting();
        reader();
        File root = Files.createTempDirectory("volt-restore-progress-").toFile();
        try {
            BackupTestStore source = BackupTestStore.rich(new File(root, "source"));
            byte[] complete = source.export(BackupTestStore.all());
            stageSteps(root, complete);
            reviewAndApplySteps(root, complete);
            replaceSteps(root, complete);
            sideBySideChecks(root);
            inspectStagedAgrees(root);
            remapBackAndForth(root, complete);
            safetyCopyFails(root, complete);
            unpackFailsCleanly(root, complete);
            olderBackupUnpacks(root);
            rideFileUnpacks(root);
            comparisonCountsAfter(root, complete);
            copyCountsAsItWrites(root);
            savingUntilCommit(root, complete);
            phoneRidesReadUnderRidesStep(root, complete);
            rewritesDigest(root);
            System.out.println("RestoreProgressTest: " + checks + " checks passed (bar rules, threads, byte counts, lock-free reader, "
                    + "steps of opening, review and restore, side-by-side checks, staged replay, remapping, failed safety copy, failed unpack, "
                    + "older backup and ride file unpacking, comparison count, safety copy count, Saving until the commit, this phone's rides read under Rides, a rewrite's digest)");
        } finally { AppDataArchive.deleteTree(root); }
    }

    /** The bar's rules, one at a time. */
    private static void bar() {
        RestoreProgress p = new RestoreProgress();
        RestoreProgress.Now n = p.now();
        check(n.step == IDLE && n.fraction == 0 && !n.counted() && !p.planned(), "a new wait is empty, unplanned, with no step");
        p.plan(new int[]{UNPACKING, UNPACKING}, new long[]{1, 9});
        check(p.planned(), "planned once a plan is given");
        p.step(UNPACKING, 1000, UNCOUNTED); p.add(500);
        n = p.now();
        check(near(n.fraction, 0.05) && !n.counted() && n.step == UNPACKING, "half of the first tenth, and no count for an uncounted step: " + n.fraction);
        p.add(10_000);
        check(near(p.now().fraction, 0.1) && p.now().done == 1000, "a step never fills past its share, nor counts past its total");
        RestoreProgress mid = new RestoreProgress(); mid.step(UNPACKING, 10, BYTES); mid.add(4); mid.plan(new int[]{RIDES}, new long[]{1}); mid.add(3);
        check(mid.now().done == 7 && mid.now().step == UNPACKING, "a plan given mid-step keeps that step's count going (decrypting, then the backup's list read)");
        p.plan(new int[]{UNPACKING, RIDES, CHARGES, HISTORY}, new long[]{50, 40, 10, 0});
        check(near(p.now().fraction, 0.1), "planning again keeps the bar where it is and splits what is left");
        int serial = p.now().serial;
        p.step(UNPACKING, 200, BYTES); p.add(100);
        n = p.now();
        check(near(n.fraction, 0.1 + 0.9 * 0.25) && n.counted() && n.unit == BYTES && n.done == 100 && n.total == 200 && n.serial == serial + 1,
                "the second Unpacking entry fills its share by bytes, with a count: " + n.fraction);
        p.step(RIDES, 4, ITEMS);
        check(near(p.now().fraction, 0.1 + 0.9 * 0.5), "a step that starts counts the steps before it in full");
        p.add(2);
        check(near(p.now().fraction, 0.1 + 0.9 * 0.7) && p.now().done == 2 && p.now().total == 4, "items fill their share");
        p.step(HISTORY, 0, UNCOUNTED);
        n = p.now();
        check(near(n.fraction, 1.0) && !n.counted() && n.step == HISTORY, "a skipped step (Charges) jumps ahead; a step without a total has no count");
        p.step(SAVING, 10, ITEMS); p.add(5);
        n = p.now();
        check(near(n.fraction, 1.0) && n.step == SAVING && n.counted() && n.done == 5, "an unplanned step shows its words and count; the bar holds");
        p.finish();
        check(near(p.now().fraction, 1.0) && p.now().step == IDLE, "finished: a full bar, no step");

        // An unplanned step before any planned one, then a plan: nothing moves back.
        RestoreProgress q = new RestoreProgress();
        q.step(RIDES, 10, ITEMS); q.add(10);
        check(near(q.now().fraction, 0), "with no plan the bar holds at the start, the count still moves");
        q.plan(new int[]{MATCHING, RIDES}, new long[]{3, 1});
        q.step(RIDES, 4, ITEMS);
        check(near(q.now().fraction, 0.75), "a planned step later in the plan counts the skipped ones in full: " + q.now().fraction);
        q.add(2);
        check(near(q.now().fraction, 0.875), "half of the last step: " + q.now().fraction);
        q.plan(new int[]{SAVING, CHARGES}, new long[]{1, 1});
        check(near(q.now().fraction, 0.875), "a new plan starts where the bar is");
        q.step(SAVING, 2, ITEMS); q.add(1);
        check(near(q.now().fraction, 0.875 + 0.125 * 0.25), "and splits only what is left: " + q.now().fraction);
        q.step(MATCHING, 4, ITEMS);
        check(near(q.now().fraction, 0.875 + 0.125 * 0.5) && q.now().step == MATCHING,
                "a step the plan doesn't list next ends the one before; the bar holds there: " + q.now().fraction);
        q.step(CHARGES, 2, ITEMS);
        check(near(q.now().fraction, 0.875 + 0.125 * 0.5), "the next planned step carries on from there");

        // Nothing reports into NONE.
        RestoreProgress none = RestoreProgress.NONE;
        none.plan(new int[]{RIDES}, new long[]{1}); none.step(RIDES, 5, ITEMS); none.add(3); none.finish();
        n = none.now();
        check(n.step == IDLE && n.fraction == 0 && n.done == 0 && !none.planned(), "NONE reports nothing");
        check(RestoreProgress.cost(RIDES, 0) == 0 && RestoreProgress.cost(RIDES, 1) == 1 && RestoreProgress.cost(MATCHING, 10_000_000) == 2 * RestoreProgress.cost(RIDES, 10_000_000),
                "weights: nothing for no bytes, at least 1 for some, matching twice checking per megabyte");
    }

    /** Workers add from several threads while the screen reads: every item counts once, and the bar never goes back. */
    private static void concurrentBar() throws Exception {
        RestoreProgress p = new RestoreProgress();
        p.plan(new int[]{RIDES, CHARGES}, new long[]{1, 1});
        p.step(RIDES, 80_000, ITEMS);
        ExecutorService pool = Executors.newFixedThreadPool(8);
        AtomicBooleanHolder running = new AtomicBooleanHolder();
        boolean[] backwards = {false};
        Thread reader = new Thread(() -> { double last = 0; while (running.on) { double f = p.now().fraction; if (f < last) backwards[0] = true; last = f; } });
        reader.start();
        List<Future<?>> all = new ArrayList<>();
        for (int t = 0; t < 8; t++) all.add(pool.submit(() -> { for (int i = 0; i < 10_000; i++) p.add(1); }));
        for (Future<?> f : all) f.get();
        p.step(CHARGES, 3, ITEMS); p.add(3);
        running.on = false; reader.join(); pool.shutdown();
        check(!backwards[0], "the bar never went back while threads added");
        check(near(p.now().fraction, 1.0) && p.now().done == 3, "every item counted once, then the next step: " + p.now().fraction);
    }
    private static final class AtomicBooleanHolder { volatile boolean on = true; }

    /** The streams count exactly the bytes that pass, and NONE hands the stream back as it is. */
    private static void counting() throws IOException {
        RestoreProgress p = new RestoreProgress(); p.step(UNPACKING, 100, BYTES);
        InputStream in = p.counting(new ByteArrayInputStream(new byte[40]));
        in.read(); in.read(); in.read(new byte[10]); in.read(new byte[5], 1, 4); in.skip(6);
        check(p.now().done == 2 + 10 + 4 + 6, "bytes read and skipped count: " + p.now().done);
        while (in.read() != -1) { }
        check(p.now().done == 40, "to the end, every byte once: " + p.now().done);
        p.step(UNPACKING, 100, BYTES);
        ByteArrayOutputStream sink = new ByteArrayOutputStream();
        OutputStream out = p.counting(sink); out.write(1); out.write(new byte[7]); out.write(new byte[9], 2, 5);
        check(p.now().done == 13 && sink.size() == 13, "bytes written count, and all reach the file");
        InputStream plain = new ByteArrayInputStream(new byte[1]); OutputStream plainOut = new ByteArrayOutputStream();
        check(RestoreProgress.NONE.counting(plain) == plain && RestoreProgress.NONE.counting(plainOut) == plainOut, "NONE wraps nothing");
    }

    /** PlainReader gives exactly the characters BufferedReader gives, read one at a time or in blocks of any size. */
    private static void reader() throws IOException {
        Random random = new Random(209);
        String alphabet = "abc,\"\n\r 0123456789é€😀";
        for (int round = 0; round < 60; round++) {
            StringBuilder text = new StringBuilder();
            int length = round == 0 ? 0 : random.nextInt(round < 30 ? 300 : 200_000);
            for (int i = 0; i < length; i++) text.appendCodePoint(alphabet.codePointAt(alphabet.offsetByCodePoints(0, random.nextInt(alphabet.codePointCount(0, alphabet.length())))));
            byte[] bytes = text.toString().getBytes(StandardCharsets.UTF_8);
            String expected = readAll(new BufferedReader(new InputStreamReader(new ByteArrayInputStream(bytes), StandardCharsets.UTF_8)), random, false);
            check(readAll(new PlainReader(new InputStreamReader(new ByteArrayInputStream(bytes), StandardCharsets.UTF_8)), random, false).equals(expected), "one at a time, round " + round);
            check(readAll(new PlainReader(new InputStreamReader(new ByteArrayInputStream(bytes), StandardCharsets.UTF_8)), random, true).equals(expected), "in blocks, round " + round);
            check(readAll(new PlainReader(new Stuttering(new InputStreamReader(new ByteArrayInputStream(bytes), StandardCharsets.UTF_8))), random, true).equals(expected),
                    "from a reader that sometimes returns nothing, round " + round);
        }
        PlainReader done = new PlainReader(new StringReader(""));
        check(done.read() == -1 && done.read() == -1 && done.read(new char[4], 0, 4) == -1 && done.read(new char[4], 0, 0) == 0, "the end stays the end; an empty read reads nothing");
    }
    private static String readAll(Reader in, Random random, boolean blocks) throws IOException {
        StringBuilder out = new StringBuilder();
        try (Reader r = in) {
            if (!blocks) { for (int c; (c = r.read()) != -1; ) out.append((char) c); }
            else { char[] buffer = new char[70_000]; for (int n; (n = r.read(buffer, 3, random.nextInt(69_990))) != -1; ) out.append(buffer, 3, n); }
        }
        return out.toString();
    }
    /** Returns no characters every other call, as a Reader may. */
    private static final class Stuttering extends Reader {
        final Reader in; boolean skip;
        Stuttering(Reader in) { this.in = in; }
        @Override public int read(char[] b, int off, int len) throws IOException { skip = !skip; return skip && len > 0 ? 0 : in.read(b, off, Math.min(len, 777)); }
        @Override public void close() throws IOException { in.close(); }
    }

    private static List<long[]> trail(BackupTestStore store, long size) { RestoreProgress p = new RestoreProgress(); p.source(size); p.trail = new ArrayList<>(); store.progress = p; return p.trail; }
    private static String steps(List<long[]> trail) { StringBuilder out = new StringBuilder(); for (long[] s : trail) out.append(s[0]).append(':').append(s[1]).append('/').append(s[2]).append(' '); return out.toString().trim(); }

    /** Opening a version 2 backup reports decrypting (by the file's bytes), unpacking (by the bytes it lists), then each check. */
    private static void stageSteps(File root, byte[] complete) throws Exception {
        BackupTestStore phone = new BackupTestStore(new File(root, "stage-steps"));
        List<long[]> trail = trail(phone, complete.length);
        BackupArchive.Prepared prepared = phone.stage(complete);
        RestoreProgress p = phone.progress; p.finish(); phone.progress = RestoreProgress.NONE;
        String seen = steps(trail);
        check(trail.size() == 6 && trail.get(0)[0] == IDLE && trail.get(1)[0] == UNPACKING && trail.get(2)[0] == UNPACKING && trail.get(3)[0] == RIDES
                && trail.get(4)[0] == CHARGES && trail.get(5)[0] == HISTORY, "opening's steps: idle, decrypting, unpacking, rides, charges, readings history: " + seen);
        check(trail.get(1)[1] == complete.length && trail.get(1)[2] == complete.length && trail.get(1)[3] == UNCOUNTED, "decrypting reads the whole file, counted by its size but not shown: " + seen);
        check(trail.get(2)[1] == prepared.totalBytes && trail.get(2)[2] == prepared.totalBytes && trail.get(2)[3] == BYTES, "unpacking writes every byte the backup lists: " + seen);
        check(trail.get(3)[1] == prepared.rides.size() && trail.get(3)[2] == 3 && trail.get(4)[1] == 2 && trail.get(4)[2] == 2, "each ride and charge checked once: " + seen);
        check(near(p.now().fraction, 1.0), "the bar is full at the end");
        BackupArchive.discard(phone, prepared);
        check(Objects.requireNonNull(phone.work().list()).length == 0, "discarding leaves nothing behind");
    }

    /**
     * A merge onto a phone that has the backup's scooter under its own ID: the review matches each ride and charge to it
     * (once), then compares; the restore's own check finds them matched, then the history merge, the safety copy and the
     * moves report, each to its total.
     */
    private static void reviewAndApplySteps(File root, byte[] complete) throws Exception {
        BackupTestStore phone = BackupArchiveTest.phone(new File(root, "review-steps"));
        BackupArchive.Prepared prepared = phone.stage(complete);
        int mapped = 0; for (BackupArchive.Recording r : prepared.rides) if (r.readable) mapped++;
        for (BackupArchive.Recording r : prepared.charges) if (r.readable) mapped++;
        Map<String, String> chosen = new LinkedHashMap<>(); chosen.put(A, C); chosen.put(B, C);
        List<long[]> trail = trail(phone, -1);
        BackupArchive.Plan plan = BackupArchive.plan(phone, prepared, BackupTestStore.all(), false, chosen);
        RestoreProgress p = phone.progress; p.finish();
        String seen = steps(trail);
        check(trail.size() == 4 && trail.get(1)[0] == MATCHING && trail.get(1)[1] == mapped && trail.get(1)[2] == mapped
                && trail.get(2)[0] == RIDES && trail.get(2)[1] == prepared.rides.size() && trail.get(3)[0] == CHARGES && trail.get(3)[1] == prepared.charges.size(),
                "the review: matching each mapped ride and charge, then comparing rides and charges: " + seen);
        trail = trail(phone, -1);
        BackupTransaction.apply(phone, plan);
        p = phone.progress; p.finish(); phone.progress = RestoreProgress.NONE;
        seen = steps(trail);
        List<Long> ids = new ArrayList<>(); for (long[] s : trail) ids.add(s[0]);
        check(ids.equals(Arrays.asList((long) IDLE, (long) MATCHING, (long) RIDES, (long) CHARGES, (long) HISTORY, (long) SAFETY_COPY, (long) SAVING, (long) SAVING)),
                "the restore's steps in order (Saving twice: the files moved in place, then the last writes): " + seen);
        long[] copy = trail.get(5), saving = trail.get(6), last = trail.get(7);
        check(copy[1] == copy[2] && copy[2] > 0, "the safety copy counts every byte it copies (this phone's readings history): " + seen);
        check(saving[1] == plan.additions.size() && saving[2] == plan.additions.size() && saving[3] == ITEMS, "every file moved in place counts once: " + seen);
        check(last[2] == 0 && last[3] == UNCOUNTED, "the last writes have no count: " + seen);
        check(near(p.now().fraction, 1.0), "the bar is full at the end");
        int onC = 0; for (RideStore.Summary ride : new RideStore(new File(phone.files(), "rides")).list()) if (ride.scooterId.equals(C)) onC++;
        check(onC == 4, "every restored ride is on the chosen scooter: " + onC);
    }

    /** Replace everything on a phone with data: the safety copy counts this phone's recordings and readings history by bytes. */
    private static void replaceSteps(File root, byte[] complete) throws Exception {
        BackupTestStore phone = BackupArchiveTest.phone(new File(root, "replace-steps"));
        // This phone's owner key is saved in a backup (BackupArchiveTest.phone), so Replace everything may drop it.
        long here = 0; for (String folder : new String[]{"rides", "phone-rides", "charge-recordings"}) { File[] list = new File(phone.files(), folder).listFiles(); if (list != null) for (File f : list) here += f.length(); }
        here += phone.database().length();
        BackupArchive.Prepared prepared = phone.stage(complete);
        BackupArchive.Plan plan = BackupArchive.plan(phone, prepared, BackupTestStore.all(), true, Collections.<String, String>emptyMap());
        List<long[]> trail = trail(phone, -1);
        Map<String, String> before = phone.fileHashes();
        BackupTransaction.apply(phone, plan);
        phone.progress.finish(); phone.progress = RestoreProgress.NONE;
        long[] copy = null; for (long[] s : trail) if (s[0] == SAFETY_COPY) copy = s;
        check(copy != null && copy[1] == here && copy[2] == here && copy[3] == BYTES, "the safety copy counts this phone's files by bytes: " + steps(trail));
        check(!phone.fileHashes().equals(before), "the backup replaced this phone's files");
    }

    /**
     * Rides checked side by side list exactly what one at a time did, in name order, readable or not, every time: a
     * journal cut short, a phone file that isn't UTF-8 and an unfinished ride are unreadable; the rest keep their
     * scooter and clocks. The reference is the check before 2.0.9 (validateText, then inspectJournal), in the test.
     */
    private static void sideBySideChecks(File root) throws Exception {
        BackupTestStore source = new BackupTestStore(new File(root, "side-source"));
        Map<String, Map<String, Object>> prefs = BackupTestStore.empty();
        prefs.get("profiles").put("items", "[" + BackupTestStore.profileItem(A, "Fold UT5", "ABCDEF012345", "SERIAL-A") + "]");
        source.write(prefs);
        List<String> ids = new ArrayList<>();
        for (int i = 0; i < 40; i++) ids.add(source.ride(A, 1760000000000L + i * 100000L, i % 3 != 0, "Ride " + i));
        Collections.sort(ids);
        File rides = new File(source.files(), "rides"), phones = new File(source.files(), "phone-rides");
        File cut = new File(rides, ids.get(5) + ".csv"); byte[] whole = Files.readAllBytes(cut.toPath()); Files.write(cut.toPath(), Arrays.copyOf(whole, whole.length - 40));
        File phone = null; for (int i = 6; i <= 10 && phone == null; i++) if (new File(phones, ids.get(i) + "-phone.csv").isFile()) phone = new File(phones, ids.get(i) + "-phone.csv");
        check(phone != null, "a ride with a phone file to spoil");
        byte[] text = Files.readAllBytes(phone.toPath()); text[text.length / 2] = (byte) 0xC3; text[text.length / 2 + 1] = (byte) 0x28; Files.write(phone.toPath(), text);
        File open = new File(rides, ids.get(11) + ".csv"); String journal = new String(Files.readAllBytes(open.toPath()), StandardCharsets.UTF_8);
        Files.write(open.toPath(), journal.substring(0, journal.lastIndexOf("1,STOP")).getBytes(StandardCharsets.UTF_8));
        byte[] backup = source.export(Collections.singleton(BackupRegistry.RIDES));
        for (int round = 0; round < 3; round++) {
            BackupTestStore target = new BackupTestStore(new File(root, "side-target-" + round));
            BackupArchive.Prepared prepared = target.stage(backup);
            File files = new File(prepared.data, "files");
            List<String> expected = new ArrayList<>(), actual = new ArrayList<>();
            for (String id : ids) {
                List<String> group = new ArrayList<>(); for (String path : RideArchive.paths(id)) if (new File(files, path).isFile()) group.add(path);
                RideStore.Summary summary;
                try {
                    for (String path : group) RideArchive.validateText(new File(files, path), path.startsWith("rides/"), path.endsWith("-motion.csv"));
                    summary = RideStore.inspectJournal(new File(files, "rides/" + id + ".csv"));
                } catch (IOException unreadable) { summary = null; }
                expected.add(id + " " + (summary == null ? "unreadable" : summary.scooterId + " " + summary.startWallMs + " " + summary.startMonotonicMs) + " " + group);
            }
            for (BackupArchive.Recording r : prepared.rides) actual.add(r.id + " " + (r.readable ? r.profile + " " + r.wall + " " + r.mono : "unreadable") + " " + r.group);
            check(actual.equals(expected), "round " + round + ": side by side lists what one at a time did:\n" + actual + "\n" + expected);
            int unreadable = 0; for (BackupArchive.Recording r : prepared.rides) if (!r.readable) unreadable++;
            check(unreadable == 3, "a cut journal, a bad phone file and an unfinished ride are unreadable: " + unreadable);
            BackupArchive.discard(target, prepared);
        }
    }

    /** The restore's lock-free replay of a staged journal agrees with inspectJournal, refusals included. */
    private static void inspectStagedAgrees(File root) throws Exception {
        BackupTestStore store = new BackupTestStore(new File(root, "staged-replay"));
        List<File> journals = new ArrayList<>();
        String quoted = store.ride(A, 1761000000000L, false, "Quotes \"here\", commas, and é");
        journals.add(new File(store.files(), "rides/" + quoted + ".csv"));
        String renamed = store.ride(A, 1761100000000L, false, "Before");
        new RideStore(new File(store.files(), "rides")).rename(renamed, "After the stop");
        journals.add(new File(store.files(), "rides/" + renamed + ".csv"));
        File crlf = new File(store.files(), "rides/" + UUID.randomUUID() + ".csv");
        Files.write(crlf.toPath(), new String(Files.readAllBytes(journals.get(0).toPath()), StandardCharsets.UTF_8).replace("\n", "\r\n").getBytes(StandardCharsets.UTF_8));
        journals.add(crlf);
        File unfinished = new File(store.files(), "rides/" + UUID.randomUUID() + ".csv");
        String text = new String(Files.readAllBytes(journals.get(0).toPath()), StandardCharsets.UTF_8);
        Files.write(unfinished.toPath(), text.substring(0, text.lastIndexOf("1,STOP")).getBytes(StandardCharsets.UTF_8));
        journals.add(unfinished);
        File empty = new File(store.files(), "rides/" + UUID.randomUUID() + ".csv"); Files.write(empty.toPath(), new byte[0]); journals.add(empty);
        journals.add(new File(store.files(), "rides/" + UUID.randomUUID() + ".csv"));
        for (File journal : journals) {
            String old, now;
            try { RideStore.Summary s = RideStore.inspectJournal(journal); old = s.id + s.scooterId + s.label + s.startWallMs + s.startMonotonicMs + s.endWallMs + s.sampleCount + s.gapCount; }
            catch (IOException refused) { old = "refused"; }
            try { RideStore.Summary s = RideStore.inspectStaged(journal); now = s.id + s.scooterId + s.label + s.startWallMs + s.startMonotonicMs + s.endWallMs + s.sampleCount + s.gapCount; }
            catch (IOException refused) { now = "refused"; }
            check(old.equals(now), journal.getName() + ": " + old + " vs " + now);
        }
    }

    /**
     * A ride mapped to this phone's scooter in one review, back to the backup's own scooter (Add from backup) in the next,
     * then to this phone's again: the backup's own bytes come back, and the second mapping is byte for byte the first.
     */
    private static void remapBackAndForth(File root, byte[] complete) throws Exception {
        BackupTestStore phone = BackupArchiveTest.phone(new File(root, "back-and-forth"));
        BackupArchive.Prepared prepared = phone.stage(complete);
        String path = null; for (BackupArchive.Recording r : prepared.rides) if (r.profile.equals(B)) path = r.path;
        File journal = new File(prepared.data, "files/" + path);
        String pristine = digest(journal);
        Map<String, String> toC = new LinkedHashMap<>(); toC.put(A, C); toC.put(B, C);
        Map<String, String> own = new LinkedHashMap<>(); own.put(A, C); own.put(B, B);
        BackupArchive.plan(phone, prepared, BackupTestStore.all(), false, toC);
        String first = digest(journal);
        check(!first.equals(pristine) && RideStore.inspectJournal(journal).scooterId.equals(C), "mapped: the journal names this phone's scooter");
        BackupArchive.plan(phone, prepared, BackupTestStore.all(), false, own);
        check(digest(journal).equals(pristine) && !new File(prepared.directory, "originals/" + path).exists(), "back to its own scooter: the backup's own bytes, nothing kept aside");
        BackupArchive.plan(phone, prepared, BackupTestStore.all(), false, toC);
        check(digest(journal).equals(first), "mapped again: the same bytes as the first time");
        BackupArchive.discard(phone, prepared);
    }
    /**
     * A merge that moves nothing: the Rides step (its words and count) starts before this phone's own rides are read, so
     * that read never runs under no words (#1042 r1 F02's twin). Shown where the read stops: this phone's rides can't be
     * listed. Skipped where any folder can be read (root).
     */
    private static void phoneRidesReadUnderRidesStep(File root, byte[] complete) throws Exception {
        BackupTestStore phone = BackupArchiveTest.phone(new File(root, "read-under-rides"));
        BackupArchive.Prepared prepared = phone.stage(complete);
        Map<String, String> chosen = new LinkedHashMap<>(); chosen.put(A, BackupArchive.SKIP); chosen.put(B, B);
        File rides = new File(phone.files(), "rides");
        check(rides.setReadable(false, false) && rides.setExecutable(false, false), "fixture: this phone's rides folder locked");
        try {
            if (rides.list() != null) { System.out.println("RestoreProgressTest: this user reads any folder (root); the Rides step's read check is skipped"); return; }
            RestoreProgress p = new RestoreProgress(); phone.progress = p;
            IOException refused = null;
            try { BackupArchive.plan(phone, prepared, BackupTestStore.all(), false, chosen); } catch (IOException e) { refused = e; }
            check(refused != null && "Saved recordings cannot be read.".equals(refused.getMessage()), "this phone's rides can't be read: " + refused);
            RestoreProgress.Now now = p.now();
            check(now.step == RIDES && now.total == prepared.rides.size() && now.done == 0, "the read runs under the Rides step's words, with its count: " + now.step + " " + now.done + "/" + now.total);
        } finally { rides.setReadable(true, true); rides.setExecutable(true, true); phone.progress = RestoreProgress.NONE; }
        BackupArchive.discard(phone, prepared);
    }
    /**
     * A ride this phone has is compared by the digest its journal would have once written for another scooter (#1042 r1
     * F03, Android's port): for every kind of journal staging accepts, that digest is the written journal's (one with no
     * START is refused by both). A rewrite says it can be undone only when writing it back for the journal's own scooter
     * gives its bytes again. Journals staging refuses (unfinished, cut, not a journal) never reach either.
     */
    private static void rewritesDigest(File root) throws Exception {
        File folder = new File(root, "rewrites-digest"); AppDataArchive.mkdir(folder);
        String own = "a0000000-0000-4000-8000-00000000000a", other = C;
        String header = "schema_version,event,recorded_utc,wall_ms,monotonic_ms,frame,key,numeric,text,unit,source_command,sensor_updated_monotonic_ms,sensor_age_ms,current_direction,details\n";
        String start = "1,START,2026-02-02T12:00:00.000Z,1770000000000,100,," + own + ",,\"Ride, \"\"one\"\" \u00e9\ud83d\ude00\",,,,,POSITIVE_IS_DRAW,time_zone=GMT\n";
        String frame = "1,BEGIN,x,1770000001000,1100,1,,90,,,,,,,\n1,SENSOR,x,1770000001000,1100,1,speed_kmh,12.5,12.5 km/h,,114,600,500,,\n1,COMMIT,x,1770000001000,1100,1,,90,,,,,,,\n";
        String stop = "1,STOP,2026-02-02T12:30:00.000Z,1770000002000,2100,,,,,,,,,,\n";
        String whole = header + start + frame + stop;
        ByteArrayOutputStream bad = new ByteArrayOutputStream();
        bad.write((header + start + "1,SENSOR,x,1770000001000,1100,1,k,").getBytes(StandardCharsets.UTF_8)); bad.write(0xff); bad.write((",1,,,,,,\n" + stop).getBytes(StandardCharsets.UTF_8));
        Object[][] cases = {
            {"as Volt writes it", whole.getBytes(StandardCharsets.UTF_8), true},
            {"crlf", whole.replace("\n", "\r\n").getBytes(StandardCharsets.UTF_8), false},
            {"a field quoted that needn't be", whole.replace(",speed_kmh,", ",\"speed_kmh\",").getBytes(StandardCharsets.UTF_8), false},
            {"no line feed at the end", whole.substring(0, whole.length() - 1).getBytes(StandardCharsets.UTF_8), false},
            {"unfinished", (header + start + frame).getBytes(StandardCharsets.UTF_8), false},
            {"late start", (header + "2,NOTE,,0,0,,,,,,,,,,\n" + start + frame + stop).getBytes(StandardCharsets.UTF_8), true},
            {"not UTF-8", bad.toByteArray(), false},
            {"no start", (header + frame + stop).getBytes(StandardCharsets.UTF_8), false},
            {"not a journal", "not a journal\n".getBytes(StandardCharsets.UTF_8), false},
        };
        int compared = 0, undone = 0;
        for (int i = 0; i < cases.length; i++) {
            String label = (String) cases[i][0]; byte[] bytes = (byte[]) cases[i][1]; boolean reversible = (Boolean) cases[i][2];
            File file = new File(folder, String.format(Locale.ROOT, "d0000000-0000-4000-8000-0000000000%02x.csv", i));
            File copy = new File(folder, String.format(Locale.ROOT, "e0000000-0000-4000-8000-0000000000%02x.csv", i));
            Files.write(file.toPath(), bytes);
            if (label.equals("no line feed at the end") || label.equals("unfinished") || label.equals("not a journal")) {
                rejects(() -> RideStore.inspectStaged(file), label + ": staging lists it as unreadable");
                continue;
            }
            boolean said = false; String written = "ok", worked = "ok"; RideStore.Digest digest = null;
            try { said = RideStore.reassignJournal(file, copy, other, own); } catch (IOException e) { written = e.getClass().getSimpleName(); }
            try { digest = RideStore.reassignedDigest(file, other); } catch (IOException e) { worked = e.getClass().getSimpleName(); }
            check(worked.equals(written), label + ": the digest is refused where the rewrite is: " + worked + " / " + written);
            if (!written.equals("ok")) continue;
            compared++;
            check(digest.matches(copy.length(), RideArchive.digest(copy)), label + ": the digest is the written journal's");
            check(said == reversible, label + ": can be undone " + said);
            // The quick check a review makes before it writes (#1054 r1 F04) agrees with the rewrite's own.
            check(RideStore.canonical(file) == said, label + ": the bytes alone say the same: " + RideStore.canonical(file));
            check(!RideStore.reassignJournal(file, new File(folder, "f0000000-0000-4000-8000-000000000000.csv"), other, other), label + ": its START names another scooter");
            RideStore.reassignJournal(copy, own);
            if (said) { undone++; check(Arrays.equals(Files.readAllBytes(copy.toPath()), bytes), label + ": written back, its own bytes"); }
        }
        check(compared == 5 && undone == 2, "five journals rewritten (two can be undone): " + compared + "/" + undone);
    }
    private static String digest(File file) throws IOException { return Base64.getEncoder().encodeToString(RideArchive.digest(file)); }

    /**
     * Replace everything whose safety copy fails part way (one of this phone's recordings can't be read; the copies run side
     * by side): nothing on the phone changed, no restore record or copy is left, and once the recording reads again the
     * same review restores. Process death at each boundary is BackupTransactionTest's.
     */
    private static void safetyCopyFails(File root, byte[] complete) throws Exception {
        BackupTestStore phone = BackupArchiveTest.phone(new File(root, "copy-fails"));
        for (int i = 0; i < 12; i++) phone.ride(C, 1752000000000L + i * 100000L, true, "Here " + i);
        Map<String, String> before = phone.fileHashes(); Map<String, Map<String, Object>> prefs = phone.preferences();
        BackupArchive.Prepared prepared = phone.stage(complete);
        // A folder named as a recording, there since before the review (so the restore's own check finds nothing changed).
        File blocked = new File(phone.files(), "phone-rides/" + UUID.randomUUID() + "-phone.csv");
        check(blocked.mkdirs(), "a folder where a recording should be");
        BackupArchive.Plan plan = BackupArchive.plan(phone, prepared, BackupTestStore.all(), true, Collections.<String, String>emptyMap());
        rejects(() -> BackupTransaction.apply(phone, plan), "a safety copy that can't read a recording refuses the restore");
        check(!new File(phone.work(), "transaction").exists(), "no restore record or safety copy is left");
        BackupTestStore.delete(blocked);
        check(phone.fileHashes().equals(before) && phone.preferences().equals(prefs), "nothing on the phone changed");
        BackupArchive.Plan again = BackupArchive.plan(phone, prepared, BackupTestStore.all(), true, Collections.<String, String>emptyMap());
        BackupTransaction.apply(phone, again);
        check(!phone.fileHashes().equals(before) && !new File(phone.work(), "transaction").exists(), "the retry restores and cleans up");
    }

    /**
     * A backup that turns out wrong part way through unpacking (an entry more than its list of contents holds), while
     * earlier files are still being synced beside it: opening refuses, and the stage is gone, nothing left running in it.
     */
    private static void unpackFailsCleanly(File root, byte[] complete) throws Exception {
        ByteArrayOutputStream plain = new ByteArrayOutputStream();
        AppDataArchive.decrypt(new ByteArrayInputStream(complete), plain, BackupTestStore.PASSWORD);
        ByteArrayOutputStream changed = new ByteArrayOutputStream();
        try (ZipInputStream in = new ZipInputStream(new ByteArrayInputStream(plain.toByteArray())); ZipOutputStream out = new ZipOutputStream(changed)) {
            byte[] last = null;
            for (ZipEntry entry; (entry = in.getNextEntry()) != null; ) {
                byte[] bytes = AppDataArchive.readBounded(in, 64 * 1024 * 1024);
                out.putNextEntry(new ZipEntry(entry.getName())); out.write(bytes); out.closeEntry();
                if (entry.getName().startsWith("files/rides/")) last = bytes;
            }
            out.putNextEntry(new ZipEntry("files/rides/" + UUID.randomUUID() + ".csv")); out.write(last); out.closeEntry();
        }
        byte[] hostile = BackupArchiveTest.encrypt(changed.toByteArray());
        BackupTestStore phone = new BackupTestStore(new File(root, "unpack-fails"));
        List<long[]> trail = trail(phone, hostile.length);
        rejects(() -> phone.stage(hostile), "an entry the backup doesn't list refuses it");
        phone.progress = RestoreProgress.NONE;
        File[] left = phone.work().listFiles();
        check(left == null || left.length == 0, "the stage is gone: " + (left == null ? "" : Arrays.toString(left)));
        check(trail.size() >= 2 && trail.get(trail.size() - 1)[0] == UNPACKING, "it failed while unpacking: " + steps(trail));
    }

    /**
     * An older (v1) full backup lists its sizes only inside what it unpacks, and AppDataArchive.extract reports nothing:
     * after decrypting, its unpacking is a step of its own without a total, so the bar moves on its own instead of holding
     * at a tenth (#1038 F01).
     */
    private static void olderBackupUnpacks(File root) throws Exception {
        File full = new File(FIXTURES, "full-v1.voltbackup");
        BackupTestStore phone = new BackupTestStore(new File(root, "v1-steps")); phone.sqliteProfiles.add(FIXTURE_PROFILE);
        List<long[]> trail = trail(phone, full.length());
        BackupArchive.Prepared prepared = phone.stage(full, "synthetic fixture password".toCharArray());
        RestoreProgress p = phone.progress; p.finish(); phone.progress = RestoreProgress.NONE;
        String seen = steps(trail);
        check(prepared.kind.equals("v1"), "the fixture is an older full backup");
        check(trail.size() >= 4 && trail.get(1)[0] == UNPACKING && trail.get(1)[1] == full.length() && trail.get(1)[2] == full.length()
                && trail.get(2)[0] == UNPACKING && trail.get(2)[2] == 0 && trail.get(2)[3] == UNCOUNTED && trail.get(3)[0] == RIDES,
                "an older backup: decrypting by the file's bytes, then unpacking without a total (a moving bar), then the checks: " + seen);
        check(near(p.now().fraction, 1.0), "the bar is full at the end");
        BackupArchive.discard(phone, prepared);
    }

    /**
     * A ride file (.voltrides) is unpacked and checked by RideArchive.stage before its sizes are known: Unpacking's words
     * show, without a total (a moving bar), and then its rides are counted (#1038 F02).
     */
    private static void rideFileUnpacks(File root) throws Exception {
        File rides = new File(FIXTURES, "rides-v1.voltrides");
        BackupTestStore phone = new BackupTestStore(new File(root, "ride-file-steps"));
        List<long[]> trail = trail(phone, rides.length());
        BackupArchive.Prepared prepared = phone.stage(rides, null);
        RestoreProgress p = phone.progress; p.finish(); phone.progress = RestoreProgress.NONE;
        String seen = steps(trail);
        List<Long> ids = new ArrayList<>(); for (long[] s : trail) ids.add(s[0]);
        check(prepared.kind.equals("rides"), "the fixture is a ride file");
        check(ids.equals(Arrays.asList((long) IDLE, (long) UNPACKING, (long) RIDES, (long) CHARGES)) && trail.get(1)[2] == 0 && trail.get(1)[3] == UNCOUNTED,
                "a ride file: unpacking (its words, no total), then its rides checked: " + seen);
        check(trail.get(2)[1] == prepared.rides.size() && trail.get(2)[2] == prepared.rides.size(), "each ride checked once: " + seen);
        BackupArchive.discard(phone, prepared);
    }

    /**
     * The review's comparison counts a ride or charge once it is compared, so the count never reads an item done while Volt
     * still reads it (#1038 F03). The comparison asks the store only for files(): a store that looks at the count each time
     * shows what the screen would while the first ride, and then the first charge, is compared.
     */
    private static void comparisonCountsAfter(File root, byte[] complete) throws Exception {
        BackupTestStore phone = BackupArchiveTest.phone(new File(root, "comparison-count"));
        BackupArchive.Prepared prepared = phone.stage(complete);
        Map<String, String> chosen = new LinkedHashMap<>(); chosen.put(A, C); chosen.put(B, C);
        List<long[]> trail = trail(phone, -1);
        RestoreProgress p = phone.progress;
        List<long[]> asked = Collections.synchronizedList(new ArrayList<long[]>());
        BackupArchive.Storage watched = (BackupArchive.Storage) Proxy.newProxyInstance(BackupArchive.Storage.class.getClassLoader(), new Class<?>[]{BackupArchive.Storage.class},
                (proxy, method, args) -> {
                    if (method.getName().equals("files")) { RestoreProgress.Now n = p.now(); asked.add(new long[]{n.step, n.done, n.total}); }
                    try { return method.invoke(phone, args); } catch (InvocationTargetException failure) { throw failure.getCause(); }
                });
        BackupArchive.plan(watched, prepared, BackupTestStore.all(), false, chosen);
        p.finish(); phone.progress = RestoreProgress.NONE;
        for (boolean charges : new boolean[]{false, true}) {
            List<BackupArchive.Recording> staged = charges ? prepared.charges : prepared.rides;
            int first = -1; for (int i = 0; i < staged.size() && first < 0; i++) if (staged.get(i).readable) first = i;
            long[] seen = null; for (long[] a : asked) if (a[0] == (charges ? CHARGES : RIDES)) { seen = a; break; }
            check(first >= 0 && seen != null && seen[1] == first && seen[2] == staged.size(), (charges ? "charges" : "rides")
                    + ": while the first readable one is compared, the count holds only those before it: " + (seen == null ? "not asked" : seen[1] + " of " + seen[2]) + ", expected " + first);
        }
        check(trail.get(2)[0] == RIDES && trail.get(2)[1] == prepared.rides.size() && trail.get(3)[0] == CHARGES && trail.get(3)[1] == prepared.charges.size(),
                "each item still counts once: " + steps(trail));
        BackupArchive.discard(phone, prepared);
    }

    /**
     * The safety copy counts each file's bytes as it writes them, not once the whole file is copied and synced, so one large
     * file moves the count too (#1038 F05). AppDataArchive.copyFile with the restore's progress is what BackupTransaction's
     * copies call: a whole copy counts its size once, and a copy cut short at its limit has counted the blocks it wrote.
     */
    private static void copyCountsAsItWrites(File root) throws Exception {
        byte[] bytes = new byte[3 * AppDataArchive.BLOCK + 123]; new Random(1038).nextBytes(bytes);
        File folder = new File(root, "copy-count"), from = new File(folder, "source.bin"), whole = new File(folder, "whole.bin"), cut = new File(folder, "cut.bin");
        check(folder.mkdirs(), "a folder for the copies");
        Files.write(from.toPath(), bytes);
        RestoreProgress p = new RestoreProgress(); p.step(SAFETY_COPY, 2L * bytes.length, BYTES);
        AppDataArchive.copyFile(from, whole, AppDataArchive.MAX_FILE_BYTES, p);
        check(p.now().done == bytes.length && Arrays.equals(Files.readAllBytes(whole.toPath()), bytes), "a whole copy counts its size once, every byte in place: " + p.now().done);
        rejects(() -> AppDataArchive.copyFile(from, cut, 2L * AppDataArchive.BLOCK, p), "a copy over its limit is refused");
        check(p.now().done == bytes.length + 2L * AppDataArchive.BLOCK, "cut short after two blocks, it counted the two it wrote, as it wrote them: " + p.now().done);
        check(!cut.exists(), "and left no half file");
    }

    /**
     * After the last added file, Saving goes on without a count until the restore commits, so the bar is never full while
     * the readings history, settings and last syncs are still being written (#1038 F06). Stopped at its last boundary
     * (the commit), the restore rolls back; the bar there is still short of full.
     */
    private static void savingUntilCommit(File root, byte[] complete) throws Exception {
        BackupTestStore phone = BackupArchiveTest.phone(new File(root, "saving-until-commit"));
        BackupArchive.Prepared prepared = phone.stage(complete);
        Map<String, String> chosen = new LinkedHashMap<>(); chosen.put(A, C); chosen.put(B, C);
        BackupArchive.Plan plan = BackupArchive.plan(phone, prepared, BackupTestStore.all(), false, chosen);
        check(!plan.additions.isEmpty(), "the restore adds files (the case under test)");
        Map<String, String> before = phone.fileHashes();
        List<long[]> trail = trail(phone, -1);
        RestoreProgress p = phone.progress;
        phone.failStep = "commit";
        rejects(() -> BackupTransaction.apply(phone, plan), "a restore stopped at its commit fails");
        RestoreProgress.Now n = p.now(); phone.progress = RestoreProgress.NONE;
        check(n.step == SAVING && n.total <= 0 && !n.counted() && n.fraction < 1,
                "at the commit, Saving has no count and the bar is short of full: " + n.fraction + " (" + n.done + "/" + n.total + ") after " + steps(trail));
        long[] counted = trail.get(trail.size() - 1);
        check(counted[0] == SAVING && counted[1] == plan.additions.size() && counted[2] == plan.additions.size() && counted[3] == ITEMS,
                "every added file counted before that: " + steps(trail));
        check(phone.fileHashes().equals(before) && !new File(phone.work(), "transaction").exists(), "the restore rolled back");
    }
}
