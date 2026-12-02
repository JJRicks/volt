package com.jjricks.volt.tests;

import android.Manifest;
import android.bluetooth.BluetoothManager;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.content.pm.PackageManager;
import android.graphics.Rect;
import android.os.Build;
import android.os.Bundle;
import android.os.SystemClock;
import android.text.Layout;
import android.view.View;
import android.view.ViewGroup;
import android.widget.ScrollView;
import android.widget.TextView;
import java.io.File;
import java.io.FileOutputStream;
import java.lang.reflect.Field;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.Locale;
import java.util.concurrent.atomic.AtomicReference;
import java.util.function.BooleanSupplier;
import com.jjricks.volt.HubPages;
import com.jjricks.volt.MainActivity;
import com.jjricks.volt.OnboardingScreen;
import com.jjricks.volt.ScooterProfiles;
import com.jjricks.volt.ScooterService;

/**
 * Fresh disposable emulator only, Bluetooth off, English. 2.0.7 (N2): the Maintenance page's "From the {model} manual"
 * rows show what the manual prints for each task, its number and one instruction line, above the page they cite.
 *
 * <ol>
 * <li>An S40 (a manual that prints a tire pressure): its Tire pressure row reads "45–50 psi (≈ 3.1–3.4 bar)", its Bolts &amp;
 *     folding row "4.8 ± 0.2 N·m", and each of its five rows one instruction line; every line is whole on screen (no
 *     ellipsis, inside its row, at the run's text size). In the other distance unit the numbers are the same and only
 *     the interval text changes.</li>
 * <li>A GT3 Max (torque, no pressure): one number, "3.0 ± 0.5 N·m", and five instruction lines.</li>
 * <li>An S65C (its manual not read again) and a UT5 MAX (the owner's printed pages not read yet): their manual rows are
 *     listed as before, with no number and no instruction line.</li>
 * <li>A scooter of unknown model named an S40 while the page is open: the next refresh shows the S40's rows and numbers.</li>
 * </ol>
 * Synthesized profiles only, nothing connects. Arguments: theme (dark), text_scale (1), units (km). Screenshots go to the
 * app's external files (maintenance-specs-validation).
 */
public final class MaintenanceSpecsValidation extends ValidationPart {
    private static final long DAY = 86_400_000L;
    /** MaintenanceStore.PREFIX and MaintenanceScreen's tags (package-private in the app). */
    private static final String PREFIX = "maintenance_v1_", VALUE = "maintenance_spec_value", HOW = "maintenance_spec_how";
    private static final String PRESSURE = "45–50 psi (≈ 3.1–3.4 bar)", TORQUE_48 = "4.8 ± 0.2 N·m", TORQUE_30 = "3.0 ± 0.5 N·m";
    private Bundle arguments;
    private MainActivity activity;
    private int assertions;
    private final ArrayList<String> screenshots = new ArrayList<>();

    @Override public void onCreate(Bundle args) { arguments = args == null ? new Bundle() : args; start(); }

    @Override public void onStart() {
        Bundle result = new Bundle();
        try {
            admit();
            require(settings().edit().putBoolean("auto_connect", false).putBoolean("background_connection", false)
                    .putString("theme", arguments.getString("theme", "dark")).putString("units", units())
                    .putFloat("text_scale", Float.parseFloat(arguments.getString("text_scale", "1"))).commit(), "Fixture settings failed");
            String[] ids = seed();
            s40(ids[0]);
            gt3Max(ids[1]);
            nothingNew(ids[2], "s65c");
            nothingNew(ids[3], "ut5-max");
            learnedWhileOpen(ids[4]);
            result.putString("result", "PASS");
        } catch (Throwable error) {
            result.putString("result", "FAIL"); result.putString("error", android.util.Log.getStackTraceString(error));
        } finally {
            result.putInt("assertions", assertions); result.putString("screenshots", screenshots.toString());
            result.putBoolean("physical_device_tested", false);
            stop();
            finish("PASS".equals(result.getString("result")) ? 0 : 1, result);
        }
    }

    private String units() { return arguments.getString("units", "km"); }

    /** Five synthetic scooters, reminders on, none ever connected: S40, GT3 Max, S65C, UT5 MAX, and one of unknown model. */
    private String[] seed() {
        String[] models = {"S40", "GT3 Max", "S65C", "UT5 Max", ""};
        String[] ids = new String[models.length];
        main(() -> {
            OnboardingScreen.markDone(getTargetContext());
            ScooterProfiles profiles = new ScooterProfiles(getTargetContext());
            for (int i = 0; i < models.length; i++) {
                ScooterProfiles.Profile p = profiles.create("Synthetic " + models[i], "0F1E2D3C4B5" + i, 0);
                p.mac = "C0:FF:EE:00:00:3" + i; p.lastConnected = System.currentTimeMillis() - 3 * DAY; p.ownerModel = models[i]; profiles.update(p);
                ids[i] = p.id;
            }
            profiles.select(ids[0]);
        });
        SharedPreferences.Editor edit = settings().edit();
        for (String id : ids) edit.putString(PREFIX + id, "{\"v\":1,\"on\":true,\"reminders\":[]}");
        require(edit.commit(), "Maintenance fixture failed");
        return ids;
    }

