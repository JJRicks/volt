package com.jjricks.volt;

import java.io.File;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.Future;

/**
 * Where the online maps keep the tiles they have shown (N5, owner Dec 1 2026: "any map tiles we download could be cached
 * up to a certain rolling buffer point"): a store in app storage Android doesn't wipe when the phone runs low
 * (getNoBackupFilesDir), up to a size limit the rider picks (100 MB, 250 MB or 1 GB), and the tiles used longest ago go
 * first when it is full. Each provider keeps its own folder (MapTiles names it by its address); the folders share the
 * one limit.
 *
 * <p>It only changes where tiles live and how long they stay. MapTiles still asks for a tile only when a map draws it and
 * keeps every provider's cache headers, so nothing here makes Volt download more: there is no prefetch and no area
 * download (OpenStreetMap's tile policy forbids those, and USGS gives no OK for them).
 *
 * <p>Last used is the file's modified time: MapTiles marks a tile used whenever it shows it from here (fresh, after a 304
 * or offline) and when it saves it. A tile is its image plus the files whose names begin with the image's name (its
 * .meta, a .part left by a write cut short); eviction removes a tile whole, its sidecars before its image, so a process
 * death mid-way leaves at worst a sidecar or an image without one, which MapTiles never trusts and downloads again only
 * when a map shows it. A provider's network.meta (its pause or denial hold) is never counted, evicted or cleared.
 *
 * <p>Pure Java (no Android), so tests/l10n/MapStoreTest runs what the app runs. One store per folder (at), shared by
 * every map view, so two maps at once (a ride map and its full-screen copy) count against one limit.
 */
final class MapStore {
    /** app_settings key: the limit in MB (LIMITS_MB); absent or anything else means DEFAULT_MB. Travels in backups. */
    static final String LIMIT_KEY = "map_storage_limit_mb";
    /** The limits the rider can pick, in MB (1 MB = 1,000,000 bytes, as Rides counts its storage). */
    static final int[] LIMITS_MB = {100, 250, 1000};
    static final int DEFAULT_MB = 250;
    static final long MB = 1000L * 1000;
    /** The store's folder under getNoBackupFilesDir(). The old cache (LEGACY_DIRECTORY) moves here once. */
    static final String DIRECTORY = "map_tiles";
    /** The folder under getCacheDir() where versions before 2.0.7 cached tiles, one folder per provider. */
    static final String LEGACY_DIRECTORY = "map-tiles";
    /** A provider's pause and denial hold (MapTiles.pause): kept through eviction and Clear. */
    static final String PAUSE = "network.meta";
    /** Marks last-used at most this often per tile, so drawing a map doesn't rewrite a file's time on every frame. */
    static final long TOUCH_EVERY_MS = 60_000;
    /** A trim leaves this share of the limit free, so the next downloads don't each start a scan. */
    static final int TRIM_PERCENT = 90;

    private static final Map<String, MapStore> STORES = new HashMap<>();
    private static final Object MIGRATION = new Object();
    /** Trims a lowered limit asks for, one at a time, off the thread that set it (a map view opening, Map settings). */
    private static final ExecutorService TRIMS = Executors.newSingleThreadExecutor(work -> {
        Thread thread = new Thread(work);
        thread.setDaemon(true);
        return thread;
    });

    private final File root;
    /** Volatile, not under the store's lock: setting or reading it never waits for a scan. */
    private volatile long limit = DEFAULT_MB * MB;
    /** Bytes stored as last counted, kept up as tiles are saved; -1 until the first scan in this process. */
    private long total = -1;
    /**
     * Counts this store's removals (a Clear, an eviction that deleted files), each moved only after its deletes: see
     * mark(). A plain count never moves it, so two tile threads saving at once don't send each other into rescans.
     */
    private volatile long removals;
    /** Whole-store scans this process ran (MapStoreTest: a save counts as it goes, it doesn't rescan). */
    private volatile long scansRun;
    /** Whether this process set the limit yet: the first setting trims a store already over it (a restored limit). */
    private volatile boolean limitSet;

