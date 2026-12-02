package com.jjricks.volt;

import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.OutputStream;
import java.nio.file.Files;
import java.util.*;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.atomic.AtomicReference;

/**
 * The map store (MapStore, N5; owner Dec 1 2026: a rolling store of viewed tiles, default 250 MB, no area download): the
 * limit setting and its backup round trip, least-recently-used eviction (a full store mid-download, a lowered limit,
 * provider folders sharing one limit), Clear (also while maps are saving), two map views at once, a failed write, the
 * move from the old cache folder (also one cut short) and a store left mid-eviction by process death. Synthetic files
 * only; MapTilesValidation runs the same store under MapTiles on an emulator.
 */
public final class MapStoreTest {
    private static int checks;
    private static File base;
    private static final long MB = MapStore.MB;
    /** A fixed clock in whole seconds (some file systems keep modified times to the second). */
    private static final long T0 = 1_790_000_000_000L;

    public static void main(String[] args) throws Exception {
        base = Files.createTempDirectory("map-store").toFile();
        try {
            limits();
            capReachedMidDownload();
            lowerLimitTrimsAtOnce();
            providersShareOneLimit();
            usedMarksLastUse();
            clearKeepsHolds();
            clearWhileSaving();
            twoViewsAtOnce();
            limitNeverWaits();
            clearDuringRevalidation();
            overlappingSavesDontRescan();
            evictionDuringRefresh();
            firstLimitTrims();
            writeFailureShrinks();
            missingAndUnwritableFolders();
            migration();
            halfFinishedMigration();
            migrationThatCannotMove();
            clearTakesStuckOldTiles();
            clearKeepsOldHolds();
            clearLeavesMigrationFree();
            processDeathMidEviction();
            registry();
            backups();
        } finally {
            AppDataArchive.deleteTree(base);
        }
        System.out.println("MapStoreTest: " + checks + " checks");
    }

    /** The setting: 100, 250 or 1000 MB; absent or anything else (a hand edit, another type) is the 250 MB default. */
    private static void limits() throws Exception {
        check(MapStore.LIMIT_KEY.equals("map_storage_limit_mb") && Arrays.equals(MapStore.LIMITS_MB, new int[]{100, 250, 1000})
                && MapStore.DEFAULT_MB == 250 && MB == 1_000_000L, "the key, the choices, the 250 MB default, decimal MB");
        for (int mb : MapStore.LIMITS_MB) check(MapStore.limitMb(mb) == mb, "a pick reads as itself: " + mb);
        for (Object odd : new Object[]{null, 0, -250, 99, 500, 1024, 250L, "250", 250.0, Boolean.TRUE})
            check(MapStore.limitMb(odd) == 250, "'" + odd + "' reads as the default");
        check(MapStore.choice(100) == 0 && MapStore.choice(250) == 1 && MapStore.choice(1000) == 2 && MapStore.choice(7) == 1,
                "selector positions, an unknown limit on the default");
        File root = folder("limit-floor");
        MapStore store = MapStore.at(root);
        settled(store.limit(0));
        check(store.limit() == MB, "a limit is never below 1 MB: " + store.limit());
        check(MapStore.at(root) == store && MapStore.at(new File(root.getPath())) == store, "one store per folder");
    }

    /** A full store when a new tile arrives: the tiles used longest ago go, whole; the new one and the recent ones stay. */
    private static void capReachedMidDownload() throws Exception {
        File root = folder("cap");
        MapStore store = MapStore.at(root);
        settled(store.limit(10 * MB));
        File provider = store.provider("osm");
        // Ten tiles of 1 MB used a minute apart (tile 0 longest ago), each with its .meta.
        for (int i = 0; i < 10; i++) tile(provider, "3-" + i + "-0", MB - 100, T0 + i * 60_000L);
        check(store.size() == 10 * MB, "seeded at the limit: " + store.size());
        long now = T0 + 20 * 60_000L;
        File[] fresh = tile(provider, "3-99-0", MB - 100, now);
        store.stored(now, 0, store.mark(), fresh);
        long size = store.size();
        check(size <= 10 * MB * MapStore.TRIM_PERCENT / 100, "trimmed to 90% of the limit: " + size);
        check(fresh[0].isFile() && fresh[1].isFile(), "the tile just downloaded stays");
        check(!new File(provider, "3-0-0.png").exists() && !new File(provider, "3-0-0.png.meta").exists()
                && !new File(provider, "3-1-0.png").exists(), "the tiles used longest ago went, image and meta together");
        for (int i = 3; i < 10; i++)
            check(new File(provider, "3-" + i + "-0.png").isFile() && new File(provider, "3-" + i + "-0.png.meta").isFile(),
                    "a recently used tile stays whole: " + i);
        for (File file : Objects.requireNonNull(provider.listFiles()))
            if (file.getName().endsWith(".meta"))
                check(new File(provider, file.getName().substring(0, file.getName().length() - 5)).isFile(), "no orphaned meta: " + file);
        // A tile whose name begins with another's (3-1-2 and 3-1-20) is its own tile.
        File root2 = folder("prefix");
        MapStore prefixes = MapStore.at(root2);
        settled(prefixes.limit(2_500_000));
        File p2 = prefixes.provider("usgs");
        tile(p2, "3-1-2", MB - 100, T0);
        tile(p2, "3-1-20", MB - 100, T0 + 120_000);
        File[] third = tile(p2, "3-1-21", MB - 100, T0 + 240_000);
        prefixes.size();   // the tiles above were written here, not saved through the store: count them
        prefixes.stored(T0 + 240_000, 0, prefixes.mark(), third);
        check(!new File(p2, "3-1-2.png").exists() && !new File(p2, "3-1-2.png.meta").exists() && new File(p2, "3-1-20.png").isFile()
                && new File(p2, "3-1-20.png.meta").isFile() && third[0].isFile(), "3-1-20 isn't taken for 3-1-2's sidecar");
    }

