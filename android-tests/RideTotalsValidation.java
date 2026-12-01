package com.jjricks.volt;

import com.jjricks.volt.tests.HubTestPages;
import com.jjricks.volt.tests.ValidationInstrumentation;
import android.Manifest;
import android.bluetooth.BluetoothAdapter;
import android.bluetooth.BluetoothManager;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.content.pm.PackageManager;
import android.graphics.Bitmap;
import android.os.Build;
import android.os.Bundle;
import android.os.SystemClock;
import android.view.View;
import java.io.File;
import java.io.FileOutputStream;
import java.lang.reflect.Field;
import java.util.*;
import java.util.concurrent.Callable;
import java.util.concurrent.atomic.AtomicReference;
import java.util.function.BooleanSupplier;

/**
 * PROTOTYPE renders (2.0.7 N1, phase 1): the Ride page's riding totals in each of three layouts (a tiles, b one card with
 * a switcher, c a line), at the phone (1080x2400) and the unfolded Fold (2074x2153), density 420, dark and light, plus
 * option a at the largest Text size on the phone. Disposable empty emulator, radio off; the developer simulator, no
 * scooter command. Seeds 11 synthesized rides around a fixed day (Thursday, November 19 2026, 6:40 PM in the emulator's
 * time zone), which RideTotals.clock is set to: two today, one on each of the two days before, two more this week
 * (weeks start Sunday in en-US), four earlier in the month and one in October. Pictures go to the app's external files
 * folder, ride-totals-renders/.
 */
public final class RideTotalsValidation extends ValidationInstrumentation {
    private static final String PHONE_SIZE = "1080x2400", FOLD_SIZE = "2074x2153", DENSITY = "420";
    private MainActivity activity;
    private ScooterService service;
    private Bundle args;
    private int assertions;
    private final ArrayList<String> screenshots = new ArrayList<>();

    @Override public void onCreate(Bundle arguments) { args = arguments == null ? new Bundle() : arguments; start(); }
    @Override public void onStart() {
        Bundle result = new Bundle();
        try {
            admit();
            shell("wm density " + DENSITY); shell("wm size " + PHONE_SIZE); SystemClock.sleep(1500);
            main(() -> {
                ScooterProfiles profiles = new ScooterProfiles(getTargetContext());
                ScooterProfiles.Profile p = profiles.create("Synthetic UT5 MAX", "000000000001", 0); p.serial = "Q2345ZZ9ES7777777";
                profiles.update(p); profiles.select(p.id); OnboardingScreen.markDone(getTargetContext());
            });
            require(settings().edit().putBoolean("auto_connect", false).putBoolean("background_connection", false)
                    .putBoolean("developer_options", true).putBoolean("auto_record_rides", false).putBoolean("riding_auto_open", false)
                    .putString("theme", "dark").putString("units", "mi").putFloat("text_scale", 1f)
                    .putString("home_style", "clean").putBoolean("home_style_chosen", true).putString("home_style_origin", "install")
                    .putBoolean("whats_new_shown", true).putString(RideTotalsView.LAYOUT_KEY, "a").commit(), "Could not seed preferences");
            Calendar now = Calendar.getInstance();
            now.set(2026, Calendar.NOVEMBER, 19, 18, 40, 0); now.set(Calendar.MILLISECOND, 0);
            final long fixed = now.getTimeInMillis();
            RideTotals.clock = () -> fixed;
            launch();
            simulate();
            // {days before the fixed day, hour, minute, miles, minutes}
            double[][] rides = {{0, 17, 52, 3.1, 21}, {0, 8, 14, 1.6, 12}, {1, 17, 30, 4.2, 24}, {2, 7, 58, 3.6, 19},
                    {3, 18, 5, 5.3, 31}, {4, 11, 20, 8.9, 52}, {7, 16, 45, 4.0, 26}, {10, 9, 30, 6.2, 38}, {14, 17, 10, 3.3, 20},
                    {17, 10, 0, 7.5, 44}, {20, 15, 0, 5.0, 30}};
            for (int i = 0; i < rides.length; i++) {
                Calendar at = (Calendar) now.clone(); at.add(Calendar.DAY_OF_MONTH, -(int) rides[i][0]);
                at.set(Calendar.HOUR_OF_DAY, (int) rides[i][1]); at.set(Calendar.MINUTE, (int) rides[i][2]);
                seedRide(i, at.getTimeInMillis(), rides[i][3] * 1.609344, (long) (rides[i][4] * 60_000L));
            }
            String only = args.getString("only", "");
            for (String size : new String[]{"phone", "fold"}) {
                if (!only.isEmpty() && !only.contains(size)) continue;
                resize(size.equals("fold") ? FOLD_SIZE : PHONE_SIZE, size.equals("fold"));
                for (String theme : new String[]{"dark", "light"})
                    for (String option : new String[]{"a", "b", "c"}) shoot(option, theme, size, 1f, option + "-" + size + "-" + theme);
            }
            if (only.isEmpty() || only.contains("large")) {
                resize(PHONE_SIZE, false);
                shoot("a", "dark", "phone", 1.4f, "a-phone-dark-large-text");
            }
            result.putString("result", "PASS");
        } catch (Throwable failure) {
            result.putString("result", "FAIL"); result.putString("error", String.valueOf(failure));
            StringBuilder trace = new StringBuilder(); for (StackTraceElement e : failure.getStackTrace()) { if (trace.length() > 1500) break; trace.append(e).append(" | "); }
            result.putString("trace", trace.toString());
            if (activity != null) try { screenshot("failure"); } catch (Throwable ignored) {}
        } finally {
            RideTotals.clock = System::currentTimeMillis;
            result.putInt("assertions", assertions); result.putStringArrayList("screenshots", screenshots);
            result.putBoolean("physical_device_tested", false); result.putInt("scooter_mutations", 0);
            if (activity != null) try { main(() -> { if (service != null && service.simulating()) service.setSimulation(false); activity.finish(); ScooterService.setUiVisible(false);
                getTargetContext().stopService(new Intent(getTargetContext(), ScooterService.class)); }); } catch (Throwable ignored) {}
            try { shell("wm size reset"); shell("wm density reset"); } catch (Throwable ignored) {}
            finish("PASS".equals(result.getString("result")) ? 0 : 1, result);
        }
    }

