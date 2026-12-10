package com.jjricks.volt;

import java.io.*;
import java.nio.charset.StandardCharsets;
import java.nio.file.*;
import java.util.*;

/** Restore planning: scooter resolution, merge rules and duplicate protection, all synthetic. */
public final class BackupPlanTest {
    private static int checks;
    private static void check(boolean condition, String message) { checks++; if (!condition) throw new AssertionError(message); }
    private interface Action { void run() throws Exception; }
    private static void rejects(Action action, String message) throws Exception { checks++; try { action.run(); throw new AssertionError(message); } catch (IOException expected) { } }
    private static final String A = BackupTestStore.A, B = BackupTestStore.B, C = BackupArchiveTest.C;
    private static Set<String> set(String... values) { return new LinkedHashSet<>(Arrays.asList(values)); }

    public static void main(String[] args) throws Exception {
        File root = Files.createTempDirectory("volt-backup-plan-").toFile();
        try {
            BackupTestStore source = BackupTestStore.rich(new File(root, "source"));
            byte[] complete = source.export(BackupTestStore.all());
            resolution(root, complete);
            scooterOnlyDestinations(root);
            damagedDestination(root, complete);
            merges(root, source, complete);
            duplicates(root, source);
            sharedDestination(root, complete);
            freshInstall(root, source);
            chargeLimit(root);
            refusedChargeId(root);
            noScooterLayout(root, source);
            modelEvidence(root);
            homeStyle(root, source);
            estimateTip(root);
            replaceAfterAddPreview(root, source, complete);
            keptCopyFails(root, complete);
            rideRewriteFails(root, complete);
            matchedOnce(root, complete);
            startPastFirstRecords(root);
            keyTiesOntoOneProfile(root);
            replaceInstallFailsPartway(root, source, complete);
            copyCutShortIsRemoved(root);
            noRideThisPhoneHasIsWritten(root, complete);
            oneCopyOfEachRide(root, source, complete);
            noRoomRefusedBeforeAnyWrite(root, complete);
            journalVoltDidntWriteIsKeptAside(root);
            writeBackFailsPartway(root, source, complete);
            retryBackToOwnScooterChecksRoom(root);
            replaceRetryCountsOnlyWhatsLeft(root);
            unusualJournalsReserved(root);
            failedMarkLeavesNoCopy(root, complete);
            outOfSpaceIsRefusedForSpace();
            System.out.println("BackupPlanTest: " + checks + " checks passed (profile resolution, merge rules, UUID and clock duplicates, shared destinations, fresh install, charge limit, no-scooter layout, model evidence fields, Home style, estimate tip, Replace after an Add preview, one copy of each ride a review writes)");
        } finally { AppDataArchive.deleteTree(root); }
    }

    /** The backup's recordings below files/, by relative path, as RideArchive digests (BackupTestStore.fileHashes without the database). */
    private static Map<String, String> recordingHashes(BackupTestStore store) throws IOException { Map<String, String> r = store.fileHashes(); r.remove("database"); return r; }
    private static Map<String, String> stagedHashes(BackupArchive.Prepared prepared) throws IOException {
        Map<String, String> result = new TreeMap<>();
        for (String folder : new String[]{"rides", "phone-rides", "charge-recordings"}) {
            File[] list = new File(prepared.data, "files/" + folder).listFiles();
            if (list != null) for (File f : list) result.put(folder + "/" + f.getName(), Base64.getEncoder().encodeToString(RideArchive.digest(f)));
        }
        return result;
    }
    /**
     * Replace everything after an Add preview of the same file (A3, 2.0.8; review of #716): planning the Add re-associates
     * the staged journals of a mapped scooter in place, and Replace everything planned on that stage must still install the
     * backup's files as they were (bytes, scooter and a charge's date). An Add back onto the backup's own scooter after a
     * mapped preview gets the backup's own bytes too.
     */
    private static void replaceAfterAddPreview(File root, BackupTestStore source, byte[] complete) throws Exception {
        Map<String, String> backup = recordingHashes(source);
        BackupTestStore phone = BackupArchiveTest.phone(new File(root, "add-then-replace"));
        BackupArchive.Prepared prepared = phone.stage(complete);
        Map<String, String> pristine = stagedHashes(prepared);
        Map<String, Long> dates = new TreeMap<>();
        for (File f : new File(prepared.data, "files/charge-recordings").listFiles()) dates.put(f.getName(), f.lastModified());
        Map<String, String> chosen = new LinkedHashMap<>(); chosen.put(A, C); chosen.put(B, C);
        BackupArchive.Plan add = BackupArchive.plan(phone, prepared, BackupTestStore.all(), false, chosen);
        check(add.lines.contains("“Fold UT5” → Phone UT5"), "the Add preview maps the backup's scooter onto this phone's: " + add.lines);
        check(!stagedHashes(prepared).equals(pristine), "the Add preview re-associated staged journals (the case under test)");
        BackupArchive.Plan replace = BackupArchive.plan(phone, prepared, BackupTestStore.all(), true, Collections.<String, String>emptyMap());
        check(stagedHashes(prepared).equals(pristine), "Replace everything plans on the backup's files as they were, not the Add preview's");
        for (File f : new File(prepared.data, "files/charge-recordings").listFiles()) check(dates.get(f.getName()) == f.lastModified(), "a charge keeps its date through the preview: " + f.getName());
        BackupTransaction.apply(phone, replace);
        check(recordingHashes(phone).equals(backup), "Replace everything after an Add preview installs exactly the backup's recordings: " + recordingHashes(phone).keySet());
        int forA = 0, forB = 0, other = 0;
        for (RideStore.Summary ride : new RideStore(new File(phone.files(), "rides")).list()) if (ride.scooterId.equals(A)) forA++; else if (ride.scooterId.equals(B)) forB++; else other++;
        check(forA == 2 && forB == 1 && other == 0, "every ride stays with the backup's own scooter, none on the preview's mapped one: " + forA + "/" + forB + "/" + other);
        BackupTestStore again = BackupArchiveTest.phone(new File(root, "add-then-own"));
        BackupArchive.Prepared second = again.stage(complete);
        Map<String, String> own = stagedHashes(second);
        BackupArchive.plan(again, second, BackupTestStore.all(), false, chosen);
        // The backup's Spare (B) is not on this phone, so it can be added under its own ID; its Fold UT5 (A) is this phone's
        // scooter by serial and is left out here.
        Map<String, String> back = new LinkedHashMap<>(); back.put(A, BackupArchive.SKIP); back.put(B, B);
        Map<String, String> spare = new TreeMap<>(), ownSpare = new TreeMap<>(), now = stagedHashes(second);
        for (BackupArchive.Recording r : second.rides) if (r.profile.equals(B)) spare.put(r.path, own.get(r.path));
        for (BackupArchive.Recording r : second.charges) if (r.profile.equals(B)) spare.put(r.path, own.get(r.path));
        check(spare.size() == 2, "the Spare has one ride and one charge in the backup: " + spare.keySet());
        for (String path : spare.keySet()) check(!now.get(path).equals(spare.get(path)), "the mapped preview rewrote the Spare's " + path);
        BackupArchive.Plan mine = BackupArchive.plan(again, second, BackupTestStore.all(), false, back);
        now = stagedHashes(second); for (String path : spare.keySet()) ownSpare.put(path, now.get(path));
        check(ownSpare.equals(spare), "an Add back onto the backup's own scooter after a mapped preview stages the backup's own bytes");
        check(BackupArchive.plan(again, second, BackupTestStore.all(), false, back).same(mine), "planning that Add again changes nothing");
        BackupArchive.plan(again, second, BackupTestStore.all(), true, Collections.<String, String>emptyMap());
        BackupArchive.Plan mapped = BackupArchive.plan(again, second, BackupTestStore.all(), false, chosen);
        BackupTransaction.apply(again, mapped);
        int onC = 0; for (RideStore.Summary ride : new RideStore(new File(again.files(), "rides")).list()) if (ride.scooterId.equals(C)) onC++;
        check(onC == 4, "a mapped Add after a Replace preview still lands on the chosen scooter: " + onC);
    }

    /**
     * A merge plan's copy of a journal it is about to re-associate fails part way (no space, on a phone): the partial copy
     * goes at once, so it holds no space while the rider retries in the same session (council P3 on #966), the journal is
     * left as the backup held it, and the retry plans and later Replace everything still installs the backup's own files.
     * The failure here is a folder in the partial copy's place, which no copy can write over. Since 2.0.9 only a charge
     * is copied (a ride's journal moves aside instead: rideRewriteFails), so the charge's copy fails here.
     */
    private static void keptCopyFails(File root, byte[] complete) throws Exception {
        BackupTestStore phone = BackupArchiveTest.phone(new File(root, "kept-copy-fails"));
        BackupArchive.Prepared prepared = phone.stage(complete);
        Map<String, String> pristine = stagedHashes(prepared);
        String path = null; for (BackupArchive.Recording r : prepared.charges) if (r.profile.equals(A) && r.readable) { path = r.path; break; }
        check(path != null, "the backup holds a readable charge on A");
        File partial = new File(prepared.directory, "originals/" + path + ".partial");
        BackupTestStore.file(new File(partial, "blocker"), "a copy cut short");
        Map<String, String> chosen = new LinkedHashMap<>(); chosen.put(A, C); chosen.put(B, C);
        rejects(() -> BackupArchive.plan(phone, prepared, BackupTestStore.all(), false, chosen), "a failed copy fails the plan before the journal is rewritten");
        check(!partial.exists(), "the partial copy is removed when the copy fails");
        check(stagedHashes(prepared).get(path).equals(pristine.get(path)), "the journal whose copy failed is still the backup's");
        BackupArchive.Plan retry = BackupArchive.plan(phone, prepared, BackupTestStore.all(), false, chosen);
        check(retry.lines.contains("“Fold UT5” → Phone UT5") && new File(prepared.directory, "originals/" + path).isFile(), "the retry plans and keeps the copy");
        BackupArchive.plan(phone, prepared, BackupTestStore.all(), true, Collections.<String, String>emptyMap());
        check(stagedHashes(prepared).equals(pristine), "Replace everything after the retry plans on the backup's own files");
        BackupArchive.discard(phone, prepared);
    }

    /**
     * A merge plan rewriting a ride's journal for another scooter fails part way (2.0.9: the journal moved aside as the
     * kept original, then is written again from it): the plan refuses, the journal is back in its place as the backup held
     * it (same bytes, nothing kept aside for it), the retry plans, and Replace everything still installs the backup's own
     * files. The failure here is a folder in the rewrite's temporary file's place. Since #1042 r1 F03's port the retry
     * keeps no copy of a journal Volt wrote (writing it back gives its bytes): an empty `.written` mark says so.
     */
    private static void rideRewriteFails(File root, byte[] complete) throws Exception {
        BackupTestStore phone = BackupArchiveTest.phone(new File(root, "ride-rewrite-fails"));
        BackupArchive.Prepared prepared = phone.stage(complete);
        Map<String, String> pristine = stagedHashes(prepared);
        String path = null; for (BackupArchive.Recording r : prepared.rides) if (r.profile.equals(A)) { path = r.path; break; }
        // The rewrite's temporary file sits beside the kept original (RideStore.reassignJournal(source, destination, profile)).
        File journal = new File(prepared.data, "files/" + path), blocker = new File(prepared.directory, "originals/" + path + ".mapping");
        BackupTestStore.file(new File(blocker, "blocker"), "a rewrite that can't start");
        Map<String, String> chosen = new LinkedHashMap<>(); chosen.put(A, C); chosen.put(B, C);
        rejects(() -> BackupArchive.plan(phone, prepared, BackupTestStore.all(), false, chosen), "a failed rewrite fails the plan");
        check(journal.isFile() && Base64.getEncoder().encodeToString(RideArchive.digest(journal)).equals(pristine.get(path)), "the journal whose rewrite failed is back as the backup held it");
        check(!new File(prepared.directory, "originals/" + path).exists(), "nothing is kept aside for a journal that went back");
        BackupTestStore.delete(blocker);
        BackupArchive.Plan retry = BackupArchive.plan(phone, prepared, BackupTestStore.all(), false, chosen);
        check(retry.lines.contains("“Fold UT5” → Phone UT5") && !new File(prepared.directory, "originals/" + path).exists()
                && new File(prepared.directory, "originals/" + path + ".written").isFile(), "the retry plans and marks the journal written, keeping no second copy");
        check(RideStore.inspectJournal(journal).scooterId.equals(C), "the retry names the chosen scooter");
        BackupArchive.plan(phone, prepared, BackupTestStore.all(), true, Collections.<String, String>emptyMap());
        check(stagedHashes(prepared).equals(pristine), "Replace everything after the retry plans on the backup's own files");
        BackupArchive.discard(phone, prepared);
    }