    /** Lowering the limit below what is stored trims at once; raising it removes nothing. */
    private static void lowerLimitTrimsAtOnce() throws Exception {
        File root = folder("lower");
        MapStore store = MapStore.at(root);
        settled(store.limit(1000 * MB));
        File provider = store.provider("osm");
        for (int i = 0; i < 20; i++) tile(provider, "5-" + i + "-1", MB / 2, T0 + i * 60_000L);
        long before = store.size();
        settled(store.limit(250 * MB)); store.trim();
        check(store.size() == before, "raising or keeping room removes nothing");
        // A lower limit trims at once on its own (off the setting thread): no save or trim() needed.
        java.util.concurrent.Future<?> trimming = store.limit(4 * MB);
        check(trimming != null, "a lower limit starts a trim");
        trimming.get(10, java.util.concurrent.TimeUnit.SECONDS);
        check(store.limit(4 * MB) == null && store.limit(250 * MB) == null, "the same or a higher limit starts none");
        settled(store.limit(4 * MB));
        long after = store.size();
        check(after <= 4 * MB && after > 0, "a lower limit trims at once: " + after);
        check(new File(provider, "5-19-1.png").isFile() && !new File(provider, "5-0-1.png").exists(), "the most recent stay, the oldest go");
    }

    /** USGS and OpenStreetMap (and a custom provider) keep their own folders under one limit. */
    private static void providersShareOneLimit() throws Exception {
        File root = folder("providers");
        MapStore store = MapStore.at(root);
        settled(store.limit(6 * MB));
        File usgs = store.provider("usgs"), osm = store.provider("osm");
        for (int i = 0; i < 3; i++) tile(usgs, "7-" + i + "-0", MB - 100, T0 + i * 60_000L);
        for (int i = 0; i < 3; i++) tile(osm, "7-" + i + "-0", MB - 100, T0 + (10 + i) * 60_000L);
        long now = T0 + 30 * 60_000L;
        store.size();
        File[] next = tile(osm, "7-9-0", MB - 100, now);
        store.stored(now, 0, store.mark(), next);
        check(store.size() <= 6 * MB * MapStore.TRIM_PERCENT / 100, "both folders count against the one limit: " + store.size());
        check(!new File(usgs, "7-0-0.png").exists() && new File(osm, "7-0-0.png").isFile(),
                "the provider switched away from loses its oldest tiles first, the one in use keeps its own");
    }

    /** A tile shown from the store (fresh, after a 304 refresh or offline) is used last; marking is at most once a minute. */
    private static void usedMarksLastUse() throws Exception {
        File root = folder("used");
        MapStore store = MapStore.at(root);
        settled(store.limit(3 * MB));
        File provider = store.provider("osm");
        File[] old = tile(provider, "9-0-0", MB - 100, T0);
        tile(provider, "9-1-0", MB - 100, T0 + 60_000);
        tile(provider, "9-2-0", MB - 100, T0 + 120_000);
        store.size();
        store.used(T0 + 30_000, old);
        check(old[0].lastModified() == T0, "used again within a minute: not rewritten");
        // A 304 refresh: MapTiles marks the tile used and saves its new meta (MapStore.stored), as it does after a 200.
        long refreshed = T0 + 600_000;
        store.used(refreshed, old);
        check(old[0].lastModified() == refreshed && old[1].lastModified() == refreshed, "a refreshed tile is marked used now");
        store.stored(refreshed, MapStore.bytes(old), store.mark(), old);
        File[] next = tile(provider, "9-3-0", MB - 100, refreshed + 60_000);
        store.stored(refreshed + 60_000, 0, store.mark(), next);
        check(old[0].isFile() && !new File(provider, "9-1-0.png").exists(), "the refreshed tile outlives tiles used after its download");
        // The clock set back: a time ahead of now counts as old and is marked again.
        store.used(T0, old);
        check(old[0].lastModified() == T0, "a modified time ahead of the clock is marked again");
        File missing = new File(provider, "9-8-0.png");
        store.used(T0, missing);
        check(!missing.exists(), "marking a missing tile makes nothing");
    }

