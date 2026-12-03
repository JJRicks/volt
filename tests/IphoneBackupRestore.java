package com.jjricks.volt;

import java.io.File;
import java.io.IOException;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.TreeSet;

/**
 * The way back to Android (tools/ios/replay-check.sh): Volt's Java applies a backup the iPhone wrote from its own stores
 * (volt-digest stores, from BackupTestStore.rich's complete backup), as Android's restore does, into Java's test store.
 *
 * - Add onto a phone that already has both scooters under Android's own (lower-case) IDs and nothing else: Java's own
 *   suggestions map the iPhone's upper-case IDs onto them, so no second copy of a scooter is made, and the rides,
 *   charges, per-scooter settings and history all end up under Android's IDs; nothing is left under the iPhone's.
 * - Replace everything onto an empty phone: the iPhone's scooters with their key, and every ride, charge, per-scooter
 *   setting and history profile under one of them.
 *
 * What the phone holds afterwards is read back with Java's own reader (the phone exported and staged again). Exits 1 with
 * the reason on the first difference; prints one summary line otherwise. Synthetic data only.
 *
 * Usage: IphoneBackupRestore <iphone.voltbackup> <work folder (new)>
 */
final class IphoneBackupRestore {
    private IphoneBackupRestore() { }
    static final String A = BackupTestStore.A, B = BackupTestStore.B;

    public static void main(String[] args) throws Exception {
        if (args.length != 2) { System.err.println("usage: IphoneBackupRestore <iphone.voltbackup> <work folder>"); System.exit(2); }
        File file = new File(args[0]), work = new File(args[1]);
        if (work.exists()) { System.err.println("The work folder exists: " + work); System.exit(2); }
        try {
            String add = add(file, new File(work, "add")), replace = replace(file, new File(work, "replace"));
            System.out.println("iphone backup applied by Java: " + add + "; " + replace);
        } catch (AssertionError failure) {
            System.err.println("IphoneBackupRestore: " + failure.getMessage()); System.exit(1);
        } finally { BackupTestStore.delete(work); }
    }

    static void check(boolean ok, String what) { if (!ok) throw new AssertionError(what); }

    /** What a phone holds, read back as Android would read a backup of it. */
    static BackupArchive.Prepared holdings(BackupTestStore phone, File root) throws IOException {
        BackupTestStore reader = new BackupTestStore(root);
        return reader.stage(phone.export(BackupTestStore.all()));
    }
    static Set<String> profilesOf(List<BackupArchive.Recording> recordings) { Set<String> r = new TreeSet<>(); for (BackupArchive.Recording x : recordings) r.add(x.profile); return r; }
    /** Every scooter ID a per-scooter setting is kept under. */
    static Set<String> settingProfiles(Map<String, Map<String, Object>> prefs) {
        Set<String> result = new TreeSet<>();
        for (String name : BackupRegistry.NAMESPACES) if (prefs.get(name) != null) for (String key : prefs.get(name).keySet()) {
            BackupRegistry.Rule rule = BackupRegistry.rule(name, key);
            if (rule != null && rule.perProfile && rule.profile(key) != null && !rule.profile(key).equals(BackupArchive.NO_SCOOTER)) result.add(rule.profile(key));
        }
        return result;
    }
    static List<String> ids(BackupArchive.Prepared p) { List<String> r = new ArrayList<>(); for (BackupProfiles.Profile x : p.profiles) r.add(x.id); return r; }