    /**
     * Each journal a merge sends to another scooter is rewritten once (2.0.9): the restore's own check that nothing changed
     * since the review (BackupTransaction plans again) found the journals already named for their scooter and rewrote
     * every one again, as long as the first time. A rewrite writes a new file, so a journal not rewritten keeps its
     * identity. A review mapped elsewhere, and one mapped back, still give the backup's bytes for that scooter.
     */
    private static void matchedOnce(File root, byte[] complete) throws Exception {
        BackupTestStore phone = BackupArchiveTest.phone(new File(root, "matched-once"));
        BackupArchive.Prepared prepared = phone.stage(complete);
        Map<String, String> pristine = stagedHashes(prepared);
        Map<String, String> chosen = new LinkedHashMap<>(); chosen.put(A, C); chosen.put(B, C);
        BackupArchive.Plan first = BackupArchive.plan(phone, prepared, BackupTestStore.all(), false, chosen);
        Map<String, String> identities = new TreeMap<>(), rewritten = stagedHashes(prepared);
        for (BackupArchive.Recording r : prepared.rides) identities.put(r.path, RideArchive.identity(new File(prepared.data, "files/" + r.path)));
        for (BackupArchive.Recording r : prepared.charges) identities.put(r.path, RideArchive.identity(new File(prepared.data, "files/" + r.path)));
        BackupArchive.Plan again = BackupArchive.plan(phone, prepared, BackupTestStore.all(), false, chosen);
        check(again.same(first) && stagedHashes(prepared).equals(rewritten), "planning again changes nothing");
        for (Map.Entry<String, String> e : identities.entrySet())
            check(RideArchive.identity(new File(prepared.data, "files/" + e.getKey())).equals(e.getValue()), "planning again rewrites no journal: " + e.getKey());
        // Applying plans once more first; nothing is rewritten there either, and every ride lands on C.
        BackupArchive.Prepared copy = phone.copyStage(prepared);
        BackupArchive.Plan copied = BackupArchive.plan(phone, copy, BackupTestStore.all(), false, chosen);
        BackupTransaction.apply(phone, copied);
        int onC = 0; for (RideStore.Summary ride : new RideStore(new File(phone.files(), "rides")).list()) if (ride.scooterId.equals(C)) onC++;
        check(onC == 4, "every restored ride lands on the chosen scooter: " + onC);
        // Replace everything planned on a copy of this mapped stage: the backup's own bytes come back.
        BackupTestStore fresh = new BackupTestStore(new File(root, "matched-once-fresh"));
        BackupArchive.Prepared moved = fresh.copyStage(prepared);
        BackupArchive.plan(fresh, moved, BackupTestStore.all(), true, Collections.<String, String>emptyMap());
        check(stagedHashes(moved).equals(pristine), "Replace everything plans on the backup's own bytes after a mapped review");
        BackupArchive.discard(fresh, moved); BackupArchive.discard(phone, prepared);
    }

    /**
     * A ride whose START comes after a few records Volt's reader skips (a journal Volt didn't write; RideStore.start reads
     * only the first four records), merged onto another scooter: staging reads the whole journal and accepts it, and so
     * does the review, which names this phone's scooter once and reads it whole again next time (#1038 F04).
     */
    private static void startPastFirstRecords(File root) throws Exception {
        BackupTestStore source = new BackupTestStore(new File(root, "late-start-source"));
        Map<String, Map<String, Object>> prefs = BackupTestStore.empty();
        prefs.get("profiles").put("items", "[" + BackupTestStore.profileItem(A, "Fold UT5", "ABCDEF012345", "SERIAL-A") + "]");
        source.write(prefs);
        String id = source.ride(A, 1762000000000L, false, "Late start");
        File journal = new File(source.files(), "rides/" + id + ".csv");
        String text = new String(Files.readAllBytes(journal.toPath()), StandardCharsets.UTF_8), skipped = "2,NOTE,,0,0,,,,,,,,,,\n";
        int header = text.indexOf('\n') + 1;
        Files.write(journal.toPath(), (text.substring(0, header) + skipped + skipped + skipped + text.substring(header)).getBytes(StandardCharsets.UTF_8));
        check(RideStore.start(journal) == null && RideStore.inspectJournal(journal).scooterId.equals(A), "START past the first four records (the case under test)");
        byte[] backup = source.export(Collections.singleton(BackupRegistry.RIDES));
        BackupTestStore phone = BackupArchiveTest.phone(new File(root, "late-start"));
        BackupArchive.Prepared prepared = phone.stage(backup);
        check(prepared.rides.size() == 1 && prepared.rides.get(0).readable && prepared.rides.get(0).profile.equals(A), "staging reads the whole journal and accepts it");
        Map<String, String> chosen = Collections.singletonMap(A, C);
        BackupArchive.Plan first = BackupArchive.plan(phone, prepared, Collections.singleton(BackupRegistry.RIDES), false, chosen);
        File staged = new File(prepared.data, "files/rides/" + id + ".csv");
        check(first.additions.contains("rides/" + id + ".csv") && RideStore.inspectJournal(staged).scooterId.equals(C), "the review accepts it, on this phone's scooter: " + first.lines);
        String identity = RideArchive.identity(staged);
        BackupArchive.Plan again = BackupArchive.plan(phone, prepared, Collections.singleton(BackupRegistry.RIDES), false, chosen);
        check(again.same(first) && RideArchive.identity(staged).equals(identity), "planning again reads it whole and rewrites nothing");
        BackupTransaction.apply(phone, again);
        check(RideStore.inspectJournal(new File(phone.files(), "rides/" + id + ".csv")).scooterId.equals(C), "it is restored on this phone's scooter");
    }

    /**
     * Replace everything puts the backup's own journals back in the stage (restoreOriginals) and one of those moves fails
     * part way (recordings follow-up, 2.0.8): the plan refuses; every journal not yet moved back stays kept beside the stage,
     * none is lost or left half written (each is a rename, never a copy); the retry finishes the job and installs exactly
     * the backup's recordings. The failure here is a folder in one staged journal's place, which no rename can replace.
     */
    private static void replaceInstallFailsPartway(File root, BackupTestStore source, byte[] complete) throws Exception {
        Map<String, String> backup = recordingHashes(source);
        BackupTestStore phone = BackupArchiveTest.phone(new File(root, "replace-fails-partway"));
        BackupArchive.Prepared prepared = phone.stage(complete);
        Map<String, String> pristine = stagedHashes(prepared);
        Map<String, String> chosen = new LinkedHashMap<>(); chosen.put(A, C); chosen.put(B, C);
        BackupArchive.plan(phone, prepared, BackupTestStore.all(), false, chosen);
        File originals = new File(prepared.directory, "originals");
        List<String> kept = new ArrayList<>();
        for (String folder : new String[]{"rides", "phone-rides", "charge-recordings"}) {
            File[] list = new File(originals, folder).listFiles();
            if (list != null) for (File f : list) if (!f.getName().endsWith(".written")) kept.add(folder + "/" + f.getName());
        }
        check(kept.size() >= 2, "fixture: the Add preview kept several journals (the moved charges' copies): " + kept);
        String blocked = kept.get(kept.size() - 1);
        File staged = new File(prepared.data, "files/" + blocked);
        check(staged.delete(), "fixture: the staged journal goes");
        BackupTestStore.file(new File(staged, "blocker"), "a rename can't replace a folder that has files");
        rejects(() -> BackupArchive.plan(phone, prepared, BackupTestStore.all(), true, Collections.<String, String>emptyMap()),
                "a move that fails part way refuses the plan");
        check(new File(originals, blocked).isFile(), "the journal whose move failed is still kept beside the stage");
        for (String path : kept) {
            File original = new File(originals, path);
            String digest = Base64.getEncoder().encodeToString(RideArchive.digest(original.isFile() ? original : new File(prepared.data, "files/" + path)));
            check(digest.equals(pristine.get(path)), "every journal is whole, as the backup held it, either back in the stage or still kept: " + path);
        }
        // The rides the preview wrote without a copy were written back for their own scooter first (#1042 r1 F03).
        for (BackupArchive.Recording r : prepared.rides)
            check(Base64.getEncoder().encodeToString(RideArchive.digest(new File(prepared.data, "files/" + r.path))).equals(pristine.get(r.path)), "every ride is back as the backup held it: " + r.path);
        AppDataArchive.deleteTree(staged);
        BackupArchive.Plan retry = BackupArchive.plan(phone, prepared, BackupTestStore.all(), true, Collections.<String, String>emptyMap());
        check(stagedHashes(prepared).equals(pristine) && !originals.exists(), "the retry puts every journal back as the backup held it");
        BackupTransaction.apply(phone, retry);
        check(recordingHashes(phone).equals(backup), "and installs exactly the backup's recordings: " + recordingHashes(phone).keySet());
    }

    /** Every file a stage keeps aside, by its path below the kept folder, with its size. */
    private static Map<String, Long> aside(BackupArchive.Prepared prepared) {
        Map<String, Long> out = new TreeMap<>();
        for (String folder : new String[]{"rides", "phone-rides", "charge-recordings"}) {
            File[] list = new File(prepared.directory, "originals/" + folder).listFiles();
            if (list != null) for (File f : list) out.put(folder + "/" + f.getName(), f.length());
        }
        return out;
    }
    /** Every file's bytes below a folder. */
    private static long bytes(File folder) {
        long n = 0; File[] list = folder.listFiles();
        if (list != null) for (File f : list) n += f.isDirectory() ? bytes(f) : f.length();
        return n;
    }
    /** Each staged recording's file identity (a file written again is a new file), by path below files/. */
    private static Map<String, String> identities(BackupArchive.Prepared prepared) throws IOException {
        Map<String, String> result = new TreeMap<>();
        for (String folder : new String[]{"rides", "phone-rides", "charge-recordings"}) {
            File[] list = new File(prepared.data, "files/" + folder).listFiles();
            if (list != null) for (File f : list) result.put(folder + "/" + f.getName(), RideArchive.identity(f));
        }
        return result;
    }

    /**
     * The same file opened again on a phone it was restored to (the owner's re-restore; #1042 r1 F03, Android's port): the
     * review writes none of the rides and charges this phone has (each compared by the digest its journal would have),
     * keeps nothing aside, and counts them as already here; the restore then changes nothing. Before the fix the review
     * wrote every moved ride again and kept its original beside it: the moved rides' size a second time.
     */
    private static void noRideThisPhoneHasIsWritten(File root, byte[] complete) throws Exception {
        BackupTestStore phone = BackupArchiveTest.phone(new File(root, "here"));
        Map<String, String> chosen = new LinkedHashMap<>(); chosen.put(A, C); chosen.put(B, C);
        BackupTransaction.apply(phone, BackupArchive.plan(phone, phone.stage(complete), BackupTestStore.all(), false, chosen));
        Map<String, String> restored = phone.fileHashes();
        BackupArchive.Prepared prepared = phone.stage(complete);
        Map<String, String> own = stagedHashes(prepared), ids = identities(prepared);
        int rides = 0, charges = 0;
        for (BackupArchive.Recording r : prepared.rides) if (r.readable) rides++;
        for (BackupArchive.Recording r : prepared.charges) if (r.readable) charges++;
        check(rides == 3 && charges == 2, "fixture: three rides and two charges, all sent to this phone's scooter: " + rides + "/" + charges);
        BackupArchive.Plan plan = BackupArchive.plan(phone, prepared, BackupTestStore.all(), false, chosen);
        check(identities(prepared).equals(ids), "no staged file is written: this phone has each one");
        check(stagedHashes(prepared).equals(own), "every staged file is the backup's own");
        check(aside(prepared).isEmpty(), "nothing kept aside: " + aside(prepared));
        check(plan.lines.contains("Rides: 0 new · 3 already here · 0 kept here") && plan.lines.contains("Charges: 0 new · 2 already here · 0 kept here"),
                "each one is already here, compared as it would be written: " + plan.lines);
        check(plan.additions.isEmpty(), "nothing to add: " + plan.additions);
        BackupTransaction.apply(phone, plan);
        check(phone.fileHashes().equals(restored), "the restore changes nothing");
    }

    /**
     * A first merge review onto this phone's scooter writes each moved ride once, in place: no second copy is kept (writing
     * one back for its own scooter gives the backup's bytes), only each moved charge's small copy; Replace everything
     * afterwards still installs the backup's own bytes (#1042 r1 F03, Android's port).
     */
    private static void oneCopyOfEachRide(File root, BackupTestStore source, byte[] complete) throws Exception {
        Map<String, String> backup = recordingHashes(source);
        BackupTestStore phone = BackupArchiveTest.phone(new File(root, "one-copy"));
        BackupArchive.Prepared prepared = phone.stage(complete);
        Map<String, String> pristine = stagedHashes(prepared);
        long before = bytes(prepared.directory), charges = 0;
        for (BackupArchive.Recording r : prepared.charges) charges += new File(prepared.data, "files/" + r.path).length();
        Map<String, String> chosen = new LinkedHashMap<>(); chosen.put(A, C); chosen.put(B, C);
        BackupArchive.plan(phone, prepared, BackupTestStore.all(), false, chosen);
        for (BackupArchive.Recording r : prepared.rides) check(RideStore.inspectJournal(new File(prepared.data, "files/" + r.path)).scooterId.equals(C), "written for this phone's scooter: " + r.path);
        long twice = 0; for (Map.Entry<String, Long> e : aside(prepared).entrySet()) if (e.getKey().startsWith("rides/")) twice += e.getValue();
        check(twice == 0, "no ride kept twice: " + aside(prepared));
        long grew = bytes(prepared.directory) - before;
        check(grew <= charges, "the stage grew by the moved charges' copies at most: " + grew + " > " + charges);
        BackupArchive.Plan replace = BackupArchive.plan(phone, prepared, BackupTestStore.all(), true, Collections.<String, String>emptyMap());
        check(stagedHashes(prepared).equals(pristine), "Replace everything plans on the backup's own bytes");
        BackupTransaction.apply(phone, replace);
        check(recordingHashes(phone).equals(backup), "and installs exactly the backup's recordings: " + recordingHashes(phone).keySet());
    }

    /**
     * Too little free space for the review's writes: refused with the restore's own words before any journal is written or
     * kept aside; with room, the same review and restore go through (#1042 r1 F03, Android's port).
     */
    private static void noRoomRefusedBeforeAnyWrite(File root, byte[] complete) throws Exception {
        BackupTestStore phone = BackupArchiveTest.phone(new File(root, "no-room"));
        BackupArchive.Prepared prepared = phone.stage(complete);
        Map<String, String> own = stagedHashes(prepared), ids = identities(prepared);
        Map<String, String> chosen = new LinkedHashMap<>(); chosen.put(A, C); chosen.put(B, C);
        phone.usable = BackupTransaction.MARGIN;
        IOException refused = null;
        try { BackupArchive.plan(phone, prepared, BackupTestStore.all(), false, chosen); } catch (IOException e) { refused = e; }
        check(refused instanceof BackupException && ((BackupException) refused).code() == BackupException.Code.NO_SPACE
                && "Not enough free storage".equals(refused.getMessage()), "refused for space, in the restore's words: " + refused);
        check(stagedHashes(prepared).equals(own) && identities(prepared).equals(ids), "no journal written");
        check(aside(prepared).isEmpty(), "nothing kept aside: " + aside(prepared));
        phone.usable = Long.MAX_VALUE;
        BackupTransaction.apply(phone, BackupArchive.plan(phone, prepared, BackupTestStore.all(), false, chosen));
        int onC = 0; for (RideStore.Summary ride : new RideStore(new File(phone.files(), "rides")).list()) if (ride.scooterId.equals(C)) onC++;
        check(onC == 4, "with room, every ride is restored on the chosen scooter: " + onC);
    }

