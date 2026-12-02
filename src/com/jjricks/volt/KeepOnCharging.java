package com.jjricks.volt;

import java.util.HashMap;
import java.util.LinkedHashSet;
import java.util.Map;
import java.util.Set;

/**
 * "Keep the scooter on while charging" (2.0.7; opt-in, off by default). A locked scooter switches itself off when its
 * lock duration (6, 12 or 24 h) runs out, which ends Volt's link and its charge recording although the charge goes on.
 * With the switch on, Volt raises a locked, charging scooter's lock duration to 24 h once for that charge, and puts the
 * rider's own value back when the charge ends. Pure Java: the service feeds it what it sees for the connected scooter
 * (step) and the outcome of each write it asked for (raised, restored), and keeps the notes in a {@link Store}.
 *
 * <p>Raise: a charge is under way (a fresh charging reading), the switch is on, the model's lock duration control is
 * confirmed ({@link #confirmed}), the scooter reads locked, its lock duration is under 24 h, nothing has been done for
 * this charge yet, and the write would be admitted now (writable). A scooter locked later in the same charge, or the
 * switch turned on during it (the one-time suggestion's "Turn on"), counts too. Volt writes 24 h through the rider's own
 * command path and its confirmation; a note is kept first ({@link Phase#SENT}), so a write that the scooter took but
 * never confirmed (a dropped link, the app ending) is still put right: the next fresh reading of 24 h counts as its
 * confirmation, any other value leaves nothing to restore. Only a confirmed raise is a pending restore
 * ({@link Phase#RAISED}): the charging card's line and the restore act on nothing else.
 *
 * <p>Restore, at the end of the charge or at once when the switch is turned off. The charge ends as Live charging's does
 * ({@link ChargeLiveHold#finishAt}): at once on a not-charging reading with a fresh level at its target (a complete
 * charge, {@link Facts#finished}); below the target, or with the level unknown, only once charging has read off for
 * {@link #END_MS} in a row (unplugged; a charger that pauses for less keeps the charge and its 24 h). A gap in the readings
 * neither counts nor restarts that wait, and the wait survives a restart (the note keeps when the off run began). After a
 * complete charge the service stays awake for the restore ({@link #holdsSleep}). If the scooter still reads Volt's 24 h,
 * Volt writes the rider's value back and confirms it;
 * if it reads anything else, the rider changed it (in Volt or in NAVEE's app) and Volt leaves it alone. Either way the
 * note goes. With the link lost first, the same check runs at the next connection to that scooter once it reads not
 * charging; while it still charges, the note waits. A restore that fails is tried once more at the next connection,
 * then forgotten ({@link Event#GAVE_UP}).
 *
 * <p>The rider always wins: a change of lock duration in Volt during the charge ({@link #riderChanged}) forgets the
 * pending restore and stops any raise for the rest of this charge ({@link Phase#DONE}). One raise per charge at most:
 * after a restore, a refused raise, or the switch turned off, the charge is done; a charge that starts again within
 * {@link #REARM_MS} of the last one's end (a charger that cuts out at the top) is the same charge. An unlocked scooter
 * mid-charge changes nothing until the charge ends.
 *
 * <p>Storage: the switch ({@link #KEY}) travels with App preferences; each scooter's note ({@link #RESTORE_PREFIX} and
 * its profile id) and the suggestion's answer ({@link #TIP_KEY}) belong to this phone and are never backed up.
 */
