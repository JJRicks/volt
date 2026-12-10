package com.jjricks.volt.tests;

import android.Manifest;
import android.bluetooth.BluetoothManager;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.content.pm.PackageManager;
import android.media.AudioAttributes;
import android.media.AudioFormat;
import android.media.AudioManager;
import android.media.AudioTrack;
import android.os.Build;
import android.os.Bundle;
import android.os.SystemClock;
import android.text.Layout;
import android.view.InputDevice;
import android.view.KeyCharacterMap;
import android.view.KeyEvent;
import android.view.MotionEvent;
import android.view.View;
import android.view.ViewGroup;
import android.view.accessibility.AccessibilityNodeInfo;
import android.widget.ScrollView;
import android.widget.TextView;
import java.io.File;
import java.io.FileOutputStream;
import java.lang.reflect.Field;
import java.util.ArrayList;
import java.util.Locale;
import java.util.concurrent.atomic.AtomicReference;
import java.util.function.BooleanSupplier;
import com.jjricks.volt.MainActivity;
import com.jjricks.volt.OnboardingScreen;
import com.jjricks.volt.ScooterProfiles;
import com.jjricks.volt.ScooterService;

/**
 * Fresh disposable emulator only, Bluetooth off; the developer simulator, memory only (no scooter command). Riding mode
 * and the phone's volume buttons (RidingVolumeKeys; owner, Dec 9 2026), with the kit's window ({@code -e size_label}):
 * <ul>
 *   <li>Behaviour, with music playing (a silent media AudioTrack): in Normal a press changes the media volume and shows
 *       Android's volume panel (the control); a button held 2 s owes the one-time question, which shows while stopped,
 *       and the buttons keep working all along (owner, Dec 9); the question comes back after a rebuild (a fold), and
 *       presses while it shows change the volume; Ignore volume buttons saves Ignored, puts the volume back to before
 *       the first held press and brings the slider; in Ignored, 3 s holds of up and down and short presses leave the
 *       volume and show no panel; the slider's − and +, a drag along it and TalkBack's scroll actions set the volume,
 *       and its parts are named; Not now lets the buttons work and never asks again in that session; while moving the
 *       question waits (the buttons still working) and shows once stopped, and Ignore puts back the volume from
 *       before the hold.</li>
 *   <li>Renders and room, dark and light at the default and the largest system font (2.0): Focus with the volume slider
 *       alone; Focus, Halo and Trace with the volume and brightness sliders; Focus with brightness alone; the question;
 *       the tune menu's new choice. Each checks that the sliders are whole on screen, the label is one unbroken line (or
 *       the icon), brightness's sun shows and is read as Brightness, both tracks keep 120 dp and line up, and the
 *       readings keep their room, and notes the measurements.</li>
 * </ul>
 * Font size, theme, media volume and immersive confirmations are read after the refusals and put back in finally.
 * Pictures go to the app's external files (riding-volume-keys).
 */
public final class RidingVolumeKeysValidation extends ValidationPart {
    private static final String KEY = "riding_volume_keys", IGNORE = "Ignore volume buttons", NOT_NOW = "Not now";
    private Bundle args;
    private MainActivity activity;
    private AudioManager audio;
    private AudioTrack music;
    private String profileId, fontBefore, immersiveBefore, label = "", theme = "dark", font = "1";
    private int volumeBefore = -1, maxVolume;
    private boolean fontSet, immersiveSet;
    private int assertions;
    private final ArrayList<String> checks = new ArrayList<>(), screenshots = new ArrayList<>();

