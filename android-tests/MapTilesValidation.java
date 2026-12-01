package com.jjricks.volt;

import com.jjricks.volt.tests.ValidationInstrumentation;
import android.app.Instrumentation;
import android.content.Context;
import android.content.ContextWrapper;
import android.content.SharedPreferences;
import android.graphics.Bitmap;
import android.graphics.Color;
import android.os.Build;
import android.os.Bundle;
import java.io.*;
import java.net.*;
import java.text.SimpleDateFormat;
import java.util.*;

/** Isolated cache + fake HTTP responses only; never contacts providers or a scooter. */
public final class MapTilesValidation extends ValidationInstrumentation {
    private final ArrayList<String> checks = new ArrayList<>();
    private File directory;
    private String preferencesName;
    private byte[] png;

    @Override public void onCreate(Bundle args) { start(); }
    @Override public void onStart() {
        Bundle result = new Bundle();
        try {
            String hardware = Build.HARDWARE.toLowerCase(Locale.ROOT);
            require(hardware.contains("ranchu") || hardware.contains("goldfish")
                    || Build.PRODUCT.startsWith("sdk_gphone") || Build.MODEL.startsWith("sdk_gphone"),
                    "Map tile validation refuses physical owner phones");
            directory = new File(getTargetContext().getCacheDir(), "map-validation-" + System.nanoTime());
            require(directory.mkdir(), "Cannot create isolated cache");
            Bitmap bitmap = Bitmap.createBitmap(8, 8, Bitmap.Config.ARGB_8888);
            bitmap.eraseColor(Color.BLUE);
            ByteArrayOutputStream output = new ByteArrayOutputStream();
            require(bitmap.compress(Bitmap.CompressFormat.PNG, 100, output), "Cannot create synthetic tile");
            png = output.toByteArray(); bitmap.recycle();
            sourceSettings();
            successAndConditionalCache();
            legacyMigration();
            blockedImagesAndPersistence();
            deniedAndRateLimited();
            offlineAndInvalidResponses();
            pauseReasonsAndOlderStatus();
            sourceDisplayNames();
            cacheDirectivesAndIsolation();
            storeMovesOldCache();
            storeMarksUse();
            storeLimitWhileDownloading();
            storeTwoViewsAndClear();
            storeWriteFailure();
            result.putString("result", "PASS");
            result.putInt("check_count", checks.size());
            result.putStringArrayList("checks", checks);
            result.putString("fixture", "Synthetic HTTP, clock, tile PNGs and isolated cache; no external requests");
            cleanup(); finish(0, result);
        } catch (Throwable failure) {
            result.putString("result", "FAIL");
            StringWriter trace = new StringWriter(); failure.printStackTrace(new PrintWriter(trace));
            result.putString("error", trace.toString());
            result.putStringArrayList("completed_checks", checks);
            cleanup(); finish(1, result);
        }
    }

