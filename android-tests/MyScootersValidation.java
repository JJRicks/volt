package com.jjricks.volt.tests;

import android.Manifest;
import android.app.Activity;
import android.app.AlertDialog;
import android.app.Instrumentation;
import android.bluetooth.BluetoothAdapter;
import android.bluetooth.BluetoothManager;
import android.bluetooth.le.ScanResult;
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
import java.lang.reflect.Constructor;
import java.lang.reflect.Field;
import java.lang.reflect.Method;
import java.nio.file.Files;
import java.util.Arrays;
import java.util.List;
import java.util.Locale;
import java.util.concurrent.atomic.AtomicReference;
import java.util.function.BooleanSupplier;
import com.jjricks.volt.BleController;
import com.jjricks.volt.ChargeSessionStore;
import com.jjricks.volt.MainActivity;
import com.jjricks.volt.MoreScreen;
import com.jjricks.volt.OnboardingScreen;
import com.jjricks.volt.ScooterProfiles;
import com.jjricks.volt.ScooterService;

/**
 * Fresh emulator only. Real menu actions and local stores; Bluetooth stays disabled.
 *   -e theme dark|light   -e text_scale 1|1.4   -e layout wide|phone (optional: the side rail and More's two
 *   columns must be shown, or the bottom bar and one column; the release sweep's 725 dp steps set it)
 *   -e font_scale 1.3 (optional: the system's font size, set after the checks that refuse and put back in finally)
 *   -e account_below true|false (optional: the account line's Hide and Copy must sit below the digits, or beside them)
 */
public final class MyScootersValidation extends ValidationInstrumentation {
    private MainActivity activity;
    private ScooterProfiles.Profile a, b;
    private ActivityMonitor bluetoothPrompt;
    private int checks;
    private boolean admitted;
    private String theme = "dark";
    private float textScale = 1f;
    private String layout = "", fontScale = "", accountBelow = "";
    private String fontScaleBefore;
    private boolean fontScaleSet;
    private File rideSentinel;
    private final byte[] durable = "Synthetic saved ride must survive forgetting its scooter\n".getBytes(java.nio.charset.StandardCharsets.UTF_8);

