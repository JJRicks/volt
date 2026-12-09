package com.jjricks.volt.tests;

import android.Manifest;
import android.app.Activity;
import android.app.Instrumentation;
import android.bluetooth.BluetoothAdapter;
import android.bluetooth.BluetoothManager;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.content.SharedPreferences;
import android.content.pm.PackageManager;
import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.os.Build;
import android.os.Bundle;
import android.os.SystemClock;
import android.view.View;
import android.view.ViewGroup;
import android.widget.EditText;
import android.widget.TextView;
import java.io.File;
import java.io.FileOutputStream;
import java.lang.reflect.Field;
import java.lang.reflect.Method;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.concurrent.atomic.AtomicReference;
import java.util.function.BooleanSupplier;
import com.jjricks.volt.BleController;
import com.jjricks.volt.ConnectionEventLog;
import com.jjricks.volt.MainActivity;
import com.jjricks.volt.OnboardingScreen;
import com.jjricks.volt.ScooterProfiles;
import com.jjricks.volt.ScooterService;

/**
 * Disposable emulator only: fresh app data, Bluetooth off, Nearby devices granted. #823 r1 F02's Android half, the
 * lost-reply-then-correct chain, through setup's real typed-key page, the real profile store and the real controller's
 * owner-check gate (mayOffer) and refusal (ownerRefused), with each setup key's record read from app_settings' file on
 * disk (setup_key_offer + profile ID, SetupKeyOffers; #972's F01 moved it there so it travels in backups):
 *   - a typed key (the typo) is recorded "made" (never offered) on disk with its profile, and has no made key's record
 *     (no made-key popup);
 *   - the owner check to scooter A ties it to A on disk before anything is queued; the reply is lost (a timeout);
 *   - the rider corrects the typo: the typo's profile stays whole (its key, no address) with its tie, the right key gets
 *     a new profile that setup now points at, never offered, and the typo key is refused at scooter B before any owner
 *     check (the new-key message, no reconnect), while A still gets it;
 *   - the right key goes to A, which holds the typo and refuses it: untied ("offered"); A's refusal of the right key
 *     leaves the typo's tie; correcting again removes the refused key and its record, never the typo;
 *   - a key never offered (the chooser cancelled) is replaced by the next correction, its record gone;
 *   - another profile's owner check (no record) is sent and writes nothing;
 *   - #972 r1 F07: a key whose record can't be written, or whose profile can't be committed, is refused on the typed-key
 *     page: no profile, no record, nothing to send, the page stays;
 *   - #972's F06: a typed key tied to a scooter whose reply was lost, typed again and refused at another scooter, gets
 *     Connect's Set up another way: the tied profile stays whole with its tie, and the same key typed after it is a new
 *     profile with a record of its own, sent to the other scooter.
 * Not reached here: a live BluetoothGatt (NewOwnerKeyTest checks mayOffer is the only way to the owner check), a failed
 * record write and a damaged store (NewOwnerKeyTest), and a real scooter. Nothing reaches a scooter. Synthetic keys only.
 *   -e theme dark|light   -e text_scale 1|1.4   -e label <screen-size label for screenshot names>
 */
public final class TypedKeyOfferValidation extends ValidationInstrumentation {
    /** PATH is setup's route list: since 2.0.8 the ways page (WAYS, 13), after the questions (FIRST_QUESTION 1, KEEP 11, KIT 12). */
    private static final int PATH = 13, IDENTITY = 7, CONNECT = 9, FIRST_QUESTION = 1, KEEP = 11, KIT = 12;
    private static final String TYPO = "0000000000A1", RIGHT = "0000000000A2", AGAIN = "0000000000A3", LAST = "0000000000A4";
    private static final String ELSEWHERE = "This new key went to another scooter first. Turn that scooter on nearby and try again.";
    /** Synthetic scooter addresses: A takes the typo (its reply lost), B is another scooter. */
    private static final String A = "C0:FF:EE:00:01:0A", B = "C0:FF:EE:00:01:0B";
    private static final String STORE = "setup-key-offers", MADE_PREFIX = "made_owner_key", SETUP_PREFIX = "setup_key_offer";
    /** F06: the wrong scooter W the key first went to, and the rider's own scooter R. */
    private static final String W = "C0:FF:EE:00:01:1E", R = "C0:FF:EE:00:01:2E", OTHER_WAY = "Set up another way";
    private MainActivity activity;
    private Instrumentation.ActivityMonitor bluetoothPrompt;
    private int checks, shots;
    private boolean admitted;
    private String theme = "dark", label = "phone";
    private float textScale = 1f;