final class KeepOnCharging {
    /** The lock duration control (ScooterCommands lock_expiry, status byte 34: 1 = 6 h, 2 = 12 h, 3 = 24 h). */
    static final String FEATURE = "lock_expiry";
    /** The value Volt sets while charging: 24 h. */
    static final int RAISED = 3;
    /** app_settings: the switch, true for on; absent is off. Backed up with App preferences. */
    static final String KEY = "keep_on_charging";
    /** app_settings: one scooter's note, this key and its profile id; a string set ({@link Note#encode}). Never backed up. */
    static final String RESTORE_PREFIX = "keep_on_restore";
    /**
     * app_settings: the one-time suggestion's state on this phone, {@link #TIP_SHOWN} once it has been on screen and
     * {@link #TIP_ANSWERED} once dismissed or turned on; absent while it has never shown. Never backed up: once per install.
     */
    static final String TIP_KEY = "keep_on_tip";
    static final String TIP_SHOWN = "shown", TIP_ANSWERED = "answered";
    /** The developer simulator's scope for its notes: never a real scooter's profile id. */
    static final String SIMULATION = "simulation";
    /**
     * Charging read off below its target this long, in a row, ends the charge (ChargeAlertPolicy's STOP_MS, as a battery
     * alert's watch): a charger that pauses for less (heat, cell balancing) keeps the charge and its 24 h.
     */
    static final long END_MS = ChargeAlertPolicy.STOP_MS;
    /** After a complete charge, the service puts off its sleep at most this long for a restore due or in flight. */
    static final long SLEEP_HOLD_MS = 30_000L;
    /** A charge that starts again this soon after the last one ended is the same charge: no second raise. */
    static final long REARM_MS = 10 * 60_000L;
    /** A done note last seen charging longer ago than this belongs to a charge long over (its end was never seen). */
    static final long STALE_MS = 12 * 60 * 60_000L;
    /** A charging scooter's note records when it was last seen charging at most this often. */
    static final long SEEN_STEP_MS = 60_000L;

    /** SENT: a raise went out, not confirmed yet. RAISED: the pending restore. DONE: this charge is handled. */
    enum Phase { SENT, RAISED, DONE }
    enum Action { NONE, RAISE, RESTORE }
    /** What a step or a write's outcome did, for the service's event log; NONE for nothing worth a line. */
    enum Event { NONE, RAISED, RESTORED, KEPT_RIDER, RESTORE_FAILED, GAVE_UP }

    /**
     * One scooter's note: its phase, the rider's value, the value Volt set, when, failed restores, last seen charging, and
     * since when charging has read off (wall time, 0 while it charges or before an off reading).
     */
    static final class Note {
        final Phase phase;
        final int rider, set, failures;
        final long wall, seen, off;
        /** A done note that only records when this scooter's charge ended (wall time), for {@link #REARM_MS} after it; 0 otherwise. */
        final long ended;
        Note(Phase phase, int rider, int set, long wall, int failures, long seen) { this(phase, rider, set, wall, failures, seen, 0); }
        Note(Phase phase, int rider, int set, long wall, int failures, long seen, long off) { this(phase, rider, set, wall, failures, seen, off, 0); }
        Note(Phase phase, int rider, int set, long wall, int failures, long seen, long off, long ended) {
            this.phase = phase; this.rider = rider; this.set = set; this.wall = wall; this.failures = failures; this.seen = seen; this.off = off;
            this.ended = ended;
        }
        Note phase(Phase next) { return new Note(next, rider, set, wall, failures, seen, off); }
        Note failed() { return new Note(phase, rider, set, wall, failures + 1, seen, off); }
        Note seen(long at) { return new Note(phase, rider, set, wall, failures, at, off); }
        Note off(long at) { return new Note(phase, rider, set, wall, failures, seen, at); }

        /** As a string set, one field each (its name, then its value): no separators to escape. */
        Set<String> encode() {
            Set<String> out = new LinkedHashSet<>();
            out.add("phase" + phase.name());
            out.add("rider" + rider);
            out.add("set" + set);
            out.add("wall" + wall);
            out.add("failures" + failures);
            out.add("seen" + seen);
            if (off > 0) out.add("off" + off);
            if (ended > 0) out.add("ended" + ended);
            return out;
        }