    private void s40(String id) throws Exception {
        show(id);
        List<String> values = shownTexts(VALUE), how = shownTexts(HOW);
        require(values.equals(Arrays.asList(PRESSURE, TORQUE_48)), "S40: the pressure and the stem torque, in row order: " + values);
        require(how.size() == 5 && distinct(how) == 5, "S40: one instruction line for each of its five rows: " + how);
        require(how.get(0).startsWith("Inflate the tire") && how.get(2).startsWith("Tighten the screw") && how.get(3).contains("screw rod"),
                "S40: the lines follow their rows (pressure, tread, screws, brakes, steering): " + how);
        whole();
        screenshot("s40-pressure", firstTagged(VALUE));
        screenshot("s40-instructions", lastTagged(HOW));
        // The other distance unit: the interval text changes, the printed numbers don't.
        String interval = intervalAbove(firstTagged(HOW).get(1));
        stop();
        String other = "km".equals(units()) ? "mi" : "km";
        require(settings().edit().putString("units", other).commit(), "Units change failed");
        launch(); openPage();
        require(shownTexts(VALUE).equals(values) && shownTexts(HOW).equals(how), "S40 in " + other + ": the same numbers and lines");
        String changed = intervalAbove(firstTagged(HOW).get(1));
        require(!interval.equals(changed), "S40: the tread row's interval (500 km or 6 months) follows the units (" + interval + " / " + changed + ")");
        stop();
        require(settings().edit().putString("units", units()).commit(), "Units restore failed");
    }

    private void gt3Max(String id) throws Exception {
        show(id);
        List<String> values = shownTexts(VALUE), how = shownTexts(HOW);
        require(values.equals(Arrays.asList(TORQUE_30)), "GT3 Max: only the stem torque: " + values);
        require(how.size() == 5 && how.get(4).startsWith("Fully charge the scooter"), "GT3 Max: five instruction lines, battery storage last: " + how);
        whole();
        screenshot("gt3-max-torque", firstTagged(VALUE));
        stop();
    }

    /** A model with no data: its manual rows (an Add each) as before, and nothing new on them. */
    private void nothingNew(String id, String label) throws Exception {
        show(id);
        require(tagged(page(), VALUE).isEmpty() && tagged(page(), HOW).isEmpty(), label + ": no number and no instruction line");
        TextView add = null;
        for (TextView t : texts(page())) if (t.isClickable() && "Add".contentEquals(t.getText())) add = t;
        require(add != null, label + ": its manual rows are still listed");
        screenshot(label + "-no-data", add);
        stop();
    }

    /**
     * A model Volt learns while the page is open (council round 1 on #661, F03): the page's next refresh brings the
     * manual's rows and numbers, without leaving and coming back.
     */
    private void learnedWhileOpen(String id) throws Exception {
        show(id);
        require(tagged(page(), VALUE).isEmpty() && tagged(page(), HOW).isEmpty(), "unknown model: no manual lines yet");
        main(() -> {
            ScooterProfiles profiles = activity.service().profiles; ScooterProfiles.Profile p = profiles.active();
            require(p != null && p.id.equals(id), "the unknown scooter is active");
            p.ownerModel = "S40"; profiles.update(p);
        });
        main(() -> {
            try { java.lang.reflect.Method refresh = maintenance().getClass().getDeclaredMethod("refresh"); refresh.setAccessible(true); refresh.invoke(maintenance()); }
            catch (ReflectiveOperationException e) { throw new IllegalStateException(e); }
        });
        settle();
        require(shownTexts(VALUE).equals(Arrays.asList(PRESSURE, TORQUE_48)), "the S40's numbers after it is named, on the open page: " + shownTexts(VALUE));
        require(shownTexts(HOW).size() == 5, "and its five instruction lines");
        screenshot("learned-s40", firstTagged(VALUE));
        stop();
    }

    // ---- Checks ---------------------------------------------------------------------------------

    private List<String> shownTexts(String tag) {
        List<String> out = new ArrayList<>();
        for (View v : tagged(page(), tag)) { require(v.getVisibility() == View.VISIBLE, tag + " is visible"); out.add(((TextView) v).getText().toString().replace(' ', ' ').replace(' ', ' ')); }
        return out;
    }

