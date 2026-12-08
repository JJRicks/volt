package com.jjricks.volt.tests;

import android.Manifest;
import android.bluetooth.BluetoothAdapter;
import android.bluetooth.BluetoothDevice;
import android.bluetooth.BluetoothGatt;
import android.bluetooth.BluetoothGattCallback;
import android.bluetooth.BluetoothGattCharacteristic;
import android.bluetooth.BluetoothGattService;
import android.bluetooth.BluetoothManager;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.content.pm.PackageManager;
import android.graphics.Bitmap;
import android.os.Build;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.os.SystemClock;
import android.view.View;
import android.view.accessibility.AccessibilityEvent;
import android.widget.Switch;
import java.io.File;
import java.io.FileOutputStream;
import java.lang.reflect.Field;
import java.lang.reflect.InvocationHandler;
import java.lang.reflect.Method;
import java.lang.reflect.Proxy;
import java.util.*;
import java.util.concurrent.CopyOnWriteArrayList;
import java.util.concurrent.atomic.AtomicReference;
import java.util.function.BooleanSupplier;
import com.jjricks.volt.*;

/**
 * Disposable empty emulator, radio off, hidden API policy relaxed (a synthetic link). Scooter › Security's one-tap PIN
 * switch (PinReadHold) with a held change, the #964 review's findings on screen:
 * <ul>
 *   <li>finding 5: while the PIN change waits for Volt's own read, the PIN switch stays tappable, and a second tap
 *       cancels it with nothing sent;</li>
 *   <li>finding 4: the read timing out ends the wait with the controller's words shown (a toast), not silently;</li>
 *   <li>finding 1: the timed-out read's answer arriving late, while a retry waits for its own read, neither releases
 *       nor ends the retry; the retry's own answer does;</li>
 *   <li>finding 2: turning off a PIN the fresh read shows already off says "already off", never "already set" (turning
 *       on one already on keeps "already set");</li>
 * </ul>
 * Before those: Security opened while connected as the owner reads the PIN state by itself, once (read-only), so the
 * switch is usable at once (owner's Ultra X, Dec 8).
 * The synthetic link answers nothing by itself: each PIN answer is sent by this step. It records every frame Volt
 * writes; no PIN change frame may ever be written. Synthetic profile and PIN state only; nothing reaches a scooter.
 *   -e size_label 412   -e theme dark|light
 */
public final class SecurityHoldValidation extends ValidationPart {
    private static final String NAME = "Synthetic security fixture", IDENTITY = "000000000001", SERIAL = "Q2538ZZ9US7777777", MAC = "C0:FF:EE:00:00:2A";
    private MainActivity activity;
    private ScooterService service;
    private Bundle args;
    private String label = "";
    private int assertions;
    private ScooterProfiles.Profile fixture;
    private FakeLink link;
    private final ArrayList<String> checks = new ArrayList<>(), screenshots = new ArrayList<>();
    /** Toast words seen (accessibility events from the toast window). */
    private final List<String> toasts = new CopyOnWriteArrayList<>();
    private volatile long lastToastMs;

    @Override public void onCreate(Bundle arguments) { args = arguments == null ? new Bundle() : arguments; start(); }
    @Override public void onStart() {
        Bundle result = new Bundle();
        try {
            admit();
            String theme = args.getString("theme", "dark");
            label = args.getString("size_label", "size") + "-" + theme;
            require(settings().edit().putBoolean("auto_connect", false).putBoolean("background_connection", false)
                    .putString("theme", theme).commit(), "Could not seed preferences");
            main(() -> {
                ScooterProfiles profiles = new ScooterProfiles(getTargetContext());
                ScooterProfiles.Profile p = profiles.create(NAME, IDENTITY, 0); p.serial = SERIAL; p.mac = MAC;
                profiles.update(p); profiles.select(p.id); fixture = p; OnboardingScreen.markDone(getTargetContext());
            });
            run();
            result.putString("result", "PASS");
        } catch (Throwable failure) {
            result.putString("result", "FAIL"); result.putString("error", String.valueOf(failure));
            StringBuilder trace = new StringBuilder(); for (StackTraceElement e : failure.getStackTrace()) { if (trace.length() > 1500) break; trace.append(e).append(" | "); }
            result.putString("trace", trace.toString());
            if (activity != null) try { screenshot(label + "-failure"); } catch (Throwable ignored) {}
        } finally {
            try { getUiAutomation().setOnAccessibilityEventListener(null); } catch (Throwable ignored) {}
            if (link != null) { link.live = false; link.handler.removeCallbacks(link.pulse); }
            result.putInt("assertions", assertions); result.putStringArrayList("checks", checks); result.putStringArrayList("screenshots", screenshots);
            result.putBoolean("physical_device_tested", false); result.putInt("scooter_mutations", 0);
            if (activity != null) try { main(() -> {
                if (service != null) { set(service.ble, "gatt", null); set(service.ble, "writer", null); set(service.ble, "mutation", null); service.ble.disconnect(); }
                activity.finish(); ScooterService.setUiVisible(false);
                getTargetContext().stopService(new Intent(getTargetContext(), ScooterService.class)); }); } catch (Throwable ignored) {}
            finish("PASS".equals(result.getString("result")) ? 0 : 1, result);
        }
    }