    private void sourceSettings() throws Exception {
        preferencesName = "map-validation-" + System.nanoTime();
        SharedPreferences preferences = getTargetContext().getSharedPreferences(preferencesName, Context.MODE_PRIVATE);
        require(MapSource.load(preferences).url.equals(MapSource.OSM_URL), "Fresh default is not OpenStreetMap");
        require(!preferences.getBoolean("map_tiles_enabled", false), "Choosing default enabled maps");
        // Basemap on or explained under the old USGS default, no provider saved: USGS stays (MapDefault).
        for (int mask = 0; mask < 4; mask++) {
            boolean enabled = (mask & 1) != 0, explained = (mask & 2) != 0;
            SharedPreferences.Editor edit = preferences.edit().remove("map_tile_url");
            if (enabled) edit.putBoolean("map_basemap_enabled", true); else edit.remove("map_basemap_enabled");
            if (explained) edit.putBoolean("map_basemap_explained", true); else edit.remove("map_basemap_explained");
            edit.commit();
            String expected = enabled || explained ? MapSource.USGS_URL : MapSource.OSM_URL;
            require(MapSource.load(preferences).url.equals(expected) && MapSource.pinnedToUsgs(preferences) == (enabled || explained),
                    "Default for enabled=" + enabled + " explained=" + explained);
            preferences.edit().putBoolean("map_basemap_enabled", false).commit();
            require(MapSource.load(preferences).url.equals(explained ? MapSource.USGS_URL : MapSource.OSM_URL), "Turning the basemap off moved the provider");
        }
        preferences.edit().putBoolean("map_basemap_enabled", true).putBoolean("map_basemap_explained", true).commit();
        MapPreferences.answerUsgsSwitch(preferences, true); preferences.edit().commit();
        require(MapSource.load(preferences).url.equals(MapSource.OSM_URL) && preferences.getBoolean("map_usgs_switch_answered", false)
                && "© OpenStreetMap contributors".equals(MapSource.load(preferences).attribution), "Switch answer not saved as an OpenStreetMap choice");
        preferences.edit().remove("map_tile_url").remove("map_usgs_switch_answered").commit();
        MapPreferences.answerUsgsSwitch(preferences, false); preferences.edit().commit();
        require(MapSource.load(preferences).url.equals(MapSource.USGS_URL) && preferences.contains("map_tile_url")
                && preferences.getBoolean("map_usgs_switch_answered", false), "Keep answer not saved as a USGS choice");
        MapPreferences.answerUsgsSwitch(preferences, true);
        require(MapSource.load(preferences).url.equals(MapSource.USGS_URL), "A later answer overwrote the saved one");
        // An answer given after the person chose a provider themselves (question still open) saves nothing.
        preferences.edit().remove("map_usgs_switch_answered").commit();
        MapSource.OSM.save(preferences); preferences.edit().commit();
        MapPreferences.answerUsgsSwitch(preferences, false); preferences.edit().commit();
        require(MapSource.load(preferences).url.equals(MapSource.OSM_URL) && !preferences.contains("map_usgs_switch_answered"),
                "Keep USGS overwrote an own OpenStreetMap choice");
        MapSource.USGS.save(preferences); preferences.edit().commit();
        MapPreferences.answerUsgsSwitch(preferences, true); preferences.edit().commit();
        require(MapSource.load(preferences).url.equals(MapSource.USGS_URL) && !preferences.contains("map_usgs_switch_answered"),
                "Switch overwrote an own USGS choice");
        preferences.edit().remove("map_basemap_enabled").remove("map_basemap_explained").remove("map_usgs_switch_answered").commit();
        // The old-default pin written down once (MapSource.keepPin): on, never explained, no provider.
        preferences.edit().remove("map_tile_url").putBoolean("map_basemap_enabled", true).commit();
        require(MapSource.usgsByDefault(preferences) && MapSource.keepPin(preferences) && MapSource.USGS_URL.equals(preferences.getString("map_tile_url", ""))
                && preferences.getBoolean("map_usgs_by_default", false) && !MapSource.keepPin(preferences), "Pin not written down once");
        preferences.edit().putBoolean("map_basemap_enabled", false).commit();
        require(MapSource.load(preferences).url.equals(MapSource.USGS_URL) && MapSource.usgsByDefault(preferences), "Turning a written pin off lost USGS");
        MapSource.USGS.save(preferences);
        require(!preferences.contains("map_usgs_by_default") && !MapSource.usgsByDefault(preferences), "An own USGS choice kept the old-default mark");
        preferences.edit().remove("map_basemap_enabled").commit();
        preferences.edit().putString("map_tile_url", MapSource.OSM_URL).commit();
        require(MapSource.load(preferences).url.equals(MapSource.OSM_URL), "Explicit OSM choice lost");
        String custom = "https://maps.example.test/{z}/{x}/{y}.png";
        preferences.edit().putString("map_tile_url", custom).putString("map_tile_attribution", "Test maps").commit();
        require(MapSource.load(preferences).url.equals(custom)
                && MapSource.load(preferences).attribution.equals("Test maps"), "Custom choice lost");
        preferences.edit().putString("map_tile_url", "http://maps.example.test/{z}/{x}/{y}.png").commit();
        require(MapSource.load(preferences).url.equals(MapSource.USGS_URL), "Unsafe source accepted");
        require(MapSource.maximumTileZoom(MapSource.USGS_URL) == 16
                && MapSource.maximumTileZoom(custom) == 19, "Source zoom limits wrong");
        Fixture fixture = new Fixture("source");
        fixture.enqueue(200).header("Cache-Control", "max-age=60");
        require(fixture.tiles.get(16, 12000, 24000) != null, "USGS fixture failed");
        require(fixture.address.endsWith("/tile/16/24000/12000"), "USGS row/column order wrong");
        checks.add("OpenStreetMap default, USGS kept for basemaps approved under the old default, switch answers saved as choices, USGS row/column order, explicit/custom choice preservation, HTTPS and zoom limits");
    }

