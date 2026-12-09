package com.jjricks.volt.tests;

import android.app.Activity;
import android.app.AlertDialog;
import android.app.Instrumentation;
import android.bluetooth.BluetoothAdapter;
import android.bluetooth.BluetoothManager;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.content.SharedPreferences;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.os.SystemClock;
import android.system.Os;
import android.system.OsConstants;
import android.view.View;
import android.view.ViewGroup;
import android.widget.EditText;
import android.widget.TextView;
import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.InputStream;
import java.lang.reflect.Field;
import java.lang.reflect.Method;
import java.nio.file.Files;
import java.util.ArrayList;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.concurrent.atomic.AtomicLong;
import java.util.concurrent.atomic.AtomicReference;
import java.util.function.BooleanSupplier;
import com.jjricks.volt.BackupActivity;
import com.jjricks.volt.MainActivity;
import com.jjricks.volt.MoreScreen;
import com.jjricks.volt.OnboardingScreen;
import com.jjricks.volt.ScooterProfiles;

/**
 * Disposable emulator only (PartsValidation -e part BackupSaveCheckValidation). A backup counts only once its saved file
 * reads back intact (BackupSaveCheck, 2.0.8):
 *
 * -e mode truncate [-e theme dark|light] [-e shot name]  fresh app: one owner scooter with no backup. Its Forget offers
 *     Save backup first; that backup is saved to a stand-in provider that keeps all but the last 100 bytes. Volt reads
 *     it back, says it couldn't check the backup, records no key as backed up and keeps Save for another try.
 * -e mode forget  after truncate, in a new process: Forget still says Save backup first and offers no Forget. Then the
 *     control: Save backup first to an intact file says Backup saved. and records the key.
 *
 * The stand-in provider is a named pipe in Volt's cache: the save is read whole from it, then the read-back gets the
 * shortened copy. Nothing leaves the emulator.
 */
public final class BackupSaveCheckValidation extends ValidationPart {
    private static final String NAME = "Save check UT5", KEY = "5A17C0DE4B21", PASSWORD = "Synthetic save check password";
    private static final String UNCHECKED = "Volt couldn't check the saved backup. Save it again or somewhere else.";
    private static final int DROPPED = 100;
    private String mode, theme, shot; private int assertions; private Activity current;
    private final ArrayList<String> checks = new ArrayList<>();
    private MainActivity activity;

    @Override public void onCreate(Bundle args) {
        mode = args == null ? null : args.getString("mode"); theme = args == null ? "dark" : args.getString("theme", "dark");
        shot = args == null ? null : args.getString("shot"); start();
    }
    @Override public void onStart() {
        Bundle result = new Bundle();
        try {
            emulatorOnly();
            if ("truncate".equals(mode)) truncate();
            else if ("forget".equals(mode)) forget();
            else throw new IllegalArgumentException("Use -e mode truncate or forget");
            result.putString("result", "PASS");
        } catch (Throwable failure) { result.putString("result", "FAIL"); result.putString("error", failure.toString()); }
        finally {
            if (current != null) try { onMain(current::finish); } catch (Throwable ignored) { }
            result.putInt("assertions", assertions); result.putStringArrayList("checks", checks); result.putInt("scooter_mutations", 0);
            finish("PASS".equals(result.getString("result")) ? 0 : 1, result);
        }
    }

