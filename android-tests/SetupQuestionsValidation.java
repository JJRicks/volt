package com.jjricks.volt.tests;

import android.Manifest;
import android.app.Activity;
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
import android.widget.ScrollView;
import android.widget.TextView;
import java.io.File;
import java.io.FileOutputStream;
import java.lang.reflect.Field;
import java.lang.reflect.Method;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.util.ArrayList;
import java.util.Arrays;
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
 * Disposable emulator only: fresh app data, Bluetooth off, Nearby devices granted. Setup's questions (2.0.8, docket item
 * 7, the owner's variant A) through the real screen, with a picture of every new page for the owner:
 *   - "Already have a key or a backup?", "Keep using the NAVEE app with this scooter?" and "What do you have?", one tap
 *     each, the answer given before outlined when the rider comes back;
 *   - "Best ways for you" for the mockup's riders: keeps NAVEE with a computer and a cable (Chrome and USB first), just this
 *     phone (Shizuku first, the computer routes say what they need), done with the NAVEE app (a new key first, under the
 *     remove-from-NAVEE warning), and has a key or a backup; every route listed every time, the first chosen;
 *   - no answer makes, changes or removes a key or a profile;
 *   - the account number route: the iPhone's refusals on screen, Save waiting for a number that makes a key; Save makes
 *     the NAVEE app's key (route account_id), recorded never offered like a typed key; the number itself is in no
 *     preference or file; the setup record the connection report reads (way, keeps NAVEE, refusal shown); a refusal at
 *     Connect shows the account line and is recorded.
 * Nothing reaches a scooter. Synthetic numbers only.
 *   -e theme dark|light   -e text_scale 1|1.4   -e label <screen-size label for screenshot names>
 */
public final class SetupQuestionsValidation extends ValidationInstrumentation {
    private static final int FIRST_QUESTION = 1, KEEP = 11, KIT = 12, WAYS = 13, ACCOUNT = 14, CONNECT = 9, IMPORT = 6;
    private static final String WELCOME_FILE = "I already have an owner file";
    private static final String NUMBER = "12345678", KEY = "880000BC614E", KEY2 = "880005397FB1";
    private static final List<String> ALL = Arrays.asList("setup_way_webadb", "setup_way_shizuku", "setup_way_capture", "setup_way_new_key",
            "setup_way_restore", "setup_way_backup", "setup_way_identity", "setup_way_account");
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
            bluetoothPrompt = addMonitor(new IntentFilter(BluetoothAdapter.ACTION_REQUEST_ENABLE), new ActivityResult(Activity.RESULT_CANCELED, null), true);
            welcomeImportBack();
            keepsNaveeWithKit();
            justThisPhone();
            voltOnly();
            hasKey();
            accountNumber();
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
        require(Build.VERSION.SDK_INT >= 30, "The rankings checked here assume Android 11 or newer (Shizuku)");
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
     * Review F09: Welcome's owner-file link opens Import with no question answered; Back reaches the ways, which rank the
     * copy routes (never a new key, the warning card hidden), and Back from there is the first question, so "No, Volt
     * only" can't be given without "No, this is my first time".
     */
    private void welcomeImportBack() throws Exception {
        await(() -> step() == FIRST_QUESTION, "Setup did not open on its first question");
        main(() -> setup().back());
        await(() -> step() == 0 && text(root(), WELCOME_FILE) != null, "Back from the first question did not reach Welcome");
        clickText(WELCOME_FILE);
        await(() -> step() == IMPORT, "Welcome's owner-file link did not open Import");
        main(() -> setup().back());
        await(() -> step() == WAYS && tag("setup_way_new_key") != null, "Back from Import did not reach the ways");
        main(() -> {
            List<String> order = new ArrayList<>(); routes(root(), order);
            require(!"setup_way_new_key".equals(order.get(0)) && tag("setup_remove_from_navee") == null, "No answer ranked a new key first: " + order);
            require(profiles().all().isEmpty(), "Import or the ways made a key");
        });
        main(() -> setup().back());
        await(() -> step() == FIRST_QUESTION && tag("setup_have_no") != null, "Back from unanswered ways skipped the first question");
        main(() -> require(!given(tag("setup_have_no")) && !given(tag("setup_have_yes")), "An answer is outlined before any was given"));
    }

