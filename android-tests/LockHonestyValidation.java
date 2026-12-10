package com.jjricks.volt.tests;

import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.graphics.Bitmap;
import android.os.Build;
import android.os.Bundle;
import android.os.SystemClock;
import android.view.View;
import com.jjricks.volt.HubPages;
import com.jjricks.volt.MainActivity;
import com.jjricks.volt.OnboardingScreen;
import com.jjricks.volt.ScooterProfiles;
import com.jjricks.volt.ScooterService;
import java.io.File;
import java.io.FileOutputStream;
import java.lang.reflect.Field;
import java.lang.reflect.Method;
import java.util.ArrayList;
import java.util.List;
import java.util.Locale;
import java.util.function.BooleanSupplier;

/**
 * The lock is honest (owner, Dec 10 2026), on a disposable emulator with the developer simulator (memory only; no
 * scooter command). Riding mode's compact lock, Clean Home's lock bar and Widgets Home's lock card, each through the
 * waits a rider can cause: Lock tapped while rolling (riding mode holds it for a complete stop), sent and waiting for a
 * slow readback, refused (the scooter switched off but answering), no readback (timed out), and a rolling tap that never sees a stop.
 *
 * <p>At every waiting moment the switch must say Updating… (TalkBack's state), keep the confirmed state's thumb and track
 * colours (sampled from the switch's own drawing against the same switch at rest in that state) with its knob on the
 * asked side; once settled it must say the confirmed state. Each tap logs exactly one lock command in the command log
 * (REFUSED for a refusal: nothing sent) or none (a held tap that expired): what is sent is unchanged.
 *
 * <p>{@code -e theme dark|light}, {@code -e size_label} names the pictures (the window size is the caller's). On a build
 * without LockWaitLook (main before this change) it only takes the same pictures and notes what it saw, so the before and
 * after renders come from one runner. Pictures go to the app's external files (lock-honesty).
 */
public final class LockHonestyValidation extends ValidationPart {
    private static final long NEVER = -1;
    private MainActivity activity;
    private File evidence;
    private String theme = "dark", label = "phone", immersiveBefore, profileId;
    private boolean immersiveSet, after;
    private int assertions;
    private String updating;
    private final ArrayList<String> notes = new ArrayList<>(), screenshots = new ArrayList<>();
    /** The switch at rest, per surface: thumb fill and track sample, locked (0) and unlocked (1). */
    private final int[][] rest = new int[2][2];

    @Override public void onCreate(Bundle arguments) {
        if (arguments != null) { theme = arguments.getString("theme", theme); label = arguments.getString("size_label", label); }
        start();
    }

    @Override public void onStart() {
        Bundle result = new Bundle();
        try {
            String hw = Build.HARDWARE.toLowerCase(Locale.ROOT);
            require(hw.contains("ranchu") || hw.contains("goldfish"), "emulator only");
            for (String store : new String[]{"app_settings", "profiles", "scooter"})
                require(getTargetContext().getSharedPreferences(store, Context.MODE_PRIVATE).getAll().isEmpty(), "Refusing existing " + store + " preferences; clear the disposable app first");
            require(getTargetContext().databaseList().length == 0, "Refusing existing databases");
            String[] files = getTargetContext().getFilesDir().list();
            require(files == null || files.length == 0, "Refusing existing files");
            evidence = new File(getTargetContext().getExternalFilesDir(null), "lock-honesty");
            require(evidence.mkdirs() || evidence.isDirectory(), "evidence directory");
            // Read only after the refusals; put back in finally.
            immersiveBefore = shell("settings get secure immersive_mode_confirmations").trim();
            immersiveSet = true;
            shell("settings put secure immersive_mode_confirmations confirmed");
            launch();
            for (String surface : new String[]{"riding", "clean", "widgets", "card"}) surface(surface);
            main(() -> require(field(activity.service().ble, "gatt") == null, "Fixture opened Bluetooth"));
            result.putString("result", "PASS");
        } catch (Throwable error) {
            result.putString("result", "FAIL");
            result.putString("error", android.util.Log.getStackTraceString(error));
            if (activity != null) try { shot("failure"); } catch (Throwable ignored) { }
        } finally {
            try { delay(0); } catch (Throwable ignored) { }
            try { if (activity != null) off(false); } catch (Throwable ignored) { }
            if (activity != null) try {
                main(() -> { if (field(activity, "riding") != null) invoke(activity, "closeRiding"); activity.service().setSimulation(false); activity.finish();
                    ScooterService.setUiVisible(false); getTargetContext().stopService(new Intent(getTargetContext(), ScooterService.class)); });
            } catch (Throwable ignored) { }
            if (immersiveSet) try {
                shell(immersiveBefore == null || immersiveBefore.isEmpty() || immersiveBefore.equals("null") ? "settings delete secure immersive_mode_confirmations"
                        : "settings put secure immersive_mode_confirmations " + immersiveBefore);
            } catch (Throwable ignored) { }
            result.putInt("assertions", assertions);
            result.putBoolean("after", after);
            result.putStringArrayList("notes", notes);
            result.putStringArrayList("screenshots", screenshots);
            result.putBoolean("physical_device_tested", false);
            finish("PASS".equals(result.getString("result")) ? 0 : 1, result);
        }
    }