    /**
     * A journal whose bytes aren't its records as Volt writes them (a field quoted that needn't be): writing it back couldn't
     * give them, so the review keeps it aside, and Replace everything installs it byte for byte. Passes before and after
     * the fix: the copy is kept where writing back can't give the bytes.
     */
    private static void journalVoltDidntWriteIsKeptAside(File root) throws Exception {
        BackupTestStore source = BackupTestStore.rich(new File(root, "quoted-source"));
        String path = null;
        for (File f : Objects.requireNonNull(new File(source.files(), "rides").listFiles())) {
            if (!f.getName().endsWith(".csv") || !RideStore.inspectJournal(f).scooterId.equals(A)) continue;
            List<String> lines = new ArrayList<>(Arrays.asList(new String(Files.readAllBytes(f.toPath()), StandardCharsets.UTF_8).split("\n", -1)));
            for (int i = 0; i < lines.size(); i++) if (lines.get(i).startsWith("1,START,")) {
                String[] fields = lines.get(i).split(",", -1); fields[8] = "\"quoted label\""; lines.set(i, String.join(",", fields)); break;
            }
            Files.write(f.toPath(), String.join("\n", lines).getBytes(StandardCharsets.UTF_8));
            check(RideStore.inspectJournal(f).scooterId.equals(A), "fixture: the edited journal still reads");
            path = "rides/" + f.getName(); break;
        }
        check(path != null, "fixture: a ride on A");
        byte[] complete = source.export(BackupTestStore.all());
        BackupTestStore phone = BackupArchiveTest.phone(new File(root, "quoted"));
        BackupArchive.Prepared prepared = phone.stage(complete);
        byte[] own = Files.readAllBytes(new File(prepared.data, "files/" + path).toPath());
        Map<String, String> chosen = new LinkedHashMap<>(); chosen.put(A, C); chosen.put(B, C);
        BackupArchive.plan(phone, prepared, BackupTestStore.all(), false, chosen);
        check(RideStore.inspectJournal(new File(prepared.data, "files/" + path)).scooterId.equals(C), "written for this phone's scooter");
        check(Objects.equals(aside(prepared).get(path), (long) own.length), "kept aside as the backup held it: " + aside(prepared));
        BackupArchive.Plan replace = BackupArchive.plan(phone, prepared, BackupTestStore.all(), true, Collections.<String, String>emptyMap());
        check(Arrays.equals(Files.readAllBytes(new File(prepared.data, "files/" + path).toPath()), own), "Replace everything plans on its own bytes");
        BackupTransaction.apply(phone, replace);
        check(Arrays.equals(Files.readAllBytes(new File(phone.files(), path).toPath()), own), "installed byte for byte");
    }

    /**
     * Replace everything after a merge review writes back the rides that review wrote without a copy (#1042 r1 F03), and one
     * of those writes fails: the plan refuses, every ride is whole (the backup's own bytes, or still the review's rewrite
     * with its `.written` mark, which writing back gives them from), and the retry installs exactly the backup's
     * recordings. Too little room for the writes back is refused before any of them. The failure here is a folder in one
     * write's temporary file's place.
     */
    private static void writeBackFailsPartway(File root, BackupTestStore source, byte[] complete) throws Exception {
        Map<String, String> backup = recordingHashes(source);
        BackupTestStore phone = BackupArchiveTest.phone(new File(root, "write-back-fails"));
        BackupArchive.Prepared prepared = phone.stage(complete);
        Map<String, String> pristine = stagedHashes(prepared);
        Map<String, String> chosen = new LinkedHashMap<>(); chosen.put(A, C); chosen.put(B, C);
        BackupArchive.plan(phone, prepared, BackupTestStore.all(), false, chosen);
        Map<String, String> reviewed = stagedHashes(prepared);
        phone.usable = BackupTransaction.MARGIN;
        IOException refused = null;
        try { BackupArchive.plan(phone, prepared, BackupTestStore.all(), true, Collections.<String, String>emptyMap()); } catch (IOException e) { refused = e; }
        check(refused instanceof BackupException && ((BackupException) refused).code() == BackupException.Code.NO_SPACE, "no room for the writes back: refused for space: " + refused);
        check(stagedHashes(prepared).equals(reviewed), "and nothing written back or moved");
        phone.usable = Long.MAX_VALUE;
        String path = prepared.rides.get(prepared.rides.size() - 1).path;
        File blocker = new File(prepared.data, "files/" + path + ".mapping");
        BackupTestStore.file(new File(blocker, "blocker"), "a write back that can't start");
        rejects(() -> BackupArchive.plan(phone, prepared, BackupTestStore.all(), true, Collections.<String, String>emptyMap()), "a write back that fails refuses the plan");
        for (BackupArchive.Recording r : prepared.rides) {
            File journal = new File(prepared.data, "files/" + r.path), mark = new File(prepared.directory, "originals/" + r.path + ".written");
            String now = Base64.getEncoder().encodeToString(RideArchive.digest(journal));
            check(now.equals(pristine.get(r.path)) || (mark.isFile() && RideStore.inspectJournal(journal).scooterId.equals(C)), "every ride is whole: its own bytes, or the review's rewrite, still marked: " + r.path);
        }
        int back = 0; for (BackupArchive.Recording r : prepared.rides) if (Base64.getEncoder().encodeToString(RideArchive.digest(new File(prepared.data, "files/" + r.path))).equals(pristine.get(r.path))) back++;
        check(back == prepared.rides.size() - 1, "fixture: the others were written back, the blocked one wasn't: " + back);
        BackupTestStore.delete(blocker);
        BackupArchive.Plan retry = BackupArchive.plan(phone, prepared, BackupTestStore.all(), true, Collections.<String, String>emptyMap());
        check(stagedHashes(prepared).equals(pristine) && !new File(prepared.directory, "originals").exists(), "the retry puts every journal back as the backup held it");
        BackupTransaction.apply(phone, retry);
        check(recordingHashes(phone).equals(backup), "and installs exactly the backup's recordings: " + recordingHashes(phone).keySet());
    }

    private static boolean refusedForSpace(IOException e) {
        return e instanceof BackupException && ((BackupException) e).code() == BackupException.Code.NO_SPACE && "Not enough free storage".equals(e.getMessage());
    }
    private static IOException planFails(BackupTestStore phone, BackupArchive.Prepared prepared, boolean replace, Map<String, String> chosen) {
        try { BackupArchive.plan(phone, prepared, BackupTestStore.all(), replace, chosen); return null; } catch (IOException e) { return e; }
    }
    /** The rides a stage's journals name C for, and the others, by path. */
    private static Map<String, Boolean> onC(BackupArchive.Prepared prepared) throws IOException {
        Map<String, Boolean> out = new TreeMap<>();
        for (BackupArchive.Recording r : prepared.rides) if (r.readable) out.put(r.path, RideStore.inspectJournal(new File(prepared.data, "files/" + r.path)).scooterId.equals(C));
        return out;
    }

    /**
     * A review's writes (and a Replace everything's writes back) start in the backup's ride name order on a few threads,
     * and after the first failure, those not started yet never start (RestoreWorkers.await). A test that fails one write
     * and expects others written must name the failing ride to sort after them: ride names are random UUIDs, so otherwise
     * what is written before the failure depends on the order and on the thread count (main's core-tests on Dec 9 2026:
     * replaceRetryCountsOnlyWhatsLeft failed when its blocked ride sorted first). This renames a source's ride `id`, with
     * any sidecars, to `to`.
     */
    private static void renameRide(BackupTestStore store, String id, String to) throws IOException {
        List<String> from = RideArchive.paths(id), into = RideArchive.paths(to);
        for (int i = 0; i < from.size(); i++) {
            File file = new File(store.files(), from.get(i));
            if (file.isFile()) Files.move(file.toPath(), new File(store.files(), into.get(i)).toPath());
        }
    }
    private static final String FIRST = "00000000-0000-4000-8000-000000000001", LAST = "ffffffff-ffff-4fff-bfff-fffffffffffe";
    /** A rich source's rides by id: the journal's size, for each with its scooter's journal named `profile` (or any, if null). */
    private static Map<String, Long> sourceRides(BackupTestStore store, String profile) throws IOException {
        Map<String, Long> out = new TreeMap<>();
        for (File f : Objects.requireNonNull(new File(store.files(), "rides").listFiles())) {
            if (!f.getName().endsWith(".csv")) continue;
            if (profile == null || RideStore.inspectJournal(f).scooterId.equals(profile)) out.put(f.getName().substring(0, f.getName().length() - 4), f.length());
        }
        return out;
    }

    /**
     * A merge review onto this phone's scooter fails partway, and the retry sends the second scooter's ride back to its own
     * scooter (added as a new one; the first scooter's skipped): the ride the failed review wrote is written back in place,
     * and that is checked for space first, refused before any write without room (#1054 r1 F01; before, that write
     * skipped the check). With room, it is the backup's own again, with no mark left.
     */
    private static void retryBackToOwnScooterChecksRoom(File root) throws Exception {
        // The second scooter's ride sorts first, so it is written before the blocked one fails (renameRide).
        BackupTestStore source = BackupTestStore.rich(new File(root, "back-to-own-source"));
        Map<String, Long> spares = sourceRides(source, B);
        check(spares.size() == 1, "fixture: one ride on the second scooter: " + spares);
        renameRide(source, spares.keySet().iterator().next(), FIRST);
        byte[] complete = source.export(BackupTestStore.all());
        BackupTestStore phone = BackupArchiveTest.phone(new File(root, "back-to-own"));
        BackupArchive.Prepared prepared = phone.stage(complete);
        Map<String, String> pristine = stagedHashes(prepared);
        String blocked = null, spare = null;
        for (BackupArchive.Recording r : prepared.rides) { if (r.profile.equals(A) && blocked == null) blocked = r.path; if (r.profile.equals(B)) spare = r.path; }
        check(blocked != null && spare != null, "fixture: rides on both scooters");
        check(prepared.rides.get(0).path.equals("rides/" + FIRST + ".csv") && spare.equals(prepared.rides.get(0).path), "fixture: the second scooter's ride is written first: " + spare);
        File blocker = new File(prepared.directory, "originals/" + blocked + ".mapping");
        BackupTestStore.file(new File(blocker, "blocker"), "a rewrite that can't start");
        Map<String, String> chosen = new LinkedHashMap<>(); chosen.put(A, C); chosen.put(B, C);
        check(planFails(phone, prepared, false, chosen) != null, "fixture: the review onto this phone's scooter fails partway");
        BackupTestStore.delete(blocker);
        check(onC(prepared).get(spare) && !onC(prepared).get(blocked), "fixture: the second scooter's ride was written for C, the blocked one wasn't: " + onC(prepared));
        Map<String, String> partway = stagedHashes(prepared), ids = identities(prepared);
        Map<String, String> own = new LinkedHashMap<>(); own.put(A, BackupArchive.SKIP); own.put(B, B);
        phone.usable = BackupTransaction.MARGIN;
        IOException refused = planFails(phone, prepared, false, own);
        check(refusedForSpace(refused), "no room to write it back: refused for space: " + refused);
        check(stagedHashes(prepared).equals(partway) && identities(prepared).equals(ids), "before any write");
        phone.usable = BackupTransaction.MARGIN + new File(prepared.data, "files/" + spare).length();
        BackupArchive.plan(phone, prepared, BackupTestStore.all(), false, own);
        check(stagedHashes(prepared).get(spare).equals(pristine.get(spare)) && !new File(prepared.directory, "originals/" + spare + ".written").exists(),
                "with room, it is the backup's own again, its mark gone");
        phone.usable = Long.MAX_VALUE;
    }

