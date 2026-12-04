package com.jjricks.volt;

import java.io.File;
import java.nio.file.Files;
import java.util.Arrays;
import java.util.HashMap;
import java.util.LinkedHashSet;
import java.util.Map;
import java.util.Set;

/**
 * "Keep the scooter on while charging" (KeepOnCharging): every case in the 2.0.7 brief's table, the edges around it,
 * which models count as confirmed, what the write gate lets through, the one-time suggestion, and a real backup round trip
 * (the switch travels, a pending restore and the suggestion's answer don't).
 */
public final class KeepOnChargingTest {
    private static int checks;
    private static final String A = BackupTestStore.A, B = BackupTestStore.B;
    private static final long SEC = 1000L, MIN = 60_000L;
    private static void check(boolean value, String message) { checks++; if (!value) throw new AssertionError(message); }

    /** The notes in memory, as the service keeps them in app_settings (through the encoded string set). */
    private static final class NoteStore implements KeepOnCharging.Store {
        final Map<String, Set<String>> saved = new HashMap<>();
        @Override public KeepOnCharging.Note read(String profile) { return KeepOnCharging.Note.decode(saved.get(profile)); }
        @Override public void write(String profile, KeepOnCharging.Note note) { if (note == null) saved.remove(profile); else saved.put(profile, note.encode()); }
    }

    /** One scooter on the clock: what the service would see, stepped forward. */
    private static final class Rig {
        final NoteStore store;
        KeepOnCharging policy;
        long mono = 5_000_000L, wall = 1_800_000_000_000L;
        String profile = A;
        boolean connected = true, enabled = true, confirmed = true, writable = true;
        int connection = 1;
        Boolean charging = true, locked = true;
        Integer value = 1;
        /** Charging reads off at the target (KeepOnCharging.finished): set with charging false. */
        boolean finished;
        Rig() { this(new NoteStore()); }
        Rig(NoteStore store) { this.store = store; policy = new KeepOnCharging(store); }
        KeepOnCharging.Step step(long after) {
            mono += after; wall += after;
            KeepOnCharging.Facts f = new KeepOnCharging.Facts();
            f.profile = profile; f.connected = connected; f.connection = connection; f.enabled = enabled; f.confirmed = confirmed;
            f.writable = writable; f.charging = charging; f.locked = locked; f.value = value; f.finished = finished;
            return policy.step(f, mono, wall);
        }
        /** A step that must write nothing. */
        KeepOnCharging.Step quiet(long after, String why) {
            KeepOnCharging.Step s = step(after);
            check(s.action == KeepOnCharging.Action.NONE, why + ": wrote " + s.action);
            return s;
        }
        /** Raised and confirmed: the scooter now reads 24 h. */
        void raise() {
            KeepOnCharging.Step s = step(SEC);
            check(s.action == KeepOnCharging.Action.RAISE && s.target == KeepOnCharging.RAISED, "A locked charge under 24 h is raised to 24 h: " + s.action);
            check(policy.riderValue(profile) == null, "Nothing shows before the scooter confirms");
            check(policy.raised(true) == KeepOnCharging.Event.RAISED, "A confirmed raise is logged");
            value = KeepOnCharging.RAISED;
        }
        /** The charge completes: the first not-charging reading at the target answers at once. */
        KeepOnCharging.Step finish() {
            charging = false; finished = true;
            return step(SEC);
        }
        /** The service's sleep check now, on this connection. */
        boolean holds() { return policy.holdsSleep(profile, connection, mono); }
        /** Charging reads off below the target long enough to end the charge: the step that answers. */
        KeepOnCharging.Step unplug() {
            charging = false;
            quiet(SEC, "The first off reading doesn't end the charge");
            quiet(KeepOnCharging.END_MS - 2 * SEC, "A short pause doesn't end the charge");
            return step(2 * SEC);
        }
        KeepOnCharging.Note note() { return policy.note(profile); }
        void resume() { charging = true; finished = false; }
    }

    public static void main(String[] args) throws Exception {
        happyPath();
        completeCharge();
        chargerPauses();
        endThenResume();
        finishedRule();
        finishedRiderValue();
        sleepHold();
        finishedWhileAway();
        offRunSurvivesRestart();
        riderChangeUnplugged();
        stopDeferral();
        cutWrites();
        linkKeptForRestore();
        visibilityRoutedOnce();
        alertHoldEndsOnFinish();
        recordingCompletesStillCharging();
        tipEndsWithItsCharge();
        tipCountsOnlyInView();
        sameChargeAcrossRestart();
        linkLostThenUnplugged();
        linkLostRiderChangedInNavee();
        riderChangesInVolt();
        alreadyAt24();
        notConfirmed();
        unlockedAtPlugIn();
        writeFailsOrUnconfirmed();
        switchOffMidCharge();
        processDeath();
        twoScooters();
        reconnectWhileCharging();
        restoreFails();
        oneRaisePerCharge();
        staleAndUnreadable();
        confirmedModels();
        gateOnlyLockDuration();
        suggestion();
        backup();
        System.out.println("KeepOnChargingTest: " + checks + " checks passed");
    }

    /** Happy path: raised at a locked charge, restored to the rider's value when it's unplugged. */
    private static void happyPath() {
        Rig r = new Rig();
        r.raise();
        check(Integer.valueOf(1).equals(r.policy.riderValue(A)), "The card line names the rider's 6 h while active");
        for (int i = 0; i < 5; i++) r.quiet(30 * SEC, "Nothing more while it charges");
        KeepOnCharging.Step s = r.unplug();
        check(s.action == KeepOnCharging.Action.RESTORE && s.target == 1, "Unplugged with 24 h still set: the rider's 6 h is written back");
        check(r.policy.restored(true, r.connection, r.mono, r.wall) == KeepOnCharging.Event.RESTORED, "A confirmed restore is logged");
        check(r.note() == null && r.policy.riderValue(A) == null, "Restored: the note is gone and the line with it");
        r.value = 1;
        for (int i = 0; i < 3; i++) r.quiet(MIN, "Nothing after the restore");
    }

    /** A complete charge, still plugged in: the scooter reads not charging at the top, and the restore follows at once. */
    private static void completeCharge() {
        Rig r = new Rig();
        r.value = 2;
        r.raise();
        KeepOnCharging.Step s = r.finish();
        check(s.action == KeepOnCharging.Action.RESTORE && s.target == 2, "A complete charge restores the rider's 12 h on its first reading");
        r.policy.restored(true, r.connection, r.mono, r.wall);
        check(r.note() == null, "And forgets");
        // Below the target the same reading waits: a stop there may be a pause.
        Rig below = new Rig();
        below.raise();
        below.charging = false;
        below.quiet(SEC, "Off below the target: not yet");
        below.finished = true;
        check(below.step(SEC).action == KeepOnCharging.Action.RESTORE, "Reaching the target while off ends it at once");
    }

    /** (a) A charger pause shorter than the wait keeps the charge: no write, still raised, the line still shows. */
    private static void chargerPauses() {
        Rig r = new Rig();
        r.raise();
        for (long pause : new long[] {60 * SEC, 2 * MIN + 59 * SEC}) {
            r.charging = false;
            r.quiet(SEC, "The pause's first off reading");
            r.quiet(pause, "Paused at 50% for " + pause / SEC + " s: nothing written");
            check(r.note().phase == KeepOnCharging.Phase.RAISED && Integer.valueOf(1).equals(r.policy.riderValue(A)), "Still raised, the line still shows");
            check(!r.holds(), "No sleep hold for the wait below the target");
            r.resume();
            r.quiet(SEC, "Charging again: nothing");
            check(r.note().phase == KeepOnCharging.Phase.RAISED && r.note().off == 0, "Still raised, the off run forgotten");
        }
        // A gap in the readings neither ends it nor starts the wait over.
        r.charging = false;
        r.quiet(SEC, "Off");
        r.charging = null;
        r.quiet(2 * MIN, "No fresh reading: nothing");
        r.charging = false;
        r.quiet(MIN - SEC, "Off again, 2 min 59 s since the run began: nothing");
        check(r.step(SEC).action == KeepOnCharging.Action.RESTORE, "3 min since the off run began, the gap included: restored");
    }

