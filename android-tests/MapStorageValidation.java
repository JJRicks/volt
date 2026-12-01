package com.jjricks.volt;

import com.jjricks.volt.tests.ValidationInstrumentation;
import android.Manifest;
import android.app.AlertDialog;
import android.bluetooth.BluetoothAdapter;
import android.bluetooth.BluetoothManager;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.content.pm.PackageManager;
import android.graphics.Bitmap;
import android.graphics.Rect;
import android.os.Build;
import android.os.Bundle;
import android.os.SystemClock;
import android.text.Layout;
import android.view.View;
import android.view.ViewGroup;
import android.widget.TextView;
import java.io.File;
import java.io.FileOutputStream;
import java.io.OutputStream;
import java.lang.reflect.Field;
import java.util.*;
import java.util.concurrent.atomic.AtomicReference;
import java.util.function.BooleanSupplier;

/**
 * Disposable empty emulator, radio off. Map settings' Map storage rows (MapStorageControl, N5; owner Dec 1 2026: a
 * rolling store of viewed tiles, default 250 MB, Clear and a size choice, no area download), at the emulator's current
 * size, in the theme and text size the arguments name (theme, text_scale; size_label names the pictures), over a
 * synthetic store of 120 MB in a provider folder of its own with that provider's hold (network.meta):
 * <ul>
 *   <li>The rows show "Map storage: 120 MB", the note, and the 250 MB default picked; the storage line and the Clear
 *       button are whole on screen, the line never broken mid-word or cut.</li>
 *   <li>Clear, then Cancel: nothing is removed.</li>
 *   <li>100 MB picked: saved, the store trimmed at once below it (the tiles used longest ago gone, the newest kept, the
 *       hold kept), the line updated.</li>
 *   <li>Clear, then Clear: every tile gone, the hold kept, "Map storage: 0 MB".</li>
 * </ul>
 * Sends no request to a map provider and no scooter command. Removes the store it seeded.
 */
public final class MapStorageValidation extends ValidationInstrumentation {
    private MainActivity activity;
    private Bundle args;
    private String size = "size", theme = "dark";
    private int assertions;
    private final ArrayList<String> checks = new ArrayList<>(), screenshots = new ArrayList<>();
    private File store, provider, hold;
    private AlertDialog settingsDialog;
    private static final int TILES = 60;
    private static final long TILE_BYTES = 2_000_000L;

    @Override public void onCreate(Bundle arguments) { args = arguments == null ? new Bundle() : arguments; start(); }
    @Override public void onStart() {
        Bundle result = new Bundle();
        try {
            admit();
            size = args.getString("size_label", "size");
            theme = "light".equals(args.getString("theme")) ? "light" : "dark";
            float textScale = Float.parseFloat(args.getString("text_scale", "1"));
            main(() -> {
                ScooterProfiles profiles = new ScooterProfiles(getTargetContext());
                ScooterProfiles.Profile p = profiles.create("Synthetic UT5 MAX", "000000000001", 0); p.serial = "Q2345ZZ9ES7777777";
                profiles.update(p); profiles.select(p.id); OnboardingScreen.markDone(getTargetContext());
            });
            require(settings().edit().putBoolean("auto_connect", false).putBoolean("background_connection", false)
                    .putBoolean("auto_record_rides", false).putBoolean("riding_auto_open", false)
                    .putString("theme", theme).putString("units", "mi").putFloat("text_scale", textScale).commit(), "Could not seed preferences");
            seedStore();
            launch();
            openSettings();
            defaults();
            clearCancelled();
            lowerLimit();
            clearConfirmed();
            result.putString("result", "PASS");
        } catch (Throwable failure) {
            result.putString("result", "FAIL"); result.putString("error", String.valueOf(failure));
            StringBuilder trace = new StringBuilder(); for (StackTraceElement e : failure.getStackTrace()) { if (trace.length() > 1500) break; trace.append(e).append(" | "); }
            result.putString("trace", trace.toString());
            if (activity != null) try { screenshot("failure"); } catch (Throwable ignored) {}
        } finally {
            result.putInt("assertions", assertions); result.putStringArrayList("checks", checks); result.putStringArrayList("screenshots", screenshots);
            result.putBoolean("physical_device_tested", false); result.putInt("scooter_mutations", 0); result.putInt("map_requests", 0);
            try { main(() -> { if (settingsDialog != null) settingsDialog.dismiss(); }); } catch (Throwable ignored) {}
            if (activity != null) try { main(() -> { activity.finish(); ScooterService.setUiVisible(false);
                getTargetContext().stopService(new Intent(getTargetContext(), ScooterService.class)); }); } catch (Throwable ignored) {}
            if (store != null) remove(store);
            finish("PASS".equals(result.getString("result")) ? 0 : 1, result);
        }
    }