    private void successAndConditionalCache() throws Exception {
        Fixture fixture = new Fixture("success");
        Fake first = fixture.enqueue(200).header("Cache-Control", "max-age=60").header("ETag", "\"tile-v1\"")
                .header("Last-Modified", "Mon, 12 Oct 2026 12:00:00 GMT");
        require(fixture.tiles.get(3, 1, 2) != null && fixture.tiles.status().isEmpty(), "200 failed");
        String ua = first.getRequestProperty("User-Agent");
        require(ua.equals("Volt/" + AppVersion.name(getTargetContext())
                + " (Android; https://github.com/JJRicks/volt)"), "Identity changed or hidden");
        require(first.getRequestProperty("Referer") == null && first.getRequestProperty("Cache-Control") == null
                && first.getRequestProperty("Pragma") == null && !first.getInstanceFollowRedirects(),
                "Unexpected impersonation/cache bypass/redirect");
        require(fixture.tiles.get(3, 1, 2) != null && fixture.calls == 1, "Fresh tile redownloaded");
        fixture.now += 61_000;
        Fake second = fixture.enqueue(304).header("Cache-Control", "max-age=120");
        require(fixture.tiles.get(3, 1, 2) != null, "304 lost image");
        require("\"tile-v1\"".equals(second.getRequestProperty("If-None-Match"))
                && second.getRequestProperty("If-Modified-Since") != null && second.bodyReads == 0,
                "Conditional cache validation wrong");
        require(fixture.tiles.get(3, 1, 2) != null && fixture.calls == 2, "304 expiry not saved");
        require("2".equals(read(fixture.meta()).getProperty("schema")), "Verified metadata absent");
        checks.add("honest stable identification, fresh cache reuse and validator-based 304 refresh");
    }

    private void legacyMigration() throws Exception {
        Fixture fixture = new Fixture("legacy");
        write(fixture.image(), png);
        Properties old = new Properties(); old.setProperty("expires", Long.toString(fixture.now + 999999));
        old.setProperty("etag", "\"old-error-or-map\""); save(fixture.meta(), old);
        Fake response = fixture.enqueue(200).header("Cache-Control", "max-age=60");
        require(fixture.tiles.get(3, 1, 2) != null && fixture.calls == 1, "Legacy tile not refreshed");
        require(response.getRequestProperty("If-None-Match") == null, "Legacy bytes trusted via 304");
        require(fixture.tiles.get(3, 1, 2) != null && fixture.calls == 1, "Migrated cache not reused");
        Fixture offline = new Fixture("legacy-offline");
        write(offline.image(), png); save(offline.meta(), old); offline.offline = true;
        require(offline.tiles.get(3, 1, 2) == null && offline.image().isFile(),
                "Legacy error bytes displayed offline or legacy cache broadly removed");
        checks.add("legacy cache preserved on disk but refreshed unconditionally before trusting its pixels");
    }

    private void blockedImagesAndPersistence() throws Exception {
        Fixture fixture = new Fixture("blocked-png");
        Fake denied = fixture.enqueue(200).header("X-Blocked", "accessdenied").header("Cache-Control", "no-cache");
        require(fixture.tiles.get(3, 1, 2) == null && denied.bodyReads == 0, "Blocked PNG decoded");
        require(!fixture.image().exists() && fixture.tiles.blocked() && fixture.tiles.networkPaused()
                && fixture.tiles.status().contains("blocked"), "Block not surfaced/stopped");
        fixture.tiles.get(3, 2, 2); require(fixture.calls == 1, "Blocked viewport kept requesting tiles");
        MapTiles reopened = fixture.create(MapSource.USGS_URL);
        reopened.get(3, 3, 2); require(fixture.calls == 1 && reopened.blocked(), "New view bypassed hold");
        fixture.now += 16 * 60_000;
        fixture.tiles.get(3, 4, 2); require(fixture.calls == 1, "Denied instance resumed itself");
        fixture.enqueue(200);
        MapTiles later = fixture.create(MapSource.USGS_URL);
        require(later.get(3, 1, 2) != null && !later.blocked(), "Later new view could not retry after hold");
        checks.add("HTTP 200 X-Blocked error art rejected before decode, viewport stopped and hold survives reopening");
    }