    @Override public void onCreate(Bundle args) {
        if (args != null) {
            theme = args.getString("theme", "dark"); label = args.getString("label", "phone");
            textScale = Float.parseFloat(args.getString("text_scale", "1"));
        }
        start();
    }

    @Override public void onStart() {
        Bundle result = new Bundle();
        try {
            admit(); admitted = true;
            main(() -> {
                prefs("app_settings").edit().putBoolean("auto_connect", false).putBoolean("background_connection", false)
                        .putString("theme", theme).putFloat("text_scale", textScale).commit();
                prefs("onboarding").edit().putInt("step", PATH).commit();
            });
            activity = (MainActivity) startActivitySync(new Intent(Intent.ACTION_MAIN)
                    .setClass(getTargetContext(), MainActivity.class).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
            await(() -> activity.service() != null && root().hasWindowFocus() && setup() != null, "Setup not ready");
            bluetoothPrompt = addMonitor(new IntentFilter(BluetoothAdapter.ACTION_REQUEST_ENABLE), new Instrumentation.ActivityResult(Activity.RESULT_CANCELED, null), true);
            await(() -> step() == PATH && tag("setup_way_identity") != null, "Setup did not open on the route list");
            writesRefused();
            String typo = lostReplyThenCorrect();
            String right = typoStaysTied(typo);
            String again = refusedCorrectionGoes(typo, right);
            neverOfferedGoes(typo, again);
            anotherWayKeepsTie(typo);
            result.putString("result", "PASS");
        } catch (Throwable error) {
            result.putString("result", "FAIL"); result.putString("error", error.toString()); error.printStackTrace();
        } finally {
            result.putInt("assertions", checks); result.putInt("screenshots", shots); result.putBoolean("physical_device_tested", false);
            if (bluetoothPrompt != null) removeMonitor(bluetoothPrompt);
            if (admitted && activity != null) try {
                main(() -> {
                    ScooterService s = activity.service();
                    if (s != null) {
                        require(field(s.ble, "gatt") == null && field(s.ble, "scanner") == null, "A real transport was started");
                        s.ble.disconnect();
                    }
                    activity.finish(); ScooterService.setUiVisible(false);
                    getTargetContext().stopService(new Intent(getTargetContext(), ScooterService.class));
                });
            } catch (Throwable error) { result.putString("result", "FAIL"); result.putString("cleanup_error", error.toString()); }
            finish("PASS".equals(result.getString("result")) ? 0 : 1, result);
        }
    }

    private void admit() {
        String hardware = Build.HARDWARE.toLowerCase(Locale.ROOT);
        require(hardware.contains("ranchu") || hardware.contains("goldfish") || Build.PRODUCT.startsWith("sdk_gphone"), "Physical device refused");
        require(getTargetContext().checkSelfPermission(Manifest.permission.BLUETOOTH_CONNECT) == PackageManager.PERMISSION_GRANTED
                && getTargetContext().checkSelfPermission(Manifest.permission.BLUETOOTH_SCAN) == PackageManager.PERMISSION_GRANTED,
                "Grant emulator Nearby devices first");
        BluetoothAdapter adapter = getTargetContext().getSystemService(BluetoothManager.class).getAdapter();
        require(adapter != null && !adapter.isEnabled(), "Emulator Bluetooth must stay off");
        for (String name : new String[]{"profiles", "scooter", "app_settings", "onboarding"})
            require(prefs(name).getAll().isEmpty(), "Existing preferences refused");
        File[] files = getTargetContext().getFilesDir().listFiles();
        require(files != null && files.length == 0, "Existing app data refused");
        require(!store().exists(), "An existing setup key record refused");
    }

    /**
     * The typo is saved, recorded never offered, and the owner check to A ties it on disk before anything is queued; the
     * reply never comes (a timeout). The rider goes back and types the right key.
     */
    private String lostReplyThenCorrect() throws Exception {
        saveTypedKey(TYPO);
        String[] typo = new String[1];
        main(() -> {
            List<ScooterProfiles.Profile> all = profiles().all();
            require(all.size() == 1 && TYPO.equals(all.get(0).identity) && all.get(0).mac.isEmpty(), "The typo's profile");
            typo[0] = all.get(0).id;
            require("made".equals(record(typo[0])), "S1: the typed key is not recorded as never offered on disk: " + record(typo[0]));
            require(madeRecords().isEmpty(), "S1: a typed key has a made key's record (it would get the made-key popup)");
            require("typed".equals(all.get(0).keyRoute), "The typed key's route");
            ScooterService s = activity.service();
            if (s.ble.state() != BleController.State.DISCONNECTED) s.ble.disconnect();
            // Another profile's owner check (no record): sent, nothing written.
            set(s.ble, "profile", new ScooterProfiles.Profile("someone-else", "Other", "0000000000B1", 0, "", "", 0));
            require(offer(s, A) && record("someone-else") == null && "made".equals(record(typo[0])), "S8: another profile's owner check was refused or recorded");
            s.ble.disconnect();
            set(s.ble, "profile", profileById(typo[0]));
            require(offer(s, A), "S3: the typo's first owner check was refused");
            require(A.equals(record(typo[0])), "S3: the owner check did not tie the typo to A on disk first: " + record(typo[0]));
            require(((java.util.Collection<?>) field(s.ble, "queue")).isEmpty(), "An owner check was queued with no transport");
            s.ble.disconnect();
        });
        // A4: the reply is lost; the controller's timeout reaches setup's Connect page.
        inject("Timed out", true, ConnectionEventLog.Reason.CONNECT_TIMEOUT);
        await(() -> shown("Timed out") && shown("Try again"), "Connect did not show the timeout");
        main(() -> require(A.equals(record(typo[0])) && profileById(typo[0]).mac.isEmpty(), "A4: the lost reply changed the tie or saved an address"));
        await(() -> shown(OTHER_WAY), "F06: Connect offered no way on for a typed key tied to a scooter that may hold it");
        shot("typo-timed-out");
        backToRoutes();
        changeAnswersKeepsKey(typo[0]);
        saveTypedKey(RIGHT);
        return typo[0];
    }

    /**
     * 2.0.8 setup redesign: after a typed key was sent (the typo, tied to A), the rider goes back through setup's questions
     * and changes an answer, twice: "No, Volt only" ranks a new key first, then "Yes, keep it" ranks the copy routes again.
     * Neither answer touches a key: the typo's profile stays whole with its tie, setup still points at it, no profile or
     * record is added or removed, and the ways page lists every route each time.
     */
    private void changeAnswersKeepsKey(String typo) throws Exception {
        String[] before = new String[1];
        main(() -> before[0] = keyState(typo));
        click("setup_ways_change");
        await(() -> step() == FIRST_QUESTION && tag("setup_have_no") != null, "Change did not open the first question");
        click("setup_have_no");
        await(() -> step() == KEEP && tag("setup_navee_volt_only") != null, "No did not open the NAVEE question");
        click("setup_navee_volt_only");
        await(() -> step() == PATH && tag("setup_remove_from_navee") != null, "Volt only did not open the ways with the warning");
        main(() -> {
            List<String> order = routeOrder();
            require(!order.isEmpty() && "setup_way_new_key".equals(order.get(0)) && order.size() == 8, "Volt only: a new key first, all eight routes: " + order);
            require("new_key".equals(onboarding().getString("path", "")), "Volt only: a new key starts chosen");
            require(before[0].equals(keyState(typo)), "Changing an answer changed a key: " + keyState(typo));
        });
        shot("changed-to-volt-only");
        click("setup_ways_change");
        await(() -> step() == FIRST_QUESTION, "Change did not open the first question again");
        click("setup_have_no");
        await(() -> step() == KEEP && tag("setup_navee_keep") != null, "No did not open the NAVEE question again");
        click("setup_navee_keep");
        await(() -> step() == KIT && tag("setup_show_ways") != null, "Keep did not open the checklist");
        click("setup_show_ways");
        await(() -> step() == PATH && tag("setup_way_identity") != null && tag("setup_remove_from_navee") == null, "Show my ways");
        main(() -> {
            List<String> order = routeOrder();
            require(order.size() == 8 && order.indexOf("setup_way_new_key") > 0 && !"setup_way_new_key".equals(order.get(0)),
                    "Keep: the new key is not first: " + order);
            require(!"new_key".equals(onboarding().getString("path", "")), "Keep: a new key is still chosen");
            require(before[0].equals(keyState(typo)), "Changing the answer back changed a key: " + keyState(typo));
        });
    }

    /** Every profile's key, address and setup record, and what setup points at: what an answer must never change. */
    private String keyState(String typo) {
        StringBuilder out = new StringBuilder();
        for (ScooterProfiles.Profile p : profiles().all()) out.append(p.id).append('=').append(p.identity).append('/').append(p.mac).append('/').append(record(p.id)).append(';');
        return out.append(" profile=").append(onboarding().getString("profile_id", "")).append(" created=")
                .append(onboarding().getString("created_profile_id", "")).append(" typo=").append(record(typo)).toString();
    }

    /** The ways page's route cards, top to bottom (their tags). */
    private List<String> routeOrder() {
        List<String> out = new ArrayList<>();
        collect(root(), out);
        return out;
    }

    private static void collect(View v, List<String> out) {
        Object t = v.getTag();
        if (t instanceof String && ((String) t).startsWith("setup_way_")) out.add((String) t);
        if (v instanceof ViewGroup) for (int i = 0; i < ((ViewGroup) v).getChildCount(); i++) collect(((ViewGroup) v).getChildAt(i), out);
    }

    /** C2: the typo's profile stays whole and tied; the right key is a new, never-offered profile setup points at. */
    private String typoStaysTied(String typo) throws Exception {
        String[] right = new String[1];
        main(() -> {
            List<ScooterProfiles.Profile> all = profiles().all();
            ScooterProfiles.Profile kept = profileById(typo);
            require(kept != null && TYPO.equals(kept.identity) && kept.mac.isEmpty(), "C2: correcting the typo deleted a key scooter A may hold");
            require(A.equals(record(typo)), "C2: the typo's tie went");
            require(all.size() == 2, "C2: " + all.size() + " profiles after the correction");
            ScooterProfiles.Profile now = profiles().active();
            require(now != null && RIGHT.equals(now.identity) && !now.id.equals(typo), "C2: the right key is not the active scooter");
            right[0] = now.id;
            require(right[0].equals(onboarding().getString("created_profile_id", "")) && right[0].equals(onboarding().getString("profile_id", "")),
                    "C2: setup does not point at the right key");
            require("made".equals(record(right[0])), "C2: the right key is not recorded as never offered");
            require(madeRecords().isEmpty(), "C2: a made key's record appeared (made-key popup)");
        });
        shot("corrected-connect");
        main(() -> {
            ScooterProfiles.Profile kept = profileById(typo);
            // S6: the typo goes to no other scooter while tied to A; A still gets it.
            ScooterService s = activity.service();
            s.ble.disconnect(); set(s.ble, "profile", kept); set(s.ble, "wanted", true);
            require(!offer(s, B), "S6: the typo went to a second scooter while tied to A");
            require(ELSEWHERE.equals(s.ble.message()) && !(Boolean) field(s.ble, "wanted"), "S6: the refusal's message or reconnect: " + s.ble.message());
            require(A.equals(record(typo)) && ((java.util.Collection<?>) field(s.ble, "queue")).isEmpty(), "S6: B changed the tie or got a frame");
            s.ble.disconnect(); set(s.ble, "profile", kept);
            require(offer(s, A) && A.equals(record(typo)), "S5: A, which may hold the typo, was refused it");
            s.ble.disconnect();
        });
        return right[0];
    }

    /**
     * C8: the right key goes to A, which holds the typo and refuses it: untied. The next correction removes it and its
     * record, and the typo stays.
     */
    private String refusedCorrectionGoes(String typo, String right) throws Exception {
        drive(s -> {
            require(offer(s, A) && A.equals(record(right)), "C8: the right key's owner check to A");
            invoke(s.ble, "ownerRefused", new Class<?>[]{String.class, int.class}, B, 1);
        });
        main(() -> require(A.equals(record(right)), "A3: another scooter's refusal untied the right key"));
        drive(s -> {
            require(offer(s, A), "C8: the right key's owner check to A again");
            invoke(s.ble, "ownerRefused", new Class<?>[]{String.class, int.class}, A, 1);
        });
        main(() -> {
            require("offered".equals(record(right)), "A2: A's refusal did not untie the right key: " + record(right));
            require(A.equals(record(typo)), "A2: A's refusal of the right key untied the typo");
        });
        await(() -> shown("Try again"), "Connect did not show the refusal");
        shot("right-key-refused");
        backToRoutes();
        saveTypedKey(AGAIN);
        String[] again = new String[1];
        main(() -> {
            require(profileById(right) == null && record(right) == null, "C3: the refused key or its record stayed");
            ScooterProfiles.Profile kept = profileById(typo);
            require(kept != null && TYPO.equals(kept.identity) && A.equals(record(typo)), "C3: the typo went with the refused key");
            ScooterProfiles.Profile now = profiles().active();
            require(now != null && AGAIN.equals(now.identity) && "made".equals(record(now.id)) && profiles().all().size() == 2, "C3: the new key");
            again[0] = now.id;
        });
        return again[0];
    }

    /** C1: a key never offered (the chooser cancelled) is replaced by the next correction, with its record. */
    private void neverOfferedGoes(String typo, String again) throws Exception {
        backToRoutes();
        saveTypedKey(LAST);
        main(() -> {
            require(profileById(again) == null && record(again) == null, "C1: a never-offered key or its record stayed");
            require(profileById(typo) != null && A.equals(record(typo)), "C1: the typo went");
            List<ScooterProfiles.Profile> all = profiles().all();
            require(all.size() == 2 && LAST.equals(profiles().active().identity), "C1: " + all.size() + " profiles");
            require(madeRecords().isEmpty(), "No made key's record at the end");
            Map<String, String> disk = records();
            require(disk.size() == 2 && A.equals(disk.get(MADE_PREFIX + typo)) && "made".equals(disk.get(MADE_PREFIX + profiles().active().id)),
                    "The store on disk holds the typo's tie and the last key only: " + disk.keySet().size());
        });
        shot("last-key");
    }

    /**
     * #972's F06: the last key goes to the wrong scooter W and the reply is lost (tied to W). Typed again, it reuses that
     * profile, and the rider's own scooter R is refused before any owner check ("went to another scooter first"), with
     * Set up another way under it. That keeps the W profile, key and tie, and the same key typed after it is a new profile
     * whose own record ties it to R. Nothing is released or deleted.
     */
    private void anotherWayKeepsTie(String typo) throws Exception {
        String[] wrong = new String[1];
        main(() -> {
            wrong[0] = profiles().active().id;
            require(!shown(OTHER_WAY), "F06: the way on showed before any attempt");
        });
        drive(s -> require(offer(s, W) && W.equals(record(wrong[0])), "F06: the owner check to W ties the key to it"));
        inject("Timed out", true, ConnectionEventLog.Reason.CONNECT_TIMEOUT);
        await(() -> shown("Timed out"), "F06: Connect did not show the lost reply");
        backToRoutes();
        saveTypedKey(LAST);
        main(() -> require(wrong[0].equals(profiles().active().id) && profiles().all().size() == 2, "F06: the same key typed again did not reuse its profile"));
        drive(s -> require(!offer(s, R), "F06: the key tied to W went to R"));
        await(() -> shown(ELSEWHERE) && shown(OTHER_WAY), "F06: Connect showed no way on after the tied-elsewhere stop");
        main(() -> require(W.equals(record(wrong[0])), "F06: the stop at R changed the tie"));
        shot("tied-elsewhere-other-way");
        clickText(OTHER_WAY);
        await(() -> step() == PATH && tag("setup_way_identity") != null, "F06: Set up another way did not reach the routes");
        main(() -> {
            ScooterProfiles.Profile kept = profileById(wrong[0]);
            require(kept != null && LAST.equals(kept.identity) && kept.mac.isEmpty() && W.equals(record(wrong[0])), "F06: the profile W may hold lost its key or tie");
            require(onboarding().getString("created_profile_id", "").isEmpty() && onboarding().getString("profile_id", "").isEmpty(), "F06: setup still points at the tied profile");
        });
        saveTypedKey(LAST);
        main(() -> {
            ScooterProfiles.Profile now = profiles().active();
            require(now != null && LAST.equals(now.identity) && !now.id.equals(wrong[0]) && "made".equals(record(now.id)), "F06: the key typed next is not a new, never-offered profile");
            require(profiles().all().size() == 3 && profileById(wrong[0]) != null && profileById(typo) != null, "F06: " + profiles().all().size() + " profiles");
            require(now.id.equals(onboarding().getString("created_profile_id", "")), "F06: setup does not point at the new profile");
        });
        drive(s -> require(offer(s, R) && R.equals(record(profiles().active().id)), "F06: the new profile's owner check to R"));
        main(() -> {
            require(W.equals(record(wrong[0])) && A.equals(record(typo)), "F06: the other ties moved");
            require(madeRecords().isEmpty(), "F06: a made key's record appeared");
            ScooterService s = activity.service();
            s.ble.disconnect(); set(s.ble, "profile", profileById(wrong[0]));
            require(!offer(s, R) && W.equals(record(wrong[0])), "F06: the W profile went to R");
            s.ble.disconnect();
        });
    }

    /**
     * F07: Save refuses a key it can't make durable. The record can't be written (a folder where its temporary file
     * goes), then the profile can't be committed (the profiles store's commit() fails): each time the page stays on the
     * typed-key page, no profile and no record are left, and nothing is selected to send.
     */
    private void writesRefused() throws Exception {
        // app_settings can't be written: its folder is read-only, so SharedPreferences' commit() fails (as a full disk).
        File folder = appSettingsFile().getParentFile();
        require(folder.isDirectory() && folder.setWritable(false, false) && !folder.canWrite(), "The preferences folder made read-only");
        try {
            typeKey(TYPO);
            clickText("Save and continue");
            SystemClock.sleep(400); waitForIdleSync();
            main(() -> {
                require(step() == IDENTITY && profiles().all().isEmpty(), "F07: a key whose record couldn't be saved was saved anyway");
                require(records().isEmpty(), "F07: a record was left");
            });
        } finally { require(folder.setWritable(true, true) && folder.canWrite(), "The preferences folder writable again"); }
        Object real = field(profiles(), "prefs");
        main(() -> set(profiles(), "prefs", failingCommits((SharedPreferences) real)));
        try {
            clickText("Save and continue");
            SystemClock.sleep(400); waitForIdleSync();
            main(() -> {
                require(step() == IDENTITY && profiles().all().isEmpty(), "F07: a key whose profile couldn't be committed was kept");
                require(records().isEmpty(), "F07: the record of a profile that couldn't be saved stayed");
                require(onboarding().getString("created_profile_id", "").isEmpty(), "F07: setup points at a profile that couldn't be saved");
            });
        } finally { main(() -> set(profiles(), "prefs", real)); }
        shot("save-refused");
        main(() -> setup().back());
        await(() -> step() == PATH && tag("setup_way_identity") != null, "Back from the typed-key page");
    }

    /** The profiles store with every commit() failing (as a full disk does); apply() and reads as the real one. */
    private static SharedPreferences failingCommits(SharedPreferences real) {
        return (SharedPreferences) java.lang.reflect.Proxy.newProxyInstance(SharedPreferences.class.getClassLoader(), new Class<?>[]{SharedPreferences.class},
                (proxy, method, args) -> {
                    Object out = method.invoke(real, args);
                    if (!method.getName().equals("edit")) return out;
                    SharedPreferences.Editor editor = (SharedPreferences.Editor) out;
                    return java.lang.reflect.Proxy.newProxyInstance(SharedPreferences.Editor.class.getClassLoader(), new Class<?>[]{SharedPreferences.Editor.class},
                            (p2, m2, a2) -> {
                                if (m2.getName().equals("commit")) { editor.apply(); return false; }
                                Object r = m2.invoke(editor, a2);
                                return r == editor ? p2 : r;
                            });
                });
    }

    private void typeKey(String key) {
        click("setup_way_identity"); clickText("Continue");
        await(() -> step() == IDENTITY && shown("Save and continue"), "The typed-key page did not open");
        main(() -> {
            EditText identity = (EditText) field(setup(), "identityField");
            require(identity != null && identity.isShown(), "Typed-key field missing");
            identity.setText(key);
        });
    }

    // ---------------------------------------------------------------- helpers (as NewOwnerKeyValidation's)

    private void saveTypedKey(String key) {
        typeKey(key);
        clickText("Save and continue");
        await(() -> step() == CONNECT, "Saving a typed key did not reach Connect");
    }

    private void backToRoutes() {
        for (int i = 0; i < 3; i++) {
            AtomicReference<Integer> now = new AtomicReference<>();
            main(() -> now.set(step()));
            if (now.get() == PATH) break;
            main(() -> setup().back());
            int before = now.get();
            await(() -> step() != before, "Back did not move from step " + before);
        }
        await(() -> step() == PATH && tag("setup_way_identity") != null, "Back did not reach the routes");
    }

    /** The real controller's failure path, as a finished owner check or timeout reaches it, then a setup refresh. */
    private void inject(String message, boolean retry, ConnectionEventLog.Reason reason) {
        drive(s -> {
            Method failed = BleController.class.getDeclaredMethod("failed", String.class, boolean.class, ConnectionEventLog.Reason.class, int.class);
            failed.setAccessible(true); failed.invoke(s.ble, message, retry, reason, -1);
        });
    }

    /** A setup connection attempt on the active profile that the real controller ends with call, then a setup refresh. */
    private void drive(Step call) {
        main(() -> {
            ScooterService s = activity.service();
            onboarding().edit().putBoolean("connect_tried", true).remove("connect_requested").commit();
            if (s.ble.state() != BleController.State.DISCONNECTED) s.ble.disconnect();
            set(s.ble, "profile", profiles().active()); set(s.ble, "wanted", true);
            set(s.ble, "state", BleController.State.AUTHENTICATING);
            call.run(s);
            if (s.ble.state() != BleController.State.DISCONNECTED) s.ble.disconnect();
            setup().refresh();
        });
        waitForIdleSync();
    }
    private interface Step { void run(ScooterService s) throws Exception; }

    private static boolean offer(ScooterService s, String address) {
        return (Boolean) invoke(s.ble, "mayOffer", new Class<?>[]{String.class}, address);
    }

    private File store() { return new File(getTargetContext().getNoBackupFilesDir(), STORE); }

    private File appSettingsFile() { return new File(new File(getTargetContext().getDataDir(), "shared_prefs"), "app_settings.xml"); }

    /**
     * The setup keys' records as app_settings' file on disk holds them (never the process's memory), keyed as NewOwnerKey
     * names them (made_owner_key + profile ID), so every check reads the same names as before the move.
     */
    private Map<String, String> records() {
        Map<String, String> out = new HashMap<>();
        if (!appSettingsFile().isFile()) return out;
        try {
            String xml = new String(Files.readAllBytes(appSettingsFile().toPath()), StandardCharsets.UTF_8);
            java.util.regex.Matcher m = java.util.regex.Pattern.compile("<string name=\"" + SETUP_PREFIX + "([^\"]+)\">([^<]*)</string>").matcher(xml);
            while (m.find()) out.put(MADE_PREFIX + m.group(1), m.group(2));
        } catch (java.io.IOException unreadable) { throw new AssertionError(unreadable); }
        return out;
    }
    private String record(String profileId) { return records().get(MADE_PREFIX + profileId); }
    /** Made keys' records in app_settings: none of these keys may have one. */
    private Map<String, ?> madeRecords() {
        Map<String, Object> out = new HashMap<>();
        for (Map.Entry<String, ?> e : prefs("app_settings").getAll().entrySet()) if (e.getKey().startsWith(MADE_PREFIX)) out.put(e.getKey(), e.getValue());
        return out;
    }

    private void shot(String state) throws Exception {
        SystemClock.sleep(350); waitForIdleSync();
        AtomicReference<Bitmap> image = new AtomicReference<>();
        main(() -> {
            View window = root();
            Bitmap drawn = Bitmap.createBitmap(window.getWidth(), window.getHeight(), Bitmap.Config.ARGB_8888);
            window.draw(new Canvas(drawn)); image.set(drawn);
        });
        File dir = new File(getTargetContext().getExternalFilesDir(null), "typed-key-offer-validation");
        require(dir.mkdirs() || dir.isDirectory(), "Screenshot directory");
        File file = new File(dir, label + "-" + theme + "-" + state + ".png");
        try (FileOutputStream out = new FileOutputStream(file)) { image.get().compress(Bitmap.CompressFormat.PNG, 100, out); }
        finally { image.get().recycle(); }
        main(() -> TextCensus.write(this, file));
        shots++;
    }

    private OnboardingScreen setup() { return (OnboardingScreen) field(activity, "onboarding"); }
    private int step() { OnboardingScreen s = setup(); return s == null ? -1 : (Integer) field(s, "step"); }
    private ScooterProfiles profiles() { return activity.service().profiles; }
    private ScooterProfiles.Profile profileById(String id) { for (ScooterProfiles.Profile p : profiles().all()) if (p.id.equals(id)) return p; return null; }
    private SharedPreferences onboarding() { return prefs("onboarding"); }
    private View root() { return activity.getWindow().getDecorView(); }
    private View tag(String tag) { return root().findViewWithTag(tag); }
    private boolean shown(String value) { TextView v = text(root(), value); return v != null && v.isShown() && v.getWidth() > 0; }
    private void click(String tag) { main(() -> { View view = tag(tag); require(view != null, "Missing " + tag); view.performClick(); }); waitForIdleSync(); }
    private void clickText(String value) {
        main(() -> { TextView view = text(root(), value); require(view != null && view.isShown() && view.isEnabled(), "Missing or disabled: " + value); view.performClick(); });
        waitForIdleSync();
    }
    private static TextView text(View root, String text) {
        if (root instanceof TextView && ((TextView) root).getText().toString().equals(text)) return (TextView) root;
        if (root instanceof ViewGroup) for (int i = 0; i < ((ViewGroup) root).getChildCount(); i++) { TextView found = text(((ViewGroup) root).getChildAt(i), text); if (found != null) return found; }
        return null;
    }
    private SharedPreferences prefs(String name) { return getTargetContext().getSharedPreferences(name, Context.MODE_PRIVATE); }
    private void require(boolean good, String message) { checks++; if (!good) throw new AssertionError(message); }
    private interface Action { void run() throws Exception; }
    private void main(Action action) {
        AtomicReference<Throwable> error = new AtomicReference<>();
        runOnMainSync(() -> { try { action.run(); } catch (Throwable e) { error.set(e); } });
        if (error.get() != null) throw new AssertionError(error.get());
    }
    private void await(BooleanSupplier condition, String message) {
        long until = SystemClock.elapsedRealtime() + 10000;
        while (SystemClock.elapsedRealtime() < until) {
            AtomicReference<Boolean> ready = new AtomicReference<>();
            main(() -> ready.set(condition.getAsBoolean()));
            if (ready.get()) return;
            SystemClock.sleep(80);
        }
        throw new AssertionError(message);
    }
    private static Object field(Object target, String name) {
        try { Field f = target.getClass().getDeclaredField(name); f.setAccessible(true); return f.get(target); }
        catch (Exception error) { throw new IllegalStateException(error); }
    }
    private static void set(Object target, String name, Object value) {
        try { Field f = target.getClass().getDeclaredField(name); f.setAccessible(true); f.set(target, value); }
        catch (Exception error) { throw new IllegalStateException(error); }
    }
    private static Object invoke(Object target, String name, Class<?>[] types, Object... args) {
        try { Method m = target.getClass().getDeclaredMethod(name, types); m.setAccessible(true); return m.invoke(target, args); }
        catch (Exception error) { throw new IllegalStateException(error); }
    }
}