    private void shoot(String option, String theme, String size, float textScale, String name) throws Exception {
        require(settings().edit().putString(RideTotalsView.LAYOUT_KEY, option).putString("theme", theme).putFloat("text_scale", textScale).commit(), "prefs");
        main(() -> activity.rebuild());
        settle(); SystemClock.sleep(800); settle();
        main(() -> invoke(activity, "select", new Class<?>[]{String.class}, HubPages.HOME));
        settle();
        HubTestPages.reach(this, activity, HubPages.RIDE);
        settle(); SystemClock.sleep(600); settle();
        Object screen = onMain(() -> field(activity, "screen"));
        RidesScreen rides = screen instanceof RidesScreen ? (RidesScreen) screen : null;
        if (rides == null) {
            // The wide Clean Home shows the Ride page in its page pane.
            rides = onMain(() -> findRides(screen));
        }
        require(rides != null, "The Ride page is not showing (" + screen + ")");
        RideTotalsView totals = (RideTotalsView) field(rides, "totals");
        require(totals != null && totals.layout.equals(option), "Totals layout " + (totals == null ? null : totals.layout) + " is not " + option);
        await(() -> totals.view.getVisibility() == View.VISIBLE && totals.view.isShown(), 8000, "The totals did not show");
        settle(); SystemClock.sleep(700); waitForIdleSync();
        screenshot(name);
    }
    /** The RidesScreen a pane holds, by its fields. */
    private RidesScreen findRides(Object holder) {
        if (holder == null) return null;
        for (Class<?> type = holder.getClass(); type != null; type = type.getSuperclass())
            for (Field f : type.getDeclaredFields()) {
                if (!RidesScreen.class.isAssignableFrom(f.getType()) && !AppScreen.class.isAssignableFrom(f.getType())) continue;
                try { f.setAccessible(true); Object v = f.get(holder); if (v instanceof RidesScreen) return (RidesScreen) v; } catch (Exception ignored) {}
            }
        return null;
    }
    private void seedRide(int n, long start, double km, long elapsed) {
        main(() -> {
            long end = start + elapsed;
            long mono = 1_000_000L + n * 50_000_000L, monoEnd = mono + elapsed;
            int steps = 40; long step = elapsed / steps;
            RideStore rides = service.rides;
            String id = rides.start(service.profiles.active().id, "", start, mono);
            rides.setCurrentDirection(RideStore.CurrentDirection.POSITIVE_IS_DRAW);
            double odo = 1200 + n * 20;
            for (int i = 0; i <= steps; i++) {
                long at = mono + i * step;
                Map<String, RideStore.Sample> s = new LinkedHashMap<>();
                s.put("battery_percent", new RideStore.Sample(86d - 2.2 * km * i / steps, at));
                s.put("voltage_v", new RideStore.Sample(52d - 3d * i / steps, at));
                s.put("current_a", new RideStore.Sample(i == 0 || i == steps ? 0.5 : 9d + (i % 7), at));
                s.put("speed_kmh", new RideStore.Sample(i == 0 || i == steps ? 0d : 22d + (i % 5), at));
                s.put("odometer_km", new RideStore.Sample(odo + km * i / steps, at));
                rides.sample(start + i * step, at, s);
            }
            rides.stop(end, monoEnd);
            require(!service.isRecording(), "The synthetic ride is still recording");
        });
    }