    /**
     * Replace everything after a merge review writes back the rides it wrote without a copy; one write fails partway, and
     * the retry needs room only for what's left (#1054 r1 F07; before, it counted the rides already written back and could
     * refuse with enough room): just enough room goes through, one byte less is refused before any write.
     */
    private static void replaceRetryCountsOnlyWhatsLeft(File root) throws Exception {
        // The smallest ride sorts last, so every other one is written back before its write back fails (renameRide).
        BackupTestStore source = BackupTestStore.rich(new File(root, "replace-retry-source"));
        Map<String, Long> sizes = sourceRides(source, null);
        String least = null; for (Map.Entry<String, Long> e : sizes.entrySet()) if (least == null || e.getValue() < sizes.get(least)) least = e.getKey();
        renameRide(source, least, LAST);
        byte[] complete = source.export(BackupTestStore.all());
        Map<String, String> backup = recordingHashes(source);
        BackupTestStore phone = BackupArchiveTest.phone(new File(root, "replace-retry-room"));
        BackupArchive.Prepared prepared = phone.stage(complete);
        Map<String, String> pristine = stagedHashes(prepared);
        Map<String, String> chosen = new LinkedHashMap<>(); chosen.put(A, C); chosen.put(B, C);
        BackupArchive.plan(phone, prepared, BackupTestStore.all(), false, chosen);
        // The smallest ride is the one left: counting any other too needs more room than it.
        BackupArchive.Recording smallest = null; long most = 0;
        for (BackupArchive.Recording r : prepared.rides) {
            long size = new File(prepared.data, "files/" + r.path).length(); most = Math.max(most, size);
            if (smallest == null || size < new File(prepared.data, "files/" + smallest.path).length()) smallest = r;
        }
        long left = new File(prepared.data, "files/" + smallest.path).length();
        check(most > left, "fixture: rides of different sizes: " + most + "/" + left);
        check(smallest == prepared.rides.get(prepared.rides.size() - 1) && smallest.path.equals("rides/" + LAST + ".csv"), "fixture: the smallest ride is written back last: " + smallest.path);
        File blocker = new File(prepared.data, "files/" + smallest.path + ".mapping");
        BackupTestStore.file(new File(blocker, "blocker"), "a write back that can't start");
        check(planFails(phone, prepared, true, Collections.<String, String>emptyMap()) != null, "fixture: the write back fails partway");
        BackupTestStore.delete(blocker);
        for (BackupArchive.Recording r : prepared.rides)
            check(r == smallest ? onC(prepared).get(r.path) : pristine.get(r.path).equals(stagedHashes(prepared).get(r.path)), "fixture: every other ride was written back: " + r.path);
        Map<String, String> partway = stagedHashes(prepared), ids = identities(prepared);
        phone.usable = BackupTransaction.MARGIN + left - 1;
        IOException refused = planFails(phone, prepared, true, Collections.<String, String>emptyMap());
        check(refusedForSpace(refused), "one byte too little for the ride left: refused for space: " + refused);
        check(stagedHashes(prepared).equals(partway) && identities(prepared).equals(ids), "before any write");
        phone.usable = BackupTransaction.MARGIN + left;
        BackupArchive.Plan retry = BackupArchive.plan(phone, prepared, BackupTestStore.all(), true, Collections.<String, String>emptyMap());
        check(stagedHashes(prepared).equals(pristine) && !new File(prepared.directory, "originals").exists(), "just enough room for the ride left: every journal back as the backup held it");
        phone.usable = Long.MAX_VALUE;
        BackupTransaction.apply(phone, retry);
        check(recordingHashes(phone).equals(backup), "and installs exactly the backup's recordings");
    }

    /**
     * Journals that aren't as Volt writes them (CRLF line ends here) are kept whole beside their rewrites, so a review
     * reserves their full size before it writes any (#1054 r1 F04): with free space between the old estimate (the largest
     * rides written at once) and what the kept copies need, it is refused for space before any write; with room it keeps
     * each aside, and Replace everything installs them byte for byte.
     */
    private static void unusualJournalsReserved(File root) throws Exception {
        BackupTestStore source = BackupTestStore.rich(new File(root, "crlf-source"));
        for (int i = 0; i < 3; i++) source.ride(A, 1760300000000L + i * 100000000L, false, "Extra " + i);
        for (File f : Objects.requireNonNull(new File(source.files(), "rides").listFiles())) {
            if (!f.getName().endsWith(".csv")) continue;
            String text = new String(Files.readAllBytes(f.toPath()), StandardCharsets.UTF_8);
            Files.write(f.toPath(), text.replace("\n", "\r\n").getBytes(StandardCharsets.UTF_8));
        }
        Map<String, String> backup = recordingHashes(source);
        byte[] complete = source.export(BackupTestStore.all());
        BackupTestStore phone = BackupArchiveTest.phone(new File(root, "crlf"));
        BackupArchive.Prepared prepared = phone.stage(complete);
        Map<String, String> pristine = stagedHashes(prepared), ids = identities(prepared);
        List<Long> rides = new ArrayList<>(); long all = 0, charges = 0;
        for (BackupArchive.Recording r : prepared.rides) if (r.readable) { long n = new File(prepared.data, "files/" + r.path).length(); rides.add(n); all += n; }
        for (BackupArchive.Recording r : prepared.charges) if (r.readable && (r.profile.equals(A) || r.profile.equals(B))) charges += new File(prepared.data, "files/" + r.path).length();
        rides.sort(Collections.reverseOrder());
        long old = 0; for (int i = 0; i < Math.min(rides.size(), RestoreWorkers.threads()); i++) old += rides.get(i);
        check(rides.size() == 6 && old < all, "fixture: six CRLF rides, more than are written at once: " + rides);
        Map<String, String> chosen = new LinkedHashMap<>(); chosen.put(A, C); chosen.put(B, C);
        phone.usable = BackupTransaction.MARGIN + 2 * charges + all - 1;
        IOException refused = planFails(phone, prepared, false, chosen);
        check(refusedForSpace(refused), "room for the old estimate, not for the kept copies: refused for space: " + refused);
        check(stagedHashes(prepared).equals(pristine) && identities(prepared).equals(ids), "before any write");
        check(aside(prepared).isEmpty(), "nothing kept aside: " + aside(prepared));
        phone.usable = BackupTransaction.MARGIN + 2 * charges + all;
        BackupArchive.plan(phone, prepared, BackupTestStore.all(), false, chosen);
        for (BackupArchive.Recording r : prepared.rides)
            check(new File(prepared.directory, "originals/" + r.path).isFile() && pristine.get(r.path).equals(Base64.getEncoder().encodeToString(RideArchive.digest(new File(prepared.directory, "originals/" + r.path))))
                    && RideStore.inspectJournal(new File(prepared.data, "files/" + r.path)).scooterId.equals(C),
                    "with room: written for C, its own journal kept aside: " + r.path);
        phone.usable = Long.MAX_VALUE;
        BackupArchive.Plan replace = BackupArchive.plan(phone, prepared, BackupTestStore.all(), true, Collections.<String, String>emptyMap());
        check(stagedHashes(prepared).equals(pristine), "Replace everything plans on their own bytes");
        BackupTransaction.apply(phone, replace);
        check(recordingHashes(phone).equals(backup), "and installs them byte for byte");
    }

    /**
     * A rewrite whose `.written` mark can't be made (a folder in its place here; on a phone, no free inodes) refuses the
     * review with the journal back as the backup held it, so the retry writes it again with its mark and keeps no copy
     * (#1054 r1 F06; before, the rewrite stood with its full copy kept, and the retry left that copy in the stage).
     */
    private static void failedMarkLeavesNoCopy(File root, byte[] complete) throws Exception {
        BackupTestStore phone = BackupArchiveTest.phone(new File(root, "failed-mark"));
        BackupArchive.Prepared prepared = phone.stage(complete);
        Map<String, String> pristine = stagedHashes(prepared);
        String path = prepared.rides.get(0).path;
        File mark = new File(prepared.directory, "originals/" + path + ".written");
        BackupTestStore.file(new File(mark, "blocker"), "a mark that can't be made");
        Map<String, String> chosen = new LinkedHashMap<>(); chosen.put(A, C); chosen.put(B, C);
        IOException failed = planFails(phone, prepared, false, chosen);
        check(failed != null, "a mark that can't be made refuses the review");
        check(stagedHashes(prepared).get(path).equals(pristine.get(path)) && !new File(prepared.directory, "originals/" + path).exists(), "its journal is back as the backup held it, nothing kept");
        BackupTestStore.delete(mark);
        BackupArchive.plan(phone, prepared, BackupTestStore.all(), false, chosen);
        check(RideStore.inspectJournal(new File(prepared.data, "files/" + path)).scooterId.equals(C) && mark.isFile(), "the retry writes it, with its mark");
        for (String name : aside(prepared).keySet()) check(!name.startsWith("rides/") || name.endsWith(".written"), "and no ride kept twice: " + aside(prepared));
    }

    /**
     * A review's write that runs out of space anyway (its check sized it, then the space went) is refused for space, in
     * the restore's words (#1054 r1 F04's backstop); any other failure stays as it is.
     */
    private static void outOfSpaceIsRefusedForSpace() throws Exception {
        BackupTestStore phone = new BackupTestStore(Files.createTempDirectory("volt-no-space-").toFile());
        try {
            phone.usable = 1 << 20;
            check(refusedForSpace(BackupTransaction.spaceRefusal(phone, new IOException("write failed: ENOSPC (No space left on device)"))), "Android's ENOSPC");
            check(refusedForSpace(BackupTransaction.spaceRefusal(phone, new FileSystemException("/x/y.csv", null, "No space left on device"))), "a move's");
            check(refusedForSpace(BackupTransaction.spaceRefusal(phone, new IOException("Could not associate the restored ride.", new IOException("No space left on device")))), "one it was caused by");
            IOException other = new IOException("Could not associate the restored ride.");
            check(BackupTransaction.spaceRefusal(phone, other) == other, "another failure stays as it is");
            BackupException words = null;
            try { BackupTransaction.requireSpace(phone, Long.MAX_VALUE); } catch (BackupException refused) { words = refused; }
            check(words != null && BackupTransaction.spaceRefusal(phone, words) == words, "a refusal stays as it is");
        } finally { AppDataArchive.deleteTree(phone.root); }
    }

    /**
     * A copy cut short (no space, or over its limit) leaves no half file at its destination (recordings follow-up, 2.0.8):
     * the restore's rollback snapshot, its rollback onto live folders and a history merge all copy with copyFile, and a
     * retry or the next start's recovery must never find half a journal there. A destination the copy never opened stays.
     */
    private static void copyCutShortIsRemoved(File root) throws Exception {
        File folder = new File(root, "copy-cut-short");
        File big = new File(folder, "big.csv"); byte[] bytes = new byte[3 * AppDataArchive.BLOCK]; Arrays.fill(bytes, (byte) 'x');
        BackupTestStore.file(big, ""); Files.write(big.toPath(), bytes);
        File to = new File(folder, "out/big.csv");
        rejects(() -> AppDataArchive.copyFile(big, to, AppDataArchive.BLOCK + 1), "a copy over its limit fails after its first block");
        check(!to.exists(), "the copy cut short is removed");
        AppDataArchive.copyFile(big, to, bytes.length);
        check(Arrays.equals(Files.readAllBytes(to.toPath()), bytes), "a whole copy is kept");
        rejects(() -> AppDataArchive.copyFile(new File(folder, "missing.csv"), to, bytes.length), "a missing source fails");
        check(Arrays.equals(Files.readAllBytes(to.toPath()), bytes), "a destination the copy never opened is untouched");
    }

    /**
     * Home's estimate tip hidden with "Hide this tip" (ChargeEstimateTip): its answer goes out with App preferences and
     * comes back with them, by App preferences alone (onto a phone that never hid it) and by Replace everything; a backup
     * of only another category leaves this phone's answer alone.
     */
    private static void estimateTip(File root) throws Exception {
        String key = ChargeEstimateTip.Tip.NO_RECORDINGS.hiddenKey();
        BackupTestStore source = BackupTestStore.rich(new File(root, "tip-source"));
        source.put("app_settings", key, true);
        byte[] prefsOnly = source.export(set(BackupRegistry.PREFERENCES));
        BackupTestStore phone = BackupArchiveTest.phone(new File(root, "tip-prefs"));
        check(!phone.preferences().get("app_settings").containsKey(key), "the phone starts with the tip not hidden");
        phone.restore(prefsOnly, set(BackupRegistry.PREFERENCES), false, null);
        check(Boolean.TRUE.equals(phone.preferences().get("app_settings").get(key)), "App preferences brings the hidden tip back");
        BackupTestStore replaced = BackupArchiveTest.phone(new File(root, "tip-replace"));
        replaced.restore(source.export(BackupTestStore.all()), BackupTestStore.all(), true, null);
        check(Boolean.TRUE.equals(replaced.preferences().get("app_settings").get(key)), "Replace everything brings the hidden tip back");
        BackupTestStore kept = BackupArchiveTest.phone(new File(root, "tip-kept"));
        kept.put("app_settings", key, true);
        kept.restore(source.export(set(BackupRegistry.RIDES)), set(BackupRegistry.RIDES), false, BackupArchive.SKIP);
        check(Boolean.TRUE.equals(kept.preferences().get("app_settings").get(key)), "a Rides-only restore keeps this phone's answer");
    }

