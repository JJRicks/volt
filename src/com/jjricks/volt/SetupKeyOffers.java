package com.jjricks.volt;

import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.AtomicMoveNotSupportedException;
import java.nio.file.Files;
import java.nio.file.StandardCopyOption;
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
 * It lives in a store of its own, never the made keys' one, so these keys never get the made-key popup and diagnostics
 * never call them made. The store is this phone's setup state, as the iPhone's AccountKeyOffers is: a file in no-backup
 * storage (BackupRegistry.ROOTS), never in a backup. A file that can't be read reads as empty, which only ever keeps a
 * profile (no record: setup keeps it) and sends as before (no record: no tie).
 */
final class SetupKeyOffers {
    /** The file, in the app's no-backup storage: one line per record, NewOwnerKey.key(profile ID), a tab, the record. */
    static final String FILE = "setup-key-offers";

    private static final Map<String, Map<String, String>> CACHE = new HashMap<>();

    private SetupKeyOffers() { }

    /** The records in this file, read once per process and kept in memory (the connection reads them on every owner check). */
    static NewOwnerKey.Records records(File file) {
        return new NewOwnerKey.Records() {
            @Override public String get(String key) { return SetupKeyOffers.get(file, key); }
            @Override public boolean write(String key, String value) { return SetupKeyOffers.write(file, key, value); }
        };
    }

    /** Whether a profile setup may remove has a record that lets it go: never offered, or refused by the scooter it was tied to. */
    static boolean releasable(String record) { return record != null && NewOwnerKey.tie(record).isEmpty(); }

    private static synchronized String get(File file, String key) { return loaded(file).get(key); }

    /**
     * put (value non-null) or remove (null), then the whole file to a synced temporary sibling renamed over the old one.
     * Memory changes only once the file did, so a failed write leaves what was there (NewOwnerKey.save then writes it back,
     * which changes nothing).
     */
    private static synchronized boolean write(File file, String key, String value) {
        if (!plain(key) || (value != null && !plain(value))) return false;
        Map<String, String> next = new HashMap<>(loaded(file));
        if (value == null) next.remove(key); else next.put(key, value);
        try { save(file, next); } catch (IOException | RuntimeException failed) { return false; }
        CACHE.put(file.getAbsolutePath(), next);
        return true;
    }

    private static Map<String, String> loaded(File file) {
        Map<String, String> records = CACHE.get(file.getAbsolutePath());
        if (records == null) { records = read(file); CACHE.put(file.getAbsolutePath(), records); }
        return records;
    }

    /** The file's records; none for a missing file, and none for one that can't be read (see the class note). */
    static Map<String, String> read(File file) {
        Map<String, String> records = new HashMap<>();
        if (!file.isFile()) return records;
        try {
            for (String line : new String(Files.readAllBytes(file.toPath()), StandardCharsets.UTF_8).split("\n", -1)) {
                if (line.isEmpty()) continue;
                int tab = line.indexOf('\t');
                if (tab <= 0 || tab != line.lastIndexOf('\t') || tab == line.length() - 1) throw new IOException(FILE);
                records.put(line.substring(0, tab), line.substring(tab + 1));
            }
        } catch (IOException | RuntimeException unreadable) { records.clear(); }
        return records;
    }

    /** A key or record the line format can hold: not empty, no tab or line break. */
    private static boolean plain(String text) { return !text.isEmpty() && text.indexOf('\t') < 0 && text.indexOf('\n') < 0 && text.indexOf('\r') < 0; }

    private static void save(File file, Map<String, String> records) throws IOException {
        File parent = file.getParentFile();
        if (parent != null && !parent.isDirectory() && !parent.mkdirs()) throw new IOException(FILE);
        StringBuilder text = new StringBuilder();
        for (Map.Entry<String, String> record : new java.util.TreeMap<>(records).entrySet()) text.append(record.getKey()).append('\t').append(record.getValue()).append('\n');
        File temporary = new File(parent, file.getName() + ".tmp");
        try (FileOutputStream out = new FileOutputStream(temporary)) {
            out.write(text.toString().getBytes(StandardCharsets.UTF_8)); out.flush(); out.getFD().sync();
        }
        try { Files.move(temporary.toPath(), file.toPath(), StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING); }
        catch (AtomicMoveNotSupportedException unsupported) { Files.move(temporary.toPath(), file.toPath(), StandardCopyOption.REPLACE_EXISTING); }
    }

    /** Tests only: forget what this process read, as a new process would. */
    static synchronized void forgetCache() { CACHE.clear(); }
}