    @Override public void onCreate(Bundle arguments) { args = arguments == null ? new Bundle() : arguments; start(); }
    @Override public void onStart() {
        Bundle result = new Bundle();
        try {
            admit();
            audio = getTargetContext().getSystemService(AudioManager.class);
            require(audio != null && !audio.isVolumeFixed(), "This emulator's volume is fixed");
            maxVolume = audio.getStreamMaxVolume(AudioManager.STREAM_MUSIC);
            require(maxVolume >= 10, "Media volume has only " + maxVolume + " steps");
            // Read only after the refusals; put back in finally only what this run changed.
            volumeBefore = audio.getStreamVolume(AudioManager.STREAM_MUSIC);
            fontBefore = shell("settings get system font_scale").trim();
            immersiveBefore = shell("settings get secure immersive_mode_confirmations").trim();
            immersiveSet = true;
            shell("settings put secure immersive_mode_confirmations confirmed");
            main(() -> {
                require(settings().edit().putBoolean("auto_connect", false).putBoolean("background_connection", false).putBoolean("developer_options", true)
                        .putString("theme", "dark").putString("units", "mi").commit(), "Fixture settings failed");
                profileId = new ScooterProfiles(getTargetContext()).create("Synthetic volume fixture", "000000000209", 0).id;
                OnboardingScreen.markDone(getTargetContext());
            });
            activity = (MainActivity) startActivitySync(new Intent(getTargetContext(), MainActivity.class).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
            await(() -> activity.service() != null && activity.getWindow().getDecorView().hasWindowFocus(), "App did not launch", 15000);
            main(() -> require(activity.service().setSimulation(true), "Simulation did not start"));
            await(() -> activity.service().ble.ready(), "Simulation not ready", 15000);
            script("stopped");
            settle();
            label = args.getString("size_label", "size");

            behaviour();
            for (String t : new String[]{"dark", "light"}) for (String f : new String[]{"1", "2"}) renders(t, f);

            main(() -> require(field(activity.service().ble, "gatt") == null, "Fixture opened Bluetooth"));
            result.putString("result", "PASS");
        } catch (Throwable error) {
            result.putString("result", "FAIL"); result.putString("error", String.valueOf(error));
            StringBuilder trace = new StringBuilder(); for (StackTraceElement e : error.getStackTrace()) { if (trace.length() > 1500) break; trace.append(e).append(" | "); }
            result.putString("trace", trace.toString());
            if (activity != null) try { screenshot("failure"); } catch (Throwable ignored) { }
        } finally {
            result.putInt("assertions", assertions); result.putStringArrayList("checks", checks); result.putStringArrayList("screenshots", screenshots);
            result.putBoolean("physical_device_tested", false); result.putInt("scooter_mutations", 0);
            stopMusic();
            if (activity != null) try { main(() -> { if (activity.service() != null && activity.service().simulating()) activity.service().setSimulation(false); activity.finish();
                ScooterService.setUiVisible(false); getTargetContext().stopService(new Intent(getTargetContext(), ScooterService.class)); }); } catch (Throwable ignored) { }
            if (volumeBefore >= 0) try { audio.setStreamVolume(AudioManager.STREAM_MUSIC, volumeBefore, 0); } catch (Throwable ignored) { }
            if (fontSet) try { shell(fontBefore == null || fontBefore.isEmpty() || fontBefore.equals("null") ? "settings delete system font_scale"
                    : "settings put system font_scale " + fontBefore); } catch (Throwable ignored) { }
            if (immersiveSet) try { shell(immersiveBefore == null || immersiveBefore.isEmpty() || immersiveBefore.equals("null")
                    ? "settings delete secure immersive_mode_confirmations" : "settings put secure immersive_mode_confirmations " + immersiveBefore); } catch (Throwable ignored) { }
            finish("PASS".equals(result.getString("result")) ? 0 : 1, result);
        }
    }

    // ---- Behaviour ----

    private void behaviour() throws Exception {
        setting("normal");
        openRiding();
        require(!shown("riding_volume_slider"), "Normal: no volume slider");
        startMusic();
        await(() -> audio.isMusicActive(), "The media AudioTrack is not playing", 5000);
        check(label + ": a silent media track plays, so the volume buttons act on media volume");

        // Normal: a press changes the volume and shows Android's panel (the control for what Ignored must stop).
        volume(5);
        press(KeyEvent.KEYCODE_VOLUME_UP);
        await(() -> volume() == 6, "Normal: volume up did not raise the media volume: " + volume(), 3000);
        await(this::panelShown, "Normal: Android's volume panel did not show (control): " + panelWindows(), 3000);
        await(() -> !panelShown(), "Android's volume panel did not go away", 10000);
        check(label + ": Normal: volume up raised media 5 → 6 and showed Android's volume panel");

        // A 2 s hold: the question is owed at 1.5 s and shows (stopped); the buttons keep working all along (owner, Dec 9).
        int[] at = hold(KeyEvent.KEYCODE_VOLUME_UP, 2200);
        await(() -> offerShowing(), "A 2 s hold did not bring the question", 5000);
        require(at[1] > 6, "The hold's first 1.5 s should have raised the volume (Normal): " + at[1]);
        // The hold usually reaches the emulator's top before 1.5 s, so the presses below (below the top) are the proof
        // that the buttons keep working once the question is owed; here it must at least never come down.
        require(at[2] >= at[1], "The volume fell during the hold: " + at[1] + " → " + at[2]);
        check(label + ": Normal: a 2.2 s hold raised media 6 → " + at[1] + " by 1.6 s and " + at[2] + " by the release; the question showed");
        fitsSheet("riding_volume_offer");

        // A fold (any rebuild) keeps the question owed: the new screen asks it again.
        main(() -> activity.rebuild());
        await(() -> offerShowing(), "The question did not come back after a rebuild", 8000);
        // While it shows the buttons still change the volume, with Android's panel, and the question stays.
        await(() -> !panelShown(), "Android's volume panel did not go away", 10000);
        volume(8);
        press(KeyEvent.KEYCODE_VOLUME_UP);
        await(() -> volume() == 9, "Volume up while the question shows should raise media 8 → 9: " + volume(), 3000);
        await(this::panelShown, "Android's volume panel did not show for a press while the question shows: " + panelWindows(), 3000);
        press(KeyEvent.KEYCODE_VOLUME_DOWN); press(KeyEvent.KEYCODE_VOLUME_DOWN);
        await(() -> volume() == 7, "Volume down while the question shows should lower media 9 → 7: " + volume(), 3000);
        await(() -> !panelShown(), "Android's volume panel did not go away", 10000);
        require(offerShowing(), "A press closed the question");
        check(label + ": the question survives a rebuild; while it shows, up and down change media 8 → 9 → 7 with Android's panel, and it stays");

        // Ignore volume buttons: saved, the volume back where it was before the first held press (6), the slider shown.
        clickOffer(IGNORE);
        await(() -> "ignored".equals(settings().getString(KEY, null)), "Ignore did not save the setting", 3000);
        await(() -> shown("riding_volume_slider"), "The slider did not show after Ignore", 8000);
        await(() -> volume() == 6, "Ignore did not put the volume back to 6: " + volume(), 3000);
        check(label + ": Ignore volume buttons saved Ignored, put media back to 6 and showed the slider");

        // Ignored: long holds and presses of both buttons leave the volume and show no panel.
        volume(7);
        int[] up = hold(KeyEvent.KEYCODE_VOLUME_UP, 3000), down = hold(KeyEvent.KEYCODE_VOLUME_DOWN, 3000);
        press(KeyEvent.KEYCODE_VOLUME_UP); press(KeyEvent.KEYCODE_VOLUME_DOWN); press(KeyEvent.KEYCODE_VOLUME_UP);
        SystemClock.sleep(600);
        require(up[0] == 7 && up[1] == 7 && up[2] == 7 && down[2] == 7 && volume() == 7, "Ignored: the volume moved: " + volume());
        require(!panelShown(), "Ignored: Android's volume panel showed: " + panelWindows());
        require(!offerShowing(), "Ignored: the question showed");
        require(audio.isMusicActive(), "The music stopped");
        check(label + ": Ignored: 3 s holds of up and down and three presses, with music playing, left media at 7 and no panel");
        menuDialogsKeepTheButtons();

        // The slider: − and +, TalkBack's steps, a drag, its names.
        click("riding_volume_up");
        await(() -> volume() == 8, "+ did not raise the volume: " + volume(), 2000);
        click("riding_volume_down"); click("riding_volume_down");
        await(() -> volume() == 6, "− did not lower the volume: " + volume(), 2000);
        main(() -> {
            View track = view("riding_volume_track");
            AccessibilityNodeInfo info = track.createAccessibilityNodeInfo();
            require("Media volume".contentEquals(track.getContentDescription()) && "android.widget.SeekBar".contentEquals(info.getClassName()),
                    "The track is not a named slider for TalkBack: " + track.getContentDescription() + " / " + info.getClassName());
            require(info.getRangeInfo() != null && Math.round(info.getRangeInfo().getCurrent()) == Math.round(100f * 6 / maxVolume),
                    "TalkBack's level is not the volume: " + (info.getRangeInfo() == null ? null : info.getRangeInfo().getCurrent()));
            require(track.performAccessibilityAction(AccessibilityNodeInfo.ACTION_SCROLL_FORWARD, null), "TalkBack's step up was refused");
            require("Volume up".contentEquals(view("riding_volume_up").getContentDescription())
                    && "Volume down".contentEquals(view("riding_volume_down").getContentDescription()), "The − and + are not named");
        });
        await(() -> volume() == 7, "TalkBack's step did not raise the volume: " + volume(), 2000);
        drag(10);
        await(() -> volume() == 10, "A tap along the track did not pick its notch: " + volume(), 2000);
        require(!panelShown(), "The slider showed Android's volume panel");
        check(label + ": the slider's + and −, TalkBack's step and a tap at notch 10 set media to 8, 6, 7 and 10 with no panel; it is named");

        // Not now: a new session, a hold, Not now; then another hold changes the volume again and isn't asked about.
        setting("normal");
        closeRiding(); openRiding();
        volume(5);
        hold(KeyEvent.KEYCODE_VOLUME_UP, 2000);
        await(() -> offerShowing(), "The question did not show in a new session", 5000);
        clickOffer(NOT_NOW);
        await(() -> !offerShowing(), "Not now did not close the question", 3000);
        await(() -> !panelShown(), "Android's volume panel did not go away", 10000);
        volume(5);
        int afterNotNow = volume();
        hold(KeyEvent.KEYCODE_VOLUME_UP, 2000);
        SystemClock.sleep(1500);
        require(!offerShowing(), "The question came back after Not now in the same session");
        require(volume() > afterNotNow, "After Not now the buttons should work again: " + afterNotNow + " → " + volume());
        require("normal".equals(settings().getString(KEY, "normal")), "Not now changed the setting");
        await(() -> !panelShown(), "Android's volume panel did not go away", 10000);
        check(label + ": Not now closed it; the next hold raised media " + afterNotNow + " → " + volume() + " and wasn't asked about again");

        // Council round 2, F05: a mount holding volume DOWN that bounces on a bump (let go for under 0.5 s, then held
        // again): Ignore puts back the volume from before the first press, not the near-muted level the second one saw.
        closeRiding(); openRiding();
        volume(10);
        int[] bounced = hold(KeyEvent.KEYCODE_VOLUME_DOWN, 1200, 100);
        int[] heldDown = hold(KeyEvent.KEYCODE_VOLUME_DOWN, 2000);
        await(() -> offerShowing(), "A bouncing down hold did not bring the question", 5000);
        require(bounced[2] < 10, "The first down press should have lowered the volume: " + bounced[2]);
        clickOffer(IGNORE);
        await(() -> "ignored".equals(settings().getString(KEY, null)), "Ignore did not save the setting", 3000);
        await(() -> shown("riding_volume_slider"), "The slider did not show after Ignore", 8000);
        await(() -> volume() == 10, "Ignore did not put the volume back to 10 (before the bouncing down hold): " + volume(), 3000);
        check(label + ": a down hold that bounced lowered media 10 → " + bounced[2] + " → " + heldDown[2] + "; Ignore put back 10");
        await(() -> !panelShown(), "Android's volume panel did not go away", 10000);
        setting("normal");

        // Council round 1, F06: the question showing at a stop closes when the rider rides off, never comes back while
        // moving (the stopped gate's 2 s hold included), and shows again at the next real stop.
        closeRiding(); openRiding();
        volume(5);
        hold(KeyEvent.KEYCODE_VOLUME_UP, 2000);
        await(() -> offerShowing(), "The question did not show at a stop", 5000);
        script("riding");
        await(() -> !offerShowing(), "Riding off did not close the question", 8000);
        long closedAt = SystemClock.uptimeMillis();
        while (SystemClock.uptimeMillis() - closedAt < 4000) {
            require(!offerShowing(), "The question came back while moving");
            SystemClock.sleep(200);
        }
        require(!takesTaps(), "The tune button still shows while riding");
        script("stopped");
        await(() -> offerShowing(), "The question did not come back at the next stop", 15000);
        clickOffer(NOT_NOW);
        await(() -> !offerShowing(), "Not now did not close the question", 3000);
        await(() -> !panelShown(), "Android's volume panel did not go away", 10000);
        check(label + ": the question closed as the rider rode off, stayed away for 4 s of riding and came back at the next stop");

        // Moving: the question waits for a stop and the buttons keep working meanwhile; it shows once stopped, and Ignore
        // puts back the volume from before the first held press, not one a later press made.
        closeRiding(); openRiding();
        volume(5);
        script("riding");
        await(() -> !takesTaps(), "The tune button did not hide while riding", 15000);
        int[] moving = hold(KeyEvent.KEYCODE_VOLUME_UP, 2000);
        SystemClock.sleep(800);
        require(!offerShowing(), "The question showed while moving");
        require(moving[2] > 5, "The moving hold should have raised the volume: " + moving[2]);
        await(() -> !panelShown(), "Android's volume panel did not go away", 10000);
        volume(8);
        press(KeyEvent.KEYCODE_VOLUME_UP);
        await(() -> volume() == 9, "While the question waits volume up should raise media 8 → 9: " + volume(), 3000);
        press(KeyEvent.KEYCODE_VOLUME_DOWN);
        await(() -> volume() == 8, "While the question waits volume down should lower media 9 → 8: " + volume(), 3000);
        require(!offerShowing(), "The question showed while moving");
        script("stopped");
        await(() -> offerShowing(), "The question did not show once stopped", 15000);
        clickOffer(IGNORE);
        await(() -> "ignored".equals(settings().getString(KEY, null)), "Ignore did not save the setting", 3000);
        await(() -> volume() == 5, "Ignore did not put the volume back to 5 (before the first held press): " + volume(), 3000);
        check(label + ": moving, the question waited while up and down still changed media 8 → 9 → 8; it showed once stopped and Ignore put back 5");
        await(() -> !panelShown(), "Android's volume panel did not go away", 10000);
        closeRiding();
        setting("normal");
    }

    /**
     * Council round 1, F05: Ignored holds while one of the tune menu's own dialogs is open (a schedule time's picker,
     * night vision's consent sheet), as it does on the menu itself. Back closes each without saving.
     */
    private void menuDialogsKeepTheButtons() {
        main(() -> require(settings().edit().putString("riding_night_vision", "scheduled").putString("riding_night_schedule", "custom")
                .remove("riding_night_ride_area").commit(), "night fixture"));
        openMenu();
        volume(7);
        for (String[] row : new String[][]{{"preference_riding_night_starts", "a schedule time's picker"},
                {"preference_riding_night_from", "night vision's consent sheet"}}) {
            main(() -> { View v = menuView(row[0]); require(v != null, "No " + row[0]); require(v.performClick(), row[0] + " did not take the tap"); });
            await(() -> !menuFocused(), row[1] + " did not open over the tune menu", 5000);
            settle();
            int[] held = hold(KeyEvent.KEYCODE_VOLUME_UP, 2000);
            press(KeyEvent.KEYCODE_VOLUME_DOWN);
            SystemClock.sleep(600);
            require(held[1] == 7 && held[2] == 7 && volume() == 7, "Ignored: the volume moved with " + row[1] + " open: " + volume());
            require(!panelShown(), "Ignored: Android's volume panel showed over " + row[1] + ": " + panelWindows());
            require(!menuFocused(), row[1] + " closed on a volume button");
            press(KeyEvent.KEYCODE_BACK);
            await(this::menuFocused, row[1] + " did not close on Back", 5000);
            check(label + ": Ignored: with " + row[1] + " open over the tune menu, a 2 s hold of up and a down press left media at 7 and no panel");
        }
        require(!settings().contains("riding_night_ride_area"), "Back on the consent sheet saved an answer");
        closeMenu();
        main(() -> require(settings().edit().remove("riding_night_vision").remove("riding_night_schedule").commit(), "night fixture back"));
        rebuild();
    }
    private boolean menuFocused() {
        AtomicReference<Boolean> out = new AtomicReference<>(false);
        main(() -> { android.app.AlertDialog d = menu(); out.set(d != null && d.isShowing() && d.getWindow().getDecorView().hasWindowFocus()); });
        return out.get();
    }

    // ---- Renders and room ----

    private void renders(String t, String f) throws Exception {
        theme = t; font = f;
        fontScale(f);
        main(() -> require(settings().edit().putString("theme", t).commit(), "theme"));
        String tag = label + "-" + t + "-font" + f;
        // A level a rider might keep, so the pictures show the track part filled (the checks above leave it at the top).
        await(() -> !panelShown(), "Android's volume panel did not go away", 10000);
        volume(maxVolume / 2);
        setting("ignored");
        brightness("phone");
        layout("focus");
        openRiding();
        roomCheck(tag + " focus, volume alone", true, false);
        screenshot("focus-volume");
        brightness("fixed");
        for (String frame : new String[]{"focus", "halo", "trace"}) {
            layout(frame);
            rebuild();
            roomCheck(tag + " " + frame + ", volume and brightness", true, true);
            screenshot(frame + "-both");
        }
        // Brightness alone (the volume buttons at Normal, the default): the sun is its label.
        closeRiding();
        setting("normal");
        layout("focus");
        openRiding();
        roomCheck(tag + " focus, brightness alone", false, true);
        screenshot("focus-brightness");
        // The question, at this size.
        closeRiding();
        setting("normal");
        brightness("phone");
        layout("focus");
        openRiding();
        hold(KeyEvent.KEYCODE_VOLUME_UP, 1900);
        await(() -> offerShowing(), "The question did not show (" + tag + ")", 5000);
        await(() -> !panelShown(), "Android's volume panel did not go away", 10000);
        fitsSheet("riding_volume_offer");
        screenshot("offer");
        clickOffer(NOT_NOW);
        await(() -> !offerShowing(), "Not now did not close the question", 3000);
        // The tune menu's new choice and its note.
        openMenu();
        main(() -> {
            View selector = menuView("preference-selector-riding_volume_keys");
            require(selector != null, "The tune menu has no volume buttons choice");
            ScrollView scroll = scroller(selector);
            View note = menuView("preference_riding_volume_keys_note");
            require(note != null, "The tune menu has no note under the choice");
            scroll.scrollTo(0, Math.max(0, selector.getTop() - 160));
        });
        settle();
        main(() -> {
            View selector = menuView("preference-selector-riding_volume_keys");
            require(selector.isShown() && selector.getWidth() > 0, "The choice is not on screen");
            for (String word : new String[]{"Normal", "Ignored"}) require(text(selector, word) != null, "The choice has no " + word);
            wordsWhole((TextView) menuView("preference_riding_volume_keys_note"), "the note");
        });
        screenshot("menu");
        closeMenu();
        closeRiding();
        check(tag + ": renders taken (focus with volume alone, focus/halo/trace with both, focus with brightness alone, question, menu)");
    }

    /**
     * The sliders whole on screen: the volume label one unbroken line at 15 sp (or the speaker), brightness's sun named
     * for TalkBack, each track at least 120 dp; with both, the two label slots, − buttons and tracks line up (stacked:
     * the same x and width; side by side: the same widths); the readings keep their room.
     */
    private void roomCheck(String what, boolean volumeShown, boolean brightnessShown) {
        main(() -> {
            View root = activity.getWindow().getDecorView();
            float density = getTargetContext().getResources().getDisplayMetrics().density;
            int[] w = new int[2]; root.getLocationOnScreen(w);
            View row = view("riding_volume_slider"), brightness = root.findViewWithTag("riding_brightness_slider");
            String shownLabel = "", place = "", sunLine = "";
            float trackDp = 0;
            if (volumeShown) {
                require(row != null && row.isShown(), what + ": no volume slider");
                int[] r = new int[2]; row.getLocationOnScreen(r);
                require(r[0] >= w[0] && r[0] + row.getWidth() <= w[0] + root.getWidth() && r[1] + row.getHeight() <= w[1] + root.getHeight(),
                        what + ": the volume slider runs off the screen");
                View track = view("riding_volume_track");
                trackDp = track.getWidth() / density;
                require(trackDp >= 119.5f, what + ": the track is " + trackDp + " dp");
                TextView words = (TextView) view("riding_volume_label");
                View icon = view("riding_volume_icon");
                if (words.getVisibility() == View.VISIBLE) {
                    Layout layout = words.getLayout();
                    require(layout != null && layout.getLineCount() == 1 && layout.getEllipsisCount(0) == 0, what + ": the label wraps or is cut");
                    // Against what Android makes of 15 sp now: from Android 14 large font sizes scale text non-linearly, so
                    // dividing by scaledDensity no longer gives the sp back.
                    float floor = android.util.TypedValue.applyDimension(android.util.TypedValue.COMPLEX_UNIT_SP, 14.9f,
                            getTargetContext().getResources().getDisplayMetrics());
                    require(words.getTextSize() >= floor, what + ": the label shrank to " + words.getTextSize() + " px (15 sp is " + floor + ")");
                    require(words.getWidth() <= ((View) words.getParent()).getWidth(), what + ": the label is wider than its slot");
                    require(icon.getVisibility() != View.VISIBLE, what + ": the label and the icon both show");
                    shownLabel = "\"" + words.getText() + "\"";
                } else {
                    require(icon.getVisibility() == View.VISIBLE, what + ": neither the label nor the icon shows");
                    shownLabel = "the speaker icon";
                }
            } else require(row == null || !row.isShown(), what + ": a volume slider shows with the buttons at Normal");
            if (brightnessShown) {
                require(brightness != null && brightness.isShown(), what + ": no brightness slider");
                int[] b = new int[2]; brightness.getLocationOnScreen(b);
                require(b[0] >= w[0] && b[0] + brightness.getWidth() <= w[0] + root.getWidth() && b[1] + brightness.getHeight() <= w[1] + root.getHeight(),
                        what + ": the brightness slider runs off the screen");
                View sun = root.findViewWithTag("riding_brightness_icon"), brightnessTrack = root.findViewWithTag("riding_brightness_track");
                require(sun != null && sun.isShown() && Math.round(sun.getWidth() / density) == 24, what + ": no 24 dp sun at the brightness row's start");
                require("Brightness".contentEquals(sun.getContentDescription()) && sun.isImportantForAccessibility(),
                        what + ": TalkBack doesn't read the sun as Brightness: " + sun.getContentDescription());
                float brightnessDp = brightnessTrack.getWidth() / density;
                require(brightnessDp >= 119.5f, what + ": the brightness track is " + brightnessDp + " dp");
                sunLine = ", sun + brightness track " + Math.round(brightnessDp) + " dp";
                if (volumeShown) {
                    int[] r = new int[2]; row.getLocationOnScreen(r);
                    boolean beside = Math.abs(b[1] - r[1]) < 4;
                    require(beside || b[1] >= r[1] + row.getHeight(), what + ": the sliders overlap");
                    View volumeTrack = view("riding_volume_track"), volumeSlot = (View) view("riding_volume_label").getParent(),
                            sunSlot = (View) sun.getParent();
                    int[] vt = new int[2], bt = new int[2]; volumeTrack.getLocationOnScreen(vt); brightnessTrack.getLocationOnScreen(bt);
                    require(Math.abs(volumeSlot.getWidth() - sunSlot.getWidth()) <= 1,
                            what + ": the label slots differ: " + volumeSlot.getWidth() + " / " + sunSlot.getWidth() + " px");
                    require(Math.abs(volumeTrack.getWidth() - brightnessTrack.getWidth()) <= 1,
                            what + ": the tracks differ: " + volumeTrack.getWidth() + " / " + brightnessTrack.getWidth() + " px");
                    if (!beside) require(Math.abs(vt[0] - bt[0]) <= 1 && Math.abs(r[0] - b[0]) <= 1,
                            what + ": the stacked tracks don't line up: x " + vt[0] + " / " + bt[0]);
                    place = (beside ? ", beside brightness" : ", above brightness") + ", tracks lined up";
                }
            } else if (brightness != null) require(!brightness.isShown(), what + ": a brightness slider shows on Phone");
            Object screen = field(activity, "screen");
            View body = bodyOf((View) field(screen, "frame"));
            float bodyDp = body.getHeight() / density;
            require(bodyDp >= 200, what + ": the readings keep only " + bodyDp + " dp");
            check(what + ": " + (volumeShown ? shownLabel + ", track " + Math.round(trackDp) + " dp" + place : "no volume slider")
                    + sunLine + ", readings " + Math.round(bodyDp) + " dp tall");
        });
    }

    private static View bodyOf(View frame) {
        ViewGroup group = (ViewGroup) frame;
        for (int i = 0; i < group.getChildCount(); i++) {
            View child = group.getChildAt(i);
            if (child.getLayoutParams() instanceof android.widget.LinearLayout.LayoutParams
                    && ((android.widget.LinearLayout.LayoutParams) child.getLayoutParams()).weight > 0) return child;
        }
        throw new IllegalStateException("No readings area");
    }

    /** The question's words whole: no word broken, nothing cut, the buttons on screen. */
    private void fitsSheet(String tag) {
        main(() -> {
            View body = sheetView(tag);
            require(body != null, "No question sheet");
            for (String button : new String[]{"riding_volume_offer_ignore", "riding_volume_offer_not_now"}) {
                View b = body.findViewWithTag(button);
                require(b != null && b.isShown() && b.getHeight() >= Math.round(48 * getTargetContext().getResources().getDisplayMetrics().density) - 1,
                        "The question's button " + button + " is missing or under 48 dp");
            }
            ArrayList<TextView> texts = new ArrayList<>(); texts(body, texts);
            for (TextView t : texts) wordsWhole(t, "'" + t.getText() + "'");
        });
    }

    private void wordsWhole(TextView words, String what) {
        Layout layout = words.getLayout();
        require(layout != null, what + " is not laid out");
        CharSequence t = words.getText();
        for (int i = 0; i < layout.getLineCount() - 1; i++) {
            int end = layout.getLineEnd(i);
            require(end > 0 && end < t.length() && (Character.isWhitespace(t.charAt(end - 1)) || t.charAt(end - 1) == '-'), "A word breaks across lines in " + what);
        }
        require(layout.getEllipsisCount(layout.getLineCount() - 1) == 0, what + " is cut");
    }

    // ---- Keys and volume ----

    /** A press and release of about 80 ms. */
    private void press(int code) {
        long t = SystemClock.uptimeMillis();
        inject(new KeyEvent(t, t, KeyEvent.ACTION_DOWN, code, 0, 0, KeyCharacterMap.VIRTUAL_KEYBOARD, 0, 0, InputDevice.SOURCE_KEYBOARD));
        SystemClock.sleep(80);
        inject(new KeyEvent(t, SystemClock.uptimeMillis(), KeyEvent.ACTION_UP, code, 0, 0, KeyCharacterMap.VIRTUAL_KEYBOARD, 0, 0, InputDevice.SOURCE_KEYBOARD));
        SystemClock.sleep(150);
    }

    /**
     * A held button as Android sends it: down, repeats from 400 ms every 50 ms, release at ms. Returns the media volume
     * before, 1.6 s in (just after a hold is taken for a mount at 1.5 s), and after the release.
     */
    private int[] hold(int code, long ms) { return hold(code, ms, 300); }

    /** As above, waiting settleMs after the release (a short one lets the next press continue the burst: 0.5 s). */
    private int[] hold(int code, long ms, long settleMs) {
        int[] out = new int[3];
        out[0] = volume();
        out[1] = out[0];
        long down = SystemClock.uptimeMillis();
        inject(new KeyEvent(down, down, KeyEvent.ACTION_DOWN, code, 0, 0, KeyCharacterMap.VIRTUAL_KEYBOARD, 0, 0, InputDevice.SOURCE_KEYBOARD));
        int repeat = 0;
        boolean taken = false;
        for (long next = down + 400; next < down + ms; next += 50) {
            long wait = next - SystemClock.uptimeMillis();
            if (wait > 0) SystemClock.sleep(wait);
            long now = SystemClock.uptimeMillis();
            if (!taken && now - down >= 1600) { out[1] = volume(); taken = true; }
            inject(new KeyEvent(down, now, KeyEvent.ACTION_DOWN, code, ++repeat, 0, KeyCharacterMap.VIRTUAL_KEYBOARD, 0, 0, InputDevice.SOURCE_KEYBOARD));
        }
        long wait = down + ms - SystemClock.uptimeMillis();
        if (wait > 0) SystemClock.sleep(wait);
        inject(new KeyEvent(down, SystemClock.uptimeMillis(), KeyEvent.ACTION_UP, code, 0, 0, KeyCharacterMap.VIRTUAL_KEYBOARD, 0, 0, InputDevice.SOURCE_KEYBOARD));
        SystemClock.sleep(settleMs);
        out[2] = volume();
        return out;
    }

    private void inject(KeyEvent event) { require(getUiAutomation().injectInputEvent(event, true), "Key injection refused: " + event); }

    private int volume() { return audio.getStreamVolume(AudioManager.STREAM_MUSIC); }
    private void volume(int index) {
        audio.setStreamVolume(AudioManager.STREAM_MUSIC, index, 0);
        await(() -> volume() == index, "Media volume did not go to " + index, 2000);
    }

    /** Android's volume panel on screen: a SystemUI window named for the volume dialog, shown. */
    private boolean panelShown() {
        try {
            String dump = shell("dumpsys window windows");
            String[] blocks = dump.split("\n  Window #");
            for (String block : blocks) {
                int end = block.indexOf('\n');
                String head = end < 0 ? block : block.substring(0, end);
                if (!head.toLowerCase(Locale.ROOT).contains("volume")) continue;
                if (block.contains("isOnScreen=true") || block.contains("isVisible=true")) return true;
            }
            return false;
        } catch (Exception e) { throw new IllegalStateException(e); }
    }
    private String panelWindows() {
        try {
            StringBuilder out = new StringBuilder();
            for (String line : shell("dumpsys window windows").split("\n")) if (line.startsWith("  Window #")) out.append(line.trim()).append("; ");
            return out.length() > 1200 ? out.substring(0, 1200) : out.toString();
        } catch (Exception e) { return String.valueOf(e); }
    }

    /** A silent media track, looping: music playing as far as Android's volume keys are concerned. */
    private void startMusic() {
        int rate = 44100;
        music = new AudioTrack.Builder()
                .setAudioAttributes(new AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_MEDIA).setContentType(AudioAttributes.CONTENT_TYPE_MUSIC).build())
                .setAudioFormat(new AudioFormat.Builder().setEncoding(AudioFormat.ENCODING_PCM_16BIT).setSampleRate(rate).setChannelMask(AudioFormat.CHANNEL_OUT_MONO).build())
                .setTransferMode(AudioTrack.MODE_STATIC).setBufferSizeInBytes(rate * 2).build();
        music.write(new short[rate], 0, rate);
        music.setLoopPoints(0, rate, -1);
        music.play();
    }
    private void stopMusic() {
        if (music == null) return;
        try { music.stop(); } catch (Throwable ignored) { }
        try { music.release(); } catch (Throwable ignored) { }
        music = null;
    }