    private void deniedAndRateLimited() throws Exception {
        for (int code : new int[]{401, 403}) {
            Fixture fixture = new Fixture("denied-" + code);
            fixture.enqueue(200).header("Cache-Control", "max-age=0");
            require(fixture.tiles.get(3, 1, 2) != null, "Could not seed legitimate map");
            Fake denied = fixture.enqueue(code);
            require(fixture.tiles.get(3, 1, 2) != null && fixture.tiles.blocked() && denied.bodyReads == 0,
                    "Denied response lost valid stale map or read error art");
            fixture.tiles.get(3, 2, 2); require(fixture.calls == 2, "Denied request loop");
        }
        for (boolean date : new boolean[]{false, true}) {
            Fixture fixture = new Fixture("limited-" + date);
            String retry = "120";
            if (date) {
                SimpleDateFormat format = new SimpleDateFormat("EEE, dd MMM yyyy HH:mm:ss 'GMT'", Locale.US);
                format.setTimeZone(TimeZone.getTimeZone("GMT")); retry = format.format(new Date(fixture.now + 120_000));
            }
            fixture.enqueue(429).header("Retry-After", retry);
            require(fixture.tiles.get(3, 1, 2) == null && fixture.tiles.networkPaused() && !fixture.tiles.blocked(),
                    "Rate limit not surfaced");
            fixture.now += 61_000; fixture.tiles.get(3, 2, 2);
            require(fixture.calls == 1, "Retry-After ignored");
            fixture.now += 60_000; fixture.enqueue(200);
            require(fixture.tiles.get(3, 2, 2) != null && !fixture.tiles.networkPaused()
                    && fixture.tiles.status().isEmpty(), "Rate limit did not recover");
        }
        checks.add("401/403 preserve verified cache while stopping requests; 429 respects seconds/date Retry-After");
    }

    private void offlineAndInvalidResponses() throws Exception {
        Fixture fixture = new Fixture("offline"); fixture.enqueue(200).header("Cache-Control", "max-age=0");
        require(fixture.tiles.get(3, 1, 2) != null, "Cannot seed stale fallback"); fixture.offline = true;
        require(fixture.tiles.get(3, 1, 2) != null && fixture.tiles.networkPaused()
                && !fixture.tiles.status().isEmpty(), "Offline verified fallback missing");
        fixture.tiles.get(3, 2, 2); require(fixture.calls == 2, "Offline tight retry loop");
        Fixture invalid = new Fixture("invalid"); invalid.enqueue(200).body = "not an image".getBytes("UTF-8");
        require(invalid.tiles.get(3, 1, 2) == null && !invalid.image().exists()
                && !invalid.tiles.status().isEmpty(), "Invalid body cached or hidden");
        Fixture unchanged = new Fixture("bad-304"); unchanged.enqueue(304);
        require(unchanged.tiles.get(3, 1, 2) == null && unchanged.tiles.networkPaused(), "Unexpected 304 accepted");
        checks.add("offline verified fallback, transient backoff, invalid bodies and unexpected 304 rejection");
    }

    private void cacheDirectivesAndIsolation() throws Exception {
        Fixture fixture = new Fixture("no-store"); fixture.enqueue(200).header("Cache-Control", "no-store");
        require(fixture.tiles.get(3, 1, 2) != null && !fixture.image().exists() && !fixture.meta().exists(),
                "no-store response persisted");
        Fixture noCache = new Fixture("no-cache");
        noCache.enqueue(200).header("Cache-Control", "no-cache, max-age=1000").header("ETag", "\"fresh\"");
        require(noCache.tiles.get(3, 1, 2) != null, "no-cache response hidden on successful validation");
        noCache.offline = true;
        require(noCache.tiles.get(3, 1, 2) == null && noCache.calls == 2, "no-cache served without revalidation");
        Fixture separate = new Fixture("provider-isolation"); separate.enqueue(200);
        require(separate.tiles.get(3, 1, 2) != null, "Cannot seed USGS cache");
        MapTiles custom = separate.create("https://maps.example.test/{z}/{x}/{y}.png"); separate.offline = true;
        require(custom.get(3, 1, 2) == null, "One provider displayed another provider's cache");
        checks.add("no-store/no-cache honored and provider caches isolated");
    }

