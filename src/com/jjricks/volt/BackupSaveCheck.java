package com.jjricks.volt;

import java.io.File;
import java.io.FileInputStream;
import java.io.FilterInputStream;
import java.io.IOException;
import java.io.InputStream;
import java.security.MessageDigest;
import java.util.Arrays;
import java.util.Collection;
import java.util.Collections;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.Map;
import java.util.Set;

/**
 * A backup counts only once its saved file is checked (2.0.8). Saved backups are the evidence (KeyBackups) that lets
 * Forget drop a scooter's owner key without "Save backup first", so a destination that keeps a truncated or damaged
 * file must not leave that evidence behind.
 *
 * Two steps, so the password lives no longer than before (it is wiped once the encrypted copy is written):
 * <ol>
 * <li>{@link #written}: while the password is still held, the encrypted copy in Volt's cache goes through a restore's
 * own staging (BackupArchive.stage: every record authenticated, the terminal record and no trailing bytes, before any
 * ZIP parsing; then bounded extraction and validation into a stage folder that is removed afterwards). Its categories,
 * completeness and the owner keys it holds must be what was written. The length and SHA-256 of the bytes staged are
 * kept, taken from the same read, so a later change to the cache copy can't move what the save is compared with.
 * Before staging, the work folder must have room for the decrypted ZIP and the files it unpacks (BackupArchive.unpacked),
 * or it fails as "Not enough free storage".</li>
 * <li>{@link #matches}: after the storage framework write, the saved file is opened again and read to its end. Only a
 * file of the checked length and SHA-256 passes; one that can't be opened or read again fails too, and so does a
 * provider that makes no progress for {@link #STALL_MS} (the read is abandoned and the stream closed).</li>
 * </ol>
 * Only then are KeyBackups records written ({@link #evidence}). Live data is never touched.
 */
final class BackupSaveCheck {
    /** What a checked copy proves: the length and SHA-256 of the bytes staged, and the KeyBackups records it may give (key → fingerprint). */
    static final class Checked {
        final long length; private final byte[] sha256; final Map<String, String> keys;
        Checked(long length, byte[] sha256, Map<String, String> keys) {
            this.length = length; this.sha256 = sha256.clone(); this.keys = Collections.unmodifiableMap(new LinkedHashMap<>(keys));
        }
    }
    /** No room in the work folder to stage the check's unpacked copy; the screen says "Not enough free storage". */
    static final class NoRoom extends IOException { NoRoom() { } }
    /** Opens the saved file again; may return null or throw, as a provider that refuses can. */
    interface Source { InputStream open() throws IOException; }
    /** Stops a read-back between blocks (the Back up screen went away). */
    interface Cancel { boolean cancelled(); }

    private static final int BLOCK = 64 * 1024;
    /** Room kept free beyond the unpacked copy while staging. */
    static final long MARGIN = 16L * 1024 * 1024;
    /** A read-back that makes no progress for this long is abandoned: nothing is recorded and Save stays offered. */
    static final long STALL_MS = 20_000;

    private BackupSaveCheck() { }

    /**
     * Stage the encrypted copy at file as a restore would, compare it with what was written (categories, completeness,
     * and keys: the KeyBackups records the backup would make, empty without Scooters & setup keys), then discard the
     * staging. Throws if the copy fails any of it; {@link NoRoom} before staging when the work folder hasn't room for
     * {@link #room}.
     */
    static Checked written(BackupArchive.Storage storage, File file, char[] password, Collection<String> categories, Map<String, String> keys) throws IOException {
        if (storage.usableSpace(storage.work()) < room(storage, file, categories)) throw new NoRoom();
        Set<String> selected = new LinkedHashSet<>(categories);
        BackupArchive.Prepared prepared = null;
        MessageDigest digest = RideArchive.sha256();
        long length;
        try (Counting in = new Counting(new FileInputStream(file), digest)) {
            prepared = BackupArchive.stage(storage, in, password);
            byte[] rest = new byte[BLOCK]; while (in.read(rest) != -1) { /* A staged copy is read to its end; count the rest. */ }
            length = in.count;
            boolean complete = selected.containsAll(Arrays.asList(BackupArchive.CATEGORIES));
            if (!"v2".equals(prepared.kind) || prepared.complete != complete || !prepared.categories.keySet().equals(selected)
                    || !held(prepared, selected).equals(keys) || length != file.length())
                throw new BackupException(M.backupEngineBackupIncompleteInconsistentContents());
        } finally { BackupArchive.discard(storage, prepared); }
        return new Checked(length, digest.digest(), keys);
    }

    /**
     * Room the check needs: the decrypted ZIP beside the files it unpacks (no larger than the encrypted copy), those files
     * at their plain size as the backup was written (BackupArchive.unpacked), and MARGIN.
     */
    static long room(BackupArchive.Storage storage, File file, Collection<String> categories) throws IOException {
        return MARGIN + file.length() + BackupArchive.unpacked(storage, categories);
    }

