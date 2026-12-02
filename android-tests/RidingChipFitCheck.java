package com.jjricks.volt.tests;

import com.jjricks.volt.MainActivity;
import com.jjricks.volt.OnboardingScreen;
import com.jjricks.volt.ScooterProfiles;
import com.jjricks.volt.ScooterService;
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
import java.io.File;
import java.io.FileOutputStream;
import java.lang.reflect.Field;
import java.lang.reflect.Method;
import java.util.ArrayList;
import java.util.List;
import java.util.Locale;
import java.util.function.BooleanSupplier;

/**
 * Riding mode's chips with a value kept past their widest (2.0.7, councils on #500): the voltage chip held at 12,345.6 V,
 * past its widest sample, so it widens once.
 *
 * <ul>
 *   <li>-e chips focus: Focus's rows (voltage, then the clock) measured at every width from roomy to tiny. Every chip shown
 *       draws its value and name whole inside its pill: a widened chip wider than its row takes a tighter rung (or its
 *       compact form) instead of being clamped to the row and cut at its edge (RidingChipRows.narrowed). The sweep must
 *       reach such a width.</li>
 *   <li>-e chips trace: Trace's column (voltage, then the odometer) at every width from roomy to narrow. Where the odometer
 *       follows its value (its widest is too wide for the column), its value grows from 9.9 to 99,999.9 at the same
 *       width: the widened voltage pill never gets narrower when that moves the column to a tighter rung
 *       (RidingChipFit.Hold). The sweep must reach such a width.</li>
 * </ul>
 *
 * Simulator only, on a disposable app; takes a screenshot of each riding mode at the window's size. Run by
 * RidingChipRowValidation with -e chips focus or trace (the test APK's manifest is at the most instrumentations a
 * manifest may list).
 */
final class RidingChipFitCheck {
    private final ValidationPart run;
    private String immersiveBefore;
    private MainActivity activity;
    private String profileId, part;
    private File evidence;
    private final ArrayList<String> notes = new ArrayList<>();
    private int assertions;

    private static final String FOCUS = "{\"v\":1,\"frame\":\"focus\",\"frames\":{\"focus\":{\"spots\":{\"chip_1\":\"voltage\",\"chip_2\":\"clock\"}}}}";
    private static final String TRACE = "{\"v\":1,\"frame\":\"trace\",\"frames\":{\"trace\":{\"spots\":{\"chip_1\":\"voltage\",\"chip_2\":\"odometer\"}}}}";

    RidingChipFitCheck(ValidationPart run, String part) { this.run = run; this.part = part; }