    // ---- Riding mode ----

    private void openRiding() {
        main(() -> activity.openRiding());
        await(() -> field(activity, "riding") != null && "RidingScreen".equals(field(activity, "screen").getClass().getSimpleName()), "Riding mode did not open", 10000);
        settle();
        SystemClock.sleep(800);
    }
    private void closeRiding() {
        main(() -> activity.onBackPressed());
        await(() -> field(activity, "riding") == null, "Back did not close riding mode", 10000);
        settle();
    }
    private void rebuild() {
        main(() -> activity.rebuild());
        await(() -> "RidingScreen".equals(field(activity, "screen").getClass().getSimpleName()), "Riding mode is gone after a rebuild", 10000);
        settle();
        SystemClock.sleep(500);
    }
    private void setting(String value) { main(() -> require(settings().edit().putString(KEY, value).commit(), "setting")); }
    private void brightness(String mode) { main(() -> require(settings().edit().putString("riding_brightness", mode).commit(), "brightness")); }
    private void layout(String frame) {
        main(() -> require(settings().edit().putString("riding_layout_v1_" + profileId, "{\"v\":1,\"frame\":\"" + frame + "\"}").commit(), "layout"));
    }
    private void script(String id) { main(() -> activity.service().ble.setSimulationScript(id)); }
    private boolean takesTaps() {
        AtomicReference<Boolean> out = new AtomicReference<>(false);
        main(() -> out.set((Boolean) call(field(field(activity, "screen"), "disc"), "takesTaps")));
        return out.get();
    }