    /**
     * N5: an update from the old layout (getCacheDir()/map-tiles/<provider>) moves the tiles into the map store once, and
     * they show from there with no request; the old folder is gone. A move cut short (both folders) finishes.
     */
    private void storeMovesOldCache() throws Exception {
        Fixture fixture = new Fixture("store-move");
        fixture.enqueue(200).header("Cache-Control", "max-age=3600").header("ETag", "\"moved\"");
        require(fixture.tiles.get(3, 1, 2) != null && fixture.calls == 1, "Cannot seed the tile to move");
        File provider = fixture.provider(), legacy = new File(fixture.cache, "map-tiles");
        require(legacy.mkdirs() && provider.renameTo(new File(legacy, provider.getName())) && !provider.exists(), "Cannot lay out the old cache");
        MapTiles updated = fixture.create(MapSource.USGS_URL);
        require(!legacy.exists() && fixture.image().isFile() && fixture.meta().isFile(), "The old cache did not move into the store");
        require(updated.get(3, 1, 2) != null && fixture.calls == 1, "A moved tile was downloaded again");
        // Cut short: the provider's folder is in both places, each with a tile the other lacks.
        File half = new File(legacy, provider.getName());
        require(half.mkdirs(), "Cannot lay out a half-moved cache");
        write(new File(half, "3-9-9.png"), png);
        Properties info = read(fixture.meta()); save(new File(half, "3-9-9.png.meta"), info);
        fixture.create(MapSource.USGS_URL);
        require(!legacy.exists() && new File(fixture.provider(), "3-9-9.png").isFile() && fixture.image().isFile(), "A half-finished move did not finish");
        checks.add("map store: the old cache folder moves in once (also when cut short) and its tiles show with no request");
    }

    /** N5: a tile shown from the store, refreshed by a 304 or shown offline, is marked used (evicted last). */
    private void storeMarksUse() throws Exception {
        Fixture fixture = new Fixture("store-used");
        fixture.enqueue(200).header("Cache-Control", "max-age=60").header("ETag", "\"v1\"");
        require(fixture.tiles.get(3, 1, 2) != null, "Cannot seed the tile");
        require(fixture.image().lastModified() / 1000 == fixture.now / 1000, "A saved tile is not marked used at its save");
        long old = fixture.now - 86_400_000L;
        require(fixture.image().setLastModified(old) && fixture.meta().setLastModified(old), "Cannot age the tile");
        fixture.now += 61_000;
        fixture.enqueue(304).header("Cache-Control", "max-age=60");
        require(fixture.tiles.get(3, 1, 2) != null && fixture.calls == 2, "304 refresh failed");
        require(fixture.image().lastModified() / 1000 == fixture.now / 1000 && fixture.meta().lastModified() / 1000 == fixture.now / 1000,
                "A 304 refresh did not mark the tile used: " + fixture.image().lastModified() + " vs " + fixture.now);
        // Offline, a must-revalidate tile isn't shown (as before the store) and isn't removed either.
        Fixture strict = new Fixture("store-revalidate");
        strict.enqueue(200).header("Cache-Control", "max-age=0, must-revalidate");
        require(strict.tiles.get(3, 1, 2) != null, "Cannot seed a must-revalidate tile");
        strict.offline = true; strict.now += 1000;
        require(strict.tiles.get(3, 1, 2) == null && strict.calls == 2 && strict.image().isFile(),
                "A must-revalidate tile was shown offline, or removed from the store");
        // Offline, an ordinary expired tile shows from the store and is marked used.
        Fixture stale = new Fixture("store-offline");
        stale.enqueue(200).header("Cache-Control", "max-age=0");
        require(stale.tiles.get(3, 1, 2) != null, "Cannot seed a stale tile");
        require(stale.image().setLastModified(old), "Cannot age the stale tile");
        stale.offline = true; stale.now += 120_000;
        require(stale.tiles.get(3, 1, 2) != null && stale.image().lastModified() / 1000 == stale.now / 1000, "An offline tile shown from the store was not marked used");
        // Each write has its own temporary file (MapTiles.part), and none is left behind after a save.
        for (Fixture each : new Fixture[]{fixture, strict, stale})
            for (File file : Objects.requireNonNull(each.provider().listFiles()))
                require(!file.getName().endsWith(".part"), "A temporary file was left behind: " + file.getName());
        checks.add("map store: 200 and 304 refreshes and offline use mark a tile used; a must-revalidate tile stays hidden offline but kept");
    }