    /** (b) Off for 3 min at 50%: restored; a resume within 10 min is the same charge: done, no second raise. */
    private static void endThenResume() {
        Rig r = new Rig();
        r.raise();
        r.charging = false;
        r.quiet(SEC, "Off");
        r.quiet(KeepOnCharging.END_MS - 1, "Just under 3 min: nothing");
        KeepOnCharging.Step s = r.step(1);
        check(s.action == KeepOnCharging.Action.RESTORE && s.target == 1, "Off for 3 min below the target: restored");
        check(r.policy.restored(true, r.connection, r.mono, r.wall) == KeepOnCharging.Event.RESTORED && r.note() == null, "Confirmed");
        r.value = 1;
        r.quiet(5 * MIN, "Unplugged a while");
        r.resume();
        r.quiet(SEC, "Plugged in again within 10 min: the same charge, no raise");
        check(r.note() != null && r.note().phase == KeepOnCharging.Phase.DONE, "Done for the rest of it");
        for (int i = 0; i < 30; i++) r.quiet(MIN, "However long it now runs: no second raise");
    }

    /** (c) The target: the limit less one point, 99% without one; only on a fresh level with charging off. */
    private static void finishedRule() {
        check(KeepOnCharging.finished(false, 79, 80), "79% with an 80% limit: complete");
        check(KeepOnCharging.finished(false, 80, 80), "80% with an 80% limit: complete");
        check(!KeepOnCharging.finished(false, 78, 80), "78% with an 80% limit: not yet");
        check(KeepOnCharging.finished(false, 99, null) && KeepOnCharging.finished(false, 100, null), "99% or 100% without a limit: complete");
        check(!KeepOnCharging.finished(false, 98, null), "98% without a limit: not yet");
        check(KeepOnCharging.finished(false, 99, 100), "A 100% limit is no limit: 99%");
        check(!KeepOnCharging.finished(true, 100, null) && !KeepOnCharging.finished(null, 100, null), "Still charging, or unknown: never complete");
        check(!KeepOnCharging.finished(false, null, 80), "Level unknown: not complete (the 3 min wait applies)");
        for (Integer limit : new Integer[] {80, null}) {
            Rig r = new Rig();
            r.raise();
            r.charging = false; r.finished = KeepOnCharging.finished(false, limit == null ? 99 : 79, limit);
            KeepOnCharging.Step s = r.step(SEC);
            check(s.action == KeepOnCharging.Action.RESTORE && s.target == 1, "Off at the target (" + limit + "): restored on the first such reading");
        }
    }

    /** (d) Complete, but the scooter reads another value than 24 h: the rider's, left alone. */
    private static void finishedRiderValue() {
        Rig r = new Rig();
        r.raise();
        r.value = 2;
        KeepOnCharging.Step s = r.finish();
        check(s.action == KeepOnCharging.Action.NONE && s.event == KeepOnCharging.Event.KEPT_RIDER, "Another value at the end: kept, logged: " + s.event);
        check(r.note() == null && !r.holds(), "Nothing pending, nothing holds sleep");
    }

    /** (e) The service's sleep waits for a restore due or in flight after a complete charge: 30 s at most. */
    private static void sleepHold() {
        Rig r = new Rig();
        check(!r.holds(), "No note: no hold");
        r.raise();
        check(!r.holds(), "Charging: no hold");
        check(r.finish().action == KeepOnCharging.Action.RESTORE, "Restore sent");
        check(r.holds(), "In flight: held");
        r.policy.restored(true, r.connection, r.mono, r.wall);
        check(!r.holds(), "Confirmed: no hold");

        Rig failed = new Rig();
        failed.raise();
        failed.finish();
        failed.policy.restored(false, failed.connection, failed.mono, failed.wall);
        check(!failed.holds(), "Failed (next connection retries): no hold");

        Rig due = new Rig();
        due.raise();
        due.writable = false;
        due.finish();
        check(due.holds(), "Due, not writable yet: held");
        due.quiet(29 * SEC, "Waits");
        check(due.holds(), "29 s after the end: still held");
        due.mono += SEC;
        check(!due.holds(), "30 s after the end: no hold");
        Rig unknown = new Rig();
        unknown.raise();
        unknown.value = null;
        check(unknown.finish().action == KeepOnCharging.Action.NONE && unknown.holds(), "Value not read yet: due, held");
        unknown.value = KeepOnCharging.RAISED;
        check(unknown.step(SEC).action == KeepOnCharging.Action.RESTORE && unknown.holds(), "Then sent, held while in flight");
        unknown.policy.dropped();
        check(unknown.holds(), "Dropped without an outcome: still due, held within the 30 s");

        Rig away = new Rig();
        away.raise();
        away.policy.forget(A);
        away.charging = false; away.finished = true;
        away.step(SEC);
        check(!away.holds(), "Forgotten: no note, no hold");
    }

    /** (f) The charge completes while the link is down: the next connection restores at once, as before. */
    private static void finishedWhileAway() {
        Rig r = new Rig();
        r.raise();
        r.connected = false; r.charging = null; r.value = null;
        r.quiet(40 * MIN, "Link down");
        r.connected = true; r.connection = 2; r.value = KeepOnCharging.RAISED;
        KeepOnCharging.Step s = r.finish();
        check(s.action == KeepOnCharging.Action.RESTORE && s.target == 1, "At the next connection, complete: restored at once");
        check(r.holds(), "Held while that restore is in flight");
        r.policy.restored(true, r.connection, r.mono, r.wall);
        check(r.note() == null, "Forgotten");
    }

    /** The off run's start is in the note: a restart doesn't start the 3 min wait over. */
    private static void offRunSurvivesRestart() {
        Rig r = new Rig();
        r.raise();
        r.charging = false;
        r.quiet(SEC, "Off");
        r.quiet(2 * MIN, "Off for 2 min");
        check(r.note().off > 0, "The note keeps when the off run began");
        r.policy = new KeepOnCharging(r.store);
        r.quiet(30 * SEC, "Restarted, 2 min 30 s off: nothing");
        check(r.step(30 * SEC).action == KeepOnCharging.Action.RESTORE, "3 min since the off run began, across the restart: restored");
    }

    /**
     * The service's own stops (a recording's or a hold's end, the background deadline) wait for a restore after a complete
     * charge, as ScooterService.keepOnDefersStop asks; the rider's Disconnect, Bluetooth's permission and a backup don't.
     */
    private static void stopDeferral() {
        // (a) A recording completing on the same reading as the complete charge: its stop waits for the restore.
        Rig r = new Rig();
        r.raise();
        check(stops(r, true), "Charging, nothing due: a stop goes at once");
        check(r.finish().action == KeepOnCharging.Action.RESTORE, "Complete: the restore goes out on that reading");
        check(!stops(r, true), "The recording's stop on the same reading waits for it");
        r.mono += 2 * SEC;
        check(!stops(r, true), "Still in flight: still waiting");
        check(r.policy.restored(true, r.connection, r.mono, r.wall) == KeepOnCharging.Event.RESTORED, "Confirmed");
        check(stops(r, true), "Then the stop goes");
        // Without a restore due the stop is at once, as before: below the target, a rider value, no note.
        Rig below = new Rig();
        below.raise();
        below.charging = false;
        below.quiet(SEC, "Off below the target");
        check(stops(below, true), "Off below the target: no wait (an unplug restores at the next connection)");
        Rig none = new Rig();
        none.value = KeepOnCharging.RAISED;
        none.finish();
        check(stops(none, true), "Nothing raised: no wait");
        // (b) The hold ends after SLEEP_HOLD_MS even if the restore never confirms.
        Rig stuck = new Rig();
        stuck.raise();
        stuck.finish();
        stuck.mono += KeepOnCharging.SLEEP_HOLD_MS - 1;
        check(!stops(stuck, true), "Just under 30 s with the restore unanswered: still waiting");
        stuck.mono += 1;
        check(stops(stuck, true), "30 s after the charge completed: the stop goes, answered or not");
        // (c) The rider's Disconnect during the hold closes the link first: the stop is at once.
        Rig rider = new Rig();
        rider.raise();
        rider.finish();
        rider.policy.dropped();
        check(stops(rider, false), "Disconnect (link closed): at once");
        check(KeepOnCharging.defersStop(true, true, true, false), "The hold with the link up defers");
        check(!KeepOnCharging.defersStop(true, true, false, false), "Bluetooth's permission gone: at once");
        check(!KeepOnCharging.defersStop(true, true, true, true), "A backup or restore: at once");
        check(!KeepOnCharging.defersStop(false, true, true, false), "No hold: at once");
    }

