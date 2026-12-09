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
import android.view.accessibility.AccessibilityNodeInfo;
import android.widget.EditText;
import android.widget.TextView;
import java.io.File;
import java.io.FileOutputStream;
import java.lang.reflect.Field;
import java.lang.reflect.Method;
import java.util.ArrayList;
import java.util.List;
import java.util.Locale;
import java.util.concurrent.atomic.AtomicReference;
import java.util.function.BooleanSupplier;
import com.jjricks.volt.BleController;
import com.jjricks.volt.ConnectionEventLog;
import com.jjricks.volt.MainActivity;
import com.jjricks.volt.OnboardingScreen;
import com.jjricks.volt.ScooterProfiles;
import com.jjricks.volt.ScooterService;

/**
 * Disposable emulator only: fresh app data, Bluetooth off, Nearby devices granted. Setup's "Make a new owner key" route
 * through the real screens and stores, under the rule that setup never deletes a made key once any scooter was offered it:
 *   - the route list (the new route second, after the recommended one) and the new-key page, which makes nothing;
 *   - the new-key page's Continue: disabled until "Scooter isn't in the NAVEE app" is ticked (the parked tick alone
 *     never enables it), enabled at once when it is, disabled again when it is unticked, and remembered with setup's
 *     progress; the link under the NAVEE note ("Already in the NAVEE app? Copy its key instead", or its short rung where
 *     the full line doesn't fit one line), ticked or not, chooses Chrome/USB and opens Before you start, whose Back
 *     returns to the routes with Chrome/USB selected;
 *   - Continue makes one owner key of NAVEE's shape, on disk with its record ("made", in app_settings) and setup's
 *     pointer to it before Connect, and reaching Connect alone ties it to no scooter; Back + Continue reuses it;
 *   - a key never offered (no owner check went out, as when the chooser is cancelled) may be replaced by a typed key,
 *     and Import drops one too, with its record and setup's pointers;
 *   - the real controller's owner-check gate (mayOffer) ties the made key to the first scooter offered it, on disk,
 *     before any owner check is queued, and never for another profile's owner check; with no saved address a retry
 *     scans for the chooser (no direct reconnect), picking the tied scooter again sends the key, and the tie never
 *     blocks a typed key's setup of it (hardwareMatch); once a scooter address is saved, another profile's saved
 *     scooter is still refused first and the owner check goes to a new address (a repaired scooter), the record kept;
 *   - offered to a second scooter while tied, the key is refused before the owner check: nothing queued, no
 *     reconnect, and the new message fully on screen above Try again (rendered with the couldn't-save message too);
 *   - the owner check's rejection, through the real controller's ownerRefused: another scooter's leaves the tie; the
 *     tied scooter's unties it and keeps the key, shows the refusal on screen without scrolling, and "Set up another
 *     way" keeps the key; the new route then reuses it;
 *   - a timeout keeps the key and hides "Set up another way"; a typed key saved afterwards leaves the made key in
 *     place, and returning to the new-key route reuses the made key and drops the typed one;
 *   - Import an owner setup file after a made key offers the file picker, not the made key as an imported file, keeps
 *     an offered key with setup's pointers to it cleared, never renames it with a pending typed name, and the name
 *     goes to the imported profile (onOwnerImported);
 *   - a typed key a scooter accepted (its address saved) is never removed by Make a new owner key;
 *   - the done page's heading, then the backup note above Back up Volt, all fully on screen without scrolling, above Go to Home;
 *   - a real Scooters & setup keys backup of this phone holds the made key's record and none of setup's pointers, and a
 *     merge of it onto a phone whose record says "made" plans the backup's "offered" (never loosened);
 *   - a service bind of 4 s or more (#491 review): Go to Home waits, disabled, and TalkBack hears "Go to Home, starting";
 *     after the wait setup finishes and leaves the popup to Home (made_key_owed, on disk), which shows it once the
 *     service is back; Done there, after its wait, clears the record and the popup stays gone.
 * Not reached here: a live BluetoothGatt (authenticate() reads the link's address; NewOwnerKeyTest checks that mayOffer
 * comes first and is the only way to the owner check), a failed tie write (NewOwnerKeyTest), and a real Try again's
 * connect (Bluetooth stays off). Nothing reaches a scooter. The done page is entered directly once the profile has the scooter address a real
 * binding saves (FirstConnectionValidation covers the binding itself). Synthetic identities only; none is printed.
 *   -e theme dark|light   -e text_scale 1|1.4   -e label <screen-size label for screenshot names>
 */