    // ---- Scenarios -----------------------------------------------------------------------------------------------

    /** The rows as first shown: the store's size, the note, 250 MB picked; line and button whole. */
    private void defaults() throws Exception {
        long bytes = mapStore().size();
        require(bytes == TILES * (TILE_BYTES + 100), "Seeded store measured " + bytes);
        awaitLine(bytes);
        main(() -> {
            require(selected() == 1, "The 250 MB default is not picked: " + selected());
            require(!settings().contains(MapStore.LIMIT_KEY), "Opening Map settings saved a limit");
            TextView line = line(), clear = clearButton();
            require(T.mapsStorageUsed(MapStorageControl.size(bytes)).equals(line.getText().toString())
                    && line.getText().toString().endsWith("120 MB"), "The storage line reads " + line.getText());
            whole(line, "the storage line"); whole(clear, "the Clear button");
            View control = control();
            require(byText(control, T.mapsStorageNote()) != null, "The note is missing");
            String[] labels = {"100 MB", "250 MB", "1 GB"};
            for (int i = 0; i < labels.length; i++) require(labels[i].equals(MapStorageControl.limitLabel(MapStore.LIMITS_MB[i])), "Limit label " + i);
            for (String label : labels) require(byText(control, label) != null, "The selector has no " + label);
        });
        shot("map-storage");
        checks.add(size + " " + theme + ": Map storage: 120 MB, the note and 250 MB picked by default; line and Clear whole");
    }

    /** Clear, then Cancel: nothing removed. */
    private void clearCancelled() throws Exception {
        long before = mapStore().size();
        AlertDialog prompt = openClear();
        shot("clear-confirm");
        main(() -> require(prompt.getButton(AlertDialog.BUTTON_NEGATIVE).performClick(), "Cancel did not click"));
        settle();
        require(!prompt.isShowing() && mapStore().size() == before, "Cancel removed tiles");
        checks.add(size + " " + theme + ": Clear asks first; Cancel removes nothing");
    }

    /** 100 MB picked: saved, trimmed at once (oldest gone, newest and the hold kept), the line updated. */
    private void lowerLimit() throws Exception {
        main(() -> require(choices().get(0).performClick(), "100 MB did not click"));
        settle();
        await(() -> settings().getInt(MapStore.LIMIT_KEY, 0) == 100, 5000, "100 MB was not saved");
        await(() -> mapStore().size() <= 100 * MapStore.MB, 15000, "The store was not trimmed below 100 MB: " + mapStore().size());
        long bytes = mapStore().size();
        awaitLine(bytes);
        require(!new File(provider, "12-0-0.png").exists() && new File(provider, "12-" + (TILES - 1) + "-0.png").isFile() && hold.isFile(),
                "The trim did not remove the tiles used longest ago, or removed the newest or the hold");
        main(() -> require(selected() == 0, "100 MB is not shown picked"));
        shot("limit-100");
        checks.add(size + " " + theme + ": 100 MB saved and the store trimmed at once to " + bytes + " bytes, oldest first, hold kept");
    }

    /** Clear, then Clear: every tile gone, the hold kept, 0 MB shown. */
    private void clearConfirmed() throws Exception {
        AlertDialog prompt = openClear();
        main(() -> require(prompt.getButton(AlertDialog.BUTTON_POSITIVE).performClick(), "Clear did not click"));
        settle();
        await(() -> mapStore().size() == 0, 10000, "Clear left tiles");
        awaitLine(0);
        require(hold.isFile(), "Clear removed the provider's hold");
        main(() -> require(line().getText().toString().endsWith("0 MB"), "The cleared line reads " + line().getText()));
        shot("cleared");
        checks.add(size + " " + theme + ": Clear removed every tile, kept the hold and shows 0 MB");
    }

    // ---- Steps ---------------------------------------------------------------------------------------------------