    /** N5: a full store when a tile downloads: the tiles used longest ago go (other providers' too), the new one stays. */
    private void storeLimitWhileDownloading() throws Exception {
        Fixture fixture = new Fixture("store-limit");
        // This provider's folder, before another provider's joins it (Fixture.provider expects one).
        File own = fixture.provider();
        MapStore store = MapTiles.store(fixture.context);
        require(store.limit() == MapStore.limitMb(MapTiles.storedLimit(fixture.context)) * MapStore.MB, "The store's limit is not the setting's");
        // The lower limit first (its own trim runs off this thread: wait for it), then a store over it when a tile arrives.
        java.util.concurrent.Future<?> lowered = store.limit(MapStore.MB);
        require(lowered != null, "A lower limit started no trim");
        lowered.get(10, java.util.concurrent.TimeUnit.SECONDS);
        File other = store.provider("another-provider");
        byte[] filler = new byte[200_000];
        for (int i = 0; i < 6; i++) {
            File tile = new File(other, "9-" + i + "-0.png");
            write(tile, filler);
            require(tile.setLastModified(fixture.now - (10 - i) * 3_600_000L), "Cannot age filler");
        }
        require(store.size() > MapStore.MB, "The filler did not fill the store");
        fixture.enqueue(200).header("Cache-Control", "max-age=60");
        require(fixture.tiles.get(3, 1, 2) != null && new File(own, "3-1-2.png").isFile(), "The tile downloaded at the limit was not kept");
        require(store.size() <= MapStore.MB && !new File(other, "9-0-0.png").exists() && new File(other, "9-5-0.png").isFile(),
                "The store did not evict the tiles used longest ago: " + store.size());
        checks.add("map store: a download at the limit keeps the new tile and evicts the tiles used longest ago, across providers");
    }

    /** N5: two map views (a ride map and its full-screen copy) share one store; Clear while one draws only re-downloads what it shows. */
    private void storeTwoViewsAndClear() throws Exception {
        Fixture fixture = new Fixture("store-views");
        fixture.enqueue(200).header("Cache-Control", "max-age=3600");
        require(fixture.tiles.get(3, 1, 2) != null, "Cannot seed the first view");
        MapTiles fullScreen = fixture.create(MapSource.USGS_URL);
        require(fullScreen.get(3, 1, 2) != null && fixture.calls == 1, "The second view did not use the shared store");
        require(MapTiles.store(fixture.context) == MapTiles.store(fixture.context), "Two stores for one folder");
        File pause = new File(fixture.provider(), MapStore.PAUSE);
        Properties hold = new Properties(); hold.setProperty("until", "0"); save(pause, hold);
        MapTiles.store(fixture.context).clear();
        require(!fixture.image().exists() && pause.isFile(), "Clear left a tile, or removed the provider's hold");
        fixture.offline = true;
        require(fullScreen.get(3, 1, 2) == null && fixture.calls == 2, "A cleared tile still showed offline");
        fixture.offline = false; fixture.now += 31_000;
        fixture.enqueue(200).header("Cache-Control", "max-age=3600");
        require(fixture.tiles.get(3, 1, 2) != null && fixture.calls == 3 && fullScreen.get(3, 1, 2) != null && fixture.calls == 3,
                "After Clear a tile took more than one request for both views");
        checks.add("map store: two views share one store; Clear keeps the provider's hold and a tile is downloaded again once, as shown");
    }