    /**
     * The KeyBackups records the staged backup gives, only when it holds Scooters & setup keys: read by the rule Back up
     * records with (BackupArchive.heldKeys), so its owner keys and the fingerprint of any text set aside both count.
     */
    static Map<String, String> held(BackupArchive.Prepared prepared, Set<String> selected) throws IOException {
        return selected.contains(BackupRegistry.SCOOTERS) ? BackupArchive.heldKeys(prepared.preferences) : Collections.<String, String>emptyMap();
    }

    /**
     * Read the saved file again to its end: true only when it has the checked copy's length and SHA-256. A file that
     * can't be opened (null or an exception: some providers refuse), fails part way, is shorter or longer, differs
     * anywhere, a cancelled read, or one that stalls (no bytes for {@link #STALL_MS}, opening included), is false.
     */
    static boolean matches(Source saved, Checked checked, Cancel cancel) { return matches(saved, checked, cancel, STALL_MS); }

    static boolean matches(Source saved, Checked checked, Cancel cancel, long stallMillis) {
        if (saved == null || checked == null) return false;
        ReadBack job = new ReadBack(saved, checked, cancel);
        Thread reader = new Thread(job); reader.setDaemon(true); reader.start();
        try {
            synchronized (job) {
                while (!job.done) {
                    long quiet = (System.nanoTime() - job.progressAt) / 1_000_000;
                    if (quiet >= stallMillis || (cancel != null && cancel.cancelled())) break;
                    job.wait(Math.max(1, Math.min(stallMillis - quiet, 500)));
                }
                if (job.done) return job.result;
            }
        } catch (InterruptedException interrupted) { Thread.currentThread().interrupt(); }
        job.abandon(); // Stalled, cancelled or interrupted: the reader may still be blocked in the provider.
        return false;
    }

    /** The read-back itself, on its own thread so a provider that blocks can't hold the caller past the stall limit. */
    private static final class ReadBack implements Runnable {
        private final Source saved; private final Checked checked; private final Cancel cancel;
        boolean done, result, abandoned; long progressAt = System.nanoTime(); private InputStream open;
        ReadBack(Source saved, Checked checked, Cancel cancel) { this.saved = saved; this.checked = checked; this.cancel = cancel; }
        @Override public void run() {
            boolean same = false;
            try (InputStream in = saved.open()) {
                synchronized (this) { if (abandoned) return; open = in; progressAt = System.nanoTime(); }
                if (in != null) {
                    MessageDigest digest = RideArchive.sha256(); byte[] buffer = new byte[BLOCK]; long total = 0; boolean over = false;
                    for (int n; (n = in.read(buffer)) != -1; ) {
                        synchronized (this) { if (abandoned) return; progressAt = System.nanoTime(); }
                        if (cancel != null && cancel.cancelled()) { over = true; break; }
                        total += n; if (total > checked.length) { over = true; break; }
                        digest.update(buffer, 0, n);
                    }
                    same = !over && total == checked.length && MessageDigest.isEqual(digest.digest(), checked.sha256);
                }
            } catch (IOException | RuntimeException unreadable) { same = false; } // SecurityException, a provider's own failure
            finally { synchronized (this) { if (!abandoned) { result = same; done = true; } notifyAll(); } }
        }
        /** Give up on the read: no result counts from here, and the stream, if open, is closed off this thread. */
        void abandon() {
            InputStream in;
            synchronized (this) { abandoned = true; in = open; open = null; }
            if (in == null) return;
            Thread closer = new Thread(() -> { try { in.close(); } catch (IOException | RuntimeException ignored) { } });
            closer.setDaemon(true); closer.start();
        }
    }

    /** The KeyBackups records to write: the checked copy's, only once the saved file matched it; otherwise none. */
    static Map<String, String> evidence(Checked checked, boolean savedMatches) {
        return checked != null && savedMatches ? checked.keys : Collections.<String, String>emptyMap();
    }

    /** Counts and digests every byte read; mark and reset aren't offered, so nothing is counted twice. */
    private static final class Counting extends FilterInputStream {
        final MessageDigest digest; long count;
        Counting(InputStream in, MessageDigest digest) { super(in); this.digest = digest; }
        @Override public int read() throws IOException { int b = super.read(); if (b >= 0) { digest.update((byte) b); count++; } return b; }
        @Override public int read(byte[] b, int off, int len) throws IOException { int n = super.read(b, off, len); if (n > 0) { digest.update(b, off, n); count += n; } return n; }
        @Override public long skip(long n) throws IOException { byte[] b = new byte[(int) Math.min(n, BLOCK)]; int r = read(b, 0, b.length); return Math.max(r, 0); }
        @Override public boolean markSupported() { return false; }
    }
}