    private MapStore(File root) { this.root = root; }

    /** The one store for this folder in this process. */
    static MapStore at(File root) {
        String key = root.getAbsolutePath();
        synchronized (STORES) {
            MapStore store = STORES.get(key);
            if (store == null) STORES.put(key, store = new MapStore(root));
            return store;
        }
    }

    /** The limit a stored setting means, in MB: one of LIMITS_MB, else DEFAULT_MB. */
    static int limitMb(Object stored) {
        if (stored instanceof Integer) for (int mb : LIMITS_MB) if (mb == (Integer) stored) return mb;
        return DEFAULT_MB;
    }

    /** The selector position of a limit (index into LIMITS_MB). */
    static int choice(int mb) {
        for (int i = 0; i < LIMITS_MB.length; i++) if (LIMITS_MB[i] == mb) return i;
        return choice(DEFAULT_MB);
    }

    File root() { return root; }

    /** A provider's folder in the store, made when missing. */
    File provider(String name) {
        File folder = new File(root, name);
        folder.mkdirs();
        return folder;
    }

    long limit() { return limit; }

    /**
     * Sets the limit without waiting on the store (a map view sets it as it opens). A lower limit than before, or the
     * first one this process sets (it may be a restored limit the store is already over), trims the store at once on a
     * thread of its own; the returned trim, else null.
     */
    Future<?> limit(long bytes) {
        long next = Math.max(MB, bytes), before = limit;
        boolean first = !limitSet;
        limitSet = true;
        limit = next;
        return next < before || first ? TRIMS.submit(this::trim) : null;
    }

    /**
     * Where the removals stand, taken before a tile's old size is read (bytes()): a Clear or an eviction since (moved
     * after its deletes) makes stored() count afresh instead of subtracting a size that may be gone already.
     */
    long mark() { return removals; }

    /** Whole-store scans this process has run, for tests. */
    long scansRun() { return scansRun; }

    /** Trims the store now when it is over its limit (a lowered limit takes effect at once). Scans: not on the UI thread. */
    synchronized void trim() { trimTo(limit * TRIM_PERCENT / 100, true); }

    /** Marks a tile's files used now (a tile shown from the store): the last to be evicted. */
    void used(long now, File... files) {
        for (File file : files) {
            long modified = file.lastModified();
            // A file's time ahead of the clock (the clock was set back) counts as old, so it is marked again.
            if (modified != 0 && (now - modified >= TOUCH_EVERY_MS || modified > now)) file.setLastModified(now);
        }
    }

    /**
     * A tile was saved: replaced is what its files held before the write (bytes()), so a refreshed tile isn't counted
     * twice, and mark the count's mark taken before that (mark()). Marks it used and trims the store when it is over its limit (the new tile, used last, stays).
     */
    synchronized void stored(long now, long replaced, long mark, File... files) {
        for (File file : files) if (file.isFile()) file.setLastModified(now);
        if (mark != removals) total = -1;
        if (total >= 0) total = Math.max(0, total - replaced + bytes(files));
        if (total < 0 || total > limit) trimTo(limit * TRIM_PERCENT / 100, true);
    }

    /**
     * A tile couldn't be written (the phone's storage is full, or the folder can't be written): frees a little room, the
     * tiles used longest ago, so the store shrinks rather than fails again. A twentieth of what is stored, at least 1 MB.
     */
    synchronized void writeFailed() {
        long now = scan(null);
        if (now <= 0) return;
        trimTo(Math.max(0, now - Math.max(MB, now / 20)), false);
    }

    /** The running count (-1 before the first scan): never below what is on disk, so the limit holds (MapStoreTest). */
    synchronized long counted() { return total; }

    /** Bytes stored now, counted afresh (every provider; network.meta files aside). */
    synchronized long size() { return scan(null); }