    /** First time, keeps the NAVEE app, a computer and a cable: Chrome and USB first, then Shizuku and the computer helper. */
    private void keepsNaveeWithKit() throws Exception {
        await(() -> step() == FIRST_QUESTION && tag("setup_have_no") != null, "Setup did not open on its first question");
        main(() -> require(shown("Already have a key or a backup?") && shown("Yes, I have one") && shown("No, this is my first time")
                && shown("Skip"), "The first question's words"));
        shot("1-have");
        click("setup_have_no");
        await(() -> step() == KEEP && tag("setup_navee_keep") != null, "No did not open the NAVEE question");
        main(() -> require(shown("Keep using the NAVEE app with this scooter?") && shown("Yes, keep it") && shown("No, Volt only")
                && shown("Not sure? Keep it for now"), "The NAVEE question's words"));
        shot("2-navee");
        click("setup_navee_keep");
        await(() -> step() == KIT && tag("setup_show_ways") != null, "Keep did not open the checklist");
        main(() -> require(shown("What do you have?") && shown("Android phone") && shown("This phone") && shown("A computer with Chrome or Edge")
                && shown("A USB data cable"), "The checklist's words"));
        shot("3-kit");
        clickText("A computer with Chrome or Edge"); clickText("A USB data cable");
        main(() -> require(onboarding().getBoolean("tick_kit_computer", false) && onboarding().getBoolean("tick_kit_cable", false), "The ticks"));
        shot("3-kit-ticked");
        click("setup_show_ways");
        await(() -> step() == WAYS && tag("setup_way_webadb") != null, "Show my ways");
        main(() -> {
            expectOrder("setup_way_webadb", "setup_way_shizuku", "setup_way_capture");
            require("webadb".equals(onboarding().getString("path", "")) && checked(tag("setup_way_webadb")), "Chrome and USB starts chosen");
            require(text(tag("setup_way_webadb"), "Recommended") != null && shown("Best ways for you") && shown("Keeping the NAVEE app · computer and cable")
                    && shown("Change"), "The ways page's words");
            require(text(tag("setup_way_new_key"), "Only if you stop using the NAVEE app") != null, "A new key says it's only without the NAVEE app");
            require(tag("setup_remove_from_navee") == null, "The warning shows without Volt only");
            require(profiles().all().isEmpty(), "A question made a key");
        });
        shot("4-ways-kit");
        scrollTo("setup_other_ways");
        shot("4-ways-kit-other");
        // Back walks the questions, answers kept.
        main(() -> setup().back());
        await(() -> step() == KIT, "Back from the ways did not reach the checklist");
        main(() -> setup().back());
        await(() -> step() == KEEP, "Back from the checklist did not reach the NAVEE question");
        main(() -> require(given(tag("setup_navee_keep")) && !given(tag("setup_navee_volt_only")), "The answer given before is not outlined"));
        shot("2-navee-answered");
    }

    /** Not sure, just this phone: Shizuku first; the computer routes say what they need. */
    private void justThisPhone() throws Exception {
        click("setup_navee_not_sure");
        await(() -> step() == KIT, "Not sure did not open the checklist");
        clickText("A computer with Chrome or Edge"); clickText("A USB data cable");
        click("setup_show_ways");
        await(() -> step() == WAYS && tag("setup_way_shizuku") != null, "Show my ways (just this phone)");
        main(() -> {
            expectOrder("setup_way_shizuku", "setup_way_webadb", "setup_way_capture");
            require("shizuku".equals(onboarding().getString("path", "")), "Shizuku starts chosen");
            require(text(tag("setup_way_webadb"), "Needs a computer and a USB cable") != null
                    && text(tag("setup_way_capture"), "Needs a computer and a USB cable") != null, "The computer routes say what they need");
            require(shown("Keeping the NAVEE app · just this phone") && onboarding().getBoolean("tick_navee_not_sure", false)
                    && !onboarding().getBoolean("tick_navee_keep", false), "Not sure replaces Keep");
        });
        shot("4-ways-phone");
    }