    /** The compatibility registry's profile fields (advertised PID, firmware, default name) survive
     * a merge and an exact restore unchanged, and a backup with values outside their bounds is refused. */
    private static void modelEvidence(File root) throws Exception {
        String d = "d0000000-0000-4000-8000-00000000000d";
        String evidence = "\"pid_advertised\":\"24431\",\"pid_advertised_wall\":1760000000000,\"name_default\":true,\"fw_meter\":\"2.0.3.1\",\"fw_controller\":\"1.0.4\",\"fw_bms\":\"0.9\",\"fw_screen\":\"\",\"fw_uwb\":\"\",\"fw_wall\":1760000000001,\"owner_model\":\"GT5 Max\",\"pushes_seen\":true";
        String item = "{\"id\":\"" + d + "\",\"name\":\"NAVEE 24431\",\"identity\":\"ABCDEF012345\",\"role\":0,\"mac\":\"02:00:00:00:00:0D\",\"serial\":\"SERIAL-D\",\"lastConnected\":5," + evidence + ",\"fw_future\":\"kept\"}";
        BackupTestStore source = new BackupTestStore(new File(root, "evidence-source"));
        source.put("profiles", "items", "[" + item + "]"); source.put("profiles", "active", d); source.put("onboarding", "onboarding_done", true);
        check(BackupArchive.profiles(source.preferences()).get(0).raw.equals(item), "the source profile carries every model evidence field");
        BackupTestStore phone = BackupArchiveTest.phone(new File(root, "evidence-merge"));
        phone.restore(source.export(set(BackupRegistry.SCOOTERS)), set(BackupRegistry.SCOOTERS), false, null);
        BackupProfiles.Profile merged = BackupProfiles.find(BackupArchive.profiles(phone.preferences()), d);
        check(merged != null && merged.raw.equals(item), "a merged scooter keeps its advertised PID, firmware, default-name flag and newer fields exactly");
        Map<String, Object> fields = BackupJson.object(BackupJson.parse(merged.raw, BackupProfiles.MAX_DEPTH));
        check("24431".equals(fields.get("pid_advertised")) && Long.valueOf(1760000000000L).equals(fields.get("pid_advertised_wall")) && Boolean.TRUE.equals(fields.get("name_default"))
                && "2.0.3.1".equals(fields.get("fw_meter")) && Long.valueOf(1760000000001L).equals(fields.get("fw_wall")) && "GT5 Max".equals(fields.get("owner_model")) && Boolean.TRUE.equals(fields.get("pushes_seen")),
                "model evidence values, including the owner's model answer, read back after a merge");
        BackupTestStore exact = new BackupTestStore(new File(root, "evidence-exact"));
        exact.restore(source.export(BackupTestStore.all()), BackupTestStore.all(), true, null);
        check(("[" + item + "]").equals(exact.preferences().get("profiles").get("items")), "Replace everything restores the profile list byte for byte");
        String[][] hostile = {{"\"pid_advertised\":\"24431\"", "\"pid_advertised\":\"2443X\""}, {"\"pid_advertised\":\"24431\"", "\"pid_advertised\":24431"},
            {"\"fw_meter\":\"2.0.3.1\"", "\"fw_meter\":\"2.0.3.1-0123456789\""}, {"\"fw_bms\":\"0.9\"", "\"fw_bms\":\"0.\\u00e9\""}, {"\"fw_bms\":\"0.9\"", "\"fw_bms\":null"},
            {"\"pid_advertised_wall\":1760000000000", "\"pid_advertised_wall\":\"soon\""}, {"\"fw_wall\":1760000000001", "\"fw_wall\":true"}, {"\"name_default\":true", "\"name_default\":\"yes\""},
            {"\"owner_model\":\"GT5 Max\"", "\"owner_model\":\"GT5 Max 0123456789012345678901234567890123\""}, {"\"owner_model\":\"GT5 Max\"", "\"owner_model\":5"},
            {"\"owner_model\":\"GT5 Max\"", "\"owner_model\":null"}, {"\"owner_model\":\"GT5 Max\"", "\"owner_model\":\"GT5 M\u00e1x\""},
            {"\"pushes_seen\":true", "\"pushes_seen\":\"yes\""}, {"\"pushes_seen\":true", "\"pushes_seen\":1"}};
        int n = 0;
        for (String[] change : hostile) {
            BackupTestStore bad = new BackupTestStore(new File(root, "evidence-bad-" + n++));
            bad.put("profiles", "items", "[" + item.replace(change[0], change[1]) + "]");
            // Back up now sets such a list aside (ScooterProfiles.held), so the file holding it in items is made by hand.
            byte[] bytes = ScooterProfilesTest.forgedScooters(bad.preferences());
            BackupTestStore target = new BackupTestStore(new File(root, "evidence-target-" + n));
            rejects(() -> target.stage(bytes), "a backup profile with " + change[1] + " is refused");
            check(ScooterProfiles.held((String) bad.preferences().get("profiles").get("items")) && new BackupTestStore(new File(root, "evidence-own-" + n)).stage(bad.export(set(BackupRegistry.SCOOTERS))) != null,
                    "Back up of that phone sets the profile aside, and its file stages: " + change[1]);
        }
    }

    /** Every selected incoming profile gets a choice, including one with no rides or settings. */
    private static void scooterOnlyDestinations(File root) throws Exception {
        BackupTestStore source = new BackupTestStore(new File(root, "profiles-only-source"));
        source.put("profiles", "items", "[" + BackupTestStore.profileItem(A, "First", "ABCDEF012345", "A-ONLY") + "," + BackupTestStore.profileItem(B, "No recordings", "", "B-ONLY") + "]");
        source.put("profiles", "active", A);
        source.ride(A, 1760000000000L, false, "Only A has a ride");
        Set<String> scooters = set(BackupRegistry.SCOOTERS);
        byte[] bytes = source.export(scooters);
        BackupTestStore skipped = new BackupTestStore(new File(root, "profiles-only-skip"));
        BackupArchive.Prepared prepared = skipped.stage(bytes);
        List<BackupArchive.Destination> needed = BackupArchive.destinations(skipped, prepared, scooters);
        check(needed.size() == 2 && needed.get(0).source.equals(A) && needed.get(1).source.equals(B), "Scooters alone asks about both incoming profiles in their saved order");
        check(needed.get(0).addable && A.equals(needed.get(0).suggested) && needed.get(1).addable, "new profiles may explicitly be added from backup");
        rejects(() -> BackupArchive.plan(skipped, prepared, scooters, false, Collections.emptyMap()), "profile-only restoration cannot silently add unresolved scooters");
        Map<String, String> choices = new LinkedHashMap<>(); choices.put(A, BackupArchive.SKIP); choices.put(B, BackupArchive.SKIP);
        BackupArchive.Plan nothing = BackupArchive.plan(skipped, prepared, scooters, false, choices);
        check(nothing.preferences.isEmpty() && nothing.lines.contains("2 scooters skipped · not restored"), "Don't restore is honored for a profiles-only backup");
        BackupTransaction.apply(skipped, nothing);
        check(BackupArchive.profiles(skipped.preferences()).isEmpty(), "skipped profiles were not added by the transaction");

        BackupTestStore mapped = BackupArchiveTest.phone(new File(root, "profiles-only-map"));
        Map<String, Map<String, Object>> before = mapped.preferences();
        choices.put(A, C); choices.put(B, BackupArchive.SKIP);
        BackupArchive.Plan existing = BackupArchive.plan(mapped, mapped.stage(bytes), scooters, false, choices);
        BackupTransaction.apply(mapped, existing);
        check(mapped.preferences().get("profiles").equals(before.get("profiles")), "choosing an existing scooter keeps its name, credentials and profile metadata");
        check(existing.lines.contains("1 scooter skipped · not restored"), "the unmapped second profile stays skipped when the first maps to an existing scooter");

        BackupTestStore mixed = new BackupTestStore(new File(root, "profiles-plus-rides"));
        Set<String> categories = set(BackupRegistry.SCOOTERS, BackupRegistry.RIDES);
        BackupArchive.Prepared both = mixed.stage(source.export(categories));
        check(BackupArchive.destinations(mixed, both, categories).size() == 2, "a profile with no selected attached data still gets a destination in a mixed restore");
        choices.put(A, A); choices.put(B, BackupArchive.SKIP);
        BackupArchive.Plan selected = BackupArchive.plan(mixed, both, categories, false, choices);
        BackupTransaction.apply(mixed, selected);
        List<BackupProfiles.Profile> profiles = BackupArchive.profiles(mixed.preferences());
        check(profiles.size() == 1 && profiles.get(0).id.equals(A) && A.equals(mixed.preferences().get("profiles").get("active")), "only the explicitly added profile becomes active");
        check(new RideStore(new File(mixed.files(), "rides")).list().size() == 1, "the chosen profile's ride is restored normally");
    }

    /** A complete restore repairs malformed destination JSON, while partial merges still refuse
     * it and transaction rollback keeps the exact unreadable value if a restore is interrupted. */
    private static void damagedDestination(File root, byte[] complete) throws Exception {
        BackupTestStore phone = BackupArchiveTest.phone(new File(root, "damaged-destination"));
        phone.put("profiles", "items", "[{broken profile JSON");
        Map<String, Map<String, Object>> before = phone.preferences();
        Map<String, String> files = phone.fileHashes();
        check(BackupArchive.hasData(phone), "unreadable live inventory is existing data, never a fresh-install default");
        BackupArchive.Prepared prepared = phone.stage(complete);
        rejects(() -> BackupArchive.destinations(phone, prepared, set(BackupRegistry.SCOOTERS)), "destination matching refuses malformed local identities");
        rejects(() -> BackupArchive.plan(phone, prepared, set(BackupRegistry.PREFERENCES), false, Collections.emptyMap()), "partial restore refuses to merge while current profiles are unreadable");
        check(phone.preferences().equals(before) && phone.fileHashes().equals(files), "refused partial plans changed nothing");
        BackupArchive.Plan replace = BackupArchive.plan(phone, prepared, BackupTestStore.all(), true, Collections.emptyMap());
        check(replace.replace && replace.lines.contains("Replaces everything on this phone"), "explicit complete replacement can be reviewed with malformed destination profiles");
        phone.failStep = "live-sync";
        rejects(() -> BackupTransaction.apply(phone, replace), "injected failure before commit reports failure");
        check(phone.preferences().equals(before) && phone.fileHashes().equals(files), "failed complete restore rolls back the exact raw corrupt profiles and all other data");
        BackupArchive.discard(phone, prepared);
        BackupArchive.Plan retry = BackupArchive.plan(phone, phone.stage(complete), BackupTestStore.all(), true, Collections.emptyMap());
        phone.crashPrefsAt = "profiles";
        try { BackupTransaction.apply(phone, retry); throw new AssertionError("injected process death must occur"); }
        catch (BackupTestStore.Crash expected) { }
        BackupTestStore reopened = new BackupTestStore(phone.root);
        check(BackupTransaction.recover(reopened) && reopened.preferences().equals(before) && reopened.fileHashes().equals(files), "process-death recovery restores the unreadable raw profile snapshot without parsing it");
        reopened.restore(complete, BackupTestStore.all(), true, null);
        check(BackupArchive.profiles(reopened.preferences()).size() == 2 && !reopened.preferences().get("profiles").get("items").equals(before.get("profiles").get("items")), "a successful complete restore repairs the damaged profile list");
        check(!BackupTransaction.needsRecovery(reopened), "successful repair leaves no transaction behind");
        check(!BackupArchive.hasData(new BackupTestStore(new File(root, "genuinely-empty"))), "a genuinely empty phone still permits the fresh-install default");
    }

    private static void resolution(File root, byte[] complete) throws Exception {
        BackupTestStore phone = BackupArchiveTest.phone(new File(root, "resolve"));
        BackupArchive.Prepared prepared = phone.stage(complete);
        List<BackupArchive.Destination> rides = BackupArchive.destinations(phone, prepared, set(BackupRegistry.RIDES));
        check(rides.size() == 2 && rides.get(0).source.equals(A) && C.equals(rides.get(0).suggested) && !rides.get(0).addable, "a serial match is pre-chosen and never added");
        check(rides.get(1).source.equals(B) && rides.get(1).suggested == null && !rides.get(1).addable, "an unknown scooter needs a choice when Scooters is not selected");
        List<BackupArchive.Destination> withScooters = BackupArchive.destinations(phone, prepared, set(BackupRegistry.SCOOTERS, BackupRegistry.RIDES));
        check(withScooters.get(1).addable && B.equals(withScooters.get(1).suggested), "Scooters adds an unmatched scooter by default");
        check(BackupArchive.destinations(phone, prepared, set(BackupRegistry.PREFERENCES)).isEmpty(), "app preferences need no scooter");
        rejects(() -> BackupArchive.plan(phone, prepared, set(BackupRegistry.RIDES), false, Collections.singletonMap(A, C)), "review refused while a scooter is unresolved");
        Map<String, String> chosen = new LinkedHashMap<>(); chosen.put(A, C); chosen.put(B, B);
        rejects(() -> BackupArchive.plan(phone, prepared, set(BackupRegistry.RIDES), false, chosen), "a scooter cannot be added without Scooters");
        chosen.put(B, "not-a-scooter");
        rejects(() -> BackupArchive.plan(phone, prepared, set(BackupRegistry.RIDES), false, chosen), "an unknown destination is refused");
        chosen.put(B, BackupArchive.SKIP);
        BackupArchive.Plan skipped = BackupArchive.plan(phone, prepared, set(BackupRegistry.RIDES), false, chosen);
        check(skipped.lines.equals(Arrays.asList("“Fold UT5” → Phone UT5", "Rides: 2 new · 0 already here · 0 kept here", "1 ride skipped · scooter not restored")), "skipped data is listed, never silently dropped: " + skipped.lines);
        BackupTestStore same = new BackupTestStore(new File(root, "same-ids")); Files.copy(new File(root, "source/shared_prefs.bin").toPath(), same.prefsFile().toPath(), StandardCopyOption.REPLACE_EXISTING);
        BackupArchive.Prepared mine = same.stage(complete);
        check(BackupArchive.destinations(same, mine, BackupTestStore.all()).isEmpty(), "scooters already here by ID need no choice");
        BackupArchive.discard(same, mine); BackupArchive.discard(phone, prepared);
    }