    private void openSettings() throws Exception {
        main(() -> settingsDialog = MapPreferences.show(activity));
        settle();
        await(() -> control() != null && control().isShown(), 5000, "Map settings has no Map storage rows");
        main(() -> { View c = control(); c.requestRectangleOnScreen(new Rect(0, 0, c.getWidth(), c.getHeight()), true); });
        SystemClock.sleep(500); settle();
    }

    private AlertDialog openClear() throws Exception {
        main(() -> require(clearButton().performClick(), "Clear did not click"));
        settle();
        await(() -> { AlertDialog p = prompt(); return p != null && p.isShowing(); }, 5000, "Clear did not ask first");
        AlertDialog prompt = prompt();
        main(() -> {
            require(byText(prompt.getWindow().getDecorView(), T.mapsStorageClearTitle()) != null, "The confirmation has no title");
            require(T.mapsStorageClear().contentEquals(prompt.getButton(AlertDialog.BUTTON_POSITIVE).getText())
                    && T.commonCancel().contentEquals(prompt.getButton(AlertDialog.BUTTON_NEGATIVE).getText()), "The confirmation's buttons");
        });
        return prompt;
    }

    private void awaitLine(long bytes) {
        String expected = T.mapsStorageUsed(MapStorageControl.size(bytes));
        await(() -> expected.equals(line().getText().toString()), 10000, "The storage line did not show " + expected);
    }

    /** A label shown whole: every line ends at a space (never mid-word), nothing ellipsized, inside its window. */
    private void whole(TextView view, String what) {
        Layout layout = view.getLayout();
        require(layout != null && view.isShown(), what + " is not laid out");
        CharSequence text = view.getText();
        for (int i = 0; i < layout.getLineCount(); i++) {
            require(layout.getEllipsisCount(i) == 0, what + " is cut: " + text);
            int end = layout.getLineEnd(i);
            if (i < layout.getLineCount() - 1)
                require(Character.isWhitespace(text.charAt(end - 1)) || Character.isWhitespace(text.charAt(end)), what + " breaks mid-word: " + text);
        }
        Rect shown = new Rect();
        require(view.getGlobalVisibleRect(shown) && shown.width() == view.getWidth(), what + " is not whole across: " + shown + " of " + view.getWidth());
    }

    // ---- Fixtures ------------------------------------------------------------------------------------------------

    /** 60 tiles of 2 MB (120 MB) used a minute apart, tile 0 longest ago, with their metas and the provider's hold. */
    private void seedStore() throws Exception {
        store = new File(getTargetContext().getNoBackupFilesDir(), MapStore.DIRECTORY);
        require(!store.exists(), "Refusing an existing map store");
        provider = new File(store, "validation-provider");
        require(provider.mkdirs(), "Cannot make the provider folder");
        byte[] block = new byte[1 << 16];
        long start = System.currentTimeMillis() - 10L * 24 * 3_600_000;
        for (int i = 0; i < TILES; i++) {
            File image = new File(provider, "12-" + i + "-0.png"), meta = new File(provider, "12-" + i + "-0.png.meta");
            try (OutputStream out = new FileOutputStream(image)) { for (long left = TILE_BYTES; left > 0; left -= block.length) out.write(block, 0, (int) Math.min(block.length, left)); }
            try (OutputStream out = new FileOutputStream(meta)) { out.write(new byte[100]); }
            require(image.setLastModified(start + i * 60_000L) && meta.setLastModified(start + i * 60_000L), "Cannot age a tile");
        }
        hold = new File(provider, MapStore.PAUSE);
        try (OutputStream out = new FileOutputStream(hold)) { out.write("until=0\n".getBytes("UTF-8")); }
    }

    private MapStore mapStore() { return MapStore.at(store); }
    private View control() {
        if (settingsDialog == null || settingsDialog.getWindow() == null) return null;
        return settingsDialog.getWindow().getDecorView().findViewWithTag(MapStorageControl.TAG);
    }
    private TextView line() { return (TextView) field(control(), "used"); }
    private TextView clearButton() { return (TextView) ((ViewGroup) ((ViewGroup) control()).getChildAt(0)).getChildAt(1); }
    private AlertDialog prompt() { return (AlertDialog) field(control(), "prompt"); }
    private int selected() { return (Integer) field(field(field(control(), "selector"), "track"), "selected"); }
    @SuppressWarnings("unchecked")
    private List<TextView> choices() { return (List<TextView>) field(field(field(control(), "selector"), "track"), "choices"); }

