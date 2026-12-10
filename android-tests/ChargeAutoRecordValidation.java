package com.jjricks.volt;

import com.jjricks.volt.tests.ValidationInstrumentation;
import android.Manifest;
import android.app.Instrumentation;
import android.app.Notification;
import android.app.NotificationManager;
import android.bluetooth.*;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.content.pm.PackageManager;
import android.graphics.Bitmap;
import android.os.*;
import android.service.notification.StatusBarNotification;
import android.text.Layout;
import android.view.View;
import android.view.ViewGroup;
import android.widget.TextView;
import java.io.*;
import java.lang.reflect.*;
import java.util.*;
import java.util.concurrent.CopyOnWriteArrayList;
import java.util.function.BooleanSupplier;
import com.jjricks.volt.tests.TextCensus;

/**
 * Disposable emulator only: Record charges automatically (ChargeAutoRecordPolicy, off by default) on the real service,
 * tick and poll cadence, against an in-process GATT stand-in with a synthesized scooter (modelled on
 * ChargeLiveUnplugValidation). No radio, no phone, nothing sent to a scooter but reads. A run takes about seven minutes.
 *
 * The emulator's Bluetooth adapter is turned on for the run (a charge recording ends at once with Bluetooth off) and
 * back off at the end, as the sweep keeps it.
 *
 * Default mode: off by default and nothing starts; on, a charge starts a recording on screen and out of sight (the
 * background read only: no pushed report); the label comes from the charger setting until detection settles and then
 * from detection (2.0.1: settled detection outranks the setting), else a guess; a short charge is
 * not kept and the recording ends two minutes after charging stops; moving above 4.8 km/h ends it at once and
 * Record rides automatically starts a ride in that moment, while jostling below it doesn't; a hand stop (on the page
 * or from the notification) holds until the scooter stops charging; with the folder full, an automatic recording starts
 * all the same (owner, Nov 19 2026: automatic and manual recordings rotate alike), deletes nothing until it is kept, and
 * a saved recording of either kind rotates the oldest away, the worker then compressing it.
 * Also: a manual recording is left alone and its hand stop holds while the switch is on; a ride started by hand ends an
 * automatic one; with Stay connected in background off a recording keeps going out of sight and the link then ends;
 * a simulated charge records nothing; the status never says "saved" for a recording that was not kept. Terra's review of
 * #415: a hand stop's hold survives a not-charging reading while Volt's own schedule holds the current off; a guessed
 * label is not the charger in effect; an automatic start at the limit deletes nothing until it is kept; out of sight
 * with Stay connected off, riding away still starts the ride before the link is let go. Its review of bd671732: during an
 * automatic recording with a guessed label the owner's charger choice is accepted, labels the recording chosen and
 * ends Charge done by's wait; it stays refused during a manual recording and an automatic one with the chosen charger.
 * Its review of 8be6104f, in #416: a guessed charger is marked as guessed ("· charger guessed") in the status line, the
 * notification, the saved list and the recording's detail.
 *
 * Only "riderules" (owner, Nov 24 2026): plugging in ends a recording ride at once, and the automatic charge recording and
 * the live card follow; unplugging and replugging starts no ride; a ride under 20 s is not kept (see rideRules).
 *
 * Only "riderulesaway" (#643 round 1, finding 4): the owner's main case out of sight. Volt in the background with Stay
 * connected in background off, a ride recording (which keeps the link), then the plug-in: the ride ends, and the link stays
 * up until the automatic charge recording starts and the live card shows. (The "riderules" run is with Volt on screen and
 * Stay connected on, as the class's setup leaves it.)
 *
 * Only "undoshort" (owner, Nov 24 2026): a short ride's message with Undo. On screen, a 6 s ride stopped by hand is held,
 * not deleted; the bar shows the words and a whole Undo button (no cut text, no mid-word break) and Undo brings the ride back,
 * journal and phone files byte for byte, in the ride list again; a tap or key as the bar appears is ignored (the 500 ms tap
 * guard, Dec 10 2026) but TalkBack's activation isn't, a bar shown again at 7.7 s still takes a tap 600 ms in (#1080), a
 * leaving bar takes none, and each bar Undo is noted in the hold trace (not the notice's). Out of sight, two short rides ended by plug-ins: one silent
 * notice with Undo on the quiet channel, the newer replacing the older; its action restores the newer ride and takes the
 * notice away, and the older one is still restorable. Screenshots of the bar and the shade, named by size, theme and text
 * scale (-e size_label, -e theme, -e text_scale).
 *
 * Only "riderulesfull" (#643 round 2, F07): storage full when the plug-in ends a ride (the ride's journal made read-only).
 * The charge-ended stop is tried once, fails with one "Storage full" toast, and the ride keeps recording: no loop of failed
 * writes and toasts while the charging readings keep coming. The rider's Stop (Retry save) then saves it.
 *
 * Only "livecard" (owner, Nov 20 2026): a charge recording, by hand or automatic, in front or out of sight, shows the live
 * charging card as the same charge without one does, promoted to a Live Update or not alike; screenshots of the shade.
 *
 * Mode "page": Battery & charging › Charge history & recordings with the switch, screenshots and a text check for cut
 * or mid-word-broken text; the sweep runs it at 344 dp and 725 dp, both themes, large text. An app with no switch at
 * all (no more_charge_auto_record string: a release sweep's base app) gets the same page and screenshot names at the
 * recording controls and passes; an app that has the string must show the switch.
 */
public final class ChargeAutoRecordValidation extends ValidationInstrumentation {
    private static final long S = 1000L;
    private static final byte OFF = 0, ON = 1;
    private static final String KEY = ChargeAutoRecordPolicy.KEY, HOLD = ChargeAutoRecordPolicy.HOLD_KEY;
    private MainActivity activity;
    private ScooterService service;
    private BleController ble;
    private ScooterProfiles.Profile profile;
    private FakeLink link;
    private int checks;
    private final StringBuilder timeline = new StringBuilder();
    private final ArrayList<String> screenshots = new ArrayList<>();
    private Bundle args = new Bundle();
    private boolean bluetoothTurnedOn;