    /** N5: a tile write the folder refuses (as with full storage): the map still shows the tile, nothing throws. */
    private void storeWriteFailure() throws Exception {
        Fixture fixture = new Fixture("store-full");
        fixture.enqueue(200).header("Cache-Control", "max-age=0");
        require(fixture.tiles.get(3, 1, 2) != null, "Cannot seed the store");
        File provider = fixture.provider();
        require(provider.setWritable(false, false), "Cannot make the folder unwritable");
        try {
            fixture.enqueue(200).header("Cache-Control", "max-age=60");
            require(fixture.tiles.get(3, 2, 2) != null && !new File(provider, "3-2-2.png").exists(), "A refused write hid the tile or wrote it anyway");
        } finally {
            provider.setWritable(true, true);
        }
        fixture.enqueue(200).header("Cache-Control", "max-age=60");
        require(fixture.tiles.get(3, 2, 2) != null && new File(provider, "3-2-2.png").isFile(), "The store did not recover after the write failure");
        checks.add("map store: a refused tile write still shows the tile and the store keeps working");
    }

    /** B14: a source's shown name and credit from the catalog equal the English data names in English. */
    private void sourceDisplayNames() {
        require(MapSource.USGS.displayName().equals(MapSource.USGS.name) && "USGS Topo".equals(MapSource.USGS.shortName())
                && MapSource.OSM.displayName().equals(MapSource.OSM.name) && MapSource.OSM.shortName().equals(MapSource.OSM.name),
                "Preset display names differ from their English names");
        MapSource custom = new MapSource("Custom map", "https://tiles.invalid/{z}/{x}/{y}.png", "Map provider", "https://tiles.invalid/");
        require(custom.displayName().equals(custom.name) && custom.shortName().equals(custom.name)
                && "Map provider".equals(custom.displayAttribution()), "Custom display name or stand-in credit");
        require(MapSource.USGS.displayAttribution().equals(MapSource.USGS.attribution)
                && MapSource.OSM.displayAttribution().equals(MapSource.OSM.attribution), "Provider credit not shown as given");
        checks.add("map source display names, short names and credits equal the English names and attributions");
    }

    /** B14: network.meta keeps its English status and adds a reason id; files older versions wrote still read. */
    private void pauseReasonsAndOlderStatus() throws Exception {
        Fixture http = new Fixture("reason-http"); http.enqueue(503);
        require(http.tiles.get(3, 1, 2) == null && "Map tiles unavailable (HTTP 503)".equals(http.tiles.status()), "HTTP pause text");
        Properties saved = read(new File(http.provider(), "network.meta"));
        require("Map tiles unavailable (HTTP 503)".equals(saved.getProperty("status")) && "http".equals(saved.getProperty("reason"))
                && "503".equals(saved.getProperty("http")), "network.meta lost its English status or reason: " + saved);
        require("Map tiles unavailable (HTTP 503)".equals(http.create(MapSource.USGS_URL).status()), "Saved HTTP reason not restored");
        Fixture blocked = new Fixture("reason-blocked");
        blocked.enqueue(200).header("X-Blocked", "accessdenied");
        blocked.tiles.get(3, 1, 2);
        require("blocked".equals(read(new File(blocked.provider(), "network.meta")).getProperty("reason")), "Blocked reason not saved");
        String[][] older = {
            {"Map provider blocked access", "Map provider blocked access"},
            {"Map provider rate limit · try later", "Map provider rate limit · try later"},
            {"Map tiles unavailable (HTTP 429)", "Map tiles unavailable (HTTP 429)"},
            {"Map tiles unavailable · check connection", "Map tiles unavailable · check connection"},
            {"A status no version wrote", "A status no version wrote"},
            {null, "Map tiles temporarily unavailable"},
        };
        for (int i = 0; i < older.length; i++) {
            Fixture fixture = new Fixture("older-status-" + i);
            Properties file = new Properties();
            file.put("until", Long.toString(fixture.now + 60_000));
            file.put("blocked", "false");
            if (older[i][0] != null) file.put("status", older[i][0]);
            save(new File(fixture.provider(), "network.meta"), file);
            String shown = fixture.create(MapSource.USGS_URL).status();
            require(older[i][1].equals(shown), "Older network.meta status " + older[i][0] + " shown as " + shown);
        }
        require(MapTiles.restored("rate_limited", null, "").english().equals("Map provider rate limit · try later")
                && MapTiles.restored("http", "404", "").english().equals("Map tiles unavailable (HTTP 404)")
                && MapTiles.restored(null, null, "Map tiles unavailable").id() == T.MAPS_TILES_UNAVAILABLE, "Reason ids");
        // getResponseCode() is -1 for a response that is not valid HTTP: it restores as that pause too.
        require(MapTiles.restored("http", "-1", "Map tiles unavailable (HTTP -1)").id() == T.MAPS_TILES_HTTP
                && MapTiles.restored("http", "-1", "").english().equals("Map tiles unavailable (HTTP -1)")
                && MapTiles.restored(null, null, "Map tiles unavailable (HTTP -1)").id() == T.MAPS_TILES_HTTP
                && MapTiles.restored(null, null, "Map tiles unavailable (HTTP -1)").english().equals("Map tiles unavailable (HTTP -1)")
                && MapTiles.restored("http", "x", "Map tiles unavailable (HTTP 1-2)").id() == Msg.VERBATIM, "HTTP -1 restored");
        checks.add("pause reasons saved beside the English status; older English-only network.meta files restore their text");
    }