    /**
     * BleController as the service drives it: its work is allowed while Volt is in sight, something records or holds, or
     * its background deadline is ahead (BleController.workAllowed); a visibility with none of those closes the link.
     */
    private static final class FakeBle {
        boolean visible, recording, linkUp = true;
        long deadline;
        final java.util.List<String> calls = new java.util.ArrayList<>();
        boolean allowed(long now) { return visible || recording || deadline > now; }
        /** BleController.visibility: takes the state, and suspends (closes the link) when work isn't allowed now. */
        void visibility(boolean v, boolean r, long d, long now, KeepOnCharging policy) {
            visible = v; recording = r; deadline = d;
            calls.add("visibility deadline=" + d);
            if (!allowed(now) && linkUp) { linkUp = false; calls.add("suspend"); policy.dropped(); }
        }
    }

    /** ScooterService.bleVisibility: the one way the service hands BleController a visibility. */
    private static void handOver(FakeBle ble, Rig r, boolean recording, long deadline) {
        boolean holds = KeepOnCharging.defersStop(r.holds(), ble.linkUp, true, false);
        ble.visibility(false, recording, KeepOnCharging.bleDeadline(holds, holds ? r.policy.holdEnd(r.profile) : 0, deadline), r.mono, r.policy);
    }

    /**
     * The link stays allowed under the restore after a complete charge, whatever stops around it (round 3 of the review):
     * a charge recording completing on that same reading hands BleController its visibility before the service's own
     * stop check (applyWorkPolicy), and that visibility must not close the link.
     */
    private static void linkKeptForRestore() {
        // (a) The recording completes on the reading the restore goes out on: no hold of its own, no deadline, out of sight.
        Rig r = new Rig();
        r.raise();
        FakeBle ble = new FakeBle();
        ble.recording = true;
        check(r.finish().action == KeepOnCharging.Action.RESTORE, "The restore goes out");
        handOver(ble, r, false, 0);
        check(ble.linkUp && ble.deadline >= r.policy.holdEnd(A) && r.policy.writing(), "The recording's end hands BLE the hold's end, not 0: " + ble.calls);
        check(!stops(r, ble.linkUp), "The service's own stop then waits");
        r.mono += 3 * SEC;
        check(r.policy.restored(true, r.connection, r.mono, r.wall) == KeepOnCharging.Event.RESTORED, "The restore confirms on the open link");
        check(stops(r, ble.linkUp), "Then the stop");
        handOver(ble, r, false, 0);
        check(!ble.linkUp, "And BLE closes as usual: " + ble.calls);
        // Without the hold the same visibility closes the link at once, as before.
        Rig plain = new Rig();
        plain.value = KeepOnCharging.RAISED;
        plain.finish();
        FakeBle other = new FakeBle();
        handOver(other, plain, false, 0);
        check(!other.linkUp, "Nothing due: closed at once");
        // (b) The deadline handed over: the hold's end while it holds, else unchanged.
        check(KeepOnCharging.bleDeadline(true, 50_000L, 10_000L) == 50_000L, "A deadline already past, the hold on: the hold's end");
        check(KeepOnCharging.bleDeadline(true, 50_000L, 90_000L) == 90_000L, "A later deadline stays");
        check(KeepOnCharging.bleDeadline(false, 50_000L, 10_000L) == 10_000L && KeepOnCharging.bleDeadline(false, 50_000L, 0) == 0, "No hold: unchanged");
        check(new Rig().policy.holdEnd(A) == 0, "No complete charge: no hold's end");
        // (c) A device sleep longer than a second inside the hold: the deadline is the hold's end, so still allowed.
        Rig sleep = new Rig();
        sleep.raise();
        sleep.finish();
        long completed = sleep.mono;
        FakeBle asleep = new FakeBle();
        handOver(asleep, sleep, false, 0);
        check(asleep.deadline == completed + KeepOnCharging.SLEEP_HOLD_MS, "The deadline is the hold's real end: " + asleep.deadline);
        check(asleep.allowed(completed + 20 * SEC), "After 20 s asleep, with nothing renewed: still allowed");
        check(!asleep.allowed(completed + KeepOnCharging.SLEEP_HOLD_MS), "At the hold's end: no longer");
        // (d) The rider's Disconnect during the hold closes the link first: nothing extends, the stop is at once.
        Rig rider = new Rig();
        rider.raise();
        rider.finish();
        FakeBle disconnect = new FakeBle();
        disconnect.linkUp = false;
        rider.policy.dropped();
        handOver(disconnect, rider, false, 0);
        check(disconnect.deadline == 0 && stops(rider, false), "Disconnect: no deadline handed, the stop at once");
    }

    /**
     * ScooterService hands BleController a visibility through bleVisibility, and the work policy goes through it before its
     * stop check. The one other call is the service's start (FindNearbyTest pins its text), where keep-on's memory is new
     * and nothing can hold yet.
     */
    private static void visibilityRoutedOnce() {
        String service;
        try { service = new String(Files.readAllBytes(new File("src/com/jjricks/volt/ScooterService.java").toPath()), java.nio.charset.StandardCharsets.UTF_8); }
        catch (java.io.IOException e) { throw new java.io.UncheckedIOException(e); }
        String start = "ble.homeShown(homeShown);ble.visibility(";
        int startAt = service.indexOf(start);
        check(startAt >= 0 && service.indexOf(start, startAt + 1) < 0, "The service's start hands its first visibility once");
        int helper = service.indexOf("private void bleVisibility(boolean recording,long deadline){");
        int other = -1, count = 0;
        for (int at = service.indexOf("ble.visibility("); at >= 0; at = service.indexOf("ble.visibility(", at + 1)) {
            count++;
            if (at != startAt + start.length() - "ble.visibility(".length()) other = at;
        }
        check(count == 2, "ScooterService calls ble.visibility( twice: its start and bleVisibility (" + count + ")");
        check(helper >= 0 && other > helper && other - helper < 200, "and every other visibility is bleVisibility's, with the hold's deadline");
        check(service.contains("KeepOnCharging.bleDeadline(holds,holds?keepOnHoldEnd():0,deadline)"), "bleVisibility hands over KeepOnCharging.bleDeadline");
        check(service.contains("bleVisibility(isRecording()||isChargeRecording()||holding(),backgroundDeadlineMs);\n        if(!workAllowed()){stopIdleWork();return;}"),
                "applyWorkPolicy hands its visibility through bleVisibility before its stop check");
    }

    /**
     * (a) A battery alert's Full ends its hold on the reading that completes the charge, and its work policy hands
     * BleController a visibility at once (updateChargeAlerts). Keep-on must have seen that reading first, so the hold
     * is armed and the link stays for the restore.
     */
    private static void alertHoldEndsOnFinish() {
        String service;
        try { service = new String(Files.readAllBytes(new File("src/com/jjricks/volt/ScooterService.java").toPath()), java.nio.charset.StandardCharsets.UTF_8); }
        catch (java.io.IOException e) { throw new java.io.UncheckedIOException(e); }
        int changed = service.indexOf("private void changed(){");
        int keep = service.indexOf("observeKeepOn();", changed), alerts = service.indexOf("updateChargeAlerts();", changed);
        int end = service.indexOf("\n", changed);
        check(changed >= 0 && keep > changed && keep < end && alerts < end && keep < alerts, "changed() steps keep-on before the battery alerts");
        // On that order: keep-on's step sees the complete reading, then the alert's work policy hands over the hold's end.
        Rig r = new Rig();
        r.raise();
        FakeBle ble = new FakeBle();
        check(r.finish().action == KeepOnCharging.Action.RESTORE, "Keep-on first: the restore goes out on the complete reading");
        handOver(ble, r, false, 0);
        check(ble.linkUp && ble.deadline == r.policy.holdEnd(A), "The alert hold's end then keeps the link for it: " + ble.calls);
        // The other order (the alert first) is what this pins against: keep-on had no complete reading yet, so nothing held.
        Rig before = new Rig();
        before.raise();
        FakeBle early = new FakeBle();
        handOver(early, before, false, 0);
        check(!early.linkUp, "Before keep-on sees the reading, an alert's stop closes the link (the order changed() avoids)");
    }

