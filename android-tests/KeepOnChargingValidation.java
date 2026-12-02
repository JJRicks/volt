package com.jjricks.volt;

import android.Manifest;
import android.app.Dialog;
import com.jjricks.volt.tests.HubTestPages;
import com.jjricks.volt.tests.ValidationInstrumentation;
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
import android.view.MotionEvent;
import android.view.View;
import android.view.ViewGroup;
import android.widget.Switch;
import android.widget.TextView;
import java.io.File;
import java.io.FileOutputStream;
import java.lang.reflect.Field;
import java.lang.reflect.Method;
import java.util.*;
import java.util.concurrent.atomic.AtomicReference;
import java.util.function.BooleanSupplier;

/**
 * Disposable empty emulator, radio off. Keep the scooter on while charging (KeepOnCharging) on the developer
 * simulator's UT5 MAX, whose lock duration is a confirmed control:
 * <ul>
 *   <li>Battery &amp; charging shows the switch row, named, with its one-line summary, off to start; a tap turns it on
 *   (saved) and off;</li>
 *   <li>a locked charge with 6 h raises the simulated scooter's lock duration to 24 h, and Home's charging view shows
 *   "Lock duration 24 h while charging · back to 6 h after" (or its short rung), whole, never a broken word; a charger
 *   pause of 20 s below the target keeps 24 h; the charge complete (not charging at 100%), 6 h is back at
 *   once and the line goes;</li>
 *   <li>the rider's own change in Volt mid-charge wins: no restore at the end;</li>
 *   <li>the switch turned off mid-charge restores at once;</li>
 *   <li>an unlocked scooter, or one already at 24 h, gets nothing;</li>
 *   <li>a raise the scooter never confirms (SimulatedConfirmation.NEVER) saves nothing and shows nothing;</li>
 *   <li>the one-time suggestion: a locked charge that outlasts the lock duration with the switch off shows "Keep the
 *   scooter on" under the time; its sheet's Turn on switches it on and it acts on this charge; never again after.</li>
 * </ul>
 * Arguments: home=widgets|clean, theme, text_scale, size_label. Mode look (-e mode look): the row, the line and the
 * suggestion with its sheet at rest, for renders. An app without the feature (a sweep's base app) gets a screenshot of its
 * Battery page and passes.
 */
public final class KeepOnChargingValidation extends ValidationInstrumentation {
    private static final String FEATURE = "lock_expiry", SWITCH_KEY = "keep_on_charging", TIP_KEY = "keep_on_tip";
    private static final String ROW = "keep_on_charging_row", SWITCH = "keep_on_charging_switch", LINE = "home_keep_on_line",
            SHEET = "keep_on_tip_sheet", TURN_ON = "keep_on_tip_turn_on";
    private MainActivity activity;
    private ScooterService service;
    private Bundle args;
    private boolean admitted, clean;
    private String label = "";
    private int assertions;
    private final ArrayList<String> checks = new ArrayList<>(), screenshots = new ArrayList<>();