    private static void merges(File root, BackupTestStore source, byte[] complete) throws Exception {
        BackupTestStore phone = BackupArchiveTest.phone(new File(root, "merge"));
        phone.put("app_settings", "stats_chart_window", 7); phone.put("app_settings", "dashboard_restore_undo_v1_" + C, "{}");
        phone.put("app_settings", "dashboard_v1_d0000000-0000-4000-8000-00000000000d", "other scooter's dashboard");
        BackupArchive.Prepared prepared = phone.stage(complete);
        Map<String, String> chosen = new LinkedHashMap<>(); chosen.put(A, C); chosen.put(B, B);
        BackupArchive.Plan plan = BackupArchive.plan(phone, prepared, BackupTestStore.all(), false, chosen);
        check(plan.lines.contains("Scooters: adds 1 · 1 already here") && plan.lines.contains("Dashboards: replaces layouts for Phone UT5, Spare") && plan.lines.contains("Rides: 3 new · 0 already here · 0 kept here")
                && plan.lines.contains("Charges: 2 new · 0 already here · 0 kept here") && plan.lines.contains("Readings history: adds to 2 scooters") && plan.lines.contains("Online map: on")
                && plan.lines.contains("App preferences: replaces 13 settings"), "preview lines per category: " + plan.lines);
        Map<String, Map<String, Object>> before = phone.preferences();
        BackupTransaction.apply(phone, plan);
        Map<String, Map<String, Object>> after = phone.preferences(); Map<String, Object> app = after.get("app_settings");
        check("light".equals(app.get("theme")) && !app.containsKey("stats_chart_window") && !app.containsKey("keep_screen_awake") && Boolean.TRUE.equals(app.get("ride_auto_stop")), "App preferences: the backup wins and keys it lacks go back to default");
        check(!app.containsKey("auto_record_rides") && !app.containsKey("riding_auto_open"), "a backup older than the auto-start switches leaves them absent, and absent is off");
        check(app.get("last_page").equals("home") && app.get("more_away_boot").equals(9), "device keys stay");
        check(Boolean.TRUE.equals(app.get("ride_auto_export_json")) && Boolean.FALSE.equals(app.get("ride_auto_export_route_csv")), "a phone with only the old Route CSV switch on, untouched since the update, backs up the ride JSON key on and Route CSV off");
        check(Boolean.TRUE.equals(app.get(RideAutoExport.ON)), "so an older Volt restoring it turns on its ride JSON switch, and this one restores auto-save on");
        Map<String, Object> kept = source.preferences().get("app_settings");
        check(Boolean.TRUE.equals(kept.get("ride_auto_export_route_csv")) && Boolean.FALSE.equals(kept.get("ride_auto_export_json")) && kept.containsKey("ride_auto_export_folder") && kept.containsKey("ride_auto_export_pending"),
                "the backup changes only its own copy: the phone's settings, folder and waiting rides are untouched");
        check(!app.containsKey("ride_auto_export_folder") && !app.containsKey("ride_auto_export_pending") && !app.containsKey("ride_auto_export_problem"), "the folder grant, waiting rides and last problem stay on the phone that had them");
        check(app.get("dashboard_v1_" + C).equals("[{\"id\":\"w-a\"}]") && !app.containsKey("dashboard_slot_v1_" + C + "_1") && app.get("dashboard_slot_v1_" + C + "_2").equals("slot two a") && !app.containsKey("dashboard_restore_undo_v1_" + C)
                && app.get("dashboard_v1_" + B).equals("[{\"id\":\"w-b\"}]") && Integer.valueOf(4).equals(app.get("dashboard_columns")), "Dashboards replace each mapped scooter's dashboard and slots and drop its undo");
        check("other scooter's dashboard".equals(app.get("dashboard_v1_d0000000-0000-4000-8000-00000000000d")), "an unmapped scooter's dashboard stays");
        check("never".equals(app.get("connect_report_" + C)) && !app.containsKey("connect_report_" + A), "A connection-details opt-out follows its scooter onto the mapped scooter");
        check("learned".equals(app.get("range_source_" + C)) && "HIGH_SPEED".equals(app.get("charge_charger_" + C)) && Boolean.TRUE.equals(app.get("range_follow_mode_" + C))
                && after.get("control_evidence").get(C).equals("{\"cached\":\"a\"}"), "Scooter preferences replace each mapped scooter's app-side choices, never firmware");
        List<BackupProfiles.Profile> profiles = BackupArchive.profiles(after);
        check(profiles.size() == 2 && profiles.get(0).raw.equals(BackupArchive.profiles(before).get(0).raw) && profiles.get(1).id.equals(B) && profiles.get(1).raw.contains("fw_controller"), "the local profile and credentials are kept; the new one is spliced exactly");
        check(C.equals(after.get("profiles").get("active")) && Boolean.TRUE.equals(after.get("profiles").get("legacy_migrated")) && after.get("onboarding").equals(Collections.singletonMap("onboarding_done", true)) && after.get("scooter").isEmpty(), "active scooter kept; legacy setup is never merged");
        check(before.get("app_settings").get("ride_comparison").equals(app.get("ride_comparison")), "ride comparison stays local in a merge");
        List<String> rows = BackupTestStore.rows(phone.database());
        check(rows.contains(C + ",speed,1,50") && !rows.contains(C + ",speed,1,10") && rows.contains(C + ",speed,2,11") && rows.contains(B + ",battery,1,80") && rows.size() == 4, "history unions remapped rows and this phone's row wins: " + rows);
        RideStore rides = new RideStore(new File(phone.files(), "rides"));
        int forC = 0; for (RideStore.Summary ride : rides.list()) if (ride.scooterId.equals(C)) forC++;
        check(rides.list().size() == 4 && forC == 3, "mapped rides belong to this phone's scooter");
        BackupArchive.Prepared again = phone.stage(complete);
        BackupArchive.Plan repeat = phone.plan(again, BackupTestStore.all(), false, null);
        check(repeat.additions.isEmpty() && repeat.preferences.isEmpty() && repeat.lines.contains("Rides: 0 new · 3 already here · 0 kept here") && repeat.lines.contains("Charges: 0 new · 2 already here · 0 kept here") && repeat.lines.contains("Scooters: adds 0 · 2 already here"), "a repeated restore is a no-op: " + repeat.lines);
        BackupTransaction.apply(phone, repeat);
        check(BackupTestStore.rows(phone.database()).size() == 4, "history is not duplicated by a second merge");
        BackupTestStore empty = new BackupTestStore(new File(root, "merge-into-empty"));
        BackupArchive.Prepared fresh = empty.stage(complete);
        BackupTransaction.apply(empty, empty.plan(fresh, BackupTestStore.all(), false, null));
        check(A.equals(empty.preferences().get("profiles").get("active")) && BackupArchive.profiles(empty.preferences()).size() == 2 && empty.preferences().get("onboarding").equals(Collections.singletonMap("onboarding_done", true)), "merging into an empty phone selects the backup's scooter and finishes setup");
    }

    /**
     * Two backup profiles holding one owner key, both merged onto this phone's profile with that key (#989 round 1, F02):
     * each record merges against the running result, so the one tied to a scooter keeps its tie whichever comes first,
     * for a typed key's record (SetupKeyOffers) and a made key's (NewOwnerKey) alike. Through the real plan and transaction.
     */
    private static void keyTiesOntoOneProfile(File root) throws Exception {
        String local = "a1000000-0000-4000-8000-0000000000a1", first = "b1000000-0000-4000-8000-0000000000b1", second = "b2000000-0000-4000-8000-0000000000b2";
        String tie = "C0:FF:EE:00:00:0A", other = "C0:FF:EE:00:00:0B";
        String[][] orders = {{NewOwnerKey.MADE, tie}, {tie, NewOwnerKey.MADE}, {NewOwnerKey.OFFERED, tie}, {tie, null}};
        int n = 0;
        for (String prefix : new String[]{SetupKeyOffers.PREFIX, NewOwnerKey.PREFIX}) for (String[] order : orders) {
            n++;
            BackupTestStore backup = new BackupTestStore(new File(root, "ties-backup-" + n));
            backup.put("profiles", "items", "[" + keyItem(first) + "," + keyItem(second) + "]"); backup.put("profiles", "active", first);
            backup.put("onboarding", "onboarding_done", true);
            if (order[0] != null) backup.put("app_settings", prefix + first, order[0]);
            if (order[1] != null) backup.put("app_settings", prefix + second, order[1]);
            for (String here : new String[]{null, NewOwnerKey.MADE}) {
                BackupTestStore phone = new BackupTestStore(new File(root, "ties-phone-" + n + "-" + (here == null ? "none" : here)));
                phone.put("profiles", "items", "[" + keyItem(local) + "]"); phone.put("profiles", "active", local); phone.put("onboarding", "onboarding_done", true);
                if (here != null) phone.put("app_settings", prefix + local, here);
                Map<String, String> chosen = new LinkedHashMap<>(); chosen.put(first, local); chosen.put(second, local);
                Set<String> scooters = set(BackupRegistry.SCOOTERS);
                BackupTransaction.apply(phone, BackupArchive.plan(phone, phone.stage(backup.export(scooters)), scooters, false, chosen));
                Map<String, Object> app = phone.preferences().get("app_settings");
                check(tie.equals(app.get(prefix + local)), "F02: two same-key backup profiles onto one (" + prefix + ", " + Arrays.toString(order) + ", here " + here + "): the tie stays, got " + app.get(prefix + local));
                check(!app.containsKey(prefix + first) && !app.containsKey(prefix + second), "F02: no record under the backup's own IDs (no profile of theirs added)");
                check(NewOwnerKey.offer((String) app.get(prefix + local), "", other) == NewOwnerKey.Offer.ELSEWHERE, "F02: the merged profile refuses another scooter");
            }
        }
    }
    private static String keyItem(String id) {
        return "{\"id\":\"" + id + "\",\"name\":\"Typed key\",\"identity\":\"0000000000A1\",\"role\":0,\"mac\":\"\",\"serial\":\"\",\"lastConnected\":0}";
    }
    private static void duplicates(File root, BackupTestStore source) throws Exception {
        BackupTestStore phone = BackupArchiveTest.phone(new File(root, "duplicates"));
        String[] ids = new File(source.files(), "rides").list(); Arrays.sort(ids);
        byte[] recordings = source.export(set(BackupRegistry.RIDES, BackupRegistry.CHARGES));
        phone.restore(recordings, set(BackupRegistry.RIDES, BackupRegistry.CHARGES), false, C);
        RideStore rides = new RideStore(new File(phone.files(), "rides"));
        String renamed = ids[0].substring(0, 36); rides.rename(renamed, "Kept local name");
        // The same recording under another UUID (same scooter and START clocks) also counts as here.
        File restoredRide = new File(phone.files(), "rides/" + ids[1]);
        BackupTestStore clocks = new BackupTestStore(new File(root, "clock-source"));
        Files.createDirectories(new File(clocks.files(), "rides").toPath()); Files.copy(restoredRide.toPath(), new File(clocks.files(), "rides/" + UUID.randomUUID() + ".csv").toPath());
        // .active and .csv with one UUID are the same charge.
        String chargeId = null; for (File f : new File(phone.files(), "charge-recordings").listFiles()) if (f.getName().endsWith(".active")) chargeId = f.getName().substring(0, 36);
        check(chargeId != null, "the unfinished charge was restored as unfinished");
        BackupTestStore.file(new File(clocks.files(), "charge-recordings/" + chargeId + ".csv"), "charge-v2," + C + ",STOCK,1760400000000," + (1760400000000L / 7) + "\nend,INTERRUPTED\n");
        BackupArchive.Plan plan = phone.plan(phone.stage(clocks.export(set(BackupRegistry.RIDES, BackupRegistry.CHARGES))), set(BackupRegistry.RIDES, BackupRegistry.CHARGES), false, C);
        check(plan.additions.isEmpty() && plan.lines.contains("Rides: 0 new · 0 already here · 1 kept here") && plan.lines.contains("Charges: 0 new · 0 already here · 1 kept here"), "same START clocks under another UUID, and .csv versus .active, never duplicate: " + plan.lines);
        BackupArchive.Plan conflict = phone.plan(phone.stage(recordings), set(BackupRegistry.RIDES, BackupRegistry.CHARGES), false, C);
        check(conflict.additions.isEmpty() && conflict.lines.contains("Rides: 0 new · 2 already here · 1 kept here"), "a renamed local ride is kept, the rest are already here: " + conflict.lines);
        BackupTransaction.apply(phone, conflict);
        check(new RideStore(new File(phone.files(), "rides")).get(renamed).label.equals("Kept local name"), "a conflicting ride is never overwritten");
        BackupTestStore twice = new BackupTestStore(new File(root, "twice-source"));
        Files.createDirectories(new File(twice.files(), "rides").toPath());
        File original = new File(source.files(), "rides/" + ids[1]);
        Files.copy(original.toPath(), new File(twice.files(), "rides/" + UUID.randomUUID() + ".csv").toPath()); Files.copy(original.toPath(), new File(twice.files(), "rides/" + UUID.randomUUID() + ".csv").toPath());
        BackupTestStore target = BackupArchiveTest.phone(new File(root, "twice-target"));
        BackupArchive.Plan once = target.plan(target.stage(twice.export(set(BackupRegistry.RIDES))), set(BackupRegistry.RIDES), false, C);
        check(once.lines.equals(Arrays.asList("“Saved scooter” → Phone UT5", "Rides: 1 new · 0 already here · 1 kept here")), "one recording twice in a backup is added once: " + once.lines);
    }

    private static void sharedDestination(File root, byte[] complete) throws Exception {
        BackupTestStore phone = BackupArchiveTest.phone(new File(root, "shared"));
        Map<String, Map<String, Object>> before = phone.preferences();
        BackupArchive.Prepared prepared = phone.stage(complete);
        Map<String, String> chosen = new LinkedHashMap<>(); chosen.put(A, C); chosen.put(B, C);
        Set<String> categories = set(BackupRegistry.DASHBOARDS, BackupRegistry.SCOOTER_PREFERENCES, BackupRegistry.RIDES, BackupRegistry.HISTORY);
        BackupArchive.Plan plan = BackupArchive.plan(phone, prepared, categories, false, chosen);
        check(plan.lines.contains("Dashboards kept for Phone UT5 · two scooters chose it") && plan.lines.contains("Scooter preferences kept for Phone UT5 · two scooters chose it")
                && plan.lines.contains("Rides: 3 new · 0 already here · 0 kept here") && plan.lines.contains("Readings history: adds to 1 scooter"), "two sources for one scooter merge recordings but keep its settings: " + plan.lines);
        BackupTransaction.apply(phone, plan);
        Map<String, Object> app = phone.preferences().get("app_settings");
        check(app.get("dashboard_v1_" + C).equals(before.get("app_settings").get("dashboard_v1_" + C)) && app.get("range_source_" + C).equals("scooter"), "a shared destination's dashboard and preferences stay");
        check(BackupTestStore.rows(phone.database()).contains(C + ",battery,1,80"), "both sources' history joins the shared scooter");
    }