    /**
     * (b) A charge recording completes at its target while charging still reads on: sleep waits up to SLEEP_HOLD_MS for
     * the off reading, the restore goes on it; with no off reading the stop comes at the bound. (c) Nothing due: at once.
     * (d) The rider's Disconnect: at once.
     */
    private static void recordingCompletesStillCharging() {
        Rig r = new Rig();
        r.raise();
        long completed = r.mono;
        r.policy.recordingCompleted(A, true, 100, null, completed);
        FakeBle ble = new FakeBle();
        handOver(ble, r, false, 0);
        check(ble.linkUp && ble.deadline == completed + KeepOnCharging.SLEEP_HOLD_MS && !stops(r, true), "Completed at 100% still charging: the stop waits, the link stays");
        r.quiet(10 * SEC, "Still reading charging: nothing yet");
        check(r.holds(), "Still waiting for the off reading after 10 s");
        KeepOnCharging.Step s = r.finish();
        check(s.action == KeepOnCharging.Action.RESTORE && s.target == 1, "The off reading at the target: restored");
        check(r.holds() && r.policy.holdEnd(A) > completed + KeepOnCharging.SLEEP_HOLD_MS, "The restore gets its own window from the off reading");
        check(r.policy.restored(true, r.connection, r.mono, r.wall) == KeepOnCharging.Event.RESTORED && stops(r, true), "Confirmed, then the stop");
        // With no off reading: the stop at the bound.
        Rig never = new Rig();
        never.raise();
        long at = never.mono;
        never.policy.recordingCompleted(A, true, 79, 80, at);
        never.quiet(KeepOnCharging.SLEEP_HOLD_MS - SEC, "Charging reads on throughout");
        check(!stops(never, true), "Just under the bound: still waiting");
        never.mono += SEC;
        check(stops(never, true) && Integer.valueOf(1).equals(never.policy.riderValue(A)), "At the bound: the stop; the restore waits for the next connection");
        // Below the target, already off, or no pending restore: nothing waits.
        Rig below = new Rig();
        below.raise();
        below.policy.recordingCompleted(A, true, 78, 80, below.mono);
        check(stops(below, true), "Completed below the target: no wait");
        Rig unknown = new Rig();
        unknown.raise();
        unknown.policy.recordingCompleted(A, null, 100, null, unknown.mono);
        unknown.policy.recordingCompleted(A, true, null, null, unknown.mono);
        check(stops(unknown, true), "Charging or level unknown: no wait");
        // (c) Nothing due: the stop at once, as before.
        Rig none = new Rig();
        none.value = KeepOnCharging.RAISED;
        none.step(SEC);
        none.policy.recordingCompleted(A, true, 100, null, none.mono);
        check(stops(none, true) && none.policy.holdEnd(A) == 0, "No raise pending: the stop at once");
        // (d) The rider's Disconnect during the wait closes the link first: at once.
        Rig rider = new Rig();
        rider.raise();
        rider.policy.recordingCompleted(A, true, 100, null, rider.mono);
        FakeBle gone = new FakeBle();
        gone.linkUp = false;
        handOver(gone, rider, false, 0);
        check(stops(rider, false) && gone.deadline == 0, "Disconnect: at once, nothing handed over");
        // A forgotten scooter's wait goes with it.
        rider.policy.forget(A);
        check(!rider.holds() && rider.policy.holdEnd(A) == 0, "Forgotten: no wait");
    }

    /** The last end is kept with the notes: a restart doesn't turn a charge resumed within REARM_MS into a new one. */
    private static void sameChargeAcrossRestart() {
        Rig r = new Rig();
        r.raise();
        check(r.unplug().action == KeepOnCharging.Action.RESTORE, "Ended: restored");
        r.policy.restored(true, r.connection, r.mono, r.wall);
        r.value = 1;
        check(r.note() == null && r.policy.lastEnd(A) > 0 && r.policy.riderValue(A) == null && !r.holds(), "The end is noted; nothing pending, no line");
        r.policy = new KeepOnCharging(r.store);
        r.quiet(4 * MIN, "Volt restarted, still unplugged");
        r.resume();
        r.quiet(SEC, "Plugged in again 4 min after the end, after a restart: the same charge, no raise");
        check(r.note() != null && r.note().phase == KeepOnCharging.Phase.DONE && r.note().ended == 0, "Done for the rest of it");
        for (int i = 0; i < 20; i++) r.quiet(MIN, "However long it runs: no second raise");
        // After the wait, a restart doesn't block a new charge.
        Rig later = new Rig();
        later.raise();
        later.unplug();
        later.policy.restored(true, later.connection, later.mono, later.wall);
        later.value = 1;
        later.policy = new KeepOnCharging(later.store);
        later.quiet(KeepOnCharging.REARM_MS, "Restarted, unplugged past the wait");
        check(later.note() == null && later.policy.lastEnd(A) == 0, "The end note is gone after the wait");
        later.resume();
        check(later.step(SEC).action == KeepOnCharging.Action.RAISE, "A new charge: raised");
        // A complete charge leaves the same note; the rider's change while unplugged still leaves nothing that blocks.
        Rig full = new Rig();
        full.raise();
        full.finish();
        full.policy.restored(true, full.connection, full.mono, full.wall);
        check(full.note() == null && full.policy.lastEnd(A) > 0, "A complete charge's end is noted too");
        full.policy.riderChanged(A, false, full.wall);
        check(full.note() == null && full.policy.lastEnd(A) > 0, "A rider change while unplugged leaves only the end note");
        KeepOnCharging.Note back = KeepOnCharging.Note.decode(new KeepOnCharging.Note(KeepOnCharging.Phase.DONE, 0, 0, 5L, 0, 5L, 0, 5L).encode());
        check(back != null && back.ended == 5L, "The end note round-trips");
    }

    /** The suggestion counts as seen only with part of it inside the visible window, and Home asks it that way. */
    private static void tipCountsOnlyInView() {
        check(KeepOnCharging.tipOnScreen(true, true, 40), "Laid out and partly in view: on screen");
        check(!KeepOnCharging.tipOnScreen(true, false, 0), "Scrolled out of view: not seen");
        check(!KeepOnCharging.tipOnScreen(true, true, 0), "A zero-height sliver: not seen");
        check(!KeepOnCharging.tipOnScreen(false, true, 40), "Not shown, or no room in Clean's slot: not seen");
        String home;
        try { home = new String(Files.readAllBytes(new File("src/com/jjricks/volt/DashboardScreen.java").toPath()), java.nio.charset.StandardCharsets.UTF_8); }
        catch (java.io.IOException e) { throw new java.io.UncheckedIOException(e); }
        check(home.contains("KeepOnCharging.tipOnScreen(tipSlot.fits && tipSlot.isShown(), tipSlot.getGlobalVisibleRect(tipVisible), tipVisible.height())) s.keepOnTipOnScreen();"),
                "Home counts the suggestion through its visible part");
    }

    /** The suggestion shown for one charge doesn't outlive it: a later charge goes through suggest() again. */
    private static void tipEndsWithItsCharge() {
        Rig r = new Rig();
        r.enabled = false;
        r.quiet(SEC, "Charging, the switch off");
        check(KeepOnCharging.tipStillShowing(A, 1, A, 1, r.policy.chargeEnded(A, r.mono)), "Shown on this charge: it stays");
        r.charging = false;
        r.quiet(SEC, "Unplugged");
        check(KeepOnCharging.tipStillShowing(A, 1, A, 1, r.policy.chargeEnded(A, r.mono)), "A charger pause keeps it");
        r.quiet(KeepOnCharging.END_MS, "Off for the end rule");
        check(!KeepOnCharging.tipStillShowing(A, 1, A, 1, r.policy.chargeEnded(A, r.mono)), "The charge is over: forgotten");
        Rig done = new Rig();
        done.enabled = false;
        done.finish();
        check(!KeepOnCharging.tipStillShowing(A, 1, A, 1, done.policy.chargeEnded(A, done.mono)), "Complete at the target: forgotten at once");
        check(!KeepOnCharging.tipStillShowing(A, 1, A, 2, false), "A new connection: forgotten");
        check(!KeepOnCharging.tipStillShowing(A, 1, B, 1, false) && !KeepOnCharging.tipStillShowing("", 1, "", 1, false), "Another scope, or none: forgotten");
        check(KeepOnCharging.suggest(false, false, true, true, true, 1, 7 * 60.0) && !KeepOnCharging.suggest(false, false, true, true, false, 1, 7 * 60.0),
                "Then a later charge is judged by suggest() again (unlocked: no)");
    }