        /** Null for no note, or for one that can't be read: an unreadable note never writes anything. */
        static Note decode(Set<String> fields) {
            if (fields == null || fields.isEmpty()) return null;
            Phase phase = null;
            Integer rider = null, set = null, failures = null;
            Long wall = null, seen = null, off = null, ended = null;
            try {
                for (String field : fields) {
                    if (field == null) continue;
                    if (field.startsWith("phase")) phase = Phase.valueOf(field.substring(5));
                    else if (field.startsWith("rider")) rider = Integer.parseInt(field.substring(5));
                    else if (field.startsWith("set")) set = Integer.parseInt(field.substring(3));
                    else if (field.startsWith("wall")) wall = Long.parseLong(field.substring(4));
                    else if (field.startsWith("failures")) failures = Integer.parseInt(field.substring(8));
                    else if (field.startsWith("seen")) seen = Long.parseLong(field.substring(4));
                    else if (field.startsWith("off")) off = Long.parseLong(field.substring(3));
                    else if (field.startsWith("ended")) ended = Long.parseLong(field.substring(5));
                }
            } catch (RuntimeException unreadable) {
                return null;
            }
            if (phase == null || rider == null || set == null || wall == null) return null;
            // A note with values the lock duration doesn't have would restore something no rider chose.
            if (phase != Phase.DONE && (!lockValue(rider) || set != RAISED || rider == set)) return null;
            return new Note(phase, rider, set, wall, failures == null ? 0 : Math.max(0, failures), seen == null ? wall : seen,
                    off == null ? 0 : Math.max(0, off), ended == null || phase != Phase.DONE ? 0 : Math.max(0, ended));
        }
    }

    /** Where the notes live (app_settings in the app, a map in tests). write(profile, null) removes the note. */
    interface Store {
        Note read(String profile);
        void write(String profile, Note note);
    }

    /** What the service sees now. Every reading is fresh or null; all of it is about the scooter named by profile. */
    static final class Facts {
        /** The connected scooter's profile id; "" or null for none. */
        String profile;
        /** The link to that scooter is up and ready (or the simulator's). */
        boolean connected;
        /** The connection's generation: a new one is a new connection (a failed restore waits for it). */
        int connection;
        /** The switch. */
        boolean enabled;
        /** The model's lock duration control is confirmed ({@link #confirmed}). */
        boolean confirmed;
        /** A write of the lock duration would be admitted now, and nothing else is being written. */
        boolean writable;
        Boolean charging, locked;
        /** The lock duration's current value (1, 2 or 3), or null while unknown. */
        Integer value;
        /** Charging reads off with a fresh level at its target: the charge is complete ({@link #finished(Boolean, Integer, Integer)}). */
        boolean finished;
    }

    /** A step's answer: what to write (target, for RAISE or RESTORE), and what to log. */
    static final class Step {
        static final Step NONE = new Step(Action.NONE, 0, Event.NONE);
        final Action action;
        final int target;
        final Event event;
        Step(Action action, int target, Event event) { this.action = action; this.target = target; this.event = event; }
        static Step log(Event event) { return event == Event.NONE ? NONE : new Step(Action.NONE, 0, event); }
    }

    private final Store store;
    /**
     * Per profile: since when charging reads off (mono), when the last charge ended (mono), when charging read off at its
     * target (mono, for {@link #holdsSleep}), a failed restore's connection.
     */
    private final Map<String, Long> offSince = new HashMap<>(), endedAt = new HashMap<>(), finishedAt = new HashMap<>();
    /**
     * Per profile: when a charge recording completed at its target while charging still read on (mono, {@link
     * #recordingCompleted}): sleep waits up to {@link #SLEEP_HOLD_MS} for the off reading that ends the charge.
     */
    private final Map<String, Long> awaitOff = new HashMap<>();
    private final Map<String, Integer> failedOn = new HashMap<>();
    /** Profiles seen charging since their last charge ended: only such an end starts the {@link #REARM_MS} wait. */
    private final Set<String> chargingSeen = new java.util.HashSet<>();
    /** The write in flight (one at a time): its profile and kind, and whether a restore is the charge's end. */
    private String flightProfile;
    private Action flight = Action.NONE;
    private boolean flightAtEnd;
    /** The connection the write in flight went out on. */
    private int flightConnection;

    KeepOnCharging(Store store) { this.store = store; }

    /** A lock duration option value (6, 12 or 24 h). */
    static boolean lockValue(int value) { return value >= 1 && value <= RAISED; }

    /**
     * A complete charge, as Live charging judges it (ChargeLiveHold.step's FINISHED): charging reads off and the fresh level
     * (percent, null while unknown) has reached the target, the charge limit less one point or 99% without one.
     */
    static boolean finished(Boolean charging, Integer percent, Integer limit) {
        return Boolean.FALSE.equals(charging) && percent != null && percent >= ChargeLiveHold.finishAt(limit);
    }