    /** Clear removes every provider's tiles; their pause and denial holds (network.meta) stay, so a provider block holds. */
    private static void clearKeepsHolds() throws Exception {
        File root = folder("clear");
        MapStore store = MapStore.at(root);
        File usgs = store.provider("usgs"), osm = store.provider("osm");
        tile(usgs, "1-0-0", 1000, T0); tile(osm, "1-0-0", 1000, T0);
        write(new File(osm, MapStore.PAUSE), 40, T0);
        write(new File(osm, "1-1-0.png.part"), 300, T0);
        check(store.size() == 2 * 1100 + 300, "network.meta isn't counted: " + store.size());
        long freed = store.clear();
        check(freed == 2 * 1100 + 300 && store.size() == 0, "every tile and leftover is cleared: " + freed);
        check(new File(osm, MapStore.PAUSE).isFile() && usgs.isDirectory() && osm.isDirectory(), "the hold and the folders stay");
    }

    /** Clear while maps are saving tiles: nothing throws, and the store's count matches the disk afterwards. */
    private static void clearWhileSaving() throws Exception {
        File root = folder("clear-busy");
        MapStore store = MapStore.at(root);
        settled(store.limit(2 * MB));
        File provider = store.provider("osm");
        AtomicReference<Throwable> failure = new AtomicReference<>();
        CountDownLatch go = new CountDownLatch(1);
        Thread saver = new Thread(() -> {
            try {
                go.await();
                for (int i = 0; i < 400; i++) {
                    File[] files;
                    // Clear may remove a tile between its write and its time being set: the write just didn't keep.
                    try { files = tile(provider, "4-" + i + "-0", 20_000, T0 + i * 1000L); } catch (IOException cleared) { continue; }
                    store.used(T0 + i * 1000L, files);
                    store.stored(T0 + i * 1000L, 0, store.mark(), files);
                }
            } catch (Throwable t) { failure.set(t); }
        });
        saver.start();
        go.countDown();
        for (int i = 0; i < 20; i++) store.clear();
        saver.join();
        check(failure.get() == null, "saving beside Clear never fails: " + failure.get());
        long counted = store.counted(), onDisk = 0;
        for (File file : Objects.requireNonNull(provider.listFiles())) onDisk += file.length();
        // Never below the disk (a tile saved during a Clear's count may be counted twice until the next scan), so the
        // limit holds.
        check(counted >= onDisk && onDisk <= 2 * MB, "the count covers the disk after Clear: " + counted + " vs " + onDisk);
        check(store.size() == onDisk && store.counted() == onDisk, "a fresh count is exact");
    }

    /** A ride map and its full-screen copy save at once into one store: one count, one limit. */
    private static void twoViewsAtOnce() throws Exception {
        File root = folder("two-views");
        MapStore first = MapStore.at(root), second = MapStore.at(root);
        check(first == second, "both views get the same store");
        settled(first.limit(3 * MB));
        File provider = first.provider("osm");
        AtomicReference<Throwable> failure = new AtomicReference<>();
        Thread[] views = new Thread[2];
        for (int v = 0; v < 2; v++) {
            final int view = v;
            views[v] = new Thread(() -> {
                try {
                    MapStore store = view == 0 ? first : second;
                    for (int i = 0; i < 150; i++) {
                        File[] files = tile(provider, "6-" + i + "-" + view, 50_000, T0 + i * 2000L + view * 1000L);
                        store.stored(T0 + i * 2000L + view * 1000L, 0, store.mark(), files);
                    }
                } catch (Throwable t) { failure.set(t); }
            });
            views[v].start();
        }
        for (Thread view : views) view.join();
        check(failure.get() == null, "two views saving at once never fail: " + failure.get());
        long size = first.size();
        check(size <= 3 * MB, "the shared limit holds: " + size);
        check(new File(provider, "6-149-0.png").isFile() && new File(provider, "6-149-1.png").isFile(), "each view's latest tile stays");
    }

    /** The limit is set and read without the store's lock, so a map view opening never waits for a scan (#659 F06). */
    private static void limitNeverWaits() throws Exception {
        MapStore store = MapStore.at(folder("limit-lock"));
        CountDownLatch held = new CountDownLatch(1), release = new CountDownLatch(1);
        Thread scanner = new Thread(() -> {
            synchronized (store) {
                held.countDown();
                try { release.await(); } catch (InterruptedException ignored) { }
            }
        });
        scanner.start();
        held.await();
        long started = System.nanoTime();
        store.limit(100 * MB);   // its trim waits on the held lock; only the setting must not
        long read = store.limit(), mark = store.mark();
        long waited = (System.nanoTime() - started) / 1_000_000;
        release.countDown();
        scanner.join();
        check(read == 100 * MB && mark >= 0 && waited < 1000, "setting and reading the limit waited on the store's lock: " + waited + " ms");
    }