    private android.app.AlertDialog offerSheet() {
        AtomicReference<android.app.AlertDialog> out = new AtomicReference<>();
        main(() -> { Object screen = field(activity, "screen"); if (screen != null && "RidingScreen".equals(screen.getClass().getSimpleName())) out.set((android.app.AlertDialog) field(screen, "volumeSheet")); });
        return out.get();
    }
    private boolean offerShowing() {
        android.app.AlertDialog d = offerSheet();
        AtomicReference<Boolean> out = new AtomicReference<>(false);
        if (d != null) main(() -> out.set(d.isShowing() && d.getWindow().getDecorView().hasWindowFocus()));
        if (out.get()) { waitForIdleSync(); SystemClock.sleep(400); }
        return out.get();
    }
    private void clickOffer(String words) {
        main(() -> {
            android.app.AlertDialog d = offerSheet();
            require(d != null && d.isShowing(), "No question to answer");
            TextView button = text(d.getWindow().getDecorView(), words);
            require(button != null, "The question has no " + words + " button");
            require(button.performClick(), words + " did not take the tap");
        });
        settle();
    }
    private View sheetView(String tag) {
        android.app.AlertDialog d = offerSheet();
        return d == null ? null : d.getWindow().getDecorView().findViewWithTag(tag);
    }

