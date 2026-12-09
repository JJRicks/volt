package com.jjricks.volt.tests;

import android.Manifest;
import android.bluetooth.BluetoothManager;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.content.pm.PackageManager;
import android.os.Build;
import android.os.Bundle;
import android.os.SystemClock;
import android.text.Layout;
import android.view.View;
import android.view.ViewGroup;
import android.widget.TextView;
import java.io.File;
import java.io.FileOutputStream;
import java.lang.reflect.Field;
import java.util.ArrayList;
import java.util.Locale;
import java.util.concurrent.atomic.AtomicReference;
import java.util.function.BooleanSupplier;
import com.jjricks.volt.BleController;
import com.jjricks.volt.MainActivity;
import com.jjricks.volt.ScooterProfiles;
import com.jjricks.volt.ScooterService;

/**
 * Fresh disposable emulator only, Bluetooth off; the developer simulator, memory only (no scooter command). The scooter
 * pages' "Limited features on EU models" note (owner, Dec 8 2026), at the emulator's size in the theme given
 * ({@code -e theme dark|light}, {@code -e size_label}, optional {@code -e font_scale 1.3}: the system's font size, set
 * after the checks that refuse and put back in finally):
 * <ul>
 *   <li>a simulated GT3 Max with an ES serial region (Top speed hidden by the official app's region rule) shows it on the
 *       Controls page, in the old banner's place and look, with its × (48 dp, said as "Dismiss the EU models note"); the
 *       "Limited controls on this model" banner and Identify stay away;</li>
 *   <li>its words fit beside the × without a word broken across lines, at full size;</li>
 *   <li>the same model with a US serial region (the official app's USA bucket) has no note;</li>
 *   <li>the × hides it for this saved scooter for the session, writing nothing to its preferences while simulating
 *       (#1010 F05): a reconnect (simulation off and on) and a page opened again keep it away; another saved scooter still
 *       shows it.</li>
 * </ul>
 * Pictures go to the app's external files (eu-models-note-validation).
 */
public final class EuModelsNoteValidation extends ValidationPart {
    private static final String WORDS = "Limited features on EU models", DISMISS = "Dismiss the EU models note",
            KEY_PREFIX = "eu_models_note_hidden";
    private Bundle args;
    private MainActivity activity;
    private String first, second, fontScale = "", fontScaleBefore;
    private boolean fontScaleSet;
    private int assertions;
    private final ArrayList<String> checks = new ArrayList<>(), screenshots = new ArrayList<>();

