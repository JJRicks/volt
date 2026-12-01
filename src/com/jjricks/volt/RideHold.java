package com.jjricks.volt;

import java.io.File;
import java.io.IOException;
import java.nio.file.Files;
import java.util.ArrayList;
import java.util.List;

/**
 * Rides the short-ride rule discarded (RideStore.kept), held for {@link #KEEP_MS} so Undo can bring one back (owner, Nov 24
 * 2026). Each is a folder named by its ride id under the holding folder, which lives in the app's no-backup storage
 * (getNoBackupFilesDir): outside the ride list, every backup, the app data export and Android's own backup, and, unlike the
 * cache it lived in before 2.0.7 ({@link #migrate}), never cleared by Android. Its files are moved in and back exactly as they were,
 * never copied, so a ride is in one place at a time. The folder's modified time is when the ride was held; files added to
 * it later (the phone track, once its recorder finishes) keep that time. Everything is on disk, so a process death in
 * between loses nothing.
 */
final class RideHold {
    /** How long a discarded ride stays restorable. */
    static final long KEEP_MS = 24L * 60 * 60 * 1000;
    private final File root;

    RideHold(File root) { this.root = root; }

    /** Ride ids are UUIDs (RideStore): only one in its own canonical form names an entry. */
    static boolean validId(String id) {
        try { return id != null && java.util.UUID.fromString(id).toString().equalsIgnoreCase(id); }
        catch (IllegalArgumentException invalid) { return false; }
    }
    private File entry(String id) {
        if (!validId(id)) throw new IllegalArgumentException();
        return new File(root, id);
    }

    /** Whether the ride is held now. */
    synchronized boolean holds(String id) { return validId(id) && entry(id).isDirectory(); }

    /**
     * Moves the ride's files (those that exist) into a new holding entry stamped with wallMs. False when nothing could be held:
     * then whatever moved is put back, and the caller keeps the ride.
     */
    synchronized boolean hold(String id, long wallMs, File... files) {
        File entry = entry(id);
        if (entry.exists() || !(root.isDirectory() || root.mkdirs()) || !entry.mkdir()) return false;
        if (!moveIn(entry, files)) { putBack(entry, files); entry.delete(); return false; }
        entry.setLastModified(Math.max(0, wallMs));
        return true;
    }

    /** Adds files (those that exist) to a held ride, keeping its stamp. False when it isn't held or a move failed. */
    synchronized boolean add(String id, File... files) {
        File entry = entry(id);
        if (!entry.isDirectory()) return false;
        long stamp = entry.lastModified();
        boolean moved = moveIn(entry, files);
        entry.setLastModified(stamp);
        return moved;
    }

    /**
     * Moves a held ride back: its journal to journal, and each other held file to the target of the same name. Nothing moves
     * unless the journal is held and no target already exists; then the entry is removed. False when there was nothing to
     * restore (never held, or purged) or a target is taken, which leaves everything where it is.
     */
    synchronized boolean restore(String id, File journal, File... others) {
        File entry = entry(id);
        if (!new File(entry, journal.getName()).isFile()) return false;
        List<File> targets = new ArrayList<>();
        for (File other : others) if (new File(entry, other.getName()).isFile()) targets.add(other);
        targets.add(journal);
        for (File target : targets) if (target.exists()) return false;
        for (File target : targets) {
            File parent = target.getParentFile();
            if (parent != null && !parent.isDirectory() && !parent.mkdirs()) return false;
        }
        // The journal last: once it is back, the ride is in the list with its phone files beside it.
        for (File target : targets) {
            try { Files.move(new File(entry, target.getName()).toPath(), target.toPath()); }
            catch (IOException | RuntimeException failed) { return false; }
        }
        delete(entry);
        return true;
    }

    /**
     * Removes every entry held more than KEEP_MS before nowWallMs, or stamped more than KEEP_MS after it (a clock set back).
     * Returns the ids removed.
     */
    synchronized List<String> purge(long nowWallMs) {
        List<String> removed = new ArrayList<>();
        File[] entries = root.listFiles();
        if (entries == null) return removed;
        for (File entry : entries) {
            if (!entry.isDirectory()) { entry.delete(); continue; }
            long age = nowWallMs - entry.lastModified();
            if (age > KEEP_MS || age < -KEEP_MS) { delete(entry); removed.add(entry.getName()); }
        }
        return removed;
    }

    /**
     * Moves every ride held in the old holding folder (the app's cache, before 2.0.7) into this one, each with its stamp, and
     * removes the old folder once it is empty; anything there that isn't a held ride goes, as the cache's purge would have
     * taken it. Each ride moves as one folder rename, so a process death between two leaves every ride whole in one place,
     * and the next start moves the rest. A ride found in both places (a move that had to go file by file and was cut short)
     * is finished file by file: a file already moved is never moved again, one already in both places identically loses
     * its old copy, and one that differs stays where it is, so nothing is lost or duplicated. Such a ride keeps the earlier
     * of its two folders' stamps: a cut-short move can lengthen its hold, never shorten it. Returns the rides moved or
     * finished.
     */
    synchronized int migrate(File legacy) {
        File[] entries = legacy == null ? null : legacy.listFiles();
        if (entries == null) return 0;
        if (!(root.isDirectory() || root.mkdirs())) return 0;
        int moved = 0;
        for (File old : entries) {
            if (!old.isDirectory() || !validId(old.getName())) { if (old.isDirectory()) delete(old); else old.delete(); continue; }
            File entry = new File(root, old.getName());
            long stamp = old.lastModified();
            if (!entry.exists()) {
                try {
                    Files.move(old.toPath(), entry.toPath());
                    entry.setLastModified(stamp);
                    moved++;
                    continue;
                } catch (IOException | RuntimeException renameFailed) { /* file by file below */ }
            }
            if (finish(old, entry, stamp)) moved++;
        }
        String[] left = legacy.list();
        if (left != null && left.length == 0) legacy.delete();
        return moved;
    }
    /** migrate's file-by-file move of one ride: true when its old folder is gone. */
    private static boolean finish(File old, File entry, long stamp) {
        boolean existed = entry.isDirectory();
        if (!existed && !entry.mkdir()) return false;
        long keep = existed ? Math.min(stamp, entry.lastModified()) : stamp;
        boolean all = true;
        File[] files = old.listFiles();
        if (files != null) for (File file : files) {
            File target = new File(entry, file.getName());
            try {
                if (!file.isFile()) { all = false; continue; }
                if (!target.exists()) Files.move(file.toPath(), target.toPath());
                else if (target.isFile() && java.util.Arrays.equals(Files.readAllBytes(file.toPath()), Files.readAllBytes(target.toPath()))) Files.delete(file.toPath());
                else all = false;
            } catch (IOException | RuntimeException failed) { all = false; }
        }
        entry.setLastModified(Math.max(0, keep));
        return all && old.delete();
    }

    private static boolean moveIn(File entry, File... files) {
        for (File file : files) {
            if (file == null || !file.isFile()) continue;
            try { Files.move(file.toPath(), new File(entry, file.getName()).toPath()); }
            catch (IOException | RuntimeException failed) { return false; }
        }
        return true;
    }
    private static void putBack(File entry, File... files) {
        for (File file : files) {
            if (file == null) continue;
            File held = new File(entry, file.getName());
            if (held.isFile() && !file.exists()) try { Files.move(held.toPath(), file.toPath()); } catch (IOException | RuntimeException ignored) { }
        }
    }
    private static void delete(File entry) {
        File[] files = entry.listFiles();
        if (files != null) for (File file : files) file.delete();
        entry.delete();
    }
}