    @Override public void onCreate(Bundle arguments) { args = arguments == null ? new Bundle() : arguments; start(); }
    @Override public void onStart() {
        Bundle result = new Bundle();
        String mode = args.getString("mode", "all");
        try {
            admit(); admitted = true;
            clean = "clean".equals(args.getString("home", "widgets"));
            String theme = args.getString("theme", "dark"), text = args.getString("text_scale", "1");
            label = (clean ? "clean" : "widgets") + "-" + args.getString("size_label", getTargetContext().getResources().getConfiguration().screenWidthDp + "")
                    + "-" + theme + ("1".equals(text) ? "" : "-x" + text);
            seed(theme, text);
            main(() -> {
                ScooterProfiles profiles = new ScooterProfiles(getTargetContext());
                ScooterProfiles.Profile p = profiles.create("Synthetic UT5 MAX", "000000000000", 0); p.serial = "X2538-SYNTHETIC"; profiles.update(p);
                profiles.select(p.id); OnboardingScreen.markDone(getTargetContext());
            });
            launch();
            if (!built()) {
                battery(); shot("battery-" + label);
                checks.add("An app without Keep the scooter on while charging: its Battery page as it is");
            } else if (mode.equals("look")) look();
            else {
                row();
                raiseAndRestore();
                riderWins();
                switchOff();
                nothingForUnlockedOr24();
                unconfirmed();
                suggestion();
            }
            assertNoRadio();
            result.putString("result", "PASS");
        } catch (Throwable failure) {
            result.putString("result", "FAIL"); result.putString("error", String.valueOf(failure));
            StringBuilder trace = new StringBuilder(); for (StackTraceElement e : failure.getStackTrace()) { if (trace.length() > 1500) break; trace.append(e).append(" | "); }
            result.putString("trace", trace.toString());
            if (activity != null) try { screenshot("failure"); } catch (Throwable ignored) {}
        } finally {
            try { setConfirmDelay(0); } catch (Throwable ignored) {}
            result.putInt("assertions", assertions); result.putStringArrayList("checks", checks); result.putStringArrayList("screenshots", screenshots);
            result.putBoolean("physical_device_tested", false); result.putInt("scooter_mutations", 0);
            if (admitted && activity != null) try { main(() -> { if (service != null) service.setSimulation(false); activity.finish(); ScooterService.setUiVisible(false);
                getTargetContext().stopService(new Intent(getTargetContext(), ScooterService.class)); }); } catch (Throwable ignored) {}
            finish("PASS".equals(result.getString("result")) ? 0 : 1, result);
        }
    }

    // ---- Cases ------------------------------------------------------------------------------------------------

    /** Battery & charging: the row, named, its summary under it, the switch off to start; a tap turns it on and off. */
    private void row() throws Exception {
        charging(false);
        battery();
        View line = rowLine();
        main(() -> {
            String words = texts(line);
            require(words.contains("Keep the scooter on while charging"), "The row's name: " + words);
            require(words.contains("Sets lock duration to 24 h while it charges locked, then puts yours back"), "The row's summary: " + words);
            Switch toggle = (Switch) line.findViewWithTag(SWITCH);
            require(toggle != null && !toggle.isChecked(), "The switch is off to start");
            require(!settings().getBoolean(SWITCH_KEY, false), "Nothing stored to start");
            require(line.getHeight() >= dp(48) - 1, "The row is under 48 dp to touch");
            textProblems(line);
        });
        reveal(line);
        shot("row-off-" + label);
        tap(line);
        await(() -> settings().getBoolean(SWITCH_KEY, false), "A tap did not turn the switch on");
        main(() -> require(((Switch) line.findViewWithTag(SWITCH)).isChecked(), "The switch doesn't show on"));
        shot("row-on-" + label);
        tap(line);
        await(() -> !settings().getBoolean(SWITCH_KEY, true), "A second tap did not turn it off");
        checks.add("Battery & charging: 'Keep the scooter on while charging' with its summary, off to start; a tap turns it on (saved), another off");
        main(() -> HubTestPages.open(activity, HubPages.HOME)); settle();
    }

    /**
     * Happy path: a locked charge with 6 h is raised to 24 h, the line shows; a short charger pause keeps it; the charge
     * complete, 6 h is back at once and the line goes.
     */
    private void raiseAndRestore() throws Exception {
        fresh(1, true, true);
        charging(true);
        awaitValue(3, "The lock duration was not raised to 24 h for a locked charge");
        home();
        redrawUntil(this::lineShown, "The charging view's line did not show");
        lineWords("6");
        shot("line-" + label);
        checks.add("A locked charge with 6 h: raised to 24 h, and the line says so with the rider's 6 h (rung " + lineRung() + ")");
        // A charger pause below the target (longer than 2.0.7's first 15 s rule) is not the charge's end.
        charging(false);
        hold(20000);
        main(() -> require(Integer.valueOf(3).equals(service.ble.featureValue(FEATURE)) && Integer.valueOf(6).equals(service.keepOnBackToHours()),
                "A 20 s charger pause below the target put the rider's value back: " + service.ble.featureValue(FEATURE)));
        charging(true);
        redrawUntil(this::lineShown, "The line didn't come back after a 20 s charger pause");
        checks.add("A 20 s charger pause below the target: still 24 h and pending, the line back with the charge");
        long started = SystemClock.uptimeMillis();
        complete();
        awaitValue(1, 15000, "The charge complete: the rider's 6 h was not put back");
        long took = SystemClock.uptimeMillis() - started;
        main(() -> require(service.keepOnBackToHours() == null, "The pending restore stayed after the restore"));
        checks.add("The charge complete (not charging at 100%): 6 h is back in " + took + " ms, and nothing is pending");
    }