    private android.app.AlertDialog menu() { return (android.app.AlertDialog) field(field(activity, "screen"), "sheet"); }
    private void openMenu() {
        await(this::takesTaps, "The tune button does not take taps", 10000);
        main(() -> ((View) field(field(activity, "screen"), "picker")).performClick());
        await(() -> { AtomicReference<Boolean> open = new AtomicReference<>(false); main(() -> { android.app.AlertDialog d = menu(); open.set(d != null && d.isShowing()); }); return open.get(); },
                "The tune menu did not open", 5000);
        settle();
    }
    private View menuView(String tag) { return menu().getWindow().getDecorView().findViewWithTag(tag); }
    private void closeMenu() {
        main(() -> menu().dismiss());
        settle();
    }
    private static ScrollView scroller(View v) {
        for (Object p = v.getParent(); p != null; p = ((android.view.ViewParent) p).getParent()) if (p instanceof ScrollView) return (ScrollView) p;
        throw new AssertionError("No scroller");
    }

    private boolean shown(String tag) {
        AtomicReference<Boolean> out = new AtomicReference<>(false);
        main(() -> { View v = view(tag); out.set(v != null && v.isShown()); });
        return out.get();
    }
    private View view(String tag) { return activity.getWindow().getDecorView().findViewWithTag(tag); }
    private void click(String tag) {
        main(() -> { View v = view(tag); require(v != null && v.isShown(), "No " + tag); require(v.performClick(), tag + " did not take the tap"); });
        settle();
    }
    /** A tap on the track at a notch, as a finger would (down and up at its x). */
    private void drag(int notch) {
        main(() -> {
            View track = view("riding_volume_track");
            float density = getTargetContext().getResources().getDisplayMetrics().density;
            float left = 14 * density, right = track.getWidth() - 14 * density;
            float x = left + (right - left) * notch / maxVolume, y = track.getHeight() / 2f;
            long t = SystemClock.uptimeMillis();
            MotionEvent down = MotionEvent.obtain(t, t, MotionEvent.ACTION_DOWN, x, y, 0);
            MotionEvent up = MotionEvent.obtain(t, t + 60, MotionEvent.ACTION_UP, x, y, 0);
            track.dispatchTouchEvent(down); track.dispatchTouchEvent(up);
            down.recycle(); up.recycle();
        });
        settle();
    }