    private static View byText(View view, String text) {
        if (view instanceof TextView && text.contentEquals(((TextView) view).getText())) return view;
        if (view instanceof ViewGroup) for (int i = 0; i < ((ViewGroup) view).getChildCount(); i++) {
            View found = byText(((ViewGroup) view).getChildAt(i), text);
            if (found != null) return found;
        }
        return null;
    }

    private void launch() {
        activity = (MainActivity) startActivitySync(new Intent(getTargetContext(), MainActivity.class).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
        await(() -> activity.service() != null && ((View) field(activity, "root")).getWidth() > 0, 10000, "App did not launch");
        SystemClock.sleep(1200); settle();
    }

    // ---- Plumbing ------------------------------------------------------------------------------------------------

    private void admit() {
        String hw = Build.HARDWARE.toLowerCase(Locale.ROOT);
        require(hw.contains("ranchu") || hw.contains("goldfish") || Build.PRODUCT.startsWith("sdk_gphone"), "Refusing physical phone");
        for (String name : new String[]{"app_settings", "profiles", "scooter", "pending_documents", "control_evidence"}) require(prefs(name).getAll().isEmpty(), "Refusing existing preferences");
        File[] files = getTargetContext().getFilesDir().listFiles();
        require(files != null && files.length == 0 && getTargetContext().databaseList().length == 0, "Refusing existing app data");
        for (String permission : new String[]{Manifest.permission.BLUETOOTH_SCAN, Manifest.permission.BLUETOOTH_CONNECT})
            require(getTargetContext().checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED, "Grant emulator Nearby permission");
        BluetoothManager manager = getTargetContext().getSystemService(BluetoothManager.class); BluetoothAdapter adapter = manager == null ? null : manager.getAdapter();
        require(adapter == null || !adapter.isEnabled(), "Disable emulator Bluetooth first");
    }
    private File dir() { File d = new File(getTargetContext().getExternalFilesDir(null), "map-storage-validation"); d.mkdirs(); return d; }
    private void shot(String name) throws Exception { settle(); SystemClock.sleep(500); waitForIdleSync(); screenshot(theme + "-" + name); }
    private void screenshot(String name) throws Exception {
        File file = new File(dir(), size + "-" + name + ".png"); Bitmap bitmap = getUiAutomation().takeScreenshot(); require(bitmap != null, "Screenshot unavailable");
        try (FileOutputStream out = new FileOutputStream(file)) { bitmap.compress(Bitmap.CompressFormat.PNG, 100, out); } finally { bitmap.recycle(); }
        screenshots.add(file.getAbsolutePath()); com.jjricks.volt.tests.TextCensus.write(this, file);
    }
    private SharedPreferences settings() { return prefs("app_settings"); }
    private SharedPreferences prefs(String name) { return getTargetContext().getSharedPreferences(name, Context.MODE_PRIVATE); }
    private void settle() { waitForIdleSync(); SystemClock.sleep(160); waitForIdleSync(); }
    private void await(BooleanSupplier condition, long ms, String message) {
        long end = SystemClock.uptimeMillis() + ms;
        while (SystemClock.uptimeMillis() < end) {
            AtomicReference<Boolean> ready = new AtomicReference<>();
            main(() -> ready.set(condition.getAsBoolean()));
            if (Boolean.TRUE.equals(ready.get())) return;
            SystemClock.sleep(60);
        }
        throw new IllegalStateException(message);
    }
    private void main(ThrowingRunnable action) {
        AtomicReference<Throwable> failure = new AtomicReference<>();
        runOnMainSync(() -> { try { action.run(); } catch (Throwable error) { failure.set(error); } });
        if (failure.get() != null) throw new IllegalStateException(failure.get().getMessage(), failure.get());
    }
    private interface ThrowingRunnable { void run() throws Exception; }
    private void require(boolean ok, String message) { assertions++; if (!ok) throw new IllegalStateException(message); }
    private static Object field(Object target, String name) {
        try { Class<?> type = target.getClass(); while (type != null) { try { Field f = type.getDeclaredField(name); f.setAccessible(true); return f.get(target); } catch (NoSuchFieldException missing) { type = type.getSuperclass(); } } throw new NoSuchFieldException(name); }
        catch (Exception error) { throw new IllegalStateException("Field " + name, error); }
    }
    private static void remove(File file) {
        File[] children = file.listFiles(); if (children != null) for (File child : children) remove(child);
        file.delete();
    }
}