    private static int distinct(List<String> list) { return new java.util.HashSet<>(list).size(); }

    /** Every new line is whole: laid out, no ellipsis, as wide as its row allows and inside it. */
    private void whole() {
        List<View> all = new ArrayList<>(tagged(page(), VALUE)); all.addAll(tagged(page(), HOW));
        for (View v : all) {
            TextView t = (TextView) v; Layout layout = t.getLayout();
            require(layout != null && t.getWidth() > 0 && t.getHeight() > 0, "laid out: " + t.getText());
            for (int line = 0; line < layout.getLineCount(); line++) require(layout.getEllipsisCount(line) == 0, "no ellipsis: " + t.getText());
            require(t.getHeight() >= layout.getHeight(), "not cut short: " + t.getText());
            View row = (View) t.getParent().getParent();
            Rect inRow = new Rect(); t.getDrawingRect(inRow); ((ViewGroup) row).offsetDescendantRectToMyCoords(t, inRow);
            require(inRow.left >= 0 && inRow.right <= row.getWidth(), "inside its row: " + t.getText());
        }
    }

    /** The interval line of the row a manual line sits in: the text just before the first manual line. */
    private String intervalAbove(View line) {
        ViewGroup words = (ViewGroup) line.getParent();
        int index = words.indexOfChild(line);
        require(index >= 2, "the row has a name and an interval above its manual lines");
        return ((TextView) words.getChildAt(index - 1)).getText().toString();
    }

    private List<View> firstTagged(String tag) { List<View> all = tagged(page(), tag); require(!all.isEmpty(), "No " + tag); return all; }
    private View lastTagged(String tag) { List<View> all = tagged(page(), tag); require(!all.isEmpty(), "No " + tag); return all.get(all.size() - 1); }

    // ---- App ------------------------------------------------------------------------------------

    private void show(String id) {
        main(() -> new ScooterProfiles(getTargetContext()).select(id));
        launch();
        openPage();
    }

