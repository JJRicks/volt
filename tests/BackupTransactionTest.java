package com.jjricks.volt;

import java.io.*;
import java.nio.file.*;
import java.util.*;

/** Fault injection and process death at every restore boundary, rollback and startup recovery. */
public final class BackupTransactionTest {
    private static int checks;
    private static void check(boolean condition, String message) { checks++; if (!condition) throw new AssertionError(message); }
    private interface Action { void run() throws Exception; }
    private static void rejects(Action action, String message) throws Exception { checks++; try { action.run(); throw new AssertionError(message); } catch (IOException expected) { } }
    private static final String C = BackupArchiveTest.C;

    public static void main(String[] args) throws Exception {
        File root = Files.createTempDirectory("volt-backup-transaction-").toFile();
        try {
            BackupTestStore source = BackupTestStore.rich(new File(root, "source"));
            byte[] complete = source.export(BackupTestStore.all());
            BackupTestStore template = BackupArchiveTest.phone(new File(root, "template"));
            BackupTestStore probe = copy(template, new File(root, "probe"));
            probe.restore(complete, BackupTestStore.all(), false, BackupArchive.SKIP);
            List<String> boundaries = new ArrayList<>();
            for (String event : probe.events) if (!event.startsWith("sync:") && !event.startsWith("prefs:")) boundaries.add(event);
            check(boundaries.indexOf("snapshot") < boundaries.indexOf("active") && boundaries.indexOf("active") < boundaries.indexOf("database") && boundaries.indexOf("live-sync") < boundaries.indexOf("commit") && boundaries.get(0).equals("build"), "boundaries run in order: " + boundaries);
            int moves = 0; for (String b : boundaries) if (b.startsWith("move:")) moves++;
            check(moves == 9, "every added file is its own boundary: " + boundaries);
            for (String mode : new String[]{"merge", "replace"}) {
                List<String> points = new ArrayList<>(boundaries);
                if (mode.equals("replace")) { BackupTestStore replace = copy(template, new File(root, "probe-replace")); replace.restore(complete, BackupTestStore.all(), true, null);
                    points.clear(); for (String event : replace.events) if (!event.startsWith("sync:") && !event.startsWith("prefs:")) points.add(event); }
                for (String point : points) {
                    if (point.equals("cleanup")) continue;
                    fault(root, template, complete, mode, point, false);
                    fault(root, template, complete, mode, point, true);
                }
                Set<String> touched = plan(copy(template, new File(root, "touched-" + mode)), complete, mode).preferences.keySet();
                check(touched.size() >= (mode.equals("replace") ? 4 : 2), mode + " touches several namespaces: " + touched);
                for (String namespace : touched) { prefsFault(root, template, complete, mode, namespace, false); prefsFault(root, template, complete, mode, namespace, true); }
            }
            cleanupFailure(root, template, complete);
            failingRollback(root, template, complete);
            syncFailure(root, template, complete);
            legacyTransaction(root, template, complete);
            lowStorage(root, template, complete);
            changedAfterReview(root, template, complete);
            recordingsAfterReview(root, template, complete);
            cancel(root, template, complete);
            unrelatedFile(root, template, complete);
            System.out.println("BackupTransactionTest: " + checks + " checks passed (failure and process death at every boundary, rollback, repeated and v1 recovery, low storage, cancel)");
        } finally { AppDataArchive.deleteTree(root); }
    }

    static BackupTestStore copy(BackupTestStore template, File to) throws IOException { BackupArchiveTest.copyTree(template.root, to); BackupTestStore s = new BackupTestStore(to); s.fast = true; return s; }
    private static int counter;
    private static Map<String, Object> state(BackupTestStore store) throws IOException { Map<String, Object> r = new LinkedHashMap<>(); r.put("prefs", store.preferences()); r.put("files", store.fileHashes()); return r; }
    private static BackupArchive.Plan plan(BackupTestStore store, byte[] bytes, String mode) throws IOException {
        return store.plan(store.stage(bytes), BackupTestStore.all(), mode.equals("replace"), BackupArchive.SKIP);
    }