    private void truncate() throws Exception {
        // Refuse before touching anything: a fresh app only.
        for (String name : new String[]{"app_settings", "profiles", "scooter", "onboarding", "pending_documents", "control_evidence"})
            require(prefs(name).getAll().isEmpty(), "Refusing existing app preferences");
        File[] files = getTargetContext().getFilesDir().listFiles();
        require(files != null && files.length == 0 && getTargetContext().databaseList().length == 0, "Refusing existing app data");
        onMain(() -> {
            prefs("app_settings").edit().putBoolean("auto_connect", false).putBoolean("background_connection", false).putString("theme", theme)
                    .putString("last_page", "more").putString("more_section", "Scooters").commit();
            ScooterProfiles profiles = new ScooterProfiles(getTargetContext());
            ScooterProfiles.Profile p = profiles.create(NAME, KEY, 0);
            p.mac = "C0:FF:EE:00:00:51"; p.serial = "Q2538ZZ9US5151515"; profiles.update(p); profiles.select(p.id);
            OnboardingScreen.markDone(getTargetContext());
        });
        String id = scooterId();
        BackupActivity backup = backupFromForget(id);

        // The stand-in provider: read the save whole, then serve all but its last bytes to the read-back.
        File folder = new File(getTargetContext().getCacheDir(), "save-check"); require(folder.mkdirs() || folder.isDirectory(), "Provider folder");
        File pipe = new File(folder, "truncating.voltbackup"); pipe.delete();
        Os.mkfifo(pipe.getPath(), 0600);
        AtomicLong received = new AtomicLong(-1), served = new AtomicLong(-1); AtomicReference<Throwable> providerError = new AtomicReference<>();
        Thread provider = new Thread(() -> {
            try {
                byte[] all; try (FileInputStream in = new FileInputStream(pipe)) { all = readAll(in); } received.set(all.length);
                try (FileOutputStream out = new FileOutputStream(pipe)) { int keep = Math.max(0, all.length - DROPPED); out.write(all, 0, keep); served.set(keep); }
            } catch (Throwable e) { providerError.set(e); }
        }, "truncating-provider");
        provider.setDaemon(true); provider.start();
        Instrumentation.ActivityMonitor picker = addMonitor(saves(), new Instrumentation.ActivityResult(Activity.RESULT_OK, new Intent().setData(Uri.fromFile(pipe))), true);
        try {
            create(backup);
            await(() -> picker.getHits() > 0, "Encrypted backup did not reach the save picker");
            await(() -> !Boolean.TRUE.equals(field(backup, "busy")) && status(backup).length() > 0 && !status(backup).startsWith("Checking")
                    && !status(backup).startsWith("Saving"), "The save never finished", 60000);
            require(received.get() > 0, "The provider received no backup");
            require(served.get() == received.get() - DROPPED, "Volt never read the saved file back (the provider served " + served.get() + " of " + received.get() + " bytes)");
            require(UNCHECKED.equals(status(backup)), "A truncated save was not reported: " + status(backup));
            checks.add("A save the provider truncated (" + received.get() + " bytes written, " + served.get() + " read back) says: " + UNCHECKED);
            require(keyRecords().isEmpty(), "A truncated save recorded owner keys as backed up: " + keyRecords());
            checks.add("A truncated save records no KeyBackups evidence");
            View save = root(backup).findViewWithTag("backup-save");
            require(save != null && save.isShown() && save.isEnabled() && ((File) field(backup, "exported")).isFile() && !Boolean.TRUE.equals(field(backup, "terminal")),
                    "Save backup is not offered again after an unchecked save");
            require(((TextView) field(backup, "closeAction")).isEnabled(), "Close Volt stayed disabled after an unchecked save");
            checks.add("Save backup stays for another try, with the prepared copy kept; Close Volt is enabled");
            if (shot != null) {
                // Scroll to the end of the page first, so the message (and Save below it) is in the render at every size.
                onMain(() -> { android.widget.ScrollView scroll = (android.widget.ScrollView) field(backup, "scroll"); scroll.scrollTo(0, Math.max(0, scroll.getChildAt(0).getHeight() - scroll.getHeight())); });
                require(onMainGet(() -> { TextView line = (TextView) field(backup, "status"); android.graphics.Rect shown = new android.graphics.Rect();
                    return line.getLocalVisibleRect(shown) && shown.height() == line.getHeight() && shown.width() == line.getWidth(); }), "The message is not wholly on screen for the render");
                checks.add("The message is wholly on screen for the render");
                render(root(backup), shot + ".png"); checks.add("Render " + shot + ".png");
            }
        } finally {
            removeMonitor(picker);
            // Old behaviour never reads back: release a provider still waiting to serve so its thread ends.
            if (provider.isAlive()) try { java.io.FileDescriptor fd = Os.open(pipe.getPath(), OsConstants.O_RDONLY | OsConstants.O_NONBLOCK, 0); Os.close(fd); } catch (Throwable ignored) { }
            provider.join(2000);
            pipe.delete();
        }
        require(providerError.get() == null, "The stand-in provider failed: " + providerError.get());
    }