    /** Hours for a lock duration value (DisplayUnits.lockHours's table), 0 for none. */
    static int hours(int value) { return value == 1 ? 6 : value == 2 ? 12 : value == 3 ? 24 : 0; }

    /**
     * Whether the model's lock duration control is confirmed: a known encoding from the registry, Volt-verified or mapped
     * from the official app (never a Lab try, a shared guess or a test variant), readable, with 24 h among its values,
     * no model-level refusal (an unidentified or unmapped model, firmware not read or too old), and not a control an owner
     * saw acknowledge a change and keep its old value (ModelRegistry.unconfirmed). Only runtime reasons (not connected, busy,
     * stale, moving) may stand: they decide when, never whether.
     */
    static boolean confirmed(CapabilityResolver.Decision d, boolean keptOldValue) { return confirmed(d, keptOldValue, false); }

    /**
     * Whether Charging settings shows the switch for this model: as {@link #confirmed}, except that firmware not read this
     * session (a saved model offline) still shows it; acting always waits for the firmware (confirmed).
     */
    static boolean offered(CapabilityResolver.Decision d, boolean keptOldValue) { return confirmed(d, keptOldValue, true); }

    private static boolean confirmed(CapabilityResolver.Decision d, boolean keptOldValue, boolean firmwareUnread) {
        if (d != null && firmwareUnread && d.reason == CapabilityResolver.Reason.FIRMWARE_UNKNOWN && d.variant != null)
            return confirmed(CapabilityResolver.withReason(d, CapabilityResolver.Reason.NOT_CONNECTED), keptOldValue, false);
        if (d == null || keptOldValue || d.support != CapabilityResolver.Support.KNOWN_ENCODING || d.variant == null) return false;
        if (d.variant.lab || !d.variant.readable || !d.variant.allows(RAISED) || !FEATURE.equals(d.feature)) return false;
        if (d.evidence != CapabilityResolver.Evidence.VOLT_VERIFIED && d.evidence != CapabilityResolver.Evidence.OEM_MAPPED) return false;
        switch (d.reason) {
            case NONE: case NOT_CONNECTED: case STATUS_STALE: case FIELD_ABSENT: case BUSY: case MOVING: case NO_MOTION_REPORT:
            case WARNING_ACTIVE: case DISCOVERY_ACTIVE: case TEST_ACTIVE: case RECORDING: case PARKED_UNCONFIRMED:
                return true;
            default:
                return false;
        }
    }

    /**
     * The one-time suggestion: Volt sees a locked charge whose lock duration ends before the charge would (its time to
     * full or to the limit, minutes), the switch is off, the control is confirmed, and the suggestion has never shown.
     */
    static boolean suggest(boolean shownBefore, boolean enabled, boolean confirmed, Boolean charging, Boolean locked, Integer value, Double minutesLeft) {
        if (shownBefore || enabled || !confirmed || !Boolean.TRUE.equals(charging) || !Boolean.TRUE.equals(locked)) return false;
        if (value == null || !lockValue(value) || value >= RAISED || minutesLeft == null || Double.isNaN(minutesLeft)) return false;
        return hours(value) * 60.0 < minutesLeft;
    }

    /**
     * Whether the suggestion may be on screen: never shown before, or shown in this run for this charge and still showing
     * (showingNow) until it is answered. Shown on an earlier run or charge, answered, or anything else stored: never again.
     */
    static boolean tipMayShow(String stored, boolean showingNow) {
        return stored == null || TIP_SHOWN.equals(stored) && showingNow;
    }

    /**
     * Whether the suggestion shown for one charge (its scope, on its connection) still belongs to the charge now: the
     * same scope on the same connection, and that charge not over (chargeEnded). Otherwise the service forgets it was
     * showing, so a later charge goes through {@link #suggest} again.
     */
    static boolean tipStillShowing(String tipScope, int tipConnection, String scope, int connection, boolean chargeEnded) {
        return tipScope != null && !tipScope.isEmpty() && tipScope.equals(scope) && tipConnection == connection && !chargeEnded;
    }