    @Override public void onCreate(Bundle args) {
        if (args != null) { theme = args.getString("theme", "dark"); textScale = Float.parseFloat(args.getString("text_scale", "1")); layout = args.getString("layout", "");
            fontScale = args.getString("font_scale", ""); accountBelow = args.getString("account_below", ""); }
        start();
    }
    @Override public void onStart() {
        Bundle result = new Bundle();
        try {
            admit(); admitted = true;
            // The system's font size, read only now that the run is admitted, and put back in finally (only if changed here).
            if (!fontScale.isEmpty()) {
                require(Float.parseFloat(fontScale) > 0, "-e font_scale must be a positive number");
                fontScaleBefore = shell("settings get system font_scale").trim();
                shell("settings put system font_scale " + fontScale); fontScaleSet = true;
                long until = SystemClock.uptimeMillis() + 10000;
                while (Math.abs(android.content.res.Resources.getSystem().getConfiguration().fontScale - Float.parseFloat(fontScale)) > .01f && SystemClock.uptimeMillis() < until) SystemClock.sleep(100);
                require(Math.abs(android.content.res.Resources.getSystem().getConfiguration().fontScale - Float.parseFloat(fontScale)) < .01f, "The font size did not change to " + fontScale);
            }
            main(() -> {
                prefs("app_settings").edit().putBoolean("auto_connect", false).putBoolean("background_connection", false)
                        .putString("theme", theme).putFloat("text_scale", textScale).putString("last_page", "more")
                        .putString("more_section", "Scooters").commit();
                ScooterProfiles profiles = new ScooterProfiles(getTargetContext());
                a = profiles.create("My UT5 MAX", "000000000000", 0);
                a.mac = "C0:FF:EE:00:00:01"; a.serial = "Q2538ZZ9US7777777";
                a.lastConnected = System.currentTimeMillis() - 2 * 60 * 60 * 1000; profiles.update(a);
                b = profiles.create("Campus N65i", "000000000000", 0);
                b.mac = "C0:FF:EE:00:00:02"; b.serial = "Q2213ZZ9US8888888"; profiles.update(b);
                profiles.select(a.id); OnboardingScreen.markDone(getTargetContext());
                prefs("app_settings").edit().putString("range_source_" + b.id, "learned").commit();
                File rides = new File(getTargetContext().getFilesDir(), "rides");
                require(rides.mkdirs() || rides.isDirectory(), "Synthetic rides directory");
                rideSentinel = new File(rides, "preservation.sentinel");
                Files.write(rideSentinel.toPath(), durable);
            });
            activity = (MainActivity) startActivitySync(new Intent(Intent.ACTION_MAIN)
                    .setClass(getTargetContext(), MainActivity.class).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
            await(() -> activity.service() != null && activity.getWindow().getDecorView().hasWindowFocus(), "Activity/service not ready");
            // Register after launch: an IntentFilter monitor may also match a null-action
            // explicit activity intent and block startActivitySync before it can return.
            bluetoothPrompt = addMonitor(new IntentFilter(BluetoothAdapter.ACTION_REQUEST_ENABLE), new ActivityResult(Activity.RESULT_CANCELED, null), true);
            openMenu();
            expectedLayout();
            visibleCards(); accountNumberRow(); heldReleaseOnEveryCard(); offlineSelectionAndConnection(); savedScannerLabels(); guards(); simulationSwitches(); forgetWithConfirmation(); heldList(); onboardingCancellation();
            shizukuSetup();
            result.putString("result", "PASS");
        } catch (Throwable error) {
            result.putString("result", "FAIL"); result.putString("error", error.toString()); error.printStackTrace();
        } finally {
            result.putInt("assertions", checks); result.putBoolean("physical_device_tested", false);
            if (bluetoothPrompt != null) removeMonitor(bluetoothPrompt);
            if (admitted && activity != null) try {
                main(() -> {
                    ScooterService s = activity.service();
                    if (s != null) {
                        set(s, "phoneSavingCount", 0); set(s.ble, "mutation", null);
                        require(field(s.ble, "gatt") == null && field(s.ble, "scanner") == null, "Unexpected real transport");
                        s.ble.disconnect();
                    }
                    activity.finish(); ScooterService.setUiVisible(false);
                    getTargetContext().stopService(new Intent(getTargetContext(), ScooterService.class));
                });
            } catch (Throwable error) { result.putString("result", "FAIL"); result.putString("cleanup_error", error.toString()); }
            if (fontScaleSet) try {
                shell(fontScaleBefore == null || fontScaleBefore.isEmpty() || fontScaleBefore.equals("null") ? "settings delete system font_scale"
                        : "settings put system font_scale " + fontScaleBefore);
            } catch (Throwable ignored) { }
            finish("PASS".equals(result.getString("result")) ? 0 : 1, result);
        }
    }

    private void admit() {
        String hardware = Build.HARDWARE.toLowerCase(Locale.ROOT);
        require(hardware.contains("ranchu") || hardware.contains("goldfish") || Build.PRODUCT.startsWith("sdk_gphone"), "Physical device refused");
        require(getTargetContext().checkSelfPermission(Manifest.permission.BLUETOOTH_CONNECT) == PackageManager.PERMISSION_GRANTED, "Grant emulator Nearby devices first");
        BluetoothAdapter adapter = getTargetContext().getSystemService(BluetoothManager.class).getAdapter();
        require(adapter != null && !adapter.isEnabled(), "Bluetooth must remain disabled");
        for (String name : new String[]{"profiles", "scooter", "app_settings", "onboarding", "control_evidence"})
            require(prefs(name).getAll().isEmpty(), "Existing preferences refused");
        File[] files = getTargetContext().getFilesDir().listFiles();
        require(files != null && files.length == 0 && getTargetContext().databaseList().length == 0, "Existing data refused");
    }
    private void openMenu() {
        main(() -> { invoke(activity, "select", new Class<?>[]{String.class}, "more"); invoke(more(), "selectSection", new Class<?>[]{String.class}, "Scooters"); more().refresh(); });
        await(() -> tag("scooters-add") != null && tag("scooters-add").isShown(), "My scooters menu did not open");
    }
    /**
     * -e layout: the activity's window class matches it (Ui.wideLayout's rule). My scooters is a Settings page since part 11
     * (#392): one column at every width (Settings' sub-pages are pages, so More's menu-beside-submenu panes are gone), so
     * the page must be one column in both window classes.
     */
    private void expectedLayout() throws Exception {
        if (layout.isEmpty()) return;
        require(layout.equals("wide") || layout.equals("phone"), "layout must be wide or phone");
        final boolean wide = layout.equals("wide");
        main(() -> {
            require(Boolean.TRUE.equals(field(activity, "expanded")) == wide, "Expected the " + layout + " window layout at "
                    + activity.getResources().getConfiguration().screenWidthDp + " dp and " + textScale + "x text");
            require("settings.scooters".equals(field(activity, "selectedPage")), "My scooters is not its own Settings page");
            require(!Boolean.TRUE.equals(field(more(), "wide")) && field(more(), "menuScroll") == null && field(more(), "sectionScroll") == null,
                    "My scooters built More's two-pane layout at " + activity.getResources().getConfiguration().screenWidthDp + " dp");
        });
    }
    private void visibleCards() throws Exception {
        main(() -> {
            require(tag("scooter-card-" + a.id) != null && tag("scooter-card-" + b.id) != null, "Both same-account scooters must be listed");
            View current = tag("scooter-card-" + a.id), saved = tag("scooter-card-" + b.id);
            require(text(current, "Current").isShown() && text(current, "Offline") != null, "Current offline scooter is not clear");
            require(!text(saved, "Current").isShown() && !text(saved, "Offline").isShown(), "Other scooter status is misleading");
            require(text(current, "Connect").isShown() && !text(current, "Use this scooter").isShown(), "Current scooter lacks its connection action");
            require(text(saved, "Use this scooter").isShown() && !text(saved, "Connect").isShown(), "Other scooter should allow offline selection");
            require(text(current, "Current").getCurrentTextColor() == activity.ui().text, "Current indication should use neutral text");
            require(text(saved, "Model not identified") != null && text(saved, "Model 2213 (unconfirmed)") == null, "Unknown model card exposes a technical identifier");
            require(prefix(current, "Last connected ") != null && prefix(saved, "Last connected ") == null, "Last-connected detail invented or missing");
            require(((TextView)tag("scooters-add")).getText().toString().equals("Add a scooter"), "Primary add label changed");
            require(tag("scooters-add").getHeight() >= dp(56), "Add lost its prominent touch target");
            int[] addPosition = new int[2], listPosition = new int[2];
            tag("scooters-add").getLocationOnScreen(addPosition); tag("scooters-list").getLocationOnScreen(listPosition);
            require(addPosition[1] < listPosition[1], "Add must stay above the scooter list");
            require(text(root(), "Add with owner identity") == null && text(root(), "Run setup again") == null, "Old competing setup entries remain");
            require(tag("scooter-forget-" + a.id) == null && tag("scooter-forget-" + b.id) == null, "Forget should live inside Edit scooter");
            for (String id : new String[]{a.id, b.id}) {
                View card = tag("scooter-card-" + id);
                for (String action : new String[]{id.equals(a.id) ? "connect" : "use", "edit"}) {
                    View button = tag("scooter-" + action + "-" + id);
                    require(button.getWidth() >= dp(48) && button.getHeight() >= dp(48), "Small " + action + " target");
                    int[] p = new int[2], c = new int[2]; button.getLocationOnScreen(p); card.getLocationOnScreen(c);
                    require(p[0] >= c[0] && p[0] + button.getWidth() <= c[0] + card.getWidth(), action + " clips horizontally");
                    if (button instanceof TextView) {
                        TextView value = (TextView) button;
                        require(value.getLayout() != null, "Button text was not laid out");
                        for (int line=0;line<value.getLayout().getLineCount();line++) require(value.getLayout().getEllipsisCount(line) == 0, "Button text truncated");
                    }
                }
            }
        });
        SystemClock.sleep(600); waitForIdleSync(); // Let the outgoing Home snapshot finish its transition.
        screenshot("my-scooters-" + theme + ".png");
    }
    /**
     * The NAVEE account number row (2.0.8, AccountNumber). A key the NAVEE app sent (typed here) shows the row, hidden as
     * dots until Show; Show gives the digits and Copy, which puts them on the clipboard marked sensitive; Hide and a page
     * built again (a fold, a rotation) hide them. A made key, by its route word or by its record alone (2.0.0 to 2.0.2 saved
     * no route), never shows the row, nor does a key no account sent (the 000000000000 the other checks use). The digits
     * never reach this process's log. Synthetic keys only; every change is put back before the next check.
     */
    private void accountNumberRow() throws Exception {
        final String key = "880005E30A78", digits = "98765432", madeKey = "88A1B2C3D4E5", record = "made_owner_key" + b.id;
        main(() -> {
            for (String id : new String[]{a.id, b.id})
                require(account(id, "row") != null && !account(id, "row").isShown(), "A key no account sent shows an account number");
            ScooterProfiles.Profile pa = find(a.id), pb = find(b.id);
            require(pa.identity.equals("000000000000") && pa.keyRoute.isEmpty() && pb.identity.equals("000000000000") && pb.keyRoute.isEmpty()
                    && prefs("app_settings").getString(record, null) == null, "Unexpected starting keys");
            pa.identity = key; pa.keyRoute = "typed"; pb.identity = madeKey; pb.keyRoute = "made";
            activity.service().profiles.update(pa); more().refresh();
        });
        waitForIdleSync();
        main(() -> {
            View row = account(a.id, "row");
            TextView value = (TextView) account(a.id, "value"), show = (TextView) account(a.id, "show");
            require(row.isShown() && text(row, "NAVEE account number") != null, "A typed key's card lacks its account number row");
            require(!value.getText().toString().contains(digits) && value.getText().toString().matches("\u2022+"), "The account number shows before Show");
            require(show.isShown() && show.getText().toString().equals("Show") && !account(a.id, "copy").isShown(), "Hidden: Show only");
            require(show.getHeight() >= dp(48), "Small Show target");
            require("Show My UT5 MAX".contentEquals(show.getContentDescription()), "Show doesn't name its scooter: " + show.getContentDescription());
            require(prefix(root(), digits) == null && !anyText(root(), digits), "The digits are somewhere on screen before Show");
            require(!account(b.id, "row").isShown(), "A made key (route word) shows an account number");
        });
        SystemClock.sleep(400); waitForIdleSync();
        screenshot("my-scooters-account-hidden-" + theme + ".png");
        main(() -> account(a.id, "show").performClick()); waitForIdleSync();
        main(() -> {
            TextView value = (TextView) account(a.id, "value"), show = (TextView) account(a.id, "show");
            View copy = account(a.id, "copy"), card = tag("scooter-card-" + a.id);
            require(value.getText().toString().equals(digits) && value.isShown(), "Show did not show the account number");
            require(show.getText().toString().equals("Hide") && copy.isShown(), "Shown: Hide and Copy");
            require("Hide My UT5 MAX".contentEquals(show.getContentDescription()) && "Copy My UT5 MAX".contentEquals(copy.getContentDescription()),
                    "Hide and Copy don't name their scooter");
            require(value.getLayout() != null && value.getLayout().getEllipsisCount(0) == 0 && value.getLayout().getLineCount() == 1, "The digits are cut or wrapped");
            // #959 review: one line, never broken, and whole inside the card; Hide and Copy beside them, or below when they don't fit.
            require(value.getLayout().getLineWidth(0) <= value.getWidth() + 1, "The digits are wider than their view: " + value.getLayout().getLineWidth(0) + " > " + value.getWidth());
            int[] vp = new int[2], c0 = new int[2]; value.getLocationOnScreen(vp); card.getLocationOnScreen(c0);
            require(vp[0] >= c0[0] && vp[0] + value.getWidth() <= c0[0] + card.getWidth(), "The digits run off their card");
            View line = account(a.id, "line");
            boolean below = Boolean.TRUE.equals(field(line, "below"));
            int[] s0 = new int[2]; show.getLocationOnScreen(s0);
            if (below) require(s0[1] >= vp[1] + value.getHeight(), "Below: Hide sits under the digits");
            else require(s0[1] < vp[1] + value.getHeight() && (show.getLayoutDirection() == View.LAYOUT_DIRECTION_RTL || s0[0] >= vp[0] + value.getWidth()), "Beside: Hide sits after the digits on their line");
            if (!accountBelow.isEmpty()) require(below == Boolean.parseBoolean(accountBelow), "Account line buttons below=" + below + ", expected " + accountBelow
                    + " at " + activity.getResources().getConfiguration().screenWidthDp + " dp, " + textScale + "x text, font " + activity.getResources().getConfiguration().fontScale);
            checks++;
            // Content capture (Android 11 and newer) never gets the number.
            if (Build.VERSION.SDK_INT >= 30) require(value.getImportantForContentCapture() == View.IMPORTANT_FOR_CONTENT_CAPTURE_NO_EXCLUDE_DESCENDANTS, "The digits are offered to content capture");
            for (View v : new View[]{show, copy}) {
                int[] at = new int[2], c = new int[2]; v.getLocationOnScreen(at); card.getLocationOnScreen(c);
                require(at[0] >= c[0] && at[0] + v.getWidth() <= c[0] + card.getWidth() && v.getHeight() >= dp(48), "A button runs off its card or is small");
                TextView t = (TextView) v; require(t.getLayout() != null && t.getLayout().getEllipsisCount(0) == 0, "A button's word is cut");
            }
            require(!account(b.id, "row").isShown(), "Showing one card's number showed another's");
        });
        SystemClock.sleep(300); waitForIdleSync();
        screenshot("my-scooters-account-shown-" + theme + ".png");
        main(() -> account(a.id, "copy").performClick()); waitForIdleSync();
        main(() -> {
            android.content.ClipboardManager clipboard = getTargetContext().getSystemService(android.content.ClipboardManager.class);
            android.content.ClipData clip = clipboard.getPrimaryClip();
            require(clip != null && clip.getItemCount() == 1 && digits.contentEquals(clip.getItemAt(0).getText()), "Copy did not copy the digits");
            android.os.PersistableBundle extras = clip.getDescription().getExtras();
            require(extras != null && extras.getBoolean(android.content.ClipDescription.EXTRA_IS_SENSITIVE), "The copy is not marked sensitive");
            clipboard.clearPrimaryClip();
        });
        main(() -> account(a.id, "show").performClick()); waitForIdleSync();
        main(() -> require(!((TextView) account(a.id, "value")).getText().toString().contains(digits)
                && !account(a.id, "copy").isShown() && !anyText(root(), digits), "Hide left the digits on screen"));
        // Shown, then the page built again (as a fold, rotation or theme change does): it starts hidden.
        main(() -> account(a.id, "show").performClick()); waitForIdleSync();
        main(() -> { require(anyText(root(), digits), "Show again"); activity.rebuild(); });
        await(() -> account(a.id, "value") != null && account(a.id, "value").isShown(), "My scooters did not come back");
        main(() -> require(!anyText(root(), digits) && !account(a.id, "copy").isShown(), "A rebuilt page kept the number shown"));
        // Volt paused (Recents, another app): the shown number goes back to dots before Recents keeps a picture of it.
        main(() -> account(a.id, "show").performClick()); waitForIdleSync();
        main(() -> {
            require(anyText(root(), digits), "Show before the pause");
            Object watch = field(more(), "accountPause");
            ((android.app.Application.ActivityLifecycleCallbacks) watch).onActivityPaused(activity);
            require(!anyText(root(), digits) && !account(a.id, "copy").isShown(), "A pause left the number shown");
        });
        // The window losing focus (a gesture swipe to Recents takes it before the pause; here a dialog over Volt takes it):
        // the number goes back to dots at once (#959 review).
        main(() -> account(a.id, "show").performClick()); waitForIdleSync();
        main(() -> require(anyText(root(), digits), "Show before the focus loss"));
        java.util.concurrent.atomic.AtomicReference<android.app.AlertDialog> over = new java.util.concurrent.atomic.AtomicReference<>();
        main(() -> over.set(new android.app.AlertDialog.Builder(activity).setMessage("Synthetic dialog").show()));
        await(() -> !activity.getWindow().getDecorView().hasWindowFocus(), "The dialog did not take the window's focus");
        main(() -> require(!anyText(root(), digits) && !account(a.id, "copy").isShown(), "Losing the window's focus left the number shown"));
        main(() -> over.get().dismiss());
        await(() -> activity.getWindow().getDecorView().hasWindowFocus(), "The window's focus did not come back");
        main(() -> require(!anyText(root(), digits) && "Show".contentEquals(((TextView) account(a.id, "show")).getText()), "The number came back by itself"));
        // A shared scooter: its key is the sharing owner's account, so no row (#959 review, F05).
        main(() -> {
            ScooterProfiles.Profile pa = find(a.id); pa.role = 1; activity.service().profiles.update(pa); more().refresh();
            require(!account(a.id, "row").isShown(), "A shared scooter shows the owner's account number");
            pa.role = 0; activity.service().profiles.update(pa); more().refresh();
            require(account(a.id, "row").isShown(), "The owner's row did not come back");
        });
        // A made key with its record and no route word (made in 2.0.0 to 2.0.2): no row either.
        main(() -> {
            ScooterProfiles.Profile pb = find(b.id); pb.keyRoute = ""; activity.service().profiles.update(pb);
            require(prefs("app_settings").edit().putString(record, "made").commit(), "Synthetic made-key record");
            more().refresh();
            require(!account(b.id, "row").isShown(), "A made key (record only) shows an account number");
            require(account(a.id, "row").isShown(), "The typed key's row went");
        });
        // The digits never reached this process's log.
        Process logcat = Runtime.getRuntime().exec(new String[]{"logcat", "-d", "--pid=" + android.os.Process.myPid()});
        String log = new String(readAll(logcat.getInputStream()), java.nio.charset.StandardCharsets.UTF_8);
        logcat.waitFor();
        require(!log.isEmpty() && !log.contains(digits), "The account number reached the log");
        main(() -> {
            ScooterProfiles.Profile pa = find(a.id), pb = find(b.id);
            pa.identity = "000000000000"; pa.keyRoute = ""; pb.identity = "000000000000"; pb.keyRoute = "";
            activity.service().profiles.update(pa);
            require(prefs("app_settings").edit().remove(record).commit(), "Remove the synthetic record");
            more().refresh();
            for (String id : new String[]{a.id, b.id}) require(!account(id, "row").isShown(), "The row stayed after the keys were put back");
        });
        waitForIdleSync();
    }
    /** A view of a card's account row by its tag inside the card (account_row, account_value, account_show, account_copy). */
    private View account(String id, String part) { View card = tag("scooter-card-" + id); return card == null ? null : card.findViewWithTag("account_" + part); }
    private static byte[] readAll(java.io.InputStream in) throws java.io.IOException {
        java.io.ByteArrayOutputStream out = new java.io.ByteArrayOutputStream(); byte[] buffer = new byte[8192];
        for (int n; (n = in.read(buffer)) > 0; ) out.write(buffer, 0, n);
        return out.toByteArray();
    }
    private static boolean anyText(View root, String part) {
        if (root instanceof TextView && root.isShown() && ((TextView) root).getText().toString().contains(part)) return true;
        if (root instanceof ViewGroup) for (int i = 0; i < ((ViewGroup) root).getChildCount(); i++) if (anyText(((ViewGroup) root).getChildAt(i), part)) return true;
        return false;
    }
    /**
     * A held release (BleController.releaseHeld: a release sent and never confirmed) on the scooter that is not current:
     * its card says "Release not confirmed" too, without the Current chip, which stays on the current card (#492 review:
     * the line showed only on the current card). The hold and its owed question are put in through the service's own
     * ReleaseHolds and taken out again before the next check.
     */
    private void heldReleaseOnEveryCard() throws Exception {
        main(() -> {
            Object holds = invoke(activity.service().ble, "releaseHolds", new Class<?>[0]);
            invoke(holds, "ended", new Class<?>[]{String.class, boolean.class}, b.id, true);
            invoke(holds, "asked", new Class<?>[]{String.class}, b.id);
            require(activity.service().ble.releaseHeld(b.id) && !activity.service().ble.releaseHeld(a.id), "The synthetic hold is not on the other scooter only");
            more().refresh();
        });
        SystemClock.sleep(700); waitForIdleSync();
        main(() -> {
            View current = tag("scooter-card-" + a.id), saved = tag("scooter-card-" + b.id);
            TextView held = prefix(saved, "Release not confirmed");
            require(held != null && held.isShown(), "The other scooter's card does not say its release is held");
            require(!text(saved, "Current").isShown(), "The held card shows the Current chip");
            require(text(current, "Current").isShown() && prefix(current, "Release not confirmed") == null, "The current card lost its chip or took the other's hold");
            int[] at = new int[2], card = new int[2]; held.getLocationOnScreen(at); saved.getLocationOnScreen(card);
            require(at[0] >= card[0] && at[0] + held.getWidth() <= card[0] + saved.getWidth(), "The held line runs off its card");
            if (held.getLayout() != null) for (int line = 0; line < held.getLayout().getLineCount(); line++)
                require(held.getLayout().getEllipsisCount(line) == 0, "The held line is cut");
            ((View) saved.getParent()).requestRectangleOnScreen(new android.graphics.Rect(0, saved.getTop(), saved.getWidth(), saved.getBottom()), true);
        });
        SystemClock.sleep(500); waitForIdleSync();
        screenshot("my-scooters-held-" + theme + ".png");
        main(() -> {
            invoke(invoke(activity.service().ble, "releaseHolds", new Class<?>[0]), "end", new Class<?>[]{String.class}, b.id);
            require(!activity.service().ble.releaseHeld(b.id), "The synthetic hold did not end");
            more().refresh();
            View saved = tag("scooter-card-" + b.id);
            require(prefix(saved, "Release not confirmed") == null || !prefix(saved, "Release not confirmed").isShown(), "The ended hold still shows");
        });
        SystemClock.sleep(600); waitForIdleSync();
        main(() -> {
            View saved = tag("scooter-card-" + b.id);
            require(!text(saved, "Current").isShown() && !text(saved, "Offline").isShown(), "Ended hold: the other card's state line did not go");
        });
    }
    private void offlineSelectionAndConnection() {
        final long[] before = new long[1]; final int prompts = bluetoothPrompt.getHits();
        AtomicReference<View> staleConnect = new AtomicReference<>();
        main(() -> {
            before[0] = activity.service().ble.intentionalDisconnectSequence(); staleConnect.set(tag("scooter-connect-" + a.id));
            set(activity.service().ble, "state", BleController.State.AUTHENTICATING);
            set(activity.service().ble, "wanted", true); more().refresh();
        });
        click("scooter-use-" + b.id);
        await(() -> activity.service().profiles.active().id.equals(b.id), "Use did not select the requested scooter");
        main(() -> {
            require(activity.service().ble.intentionalDisconnectSequence() > before[0], "Switch did not end the previous transport");
            require(activity.service().ble.state() == BleController.State.DISCONNECTED, "Old transport state survived selection");
            require(Boolean.FALSE.equals(field(activity.service().ble, "wanted")), "Offline selection left a reconnect pending");
            require(bluetoothPrompt.getHits() == prompts, "Offline selection requested Bluetooth");
            staleConnect.get().performClick();
            require(activity.service().profiles.active().id.equals(b.id) && bluetoothPrompt.getHits() == prompts, "Stale Connect acted on a different current scooter");
        });
        for (String page : new String[]{"home", "rides", "stats"}) {
            main(() -> invoke(activity, "select", new Class<?>[]{String.class}, page)); waitForIdleSync();
            main(() -> require(activity.service().profiles.active().id.equals(b.id)
                    && activity.service().ble.state() == BleController.State.DISCONNECTED
                    && bluetoothPrompt.getHits() == prompts, "Saved " + page + " required a connection"));
        }
        openMenu(); click("scooter-connect-" + b.id);
        await(() -> bluetoothPrompt.getHits() > prompts, "Explicit Connect did not request Bluetooth when disabled");
        click("scooter-edit-" + a.id);
        AlertDialog rename = dialog();
        main(() -> {
            require(text(rename.getWindow().getDecorView(), "Edit scooter") != null
                    && text(rename.getWindow().getDecorView(), "Forget this scooter") != null, "Edit does not contain name and Forget controls");
            EditText name = first(rename.getWindow().getDecorView(), EditText.class); name.setText(" ");
            rename.getButton(AlertDialog.BUTTON_POSITIVE).performClick();
            require(rename.isShowing() && name.getError() != null && find(a.id).name.equals("My UT5 MAX"), "Empty name was accepted");
            name.setText("Home UT5 MAX"); rename.getButton(AlertDialog.BUTTON_POSITIVE).performClick();
        });
        main(() -> {
            require(find(a.id).name.equals("Home UT5 MAX"), "Rename did not target the tapped scooter");
            require(find(b.id).name.equals("Campus N65i") && activity.service().profiles.active().id.equals(b.id), "Rename changed the selected other scooter");
        });
        click("scooter-use-" + a.id);
        await(() -> activity.service().profiles.active().id.equals(a.id), "Could not select original scooter");
        main(() -> { set(activity.service().ble, "state", BleController.State.AUTHENTICATING); more().refresh();
            require(((TextView)tag("scooter-connect-" + a.id)).getText().toString().equals("Cancel"), "Connecting current scooter lacks Cancel"); });
        click("scooter-connect-" + a.id);
        main(() -> require(activity.service().profiles.active().id.equals(a.id)
                && activity.service().ble.state() == BleController.State.DISCONNECTED, "Cancel changed the profile or retained the transport"));
    }
    private void savedScannerLabels() {
        main(() -> {
            BluetoothAdapter adapter = getTargetContext().getSystemService(BluetoothManager.class).getAdapter();
            ScanResult result = new ScanResult(adapter.getRemoteDevice(b.mac), null, -55, 1L);
            View row = (View) invoke(activity, "scanOption", new Class<?>[]{ScanResult.class, ScooterProfiles.Profile.class, boolean.class}, result, find(b.id), false);
            require(text(row, "Campus N65i") != null && text(row, "Saved") != null && text(row, "Yours") == null,
                    "Another saved scooter's scanner row is not recognized");
            require(row.getContentDescription().toString().contains("saved scooter in My scooters"), "Saved scanner label is inaccessible");
            ScanResult current = new ScanResult(adapter.getRemoteDevice(a.mac), null, -55, 1L);
            View currentRow = (View) invoke(activity, "scanOption", new Class<?>[]{ScanResult.class, ScooterProfiles.Profile.class, boolean.class}, current, find(a.id), false);
            require(text(currentRow, "Home UT5 MAX") != null && text(currentRow, "Yours") != null, "Current scanner row lost its saved identity");
        });
    }
    private void guards() {
        main(() -> {
            ScooterService s = activity.service(); long now = SystemClock.elapsedRealtime();
            s.rides.start(a.id, "Synthetic guard ride", System.currentTimeMillis(), now);
            blocked("ride"); require(s.isRecording(), "Blocked switch ended the ride");
            s.rides.stop(System.currentTimeMillis(), now + 1);
            ChargeSessionStore store = (ChargeSessionStore)field(s, "chargeStore");
            store.start(a.id, ChargeSessionStore.Charger.STOCK, System.currentTimeMillis(), SystemClock.elapsedRealtime());
            blocked("charge"); require(s.isChargeRecording(), "Blocked switch ended the charge"); store.stop(ChargeSessionStore.Stop.STOPPED);
            set(s, "phoneSavingCount", 1); blocked("saving"); set(s, "phoneSavingCount", 0);
            Class<?> type = Class.forName("com.jjricks.volt.BleController$Mutation");
            Constructor<?> constructor = type.getDeclaredConstructor(String.class, int.class, int.class, long.class); constructor.setAccessible(true);
            set(s.ble, "mutation", constructor.newInstance("lock", 0x40, 1, 77L)); blocked("pending command"); set(s.ble, "mutation", null);
            more().refresh();
        });
    }
    private void blocked(String reason) {
        ScooterService s = activity.service(); long before = s.ble.intentionalDisconnectSequence();
        more().refresh();
        require(!((TextView)tag("scooters-notice")).getText().toString().isEmpty(), "Blocked reason not shown: " + reason);
        tag("scooters-add").performClick(); tag("scooter-use-" + b.id).performClick(); tag("scooter-connect-" + a.id).performClick();
        tag("scooter-edit-" + b.id).performClick(); AlertDialog edit = lastDialog();
        edit.getWindow().getDecorView().findViewWithTag("scooter-forget-" + b.id).performClick();
        require(edit.isShowing() && showingDialogs() == 1, "Blocked Forget opened its confirmation: " + reason);
        edit.dismiss();
        require(s.profiles.all().size() == 2 && s.profiles.active().id.equals(a.id), "Blocked action changed profiles: " + reason);
        require(field(activity, "onboarding") == null && showingDialogs() == 0, "Blocked action opened a flow: " + reason);
        require(s.ble.intentionalDisconnectSequence() == before, "Blocked action disconnected: " + reason);
    }
    private void forgetWithConfirmation() {
        final AlertDialog forget = openForget(b.id);
        // b is an owner scooter with a key and no backup of it yet (KeyBackups, owner 2026-11-13: no tap may lock a rider
        // out): its Forget dialog offers Save backup first and no Forget.
        main(() -> require(text(forget.getWindow().getDecorView(), "Save backup first") != null
                && text(forget.getWindow().getDecorView(), "Forget") == null, "Forget offered for an owner key no backup holds"));
        main(() -> text(forget.getWindow().getDecorView(), "Cancel").performClick());
        main(() -> require(find(b.id) != null && activity.service().profiles.all().size() == 2, "Cancel forgot the scooter"));
        // Record a backup holding b's key, as BackupActivity does once a backup's file is saved: app_settings
        // "key_backup" + profile ID, a 16-hex-digit fingerprint of that and the key, then the time saved. Spelled out here
        // rather than read from the app, so the test also pins the record's form.
        main(() -> {
            long bits = java.util.UUID.nameUUIDFromBytes(("key_backup" + b.id + b.identity.toUpperCase(Locale.ROOT))
                    .getBytes(java.nio.charset.StandardCharsets.UTF_8)).getMostSignificantBits();
            prefs("app_settings").edit().putString("key_backup" + b.id, Long.toHexString((bits >>> 4) | (0xaL << 60)) + System.currentTimeMillis()).commit();
        });
        final AlertDialog accepted = openForget(b.id);
        // A recording beginning after the dialog opened must still block its destructive action.
        main(() -> { set(activity.service(), "phoneSavingCount", 1); text(accepted.getWindow().getDecorView(), "Forget").performClick();
            require(find(b.id) != null && accepted.isShowing(), "Forget confirmation ignored a newly busy service");
            set(activity.service(), "phoneSavingCount", 0);
            // The selection can change while the confirmation is open; decide which transport to cancel at acceptance.
            activity.service().profiles.select(b.id); activity.service().ble.profileSelected();
            set(activity.service().ble, "state", BleController.State.AUTHENTICATING);
            long before = activity.service().ble.intentionalDisconnectSequence();
            text(accepted.getWindow().getDecorView(), "Forget").performClick();
            require(activity.service().ble.intentionalDisconnectSequence() > before
                    && activity.service().ble.state() == BleController.State.DISCONNECTED, "Forget ignored a newly current target"); });
        main(() -> {
            require(find(b.id) == null && find(a.id) != null && activity.service().profiles.active().id.equals(a.id), "Forget removed or selected the wrong scooter");
            require(Arrays.equals(Files.readAllBytes(rideSentinel.toPath()), durable), "Forget changed saved ride files");
            require("learned".equals(prefs("app_settings").getString("range_source_" + b.id, "")), "Forget erased saved per-scooter preferences");
            require(!prefs("app_settings").contains("key_backup" + b.id), "Forget kept the scooter's backup record");
        });
    }
    /**
     * Saved scooters Volt can't read (design A, 2.0.8): an entry with an owner key and no ID holds the list. The notice
     * and its Set it aside button show; Forget is refused and the stored text stays byte for byte; Set it aside asks,
     * then moves the entry byte for byte to profiles.unreadable, the list is clean, and Forget opens again.
     */
    private void heldList() throws Exception {
        final String entry = "{\"identity\":\"0123456789AB\",\"role\":0}";
        final AtomicReference<String> stored = new AtomicReference<>();
        main(() -> {
            String items = prefs("profiles").getString("items", "[]");
            stored.set("[" + entry + "," + items.substring(1));
            require(prefs("profiles").edit().putString("items", stored.get()).commit(), "Damaged list not saved");
            ScooterProfiles held = new ScooterProfiles(getTargetContext());
            require(held.held() && held.all().size() == 1 && held.all().get(0).id.equals(a.id), "The damaged list is held, its scooter read");
            ScooterService s = activity.service(); set(s, "profiles", held); set(s.ble, "profiles", held);
            more().refresh();
        });
        await(() -> tag("scooters_held") != null && tag("scooters_held").isShown() && tag("scooters_set_aside").isShown(), "Held notice and Set it aside missing");
        SystemClock.sleep(400); waitForIdleSync();
        screenshot("held-notice-" + theme + ".png");
        click("scooter-edit-" + a.id); final AlertDialog edit = dialog();
        main(() -> edit.getWindow().getDecorView().findViewWithTag("scooter-forget-" + a.id).performClick());
        waitForIdleSync();
        main(() -> require(find(a.id) != null && stored.get().equals(prefs("profiles").getString("items", null)) && showingDialogs() == 0, "Forget changed a held list or opened its dialog"));
        click("scooters_set_aside");
        final AlertDialog confirm = dialog();
        await(() -> confirm.isShowing() && confirm.getWindow().getDecorView().hasWindowFocus(), "Set it aside confirmation missing");
        SystemClock.sleep(500); waitForIdleSync();
        File dir = new File(getTargetContext().getExternalFilesDir(null), "my-scooters-validation");
        require(dir.mkdirs() || dir.isDirectory(), "Screenshot directory");
        Bitmap shot = getUiAutomation().takeScreenshot();
        require(shot != null, "Confirmation screenshot");
        File confirmFile = new File(dir, "held-confirm-" + theme + ".png");
        try (FileOutputStream out = new FileOutputStream(confirmFile)) { shot.compress(Bitmap.CompressFormat.PNG, 100, out); } finally { shot.recycle(); }
        main(() -> { require(prefix(confirm.getWindow().getDecorView(), "Scooters Volt can read stay") != null, "Confirmation body missing"); TextCensus.write(this, confirmFile); });
        main(() -> {
            TextView action = null; for (TextView t : texts(confirm.getWindow().getDecorView(), "Set it aside")) action = t;
            require(action != null, "Set it aside button missing"); action.performClick();
        });
        await(() -> !activity.service().profiles.held() && !tag("scooters_held").isShown(), "Set it aside left the list held");
        main(() -> {
            String items = prefs("profiles").getString("items", ""), unreadable = prefs("profiles").getString("unreadable", "");
            require(!items.contains("0123456789AB") && items.contains(a.id) && !new ScooterProfiles(getTargetContext()).held(), "The list is clean, its scooter kept: " + items);
            require(unreadable.equals("[\"" + entry.replace("\"", "\\\"") + "\"]"), "The entry is set aside byte for byte: " + unreadable);
        });
        screenshot("held-after-" + theme + ".png");
        final AlertDialog forget = openForget(a.id);
        main(() -> { require(forget.isShowing() && text(forget.getWindow().getDecorView(), "Cancel") != null, "Forget opens again after Set it aside"); text(forget.getWindow().getDecorView(), "Cancel").performClick(); });
        main(() -> require(find(a.id) != null, "Cancel forgot the scooter"));
    }
    private List<TextView> texts(View root, String text) {
        List<TextView> found = new java.util.ArrayList<>();
        if (root instanceof TextView && ((TextView) root).getText().toString().equals(text)) found.add((TextView) root);
        if (root instanceof ViewGroup) for (int i = 0; i < ((ViewGroup) root).getChildCount(); i++) found.addAll(texts(((ViewGroup) root).getChildAt(i), text));
        return found;
    }
    private AlertDialog openForget(String id) {
        click("scooter-edit-" + id); final AlertDialog edit = dialog();
        main(() -> edit.getWindow().getDecorView().findViewWithTag("scooter-forget-" + id).performClick());
        return dialog();
    }
    private void enableSimulation() {
        main(() -> {
            prefs("app_settings").edit().putBoolean("developer_options", true).commit();
            require(activity.service().setSimulation(true) && activity.service().ble.ready(), "Simulation fixture did not connect");
        });
        await(() -> Boolean.TRUE.equals(field(activity, "displayedSimulation")), "Simulation UI did not refresh");
        openMenu();
    }
    private void simulationSwitches() {
        enableSimulation();
        click("scooter-connect-" + a.id);
        main(() -> require(activity.service().profiles.active().id.equals(a.id)
                && activity.service().ble.state() == BleController.State.DISCONNECTED,
                "Selected simulated scooter did not disconnect"));
        int prompts = bluetoothPrompt.getHits();
        click("scooter-use-" + b.id);
        await(() -> !activity.service().simulating() && activity.service().profiles.active().id.equals(b.id),
                "Switching scooter retained the old simulation");
        openMenu();
        main(() -> require(activity.service().ble.state() == BleController.State.DISCONNECTED && bluetoothPrompt.getHits() == prompts,
                "Switching scooter mistook simulation for a real connection"));
        click("scooter-use-" + a.id);
        await(() -> activity.service().profiles.active().id.equals(a.id), "Simulation switch did not restore original selection");
    }
    private void onboardingCancellation() {
        enableSimulation();
        click("scooters-add");
        await(() -> field(activity, "onboarding") != null, "Add did not enter onboarding");
        main(() -> {
            // 2.0.8: Add opens setup's first question (step 1 still), which asks before any route is chosen.
            require(prefs("onboarding").getInt("step", -1) == 1, "Add did not open setup's first question");
            require(tag("setup_have_yes") != null && tag("setup_have_no") != null, "Add does not ask whether the rider has a key");
            require(!activity.service().simulating() && !activity.service().ble.ready()
                    && !activity.service().ble.connected(), "Add carried a simulated connection into real setup");
            View banner = tag("simulation-banner");
            require((banner == null || !banner.isShown()) && text(root(), "You're connected") == null,
                    "Real setup displays a simulated connected state");
            require(activity.service().profiles.all().size() == 1 && activity.service().profiles.active().id.equals(a.id),
                    "Entering setup from simulation changed existing profiles");
            View cancel = description(root(), "Cancel adding a scooter"); require(cancel != null, "Adding a scooter has no clear Cancel"); cancel.performClick();
        });
        await(() -> field(activity, "onboarding") == null, "Cancel did not leave onboarding");
        openMenu(); click("scooters-add");
        await(() -> field(activity, "onboarding") != null, "Second Add did not open setup");
        main(() -> {
            OnboardingScreen setup = (OnboardingScreen)field(activity, "onboarding");
            setup.back();
        });
        // Back from the Add path chooser cancels this re-run directly.
        await(() -> field(activity, "onboarding") == null, "Back did not leave adding flow");
        main(() -> require(activity.service().profiles.all().size() == 1 && activity.service().profiles.active().id.equals(a.id), "Cancelling setup altered existing scooters"));
    }

    /**
     * G7 coverage of ShizukuSetupActivity, opened through Add's real "Use Shizuku on this phone" route. The
     * emulator has no Shizuku, so the screens reachable are those that need no Shizuku service: step 1
     * (start Shizuku), the cleanup-first screen and its connection check, the busy screens with the
     * countdown ring and the stop dialog, and the import screen. The cleanup record is this test's own
     * marker with no token (nothing can be restored from it), and the busy and import screens are the
     * capture client's in-process state set directly, never a real capture: no Shizuku call reaches a
     * service, no NAVEE app is touched, and the synthetic identity is never shown or imported (Discard
     * drops it). Each screenshot waits until the setup screen is laid out, focused and the only shown
     * window of the process: MainActivity's window stays shown until it stops, and the census lists
     * every window, so a capture before that put the setup screen under dialog[1]/ in some runs.
     */
    private void shizukuSetup() throws Exception {
        require(Build.VERSION.SDK_INT >= 30, "Phone-only setup needs Android 11 or newer for its census");
        boolean shizukuPresent;
        try { getTargetContext().getPackageManager().getPackageInfo("moe.shizuku.privileged.api", 0); shizukuPresent = true; }
        catch (PackageManager.NameNotFoundException absent) { shizukuPresent = false; }
        require(!shizukuPresent, "Shizuku is installed on this emulator; the setup census needs it absent");
        SharedPreferences journal = prefs("owner_capture_cleanup");
        require(journal.getAll().isEmpty(), "Existing owner-capture cleanup record refused");
        int preparing = captureConstant("PREPARING"), connecting = captureConstant("CONNECT_NAVEE"), cleaning = captureConstant("CLEANING");
        Constructor<?> identity = Class.forName("com.jjricks.volt.OwnerIdentityParser$Result").getDeclaredConstructor(String.class, int.class);
        identity.setAccessible(true);
        openMenu(); click("scooters-add");
        await(() -> field(activity, "onboarding") != null, "Add did not enter onboarding for Shizuku setup");
        // 2.0.8: first time, keeping the NAVEE app, just this phone: Shizuku ranks first and starts chosen.
        click("setup_have_no");
        await(() -> tag("setup_navee_keep") != null, "No did not open the NAVEE question");
        click("setup_navee_keep");
        await(() -> tag("setup_show_ways") != null, "Keep did not open the checklist");
        click("setup_show_ways");
        await(() -> tag("setup_way_shizuku") != null, "Show my ways did not list Shizuku");
        click("setup_way_shizuku");
        // The Bluetooth prompt monitor also matches setup's explicit, action-less intent and would block it.
        removeMonitor(bluetoothPrompt);
        ActivityMonitor opened = addMonitor(com.jjricks.volt.ShizukuSetupActivity.class.getName(), null, false);
        Activity setup = null;
        Object client = null;
        try {
            main(() -> {
                TextView next = text(root(), "Continue");
                require(next != null && next.isShown(), "Setup choices lost Continue");
                next.performClick();
            });
            setup = waitForMonitorWithTimeout(opened, 10000);
            require(setup instanceof com.jjricks.volt.ShizukuSetupActivity, "Continue did not open Shizuku setup");
            Activity screen = setup;
            client = field(screen, "capture");
            Object capture = client;
            main(() -> require(!(Boolean) invoke(capture, "available", new Class<?>[]{})
                    && !(Boolean) invoke(capture, "pendingCleanup", new Class<?>[]{})
                    && "".equals(field(capture, "message")) && !(Boolean) field(capture, "busy") && field(capture, "owner") == null,
                    "Shizuku setup did not start without Shizuku, a cleanup record or a capture"));
            setupShot(screen, "start", null, "Phone-only setup", "Start Shizuku", "Shizuku installed", "Install", "Shizuku running", "Open",
                    "Shizuku setup guide", "Back to setup choices");

            require(journal.edit().putBoolean("pending", true).commit(), "Cleanup record fixture failed");
            main(() -> invoke(screen, "render", new Class<?>[]{}));
            setupShot(screen, "cleanup", null, "Finish cleanup first", "NAVEE logging may still be on.", "Install Shizuku",
                    "Check Shizuku connection", "Back");
            main(() -> {
                TextView check = text(setupRoot(screen), "Check Shizuku connection");
                require(check != null && check.isShown(), "Cleanup screen lost its connection check");
                check.performClick();
            });
            setupShot(screen, "cleanup-checked", null, "Finish cleanup first", "Shizuku isn't running");
            require(journal.edit().clear().commit(), "Cleanup record fixture was not removed");

            main(() -> {
                set(capture, "message", ""); set(capture, "busy", true); set(capture, "phase", preparing); set(capture, "captureSinceMs", 0L);
                invoke(screen, "render", new Class<?>[]{});
            });
            setupShot(screen, "preparing", null, "Preparing capture…", "Keep Shizuku running.", "Cancel capture");
            main(() -> { set(capture, "phase", cleaning); invoke(screen, "render", new Class<?>[]{}); });
            setupShot(screen, "restoring", null, "Restoring NAVEE logging…", "Keep Shizuku running.", "Cancel capture");
            // About 60 s left: the ring's spoken seconds drift between runs, which G7 compares by form.
            main(() -> {
                set(capture, "phase", connecting); set(capture, "captureSinceMs", System.nanoTime() / 1000000L - 30000L);
                invoke(screen, "render", new Class<?>[]{});
            });
            setupShot(screen, "connecting", null, "Connect your scooter in NAVEE", "Connect in NAVEE, then return.", "Cancel capture");
            main(screen::onBackPressed);
            setupShot(screen, "stop-dialog", "Stop setup?", "Connect your scooter in NAVEE");
            main(() -> {
                View dialog = otherShownWindow(setupRoot(screen));
                require(dialog != null, "Stop setup dialog vanished");
                View keep = dialog.findViewById(android.R.id.button2);
                require(keep instanceof TextView && "Keep waiting".contentEquals(((TextView) keep).getText()), "Stop setup dialog lost Keep waiting");
                keep.performClick();
            });
            main(() -> {
                TextView cancel = text(setupRoot(screen), "Cancel capture");
                require(cancel != null && cancel.isShown(), "Busy screen lost Cancel capture");
                cancel.performClick();
            });
            setupShot(screen, "stopped", null, "Start Shizuku", "Stopped", "Shizuku installed");
            main(() -> require(!(Boolean) field(capture, "busy") && journal.getAll().isEmpty(), "Cancelling the fixture capture left work behind"));

            main(() -> {
                set(capture, "message", ""); set(capture, "owner", identity.newInstance("000000000000", 0));
                invoke(screen, "render", new Class<?>[]{});
            });
            setupShot(screen, "ready-owner", null, "Ready to import", "Owner key found", "NAVEE restored", "Import owner setup", "Discard");
            main(() -> { set(capture, "owner", identity.newInstance("000000000000", 1)); invoke(screen, "render", new Class<?>[]{}); });
            setupShot(screen, "ready-shared", null, "Ready to import", "Shared-rider key found", "NAVEE restored", "Import owner setup", "Discard");
            main(() -> {
                require(text(setupRoot(screen), "000000000000") == null, "Shizuku setup showed the captured identity");
                TextView discard = text(setupRoot(screen), "Discard");
                require(discard != null && discard.isShown(), "Import screen lost Discard");
                discard.performClick();
            });
            awaitOnMain(() -> field(capture, "owner") == null && setupSteady(screen, null, "Start Shizuku", "Back to setup choices"),
                    "Discard did not return Shizuku setup to step 1", 20000);
            main(() -> {
                TextView leave = text(setupRoot(screen), "Back to setup choices");
                require(leave != null && leave.isShown(), "Step 1 lost Back to setup choices");
                leave.performClick();
            });
            awaitOnMain(() -> screen.isDestroyed() && activity.getWindow().getDecorView().hasWindowFocus(),
                    "Back to setup choices did not return to Volt", 20000);
        } finally {
            removeMonitor(opened);
            addMonitor(bluetoothPrompt);
            journal.edit().clear().commit();
            if (client != null) {
                Object capture = client;
                main(() -> {
                    set(capture, "busy", false); set(capture, "phase", 0); set(capture, "captureSinceMs", 0L);
                    set(capture, "owner", null); set(capture, "message", "");
                });
            }
            if (setup != null && !setup.isDestroyed()) { Activity open = setup; main(open::finish); }
        }
        main(() -> require(field(activity, "onboarding") != null, "Leaving Shizuku setup also left the setup choices"));
        // 2.0.8: Back walks the ways page and setup's questions, then leaves the adding flow from the first question.
        for (int i = 0; i < 5; i++) {
            AtomicReference<Boolean> open = new AtomicReference<>();
            main(() -> open.set(field(activity, "onboarding") != null));
            if (!open.get()) break;
            main(() -> ((OnboardingScreen) field(activity, "onboarding")).back());
            SystemClock.sleep(450); waitForIdleSync();
        }
        await(() -> field(activity, "onboarding") == null, "Back did not leave adding flow after Shizuku setup");
        main(() -> require(activity.service().profiles.all().size() == 1 && activity.service().profiles.active().id.equals(a.id),
                "Shizuku setup altered existing scooters"));
    }
    /** A Shizuku setup screenshot and census, once setupSteady holds; dialogTitle names a dialog that must be up. */
    private void setupShot(Activity screen, String state, String dialogTitle, String... shown) throws Exception {
        awaitOnMain(() -> setupSteady(screen, dialogTitle, shown), "Shizuku setup " + state + " did not settle as the only Volt window", 20000);
        SystemClock.sleep(300); waitForIdleSync();
        awaitOnMain(() -> setupSteady(screen, dialogTitle, shown), "Shizuku setup " + state + " did not stay settled", 4000);
        File dir = new File(getTargetContext().getExternalFilesDir(null), "my-scooters-validation");
        require(dir.mkdirs() || dir.isDirectory(), "Screenshot directory");
        File file = new File(dir, "shizuku-setup-" + theme + "-" + state + ".png");
        Bitmap shot = dialogTitle == null ? null : getUiAutomation().takeScreenshot();
        if (shot == null) {
            AtomicReference<Bitmap> image = new AtomicReference<>();
            main(() -> {
                View window = setupRoot(screen);
                Bitmap drawn = Bitmap.createBitmap(window.getWidth(), window.getHeight(), Bitmap.Config.ARGB_8888);
                window.draw(new Canvas(drawn)); image.set(drawn);
            });
            shot = image.get();
        }
        try (FileOutputStream out = new FileOutputStream(file)) { shot.compress(Bitmap.CompressFormat.PNG, 100, out); } finally { shot.recycle(); }
        // Check and census in one main-thread turn, so nothing can land between them.
        main(() -> {
            require(setupSteady(screen, dialogTitle, shown), "Shizuku setup " + state + " changed before its census");
            TextCensus.write(this, file);
        });
    }
    /**
     * Main thread only. True when the setup window is laid out with every shown text in it, its countdown ring
     * (if any) has spoken its seconds, and it is the only shown window of this process (with dialogTitle, it
     * and one focused dialog holding that title).
     */
    private boolean setupSteady(Activity screen, String dialogTitle, String... shown) {
        View decor = setupRoot(screen);
        if (screen.isFinishing() || !decor.isShown() || !decor.isLaidOut() || decor.isLayoutRequested() || decor.getWidth() == 0) return false;
        for (String value : shown) {
            TextView view = text(decor, value);
            if (view == null || !view.isShown() || !view.isLaidOut() || view.getWidth() == 0) return false;
        }
        if (!countdownSpoken(decor)) return false;
        java.util.List<View> windows = new java.util.ArrayList<>();
        for (View window : android.view.inspector.WindowInspector.getGlobalWindowViews()) if (window.isShown()) windows.add(window);
        if (!windows.contains(decor)) return false;
        if (dialogTitle == null) return windows.size() == 1 && decor.hasWindowFocus();
        if (windows.size() != 2) return false;
        View dialog = windows.get(windows.get(0) == decor ? 1 : 0);
        TextView title = text(dialog, dialogTitle);
        return dialog.isLaidOut() && !dialog.isLayoutRequested() && dialog.hasWindowFocus() && title != null && title.isShown();
    }
    /** False while a shown countdown ring has not drawn yet: it sets its spoken seconds in onDraw. */
    private static boolean countdownSpoken(View view) {
        if (!view.isShown()) return true;
        if ("Countdown".equals(view.getClass().getSimpleName()) && view.getContentDescription() == null) return false;
        if (view instanceof ViewGroup) for (int i = 0; i < ((ViewGroup) view).getChildCount(); i++) if (!countdownSpoken(((ViewGroup) view).getChildAt(i))) return false;
        return true;
    }
    /** The shown window of this process other than root's, or null. */
    private static View otherShownWindow(View root) {
        for (View window : android.view.inspector.WindowInspector.getGlobalWindowViews()) if (window != root && window.isShown()) return window;
        return null;
    }
    private static View setupRoot(Activity screen) { return screen.getWindow().getDecorView(); }
    private static int captureConstant(String name) throws Exception {
        Field constant = Class.forName("com.jjricks.volt.OwnerCaptureEngine").getDeclaredField(name);
        constant.setAccessible(true);
        return constant.getInt(null);
    }
    /** Like await, with a longer bound for a loaded machine. */
    private void awaitOnMain(BooleanSupplier condition, String message, long timeoutMs) {
        long until = SystemClock.elapsedRealtime() + timeoutMs;
        while (SystemClock.elapsedRealtime() < until) {
            AtomicReference<Boolean> ready = new AtomicReference<>();
            main(() -> ready.set(condition.getAsBoolean()));
            if (ready.get()) return;
            SystemClock.sleep(40);
        }
        throw new AssertionError(message);
    }

    private void click(String tag) { main(() -> { View view=tag(tag); require(view!=null,"Missing action "+tag); view.performClick(); }); waitForIdleSync(); }
    private MoreScreen more() { return (MoreScreen)field(activity,"screen"); }
    private View root() { return activity.getWindow().getDecorView(); }
    private View tag(String tag) { return root().findViewWithTag(tag); }
    private ScooterProfiles.Profile find(String id) { for(ScooterProfiles.Profile p:activity.service().profiles.all())if(p.id.equals(id))return p;return null; }
    private AlertDialog dialog() { AtomicReference<AlertDialog> found=new AtomicReference<>(); main(()->found.set(lastDialog()));return found.get(); }
    private AlertDialog lastDialog() { List<?> list=(List<?>)field(more(),"dialogs");require(!list.isEmpty(),"Dialog missing");return(AlertDialog)list.get(list.size()-1); }
    private int showingDialogs() { int count=0;for(Object item:(List<?>)field(more(),"dialogs"))if(((AlertDialog)item).isShowing())count++;return count; }
    private TextView text(View root,String text){if(root instanceof TextView&&((TextView)root).getText().toString().equals(text))return(TextView)root;if(root instanceof ViewGroup)for(int i=0;i<((ViewGroup)root).getChildCount();i++){TextView found=text(((ViewGroup)root).getChildAt(i),text);if(found!=null)return found;}return null;}
    private TextView prefix(View root,String prefix){if(root instanceof TextView&&((TextView)root).getText().toString().startsWith(prefix))return(TextView)root;if(root instanceof ViewGroup)for(int i=0;i<((ViewGroup)root).getChildCount();i++){TextView found=prefix(((ViewGroup)root).getChildAt(i),prefix);if(found!=null)return found;}return null;}
    private View description(View root,String text){if(text.contentEquals(root.getContentDescription()==null?"":root.getContentDescription()))return root;if(root instanceof ViewGroup)for(int i=0;i<((ViewGroup)root).getChildCount();i++){View found=description(((ViewGroup)root).getChildAt(i),text);if(found!=null)return found;}return null;}
    private <T extends View>T first(View root,Class<T> type){if(type.isInstance(root))return type.cast(root);if(root instanceof ViewGroup)for(int i=0;i<((ViewGroup)root).getChildCount();i++){T found=first(((ViewGroup)root).getChildAt(i),type);if(found!=null)return found;}return null;}
    private void screenshot(String name)throws Exception{AtomicReference<Bitmap> image=new AtomicReference<>();main(()->{Bitmap bmp=Bitmap.createBitmap(root().getWidth(),root().getHeight(),Bitmap.Config.ARGB_8888);root().draw(new Canvas(bmp));image.set(bmp);});File dir=new File(getTargetContext().getExternalFilesDir(null),"my-scooters-validation");require(dir.mkdirs()||dir.isDirectory(),"Screenshot directory");try(FileOutputStream out=new FileOutputStream(new File(dir,name))){image.get().compress(Bitmap.CompressFormat.PNG,100,out);}image.get().recycle();TextCensus.write(this,new File(dir,name));}
    private String shell(String command) throws Exception {
        StringBuilder out = new StringBuilder();
        try (java.io.BufferedReader reader = new java.io.BufferedReader(new java.io.InputStreamReader(
                new android.os.ParcelFileDescriptor.AutoCloseInputStream(getUiAutomation().executeShellCommand(command))))) {
            for (String line; (line = reader.readLine()) != null; ) out.append(line).append('\n');
        }
        return out.toString();
    }
    private int dp(int value){return Math.round(value*getTargetContext().getResources().getDisplayMetrics().density);}
    private SharedPreferences prefs(String name){return getTargetContext().getSharedPreferences(name,Context.MODE_PRIVATE);}
    private void require(boolean good,String message){checks++;if(!good)throw new AssertionError(message);}
    private interface Action{void run()throws Exception;}
    private void main(Action action){AtomicReference<Throwable> error=new AtomicReference<>();runOnMainSync(()->{try{action.run();}catch(Throwable e){error.set(e);}});if(error.get()!=null)throw new AssertionError(error.get());}
    private void await(BooleanSupplier condition,String message){long until=SystemClock.elapsedRealtime()+8000;while(SystemClock.elapsedRealtime()<until){AtomicReference<Boolean> ready=new AtomicReference<>();main(()->ready.set(condition.getAsBoolean()));if(ready.get())return;SystemClock.sleep(80);}throw new AssertionError(message);}
    private static Object field(Object target,String name){try{Field f=target.getClass().getDeclaredField(name);f.setAccessible(true);return f.get(target);}catch(Exception error){throw new IllegalStateException(error);}}
    private static void set(Object target,String name,Object value){try{Field f=target.getClass().getDeclaredField(name);f.setAccessible(true);f.set(target,value);}catch(Exception error){throw new IllegalStateException(error);}}
    private static Object invoke(Object target,String name,Class<?>[] types,Object...args){try{Method m=target.getClass().getDeclaredMethod(name,types);m.setAccessible(true);return m.invoke(target,args);}catch(Exception error){throw new IllegalStateException(error);}}
}