    private void forget() throws Exception {
        // Refuse anything but the truncate mode's leftovers: its one scooter and no key record.
        List<ScooterProfiles.Profile> all = new ScooterProfiles(getTargetContext()).all();
        require(all.size() == 1 && NAME.equals(all.get(0).name), "Refusing: run -e mode truncate on a fresh app first");
        require(keyRecords().isEmpty(), "Refusing: a key record already exists");
        String id = all.get(0).id;
        BackupActivity backup = backupFromForget(id);
        checks.add("After the truncated save, in a new process, Forget still offers only Save backup first");
        // The control: the same flow to an intact file says saved and records the key.
        File saved = new File(getTargetContext().getCacheDir(), "save-check/intact.voltbackup"); saved.getParentFile().mkdirs(); saved.delete();
        Instrumentation.ActivityMonitor picker = addMonitor(saves(), new Instrumentation.ActivityResult(Activity.RESULT_OK, new Intent().setData(Uri.fromFile(saved))), true);
        try {
            create(backup);
            await(() -> Boolean.TRUE.equals(field(backup, "terminal")) || (!Boolean.TRUE.equals(field(backup, "busy")) && picker.getHits() > 0 && status(backup).length() > 0
                    && !status(backup).startsWith("Checking") && !status(backup).startsWith("Saving")), "The intact save never finished", 60000);
            require("Backup saved.".equals(status(backup)), "An intact save was not reported saved: " + status(backup));
            Map<String, ?> records = keyRecords();
            require(records.size() == 1 && records.containsKey("key_backup" + id) && String.valueOf(records.get("key_backup" + id)).length() > 16,
                    "An intact save did not record the owner key: " + records);
            byte[] head = new byte[7]; try (InputStream in = new FileInputStream(saved)) { require(in.read(head) == 7 && "VOLTBKP".equals(new String(head, "ISO-8859-1")), "The intact file isn't a Volt backup"); }
            checks.add("Control: an intact save says Backup saved. and records the owner key");
        } finally { removeMonitor(picker); saved.delete(); }
    }