    private final class Fixture implements MapTiles.ConnectionFactory {
        final File cache;
        File store;
        final Context context;
        final Queue<Fake> responses = new ArrayDeque<>();
        final MapTiles tiles;
        long now = 1791806400000L;
        int calls;
        boolean offline;
        String address;
        Fixture(String name) {
            cache = new File(directory, name); cache.mkdirs();
            store = new File(cache, "no-backup");
            context = new ContextWrapper(getTargetContext()) {
                @Override public File getCacheDir() { return cache; }
                // The map store (MapStore) lives here; never the app's own no-backup folder.
                @Override public File getNoBackupFilesDir() { return store; }
            };
            tiles = create(MapSource.USGS_URL);
        }
        MapTiles create(String url) { return new MapTiles(context, url, this, () -> now); }
        Fake enqueue(int code) throws Exception {
            Fake response = new Fake(code, png); responses.add(response); return response;
        }
        public HttpURLConnection open(URL url) throws IOException {
            calls++; address = url.toString();
            if (offline) throw new IOException("Synthetic offline");
            Fake response = responses.poll();
            if (response == null) throw new AssertionError("Unexpected request " + address);
            return response;
        }
        File provider() {
            File[] providers = new File(store, MapStore.DIRECTORY).listFiles();
            require(providers != null && providers.length == 1, "Fixture provider directory missing");
            return providers[0];
        }
        File image() { return new File(provider(), "3-1-2.png"); }
        File meta() { return new File(provider(), "3-1-2.png.meta"); }
    }

    private static final class Fake extends HttpURLConnection {
        final int code;
        final Map<String, String> headers = new TreeMap<>(String.CASE_INSENSITIVE_ORDER);
        byte[] body;
        int bodyReads;
        Fake(int code, byte[] body) throws Exception { super(new URL("https://synthetic.invalid/tile")); this.code = code; this.body = body; }
        Fake header(String key, String value) { headers.put(key, value); return this; }
        @Override public int getResponseCode() { return code; }
        @Override public String getHeaderField(String key) { return headers.get(key); }
        @Override public long getContentLengthLong() { return body.length; }
        @Override public InputStream getInputStream() { bodyReads++; return new ByteArrayInputStream(body); }
        @Override public void disconnect() { }
        @Override public boolean usingProxy() { return false; }
        @Override public void connect() { }
    }

    private static Properties read(File file) throws Exception {
        Properties result = new Properties(); try (InputStream in = new FileInputStream(file)) { result.load(in); } return result;
    }
    private static void save(File file, Properties properties) throws Exception {
        try (OutputStream out = new FileOutputStream(file)) { properties.store(out, "Synthetic legacy fixture"); }
    }
    private static void write(File file, byte[] bytes) throws Exception {
        try (OutputStream out = new FileOutputStream(file)) { out.write(bytes); }
    }
    private static void require(boolean condition, String message) { if (!condition) throw new AssertionError(message); }
    private void cleanup() {
        if (preferencesName != null) getTargetContext().deleteSharedPreferences(preferencesName);
        remove(directory);
    }
    private static void remove(File file) {
        if (file == null) return;
        File[] children = file.listFiles(); if (children != null) for (File child : children) remove(child);
        file.delete();
    }
}