    private void fontScale(String value) throws Exception {
        float want = Float.parseFloat(value);
        if (Math.abs(android.content.res.Resources.getSystem().getConfiguration().fontScale - want) < .01f && !fontSet) return;
        fontSet = true;
        // MainActivity doesn't handle a font size change itself: Android makes it again, so follow the new one.
        android.app.Instrumentation.ActivityMonitor monitor = runner().addMonitor(MainActivity.class.getName(), null, false);
        try {
            shell("settings put system font_scale " + value);
            long until = SystemClock.uptimeMillis() + 6000;
            while (Math.abs(android.content.res.Resources.getSystem().getConfiguration().fontScale - want) > .01f && SystemClock.uptimeMillis() < until) SystemClock.sleep(100);
            require(Math.abs(android.content.res.Resources.getSystem().getConfiguration().fontScale - want) < .01f, "The font size did not change to " + value);
            android.app.Activity made = runner().waitForMonitorWithTimeout(monitor, 10000);
            if (made instanceof MainActivity) activity = (MainActivity) made;
        } finally {
            runner().removeMonitor(monitor);
        }
        await(() -> activity.service() != null && activity.getWindow().getDecorView().hasWindowFocus(), "The app did not come back after the font change", 15000);
        await(() -> activity.service().ble.ready(), "Simulation not ready after the font change", 15000);
        settle();
        SystemClock.sleep(800);
    }

