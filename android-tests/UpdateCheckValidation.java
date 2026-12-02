package com.jjricks.volt.tests;

import android.Manifest;
import android.app.AlertDialog;
import android.app.Instrumentation;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.content.pm.PackageManager;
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
import java.lang.reflect.Proxy;
import java.util.ArrayList;
import java.util.List;
import java.util.Locale;
import java.util.concurrent.CopyOnWriteArrayList;
import java.util.concurrent.atomic.AtomicReference;
import java.util.function.BooleanSupplier;
import com.jjricks.volt.HubPages;
import com.jjricks.volt.MainActivity;
import com.jjricks.volt.MoreScreen;
import com.jjricks.volt.OnboardingScreen;
import com.jjricks.volt.ScooterProfiles;

/**
 * Fresh disposable emulator only; never reaches the network. More → About & permissions →
 * Check for updates with GitHub's reply replaced in-process: the first tap asks before any
 * request (Cancel sends nothing), then newer, current, unreachable and unsafe replies show the
 * right result. Open release page hands the browser only Volt's release page (intercepted); when the reply lists the
 * release's own volt-<version>.apk, Download hands the browser exactly that file, and nothing else. Last, the automatic
 * check's "Update available" notice is tapped while Volt's activity is not running (noticeColdStart): Settings opens with
 * the Checking dialog, which outlasts the scooter service binding (#523 review, finding 1), then the result and Download.
 * -e mode notice-no-nearby runs only that, without Nearby devices permission (the runner grants none), where no bind is
 * coming and the check runs at once. With the permission the closed Volt leaves its scooter service running with the
 * simulator connected, so the new activity's bind callback runs the service's listeners at once, and one of them rebuilds
 * the page from inside that callback (#523 council review, second round): the check must still wait for the callback's
 * own rebuild. -e mode notice-wide runs only that cold start, on Clean Home (two panes at 725 dp wide).
 */
public final class UpdateCheckValidation extends ValidationInstrumentation {
    private static final String PAGE = "https://github.com/JJRicks/volt/releases/tag/v9.9.9";
    private static final String APK = "https://github.com/JJRicks/volt/releases/download/v9.9.9/volt-9.9.9.apk";
    private Bundle arguments;
    private MainActivity activity;
    /** Settings' Updates sheet (part 11), open under every dialog Check for updates shows. */
    private AlertDialog sheet;
    private int assertions;
    private final ArrayList<String> screenshots = new ArrayList<>();
    private final List<String> requests = new CopyOnWriteArrayList<>(), agents = new CopyOnWriteArrayList<>();
    private final AtomicReference<String> reply = new AtomicReference<>(""), opened = new AtomicReference<>();
    private Field fetcher; private Object original;
    /** While set, GitHub's stand-in holds its reply until the latch opens (the Checking dialog stays up meanwhile). */
    private final AtomicReference<java.util.concurrent.CountDownLatch> hold = new AtomicReference<>();
    /** -e mode notice-no-nearby: only the notice's check from a cold start, without Nearby devices permission. */
    private static final String NOTICE_NO_NEARBY = "notice-no-nearby", NOTICE_WIDE = "notice-wide";