    /** Home style (HomeStyle): a backup without home_style (made before Home styles) leaves this phone's style and
     * choice, by Replace everything and by App preferences alone; one that has them applies them; the origin stays. */
    private static void homeStyle(File root, BackupTestStore source) throws Exception {
        check(!source.preferences().get("app_settings").containsKey(HomeStyle.KEY), "the rich fixture is a backup made before Home styles");
        byte[] preHub = source.export(BackupTestStore.all());
        for (boolean replace : new boolean[]{true, false}) {
            BackupTestStore phone = BackupArchiveTest.phone(new File(root, "home-style-" + replace));
            phone.put("app_settings", HomeStyle.KEY, HomeStyle.CLEAN); phone.put("app_settings", HomeStyle.CHOSEN_KEY, true);
            phone.put("app_settings", HomeStyle.ORIGIN_KEY, HomeStyle.ORIGIN_INSTALL);
            phone.restore(preHub, replace ? BackupTestStore.all() : set(BackupRegistry.PREFERENCES), replace, null);
            Map<String, Object> app = phone.preferences().get("app_settings");
            String how = replace ? "Replace everything" : "App preferences";
            check(HomeStyle.CLEAN.equals(app.get(HomeStyle.KEY)) && Boolean.TRUE.equals(app.get(HomeStyle.CHOSEN_KEY)), how + " from a pre-Hub backup keeps this phone's style and choice: " + app);
            check(HomeStyle.ORIGIN_INSTALL.equals(app.get(HomeStyle.ORIGIN_KEY)), how + " keeps this phone's origin");
            check("light".equals(app.get("theme")), how + " still restores the backup's other preferences");
        }
        BackupTestStore bare = BackupArchiveTest.phone(new File(root, "home-style-none"));
        bare.restore(preHub, BackupTestStore.all(), true, null);
        check(!bare.preferences().get("app_settings").containsKey(HomeStyle.KEY) && !bare.preferences().get("app_settings").containsKey(HomeStyle.CHOSEN_KEY),
                "a phone without a style gets none from a pre-Hub backup (absent reads as Widgets)");
        BackupTestStore withStyle = BackupTestStore.rich(new File(root, "home-style-source"));
        withStyle.put("app_settings", HomeStyle.KEY, HomeStyle.WIDGETS);
        byte[] hub = withStyle.export(BackupTestStore.all());
        for (boolean replace : new boolean[]{true, false}) {
            BackupTestStore phone = BackupArchiveTest.phone(new File(root, "home-style-applied-" + replace));
            phone.put("app_settings", HomeStyle.KEY, HomeStyle.CLEAN); phone.put("app_settings", HomeStyle.CHOSEN_KEY, true);
            phone.restore(hub, replace ? BackupTestStore.all() : set(BackupRegistry.PREFERENCES), replace, null);
            Map<String, Object> app = phone.preferences().get("app_settings");
            check(HomeStyle.WIDGETS.equals(app.get(HomeStyle.KEY)) && !app.containsKey(HomeStyle.CHOSEN_KEY),
                    "a backup that has a style applies it, with its own choice flag (absent here): " + app);
        }
        // Part 6's second review, note 1: a pre-Hub restore after setup ended on a style the owner never chose (setup
        // skipped: Clean stored unchosen with origin install) lands on the backup owner's Widgets; a chosen one stays.
        for (int how = 0; how < 3; how++) {
            BackupTestStore phone = BackupArchiveTest.phone(new File(root, "home-style-unchosen-" + how));
            phone.put("app_settings", HomeStyle.KEY, HomeStyle.CLEAN);
            phone.put("app_settings", HomeStyle.ORIGIN_KEY, HomeStyle.ORIGIN_INSTALL);
            if (how == 0) phone.restore(preHub, BackupTestStore.all(), true, null);
            else if (how == 1) phone.restore(preHub, set(BackupRegistry.PREFERENCES), false, null);
            else phone.restore(preHub, set(BackupRegistry.DASHBOARDS), false, C);
            Map<String, Object> app = phone.preferences().get("app_settings");
            String named = how == 0 ? "Replace everything" : how == 1 ? "App preferences" : "Dashboards";
            check(HomeStyle.WIDGETS.equals(app.get(HomeStyle.KEY)) && !app.containsKey(HomeStyle.CHOSEN_KEY),
                    named + " from a pre-Hub backup onto a style never chosen lands on Widgets: " + app);
            check(HomeStyle.ORIGIN_INSTALL.equals(app.get(HomeStyle.ORIGIN_KEY)), named + " keeps this phone's origin");
        }
        BackupTestStore installOnly = BackupArchiveTest.phone(new File(root, "home-style-install-origin"));
        installOnly.put("app_settings", HomeStyle.ORIGIN_KEY, HomeStyle.ORIGIN_INSTALL);
        installOnly.restore(preHub, BackupTestStore.all(), true, null);
        check(HomeStyle.WIDGETS.equals(installOnly.preferences().get("app_settings").get(HomeStyle.KEY)),
                "an install origin with no style (which the seed would turn Clean) also gets Widgets from a pre-Hub backup");
        // Part 9's early review, note 1: a fresh phone (no style, no origin: setup still under way) restoring a pre-Hub
        // backup's App preferences stores the earlier owner's Widgets, unchosen, so setup's end records origin update and
        // What's new with its recording notice still shows. The restore writes no device key (no origin).
        BackupTestStore welcome = new BackupTestStore(new File(root, "home-style-welcome-prehub"));
        welcome.restore(preHub, set(BackupRegistry.PREFERENCES), false, null);
        Map<String, Object> welcomed = welcome.preferences().get("app_settings");
        check(HomeStyle.WIDGETS.equals(welcomed.get(HomeStyle.KEY)) && !welcomed.containsKey(HomeStyle.CHOSEN_KEY) && !welcomed.containsKey(HomeStyle.ORIGIN_KEY),
                "App preferences from a pre-Hub backup on a fresh phone store Widgets, unchosen, and no origin: " + welcomed);
        check(HomeStyle.pickedOrigin(null, welcomed.containsKey(HomeStyle.KEY)).equals(HomeStyle.ORIGIN_UPDATE), "so setup's end records update");
        welcome.restore(preHub, set(BackupRegistry.PREFERENCES), false, null);
        check(welcome.preferences().get("app_settings").equals(welcomed), "restoring it again changes nothing");
        BackupTestStore withOrigin = new BackupTestStore(new File(root, "home-style-origin-prehub"));
        withOrigin.put("app_settings", HomeStyle.ORIGIN_KEY, HomeStyle.ORIGIN_INSTALL);
        withOrigin.restore(preHub, set(BackupRegistry.PREFERENCES), false, null);
        check(!HomeStyle.CLEAN.equals(withOrigin.preferences().get("app_settings").get(HomeStyle.KEY))
                && HomeStyle.ORIGIN_INSTALL.equals(withOrigin.preferences().get("app_settings").get(HomeStyle.ORIGIN_KEY)), "a stored origin is left to the rules around it");
        BackupTestStore freshDashboards = new BackupTestStore(new File(root, "home-style-welcome-dashboards"));
        freshDashboards.restore(preHub, set(BackupRegistry.DASHBOARDS), false, BackupArchive.SKIP);
        check(!freshDashboards.preferences().get("app_settings").containsKey(HomeStyle.KEY), "Dashboards alone bring no preferences and store no style");
        BackupTestStore chosenWidgets = BackupArchiveTest.phone(new File(root, "home-style-chosen-dashboards"));
        chosenWidgets.put("app_settings", HomeStyle.KEY, HomeStyle.CLEAN); chosenWidgets.put("app_settings", HomeStyle.CHOSEN_KEY, true);
        chosenWidgets.restore(preHub, set(BackupRegistry.DASHBOARDS), false, C);
        check(HomeStyle.CLEAN.equals(chosenWidgets.preferences().get("app_settings").get(HomeStyle.KEY))
                && Boolean.TRUE.equals(chosenWidgets.preferences().get("app_settings").get(HomeStyle.CHOSEN_KEY)), "a chosen Clean stays when only dashboards come back");
        BackupTestStore cleanSource = BackupTestStore.rich(new File(root, "home-style-clean-source"));
        cleanSource.put("app_settings", HomeStyle.KEY, HomeStyle.CLEAN);
        BackupTestStore unchosen = BackupArchiveTest.phone(new File(root, "home-style-unchosen-hub"));
        unchosen.put("app_settings", HomeStyle.KEY, HomeStyle.WIDGETS);
        unchosen.restore(cleanSource.export(BackupTestStore.all()), BackupTestStore.all(), true, null);
        check(HomeStyle.CLEAN.equals(unchosen.preferences().get("app_settings").get(HomeStyle.KEY)), "a backup that has a style still applies it as backed up");
        // Part 9's second review, finding 1: a pre-Hub backup with Record rides automatically on (and no background switch)
        // marks the background-recording notice due on this installation, by App preferences or Replace everything, after
        // setup was skipped (Clean unchosen, origin install) or finished (a chosen style), as at the welcome screen.
        BackupTestStore autoSource = BackupTestStore.rich(new File(root, "notice-source"));
        autoSource.put("app_settings", AutoStartPolicy.AUTO_RECORD_KEY, true);
        byte[] autoOn = autoSource.export(BackupTestStore.all());
        BackupTestStore offSource = BackupTestStore.rich(new File(root, "notice-source-off"));
        offSource.put("app_settings", AutoStartPolicy.AUTO_RECORD_KEY, false);
        byte[] autoOff = offSource.export(BackupTestStore.all());
        String[] phones = {"skipped", "finished", "welcome"};
        for (String state : phones)
            for (boolean replace : new boolean[]{true, false})
                for (boolean on : new boolean[]{true, false}) {
                    BackupTestStore phone = "welcome".equals(state) ? new BackupTestStore(new File(root, "notice-" + state + "-" + replace + "-" + on))
                            : BackupArchiveTest.phone(new File(root, "notice-" + state + "-" + replace + "-" + on));
                    if (!"welcome".equals(state)) {
                        phone.put("app_settings", HomeStyle.KEY, HomeStyle.CLEAN);
                        phone.put("app_settings", HomeStyle.ORIGIN_KEY, HomeStyle.ORIGIN_INSTALL);
                        if ("finished".equals(state)) phone.put("app_settings", HomeStyle.CHOSEN_KEY, true);
                    }
                    phone.put("app_settings", HomeStyle.WHATS_NEW_SHOWN_KEY, true);
                    phone.restore(on ? autoOn : autoOff, replace ? BackupTestStore.all() : set(BackupRegistry.PREFERENCES), replace, null);
                    Map<String, Object> app = phone.preferences().get("app_settings");
                    String how = state + ", " + (replace ? "Replace everything" : "App preferences") + ", Record rides automatically " + (on ? "on" : "off");
                    check(on == Boolean.TRUE.equals(app.get(HomeStyle.RESTORED_NOTICE_KEY)), how + ": the notice is due exactly when it is on: " + app);
                    check(Boolean.TRUE.equals(app.get(HomeStyle.WHATS_NEW_SHOWN_KEY)), how + ": this phone's What's new answer stays (a device key)");
                    check("welcome".equals(state) ? !app.containsKey(HomeStyle.ORIGIN_KEY) : HomeStyle.ORIGIN_INSTALL.equals(app.get(HomeStyle.ORIGIN_KEY)),
                            how + ": the origin is left as it was");
                    check(Boolean.valueOf(on).equals(app.get(AutoStartPolicy.AUTO_RECORD_KEY)) && !app.containsKey(AutoStartPolicy.AUTO_RECORD_BACKGROUND_KEY),
                            how + ": Record rides automatically comes back as backed up, background starts off");
                }
        BackupTestStore marked = BackupArchiveTest.phone(new File(root, "notice-kept"));
        marked.put("app_settings", HomeStyle.RESTORED_NOTICE_KEY, true);
        marked.restore(autoOff, BackupTestStore.all(), true, null);
        check(Boolean.TRUE.equals(marked.preferences().get("app_settings").get(HomeStyle.RESTORED_NOTICE_KEY)),
                "a later restore leaves an untold notice due (the sheet settles it if Record rides automatically is off)");
        BackupTestStore dashboardsOnly = BackupArchiveTest.phone(new File(root, "notice-dashboards"));
        dashboardsOnly.restore(autoOn, set(BackupRegistry.DASHBOARDS), false, C);
        check(!dashboardsOnly.preferences().get("app_settings").containsKey(HomeStyle.RESTORED_NOTICE_KEY), "Dashboards alone bring no preferences and no notice");
        BackupTestStore withSwitch = BackupTestStore.rich(new File(root, "notice-source-switch"));
        withSwitch.put("app_settings", AutoStartPolicy.AUTO_RECORD_KEY, true); withSwitch.put("app_settings", AutoStartPolicy.AUTO_RECORD_BACKGROUND_KEY, false);
        BackupTestStore from1132 = BackupArchiveTest.phone(new File(root, "notice-1132"));
        from1132.restore(withSwitch.export(BackupTestStore.all()), set(BackupRegistry.PREFERENCES), false, null);
        check(!from1132.preferences().get("app_settings").containsKey(HomeStyle.RESTORED_NOTICE_KEY), "a backup that holds the background switch (1.13.2 or later, its switch once changed) marks nothing");
        // A 1.13.2 backup whose switch was never touched holds no switch (1.13.2 writes it only on a change), and 1.13.2 keeps
        // whether its own note was read out of backups. Council review 5908466131 on #392, finding 2: such a backup from
        // version code 59 marked nothing until then, so an owner who exported before 1.13.2's note appeared was never told;
        // now it marks the notice due like the same backup from 1.13.1 (58), and an owner who read that note is told twice.
        for (int code : new int[]{58, 59}) {
            BackupTestStore untouched = BackupTestStore.rich(new File(root, "notice-source-untouched-" + code));
            untouched.version = code; untouched.put("app_settings", AutoStartPolicy.AUTO_RECORD_KEY, true);
            byte[] backup = untouched.export(BackupTestStore.all());
            for (boolean replace : new boolean[]{true, false}) {
                BackupTestStore phone = BackupArchiveTest.phone(new File(root, "notice-untouched-" + code + "-" + replace));
                phone.version = 59;
                phone.restore(backup, replace ? BackupTestStore.all() : set(BackupRegistry.PREFERENCES), replace, null);
                Map<String, Object> app = phone.preferences().get("app_settings");
                check(Boolean.TRUE.equals(app.get(HomeStyle.RESTORED_NOTICE_KEY)),
                        "a backup without the switch from version code " + code + ", " + (replace ? "Replace everything" : "App preferences")
                                + ": the notice is due, before 1.13.2 and from it: " + app);
            }
        }
        // A backup from 1.13.2 (59) that holds the switch, on or off: its owner changed it, so it marks nothing.
        for (boolean background : new boolean[]{false, true}) {
            BackupTestStore changed = BackupTestStore.rich(new File(root, "notice-source-changed-" + background));
            changed.version = 59; changed.put("app_settings", AutoStartPolicy.AUTO_RECORD_KEY, true);
            changed.put("app_settings", AutoStartPolicy.AUTO_RECORD_BACKGROUND_KEY, background);
            byte[] backup = changed.export(BackupTestStore.all());
            for (boolean replace : new boolean[]{true, false}) {
                BackupTestStore phone = BackupArchiveTest.phone(new File(root, "notice-changed-" + background + "-" + replace));
                phone.version = 59;
                phone.restore(backup, replace ? BackupTestStore.all() : set(BackupRegistry.PREFERENCES), replace, null);
                check(!phone.preferences().get("app_settings").containsKey(HomeStyle.RESTORED_NOTICE_KEY),
                        "a version code 59 backup holding the background switch (" + background + "), " + (replace ? "Replace everything" : "App preferences")
                                + ": marks nothing");
            }
        }
        BackupTestStore hubSource = BackupTestStore.rich(new File(root, "notice-source-hub"));
        hubSource.put("app_settings", AutoStartPolicy.AUTO_RECORD_KEY, true); hubSource.put("app_settings", HomeStyle.KEY, HomeStyle.WIDGETS);
        BackupTestStore fromHub = BackupArchiveTest.phone(new File(root, "notice-hub"));
        fromHub.restore(hubSource.export(BackupTestStore.all()), BackupTestStore.all(), true, null);
        check(!fromHub.preferences().get("app_settings").containsKey(HomeStyle.RESTORED_NOTICE_KEY), "a Hub backup marks nothing");
        // Note 3: a pre-Hub backup has no moment switches; restoring it keeps this phone's instead of dropping them.
        for (boolean replace : new boolean[]{true, false}) {
            BackupTestStore phone = BackupArchiveTest.phone(new File(root, "home-moments-" + replace));
            phone.put("app_settings", HomeMoment.CHARGING_KEY, false); phone.put("app_settings", HomeMoment.RIDE_KEY, false);
            phone.put("app_settings", HomeMoment.RECORDING_KEY, false);
            phone.restore(preHub, replace ? BackupTestStore.all() : set(BackupRegistry.PREFERENCES), replace, null);
            Map<String, Object> app = phone.preferences().get("app_settings");
            check(Boolean.FALSE.equals(app.get(HomeMoment.RECORDING_KEY)),
                    (replace ? "Replace everything" : "App preferences") + " from a pre-Hub backup keeps this phone's recording moment switch: " + app);
            check(Boolean.FALSE.equals(app.get(HomeMoment.CHARGING_KEY)) && Boolean.FALSE.equals(app.get(HomeMoment.RIDE_KEY)),
                    (replace ? "Replace everything" : "App preferences") + " from a pre-Hub backup keeps this phone's moment switches: " + app);
        }
        BackupTestStore noMoments = BackupArchiveTest.phone(new File(root, "home-moments-none"));
        noMoments.restore(preHub, BackupTestStore.all(), true, null);
        check(!noMoments.preferences().get("app_settings").containsKey(HomeMoment.CHARGING_KEY)
                && !noMoments.preferences().get("app_settings").containsKey(HomeMoment.RIDE_KEY), "a phone without switches gets none (absent means on)");
        BackupTestStore momentSource = BackupTestStore.rich(new File(root, "home-moments-source"));
        momentSource.put("app_settings", HomeStyle.KEY, HomeStyle.WIDGETS); momentSource.put("app_settings", HomeMoment.RIDE_KEY, false);
        BackupTestStore applied = BackupArchiveTest.phone(new File(root, "home-moments-applied"));
        applied.put("app_settings", HomeMoment.CHARGING_KEY, false);
        applied.restore(momentSource.export(BackupTestStore.all()), set(BackupRegistry.PREFERENCES), false, null);
        Map<String, Object> afterHub = applied.preferences().get("app_settings");
        check(!afterHub.containsKey(HomeMoment.CHARGING_KEY) && Boolean.FALSE.equals(afterHub.get(HomeMoment.RIDE_KEY)),
                "a Hub backup applies its switches as backed up (its absent charging switch means on): " + afterHub);
    }