    /** The rider's change in Volt mid-charge wins: no restore at the end. */
    private void riderWins() throws Exception {
        fresh(1, true, true);
        charging(true);
        awaitValue(3, "Not raised");
        main(() -> require(service.ble.set(FEATURE, 2), "The rider's own change was refused"));
        awaitValue(2, "The rider's 12 h did not take");
        main(() -> require(service.keepOnBackToHours() == null, "The pending restore stayed after the rider's change"));
        hold(5000);
        main(() -> require(Integer.valueOf(2).equals(service.ble.featureValue(FEATURE)), "Raised again after the rider's change"));
        charging(false);
        hold(20000);
        main(() -> require(Integer.valueOf(2).equals(service.ble.featureValue(FEATURE)), "The rider's 12 h was overwritten at the end"));
        checks.add("The rider sets 12 h in Volt mid-charge: no second raise, and no restore after unplugging");
    }

    /** The switch turned off mid-charge: restored at once. */
    private void switchOff() throws Exception {
        fresh(2, true, true);
        charging(true);
        awaitValue(3, "Not raised");
        main(() -> service.setKeepOnEnabled(false));
        awaitValue(2, "Turned off mid-charge: the rider's 12 h was not put back");
        main(() -> service.setKeepOnEnabled(true));
        hold(5000);
        main(() -> require(Integer.valueOf(2).equals(service.ble.featureValue(FEATURE)), "Turned on again in the same charge: raised a second time"));
        checks.add("Switched off mid-charge: 12 h back at once; on again in the same charge: no second raise");
        charging(false);
        hold(16000);
    }

    /** An unlocked scooter, or one already at 24 h: nothing happens and no line shows. */
    private void nothingForUnlockedOr24() throws Exception {
        fresh(1, false, true);
        charging(true);
        hold(6000);
        main(() -> {
            require(Integer.valueOf(1).equals(service.ble.featureValue(FEATURE)), "An unlocked scooter was raised");
            require(service.keepOnBackToHours() == null, "A note for an unlocked scooter");
        });
        charging(false);
        fresh(3, true, true);
        charging(true);
        hold(6000);
        main(() -> require(Integer.valueOf(3).equals(service.ble.featureValue(FEATURE)) && service.keepOnBackToHours() == null, "24 h already: something happened"));
        charging(false);
        checks.add("Unlocked at plug-in, or already 24 h: nothing written, no line");
    }

    /** A raise the scooter never confirms: nothing saved, nothing shown, the old value kept. */
    private void unconfirmed() throws Exception {
        setConfirmDelay(SimulatedConfirmation.NEVER);
        try {
            fresh(1, true, true);
            charging(true);
            hold(SimulatedConfirmation.TIMEOUT_MS + 3000);
            main(() -> {
                require(Integer.valueOf(1).equals(service.ble.featureValue(FEATURE)), "The unconfirmed raise changed the value");
                require(service.keepOnBackToHours() == null, "An unconfirmed raise is shown as pending");
            });
        } finally { setConfirmDelay(0); }
        hold(4000);
        main(() -> require(Integer.valueOf(1).equals(service.ble.featureValue(FEATURE)), "Tried again in the same charge"));
        charging(false);
        checks.add("A raise that's never confirmed: nothing saved, nothing shown, no second try this charge");
    }