    /** A Clear (or trim) while a tile is being refreshed: its old size isn't subtracted from the fresh count (#659 F07). */
    private static void clearDuringRevalidation() throws Exception {
        File root = folder("clear-refresh");
        MapStore store = MapStore.at(root);
        settled(store.limit(250 * MB));
        File provider = store.provider("osm");
        tile(provider, "5-0-0", 300_000, T0);
        File[] refreshing = tile(provider, "5-1-0", 300_000, T0);
        store.size();
        long mark = store.mark(), replaced = MapStore.bytes(refreshing);   // MapTiles.get, before the request
        store.clear();                                                     // Map settings' Clear meanwhile
        File[] saved = tile(provider, "5-1-0", 300_000, T0 + 60_000);      // the 200 arrives and is saved
        store.stored(T0 + 60_000, replaced, mark, saved);
        check(store.counted() == MapStore.bytes(saved) && store.size() == MapStore.bytes(saved),
                "the count after a Clear mid-refresh is the disk's: " + store.counted() + " vs " + MapStore.bytes(saved));
        // Without a scan in between, the old size is subtracted as before.
        long mark2 = store.mark(), replaced2 = MapStore.bytes(saved);
        File[] again = tile(provider, "5-1-0", 200_000, T0 + 120_000);
        store.stored(T0 + 120_000, replaced2, mark2, again);
        check(store.counted() == MapStore.bytes(again), "a refresh with no scan between counts its new size once: " + store.counted());
    }

    /**
     * Two tile threads, each saving a tile it marked before the other's save (#664 review, F03): the store counts as it
     * goes after its first scan. Before, any scan moved the mark, so each save sent the other thread's into a full rescan.
     */
    private static void overlappingSavesDontRescan() throws Exception {
        File root = folder("cascade");
        File provider = new File(root, "osm");
        for (int i = 0; i < 2000; i++) tile(provider, "14-" + i + "-0", 2000, T0);
        MapStore store = MapStore.at(root);   // a new process's store: no count yet, limit never set
        long before = store.scansRun();
        // A pipeline: A marks, B marks, A saves, A marks its next, B saves, B marks its next, ...
        long markA = store.mark(), markB = store.mark();
        for (int i = 0; i < 20; i++) {
            store.stored(T0 + i, 0, markA, tile(provider, "15-" + i + "-0", 2000, T0 + 1000L * i));
            markA = store.mark();
            store.stored(T0 + i, 0, markB, tile(provider, "15-" + i + "-1", 2000, T0 + 1000L * i));
            markB = store.mark();
        }
        long scans = store.scansRun() - before;
        check(scans == 1, "40 overlapping saves ran " + scans + " whole-store scans (one, the first count, expected)");
        check(store.counted() == store.size(), "and the running count is the disk's");
    }

    /** An eviction (a lowered limit's trim) between a refresh's mark and its save: no undercount (#664 review, F05). */
    private static void evictionDuringRefresh() throws Exception {
        File root = folder("evict-refresh");
        MapStore store = MapStore.at(root);
        settled(store.limit(250 * MB));
        File provider = store.provider("osm");
        File[] refreshing = tile(provider, "16-0-0", 400_000, T0);           // used longest ago: the trim takes it
        for (int i = 1; i < 6; i++) tile(provider, "16-" + i + "-0", 400_000, T0 + i * 60_000L);
        store.size();
        long mark = store.mark(), replaced = MapStore.bytes(refreshing);
        settled(store.limit(2 * MB));                                         // trims to 1.8 MB: 16-0-0 and 16-1-0 go
        check(!refreshing[0].exists(), "the trim evicted the refreshing tile");
        File[] saved = tile(provider, "16-0-0", 400_000, T0 + 900_000);
        store.stored(T0 + 900_000, replaced, mark, saved);
        long onDisk = store.size();
        check(store.counted() == onDisk, "an eviction mid-refresh leaves the count at the disk's: " + store.counted() + " vs " + onDisk);
        // A count alone (no file removed) doesn't move the mark.
        long quiet = store.mark();
        store.size(); store.trim();
        check(store.mark() == quiet, "a count or a trim that removes nothing moves the mark");
    }