    private static void freshInstall(File root, BackupTestStore source) throws Exception {
        BackupTestStore fresh = new BackupTestStore(new File(root, "fresh"));
        Set<String> chosen = set(BackupRegistry.RIDES, BackupRegistry.DASHBOARDS);
        BackupArchive.Prepared prepared = fresh.stage(source.export(chosen));
        List<BackupArchive.Destination> needed = BackupArchive.destinations(fresh, prepared, chosen);
        check(needed.size() == 2 && needed.get(0).suggested == null && !needed.get(0).addable && needed.get(1).suggested == null, "without Scooters a new phone can only skip scooter data");
        BackupArchive.Plan plan = fresh.plan(prepared, chosen, false, BackupArchive.SKIP);
        check(plan.additions.isEmpty() && plan.preferences.isEmpty() && plan.lines.contains("3 rides skipped · scooter not restored") && plan.lines.contains("Dashboards for 2 scooters skipped · not restored"), "everything skipped is listed: " + plan.lines);
        BackupArchive.discard(fresh, prepared);
        check(!BackupTransaction.needsRecovery(fresh), "a cancelled review leaves no staging");
        BackupArchive.Prepared onlyPrefs = fresh.stage(source.export(set(BackupRegistry.PREFERENCES)));
        BackupArchive.Plan prefs = fresh.plan(onlyPrefs, set(BackupRegistry.PREFERENCES), false, null);
        check(onlyPrefs.sources.isEmpty() && prefs.lines.get(0).equals("App preferences: replaces 13 settings") && prefs.lines.contains("Online map: on"), "an App-preferences-only file carries no scooter table and says the online map will be on: " + prefs.lines);
        BackupTransaction.apply(fresh, prefs);
        check(Boolean.TRUE.equals(fresh.preferences().get("app_settings").get("map_basemap_enabled")) && Boolean.TRUE.equals(fresh.preferences().get("app_settings").get("map_basemap_explained")), "the online map choice is restored as recorded");
    }

    private static void chargeLimit(File root) throws Exception {
        BackupTestStore phone = BackupArchiveTest.phone(new File(root, "charge-limit"));
        Set<String> local = new HashSet<>(); List<String> newest = new ArrayList<>();
        for (String name : new File(phone.files(), "charge-recordings").list()) local.add(name.substring(0, 36));
        // The store's count less five: this phone holds one charge already (BackupArchiveTest.phone).
        for (int i = 0; i < ChargeSessionStore.MAX_RECORDINGS - 6; i++) local.add(phone.charge(C, 1761000000000L + i * 1000000L, false));
        BackupTestStore source = new BackupTestStore(new File(root, "charge-limit-source"));
        for (int i = 0; i < 15; i++) { String id = source.charge(A, 1760000000000L + i * 1000000L, false); if (i >= 10) newest.add("charge-recordings/" + id + ".csv"); }
        BackupArchive.Plan plan = phone.plan(phone.stage(source.export(set(BackupRegistry.CHARGES))), set(BackupRegistry.CHARGES), false, C);
        String limit = "10 charges skipped · " + ChargeSessionStore.MAX_RECORDINGS + "-charge limit";
        check(plan.lines.contains("Charges: 5 new · 0 already here · 0 kept here") && plan.lines.contains(limit), "a merge never passes the charge limit and says what it skipped: " + plan.lines);
        check(new HashSet<>(plan.additions).equals(new HashSet<>(newest)), "the newest backup charges fill the free places: " + plan.additions);
        BackupTransaction.apply(phone, plan);
        File folder = new File(phone.files(), "charge-recordings"); new ChargeSessionStore(folder);
        Set<String> after = new HashSet<>(); for (String name : folder.list()) after.add(name.substring(0, 36));
        check(local.size() == ChargeSessionStore.MAX_RECORDINGS - 5 && after.size() == ChargeSessionStore.MAX_RECORDINGS && after.containsAll(local), "the next start prunes nothing, so this phone's charges all stay");
        BackupArchive.Plan full = phone.plan(phone.stage(source.export(set(BackupRegistry.CHARGES))), set(BackupRegistry.CHARGES), false, C);
        check(full.additions.isEmpty() && full.lines.contains("Charges: 0 new · 5 already here · 0 kept here") && full.lines.contains(limit), "a full store adds nothing: " + full.lines);
    }

    /**
     * A saved scooter whose ID the charge store refuses (#452 review, round 2: BackupProfiles takes any non-empty ID up to
     * 128 characters, ChargeSessionStore only [A-Za-z0-9_-]; Volt makes UUIDs, so only a hand-edited backup brings one).
     * Restoring onto it leaves that scooter's charges out and restores everything else, where the charge step used to
     * refuse the whole restore. A valid destination in the same restore still gets its charges.
     */
    private static void refusedChargeId(File root) throws Exception {
        String odd = "hand edited.id";
        check(!ChargeSessionStore.validProfile(odd) && !ChargeSessionStore.validProfile("") && !ChargeSessionStore.validProfile(null)
                && !ChargeSessionStore.validProfile(String.join("", Collections.nCopies(129, "x"))) && ChargeSessionStore.validProfile(C) && ChargeSessionStore.validProfile("a_B-9"),
                "validProfile is the store's own rule");
        BackupTestStore phone = BackupArchiveTest.phone(new File(root, "refused-id"));
        // A hand-edited backup restored earlier put the odd ID on this phone (BackupProfiles takes it).
        phone.put("profiles", "items", "[" + BackupTestStore.profileItem(C, "Phone UT5", "0123456789AB", "SERIAL-A") + ","
                + BackupTestStore.profileItem(odd, "Hand edited", "", "SERIAL-X") + "]");
        check(BackupArchive.profiles(phone.preferences()).size() == 2, "the odd ID is a saved scooter here");
        BackupTestStore source = new BackupTestStore(new File(root, "refused-id-source"));
        source.put("profiles", "items", "[" + BackupTestStore.profileItem(A, "First", "", "A-ONLY") + "," + BackupTestStore.profileItem(B, "Second", "", "B-ONLY") + "]");
        String toOdd = source.charge(A, 1760000000000L, false), toC = source.charge(B, 1760100000000L, false);
        source.ride(A, 1760200000000L, false, "A's ride");
        Set<String> categories = set(BackupRegistry.CHARGES, BackupRegistry.RIDES);
        BackupArchive.Prepared prepared = phone.stage(source.export(categories));
        Map<String, String> chosen = new LinkedHashMap<>(); chosen.put(A, odd); chosen.put(B, C);
        BackupArchive.Plan plan = BackupArchive.plan(phone, prepared, categories, false, chosen);
        check(!plan.additions.contains("charge-recordings/" + toOdd + ".csv") && plan.additions.contains("charge-recordings/" + toC + ".csv"),
                "the odd scooter's charge is left out; the other scooter's is restored: " + plan.additions);
        check(plan.lines.contains("Charges: 1 new · 0 already here · 0 kept here") && plan.lines.contains("Rides: 1 new · 0 already here · 0 kept here"), "the other categories as usual: " + plan.lines);
        // #670 review, F01: the left-out charge is listed with the ones not restored, never silently dropped.
        check(plan.lines.contains("1 charge skipped · scooter not restored"), "the preview lists the charge it leaves out: " + plan.lines);
        BackupTransaction.apply(phone, plan);
        int ridesForOdd = 0; for (RideStore.Summary ride : new RideStore(new File(phone.files(), "rides")).list()) if (ride.scooterId.equals(odd)) ridesForOdd++;
        check(ridesForOdd == 1, "its ride is restored");
        ChargeSessionStore store = new ChargeSessionStore(new File(phone.files(), "charge-recordings"));
        check(store.history(odd, 0).isEmpty() && store.history(C, 0).size() == 2, "its charge history reads as empty (never a throw), and C has its own and the restored one");
    }

    private static void noScooterLayout(File root, BackupTestStore source) throws Exception {
        BackupTestStore skipped = new BackupTestStore(new File(root, "no-scooter-source"));
        Files.copy(source.prefsFile().toPath(), skipped.prefsFile().toPath(), StandardCopyOption.REPLACE_EXISTING);
        skipped.put("app_settings", "dashboard_v1_unconfigured", "[{\"id\":\"example\"}]"); skipped.put("app_settings", "dashboard_slot_v1_unconfigured_2", "seeded");
        check(BackupArchive.inventory(skipped).get(BackupRegistry.DASHBOARDS)[0] == 2, "Home's no-scooter layout is not counted as a scooter");
        byte[] complete = skipped.export(BackupTestStore.all());
        BackupTestStore phone = BackupArchiveTest.phone(new File(root, "no-scooter-merge"));
        BackupArchive.Prepared prepared = phone.stage(complete);
        check(prepared.categories.get(BackupRegistry.DASHBOARDS) == 2, "the restore list counts real scooters only");
        List<BackupArchive.Destination> needed = BackupArchive.destinations(phone, prepared, set(BackupRegistry.DASHBOARDS));
        check(needed.size() == 2 && !needed.get(0).source.equals(BackupArchive.NO_SCOOTER) && !needed.get(1).source.equals(BackupArchive.NO_SCOOTER), "no phantom scooter needs a destination");
        BackupArchive.Plan plan = phone.plan(prepared, set(BackupRegistry.DASHBOARDS), false, BackupArchive.SKIP);
        check(!plan.lines.toString().contains("Saved scooter") && !phone.preferences().get("app_settings").containsKey("dashboard_v1_unconfigured"), "a merge never maps the no-scooter layout: " + plan.lines);
        BackupArchive.discard(phone, prepared);
        BackupTestStore cleared = new BackupTestStore(new File(root, "no-scooter-replace"));
        cleared.restore(complete, BackupTestStore.all(), true, null);
        check("seeded".equals(cleared.preferences().get("app_settings").get("dashboard_slot_v1_unconfigured_2")), "Replace everything keeps the no-scooter layout exactly");
    }
}