    /**
     * Whether the suggestion counts as on screen (its once-ever "shown"): laid out, shown and with room (shown), and part
     * of it inside the visible window (partVisible, View.getGlobalVisibleRect) with a positive visible height. Scrolled
     * out of view, it hasn't been seen.
     */
    static boolean tipOnScreen(boolean shown, boolean partVisible, int visibleHeight) {
        return shown && partVisible && visibleHeight > 0;
    }

    /** Whether this scooter's charge is over by the end rule ({@link #step}): charging off at the target, or off for {@link #END_MS}. */
    boolean chargeEnded(String profile, long mono) {
        Long since = profile == null ? null : offSince.get(profile);
        return since != null && (finishedAt.containsKey(profile) || mono - since >= END_MS);
    }

    /** The rider's value while this scooter's raise is the pending restore (the charging card's line), else null. */
    Integer riderValue(String profile) {
        Note note = read(profile);
        return note != null && note.phase == Phase.RAISED ? note.rider : null;
    }

    /** The note for a scooter's charge (tests, diagnostics), or null; a charge's end note ({@link #lastEnd}) is none. */
    Note note(String profile) { Note note = read(profile); return note == null || note.ended > 0 ? null : note; }

    /** When this scooter's last charge ended (wall time) while that still counts ({@link #REARM_MS}), else 0. */
    long lastEnd(String profile) { Note note = read(profile); return note == null ? 0 : note.ended; }

    /** A write of ours is still waiting for its outcome. */
    boolean writing() { return flight != Action.NONE; }

    /**
     * A stop Volt makes on its own (work no longer allowed, the background deadline, a hold's or a recording's end) waits
     * while the restore holds sleep ({@link #holdsSleep}) and the link is up, Bluetooth allowed and no backup or restore
     * runs. Stops the rider or the system asks for (Disconnect closes the link first; Bluetooth off or its permission
     * gone; a backup or restore) are never put off.
     */
    static boolean defersStop(boolean holdsSleep, boolean linkUp, boolean bluetoothAllowed, boolean maintenance) {
        return holdsSleep && linkUp && bluetoothAllowed && !maintenance;
    }

    /**
     * The background deadline the service hands BleController (its visibility): while the hold is on (holds, as
     * {@link #defersStop} decides it), at least the hold's end ({@link #holdEnd}, the elapsed-realtime clock, so a device
     * sleep can't end it early), so BleController never finds its work disallowed and closes the link under the
     * restore; otherwise the deadline as it is.
     */
    static long bleDeadline(boolean holds, long holdEnd, long deadline) {
        return holds ? Math.max(deadline, holdEnd) : deadline;
    }

    /** When this scooter's sleep hold ends (mono): {@link #SLEEP_HOLD_MS} after its charge read complete; 0 for none. */
    long holdEnd(String profile) {
        Long at = holdFrom(profile);
        return at == null ? 0 : at + SLEEP_HOLD_MS;
    }

    /** When the hold began: the charge read complete, else a recording completed at the target still charging; the later. */
    private Long holdFrom(String profile) {
        Long done = profile == null ? null : finishedAt.get(profile), wait = profile == null ? null : awaitOff.get(profile);
        if (done == null) return wait;
        if (wait == null) return done;
        return Math.max(done, wait);
    }

    /**
     * A charge recording completed at its target (percent at or over {@link ChargeLiveHold#finishAt}) while charging still
     * reads on: with this scooter's raise the pending restore, sleep waits up to {@link #SLEEP_HOLD_MS} for the off reading
     * that ends the charge ({@link #holdsSleep}), so the restore can go before Volt stops. Nothing else changes.
     */
    void recordingCompleted(String profile, Boolean charging, Integer percent, Integer limit, long mono) {
        if (profile == null || profile.isEmpty() || !Boolean.TRUE.equals(charging) || percent == null || percent < ChargeLiveHold.finishAt(limit)) return;
        Note note = read(profile);
        if (note == null || note.phase != Phase.RAISED || awaitOff.containsKey(profile)) return;
        awaitOff.put(profile, mono);
    }