    /** Whether a stop of Volt's own goes now (the service's rule), with the link up or closed. */
    private static boolean stops(Rig r, boolean linkUp) {
        return !KeepOnCharging.defersStop(r.holds(), linkUp, true, false);
    }

    /** A write cut by the link's close (Volt's own or a loss) is no try: nothing failed, nothing stuck. */
    private static void cutWrites() {
        // (d) A restore cut by the close: no failure; the next connection restores; real failures there still give up.
        Rig r = new Rig();
        r.raise();
        check(r.finish().action == KeepOnCharging.Action.RESTORE, "Restore sent");
        r.policy.dropped();
        check(!r.policy.writing(), "Cut: nothing in flight");
        check(r.policy.restored(false, r.connection, r.mono, r.wall) == KeepOnCharging.Event.NONE, "Its late completion changes nothing");
        check(r.note() != null && r.note().phase == KeepOnCharging.Phase.RAISED && r.note().failures == 0, "Still pending, no failure counted");
        r.connected = false;
        r.quiet(MIN, "Link down");
        r.connected = true; r.connection = 2;
        check(r.step(SEC).action == KeepOnCharging.Action.RESTORE, "The next connection restores");
        check(r.policy.restored(false, r.connection, r.mono, r.wall) == KeepOnCharging.Event.RESTORE_FAILED, "A real failure there counts");
        r.connection = 3;
        check(r.step(SEC).action == KeepOnCharging.Action.RESTORE, "Its one retry");
        check(r.policy.restored(false, r.connection, r.mono, r.wall) == KeepOnCharging.Event.GAVE_UP && r.note() == null, "A second real failure gives up");
        // (e) A raise cut by the close stays SENT: 24 h read later is RAISED, anything else is done.
        for (int read : new int[] {KeepOnCharging.RAISED, 1}) {
            Rig raise = new Rig();
            check(raise.step(SEC).action == KeepOnCharging.Action.RAISE, "Raise sent");
            raise.policy.dropped();
            check(raise.policy.raised(false) == KeepOnCharging.Event.NONE, "Its late completion changes nothing");
            check(raise.note().phase == KeepOnCharging.Phase.SENT && !raise.policy.writing(), "Cut raise: SENT, nothing in flight");
            raise.connection = 2; raise.value = read;
            raise.step(SEC);
            check(raise.note().phase == (read == KeepOnCharging.RAISED ? KeepOnCharging.Phase.RAISED : KeepOnCharging.Phase.DONE),
                    "Settled by the next read of " + read + ": " + raise.note().phase);
        }
        // (f) No stuck flight: a write whose outcome never came (its completion lost with the link) doesn't block the next
        // connection, and isn't counted.
        Rig lost = new Rig();
        lost.raise();
        check(lost.finish().action == KeepOnCharging.Action.RESTORE, "Restore sent");
        check(lost.policy.writing(), "In flight");
        lost.connected = false;
        lost.quiet(MIN, "Link down, the completion never came");
        lost.connected = true; lost.connection = 2;
        check(lost.step(SEC).action == KeepOnCharging.Action.RESTORE, "The next connection's step writes");
        check(lost.note().failures == 0, "The lost one counted no failure");
        check(lost.policy.restored(true, lost.connection, lost.mono, lost.wall) == KeepOnCharging.Event.RESTORED, "Restored");
        // A write on a live link the scooter didn't confirm is still a failed try, on its own connection.
        Rig live = new Rig();
        live.raise();
        live.finish();
        check(live.policy.restored(false, live.connection, live.mono, live.wall) == KeepOnCharging.Event.RESTORE_FAILED, "Unconfirmed on a live link: failed");
        check(live.note().failures == 1 && !live.holds(), "Counted, and no hold for it");
    }

    /** F08: a lock duration change with no note while the scooter isn't charging leaves nothing behind. */
    private static void riderChangeUnplugged() {
        for (Boolean charging : new Boolean[] {false, null}) {
            Rig r = new Rig();
            r.charging = charging;
            r.quiet(SEC, "Unplugged: nothing");
            r.policy.riderChanged(A, charging, r.wall);
            check(r.note() == null, "A change while not charging (" + charging + ") writes no note");
            r.quiet(60 * MIN, "An hour later");
            r.resume();
            check(r.step(SEC).action == KeepOnCharging.Action.RAISE, "The next charge is raised as usual");
        }
        // With a note it settles as before, charging or not.
        Rig pending = new Rig();
        pending.raise();
        pending.charging = false;
        pending.policy.riderChanged(A, false, pending.wall);
        check(pending.note() != null && pending.note().phase == KeepOnCharging.Phase.DONE && pending.policy.riderValue(A) == null, "A pending restore is forgotten");
    }

    /** The link drops mid-charge, the charger comes off meanwhile; at the next connection 24 h is still set: restored. */
    private static void linkLostThenUnplugged() {
        Rig r = new Rig();
        r.raise();
        r.connected = false; r.charging = null; r.value = null;
        for (int i = 0; i < 4; i++) r.quiet(10 * MIN, "Nothing while the link is down");
        check(Integer.valueOf(1).equals(r.policy.riderValue(A)), "The pending restore waits");
        r.connected = true; r.connection = 2; r.value = KeepOnCharging.RAISED;
        KeepOnCharging.Step s = r.unplug();
        check(s.action == KeepOnCharging.Action.RESTORE && s.target == 1, "At the next connection, not charging, 24 h still set: restored");
        r.policy.restored(true, r.connection, r.mono, r.wall);
        check(r.note() == null, "And forgotten");
    }

    /** The link drops, the rider sets 12 h in NAVEE's app: Volt leaves it and forgets. */
    private static void linkLostRiderChangedInNavee() {
        Rig r = new Rig();
        r.raise();
        r.connected = false; r.charging = null; r.value = null;
        r.quiet(30 * MIN, "Link down");
        r.connected = true; r.connection = 2; r.value = 2;
        KeepOnCharging.Step s = r.unplug();
        check(s.action == KeepOnCharging.Action.NONE && s.event == KeepOnCharging.Event.KEPT_RIDER, "The rider's 12 h is left alone, and logged: " + s.event);
        check(r.note() == null && r.policy.riderValue(A) == null, "And the restore is forgotten");
        r.charging = true;
        r.quiet(KeepOnCharging.REARM_MS - MIN, "A charge that starts again at once is the same charge");
    }

    /** The rider changes lock duration in Volt mid-charge: their choice wins, no restore, no second raise. */
    private static void riderChangesInVolt() {
        Rig r = new Rig();
        r.raise();
        r.policy.riderChanged(A, r.charging, r.wall);
        r.value = 2;
        check(r.policy.riderValue(A) == null, "The card line goes");
        for (int i = 0; i < 4; i++) r.quiet(MIN, "No raise again for this charge");
        KeepOnCharging.Step s = r.unplug();
        check(s.action == KeepOnCharging.Action.NONE, "No restore after the rider's change");
        check(r.note() == null, "The charge's note goes when it ends");
        // The rider picking 24 h itself (the value it already has) also wins: it stays 24 h after the charge.
        Rig same = new Rig();
        same.raise();
        same.policy.riderChanged(A, same.charging, same.wall);
        check(same.unplug().action == KeepOnCharging.Action.NONE, "The rider's own 24 h stays");
        // A change before any raise (the switch was off, then turned on): nothing is raised over it this charge.
        Rig before = new Rig();
        before.enabled = false;
        before.quiet(SEC, "Off: nothing");
        before.policy.riderChanged(A, before.charging, before.wall);
        before.enabled = true;
        before.quiet(SEC, "Turned on after the rider's own change this charge: nothing");
    }

    /** The rider's value is already 24 h: nothing happens and no line shows. */
    private static void alreadyAt24() {
        Rig r = new Rig();
        r.value = KeepOnCharging.RAISED;
        for (int i = 0; i < 3; i++) r.quiet(MIN, "24 h already: nothing");
        check(r.note() == null && r.policy.riderValue(A) == null, "No note, no card line");
        r.unplug();
        check(r.note() == null, "Nothing at the end either");
    }

    /** A model whose lock duration is unconfirmed or absent: nothing happens. */
    private static void notConfirmed() {
        Rig r = new Rig();
        r.confirmed = false;
        for (int i = 0; i < 3; i++) r.quiet(MIN, "Not confirmed: nothing");
        r.value = null;
        r.confirmed = true;
        r.quiet(MIN, "No lock duration read: nothing");
        check(r.note() == null, "Nothing saved");
    }

