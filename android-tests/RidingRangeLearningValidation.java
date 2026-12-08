package com.jjricks.volt.tests;

import android.app.AlertDialog;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.graphics.Bitmap;
import android.os.Build;
import android.os.Bundle;
import android.os.SystemClock;
import android.view.View;
import android.view.ViewGroup;
import android.widget.TextView;

import com.jjricks.volt.MainActivity;
import com.jjricks.volt.OnboardingScreen;
import com.jjricks.volt.ScooterProfiles;
import com.jjricks.volt.ScooterService;

import java.io.File;
import java.io.FileOutputStream;
import java.lang.reflect.Constructor;
import java.lang.reflect.Field;
import java.lang.reflect.Method;
import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.atomic.AtomicReference;
import java.util.function.BooleanSupplier;

/**
 * Range at this pace while Volt is still learning (owner, Dec 7 2026): the name stays over a greyed dash (never the
 * scooter's own range), with a blue "?" at its upper right whose rings pulse until the first tap. Against the sample
 * scooter, with the learned answer swapped for a still-learning one (the sample's synthetic prior would hide it):
 * Focus, Halo and Trace with the rings; the first tap opens the sheet ("Record 2 more rides, using about 13% more
 * battery.": 11 points still to count, plus each ride's first point the gauge never counts) and stops the rings for good; a later tap opens it again; the distance, 90-day and no-power sheets; riding
 * (no rings, a tap does nothing); Volt off screen (the rings' animator stops, and starts again on return); Reduce motion (no rings while stopped); and the ready model (no "?").
 *
 * <p>Arguments: {@code -e window phone|fold} (1080x2400 or the unfolded 2074x2153, both at 420 dpi; default phone)
 * and {@code -e theme dark|light} (default dark). Screenshots go to the app's files, riding-range-learning/.
 * Disposable emulator only: it refuses a device or an app with data.
 */
public final class RidingRangeLearningValidation extends ValidationPart {
    private static final String NAME = "Range at this pace";
    private static final String[] WINDOWS = {"1080x2400", "2074x2153"};
    private MainActivity activity;
    private final Bundle result = new Bundle();
    private final ArrayList<String> notes = new ArrayList<>();
    private File evidence;
    private int assertions;
    private boolean fold;
    private String theme = "dark", immersivePrevious, scalePrevious, profileId;
    private boolean immersiveChanged, windowChanged, scaleChanged;

    @Override public void onCreate(Bundle args) {
        if (args != null) { fold = "fold".equals(args.getString("window")); theme = "light".equals(args.getString("theme")) ? "light" : "dark"; }
        // The rings are the point: let the endless animations run as on a phone.
        runEndlessMotion();
        start();
    }