    /** Add onto a phone with the same two scooters under Android's IDs (the profiles only: no rides, charges or history). */
    static String add(File file, File root) throws IOException {
        BackupTestStore rich = BackupTestStore.rich(new File(root, "rich"));
        BackupTestStore phone = new BackupTestStore(new File(root, "phone"));
        Map<String, Map<String, Object>> prefs = BackupTestStore.empty();
        prefs.get("profiles").putAll(rich.preferences().get("profiles"));
        phone.write(prefs);
        BackupArchive.Prepared staged = phone.stage(file, BackupTestStore.PASSWORD);
        String a = A.toUpperCase(java.util.Locale.ROOT), b = B.toUpperCase(java.util.Locale.ROOT);
        check(ids(staged).equals(Arrays.asList(a, b)), "the iPhone's backup holds its own spelling of the IDs: " + ids(staged));
        Map<String, String> chosen = new LinkedHashMap<>();
        for (BackupArchive.Destination d : BackupArchive.destinations(phone, staged, BackupTestStore.all())) chosen.put(d.source, d.suggested);
        Map<String, String> expected = new LinkedHashMap<>(); expected.put(a, A); expected.put(b, B);
        check(chosen.equals(expected), "Java's suggestions put each of the iPhone's scooters on Android's own: " + chosen);
        BackupTransaction.apply(phone, BackupArchive.plan(phone, staged, BackupTestStore.all(), false, chosen));
        BackupArchive.Prepared now = holdings(phone, new File(root, "read"));
        check(ids(now).equals(Arrays.asList(A, B)), "no second copy of a scooter: " + ids(now));
        check(now.rides.size() == 3 && profilesOf(now.rides).equals(new TreeSet<>(Arrays.asList(A, B))), "rides under Android's IDs: " + profilesOf(now.rides));
        check(now.charges.size() == 2 && profilesOf(now.charges).equals(new TreeSet<>(Arrays.asList(A, B))), "charges under Android's IDs: " + profilesOf(now.charges));
        check(new TreeSet<>(now.history).equals(new TreeSet<>(Arrays.asList(A, B))), "history under Android's IDs: " + now.history);
        check(now.orphans.isEmpty(), "no ride without its scooter: " + now.orphans);
        Set<String> settings = settingProfiles(phone.preferences());
        check(settings.equals(new TreeSet<>(Arrays.asList(A, B))), "per-scooter settings under Android's IDs only: " + settings);
        check(BackupArchive.profiles(phone.preferences()).get(0).identity.equals("ABCDEF012345"), "A keeps its owner key");
        return "Add onto the same scooters: 2 scooters, " + now.rides.size() + " rides, " + now.charges.size() + " charges, history " + now.history.size()
                + ", per-scooter settings under " + settings.size() + " IDs, none under the iPhone's";
    }

    /** Replace everything onto an empty phone. */
    static String replace(File file, File root) throws IOException {
        BackupTestStore phone = new BackupTestStore(new File(root, "phone"));
        phone.write(BackupTestStore.empty());
        BackupArchive.Prepared staged = phone.stage(file, BackupTestStore.PASSWORD);
        check(staged.complete, "the iPhone's complete backup is complete");
        BackupTransaction.apply(phone, BackupArchive.plan(phone, staged, BackupTestStore.all(), true, new LinkedHashMap<>()));
        BackupArchive.Prepared now = holdings(phone, new File(root, "read"));
        Set<String> scooters = new TreeSet<>(ids(now));
        check(scooters.size() == 2, "two scooters: " + scooters);
        check(now.rides.size() == 3 && scooters.containsAll(profilesOf(now.rides)), "rides under the restored scooters: " + profilesOf(now.rides));
        check(now.charges.size() == 2 && scooters.containsAll(profilesOf(now.charges)), "charges under the restored scooters: " + profilesOf(now.charges));
        check(scooters.containsAll(now.history) && now.history.size() == 2, "history under the restored scooters: " + now.history);
        check(now.orphans.isEmpty(), "no ride without its scooter: " + now.orphans);
        Set<String> settings = settingProfiles(phone.preferences());
        check(scooters.containsAll(settings) && settings.size() == 2, "per-scooter settings under the restored scooters: " + settings);
        BackupProfiles.Profile first = BackupArchive.profiles(phone.preferences()).get(0);
        check(first.identity.equals("ABCDEF012345"), "the owner key came back with its scooter");
        Set<String> rideIds = new LinkedHashSet<>(); for (BackupArchive.Recording r : now.rides) rideIds.add(r.id);
        check(rideIds.size() == 3, "each ride once");
        return "Replace everything: 2 scooters with the key, " + now.rides.size() + " rides, " + now.charges.size() + " charges, history " + now.history.size()
                + ", per-scooter settings under " + settings.size() + " IDs";
    }
}