    /** Done with the NAVEE app: a new key first, under the warning; the copy routes keep the NAVEE app working. */
    private void voltOnly() throws Exception {
        click("setup_ways_change");
        await(() -> step() == FIRST_QUESTION, "Change did not open the first question");
        main(() -> require(given(tag("setup_have_no")), "The first answer is not outlined"));
        click("setup_have_no");
        await(() -> step() == KEEP, "No did not open the NAVEE question");
        // Review F04: Not sure, given before, is outlined and read as given.
        main(() -> require(given(tag("setup_navee_not_sure")) && !given(tag("setup_navee_keep")) && !given(tag("setup_navee_volt_only")),
                "Not sure, given before, is not outlined"));
        shot("2-navee-not-sure");
        click("setup_navee_volt_only");
        await(() -> step() == WAYS && tag("setup_remove_from_navee") != null, "Volt only did not open the ways with the warning");
        main(() -> {
            expectOrder("setup_way_new_key");
            require("new_key".equals(onboarding().getString("path", "")) && checked(tag("setup_way_new_key")), "A new key starts chosen");
            require(shown("If this scooter is in the NAVEE app, remove it there first. A scooter that still has an owner there refuses a new key.")
                    && shown("Volt only · no NAVEE app"), "The warning and the summary");
            require(top(tag("setup_remove_from_navee")) < top(tag("setup_way_new_key")), "The warning is not above the new key");
            require(text(tag("setup_way_webadb"), "Keeps the NAVEE app working") != null, "The copy routes keep the NAVEE app working");
            require(profiles().all().isEmpty(), "Volt only made a key before the new-key page");
        });
        shot("4-ways-volt-only");
        main(() -> setup().back());
        await(() -> step() == KEEP, "Back from Volt only's ways skips the checklist");
        shot("2-navee-volt-only");
    }

    /** Has a key or a backup: restore, file, typed key and account number first; the NAVEE question isn't asked. */
    private void hasKey() throws Exception {
        main(() -> setup().back());
        await(() -> step() == FIRST_QUESTION, "Back did not reach the first question");
        click("setup_have_yes");
        await(() -> step() == WAYS && tag("setup_way_restore") != null, "Yes did not open the ways");
        main(() -> {
            expectOrder("setup_way_restore", "setup_way_backup", "setup_way_identity", "setup_way_account");
            require(shown("You have a key or a backup") && tag("setup_remove_from_navee") == null, "Has a key: summary");
        });
        shot("4-ways-have-key");
        main(() -> setup().back());
        await(() -> step() == FIRST_QUESTION, "Back from a key holder's ways skips the other questions");
        click("setup_have_yes");
        await(() -> step() == WAYS, "Yes again");
    }

    /** The account number route: refusals, the key, its record, the setup record, and a refusal at Connect. */
    private void accountNumber() throws Exception {
        click("setup_way_account");
        main(() -> require(checked(tag("setup_way_account")), "Choosing the account number did not select it"));
        clickText("Continue");
        await(() -> step() == ACCOUNT && tag("setup_account_number") != null, "Continue did not open the account number page");
        main(() -> require(shown("Use your NAVEE account number") && shown("NAVEE account number") && !saveEnabled(), "The empty page"));
        shot("5-account-empty");
        String[][] refusals = {{"1234567890123", "That looks like the NAVEE ID from the NAVEE app's settings. Volt needs your account's user ID, a shorter number."},
                {"12a", "Only the digits 0–9."}, {"0", "0 isn't an account number."}, {"281474976710656", "That number is too long for an account number."}};
        for (String[] r : refusals) {
            type(r[0]);
            main(() -> require(shown(r[1]) && !saveEnabled(), "Refusal for " + r[0]));
            if (r[0].length() == 13) shot("5-account-navee-id");
        }
        type(" 1234 5678 ");
        main(() -> {
            TextView status = (TextView) tag("setup_account_status");
            require(status.getVisibility() != View.VISIBLE && saveEnabled(), "A good number: no refusal, Save works");
        });
        shot("5-account-ready");
        clickText("Save and continue");
        await(() -> step() == CONNECT, "Save did not reach Connect");
        String[] id = new String[1];
        main(() -> {
            List<ScooterProfiles.Profile> all = profiles().all();
            require(all.size() == 1, "One profile: " + all.size());
            ScooterProfiles.Profile p = all.get(0);
            id[0] = p.id;
            require(KEY.equals(p.identity) && p.role == 0 && "account_id".equals(p.keyRoute) && p.mac.isEmpty(), "The NAVEE app's key, route account_id");
            require("made".equals(record(p.id)), "The account key is recorded never offered, as a typed key is");
            require(setupReport(p.id).equals("{recorded=true, way=account, keeps_navee=not_asked, refusal_shown=none}"),
                    "The connection report's setup record: " + setupReport(p.id));
            require(setupReport("someone-else").equals("{recorded=false}"), "Another scooter has no setup record");
            require(p.id.equals(onboarding().getString("created_profile_id", "")), "Setup points at the account key");
        });
        noNumberAnywhere();
        // The scooter refuses it: the account line, recorded for the connection report.
        drive(s -> invoke(s.ble, "ownerRefused", new Class<?>[]{String.class, int.class}, "C0:FF:EE:00:00:0A", 2));
        String refused = "The scooter refused this key, and nothing changed on it. Check the account number and try again.";
        await(() -> shown(refused), "Connect did not show the account refusal");
        main(() -> require(setupReport(id[0]).equals("{recorded=true, way=account, keeps_navee=not_asked, refusal_shown=account_refused}"),
                "The refusal line was not recorded: " + setupReport(id[0])));
        // Review F07: a way back to the number page, not only Try again with the same key.
        await(() -> tag("setup_account_other_way") != null && tag("setup_account_other_way").isShown() && shown("Try again"),
                "The refused number offers no way back to the number page");
        shot("6-account-refused");
        noNumberAnywhere();
        click("setup_account_other_way");
        await(() -> step() == WAYS && tag("setup_way_account") != null, "Set up another way did not return to the ways");
        main(() -> require("account".equals(onboarding().getString("path", "")) && checked(tag("setup_way_account")),
                "The account number route is no longer chosen after the refusal"));
        clickText("Continue");
        await(() -> step() == ACCOUNT && tag("setup_account_number") != null, "Continue did not reopen the number page");
        main(() -> require(((EditText) tag("setup_account_number")).getText().length() == 0, "The refused number was kept in its field"));
        type("87654321");
        clickText("Save and continue");
        await(() -> step() == CONNECT, "Save did not reach Connect with the corrected number");
        main(() -> {
            List<ScooterProfiles.Profile> all = profiles().all();
            require(all.size() == 1 && !all.get(0).id.equals(id[0]), "The corrected number did not replace the refused key: " + all.size());
            ScooterProfiles.Profile p = all.get(0);
            require(KEY2.equals(p.identity) && "account_id".equals(p.keyRoute) && p.id.equals(onboarding().getString("created_profile_id", "")),
                    "The corrected number's key");
        });
    }