    /** The one-time suggestion: shown on a locked charge that outlasts the lock duration; Turn on acts on this charge; never again. */
    private void suggestion() throws Exception {
        fresh(1, true, false);
        lowBattery();
        charging(true);
        home();
        redrawUntil(this::tipShown, "The suggestion did not show (time left " + minutesLeft() + " min)");
        main(() -> {
            TextView pill = pill();
            require("Keep the scooter on".equals(String.valueOf(pill.getContentDescription())), "The suggestion's name: " + pill.getContentDescription());
            String shown = pill.getText().toString();
            int rung = (Integer) field(slot(), "rung");
            require(rung == 0 ? shown.equals("Keep the scooter on") : rung == 1 ? shown.equals("Keep it on") : shown.isEmpty(), "Rung " + rung + " shows '" + shown + "'");
            require(pill.getHeight() >= dp(48) - 1, "The suggestion is under 48 dp to touch");
        });
        await(() -> "shown".equals(settings().getString(TIP_KEY, null)), "Shown, but not remembered as shown");
        shot("tip-" + label);
        tapPill();
        View sheet = awaitSheet();
        main(() -> {
            String words = texts(sheet);
            for (String expected : new String[] {"Keep the scooter on?", "A locked scooter turns itself off when its lock duration runs out, here after 6 h",
                    "Volt can set 24 h while it charges and put 6 h back after.", "Turn on", "Not now"})
                require(words.contains(expected), "The sheet lacks '" + expected + "': " + words);
            textProblems(sheet);
        });
        shot("sheet-" + label);
        main(() -> sheet.findViewWithTag(TURN_ON).performClick());
        await(() -> !sheet.isShown(), "Turn on did not close the sheet");
        await(() -> settings().getBoolean(SWITCH_KEY, false) && "answered".equals(settings().getString(TIP_KEY, null)), "Turn on did not turn it on and answer the suggestion");
        awaitValue(3, "Turn on did not act on this charge");
        redrawUntil(() -> !tipShown() && lineShown(), "After Turn on the suggestion stayed or the line didn't show");
        checks.add("The suggestion shows on a locked charge outlasting 6 h (" + minutesLeft() + " min left); Turn on switches it on and raises this charge");
        complete();
        awaitValue(1, 15000, "Not restored after the suggestion's charge");
        // Never again: the switch off, the same conditions, another charge.
        fresh(1, true, false);
        lowBattery();
        charging(true);
        home();
        for (int i = 0; i < 6; i++) { main(() -> activity.redraw()); settle(); SystemClock.sleep(300); }
        main(() -> require(!ChargeEstimateTip.Tip.KEEP_ON.equals(field(slot(), "tip")) || !slot().isShown(), "The suggestion came back after it was answered"));
        checks.add("Answered once: it never shows again");
        charging(false);
    }

    /** Renders: the row (off), the line, the suggestion and its sheet. */
    private void look() throws Exception {
        charging(false);
        battery();
        View line = rowLine();
        reveal(line);
        shot("row-" + label);
        // The suggestion first (it needs the switch off), then the line.
        fresh(1, true, false);
        lowBattery();
        charging(true);
        home();
        long end = SystemClock.uptimeMillis() + 15000;
        while (SystemClock.uptimeMillis() < end && !tipShown()) { main(() -> activity.redraw()); settle(); }
        boolean tip = tipShown();
        if (tip) {
            shot("tip-" + label);
            tapPill();
            View sheet = awaitSheet();
            shot("sheet-" + label);
            main(() -> sheet.findViewWithTag(TURN_ON).performClick());
            await(() -> !sheet.isShown(), "Turn on did not close the sheet");
        } else {
            shot("tip-missing-" + label);
            main(() -> service.setKeepOnEnabled(true));
        }
        checks.add("Look: the suggestion " + (tip ? "shown" : "not shown (" + (clean ? "no room in Clean's slot" : "?") + ")") + ", " + minutesLeft() + " min left");
        awaitValue(3, "Not raised");
        end = SystemClock.uptimeMillis() + 15000;
        while (SystemClock.uptimeMillis() < end && !lineShown()) { main(() -> activity.redraw()); settle(); }
        shot("line-" + label);
        checks.add("Look: the line " + (lineShown() ? "at rung " + lineRung() : "not shown (" + (clean ? "no room in Clean's slot" : "?") + ")"));
        charging(false);
    }

    // ---- Fixtures and finders -----------------------------------------------------------------------------------