    @Override public void onCreate(Bundle arguments) { if (arguments != null) args = arguments; start(); }
    @Override public void onStart() {
        Bundle result = new Bundle();
        boolean page = "page".equals(args.getString("mode", ""));
        try {
            admit();
            if (!page) bluetoothOn();
            main(() -> {
                SharedPreferences.Editor edit = settings().edit().putBoolean("auto_connect", false).putBoolean("background_connection", true);
                if (page || "undoshort".equals(args.getString("only", ""))) edit.putString("theme", args.getString("theme", "dark")).putFloat("text_scale", Float.parseFloat(args.getString("text_scale", "1")));
                edit.commit();
                ScooterProfiles profiles = new ScooterProfiles(getTargetContext()); profile = profiles.create("Synthetic auto charge fixture", "000000000000", 0);
                profile.serial = "Q2538ZZ9US7777777"; profile.mac = "C0:FF:EE:00:25:38"; profiles.update(profile); profiles.select(profile.id);
                OnboardingScreen.markDone(getTargetContext());
            });
            activity = (MainActivity) startActivitySync(new Intent(getTargetContext(), MainActivity.class).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
            await(() -> activity.service() != null, 10000, "Service missing"); service = activity.service(); ble = service.ble; waitForIdleSync();
            if (page) pageShots();
            else {
                main(() -> { link = new FakeLink(); link.attach(); });
                await(() -> onMain(() -> ble.ready()), 10000, "Synthetic link never ready");
                log("link ready, not charging");
                // only=limit runs the full-folder step alone, for a quick re-check.
                if ("limit".equals(args.getString("only", ""))) main(() -> settings().edit().putBoolean(KEY, true).commit());
                else if ("stay".equals(args.getString("only", ""))) { main(() -> settings().edit().putBoolean(KEY, true).commit()); stayConnectedOff(); }
                else if ("away".equals(args.getString("only", ""))) { main(() -> settings().edit().putBoolean(KEY, true).commit()); outOfSightStartAndNotificationStop(); }
                else if ("rideaway".equals(args.getString("only", ""))) { main(() -> settings().edit().putBoolean(KEY, true).commit()); rideAwayOutOfSight(); }
                else if ("livecard".equals(args.getString("only", ""))) liveCardWhileRecording();
                else if ("riderules".equals(args.getString("only", ""))) rideRules();
                else if ("riderulesaway".equals(args.getString("only", ""))) rideRulesOutOfSight();
                else if ("riderulesfull".equals(args.getString("only", ""))) rideRulesStorageFull();
                else if ("undoshort".equals(args.getString("only", ""))) undoShortRide();
                else {
                    offByDefault();
                    onScreenSettingThenDetectedAndShortChargeNotKept();
                    motionEndsAndRideStarts();
                    handStopHolds();
                    manualLeftAlone();
                    rideByHand();
                    outOfSightStartAndNotificationStop();
                    rideAwayOutOfSight();
                }
                if (!"stay".equals(args.getString("only", "")) && !"rideaway".equals(args.getString("only", "")) && !"livecard".equals(args.getString("only", ""))
                        && !"riderules".equals(args.getString("only", "")) && !"riderulesaway".equals(args.getString("only", ""))
                        && !"riderulesfull".equals(args.getString("only", "")) && !"undoshort".equals(args.getString("only", ""))) fullFolderRotates();
                if (args.getString("only", "").isEmpty() || "away".equals(args.getString("only", ""))) savedListMarksGuess();
                if (args.getString("only", "").isEmpty()) { stayConnectedOff(); simulationNeverRecords(); }
            }
            result.putString("result", "PASS");
        } catch (Throwable error) {
            result.putString("result", "FAIL"); result.putString("error", error.toString()); error.printStackTrace();
            try { screenshot("failure"); } catch (Throwable ignored) {}
        } finally {
            try { if (activity != null) main(() -> { if (service != null) { if (service.isChargeRecording()) service.stopChargeRecording(); if (service.isRecording()) service.stopRide(); } }); } catch (Throwable ignored) {}
            if (bluetoothTurnedOn) try { shell("cmd bluetooth_manager disable"); } catch (Throwable ignored) {}
            result.putInt("assertions", checks); result.putBoolean("physical_device_tested", false); result.putInt("scooter_mutations", 0);
            result.putString("timeline", timeline.toString()); result.putStringArrayList("screenshots", screenshots);
            finish("PASS".equals(result.getString("result")) ? 0 : 1, result);
        }
    }

    private void admit() {
        String hardware = Build.HARDWARE.toLowerCase(Locale.ROOT);
        require(hardware.contains("ranchu") || hardware.contains("goldfish") || Build.PRODUCT.startsWith("sdk_gphone"), "Physical device refused");
        for (String permission : new String[]{Manifest.permission.BLUETOOTH_SCAN, Manifest.permission.BLUETOOTH_CONNECT, Manifest.permission.POST_NOTIFICATIONS})
            require(getTargetContext().checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED, "Grant emulator permissions first: " + permission);
        require(getTargetContext().getSystemService(BluetoothManager.class).getAdapter() != null, "The emulator has no Bluetooth adapter object");
        require(settings().getAll().isEmpty(), "Refusing existing app settings");
    }
    /** ChargeRecoveryPolicy ends a recording at once with Bluetooth off, which is how the sweep leaves the emulator. */
    private void bluetoothOn() throws Exception {
        BluetoothAdapter adapter = getTargetContext().getSystemService(BluetoothManager.class).getAdapter();
        if (!adapter.isEnabled()) { shell("cmd bluetooth_manager enable"); bluetoothTurnedOn = true; }
        await(adapter::isEnabled, 30000, "Bluetooth did not turn on");
        log("emulator Bluetooth on for the run");
    }
    private void shell(String command) throws IOException {
        try (ParcelFileDescriptor out = getUiAutomation().executeShellCommand(command); InputStream in = new ParcelFileDescriptor.AutoCloseInputStream(out)) {
            byte[] buffer = new byte[1024]; while (in.read(buffer) >= 0) { /* wait for the command to finish */ }
        }
    }

    // ===== Scenarios =====

    private void offByDefault() {
        require(!settings().contains(KEY), "The switch has a stored value before anyone set it");
        main(() -> { link.charging(ON); link.home(); });
        SystemClock.sleep(8 * S);
        require(onMain(() -> !service.isChargeRecording()) && saved().length == 0, "A charge started a recording with the switch off");
        log("off by default: charging for 8 s, nothing recorded");
        unplugAndSettle();
    }

    /**
     * On screen, the charger setting labels it (SETTING) while detection has not settled, and detection replaces it once
     * it settles, here on the other family; unplugged, it ends after two minutes (not 30), and under 10 minutes it isn't kept.
     */
    private void onScreenSettingThenDetectedAndShortChargeNotKept() {
        // 52 W (1 A): no charger family's power, so detection cannot settle until the current rises.
        main(() -> { require(service.setChargeCharger(ChargeSessionStore.Charger.HIGH_SPEED), "Could not choose the charger"); settings().edit().putBoolean(KEY, true).commit(); link.milliamps = 1000; });
        plugIn();
        long started = awaitRecording(10 * S, "on screen");
        require(onMain(() -> chargeStore().automatic() && chargeStore().labelSource() == ChargeSessionStore.LabelSource.SETTING
                && chargeStore().charger() == ChargeSessionStore.Charger.HIGH_SPEED), "Expected the charger setting's high-speed label: " + onMainText(() -> chargeStore().labelSource() + " " + chargeStore().charger()));
        require(onMain(() -> chargeStore().labelAudit() != null && chargeStore().labelAudit().setting == ChargeSessionStore.Charger.HIGH_SPEED && chargeStore().labelAudit().detected == null),
                "The recording's id does not record the setting at its start");
        String chosenStatus = onMainText(() -> service.chargeCaptureStatus());
        require(!chosenStatus.endsWith(T.serviceChargeChargerGuessed("")), "The setting's charger was marked as guessed: " + chosenStatus);
        SystemClock.sleep(12 * S);
        require(onMain(() -> !service.chargerChoosable() && !service.setChargeCharger(ChargeSessionStore.Charger.STOCK)
                && chargeStore().labelSource() == ChargeSessionStore.LabelSource.SETTING && chargeStore().charger() == ChargeSessionStore.Charger.HIGH_SPEED
                && service.chargeCharger() == ChargeSessionStore.Charger.HIGH_SPEED && service.chargerBasis() == ScooterService.ChargerBasis.RECORDING
                && service.effectiveChargeCharger() == ChargeSessionStore.Charger.HIGH_SPEED),
                "Without detection the setting's label did not hold, or the choice opened: " + onMainText(() -> chargeStore().labelSource() + " " + chargeStore().charger() + " " + service.chargerBasis()));
        log("on screen: started " + (started) + " ms after plugging in, label the setting's high-speed, held 12 s at 52 W; notice: " + notice());
        // 104 W (2 A) at 62%: the stock charger's bulk power. Detection settles on stock and replaces the setting's label.
        long raised = SystemClock.elapsedRealtime();
        main(() -> link.milliamps = 2000);
        await(() -> onMain(() -> chargeStore().labelSource() == ChargeSessionStore.LabelSource.DETECTED && chargeStore().charger() == ChargeSessionStore.Charger.STOCK), 40 * S,
                "Settled detection did not replace the setting's label: " + onMainText(() -> chargeStore().labelSource() + " " + chargeStore().charger()));
        require(onMain(() -> service.chargeCharger() == ChargeSessionStore.Charger.HIGH_SPEED && service.chargerBasis() == ScooterService.ChargerBasis.RECORDING
                && service.effectiveChargeCharger() == ChargeSessionStore.Charger.STOCK && service.chargerChoosable()
                && chargeStore().labelAudit().setting == ChargeSessionStore.Charger.HIGH_SPEED && chargeStore().labelAudit().detected == ChargeSessionStore.Charger.STOCK),
                "After detection: the setting changed, detection is not the charger in effect, or the audit is wrong: " + onMainText(() -> service.chargeCharger() + " " + service.chargerBasis() + " " + service.effectiveChargeCharger()));
        log("detection settled on stock " + (SystemClock.elapsedRealtime() - raised) + " ms after the current rose: label detected stock, setting still high-speed, audited");
        // Council #555 F03: both Charger rows name the family in use and say it was detected, never "Auto ·" over a saved choice.
        String estimatesRow = estimatesChargerRow(), historyRow = historyChargerRow();
        String expected = T.mainRowStock() + " | " + T.mainRowDetected();
        require(estimatesRow.equals(expected), "Estimates & charger's Charger row misstates the saved high-speed choice: " + estimatesRow);
        require(historyRow.equals(expected), "Charge history's Charger row misstates the saved high-speed choice: " + historyRow);
        require(onMain(() -> chargeStore().labelSource() == ChargeSessionStore.LabelSource.DETECTED), "The recording ended while the rows were checked");
        log("Charger rows after detection: estimates \"" + estimatesRow + "\", history \"" + historyRow + "\"");
        com.jjricks.volt.tests.HubTestPages.reach(this, activity, HubPages.HOME);
        require(notice().contains("Synthetic") || notice().length() > 0, "No connection notice while recording");
        SystemClock.sleep(15 * S);
        long unplugged = SystemClock.elapsedRealtime();
        main(() -> { link.charging(OFF); link.home(); });
        log("unplugged");
        SystemClock.sleep(60 * S);
        require(onMain(() -> service.isChargeRecording()), "The recording ended within a minute of unplugging, before the two-minute wait");
        await(() -> onMain(() -> !service.isChargeRecording()), ChargeAutoRecordPolicy.CHARGE_OFF_END_MS + 30 * S, "The automatic recording did not end two minutes after unplugging");
        long ended = SystemClock.elapsedRealtime() - unplugged;
        require(ended >= ChargeAutoRecordPolicy.CHARGE_OFF_END_MS - 3 * S, "Ended too early: " + ended + " ms");
        log("ended " + ended + " ms after unplugging; status: " + onMainText(() -> service.chargeCaptureStatus()));
        require(saved().length == 0, "A recording under 10 minutes was kept: " + Arrays.toString(saved()));
        notSaidSaved();
        require(!holds(), "A recording that ended by itself set a hold");
        require(onMain(() -> service.chargeCaptureUnavailable() != null), "Fixture: a new recording could start right after the unplug, so the page check proves nothing");
        String notKeptOnPage = pageStatus();
        require(notKeptOnPage.equals(T.serviceChargeNotKept()), "The page hid the outcome of the recording that just ended: " + notKeptOnPage);
        log("page after the unplug: \"" + notKeptOnPage + "\" (in place of: " + onMainText(() -> service.chargeCaptureUnavailable()) + ")");
        com.jjricks.volt.tests.HubTestPages.reach(this, activity, HubPages.HOME);
    }

    /** Jostling below 4.8 km/h keeps it; above, it ends at once and Record rides automatically starts a ride in that moment. */
    private void motionEndsAndRideStarts() {
        main(() -> settings().edit().putBoolean("auto_record_rides", true).commit());
        plugIn();
        awaitRecording(10 * S, "before motion");
        for (int i = 0; i < 6; i++) { main(() -> link.motion(3)); SystemClock.sleep(S); }
        require(onMain(() -> service.isChargeRecording() && !service.isRecording()), "Jostling at 3 km/h ended the charge recording or started a ride");
        log("jostling at 3 km/h for 6 s: still recording the charge");
        long moved = SystemClock.elapsedRealtime();
        main(() -> link.motion(6));
        await(() -> onMain(() -> !service.isChargeRecording()), 3 * S, "6 km/h did not end the automatic recording");
        long ended = SystemClock.elapsedRealtime() - moved;
        await(() -> onMain(() -> service.isRecording()), 3 * S, "Record rides automatically did not start a ride when the charge recording ended");
        long ride = SystemClock.elapsedRealtime() - moved;
        log("6 km/h: charge recording ended within " + ended + " ms, ride recording running within " + ride + " ms");
        require(!holds(), "Moving away set a hold");
        main(() -> { link.motion(0); link.charging(OFF); link.home(); });
        SystemClock.sleep(3 * S);
        main(() -> { service.stopRide(); settings().edit().putBoolean("auto_record_rides", false).commit(); });
        require(saved().length == 0, "The short recording was kept");
        unplugAndSettle();
    }

    /** A hand stop holds until the scooter stops charging; then plugging in starts again. */
    private void handStopHolds() {
        plugIn();
        awaitRecording(10 * S, "before the hand stop");
        main(() -> service.stopChargeRecording());
        require(holds(), "A hand stop did not store a hold");
        require(saved().length == 0, "A hand-stopped recording under 10 minutes was kept");
        notSaidSaved();
        SystemClock.sleep(10 * S);
        require(onMain(() -> !service.isChargeRecording()), "A recording started again while held, still charging");
        log("hand stop: held for 10 s while still charging");
        // Volt holding the current off itself (here: a schedule write in flight, one of scheduledChargePause's cases) reads
        // exactly like an unplug; the charger is still there, so the hold stays.
        main(() -> { service.chargeSchedule(); set(field(service, "chargeScheduleController"), "busy", true); link.charging(OFF); link.home(); });
        try {
            await(() -> onMain(() -> Double.valueOf(0d).equals(ble.telemetry.number("charging_state"))), 10 * S, "No not-charging reading");
            SystemClock.sleep(6 * S); main(() -> link.home()); SystemClock.sleep(2 * S);
            require(holds(), "A not-charging reading while Volt's own schedule held the current off cleared the hold");
            log("not charging while Volt's schedule holds the current off: still held");
        } finally { main(() -> set(field(service, "chargeScheduleController"), "busy", false)); }
        main(() -> link.home());
        await(() -> !holds(), 10 * S, "A fresh not-charging reading did not end the hold");
        log("unplugged: hold cleared");
        plugIn();
        awaitRecording(10 * S, "after the hold cleared");
        log("plugged in again: recording started");
        main(() -> service.stopChargeRecording());
        unplugAndSettle();
    }

    /**
     * A recording the owner started is never touched: turning the switch on beside it changes nothing, a ride started by
     * hand is still refused, and its hand stop (switch on) holds, so Volt doesn't start recording the charge he just stopped.
     */
    private void manualLeftAlone() {
        main(() -> settings().edit().putBoolean(KEY, false).commit());
        plugIn(); SystemClock.sleep(3 * S);
        require(onMain(() -> !service.isChargeRecording()), "Switch off: a recording started");
        main(() -> require(service.startChargeRecording(ChargeSessionStore.Charger.STOCK), "Could not start a manual recording"));
        main(() -> settings().edit().putBoolean(KEY, true).commit());
        SystemClock.sleep(4 * S);
        require(onMain(() -> service.isChargeRecording() && !chargeStore().automatic()), "The switch ended or replaced a manual recording");
        main(() -> { ChargeSessionStore.Charger saved = service.chargeCharger();
            require(!service.chargerChoosable() && !service.setChargeCharger(ChargeSessionStore.Charger.HIGH_SPEED)
                    && chargeStore().charger() == ChargeSessionStore.Charger.STOCK && service.chargeCharger() == saved, "The charger changed during a manual recording"); });
        main(() -> service.startRide("")); settle();
        require(onMain(() -> service.isChargeRecording() && !service.isRecording()), "A ride started by hand ended a manual recording");
        log("manual recording: untouched by the switch, a ride by hand still refused");
        main(() -> service.stopChargeRecording());
        require(holds(), "A hand stop of a manual recording with the switch on did not hold");
        require(saved().length == 1, "The short manual recording was not kept as before: " + Arrays.toString(saved()));
        require(onMainText(() -> service.chargeCaptureStatus()).startsWith("Charge recording saved"), "A kept manual recording did not say saved");
        SystemClock.sleep(6 * S);
        require(onMain(() -> !service.isChargeRecording()), "An automatic recording started on the charge the owner had just stopped recording");
        log("manual stop: kept, held for 6 s while still charging");
        unplugAndSettle();
        for (File file : saved()) require(file.delete(), "Could not clear the manual recording");
    }

    /** A ride started by hand ends an automatic recording and starts; the stop holds, as a hand stop does. */
    private void rideByHand() {
        plugIn();
        awaitRecording(10 * S, "before a ride started by hand");
        main(() -> service.startRide(""));
        await(() -> onMain(() -> service.isRecording()), 5 * S, "A ride started by hand did not start beside an automatic charge recording");
        require(onMain(() -> !service.isChargeRecording()), "The automatic charge recording kept running beside a ride");
        require(holds(), "A ride started by hand did not hold the charge");
        require(saved().length == 0, "The short recording was kept");
        notSaidSaved();
        log("ride by hand: charge recording ended, ride recording running, held");
        String duringRide = pageStatus();
        require(duringRide.equals(T.serviceChargeFinishRide()), "During a ride the page showed the last outcome, not why a recording can't start: " + duringRide);
        log("page during the ride: \"" + duringRide + "\"");
        com.jjricks.volt.tests.HubTestPages.reach(this, activity, HubPages.HOME);
        main(() -> service.stopRide());
        unplugAndSettle();
    }

    /**
     * Out of sight, no pushed report: only the 15 s background read sees charging. No chosen charger: a guessed label.
     * The notification's Stop (the service action) holds, as the page's does.
     */
    private void outOfSightStartAndNotificationStop() {
        main(() -> require(service.setChargeCharger(null), "Could not set Automatic"));
        ensureFront();
        getTargetContext().startActivity(new Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
        await(() -> onMain(() -> !service.isVisible()), 10000, "Volt never left the foreground");
        SystemClock.sleep(3 * S);
        main(() -> link.charging(ON));
        log("out of sight: charging, no report pushed");
        long plugged = SystemClock.elapsedRealtime();
        awaitOr(() -> onMain(() -> service.isChargeRecording()), StatusCadence.POLL_SLOW_MS + 10 * S, "No automatic recording out of sight");
        require(onMain(() -> !service.isVisible()), "Volt came to the front");
        require(onMain(() -> chargeStore().automatic() && chargeStore().labelSource() != ChargeSessionStore.LabelSource.CHOSEN
                && chargeStore().charger() == ChargeSessionStore.Charger.STOCK), "Expected a stock label not marked as chosen");
        require(onMain(() -> chargeStore().labelSource() == ChargeSessionStore.LabelSource.GUESS), "Expected a guessed label (no charger chosen, nothing detected yet)");
        String guessedStatus = onMainText(() -> service.chargeCaptureStatus());
        require(guessedStatus.endsWith(T.serviceChargeChargerGuessed("")), "The status line showed a guessed charger as known: " + guessedStatus);
        // Owner, Nov 20 2026: where Android takes a Live Update, the recording's card is the one shown without a recording,
        // with no summary line; the guess then shows in Volt (above). The plain card still carries it.
        if (liveUpdateAsked()) await(() -> connection() != null && connection().getNotification().extras.getCharSequence(Notification.EXTRA_SUMMARY_TEXT) == null, 10 * S,
                "The Live Update carried the recording's status line: " + noticeTexts());
        else await(() -> noticeTexts().contains(T.serviceChargeChargerGuessed("")), 10 * S, "The notification showed a guessed charger as known: " + noticeTexts());
        require(onMain(() -> service.chargerBasis() != ScooterService.ChargerBasis.RECORDING && service.effectiveChargeCharger() == null),
                "A guessed label stood in for the charger choice or detection: basis " + onMainText(() -> service.chargerBasis() + " " + service.effectiveChargeCharger()));
        log("out of sight: started " + (SystemClock.elapsedRealtime() - plugged) + " ms after plugging in, label " + onMainText(() -> String.valueOf(chargeStore().labelSource())) + "; notice: " + notice());
        // Terra's review of bd671732: the owner may still choose; the choice labels the recording and is the charger in effect.
        require(onMain(() -> ModelRegistry.chargeReferenceProduct(service.modelDescriptor(service.profiles.active())) == Ut5MaxStockChargeReference.PRODUCT_ID), "The fixture is not a UT5 MAX");
        await(() -> onMain(() -> Integer.valueOf(1).equals(field(scheduleContext(), "charging")) && T.serviceChargerDetection().equals(field(scheduleContext(), "estimateUnavailableReason"))),
                StatusCadence.POLL_SLOW_MS + 10 * S, "Charge done by did not wait for the charger with a guessed label: " + onMainText(() -> String.valueOf(field(scheduleContext(), "estimateUnavailableReason"))));
        require(onMain(() -> service.chargerChoosable() && service.setChargeCharger(ChargeSessionStore.Charger.HIGH_SPEED)), "The charger choice was refused during an automatic recording with a guessed label");
        require(onMain(() -> chargeStore().labelSource() == ChargeSessionStore.LabelSource.CHOSEN && chargeStore().charger() == ChargeSessionStore.Charger.HIGH_SPEED
                && service.chargerBasis() == ScooterService.ChargerBasis.RECORDING && service.effectiveChargeCharger() == ChargeSessionStore.Charger.HIGH_SPEED),
                "The choice did not label the recording or become the charger in effect: " + onMainText(() -> chargeStore().labelSource() + " " + chargeStore().charger() + " " + service.chargerBasis() + " " + service.effectiveChargeCharger()));
        await(() -> onMain(() -> Integer.valueOf(1).equals(field(scheduleContext(), "charging")) && field(scheduleContext(), "estimateUnavailableReason") == null),
                StatusCadence.POLL_SLOW_MS + 10 * S, "Charge done by still waits for the charger after the choice: " + onMainText(() -> String.valueOf(field(scheduleContext(), "estimateUnavailableReason"))));
        require(onMain(() -> !service.chargerChoosable() && !service.setChargeCharger(ChargeSessionStore.Charger.STOCK) && chargeStore().charger() == ChargeSessionStore.Charger.HIGH_SPEED),
                "Once chosen, the recording's charger changed again");
        log("out of sight: the owner chose high-speed during the guessed recording: label " + onMainText(() -> chargeStore().labelSource() + " " + chargeStore().charger()) + ", Charge done by no longer waits");
        String chosenNow = onMainText(() -> service.chargeCaptureStatus());
        require(!chosenNow.endsWith(T.serviceChargeChargerGuessed("")), "The status line still marked the charger as guessed after the owner chose it: " + chosenNow);
        SystemClock.sleep(5 * S);
        getTargetContext().startForegroundService(new Intent(getTargetContext(), ScooterService.class).setAction("STOP_CHARGE_RECORDING"));
        await(() -> onMain(() -> !service.isChargeRecording()), 10 * S, "The notification's Stop did not stop it");
        require(holds(), "The notification's Stop did not hold");
        log("notification Stop: stopped and held; notice: " + notice());
        main(() -> require(service.setChargeCharger(null), "Could not set Automatic again"));
        main(() -> link.charging(OFF));
        await(() -> !holds(), StatusCadence.POLL_SLOW_MS + 10 * S, "The background read's not-charging reading did not end the hold");
        log("out of sight unplugged: hold cleared");
        ensureFront();
    }

    /**
     * Owner, Nov 20 2026 ("when a charge recording is running, the live activity doesn't appear"): the card a charge shows
     * out of sight without a recording (the live charging hold's), then the same charge recorded by hand (in front and
     * out of sight) and automatically (out of sight). Each time the posted connection notice is the live card, Android
     * promotes it or not exactly as the card without a recording, with the same template; a promoted one has no summary,
     * a plain one the recording's status. The notification's Stop still stops the recording. Shade screenshots of each.
     */
    private void liveCardWhileRecording() throws Exception {
        main(() -> { settings().edit().putBoolean(KEY, false).commit(); require(service.setChargeCharger(null), "Could not set Automatic"); });
        ensureFront();
        plugIn();
        await(() -> onMain(() -> Double.valueOf(1d).equals(ble.telemetry.number("charging_state"))), 10 * S, "No charging reading");
        SystemClock.sleep(4 * S);
        leaveVolt();
        await(() -> liveCardPosted(), 20 * S, "No live card after leaving with the scooter charging: " + noticeTexts());
        SystemClock.sleep(4 * S);
        boolean promoted = cardShape("no recording, out of sight", false);
        shade("live-card-no-recording");
        log("Android " + (promoted ? "promoted" : "did not promote") + " the card without a recording (Volt asks: " + liveUpdateAsked() + "); each recording's card must match");

        ensureFront();
        main(() -> require(service.startChargeRecording(ChargeSessionStore.Charger.STOCK), "Could not start a manual recording"));
        await(() -> liveCardPosted(), 10 * S, "No live card for a recording with Volt in front: " + noticeTexts());
        SystemClock.sleep(4 * S);
        require(cardShape("manual recording, Volt in front", true) == promoted, "A recording with Volt in front changed whether the card is a Live Update");
        leaveVolt();
        SystemClock.sleep(4 * S);
        require(cardShape("manual recording, out of sight", true) == promoted, "A recording out of sight changed whether the card is a Live Update");
        shade("live-card-manual-recording");
        getTargetContext().startForegroundService(new Intent(getTargetContext(), ScooterService.class).setAction("STOP_CHARGE_RECORDING"));
        await(() -> onMain(() -> !service.isChargeRecording()), 10 * S, "The notification's Stop did not stop the recording");
        await(() -> liveCardPosted(), 10 * S, "The hold's card did not stay after the recording stopped: " + noticeTexts());
        SystemClock.sleep(4 * S);
        require(cardShape("recording stopped, the hold's card", false) == promoted, "The card after the recording differs");
        log("notification Stop: stopped; " + notice());

        ensureFront();
        unplugAndSettle();
        for (File file : saved()) require(file.delete(), "Could not clear the manual recording");
        main(() -> settings().edit().putBoolean(KEY, true).commit());
        plugIn();
        awaitRecording(10 * S, "for the live card");
        leaveVolt();
        await(() -> liveCardPosted(), 20 * S, "No live card for an automatic recording out of sight: " + noticeTexts());
        SystemClock.sleep(4 * S);
        require(cardShape("automatic recording, out of sight", true) == promoted, "An automatic recording changed whether the card is a Live Update");
        shade("live-card-automatic-recording");
        // #587 F02: unplugged mid-recording, the recording waits for the charger (paused); a promoted card would still read
        // as charging, so the card is the plain one whose text says the charger stopped. Plugged back in, promoted again.
        main(() -> link.charging(OFF));
        log("automatic recording: unplugged out of sight");
        await(() -> onMain(() -> service.isChargeRecording() && chargeStore().chargerPaused()), StatusCadence.POLL_SLOW_MS + 10 * S,
                "The recording did not open a charger pause after the unplug: " + noticeTexts());
        await(() -> liveCardPosted() && String.valueOf(connection().getNotification().extras.getCharSequence(Notification.EXTRA_TEXT)).contains("charger stopped · waiting for it to resume"), 10 * S,
                "The paused recording's card doesn't say the charger stopped: " + noticeTexts());
        SystemClock.sleep(3 * S);
        require(!cardShape("automatic recording, charger stopped", true), "The paused recording's card is still a Live Update: " + noticeTexts());
        // #591 F02: the scooter's level is known here, so the paused card's title carries it ("Charge recording · 72%",
        // once the service has the line: stoppedTitle).
        require(onMain(() -> { ChargeLiveState card = (ChargeLiveState) field(service, "chargeLiveBuilt");
                    return card.kind != ChargeLiveState.Kind.RECONNECTING && card.percent != null; })
                && stoppedTitle().contentEquals(String.valueOf(connection().getNotification().extras.getCharSequence(Notification.EXTRA_TITLE))),
                "The paused recording's card doesn't show the level in its title: " + noticeTexts());
        require(onMainText(() -> T.chargeLiveTitleRecording(Fmt.integer(((ChargeLiveState) field(service, "chargeLiveBuilt")).percent)))
                .contentEquals(String.valueOf(connection().getNotification().extras.getCharSequence(Notification.EXTRA_TITLE))),
                "The paused recording's card title isn't Charge recording with the level: " + noticeTexts());
        shade("live-card-recording-charger-stopped");
        pausedLockScreens();
        main(() -> { link.charging(ON); link.home(); });
        log("automatic recording: plugged back in");
        await(() -> onMain(() -> service.isChargeRecording() && !chargeStore().paused()), 10 * S, "Charging again did not close the charger pause");
        await(() -> liveCardPosted() && !String.valueOf(connection().getNotification().extras.getCharSequence(Notification.EXTRA_TEXT)).contains("charger stopped"), 10 * S,
                "The card did not become the Live Update again after charging resumed: " + noticeTexts());
        SystemClock.sleep(4 * S);
        require(cardShape("automatic recording, charging resumed", true) == promoted, "Charging resumed, but the card is not promoted as before the pause");
        shade("live-card-recording-resumed");
        ensureFront();
        unplugAndSettle();
        main(() -> settings().edit().putBoolean(KEY, false).commit());
        for (File file : saved()) file.delete();
    }
    /**
     * Only "riderules" (owner, Nov 24 2026), his report's sequence on the real service: Record rides automatically and
     * Record charges automatically on, the live charging card on (the default). A ride recording runs; the scooter is
     * plugged in: the ride ends at once, saved as ended by charging, the automatic charge recording starts and the live
     * card shows. The charger is unplugged and replugged (1, 0, 1) with the scooter jostled: no ride starts. A ride under 20 s is not kept,
     * stopped by hand or ended by a charge: no journal, no phone sensor files, no auto-save entry.
     */
    private void rideRules() throws Exception {
        discardShortRides();
        main(() -> settings().edit().putBoolean(KEY, true).putBoolean("auto_record_rides", true).putBoolean(RideAutoExport.ON, true).commit());
        ensureFront();
        // 1. A kept ride (35 s at 12 km/h, about 117 m), then plugged in.
        int before = ridesSaved();
        String ride = autoRide(35);
        for (int i = 0; i < 3; i++) { main(() -> link.motion(0)); SystemClock.sleep(S); }
        require(onMain(() -> service.isRecording()), "The ride ended before the plug-in");
        long plugged = SystemClock.elapsedRealtime();
        plugIn();
        await(() -> onMain(() -> !service.isRecording()), 5 * S, "Plugging in did not end the ride");
        long ended = SystemClock.elapsedRealtime() - plugged;
        RideStore.Summary saved = rideSummary(ride);
        require(saved != null && saved.chargingStop && !saved.automaticStop && ridesSaved() == before + 1, "The ride was not saved as ended by charging: " + (saved == null ? "missing" : saved.stopReason));
        require(onMain(() -> !((Boolean) field(field(service, "autoStart"), "recordHeld"))), "The charge's end of the ride held Record rides automatically");
        require(pendingExport().contains(ride), "The kept ride is not waiting for its auto-save copy");
        log("plugged in mid-ride: ride ended in " + ended + " ms, saved as " + saved.fields().get("stopReason") + ", " + Math.round(saved.shownElapsedMs / 1000.0) + " s");
        awaitRecording(15 * S, "after the charge ended the ride");
        await(() -> liveCardPosted(), 20 * S, "No live charging card after the charge ended the ride: " + noticeTexts());
        log("automatic charge recording started " + (SystemClock.elapsedRealtime() - plugged) + " ms after the plug-in, live card: " + notice());
        screenshot("riderules-charge-after-ride");
        // 2. Unplugged and replugged, jostled: no ride, the charge recording carries on.
        for (int round = 0; round < 2; round++) {
            main(() -> { link.charging(OFF); link.home(); link.battery(); link.motion(2); });
            for (int i = 0; i < 5; i++) { main(() -> link.motion(2)); SystemClock.sleep(S); }
            require(onMain(() -> !service.isRecording()), "An unplug and replug started a ride");
            main(() -> { link.charging(ON); link.home(); link.battery(); });
            SystemClock.sleep(3 * S);
        }
        require(onMain(() -> service.isChargeRecording() && !service.isRecording()), "After the replugs: the charge recording ended or a ride started");
        log("charger 1-0-1 twice, jostled at 2 km/h: no ride, charge recording running");
        // Without a charge recording to block it (Record charges automatically off), the unplug and replug alone must not start a ride.
        main(() -> { service.stopChargeRecording(); settings().edit().putBoolean(KEY, false).commit(); });
        for (int round = 0; round < 2; round++) {
            main(() -> { link.charging(OFF); link.home(); link.battery(); });
            for (int i = 0; i < 6; i++) { main(() -> { link.motion(2); link.status(); }); SystemClock.sleep(S); }
            require(onMain(() -> !service.isRecording() && !service.isChargeRecording()), "An unplug and replug started a ride with no charge recording running");
            main(() -> { link.charging(ON); link.home(); link.battery(); });
            SystemClock.sleep(3 * S);
        }
        log("Record charges automatically off, charger 1-0-1 twice, jostled at 2 km/h: no ride");
        unplugAndSettle();
        long unplugged = SystemClock.elapsedRealtime();
        for (int i = 0; i < 15; i++) { main(() -> { link.motion(2); link.status(); }); SystemClock.sleep(S); }
        require(onMain(() -> !service.isRecording()), "A ride started within 30 s of the last charging reading at 2 km/h");
        await(() -> { main(() -> { link.motion(2); link.status(); }); SystemClock.sleep(300); return onMain(() -> service.isRecording()); }, 30 * S,
                "Record rides automatically never started again after the charger settled off");
        log("unplugged: 2 km/h started a ride again " + (SystemClock.elapsedRealtime() - unplugged) + " ms after the unplug (30 s wait)");
        main(() -> service.stopRide());
        release();
        main(() -> settings().edit().putBoolean(KEY, true).commit());
        await(() -> onMain(() -> !service.phoneSaving()), 10 * S, "That ride never finished saving");

        // 3. A 6 s ride stopped by hand is not kept, nor its phone files or an auto-save entry.
        before = ridesSaved();
        String handShort = autoRide(6);
        main(() -> service.stopRide());
        await(() -> onMain(() -> !service.isRecording() && !service.phoneSaving()), 10 * S, "The short ride never finished saving");
        shortGone(handShort, before, "stopped by hand after 6 s");
        release();

        // 4. An 8 s ride ended by a plug-in is not kept either, and the charge recording still starts.
        String plugShort = autoRide(8);
        main(() -> link.motion(0));
        plugIn();
        await(() -> onMain(() -> !service.isRecording()), 5 * S, "Plugging in did not end the short ride");
        await(() -> onMain(() -> !service.phoneSaving()), 10 * S, "The short ride never finished saving");
        shortGone(plugShort, before, "ended by the plug-in after 8 s");
        awaitRecording(15 * S, "after the charge ended a short ride");
        main(() -> service.stopChargeRecording());
        unplugAndSettle();
        main(() -> settings().edit().putBoolean("auto_record_rides", false).putBoolean(KEY, false).putBoolean(RideAutoExport.ON, false).remove(RideAutoExport.PENDING).commit());
        for (File file : saved()) file.delete();
    }
    private void rideRulesOutOfSight() throws Exception {
        main(() -> settings().edit().putBoolean(KEY, true).putBoolean("auto_record_rides", true).putBoolean("background_connection", false).commit());
        try {
            ensureFront();
            String ride = autoRide(25);
            leaveVolt();
            for (int i = 0; i < 14; i++) { main(() -> link.motion(12)); SystemClock.sleep(S); }
            require(onMain(() -> service.isRecording() && ble.connected() && !service.isVisible()), "Out of sight past the ten-second stop, the ride kept recording and the link");
            for (int i = 0; i < 4; i++) { main(() -> link.motion(0)); SystemClock.sleep(S); }
            long plugged = SystemClock.elapsedRealtime();
            plugIn();
            await(() -> onMain(() -> !service.isRecording()), 20 * S, "Out of sight, plugging in did not end the ride");
            RideStore.Summary saved = rideSummary(ride);
            require(saved != null && saved.chargingStop, "The ride was not saved as ended by charging");
            log("out of sight, Stay connected off: the plug-in ended the ride in " + (SystemClock.elapsedRealtime() - plugged) + " ms");
            SystemClock.sleep(12 * S);
            require(onMain(() -> ble.connected()), "The link was let go with the ride: " + onMainText(() -> ble.state() + " " + ble.message()));
            awaitOr(() -> onMain(() -> service.isChargeRecording()), StatusCadence.POLL_SLOW_MS + 30 * S, "Out of sight, no automatic charge recording after the charge ended the ride");
            await(() -> liveCardPosted(), 20 * S, "Out of sight, no live charging card after the charge ended the ride: " + noticeTexts());
            log("out of sight: charge recording started " + (SystemClock.elapsedRealtime() - plugged) + " ms after the plug-in, link kept; card: " + notice());
            shade("riderules-away-live-card");
        } finally {
            main(() -> settings().edit().putBoolean("background_connection", true).commit());
            ensureFront();
        }
        main(() -> service.stopChargeRecording());
        if (!onMain(() -> ble.ready())) { main(() -> link.attach()); await(() -> onMain(() -> ble.ready()), 10000, "Synthetic link not ready again"); }
        unplugAndSettle();
        main(() -> settings().edit().putBoolean("auto_record_rides", false).putBoolean(KEY, false).commit());
        for (File file : saved()) file.delete();
    }
    private void rideRulesStorageFull() throws Exception {
        main(() -> settings().edit().putBoolean(KEY, true).putBoolean("auto_record_rides", true).commit());
        ensureFront();
        String ride = autoRide(25);
        File journal = new File(new File(getTargetContext().getFilesDir(), "rides"), ride + ".csv");
        int before = tried();
        try {
            require(journal.exists() && journal.setWritable(false, false) && !journal.canWrite(), "Could not make the ride's journal read-only");
            // The folder too, as a full disk is: since #958 the write after a failed one repairs the journal through a copy
            // renamed over it, which a read-only journal alone doesn't stop (a writable copy would replace it).
            require(journal.getParentFile().setWritable(false, false) && !journal.getParentFile().canWrite(), "Could not make the rides folder read-only");
            for (int i = 0; i < 3; i++) { main(() -> link.motion(0)); SystemClock.sleep(S); }
            plugIn();
            // Fifteen seconds of charging readings, each a change the rule looks at.
            for (int i = 0; i < 15; i++) { main(() -> { link.charging(ON); link.home(); link.status(); }); SystemClock.sleep(S); }
            int tries = tried() - before;
            String error = onMainText(() -> String.valueOf(service.recordingError()));
            require(onMain(() -> service.isRecording() && ride.equals(service.rides.activeId())), "The ride ended although its journal could not be written");
            require(tries == 1, "Storage full: the charge-ended stop was tried " + tries + " times in 15 s of charging readings, not once");
            require(error.startsWith("Storage full"), "The failed stop did not say so: " + error);
            log("storage full, plugged in: the stop was tried " + tries + " time over 15 s of charging readings; the ride still records; error: " + error);
            screenshot("riderules-storage-full");
        } finally {
            journal.getParentFile().setWritable(true, true);
            journal.setWritable(true, true);
        }
        // The rider frees space and taps Stop: that is Retry save.
        main(() -> service.stopRide());
        await(() -> onMain(() -> !service.isRecording()), 5 * S, "Retry save did not end the ride");
        RideStore.Summary saved = rideSummary(ride);
        require(saved != null && !saved.chargingStop && onMainText(() -> String.valueOf(service.recordingError())).equals("null"),
                "Retry save did not save the ride: " + (saved == null ? "missing" : saved.stopReason));
        log("Retry save: the ride saved (" + Math.round(saved.shownElapsedMs / 1000.0) + " s); tries still " + (tried() - before));
        awaitRecording(30 * S, "after Retry save");
        main(() -> service.stopChargeRecording());
        unplugAndSettle();
        main(() -> settings().edit().putBoolean("auto_record_rides", false).putBoolean(KEY, false).commit());
        for (File file : saved()) file.delete();
    }
    private void undoShortRide() throws Exception {
        discardShortRides();
        String label = args.getString("size_label", "phone") + "-" + args.getString("theme", "dark") + "-" + args.getString("text_scale", "1").replace('.', '_');
        File heldRoot = new File(getTargetContext().getNoBackupFilesDir(), "rides-held");
        File phoneDir = new File(getTargetContext().getFilesDir(), "phone-rides");
        main(() -> settings().edit().putBoolean("auto_record_rides", true).putBoolean(KEY, false).commit());
        ensureFront();
        // 1. On screen: a 6 s ride stopped by hand.
        int before = ridesSaved();
        String id = autoRide(6);
        main(() -> service.stopRide());
        await(() -> onMain(() -> !service.isRecording() && !service.phoneSaving()), 10 * S, "The short ride never finished saving");
        File held = new File(heldRoot, id);
        require(rideSummary(id) == null && ridesSaved() == before && new File(held, id + ".csv").isFile(), "The short ride was not held for Undo: " + Arrays.toString(held.list()));
        require(!new File(phoneDir, id + "-phone.csv").exists(), "Its phone file was left in the ride's folder");
        Map<String, byte[]> heldFiles = new TreeMap<>();
        for (File f : held.listFiles()) heldFiles.put(f.getName(), java.nio.file.Files.readAllBytes(f.toPath()));
        log("on screen, a 6 s ride stopped by hand: held, not listed; held files " + heldFiles.keySet());
        await(() -> undoBar() != null, 5 * S, "No Undo bar after the short ride on screen");
        settle();
        View bar = undoBar();
        TextView button = (TextView) onMainView(() -> bar.findViewWithTag(ShortRideUndoBar.BUTTON_TAG));
        require(button != null, "The bar has no Undo button");
        main(() -> {
            require(button.getText().toString().equals(T.dashboardUndo()) && button.getLayout() != null && button.getLayout().getLineCount() == 1
                    && button.getLayout().getEllipsisCount(0) == 0, "The Undo button is not whole: " + button.getText());
            boolean words = false;
            for (int i = 0; i < ((ViewGroup) bar).getChildCount(); i++) { View child = ((ViewGroup) bar).getChildAt(i);
                if (child instanceof TextView && child != button && T.serviceRideNotSavedShort().contentEquals(((TextView) child).getText())) words = true; }
            require(words, "The bar does not say the ride wasn't saved");
            textProblems(bar);
            int[] at = new int[2]; bar.getLocationOnScreen(at);
            require(at[1] + bar.getHeight() <= bar.getRootView().getHeight() && at[0] >= 0 && at[0] + bar.getWidth() <= bar.getRootView().getWidth(), "The bar runs off the screen");
        });
        require(onMain(() -> service.undoOffer() != null) && noticeOf(81) == null, "On screen there should be the bar only, no notice");
        screenshot("undo-bar-" + label);
        // The tap guard (owner, Dec 10 2026): a tap as the bar appears is ignored, the bar and its offer stay; a tap after
        // the guard brings the ride back. Each is noted in the hold trace.
        List<String> traceBefore = new ArrayList<>(); main(() -> traceBefore.addAll(service.undoTrace()));
        // "Ride kept" is a toast: read from the accessibility events, as SecurityHoldValidation does.
        List<String> toasts = new CopyOnWriteArrayList<>();
        getUiAutomation().setOnAccessibilityEventListener(event -> {
            if (event.getEventType() != android.view.accessibility.AccessibilityEvent.TYPE_NOTIFICATION_STATE_CHANGED) return;
            if (!getTargetContext().getPackageName().contentEquals(String.valueOf(event.getPackageName()))) return;
            for (CharSequence t : event.getText()) if (t != null) toasts.add(t.toString());
        });
        main(() -> { set(field(activity, "undoBar"), "shownAt", SystemClock.elapsedRealtime()); button.performClick(); });
        settle();
        require(undoBar() == bar && rideSummary(id) == null && onMainText(() -> service.undoOffer()).equals(id), "A tap inside the guard was not ignored");
        List<String> traceInside = new ArrayList<>(); main(() -> traceInside.addAll(service.undoTrace()));
        require(!traceInside.equals(traceBefore) && traceInside.get(traceInside.size() - 1).matches("undo\\.bar\\.inside \\d+ \\d+ ignored"),
                "The ignored tap was not traced: " + traceInside);
        require(!toasts.contains(String.valueOf(T.serviceRideKept())), "An ignored tap said Ride kept: " + toasts);
        // Keys keep the guard (#1080 F01): the confirm key on the Undo as the bar appears is ignored too.
        main(() -> {
            set(field(activity, "undoBar"), "shownAt", SystemClock.elapsedRealtime());
            button.dispatchKeyEvent(new android.view.KeyEvent(android.view.KeyEvent.ACTION_DOWN, android.view.KeyEvent.KEYCODE_DPAD_CENTER));
            button.dispatchKeyEvent(new android.view.KeyEvent(android.view.KeyEvent.ACTION_UP, android.view.KeyEvent.KEYCODE_DPAD_CENTER));
        });
        settle();
        List<String> traceKey = new ArrayList<>(); main(() -> traceKey.addAll(service.undoTrace()));
        require(undoBar() == bar && rideSummary(id) == null && !traceKey.equals(traceInside)
                && traceKey.get(traceKey.size() - 1).matches("undo\\.bar\\.inside \\d+ \\d+ ignored"), "A key inside the guard was not ignored: " + traceKey);
        SystemClock.sleep(ShortRideUndoGuard.GUARD_MS + 100);
        main(() -> button.performClick());
        await(() -> rideSummary(id) != null, 5 * S, "Undo did not bring the ride back");
        require(undoBar() == null && onMain(() -> service.undoOffer() == null), "The bar stayed after Undo");
        List<String> traceAfter = new ArrayList<>(); main(() -> traceAfter.addAll(service.undoTrace()));
        require(traceAfter.get(traceAfter.size() - 1).matches("undo\\.bar\\.outside \\d+ \\d+ restored"), "The Undo was not traced: " + traceAfter);
        await(() -> toasts.contains(String.valueOf(T.serviceRideKept())), 5 * S, "The Undo did not say Ride kept");
        await(() -> onMain(() -> !bar.isAttachedToWindow()), 5 * S, "The undone bar was never removed");
        screenshot("undo-kept-" + label);
        getUiAutomation().setOnAccessibilityEventListener(null);
        log("tap guard: a tap as the bar appeared was ignored (" + traceInside.get(traceInside.size() - 1) + "); after the guard Undo restored (" + traceAfter.get(traceAfter.size() - 1) + ")");
        require(ridesSaved() == before + 1 && !held.exists(), "After Undo: not listed, or still held");
        for (Map.Entry<String, byte[]> f : heldFiles.entrySet()) {
            File back = f.getKey().endsWith(".csv") && f.getKey().startsWith(id + "-") ? new File(phoneDir, f.getKey()) : new File(new File(getTargetContext().getFilesDir(), "rides"), f.getKey());
            require(back.isFile() && Arrays.equals(java.nio.file.Files.readAllBytes(back.toPath()), f.getValue()), "Not restored byte for byte: " + f.getKey());
        }
        RideStore.Summary restored = rideSummary(id);
        log("Undo on screen: the ride is back (" + Math.round(restored.shownElapsedMs / 1000.0) + " s), files byte for byte, the bar gone");
        release();

        // 1b. Its motion (owner, #651): it rises and fades in, and sinks and fades out; with animations removed it simply
        // appears and goes. The scale this run found is put back.
        String foundScale = shellOut("settings get global animator_duration_scale").trim();
        try {
            shell("settings put global animator_duration_scale 10");
            await(() -> onMain(Motion::enabled), 5 * S, "Animations did not come on at 10x");
            String slow = discardOnScreen();
            await(() -> undoBar() != null, 5 * S, "No Undo bar at 10x");
            SystemClock.sleep(900);
            View entering = undoBar();
            float[] mid = new float[2]; main(() -> { mid[0] = entering.getAlpha(); mid[1] = entering.getTranslationY(); });
            require(mid[0] > 0 && mid[0] < 1 && mid[1] > 0, "At 10x the bar is not rising and fading in: alpha " + mid[0] + ", " + mid[1] + " px below");
            screenshot("undo-bar-entering-" + label);
            SystemClock.sleep(2500);
            main(() -> require(entering.getAlpha() == 1 && entering.getTranslationY() == 0, "The bar did not settle in its place"));
            View enteringButton = onMainView(() -> entering.findViewWithTag(ShortRideUndoBar.BUTTON_TAG));
            main(() -> enteringButton.performClick());
            SystemClock.sleep(400);
            main(() -> require(entering.isAttachedToWindow() && entering.getAlpha() < 1 && entering.getTranslationY() > 0, "At 10x the bar did not sink and fade out"));
            // A bar on its way out takes no tap (nothing is traced for it).
            List<String> leavingTrace = new ArrayList<>(); main(() -> { leavingTrace.addAll(service.undoTrace()); enteringButton.performClick(); });
            require(onMain(() -> service.undoTrace().equals(leavingTrace)), "The leaving bar's Undo took a tap");
            await(() -> onMain(() -> !entering.isAttachedToWindow()), 5 * S, "The leaving bar was never removed");
            await(() -> rideSummary(slow) != null, 5 * S, "Undo at 10x did not bring the ride back");
            log("motion: at 10x the bar rose and faded in (alpha " + mid[0] + ", " + Math.round(mid[1]) + " px to go), then sank and faded out");
            release();
            shell("settings put global animator_duration_scale 0");
            await(() -> onMain(() -> !Motion.enabled()), 5 * S, "Animations did not go off");
            String still = discardOnScreen();
            await(() -> undoBar() != null, 5 * S, "No Undo bar with animations removed");
            View instant = undoBar();
            // TalkBack's (and Switch Access's) activation skips the guard (#1080 F01): it needs the Undo focused first, so
            // it is never the stray tap. Taken here as the bar appears.
            main(() -> {
                require(instant.getAlpha() == 1 && instant.getTranslationY() == 0, "With animations removed the bar moved: alpha " + instant.getAlpha() + ", " + instant.getTranslationY());
                set(field(activity, "undoBar"), "shownAt", SystemClock.elapsedRealtime());
                require(instant.findViewWithTag(ShortRideUndoBar.BUTTON_TAG).performAccessibilityAction(android.view.accessibility.AccessibilityNodeInfo.ACTION_CLICK, null),
                        "The Undo took no accessibility click");
                require(instant.getParent() == null, "With animations removed the bar did not go at once");
            });
            await(() -> rideSummary(still) != null, 5 * S, "Undo with animations removed did not bring the ride back");
            List<String> traceAssist = new ArrayList<>(); main(() -> traceAssist.addAll(service.undoTrace()));
            require(traceAssist.get(traceAssist.size() - 1).matches("undo\\.bar\\.assist \\d+ \\d+ restored"), "The assistive Undo was not taken inside the guard: " + traceAssist);
            log("motion: with animations removed the bar appeared in place and went at once; an accessibility click as it appeared restored ("
                    + traceAssist.get(traceAssist.size() - 1) + ")");
            release();
            // A bar shown again late in its time (#1080 F02): as a recreation would at 7.7 s of its 8 s, the bar is shown
            // again with what is left and a fresh guard; it stays past that guard, and a tap 600 ms after it appears counts.
            String late = discardOnScreen();
            await(() -> undoBar() != null, 5 * S, "No Undo bar for the late showing");
            View early = undoBar();
            main(() -> {
                set(service, "undoOfferedAt", SystemClock.elapsedRealtime() - 7_700);
                set(activity, "undoBarShown", null);
                invoke(activity, "maybeShowUndoBar", new Class<?>[0]);
            });
            View again = undoBar();
            require(again != null && again != early, "The bar was not shown again");
            long[] shownAgain = new long[1]; main(() -> shownAgain[0] = (Long) field(field(activity, "undoBar"), "shownAt"));
            SystemClock.sleep(Math.max(0, shownAgain[0] + 600 - SystemClock.elapsedRealtime()));
            main(() -> {
                require(again.isAttachedToWindow() && activity.getWindow().getDecorView().findViewWithTag(ShortRideUndoBar.TAG) == again,
                        "The bar shown again at 7.7 s went before a tap after its guard could count");
                again.findViewWithTag(ShortRideUndoBar.BUTTON_TAG).performClick();
            });
            await(() -> rideSummary(late) != null, 5 * S, "A tap 600 ms after the late bar appeared did not bring the ride back");
            List<String> traceLate = new ArrayList<>(); main(() -> traceLate.addAll(service.undoTrace()));
            require(traceLate.get(traceLate.size() - 1).matches("undo\\.bar\\.outside \\d+ \\d+ restored"), "The late Undo was not traced: " + traceLate);
            log("late showing: shown again at 7.7 s, the bar stayed past its fresh guard and a tap 600 ms in restored (" + traceLate.get(traceLate.size() - 1) + ")");
            release();
        } finally {
            shell("settings put global animator_duration_scale " + (foundScale.isEmpty() || foundScale.equals("null") ? "1" : foundScale));
        }

        // 2. Out of sight: a short ride ended by a plug-in posts the notice; Volt coming on screen while it is live shows the bar
        // for it and retires the notice, one Undo at a time (#651 F04, F05). Then a second one replaces the offer.
        String first = autoRide(6);
        leaveVolt();
        main(() -> link.motion(0)); plugIn();
        await(() -> onMain(() -> !service.isRecording()), 10 * S, "Out of sight, plugging in did not end the short ride");
        await(() -> noticeOf(81) != null, 10 * S, "Out of sight, no notice with Undo");
        require(rideSummary(first) == null && new File(new File(heldRoot, first), first + ".csv").isFile(), "Out of sight, the short ride was not held");
        unplugAndSettle();
        ensureFront();
        await(() -> undoBar() != null && noticeOf(81) == null, 5 * S, "Back on screen with the notice live: no bar, or the notice stayed");
        require(onMainText(() -> service.undoOffer()).equals(first), "The bar is not for the ride discarded out of sight");
        log("back on screen with the notice live: the bar shows for that ride, the notice went");
        // Record rides automatically waits 30 s after an unplug: the second ride is started by hand.
        main(() -> service.startRide(""));
        await(() -> onMain(() -> service.isRecording()), 5 * S, "The second ride did not start");
        String second = onMainText(() -> service.rides.activeId());
        for (int i = 0; i < 6; i++) { main(() -> { link.motion(12); link.status(); }); SystemClock.sleep(S); }
        leaveVolt();
        main(() -> link.motion(0)); plugIn();
        await(() -> onMain(() -> !service.isRecording() && !service.phoneSaving()), 10 * S, "Out of sight, the second short ride never ended");
        await(() -> noticeOf(81) != null && new File(new File(heldRoot, second), second + ".csv").isFile(), 10 * S, "No notice, or the second ride not held");
        int undoNotices = 0; for (StatusBarNotification n : getTargetContext().getSystemService(NotificationManager.class).getActiveNotifications()) if (n.getId() == 81) undoNotices++;
        StatusBarNotification notice = noticeOf(81);
        Notification n = notice.getNotification();
        NotificationManager manager = getTargetContext().getSystemService(NotificationManager.class);
        android.app.NotificationChannel channel = manager.getNotificationChannel(n.getChannelId());
        require(undoNotices == 1, "More than one Undo notice: " + undoNotices);
        require(T.serviceRideNotSavedShort().contentEquals(n.extras.getCharSequence(Notification.EXTRA_TITLE)) && n.actions != null && n.actions.length == 1
                && T.dashboardUndo().contentEquals(n.actions[0].title), "The notice doesn't say it with Undo: " + n.extras.getCharSequence(Notification.EXTRA_TITLE));
        require(LiveNotices.QUIET_CHANNEL.equals(n.getChannelId()) && channel != null && channel.getSound() == null && !channel.shouldVibrate()
                && n.getTimeoutAfter() == ScooterService.UNDO_NOTICE_MS, "The notice isn't silent on the quiet channel with its 10 minute timeout: " + n.getChannelId());
        log("out of sight: one silent notice with Undo on " + n.getChannelId() + ", " + n.getTimeoutAfter() / 60000 + " min timeout; both rides held");
        shade("undo-notice-" + label);
        n.actions[0].actionIntent.send();
        await(() -> rideSummary(second) != null && noticeOf(81) == null, 10 * S, "The notice's Undo did not restore the newer ride and take the notice away");
        require(rideSummary(first) == null && new File(heldRoot, first).isDirectory(), "The older ride left the hold");
        require(onMain(() -> service.undoShortRide(first)) && rideSummary(first) != null, "The older ride, its notice replaced, could not be restored");
        log("the notice's Undo restored the newer ride and went; the older one restored too");
        unplugAndSettle();

        // 3. The notice's body (#651 F04): tapping it opens Volt on the bar for its ride; that Undo restores it.
        ensureFront();
        main(() -> service.startRide(""));
        await(() -> onMain(() -> service.isRecording()), 5 * S, "The third ride did not start");
        String third = onMainText(() -> service.rides.activeId());
        for (int i = 0; i < 6; i++) { main(() -> { link.motion(12); link.status(); }); SystemClock.sleep(S); }
        leaveVolt();
        main(() -> link.motion(0)); plugIn();
        await(() -> onMain(() -> !service.isRecording() && !service.phoneSaving()) && noticeOf(81) != null, 10 * S, "Out of sight, no notice for the third ride");
        android.app.ActivityOptions tap = android.app.ActivityOptions.makeBasic();
        if (Build.VERSION.SDK_INT >= 34) tap.setPendingIntentBackgroundActivityStartMode(android.app.ActivityOptions.MODE_BACKGROUND_ACTIVITY_START_ALLOWED);
        noticeOf(81).getNotification().contentIntent.send(getTargetContext(), 0, null, null, null, null, tap.toBundle());
        await(() -> onMain(() -> service.isVisible()) && undoBar() != null && noticeOf(81) == null, 10 * S, "Tapping the notice did not open Volt on the bar for its ride");
        require(onMainText(() -> service.undoOffer()).equals(third), "The bar is not for the tapped notice's ride");
        View tappedBar = undoBar();
        SystemClock.sleep(ShortRideUndoGuard.GUARD_MS + 100);
        main(() -> tappedBar.findViewWithTag(ShortRideUndoBar.BUTTON_TAG).performClick());
        await(() -> rideSummary(third) != null, 5 * S, "The bar's Undo after the notice tap did not bring the ride back");
        require(!onMain(() -> service.undoShortRide(third)), "A second Undo restored it again");
        log("the notice's body opened Volt on the bar for its ride; its Undo restored it, once");
        unplugAndSettle();
        main(() -> settings().edit().putBoolean("auto_record_rides", false).putBoolean(KEY, false).commit());
    }
    /** A 6 s automatic ride stopped by hand on screen, discarded and saved out; returns its id. */
    private String discardOnScreen() {
        String id = autoRide(6);
        main(() -> service.stopRide());
        await(() -> onMain(() -> !service.isRecording() && !service.phoneSaving()), 10 * S, "The short ride never finished saving");
        require(rideSummary(id) == null, "The short ride was kept");
        return id;
    }
    private String shellOut(String command) throws IOException {
        try (ParcelFileDescriptor out = getUiAutomation().executeShellCommand(command); InputStream in = new ParcelFileDescriptor.AutoCloseInputStream(out)) {
            ByteArrayOutputStream text = new ByteArrayOutputStream(); byte[] buffer = new byte[1024]; int n;
            while ((n = in.read(buffer)) >= 0) text.write(buffer, 0, n);
            return text.toString("UTF-8");
        }
    }
    /** The short-ride bar while it shows, or null. */
    private View undoBar() { return onMainView(() -> activity.getWindow().getDecorView().findViewWithTag(ShortRideUndoBar.TAG)); }
    private StatusBarNotification noticeOf(int id) { for (StatusBarNotification n : getTargetContext().getSystemService(NotificationManager.class).getActiveNotifications()) if (n.getId() == id) return n; return null; }
    /** The service's count of charge-ended stops tried (ScooterService.chargeEndStopsTried). */
    private int tried() { final int[] out = {0}; main(() -> out[0] = (Integer) field(service, "chargeEndStopsTried")); return out[0]; }
    /** Ends the hand stop's hold once no fresh motion is left, so no ride starts on the last moving sample. */
    private void release() {
        main(() -> link.motion(0));
        SystemClock.sleep(AutoStartPolicy.SPEED_FRESH_MS + 500);
        require(onMain(() -> !service.isRecording()), "A ride started while held");
        main(() -> set(field(service, "autoStart"), "recordHeld", false));
        SystemClock.sleep(S);
        require(onMain(() -> !service.isRecording()), "A ride started without fresh motion after the hold ended");
    }
    /** Starts an automatic ride with motion at 12 km/h and keeps it moving for seconds; returns its id. */
    private String autoRide(int seconds) {
        main(() -> link.motion(12));
        await(() -> onMain(() -> service.isRecording()), 5 * S, "Record rides automatically did not start a ride");
        String id = onMainText(() -> service.rides.activeId());
        for (int i = 0; i < seconds; i++) { main(() -> { link.motion(12); link.status(); }); SystemClock.sleep(S); }
        return id;
    }
    private void shortGone(String id, int before, String what) {
        require(rideSummary(id) == null && ridesSaved() == before, "A ride " + what + " was kept");
        File phone = new File(getTargetContext().getFilesDir(), "phone-rides");
        require(!new File(phone, id + "-phone.csv").exists() && !new File(phone, id + "-motion.csv").exists(), "Its phone sensor files were left: " + Arrays.toString(phone.list()));
        require(!pendingExport().contains(id), "It is waiting for an auto-save copy");
        log("a ride " + what + ": not kept, no phone files, no auto-save entry");
    }
    private int ridesSaved() { File[] files = new File(getTargetContext().getFilesDir(), "rides").listFiles((dir, name) -> name.endsWith(".csv")); return files == null ? 0 : files.length; }
    private RideStore.Summary rideSummary(String id) {
        final RideStore.Summary[] out = {null};
        main(() -> { try { out[0] = service.rides.get(id); } catch (IOException e) { throw new IllegalStateException(e); } });
        return out[0];
    }
    private String pendingExport() { return settings().getString(RideAutoExport.PENDING, ""); }
    private void leaveVolt() {
        getTargetContext().startActivity(new Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
        await(() -> onMain(() -> !service.isVisible()), 10000, "Volt never left the foreground");
    }
    /** Volt would ask Android for a Live Update now (ChargeLiveUpdate.promote): not while a recording is paused. */
    private boolean liveUpdateAsked() {
        boolean stopped = recordingStopped();
        return onMain(() -> ChargeLiveUpdate.promote(Build.VERSION.SDK_INT, ScooterService.liveUpdateRequestAvailable(), service.liveUpdateAllowed(), stopped));
    }
    /** The running recording's charge has stopped and its card would read as charging (ChargeLiveUpdate.recordingStopped). */
    private boolean recordingStopped() {
        return onMain(() -> { Object card = field(service, "chargeLiveBuilt");
            return service.isChargeRecording() && card != null && ChargeLiveUpdate.recordingStopped(chargeStore().chargerPaused(), chargeStore().paused(), ((ChargeLiveState) card).kind); });
    }
    /**
     * A stopped recording's card title (#587 r2 F02, #591 F02): the recording's with the level the card holds
     * (the service's chargeRecordingLevelTitle, "Charge recording · 72%"); while reconnecting the recording's
     * reconnecting title (the level is only the last one seen), and before any level, or without a level title, the
     * recording's plain title.
     */
    private String stoppedTitle() {
        return onMainText(() -> { ChargeLiveState card = (ChargeLiveState) field(service, "chargeLiveBuilt");
            java.util.function.IntFunction<String> level = service.chargeRecordingLevelTitle();
            return card.kind == ChargeLiveState.Kind.RECONNECTING ? T.serviceNoticeChargeReconnecting()
                    : card.percent == null || level == null ? T.serviceNoticeChargeActive() : level.apply(card.percent); });
    }
    /**
     * The posted connection notice is the live card: the title the service built for it (or the promoted card's shorter
     * one); while the recording has stopped charging, the recording's title with the level (stoppedTitle: the card's own
     * reads as charging).
     */
    private boolean liveCardPosted() {
        StatusBarNotification n = connection();
        if (n == null) return false;
        CharSequence title = n.getNotification().extras.getCharSequence(Notification.EXTRA_TITLE);
        boolean stopped = recordingStopped();
        String stoppedTitle = stopped ? stoppedTitle() : null;
        return onMain(() -> { Object card = field(service, "chargeLiveBuilt");
            return card != null && title != null && (stopped ? title.toString().equals(stoppedTitle)
                    : title.toString().equals(String.valueOf(field(card, "title"))) || title.toString().equals(String.valueOf(field(card, "dialTitle")))); });
    }
    /**
     * #591 F01: while the recording waits for the charger, each lock screen choice. Level shows the same title with the
     * level and the recording's status (its charger words, nothing private); Hidden shows none of it. Restores the choice.
     */
    private void pausedLockScreens() {
        ChargeLiveState.Detail before = onMainDetail();
        try {
            for (ChargeLiveState.Detail detail : new ChargeLiveState.Detail[]{ChargeLiveState.Detail.LEVEL, ChargeLiveState.Detail.HIDDEN}) {
                main(() -> service.setChargeLiveDetail(detail));
                await(() -> { StatusBarNotification n = connection(); Object card = onMainObject(() -> field(service, "chargeLiveBuilt"));
                    return n != null && card != null && ((ChargeLiveState) card).detail == detail && liveCardPosted()
                            && (detail == ChargeLiveState.Detail.HIDDEN) == (n.getNotification().publicVersion == null); }, 10 * S,
                        "The paused card did not take the " + detail + " lock screen: " + noticeTexts());
                Notification lock = connection().getNotification().publicVersion;
                if (detail == ChargeLiveState.Detail.HIDDEN) { log("paused, Hidden lock screen: no public version"); continue; }
                String title = stoppedTitle(), status = onMainText(() -> service.chargeCaptureStatus());
                require(title.contentEquals(String.valueOf(lock.extras.getCharSequence(Notification.EXTRA_TITLE)))
                        && status.contentEquals(String.valueOf(lock.extras.getCharSequence(Notification.EXTRA_TEXT))),
                        "The paused card's " + detail + " lock screen doesn't show the level and the charger stopped (" + title + " | " + status + "): "
                                + lock.extras.getCharSequence(Notification.EXTRA_TITLE) + " | " + lock.extras.getCharSequence(Notification.EXTRA_TEXT));
                log("paused, " + detail + " lock screen: " + lock.extras.getCharSequence(Notification.EXTRA_TITLE) + " | " + lock.extras.getCharSequence(Notification.EXTRA_TEXT));
                require(onMainText(() -> T.chargeLiveTitleRecording(Fmt.integer(((ChargeLiveState) field(service, "chargeLiveBuilt")).percent)))
                        .contentEquals(String.valueOf(lock.extras.getCharSequence(Notification.EXTRA_TITLE))),
                        "The paused card's " + detail + " lock screen title isn't Charge recording with the level: " + lock.extras.getCharSequence(Notification.EXTRA_TITLE));
            }
        } finally {
            main(() -> service.setChargeLiveDetail(before));
        }
    }
    private ChargeLiveState.Detail onMainDetail() { final ChargeLiveState.Detail[] result = {null}; main(() -> result[0] = service.chargeLiveDetail()); return result[0]; }
    private Object onMainObject(java.util.function.Supplier<Object> query) { final Object[] result = {null}; main(() -> result[0] = query.get()); return result[0]; }
    /** Checks the posted live card and returns whether Android promoted it; a promoted card has no summary, a plain recording's card its status. */
    private boolean cardShape(String what, boolean recording) {
        require(liveCardPosted(), what + ": the connection notice is not the live card: " + noticeTexts());
        require(onMain(() -> service.isChargeRecording()) == recording, what + ": expected a recording " + (recording ? "running" : "not running"));
        Notification note = connection().getNotification();
        boolean promoted = (note.flags & Notification.FLAG_PROMOTED_ONGOING) != 0;
        String template = note.extras.getString(Notification.EXTRA_TEMPLATE);
        CharSequence summary = note.extras.getCharSequence(Notification.EXTRA_SUMMARY_TEXT);
        boolean asked = onMain(() -> (Boolean) field(service, "liveUpdateAsked"));
        require(asked == liveUpdateAsked(), what + ": the card " + (asked ? "asked" : "did not ask") + " for a Live Update");
        if (asked) require(String.valueOf(template).endsWith("$ProgressStyle") && summary == null, what + ": not the Live Update a charge without a recording shows: " + template + ", summary " + summary);
        else if (recordingStopped()) {
            require(summary == null && String.valueOf(note.extras.getCharSequence(Notification.EXTRA_TEXT)).equals(onMainText(() -> service.chargeCaptureStatus()))
                    && String.valueOf(note.extras.getCharSequence(Notification.EXTRA_BIG_TEXT)).equals(onMainText(() -> service.chargeCaptureStatus())),
                    what + ": a stopped recording's card doesn't say so in its text: " + noticeTexts());
            // #587 r2 F02, F01: its title is the recording's, with the level (#591 F02), and the lock screen's version says the same (#591 F01).
            String stoppedTitle = stoppedTitle();
            require(stoppedTitle.contentEquals(String.valueOf(note.extras.getCharSequence(Notification.EXTRA_TITLE))),
                    what + ": a stopped recording's card doesn't have the recording's title with the level (" + stoppedTitle + "): " + noticeTexts());
            Notification lock = note.publicVersion;
            require(lock != null && stoppedTitle.contentEquals(String.valueOf(lock.extras.getCharSequence(Notification.EXTRA_TITLE)))
                    && String.valueOf(lock.extras.getCharSequence(Notification.EXTRA_TEXT)).equals(onMainText(() -> service.chargeCaptureStatus())),
                    what + ": the lock screen's version doesn't say the charger stopped: " + (lock == null ? "(none)"
                            : lock.extras.getCharSequence(Notification.EXTRA_TITLE) + " | " + lock.extras.getCharSequence(Notification.EXTRA_TEXT)));
            log(what + ": lock screen " + lock.extras.getCharSequence(Notification.EXTRA_TITLE) + " | " + lock.extras.getCharSequence(Notification.EXTRA_TEXT));
        }
        else if (recording) require(String.valueOf(summary).equals(onMainText(() -> service.chargeCaptureStatus())), what + ": the plain card lost the recording's status: " + summary);
        log(what + ": live card, asked " + asked + ", promoted " + promoted + ", template " + template + ", summary " + summary + "; " + notice());
        return promoted;
    }
    /** The notification shade, opened over the launcher, as a screenshot. */
    private void shade(String label) throws Exception {
        shell("cmd statusbar expand-notifications");
        SystemClock.sleep(1500);
        try { screenshot(label); } finally { shell("cmd statusbar collapse"); SystemClock.sleep(500); }
    }

    /**
     * The folder full of recordings started by hand (ChargeSessionStore.MAX_RECORDINGS): an automatic recording starts
     * all the same and deletes nothing while it runs; stopped short, it is not kept and costs nothing. A recording kept
     * at the limit (one started by hand here: an automatic one needs ten minutes, which the JVM tests cover) rotates the
     * oldest away, and the analysis worker then compresses it in place. Before 2.0.1, all twenty manual refused it.
     */
    private void fullFolderRotates() throws Exception {
        unplugAndSettle();
        File folder = folder();
        for (File file : saved()) require(file.delete(), "Could not clear " + file.getName());
        ChargeSessionStore fixtures = new ChargeSessionStore(folder);
        String first = fixture(fixtures, 0, false);
        byte[] template = java.nio.file.Files.readAllBytes(new File(folder, first).toPath());
        // The rest are copies under their own ids, each an hour older than the next, so filling the folder takes seconds.
        long now = System.currentTimeMillis();
        for (int i = 1; i < ChargeSessionStore.MAX_RECORDINGS; i++) {
            File copy = new File(folder, UUID.randomUUID() + ".csv");
            java.nio.file.Files.write(copy.toPath(), template);
            require(copy.setLastModified(now - (ChargeSessionStore.MAX_RECORDINGS - i) * 3_600_000L), "Fixture time not set");
        }
        require(new File(folder, first).setLastModified(now - (ChargeSessionStore.MAX_RECORDINGS + 1) * 3_600_000L), "Fixture time not set");
        Set<String> manual = journals();
        require(manual.size() == ChargeSessionStore.MAX_RECORDINGS, "Expected " + ChargeSessionStore.MAX_RECORDINGS + " manual fixtures: " + manual.size());
        String oldest = saved()[0].getName();
        require(oldest.equals(first), "Fixture: the first is the oldest");
        ensureFront();
        plugIn();
        awaitRecording(20 * S, "with every saved recording manual");
        Set<String> running = journals(); running.removeIf(name -> name.endsWith(".active"));
        require(running.equals(manual) && !onMain(this::latched), "An automatic start with the folder full deleted a saved one or was refused");
        log(ChargeSessionStore.MAX_RECORDINGS + " manual saved: the automatic recording started, nothing deleted");
        main(() -> service.stopChargeRecording());
        require(journals().equals(manual), "An automatic recording that was not kept cost a saved one");
        log("stopped short, not kept: all " + ChargeSessionStore.MAX_RECORDINGS + " still there");
        // Still charging, and held by the hand stop: a recording started by hand, kept, rotates the oldest away. The stop's
        // refresh reads (and the worker then compresses) the thousand fixtures first; a start waits for its learning. The
        // compression may still run during the checks below, so they compare journals, not its temp files.
        await(() -> onMain(() -> !Boolean.TRUE.equals(field(service, "chargeModelLoading"))), 60 * S, "The charge model did not finish loading");
        require(onMain(() -> service.startChargeRecording(ChargeSessionStore.Charger.STOCK)), "A manual recording did not start with the folder full");
        require(onMain(() -> !chargeStore().automatic()), "Fixture: the recording is manual");
        Set<String> during = journals(); during.removeIf(name -> name.endsWith(".active"));
        require(during.equals(manual), "A manual start deleted a saved recording");
        String id = null; for (String name : journals()) if (name.endsWith(".active")) id = name.substring(0, 36);
        require(id != null, "No running journal");
        SystemClock.sleep(2 * S);
        main(() -> service.stopChargeRecording());
        Set<String> after = journals();
        require(after.size() == ChargeSessionStore.MAX_RECORDINGS && !after.contains(oldest) && after.contains(id + ".csv"),
                "A kept recording at the limit did not rotate the oldest away: " + after.size() + " saved, oldest still " + after.contains(oldest));
        log("kept at the limit: the oldest went, " + ChargeSessionStore.MAX_RECORDINGS + " saved");
        File kept = new File(folder, id + ".csv");
        await(() -> { try { return ChargeSessionStore.compressed(kept); } catch (IOException e) { return false; } }, 20 * S, "The worker did not compress the saved recording");
        require(onMain(() -> { try { return chargeStore().recording(profile.id, kept.getName().substring(0, 36)) != null; } catch (IOException e) { return false; } }), "The compressed recording does not read");
        log("the worker compressed it in place, and it reads");
        unplugAndSettle();
        for (File file : saved()) file.delete();
    }

    private String fixture(ChargeSessionStore store, int index, boolean automatic) throws IOException {
        long wall = System.currentTimeMillis() - (100 - index) * 3_600_000L, mono = 1_000_000L + index;
        if (automatic) store.startAutomatic(profile.id, ChargeSessionStore.Charger.STOCK, ChargeSessionStore.LabelSource.GUESS, wall, mono);
        else store.start(profile.id, ChargeSessionStore.Charger.STOCK, wall, mono);
        ChargeSessionStore.Value one = new ChargeSessionStore.Value(1d, mono, 0x72);
        store.sample(new ChargeSessionStore.Frame(wall, mono, one, new ChargeSessionStore.Value(50d, mono, 0x72), new ChargeSessionStore.Value(52d, mono, 0x72),
                new ChargeSessionStore.Value(-2d, mono, 0x72), null));
        Set<String> before = names();
        store.stop(ChargeSessionStore.Stop.STOPPED);
        SystemClock.sleep(20); // distinct modification times, oldest first
        for (String name : names()) if (!before.contains(name)) return name;
        for (String name : names()) if (ChargeSessionStore.labelSource(name) != null == automatic && name.endsWith(".csv")) return name;
        throw new IllegalStateException("Fixture missing");
    }

    /**
     * Owner's answer 6: Stay connected in background is not this feature's connection. With it off (and the live
     * charging card off, so nothing else holds the link), a recording started on screen keeps recording out of sight and
     * ends there by its own rules; then nothing keeps the link: the switch never holds or opens one itself.
     */
    private void stayConnectedOff() {
        main(() -> settings().edit().putBoolean("background_connection", false).putBoolean(ScooterService.CHARGE_LIVE_ENABLED, false).commit());
        ensureFront();
        plugIn();
        awaitRecording(10 * S, "with Stay connected in background off");
        getTargetContext().startActivity(new Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
        await(() -> onMain(() -> !service.isVisible()), 10000, "Volt never left the foreground");
        int before = onMainInt(() -> chargeStore().sampleCount());
        // Every 5 s for 35 s: still recording, still linked, and the recording took a fresh reading within its 5 s frame rule
        // (lastFreshMono). Saved samples need an electrical step to settle first (ChargeSessionStore.confirmElectricalChange).
        for (int i = 0; i < 7; i++) {
            SystemClock.sleep(5 * S);
            require(onMain(() -> service.isChargeRecording() && ble.connected() && !service.isVisible()), "The automatic recording or its link ended out of sight with Stay connected in background off");
            long age = SystemClock.elapsedRealtime() - onMainLong(() -> chargeStore().lastFreshMono());
            require(age <= ChargeSessionStore.MAX_FRAME_AGE_MS + S, "Out of sight with Stay connected in background off, the last fresh reading is " + age + " ms old; " + journal() + "; readings " + onMainText(this::readingAges));
        }
        int after = onMainInt(() -> chargeStore().sampleCount());
        require(after > before, "Out of sight with Stay connected in background off, no sample saved in 35 s: " + journal());
        log("Stay connected in background off: out of sight 35 s, still recording, a fresh reading every check, samples " + before + " to " + after + " (" + journal() + ")");
        main(() -> link.charging(OFF));
        long unplugged = SystemClock.elapsedRealtime();
        await(() -> onMain(() -> !service.isChargeRecording()), ChargeAutoRecordPolicy.CHARGE_OFF_END_MS + 30 * S, "The automatic recording did not end out of sight two minutes after unplugging");
        long ended = SystemClock.elapsedRealtime() - unplugged;
        require(ended >= ChargeAutoRecordPolicy.CHARGE_OFF_END_MS - 3 * S, "Ended too early out of sight: " + ended + " ms");
        require(saved().length == 0 && !holds(), "Out of sight: a short recording was kept, or ending by itself held");
        notSaidSaved();
        log("out of sight: ended " + ended + " ms after unplugging, not kept");
        await(() -> onMain(() -> !ble.connected()), 30 * S, "The link stayed after the recording ended, with Stay connected in background off: the switch kept it");
        log("then the link ended: nothing of this feature keeps one");
        main(() -> settings().edit().putBoolean("background_connection", true).remove(ScooterService.CHARGE_LIVE_ENABLED).commit());
        ensureFront();
    }

    /**
     * Out of sight with Stay connected in background off, riding away: the charge recording ends and Record rides
     * automatically (with its background option) gets its turn on the same reading before the link is let go, so the ride
     * is recorded rather than lost with the link.
     */
    private void rideAwayOutOfSight() {
        main(() -> settings().edit().putBoolean("background_connection", false).putBoolean(ScooterService.CHARGE_LIVE_ENABLED, false)
                .putBoolean("auto_record_rides", true).putBoolean("auto_record_background", true).commit());
        // Earlier steps stopped rides by hand, which holds Record rides automatically until the next connection
        // (AutoStartPolicy.riderStoppedRecording). The fixture keeps one link throughout, so clear it as a reconnect would.
        main(() -> set(field(service, "autoStart"), "recordHeld", false));
        ensureFront();
        plugIn();
        awaitRecording(10 * S, "before riding away out of sight");
        getTargetContext().startActivity(new Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
        await(() -> onMain(() -> !service.isVisible()), 10000, "Volt never left the foreground");
        SystemClock.sleep(3 * S);
        require(onMain(() -> service.isChargeRecording()), "The recording ended on leaving the screen");
        long moved = SystemClock.elapsedRealtime();
        main(() -> link.motion(6));
        await(() -> onMain(() -> !service.isChargeRecording()), 3 * S, "6 km/h out of sight did not end the automatic recording");
        await(() -> onMain(() -> service.isRecording()), 3 * S, "Out of sight with Stay connected off, the ride's automatic start lost its turn: no ride recording ("
                + onMainText(() -> "link " + ble.state() + ", connected " + ble.connected()) + ")");
        require(onMain(() -> ble.connected()), "The link was let go under the starting ride");
        log("out of sight, Stay connected off, 6 km/h: charge recording ended and a ride recording started within " + (SystemClock.elapsedRealtime() - moved) + " ms, link kept");
        main(() -> { link.motion(0); link.charging(OFF); link.home(); });
        SystemClock.sleep(3 * S);
        // Back on screen with the usual settings before the ride ends, so the link the ride kept stays for the next steps.
        main(() -> settings().edit().putBoolean("background_connection", true).remove(ScooterService.CHARGE_LIVE_ENABLED)
                .putBoolean("auto_record_rides", false).putBoolean("auto_record_background", false).commit());
        ensureFront();
        main(() -> service.stopRide());
        if (!onMain(() -> ble.ready())) {
            main(() -> link.attach());
            await(() -> onMain(() -> ble.ready()), 10000, "Synthetic link not ready again");
        }
        unplugAndSettle();
    }

    /** Nothing simulated is ever written as real: a simulated charge with the switch on records nothing. */
    private void simulationNeverRecords() {
        ensureFront();
        main(() -> require(service.setSimulation(true), "Could not enter simulation"));
        main(() -> ble.setSimulationCharging(true));
        await(() -> onMain(() -> Double.valueOf(1d).equals(ble.telemetry.number("charging_state"))), 10 * S, "The simulated scooter never reported charging");
        SystemClock.sleep(8 * S);
        require(onMain(() -> !service.isChargeRecording() && !latched()) && names().isEmpty(), "A simulated charge started or tried an automatic recording: " + names());
        log("simulation charging 8 s, switch on: nothing tried, nothing written");
        main(() -> { ble.setSimulationCharging(false); service.setSimulation(false); });
    }

    /** The status line never says "saved" for a recording that was not kept (#416 says "not kept"). */
    private void notSaidSaved() {
        String status = onMainText(() -> service.chargeCaptureStatus());
        require(!status.startsWith("Charge recording saved"), "Said saved for a recording it did not keep: " + status);
    }

    // ===== Page =====

    /** The switch beside the recording controls; screenshots of the row and its note, and no cut or mid-word-broken text. */
    private void pageShots() throws Exception {
        main(() -> { invoke(activity, "select", new Class<?>[]{String.class}, HubPages.HOME); for (String step : HubPages.path(HubPages.BATTERY_HISTORY)) if (!step.equals(HubPages.HOME)) activity.open(step); });
        settle();
        View row = onMainView(() -> activity.findViewById(android.R.id.content).getRootView().findViewWithTag(KEY));
        String size = getTargetContext().getResources().getConfiguration().screenWidthDp + "dp-" + args.getString("theme", "dark") + "-" + args.getString("text_scale", "1");
        if (row == null && !switchBuilt()) { pageWithoutSwitch(size); return; }
        require(row != null, "No Record charges automatically switch on Battery & charging › Charge history & recordings");
        main(() -> reveal(row)); settle(); SystemClock.sleep(600);
        screenshot("charge-auto-record-off-" + size);
        main(() -> textProblems(row));
        main(row::performClick); settle();
        require(settings().getBoolean(KEY, false), "Tapping the switch did not turn it on");
        SystemClock.sleep(400); screenshot("charge-auto-record-on-" + size);
        main(() -> textProblems(row));
        View capture = onMainView(() -> activity.findViewById(android.R.id.content).getRootView().findViewWithTag("charge-capture-action"));
        require(capture != null, "The recording controls are missing");
        main(() -> require(row.getParent() == capture.getParent(), "The switch is not beside the recording controls"));
        log("page " + size + ": switch shown, on and off, text whole");
    }
    /** Whether the app under test has the switch at all: its title string ships with it. */
    private boolean switchBuilt() {
        Context app = getTargetContext();
        return app.getResources().getIdentifier("more_charge_auto_record", "string", app.getPackageName()) != 0;
    }
    /**
     * A release sweep's base app (the head's test APK against a build from before the switch): the same page and the
     * same two screenshots at the recording controls, so census_diff has base screens for the head's to hold, and the
     * same text check. The switch's own checks need the head app.
     */
    private void pageWithoutSwitch(String size) throws Exception {
        View capture = onMainView(() -> activity.findViewById(android.R.id.content).getRootView().findViewWithTag("charge-capture-action"));
        require(capture != null, "The recording controls are missing");
        main(() -> reveal(capture)); settle(); SystemClock.sleep(600);
        screenshot("charge-auto-record-off-" + size);
        main(() -> textProblems(capture));
        SystemClock.sleep(400); screenshot("charge-auto-record-on-" + size);
        log("page " + size + ": this app has no Record charges automatically switch (a release sweep's base app); page captured without it");
    }
    /** The status line under the recording controls on Battery & charging › Charge history & recordings, as shown. */
    /** Battery & charging › Estimates & charger's Charger row: "value | detail". */
    private String estimatesChargerRow() {
        ensureFront();
        com.jjricks.volt.tests.HubTestPages.reach(this, activity, HubPages.BATTERY_ESTIMATES);
        main(() -> activity.redraw()); settle();
        return onMainText(() -> {
            Object row = field(com.jjricks.volt.tests.HubTestPages.part(activity, "ControlsScreen"), "chargerLine");
            TextView value = (TextView) field(row, "value"), sub = (TextView) field(row, "sub");
            return value.getText() + " | " + (sub.getVisibility() == View.VISIBLE ? sub.getText() : "");
        });
    }
    /** Charge history & recordings' Charger row: "value | detail" (the row's sub line is its value). */
    private String historyChargerRow() {
        ensureFront();
        com.jjricks.volt.tests.HubTestPages.reach(this, activity, HubPages.BATTERY_HISTORY);
        settle();
        return onMainText(() -> {
            Object more = com.jjricks.volt.tests.HubTestPages.part(activity, "MoreScreen");
            TextView value = (TextView) field(field(more, "chargerLinkRow"), "sub"), detail = (TextView) field(more, "chargerDetail");
            return value.getText() + " | " + (detail.getVisibility() == View.VISIBLE ? detail.getText() : "");
        });
    }
    private String pageStatus() {
        ensureFront();
        com.jjricks.volt.tests.HubTestPages.reach(this, activity, HubPages.BATTERY_HISTORY);
        settle();
        return onMainText(() -> { View line = activity.findViewById(android.R.id.content).getRootView().findViewWithTag("charge-capture-status"); return line == null ? "(no status line)" : String.valueOf(((TextView) line).getText()); });
    }
    /** Every visible text in the row: not ellipsized, and each line break falls between words. */
    private void textProblems(View view) {
        if (view.getVisibility() != View.VISIBLE) return;
        if (view instanceof TextView) {
            TextView text = (TextView) view; Layout layout = text.getLayout(); CharSequence value = text.getText();
            if (layout != null && value.length() > 0) for (int line = 0; line < layout.getLineCount(); line++) {
                require(layout.getEllipsisCount(line) == 0, "Cut text: " + value);
                int end = layout.getLineEnd(line);
                if (line < layout.getLineCount() - 1 && end > 0 && end < value.length())
                    require(!(Character.isLetterOrDigit(value.charAt(end - 1)) && Character.isLetterOrDigit(value.charAt(end))), "Mid-word break in: " + value);
            }
        }
        if (view instanceof ViewGroup) for (int i = 0; i < ((ViewGroup) view).getChildCount(); i++) textProblems(((ViewGroup) view).getChildAt(i));
    }
    private void reveal(View view) {
        View parent = view; while (parent != null && !(parent instanceof android.widget.ScrollView)) parent = parent.getParent() instanceof View ? (View) parent.getParent() : null;
        if (parent == null) return; android.graphics.Rect r = new android.graphics.Rect(); view.getDrawingRect(r); ((ViewGroup) parent).offsetDescendantRectToMyCoords(view, r); parent.scrollTo(0, Math.max(0, r.top - parent.getHeight() / 3));
    }
    private void screenshot(String label) throws Exception {
        File dir = new File(getTargetContext().getExternalFilesDir(null), "charge-auto-record-validation"); require(dir.isDirectory() || dir.mkdirs(), "Screenshot directory missing");
        File file = new File(dir, label + ".png"); Bitmap bitmap = getUiAutomation().takeScreenshot(); require(bitmap != null, "Screenshot unavailable");
        try (FileOutputStream out = new FileOutputStream(file)) { bitmap.compress(Bitmap.CompressFormat.PNG, 100, out); } finally { bitmap.recycle(); }
        screenshots.add(file.getAbsolutePath()); TextCensus.write(this, file);
    }

    // ===== Helpers =====

    private void plugIn() { main(() -> { link.charging(ON); link.home(); }); }
    /** Charging off, a fresh reading of it, no recording running and no hold. */
    private void unplugAndSettle() {
        main(() -> { link.charging(OFF); link.home(); });
        await(() -> onMain(() -> Double.valueOf(0d).equals(ble.telemetry.number("charging_state"))), 10 * S, "No not-charging reading");
        SystemClock.sleep(3 * S);
        main(() -> { if (service.isChargeRecording()) service.stopChargeRecording(); });
        main(() -> link.home()); SystemClock.sleep(3 * S);
        require(!holds() && onMain(() -> !service.isChargeRecording()), "Could not settle: still recording or held");
    }
    private long awaitRecording(long ms, String what) {
        long from = SystemClock.elapsedRealtime();
        await(() -> onMain(() -> service.isChargeRecording()), ms, "No automatic recording " + what);
        require(onMain(() -> chargeStore().automatic()), "The recording " + what + " is not marked automatic");
        return SystemClock.elapsedRealtime() - from;
    }
    private void ensureFront() {
        if (onMain(() -> service.isVisible())) return;
        getTargetContext().startActivity(new Intent(getTargetContext(), MainActivity.class).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_SINGLE_TOP));
        await(() -> onMain(() -> service.isVisible()), 10000, "Volt never returned to the foreground");
        settle();
    }
    private ChargeSessionStore chargeStore() { return (ChargeSessionStore) field(service, "chargeStore"); }
    @SuppressWarnings("unchecked")
    private boolean latched() { return ((Set<String>) field(service, "autoChargeLatched")).contains(profile.id); }
    private boolean holds() { return ChargeAutoRecordPolicy.holds(settings().getString(HOLD, "")).contains(profile.id); }
    private File folder() { return new File(getTargetContext().getFilesDir(), "charge-recordings"); }
    private File[] saved() {
        File[] files = folder().listFiles((dir, name) -> name.endsWith(".csv"));
        if (files == null) return new File[0];
        Arrays.sort(files, Comparator.comparingLong(File::lastModified).thenComparing(File::getName)); return files;
    }
    /** The folder's journals: names() without the worker's compression temp files (<id>.csv.repair), which come and go. */
    private Set<String> journals() { Set<String> names = names(); names.removeIf(name -> name.endsWith(".repair")); return names; }
    private Set<String> names() { Set<String> names = new TreeSet<>(); File[] files = folder().listFiles(); if (files != null) for (File f : files) names.add(f.getName()); return names; }
    private void log(String line) { timeline.append(SystemClock.elapsedRealtime() / 1000).append("s ").append(line).append('\n'); Bundle status = new Bundle(); status.putString("progress", line); sendStatus(0, status); }
    private StatusBarNotification connection() { for (StatusBarNotification n : getTargetContext().getSystemService(NotificationManager.class).getActiveNotifications()) if (n.getId() == 71) return n; return null; }
    private String notice() { StatusBarNotification n = connection(); if (n == null) return "(no connection notice)"; Bundle extras = n.getNotification().extras; return extras.getCharSequence(Notification.EXTRA_TITLE) + " | " + extras.getCharSequence(Notification.EXTRA_TEXT); }

    private final class FakeLink {
        byte charging = OFF;
        /** Charging current; 2 A (104 W at 52 V) is the stock charger's bulk power. */
        int milliamps = 2000;
        final Handler handler = new Handler(Looper.getMainLooper());
        BluetoothGatt gatt; BluetoothGattCharacteristic writer, notifier; BluetoothGattCallback callbacks;
        void charging(byte value) { charging = value; }
        void attach() { try {
            BluetoothDevice device = getTargetContext().getSystemService(BluetoothManager.class).getAdapter().getRemoteDevice(profile.mac);
            Class<?> unsafeType = Class.forName("sun.misc.Unsafe"); Field unsafe = unsafeType.getDeclaredField("theUnsafe"); unsafe.setAccessible(true);
            gatt = (BluetoothGatt) unsafeType.getMethod("allocateInstance", Class.class).invoke(unsafe.get(null), BluetoothGatt.class);
            Class<?> iface = Class.forName("android.bluetooth.IBluetoothGatt");
            InvocationHandler transport = (proxy, method, a) -> {
                if (method.getDeclaringClass() == Object.class) { if (method.getName().equals("equals")) return proxy == a[0]; if (method.getName().equals("hashCode")) return System.identityHashCode(proxy); return "AutoChargeFixtureGatt"; }
                if (method.getName().equals("writeCharacteristic")) {
                    byte[] frame = null; if (a != null) for (Object arg : a) if (arg instanceof byte[]) frame = ((byte[]) arg).clone();
                    set(gatt, "mDeviceBusy", false); final byte[] packet = frame;
                    if (packet != null) handler.postDelayed(() -> received(packet), 10); return 0;
                }
                Class<?> type = method.getReturnType(); return type == int.class ? 0 : type == boolean.class ? false : type == long.class ? 0L : null;
            };
            set(gatt, "mService", Proxy.newProxyInstance(iface.getClassLoader(), new Class<?>[]{iface}, transport));
            set(gatt, "mClientRegistered", true); set(gatt, "mDeviceBusy", false); set(gatt, "mDeviceBusyLock", new Object()); set(gatt, "mStateLock", new Object()); set(gatt, "mDevice", device); set(gatt, "mServices", new CopyOnWriteArrayList<BluetoothGattService>());
            BluetoothGattService scooter = new BluetoothGattService(BleController.SERVICE, BluetoothGattService.SERVICE_TYPE_PRIMARY); set(scooter, "mDevice", device);
            writer = new BluetoothGattCharacteristic(BleController.WRITE, BluetoothGattCharacteristic.PROPERTY_WRITE, BluetoothGattCharacteristic.PERMISSION_WRITE);
            notifier = new BluetoothGattCharacteristic(BleController.NOTIFY, BluetoothGattCharacteristic.PROPERTY_NOTIFY, 0); scooter.addCharacteristic(writer); scooter.addCharacteristic(notifier);
            callbacks = (BluetoothGattCallback) field(ble, "callbacks"); set(ble, "profile", profile); set(ble, "gatt", gatt); set(ble, "writer", writer); set(ble, "serial", profile.serial);
            set(ble, "authenticated", true); set(ble, "discovered", true); set(ble, "subscribed", true); set(ble, "wanted", false); set(ble, "state", BleController.State.READY);
            status(); home(); battery();
            // The first reads a real connection makes once authenticated (BleController's 0x30 path: refresh(true)). Out of sight
            // the poll reads the battery only once 0x72 has answered on this connection (#418's ReadPolicy.noticeBattery).
            ble.refresh(true);
            Method poll = BleController.class.getDeclaredMethod("poll", int.class); poll.setAccessible(true); poll.invoke(ble, ble.connectionGeneration());
        } catch (Exception error) { throw new IllegalStateException("Synthetic GATT unavailable; relax hidden_api_policy on the disposable emulator", error); } }
        void received(byte[] frame) {
            callbacks.onCharacteristicWrite(gatt, writer, 0);
            if (frame.length < 4) return;
            switch (frame[3] & 255) { case 0x70: status(); break; case 0x72: battery(); break; default: break; }
        }
        void status() { byte[] state = new byte[44]; state[1] = 3; state[3] = 1; state[6] = 2; state[7] = 1; state[19] = 3; state[25] = 50; state[31] = 100; state[34] = 3; packet(0x70, state); }
        void home() { byte[] data = new byte[12]; data[1] = 1; data[2] = 62; data[4] = charging; packet(0x90, data); }
        /** 62%, 52.000 V and milliamps (2.000 A unless a step changes it) charging (sign bit set) or 0 A, little-endian, as Telemetry.electrical reads them. */
        void battery() {
            byte[] data = new byte[24]; data[1] = 62; data[12] = charging;
            int volts = 52000, amps = charging == ON ? milliamps : 0;
            for (int i = 0; i < 4; i++) { data[2 + i] = (byte) (volts >>> (8 * i)); data[6 + i] = (byte) (amps >>> (8 * i)); }
            if (charging == ON) data[9] |= (byte) 0x80;
            packet(0x72, data);
        }
        /** A v0 ride report: battery, driving status, whole km/h. */
        void motion(int kmh) { packet(0x91, new byte[]{62, (byte) (kmh > 0 ? 1 : 0), (byte) kmh}); }
        void packet(int cmd, byte[] payload) {
            byte[] packet = new byte[payload.length + 9]; packet[0] = 0x55; packet[1] = (byte) 0xaa; packet[3] = (byte) cmd; packet[4] = (byte) (payload.length + 1);
            System.arraycopy(payload, 0, packet, 6, payload.length); int sum = 0; for (int i = 0; i < packet.length - 3; i++) sum += packet[i] & 255;
            packet[packet.length - 3] = (byte) sum; packet[packet.length - 2] = (byte) 0xfe; packet[packet.length - 1] = (byte) 0xfd;
            handler.postDelayed(() -> callbacks.onCharacteristicChanged(gatt, notifier, packet), 10);
        }
    }
    private SharedPreferences settings() { return getTargetContext().getSharedPreferences("app_settings", Context.MODE_PRIVATE); }
    private void require(boolean ok, String message) { checks++; if (!ok) throw new AssertionError(message); }
    private void main(Runnable task) { final Throwable[] failure = {null}; runOnMainSync(() -> { try { task.run(); } catch (Throwable error) { failure[0] = error; } }); if (failure[0] != null) throw new IllegalStateException(failure[0]); }
    private boolean onMain(BooleanSupplier query) { final boolean[] result = {false}; main(() -> result[0] = query.getAsBoolean()); return result[0]; }
    private long onMainLong(java.util.function.LongSupplier query) { final long[] result = {0}; main(() -> result[0] = query.getAsLong()); return result[0]; }
    private int onMainInt(java.util.function.IntSupplier query) { final int[] result = {0}; main(() -> result[0] = query.getAsInt()); return result[0]; }
    private String onMainText(java.util.function.Supplier<String> query) { final String[] result = {null}; main(() -> result[0] = query.get()); return result[0]; }
    private String onMainString(java.util.function.Supplier<String> query) { final String[] result = {null}; main(() -> result[0] = query.get()); return result[0]; }
    private View onMainView(java.util.function.Supplier<View> query) { final View[] result = {null}; main(() -> result[0] = query.get()); return result[0]; }
    private void await(BooleanSupplier query, long ms, String message) { long end = SystemClock.uptimeMillis() + ms; while (SystemClock.uptimeMillis() < end) { if (query.getAsBoolean()) return; SystemClock.sleep(50); } throw new AssertionError(message); }
    /** await, with the service's view of an automatic start in the failure. */
    private void awaitOr(BooleanSupplier query, long ms, String message) {
        try { await(query, ms, message); }
        catch (AssertionError failed) { throw new AssertionError(message + " (" + onMainString(() -> "blocked: " + service.chargeCaptureUnavailable()
                + "; recording " + service.isChargeRecording() + "; ride " + service.isRecording() + "; held " + holds() + "; latched " + latched()
                + "; switch " + settings().getBoolean(KEY, false) + "; visible " + service.isVisible()
                + "; charging_state " + ble.telemetry.number("charging_state") + "; link " + ble.state() + " " + ble.message()
                + "; status age " + ble.statusAge() + " ms; gatt " + field(ble, "gatt") + "; readings " + readingAges() + "; read policy " + readPolicyState()) + ")"); }
    }
    /** The running journal's sample lines as seconds since its start, for a failure message. */
    private String journal() {
        File[] active = folder().listFiles((dir, name) -> name.endsWith(".active"));
        if (active == null || active.length == 0) return "no journal";
        StringBuilder out = new StringBuilder("samples at");
        try (BufferedReader in = new BufferedReader(new FileReader(active[0]))) {
            long start = -1; String line;
            while ((line = in.readLine()) != null) { String[] f = line.split(","); if (f[0].startsWith("charge-v2")) start = Long.parseLong(f[4]); else if (f[0].equals("s")) out.append(' ').append((Long.parseLong(f[2]) - start) / 1000).append('s'); }
        } catch (IOException | RuntimeException error) { out.append(" (unreadable: ").append(error).append(')'); }
        return out.toString();
    }
    /** Each battery reading's value and age, for a failure message. */
    private String readingAges() {
        StringBuilder out = new StringBuilder(); long now = SystemClock.elapsedRealtime();
        for (Telemetry.Metric m : ble.telemetry.metrics()) if (m.key.equals("charging_state") || m.key.equals("battery_percent") || m.key.equals("voltage_v") || m.key.equals("current_a"))
            out.append(m.key).append('=').append(m.numericValue).append('@').append(m.updatedMs > 0 ? now - m.updatedMs : -1).append("ms/0x").append(Integer.toHexString(m.sourceCmd)).append(' ');
        return out.toString().trim();
    }
    private String readPolicyState() {
        Object policy = field(ble, "readPolicy"); if (policy == null) return "none";
        return "answered " + field(policy, "answered") + ", suppressed " + field(policy, "suppressed") + ", legacy " + field(policy, "legacy");
    }
    private void settle() { SystemClock.sleep(350); waitForIdleSync(); }
    /** Terra's second review of #415: a guessed label reads as a guess in the saved list and its detail; a manual one does not. */
    private void savedListMarksGuess() throws Exception {
        unplugAndSettle();
        for (File file : saved()) require(file.delete(), "Could not clear " + file.getName());
        // Keeps every recording, short ones too (the store's default rules).
        ChargeSessionStore fixtures = new ChargeSessionStore(folder());
        String guessed = fixture(fixtures, 1, true).replace(".csv", "");
        String manualId = fixture(fixtures, 2, false).replace(".csv", "");
        require(ChargeSessionStore.labelSource(guessed) == ChargeSessionStore.LabelSource.GUESS && ChargeSessionStore.labelSource(manualId) == null, "Fixtures: " + guessed + " " + manualId);
        ensureFront();
        com.jjricks.volt.tests.HubTestPages.reach(this, activity, HubPages.BATTERY_HISTORY);
        settle();
        main(() -> { View row = activity.findViewById(android.R.id.content).getRootView().findViewWithTag("charge-history-action"); require(row != null && row.isEnabled(), "No charge history row"); row.performClick(); });
        await(() -> onMain(() -> historyView("charge-history-session:" + guessed) != null && historyView("charge-history-session:" + manualId) != null), 10 * S, "The saved list did not show both recordings");
        String marked = T.serviceChargeChargerGuessed("");
        String guessRow = onMainText(() -> String.valueOf(historyView("charge-history-session:" + guessed).getContentDescription()));
        String manualRow = onMainText(() -> String.valueOf(historyView("charge-history-session:" + manualId).getContentDescription()));
        require(guessRow.contains(marked), "The saved list showed a guessed charger as known: " + guessRow);
        require(!manualRow.contains(marked), "The saved list marked a recording you labelled as guessed: " + manualRow);
        main(() -> historyView("charge-history-session:" + guessed).performClick()); settle();
        await(() -> onMain(() -> historyView("charge-history-detail") != null), 5 * S, "The guessed recording's detail did not open");
        String detail = onMainText(() -> String.valueOf(((TextView) ((ViewGroup) historyView("charge-history-detail")).getChildAt(1)).getText()));
        require(detail.endsWith(marked), "The detail showed a guessed charger as known: " + detail);
        log("saved list: guessed row \"" + guessRow + "\"; manual row \"" + manualRow + "\"; detail \"" + detail + "\"");
        main(() -> ((android.app.Dialog) field(viewer(), "dialog")).dismiss());
        for (File file : saved()) file.delete();
    }
    /** Every text the connection notice carries: title, text, sub text, the big text and its summary (where the recording status goes beside the live card). */
    private String noticeTexts() {
        StatusBarNotification n = connection();
        if (n == null) return "(no connection notice)";
        Bundle extras = n.getNotification().extras; StringBuilder out = new StringBuilder();
        for (String key : new String[]{Notification.EXTRA_TITLE, Notification.EXTRA_TEXT, Notification.EXTRA_SUB_TEXT, Notification.EXTRA_BIG_TEXT, Notification.EXTRA_SUMMARY_TEXT}) {
            CharSequence value = extras.getCharSequence(key);
            if (value != null) out.append(value).append(" | ");
        }
        return out.toString();
    }
    private Object viewer() { return field(field(activity, "screen"), "chargeHistoryDialog"); }
    private View historyView(String tag) {
        Object viewer = viewer(); android.app.Dialog dialog = viewer == null ? null : (android.app.Dialog) field(viewer, "dialog");
        return dialog == null || dialog.getWindow() == null ? null : dialog.getWindow().getDecorView().findViewWithTag(tag);
    }
    private Object scheduleContext() { return invoke(service, "chargeScheduleContext", new Class<?>[0]); }
    private static Field reflected(Object object, String name) { Class<?> type = object.getClass(); while (type != null) { try { Field f = type.getDeclaredField(name); f.setAccessible(true); return f; } catch (NoSuchFieldException missing) { type = type.getSuperclass(); } } throw new IllegalStateException("Missing field " + name); }
    private static Object field(Object object, String name) { try { return reflected(object, name).get(object); } catch (Exception error) { throw new IllegalStateException(error); } }
    private static void set(Object object, String name, Object value) { try { reflected(object, name).set(object, value); } catch (Exception error) { throw new IllegalStateException(error); } }
    private static Object invoke(Object target, String name, Class<?>[] types, Object... values) {
        try { Method method = target.getClass().getDeclaredMethod(name, types); method.setAccessible(true); return method.invoke(target, values); }
        catch (InvocationTargetException thrown) { throw new IllegalStateException("Method " + name + ": " + thrown.getCause(), thrown.getCause()); }
        catch (Exception error) { throw new IllegalStateException("Method " + name, error); }
    }
}