    /** The first limit a process sets trims a store already over it (a restored 250 MB over a 1 GB store, #664 F02). */
    private static void firstLimitTrims() throws Exception {
        File root = folder("first-limit");
        File provider = new File(root, "osm");
        provider.mkdirs();
        // Two sparse 140 MB tiles (no real disk use), older and newer, and a small newest one: 280 MB over 250 MB.
        for (int i = 0; i < 2; i++) {
            File image = new File(provider, "17-" + i + "-0.png");
            try (java.io.RandomAccessFile big = new java.io.RandomAccessFile(image, "rw")) { big.setLength(140 * MB); }
            check(image.setLastModified(T0 + i * 60_000L), "cannot age a sparse tile");
        }
        MapStore store = MapStore.at(root);
        java.util.concurrent.Future<?> first = store.limit(250 * MB);         // the same as the starting 250 MB
        check(first != null, "the first limit a process sets starts a trim even when it equals the start");
        settled(first);
        check(store.size() <= 250 * MB && !new File(provider, "17-0-0.png").exists() && new File(provider, "17-1-0.png").isFile(),
                "a store over the first limit set is trimmed, oldest first: " + store.size());
        check(store.limit(250 * MB) == null, "setting it again starts none");
    }

    /** A write the phone's full storage refused: the store gives up its oldest tiles (a twentieth, at least 1 MB). */
    private static void writeFailureShrinks() throws Exception {
        File root = folder("full");
        MapStore store = MapStore.at(root);
        settled(store.limit(250 * MB));
        File provider = store.provider("usgs");
        for (int i = 0; i < 10; i++) tile(provider, "8-" + i + "-0", 250_000, T0 + i * 60_000L);
        long before = store.size();
        store.writeFailed();
        long after = store.size();
        check(after <= before - MB && after > 0, "a failed write frees at least 1 MB: " + before + " -> " + after);
        check(!new File(provider, "8-0-0.png").exists() && new File(provider, "8-9-0.png").isFile(), "oldest first");
        store.clear();
        store.writeFailed();
        check(store.size() == 0, "an empty store survives a failed write");
    }

    /** A store folder that is missing, or a file where a folder should be, never throws. */
    private static void missingAndUnwritableFolders() throws Exception {
        File missing = new File(base, "never-made");
        MapStore store = MapStore.at(missing);
        check(store.size() == 0 && store.clear() == 0, "a missing store is empty");
        store.writeFailed(); store.trim();
        File[] absent = {new File(missing, "osm/1-1-1.png"), new File(missing, "osm/1-1-1.png.meta")};
        store.stored(T0, 0, store.mark(), absent);
        store.used(T0, absent);
        check(MapStore.bytes(absent) == 0, "missing files hold nothing");
        File blocked = folder("blocked");
        write(new File(blocked, "osm"), 10, T0);
        MapStore odd = MapStore.at(blocked);
        check(odd.size() == 0 && !odd.provider("osm").isDirectory(), "a file in a provider's place is left alone and counts nothing");
    }

    /** An update from a version that cached in getCacheDir()/map-tiles: each provider's folder moves whole, once. */
    private static void migration() throws Exception {
        File cache = folder("migrate-cache"), legacy = new File(cache, "map-tiles"), root = new File(folder("migrate-files"), MapStore.DIRECTORY);
        File oldUsgs = new File(legacy, "aaa"), oldOsm = new File(legacy, "bbb");
        tile(oldUsgs, "2-1-1", 5000, T0);
        tile(oldOsm, "2-1-1", 6000, T0 + 60_000);
        write(new File(oldOsm, MapStore.PAUSE), 30, T0);
        MapStore store = MapStore.at(root);
        settled(store.limit(MB));
        check(store.size() == 0, "the store starts empty");
        MapStore.migrate(legacy, root);
        check(!legacy.exists(), "the old cache folder is removed");
        File usgs = new File(root, "aaa"), osm = new File(root, "bbb");
        check(new File(usgs, "2-1-1.png").length() == 5000 && new File(osm, "2-1-1.png.meta").isFile()
                && new File(osm, MapStore.PAUSE).isFile(), "tiles, metas and the provider's hold moved");
        check(new File(osm, "2-1-1.png").lastModified() == T0 + 60_000, "a move keeps each tile's last use");
        check(store.counted() == -1 && store.size() == 5100 + 6100, "the store counts what moved afresh: " + store.size());
        MapStore.migrate(legacy, root);
        check(new File(usgs, "2-1-1.png").isFile(), "a second start moves nothing and removes nothing");
        // An old cache over the new limit: the first save after the move trims it.
        File big = new File(legacy, "ccc");
        for (int i = 0; i < 4; i++) tile(big, "4-" + i + "-0", 400_000, T0 + i * 60_000L);
        store.size();
        MapStore.migrate(legacy, root);
        File[] next = tile(new File(root, "ccc"), "4-9-0", 1000, T0 + 600_000);
        store.stored(T0 + 600_000, 0, store.mark(), next);
        check(store.size() <= MB, "an oversized old cache is trimmed at the first save after the move: " + store.size());
    }