    /** Whether this app has the feature (a sweep's base app before it has no keep-on string). */
    private boolean built() {
        Context app = getTargetContext();
        return app.getResources().getIdentifier("charging_keep_on_row", "string", app.getPackageName()) != 0;
    }
    /**
     * A new charge's starting point: the simulated scooter unplugged, its lock and lock duration set directly in the
     * simulator (not through Volt, which would count as the rider's change), the switch as given, and this charge's
     * one-raise memory (KeepOnCharging's ends and notes) cleared, as a charge after the wait would find it.
     */
    private void fresh(int value, boolean locked, boolean on) throws Exception {
        charging(false);
        main(() -> {
            Object simulation = field(service.ble, "simulation");
            invoke(simulation, "set", new Class<?>[]{String.class, int.class}, FEATURE, value);
            invoke(simulation, "set", new Class<?>[]{String.class, int.class}, "lock", locked ? 1 : 0);
            Object keep = invoke(service, "keepOn");
            ((Map<?, ?>) field(keep, "endedAt")).clear();
            ((Map<?, ?>) field(keep, "offSince")).clear();
            ((Map<?, ?>) field(keep, "finishedAt")).clear();
            // The battery as the simulator runs it, not a level an earlier case held.
            ((Map<?, ?>) field(simulation, "held")).remove("battery_percent");
            ((Set<?>) field(keep, "chargingSeen")).clear();
            invoke(keep, "forget", new Class<?>[]{String.class}, "simulation");
            service.setKeepOnEnabled(on);
            service.ble.tickSimulation();
        });
        settle();
        main(() -> require(Integer.valueOf(value).equals(service.ble.featureValue(FEATURE)) && Boolean.valueOf(locked).equals(service.ble.locked()),
                "The simulator did not take the fixture: " + service.ble.featureValue(FEATURE) + " / " + service.ble.locked()));
    }
    /** A low battery, so a charge outlasts a 6 h lock duration (the suggestion's condition). */
    private void lowBattery() {
        main(() -> invoke(field(service.ble, "simulation"), "hold", new Class<?>[]{String.class, String.class, double.class}, "battery_percent", "5 %", 5d));
    }
    /** The charge complete: the simulated battery at 100% (at or above any limit's target), then not charging. */
    private void complete() {
        main(() -> invoke(field(service.ble, "simulation"), "hold", new Class<?>[]{String.class, String.class, double.class}, "battery_percent", "100 %", 100d));
        charging(false);
    }
    private void charging(boolean on) {
        main(() -> { service.ble.setSimulationCharging(on); service.ble.tickSimulation(); });
        settle();
    }
    private void setConfirmDelay(long value) throws Exception {
        Field f = SimulatedConfirmation.class.getDeclaredField("delayMs"); f.setAccessible(true); f.setLong(null, value);
    }
    private void awaitValue(int value, String message) { awaitValue(value, 15000, message); }
    private void awaitValue(int value, long ms, String message) {
        long end = SystemClock.uptimeMillis() + ms;
        while (SystemClock.uptimeMillis() < end) {
            AtomicReference<Integer> now = new AtomicReference<>();
            main(() -> { service.ble.tickSimulation(); now.set(service.ble.featureValue(FEATURE)); });
            if (Integer.valueOf(value).equals(now.get())) return;
            SystemClock.sleep(250);
        }
        AtomicReference<Integer> last = new AtomicReference<>(); main(() -> last.set(service.ble.featureValue(FEATURE)));
        throw new IllegalStateException(message + " (reads " + last.get() + ")");
    }
    /** Lets the service tick for this long, the simulator reading on every tick. */
    private void hold(long ms) {
        long end = SystemClock.uptimeMillis() + ms;
        while (SystemClock.uptimeMillis() < end) { main(() -> service.ble.tickSimulation()); SystemClock.sleep(250); }
        settle();
    }
    private Object minutesLeft() {
        AtomicReference<Object> out = new AtomicReference<>();
        main(() -> { View hero = hero(); out.set(hero == null ? null : field(hero, "minutesLeft")); });
        return out.get() == null ? "?" : Math.round((Double) out.get());
    }