    private void run() throws Exception {
        getUiAutomation().setOnAccessibilityEventListener(event -> {
            if (event.getEventType() != AccessibilityEvent.TYPE_NOTIFICATION_STATE_CHANGED) return;
            if (!getTargetContext().getPackageName().contentEquals(String.valueOf(event.getPackageName()))) return;
            for (CharSequence t : event.getText()) if (t != null) toasts.add(t.toString());
            lastToastMs = SystemClock.uptimeMillis();
        });
        activity = (MainActivity) startActivitySync(new Intent(getTargetContext(), MainActivity.class).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
        await(() -> activity.service() != null && root().getWidth() > 0, "App did not launch", 10000); service = activity.service();
        SystemClock.sleep(800); settle();
        link = new FakeLink(service.ble);
        main(link::attach);
        await(() -> service.ble.ready(), "The synthetic link is not ready", 10000);
        HubTestPages.reach(runner(), activity, "security"); settle();
        MoreScreen more = (MoreScreen) HubTestPages.part(activity, "MoreScreen");
        Switch pinSwitch = (Switch) field(field(more, "pinRow"), "toggle");
        byte[] enableFrame = ScooterCommands.enablePin(true, true, true);
        int enableCmd = enableFrame[3] & 255;
        require(enableCmd != 0x7a && enableCmd != 0x70, "The PIN switch's frame is a read");

        // Security opened while connected as the owner reads the PIN state by itself (owner's Ultra X, Dec 8), once: the
        // switch is usable without Read PIN state. Nothing but the read goes out.
        await(() -> link.count(0x7a) == 1, "Security opened without reading the PIN state", 5000);
        link.pin(0);
        await(() -> service.ble.pinState() != null && Boolean.FALSE.equals(service.ble.pinState().enabled), "The PIN answer was not read", 5000);
        refresh(); refresh();
        main(() -> require(pinSwitch.isEnabled() && !pinSwitch.isChecked(), label + ": the PIN switch is not offered off after Security's own read"));
        require(link.count(0x7a) == 1 && link.count(enableCmd) == 0, label + ": Security read more than once, or wrote: " + link.writes());
        shot(label + "-security-read-on-open");
        checks.add(label + ": Security opened as the owner reads the PIN state once by itself; the switch is usable at once");

        // Stale, one tap: the change waits for Volt's own read; the switch stays tappable (finding 5).
        drainToasts();
        stale();
        int toastsBefore = toasts.size();
        main(pinSwitch::performClick);
        await(() -> link.count(0x7a) == 2 && "pin".equals(service.ble.heldChange()), "A stale tap did not hold the change and read", 5000);
        refresh();
        main(() -> {
            require(pinSwitch.isEnabled(), label + ": the PIN switch is not tappable while its change waits (finding 5)");
            require(((View) field(more, "pinSpinner")).isShown(), label + ": no pending spinner while the change waits");
            require(!((Switch) field(field(more, "proximityRow"), "toggle")).isEnabled(), label + ": the other switch is offered while a change waits");
        });
        shot(label + "-security-held");
        main(pinSwitch::performClick);
        await(() -> service.ble.heldChange() == null, "A second tap did not cancel the waiting change", 3000);
        String cancelled = T.bleResultCancelled();
        main(() -> require(cancelled.equals(service.ble.displayText()), label + ": the cancel says '" + service.ble.displayText() + "'"));
        require(link.count(enableCmd) == 0, label + ": a PIN change was written after a second tap");
        checks.add(label + ": the held PIN switch stays tappable; a second tap cancels it, nothing sent");

        // Held again on the read still on its way; it times out: the controller's words are shown (finding 4). No wait
        // for the toasts here: the read from the first tap is still on its way.
        main(pinSwitch::performClick);
        await(() -> "pin".equals(service.ble.heldChange()), "The third tap did not hold", 3000);
        require(link.count(0x7a) == 2, label + ": a read on its way was asked again");
        String missing = T.blePinStatusMissing();
        await(() -> service.ble.heldChange() == null, "The read's timeout did not end the wait", 9000);
        main(() -> require(missing.equals(service.ble.displayText()), label + ": the timeout says '" + service.ble.displayText() + "'"));
        await(() -> field(service.ble, "heldOutcome") == null, "Security did not take the timeout's words", 3000);
        // Its toast queues behind the taps' own (Android shows one app's toasts one after another): checked below, so the
        // late answer still comes inside its window.
        int timeoutToasts = toastsBefore;
        require(link.count(enableCmd) == 0, label + ": a PIN change was written after a timeout");
        checks.add(label + ": a held change's read timing out shows '" + missing + "' on Security");

        // A retry, then the timed-out read's answer comes late: it is not the retry's (finding 1).
        main(pinSwitch::performClick);
        await(() -> link.count(0x7a) == 3 && "pin".equals(service.ble.heldChange()), "The retry did not read", 5000);
        link.pin(0);
        SystemClock.sleep(600); settle();
        main(() -> require("pin".equals(service.ble.heldChange()) && Boolean.TRUE.equals(field(service.ble, "pinReadPending")),
                label + ": the timed-out read's late answer settled the retry (finding 1)"));
        require(link.count(enableCmd) == 0, label + ": a late answer released a PIN change");
        // The retry's own answer: the PIN is already on (changed elsewhere), so nothing is sent and it says so.
        link.pin(1);
        await(() -> service.ble.heldChange() == null, "The retry's own answer did not release it", 5000);
        String alreadyOn = T.bleAlreadySet(ScooterCommands.find("pin").label()), alreadyOff = T.blePinAlreadyOff();
        main(() -> require(alreadyOn.equals(service.ble.displayText()), label + ": already on says '" + service.ble.displayText() + "'"));
        awaitToast(missing, timeoutToasts, label + ": the read's timeout was silent on Security (finding 4)");
        awaitToast(alreadyOn, timeoutToasts, label + ": the released change's 'already on' was not shown");
        require(link.count(enableCmd) == 0, label + ": a PIN change was written although the PIN was already on");
        checks.add(label + ": a late answer to a timed-out read never settles the retry; its own answer does, and says '" + alreadyOn + "'");

        // Off, already off elsewhere: "already off", never "already set" (finding 2).
        refresh();
        main(() -> require(pinSwitch.isEnabled() && pinSwitch.isChecked(), label + ": the PIN switch is not offered on"));
        drainToasts();
        stale();
        toastsBefore = toasts.size();
        main(pinSwitch::performClick);
        await(() -> link.count(0x7a) == 4 && "pin".equals(service.ble.heldChange()), "Turning off did not hold and read", 5000);
        link.pin(0);
        await(() -> service.ble.heldChange() == null, "The off change was not released", 5000);
        main(() -> require(alreadyOff.equals(service.ble.displayText()) && !String.valueOf(service.ble.displayText()).contains("already set"),
                label + ": already off says '" + service.ble.displayText() + "'"));
        awaitToast(alreadyOff, toastsBefore, label + ": the released change's 'already off' was not shown");
        require(link.count(enableCmd) == 0, label + ": a PIN frame was written");
        shot(label + "-security-already-off");
        checks.add(label + ": turning off a PIN already off says '" + alreadyOff + "'");
        checks.add(label + ": frames Volt wrote (commands): " + link.writes());
    }

    /** Volt's PIN reading is older than its 10 s freshness (BleController.pinFresh). */
    private void stale() {
        main(() -> set(service.ble, "pinStateMs", SystemClock.elapsedRealtime() - 20_000));
    }
    private void refresh() { main(() -> { activity.redraw(); ((MoreScreen) HubTestPages.part(activity, "MoreScreen")).refresh(); }); settle(); }
    /**
     * Android shows one app's toasts one at a time and drops them past a few queued, so a step whose toast is checked
     * starts with the queue empty: no toast shown for 4.5 s (a long one shows 3.5 s, the next right after it).
     */
    private void drainToasts() {
        long end = SystemClock.uptimeMillis() + 40000;
        while (SystemClock.uptimeMillis() < end && SystemClock.uptimeMillis() - lastToastMs < 4500) SystemClock.sleep(200);
    }
    private void awaitToast(String text, int from, String message) {
        // Android shows one app's toasts one at a time (long ones 3.5 s each), so a toast can wait behind several.
        long end = SystemClock.uptimeMillis() + 30000;
        while (SystemClock.uptimeMillis() < end) { for (int i = from; i < toasts.size(); i++) if (toasts.get(i).contains(text)) { assertions++; return; } SystemClock.sleep(50); }
        throw new IllegalStateException(message + " (toasts seen: " + toasts.subList(Math.min(from, toasts.size()), toasts.size()) + ")");
    }

    /** A synthetic authenticated link (RevealMotionValidation's): status and motion pushes, every write acknowledged and recorded; PIN answers only on request. */
    private final class FakeLink {
        final BleController ble;
        final byte[] state = new byte[44];
        final Handler handler = new Handler(Looper.getMainLooper());
        final List<Integer> written = new CopyOnWriteArrayList<>();
        BluetoothGatt gatt; BluetoothGattCharacteristic writer, notifier; BluetoothGattCallback callbacks;
        FakeLink(BleController ble) { this.ble = ble; state[1] = 3; state[2] = 0; state[3] = 1; state[6] = 2; state[7] = 1; state[19] = 3; state[25] = 50; state[31] = 100; state[33] = 0; state[34] = 3; }
        void attach() { try {
            BluetoothDevice device = getTargetContext().getSystemService(BluetoothManager.class).getAdapter().getRemoteDevice(MAC);
            Class<?> unsafeType = Class.forName("sun.misc.Unsafe"); Field unsafe = unsafeType.getDeclaredField("theUnsafe"); unsafe.setAccessible(true);
            gatt = (BluetoothGatt) unsafeType.getMethod("allocateInstance", Class.class).invoke(unsafe.get(null), BluetoothGatt.class);
            Class<?> iface = Class.forName("android.bluetooth.IBluetoothGatt");
            InvocationHandler transport = (proxy, method, a) -> {
                if (method.getDeclaringClass() == Object.class) { if (method.getName().equals("equals")) return proxy == a[0]; if (method.getName().equals("hashCode")) return System.identityHashCode(proxy); return "SecurityFixtureGatt"; }
                if (method.getName().equals("writeCharacteristic")) {
                    if (a != null) for (Object o : a) if (o instanceof byte[] && ((byte[]) o).length > 3) { written.add(((byte[]) o)[3] & 255); break; }
                    set(gatt, "mDeviceBusy", false); handler.postDelayed(() -> callbacks.onCharacteristicWrite(gatt, writer, 0), 10); return 0;
                }
                Class<?> type = method.getReturnType(); return type == int.class ? 0 : type == boolean.class ? false : type == long.class ? 0L : null;
            };
            set(gatt, "mService", Proxy.newProxyInstance(iface.getClassLoader(), new Class<?>[]{iface}, transport));
            set(gatt, "mClientRegistered", true); set(gatt, "mDeviceBusy", false); set(gatt, "mDeviceBusyLock", new Object()); set(gatt, "mStateLock", new Object()); set(gatt, "mDevice", device); set(gatt, "mServices", new CopyOnWriteArrayList<BluetoothGattService>());
            BluetoothGattService gattService = new BluetoothGattService(BleController.SERVICE, BluetoothGattService.SERVICE_TYPE_PRIMARY); set(gattService, "mDevice", device);
            writer = new BluetoothGattCharacteristic(BleController.WRITE, BluetoothGattCharacteristic.PROPERTY_WRITE, BluetoothGattCharacteristic.PERMISSION_WRITE);
            notifier = new BluetoothGattCharacteristic(BleController.NOTIFY, BluetoothGattCharacteristic.PROPERTY_NOTIFY, 0); gattService.addCharacteristic(writer); gattService.addCharacteristic(notifier);
            callbacks = (BluetoothGattCallback) field(ble, "callbacks"); set(ble, "profile", fixture); set(ble, "gatt", gatt); set(ble, "writer", writer); set(ble, "serial", fixture.serial);
            set(ble, "authenticated", true); set(ble, "discovered", true); set(ble, "subscribed", true); set(ble, "wanted", false); set(ble, "state", BleController.State.READY);
            pulse.run();
        } catch (Exception error) { throw new IllegalStateException("Synthetic GATT unavailable; relax hidden_api_policy on the disposable emulator", error); } }
        volatile boolean live = true;
        /** A parked scooter's pushes every 2 s, as a real one sends them (BleController.ready wants a status from the last 7 s). */
        final Runnable pulse = new Runnable() { @Override public void run() {
            if (!live) return;
            notifyPacket(0x70, 0, state); notifyPacket(0x91, 0, new byte[]{0, 0, 0});
            handler.postDelayed(this, 2000);
        } };
        /** A PIN answer (0x7a, status 0): on or off, with a synthetic PIN set. */
        void pin(int enabled) { notifyPacket(0x7a, 0, new byte[]{(byte) enabled, 1, 2, 3, 4}); SystemClock.sleep(150); waitForIdleSync(); }
        int count(int cmd) { int n = 0; for (int c : written) if (c == cmd) n++; return n; }
        List<Integer> writes() { return new ArrayList<>(written); }
        void notifyPacket(int cmd, int status, byte[] payload) {
            byte[] packet = new byte[payload.length + 9]; packet[0] = 0x55; packet[1] = (byte) 0xaa; packet[3] = (byte) cmd; packet[4] = (byte) (payload.length + 1); packet[5] = (byte) status;
            System.arraycopy(payload, 0, packet, 6, payload.length); int sum = 0; for (int i = 0; i < packet.length - 3; i++) sum += packet[i] & 255;
            packet[packet.length - 3] = (byte) sum; packet[packet.length - 2] = (byte) 0xfe; packet[packet.length - 1] = (byte) 0xfd;
            handler.postDelayed(() -> callbacks.onCharacteristicChanged(gatt, notifier, packet), 10);
        }
    }

    // ---- Plumbing (ScooterOffValidation's) ---------------------------------------------------------------------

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
    private File dir() { File d = new File(getTargetContext().getExternalFilesDir(null), "security-hold-validation"); d.mkdirs(); return d; }
    private void shot(String name) throws Exception { settle(); SystemClock.sleep(400); waitForIdleSync(); screenshot(name); }
    private void screenshot(String name) throws Exception {
        File file = new File(dir(), name + ".png"); Bitmap bitmap = getUiAutomation().takeScreenshot(); require(bitmap != null, "Screenshot unavailable");
        try (FileOutputStream out = new FileOutputStream(file)) { bitmap.compress(Bitmap.CompressFormat.PNG, 100, out); } finally { bitmap.recycle(); }
        screenshots.add(file.getAbsolutePath()); TextCensus.write(runner(), file);
    }
    private SharedPreferences settings() { return prefs("app_settings"); }
    private SharedPreferences prefs(String name) { return getTargetContext().getSharedPreferences(name, Context.MODE_PRIVATE); }
    private View root() { return (View) field(activity, "root"); }
    private void settle() { waitForIdleSync(); SystemClock.sleep(160); waitForIdleSync(); }
    private void await(BooleanSupplier condition, String message, long timeoutMs) {
        long end = SystemClock.uptimeMillis() + timeoutMs;
        while (SystemClock.uptimeMillis() < end) { AtomicReference<Boolean> ready = new AtomicReference<>(); main(() -> ready.set(condition.getAsBoolean())); if (Boolean.TRUE.equals(ready.get())) { assertions++; return; } SystemClock.sleep(40); }
        throw new IllegalStateException(label + ": " + message);
    }
    private void main(Runnable action) {
        AtomicReference<Throwable> failure = new AtomicReference<>();
        runOnMainSync(() -> { try { action.run(); } catch (Throwable error) { failure.set(error); } });
        if (failure.get() != null) throw new IllegalStateException(failure.get().getMessage(), failure.get());
    }
    private void require(boolean ok, String message) { assertions++; if (!ok) throw new IllegalStateException(message); }
    private static Field findField(Object target, String name) throws NoSuchFieldException {
        Class<?> type = target.getClass();
        while (type != null) { try { Field f = type.getDeclaredField(name); f.setAccessible(true); return f; } catch (NoSuchFieldException missing) { type = type.getSuperclass(); } }
        throw new NoSuchFieldException(name);
    }
    private static Object field(Object target, String name) {
        try { return findField(target, name).get(target); } catch (Exception error) { throw new IllegalStateException("Field " + name, error); }
    }
    private static void set(Object target, String name, Object value) {
        try { findField(target, name).set(target, value); } catch (Exception error) { throw new IllegalStateException("Field " + name, error); }
    }
    private static Object invoke(Object target, String name, Class<?>[] types, Object... values) {
        try { Class<?> type = target.getClass(); Method method = null;
            while (type != null && method == null) { try { method = type.getDeclaredMethod(name, types); } catch (NoSuchMethodException missing) { type = type.getSuperclass(); } }
            if (method == null) throw new NoSuchMethodException(name);
            method.setAccessible(true); return method.invoke(target, values); }
        catch (java.lang.reflect.InvocationTargetException thrown) { throw new IllegalStateException("Method " + name + ": " + thrown.getCause(), thrown.getCause()); }
        catch (Exception error) { throw new IllegalStateException("Method " + name, error); }
    }
}