    /** Open More, Scooters, this scooter's Forget: it must say Save backup first and offer no Forget. Tap it, accept the pause, and return Back up. */
    private BackupActivity backupFromForget(String id) throws Exception {
        activity = (MainActivity) startActivitySync(new Intent(Intent.ACTION_MAIN).setClass(getTargetContext(), MainActivity.class).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
        current = activity;
        await(() -> activity.service() != null, "Activity/service not ready", 15000);
        onMain(() -> { invoke(activity, "select", new Class<?>[]{String.class}, "more"); invoke(more(), "selectSection", new Class<?>[]{String.class}, "Scooters"); more().refresh(); });
        await(() -> onMainGet(() -> tag("scooter-edit-" + id) != null && tag("scooter-edit-" + id).isShown()), "My scooters did not open", 15000);
        onMain(() -> tag("scooter-edit-" + id).performClick());
        AlertDialog edit = onMainGet(this::lastDialog);
        onMain(() -> edit.getWindow().getDecorView().findViewWithTag("scooter-forget-" + id).performClick());
        AlertDialog forget = onMainGet(this::lastDialog);
        onMain(() -> require(text(forget.getWindow().getDecorView(), "Save backup first") != null && text(forget.getWindow().getDecorView(), "Forget") == null,
                "Forget offered for an owner key no checked backup holds"));
        checks.add("Forget on the owner scooter says Save backup first and offers no Forget");
        Instrumentation.ActivityMonitor opened = addMonitor(BackupActivity.class.getName(), null, false);
        try {
            onMain(() -> clickText(forget.getWindow().getDecorView(), "Save backup first"));
            AlertDialog consent = onMainGet(() -> (AlertDialog) field(activity, "controlDialog"));
            require(consent != null && consent.isShowing(), "Save backup first did not ask to pause");
            onMain(() -> consent.getButton(AlertDialog.BUTTON_POSITIVE).performClick());
            Activity backup = waitForMonitorWithTimeout(opened, 15000);
            require(backup instanceof BackupActivity, "Back up did not open");
            current = backup;
            await(() -> onMainGet(() -> root(backup).findViewWithTag("backup-create") != null), "Back up categories missing", 15000);
            return (BackupActivity) backup;
        } finally { removeMonitor(opened); }
    }
    private void create(BackupActivity backup) {
        onMain(() -> {
            ((EditText) field(backup, "password")).setText(PASSWORD); ((EditText) field(backup, "repeat")).setText(PASSWORD);
            require(((java.util.Set<?>) invoke(backup, "selected", new Class<?>[]{})).contains("scooters"), "Save backup first did not include Scooters & setup keys");
            root(backup).findViewWithTag("backup-create").performClick();
        });
    }
    private static IntentFilter saves() {
        IntentFilter filter = new IntentFilter(Intent.ACTION_CREATE_DOCUMENT); filter.addCategory(Intent.CATEGORY_OPENABLE);
        try { filter.addDataType("application/octet-stream"); } catch (IntentFilter.MalformedMimeTypeException impossible) { throw new AssertionError(impossible); }
        return filter;
    }
    private Map<String, ?> keyRecords() {
        Map<String, Object> result = new java.util.TreeMap<>();
        for (Map.Entry<String, ?> e : prefs("app_settings").getAll().entrySet()) if (e.getKey().startsWith("key_backup")) result.put(e.getKey(), e.getValue());
        return result;
    }
    private String scooterId() { List<ScooterProfiles.Profile> all = new ScooterProfiles(getTargetContext()).all(); require(all.size() == 1, "Seeded scooter missing"); return all.get(0).id; }
    private String status(BackupActivity backup) { return onMainGet(() -> ((TextView) field(backup, "status")).getText().toString()); }
    private void emulatorOnly() {
        String hardware = Build.HARDWARE.toLowerCase(Locale.ROOT);
        require(hardware.contains("ranchu") || hardware.contains("goldfish") || Build.PRODUCT.startsWith("sdk_gphone"), "Refusing physical phone");
        BluetoothManager manager = getTargetContext().getSystemService(BluetoothManager.class);
        BluetoothAdapter adapter = manager == null ? null : manager.getAdapter();
        try { require(adapter == null || !adapter.isEnabled(), "Disable emulator Bluetooth first"); } catch (SecurityException denied) { }
    }
    private static byte[] readAll(InputStream in) throws java.io.IOException { ByteArrayOutputStream out = new ByteArrayOutputStream(); byte[] b = new byte[65536]; for (int n; (n = in.read(b)) != -1; ) out.write(b, 0, n); return out.toByteArray(); }
    private SharedPreferences prefs(String name) { return getTargetContext().getSharedPreferences(name, Context.MODE_PRIVATE); }
    private MoreScreen more() { return (MoreScreen) field(activity, "screen"); }
    private View tag(String tag) { return activity.getWindow().getDecorView().findViewWithTag(tag); }
    private AlertDialog lastDialog() { List<?> list = (List<?>) field(more(), "dialogs"); require(!list.isEmpty(), "Dialog missing"); return (AlertDialog) list.get(list.size() - 1); }
    private static View root(Activity a) { return a.getWindow().getDecorView(); }
    private void render(View view, String name) {
        File dir = getTargetContext().getExternalFilesDir(null);
        onMain(() -> {
            android.graphics.Bitmap bitmap = android.graphics.Bitmap.createBitmap(view.getWidth(), view.getHeight(), android.graphics.Bitmap.Config.ARGB_8888); view.draw(new android.graphics.Canvas(bitmap));
            try (java.io.OutputStream out = new FileOutputStream(new File(dir, name))) { bitmap.compress(android.graphics.Bitmap.CompressFormat.PNG, 100, out); } catch (java.io.IOException e) { throw new RuntimeException(e); }
            bitmap.recycle();
        });
        TextCensus.write(runner(), new File(dir, name));
    }
    private TextView text(View view, String wanted) {
        if (view instanceof TextView && wanted.contentEquals(((TextView) view).getText())) return (TextView) view;
        if (view instanceof ViewGroup) for (int i = 0; i < ((ViewGroup) view).getChildCount(); i++) { TextView found = text(((ViewGroup) view).getChildAt(i), wanted); if (found != null) return found; }
        return null;
    }
    private void clickText(View root, String wanted) { View found = text(root, wanted); require(found != null, "Missing " + wanted); while (!found.isClickable() && found.getParent() instanceof View) found = (View) found.getParent(); require(found.performClick(), "Could not click " + wanted); }
    private interface Get<T> { T get() throws Exception; }
    private interface Action { void run() throws Exception; }
    private <T> T onMainGet(Get<T> get) { AtomicReference<T> value = new AtomicReference<>(); onMain(() -> value.set(get.get())); return value.get(); }
    private void onMain(Action action) { AtomicReference<Throwable> error = new AtomicReference<>(); runOnMainSync(() -> { try { action.run(); } catch (Throwable e) { error.set(e); } }); if (error.get() != null) throw new AssertionError(error.get()); waitForIdleSync(); }
    private void await(BooleanSupplier ready, String message) { await(ready, message, 10000); }
    private void await(BooleanSupplier ready, String message, long timeoutMs) { long end = SystemClock.elapsedRealtime() + timeoutMs; while (SystemClock.elapsedRealtime() < end) { if (ready.getAsBoolean()) return; SystemClock.sleep(50); } throw new AssertionError(message); }
    private void require(boolean condition, String message) { assertions++; if (!condition) throw new AssertionError(message); }
    private static Object field(Object target, String name) { try { Field f = target.getClass().getDeclaredField(name); f.setAccessible(true); return f.get(target); } catch (Exception e) { throw new IllegalStateException(e); } }
    private static Object invoke(Object target, String name, Class<?>[] types, Object... args) { try { Method m = target.getClass().getDeclaredMethod(name, types); m.setAccessible(true); return m.invoke(target, args); } catch (Exception e) { throw new IllegalStateException(e); } }
}