    /** The typed number (in any spacing) is in no preference file and no other app file; only the key it made is saved. */
    private void noNumberAnywhere() throws Exception {
        File data = getTargetContext().getDataDir();
        List<File> files = new ArrayList<>();
        collectFiles(data, files);
        for (File f : files) {
            if (!f.isFile() || f.length() > 4_000_000) continue;
            String text = new String(Files.readAllBytes(f.toPath()), StandardCharsets.ISO_8859_1);
            require(!text.contains(NUMBER) && !text.contains("1234 5678"), "The account number was saved in " + f.getName());
        }
        main(() -> {
            EditText field = (EditText) field(setup(), "identityField");
            require(field == null || field.getText().length() == 0, "The number stayed in its field after Save");
        });
    }

    private static void collectFiles(File dir, List<File> out) {
        File[] list = dir.listFiles();
        if (list == null) return;
        for (File f : list) {
            if (f.getName().equals("cache") || f.getName().equals("code_cache") || f.getName().equals("lib")) continue;
            if (f.isDirectory()) collectFiles(f, out); else out.add(f);
        }
    }

    // ---------------------------------------------------------------- helpers

    private void expectOrder(String... first) {
        List<String> order = new ArrayList<>(); routes(root(), order);
        require(order.size() == ALL.size() && order.containsAll(ALL), "Every route listed once: " + order);
        for (int i = 0; i < first.length; i++) require(first[i].equals(order.get(i)), "Best ways: " + order);
        require(text(tag(order.get(0)), "Recommended") != null, "The first way is not marked Recommended: " + order);
        require(tag("setup_other_ways") != null, "No Other ways label");
    }

    private void type(String value) {
        main(() -> { EditText field = (EditText) tag("setup_account_number"); require(field != null && field.isShown(), "Number field"); field.setText(value); });
        waitForIdleSync();
    }

    private boolean saveEnabled() { TextView save = text(root(), "Save and continue"); return save != null && save.isEnabled(); }

    private void scrollTo(String tagName) throws Exception {
        main(() -> {
            View target = tag(tagName);
            require(target != null, "Missing " + tagName);
            View v = target;
            while (v.getParent() instanceof View && !(v instanceof ScrollView)) v = (View) v.getParent();
            require(v instanceof ScrollView, "No scroll around " + tagName);
            int[] at = new int[2], top = new int[2]; target.getLocationInWindow(at); v.getLocationInWindow(top);
            ((ScrollView) v).scrollBy(0, at[1] - top[1] - 8);
        });
        waitForIdleSync();
    }

    /** OnboardingScreen.setupReport, as the connection report reads it. */
    private String setupReport(String profileId) {
        try {
            Method m = OnboardingScreen.class.getDeclaredMethod("setupReport", Context.class, String.class);
            m.setAccessible(true);
            return String.valueOf(m.invoke(null, getTargetContext(), profileId));
        } catch (Exception e) { throw new IllegalStateException(e); }
    }