    /** Unlocked at plug-in: nothing. Unlocked after the raise: nothing changes until the charge ends. */
    private static void unlockedAtPlugIn() {
        Rig r = new Rig();
        r.locked = false;
        for (int i = 0; i < 3; i++) r.quiet(MIN, "Unlocked: nothing");
        r.locked = null;
        r.quiet(MIN, "Lock unknown: nothing");
        check(r.note() == null, "Nothing saved");
        Rig mid = new Rig();
        mid.raise();
        mid.locked = false;
        for (int i = 0; i < 3; i++) mid.quiet(MIN, "Unlocked mid-charge: nothing changes");
        check(Integer.valueOf(1).equals(mid.policy.riderValue(A)), "Still pending");
        check(mid.unplug().action == KeepOnCharging.Action.RESTORE, "Restored at the end as usual");
    }

    /** A write that's refused, fails, or isn't confirmed saves nothing and shows nothing; a later 24 h reading is its confirmation. */
    private static void writeFailsOrUnconfirmed() {
        Rig refused = new Rig();
        refused.writable = false;
        for (int i = 0; i < 3; i++) refused.quiet(MIN, "Not writable now: nothing sent");
        check(refused.note() == null, "Nothing saved while it can't be written");
        refused.writable = true;
        check(refused.step(SEC).action == KeepOnCharging.Action.RAISE, "Once writable, the raise goes");

        Rig failed = new Rig();
        check(failed.step(SEC).action == KeepOnCharging.Action.RAISE, "Raise sent");
        check(failed.policy.raised(false) == KeepOnCharging.Event.NONE, "Not confirmed: no raise logged");
        check(failed.policy.riderValue(A) == null, "No card line");
        failed.quiet(SEC, "The old value read back");
        check(failed.note() != null && failed.note().phase == KeepOnCharging.Phase.DONE, "Done for this charge, nothing pending");
        failed.quiet(MIN, "No second try this charge");
        check(failed.unplug().action == KeepOnCharging.Action.NONE, "Nothing restored");
        check(failed.note() == null, "Nothing left");

        // The scooter took it, but the confirmation was lost with the link: 24 h at the next connection is its confirmation.
        Rig late = new Rig();
        check(late.step(SEC).action == KeepOnCharging.Action.RAISE, "Raise sent");
        late.connected = false; late.value = null;
        late.policy.dropped();
        check(late.note() != null && late.note().phase == KeepOnCharging.Phase.SENT && late.policy.riderValue(A) == null, "Unconfirmed: kept unseen, no line");
        late.connected = true; late.connection = 2; late.value = KeepOnCharging.RAISED;
        check(late.step(SEC).event == KeepOnCharging.Event.RAISED, "24 h read back later confirms it");
        check(Integer.valueOf(1).equals(late.policy.riderValue(A)), "Now it is the pending restore");
        check(late.unplug().target == 1, "And the rider's value goes back at the end");
    }

    /** The switch turned off mid-charge: restored at once, and not raised again if it's turned back on. */
    private static void switchOffMidCharge() {
        Rig r = new Rig();
        r.raise();
        r.enabled = false;
        KeepOnCharging.Step s = r.step(SEC);
        check(s.action == KeepOnCharging.Action.RESTORE && s.target == 1, "Switched off while charging: restored now");
        r.policy.restored(true, r.connection, r.mono, r.wall);
        r.value = 1;
        check(r.policy.riderValue(A) == null, "The line goes");
        r.enabled = true;
        for (int i = 0; i < 3; i++) r.quiet(MIN, "Back on in the same charge: no second raise");
        r.unplug();
        check(r.note() == null, "The charge's note goes at its end");
        // Off while disconnected: the restore happens at the next connection, charging or not.
        Rig away = new Rig();
        away.raise();
        away.connected = false; away.enabled = false;
        away.quiet(MIN, "Disconnected");
        away.connected = true; away.connection = 2;
        check(away.step(SEC).action == KeepOnCharging.Action.RESTORE, "Switched off while away: restored at the next connection, still charging");
        // The rider changed it meanwhile: left alone.
        Rig changed = new Rig();
        changed.raise();
        changed.value = 2; changed.enabled = false;
        KeepOnCharging.Step kept = changed.step(SEC);
        check(kept.action == KeepOnCharging.Action.NONE && kept.event == KeepOnCharging.Event.KEPT_RIDER, "Switched off with another value read: left alone");
    }

    /** The app killed mid-charge and started again: the pending restore survives and still happens. */
    private static void processDeath() {
        Rig r = new Rig();
        r.raise();
        r.policy = new KeepOnCharging(r.store);
        check(Integer.valueOf(1).equals(r.policy.riderValue(A)), "The pending restore survives a restart");
        r.quiet(MIN, "Still charging after the restart: nothing, and no second raise");
        KeepOnCharging.Step s = r.unplug();
        check(s.action == KeepOnCharging.Action.RESTORE && s.target == 1, "Restored after the restart");
        // Killed while the raise was in flight: settled by the first value read.
        Rig flight = new Rig();
        check(flight.step(SEC).action == KeepOnCharging.Action.RAISE, "Raise sent");
        flight.policy = new KeepOnCharging(flight.store);
        flight.value = KeepOnCharging.RAISED;
        check(flight.step(SEC).event == KeepOnCharging.Event.RAISED && Integer.valueOf(1).equals(flight.policy.riderValue(A)), "Killed mid-write, 24 h read: pending");
    }

    /** Two scooters: their pending restores never mix. */
    private static void twoScooters() {
        NoteStore store = new NoteStore();
        Rig a = new Rig(store);
        a.raise();
        a.profile = B; a.value = 2;
        a.raise();
        check(Integer.valueOf(1).equals(a.policy.riderValue(A)) && Integer.valueOf(2).equals(a.policy.riderValue(B)), "Each scooter keeps its own value");
        a.profile = A; a.value = KeepOnCharging.RAISED;
        KeepOnCharging.Step s = a.unplug();
        check(s.action == KeepOnCharging.Action.RESTORE && s.target == 1, "A gets its 6 h back");
        a.policy.restored(true, a.connection, a.mono, a.wall);
        check(a.policy.riderValue(A) == null && Integer.valueOf(2).equals(a.policy.riderValue(B)), "B's restore is untouched");
        a.profile = B; a.charging = true; a.connection = 3;
        a.quiet(SEC, "B still charging: waits");
        check(a.unplug().target == 2, "B gets its 12 h back");
        a.policy.forget(B);
        check(a.policy.note(B) == null, "A forgotten scooter's note goes");
    }

    /** Reconnecting while it still charges: the restore waits. */
    private static void reconnectWhileCharging() {
        Rig r = new Rig();
        r.raise();
        r.connected = false; r.charging = null;
        r.quiet(20 * MIN, "Link down");
        r.connected = true; r.connection = 2; r.charging = true;
        for (int i = 0; i < 5; i++) r.quiet(MIN, "Reconnected while charging: waits");
        check(Integer.valueOf(1).equals(r.policy.riderValue(A)), "Still pending");
        r.charging = null;
        r.quiet(5 * MIN, "No fresh charging reading: waits");
        r.charging = true;
        check(r.unplug().action == KeepOnCharging.Action.RESTORE, "Then the end restores");
    }

    /** The restore write fails: tried once more at the next connection, then forgotten, each logged. */
    private static void restoreFails() {
        Rig r = new Rig();
        r.raise();
        check(r.unplug().action == KeepOnCharging.Action.RESTORE, "Restore sent");
        check(r.policy.restored(false, r.connection, r.mono, r.wall) == KeepOnCharging.Event.RESTORE_FAILED, "A failed restore is logged");
        check(r.note() != null && r.note().failures == 1 && Integer.valueOf(1).equals(r.policy.riderValue(A)), "Kept, one failure");
        for (int i = 0; i < 3; i++) r.quiet(MIN, "Not again on the same connection");
        r.connection = 2;
        KeepOnCharging.Step again = r.step(SEC);
        check(again.action == KeepOnCharging.Action.RESTORE && again.target == 1, "Retried at the next connection");
        check(r.policy.restored(false, r.connection, r.mono, r.wall) == KeepOnCharging.Event.GAVE_UP, "The second failure gives up, logged");
        check(r.note() == null, "Forgotten");
        r.connection = 3;
        r.quiet(MIN, "Never a third try");
        // Restarted after one failure: the next connection still gets its one retry, and a success clears it.
        Rig s = new Rig();
        s.raise();
        s.unplug();
        s.policy.restored(false, s.connection, s.mono, s.wall);
        s.policy = new KeepOnCharging(s.store);
        s.connection = 2;
        check(s.step(SEC).action == KeepOnCharging.Action.RESTORE, "After a restart, the off run the note saw goes on: retried");
        check(s.policy.restored(true, s.connection, s.mono, s.wall) == KeepOnCharging.Event.RESTORED && s.note() == null, "Restored the second time");
        // A restore that can't be written now (the scooter moving off) waits for the moment it can.
        Rig moving = new Rig();
        moving.raise();
        moving.writable = false;
        moving.unplug();
        moving.quiet(MIN, "Not writable: waits");
        moving.writable = true;
        check(moving.step(SEC).action == KeepOnCharging.Action.RESTORE, "Restored once it can be written");
    }