    /** Removes every stored tile, every provider's; their pause and denial holds stay. Returns the bytes freed. */
    synchronized long clear() {
        long freed = 0;
        File[] providers = root.listFiles();
        if (providers != null) for (File provider : providers) {
            if (!provider.isDirectory()) continue;
            File[] files = provider.listFiles();
            if (files != null) for (File file : files) {
                if (!file.isFile() || file.getName().equals(PAUSE)) continue;
                long length = file.length();
                if (file.delete()) freed += length;
            }
        }
        total = scan(null);
        removals++;   // after the deletes: a mark taken mid-Clear still differs
        return freed;
    }

    /** What these files hold now, in bytes (a missing file holds none). */
    static long bytes(File... files) {
        long sum = 0;
        for (File file : files) if (file.isFile()) sum += file.length();
        return sum;
    }

    /**
     * Moves the old cache (getCacheDir()/LEGACY_DIRECTORY, where every version before this one kept tiles) into the store
     * once, then removes it. Each provider's folder is renamed whole when the store doesn't have it yet; otherwise (a
     * move cut short by process death, or tiles a downgraded Volt cached since) its files move one by one, the store's
     * copy kept where both have one. Nothing is copied. A file that can't be moved (a full disk, a folder that can't be
     * made) stays where it is, with its folder, for the next try; nothing is lost. A missing old cache costs one check.
     */
    static void migrate(File legacy, File root) {
        synchronized (MIGRATION) {
            if (!legacy.isDirectory()) return;
            root.mkdirs();
            if (!root.isDirectory()) return;
            File[] providers = legacy.listFiles();
            if (providers != null) for (File provider : providers) {
                if (!provider.isDirectory()) { provider.delete(); continue; }
                File target = new File(root, provider.getName());
                if (!target.exists() && provider.renameTo(target)) continue;
                target.mkdirs();
                if (!target.isDirectory()) continue;
                File[] files = provider.listFiles();
                if (files != null) for (File file : files) {
                    File moved = new File(target, file.getName());
                    if (!file.isFile()) remove(file);
                    else if (moved.exists()) file.delete();
                    else file.renameTo(moved);
                }
                provider.delete();
            }
            legacy.delete();
        }
        synchronized (STORES) {
            // Its count is stale now: the next save counts afresh (and trims a store the old cache left over its limit).
            MapStore store = STORES.get(root.getAbsolutePath());
            if (store != null) synchronized (store) { store.total = -1; }
        }
    }

    /** Old caches Clear has set aside to delete: a sibling of LEGACY_DIRECTORY that migrate never reads. */
    static final String CLEARING_PREFIX = LEGACY_DIRECTORY + "-clearing-";
    /** Tests only: runs once the old cache is set aside, before it is measured and deleted (with MIGRATION free). */
    static volatile Runnable clearingStarted;

    /**
     * Map settings' Clear for the old cache: deletes whatever migrate left in it (tiles it couldn't move: a store folder
     * that couldn't be made, a rename that failed), so Clear empties both (#664 F01). Each provider's network.meta (its
     * pause or denial hold) stays where it was, as the store's own Clear keeps it, and moves in with the next migrate.
     * Under the migration lock the old cache is only renamed aside and its holds put back: a map opening meanwhile
     * (MapTiles.store, which migrates) never waits on the measuring or the deletes, which run after. A crash between
     * leaves a set-aside folder migrate never reads; the next Clear puts its holds back (unless one is there already)
     * and deletes the rest. Returns the bytes freed.
     */
    static long clearLegacy(File legacy) {
        File parent = legacy.getAbsoluteFile().getParentFile();
        long freed = 0;
        List<File> aside = new ArrayList<>();
        synchronized (MIGRATION) {
            if (legacy.isFile()) {
                long length = legacy.length();
                if (legacy.delete()) freed += length;
            } else if (legacy.isDirectory()) {
                File now = new File(parent, CLEARING_PREFIX + System.nanoTime());
                if (legacy.renameTo(now)) aside.add(now);
            }
            // The old cache's own holds go back first: one a cut-short Clear left aside is older, and only fills a gap.
            File[] siblings = parent == null ? null : parent.listFiles();
            if (siblings != null) for (File sibling : siblings)
                if (sibling.isDirectory() && sibling.getName().startsWith(CLEARING_PREFIX) && !aside.contains(sibling)) aside.add(sibling);
            for (File folder : aside) {
                File[] providers = folder.listFiles();
                if (providers != null) for (File provider : providers) {
                    File hold = new File(provider, PAUSE), back = new File(legacy, provider.getName());
                    if (!hold.isFile() || new File(back, PAUSE).exists()) continue;
                    back.mkdirs();
                    hold.renameTo(new File(back, PAUSE));
                }
            }
        }
        Runnable started = clearingStarted;
        if (started != null) started.run();
        for (File folder : aside) {
            long before = held(folder);
            remove(folder);
            freed += before - held(folder);
        }
        return freed;
    }