    /**
     * A setup key's record (SetupKeyOffers, since #989): app_settings' file on disk, under setup_key_offer + profile ID
     * (never the process's memory); null when there is none.
     */
    private String record(String profileId) {
        try {
            File f = new File(new File(getTargetContext().getDataDir(), "shared_prefs"), "app_settings.xml");
            if (!f.isFile()) return null;
            String xml = new String(Files.readAllBytes(f.toPath()), StandardCharsets.UTF_8);
            java.util.regex.Matcher m = java.util.regex.Pattern.compile("<string name=\"setup_key_offer" + java.util.regex.Pattern.quote(profileId)
                    + "\">([^<]*)</string>").matcher(xml);
            return m.find() ? m.group(1) : null;
        } catch (Exception e) { throw new IllegalStateException(e); }
    }

    private interface Step { void run(ScooterService s) throws Exception; }
    private void drive(Step call) {
        main(() -> {
            ScooterService s = activity.service();
            onboarding().edit().putBoolean("connect_tried", true).remove("connect_requested").commit();
            if (s.ble.state() != BleController.State.DISCONNECTED) s.ble.disconnect();
            set(s.ble, "profile", profiles().active()); set(s.ble, "wanted", true);
            set(s.ble, "state", BleController.State.AUTHENTICATING);
            call.run(s);
            setup().refresh();
        });
        waitForIdleSync();
    }

    private void shot(String state) throws Exception {
        SystemClock.sleep(450); waitForIdleSync();
        AtomicReference<Bitmap> image = new AtomicReference<>();
        main(() -> {
            View window = root();
            Bitmap drawn = Bitmap.createBitmap(window.getWidth(), window.getHeight(), Bitmap.Config.ARGB_8888);
            window.draw(new Canvas(drawn)); image.set(drawn);
        });
        File dir = new File(getTargetContext().getExternalFilesDir(null), "setup-questions-validation");
        require(dir.mkdirs() || dir.isDirectory(), "Screenshot directory");
        File file = new File(dir, label + "-" + theme + "-" + state + ".png");
        try (FileOutputStream out = new FileOutputStream(file)) { image.get().compress(Bitmap.CompressFormat.PNG, 100, out); }
        finally { image.get().recycle(); }
        main(() -> TextCensus.write(this, file));
        shots++;
    }

    private static boolean checked(View view) {
        android.view.accessibility.AccessibilityNodeInfo node = view.createAccessibilityNodeInfo();
        try { return node.isCheckable() && node.isChecked(); } finally { node.recycle(); }
    }
    /** An answer card the rider gave before: outlined, and read as "checked". */
    private static boolean given(View view) {
        android.view.accessibility.AccessibilityNodeInfo node = view.createAccessibilityNodeInfo();
        try { CharSequence state = node.getStateDescription(); return state != null && state.length() > 0; } finally { node.recycle(); }
    }
    private static int top(View view) { int[] at = new int[2]; view.getLocationOnScreen(at); return at[1]; }
    private OnboardingScreen setup() { return (OnboardingScreen) field(activity, "onboarding"); }
    private int step() { OnboardingScreen s = setup(); return s == null ? -1 : (Integer) field(s, "step"); }
    private ScooterProfiles profiles() { return activity.service().profiles; }
    private SharedPreferences onboarding() { return prefs("onboarding"); }
    private View root() { return activity.getWindow().getDecorView(); }
    private View tag(String tag) { return root().findViewWithTag(tag); }
    private boolean shown(String value) { TextView v = text(root(), value); return v != null && v.isShown() && v.getWidth() > 0; }
    private void click(String tag) { main(() -> { View view = tag(tag); require(view != null, "Missing " + tag); view.performClick(); }); waitForIdleSync(); }
    private void clickText(String value) {
        main(() -> {
            TextView view = text(root(), value); require(view != null && view.isShown() && view.isEnabled(), "Missing or disabled: " + value);
            View target = view;
            while (!target.isClickable() && target.getParent() instanceof View) target = (View) target.getParent();
            target.performClick();
        });
        waitForIdleSync();
    }
    private static void routes(View view, List<String> out) {
        Object t = view.getTag();
        if (t instanceof String && ((String) t).startsWith("setup_way_")) out.add((String) t);
        if (view instanceof ViewGroup) for (int i = 0; i < ((ViewGroup) view).getChildCount(); i++) routes(((ViewGroup) view).getChildAt(i), out);
    }
    private static TextView text(View root, String text) {
        if (root == null) return null;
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