    @Override public void onStart() {
        try {
            require(Build.HARDWARE.contains("ranchu") || Build.HARDWARE.contains("goldfish") || Build.PRODUCT.startsWith("sdk_gphone"), "Refusing physical device");
            require(prefs("profiles").getAll().isEmpty() && prefs("scooter").getAll().isEmpty(), "Refusing existing profiles; clear disposable app first");
            evidence = new File(getTargetContext().getExternalFilesDir(null), "riding-range-learning");
            require(evidence.mkdirs() || evidence.isDirectory(), "Evidence directory");
            immersivePrevious = shell("settings get secure immersive_mode_confirmations").trim();
            scalePrevious = shell("settings get global animator_duration_scale").trim();
            immersiveChanged = true;
            shell("settings put secure immersive_mode_confirmations confirmed");
            windowChanged = true;
            window(fold);
            main(() -> {
                prefs("app_settings").edit().putBoolean("auto_connect", false).putBoolean("background_connection", false)
                        .putString("theme", theme).putString("units", "mi").commit();
                profileId = new ScooterProfiles(getTargetContext()).create("Synthetic learning fixture", "000000000000", 0).id;
                OnboardingScreen.markDone(getTargetContext());
            });
            run();
            result.putString("result", "PASS");
        } catch (Throwable t) {
            result.putString("result", "FAIL");
            result.putString("failure", android.util.Log.getStackTraceString(t));
        } finally {
            if (activity != null) try { main(() -> { activity.service().setSimulation(false); activity.finish(); ScooterService.setUiVisible(false);
                getTargetContext().stopService(new Intent(getTargetContext(), ScooterService.class)); }); } catch (Throwable ignored) { }
            try { if (scaleChanged) shell(scalePrevious.isEmpty() || scalePrevious.equals("null")
                    ? "settings delete global animator_duration_scale" : "settings put global animator_duration_scale " + scalePrevious); } catch (Throwable ignored) { }
            try { if (windowChanged) { shell("wm size reset"); shell("wm density reset"); } } catch (Throwable ignored) { }
            try {
                if (immersiveChanged) shell(immersivePrevious.isEmpty() || immersivePrevious.equals("null")
                        ? "settings delete secure immersive_mode_confirmations" : "settings put secure immersive_mode_confirmations " + immersivePrevious);
            } catch (Throwable ignored) { }
            try { java.nio.file.Files.write(new File(evidence, "notes-" + label() + ".txt").toPath(), notes); } catch (Throwable ignored) { }
            result.putInt("assertions", assertions);
            result.putStringArrayList("notes", notes);
            finish("PASS".equals(result.getString("result")) ? 0 : 1, result);
        }
    }