    // ---- Plumbing (as FoldPlaceValidation) ---------------------------------------------------------------------------

    private void resize(String size, boolean wide) throws Exception {
        shell("wm size " + size);
        await(() -> activity.getResources().getConfiguration().screenWidthDp >= 650 == wide && !(Boolean) field(activity, "rebuilding"), 10000,
                "The window did not change to " + size);
        settle(); SystemClock.sleep(1200); settle();
    }
    private void launch() {
        activity = (MainActivity) startActivitySync(new Intent(getTargetContext(), MainActivity.class).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
        await(() -> activity.service() != null && ((View) field(activity, "root")).getWidth() > 0, 10000, "App did not launch");
        service = activity.service();
        SystemClock.sleep(1200); settle();
    }
    private void simulate() {
        main(() -> require(service.setSimulation(true), "Simulation did not start"));
        await(() -> service.ble.ready(), 10000, "The simulated scooter did not connect");
        main(() -> { service.ble.tickSimulation(); activity.redraw(); });
        settle();
    }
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
    private String shell(String command) throws Exception {
        android.os.ParcelFileDescriptor out = getUiAutomation().executeShellCommand(command);
        StringBuilder text = new StringBuilder();
        try (java.io.InputStream in = new android.os.ParcelFileDescriptor.AutoCloseInputStream(out)) {
            byte[] buffer = new byte[4096]; int n; while ((n = in.read(buffer)) > 0) text.append(new String(buffer, 0, n, "UTF-8"));
        }
        return text.toString();
    }
    private File dir() { File d = new File(getTargetContext().getExternalFilesDir(null), "ride-totals-renders"); d.mkdirs(); return d; }
    private void screenshot(String name) throws Exception {
        File file = new File(dir(), name + ".png"); Bitmap bitmap = getUiAutomation().takeScreenshot(); require(bitmap != null, "Screenshot unavailable");
        try (FileOutputStream out = new FileOutputStream(file)) { bitmap.compress(Bitmap.CompressFormat.PNG, 100, out); } finally { bitmap.recycle(); }
        screenshots.add(file.getAbsolutePath());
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
            SystemClock.sleep(80);
        }
        throw new IllegalStateException(message);
    }
    private void main(ThrowingRunnable action) {
        AtomicReference<Throwable> failure = new AtomicReference<>();
        runOnMainSync(() -> { try { action.run(); } catch (Throwable error) { failure.set(error); } });
        if (failure.get() != null) throw new IllegalStateException(failure.get().getMessage(), failure.get());
    }
    private <V> V onMain(Callable<V> action) {
        AtomicReference<V> value = new AtomicReference<>(); main(() -> value.set(action.call())); return value.get();
    }
    private interface ThrowingRunnable { void run() throws Exception; }
    private void require(boolean ok, String message) { assertions++; if (!ok) throw new IllegalStateException(message); }
    private Object field(Object target, String name) {
        try { Class<?> type = target.getClass(); while (type != null) { try { Field f = type.getDeclaredField(name); f.setAccessible(true); return f.get(target); } catch (NoSuchFieldException missing) { type = type.getSuperclass(); } } throw new NoSuchFieldException(name); }
        catch (Exception error) { throw new IllegalStateException("Field " + name, error); }
    }
    private Object invoke(Object target, String name, Class<?>[] types, Object... values) {
        try { Class<?> type = target.getClass(); java.lang.reflect.Method method = null;
            while (type != null && method == null) { try { method = type.getDeclaredMethod(name, types); } catch (NoSuchMethodException missing) { type = type.getSuperclass(); } }
            if (method == null) throw new NoSuchMethodException(name);
            method.setAccessible(true); return method.invoke(target, values); }
        catch (java.lang.reflect.InvocationTargetException thrown) { throw new IllegalStateException("Method " + name + ": " + thrown.getCause(), thrown.getCause()); }
        catch (Exception error) { throw new IllegalStateException("Method " + name, error); }
    }
}