    @Override public void onCreate(Bundle arguments) { args = arguments == null ? new Bundle() : arguments; start(); }
    @Override public void onStart() {
        Bundle result = new Bundle();
        try {
            admit();
            fontScale = args.getString("font_scale", "");
            if (!fontScale.isEmpty()) {
                require(Float.parseFloat(fontScale) > 0, "-e font_scale must be a positive number");
                fontScaleBefore = shell("settings get system font_scale").trim();
                shell("settings put system font_scale " + fontScale); fontScaleSet = true;
                long until = SystemClock.uptimeMillis() + 5000;
                while (Math.abs(android.content.res.Resources.getSystem().getConfiguration().fontScale - Float.parseFloat(fontScale)) > .01f && SystemClock.uptimeMillis() < until) SystemClock.sleep(100);
                require(Math.abs(android.content.res.Resources.getSystem().getConfiguration().fontScale - Float.parseFloat(fontScale)) < .01f, "The font size did not change to " + fontScale);
            }
            main(() -> {
                require(settings().edit().putBoolean("auto_connect", false).putBoolean("background_connection", false).putBoolean("developer_options", true)
                        .putString("theme", theme()).putString("home_style", "widgets").putBoolean("home_style_chosen", true).commit(), "Fixture settings failed");
                ScooterProfiles profiles = new ScooterProfiles(getTargetContext());
                ScooterProfiles.Profile a = profiles.create("Synthetic scooter", "000000000208", 0); a.serial = "Q2418ZZ9ES7777777"; profiles.update(a);
                ScooterProfiles.Profile b = profiles.create("Second synthetic", "000000000209", 0); b.serial = "Q2418ZZ9ES7777778"; profiles.update(b);
                profiles.select(a.id); first = a.id; second = b.id;
            });
            prefs("onboarding").edit().putBoolean("onboarding_done", true).commit();
            activity = (MainActivity) startActivitySync(new Intent(getTargetContext(), MainActivity.class).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
            await(() -> activity.service() != null, "App did not launch"); settle();
            main(() -> require(activity.service().setSimulation(true), "Simulation did not start")); settle();

            model("24182", "ES");
            controls();
            requireNote(true, "an ES GT3 Max (Top speed region-ruled) shows the EU models note");
            fits();
            screenshot("eu-note");
            checks.add(label() + ": the ES GT3 Max's Controls page shows the EU models note with its ×, its words whole");

            model("24182", "US");
            controls();
            requireNote(false, "a US GT3 Max (the official app's USA bucket) shows no EU models note");
            checks.add(label() + ": a US GT3 Max has no note");

            model("24182", "ES");
            controls();
            requireNote(true, "the ES GT3 Max shows it again before the ×");
            main(() -> {
                View dismiss = root().findViewWithTag("scooter_eu_models_dismiss");
                require(dismiss != null && dismiss.isShown(), "The note's × is not shown");
                require(dismiss.performClick(), "The × did not take the tap");
            });
            settle(); SystemClock.sleep(500); settle();
            requireNote(false, "the × leaves the note on screen");
            // While simulating, the × lasts this session only: nothing on the real saved scooter or in a backup (#1010 F05).
            require(!settings().contains(KEY_PREFIX + first) && !settings().contains(KEY_PREFIX + second),
                    "A × while simulating was stored on a real saved scooter");
            screenshot("eu-note-dismissed");
            checks.add(label() + ": the × hides the note for this scooter, for this simulation session, storing nothing");

            // Volt's own reconnect: the simulated link dropped and made again.
            main(() -> activity.service().setSimulation(false)); settle();
            main(() -> require(activity.service().setSimulation(true), "Simulation did not restart")); settle();
            model("24182", "ES");
            controls();
            requireNote(false, "the dismissed note came back after a reconnect");
            checks.add(label() + ": after a reconnect the dismissed note stays away");

            // Another saved scooter: its own note.
            main(() -> { activity.service().profiles.select(second); activity.service().ble.scooterSwitched(); }); settle();
            model("24182", "ES");
            controls();
            main(() -> require(second.equals(activity.service().ble.profile().id), "The second scooter is not the one in use"));
            requireNote(true, "another saved scooter does not show the note");
            screenshot("eu-note-second-scooter");
            checks.add(label() + ": another saved scooter still shows it");

            main(() -> require(field(activity.service().ble, "gatt") == null, "Fixture opened Bluetooth"));
            result.putString("result", "PASS");
        } catch (Throwable error) {
            result.putString("result", "FAIL"); result.putString("error", String.valueOf(error));
            StringBuilder trace = new StringBuilder(); for (StackTraceElement e : error.getStackTrace()) { if (trace.length() > 1500) break; trace.append(e).append(" | "); }
            result.putString("trace", trace.toString());
            if (activity != null) try { screenshot("failure"); } catch (Throwable ignored) { }
        } finally {
            result.putInt("assertions", assertions); result.putStringArrayList("checks", checks); result.putStringArrayList("screenshots", screenshots);
            result.putBoolean("physical_device_tested", false); result.putInt("scooter_mutations", 0);
            if (activity != null) try { main(() -> { if (activity.service() != null && activity.service().simulating()) activity.service().setSimulation(false); activity.finish();
                ScooterService.setUiVisible(false); getTargetContext().stopService(new Intent(getTargetContext(), ScooterService.class)); }); } catch (Throwable ignored) { }
            if (fontScaleSet) try {
                shell(fontScaleBefore == null || fontScaleBefore.isEmpty() || fontScaleBefore.equals("null") ? "settings delete system font_scale"
                        : "settings put system font_scale " + fontScaleBefore);
            } catch (Throwable ignored) { }
            finish("PASS".equals(result.getString("result")) ? 0 : 1, result);
        }
    }

    /** The simulated model with this serial region, connected. */
    private void model(String pid, String region) throws Exception {
        main(() -> activity.service().ble.setSimulationModel(pid, region)); settle();
        await(() -> { AtomicReference<Boolean> ready = new AtomicReference<>(false); main(() -> ready.set(activity.service().ble.ready()
                && region.equals(activity.service().ble.simulationRegion()))); return ready.get(); },
                "Simulated model " + pid + " (" + region + ") did not connect");
        main(() -> { activity.service().ble.setSimulationCharging(false); activity.service().ble.tickSimulation(); activity.redraw(); }); settle();
    }

    /** The Controls page, reached as a rider does, refreshed. */
    private void controls() throws Exception {
        HubTestPages.reach(runner(), activity, "controls"); settle();
        main(() -> { activity.service().ble.tickSimulation(); activity.redraw(); }); settle();
        SystemClock.sleep(500); settle();
    }

    /** The note is (or isn't) on screen, and the old banner and Identify never are on these identified models. */
    private void requireNote(boolean shown, String message) {
        main(() -> {
            BleController ble = activity.service().ble;
            Object screen = HubTestPages.part(activity, "ControlsScreen");
            require(screen != null, "No Controls page");
            View note = (View) field(screen, "euBanner");
            require((note.getVisibility() == View.VISIBLE && note.isShown() && note.getAlpha() > .99f) == shown, message);
            require((text(root(), WORDS) != null) == shown, message + " (its words)");
            require(!ble.limitedBanner() && ((View) field(screen, "readOnlyBanner")).getVisibility() != View.VISIBLE
                    && ((View) field(screen, "identifyAction")).getVisibility() != View.VISIBLE, "The limited-model banner or Identify shows on an identified model");
        });
    }

    /** The words whole beside the ×: no word broken across lines, full size, nothing past the banner or the screen. */
    private void fits() {
        main(() -> {
            View note = (View) field(HubTestPages.part(activity, "ControlsScreen"), "euBanner");
            TextView words = text(note, WORDS);
            View dismiss = note.findViewWithTag("scooter_eu_models_dismiss");
            require(words != null && dismiss != null, "The note's words or × are missing");
            require(DISMISS.contentEquals(dismiss.getContentDescription()), "The × is said as " + dismiss.getContentDescription());
            float density = getTargetContext().getResources().getDisplayMetrics().density;
            require(dismiss.getWidth() >= Math.round(48 * density) - 1 && dismiss.getHeight() >= Math.round(48 * density) - 1, "The × is under 48 dp");
            float sp = words.getTextSize() / getTargetContext().getResources().getDisplayMetrics().scaledDensity;
            require(sp >= 12.9f, "The note's words shrank to " + sp + " sp");
            Layout layout = words.getLayout();
            require(layout != null, "The note's words are not laid out");
            CharSequence t = words.getText();
            for (int i = 0; i < layout.getLineCount() - 1; i++) {
                int end = layout.getLineEnd(i);
                require(end > 0 && end < t.length() && Character.isWhitespace(t.charAt(end - 1)), "A word breaks across lines at " + end + " of '" + t + "'");
            }
            require(layout.getEllipsisCount(layout.getLineCount() - 1) == 0 && layout.getLineCount() <= 3, "The note's words are cut");
            int[] n = new int[2], x = new int[2], r = new int[2]; note.getLocationOnScreen(n); dismiss.getLocationOnScreen(x); root().getLocationOnScreen(r);
            int[] w = new int[2]; words.getLocationOnScreen(w);
            require(w[0] + words.getWidth() <= x[0], "The words run under the ×");
            require(x[0] + dismiss.getWidth() <= n[0] + note.getWidth() && n[0] + note.getWidth() <= r[0] + root().getWidth(), "The × or the note runs past the screen");
            checks.add(label() + ": the words take " + layout.getLineCount() + " line(s) at " + sp + " sp, no word broken");
        });
    }

    private String label() { return args.getString("size_label", "size") + "-" + theme() + (fontScale.isEmpty() ? "" : "-font" + fontScale); }
    private String theme() { return args.getString("theme", "dark"); }
    private void admit() {
        String hardware = Build.HARDWARE.toLowerCase(Locale.ROOT);
        require(hardware.contains("ranchu") || hardware.contains("goldfish") || Build.PRODUCT.startsWith("sdk_gphone"), "Refusing a physical phone");
        for (String name : new String[]{"app_settings", "profiles", "scooter", "pending_documents", "control_evidence", "onboarding"})
            require(prefs(name).getAll().isEmpty(), "Refusing existing private preferences");
        File[] files = getTargetContext().getFilesDir().listFiles();
        require(files != null && files.length == 0 && getTargetContext().databaseList().length == 0, "Refusing existing private data");
        for (String permission : new String[]{Manifest.permission.BLUETOOTH_SCAN, Manifest.permission.BLUETOOTH_CONNECT})
            require(getTargetContext().checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED, "Grant Nearby permission on the emulator first");
        BluetoothManager manager = getTargetContext().getSystemService(BluetoothManager.class);
        require(manager == null || manager.getAdapter() == null || !manager.getAdapter().isEnabled(), "Emulator Bluetooth must stay off");
    }
    private static TextView text(View view, String text) {
        if (view instanceof TextView && view.isShown() && text.contentEquals(((TextView) view).getText())) return (TextView) view;
        if (view instanceof ViewGroup) for (int i = 0; i < ((ViewGroup) view).getChildCount(); i++) { TextView found = text(((ViewGroup) view).getChildAt(i), text); if (found != null) return found; }
        return null;
    }
    private void screenshot(String label) throws Exception {
        File dir = new File(getTargetContext().getExternalFilesDir(null), "eu-models-note-validation"); require(dir.isDirectory() || dir.mkdirs(), "Screenshot directory unavailable");
        File file = new File(dir, label() + "-" + label + ".png");
        android.graphics.Bitmap bitmap = getUiAutomation().takeScreenshot(); require(bitmap != null, "Screenshot unavailable");
        try (FileOutputStream out = new FileOutputStream(file)) { bitmap.compress(android.graphics.Bitmap.CompressFormat.PNG, 100, out); } finally { bitmap.recycle(); }
        screenshots.add(file.getAbsolutePath()); TextCensus.write(runner(), file);
    }
    private String shell(String command) throws Exception {
        StringBuilder out = new StringBuilder();
        try (java.io.BufferedReader reader = new java.io.BufferedReader(new java.io.InputStreamReader(
                new android.os.ParcelFileDescriptor.AutoCloseInputStream(getUiAutomation().executeShellCommand(command))))) {
            for (String line; (line = reader.readLine()) != null; ) out.append(line).append('\n');
        }
        return out.toString();
    }
    private View root() { return (View) field(activity, "root"); }
    private SharedPreferences settings() { return prefs("app_settings"); }
    private SharedPreferences prefs(String name) { return getTargetContext().getSharedPreferences(name, Context.MODE_PRIVATE); }
    private void settle() { waitForIdleSync(); SystemClock.sleep(400); waitForIdleSync(); }
    private void main(ThrowingRunnable task) {
        AtomicReference<Throwable> failure = new AtomicReference<>();
        runOnMainSync(() -> { try { task.run(); } catch (Throwable t) { failure.set(t); } });
        if (failure.get() instanceof RuntimeException) throw (RuntimeException) failure.get();
        if (failure.get() instanceof Error) throw (Error) failure.get();
        if (failure.get() != null) throw new IllegalStateException(failure.get());
    }
    private interface ThrowingRunnable { void run() throws Exception; }
    private void await(BooleanSupplier condition, String message) {
        long until = SystemClock.uptimeMillis() + 10000;
        while (SystemClock.uptimeMillis() < until) { if (condition.getAsBoolean()) return; SystemClock.sleep(150); }
        require(condition.getAsBoolean(), message);
    }
    private void require(boolean condition, String message) { assertions++; if (!condition) throw new IllegalStateException(message); }
    private Object field(Object target, String name) {
        if (target == null) return null;
        for (Class<?> type = target.getClass(); type != null; type = type.getSuperclass()) {
            try { Field f = type.getDeclaredField(name); f.setAccessible(true); return f.get(target); }
            catch (NoSuchFieldException ignored) { }
            catch (IllegalAccessException e) { throw new IllegalStateException(e); }
        }
        throw new IllegalStateException("No field " + name + " on " + target.getClass().getName());
    }
}
