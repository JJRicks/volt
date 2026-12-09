package com.jjricks.volt;

import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.StandardCopyOption;
import java.util.ArrayList;
import java.util.Collections;
import java.util.LinkedHashMap;
import java.util.List;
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
 * Volt 2.0.8's development builds kept these records in a no-backup file ({@link #LEGACY_FILE}); {@link #fold} moves
 * them in. The file goes only once every line in it was a record and every record is stored; a record that couldn't be
 * stored stays in the file and is honoured from it ({@link #records(NewOwnerKey.Records, Map)}), and a line that isn't
 * a record, or a file that can't be read, keeps the file (#989 round 1, F05 and F08).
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
     * As {@link #records(NewOwnerKey.Records)}, also honouring a development build's records not yet stored
     * ({@link #fold}'s result): each read is NewOwnerKey.merged of the stored record and the file's, so a tie in the file
     * still keeps the key from every other scooter while the store refuses it (F08). Writes go to the store only.
     */
    static NewOwnerKey.Records records(NewOwnerKey.Records store, Map<String, String> unfolded) {
        NewOwnerKey.Records records = records(store);
        if (unfolded == null || unfolded.isEmpty()) return records;
        return new NewOwnerKey.Records() {
            @Override public String get(String key) { return NewOwnerKey.merged(records.get(key), unfolded.get(key)); }
            @Override public boolean write(String key, String value) { return records.write(key, value); }
        };
    }

    /**
     * Stores a development build's file records in {@code store}: each profile's record becomes NewOwnerKey.merged of
     * the one already stored and the file's (a tie wins; nothing is loosened). Returns the records not stored (a write
     * that failed or threw), empty once every one is.
     */
    static Map<String, String> adopt(Map<String, String> legacy, NewOwnerKey.Records store) {
        Map<String, String> left = new LinkedHashMap<>();
        NewOwnerKey.Records records = records(store);
        for (Map.Entry<String, String> entry : legacy.entrySet()) {
            boolean stored;
            try {
                String here = records.get(entry.getKey()), kept = NewOwnerKey.merged(here, entry.getValue());
                stored = kept == null || kept.equals(here) || NewOwnerKey.save(records, entry.getKey(), here, kept);
            } catch (RuntimeException failed) { stored = false; }
            if (!stored) left.put(entry.getKey(), entry.getValue());
        }
        return left;
    }

    /** A development build's file as read: its records, and the lines that aren't records. */
    static final class Legacy {
        /** NewOwnerKey.key(profile ID) → record, in the file's order. */
        final Map<String, String> records = new LinkedHashMap<>();
        /** Lines that aren't a record, kept in the file as they are. */
        final List<String> damaged = new ArrayList<>();
        /** The file exists but couldn't be read: nothing is known, so it stays. */
        boolean unreadable;
    }

    /** Reads a development build's file: none for a missing file; a line that isn't a record is kept aside, not dropped. */
    static Legacy legacy(File file) {
        Legacy legacy = new Legacy();
        if (!file.exists()) return legacy;
        String text;
        try { text = new String(Files.readAllBytes(file.toPath()), StandardCharsets.UTF_8); }
        catch (IOException | RuntimeException unreadable) { legacy.unreadable = true; return legacy; }
        for (String line : text.split("\n", -1)) {
            if (line.isEmpty()) continue;
            int tab = line.indexOf('\t');
            boolean record = tab > 0 && tab == line.lastIndexOf('\t') && tab < line.length() - 1;
            String key = record ? line.substring(0, tab) : null;
            if (record && key.startsWith(NewOwnerKey.PREFIX) && key.length() > NewOwnerKey.PREFIX.length() && !legacy.records.containsKey(key))
                legacy.records.put(key, line.substring(tab + 1));
            else legacy.damaged.add(line);
        }
        return legacy;
    }

    /**
     * Moves a development build's file into {@code store} ({@link #adopt}) and returns the records still only in the
     * file, for {@link #records(NewOwnerKey.Records, Map)} to honour. Never deletes a record it hasn't stored: the file
     * goes only when it was read, every line was a record and every record is stored; when only some are stored it is
     * rewritten (a whole new file, then a rename) with what is left, and a rewrite that fails keeps the file as it was,
     * whose ties are then folded in again (never loosened). A file that can't be read stays as it is for the next try,
     * and a line that isn't a record stays in it. Never throws.
     */
    static Map<String, String> fold(File file, NewOwnerKey.Records store) {
        try {
            if (!file.exists()) return Collections.emptyMap();
            Legacy legacy = legacy(file);
            if (legacy.unreadable) return Collections.emptyMap();
            Map<String, String> left = adopt(legacy.records, store);
            File tmp = new File(file.getPath() + ".tmp");
            if (left.isEmpty() && legacy.damaged.isEmpty()) {
                if (file.delete()) tmp.delete();
            } else if (left.size() < legacy.records.size()) {
                StringBuilder kept = new StringBuilder();
                for (String line : legacy.damaged) kept.append(line).append('\n');
                for (Map.Entry<String, String> entry : left.entrySet()) kept.append(entry.getKey()).append('\t').append(entry.getValue()).append('\n');
                try {
                    try (FileOutputStream out = new FileOutputStream(tmp)) { out.write(kept.toString().getBytes(StandardCharsets.UTF_8)); out.getFD().sync(); }
                    Files.move(tmp.toPath(), file.toPath(), StandardCopyOption.REPLACE_EXISTING, StandardCopyOption.ATOMIC_MOVE);
                } catch (IOException | RuntimeException rewrite) { tmp.delete(); return legacy.records; }
            }
            return left;
        } catch (RuntimeException failed) { return Collections.emptyMap(); }
    }
}