    private void launch() {
        activity = (MainActivity) startActivitySync(new Intent(getTargetContext(), MainActivity.class).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
        await(() -> activity.service() != null && activity.getWindow().getDecorView().getWidth() > 0, "App did not launch");
        settle();
        notConnected();
    }

    private void openPage() {
        HubTestPages.reach(runner(), activity, HubPages.SERVICE); settle();
        HubTestPages.tapRow(runner(), activity, HubPages.SERVICE_MAINTENANCE);
        await(() -> HubPages.SERVICE_MAINTENANCE.equals(HubTestPages.current(activity)) && maintenanceOf(field(activity, "screen")) != null, "The Maintenance page did not open");
        SystemClock.sleep(500); settle();
    }

    private void stop() {
        if (activity == null) return;
        MainActivity leaving = activity; activity = null;
        try { main(() -> { leaving.finish(); ScooterService.setUiVisible(false); getTargetContext().stopService(new Intent(getTargetContext(), ScooterService.class)); }); } catch (Throwable ignored) { }
        long end = SystemClock.uptimeMillis() + 5000;
        while (staticField(ScooterService.class, "running") != null && SystemClock.uptimeMillis() < end) SystemClock.sleep(50);
        settle();
    }

    private void notConnected() {
        ScooterService service = activity.service();
        require(service != null && !service.ble.connected(), "The scooter must stay disconnected");
    }

    private Object maintenance() { Object m = maintenanceOf(field(activity, "screen")); require(m != null, "The Maintenance page is not open"); return m; }
    private static Object maintenanceOf(Object screen) {
        if (screen == null) return null;
        if (screen.getClass().getSimpleName().equals("MaintenanceScreen")) return screen;
        for (Field f : screen.getClass().getDeclaredFields()) {
            if (!f.getType().getSimpleName().equals("MaintenanceScreen")) continue;
            try { f.setAccessible(true); return f.get(screen); } catch (IllegalAccessException e) { throw new IllegalStateException(e); }
        }
        return null;
    }
    private View page() {
        try { java.lang.reflect.Method m = maintenance().getClass().getDeclaredMethod("view"); m.setAccessible(true); return (View) m.invoke(maintenance()); }
        catch (Exception error) { throw new IllegalStateException(error); }
    }

    // ---- Harness --------------------------------------------------------------------------------

    private void admit() {
        String hardware = Build.HARDWARE.toLowerCase(Locale.ROOT);
        require(hardware.contains("ranchu") || hardware.contains("goldfish") || Build.PRODUCT.startsWith("sdk_gphone"), "Refusing a physical phone");
        for (String name : new String[]{"app_settings", "profiles", "scooter", "pending_documents", "control_evidence"})
            require(prefs(name).getAll().isEmpty(), "Refusing existing private preferences");
        File[] files = getTargetContext().getFilesDir().listFiles();
        require(files != null && files.length == 0 && getTargetContext().databaseList().length == 0, "Refusing existing private data");
        for (String permission : new String[]{Manifest.permission.BLUETOOTH_SCAN, Manifest.permission.BLUETOOTH_CONNECT})
            require(getTargetContext().checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED, "Grant Nearby permission on the emulator first");
        BluetoothManager manager = getTargetContext().getSystemService(BluetoothManager.class);
        require(manager == null || manager.getAdapter() == null || !manager.getAdapter().isEnabled(), "Emulator Bluetooth must stay off");
        require(Locale.getDefault().getLanguage().equals("en"), "English only: the checks read English text");
    }

    /** Scrolls the page so the views are on screen (the first one near the top), then takes the picture. */
    private void screenshot(String label, List<View> views) throws Exception { screenshot(label, views.get(0)); }
    private void screenshot(String label, View target) throws Exception {
        main(() -> {
            for (View v = target; v.getParent() instanceof View; v = (View) v.getParent()) {
                if (!(v.getParent() instanceof ScrollView)) continue;
                ScrollView scroll = (ScrollView) v.getParent();
                Rect r = new Rect(); target.getDrawingRect(r); scroll.offsetDescendantRectToMyCoords(target, r);
                scroll.scrollTo(0, Math.max(0, r.top - scroll.getHeight() / 4));
            }
        });
        settle();
        File dir = new File(getTargetContext().getExternalFilesDir(null), "maintenance-specs-validation"); require(dir.isDirectory() || dir.mkdirs(), "Screenshot directory unavailable");
        File file = new File(dir, arguments.getString("theme", "dark") + "-" + arguments.getString("text_scale", "1") + "-" + label + ".png");
        android.graphics.Bitmap bitmap = getUiAutomation().takeScreenshot(); require(bitmap != null, "Screenshot unavailable");
        try (FileOutputStream out = new FileOutputStream(file)) { bitmap.compress(android.graphics.Bitmap.CompressFormat.PNG, 100, out); } finally { bitmap.recycle(); }
        screenshots.add(file.getAbsolutePath()); TextCensus.write(runner(), file);
    }

    private static List<View> tagged(View root, String tag) {
        List<View> out = new ArrayList<>();
        if (tag.equals(root.getTag()) && root.isShown()) out.add(root);
        if (root instanceof ViewGroup) for (int i = 0; i < ((ViewGroup) root).getChildCount(); i++) out.addAll(tagged(((ViewGroup) root).getChildAt(i), tag));
        return out;
    }
    private static List<TextView> texts(View root) {
        List<TextView> out = new ArrayList<>();
        if (root instanceof TextView && root.isShown()) out.add((TextView) root);
        if (root instanceof ViewGroup) for (int i = 0; i < ((ViewGroup) root).getChildCount(); i++) out.addAll(texts(((ViewGroup) root).getChildAt(i)));
        return out;
    }
    private SharedPreferences settings() { return prefs("app_settings"); }
    private SharedPreferences prefs(String name) { return getTargetContext().getSharedPreferences(name, Context.MODE_PRIVATE); }
    private void settle() { waitForIdleSync(); SystemClock.sleep(300); waitForIdleSync(); }
    private void main(Runnable task) {
        AtomicReference<Throwable> error = new AtomicReference<>();
        runOnMainSync(() -> { try { task.run(); } catch (Throwable failure) { error.set(failure); } });
        if (error.get() != null) throw new IllegalStateException(error.get());
    }
    private void await(BooleanSupplier condition, String message) {
        long end = SystemClock.uptimeMillis() + 10000;
        while (!condition.getAsBoolean() && SystemClock.uptimeMillis() < end) SystemClock.sleep(50);
        require(condition.getAsBoolean(), message);
    }
    private void require(boolean condition, String message) { assertions++; if (!condition) throw new IllegalStateException(message); }
    private static Object field(Object target, String name) {
        try { Class<?> type = target.getClass(); while (type != null) { try { Field f = type.getDeclaredField(name); f.setAccessible(true); return f.get(target); } catch (NoSuchFieldException next) { type = type.getSuperclass(); } }
            throw new NoSuchFieldException(name);
        } catch (Exception error) { throw new IllegalStateException(error); }
    }
    private static Object staticField(Class<?> type, String name) {
        try { Field f = type.getDeclaredField(name); f.setAccessible(true); return f.get(null); } catch (Exception error) { throw new IllegalStateException(error); }
    }
}