    private void battery() {
        main(() -> HubTestPages.open(activity, HubPages.HOME)); settle();
        HubTestPages.reach(this, activity, HubPages.BATTERY); settle();
    }
    private void home() throws Exception {
        main(() -> HubTestPages.open(activity, HubPages.HOME)); settle();
        redrawUntil(this::heroAtRest, "The charging view did not show on the simulator");
    }
    private View rowLine() {
        View[] found = new View[1];
        main(() -> found[0] = HubTestPages.shownTag(activity, ROW));
        return found[0];
    }
    private void reveal(View view) {
        main(() -> view.requestRectangleOnScreen(new Rect(0, 0, view.getWidth(), view.getHeight()), true));
        settle(); SystemClock.sleep(400); settle();
    }
    private void tap(View view) throws Exception {
        float[] at = new float[2];
        main(() -> { Rect r = onScreen(view); at[0] = r.exactCenterX(); at[1] = r.exactCenterY(); });
        long down = SystemClock.uptimeMillis();
        MotionEvent press = MotionEvent.obtain(down, down, MotionEvent.ACTION_DOWN, at[0], at[1], 0);
        MotionEvent lift = MotionEvent.obtain(down, down + 60, MotionEvent.ACTION_UP, at[0], at[1], 0);
        try { sendPointerSync(press); SystemClock.sleep(60); sendPointerSync(lift); } finally { press.recycle(); lift.recycle(); }
        settle();
    }
    private boolean lineShown() {
        boolean[] out = new boolean[1];
        main(() -> {
            View hero = hero();
            if (hero == null || !hero.isShown()) return;
            TextView line = (TextView) field(hero, "keepOnLine");
            out[0] = line.isShown() && line.getHeight() > 0 && !Motion.changing(line) && line.getAlpha() == 1f;
        });
        return out[0];
    }
    private int lineRung() { int[] r = new int[1]; main(() -> r[0] = (Integer) field(field(hero(), "keepOnLine"), "rung")); return r[0]; }
    /** The line's words: full or short rung, whole, one line for the full rung, never a word broken across lines. */
    private void lineWords(String back) {
        main(() -> {
            TextView line = (TextView) field(hero(), "keepOnLine");
            String shown = line.getText().toString();
            int rung = (Integer) field(line, "rung");
            String full = "Lock duration 24 h while charging · back to " + back + " h after", brief = "Lock 24 h · then " + back + " h";
            require(rung == 0 ? shown.equals(full) : shown.equals(brief), "Rung " + rung + " shows '" + shown + "'");
            require(full.equals(String.valueOf(line.getContentDescription())), "The line's spoken words: " + line.getContentDescription());
            Layout layout = line.getLayout();
            require(layout != null && (rung != 0 || layout.getLineCount() == 1), "The full rung wrapped");
            require(line.getTextSize() >= sp(13) - 0.5f, "The line's text is smaller than 13 sp: " + line.getTextSize());
            textProblems(line);
        });
    }
    private boolean tipShown() {
        boolean[] out = new boolean[1];
        main(() -> {
            View hero = hero();
            if (hero == null || !hero.isShown()) return;
            View slot = slot();
            out[0] = ChargeEstimateTip.Tip.KEEP_ON.equals(field(slot, "tip")) && slot.getVisibility() == View.VISIBLE && pill().isShown()
                    && pill().getHeight() > 0 && !Motion.changing(slot) && slot.getAlpha() == 1f;
        });
        return out[0];
    }
    private View slot() { return (View) field(hero(), "tipSlot"); }
    private TextView pill() { return (TextView) field(slot(), "pill"); }
    private void tapPill() throws Exception { View[] p = new View[1]; main(() -> p[0] = pill()); tap(p[0]); }
    @SuppressWarnings("unchecked")
    private View awaitSheet() {
        View[] found = new View[1];
        await(() -> {
            for (Dialog d : (Set<Dialog>) field(activity, "shownDialogs")) {
                if (d == null || !d.isShowing() || d.getWindow() == null) continue;
                View sheet = d.getWindow().getDecorView().findViewWithTag(SHEET);
                if (sheet != null && sheet.isShown()) { found[0] = sheet; return true; }
            }
            return false;
        }, "The suggestion's sheet did not open");
        SystemClock.sleep(Motion.PAGE_MS + 120); settle();
        return found[0];
    }
    private void seed(String theme, String text) {
        SharedPreferences.Editor edit = settings().edit().putBoolean("auto_connect", false).putBoolean("background_connection", false).putBoolean("developer_options", true)
                .putString("theme", theme).putFloat("text_scale", Float.parseFloat(text));
        if (clean) edit.putString("home_style", "clean").putBoolean("home_style_chosen", true).putBoolean("home_whats_new_shown", true);
        require(edit.commit(), "Could not seed preferences");
    }
    private void launch() throws Exception {
        activity = (MainActivity) startActivitySync(new Intent(getTargetContext(), MainActivity.class).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
        await(() -> activity.service() != null && root().getWidth() > 0, "App did not launch"); service = activity.service();
        SystemClock.sleep(1500); settle();
        main(() -> {
            if (!service.simulating()) require(service.setSimulation(true), "Simulation did not start");
            service.ble.setSimulationModel(""); service.ble.setSimulationCharging(false); service.ble.tickSimulation();
        });
        await(() -> service.ble.ready(), "The simulated UT5 MAX is not ready");
        await(() -> field(activity, "screen") != null, "No screen");
    }
    private boolean heroAtRest() {
        View hero = hero();
        if (hero == null || !hero.isShown() || field(hero, "reveal") != null) return false;
        if (clean) {
            Object home = cleanHome();
            if (home == null || Boolean.TRUE.equals(invoke(field(home, "transition"), "changing")) || hero.getAlpha() != 1f) return false;
        }
        return true;
    }
    private void redrawUntil(BooleanSupplier condition, String message) throws Exception {
        long end = SystemClock.uptimeMillis() + 20000;
        while (SystemClock.uptimeMillis() < end) {
            AtomicReference<Boolean> ok = new AtomicReference<>();
            main(() -> { service.ble.tickSimulation(); activity.redraw(); });
            settle(); SystemClock.sleep(160);
            main(() -> ok.set(condition.getAsBoolean()));
            if (Boolean.TRUE.equals(ok.get())) { SystemClock.sleep(Motion.CHANGE_MS + 80); settle(); return; }
        }
        throw new IllegalStateException(message);
    }
    private Object screen() { return field(activity, "screen"); }
    private View hero() {
        if (clean) return root().findViewWithTag("clean-home-charging");
        Object screen = screen();
        return screen == null || !(screen instanceof DashboardScreen) ? null : (View) field(screen, "chargingHero");
    }
    private Object cleanHome() {
        Object screen = screen();
        if (screen != null && screen.getClass().getSimpleName().equals("CleanHomeScreen")) return screen;
        Object pane = field(activity, "homeScreen");
        return pane != null && pane.getClass().getSimpleName().equals("CleanHomeScreen") ? pane : null;
    }
    private static Rect onScreen(View v) { int[] at = new int[2]; v.getLocationOnScreen(at); return new Rect(at[0], at[1], at[0] + v.getWidth(), at[1] + v.getHeight()); }
    private int dp(float value) { return Math.round(value * getTargetContext().getResources().getDisplayMetrics().density); }
    private float sp(float value) { return android.util.TypedValue.applyDimension(android.util.TypedValue.COMPLEX_UNIT_SP, value, getTargetContext().getResources().getDisplayMetrics()); }
    private static String texts(View view) {
        StringBuilder out = new StringBuilder(); ArrayDeque<View> queue = new ArrayDeque<>(); queue.add(view);
        while (!queue.isEmpty()) {
            View v = queue.removeFirst();
            if (!v.isShown()) continue;
            if (v instanceof TextView) out.append(((TextView) v).getText()).append(" | ");
            if (v instanceof ViewGroup) for (int i = 0; i < ((ViewGroup) v).getChildCount(); i++) queue.add(((ViewGroup) v).getChildAt(i));
        }
        return out.toString();
    }
    /** No shown text is cut short or broken inside a word. */
    private void textProblems(View view) {
        ArrayDeque<View> queue = new ArrayDeque<>(); queue.add(view);
        while (!queue.isEmpty()) {
            View v = queue.removeFirst();
            if (!v.isShown()) continue;
            if (v instanceof TextView) {
                TextView t = (TextView) v; Layout layout = t.getLayout(); CharSequence text = t.getText();
                if (layout != null && text.length() > 0) for (int line = 0; line < layout.getLineCount(); line++) {
                    require(layout.getEllipsisCount(line) == 0, "Cut text: " + text);
                    int at = layout.getLineEnd(line);
                    if (line < layout.getLineCount() - 1 && at > 0 && at < text.length())
                        require(!(Character.isLetter(text.charAt(at - 1)) && Character.isLetter(text.charAt(at))), "A word broken across lines: " + text);
                }
            }
            if (v instanceof ViewGroup) for (int i = 0; i < ((ViewGroup) v).getChildCount(); i++) queue.add(((ViewGroup) v).getChildAt(i));
        }
    }

    // ---- Plumbing ---------------------------------------------------------------------------------------------

    private File dir() { File d = new File(getTargetContext().getExternalFilesDir(null), "keep-on-charging-validation"); d.mkdirs(); return d; }
    private void shot(String name) throws Exception { settle(); SystemClock.sleep(300); waitForIdleSync(); screenshot(name); }
    private void screenshot(String name) throws Exception {
        File file = new File(dir(), name + ".png"); Bitmap bitmap = getUiAutomation().takeScreenshot(); require(bitmap != null, "Screenshot unavailable");
        try (FileOutputStream out = new FileOutputStream(file)) { bitmap.compress(Bitmap.CompressFormat.PNG, 100, out); } finally { bitmap.recycle(); }
        screenshots.add(file.getAbsolutePath()); com.jjricks.volt.tests.TextCensus.write(this, file);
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
    private void assertNoRadio() {
        main(() -> {
            for (String name : new String[]{"gatt", "writer", "scanner", "mutation"}) require(field(service.ble, name) == null, "Validation touched " + name);
            require(((Collection<?>) field(service.ble, "queue")).isEmpty(), "Validation queued radio bytes");
        });
    }
    private SharedPreferences settings() { return prefs("app_settings"); }
    private SharedPreferences prefs(String name) { return getTargetContext().getSharedPreferences(name, Context.MODE_PRIVATE); }
    private View root() { return (View) field(activity, "root"); }
    private void settle() { waitForIdleSync(); SystemClock.sleep(160); waitForIdleSync(); }
    private void await(BooleanSupplier condition, String message) {
        long end = SystemClock.uptimeMillis() + 10000;
        while (SystemClock.uptimeMillis() < end) { AtomicReference<Boolean> ready = new AtomicReference<>(); main(() -> ready.set(condition.getAsBoolean())); if (Boolean.TRUE.equals(ready.get())) return; SystemClock.sleep(40); }
        throw new IllegalStateException(message);
    }
    private void main(Runnable action) {
        if (android.os.Looper.myLooper() == android.os.Looper.getMainLooper()) { action.run(); return; }
        AtomicReference<Throwable> failure = new AtomicReference<>();
        runOnMainSync(() -> { try { action.run(); } catch (Throwable error) { failure.set(error); } });
        if (failure.get() != null) throw new IllegalStateException(failure.get().getMessage(), failure.get());
    }
    private void require(boolean ok, String message) { assertions++; if (!ok) throw new IllegalStateException(message); }
    private Object field(Object target, String name) {
        try { Class<?> type = target.getClass(); while (type != null) { try { Field f = type.getDeclaredField(name); f.setAccessible(true); return f.get(target); } catch (NoSuchFieldException missing) { type = type.getSuperclass(); } } throw new NoSuchFieldException(name); }
        catch (Exception error) { throw new IllegalStateException("Field " + name, error); }
    }
    private Object invoke(Object target, String name, Class<?>[] types, Object... values) {
        try { Class<?> type = target.getClass(); Method method = null;
            while (type != null && method == null) { try { method = type.getDeclaredMethod(name, types); } catch (NoSuchMethodException missing) { type = type.getSuperclass(); } }
            if (method == null) throw new NoSuchMethodException(name);
            method.setAccessible(true); return method.invoke(target, values); }
        catch (java.lang.reflect.InvocationTargetException thrown) { throw new IllegalStateException("Method " + name + ": " + thrown.getCause(), thrown.getCause()); }
        catch (Exception error) { throw new IllegalStateException("Method " + name, error); }
    }
    private Object invoke(Object target, String name) { return invoke(target, name, new Class<?>[0]); }
}