    private void launch() throws Exception {
        require(prefs().edit().putBoolean("auto_connect", false).putBoolean("background_connection", false).putBoolean("developer_options", true)
                .putString("theme", theme).putString("home_style", "clean").putString("units", "mi").commit(), "settings");
        main(() -> {
            OnboardingScreen.markDone(getTargetContext());
            ScooterProfiles profiles = new ScooterProfiles(getTargetContext());
            ScooterProfiles.Profile p = profiles.create("Synthetic lock scooter", "0F1E2D3C4B5A", 0);
            p.mac = "C0:FF:EE:00:00:0B"; p.lastConnected = System.currentTimeMillis() - 60000; profiles.update(p);
            profileId = p.id;
        });
        activity = (MainActivity) startActivitySync(new Intent(getTargetContext(), MainActivity.class).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
        await(() -> activity.service() != null && activity.getWindow().getDecorView().getWidth() > 0, "launch", 15000);
        settle();
        main(() -> require(activity.service().setSimulation(true), "simulation"));
        settle();
        await(() -> activity.service().ble.ready(), "simulation ready", 15000);
        Context app = getTargetContext();
        int id = app.getResources().getIdentifier("main_lock_updating", "string", app.getPackageName());
        require(id != 0, "string main_lock_updating");
        updating = app.getString(id);
    }

    // ---- One surface ---------------------------------------------------------------------------------------------

    private void surface(String surface) throws Exception {
        open(surface);
        after = has(lock(), "waiting");
        note(surface + ": " + (after ? "LockWaitLook build" : "build without LockWaitLook (before): pictures and notes only"));
        // The switch at rest in each state, to compare the waiting colours with.
        for (boolean locked : new boolean[]{true, false}) {
            settleTo(locked);
            rest[locked ? 0 : 1] = colours();
            shot(surface + "-0-rest-" + (locked ? "locked" : "unlocked"));
        }
        // Unlocked now. (a) Lock tapped while rolling: riding mode holds it for a complete stop; then the stop sends it slowly.
        delay(4000);
        main(() -> speed(1.2));
        settle();
        int before = lockCommands();
        tap();
        SystemClock.sleep(400);
        look(surface, "1-rolling-tap-0s4", false, true);
        SystemClock.sleep(1100);
        look(surface, "2-rolling-tap-1s5", false, true);
        main(() -> speed(0));
        SystemClock.sleep(1400);
        if (waitingNow()) look(surface, "3-stopped-sent-waiting", false, true);
        await(() -> !waitingNow() && pending() == null, surface + ": the rolling tap settles", 15000);
        settle();
        settled(surface, "4-confirmed", true);
        commands(surface + " rolling tap", before, 1, "READBACK_SAME");

        // (b) Unlock tapped while stopped, slow readback.
        before = lockCommands();
        tap();
        SystemClock.sleep(1400);
        look(surface, "5-sent-waiting", true, false);
        await(() -> !waitingNow() && pending() == null, surface + ": the unlock lands", 15000);
        settle();
        settled(surface, "6-confirmed", false);
        commands(surface + " stopped unlock", before, 1, "READBACK_SAME");

        // (c) Refused: the scooter switched off but answering (ScooterPowerState.heldOff, the validation-only hook
        // ScooterOffValidation uses), which refuses locking. The confirmed word at once; nothing sent.
        delay(0);
        off(true);
        settle();
        before = lockCommands();
        tap();
        SystemClock.sleep(250);
        shot(surface + "-7-refused");
        await(() -> !waitingNow(), surface + ": the refusal settles", 8000);
        boolean refusedLocked = Boolean.TRUE.equals(locked());
        note(surface + ": switched off, the tap " + (refusedLocked ? "LOCKED (not refused)" : "was refused") + "; commands " + outcomes(before));
        require(!refusedLocked, surface + ": a switched-off scooter's lock is refused");
        settled(surface, "7b-refused-settled", false);
        commands(surface + " refused", before, 1, "REFUSED");
        off(false);
        settle();
        settleTo(false);

        // (d) No readback: the change times out; back to the confirmed word at once.
        delay(NEVER);
        before = lockCommands();
        tap();
        SystemClock.sleep(1400);
        look(surface, "8-no-reply-waiting", false, true);
        await(() -> pending() == null && !waitingNow(), surface + ": the change times out", 12000);
        SystemClock.sleep(150);
        settled(surface, "9-timed-out", false);
        commands(surface + " timed out", before, 1, "TIMEOUT");
        delay(0);

        // (e) A rolling tap that never sees a stop (riding mode: back after 5 s, nothing sent).
        main(() -> speed(1.2));
        settle();
        before = lockCommands();
        tap();
        SystemClock.sleep(1400);
        if (waitingNow()) look(surface, "10-rolling-never-stops-waiting", false, true);
        await(() -> !waitingNow() && pending() == null, surface + ": the rolling tap ends", 9000);
        SystemClock.sleep(150);
        boolean ended = Boolean.TRUE.equals(locked());
        settled(surface, "11-rolling-never-stops-ended", ended);
        if ("riding".equals(surface)) commands(surface + " rolling, never stopped", before, 0, null);
        else note(surface + ": a rolling Home tap (not stopped-only) " + (ended ? "went out and locked" : "stayed unlocked") + "; commands " + outcomes(before));
        main(() -> speed(0));
        settle();
    }

    /** A waiting moment: the picture, then (after) Updating…, the confirmed colours and the knob on the asked side. */
    private void look(String surface, String name, boolean confirmed, boolean asked) throws Exception {
        String shot = surface + "-" + name;
        shot(shot);
        Object[] seen = new Object[4];
        main(() -> {
            View lock = (View) lock();
            seen[0] = call(lock, "shown");
            seen[1] = Build.VERSION.SDK_INT >= 30 ? String.valueOf(lock.getStateDescription()) : "";
            seen[2] = after ? field(lock, "waiting") : null;
            seen[3] = field(lock, "value");
        });
        int[] now = colours();
        int[] want = rest[confirmed ? 0 : 1], asks = rest[asked ? 0 : 1];
        note(shot + ": knob " + side(seen[0]) + ", confirmed " + side(seen[3]) + ", TalkBack state \"" + seen[1] + "\", thumb #" + hex(now[0])
                + " (confirmed #" + hex(want[0]) + ", asked #" + hex(asks[0]) + "), track #" + hex(now[1]) + " (confirmed #" + hex(want[1]) + ", asked #" + hex(asks[1]) + ")");
        require(Boolean.valueOf(asked).equals(seen[0]), shot + ": the knob is on the asked side");
        require(Boolean.valueOf(confirmed).equals(seen[3]), shot + ": the confirmed state is unchanged while waiting");
        if (!after) return;
        require(Boolean.TRUE.equals(seen[2]), shot + ": the switch knows a change waits");
        if (Build.VERSION.SDK_INT >= 30) require(updating.equals(seen[1]), shot + ": TalkBack's state is Updating…, not " + seen[1]);
        require(close(now[0], want[0]), shot + ": the thumb keeps the confirmed state's colour #" + hex(want[0]) + ", not #" + hex(now[0]));
        require(close(now[1], want[1]), shot + ": the track keeps the confirmed state's colour #" + hex(want[1]) + ", not #" + hex(now[1]));
    }

    /** A settled moment: the picture, then the confirmed word in TalkBack and nothing waiting. */
    private void settled(String surface, String name, boolean locked) throws Exception {
        String shot = surface + "-" + name;
        shot(shot);
        Object[] seen = new Object[2];
        main(() -> { View lock = (View) lock(); seen[0] = Build.VERSION.SDK_INT >= 30 ? String.valueOf(lock.getStateDescription()) : ""; seen[1] = call(lock, "shown"); });
        note(shot + ": TalkBack state \"" + seen[0] + "\", knob " + side(seen[1]));
        require(Boolean.valueOf(locked).equals(locked()) && Boolean.valueOf(locked).equals(seen[1]), shot + ": settled on " + side(locked));
        if (after && Build.VERSION.SDK_INT >= 30) require(!updating.equals(seen[0]) && seen[0].toString().length() > 0, shot + ": TalkBack says the confirmed state, not " + seen[0]);
    }

    /** Exactly n new lock commands since before, the last with outcome (REFUSED would mean nothing was sent). */
    private void commands(String what, int before, int n, String outcome) {
        List<String> seen = outcomesSince(before);
        note(what + ": lock commands " + seen);
        require(seen.size() == n, what + ": " + seen.size() + " lock commands for one tap " + seen);
        if (n > 0 && outcome != null) require(outcome.equals(seen.get(seen.size() - 1)), what + ": outcome " + seen);
    }

    private void settleTo(boolean locked) throws Exception {
        delay(0);
        if (!Boolean.valueOf(locked).equals(locked())) tap();
        await(() -> Boolean.valueOf(locked).equals(locked()) && pending() == null && !waitingNow(), "the lock settles " + side(locked), 10000);
        settle(); SystemClock.sleep(400); settle();
    }

    private void open(String surface) throws Exception {
        if (field(activity, "riding") != null) { main(() -> invoke(activity, "closeRiding")); settle(); }
        main(() -> { script("stopped"); speed(0); });
        if ("riding".equals(surface)) {
            main(() -> activity.openRiding());
            await(() -> { Object[] s = new Object[1]; main(() -> s[0] = field(activity, "screen")); return s[0] != null && "RidingScreen".equals(s[0].getClass().getSimpleName()); }, "riding mode", 10000);
        } else {
            if ("card".equals(surface)) {
                // Widgets Home's full lock card (an older or chosen dashboard; the default has the lock bar): Clean first,
                // so switching back to Widgets builds the saved dashboard afresh.
                require(prefs().edit().putString("home_style", "clean").commit(), "home style");
                main(() -> activity.open(HubPages.HOME));
                settle(); SystemClock.sleep(800);
                main(() -> { com.jjricks.volt.DashboardConfig config = new com.jjricks.volt.DashboardConfig(prefs(), profileId);
                    config.widgets.clear(); config.widgets.add(new com.jjricks.volt.DashboardConfig.Widget("lock")); config.save(); });
            }
            String style = "card".equals(surface) ? "widgets" : surface;
            // Home follows the stored style as it changes (as ChargeTransitionValidation switches it).
            require(prefs().edit().putString("home_style", style).putBoolean("home_style_chosen", true).commit(), "home style");
            main(() -> activity.open(HubPages.HOME));
            String want = "clean".equals(style) ? "CleanHomeScreen" : "DashboardScreen";
            // On two panes (the unfolded Fold) Clean Home is the scooter pane (homeScreen) beside the page pane.
            await(() -> { Object[] s = new Object[2]; main(() -> { s[0] = field(activity, "screen"); s[1] = field(activity, "homeScreen"); });
                for (Object o : s) if (o != null && want.equals(o.getClass().getSimpleName())) return true; return false; }, surface + " Home", 10000);
        }
        settle();
        await(() -> { Object[] c = new Object[1]; main(() -> c[0] = lockOrNull()); return c[0] != null && ((View) c[0]).isShown() && ((View) c[0]).getWidth() > 0; }, surface + "'s lock switch", 10000);
        settle();
        if ("card".equals(surface)) main(() -> require(!Boolean.TRUE.equals(field(lock(), "compact")), "card: the full lock card's switch"));
        main(() -> note(surface + ": the lock switch is " + (Boolean.TRUE.equals(field(lock(), "compact")) ? "compact" : "the full card's") + ", " + ((View) lock()).getWidth() + "x" + ((View) lock()).getHeight() + " px"));
    }

    // ---- Reading the switch --------------------------------------------------------------------------------------

    /** The lock switch in view: riding mode's, or Home's first. */
    private Object lockOrNull() {
        Object screen = field(activity, "screen");
        if (screen != null && "RidingScreen".equals(screen.getClass().getSimpleName())) return field(screen, "stoppedLock");
        return field(activity, "lockControl");
    }
    private Object lock() { Object l = lockOrNull(); require(l != null, "lock switch"); return l; }

    /** The switch drawn into a picture of its own: its thumb's fill and a sample of its track (top middle). */
    private int[] colours() {
        int[] out = new int[2];
        main(() -> {
            View control = (View) lock();
            Bitmap picture = Bitmap.createBitmap(control.getWidth(), control.getHeight(), Bitmap.Config.ARGB_8888);
            control.draw(new android.graphics.Canvas(picture));
            Object geometry = call(control, "sliderGeometry");
            float cx = (Float) call(geometry, "centerFor", (Float) field(control, "position")), radius = (Float) field(geometry, "radius");
            int cy = control.getHeight() / 2;
            float density = activity.getResources().getDisplayMetrics().density;
            out[0] = picture.getPixel(Math.round(cx), Math.min(control.getHeight() - 1, Math.round(cy + radius * .8f)));
            out[1] = picture.getPixel(control.getWidth() / 2, Math.round(4 * density));
            picture.recycle();
        });
        return out;
    }

    private boolean waitingNow() {
        boolean[] v = new boolean[1];
        main(() -> v[0] = (Boolean) call(field(activity, "lockQueue"), "waiting") || "lock".equals(activity.service().ble.pending()));
        return v[0];
    }
    private int lockCommands() { return outcomesSince(0).size(); }
    private String outcomes(int before) { return String.valueOf(outcomesSince(before)); }
    private List<String> outcomesSince(int before) {
        ArrayList<String> all = new ArrayList<>();
        main(() -> {
            for (Object record : (List<?>) call(field(activity.service().ble, "commands"), "snapshot"))
                if ("Command".equals(record.getClass().getSimpleName()) && "lock".equals(field(record, "key"))) all.add(String.valueOf(field(record, "outcome")));
        });
        return new ArrayList<>(all.subList(Math.min(before, all.size()), all.size()));
    }

    private void tap() { main(() -> ((View) lock()).performClick()); }
    private Boolean locked() { Boolean[] v = new Boolean[1]; main(() -> v[0] = activity.service().ble.locked()); return v[0]; }
    private String pending() { String[] v = new String[1]; main(() -> v[0] = activity.service().ble.pending()); return v[0]; }

    /** A held simulated speed (km/h) that wins over the script's; on the main thread. */
    private void speed(double kmh) {
        try {
            Object sim = field(activity.service().ble, "simulation");
            Method hold = sim.getClass().getDeclaredMethod("hold", String.class, String.class, double.class);
            hold.setAccessible(true);
            hold.invoke(sim, "speed_kmh", kmh + " km/h", kmh);
        } catch (ReflectiveOperationException e) { throw new IllegalStateException(e); }
        activity.service().ble.tickSimulation();
        activity.redraw();
    }
    private void script(String id) {
        activity.service().ble.setSimulationScript(id);
        activity.service().ble.tickSimulation();
        activity.redraw();
    }

    /** The validation-only switched-off hook (ScooterPowerState.heldOff), by reflection. */
    private void off(boolean off) throws Exception {
        Field field = Class.forName("com.jjricks.volt.ScooterPowerState").getDeclaredField("heldOff");
        field.setAccessible(true); field.setBoolean(null, off);
        main(() -> { activity.service().ble.refresh(false); activity.redraw(); });
    }

    /** SimulatedConfirmation.delayMs, test-only: 0 at once, -1 never. */
    private static void delay(long ms) {
        try {
            Field f = Class.forName("com.jjricks.volt.SimulatedConfirmation").getDeclaredField("delayMs");
            f.setAccessible(true);
            f.setLong(null, ms);
        } catch (ReflectiveOperationException e) { throw new IllegalStateException(e); }
    }

    private void shot(String name) throws Exception {
        waitForIdleSync();
        String file = theme + "-" + label + "-" + name;
        Bitmap bitmap = getUiAutomation().takeScreenshot();
        require(bitmap != null, "screenshot");
        File image = new File(evidence, file + ".png");
        try (FileOutputStream out = new FileOutputStream(image)) { bitmap.compress(Bitmap.CompressFormat.PNG, 100, out); }
        TextCensus.write(runner(), image);
        screenshots.add(image.getName());
    }

    private String shell(String command) throws Exception {
        StringBuilder out = new StringBuilder();
        try (java.io.BufferedReader reader = new java.io.BufferedReader(new java.io.InputStreamReader(new android.os.ParcelFileDescriptor.AutoCloseInputStream(getUiAutomation().executeShellCommand(command))))) {
            for (String line; (line = reader.readLine()) != null; ) out.append(line).append('\n');
        }
        return out.toString();
    }

    private static String side(Object locked) { return locked == null ? "unknown" : Boolean.TRUE.equals(locked) ? "locked" : "unlocked"; }
    private static String hex(int c) { return String.format(Locale.ROOT, "%08X", c); }
    /** Two drawn colours alike (anti-aliasing and the spinner's ring aside). */
    private static boolean close(int a, int b) {
        return Math.abs(((a >> 16) & 255) - ((b >> 16) & 255)) <= 12 && Math.abs(((a >> 8) & 255) - ((b >> 8) & 255)) <= 12 && Math.abs((a & 255) - (b & 255)) <= 12;
    }
    private static boolean has(Object target, String name) {
        for (Class<?> t = target.getClass(); t != null; t = t.getSuperclass()) { try { t.getDeclaredField(name); return true; } catch (NoSuchFieldException e) { /* next */ } }
        return false;
    }
    private void note(String text) { notes.add(text); android.util.Log.i("LockHonesty", text); }
    private void require(boolean ok, String message) { assertions++; if (!ok) throw new AssertionError(message); }
    private SharedPreferences prefs() { return getTargetContext().getSharedPreferences("app_settings", Context.MODE_PRIVATE); }
    private void settle() { waitForIdleSync(); SystemClock.sleep(300); waitForIdleSync(); }
    private void main(Runnable task) {
        Throwable[] thrown = new Throwable[1];
        runOnMainSync(() -> { try { task.run(); } catch (Throwable t) { thrown[0] = t; } });
        if (thrown[0] != null) throw new AssertionError(thrown[0].toString(), thrown[0]);
    }
    private void await(BooleanSupplier c, String m, long ms) { long end = SystemClock.uptimeMillis() + ms; while (!c.getAsBoolean() && SystemClock.uptimeMillis() < end) SystemClock.sleep(30); require(c.getAsBoolean(), m); }
    private static Field find(Class<?> t, String name) { while (t != null) { try { return t.getDeclaredField(name); } catch (NoSuchFieldException e) { t = t.getSuperclass(); } } throw new IllegalStateException(name); }
    private static Object field(Object target, String name) { try { Field f = find(target.getClass(), name); f.setAccessible(true); return f.get(target); } catch (IllegalAccessException e) { throw new IllegalStateException(e); } }
    private static void invoke(Object target, String name) { call(target, name); }
    private static Object call(Object target, String name, Object... args) {
        try {
            for (Class<?> t = target.getClass(); t != null; t = t.getSuperclass())
                for (Method m : t.getDeclaredMethods())
                    if (m.getName().equals(name) && m.getParameterCount() == args.length) { m.setAccessible(true); return m.invoke(target, args); }
        } catch (ReflectiveOperationException e) { throw new IllegalStateException(e); }
        throw new IllegalStateException(name);
    }
}