    /** One raise per charge: a charger that cuts out at the top, a charge that restarts, one write at a time. */
    private static void oneRaisePerCharge() {
        Rig r = new Rig();
        r.raise();
        r.charging = false;
        r.quiet(5 * SEC, "A charger pausing for a few seconds");
        r.charging = true;
        r.quiet(5 * SEC, "keeps the charge: no restore, no raise");
        check(r.unplug().action == KeepOnCharging.Action.RESTORE, "Ended properly: restored");
        r.policy.restored(true, r.connection, r.mono, r.wall);
        r.value = 1; r.charging = true;
        r.quiet(MIN, "Charging again a minute later is the same charge");
        r.quiet(KeepOnCharging.REARM_MS, "still the same charge");
        r.charging = false;
        r.unplug();
        r.quiet(KeepOnCharging.REARM_MS, "Unplugged for the wait");
        r.charging = true;
        check(r.step(SEC).action == KeepOnCharging.Action.RAISE, "A charge after the wait is a new one: raised");
        r.quiet(SEC, "Nothing while the write is in flight");
        r.policy.raised(true);
        // Unplugged for a long time with the link up: a new charge is raised at once.
        Rig idle = new Rig();
        idle.charging = false; idle.locked = true;
        for (int i = 0; i < 40; i++) idle.quiet(30 * SEC, "Unplugged, idle");
        idle.charging = true;
        check(idle.step(SEC).action == KeepOnCharging.Action.RAISE, "A charge after a long idle connection is raised");
        // Locked later in the same charge counts.
        Rig later = new Rig();
        later.locked = false;
        later.quiet(MIN, "Unlocked: nothing");
        later.locked = true;
        check(later.step(SEC).action == KeepOnCharging.Action.RAISE, "Locked during the charge: raised");
        // Switched on during the charge (the suggestion's Turn on): it acts on this charge.
        Rig turnOn = new Rig();
        turnOn.enabled = false;
        turnOn.quiet(MIN, "Off: nothing");
        turnOn.enabled = true;
        check(turnOn.step(SEC).action == KeepOnCharging.Action.RAISE, "Turned on mid-charge: raised for this charge");
    }

    /** A done note whose charge end was never seen expires; an unreadable or impossible note is no note. */
    private static void staleAndUnreadable() {
        Rig r = new Rig();
        check(r.step(SEC).action == KeepOnCharging.Action.RAISE, "Raise");
        r.policy.raised(false);
        r.quiet(SEC, "Settled: done");
        r.connected = false;
        r.quiet(KeepOnCharging.STALE_MS + MIN, "Away for a long time");
        r.connected = true; r.connection = 2; r.policy = new KeepOnCharging(r.store);
        check(r.step(SEC).action == KeepOnCharging.Action.RAISE, "A done note from a charge long over doesn't block a new one");

        KeepOnCharging.Note note = new KeepOnCharging.Note(KeepOnCharging.Phase.RAISED, 2, 3, 1234L, 1, 5678L, 9012L);
        KeepOnCharging.Note back = KeepOnCharging.Note.decode(note.encode());
        check(back != null && back.phase == note.phase && back.rider == 2 && back.set == 3 && back.wall == 1234L && back.failures == 1 && back.seen == 5678L
                && back.off == 9012L, "A note round-trips");
        KeepOnCharging.Note older = KeepOnCharging.Note.decode(new LinkedHashSet<>(Arrays.asList("phaseRAISED", "rider1", "set3", "wall1")));
        check(older != null && older.off == 0 && older.seen == 1, "A note without the newer fields reads with none");
        check(KeepOnCharging.Note.decode(null) == null && KeepOnCharging.Note.decode(new LinkedHashSet<>()) == null, "No note");
        check(KeepOnCharging.Note.decode(new LinkedHashSet<>(Arrays.asList("phaseRAISED", "riderx", "set3", "wall1"))) == null, "Unreadable: no note");
        check(KeepOnCharging.Note.decode(new LinkedHashSet<>(Arrays.asList("phaseSIDEWAYS", "rider1", "set3", "wall1"))) == null, "Unknown phase: no note");
        check(KeepOnCharging.Note.decode(new LinkedHashSet<>(Arrays.asList("phaseRAISED", "rider7", "set3", "wall1"))) == null, "A rider value the control lacks: no note");
        check(KeepOnCharging.Note.decode(new LinkedHashSet<>(Arrays.asList("phaseRAISED", "rider1", "set2", "wall1"))) == null, "Volt only ever sets 24 h");
        check(KeepOnCharging.Note.decode(new LinkedHashSet<>(Arrays.asList("phaseRAISED", "rider3", "set3", "wall1"))) == null, "Nothing to restore when the rider's is 24 h");
        NoteStore store = new NoteStore();
        store.saved.put(A, new LinkedHashSet<>(Arrays.asList("garbage")));
        Rig g = new Rig(store);
        check(g.policy.riderValue(A) == null, "An unreadable note shows nothing");
    }

    /** Which models count: the UT5 MAX and mapped models, never an unmapped, excluded, Lab or kept-old-value one. */
    private static void confirmedModels() {
        StatusFields s = CapabilityResolverTest.status(CapabilityResolverTest.full(), 100000);
        CapabilityResolver.Runtime rt = CapabilityResolverTest.parked();
        DeviceDescriptor ut5 = ModelRegistryTest.serial("Q2538ZZ9US7777777");
        CapabilityResolver.Decision d = CapabilityResolver.decide(KeepOnCharging.FEATURE, ut5, s, rt);
        check(KeepOnCharging.confirmed(d, false), "UT5 MAX: verified lock duration: " + d);
        check(!KeepOnCharging.confirmed(d, true), "Kept its old value (ModelRegistry.unconfirmed): not confirmed");
        check(!KeepOnCharging.confirmed(null, false), "No decision: not confirmed");
        // Runtime reasons don't change the answer: offline, the saved model still says whether it has the control.
        check(KeepOnCharging.confirmed(CapabilityResolver.decide(KeepOnCharging.FEATURE, ut5, s, null), false), "Offline UT5 MAX: still confirmed (not connected is a runtime reason)");
        // The tester's GT3 Max (24182), identified by its advertised Model ID: the official app maps its lock time.
        DeviceDescriptor gt3 = ModelRegistryTest.advertised("24182");
        CapabilityResolver.Decision unread = CapabilityResolver.decide(KeepOnCharging.FEATURE, gt3, s, rt);
        check(!KeepOnCharging.confirmed(unread, false) && KeepOnCharging.offered(unread, false),
                "GT3 Max before its firmware is read: the switch shows, nothing acts: " + unread);
        DeviceDescriptor read = gt3.withFirmware(DeviceDescriptor.Firmware.fromTelemetry("2.0.4.6", "0.0.1.7", null, null, null, 5), true);
        CapabilityResolver.Decision g = CapabilityResolver.decide(KeepOnCharging.FEATURE, read, s, rt);
        check(KeepOnCharging.confirmed(g, false), "GT3 Max (meter 2.0.4.6): mapped from the official app: " + g + " " + g.evidence);
        // A model the official app gives no lock time (NO_LOCK_TIME 2436x), one not identified, one not mapped.
        for (DeviceDescriptor none : new DeviceDescriptor[] {ModelRegistryTest.advertised("24362"), ModelRegistryTest.serial("Q2443ZZ9US7777777"),
                ModelRegistryTest.advertised("39991")}) {
            CapabilityResolver.Decision n = CapabilityResolver.decide(KeepOnCharging.FEATURE, none, s, rt);
            check(!KeepOnCharging.confirmed(n, false) && !KeepOnCharging.offered(n, false), "Not confirmed: " + n);
        }
        // Another feature's decision never counts.
        check(!KeepOnCharging.confirmed(CapabilityResolver.decide("charge_limit", ut5, s, rt), false), "Only the lock duration");
    }