    private void run() throws Exception {
        activity = (MainActivity) startActivitySync(new Intent(getTargetContext(), MainActivity.class).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
        await(() -> activity.service() != null && activity.getWindow().getDecorView().hasWindowFocus(), "Activity not ready");
        main(() -> require(activity.service().setSimulation(true), "Simulation on failed"));
        await(() -> activity.service().ble.ready(), "Simulation not ready");
        script("stopped");
        settle();
        openRiding();

        // Still learning: one recorded ride with power, 9 battery points counted, 1.25 km.
        learning(true, 1, 9, 1.25, 0);
        SystemClock.sleep(2500);
        require(range().equals(NAME + ", no reading"), "Still learning: the name over a dash, not the scooter's range: " + range());
        require(cue() != null && ringing(), "The ? rings while stopped, before the first tap");
        shot("1-focus-rings");

        // Halo and Trace get the same treatment.
        for (String frame : new String[]{"halo", "trace"}) {
            layout(frame);
            require(range().equals(NAME + ", no reading"), frame + ": " + range());
            require(cue() != null && ringing(), frame + ": the ? rings");
            shot(frame.equals("halo") ? "2-halo-rings" : "3-trace-rings");
        }
        layout("focus");

        // The first tap opens the sheet and stops the rings for good.
        require(!prefs("app_settings").getBoolean("riding_range_learning_seen", false), "Not seen before the first tap");
        tap();
        String said = sheetText();
        require(said.contains("Record 2 more rides, using about 13% more battery."), "The sheet counts the shortfall: " + said);
        require(said.contains("Volt learns this scooter's range at your pace"), "The sheet says why: " + said);
        require(!said.contains(" km ") && !said.contains(" mi "), "Distance isn't named when rides and battery are the gap: " + said);
        require(prefs("app_settings").getBoolean("riding_range_learning_seen", false), "The first tap is remembered");
        shot("4-sheet-first-tap");
        closeSheet();
        require(cue() != null && !ringing(), "After the first tap: the ? stays, still");
        shot("5-after-first-tap");
        tap();
        require(sheetText().contains("Record 2 more rides"), "A later tap opens it again");
        closeSheet();

        // Distance alone short: named in the rider's unit, rounded up to a tenth (0.6 km left is 0.4 mi).
        learning(true, 3, 25, 2.4, 0);
        SystemClock.sleep(1200);
        tap();
        said = sheetText();
        require(said.contains("Record rides covering about 0.4 mi more."), "Distance is the gap: " + said);
        shot("6-sheet-distance");
        closeSheet();

        // Rides past 90 days: they no longer count, and the sheet says so.
        learning(true, 0, 0, 0, 3);
        SystemClock.sleep(1200);
        tap();
        said = sheetText();
        require(said.contains("Record 3 more rides, using about 23% more battery.") && said.contains("Only rides from the last 90 days count."), "Aged out: " + said);
        shot("7-sheet-90-days");
        closeSheet();

        // No power readings: why, with no countdown (the sample scooter always reports power, so the sheet is asked for directly).
        Class<?> why = Class.forName("com.jjricks.volt.RangeLearning$Why");
        Object noPower = why.getField("NO_POWER").get(null);
        main(() -> invoke(screen(), "learningTap", new Class<?>[]{why, String.class}, noPower, NAME));
        await(() -> sheet() != null, "No-power sheet");
        said = sheetText();
        require(said.contains("doesn't report its power use") && !said.contains("Record"), "No power: why, no countdown: " + said);
        shot("8-sheet-no-power");
        closeSheet();

        // Riding: no rings and a tap does nothing, even before the first tap.
        learning(true, 1, 9, 1.25, 0);
        prefs("app_settings").edit().putBoolean("riding_range_learning_seen", false).commit();
        script("riding");
        SystemClock.sleep(7000);
        require(cue() != null && !ringing(), "Moving: the ? stays, with no rings");
        require(range().equals(NAME + ", no reading"), "Moving: still the dash, never the scooter's range: " + range());
        tap();
        SystemClock.sleep(800);
        require(sheet() == null, "Moving: a tap opens nothing");
        shot("9-moving");

        // Stopped again: the rings come back (still never tapped).
        script("stopped");
        long until = SystemClock.uptimeMillis() + 20_000;
        while (!ringing() && SystemClock.uptimeMillis() < until) SystemClock.sleep(500);
        require(ringing(), "Stopped again: the rings come back");

        // Round 1, F09: another app in front (Volt paused and stopped): the rings' animator stops at once; back in Volt,
        // still never tapped, it starts again.
        require(learningPulse() != null, "Fixture: the rings' animator runs before leaving");
        shell("am start -W -a android.settings.SETTINGS");
        await(() -> !activity.resumed(), "Volt did not leave the screen");
        SystemClock.sleep(1500);
        require(!ringing() && learningPulse() == null, "Off screen: no rings, the animator stopped");
        shell("input keyevent KEYCODE_BACK");
        await(() -> activity.resumed() && activity.getWindow().getDecorView().hasWindowFocus(), "Volt did not come back");
        until = SystemClock.uptimeMillis() + 10_000;
        while (!(ringing() && learningPulse() != null) && SystemClock.uptimeMillis() < until) SystemClock.sleep(300);
        require(ringing() && learningPulse() != null, "Back on screen, never tapped: the rings again");
        require(range().equals(NAME + ", no reading"), "Back on screen: still riding mode's dash: " + range());

        // Reduce motion: no rings while stopped.
        scaleChanged = true;
        shell("settings put global animator_duration_scale 0");
        SystemClock.sleep(2500);
        require(cue() != null && !ringing(), "Reduce motion: the ? with no rings");
        shot("10-reduce-motion");
        shell(scalePrevious.isEmpty() || scalePrevious.equals("null") ? "settings delete global animator_duration_scale" : "settings put global animator_duration_scale " + scalePrevious);
        scaleChanged = false;

        // The model is ready (an energy prior): no ? at all.
        main(() -> {
            try {
                Class<?> prior = Class.forName("com.jjricks.volt.LiveRangeEstimator$Prior");
                Method synthetic = prior.getDeclaredMethod("synthetic", double.class, double.class, Integer.class);
                synthetic.setAccessible(true);
                invoke(field(activity, "riding"), "setPrior", new Class<?>[]{prior}, synthetic.invoke(null, 18.0, 1000.0, null));
            } catch (Exception e) { throw new RuntimeException(e); }
        });
        SystemClock.sleep(1500);
        require(cue() == null, "Ready: no ?");
        shot("11-ready-no-cue");
        main(() -> activity.onBackPressed());
        await(() -> field(activity, "riding") == null, "Back did not close riding mode");
    }

    /** Swaps the session's learned answer for a still-learning one with these counts. */
    private void learning(boolean readable, int rides, int points, double km, int older) {
        main(() -> {
            try {
                Object session = field(activity, "riding");
                Class<?> prior = Class.forName("com.jjricks.volt.LiveRangeEstimator$Prior");
                invoke(session, "setPrior", new Class<?>[]{prior}, (Object) null);
                Constructor<?> make = Class.forName("com.jjricks.volt.RangeLearning$Progress").getDeclaredConstructor(boolean.class, int.class, int.class, double.class, int.class);
                make.setAccessible(true);
                Field f = session.getClass().getDeclaredField("learning");
                f.setAccessible(true);
                f.set(session, make.newInstance(readable, rides, points, km, older));
            } catch (Exception e) { throw new RuntimeException(e); }
        });
        note("learning: rides " + rides + ", points " + points + ", km " + km + ", older " + older);
    }

    private void layout(String frame) {
        require(prefs("app_settings").edit().putString("riding_layout_v1_" + profileId, "{\"v\":1,\"frame\":\"" + frame + "\"}").commit(), "layout " + frame);
        main(() -> activity.rebuild());
        settle();
        SystemClock.sleep(2500);
    }

    private Object screen() { return field(activity, "screen"); }
    private Object learningPulse() {
        AtomicReference<Object> pulse = new AtomicReference<>();
        main(() -> pulse.set(field(screen(), "learningPulse")));
        return pulse.get();
    }
    private Object cue() {
        AtomicReference<Object> found = new AtomicReference<>();
        main(() -> { List<?> cues = (List<?>) field(screen(), "cues"); found.set(cues.isEmpty() ? null : cues.get(0)); });
        return found.get();
    }
    private boolean ringing() {
        AtomicReference<Boolean> on = new AtomicReference<>(false);
        main(() -> { List<?> cues = (List<?>) field(screen(), "cues"); for (Object c : cues) on.set(on.get() || (Boolean) field(c, "ringing")); });
        return on.get();
    }
    private AlertDialog sheet() {
        AtomicReference<AlertDialog> d = new AtomicReference<>();
        main(() -> { AlertDialog s = (AlertDialog) field(screen(), "learningSheet"); d.set(s != null && s.isShowing() ? s : null); });
        return d.get();
    }
    /** Taps the range reading (the cell that carries the ?). */
    private void tap() {
        main(() -> {
            View cell = cell(activity.getWindow().getDecorView());
            require(cell != null && cell.hasOnClickListeners(), "The range reading takes a tap while it has its ?");
            cell.performClick();
        });
        SystemClock.sleep(900);
    }
    private View cell(View view) {
        CharSequence said = view.isShown() ? view.getContentDescription() : null;
        if (said != null && said.toString().startsWith(NAME + ",")) return view;
        if (view instanceof ViewGroup) for (int i = 0; i < ((ViewGroup) view).getChildCount(); i++) {
            View inner = cell(((ViewGroup) view).getChildAt(i));
            if (inner != null) return inner;
        }
        return null;
    }
    private String sheetText() {
        await(() -> sheet() != null, "The sheet did not open");
        SystemClock.sleep(700);
        AtomicReference<String> text = new AtomicReference<>();
        main(() -> { StringBuilder out = new StringBuilder(); collect(sheet().getWindow().getDecorView(), out); text.set(out.toString()); });
        note("sheet: " + text.get());
        return text.get();
    }
    private static void collect(View view, StringBuilder out) {
        if (view instanceof TextView && view.isShown()) out.append(((TextView) view).getText()).append('\n');
        if (view instanceof ViewGroup) for (int i = 0; i < ((ViewGroup) view).getChildCount(); i++) collect(((ViewGroup) view).getChildAt(i), out);
    }
    private void closeSheet() {
        main(() -> invoke(screen(), "dismissLearning", new Class<?>[0]));
        SystemClock.sleep(900);
        require(sheet() == null, "The sheet closed");
    }

    private String range() {
        AtomicReference<String> found = new AtomicReference<>();
        main(() -> { View cell = cell(activity.getWindow().getDecorView()); found.set(cell == null ? null : cell.getContentDescription().toString()); });
        require(found.get() != null, "No " + NAME + " spot on screen");
        return found.get();
    }
    private void openRiding() {
        main(() -> activity.openRiding());
        await(() -> field(activity, "riding") != null, "Riding mode did not open");
        settle();
        SystemClock.sleep(1200);
    }
    private void script(String id) { main(() -> activity.service().ble.setSimulationScript(id)); }
    private void window(boolean unfolded) throws Exception {
        shell("wm density 420");
        shell("wm size " + WINDOWS[unfolded ? 1 : 0]);
        SystemClock.sleep(1500);
    }
    private String label() { return (fold ? "fold" : "phone") + "-" + theme; }

    /** No wait for idle: the rings keep the main thread busy by design. */
    private void shot(String name) throws Exception {
        SystemClock.sleep(400);
        Bitmap bitmap = getUiAutomation().takeScreenshot();
        require(bitmap != null, "Screenshot failed");
        File image = new File(evidence, label() + "-" + name + ".png");
        try (FileOutputStream out = new FileOutputStream(image)) { bitmap.compress(Bitmap.CompressFormat.PNG, 100, out); }
        finally { bitmap.recycle(); }
        TextCensus.write(runner(), image);
    }
    private String shell(String command) throws Exception {
        StringBuilder out = new StringBuilder();
        try (java.io.BufferedReader r = new java.io.BufferedReader(new java.io.InputStreamReader(
                new android.os.ParcelFileDescriptor.AutoCloseInputStream(getUiAutomation().executeShellCommand(command))))) {
            for (String line; (line = r.readLine()) != null; ) out.append(line).append('\n');
        }
        return out.toString();
    }

    private void note(String text) { notes.add(text); }
    private void require(boolean pass, String message) { assertions++; if (!pass) throw new AssertionError(message); }
    private SharedPreferences prefs(String name) { return getTargetContext().getSharedPreferences(name, Context.MODE_PRIVATE); }
    /** Runs on the main thread; already there (a helper inside another main block), it runs at once. */
    private void main(Runnable action) {
        if (android.os.Looper.myLooper() == android.os.Looper.getMainLooper()) { action.run(); return; }
        AtomicReference<Throwable> error = new AtomicReference<>();
        runOnMainSync(() -> { try { action.run(); } catch (Throwable e) { error.set(e); } });
        if (error.get() != null) throw new RuntimeException(error.get());
    }
    private void await(BooleanSupplier condition, String message) {
        long until = SystemClock.uptimeMillis() + 10_000;
        while (SystemClock.uptimeMillis() < until) {
            AtomicReference<Boolean> ready = new AtomicReference<>(false);
            main(() -> ready.set(condition.getAsBoolean()));
            if (ready.get()) return;
            SystemClock.sleep(100);
        }
        throw new AssertionError(message);
    }
    /** Lets the screen draw; never waits for idle, which the rings never reach. */
    private void settle() { SystemClock.sleep(900); }
    private static Object field(Object target, String name) {
        try {
            for (Class<?> c = target.getClass(); c != null; c = c.getSuperclass()) {
                try { Field f = c.getDeclaredField(name); f.setAccessible(true); return f.get(target); } catch (NoSuchFieldException next) { }
            }
            throw new NoSuchFieldException(name);
        } catch (Exception e) { throw new RuntimeException(e); }
    }
    private static Object invoke(Object target, String name, Class<?>[] types, Object... args) {
        try { Method m = target.getClass().getDeclaredMethod(name, types); m.setAccessible(true); return m.invoke(target, args); }
        catch (Exception e) { throw new RuntimeException(e); }
    }
}