    /** A move cut short (process death): the store's copy is kept, the rest moves, nothing is copied, the old folder goes. */
    private static void halfFinishedMigration() throws Exception {
        File cache = folder("half-cache"), legacy = new File(cache, "map-tiles"), root = new File(folder("half-files"), MapStore.DIRECTORY);
        // Provider aaa moved whole already; bbb was half moved: 3-0-0 is in the store, 3-1-0 and a stray copy of 3-0-0 aren't.
        tile(new File(root, "aaa"), "3-0-0", 1000, T0);
        tile(new File(root, "bbb"), "3-0-0", 2000, T0 + 60_000);
        tile(new File(legacy, "bbb"), "3-0-0", 999, T0);
        tile(new File(legacy, "bbb"), "3-1-0", 3000, T0);
        tile(new File(legacy, "ccc"), "3-2-0", 4000, T0);
        write(new File(legacy, "stray-file"), 10, T0);
        MapStore.migrate(legacy, root);
        check(!legacy.exists(), "the old folder is removed after a move cut short");
        check(new File(root, "bbb/3-0-0.png").length() == 2000, "the store's copy wins over the old one");
        check(new File(root, "bbb/3-1-0.png").length() == 3000 && new File(root, "bbb/3-1-0.png.meta").isFile(), "the rest of a half-moved provider moves");
        check(new File(root, "ccc/3-2-0.png").length() == 4000, "a provider not started moves whole");
        check(new File(root, "aaa/3-0-0.png").isFile() && !new File(root, "stray-file").exists(), "the finished one stays; a stray file isn't moved");
    }

    /** A move that can't happen (the store's folders can't be made or written): the old tiles stay for the next try (#659 F08). */
    private static void migrationThatCannotMove() throws Exception {
        File cache = folder("stuck-cache"), legacy = new File(cache, "map-tiles"), files = folder("stuck-files"), root = new File(files, MapStore.DIRECTORY);
        tile(new File(legacy, "aaa"), "6-0-0", 1000, T0);
        tile(new File(legacy, "bbb"), "6-1-0", 1000, T0);
        // The store's folder can't be made: nothing moves, nothing is deleted.
        check(files.setWritable(false), "cannot make the files folder read-only");
        try {
            MapStore.migrate(legacy, root);
            check(new File(legacy, "aaa/6-0-0.png").isFile() && new File(legacy, "bbb/6-1-0.png.meta").isFile() && !root.exists(),
                    "a store folder that can't be made lost the old tiles");
        } finally {
            files.setWritable(true);
        }
        // One provider's folder exists but can't be written: its tiles stay in the old cache; the other moves.
        File aaa = new File(root, "aaa");
        check(aaa.mkdirs() && aaa.setWritable(false), "cannot make a read-only provider folder");
        try {
            MapStore.migrate(legacy, root);
            check(new File(legacy, "aaa/6-0-0.png").isFile() && new File(legacy, "aaa/6-0-0.png.meta").isFile(), "tiles that couldn't move were deleted");
            check(new File(root, "bbb/6-1-0.png").isFile() && !new File(legacy, "bbb").exists(), "the provider that could move did");
        } finally {
            aaa.setWritable(true);
        }
        MapStore.migrate(legacy, root);
        check(!legacy.exists() && new File(aaa, "6-0-0.png").isFile(), "the next try finishes the move");
    }

    /** #664 F01: tiles the move left in the old cache (a provider folder it couldn't write) go with Map settings' Clear. */
    private static void clearTakesStuckOldTiles() throws Exception {
        File cache = folder("clear-old-cache"), legacy = new File(cache, "map-tiles"), root = new File(folder("clear-old-files"), MapStore.DIRECTORY);
        tile(new File(legacy, "aaa"), "7-0-0", 1000, T0);
        tile(new File(legacy, "bbb"), "7-1-0", 2000, T0);
        File aaa = new File(root, "aaa");
        check(aaa.mkdirs() && aaa.setWritable(false), "cannot make a read-only provider folder");
        try {
            MapStore.migrate(legacy, root);
            check(new File(legacy, "aaa/7-0-0.png").isFile(), "the stuck tile stays in the old cache before Clear");
        } finally {
            aaa.setWritable(true);
        }
        MapStore store = MapStore.at(root);
        store.clear();
        check(new File(legacy, "aaa/7-0-0.png").isFile(), "the store's own Clear doesn't reach the old cache");
        check(MapStore.clearLegacy(legacy) == 1100 && !legacy.exists(), "Clear removes the stuck old tiles and their folder");
        check(asideFolders(cache) == 0, "nothing is left set aside after Clear");
        check(MapStore.clearLegacy(legacy) == 0 && !legacy.exists(), "a second Clear with no old cache does nothing");
        check(store.size() == 0 && cache.isDirectory(), "the store stays empty; only the old cache's folder goes");
        File file = new File(cache, "map-tiles");
        write(file, 10, T0);
        check(MapStore.clearLegacy(file) == 10 && !file.exists(), "a stray file in the old cache's place goes too");
    }