    /** The bytes in a file, or in every file under a folder. */
    private static long held(File file) {
        File[] children = file.isDirectory() ? file.listFiles() : null;
        if (children == null) return file.isFile() ? file.length() : 0;
        long sum = 0;
        for (File child : children) sum += held(child);
        return sum;
    }

    private static void remove(File file) {
        File[] children = file.isDirectory() ? file.listFiles() : null;
        if (children != null) for (File child : children) remove(child);
        file.delete();
    }

    /** One stored tile: its image (or a lone sidecar) and the files named after it. */
    private static final class Tile {
        final List<File> files = new ArrayList<>();
        final String name;
        long used, bytes;
        Tile(String name) { this.name = name; }
    }

    /** Counts the store (and fills tiles, when given, with every stored tile); sets total. */
    private long scan(List<Tile> tiles) {
        long sum = 0;
        File[] providers = root.listFiles();
        if (providers != null) for (File provider : providers) {
            if (!provider.isDirectory()) continue;
            File[] files = provider.listFiles();
            if (files == null) continue;
            // Sorted by name, a tile's sidecars follow its image at once: every name beginning with another sits after it.
            Arrays.sort(files, (a, b) -> a.getName().compareTo(b.getName()));
            Tile tile = null;
            for (File file : files) {
                if (!file.isFile() || file.getName().equals(PAUSE)) continue;
                long length = file.length();
                sum += length;
                if (tiles == null) continue;
                if (tile == null || !file.getName().startsWith(tile.name)) {
                    tile = new Tile(file.getName());
                    tiles.add(tile);
                }
                tile.files.add(file);
                tile.bytes += length;
                tile.used = Math.max(tile.used, file.lastModified());
            }
        }
        total = sum;
        scansRun++;
        return sum;
    }

    /** Evicts the tiles used longest ago until the store holds target bytes or less (only when over the limit, if overOnly). */
    private void trimTo(long target, boolean overOnly) {
        List<Tile> tiles = new ArrayList<>();
        long sum = scan(tiles);
        if (overOnly ? sum <= limit : sum <= target) return;
        tiles.sort((a, b) -> a.used != b.used ? Long.compare(a.used, b.used) : a.name.compareTo(b.name));
        boolean deleted = false;
        for (Tile tile : tiles) {
            if (sum <= target) break;
            // Sidecars first (the image is first by name): an eviction cut short leaves at most an image without its meta,
            // which MapTiles doesn't trust (no schema), so it is downloaded again only when a map shows it.
            for (int i = tile.files.size() - 1; i >= 0; i--) {
                File file = tile.files.get(i);
                long length = file.length();
                if (file.delete()) deleted = true;
                if (!file.exists()) sum -= length;
            }
        }
        total = sum;
        // After the deletes, and only when something went: a refresh that marked before or during them recounts.
        if (deleted) removals++;
    }
}