    /**
     * Whether the service should put off going to sleep now: this scooter's charge read complete less than
     * {@link #SLEEP_HOLD_MS} ago, and its restore is in flight or still due on this connection (not yet confirmed, failed,
     * or found changed by the rider). Never for the wait below the target: an unplug restores at the next connection.
     */
    boolean holdsSleep(String profile, int connection, long mono) {
        if (profile == null || profile.isEmpty()) return false;
        Long at = holdFrom(profile);
        if (at == null || mono < at || mono - at >= SLEEP_HOLD_MS) return false;
        if (flight == Action.RESTORE && profile.equals(flightProfile)) return true;
        Integer failed = failedOn.get(profile);
        if (failed != null && failed == connection) return false;
        Note note = read(profile);
        return note != null && (note.phase == Phase.RAISED || note.phase == Phase.SENT);
    }

    /** Decides what to do now. At most one write at a time: none while one is in flight. */
    Step step(Facts f, long mono, long wall) {
        // A write from an earlier connection whose outcome never came (its link closed first): not a try, and never in
        // the way of this connection's writes.
        if (f != null && f.connected && writing() && f.connection != flightConnection) dropped();
        if (f == null || f.profile == null || f.profile.isEmpty() || !f.connected || writing()) return Step.NONE;
        String profile = f.profile;
        Note note = read(profile);
        if (note != null && note.phase == Phase.DONE && wall - note.seen > STALE_MS) { write(profile, null); note = null; }
        // The last charge's end, kept across a restart: within REARM_MS a charge that starts again is the same charge.
        if (note != null && note.ended > 0) {
            if (wall < note.ended || wall - note.ended >= REARM_MS) write(profile, null);
            else if (!endedAt.containsKey(profile)) endedAt.put(profile, mono - (wall - note.ended));
            note = null;
        }
        boolean ended = false;
        if (Boolean.TRUE.equals(f.charging)) {
            offSince.remove(profile);
            finishedAt.remove(profile);
            chargingSeen.add(profile);
            if (note != null && (wall - note.seen >= SEEN_STEP_MS || note.off != 0)) { note = note.seen(wall).off(0); write(profile, note); }
        } else if (Boolean.FALSE.equals(f.charging)) {
            Long since = offSince.get(profile);
            if (since == null) {
                // After a restart, an off run the note saw begin goes on: the wait isn't started over.
                since = note != null && note.off > 0 && wall >= note.off ? mono - (wall - note.off) : mono;
                offSince.put(profile, since);
            }
            if (note != null && note.off == 0) { note = note.off(wall); write(profile, note); }
            if (f.finished && !finishedAt.containsKey(profile)) finishedAt.put(profile, mono);
            if (ended) awaitOff.remove(profile);
            ended = f.finished || mono - since >= END_MS;
        }
        Event event = Event.NONE;
        // A raise that went out unconfirmed: the first value read settles it.
        if (note != null && note.phase == Phase.SENT) {
            if (f.value == null) return Step.NONE;
            if (f.value == note.set) { note = note.phase(Phase.RAISED); event = Event.RAISED; }
            else note = done(note, wall);
            write(profile, note);
        }
        if (note != null && note.phase == Phase.RAISED && (ended || !f.enabled)) {
            if (f.value == null) return Step.log(event);
            if (f.value != note.set) { finish(profile, note, ended, wall, mono); return Step.log(Event.KEPT_RIDER); }
            Integer failed = failedOn.get(profile);
            if (failed != null && failed == f.connection || !f.writable) return Step.log(event);
            flightProfile = profile; flight = Action.RESTORE; flightAtEnd = ended; flightConnection = f.connection;
            return new Step(Action.RESTORE, note.rider, event);
        }
        if (ended) {
            if (chargingSeen.remove(profile)) { endedAt.put(profile, mono); write(profile, endedNote(wall)); }
            else if (note != null) write(profile, null);
            return Step.log(event);
        }
        if (note == null && Boolean.TRUE.equals(f.charging) && f.enabled && f.confirmed && f.writable && Boolean.TRUE.equals(f.locked)
                && f.value != null && lockValue(f.value) && f.value < RAISED) {
            Long last = endedAt.get(profile);
            // The same charge resumed: done for all of it, however long it now runs.
            if (last != null && mono - last < REARM_MS) { write(profile, new Note(Phase.DONE, 0, 0, wall, 0, wall)); return Step.log(event); }
            write(profile, new Note(Phase.SENT, f.value, RAISED, wall, 0, wall));
            flightProfile = profile; flight = Action.RAISE; flightConnection = f.connection;
            return new Step(Action.RAISE, RAISED, event);
        }
        return Step.log(event);
    }