    /**
     * #682 r1: a provider's hold (network.meta: a pause or a denial) in the old cache stays through Clear, as the store's own
     * Clear keeps it, and moves into the store's provider folder (where MapTiles reads it) with the next migrate. A Clear cut
     * short by a crash (a set-aside folder left behind) is finished by the next one, its holds put back.
     */
    private static void clearKeepsOldHolds() throws Exception {
        File cache = folder("hold-cache"), legacy = new File(cache, "map-tiles"), root = new File(folder("hold-files"), MapStore.DIRECTORY);
        tile(new File(legacy, "aaa"), "8-0-0", 1000, T0);
        write(new File(legacy, "aaa/" + MapStore.PAUSE), 30, T0);
        tile(new File(legacy, "bbb"), "8-1-0", 2000, T0);
        check(MapStore.clearLegacy(legacy) == 1100 + 2100, "Clear frees the old tiles, not the hold");
        File hold = new File(legacy, "aaa/" + MapStore.PAUSE);
        check(hold.length() == 30 && !new File(legacy, "aaa/8-0-0.png").exists() && !new File(legacy, "aaa/8-0-0.png.meta").exists(), "the hold stays, its provider's tiles go");
        check(!new File(legacy, "bbb").exists() && asideFolders(cache) == 0, "a provider with no hold goes whole; nothing is left aside");
        MapStore.migrate(legacy, root);
        check(new File(root, "aaa/" + MapStore.PAUSE).length() == 30 && !legacy.exists(), "the next migrate moves the hold to where MapTiles reads it");
        MapStore store = MapStore.at(root);
        check(store.size() == 0 && store.clear() == 0 && new File(root, "aaa/" + MapStore.PAUSE).isFile(), "the store counts no tiles and its Clear keeps the hold too");
        // A Clear cut short: a set-aside folder with a tile and a hold, and an old cache with its own newer hold for aaa.
        File aside = new File(cache, MapStore.CLEARING_PREFIX + "1");
        tile(new File(aside, "aaa"), "8-2-0", 500, T0);
        write(new File(aside, "aaa/" + MapStore.PAUSE), 20, T0);
        check(new File(aside, "ccc").mkdirs() && new File(legacy, "aaa").mkdirs(), "folders for a cut-short Clear");
        write(new File(aside, "ccc/" + MapStore.PAUSE), 40, T0);
        write(new File(legacy, "aaa/" + MapStore.PAUSE), 30, T0);
        check(MapStore.clearLegacy(legacy) == 600 + 20, "the next Clear deletes what the cut-short one set aside");
        check(new File(legacy, "aaa/" + MapStore.PAUSE).length() == 30 && new File(legacy, "ccc/" + MapStore.PAUSE).length() == 40,
                "its holds are put back, never over a hold already there");
        check(asideFolders(cache) == 0 && !new File(legacy, "aaa/8-2-0.png").exists(), "and nothing set aside remains");
    }

    /**
     * #682 r1: the migration lock is held only to set the old cache aside, never through the measuring or the deletes, so a
     * map opening during Clear (MapTiles.store migrates first) doesn't wait on them.
     */
    private static void clearLeavesMigrationFree() throws Exception {
        File cache = folder("free-cache"), legacy = new File(cache, "map-tiles");
        for (int i = 0; i < 5; i++) tile(new File(legacy, "aaa"), "9-" + i + "-0", 1000, T0);
        File otherLegacy = new File(folder("free-other-cache"), "map-tiles"), otherRoot = new File(folder("free-other-files"), MapStore.DIRECTORY);
        tile(new File(otherLegacy, "bbb"), "9-9-0", 1000, T0);
        boolean[] migrated = {false}, tilesThere = {false};
        MapStore.clearingStarted = () -> {
            tilesThere[0] = new File(cache, "map-tiles").exists() || asideFolders(cache) == 1;
            Thread map = new Thread(() -> MapStore.migrate(otherLegacy, otherRoot));
            map.start();
            try { map.join(5000); } catch (InterruptedException e) { Thread.currentThread().interrupt(); }
            migrated[0] = !map.isAlive();
        };
        try {
            check(MapStore.clearLegacy(legacy) == 5 * 1100, "Clear frees every old tile");
        } finally {
            MapStore.clearingStarted = null;
        }
        check(tilesThere[0], "the hook runs before the deletes");
        check(migrated[0] && new File(otherRoot, "bbb/9-9-0.png").isFile(), "a migrate during Clear's measuring and deletes doesn't wait for them");
    }

    private static int asideFolders(File cache) {
        int n = 0;
        File[] files = cache.listFiles();
        if (files != null) for (File file : files) if (file.getName().startsWith(MapStore.CLEARING_PREFIX)) n++;
        return n;
    }