    private static void fault(File root, BackupTestStore template, byte[] complete, String mode, String point, boolean crash) throws Exception {
        BackupTestStore store = copy(template, new File(root, "fault-" + (counter++)));
        Map<String, Object> before = state(store);
        BackupArchive.Plan plan = plan(store, complete, mode);
        if (crash) store.crashStep = point; else store.failStep = point;
        boolean committed = point.equals("cleanup");
        try { BackupTransaction.apply(store, plan); check(committed, mode + " " + point + " fault must not report success"); }
        catch (IOException failure) { check(!crash, mode + " failure at " + point + " is reported"); check(state(store).equals(before), mode + " failure at " + point + " rolls back to the previous data"); check(!new File(store.work(), "transaction").exists(), mode + " failure at " + point + " leaves no transaction");
            BackupArchive.discard(store, plan.prepared); check(!BackupTransaction.needsRecovery(store), mode + " failure at " + point + " leaves no private data once dismissed"); }
        catch (BackupTestStore.Crash death) {
            check(crash, "crash only when injected");
            // A new process: recovery runs before any store opens.
            BackupTestStore reopened = new BackupTestStore(store.root);
            boolean rolledBack = BackupTransaction.recover(reopened);
            check(rolledBack == (!point.equals("build") && !point.equals("snapshot")), mode + " recovery after death at " + point + " reports a rollback only once live data may have changed");
            check(state(reopened).equals(before), mode + " process death at " + point + " recovers the previous data");
            check(!BackupTransaction.recover(reopened) && !BackupTransaction.needsRecovery(reopened), mode + " recovery after " + point + " is complete and repeatable");
        }
    }
    private static void prefsFault(File root, BackupTestStore template, byte[] complete, String mode, String namespace, boolean crash) throws Exception {
        BackupTestStore store = copy(template, new File(root, "prefs-" + (counter++)));
        Map<String, Object> before = state(store);
        BackupArchive.Plan plan = plan(store, complete, mode);
        check(plan.preferences.containsKey(namespace), mode + " plan touches " + namespace);
        if (crash) store.crashPrefsAt = namespace; else store.failPrefsAt = namespace;
        try { BackupTransaction.apply(store, plan); throw new AssertionError("preference fault must fail"); }
        catch (IOException failure) { check(!crash && state(store).equals(before), mode + " failed " + namespace + " commit rolls every namespace and file back"); }
        catch (BackupTestStore.Crash death) {
            BackupTestStore reopened = new BackupTestStore(store.root);
            check(crash && BackupTransaction.recover(reopened) && state(reopened).equals(before), mode + " death after committing " + namespace + " recovers every namespace");
        }
    }
    private static void cleanupFailure(File root, BackupTestStore template, byte[] complete) throws Exception {
        BackupTestStore store = copy(template, new File(root, "cleanup"));
        BackupArchive.Plan plan = plan(store, complete, "merge"); store.failStep = "cleanup";
        BackupTransaction.apply(store, plan);
        Map<String, Object> after = state(store);
        check(BackupTransaction.needsRecovery(store) && new File(store.work(), "transaction/state").isFile(), "a committed restore keeps its record if cleanup fails");
        check(!BackupTransaction.recover(store) && state(store).equals(after) && !BackupTransaction.needsRecovery(store), "startup removes a committed transaction without rolling back");
    }
    private static void failingRollback(File root, BackupTestStore template, byte[] complete) throws Exception {
        BackupTestStore store = copy(template, new File(root, "failing-rollback"));
        Map<String, Object> before = state(store);
        BackupArchive.Plan plan = plan(store, complete, "merge"); store.failPrefsAlways = true;
        rejects(() -> BackupTransaction.apply(store, plan), "failed apply with failed rollback is reported");
        check(new File(store.work(), "transaction/state").isFile(), "a failed rollback keeps the snapshot");
        rejects(() -> BackupTransaction.recover(store), "recovery fails while the fault persists");
        check(new File(store.work(), "transaction/previous/prefs.bin").isFile(), "a failed recovery keeps the snapshot");
        rejects(() -> BackupArchive.stage(store, new ByteArrayInputStream(complete), BackupTestStore.PASSWORD), "no new restore starts before recovery");
        store.failPrefsAlways = false;
        check(BackupTransaction.recover(store) && state(store).equals(before), "a later startup finishes the rollback");
    }
    private static void syncFailure(File root, BackupTestStore template, byte[] complete) throws Exception {
        for (String folder : new String[]{"no_backup/app-data-transfer/transaction", "files/rides", "databases", "files"}) {
            BackupTestStore store = copy(template, new File(root, "sync-" + (counter++)));
            Map<String, Object> before = state(store);
            BackupArchive.Plan plan = plan(store, complete, "merge"); store.failSync = folder;
            rejects(() -> BackupTransaction.apply(store, plan), "a failed directory sync of " + folder + " is never success");
            BackupArchive.discard(store, plan.prepared);
            check(state(store).equals(before) && !BackupTransaction.needsRecovery(store), "a failed directory sync of " + folder + " rolls back");
        }
    }
    /** A transaction left by Volt 1.3.1 (no scope) is still rolled back by the version 1 rules. */
    private static void legacyTransaction(File root, BackupTestStore template, byte[] complete) throws Exception {
        BackupTestStore store = copy(template, new File(root, "legacy-transaction"));
        Map<String, Object> before = state(store);
        File fixture = new File("tests/fixtures/legacy/full-v1.voltbackup");
        AppDataArchive.Prepared v1;
        try (InputStream in = new FileInputStream(fixture)) { v1 = AppDataArchive.stage(store, in, "synthetic fixture password".toCharArray()); }
        store.crashPrefsAt = "app_settings";
        try { AppDataArchive.apply(store, v1); throw new AssertionError("crash expected"); } catch (BackupTestStore.Crash expected) { }
        check(new File(store.work(), "transaction/state").isFile() && !new File(store.work(), "transaction/scope.bin").exists(), "an interrupted 1.3.1 restore left its transaction");
        BackupTestStore reopened = new BackupTestStore(store.root);
        check(BackupTransaction.recover(reopened) && state(reopened).equals(before) && !BackupTransaction.needsRecovery(reopened), "a version 1 transaction is rolled back over every root and namespace");
        File stray = new File(store.work(), "transaction/scope.bin"); stray.getParentFile().mkdirs(); Files.write(stray.toPath(), new byte[]{1});
        rejects(() -> AppDataArchive.recover(store), "version 1 recovery never interprets a category transaction");
        AppDataArchive.deleteTree(stray.getParentFile());
    }
    private static void lowStorage(File root, BackupTestStore template, byte[] complete) throws Exception {
        BackupTestStore store = copy(template, new File(root, "low-storage"));
        Map<String, Object> before = state(store);
        BackupArchive.Prepared prepared = store.stage(complete);
        BackupArchive.Plan plan = store.plan(prepared, BackupTestStore.all(), false, BackupArchive.SKIP);
        store.usable = BackupTransaction.MARGIN;
        try { BackupTransaction.apply(store, plan); throw new AssertionError("low storage must refuse"); }
        catch (IOException refused) { check(refused.getMessage().equals("Not enough free storage"), "low storage is refused with a short message"); }
        check(state(store).equals(before) && !prepared.consumed && !new File(store.work(), "transaction").exists(), "low storage is refused before any mutation, keeping the reviewed file");
        store.usable = Long.MAX_VALUE; BackupTransaction.apply(store, plan);
        check(!state(store).equals(before), "the same review applies once space is free");
    }
    private static void changedAfterReview(File root, BackupTestStore template, byte[] complete) throws Exception {
        BackupTestStore store = copy(template, new File(root, "changed"));
        BackupArchive.Plan plan = plan(store, complete, "merge");
        store.put("app_settings", "last_page", "stats");
        try { BackupTransaction.apply(store, plan); throw new AssertionError("changed data must refuse"); }
        catch (IOException refused) { check(refused.getMessage().equals("Saved data changed. Review again."), "data changed since the preview is refused"); }
        check("dark".equals(store.preferences().get("app_settings").get("theme")), "nothing applied after a stale review");
        rejects(() -> BackupTransaction.apply(store, null), "no restore without a review");
    }
    /**
     * Replace everything removes every recording here, so its review describes the recordings folders it saw (A3, 2.0.8;
     * review of #716): a ride finished, or a ride or charge still being written, between the review and the tap gets a
     * fresh review and loses nothing; an unchanged phone applies; a merge, which removes nothing, still applies and keeps it.
     */
    private static void recordingsAfterReview(File root, BackupTestStore template, byte[] complete) throws Exception {
        // A ride finished between the review and the tap.
        BackupTestStore finished = copy(template, new File(root, "ride-after-review"));
        BackupArchive.Plan plan = plan(finished, complete, "replace");
        Map<String, Object> before = state(finished);
        String late = finished.ride(C, 1750500000000L, true, "Finished after the review");
        Map<String, Object> withRide = state(finished);
        check(!withRide.equals(before), "the new ride is on the phone (the case under test)");
        refusedAsChanged(finished, plan, "a ride finished after the Replace everything review");
        check(state(finished).equals(withRide) && new File(finished.files(), "rides/" + late + ".csv").isFile(), "the ride finished after the review is kept and nothing is replaced");
        BackupArchive.Plan fresh = finished.plan(plan.prepared, BackupTestStore.all(), true, null);
        check(!fresh.same(plan), "the fresh review differs from the stale one");
        BackupTransaction.apply(finished, fresh);
        check(!new File(finished.files(), "rides/" + late + ".csv").exists(), "a fresh review that saw the ride replaces it, as approved");
        // A ride still being written (its journal grows) and a charge being recorded (.active) after the review.
        BackupTestStore growing = copy(template, new File(root, "ride-growing"));
        BackupArchive.Plan stale = plan(growing, complete, "replace");
        File journal = new File(growing.files(), "rides").listFiles()[0];
        long length = journal.length(), date = journal.lastModified();
        try (FileOutputStream out = new FileOutputStream(journal, true)) { out.write("\n".getBytes("UTF-8")); }
        journal.setLastModified(date);
        Map<String, Object> grown = state(growing);
        refusedAsChanged(growing, stale, "a ride journal written to after the review");
        check(journal.length() == length + 1 && state(growing).equals(grown), "the journal written after the review is untouched");
        BackupTestStore charging = copy(template, new File(root, "charge-active"));
        BackupArchive.Plan beforeCharge = plan(charging, complete, "replace");
        String active = charging.charge(C, 1750600000000L, true);
        refusedAsChanged(charging, beforeCharge, "a charge recording started after the review");
        check(new File(charging.files(), "charge-recordings/" + active + ".active").isFile(), "the charge being recorded is kept");
        BackupTestStore unfinished = copy(template, new File(root, "ride-unfinished"));
        BackupArchive.Plan beforeStart = plan(unfinished, complete, "replace");
        String open = new RideStore(new File(unfinished.files(), "rides")).start(C, "Still riding", 1750700000000L, 1750700000000L / 7);
        refusedAsChanged(unfinished, beforeStart, "a ride recording started after the review");
        check(new File(unfinished.files(), "rides/" + open + ".csv").isFile(), "the ride being recorded is kept");
        // Unchanged folders: the reviewed Replace everything applies.
        BackupTestStore unchanged = copy(template, new File(root, "recordings-unchanged"));
        BackupArchive.Plan same = plan(unchanged, complete, "replace");
        BackupTransaction.apply(unchanged, same);
        check(BackupArchive.profiles(unchanged.preferences()).size() == 2, "an unchanged phone applies the reviewed Replace everything");
        // A merge removes nothing: a ride finished after its review still applies, and the ride stays.
        BackupTestStore merge = copy(template, new File(root, "merge-ride-after-review"));
        BackupArchive.Plan merging = plan(merge, complete, "merge");
        String kept = merge.ride(C, 1750800000000L, false, "Finished during a merge review");
        BackupTransaction.apply(merge, merging);
        check(new File(merge.files(), "rides/" + kept + ".csv").isFile(), "a merge keeps a ride finished after its review");
    }
    private static void refusedAsChanged(BackupTestStore store, BackupArchive.Plan plan, String what) throws Exception {
        checks++;
        try { BackupTransaction.apply(store, plan); throw new AssertionError(what + " must refuse the stale Replace everything"); }
        catch (BackupException refused) { check(refused.code() == BackupException.Code.CHANGED && refused.getMessage().equals("Saved data changed. Review again."), what + " asks for a fresh review: " + refused.getMessage()); }
        check(!new File(store.work(), "transaction").exists() && plan.prepared.directory.isDirectory(), what + ": refused before any change, the file still staged");
    }
    private static void cancel(File root, BackupTestStore template, byte[] complete) throws Exception {
        BackupTestStore store = copy(template, new File(root, "cancel"));
        BackupArchive.Prepared prepared = store.stage(complete);
        check(BackupTransaction.needsRecovery(store), "decrypted staging is private recovery data");
        BackupArchive.discard(store, prepared);
        check(!prepared.directory.exists() && !BackupTransaction.needsRecovery(store), "cancel removes decrypted staging");
        rejects(() -> store.plan(prepared, BackupTestStore.all(), false, BackupArchive.SKIP), "a cancelled file cannot be reviewed");
        BackupArchive.Prepared orphan = store.stage(complete);
        check(!BackupTransaction.recover(store) && !orphan.directory.exists(), "startup removes staging left by process death");
        BackupArchive.Plan plan = plan(store, complete, "merge"); BackupTransaction.apply(store, plan);
        rejects(() -> BackupTransaction.apply(store, plan), "an applied review cannot replay");
        File unexpected = new File(store.work(), "surprise"); store.work().mkdirs(); Files.write(unexpected.toPath(), new byte[]{1});
        rejects(() -> BackupTransaction.recover(store), "unexpected recovery files block startup");
        unexpected.delete();
    }
    /** Rollback removes only files whose identity matches what the restore installed. */
    private static void unrelatedFile(File root, BackupTestStore template, byte[] complete) throws Exception {
        BackupTestStore store = copy(template, new File(root, "unrelated"));
        BackupArchive.Plan plan = plan(store, complete, "merge");
        String first = plan.additions.get(0);
        store.crashStep = "move:" + first;
        try { BackupTransaction.apply(store, plan); throw new AssertionError("crash expected"); } catch (BackupTestStore.Crash expected) { }
        File installed = new File(store.files(), first);
        check(installed.isFile(), "the first addition was installed before the crash");
        // A different file (new identity) now holds that name, as if another writer created it.
        File other = new File(installed.getPath() + ".other"); Files.write(other.toPath(), "unrelated file".getBytes("UTF-8"));
        Files.move(other.toPath(), installed.toPath(), StandardCopyOption.REPLACE_EXISTING);
        BackupTestStore reopened = new BackupTestStore(store.root);
        check(BackupTransaction.recover(reopened) && new String(Files.readAllBytes(installed.toPath()), "UTF-8").equals("unrelated file"), "an unrelated file at an added path survives rollback");
    }
}