    /**
     * The raise's outcome. Confirmed: the pending restore. Not confirmed: the note stays SENT until a fresh value settles
     * it (step): 24 h read later is the scooter's own confirmation, anything else leaves nothing to restore.
     */
    Event raised(boolean confirmed) {
        if (flight != Action.RAISE) return Event.NONE;
        String profile = flightProfile;
        clearFlight();
        Note note = read(profile);
        if (note == null || note.phase != Phase.SENT || !confirmed) return Event.NONE;
        write(profile, note.phase(Phase.RAISED));
        return Event.RAISED;
    }

    /** The restore's outcome: confirmed, the note goes; else it is tried once more at the next connection, then forgotten. */
    Event restored(boolean confirmed, int connection, long mono, long wall) {
        if (flight != Action.RESTORE) return Event.NONE;
        String profile = flightProfile;
        boolean atEnd = flightAtEnd;
        clearFlight();
        Note note = read(profile);
        if (note == null || note.phase != Phase.RAISED) return Event.NONE;
        if (confirmed) { finish(profile, note, atEnd, wall, mono); return Event.RESTORED; }
        Note failed = note.failed();
        if (failed.failures >= 2) { finish(profile, failed, atEnd, wall, mono); return Event.GAVE_UP; }
        write(profile, failed);
        failedOn.put(profile, connection);
        return Event.RESTORE_FAILED;
    }

    /**
     * The rider set the lock duration in Volt (any value, the one it has included): their choice wins. Any pending
     * restore is forgotten and nothing is raised for the rest of this charge (a done note, gone when the charge ends).
     * With no note and the scooter not charging (charging FALSE or unknown) there is no charge to settle: nothing is
     * written, so the next charge is raised as usual.
     */
    void riderChanged(String profile, Boolean charging, long wall) {
        if (profile == null || profile.isEmpty()) return;
        Note note = read(profile);
        // A charge's end note is no charge to settle.
        if (note != null && note.ended > 0) note = null;
        if (note == null && !Boolean.TRUE.equals(charging)) return;
        write(profile, note == null ? new Note(Phase.DONE, 0, 0, wall, 0, wall) : done(note, wall));
    }

    /** A scooter forgotten (My scooters): its note goes with it. */
    void forget(String profile) {
        if (profile == null) return;
        if (profile.equals(flightProfile)) clearFlight();
        write(profile, null);
        offSince.remove(profile); endedAt.remove(profile); finishedAt.remove(profile); awaitOff.remove(profile); failedOn.remove(profile); chargingSeen.remove(profile);
    }

    /**
     * The link closed under the write in flight, Volt's own close or a link loss (BleController tells this before the
     * write's completion): nothing is in flight any more and the note stays. A cut restore is no failed try (its later
     * completion finds no flight): the note stays RAISED and restores at the next connection. A cut raise stays SENT,
     * settled by the next value read. A write the scooter answered, or left unconfirmed on a live link, is not this.
     */
    void dropped() {
        if (flight == Action.RAISE) raised(false);
        else if (flight == Action.RESTORE) clearFlight();
    }

    private void finish(String profile, Note note, boolean ended, long wall, long mono) {
        failedOn.remove(profile);
        if (ended) { write(profile, endedNote(wall)); endedAt.put(profile, mono); chargingSeen.remove(profile); }
        else write(profile, done(note, wall));
    }

    /** The note a charge's end leaves: when it ended, so a restart within {@link #REARM_MS} still knows the same charge. */
    private static Note endedNote(long wall) { return new Note(Phase.DONE, 0, 0, wall, 0, wall, 0, wall); }

    private static Note done(Note note, long wall) { return new Note(Phase.DONE, note.rider, note.set, note.wall, note.failures, wall, note.off); }

    private void clearFlight() { flight = Action.NONE; flightProfile = null; flightAtEnd = false; }

    private Note read(String profile) { return profile == null || profile.isEmpty() ? null : store.read(profile); }

    private void write(String profile, Note note) { store.write(profile, note); }
}