    /**
     * Process death mid-eviction leaves a meta without its image, an image without its meta and a .part: a new process's
     * store (first seen with these files on disk) counts them and evicts them as tiles, oldest first.
     */
    private static void processDeathMidEviction() throws Exception {
        File root = folder("death");
        File provider = new File(root, "osm");
        File[] cut = tile(provider, "2-0-0", 400_000, T0);
        cut[0].delete();                           // its image went, its meta stayed
        File[] lone = tile(provider, "2-1-0", 400_000, T0 + 60_000);
        lone[1].delete();                          // its meta went first, its image stayed
        write(new File(provider, "2-2-0.png.part"), 400_000, T0 + 120_000);
        for (int i = 3; i < 6; i++) tile(provider, "2-" + i + "-0", 400_000, T0 + i * 60_000L);
        MapStore store = MapStore.at(root);
        // Just over what is left, so setting it trims nothing and the next save does.
        settled(store.limit(2_200_000));
        long counted = store.size();
        check(counted == 100 + 400_000 + 400_000 + 3 * 400_100, "a new process counts what is left: " + counted);
        File[] next = tile(provider, "2-9-0", 400_000, T0 + 900_000);
        store.stored(T0 + 900_000, 0, store.mark(), next);
        check(!cut[1].exists() && !lone[0].exists() && !new File(provider, "2-2-0.png.part").exists(),
                "the leftovers, used longest ago, go first");
        check(next[0].isFile() && new File(provider, "2-5-0.png").isFile() && store.size() <= 2 * MB, "the rest stays within the limit");
    }

    private static void registry() {
        BackupRegistry.Rule rule = BackupRegistry.rule("app_settings", MapStore.LIMIT_KEY);
        check(rule != null && BackupRegistry.PREFERENCES.equals(rule.category) && rule.type == Integer.class && !rule.perProfile,
                "the limit travels in backups with App preferences, as a number for the whole app");
    }

    /** Every limit, never picked included, restores exactly over every limit on the phone (a real backup round trip). */
    private static void backups() throws Exception {
        File root = folder("backups");
        Integer[] states = {null, 100, 250, 1000};
        int n = 0;
        for (Integer backed : states) for (Integer phone : states) {
            BackupTestStore source = new BackupTestStore(new File(root, n + "-source"));
            if (backed != null) source.put("app_settings", MapStore.LIMIT_KEY, backed);
            source.put("app_settings", "map_basemap_enabled", true);
            BackupTestStore target = new BackupTestStore(new File(root, n + "-phone"));
            if (phone != null) target.put("app_settings", MapStore.LIMIT_KEY, phone);
            n++;
            Set<String> chosen = Collections.singleton(BackupRegistry.PREFERENCES);
            BackupArchive.Plan plan = target.plan(target.stage(source.export(chosen)), chosen, false, null);
            BackupTransaction.apply(target, plan);
            Map<String, Object> after = target.preferences().get("app_settings");
            check(Objects.equals(after.get(MapStore.LIMIT_KEY), backed),
                    "the limit restores as backed up (" + backed + " over " + phone + "): " + after.get(MapStore.LIMIT_KEY));
            check(MapStore.limitMb(after.get(MapStore.LIMIT_KEY)) == MapStore.limitMb(backed), "and means the same limit");
            check(Boolean.TRUE.equals(after.get("map_basemap_enabled")), "the basemap restores beside it");
        }
    }

    /** Waits for the trim a lower limit started (MapStore.limit), so a test seeds its store after it. */
    private static void settled(java.util.concurrent.Future<?> trim) throws Exception {
        if (trim != null) trim.get(10, java.util.concurrent.TimeUnit.SECONDS);
    }

    private static File folder(String name) {
        File folder = new File(base, name);
        check(folder.mkdirs(), "test folder " + name);
        return folder;
    }

    /** A tile as MapTiles stores it: its image (bytes long) and its meta (100 bytes), both last used at `used`. */
    private static File[] tile(File provider, String name, long bytes, long used) throws IOException {
        provider.mkdirs();
        File image = new File(provider, name + ".png"), meta = new File(provider, name + ".png.meta");
        write(image, bytes, used);
        write(meta, 100, used);
        return new File[]{image, meta};
    }

    private static void write(File file, long bytes, long modified) throws IOException {
        try (OutputStream out = new FileOutputStream(file)) {
            byte[] block = new byte[(int) Math.min(bytes, 65536)];
            for (long left = bytes; left > 0; left -= block.length) out.write(block, 0, (int) Math.min(block.length, left));
        }
        if (!file.setLastModified(modified)) throw new IOException("Cannot set the time of " + file);
    }

    private static void check(boolean condition, String message) {
        checks++;
        if (!condition) throw new AssertionError(message);
    }
}