    @Override public void onCreate(Bundle args) { arguments = args == null ? new Bundle() : args; start(); }
    @Override public void onStart() {
        Bundle result = new Bundle();
        try {
            String mode = arguments.getString("mode", "all");
            require(mode.equals("all") || mode.equals(NOTICE_NO_NEARBY) || mode.equals(NOTICE_WIDE), "Unknown -e mode " + mode + " (all, "
                    + NOTICE_NO_NEARBY + " or " + NOTICE_WIDE + ")");
            boolean nearby = !mode.equals(NOTICE_NO_NEARBY);
            admit(nearby);
            if (!nearby) {
                // Consent was given when the automatic check was turned on: the notice only comes after that.
                main(() -> {
                    prefs("app_settings").edit().putBoolean("auto_connect", false).putBoolean("background_connection", false)
                            .putString("theme", arguments.getString("theme", "dark")).putBoolean("update_check_consented", true).commit();
                    OnboardingScreen.markDone(getTargetContext());
                });
                stubGitHub(); watchBrowser();
                noticeColdStart(false);
                result.putString("result", "PASS");
                return;
            }
            if (mode.equals(NOTICE_WIDE)) {
                // Clean Home, chosen on this installation; consent given with the automatic check; a saved scooter.
                main(() -> {
                    prefs("app_settings").edit().putBoolean("auto_connect", false).putBoolean("background_connection", false)
                            .putString("theme", arguments.getString("theme", "dark")).putBoolean("update_check_consented", true)
                            .putString("home_style", "clean").putBoolean("home_style_chosen", true).putString("home_style_origin", "install").commit();
                    ScooterProfiles profiles = new ScooterProfiles(getTargetContext());
                    ScooterProfiles.Profile p = profiles.create("Synthetic update fixture", "000000000000", 0);
                    p.mac = "C0:FF:EE:00:00:01"; p.serial = "Q2538ZZ9US7777777"; profiles.update(p); profiles.select(p.id);
                    OnboardingScreen.markDone(getTargetContext());
                });
                stubGitHub(); watchBrowser();
                activity = (MainActivity) startActivitySync(new Intent(Intent.ACTION_MAIN).setClass(getTargetContext(), MainActivity.class).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
                await(() -> activity.service() != null && activity.getWindow().getDecorView().hasWindowFocus(), "Activity not ready");
                main(() -> require(activity.getWindow().getDecorView().findViewWithTag("hub-scooter-pane") != null, "Clean Home at this size is not on two panes"));
                noticeColdStart(true);
                result.putString("result", "PASS");
                return;
            }
            main(() -> {
                prefs("app_settings").edit().putBoolean("auto_connect", false).putBoolean("background_connection", false)
                        .putString("theme", arguments.getString("theme", "dark")).putString("last_page", "more").putString("more_section", "About").commit();
                ScooterProfiles profiles = new ScooterProfiles(getTargetContext());
                ScooterProfiles.Profile p = profiles.create("Synthetic update fixture", "000000000000", 0);
                p.mac = "C0:FF:EE:00:00:01"; p.serial = "Q2538ZZ9US7777777"; profiles.update(p); profiles.select(p.id);
                OnboardingScreen.markDone(getTargetContext());
            });
            stubGitHub();
            activity = (MainActivity) startActivitySync(new Intent(Intent.ACTION_MAIN).setClass(getTargetContext(), MainActivity.class).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
            await(() -> activity.service() != null && activity.getWindow().getDecorView().hasWindowFocus(), "Activity not ready");
            watchBrowser();
            // Check for updates sat in More's own Updates section, in the menu. Since part 11 (#392) More is Settings, reached
            // from Home by the rider's taps, and Updates is its own row there (settings-updates, with the automatic check's
            // state): the row opens the Updates sheet that holds the automatic check's switch and Check for updates. The
            // saved More section (About) must not stand in the way.
            HubTestPages.reach(this, activity, HubPages.SETTINGS);
            main(() -> require(HubPages.SETTINGS.equals(HubTestPages.current(activity)) && field(activity, "screen") instanceof MoreScreen, "Settings did not open from Home"));
            View[] updatesRow = {null};
            main(() -> updatesRow[0] = HubTestPages.shownTag(activity, "settings-updates"));
            require(updatesRow[0] != null, "Settings has no Updates row");
            HubTestPages.tapView(this, activity, updatesRow[0], "Settings' Updates row");
            // Read on the main thread (tag() walks MoreScreen's dialog list and each dialog's views); updatesSheet() posts there itself.
            await(() -> {
                AtomicReference<Boolean> ok = new AtomicReference<>(false);
                main(() -> { View check = tag("check-updates"), auto = tag("update_auto"); ok.set(check != null && check.isShown() && auto != null && auto.isShown()); });
                return ok.get() && updatesSheet() != null;
            }, "Check for updates is not in Settings' Updates sheet");
            sheet = updatesSheet();

            reply.set(release("v9.9.9", PAGE));
            tap(); require(showing("Check GitHub for updates?") && requests.isEmpty(), "No consent before the first request");
            require(text(dialogView(), "Volt asks GitHub for its latest release. GitHub sees your IP address and your Volt version; nothing else is sent. Volt never downloads or installs anything itself.") != null, "Consent wording");
            screenshot("consent");
            press("Cancel"); settle();
            require(showingCount() == 0 && requests.isEmpty() && !prefs("app_settings").getBoolean("update_check_consented", false), "Cancel sent a request or saved consent");

            tap(); press("Check");
            await(() -> showing("Volt 9.9.9 is available"), "A newer release was not offered");
            require(requests.size() == 1 && requests.get(0).equals("https://api.github.com/repos/JJRicks/volt/releases/latest")
                    && agents.get(0).equals("Volt/" + installed() + " (Android; https://github.com/JJRicks/volt)"), "One request, to GitHub, with Volt's User-Agent");
            require(prefs("app_settings").getBoolean("update_check_consented", false) && text(dialogView(), "Shorter range estimate, longer rides.") != null, "Consent saved and notes shown");
            settle(); SystemClock.sleep(600); screenshot("available");
            press("Open release page"); settle();
            require(PAGE.equals(opened.get()) && showingCount() == 0, "Open release page did not open the release page");

            reply.set(release("v" + installed().replaceAll("-.*", ""), PAGE)); opened.set(null);
            tap(); await(() -> showing("You're up to date"), "The current release was not recognised");
            require(requests.size() == 2 && text(dialogView(), "Close") == null, "Consent is asked only once; one OK closes it"); settle(); SystemClock.sleep(600); screenshot("current"); press("OK"); settle();

            reply.set(null);
            tap(); await(() -> showing("Couldn't check for updates"), "An unreachable GitHub was not explained");
            require(text(dialogView(), "GitHub didn't answer. Check your connection and try again.") != null && text(dialogView(), "Close") == null, "Unreachable wording with a single OK"); press("OK"); settle();

            reply.set(release("v9.9.9", "https://example.com/volt.apk"));
            tap(); await(() -> showing("Couldn't check for updates"), "A reply pointing elsewhere was offered");
            press("OK"); settle();
            require(opened.get() == null, "A page outside Volt's releases was opened");

            // The reply lists the release's APK beside SHA256SUMS and the source zip: Download opens exactly the APK.
            reply.set(releaseWithApk("v9.9.9", APK)); opened.set(null);
            tap(); await(() -> showing("Volt 9.9.9 is available"), "A newer release with its APK was not offered");
            require(text(dialogView(), "Download") != null && text(dialogView(), "Open release page") == null, "Download replaces Open release page");
            main(() -> require(tag(NOTES_CUT) == null, "Short notes say nothing about being cut"));
            require(text(dialogView(), "You have " + installed() + ". Download the new version and install it over this one; your data stays.") != null, "Download wording");
            settle(); SystemClock.sleep(600); screenshot("available-download");
            press("Download"); settle();
            require(APK.equals(opened.get()) && showingCount() == 0, "Download did not open the release's APK");

            // An APK that is not exactly Volt's (here on another host) is never offered: the release page as before.
            reply.set(releaseWithApk("v9.9.9", "https://example.com/JJRicks/volt/releases/download/v9.9.9/volt-9.9.9.apk")); opened.set(null);
            tap(); await(() -> showing("Volt 9.9.9 is available"), "A newer release was not offered");
            require(text(dialogView(), "Download") == null, "A foreign APK was offered");
            press("Open release page"); settle();
            require(PAGE.equals(opened.get()) && showingCount() == 0, "A foreign APK did not fall back to the release page");

            // Notes longer than the dialog shows (1.13.1's ran to 4,480 characters, the cut is 3,000): they end in "…"
            // and a line under them says only the first ones fit, with the APK's Download and with the release page.
            for (boolean apk : new boolean[]{true, false}) {
                String fixture = apk ? releaseWithApk("v9.9.9", APK) : release("v9.9.9", PAGE);
                reply.set(fixture.replace("\"body\":\"Shorter range estimate, longer rides.\"", "\"body\":\"" + longNotes() + "\""));
                opened.set(null);
                tap(); await(() -> showing("Volt 9.9.9 is available"), "A release with long notes was not offered");
                cutLine(apk ? "available-cut-download" : "available-cut");
                press(apk ? "Download" : "Open release page"); settle();
                require((apk ? APK : PAGE).equals(opened.get()) && showingCount() == 0, "The long-notes dialog's button did not open its target");
            }

            noticeColdStart(true);
            result.putString("result", "PASS");
        } catch (Throwable error) {
            result.putString("result", "FAIL"); result.putString("error", error.toString()); error.printStackTrace();
        } finally {
            try { if (fetcher != null) fetcher.set(null, original); } catch (Exception ignored) { }
            result.putInt("assertions", assertions); result.putString("screenshots", screenshots.toString());
            try { if (activity != null) main(() -> activity.finish()); } catch (Throwable ignored) { }
            finish("PASS".equals(result.getString("result")) ? 0 : 1, result);
        }
    }

    /** UpdateCheck.NOTES_CUT_TAG: the line under release notes that were cut. */
    private static final String NOTES_CUT = "update_notes_cut";

    /** Release notes of about 5,000 characters (JSON-escaped): a heading and 90 list items, numbered so the cut shows where it fell. */
    private static String longNotes() {
        StringBuilder notes = new StringBuilder("## Volt 9.9.9\\n\\n");
        for (int i = 1; i <= 90; i++) notes.append("- Note ").append(i).append(": rides, charging and maps work as before, a little better.\\n");
        return notes.toString();
    }

    /**
     * The open dialog's notes were cut: they end on a whole item (its full stop, no "…" after it), and right under their card the line says only the first notes fit,
     * whole (no ellipsis), inside the dialog's width. Scrolled into view for the screenshot.
     */
    private void cutLine(String shot) throws Exception {
        View[] line = {null}, card = {null};
        main(() -> { line[0] = tag(NOTES_CUT); card[0] = tag("update-notes"); });
        require(line[0] instanceof TextView && card[0] instanceof TextView, "Cut notes have no line saying so");
        main(() -> {
            TextView cut = (TextView) line[0], notes = (TextView) card[0];
            require("Only the first notes fit here.".contentEquals(cut.getText()), "The cut line reads \"" + cut.getText() + "\"");
            String shown = notes.getText().toString().trim();
            // Cut at a line break after a whole item, which ends a sentence: no ellipsis after its full stop (F7, Dec 1).
            require(shown.endsWith("a little better.") && !shown.contains("Note 90"), "The notes are not cut at a whole item: " + shown.substring(Math.max(0, shown.length() - 40)));
            require(cut.getParent() == notes.getParent() && ((ViewGroup) cut.getParent()).indexOfChild(cut) == ((ViewGroup) notes.getParent()).indexOfChild(notes) + 1,
                    "The cut line is not right under the notes");
            cut.requestRectangleOnScreen(new android.graphics.Rect(0, 0, cut.getWidth(), cut.getHeight()), true);
        });
        settle(); SystemClock.sleep(400);
        main(() -> {
            TextView cut = (TextView) line[0];
            android.graphics.Rect visible = new android.graphics.Rect();
            require(cut.isShown() && cut.getGlobalVisibleRect(visible) && visible.height() == cut.getHeight() && visible.width() == cut.getWidth(), "The cut line is not fully on screen once scrolled to");
            android.text.Layout layout = cut.getLayout();
            require(layout != null && layout.getEllipsisCount(layout.getLineCount() - 1) == 0 && layout.getLineCount() <= 2, "The cut line is cut itself: " + (layout == null ? "no layout" : layout.getLineCount() + " lines"));
        });
        screenshot(shot);
    }

    /** The browser's views (Open release page, Download) are intercepted: what they would open is kept in opened. */
    private void watchBrowser() {
        addMonitor(new ActivityMonitor() {
            @Override public ActivityResult onStartActivity(Intent intent) {
                if (!Intent.ACTION_VIEW.equals(intent.getAction())) return null;
                opened.set(String.valueOf(intent.getData())); return new ActivityResult(0, null);
            }
        });
    }

    /**
     * The automatic check's "Update available" notice tapped while Volt's activity is not running (UpdateCheckJob's tap:
     * MainActivity with its extra, a new activity). Settings opens with the Checking dialog, GitHub's reply held back; the
     * dialog is still up once the scooter service has bound and the page settled (with Nearby devices; the bind rebuilds
     * Settings, which closed it and dropped the result before, #523 review, finding 1) or at once without it (no bind is
     * coming, the service stays unbound); then the reply: the new release, and Download opens its APK. One request.
     */
    private void noticeColdStart(boolean nearby) throws Exception {
        sheet = null;
        com.jjricks.volt.ScooterService[] kept = {null};
        AtomicReference<MainActivity> next = new AtomicReference<>();
        boolean[] nested = {false};
        Runnable rebuildInside = () -> {
            // Once, from inside the new activity's bind callback: a rebuild there, as Home's refresh does on two panes.
            MainActivity now = next.get();
            if (nested[0] || now == null || now.service() == null) return;
            for (StackTraceElement at : Thread.currentThread().getStackTrace())
                if (at.getMethodName().equals("onServiceConnected")) { nested[0] = true; now.rebuild(); return; }
        };
        android.app.Application.ActivityLifecycleCallbacks created = new android.app.Application.ActivityLifecycleCallbacks() {
            @Override public void onActivityCreated(android.app.Activity a, Bundle b) { if (a instanceof MainActivity) next.set((MainActivity) a); }
            @Override public void onActivityStarted(android.app.Activity a) { }
            @Override public void onActivityResumed(android.app.Activity a) { }
            @Override public void onActivityPaused(android.app.Activity a) { }
            @Override public void onActivityStopped(android.app.Activity a) { }
            @Override public void onActivitySaveInstanceState(android.app.Activity a, Bundle b) { }
            @Override public void onActivityDestroyed(android.app.Activity a) { }
        };
        if (activity != null) {
            if (nearby) {
                // The service outlives the activity with the simulator connected (its work stops ten seconds after Volt
                // leaves, well after the notice's tap): the next bind finds it running and visible() runs its listeners.
                main(() -> require(activity.service().setSimulation(true), "Simulation did not start"));
                await(() -> activity.service().ble.ready(), "The simulated scooter did not connect");
                kept[0] = activity.service();
                main(() -> kept[0].listen(rebuildInside));
            }
            MainActivity old = activity; activity = null;
            main(old::finish);
            await(old::isDestroyed, "Volt's activity did not close before the notice");
        }
        ((android.app.Application) getTargetContext().getApplicationContext()).registerActivityLifecycleCallbacks(created);
        java.util.concurrent.CountDownLatch gate = new java.util.concurrent.CountDownLatch(1); hold.set(gate);
        try {
            reply.set(releaseWithApk("v9.9.9", APK)); opened.set(null);
            int asked = requests.size();
            Intent notice = new Intent(Intent.ACTION_MAIN).setClass(getTargetContext(), MainActivity.class)
                    .putExtra("volt_update_found", true).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
            activity = (MainActivity) startActivitySync(notice);
            String where = nearby ? "with Nearby devices" : "without Nearby devices";
            await(() -> onSettings() && showing("Checking for updates"), "The notice's tap " + where + " did not open Settings with the Checking dialog");
            if (nearby) await(() -> activity.service() != null, "The scooter service did not bind after the notice's tap");
            if (kept[0] != null) require(nested[0] && activity.service() == kept[0], "No rebuild ran inside the bind callback of the running service");
            settle(); SystemClock.sleep(800); settle();
            require(onSettings() && showing("Checking for updates") && text(dialogView(), "Asking GitHub for the latest release…") != null,
                    "The Checking dialog did not outlast " + (nearby ? "the service binding" : "Settings settling") + " after the notice's tap " + where);
            if (!nearby) require(activity.service() == null, "The scooter service bound without Nearby devices permission");
            screenshot(nearby ? "notice-checking" : "notice-checking-no-nearby");
            gate.countDown();
            await(() -> showing("Volt 9.9.9 is available"), "The notice's check " + where + " never showed its result");
            require(requests.size() == asked + 1, "The notice's check " + where + " asked GitHub " + (requests.size() - asked) + " times, not once");
            require(text(dialogView(), "Download") != null, "The notice's result " + where + " offers no Download");
            settle(); SystemClock.sleep(600); screenshot(nearby ? "notice-available" : "notice-available-no-nearby");
            press("Download"); settle();
            require(APK.equals(opened.get()) && showingCount() == 0, "Download after the notice " + where + " did not open the release's APK");
        } finally {
            hold.set(null); gate.countDown();
            ((android.app.Application) getTargetContext().getApplicationContext()).unregisterActivityLifecycleCallbacks(created);
            if (kept[0] != null) { com.jjricks.volt.ScooterService service = kept[0]; main(() -> { service.unlisten(rebuildInside); service.setSimulation(false); }); }
        }
    }
    /** Settings (MoreScreen) is the page on screen. */
    private boolean onSettings() {
        AtomicReference<Boolean> on = new AtomicReference<>(false);
        main(() -> on.set(HubPages.SETTINGS.equals(field(activity, "selectedPage")) && field(activity, "screen") instanceof MoreScreen));
        return on.get();
    }

    private String installed() {
        try { return getTargetContext().getPackageManager().getPackageInfo(getTargetContext().getPackageName(), 0).versionName; }
        catch (PackageManager.NameNotFoundException missing) { throw new IllegalStateException(missing); }
    }
    private static String release(String tag, String url) {
        return "{\"html_url\":\"" + url + "\",\"tag_name\":\"" + tag + "\",\"draft\":false,\"prerelease\":false,"
                + "\"assets\":[{\"name\":\"volt.apk\"}],\"body\":\"Shorter range estimate, longer rides.\"}";
    }
    private static String releaseWithApk(String tag, String apk) {
        String base = "https://github.com/JJRicks/volt/releases/download/" + tag + "/";
        return "{\"html_url\":\"" + PAGE + "\",\"tag_name\":\"" + tag + "\",\"draft\":false,\"prerelease\":false,\"assets\":["
                + "{\"name\":\"SHA256SUMS\",\"state\":\"uploaded\",\"browser_download_url\":\"" + base + "SHA256SUMS\"},"
                + "{\"name\":\"volt-9.9.9-source.zip\",\"state\":\"uploaded\",\"browser_download_url\":\"" + base + "volt-9.9.9-source.zip\"},"
                + "{\"name\":\"volt-9.9.9.apk\",\"state\":\"uploaded\",\"browser_download_url\":\"" + apk + "\"}],"
                + "\"body\":\"Shorter range estimate, longer rides.\"}";
    }
    /** Replaces GitHub in-process: the reply is the fixture, or an IOException when it is null. */
    private void stubGitHub() throws Exception {
        ClassLoader loader = getTargetContext().getClassLoader();
        Class<?> check = Class.forName("com.jjricks.volt.UpdateCheck", true, loader), type = Class.forName("com.jjricks.volt.UpdateCheck$Fetcher", true, loader);
        fetcher = check.getDeclaredField("fetcher"); fetcher.setAccessible(true); original = fetcher.get(null);
        fetcher.set(null, Proxy.newProxyInstance(loader, new Class<?>[]{type}, (proxy, method, args) -> {
            if (!method.getName().equals("get")) return method.getName().equals("hashCode") ? 1 : method.getName().equals("equals") ? proxy == args[0] : "stub";
            requests.add((String) args[0]); agents.add((String) args[1]);
            java.util.concurrent.CountDownLatch gate = hold.get();
            if (gate != null) gate.await(20, java.util.concurrent.TimeUnit.SECONDS);
            String body = reply.get(); if (body == null) throw new java.io.IOException("offline");
            return body;
        }));
    }

    private void tap() { main(() -> tag("check-updates").performClick()); settle(); }
    private void press(String label) {
        main(() -> { TextView button = text(dialogView(), label); require(button != null, "No " + label + " button"); button.performClick(); });
    }
    private boolean showing(String title) { AtomicReference<Boolean> found = new AtomicReference<>(false); main(() -> { View v = dialogView(); found.set(v != null && text(v, title) != null); }); return found.get(); }
    private View dialogView() {
        List<?> list = (List<?>) field(more(), "dialogs");
        for (int i = list.size() - 1; i >= 0; i--) { AlertDialog d = (AlertDialog) list.get(i); if (d.isShowing()) return d.getWindow().getDecorView(); }
        return null;
    }
    /**
     * Dialogs Check for updates opened, showing now. The Updates sheet that holds the row (part 11) is not one of them: it
     * must still be showing under them, so a check that closed it also fails here.
     */
    private int showingCount() {
        AtomicReference<Integer> n = new AtomicReference<>(0);
        main(() -> {
            require(sheet == null || sheet.isShowing(), "The Updates sheet closed under Check for updates");
            int c = 0; for (Object d : (List<?>) field(more(), "dialogs")) if (d != sheet && ((AlertDialog) d).isShowing()) c++; n.set(c);
        });
        return n.get();
    }
    /** The Updates sheet over Settings (MoreScreen.updatesSheet): the showing dialog that holds Check for updates. Main thread. */
    private AlertDialog updatesSheet() {
        AtomicReference<AlertDialog> found = new AtomicReference<>();
        main(() -> { for (Object d : (List<?>) field(more(), "dialogs")) {
            AlertDialog dialog = (AlertDialog) d;
            if (dialog.isShowing() && dialog.getWindow().getDecorView().findViewWithTag("check-updates") != null) found.set(dialog);
        } });
        return found.get();
    }
    private MoreScreen more() { return (MoreScreen) field(activity, "screen"); }
    /** A tagged view in the activity's window or, since Check for updates sits in the Updates sheet (part 11), in a showing dialog. Main thread. */
    private View tag(String tag) {
        View found = activity.getWindow().getDecorView().findViewWithTag(tag);
        if (found != null || !(field(activity, "screen") instanceof MoreScreen)) return found;
        for (Object d : (List<?>) field(more(), "dialogs")) {
            AlertDialog dialog = (AlertDialog) d;
            if (dialog.isShowing() && (found = dialog.getWindow().getDecorView().findViewWithTag(tag)) != null) return found;
        }
        return null;
    }
    private TextView text(View root, String text) {
        if (root instanceof TextView && ((TextView) root).getText().toString().equals(text)) return (TextView) root;
        if (root instanceof ViewGroup) for (int i = 0; i < ((ViewGroup) root).getChildCount(); i++) { TextView t = text(((ViewGroup) root).getChildAt(i), text); if (t != null) return t; }
        return null;
    }

    private void admit(boolean nearby) {
        String hardware = Build.HARDWARE.toLowerCase(Locale.ROOT);
        require(hardware.contains("ranchu") || hardware.contains("goldfish") || Build.PRODUCT.startsWith("sdk_gphone"), "Refusing a physical phone");
        for (String name : new String[]{"app_settings", "profiles", "scooter"}) require(prefs(name).getAll().isEmpty(), "Refusing existing private preferences");
        File[] files = getTargetContext().getFilesDir().listFiles();
        require(files != null && files.length == 0 && getTargetContext().databaseList().length == 0, "Refusing existing private data");
        if (nearby) require(getTargetContext().checkSelfPermission(Manifest.permission.BLUETOOTH_CONNECT) == PackageManager.PERMISSION_GRANTED, "Grant Nearby permission on the emulator first");
        else for (String permission : new String[]{Manifest.permission.BLUETOOTH_SCAN, Manifest.permission.BLUETOOTH_CONNECT})
            require(getTargetContext().checkSelfPermission(permission) != PackageManager.PERMISSION_GRANTED, "-e mode " + NOTICE_NO_NEARBY + " needs Nearby permission not granted (" + permission + " is)");
    }
    private void screenshot(String label) throws Exception {
        File dir = new File(getTargetContext().getExternalFilesDir(null), "update-check-validation"); require(dir.isDirectory() || dir.mkdirs(), "Screenshot directory unavailable");
        File file = new File(dir, arguments.getString("theme", "dark") + "-" + label + ".png");
        android.graphics.Bitmap bitmap = getUiAutomation().takeScreenshot(); require(bitmap != null, "Screenshot unavailable");
        try (FileOutputStream out = new FileOutputStream(file)) { bitmap.compress(android.graphics.Bitmap.CompressFormat.PNG, 100, out); } finally { bitmap.recycle(); }
        screenshots.add(file.getAbsolutePath()); TextCensus.write(this, file);
    }
    private SharedPreferences prefs(String name) { return getTargetContext().getSharedPreferences(name, Context.MODE_PRIVATE); }
    private void settle() { waitForIdleSync(); SystemClock.sleep(300); waitForIdleSync(); }
    private void main(Runnable task) {
        AtomicReference<Throwable> error = new AtomicReference<>();
        runOnMainSync(() -> { try { task.run(); } catch (Throwable failure) { error.set(failure); } });
        if (error.get() != null) throw new IllegalStateException(error.get());
    }
    private void await(BooleanSupplier condition, String message) {
        long end = SystemClock.uptimeMillis() + 10000;
        while (!condition.getAsBoolean() && SystemClock.uptimeMillis() < end) SystemClock.sleep(50);
        require(condition.getAsBoolean(), message);
    }
    private void require(boolean condition, String message) { assertions++; if (!condition) throw new IllegalStateException(message); }
    private Object field(Object target, String name) {
        try { Class<?> type = target.getClass(); while (type != null) { try { Field f = type.getDeclaredField(name); f.setAccessible(true); return f.get(target); } catch (NoSuchFieldException next) { type = type.getSuperclass(); } }
            throw new NoSuchFieldException(name);
        } catch (Exception error) { throw new IllegalStateException(error); }
    }
    private Object invoke(Object target, String name, Class<?>[] types, Object... args) {
        try { Class<?> type = target.getClass(); while (type != null) { try { Method m = type.getDeclaredMethod(name, types); m.setAccessible(true); return m.invoke(target, args); } catch (NoSuchMethodException next) { type = type.getSuperclass(); } }
            throw new NoSuchMethodException(name);
        } catch (Exception error) { throw new IllegalStateException(error); }
    }
}
