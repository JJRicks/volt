package com.jjricks.volt;

import java.io.File;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.util.HashMap;
import java.util.Map;

/**
 * Whether a key setup saved from its identity step (typed, or an owner file's text pasted there) went to a scooter. An
 * unowned or reset scooter takes the first owner key it hears, so a mistyped key may now be on one whose reply was lost;
 * the rider doesn't know that key, so setup must never delete its profile while a scooter may hold it (the owner's rule:
 * no path may drop an owner key without a saved backup). The record is NewOwnerKey's (made: never offered; a scooter
 * address: tied to it; offered: the tied scooter refused it), written by the same offerTo and refusedBy, just before the
 * owner check and on its refusal (OnboardingScreen.keyOffered, keyRefused).
 *
 * It lives in app_settings under a prefix of its own ({@link #PREFIX} + profile ID), never the made keys' one, so these
 * keys never get the made-key popup and diagnostics never call them made. Like a made key's record it travels with its
 * profile in backups (Scooters & setup keys; BackupRegistry, BackupArchive), restored by NewOwnerKey.merged, which
 * never loosens this phone's record: a restore on another phone keeps the tie, so that phone never offers the key to a
 * second scooter either (#972's F01).
 *
 * Volt 2.0.8's development builds kept these records in a no-backup file ({@link #LEGACY_FILE}); {@link #legacy} reads
 * it once so OnboardingScreen can fold it in. A file that can't be read reads as empty, which only ever keeps a profile
 * (no record: setup keeps it) and sends as before (no record: no tie).
 */
final class SetupKeyOffers {
    /** The app_settings key prefix: {@code PREFIX + profile ID} → NewOwnerKey's record. */
    static final String PREFIX = "setup_key_offer";
    /** Where development builds of 2.0.8 kept these records, in no-backup storage: one line per record, NewOwnerKey.key(profile ID), a tab, the record. */
    static final String LEGACY_FILE = "setup-key-offers";

    private SetupKeyOffers() { }

    /** The app_settings key holding this profile's record. */
    static String key(String profileId) { return PREFIX + profileId; }

    /**
     * NewOwnerKey's Records read and write under NewOwnerKey.key(profile ID); this maps each to {@link #key} in
     * {@code store} (SharedPreferences' memory and commit(), as made keys' records), so the same offerTo, refusedBy and
     * recordNew drive both stores.
     */
    static NewOwnerKey.Records records(NewOwnerKey.Records store) {
        return new NewOwnerKey.Records() {
            @Override public String get(String key) { return store.get(stored(key)); }
            @Override public boolean write(String key, String value) { return store.write(stored(key), value); }
        };
    }

    /** The app_settings key for one of NewOwnerKey's record keys. */
    static String stored(String recordKey) {
        if (!recordKey.startsWith(NewOwnerKey.PREFIX) || recordKey.length() == NewOwnerKey.PREFIX.length()) throw new IllegalArgumentException(recordKey);
        return key(recordKey.substring(NewOwnerKey.PREFIX.length()));
    }

    /** Whether a profile setup may remove has a record that lets it go: never offered, or refused by the scooter it was tied to. */
    static boolean releasable(String record) { return record != null && NewOwnerKey.tie(record).isEmpty(); }

    /**
     * Folds a development build's file records into {@code store}: each profile's record becomes NewOwnerKey.merged of
     * the one already stored and the file's (a tie wins; nothing is loosened). True once every record is stored, so the
     * caller may delete the file; false leaves the file for the next try.
     */
    static boolean adopt(Map<String, String> legacy, NewOwnerKey.Records store) {
        boolean all = true;
        for (Map.Entry<String, String> entry : legacy.entrySet()) {
            String id;
            try { id = stored(entry.getKey()).substring(PREFIX.length()); } catch (IllegalArgumentException foreign) { continue; }
            NewOwnerKey.Records records = records(store);
            String here = records.get(entry.getKey()), kept = NewOwnerKey.merged(here, entry.getValue());
            if (kept == null || kept.equals(here)) continue;
            try { all &= NewOwnerKey.save(records, NewOwnerKey.key(id), here, kept); } catch (RuntimeException failed) { all = false; }
        }
        return all;
    }

    /** A development build's file records; none for a missing file, and none for one that can't be read (see the class note). */
    static Map<String, String> legacy(File file) {
        Map<String, String> records = new HashMap<>();
        if (!file.isFile()) return records;
        try {
            for (String line : new String(Files.readAllBytes(file.toPath()), StandardCharsets.UTF_8).split("\n", -1)) {
                if (line.isEmpty()) continue;
                int tab = line.indexOf('\t');
                if (tab <= 0 || tab != line.lastIndexOf('\t') || tab == line.length() - 1) throw new IOException(LEGACY_FILE);
                records.put(line.substring(0, tab), line.substring(tab + 1));
            }
        } catch (IOException | RuntimeException unreadable) { records.clear(); }
        return records;
    }
}