    /** The write gate: the automatic origin writes only the lock duration, only on a confirmed model, only a value it has. */
    private static void gateOnlyLockDuration() {
        StatusFields s = CapabilityResolverTest.status(CapabilityResolverTest.full(), 100000);
        CapabilityResolver.Runtime rt = CapabilityResolverTest.parked();
        DeviceDescriptor ut5 = ModelRegistryTest.serial("Q2538ZZ9US7777777");
        check(MutationGate.check(request(KeepOnCharging.FEATURE, 3), ut5, s, rt).available(), "24 h is admitted on the UT5 MAX");
        check(MutationGate.check(request(KeepOnCharging.FEATURE, 1), ut5, s, rt).available(), "The rider's 6 h is admitted back");
        check(!MutationGate.check(request(KeepOnCharging.FEATURE, 4), ut5, s, rt).available(), "A value the control lacks is refused");
        for (String other : new String[] {"maximum_speed", "speed_limit", "charge_limit", "cruise_control", "energy_recovery"})
            check(MutationGate.check(request(other, 1), ut5, s, rt).reason == CapabilityResolver.Reason.MODEL_EXCLUDED, "Never another setting: " + other);
        check(MutationGate.check(new MutationGate.Request(MutationGate.Kind.CLOCK, "clock_sync", 0, MutationGate.Origin.AUTOMATIC_KEEP_ON), ut5, s, rt)
                .reason == CapabilityResolver.Reason.MODEL_EXCLUDED, "Never the clock");
        check(!MutationGate.check(request(KeepOnCharging.FEATURE, 3), ModelRegistryTest.advertised("24362"), s, rt).available(), "Never on a model without the control");
        check(!MutationGate.check(request(KeepOnCharging.FEATURE, 3), ModelRegistryTest.serial("Q2443ZZ9US7777777"), s, rt).available(), "Never on an unidentified model");
        CapabilityResolver.Runtime discovery = CapabilityResolverTest.parked(); discovery.discovery = true;
        check(MutationGate.check(request(KeepOnCharging.FEATURE, 3), ut5, s, discovery).reason == CapabilityResolver.Reason.DISCOVERY_ACTIVE, "Not during a compatibility check");
        CapabilityResolver.Runtime moving = CapabilityResolverTest.parked(); moving.stationary = false;
        check(!MutationGate.check(request(KeepOnCharging.FEATURE, 3), ut5, s, moving).available(), "Not while moving (the rider's own rule)");
    }

    private static MutationGate.Request request(String key, int value) {
        return new MutationGate.Request(MutationGate.Kind.SET, key, value, MutationGate.Origin.AUTOMATIC_KEEP_ON);
    }

    /** The one-time suggestion: a locked charge whose lock duration ends first, the switch off, shown once ever. */
    private static void suggestion() {
        check(KeepOnCharging.suggest(false, false, true, true, true, 1, 7 * 60.0), "6 h lock, 7 h to full: suggested");
        check(KeepOnCharging.suggest(false, false, true, true, true, 2, 12 * 60.0 + 1), "12 h lock, just over 12 h left: suggested");
        check(!KeepOnCharging.suggest(false, false, true, true, true, 1, 5 * 60.0), "Ends before the lock duration: not suggested");
        check(!KeepOnCharging.suggest(false, false, true, true, true, 1, 6 * 60.0), "Ends exactly then: not suggested");
        check(!KeepOnCharging.suggest(false, false, true, true, true, 3, 30 * 60.0), "Already 24 h: not suggested");
        check(!KeepOnCharging.suggest(true, false, true, true, true, 1, 7 * 60.0), "Shown before: never again");
        check(!KeepOnCharging.suggest(false, true, true, true, true, 1, 7 * 60.0), "The switch is on: not suggested");
        check(!KeepOnCharging.suggest(false, false, false, true, true, 1, 7 * 60.0), "Not confirmed: not suggested");
        check(!KeepOnCharging.suggest(false, false, true, false, true, 1, 7 * 60.0), "Not charging: not suggested");
        check(!KeepOnCharging.suggest(false, false, true, true, false, 1, 7 * 60.0), "Unlocked: not suggested");
        check(!KeepOnCharging.suggest(false, false, true, true, null, 1, 7 * 60.0), "Lock unknown: not suggested");
        check(!KeepOnCharging.suggest(false, false, true, true, true, 1, null), "No estimate yet: not suggested");
        check(!KeepOnCharging.suggest(false, false, true, true, true, 1, Double.NaN), "No estimate: not suggested");
        check(!KeepOnCharging.suggest(false, false, true, true, true, null, 7 * 60.0), "Lock duration unknown: not suggested");
        // Once ever: it may stay up while this run shows it for this charge, and never once answered or after a restart.
        check(KeepOnCharging.tipMayShow(null, false), "Never shown: may show");
        check(KeepOnCharging.tipMayShow(KeepOnCharging.TIP_SHOWN, true), "Showing now: stays for this charge");
        check(!KeepOnCharging.tipMayShow(KeepOnCharging.TIP_SHOWN, false), "Shown once already (another charge, another run): never again");
        check(!KeepOnCharging.tipMayShow(KeepOnCharging.TIP_ANSWERED, true) && !KeepOnCharging.tipMayShow(KeepOnCharging.TIP_ANSWERED, false), "Dismissed or turned on: never again");
        check(!KeepOnCharging.tipMayShow("damaged", false), "Anything else stored: treated as answered");
    }

    /** A real backup round trip: the switch is restored; a pending restore and the suggestion's answer stay on their phone. */
    private static void backup() throws Exception {
        BackupRegistry.Rule rule = BackupRegistry.rule("app_settings", KeepOnCharging.KEY);
        check(rule != null && BackupRegistry.PREFERENCES.equals(rule.category) && rule.type == Boolean.class && !rule.perProfile, "The switch is an App preference");
        BackupRegistry.Rule pending = BackupRegistry.rule("app_settings", KeepOnCharging.RESTORE_PREFIX + A);
        check(pending != null && pending.excluded() && pending.perProfile && pending.type == Set.class, "A pending restore is never backed up");
        BackupRegistry.Rule tip = BackupRegistry.rule("app_settings", KeepOnCharging.TIP_KEY);
        check(tip != null && tip.excluded() && tip.type == String.class, "The suggestion's answer is this phone's");
        File root = Files.createTempDirectory("volt-keep-on-").toFile();
        try {
            BackupTestStore source = BackupTestStore.rich(new File(root, "source"));
            source.put("app_settings", KeepOnCharging.KEY, Boolean.TRUE);
            source.put("app_settings", KeepOnCharging.RESTORE_PREFIX + A, new KeepOnCharging.Note(KeepOnCharging.Phase.RAISED, 1, 3, 1L, 0, 1L).encode());
            source.put("app_settings", KeepOnCharging.TIP_KEY, KeepOnCharging.TIP_ANSWERED);
            byte[] complete = source.export(BackupTestStore.all());
            BackupTestStore fresh = new BackupTestStore(new File(root, "fresh"));
            fresh.restore(complete, BackupTestStore.all(), true, null);
            Map<String, Object> app = fresh.preferences().get("app_settings");
            check(Boolean.TRUE.equals(app.get(KeepOnCharging.KEY)), "The switch is restored: " + app.get(KeepOnCharging.KEY));
            check(!app.containsKey(KeepOnCharging.RESTORE_PREFIX + A), "The pending restore is not restored");
            check(!app.containsKey(KeepOnCharging.TIP_KEY), "The suggestion's answer is not restored");
            BackupTestStore appOnly = BackupArchiveTest.phone(new File(root, "app-only"));
            appOnly.restore(complete, new LinkedHashSet<>(java.util.Collections.singletonList(BackupRegistry.PREFERENCES)), false, null);
            check(Boolean.TRUE.equals(appOnly.preferences().get("app_settings").get(KeepOnCharging.KEY)), "App preferences alone carries the switch");
        } finally {
            BackupTestStore.delete(root);
        }
    }
}