    // ---- Plumbing ----

    private void check(String line) { checks.add(line); }
    private void admit() {
        String hardware = Build.HARDWARE.toLowerCase(Locale.ROOT);
        require(hardware.contains("ranchu") || hardware.contains("goldfish") || Build.PRODUCT.startsWith("sdk_gphone"), "Refusing a physical phone");
        for (String name : new String[]{"app_settings", "profiles", "scooter", "pending_documents", "control_evidence", "onboarding"})
            require(prefs(name).getAll().isEmpty(), "Refusing existing private preferences");
        File[] files = getTargetContext().getFilesDir().listFiles();
        require(files != null && files.length == 0 && getTargetContext().databaseList().length == 0, "Refusing existing private data");
        for (String permission : new String[]{Manifest.permission.BLUETOOTH_SCAN, Manifest.permission.BLUETOOTH_CONNECT})
            require(getTargetContext().checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED, "Grant Nearby permission on the emulator first");
        BluetoothManager manager = getTargetContext().getSystemService(BluetoothManager.class);
        require(manager == null || manager.getAdapter() == null || !manager.getAdapter().isEnabled(), "Emulator Bluetooth must stay off");
    }
    private static TextView text(View view, String text) {
        if (view instanceof TextView && view.isShown() && text.contentEquals(((TextView) view).getText())) return (TextView) view;
        if (view instanceof ViewGroup) for (int i = 0; i < ((ViewGroup) view).getChildCount(); i++) { TextView found = text(((ViewGroup) view).getChildAt(i), text); if (found != null) return found; }
        return null;
    }
    private static void texts(View view, ArrayList<TextView> out) {
        if (view instanceof TextView && view.isShown() && ((TextView) view).getText().length() > 0) out.add((TextView) view);
        if (view instanceof ViewGroup) for (int i = 0; i < ((ViewGroup) view).getChildCount(); i++) texts(((ViewGroup) view).getChildAt(i), out);
    }
    private void screenshot(String name) throws Exception {
        SystemClock.sleep(300);
        File dir = new File(getTargetContext().getExternalFilesDir(null), "riding-volume-keys"); require(dir.isDirectory() || dir.mkdirs(), "Screenshot directory unavailable");
        File file = new File(dir, label + "-" + theme + "-font" + font + "-" + name + ".png");
        android.graphics.Bitmap bitmap = getUiAutomation().takeScreenshot(); require(bitmap != null, "Screenshot unavailable");
        try (FileOutputStream out = new FileOutputStream(file)) { bitmap.compress(android.graphics.Bitmap.CompressFormat.PNG, 100, out); } finally { bitmap.recycle(); }
        screenshots.add(file.getAbsolutePath()); TextCensus.write(runner(), file);
    }
    private String shell(String command) throws Exception {
        StringBuilder out = new StringBuilder();
        try (java.io.BufferedReader reader = new java.io.BufferedReader(new java.io.InputStreamReader(
                new android.os.ParcelFileDescriptor.AutoCloseInputStream(getUiAutomation().executeShellCommand(command))))) {
            for (String line; (line = reader.readLine()) != null; ) out.append(line).append('\n');
        }
        return out.toString();
    }
    private SharedPreferences settings() { return prefs("app_settings"); }
    private SharedPreferences prefs(String name) { return getTargetContext().getSharedPreferences(name, Context.MODE_PRIVATE); }
    private void settle() { waitForIdleSync(); SystemClock.sleep(400); waitForIdleSync(); }
    /** Runs the task on the main thread (inline when already there, as from inside another main task). */
    private void main(ThrowingRunnable task) {
        AtomicReference<Throwable> failure = new AtomicReference<>();
        Runnable run = () -> { try { task.run(); } catch (Throwable t) { failure.set(t); } };
        if (android.os.Looper.myLooper() == android.os.Looper.getMainLooper()) run.run(); else runOnMainSync(run);
        if (failure.get() instanceof RuntimeException) throw (RuntimeException) failure.get();
        if (failure.get() instanceof Error) throw (Error) failure.get();
        if (failure.get() != null) throw new IllegalStateException(failure.get());
    }
    private interface ThrowingRunnable { void run() throws Exception; }
    private void await(BooleanSupplier condition, String message, long ms) {
        long until = SystemClock.uptimeMillis() + ms;
        while (SystemClock.uptimeMillis() < until) { if (condition.getAsBoolean()) return; SystemClock.sleep(150); }
        require(condition.getAsBoolean(), message);
    }
    private void require(boolean condition, String message) { assertions++; if (!condition) throw new IllegalStateException(message); }
    private static Object call(Object target, String name) {
        try { java.lang.reflect.Method m = target.getClass().getDeclaredMethod(name); m.setAccessible(true); return m.invoke(target); }
        catch (ReflectiveOperationException e) { throw new IllegalStateException(e); }
    }
    private Object field(Object target, String name) {
        if (target == null) return null;
        for (Class<?> type = target.getClass(); type != null; type = type.getSuperclass()) {
            try { Field f = type.getDeclaredField(name); f.setAccessible(true); return f.get(target); }
            catch (NoSuchFieldException ignored) { }
            catch (IllegalAccessException e) { throw new IllegalStateException(e); }
        }
        throw new IllegalStateException("No field " + name + " on " + target.getClass().getName());
    }
}