    /** Runs -e chips focus or trace into result (result, error, assertions, notes); the caller finishes. */
    void run(Bundle result) {
        try {
            String hw = Build.HARDWARE.toLowerCase(Locale.ROOT);
            require(hw.contains("ranchu") || hw.contains("goldfish"), "emulator only");
            require("focus".equals(part) || "trace".equals(part), "Unknown -e chips " + part + " (focus or trace)");
            // A disposable app only: this run seeds a profile and settings it doesn't put back.
            for (String store : new String[]{"app_settings", "profiles", "scooter"})
                require(run.getTargetContext().getSharedPreferences(store, Context.MODE_PRIVATE).getAll().isEmpty(), "Refusing existing " + store + " preferences; clear the disposable app first");
            require(run.getTargetContext().databaseList().length == 0, "Refusing existing databases");
            String[] files = run.getTargetContext().getFilesDir().list();
            require(files == null || files.length == 0, "Refusing existing files");
            // Riding mode is immersive: Android's one-time "Viewing full screen" note would sit over the pictures. Read once
            // the run is admitted, put back in finally (as RidingChipChoicesValidation does).
            immersiveBefore = shell("settings get secure immersive_mode_confirmations").trim();
            shell("settings put secure immersive_mode_confirmations confirmed");
            evidence = new File(run.getTargetContext().getExternalFilesDir(null), "riding-chip-fit");
            require(evidence.isDirectory() || evidence.mkdirs(), "evidence folder");
            require(prefs().edit().putBoolean("auto_connect", false).putBoolean("background_connection", false).putBoolean("developer_options", true)
                    .putString("units", "mi").commit(), "settings");
            main(() -> {
                OnboardingScreen.markDone(run.getTargetContext());
                ScooterProfiles profiles = new ScooterProfiles(run.getTargetContext());
                ScooterProfiles.Profile p = profiles.create("Synthetic chip scooter", "0F1E2D3C4B5A", 0);
                p.mac = "C0:FF:EE:00:00:09"; p.lastConnected = System.currentTimeMillis() - 60000; profiles.update(p);
                profileId = p.id;
            });
            require(prefs().edit().putString("riding_layout_v1_" + profileId, "focus".equals(part) ? FOCUS : TRACE).commit(), "layout");
            activity = (MainActivity) run.startActivitySync(new Intent(run.getTargetContext(), MainActivity.class).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
            await(() -> activity.service() != null && activity.getWindow().getDecorView().getWidth() > 0, "launch"); settle();
            main(() -> require(activity.service().setSimulation(true), "simulation")); settle();
            await(() -> activity.service().ble.ready(), "simulation ready");
            // 12,345.6 V: wider than every voltage sample, so the chip keeps it and widens once.
            main(() -> hold(field(activity.service().ble, "simulation"), "voltage_v", "12345.6 V", 12345.6));
            main(() -> activity.openRiding()); settle();
            await(() -> "RidingScreen".equals(field(activity, "screen").getClass().getSimpleName()), "riding did not open");
            await(() -> { Object[] t = new Object[1]; main(() -> { activity.service().ble.tickSimulation(); activity.redraw(); t[0] = text(chip("voltage")); }); return String.valueOf(t[0]).replace(",", "").startsWith("12345.6"); },
                    "the voltage chip shows the held 12,345.6 V");
            settle(); SystemClock.sleep(600); settle();
            shot(part);
            if ("focus".equals(part)) {
                main(this::focus);
                // The window's own layout again (the sweep measured the rows at other widths), with 12,345.6 V on show.
                main(() -> ((View) chip("voltage").getParent()).requestLayout());
                settle();
                boolean[] kept = new boolean[1];
                main(() -> kept[0] = chip("voltage").getVisibility() == View.VISIBLE);
                shot(part + "-kept");
                // #667 review, F03: the value drops back to an ordinary one (as a ±20 ft fix follows a ±1000 ft one). The chip
                // keeps the value it kept, but where it stepped aside it must show again wherever the value now fits: in
                // the window, by itself (no layout asked for here: the new value fits it again, Chip.overRow), and in the
                // sweep at every width.
                main(() -> hold(field(activity.service().ble, "simulation"), "voltage_v", "52.1 V", 52.1));
                await(() -> { Object[] t = new Object[1]; main(() -> { activity.service().ble.tickSimulation(); activity.redraw(); t[0] = text(chip("voltage")); }); return String.valueOf(t[0]).startsWith("52.1"); },
                        "the voltage chip shows the held 52.1 V");
                settle(); SystemClock.sleep(600); settle();
                int[] back = new int[2];
                main(() -> {
                    View voltage = chip("voltage");
                    back[0] = voltage.getVisibility() == View.VISIBLE ? 1 : 0;
                    back[1] = ((View) voltage.getParent()).getWidth();
                    if (back[0] == 1) requireWhole(voltage, "Focus in the window with 52.1 V");
                });
                shot(part + "-back");
                require(back[0] == 1, "Focus in the window (" + back[1] + " px of row): the widened voltage chip " + (kept[0] ? "showed" : "stepped aside")
                        + " with 12,345.6 V and is hidden with 52.1 V");
                note("Focus in the window (" + back[1] + " px of row): the widened voltage chip " + (kept[0] ? "showed with 12,345.6 V and still shows"
                        : "stepped aside with 12,345.6 V and came back by itself") + " with 52.1 V (pictures " + part + "-kept, " + part + "-back)");
                main(this::focusBack);
            } else main(this::trace);
            main(() -> ((View) chip("voltage").getParent()).requestLayout());
            settle();
            result.putString("result", "PASS");
        } catch (Throwable error) {
            result.putString("result", "FAIL"); result.putString("error", android.util.Log.getStackTraceString(error));
            try { shot(part + "-failure"); } catch (Throwable ignored) { }
        } finally {
            if (immersiveBefore != null) try {
                shell(immersiveBefore.isEmpty() || immersiveBefore.equals("null") ? "settings delete secure immersive_mode_confirmations"
                        : "settings put secure immersive_mode_confirmations " + immersiveBefore);
            } catch (Throwable ignored) { }
            if (activity != null) try { main(() -> { invoke(activity, "closeRiding"); activity.service().setSimulation(false); activity.finish(); ScooterService.setUiVisible(false); run.getTargetContext().stopService(new Intent(run.getTargetContext(), ScooterService.class)); }); } catch (Throwable ignored) { }
            result.putInt("assertions", assertions);
            result.putStringArrayList("notes", notes);
        }
    }

    /** Focus: every chip shown is whole inside its pill at every width; a widened chip wider than its row is narrowed. */
    private void focus() {
        View voltage = chip("voltage");
        ViewGroup rows = (ViewGroup) voltage.getParent();
        require("ChipRows".equals(rows.getClass().getSimpleName()), "Focus's chips are in its rows, not " + rows.getClass().getSimpleName());
        float density = activity.getResources().getDisplayMetrics().density;
        int tall = View.MeasureSpec.makeMeasureSpec(Math.round(400 * density), View.MeasureSpec.AT_MOST);
        int narrowed = 0, stepped = 0, widths = 0;
        steppedAt.clear(); shownWidth.clear();
        for (int width = Math.round(420 * density); width >= Math.round(60 * density); width--) {
            rows.measure(View.MeasureSpec.makeMeasureSpec(width, View.MeasureSpec.EXACTLY), tall);
            rows.layout(0, 0, rows.getMeasuredWidth(), rows.getMeasuredHeight());
            int splitRung = (Integer) field(field(rows, "split"), "rung");
            for (int i = 0; i < rows.getChildCount(); i++) {
                View chip = rows.getChildAt(i);
                if (chip.getVisibility() != View.VISIBLE) continue;
                requireWhole(chip, "Focus at " + width + " px");
                require(chip.getMeasuredWidth() <= width, "Focus at " + width + " px: a chip of " + chip.getMeasuredWidth() + " px is wider than its row");
                if (chip == voltage && (Integer) field(chip, "rung") > splitRung) narrowed++;
            }
            if (voltage.getVisibility() == View.VISIBLE) shownWidth.put(width, voltage.getMeasuredWidth());
            if (voltage.getVisibility() != View.VISIBLE && (Integer) field(field(rows, "split"), "rows") > 0) {
                int[] row = (int[]) field(field(rows, "split"), "row");
                if (row[0] >= 0) { stepped++; steppedAt.add(width); }
            }
            widths++;
        }
        require(narrowed > 0, "the sweep never reached a width where the widened voltage chip is wider than its row (" + widths + " widths)");
        note("Focus: " + widths + " widths, every chip shown whole; the widened voltage chip took a tighter rung than its rows' at " + narrowed
                + " and, too wide for its row in every form, stepped aside at " + stepped);
    }

    /** Focus's widths where the widened voltage chip stepped aside, and its width at each width where it showed. */
    private final List<Integer> steppedAt = new ArrayList<>();
    private final java.util.Map<Integer, Integer> shownWidth = new java.util.HashMap<>();

    /**
     * Focus again with an ordinary value on show (#667 review, F03): the chip still holds the 12,345.6 V it kept, so it is
     * never narrower than it was, but at a width where that made it step aside it shows again, whole and no wider than
     * its row, wherever the value now on show fits. It used to stay hidden for the rest of riding mode (a GPS chip after
     * one ±1000 ft fix in a ~117-132 dp row).
     */
    private void focusBack() {
        View voltage = chip("voltage");
        ViewGroup rows = (ViewGroup) voltage.getParent();
        float density = activity.getResources().getDisplayMetrics().density;
        int tall = View.MeasureSpec.makeMeasureSpec(Math.round(400 * density), View.MeasureSpec.AT_MOST);
        require(!steppedAt.isEmpty(), "the sweep never reached a width where the widened voltage chip stepped aside");
        int back = 0, still = 0;
        for (int width = Math.round(420 * density); width >= Math.round(60 * density); width--) {
            rows.measure(View.MeasureSpec.makeMeasureSpec(width, View.MeasureSpec.EXACTLY), tall);
            rows.layout(0, 0, rows.getMeasuredWidth(), rows.getMeasuredHeight());
            for (int i = 0; i < rows.getChildCount(); i++) {
                View chip = rows.getChildAt(i);
                if (chip.getVisibility() != View.VISIBLE) continue;
                requireWhole(chip, "Focus at " + width + " px with 52.1 V");
                require(chip.getMeasuredWidth() <= width, "Focus at " + width + " px with 52.1 V: a chip of " + chip.getMeasuredWidth() + " px is wider than its row");
            }
            Integer before = shownWidth.get(width);
            boolean shown = voltage.getVisibility() == View.VISIBLE;
            if (before != null) require(shown && voltage.getMeasuredWidth() >= before, "Focus at " + width + " px: the widened voltage chip, " + before
                    + " px with 12,345.6 V, is " + (shown ? voltage.getMeasuredWidth() + " px" : "hidden") + " with 52.1 V: it narrowed");
            if (steppedAt.contains(width)) {
                if (shown) {
                    back++;
                    // Held at its row's width (what it kept is wider still), so it can't shrink while it shows.
                    require(voltage.getMeasuredWidth() == width, "Focus at " + width + " px: back at " + voltage.getMeasuredWidth() + " px, not its row's width");
                } else still++;
            }
        }
        require(back > 0, "at none of the " + steppedAt.size() + " widths where the widened voltage chip stepped aside does it come back once 52.1 V fits");
        note("Focus with 52.1 V after 12,345.6 V: the chip stepped aside at " + steppedAt.size() + " widths; back, whole, at " + back
                + " (still aside where even 52.1 V doesn't fit: " + still + "); never narrower where it showed");
    }

    /** Trace: where the odometer follows its value, its growing value never narrows the widened voltage pill. */
    private void trace() {
        View voltage = chip("voltage"), odometer = chip("odometer");
        ViewGroup column = (ViewGroup) voltage.getParent();
        require("ChipColumn".equals(column.getClass().getSimpleName()) && odometer.getParent() == column, "Trace's chips are in its column");
        float density = activity.getResources().getDisplayMetrics().density;
        int free = View.MeasureSpec.makeMeasureSpec(0, View.MeasureSpec.UNSPECIFIED);
        String was = (String) field(odometer, "full");
        float share = columnShare();
        int tightened = 0, followed = 0, widths = 0;
        try {
            for (int width = Math.round(520 * density); width >= Math.round(160 * density); width--) {
                int spec = View.MeasureSpec.makeMeasureSpec(width, View.MeasureSpec.AT_MOST), base = (int) (width * share);
                widths++;
                // The odometer from a short value to longer ones at the same width, as it counts up on a ride.
                for (String grown : new String[]{"999.9 mi", "1,000.0 mi", "9,999.9 mi", "10,000.0 mi", "99,999.9 mi"}) {
                    setField(odometer, "full", "9.9 mi");
                    column.measure(spec, free);
                    boolean shortShown = voltage.getVisibility() == View.VISIBLE;
                    int before = voltage.getMeasuredWidth(), rungBefore = (Integer) field(voltage, "rung");
                    boolean follows = (Boolean) field(odometer, "followsValue") && !(Boolean) field(voltage, "followsValue");
                    setField(odometer, "full", grown);
                    column.measure(spec, free);
                    int after = voltage.getMeasuredWidth(), rungAfter = (Integer) field(voltage, "rung");
                    // Only a pill widened past the column's own room keeps its width; any other takes the column's rung.
                    if (!follows || !shortShown || voltage.getVisibility() != View.VISIBLE || before <= base) continue;
                    followed++;
                    if (rungAfter > rungBefore) tightened++;
                    require(after >= before, "Trace at " + width + " px: the odometer going to " + grown + " moved the column from rung " + rungBefore + " to "
                            + rungAfter + " and narrowed the widened voltage pill from " + before + " to " + after + " px");
                    requireWhole(voltage, "Trace at " + width + " px");
                }
            }
        } finally {
            setField(odometer, "full", was);
        }
        require(tightened > 0, "the sweep never reached a width where the odometer's value moves the column to a tighter rung under a widened voltage pill ("
                + followed + " cases with the odometer following its value beside it, over " + widths + " widths)");
        note("Trace: " + widths + " widths; " + followed + " cases with the odometer following its value beside the widened pill, the column moved tighter in " + tightened
                + ", and the widened voltage pill kept its width at each");
    }

    /** A chip's value and name (where shown) whole: measured at least as wide as their text. */
    private void requireWhole(View chip, String where) {
        for (String part : new String[]{"text", "name"}) {
            TextView view = (TextView) field(chip, part);
            if (view.getVisibility() != View.VISIBLE) continue;
            float needed = view.getPaint().measureText(view.getText().toString());
            require(view.getMeasuredWidth() >= Math.floor(needed), where + ": '" + view.getText() + "' measured " + view.getMeasuredWidth() + " px for " + needed);
        }
    }

    private View chip(String content) {
        for (Object c : (List<?>) field(field(activity, "screen"), "chips"))
            if (content.equals(field(c, "content"))) return (View) c;
        throw new AssertionError("no " + content + " chip");
    }

    /** RidingScreen.CHIP_COLUMN_SHARE: Trace's column's own room, a share of its row. */
    private static float columnShare() {
        try { Field f = Class.forName("com.jjricks.volt.RidingScreen").getDeclaredField("CHIP_COLUMN_SHARE"); f.setAccessible(true); return f.getFloat(null); }
        catch (ReflectiveOperationException e) { throw new IllegalStateException(e); }
    }

    private static String text(View chip) { return ((TextView) field(chip, "text")).getText().toString(); }

    private void shot(String name) throws Exception {
        run.waitForIdleSync();
        Bitmap bitmap = run.getUiAutomation().takeScreenshot();
        require(bitmap != null, "screenshot");
        File image = new File(evidence, name + ".png");
        try (FileOutputStream out = new FileOutputStream(image)) { bitmap.compress(Bitmap.CompressFormat.PNG, 100, out); }
        TextCensus.write(run.runner(), image);
    }

    private String shell(String command) throws Exception {
        StringBuilder out = new StringBuilder();
        try (java.io.BufferedReader reader = new java.io.BufferedReader(new java.io.InputStreamReader(
                new android.os.ParcelFileDescriptor.AutoCloseInputStream(run.getUiAutomation().executeShellCommand(command))))) {
            for (String line; (line = reader.readLine()) != null; ) out.append(line).append('\n');
        }
        return out.toString();
    }

    private void note(String text) { notes.add(text); android.util.Log.i("RidingChipFit", text); }
    private void require(boolean ok, String message) { assertions++; if (!ok) throw new AssertionError(message); }
    private SharedPreferences prefs() { return run.getTargetContext().getSharedPreferences("app_settings", Context.MODE_PRIVATE); }
    private void settle() { run.waitForIdleSync(); SystemClock.sleep(300); run.waitForIdleSync(); }
    /** Runs on the main thread and fails this run, rather than crashing the process, on anything thrown. */
    private void main(Runnable task) {
        Throwable[] thrown = new Throwable[1];
        run.runOnMainSync(() -> { try { task.run(); } catch (Throwable t) { thrown[0] = t; } });
        if (thrown[0] != null) throw new AssertionError(thrown[0].toString(), thrown[0]);
    }
    private void await(BooleanSupplier c, String m) { long end = SystemClock.uptimeMillis() + 10000; while (!c.getAsBoolean() && SystemClock.uptimeMillis() < end) SystemClock.sleep(40); require(c.getAsBoolean(), m); }
    private static Field find(Object target, String name) {
        Class<?> t = target.getClass();
        while (t != null) { try { Field f = t.getDeclaredField(name); f.setAccessible(true); return f; } catch (NoSuchFieldException e) { t = t.getSuperclass(); } }
        throw new IllegalStateException(name);
    }
    private static Object field(Object target, String name) { try { return find(target, name).get(target); } catch (IllegalAccessException e) { throw new IllegalStateException(e); } }
    private static void setField(Object target, String name, Object value) { try { find(target, name).set(target, value); } catch (IllegalAccessException e) { throw new IllegalStateException(e); } }
    /** ScooterSimulation.hold (package-private): a reading that wins over the scene's on every tick. */
    private static void hold(Object simulation, String key, String text, double value) {
        try { Method m = simulation.getClass().getDeclaredMethod("hold", String.class, String.class, double.class); m.setAccessible(true); m.invoke(simulation, key, text, value); }
        catch (ReflectiveOperationException e) { throw new IllegalStateException(e); }
    }
    private static void invoke(Object target, String name) { try { Method m = target.getClass().getDeclaredMethod(name); m.setAccessible(true); m.invoke(target); } catch (ReflectiveOperationException e) { throw new IllegalStateException(e); } }
}