public final class NewOwnerKeyValidation extends ValidationInstrumentation {
    /** PATH is setup's route list: since 2.0.8 the ways page (WAYS, 13), after the questions (FIRST_QUESTION 1, KEEP 11). */
    private static final int PATH = 13, IMPORT = 6, IDENTITY = 7, CONNECT = 9, DONE = 10, FIRST_QUESTION = 1, KEEP = 11;
    private static final int PREPARE = 2;
    private static final String COPY_INSTEAD = "onboarding_new_copy_instead";
    private static final String COPY_FULL = "Already in the NAVEE app? Copy its key instead", COPY_SHORT = "In the NAVEE app? Copy its key";
    private static final String PARKED = "Scooter parked and powered on";
    private static final String NEW_ROUTE = "setup_way_new_key";
    private static final String UNOWNED = "Scooter isn't in the NAVEE app";
    private static final String REFUSED = "This scooter already has an owner, so it refused the new key. Remove it from the NAVEE app and try again, or set up another way.";
    private static final String OTHER_WAY = "Set up another way";
    private static final String DONE_NOTE = "Volt made this scooter's owner key, and it's only on this phone. Back up Volt so you can set it up on another phone.";
    private static final String TYPED_KEY = "000000000000";
    private static final String ELSEWHERE = "This new key went to another scooter first. Turn that scooter on nearby and try again.";
    private static final String UNSAVED = "Couldn't save setup, so Volt didn't send the new key. Free up some storage and try again.";
    /** Synthetic scooter addresses: A is offered the made key first, B is another scooter. */
    private static final String A = "C0:FF:EE:00:00:0A", B = "C0:FF:EE:00:00:0B";
    /** D: a scooter saved under another profile. MOVED: A's scooter at a new address after a repair. */
    private static final String D = "C0:FF:EE:00:00:0D", MOVED = "C0:FF:EE:00:00:AD";
    private static final char[] BACKUP_PASSWORD = "synthetic harness password".toCharArray();
    private static final String PENDING = "Imported pending name";
    private MainActivity activity;
    private ActivityMonitor bluetoothPrompt;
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
                prefs("onboarding").edit().putInt("step", FIRST_QUESTION).commit();
            });
            activity = (MainActivity) startActivitySync(new Intent(Intent.ACTION_MAIN)
                    .setClass(getTargetContext(), MainActivity.class).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
            await(() -> activity.service() != null && root().hasWindowFocus() && setup() != null, "Setup not ready");
            // After launch: an IntentFilter monitor may also match the explicit launch intent and block it.
            bluetoothPrompt = addMonitor(new IntentFilter(BluetoothAdapter.ACTION_REQUEST_ENABLE), new ActivityResult(Activity.RESULT_CANCELED, null), true);
            routeList();
            heldRefusesMadeKey();
            String[] made = makeAndReuse();
            neverOfferedMayGo(made[0]);
            String dropped = importDropsNeverOffered();
            String[] key = offeredAtTransport(dropped);
            elsewhereRefused(key);
            refusalKeeps(key);
            timeoutKeeps(key);
            importAfterMadeKey(key[0]);
            acceptedTypedKept(key[0]);
            doneNote(key[0]);
            backupCarriesRecord(key[0]);
            slowBind(key[0]);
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
    }

    /**
     * 2.0.8: setup asks first. "No, this is my first time", then "No, Volt only" ranks the new route first, with the warning
     * to remove the scooter from the NAVEE app; every other route is listed below. Choosing it makes nothing until the
     * new-key page's Continue.
     */
    private void routeList() throws Exception {
        await(() -> step() == FIRST_QUESTION && tag("setup_have_no") != null, "Setup did not open on its first question");
        main(() -> require(profiles().all().isEmpty(), "A question made a key"));
        shot("question-have");
        click("setup_have_no");
        await(() -> step() == KEEP && tag("setup_navee_volt_only") != null, "No did not open the NAVEE question");
        shot("question-navee");
        click("setup_navee_volt_only");
        await(() -> step() == PATH && tag(NEW_ROUTE) != null && tag("setup_remove_from_navee") != null, "Volt only did not open the ways");
        main(() -> {
            List<String> order = new ArrayList<>(); routes(root(), order);
            require(order.size() == 8 && NEW_ROUTE.equals(order.get(0)), "The new route is not first after No, Volt only: " + order);
            require(checked(tag(NEW_ROUTE)) && profiles().all().isEmpty(), "Volt only: the new route starts chosen, and nothing is made");
            require(top(tag("setup_remove_from_navee")) < top(tag(NEW_ROUTE)), "The remove-from-NAVEE warning is not above the new route");
            View option = tag(NEW_ROUTE);
            require(text(option, "Make a new owner key") != null && text(option, "Not in the NAVEE app\u00a0· no\u00a0computer") != null,
                    "New route copy");
            option.performClick();
        });
        waitForIdleSync();
        main(() -> {
            AccessibilityNodeInfo node = tag(NEW_ROUTE).createAccessibilityNodeInfo();
            try { require(node.isCheckable() && node.isChecked(), "Choosing the new route did not select it"); } finally { node.recycle(); }
        });
        shot("routes");
        clickText("Continue");
        await(() -> step() == IDENTITY && shown(UNOWNED), "Continue did not open the new-key page");
        main(() -> {
            require(shown("Make a new owner key"), "New-key heading");
            require(shown("The NAVEE app can't add this scooter while it has Volt's key. To switch back, release it in Volt first."),
                    "New-key page lost the NAVEE note");
            require(first(root(), EditText.class) != null, "New-key page lost the name field");
            require(profiles().all().isEmpty(), "Opening the new-key page made a key");
        });
        newKeyGate();
        shot("new-key");
    }

    /**
     * Continue waits for "Scooter isn't in the NAVEE app": disabled at first, still disabled with only the parked tick,
     * enabled at once by the NAVEE tick and disabled again without it. The link under the NAVEE note leaves for
     * Chrome/USB, unticked and ticked, and Back from there returns to the routes with Chrome/USB selected; the tick is
     * remembered when the page opens again. Ends on the new-key page with both ticks checked.
     */
    private void newKeyGate() throws Exception {
        main(() -> {
            require(!shown("Scooter is new or reset") && !shown("New or reset scooter · no computer"), "The old new-or-reset text is still shown");
            require(shown("Never added there, or removed from it"), "The NAVEE tick's detail");
            require(!onboarding().getBoolean("tick_new0", false) && !continueEnabled(), "Continue works before the NAVEE tick");
            TextView next = continueButton();
            require(next.getCurrentTextColor() == next.getTextColors().getColorForState(new int[]{-android.R.attr.state_enabled}, 0)
                    && next.getVisibility() == View.VISIBLE, "Continue does not show as the normal disabled button");
            // A click that reaches the disabled button anyway (performClick ignores enabled) still makes nothing.
            next.performClick();
        });
        waitForIdleSync();
        main(() -> require(step() == IDENTITY && profiles().all().isEmpty(), "A click on the disabled Continue made a key or left the page"));
        shot("new-key-unticked");
        copyInstead(false);
        tickRow(PARKED);
        main(() -> require(onboarding().getBoolean("tick_new1", false) && !continueEnabled(), "The parked tick alone enabled Continue"));
        tickRow(UNOWNED);
        main(() -> require(onboarding().getBoolean("tick_new0", false) && continueEnabled(), "The NAVEE tick did not enable Continue at once"));
        tickRow(UNOWNED);
        main(() -> require(!onboarding().getBoolean("tick_new0", false) && !continueEnabled(), "Unticking the NAVEE tick left Continue enabled"));
        tickRow(UNOWNED);
        main(() -> require(continueEnabled(), "Ticking again did not enable Continue"));
        shot("new-key-ticked");
        copyInstead(true);
        main(() -> require(onboarding().getBoolean("tick_new0", false) && continueEnabled(), "The NAVEE tick was not remembered"));
    }

    /** The link under the NAVEE note: its rung, then a tap to Before you start, Back to the routes, and the new-key page again. */
    private void copyInstead(boolean ticked) throws Exception {
        String state = ticked ? "ticked" : "unticked";
        main(() -> {
            View link = tag(COPY_INSTEAD);
            require(link instanceof TextView && link.isShown() && link.isEnabled() && link.isClickable(), "The copy-its-key link is missing (" + state + ")");
            TextView view = (TextView) link;
            String shownText = view.getText().toString();
            float room = view.getWidth() - view.getPaddingLeft() - view.getPaddingRight();
            boolean fullFits = view.getPaint().measureText(COPY_FULL) <= room;
            require(shownText.equals(fullFits ? COPY_FULL : COPY_SHORT), "The link's rung: \"" + shownText + "\" with " + room + " px of room");
            require(!fullFits || view.getLineCount() == 1, "The full link is not on one line");
            require(textScale > 1f || view.getLineCount() == 1, "The link is not on one line at 1x text");
            require(COPY_FULL.equals(String.valueOf(view.getContentDescription())), "The link's spoken text is not the full line");
            View note = text(root(), "The NAVEE app can't add this scooter while it has Volt's key. To switch back, release it in Volt first.");
            require(note != null && top(link) >= bottom(note), "The link is not under the NAVEE note");
            link.performClick();
        });
        waitForIdleSync();
        await(() -> step() == PREPARE && shown("Before you start"), "The link did not open Before you start (" + state + ")");
        main(() -> require("webadb".equals(onboarding().getString("path", "")), "The link did not choose Chrome/USB"));
        if (!ticked) shot("link-before-you-start");
        main(() -> setup().back());
        await(() -> step() == PATH && tag(NEW_ROUTE) != null, "Back from Before you start did not return to the routes");
        main(() -> {
            require(checked(tag("setup_way_webadb")), "Back from Before you start: Chrome/USB is not selected");
            require(!checked(tag(NEW_ROUTE)), "Back from Before you start: the new route is still selected");
            require(profiles().all().isEmpty(), "The link made a key");
        });
        if (!ticked) shot("link-back-routes");
        click(NEW_ROUTE); clickText("Continue");
        await(() -> step() == IDENTITY && shown(UNOWNED), "The new route did not open again after the link");
    }

    private boolean continueEnabled() { TextView c = continueButton(); return c != null && c.isEnabled(); }
    private TextView continueButton() { return text(root(), "Continue"); }
    private void tickRow(String heading) {
        main(() -> {
            View row = text(root(), heading);
            while (row != null && !row.isClickable()) row = row.getParent() instanceof View ? (View) row.getParent() : null;
            require(row != null, "No tick row for " + heading);
            row.performClick();
        });
        waitForIdleSync();
    }
    private static boolean checked(View view) {
        if (view == null) return false;
        AccessibilityNodeInfo node = view.createAccessibilityNodeInfo();
        try { return node.isCheckable() && node.isChecked(); } finally { node.recycle(); }
    }

    /**
     * Continue makes one key, on disk with setup's pointer to it before Connect; Connect itself sends nothing here
     * (Bluetooth is off), so nothing is recorded as offered. Back and Continue again reuse the key.
     */
    /**
     * Saved scooters Volt can't read hold the list (design A, 2.0.8): Continue makes no key, saves no record and no
     * profile, and setup stays on the page, so nothing can be sent. The list is then emptied for the rest of the run.
     */
    private void heldRefusesMadeKey() throws Exception {
        main(() -> {
            require(prefs("profiles").edit().putString("items", "[\"x\"]").putBoolean("legacy_migrated", true).commit(), "Damaged list not saved");
            ScooterProfiles held = new ScooterProfiles(getTargetContext());
            require(held.held() && held.all().isEmpty(), "The damaged list is not held");
            set(activity.service(), "profiles", held); set(activity.service().ble, "profiles", held);
        });
        clickText("Continue");
        waitForIdleSync();
        main(() -> {
            require(step() == IDENTITY && profiles().all().isEmpty(), "A held list took a made key");
            require("[\"x\"]".equals(prefs("profiles").getString("items", null)), "The held list changed");
            for (String key : prefs("app_settings").getAll().keySet()) require(!key.startsWith("made_owner_key"), "A made key's record was saved while held");
            require(onboarding().getString("generated_profile_id", null) == null, "Setup points at a made key while held");
            require(prefs("profiles").edit().remove("items").remove("legacy_migrated").commit(), "Reset the list");
            ScooterProfiles clean = new ScooterProfiles(getTargetContext());
            require(!clean.held(), "The emptied list is still held");
            set(activity.service(), "profiles", clean); set(activity.service().ble, "profiles", clean);
        });
        shot("held-refused");
    }
    private String[] makeAndReuse() {
        clickText("Continue");
        await(() -> step() == CONNECT, "The new-key page's Continue did not reach Connect");
        String[] made = new String[2];
        main(() -> {
            List<ScooterProfiles.Profile> all = profiles().all();
            require(all.size() == 1, "Continue made " + all.size() + " profiles");
            ScooterProfiles.Profile p = all.get(0);
            require(p.role == 0 && p.identity.matches("88[0-9A-F]{10}"), "The made key is not an owner key of NAVEE's shape");
            require(p.mac.isEmpty() && p.serial.isEmpty() && p.nameDefault, "The made key's profile is not a fresh, unnamed scooter");
            require(p.id.equals(profiles().active().id), "The made key is not the active scooter");
            require(p.id.equals(onboarding().getString("generated_profile_id", "")), "Setup does not point at the made key");
            require("made".equals(record(p.id)), "Reaching Connect tied the made key to a scooter, or it has no record");
            require("made".equals(p.keyRoute) && onDisk("profiles").contains("key_route"), "The made key's profile does not save its route (KeyRoute)");
            require(onDisk("profiles").contains(p.identity) && onDisk("onboarding").contains(p.id)
                    && onDisk("app_settings").contains(recordXml(p.id, "made")),
                    "The made key, its record or setup's pointer to it is not on disk before Connect");
            made[0] = p.id; made[1] = p.identity;
        });
        main(() -> setup().back());
        await(() -> step() == IDENTITY && shown(UNOWNED), "Back from Connect did not return to the new-key page");
        clickText("Continue");
        await(() -> step() == CONNECT, "Continue again did not reach Connect");
        main(() -> {
            List<ScooterProfiles.Profile> all = profiles().all();
            require(all.size() == 1 && all.get(0).id.equals(made[0]) && all.get(0).identity.equals(made[1]),
                    "Continue again made a second key instead of reusing the first");
        });
        return made;
    }

    /** A key no owner check ever carried (the chooser cancelled, say) may go: a typed key saved next replaces it. */
    private void neverOfferedMayGo(String madeId) {
        backToRoutes();
        saveTypedKey();
        main(() -> {
            List<ScooterProfiles.Profile> all = profiles().all();
            require(profileById(madeId) == null && all.size() == 1 && TYPED_KEY.equals(all.get(0).identity),
                    "A typed key did not replace a made key that was never offered");
            require("typed".equals(all.get(0).keyRoute), "A typed key's profile does not save its route (KeyRoute): " + all.get(0).keyRoute);
            require(!onboarding().contains("generated_profile_id") && record(madeId) == null,
                    "Setup still points at a removed key, or its record stayed");
        });
        backToRoutes();
    }

    /** A fresh key never offered, then Import: it goes with its record, and setup no longer points at it. */
    private String importDropsNeverOffered() {
        openNewRoute();
        String[] made = new String[1];
        main(() -> {
            List<ScooterProfiles.Profile> all = profiles().all();
            require(all.size() == 1 && !TYPED_KEY.equals(all.get(0).identity) && "made".equals(record(all.get(0).id)),
                    "The new route did not make a fresh, never-offered key");
            made[0] = all.get(0).id;
        });
        backToRoutes();
        click("setup_way_backup"); clickText("Continue");
        await(() -> step() == IMPORT && shown("Choose owner file"), "Import did not open after a never-offered made key");
        await(() -> profileById(made[0]) == null, "Import kept a made key no scooter was ever offered");
        // Setup drops the record with apply(), which reaches the disk after memory: wait for the file before the check below.
        await(() -> onDiskLacks("app_settings", "made_owner_key" + made[0]), "Import left the dropped key's record on disk");
        main(() -> {
            require(record(made[0]) == null && !onDisk("app_settings").contains("made_owner_key" + made[0]),
                    "Import left the dropped key's record");
            for (String pointer : new String[]{"generated_profile_id", "profile_id", "created_profile_id"})
                require(!made[0].equals(onboarding().getString(pointer, "")), "Setup still points at the dropped key: " + pointer);
            setup().back();
        });
        await(() -> step() == PATH, "Back from Import to the routes");
        return made[0];
    }

    /**
     * The new route makes a fresh key. The real controller's owner-check gate (mayOffer) ties it to the first scooter
     * offered it, on disk, before any owner check is queued, with setup not involved: another profile's owner check
     * leaves the record alone. With no saved address a retry scans (Connect shows the chooser; no direct reconnect), and
     * picking the tied scooter again sends the key. The tie never stops a typed key's setup of it, and it stops governing
     * once a scooter address is saved. Bluetooth is off and there is no GATT, so nothing is transmitted.
     */
    private String[] offeredAtTransport(String droppedId) {
        openNewRoute();
        String[] key = new String[2];
        main(() -> {
            List<ScooterProfiles.Profile> all = profiles().all();
            require(all.size() == 1 && !all.get(0).id.equals(droppedId) && !TYPED_KEY.equals(all.get(0).identity),
                    "The new route did not make a fresh key");
            key[0] = all.get(0).id; key[1] = all.get(0).identity;
            ScooterService s = activity.service();
            if (s.ble.state() != BleController.State.DISCONNECTED) s.ble.disconnect();
            require(field(s.ble, "gatt") == null, "A transport is open");
            require(noMethod(BleController.class, "connectAddress") && profileById(key[0]).mac.isEmpty(),
                    "A made key with no saved address has a direct reconnect, or Connect would skip the chooser");
            ScooterProfiles.Profile other = new ScooterProfiles.Profile("someone-else", "Other", "000000000001", 0, "", "", 0);
            set(s.ble, "profile", other);
            require(offer(s, A), "Another profile's owner check was refused");
            require("made".equals(record(key[0])), "Another profile's owner check tied the made key");
            s.ble.disconnect();
            set(s.ble, "profile", profileById(key[0]));
            require(offer(s, A), "The made key's first owner check was refused");
            require(A.equals(record(key[0])), "The first owner check did not tie the made key to its scooter");
            require(onDisk("app_settings").contains(recordXml(key[0], A)), "The tie is not on disk before the owner check");
            require(((java.util.Collection<?>) field(s.ble, "queue")).isEmpty(), "An owner check was queued with no transport");
            ScooterProfiles.Profile p = profileById(key[0]);
            // The link dropped before remember() saved A: Connect's chooser condition (no saved address, as on main), and
            // the controller's own retry scans instead of connecting anywhere (Bluetooth is off, so it stops there).
            s.ble.disconnect();
            require(p.mac.isEmpty(), "A tied made key has a saved address before any scooter accepted it");
            s.ble.connectLast();
            require(field(s.ble, "gatt") == null && s.ble.state() != BleController.State.CONNECTING && s.ble.state() != BleController.State.AUTHENTICATING,
                    "A retry with no saved address connected somewhere by itself");
            s.ble.disconnect();
            set(s.ble, "profile", p);
            require(offer(s, A) && A.equals(record(key[0])), "Picking the tied scooter in the chooser did not send the key");
            require(((java.util.Collection<?>) field(s.ble, "queue")).isEmpty(), "An owner check was queued with no transport");
            require(profiles().hardwareMatch("someone-else", A, null) == null, "The tie blocks another profile's setup of that scooter");
            // Once remember() saved A (the scooter accepted the key, its serial checked), the tie stops: another profile's
            // saved scooter is still refused first, and the owner check goes to a new address (a repaired Bluetooth board).
            p.mac = A;
            ScooterProfiles.Profile elsewhere = profiles().create("Saved elsewhere", "000000000003", 0);
            elsewhere.mac = D; profiles().update(elsewhere); profiles().select(key[0]);
            s.ble.disconnect(); set(s.ble, "profile", p);
            require(!offer(s, D) && s.ble.message() != null && s.ble.message().startsWith("This is Saved elsewhere."), "A saved address skipped the saved-scooter refusal: " + s.ble.message());
            require(A.equals(record(key[0])), "The saved-scooter refusal changed the record");
            s.ble.disconnect(); set(s.ble, "profile", p);
            require(offer(s, MOVED) && A.equals(record(key[0])), "A saved made key was refused at its scooter's new address, or lost its record");
            require(((java.util.Collection<?>) field(s.ble, "queue")).isEmpty(), "An owner check was queued with no transport");
            profiles().remove(elsewhere.id); profiles().select(key[0]);
            p.mac = ""; profiles().update(p);
            require(profileById(key[0]).mac.isEmpty() && profiles().active().id.equals(key[0]), "The made key's profile was not put back");
            s.ble.disconnect();
        });
        return key;
    }

    /**
     * While tied to A, the made key offered to B is refused before the owner check: the tie stays, nothing is queued,
     * no reconnect is wanted, and the message is fully on screen above Try again. The couldn't-save message, which
     * needs a failed write (NewOwnerKeyTest), is rendered through the same failure path.
     */
    private void elsewhereRefused(String[] key) throws Exception {
        drive(s -> {
            require(!offer(s, B), "The made key went to a second scooter while tied to the first");
            require(A.equals(record(key[0])), "A second scooter changed the tie");
            require(((java.util.Collection<?>) field(s.ble, "queue")).isEmpty(), "A key was queued for the second scooter");
            require(!(Boolean) field(s.ble, "wanted"), "The refusal at the second scooter wants a reconnect");
            require(ELSEWHERE.equals(s.ble.message()), "The controller's message: " + s.ble.message());
        });
        await(() -> shown(ELSEWHERE) && shown("Try again"), "Connect did not show the second-scooter refusal");
        main(() -> require(!shown(REFUSED) && !shown(OTHER_WAY), "The second-scooter refusal showed the owner refusal"));
        await(() -> fullyVisible(text(root(), ELSEWHERE)) && bottom(text(root(), ELSEWHERE)) <= top(text(root(), "Try again")),
                "The second-scooter refusal is not fully on screen above Try again");
        shot("elsewhere");
        inject(UNSAVED, false, ConnectionEventLog.Reason.IDENTITY_REJECTED);
        await(() -> shown(UNSAVED) && shown("Try again"), "Connect did not show the couldn't-save message");
        await(() -> fullyVisible(text(root(), UNSAVED)) && bottom(text(root(), UNSAVED)) <= top(text(root(), "Try again")),
                "The couldn't-save message is not fully on screen above Try again");
        shot("unsaved");
        main(() -> require(A.equals(record(key[0])), "Showing a message changed the tie"));
    }

    /** The owner check's rejection: the refusal on screen without scrolling, and Set up another way keeps the key. */
    private void refusalKeeps(String[] key) throws Exception {
        drive(s -> invoke(s.ble, "ownerRefused", new Class<?>[]{String.class, int.class}, B, 1));
        main(() -> require(A.equals(record(key[0])) && profileById(key[0]) != null, "Another scooter's refusal untied the made key"));
        drive(s -> invoke(s.ble, "ownerRefused", new Class<?>[]{String.class, int.class}, A, 1));
        main(() -> {
            require("offered".equals(record(key[0])) && onDisk("app_settings").contains(recordXml(key[0], "offered")),
                    "The tied scooter's refusal did not untie the made key, or kept it unmarked as offered");
            require(profileById(key[0]) != null && key[1].equals(profileById(key[0]).identity), "The refusal deleted the made key");
            require(profileById(key[0]).mac.isEmpty(), "An untied key's retry would not scan (a saved address)");
        });
        await(() -> shown(REFUSED) && shown(OTHER_WAY) && shown("Try again"), "Connect did not show the refusal");
        await(() -> fullyVisible(text(root(), REFUSED)) && bottom(text(root(), REFUSED)) <= top(text(root(), "Try again")),
                "The refusal is not fully on screen above the footer");
        shot("refused");
        clickText(OTHER_WAY);
        await(() -> step() == PATH && tag(NEW_ROUTE) != null, "Set up another way did not return to the routes");
        main(() -> {
            ScooterProfiles.Profile p = profileById(key[0]);
            require(p != null && key[1].equals(p.identity), "Set up another way deleted a key a scooter may hold");
            require(key[0].equals(onboarding().getString("generated_profile_id", "")) && "offered".equals(record(key[0])),
                    "Set up another way forgot the made key or its offer");
            require(!onboarding().contains("profile_id") && !onboarding().contains("created_profile_id") && !onboarding().contains("connect_tried"),
                    "Set up another way left setup on the refused attempt");
            // Review F06: the scooter has an owner, so the ways no longer recommend or choose a new key: the copy routes
            // lead and start chosen; the new key is under Other ways with its own line, and the warning card is gone.
            List<String> order = new ArrayList<>(); routes(root(), order);
            require(order.size() == 8 && !NEW_ROUTE.equals(order.get(0)) && order.indexOf(NEW_ROUTE) > order.indexOf("setup_way_capture"),
                    "After the refusal the new route still leads: " + order);
            require(!"new_key".equals(onboarding().getString("path", "")) && !checked(tag(NEW_ROUTE)) && checked(tag(order.get(0))),
                    "After the refusal the new route is still chosen, or the first way isn't");
            require(text(tag(order.get(0)), "Recommended") != null && text(tag(NEW_ROUTE), "Recommended") == null, "Recommended is not on the first way");
            require(tag("setup_remove_from_navee") == null && text(tag(NEW_ROUTE), "Not in the NAVEE app\u00a0· no\u00a0computer") != null,
                    "After the refusal: the warning card, or the new route's line");
            require(onboarding().getBoolean("tick_new_key_refused", false), "The refusal is not kept for this setup");
        });
        shot("ways-after-refusal");
    }

    /**
     * The new route reuses the kept key. A timeout keeps it and offers no Set up another way. A typed key saved
     * afterwards leaves the made key in place; returning to the new route reuses the made key and drops the typed one.
     */
    private void timeoutKeeps(String[] key) {
        openNewRoute();
        main(() -> {
            List<ScooterProfiles.Profile> all = profiles().all();
            require(all.size() == 1 && all.get(0).id.equals(key[0]) && all.get(0).identity.equals(key[1]),
                    "After Set up another way, the new route did not reuse the kept key");
        });
        inject("Timed out", true, ConnectionEventLog.Reason.CONNECT_TIMEOUT);
        await(() -> shown("Timed out") && shown("Try again"), "Connect did not show the timeout");
        main(() -> require(!shown(OTHER_WAY) && !shown(REFUSED), "A timeout showed the refusal"));
        backToRoutes();
        saveTypedKey();
        main(() -> {
            List<ScooterProfiles.Profile> all = profiles().all();
            require(all.size() == 2 && profileById(key[0]) != null && key[1].equals(profileById(key[0]).identity),
                    "Saving a typed key deleted a made key a scooter may hold");
            require(!profiles().active().id.equals(key[0]), "The typed key is not the active scooter");
        });
        backToRoutes();
        openNewRoute();
        main(() -> {
            List<ScooterProfiles.Profile> all = profiles().all();
            require(all.size() == 1 && all.get(0).id.equals(key[0]) && all.get(0).identity.equals(key[1]),
                    "Returning to the new route did not reuse the kept key, or kept the abandoned typed key");
            require(profiles().active().id.equals(key[0]), "The kept key is not the active scooter");
        });
    }

    /** After a made key's timeout, Back to the routes and Import an owner setup file: the file picker, not "Owner key found". */
    private void importAfterMadeKey(String keyId) {
        inject("Timed out", true, ConnectionEventLog.Reason.CONNECT_TIMEOUT);
        await(() -> shown("Timed out"), "Connect did not show the timeout");
        backToRoutes();
        click("setup_way_backup"); clickText("Continue");
        await(() -> step() == IMPORT && shown("Choose owner file"), "Import did not offer the file picker after a made key");
        String[] imported = new String[1];
        main(() -> {
            require(!shown("Owner key found"), "Import treated the made key as an imported file");
            ScooterProfiles.Profile made = profileById(keyId);
            require(made != null && "offered".equals(record(keyId)), "Import dropped an offered made key, or its record");
            require(keyId.equals(onboarding().getString("generated_profile_id", "")), "Import forgot the kept key, which the new route reuses");
            require(!keyId.equals(onboarding().getString("profile_id", "")) && !keyId.equals(onboarding().getString("created_profile_id", "")),
                    "Import still has the made key as setup's profile");
            // A name typed for a file still being picked, with setup's profile pointing at the made key (as before
            // the fix): the made key keeps its name, and the name waits for the imported profile.
            String before = made.name;
            onboarding().edit().putString("pending_name", PENDING).putString("profile_id", keyId).commit();
            invoke(setup(), "applyPendingName", new Class<?>[0]);
            require(before.equals(profileById(keyId).name) && PENDING.equals(onboarding().getString("pending_name", null)),
                    "A pending typed name renamed the made key");
            onboarding().edit().remove("profile_id").commit();
            // The picked file applied, as MainActivity does it: a new active profile, then onOwnerImported(true).
            ScooterProfiles.Profile file = profiles().create("Owner file", "000000000002", 0);
            profiles().select(file.id); imported[0] = file.id;
            setup().onOwnerImported(true);
            require(PENDING.equals(profileById(file.id).name) && !onboarding().contains("pending_name"),
                    "The pending typed name did not reach the imported profile");
            require(before.equals(profileById(keyId).name), "Importing renamed the made key");
        });
        waitForIdleSync();
        main(() -> {
            require(step() == IMPORT && profileById(keyId) != null, "Import moved on or dropped the made key");
            // This harness's file is synthetic: it goes, and setup returns to the routes.
            profiles().remove(imported[0]); onboarding().edit().remove("profile_id").commit();
            profiles().select(keyId);
            setup().back();
        });
        await(() -> step() == PATH, "Back from Import to the routes");
    }

    /** A typed key a scooter accepted (its address saved) stays when the new route is chosen again. */
    private void acceptedTypedKept(String keyId) {
        saveTypedKey();
        String[] typed = new String[1];
        main(() -> {
            ScooterProfiles.Profile p = profiles().active();
            require(p != null && TYPED_KEY.equals(p.identity), "The typed key is not the active scooter");
            p.mac = "C0:FF:EE:00:00:08"; profiles().update(p); typed[0] = p.id;
        });
        backToRoutes();
        openNewRoute();
        main(() -> {
            require(profileById(typed[0]) != null, "Make a new owner key removed a typed key a scooter accepted");
            require(profiles().active().id.equals(keyId), "The kept key is not the active scooter");
        });
    }

    /** Once a scooter took the key (its address saved), the done page's note and Back up Volt are on screen unscrolled. */
    private void doneNote(String keptId) throws Exception {
        main(() -> {
            ScooterProfiles.Profile p = profileById(keptId);
            p.mac = "C0:FF:EE:00:00:07"; p.serial = "Q2538ZZ9US7777777"; profiles().update(p);
            invoke(setup(), "go", new Class<?>[]{int.class}, DONE);
        });
        await(() -> step() == DONE && shown(DONE_NOTE) && tag("onboarding-create-backup") != null && tag("onboarding-create-backup").isShown(),
                "The done page lost the new-key note or Back up Volt");
        // The page slides in (Motion.page); judge it once it has settled, with the scroll view never moved.
        await(() -> fullyVisible(text(root(), DONE_NOTE)) && fullyVisible(tag("onboarding-create-backup")) && fullyVisible(text(root(), "Go to Home")),
                "The new-key note, Back up Volt or Go to Home is not fully on screen without scrolling");
        // The pinned note and button must not cover the page's heading either (the hero gives up height in a short window).
        await(() -> fullyVisible(text(root(), "You're connected")), "The done page's heading is not fully on screen without scrolling");
        main(() -> {
            View note = text(root(), DONE_NOTE), backup = tag("onboarding-create-backup"), home = text(root(), "Go to Home");
            android.widget.ScrollView scroll = first(root(), android.widget.ScrollView.class);
            require(scroll == null || scroll.getScrollY() == 0, "The done page was scrolled");
            require(fullyVisible(note) && fullyVisible(backup) && fullyVisible(home), "The done page's footer moved");
            require(bottom(note) <= top(backup) && bottom(backup) <= top(home), "The note, Back up Volt and Go to Home are out of order or overlap");
            require(bottom(text(root(), "You're connected")) <= top(note), "The done page's heading runs under the new-key note");
            require(profileById(keptId) != null && !profileById(keptId).mac.isEmpty(), "The accepted key's profile is missing");
        });
        shot("done");
    }

    /**
     * The made key's record goes into a real Scooters & setup keys backup of this phone (AppDataBackup, on Android's
     * storage), with none of setup's pointers, and a merge of that backup onto a phone whose record says "made" plans
     * the backup's "offered": a restore never loosens it. Planned only, then discarded: nothing is restored.
     */
    @SuppressWarnings("unchecked")
    private void backupCarriesRecord(String keyId) throws Exception {
        Context app = getTargetContext();
        AtomicReference<String> was = new AtomicReference<>();
        main(() -> { was.set(record(keyId)); require("offered".equals(was.get()), "The made key's record before the backup: " + was.get()); });
        java.io.ByteArrayOutputStream out = new java.io.ByteArrayOutputStream();
        java.util.Set<String> scooters = java.util.Collections.singleton("scooters");
        com.jjricks.volt.AppDataBackup.write(app, out, BACKUP_PASSWORD, scooters);
        com.jjricks.volt.AppDataBackup.PreparedRestore restore = com.jjricks.volt.AppDataBackup.stage(app, new java.io.ByteArrayInputStream(out.toByteArray()), BACKUP_PASSWORD);
        try {
            java.util.Map<String, java.util.Map<String, Object>> held = (java.util.Map<String, java.util.Map<String, Object>>) field(field(restore, "prepared"), "preferences");
            require("offered".equals(held.get("app_settings").get("made_owner_key" + keyId)), "The backup lacks the made key's record");
            for (String pointer : new String[]{"generated_profile_id", "profile_id", "created_profile_id"})
                require(held.get("onboarding") == null || !held.get("onboarding").containsKey(pointer), "The backup holds setup's pointer " + pointer);
            main(() -> require(prefs("app_settings").edit().putString("made_owner_key" + keyId, "made").commit(), "Could not set the record to made"));
            require(com.jjricks.volt.AppDataBackup.destinations(app, restore, scooters).isEmpty(), "The made key's profile needs a destination on its own phone");
            com.jjricks.volt.AppDataBackup.Review review = com.jjricks.volt.AppDataBackup.review(app, restore, scooters, false, new java.util.HashMap<>());
            java.util.Map<String, java.util.Map<String, Object>> planned = (java.util.Map<String, java.util.Map<String, Object>>) field(field(review, "plan"), "preferences");
            require(planned.get("app_settings") != null && "offered".equals(planned.get("app_settings").get("made_owner_key" + keyId)),
                    "A merge would leave a made record over the backup's offered one");
        } finally {
            main(() -> require(prefs("app_settings").edit().putString("made_owner_key" + keyId, was.get()).commit(), "Could not put the record back"));
            com.jjricks.volt.AppDataBackup.discard(app, restore);
        }
        main(() -> require("offered".equals(record(keyId)), "The record was not put back"));
    }

    /**
     * #491 review: a service bind of 4 s or more used to finish setup without the "Write down your owner key" popup.
     * The service is held back here as before a slow bind (the activity's binding, set aside and put back): setup's
     * popup over the done page goes unrecorded, as when Volt reopens; Go to Home waits and says so; after the wait setup
     * finishes and Home shows the popup once the service is back. The key's digits are compared, never printed.
     */
    private void slowBind(String keyId) throws Exception {
        AtomicReference<ScooterService> held = new AtomicReference<>();
        main(() -> {
            held.set(activity.service());
            require(held.get() != null && step() == DONE, "Setup is not on its last page with the service bound");
            set(activity, "scooterService", null);
            Object up = field(setup(), "keyPrompt");
            if (up != null) ((android.app.Dialog) up).dismiss();
            setup().refresh();
        });
        try {
            waitForIdleSync();
            main(() -> require(field(setup(), "keyPrompt") == null && prefs("onboarding").getString("made_key_shown", null) == null,
                    "The popup is up or recorded without the service"));
            clickText("Go to Home");
            main(() -> {
                TextView home = text(root(), "Go to Home");
                require(step() == DONE && home != null && !home.isEnabled(), "Go to Home did not wait for the service");
                // TalkBack's "starting" words come with their catalog key; an app from before them reads the button's own
                // words (no description, or the label the button set).
                CharSequence spoken = home.getContentDescription();
                require(!hasCatalogKey("onboardingDoneHomeStarting") && (spoken == null || "Go to Home".contentEquals(spoken))
                        || "Go to Home, starting".contentEquals(String.valueOf(spoken)),
                        "TalkBack hears '" + home.getContentDescription() + "' while Go to Home waits");
            });
            shot("home-waiting");
            long tapped = SystemClock.elapsedRealtime();
            await(() -> setup() == null, "Setup did not finish after the wait");
            require(SystemClock.elapsedRealtime() - tapped >= 3000, "Setup finished before the wait was over");
            main(() -> {
                require(keyId.equals(prefs("app_settings").getString("made_key_owed", null)), "Setup left Home no popup record");
                require(onDisk("app_settings").contains("<string name=\"made_key_owed\">" + keyId + "</string>"), "The popup record is not on disk");
                require(field(activity, "owedKeyPrompt") == null, "Home showed the popup without the service");
            });
        } finally {
            main(() -> { set(activity, "scooterService", held.get()); activity.rebuild(); });
        }
        await(() -> owedPopup() != null && owedPopup().isShowing(), "Home did not show the popup setup left it");
        main(() -> {
            View panel = owedPopup().getWindow().getDecorView();
            TextView digits = (TextView) panel.findViewWithTag("made_key_digits");
            ScooterProfiles.Profile p = profileById(keyId);
            require(digits != null && p != null && digits.getText().toString().replaceAll("\\s", "").equalsIgnoreCase(p.identity),
                    "Home's popup does not show this scooter's made key");
            View done = panel.findViewWithTag("made_key_done");
            require(done != null && !done.isEnabled(), "Done works at once on Home's popup");
            require(OnboardingScreen.needed(activity, activity.service()) == false, "Setup came back");
        });
        popupShot("home-owed-popup");
        long until = SystemClock.elapsedRealtime() + 14000;
        while (SystemClock.elapsedRealtime() < until) {
            AtomicReference<Boolean> ready = new AtomicReference<>(false);
            main(() -> { View d = owedPopup().getWindow().getDecorView().findViewWithTag("made_key_done"); ready.set(d != null && d.isEnabled()); });
            if (ready.get()) break;
            SystemClock.sleep(200);
        }
        main(() -> { View d = owedPopup().getWindow().getDecorView().findViewWithTag("made_key_done"); require(d != null && d.isEnabled(), "Done never worked"); d.performClick(); });
        await(() -> field(activity, "owedKeyPrompt") == null, "Done did not close Home's popup");
        await(() -> onDiskLacks("app_settings", "made_key_owed"), "Done left the popup record on disk");
        // The 1 Hz refresh that showed it runs again: nothing comes back.
        SystemClock.sleep(2500);
        main(() -> require(field(activity, "owedKeyPrompt") == null && prefs("app_settings").getString("made_key_owed", null) == null, "The popup came back after Done"));
    }
    private static boolean hasCatalogKey(String method) {
        try { com.jjricks.volt.T.class.getMethod(method); return true; } catch (NoSuchMethodException none) { return false; }
    }
    private android.app.AlertDialog owedPopup() {
        Object prompt = field(activity, "owedKeyPrompt");
        return prompt == null ? null : (android.app.AlertDialog) field(prompt, "dialog");
    }
    /** The whole screen, Home under the popup, for the owner's renders (shot() draws the activity's window only). */
    private void popupShot(String state) throws Exception {
        SystemClock.sleep(600); waitForIdleSync();
        AtomicReference<Bitmap> image = new AtomicReference<>(getUiAutomation().takeScreenshot());
        require(image.get() != null, "No screenshot of the popup");
        File dir = new File(getTargetContext().getExternalFilesDir(null), "new-owner-key-validation");
        require(dir.mkdirs() || dir.isDirectory(), "Screenshot directory");
        File file = new File(dir, label + "-" + theme + "-" + state + ".png");
        try (FileOutputStream out = new FileOutputStream(file)) { image.get().compress(Bitmap.CompressFormat.PNG, 100, out); }
        finally { image.get().recycle(); }
        // The app's windows, the popup's among them.
        main(() -> TextCensus.write(this, file));
        shots++;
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
        await(() -> step() == PATH && tag(NEW_ROUTE) != null, "Back did not reach the routes");
    }

    private void openNewRoute() {
        click(NEW_ROUTE); clickText("Continue");
        await(() -> step() == IDENTITY && shown(UNOWNED), "The new route did not open");
        clickText("Continue");
        await(() -> step() == CONNECT, "The new-key page's Continue did not reach Connect");
    }

    private void saveTypedKey() {
        click("setup_way_identity"); clickText("Continue");
        await(() -> step() == IDENTITY && shown("Save and continue"), "The typed-key page did not open");
        main(() -> {
            EditText identity = (EditText) field(setup(), "identityField");
            require(identity != null && identity.isShown(), "Typed-key field missing");
            identity.setText(TYPED_KEY);
        });
        clickText("Save and continue");
        await(() -> step() == CONNECT, "Saving a typed key did not reach Connect");
    }

    /** Wholly inside the window and every parent's clip, a scroll view's included: on screen without scrolling. */
    private boolean fullyVisible(View view) {
        if (view == null || !view.isShown() || view.getWidth() == 0 || view.getHeight() == 0) return false;
        android.graphics.Rect r = new android.graphics.Rect();
        return view.getGlobalVisibleRect(r) && r.width() == view.getWidth() && r.height() == view.getHeight()
                && r.top >= 0 && r.bottom <= root().getHeight();
    }
    private static int top(View view) { int[] at = new int[2]; view.getLocationOnScreen(at); return at[1]; }
    private static int bottom(View view) { return top(view) + view.getHeight(); }

    /** The app's preferences file as written on disk (this runs in the app's process), to prove a commit. */
    private String onDisk(String name) throws Exception {
        File file = new File(getTargetContext().getDataDir(), "shared_prefs/" + name + ".xml");
        return new String(java.nio.file.Files.readAllBytes(file.toPath()), java.nio.charset.StandardCharsets.UTF_8);
    }

    /** Whether a preferences file on disk no longer holds text; false while it can't be read. */
    private boolean onDiskLacks(String name, String text) {
        try { return !onDisk(name).contains(text); } catch (Exception unreadable) { return false; }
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
            require(s.ble.state() == BleController.State.DISCONNECTED, "The failure left the controller " + s.ble.state());
            setup().refresh();
        });
        waitForIdleSync();
    }
    private interface Step { void run(ScooterService s) throws Exception; }

    /** The controller's owner-check gate for the scooter at address: true when the owner key may go. */
    private static boolean offer(ScooterService s, String address) {
        return (Boolean) invoke(s.ble, "mayOffer", new Class<?>[]{String.class}, address);
    }
    /** A made key's record (OnboardingScreen.keyOffered): "made", the tied scooter's address, "offered", or null. */
    private String record(String profileId) { return prefs("app_settings").getString("made_owner_key" + profileId, null); }
    private static String recordXml(String profileId, String value) { return "<string name=\"made_owner_key" + profileId + "\">" + value + "</string>"; }

    private void shot(String state) throws Exception {
        SystemClock.sleep(350); waitForIdleSync();
        AtomicReference<Bitmap> image = new AtomicReference<>();
        main(() -> {
            View window = root();
            Bitmap drawn = Bitmap.createBitmap(window.getWidth(), window.getHeight(), Bitmap.Config.ARGB_8888);
            window.draw(new Canvas(drawn)); image.set(drawn);
        });
        File dir = new File(getTargetContext().getExternalFilesDir(null), "new-owner-key-validation");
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
    private static void routes(View view, List<String> out) {
        Object t = view.getTag();
        if (t instanceof String && ((String) t).startsWith("setup_way_")) out.add((String) t);
        if (view instanceof ViewGroup) for (int i = 0; i < ((ViewGroup) view).getChildCount(); i++) routes(((ViewGroup) view).getChildAt(i), out);
    }
    private static TextView text(View root, String text) {
        if (root instanceof TextView && ((TextView) root).getText().toString().equals(text)) return (TextView) root;
        if (root instanceof ViewGroup) for (int i = 0; i < ((ViewGroup) root).getChildCount(); i++) { TextView found = text(((ViewGroup) root).getChildAt(i), text); if (found != null) return found; }
        return null;
    }
    private static <T extends View> T first(View root, Class<T> type) {
        if (type.isInstance(root)) return type.cast(root);
        if (root instanceof ViewGroup) for (int i = 0; i < ((ViewGroup) root).getChildCount(); i++) { T found = first(((ViewGroup) root).getChildAt(i), type); if (found != null) return found; }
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
    private static boolean noMethod(Class<?> type, String name) {
        for (Method m : type.getDeclaredMethods()) if (m.getName().equals(name)) return false;
        return true;
    }
    private static Object invoke(Object target, String name, Class<?>[] types, Object... args) {
        try { Method m = target.getClass().getDeclaredMethod(name, types); m.setAccessible(true); return m.invoke(target, args); }
        catch (Exception error) { throw new IllegalStateException(error); }
    }
}
